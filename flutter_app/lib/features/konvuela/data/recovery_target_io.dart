import 'dart:typed_data';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast_io.dart';

import 'encrypted_local_database.dart';
import 'native_private_database_gate_io.dart';
import 'private_recovery_bundle.dart';

Future<void> restoreEmptyKonvuelaDevice({
  required String accountId,
  required String recoveryPassphrase,
  required Uint8List archive,
}) async {
  final directory = await getApplicationSupportDirectory();
  await NativePrivateDatabaseGate.restoreOnEmptyAccount<void>(
    directoryPath: directory.path,
    accountId: accountId,
    restore: () async {
      final legacy = path.join(directory.path, 'konvuela_${accountId}_v1.db');
      final encrypted = path.join(directory.path, 'konvuela_${accountId}_v2.db');
      final recovered = await PrivateRecoveryBundle.restoreToEmptyDevice(
        bytes: archive,
        accountId: accountId,
        recoveryPassphrase: recoveryPassphrase,
        factory: databaseFactoryIo,
        legacyPath: legacy,
        encryptedPath: encrypted,
        vault: const PlatformKonvuelaKeyVault(),
      );
      // Release DB handle *before* the separate restore lease is released.
      await recovered.close();
    },
  );
}
