import 'package:sembast/sembast.dart';
import 'package:sembast_web/sembast_web.dart';

Future<Database> openKonvuelaOfflineDatabase(String userId) =>
    databaseFactoryWeb.openDatabase('konvuela_${userId}_v1');
