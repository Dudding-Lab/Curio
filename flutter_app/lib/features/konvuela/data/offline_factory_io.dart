import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_io.dart';

import 'encrypted_local_database.dart';
import 'native_private_database_gate_io.dart';

const _encryptedLocalEnabled =
    bool.fromEnvironment('KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED',
        defaultValue: false);

Future<Database> openKonvuelaOfflineDatabase(String userId) async {
  final directory = await getApplicationSupportDirectory();
  // userId is sourced from authenticated Supabase Auth UUID, not user input.
  // Acquire and retain one OS-process lock for *all* normal local reads
  // and writes, legacy v1 opens, and encrypted v1->v2 migration. No other
  // app process using this entrypoint can concurrently open either DB.
  return NativePrivateDatabaseGate.open(
    directoryPath: directory.path,
    accountId: userId,
    openDatabase: () async {
      final legacyPath = p.join(directory.path, 'konvuela_${userId}_v1.db');
      final encryptedPath = p.join(directory.path, 'konvuela_${userId}_v2.db');
      if (!_encryptedLocalEnabled) {
        // Switching the build flag off after a successful v2 migration must
        // never silently reopen an outdated v1 and hide newly saved edits.
        if (await databaseFactoryIo.databaseExists(encryptedPath)) {
          throw StateError(
            'Encrypted local database exists; enable v2 to open it',
          );
        }
        return databaseFactoryIo.openDatabase(legacyPath);
      }
      return openEncryptedKonvuelaDatabase(
        factory: databaseFactoryIo,
        legacyPath: legacyPath,
        encryptedPath: encryptedPath,
        accountId: userId,
        vault: const PlatformKonvuelaKeyVault(),
      );
    },
  );
}

Future<void> closeKonvuelaOfflineDatabase(String userId) async {
  final directory = await getApplicationSupportDirectory();
  await NativePrivateDatabaseGate.closeAccount(
    directoryPath: directory.path,
    accountId: userId,
  );
}
