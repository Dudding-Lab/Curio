import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_io.dart';

Future<Database> openKonvuelaOfflineDatabase(String userId) async {
  final directory = await getApplicationSupportDirectory();
  // userId is sourced from authenticated Supabase Auth UUID, not user input.
  return databaseFactoryIo.openDatabase(
    p.join(directory.path, 'konvuela_${userId}_v1.db'),
  );
}
