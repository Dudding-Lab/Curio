import 'private_database_work_gate.dart';

import 'package:sembast/sembast.dart';

import 'offline_factory_stub.dart'
    if (dart.library.io) 'offline_factory_io.dart'
    if (dart.library.js_interop) 'offline_factory_web.dart' as platform;

Future<Database> openKonvuelaOfflineDatabase(String userId) =>
    platform.openKonvuelaOfflineDatabase(userId);

 
/// Close and release one account's local database when authentication ends.
/// This never deletes records, backups or device encryption keys.
Future<void> closeKonvuelaOfflineDatabase(String userId) async {
  // Fence new local writes synchronously at the start of account shutdown,
  // then wait for every accepted transaction before closing the DB handle.
  final work = PrivateDatabaseWorkRegistry.forAccount(userId);
  await work.sealAndDrain();
  await platform.closeKonvuelaOfflineDatabase(userId);
  // Close succeeded: the next login gets a fresh, unsealed operation gate.
  PrivateDatabaseWorkRegistry.retireAfterClose(userId, work);
}
