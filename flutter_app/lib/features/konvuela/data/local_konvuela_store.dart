import 'package:sembast/sembast.dart';
import 'package:uuid/uuid.dart';

import 'offline_factory.dart';
import 'private_database_work_gate.dart';

/// Durable device-local private collection data, scoped to the signed-in user.
///
/// Each save and its unsent outbox event are committed in one transaction.
/// No network request is made; this store never contains the global catalog.
/// WARNING: The outbox intentionally has no automatic uploader until an
/// idempotent, authenticated server sync API is deployed and tested.
class LocalKonvuelaStore {
  LocalKonvuelaStore(this._db, {PrivateDatabaseWorkGate? workGate})
      : _workGate = workGate;

  final Database _db;
  final PrivateDatabaseWorkGate? _workGate;

  /// All local writes and reads initiated through this store join the same
  /// per-account shutdown fence. Tests using an isolated in-memory Database
  /// without a gate retain the previous direct access behavior.
  Future<T> withPrivateDatabase<T>(
    Future<T> Function(Database database) operation,
  ) {
    final gate = _workGate;
    return gate == null ? operation(_db) : gate.run(() => operation(_db));
  }

  Future<T> _transaction<T>(
    Future<T> Function(Transaction transaction) operation,
  ) => withPrivateDatabase((database) => database.transaction(operation));

  /// The same per-account database backs the separate read-only cloud replica.
  /// Do not use it to bypass the transactional outbox for local writes.
  Database get internalDatabase => _db;
  static final _items = stringMapStoreFactory.store('personal_items');
  static final _collections = stringMapStoreFactory.store('personal_collections');
  static final _outbox = stringMapStoreFactory.store('sync_outbox');
  static final _templates = stringMapStoreFactory.store('template_snapshots');
  // Read-only, limited cloud previews. Never merge these stores into the
  // offline user's editable personal records or pending sync outbox.
  static final _cloudItems = stringMapStoreFactory.store('cloud_item_previews');
  static final _cloudCollections =
      stringMapStoreFactory.store('cloud_collection_previews');

