import 'package:collection/collection.dart';
import 'package:sembast/sembast.dart';

import 'local_konvuela_store.dart';

/// A server-authorized page of the user's private records, never the global
/// shared catalog. The server orders by immutable UUID and includes tombstones.
class PersonalCloudPage {
  const PersonalCloudPage({
    required this.entity,
    required this.rows,
    required this.nextCursor,
    required this.hasMore,
  });

  final String entity;
  final List<Map<String, dynamic>> rows;
  final String? nextCursor;
  final bool hasMore;

  factory PersonalCloudPage.parse(Object? result, String requestedEntity) {
    if (result is! Map ||
        result['schema_version'] != 1 ||
        result['entity'] != requestedEntity ||
        result['rows'] is! List ||
        result['has_more'] is! bool) {
      throw const FormatException('Invalid cloud page envelope');
    }
    final cursor = result['next_cursor'];
    if (cursor != null && cursor is! String) {
      throw const FormatException('Invalid cloud cursor');
    }
    final records = (result['rows'] as List).map((row) {
      if (row is! Map) {
        throw const FormatException('Invalid cloud record');
      }
      return Map<String, dynamic>.from(row);
    }).toList();
    if (records.length > 200) {
      throw const FormatException('Cloud page exceeds 200 rows');
    }
    return PersonalCloudPage(
      entity: requestedEntity,
      rows: records,
      nextCursor: cursor as String?,
      hasMore: result['has_more'] as bool,
    );
  }
}

class PersonalReplicaProgress {
  const PersonalReplicaProgress({
    required this.afterId,
    required this.complete,
  });
  final String? afterId;
  final bool complete;
}

/// Separate read-only cloud replica. This never changes the offline user's
/// editable items, collections, pending events, or the global catalog.
class PagedPersonalReplica {
  PagedPersonalReplica(LocalKonvuelaStore local)
      : _local = local,
        _db = local.internalDatabase;

  final LocalKonvuelaStore _local;
  final Database _db;
  static final _items = stringMapStoreFactory.store('personal_full_cloud_items');
  static final _collections =
      stringMapStoreFactory.store('personal_full_cloud_collections');
  static final _progress = stringMapStoreFactory.store('personal_cloud_pages');
  static final _changeProgress = stringMapStoreFactory.store('personal_change_state');

  static bool _validUuid(String id) =>
      RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
          .hasMatch(id);

  static bool _validDigest(String value) =>
      RegExp(r'^[0-9a-f]{64}$').hasMatch(value);

  static void _checkKind(String kind) {
    if (kind != 'item' && kind != 'collection') {
      throw ArgumentError.value(kind, 'kind', 'Expected item or collection');
    }
  }

  static StoreRef<String, Map<String, Object?>> _storeFor(String kind) =>
      kind == 'item' ? _items : _collections;

  Future<PersonalReplicaProgress> progress(String kind) async {
    return _local.withPrivateDatabase((_) async {
    _checkKind(kind);
    final state = await _progress.record(kind).get(_db);
    return PersonalReplicaProgress(
      afterId: state?['after_id'] as String?,
      complete: state?['complete'] == true,
    );
      });
  }

  /// Start a complete rescan after a previously completed pass. Old cached
  /// records stay visible throughout and are never erased by absence alone.
  Future<void> beginRescan(String kind) async {
    return _local.withPrivateDatabase((_) async {
    _checkKind(kind);
    await _db.transaction((txn) async {
      final changeState = await _changeProgress.record('cursor').get(txn);
      if (changeState?['active'] == true) {
        throw StateError('Full rescan disabled after incremental feed activation');
      }
      final state = await _progress.record(kind).get(txn);
      if (state != null && state['complete'] != true) {
        throw StateError('Cannot restart an unfinished scan');
      }
      await _progress.record(kind).put(txn, {
        'after_id': null,
        'complete': false,
      });
    });
      });
  }

