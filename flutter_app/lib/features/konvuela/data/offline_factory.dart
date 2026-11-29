import 'package:sembast/sembast.dart';

import 'offline_factory_stub.dart'
    if (dart.library.io) 'offline_factory_io.dart'
    if (dart.library.js_interop) 'offline_factory_web.dart' as platform;

Future<Database> openKonvuelaOfflineDatabase(String userId) =>
    platform.openKonvuelaOfflineDatabase(userId);

 
/// Close and release one account's local database when authentication ends.
/// This never deletes records, backups or device encryption keys.
Future<void> closeKonvuelaOfflineDatabase(String userId) =>
    platform.closeKonvuelaOfflineDatabase(userId);
