import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:cryptography/cryptography.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:sembast/utils/sembast_import_export.dart';

import 'encrypted_local_database.dart';
import 'encrypted_sembast_codec.dart';

/// In-memory backup format, NOT a file picker or an automatic upload.
///
/// The caller must explicitly place the resulting bytes in user-approved
/// private storage. Never write a decrypted export to a file or debug log.
/// A bundle alone is insufficient if the user loses its recovery passphrase.
class PrivateRecoveryBundle {
  static const int formatVersion = 1;
  static const int kdfIterations = 310000;
  static const int maxSnapshotBytes = 64 * 1024 * 1024;

  static final _aes = AesGcm.with256bits();
  static final _marker =
      stringMapStoreFactory.store('konvuela_local_encryption_metadata');

  static bool _validAccount(String value) =>
      RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
          r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
          .hasMatch(value);

  static void _checkPassword(String passphrase) {
    if (passphrase.runes.length < 16 ||
        passphrase.runes.length > 1024) {
      throw ArgumentError('A strong recovery passphrase is required');
    }
  }

  static Future<SecretKey> _deriveKey(
    String passphrase,
    List<int> salt,
  ) =>
      Pbkdf2.hmacSha256(iterations: kdfIterations, bits: 256)
          .deriveKeyFromPassword(password: passphrase, nonce: salt);

  static List<int> _aad(String accountId, String salt) =>
      utf8.encode('konvuela/recovery/v1/' +
          accountId + '/' + salt + '/' + kdfIterations.toString());

  /// Export EVERY Sembast store, including pending operations, the private
  /// change feed, local drafts, template cache and conflict history.
  /// Refuse plaintext v1 databases: the encrypted v2 marker is mandatory.
  static Future<Uint8List> create({
    required Database encryptedDatabase,
    required String accountId,
    required String recoveryPassphrase,
  }) async {
    if (!_validAccount(accountId)) {
      throw ArgumentError('Invalid recovery account UUID');
    }
    _checkPassword(recoveryPassphrase);
    final metadata = await _marker.record('migration').get(encryptedDatabase);
    if (metadata?['format'] != 'aes256gcm_v2' ||
        metadata?['account_id'] != accountId ||
        metadata?['complete'] != true ||
        metadata?['key_proof'] is! String) {
      throw StateError('Only a completed encrypted personal database can be backed up');
    }

    final exported = await exportDatabase(encryptedDatabase);
    final plain = utf8.encode(jsonEncode(exported));
    if (plain.length > maxSnapshotBytes) {
      throw StateError('Recovery snapshot too large for in-memory export');
    }
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final encodedSalt = base64Encode(salt);
    final derived = await _deriveKey(recoveryPassphrase, salt);
    final box = await _aes.encrypt(
      plain,
      secretKey: derived,
      aad: _aad(accountId, encodedSalt),
    );

    // A backup produced while other code is writing to the same database
    // cannot be marked verified: preserve the caller's current data and ask
    // for a new snapshot. This does NOT replace cross-tab/process locking.
    final afterEncryption = await exportDatabase(encryptedDatabase);
    if (!const DeepCollectionEquality()
        .equals(exported, afterEncryption)) {
      throw StateError('Personal offline data changed during backup');
    }

    // Only authenticated ciphertext and nonsensitive envelope fields escape.
    return Uint8List.fromList(utf8.encode(jsonEncode({
      'version': formatVersion,
      'account_id': accountId,
      'algorithm': 'aes-256-gcm',
      'kdf': 'pbkdf2-hmac-sha256',
      'iterations': kdfIterations,
      'salt': encodedSalt,
      'nonce': base64Encode(box.nonce),
      'mac': base64Encode(box.mac.bytes),
      'ciphertext': base64Encode(box.cipherText),
    })));
  }

