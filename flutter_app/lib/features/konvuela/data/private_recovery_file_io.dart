import 'dart:io';

import 'package:collection/collection.dart';
import 'package:sembast/sembast.dart';

import 'encrypted_local_database.dart';
import 'private_recovery_bundle.dart';

/// Device/desktop file adapter. The caller must obtain an EXPLICITLY selected
/// writable path using a reviewed platform document picker; this class never
/// chooses a location, writes into the app cache, or uploads a backup.
///
/// Browser downloads/uploads require a separate web adapter and security
/// review; never import dart:io into the shared browser entrypoint.
class PrivateRecoveryFileIO {
  static Future<RecoveryBundleInspection> saveAndReadBack({
    required Database encryptedDatabase,
    required String accountId,
    required String recoveryPassphrase,
    required String destinationPath,
  }) async {
    if (destinationPath.isEmpty) {
      throw ArgumentError('A user-selected destination path is required');
    }
    final encryptedBytes = await PrivateRecoveryBundle.create(
      encryptedDatabase: encryptedDatabase,
      accountId: accountId,
      recoveryPassphrase: recoveryPassphrase,
    );

    // Creating exclusively avoids overwriting old recovery archives,
    // user documents, or files accidentally selected in the document picker.
    // Any failed write intentionally leaves the partial file for diagnosis,
    // never deletes or claims a verified backup.
    final destination = File(destinationPath);
    await destination.create(exclusive: true);
    await destination.writeAsBytes(encryptedBytes, flush: true);

    final readBack = await destination.readAsBytes();
    if (!const ListEquality<int>().equals(encryptedBytes, readBack)) {
      throw StateError('Encrypted file read-back differs from written archive');
    }

    // Re-read bytes are independently decrypted and imported into an
    // isolated in-memory database before reporting a successful backup.
    return PrivateRecoveryBundle.inspect(
      bytes: readBack,
      accountId: accountId,
      recoveryPassphrase: recoveryPassphrase,
    );
  }

  static Future<Database> restoreFromFileToEmptyDevice({
    required String selectedFilePath,
    required String accountId,
    required String recoveryPassphrase,
    required DatabaseFactory factory,
    required String legacyPath,
    required String encryptedPath,
    required KonvuelaKeyVault vault,
  }) async {
    if (selectedFilePath.isEmpty) {
      throw ArgumentError('A user-selected recovery archive is required');
    }
    final file = File(selectedFilePath);
    final size = await file.length();
    if (size > PrivateRecoveryBundle.maxSnapshotBytes * 2) {
      throw const FormatException('Recovery file too large');
    }
    final bytes = await file.readAsBytes();
    return PrivateRecoveryBundle.restoreToEmptyDevice(
      bytes: bytes,
      accountId: accountId,
      recoveryPassphrase: recoveryPassphrase,
      factory: factory,
      legacyPath: legacyPath,
      encryptedPath: encryptedPath,
      vault: vault,
    );
  }
}
