import 'dart:convert';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/utils/sembast_import_export.dart';

import 'encrypted_sembast_codec.dart';

/// Abstraction for fake vaults in tests; real keys are platform-protected.
/// Do not store a key in a Sembast store, preferences, source, or Supabase.
abstract class KonvuelaKeyVault {
  Future<String?> read(String accountId);
  Future<void> write(String accountId, String key);
}

class PlatformKonvuelaKeyVault implements KonvuelaKeyVault {
  const PlatformKonvuelaKeyVault();

  static const _secureStorage = FlutterSecureStorage();

  String _keyName(String accountId) => 'konvuela.private.v2.$accountId';

  @override
  Future<String?> read(String accountId) =>
      _secureStorage.read(key: _keyName(accountId));

  @override
  Future<void> write(String accountId, String key) =>
      _secureStorage.write(key: _keyName(accountId), value: key);
}

/// Explicit, fail-closed, non-destructive v1 -> v2 transition.
/// - v1 is NEVER modified or deleted;
/// - encrypted v2 is a separate database;
/// - all stores, including the outbox and conflict history, are exported;
/// - import is verified BEFORE the completion marker is written;
/// - an incomplete v2, corrupt key, or missing key stops instead of creating
///   a new empty database and losing access to private edits.
///
/// Keep this behind KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED until real-device,
/// browser, process-crash and restore rehearsal has passed.
Future<Database> openEncryptedKonvuelaDatabase({
  required DatabaseFactory factory,
  required String legacyPath,
  required String encryptedPath,
  required String accountId,
  required KonvuelaKeyVault vault,
}) async {
  if (!RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  ).hasMatch(accountId)) {
    throw ArgumentError.value(accountId, 'accountId', 'UUID required');
  }
  if (legacyPath == encryptedPath) {
    throw ArgumentError('Encrypted and legacy paths must differ');
  }

  final encryptedExists = await factory.databaseExists(encryptedPath);
  final legacyExists = await factory.databaseExists(legacyPath);
  var encodedKey = await vault.read(accountId);

  // Never regenerate a key for an existing encrypted database. The missing
  // key may be a device restore / Keystore loss that needs explicit recovery.
  if (encryptedExists && encodedKey == null) {
    throw StateError('Encrypted database key is unavailable; recovery required');
  }
  if (encodedKey == null) {
    final random = Random.secure();
    encodedKey = base64Encode(
      List<int>.generate(32, (_) => random.nextInt(256)),
    );
    await vault.write(accountId, encodedKey);
    if (await vault.read(accountId) != encodedKey) {
      throw StateError('Secure database key could not be persisted');
    }
  }

  late final List<int> keyBytes;
  try {
    keyBytes = base64Decode(encodedKey);
  } catch (_) {
    throw const FormatException('Invalid protected database key');
  }
  if (keyBytes.length != 32) {
    throw const FormatException('Wrong protected database key length');
  }

  // Independently attest the protected key even when an in-memory Sembast
  // factory can reuse decrypted cached rows after a previous close. This MAC
  // cannot be forged without the random 256-bit key and is not the key.
  final keyProof = base64Encode((await Hmac.sha256().calculateMac(
    utf8.encode('konvuela/private-db/v2/key-proof/$accountId'),
    secretKey: SecretKey(keyBytes),
  )).bytes);

  final codec = konvuelaEncryptedSembastCodec(
    keyBytes: keyBytes,
    accountId: accountId,
  );
  final marker =
      stringMapStoreFactory.store('konvuela_local_encryption_metadata');

  Future<Database> validateExisting() async {
    final db = await factory.openDatabase(encryptedPath, codec: codec);
    try {
      final state = await marker.record('migration').get(db);
      if (state?['format'] != 'aes256gcm_v2' ||
          state?['account_id'] != accountId ||
          state?['key_proof'] != keyProof ||
          state?['complete'] != true) {
        throw StateError('Encrypted database migration is incomplete');
      }
      return db;
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  if (encryptedExists) return validateExisting();

  if (legacyExists) {
    // Read-only snapshot of v1; never upgrade v1 in place.
    final legacy = await factory.openDatabase(legacyPath);
    late final Map<String, Object?> snapshot;
    try {
      snapshot = await exportDatabase(legacy);
    } finally {
      await legacy.close();
    }

    // importDatabase creates a separate v2 and verifies the codec.
    // An interrupted migration leaves v1 untouched, and later attempts
    // refuse a marker-less v2 rather than overwriting anything.
    Database? dst;
    try {
      if (await factory.databaseExists(encryptedPath)) {
        throw StateError('Encrypted destination appeared during migration');
      }
      dst = await importDatabase(
        snapshot,
        factory,
        encryptedPath,
        codec: codec,
      );
      final copied = await exportDatabase(dst);
      if (!const DeepCollectionEquality().equals(snapshot, copied)) {
        throw StateError('Encrypted migration verification failed');
      }

      // The legacy database may still be writable from another route/tab.
      // Reject a completed v2 if the source changed DURING the copy: a stale
      // encrypted replica must never look like a successful migration.
      // This is NOT a cross-process lock; real release still requires an
      // exclusive migration session on mobile and across browser tabs.
      final currentLegacy = await factory.openDatabase(legacyPath);
      try {
        final latestSource = await exportDatabase(currentLegacy);
        if (!const DeepCollectionEquality().equals(snapshot, latestSource)) {
          throw StateError(
            'Legacy offline data changed during encryption migration',
          );
        }
      } finally {
        await currentLegacy.close();
      }
      await marker.record('migration').put(dst, {
        'format': 'aes256gcm_v2',
        'account_id': accountId,
        'key_proof': keyProof,
        'complete': true,
        'source': 'v1',
        'migrated_at': DateTime.now().toUtc().toIso8601String(),
      });
      return dst;
    } catch (_) {
      if (dst != null) await dst.close();
      // Intentionally preserve BOTH databases and the protected key on
      // failure for forensic recovery. Never auto-delete a possible outbox.
      rethrow;
    }
  }

  final db = await factory.openDatabase(encryptedPath, codec: codec);
  try {
    await marker.record('migration').put(db, {
      'format': 'aes256gcm_v2',
      'account_id': accountId,
      'key_proof': keyProof,
      'complete': true,
      'source': 'new',
    });
    return db;
  } catch (_) {
    await db.close();
    rethrow;
  }
}
