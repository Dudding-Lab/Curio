import 'package:sembast/sembast.dart';
import 'package:uuid/uuid.dart';

import 'offline_factory.dart';

/// Durable device-local private collection data, scoped to the signed-in user.
///
/// Each save and its unsent outbox event are committed in one transaction.
/// No network request is made; this store never contains the global catalog.
/// WARNING: The outbox intentionally has no automatic uploader until an
/// idempotent, authenticated server sync API is deployed and tested.
class LocalKonvuelaStore {
  LocalKonvuelaStore(this._db);

  final Database _db;
  static final _items = stringMapStoreFactory.store('personal_items');
  static final _collections = stringMapStoreFactory.store('personal_collections');
  static final _outbox = stringMapStoreFactory.store('sync_outbox');
  static final _templates = stringMapStoreFactory.store('template_snapshots');

  static Future<LocalKonvuelaStore> openForUser(String userId) async {
    if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(userId)) {
      throw ArgumentError('A signed-in user UUID is required');
    }
    return LocalKonvuelaStore(await openKonvuelaOfflineDatabase(userId));
  }

  Future<String> saveVerifiedItem({
    required String title,
    required String description,
    required String standardCode,
    required Map<String, dynamic> attributes,
  }) async {
    final cleaned = title.trim();
    if (cleaned.isEmpty || cleaned.length > 200) {
      throw ArgumentError.value(title, 'title', 'Title must be 1–200 characters');
    }
    if (description.length > 5000) {
      throw ArgumentError.value(description, 'description', 'Description exceeds 5000 characters');
    }
    final localId = const Uuid().v4();
    final timestamp = DateTime.now().toUtc().toIso8601String();
    final record = <String, Object?>{
      'id': localId,
      'title': cleaned,
      'description': description,
      'standard_code': standardCode,
      'attributes': attributes,
      'verified_at': timestamp,
      'created_at': timestamp,
      'sync_state': 'pending',
    };
    await _db.transaction((txn) async {
      await _items.record(localId).put(txn, record);
      await _outbox.record(localId).put(txn, <String, Object?>{
        'event_id': localId,
        'kind': 'verified_item_create',
        'record_id': localId,
        'payload': record,
        'state': 'pending',
        'created_at': timestamp,
        'attempts': 0,
      });
    });
    return localId;
  }

  Future<String> saveCollection({
    required String title,
    String description = '',
  }) async {
    final cleaned = title.trim();
    if (cleaned.isEmpty || cleaned.length > 200) {
      throw ArgumentError.value(title, 'title', 'Title must be 1–200 characters');
    }
    final localId = const Uuid().v4();
    final timestamp = DateTime.now().toUtc().toIso8601String();
    final record = <String, Object?>{
      'id': localId,
      'title': cleaned,
      'description': description,
      'created_at': timestamp,
      'sync_state': 'pending',
    };
    await _db.transaction((txn) async {
      await _collections.record(localId).put(txn, record);
      await _outbox.record(localId).put(txn, <String, Object?>{
        'event_id': localId,
        'kind': 'personal_collection_create',
        'record_id': localId,
        'payload': record,
        'state': 'pending',
        'created_at': timestamp,
        'attempts': 0,
      });
    });
    return localId;
  }

  Future<List<Map<String, dynamic>>> listCollections() async {
    final snapshots = await _collections.find(
      _db,
      finder: Finder(sortOrders: [SortOrder('created_at', false)]),
    );
    return snapshots.map((r) => Map<String, dynamic>.from(r.value)).toList();
  }

  Future<List<Map<String, dynamic>>> listItems() async {
    final snapshots = await _items.find(
      _db,
      finder: Finder(sortOrders: [SortOrder('created_at', false)]),
    );
    return snapshots.map((r) => Map<String, dynamic>.from(r.value)).toList();
  }

  Future<List<Map<String, dynamic>>> pendingOperations() async {
    final snapshots = await _outbox.find(
      _db,
      finder: Finder(
        filter: Filter.equals('state', 'pending'),
        sortOrders: [SortOrder('created_at')],
      ),
    );
    return snapshots.map((r) => Map<String, dynamic>.from(r.value)).toList();
  }

  /// Atomically acknowledge the remote result after the idempotent RPC
  /// returns. If the process crashes after the RPC but before this commit,
  /// the pending event can safely be retried using the same event ID.
  Future<void> acknowledgeSyncedOperation({
    required String eventId,
    required String serverId,
  }) async {
    if (!RegExp(r'^[0-9a-fA-F-]{36}

  /// Retain template definitions for offline use; no global catalog is cached.
  Future<void> cacheTemplates(List<Map<String, dynamic>> templates) async {
    await _db.transaction((txn) async {
      for (final row in templates) {
        final code = row['code'];
        if (code is! String || code.isEmpty) continue;
        await _templates.record(code).put(txn, row);
      }
    });
  }

  Future<List<Map<String, dynamic>>> cachedTemplates() async {
    final snapshots = await _templates.find(_db);
    return snapshots.map((r) => Map<String, dynamic>.from(r.value)).toList();
  }
}
).hasMatch(serverId)) {
      throw ArgumentError.value(serverId, 'serverId', 'Expected UUID');
    }
    await _db.transaction((txn) async {
      final event = await _outbox.record(eventId).get(txn);
      if (event == null) return; // Already acknowledged.
      final recordId = event['record_id'];
      final kind = event['kind'];
      if (recordId != eventId || recordId is! String) {
        throw StateError('Sync event record ID mismatch');
      }
      final target = switch (kind) {
        'verified_item_create' => _items,
        'personal_collection_create' => _collections,
        _ => throw StateError('Unknown sync event kind'),
      };
      final current = await target.record(recordId).get(txn);
      if (current == null) {
        throw StateError('Local record is missing; refusing to acknowledge');
      }
      if (current['sync_state'] == 'synced' &&
          current['server_id'] != serverId) {
        throw StateError('Local record has a different server ID');
      }
      await target.record(recordId).put(txn, {
        ...current,
        'server_id': serverId,
        'sync_state': 'synced',
        'synced_at': DateTime.now().toUtc().toIso8601String(),
      });
      await _outbox.record(eventId).delete(txn);
    });
  }

  /// Record a failed upload without deleting data or storing private errors.
  Future<void> recordSyncFailure(String eventId) async {
    await _db.transaction((txn) async {
      final event = await _outbox.record(eventId).get(txn);
      if (event == null) return;
      await _outbox.record(eventId).put(txn, {
        ...event,
        'attempts': (event['attempts'] as int? ?? 0) + 1,
        'last_attempt_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }

  /// Retain template definitions for offline use; no global catalog is cached.
  Future<void> cacheTemplates(List<Map<String, dynamic>> templates) async {
    await _db.transaction((txn) async {
      for (final row in templates) {
        final code = row['code'];
        if (code is! String || code.isEmpty) continue;
        await _templates.record(code).put(txn, row);
      }
    });
  }

  Future<List<Map<String, dynamic>>> cachedTemplates() async {
    final snapshots = await _templates.find(_db);
    return snapshots.map((r) => Map<String, dynamic>.from(r.value)).toList();
  }
}
