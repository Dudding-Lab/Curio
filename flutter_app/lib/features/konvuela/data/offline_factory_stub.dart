import 'package:sembast/sembast.dart';

Future<Database> openKonvuelaOfflineDatabase(String userId) =>
    throw UnsupportedError('Offline persistence is unavailable on this platform');

Future<void> closeKonvuelaOfflineDatabase(String userId) async {
  // No persistent database exists on this unsupported platform.
}
