import 'dart:convert';

import 'package:sembast/sembast.dart';
import 'package:uuid/uuid.dart';

import 'local_konvuela_store.dart';

/// Durable, private, offline edit queue. The read-only full cloud replica
/// supplies the original revision_token; no shared catalog data is cached.
class OfflineVerifiedItemEdits {
  OfflineVerifiedItemEdits(LocalKonvuelaStore local)
      : _local = local,
        _db = local.internalDatabase;

  final LocalKonvuelaStore _local;
  final Database _db;

  static final _cloud =
      stringMapStoreFactory.store('personal_full_cloud_items');
  static final _drafts =
      stringMapStoreFactory.store('personal_item_edit_drafts');
  static final _outbox = stringMapStoreFactory.store('sync_outbox');
  static final _history =
      stringMapStoreFactory.store('personal_item_edit_history');

  static bool _uuid(String value) =>
      RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
          .hasMatch(value);

  static bool _digest(Object? token) =>
      token is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(token);

  static String _checkFields(
    String title,
    String description,
    Map<String, dynamic> attributes,
  ) {
    final cleaned = title.trim();
    if (cleaned.isEmpty || cleaned.length > 200) {
      throw ArgumentError.value(title, 'title', 'Title must be 1–200 characters');
    }
    if (description.length > 5000) {
      throw ArgumentError.value(description, 'description', 'Description too long');
    }
    // jsonEncode fails on nonserializable data; a conservative size limit
    // prevents storing payloads that the server would definitely reject.
    if (utf8.encode(jsonEncode(attributes)).length > 24000) {
      throw ArgumentError.value(attributes, 'attributes', 'Attributes too large');
    }
    return cleaned;
  }

  Future<List<Map<String, dynamic>>> editableCloudItems() async {
    return _local.withPrivateDatabase((_) async {
    final records = await _cloud.find(
      _db, finder: Finder(sortOrders: [SortOrder('server_id')]),
    );
    return records
        .map((row) => Map<String, dynamic>.from(row.value))
        .where((row) => row['deleted_at'] == null &&
            _digest(row['revision_token']) &&
            row['attributes'] is Map)
        .toList();
      });
  }

  Future<Map<String, dynamic>?> itemForEditing(String serverId) async {
    return _local.withPrivateDatabase((_) async {
    if (!_uuid(serverId)) throw ArgumentError.value(serverId, 'serverId');
    final draft = await _drafts.record(serverId).get(_db);
    if (draft != null) return Map<String, dynamic>.from(draft);
    final cloud = await _cloud.record(serverId).get(_db);
    if (cloud == null || cloud['deleted_at'] != null ||
        !_digest(cloud['revision_token']) || cloud['attributes'] is! Map) {
      return null;
    }
    return Map<String, dynamic>.from(cloud);
      });
  }

  Future<List<Map<String, dynamic>>> localEdits() async {
    return _local.withPrivateDatabase((_) async {
    final records = await _drafts.find(
      _db, finder: Finder(sortOrders: [SortOrder('verified_at', false)]),
    );
    return records.map((r) => Map<String, dynamic>.from(r.value)).toList();
      });
  }

  Future<List<Map<String, dynamic>>> queuedEdits() async {
    return _local.withPrivateDatabase((_) async {
    final rows = await _outbox.find(_db,
        finder: Finder(
          filter: Filter.equals('kind', 'verified_item_update'),
          sortOrders: [SortOrder('created_at'), SortOrder('event_id')],
        ));
    return rows.map((r) => Map<String, dynamic>.from(r.value)).toList();
      });
  }