  /// Restore on a FRESH DEVICE/PROFILE only, never over an existing database.
  ///
  /// After authenticated archive decoding and an isolated complete roundtrip,
  /// import the snapshot into a NEW AES-GCM database with a NEW independent
  /// device key. Replace the old restored key-proof marker only AFTER all
  /// private stores (including outbox receipts) match the source snapshot.
  ///
  /// This deliberately refuses any existing legacy/v2 database or key,
  /// because overwriting a possibly unsynchronized offline state loses data.
  /// No file is deleted after failures; an incomplete destination needs
  /// an explicitly reviewed recovery process.
  static Future<Database> restoreToEmptyDevice({
    required List<int> bytes,
    required String accountId,
    required String recoveryPassphrase,
    required DatabaseFactory factory,
    required String legacyPath,
    required String encryptedPath,
    required KonvuelaKeyVault vault,
  }) async {
    if (!_validAccount(accountId) ||
        legacyPath.isEmpty ||
        encryptedPath.isEmpty ||
        legacyPath == encryptedPath) {
      throw ArgumentError('An empty, distinct legacy/encrypted destination is required');
    }
    if (await factory.databaseExists(legacyPath) ||
        await factory.databaseExists(encryptedPath) ||
        await vault.read(accountId) != null) {
      throw StateError('Destination is not empty; existing private data may not be overwritten');
    }

    // The isolated rehearsal checks both exact serialized data equality and
    // the account-bound completed-v2 marker before the real target is touched.
    await inspect(
      bytes: bytes,
      accountId: accountId,
      recoveryPassphrase: recoveryPassphrase,
    );
    final snapshot = await _readSnapshot(
      bytes: bytes,
      accountId: accountId,
      recoveryPassphrase: recoveryPassphrase,
    );
    // A second occupancy check prevents an accidental restore if another
    // application route populated the target during archive decryption.
    // Cross-process locking is still required before production activation.
    if (await factory.databaseExists(legacyPath) ||
        await factory.databaseExists(encryptedPath) ||
        await vault.read(accountId) != null) {
      throw StateError('Destination changed during recovery');
    }

    final random = Random.secure();
    final newKey = List<int>.generate(32, (_) => random.nextInt(256));
    final encodedKey = base64Encode(newKey);
    final keyProof = base64Encode((await Hmac.sha256().calculateMac(
      utf8.encode('konvuela/private-db/v2/key-proof/$accountId'),
      secretKey: SecretKey(newKey),
    )).bytes);
    await vault.write(accountId, encodedKey);
    if (await vault.read(accountId) != encodedKey) {
      throw StateError('New device key could not be persisted');
    }
    Database? imported;
    try {
      if (await factory.databaseExists(legacyPath) ||
          await factory.databaseExists(encryptedPath)) {
        throw StateError('Existing database appeared during restore');
      }
      imported = await importDatabase(
        snapshot,
        factory,
        encryptedPath,
        codec: konvuelaEncryptedSembastCodec(
          keyBytes: newKey,
          accountId: accountId,
        ),
      );
      final copy = await exportDatabase(imported);
      if (!const DeepCollectionEquality().equals(snapshot, copy)) {
        throw StateError('Restored database does not match encrypted archive');
      }

      // Restoring the OLD marker would make the new device key invalid.
      // This is written ONLY after all private stores have been verified.
      await _marker.record('migration').put(imported, {
        'format': 'aes256gcm_v2',
        'account_id': accountId,
        'key_proof': keyProof,
        'complete': true,
        'source': 'recovery',
        'restored_at': DateTime.now().toUtc().toIso8601String(),
      });
      await imported.close();
      imported = null;
      return await openEncryptedKonvuelaDatabase(
        factory: factory,
        legacyPath: legacyPath,
        encryptedPath: encryptedPath,
        accountId: accountId,
        vault: vault,
      );
    } catch (_) {
      if (imported != null) await imported.close();
      // Never remove a potentially partial database, the key, or any other
      // existing data. The failed target is intentionally fail-closed.
      rethrow;
    }
  }