  static Future<LocalKonvuelaStore> openForUser(String userId) async {
    if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(userId)) {
      throw ArgumentError('A signed-in user UUID is required');
    }
    // Capture the gate BEFORE asynchronous opening. If signout starts while
    // the DB is opening, the captured gate will be sealed, never replaced.
    final gate = PrivateDatabaseWorkRegistry.forAccount(userId);
    final db = await openKonvuelaOfflineDatabase(userId);
    if (gate.isSealed) {
      throw StateError('Account changed while opening local database');
    }
    return LocalKonvuelaStore(db, workGate: gate);
  }

  Future<String> saveVerifiedItem({
    required String title,
    required String description,
    required String standardCode,
    required Map<String, dynamic> attributes,
  }) async {
    return withPrivateDatabase((_) async {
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
    await _transaction((txn) async {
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
      });
  }

  /// An unsent local create has no remote revision yet. It can be revised
  /// atomically ONLY before the first durable upload-attempt marker. Once any
  /// transmission might have happened, its event payload must be immutable.
  Future<void> reviseUnsentItem({
    required String localId,
    required String title,
    required String description,
    required Map<String, dynamic> attributes,
  }) async {
    return withPrivateDatabase((_) async {
    final cleaned = title.trim();
    if (cleaned.isEmpty || cleaned.length > 200 ||
        description.length > 5000) {
      throw ArgumentError('Invalid item title or description');
    }
    final stamp = DateTime.now().toUtc().toIso8601String();
    await _transaction((txn) async {
      final item = await _items.record(localId).get(txn);
      final event = await _outbox.record(localId).get(txn);
      if (item == null || event == null ||
          item['sync_state'] != 'pending' ||
          event['kind'] != 'verified_item_create' ||
          event['record_id'] != localId ||
          event['state'] != 'pending' ||
          event['attempts'] != 0 ||
          event['last_attempt_at'] != null) {
        throw StateError('Create event already sent or unavailable: '
            'wait for verified server synchronization before editing');
      }
      final updated = <String, Object?>{
        ...item,
        'title': cleaned,
        'description': description,
        'attributes': attributes,
        'verified_at': stamp,
      };
      await _items.record(localId).put(txn, updated);
      await _outbox.record(localId).put(txn, {
        ...event,
        'payload': updated,
      });
    });
      });
  }

  /// Mark an event BEFORE any network call. A crash after this transaction
  /// leaves an immutable payload, even when the server reply was lost.
  Future<void> markSyncAttempt(String eventId) async {
    return withPrivateDatabase((_) async {
    await _transaction((txn) async {
      final event = await _outbox.record(eventId).get(txn);
      if (event == null || event['state'] != 'pending') {
        throw StateError('Pending sync event missing');
      }
      await _outbox.record(eventId).put(txn, {
        ...event,
        'attempts': (event['attempts'] as int? ?? 0) + 1,
        'last_attempt_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
      });
  }

  Future<String> saveCollection({
    required String title,
    String description = '',
  }) async {
    return withPrivateDatabase((_) async {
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
    await _transaction((txn) async {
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
      });
  }

  Future<List<Map<String, dynamic>>> listCollections() async {
    return withPrivateDatabase((_) async {
    final snapshots = await _collections.find(
      _db,
      finder: Finder(sortOrders: [SortOrder('created_at', false)]),
    );
    return snapshots.map((r) => Map<String, dynamic>.from(r.value)).toList();
      });
  }

  Future<List<Map<String, dynamic>>> listItems() async {
    return withPrivateDatabase((_) async {
    final snapshots = await _items.find(
      _db,
      finder: Finder(sortOrders: [SortOrder('created_at', false)]),
    );
    return snapshots.map((r) => Map<String, dynamic>.from(r.value)).toList();
      });
  }

  Future<List<Map<String, dynamic>>> pendingOperations() async {
    return withPrivateDatabase((_) async {
    final snapshots = await _outbox.find(
      _db,
      finder: Finder(
        filter: Filter.equals('state', 'pending'),
        sortOrders: [SortOrder('created_at')],
      ),
    );
    return snapshots.map((r) => Map<String, dynamic>.from(r.value)).toList();
      });
  }

  /// Atomically acknowledge the remote result after the idempotent RPC
  /// returns. If the process crashes after the RPC but before this commit,
  /// the pending event can safely be retried using the same event ID.
  Future<void> acknowledgeSyncedOperation({
    required String eventId,
    required String serverId,
  }) async {
    return withPrivateDatabase((_) async {
    if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(serverId)) {
      throw ArgumentError.value(serverId, 'serverId', 'Expected UUID');
    }
    await _transaction((txn) async {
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
      });
  }

  /// Record a failed upload without deleting data or storing private errors.
  Future<void> recordSyncFailure(String eventId) async {
    return withPrivateDatabase((_) async {
    await _transaction((txn) async {
      final event = await _outbox.record(eventId).get(txn);
      if (event == null) return;
      await _outbox.record(eventId).put(txn, {
        ...event,
        'last_failure_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
      });
  }

  /// Caches the first server page of authenticated, private records only.
  /// The current RPCs return at most 100 rows with summary fields.
  ///
  /// This is explicitly NOT a complete sync: absent rows can mean truncation
  /// or deletion, so this cache never prunes entries or modifies local edits.
  Future<void> cacheCloudPreview({
    required List<Map<String, dynamic>> items,
    required List<Map<String, dynamic>> collections,
  }) async {
    return withPrivateDatabase((_) async {
    if (items.length > 100 || collections.length > 100) {
      throw const FormatException('Unexpected cloud preview page size');
    }
    final timestamp = DateTime.now().toUtc().toIso8601String();
    final preparedItems = items.map(
      (row) => _validatedCloudSummary(row, timestamp),
    ).toList();
    final preparedCollections = collections.map(
      (row) => _validatedCloudSummary(row, timestamp),
    ).toList();
    await _transaction((txn) async {
      for (final entry in preparedItems) {
        await _cloudItems.record(entry['server_id']! as String).put(txn, entry);
      }
      for (final entry in preparedCollections) {
        await _cloudCollections
            .record(entry['server_id']! as String)
            .put(txn, entry);
      }
    });
      });
  }

  static Map<String, Object?> _validatedCloudSummary(
    Map<String, dynamic> row,
    String cachedAt,
  ) {
    final id = row['id'];
    final title = row['title'];
    final description = row['description'];
    final created = row['created_at'];
    if (id is! String ||
        id.length != 36 ||
        RegExp(r'[^0-9a-fA-F-]').hasMatch(id) ||
        title is! String ||
        title.trim().isEmpty ||
        title.length > 200 ||
        (description != null &&
            (description is! String || description.length > 5000)) ||
        (created != null && created is! String)) {
      throw const FormatException('Invalid private cloud preview row');
    }
    return <String, Object?>{
      'server_id': id,
      'title': title,
      'description': description ?? '',
      'created_at': created,
      'cached_at': cachedAt,
      'read_only': true,
    };
  }

  Future<List<Map<String, dynamic>>> cachedCloudItems() async {
    return withPrivateDatabase((_) async {
    final records = await _cloudItems.find(
      _db,
      finder: Finder(sortOrders: [SortOrder('created_at', false)]),
    );
    return records.map((r) => Map<String, dynamic>.from(r.value)).toList();
      });
  }

  Future<List<Map<String, dynamic>>> cachedCloudCollections() async {
    return withPrivateDatabase((_) async {
    final records = await _cloudCollections.find(
      _db,
      finder: Finder(sortOrders: [SortOrder('created_at', false)]),
    );
    return records.map((r) => Map<String, dynamic>.from(r.value)).toList();
      });
  }

  /// Only known, already-uploaded local records are compared. Remote RPCs
  /// currently omit detailed attributes, so this detects TITLE/DESCRIPTION
  /// discrepancies, not full editing conflicts. It never overwrites data.
  Future<List<Map<String, String>>> potentialCloudConflicts() async {
    return withPrivateDatabase((_) async {
    final conflicts = <Map<String, String>>[];
    final cloudItems = await cachedCloudItems();
    final cloudCollections = await cachedCloudCollections();
    final localItems = await listItems();
    final localCollections = await listCollections();

    void compare(
      String kind,
      List<Map<String, dynamic>> local,
      List<Map<String, dynamic>> cloud,
    ) {
      final byServerId = <String, Map<String, dynamic>>{
        for (final row in cloud)
          if (row['server_id'] is String)
            row['server_id'] as String: row,
      };
      for (final row in local) {
        if (row['sync_state'] != 'synced') continue;
        final serverId = row['server_id'];
        final remote = byServerId[serverId];
        if (serverId is! String || remote == null) continue;
        if (row['title'] != remote['title'] ||
            row['description'] != remote['description']) {
          conflicts.add({
            'kind': kind,
            'local_id': row['id'] as String,
            'server_id': serverId,
            'last_seen_at': remote['cached_at'] as String? ?? '',
          });
        }
      }
    }

    compare('item', localItems, cloudItems);
    compare('collection', localCollections, cloudCollections);
    return conflicts;
      });
  }

  /// Retain template definitions for offline use; no global catalog is cached.
  Future<void> cacheTemplates(List<Map<String, dynamic>> templates) async {
    return withPrivateDatabase((_) async {
    await _transaction((txn) async {
      for (final row in templates) {
        final code = row['code'];
        if (code is! String || code.isEmpty) continue;
        await _templates.record(code).put(txn, row);
      }
    });
      });
  }

  Future<List<Map<String, dynamic>>> cachedTemplates() async {
    return withPrivateDatabase((_) async {
    final snapshots = await _templates.find(_db);
    return snapshots.map((r) => Map<String, dynamic>.from(r.value)).toList();
      });
  }
}
