import 'dart:async';

import 'package:sembast/sembast.dart';
import 'package:sembast_web/sembast_web.dart';

const _encryptedLocalEnabled =
    bool.fromEnvironment('KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED',
        defaultValue: false);

// One connection per account in this browser tab. Other tabs still have
// independent registries: a multi-tab writer lock is a release blocker.
final Map<String, Future<Database>> _opened = {};
final Map<String, Future<void>> _closing = {};
final Set<String> _quarantined = {};

Future<Database> openKonvuelaOfflineDatabase(String userId) async {
  if (_closing.containsKey(userId) || _quarantined.contains(userId)) {
    throw StateError('Private Web database is closing or unavailable');
  }
  return _opened.putIfAbsent(userId, () async {
    try {
      final legacyPath = 'konvuela_${userId}_v1';
      final encryptedPath = 'konvuela_${userId}_v2';
      if (_encryptedLocalEnabled) {
        // An origin-wide lock is required before any encrypted v2 migration.
        throw UnsupportedError(
          'Encrypted offline storage on Web requires a multi-tab migration lock',
        );
      }
      if (await databaseFactoryWeb.databaseExists(encryptedPath)) {
        throw StateError('Encrypted v2 exists; cannot reopen stale v1');
      }
      return await databaseFactoryWeb.openDatabase(legacyPath);
    } catch (_) {
      _opened.remove(userId);
      rethrow;
    }
  });
}

Future<void> closeKonvuelaOfflineDatabase(String userId) async {
  final pending = _closing[userId];
  if (pending != null) return pending;
  if (_quarantined.contains(userId)) {
    throw StateError('Web database shutdown failed; reload required');
  }
  final finished = Completer<void>();
  _closing[userId] = finished.future;
  try {
    final opening = _opened[userId];
    if (opening != null) {
      Database? db;
      try {
        db = await opening;
      } catch (_) {
        // Opening failure already removed the cached handle.
      }
      if (db != null) await db.close();
      _opened.remove(userId);
    }
    finished.complete();
  } catch (error, stack) {
    _quarantined.add(userId);
    finished.completeError(error, stack);
  } finally {
    _closing.remove(userId);
  }
  return finished.future;
}