  /// Save is verification. Each event's payload and event_id stay immutable
  /// after creation. A second offline Save is a NEW event dependent on the
  /// previous event's eventual server revision, not a mutation of the first
  /// event (which could already have committed without its reply).
  Future<String> save({
    required String serverId,
    required String title,
    required String description,
    required Map<String, dynamic> attributes,
  }) async {
    return _local.withPrivateDatabase((_) async {
    if (!_uuid(serverId)) throw ArgumentError.value(serverId, 'serverId');
    final cleaned = _checkFields(title, description, attributes);
    final timestamp = DateTime.now().toUtc().toIso8601String();
    final eventId = const Uuid().v4();

    await _db.transaction((txn) async {
      final remote = await _cloud.record(serverId).get(txn);
      final oldDraft = await _drafts.record(serverId).get(txn);
      if (remote == null || remote['deleted_at'] != null ||
          !_digest(remote['revision_token'])) {
        throw StateError('Cloud item unavailable or deleted');
      }
      if (oldDraft?['sync_state'] == 'conflict') {
        throw StateError('Existing conflict must be reviewed before another edit');
      }
      final priorId = oldDraft?['last_event_id'] as String?;
      final allEvents = await _outbox.find(
        txn, finder: Finder(filter: Filter.equals(
          'kind', 'verified_item_update')),
      );
      final forItem = allEvents.where(
        (entry) => entry.value['record_id'] == serverId,
      );
      if (forItem.any((entry) => entry.value['state'] == 'conflict')) {
        throw StateError('Existing conflict must be reviewed');
      }
      final predecessor = priorId == null
          ? null
          : await _outbox.record(priorId).get(txn);
      if (priorId != null &&
          (predecessor == null ||
              predecessor['kind'] != 'verified_item_update' ||
              predecessor['record_id'] != serverId ||
              predecessor['state'] != 'pending')) {
        throw StateError('Saved event dependency no longer available');
      }
      if (priorId == null && forItem.isNotEmpty) {
        throw StateError('Unlinked pending edits require review');
      }
      final previousEventId = priorId;
      final baseRevision = oldDraft?['last_acked_revision_token'] ??
          remote['revision_token'];
      if (!_digest(baseRevision)) {
        throw StateError('No usable base revision');
      }
      final acceptedAttributes = jsonDecode(jsonEncode(attributes))
          as Map<String, dynamic>;
      final payload = <String, Object?>{
        'server_id': serverId,
        'title': cleaned,
        'description': description,
        'attributes': acceptedAttributes,
        // Unresolved dependent revisions are filled after the previous
        // server acknowledgement, BEFORE this event is ever uploaded.
        'expected_revision_token':
            previousEventId == null ? baseRevision : null,
      };
      await _outbox.record(eventId).put(txn, <String, Object?>{
        'event_id': eventId,
        'kind': 'verified_item_update',
        'record_id': serverId,
        'depends_on_event_id': previousEventId,
        'payload': payload,
        'state': 'pending',
        'created_at': timestamp,
        'attempts': 0,
      });
      await _drafts.record(serverId).put(txn, <String, Object?>{
        'server_id': serverId,
        'title': cleaned,
        'description': description,
        'attributes': acceptedAttributes,
        'base_revision_token':
            oldDraft?['base_revision_token'] ?? baseRevision,
        'last_acked_revision_token':
            oldDraft?['last_acked_revision_token'],
        'verified_at': timestamp,
        'last_event_id': eventId,
        'sync_state': 'pending_edit',
      });
    });
    return eventId;
      });
  }

