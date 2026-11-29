import 'dart:typed_data';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast_io.dart';

import 'encrypted_local_database.dart';
import 'private_recovery_bundle.dart';

Future<void> restoreEmptyKonvuelaDevice({
  required String accountId,
  required String recoveryPassphrase,
  required Uint8List archive,
}) async {
  final directory = await getApplicationSupportDirectory();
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
  // Do not leave another database handle live on the auth/households route.
  await recovered.close();
}