  /// Verify by DECRYPTING and restoring to a NEW in-memory database; it does
  /// not alter v1, v2, their account-bound keys or the sync outbox.
  ///
  /// This is a rehearsal/inspection API only: an explicit device-to-device
  /// restore flow still needs new-key provisioning, fresh v2 metadata,
  /// controlled destination creation and real platform tests.
  /// Decrypts sensitive records ONLY in memory for verification or restore.
  /// Callers must not persist this plaintext or expose it to UI/logs.
  static Future<Map<String, Object?>> _readSnapshot({
    required List<int> bytes,
    required String accountId,
    required String recoveryPassphrase,
  }) async {
    if (!_validAccount(accountId)) {
      throw ArgumentError('Invalid recovery account UUID');
    }
    _checkPassword(recoveryPassphrase);
    if (bytes.length > maxSnapshotBytes * 2) {
      throw const FormatException('Recovery bundle is too large');
    }

    late final Map<String, dynamic> envelope;
    late final List<int> salt;
    late final List<int> nonce;
    late final List<int> mac;
    late final List<int> ciphertext;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) {
        throw const FormatException('Invalid recovery envelope');
      }
      envelope = Map<String, dynamic>.from(decoded);
      if (envelope['version'] != formatVersion ||
          envelope['account_id'] != accountId ||
          envelope['algorithm'] != 'aes-256-gcm' ||
          envelope['kdf'] != 'pbkdf2-hmac-sha256' ||
          envelope['iterations'] != kdfIterations) {
        throw const FormatException('Unsupported or mismatched recovery envelope');
      }
      salt = base64Decode(envelope['salt'] as String);
      nonce = base64Decode(envelope['nonce'] as String);
      mac = base64Decode(envelope['mac'] as String);
      ciphertext = base64Decode(envelope['ciphertext'] as String);
      if (salt.length != 16 || nonce.length != 12 || mac.length != 16 ||
          ciphertext.length > maxSnapshotBytes) {
        throw const FormatException('Invalid recovery encryption parameters');
      }
    } catch (_) {
      throw const FormatException('Invalid encrypted recovery bundle');
    }

    late final Map<String, Object?> snapshot;
    try {
      final derived = await _deriveKey(recoveryPassphrase, salt);
      final clear = await _aes.decrypt(
        SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
        secretKey: derived,
        aad: _aad(accountId, envelope['salt'] as String),
      );
      if (clear.length > maxSnapshotBytes) {
        throw const FormatException('Recovered snapshot too large');
      }
      final json = jsonDecode(utf8.decode(clear));
      if (json is! Map) throw const FormatException('Invalid snapshot structure');
      snapshot = Map<String, Object?>.from(json);
    } catch (_) {
      // Wrong passphrase, header tampering and damaged ciphertext must be
      // indistinguishable and may not expose any decrypted private content.
      throw const FormatException('Recovery passphrase or bundle invalid');
    }

    return snapshot;
  }

  static Future<RecoveryBundleInspection> inspect({
    required List<int> bytes,
    required String accountId,
    required String recoveryPassphrase,
  }) async {
    final snapshot = await _readSnapshot(
      bytes: bytes,
      accountId: accountId,
      recoveryPassphrase: recoveryPassphrase,
    );
    final memory = newDatabaseFactoryMemory();
    final db = await importDatabase(
      snapshot, memory, 'isolated-recovery-inspection',
    );
    try {
      final copied = await exportDatabase(db);
      if (!const DeepCollectionEquality().equals(snapshot, copied)) {
        throw StateError('Recovery round-trip verification failed');
      }
      final storedMarker = await _marker.record('migration').get(db);
      if (storedMarker?['account_id'] != accountId ||
          storedMarker?['format'] != 'aes256gcm_v2' ||
          storedMarker?['complete'] != true) {
        throw StateError('Recovery snapshot contains no matching completed v2');
      }
      final counts = <String, int>{};
      final rawStores = snapshot['stores'];
      if (rawStores is List) {
        for (final store in rawStores) {
          if (store is Map && store['name'] is String &&
              store['keys'] is List) {
            counts[store['name'] as String] =
                (store['keys'] as List).length;
          }
        }
      }
      return RecoveryBundleInspection(Map.unmodifiable(counts));
    } finally {
      await db.close();
    }
  }
}

/// Safe metadata only. Does not expose restored private notes or item fields.
class RecoveryBundleInspection {
  const RecoveryBundleInspection(this.recordCounts);
  final Map<String, int> recordCounts;

  int count(String storeName) => recordCounts[storeName] ?? 0;
}
