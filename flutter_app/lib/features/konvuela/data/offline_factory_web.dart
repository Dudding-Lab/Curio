import 'package:sembast/sembast.dart';
import 'package:sembast_web/sembast_web.dart';

import 'encrypted_local_database.dart';

const _encryptedLocalEnabled =
    bool.fromEnvironment('KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED',
        defaultValue: false);

Future<Database> openKonvuelaOfflineDatabase(String userId) {
  final legacyPath = 'konvuela_${userId}_v1';
  final encryptedPath = 'konvuela_${userId}_v2';
  if (!_encryptedLocalEnabled) {
    // A flag rollback must never silently present an old pre-migration copy.
    return databaseFactoryWeb.databaseExists(encryptedPath).then((exists) {
      if (exists) {
        throw StateError('Encrypted local database exists; enable v2 to open it');
      }
      return databaseFactoryWeb.openDatabase(legacyPath);
    });
  }
  // Encrypted IndexedDB records protect storage at rest but browser scripts
  // in the same origin can access locally wrapped keys: NOT OS-backed storage.
  return openEncryptedKonvuelaDatabase(
    factory: databaseFactoryWeb,
    legacyPath: legacyPath,
    encryptedPath: encryptedPath,
    accountId: userId,
    vault: const PlatformKonvuelaKeyVault(),
  );
}