  /// Validates a WHOLE page before applying it. Rows and resume cursor are
  /// committed together. A lost reply can therefore be replayed safely.
  Future<void> acceptPage({
    required String kind,
    required String? requestedAfterId,
    required PersonalCloudPage page,
  }) async {
    return _local.withPrivateDatabase((_) async {
    _checkKind(kind);
    if (page.entity != kind) {
      throw const FormatException('Wrong entity type in page');
    }
    if (page.hasMore && page.rows.isEmpty) {
      throw const FormatException('Empty page cannot have a successor');
    }
    if (requestedAfterId != null && !_validUuid(requestedAfterId)) {
      throw const FormatException('Malformed requested page cursor');
    }

    final normalized = <Map<String, Object?>>[];
    var previous = requestedAfterId;
    final seenAt = DateTime.now().toUtc().toIso8601String();
    for (final row in page.rows) {
      final id = row['id'];
      final title = row['title'];
      final description = row['description'];
      final revision = row['revision_token'];
      if (id is! String || !_validUuid(id) ||
          (previous != null && id.compareTo(previous) <= 0) ||
          title is! String || title.trim().isEmpty || title.length > 200 ||
          description is! String || description.length > 5000 ||
          revision is! String || !_validDigest(revision) ||
          row['entity'] != kind ||
          row['created_at'] is! String ||
          (row['deleted_at'] != null && row['deleted_at'] is! String)) {
        throw const FormatException('Invalid or unordered cloud row');
      }
      if (kind == 'item' && row['attributes'] is! Map) {
        throw const FormatException('Missing typed item attributes');
      }
      normalized.add({
        'server_id': id,
        'entity': kind,
        'title': title,
        'description': description,
        'created_at': row['created_at'],
        'deleted_at': row['deleted_at'],
        'revision_token': revision,
        'last_seen_at': seenAt,
        'read_only': true,
        if (kind == 'item') ...{
          'updated_at': row['updated_at'],
          'category_id': row['category_id'],
          'template_version_id': row['template_version_id'],
          'source_language': row['source_language'],
          'attributes': Map<String, dynamic>.from(row['attributes'] as Map),
        },
      });
      previous = id;
    }
    if (page.nextCursor != previous) {
      throw const FormatException('Cloud next cursor does not match final row');
    }

    await _db.transaction((txn) async {
      final changeState = await _changeProgress.record('cursor').get(txn);
      if (changeState?['active'] == true) {
        throw StateError('Full snapshot writes blocked during change feed');
      }
      final state = await _progress.record(kind).get(txn);
      if (state?['complete'] == true) {
        throw StateError('Completed scan needs beginRescan');
      }
      if (state?['after_id'] != requestedAfterId) {
        throw StateError('Stale cloud page; resume cursor has advanced');
      }
      final target = _storeFor(kind);
      for (final row in normalized) {
        await target.record(row['server_id']! as String).put(txn, row);
      }
      await _progress.record(kind).put(txn, {
        'after_id': page.nextCursor,
        'complete': !page.hasMore,
        'last_page_at': seenAt,
      });
    });
      });
  }

  Future<List<Map<String, dynamic>>> cachedRecords(
    String kind, {
    bool includeDeleted = false,
  }) async {
    return _local.withPrivateDatabase((_) async {
    _checkKind(kind);
    final entries = await _storeFor(kind).find(
      _db,
      finder: Finder(sortOrders: [SortOrder('server_id')]),
    );
    return entries
        .map((entry) => Map<String, dynamic>.from(entry.value))
        .where((row) => includeDeleted || row['deleted_at'] == null)
        .toList();
      });
  }

  /// A deleted remote record or divergent fields require user review.
  /// Local pending creations have no server ID and are ignored entirely.
  Future<List<Map<String, String>>> potentialConflicts(
      LocalKonvuelaStore local) async {
    return _local.withPrivateDatabase((_) async {
    final result = <Map<String, String>>[];
    for (final kind in ['item', 'collection']) {
      final cloud = await cachedRecords(kind, includeDeleted: true);
      final byId = {
        for (final row in cloud) row['server_id'] as String: row,
      };
      final localRows = kind == 'item'
          ? await local.listItems()
          : await local.listCollections();
      for (final record in localRows) {
        if (record['sync_state'] != 'synced') continue;
        final serverId = record['server_id'];
        final remote = byId[serverId];
        if (serverId is! String || remote == null) continue;
        final deleted = remote['deleted_at'] != null;
        final changed = record['title'] != remote['title'] ||
            record['description'] != remote['description'] ||
            (kind == 'item' &&
                !const DeepCollectionEquality().equals(
                  record['attributes'], remote['attributes']));
        if (deleted || changed) {
          result.add({
            'kind': kind,
            'local_id': record['id'] as String,
            'server_id': serverId,
            'reason': deleted ? 'remote_deleted' : 'remote_changed',
            'revision_token': remote['revision_token'] as String,
          });
        }
      }
    }
    return result;
      });
  }
}
