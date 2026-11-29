import 'package:sembast/sembast.dart';
import 'package:sembast_web/sembast_web.dart';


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
  // Do NOT perform the v1->v2 migration or create new encrypted entries
  // without an origin-wide, multi-tab lock. Per-isolate guards do not protect
  // IndexedDB when two tabs modify private outbox data simultaneously.
  // The legacy v1 web behavior is unchanged; this specifically blocks
  // staging encrypted v2 until a verified browser lock exists.
  return Future<Database>.error(UnsupportedError(
    'Encrypted offline storage on Web requires a multi-tab migration lock',
  ));
}