  /// Atomic outbox acknowledgement. The succeeding saved event only gains
  /// its base revision after its predecessor has a durable server receipt.
  Future<void> acknowledge({
    required String eventId,
    required String serverId,
    required String revisionToken,
  }) async {
    return _local.withPrivateDatabase((_) async {
    if (!_uuid(eventId) || !_uuid(serverId) || !_digest(revisionToken)) {
      throw const FormatException('Invalid verified edit acknowledgement');
    }
    await _db.transaction((txn) async {
      final event = await _outbox.record(eventId).get(txn);
      if (event == null) return; // Duplicate delivery already acknowledged.
      if (event['kind'] != 'verified_item_update' ||
          event['record_id'] != serverId || event['state'] != 'pending') {
        throw StateError('Verified edit receipt does not match local event');
      }
      if (!_digest((event['payload'] as Map?)?['expected_revision_token'])) {
        throw StateError('Dependent edit has not obtained its base revision');
      }
      final draft = await _drafts.record(serverId).get(txn);
      if (draft == null) throw StateError('Verified edit draft missing');

      final entries = await _outbox.find(
        txn, finder: Finder(filter: Filter.equals(
          'depends_on_event_id', eventId)),
      );
      if (entries.length > 1) {
        throw StateError('Ambiguous successor to verified edit');
      }
      if (entries.isNotEmpty) {
        final successor = entries.single;
        final next = successor.value;
        if (next['state'] != 'pending' || next['attempts'] != 0 ||
            (next['payload'] as Map?)?['expected_revision_token'] != null) {
          throw StateError('Dependent event has already been sent or altered');
        }
        await _outbox.record(successor.key).put(txn, {
          ...next,
          'payload': {
            ...Map<String, Object?>.from(next['payload'] as Map),
            'expected_revision_token': revisionToken,
          },
        });
      }
      await _drafts.record(serverId).put(txn, {
        ...draft,
        'last_acked_revision_token': revisionToken,
        'last_event_id': entries.isEmpty ? null : draft['last_event_id'],
        'sync_state': entries.isEmpty ? 'synced' : 'pending_edit',
      });
      await _outbox.record(eventId).delete(txn);
    });
      });
  }

  /// A definite P0001 stale revision must NOT be blindly retried. Retain the
  /// complete local draft and event for comparison and manual resolution.
  Future<void> flagConflict(String eventId) async {
    return _local.withPrivateDatabase((_) async {
    await _db.transaction((txn) async {
      final event = await _outbox.record(eventId).get(txn);
      if (event == null || event['kind'] != 'verified_item_update') return;
      final serverId = event['record_id'];
      if (serverId is! String) throw StateError('Bad edit record ID');
      final draft = await _drafts.record(serverId).get(txn);
      if (draft == null) throw StateError('Edit draft is missing');
      final flaggedAt = DateTime.now().toUtc().toIso8601String();
      await _outbox.record(eventId).put(txn, {
        ...event,
        'state': 'conflict',
        'conflicted_at': flaggedAt,
      });
      await _drafts.record(serverId).put(txn, {
        ...draft,
        'sync_state': 'conflict',
        'conflicted_at': flaggedAt,
      });
    });
      });
  }

  /// Resolve ONLY an authoritative P0001 conflict (not an unconfirmed
  /// cache mismatch). Archive the local draft and its rejected/dependent
  /// events before either keeping the current cloud version or creating a
  /// brand-new saved event against the freshly reviewed cloud revision.
  ///
  /// The server's next CAS still protects against changes after this review.
  Future<void> resolveDefiniteConflict({
    required String serverId,
    required String? expectedCloudRevision,
    required bool keepLocal,
  }) async {
    return _local.withPrivateDatabase((_) async {
    if (!_uuid(serverId)) throw ArgumentError.value(serverId, 'serverId');
    if (!_digest(expectedCloudRevision)) {
      throw const FormatException('A current cloud revision is required');
    }

    await _db.transaction((txn) async {
      final draft = await _drafts.record(serverId).get(txn);
      final cloud = await _cloud.record(serverId).get(txn);
      if (draft == null || draft['sync_state'] != 'conflict' ||
          cloud == null ||
          (expectedCloudRevision != null &&
              cloud['revision_token'] != expectedCloudRevision)) {
        throw StateError('No confirmed conflict or cloud version changed');
      }
      if (keepLocal && cloud['deleted_at'] != null) {
        throw StateError('Cannot overwrite a deleted cloud item');
      }
      final flaggedAt = DateTime.tryParse(
        draft['conflicted_at']?.toString() ?? '',
      );
      final remoteSeenAt = DateTime.tryParse(
        cloud['last_seen_at']?.toString() ?? '',
      );
      // Cached cloud data from BEFORE the failed edit are not a valid
      // conflict resolution basis, regardless of the user's choice.
      if (flaggedAt == null || remoteSeenAt == null ||
          !remoteSeenAt.isAfter(flaggedAt)) {
        throw StateError('Refresh private cloud data after the conflict');
      }

      final entries = await _outbox.find(
        txn, finder: Finder(filter: Filter.equals(
          'kind', 'verified_item_update')),
      );
      final affected = entries.where(
        (entry) => entry.value['record_id'] == serverId,
      ).toList();
      if (affected.isEmpty ||
          !affected.any((entry) => entry.value['state'] == 'conflict') ||
          affected.any((entry) =>
              entry.value['state'] != 'conflict' &&
              (entry.value['state'] != 'pending' ||
                  (entry.value['attempts'] as int? ?? 0) > 0))) {
        throw StateError('A possibly committed edit cannot be discarded');
      }
      // If the downloaded revision still equals the failed precondition,
      // it is not fresh enough to base a user decision on.
      if (affected.any((entry) =>
          entry.value['state'] == 'conflict' &&
          (entry.value['payload'] as Map?)?['expected_revision_token'] ==
              expectedCloudRevision)) {
        throw StateError('Latest cloud revision has not been downloaded');
      }

      final stamp = DateTime.now().toUtc().toIso8601String();
      final archiveId = const Uuid().v4();
      // Deliberately preserve full private data locally for later recovery;
      // this history must be encrypted before public release.
      await _history.record(archiveId).put(txn, <String, Object?>{
        'id': archiveId,
        'server_id': serverId,
        'resolved_at': stamp,
        'decision': keepLocal ? 'keep_local' : 'take_cloud',
        'saved_draft': draft,
        'superseded_events': affected.map(
          (e) => Map<String, dynamic>.from(e.value),
        ).toList(),
      });
      for (final entry in affected) {
        await _outbox.record(entry.key).delete(txn);
      }
      if (!keepLocal) {
        await _drafts.record(serverId).delete(txn);
        return;
      }

      final newId = const Uuid().v4();
      final attributes =
          Map<String, dynamic>.from(draft['attributes'] as Map);
      final payload = <String, Object?>{
        'server_id': serverId,
        'title': draft['title'],
        'description': draft['description'],
        'attributes': attributes,
        'expected_revision_token': expectedCloudRevision,
      };
      await _outbox.record(newId).put(txn, <String, Object?>{
        'event_id': newId,
        'kind': 'verified_item_update',
        'record_id': serverId,
        'depends_on_event_id': null,
        'payload': payload,
        'state': 'pending',
        'attempts': 0,
        'created_at': stamp,
      });
      await _drafts.record(serverId).put(txn, {
        ...draft,
        'base_revision_token': expectedCloudRevision,
        'last_acked_revision_token': null,
        'last_event_id': newId,
        'verified_at': stamp,
        'sync_state': 'pending_edit',
      });
    });
      });
  }

  Future<List<Map<String, dynamic>>> archivedEdits() async {
    return _local.withPrivateDatabase((_) async {
    final entries = await _history.find(_db,
        finder: Finder(sortOrders: [SortOrder('resolved_at', false)]));
    return entries.map((r) => Map<String, dynamic>.from(r.value)).toList();
      });
  }

  /// A server-side delete or changed remote revision is visible as a review
  /// warning, but cannot erase a local edit or enqueue an overwrite.
  Future<List<Map<String, dynamic>>> reviewRequired() async {
    return _local.withPrivateDatabase((_) async {
    final drafts = await localEdits();
    final conflicts = <Map<String, dynamic>>[];
    for (final draft in drafts) {
      final serverId = draft['server_id'];
      if (serverId is! String) continue;
      final remote = await _cloud.record(serverId).get(_db);
      final deleted = remote?['deleted_at'] != null;
      final knownDifference = remote != null &&
          draft['sync_state'] == 'pending_edit' &&
          remote['revision_token'] != draft['base_revision_token'] &&
          remote['revision_token'] != draft['last_acked_revision_token'];
      if (draft['sync_state'] == 'conflict' || deleted || knownDifference) {
        conflicts.add({
          'server_id': serverId,
          'reason': deleted
              ? 'remote_deleted'
              : draft['sync_state'] == 'conflict'
                  ? 'stale_revision'
                  : 'possible_remote_change',
          'local': draft,
          'remote': remote,
        });
      }
    }
    return conflicts;
      });
  }
}
