import 'package:sembast/sembast.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'local_konvuela_store.dart';
import 'paged_personal_replica.dart';

/// Decimal strings avoid precision loss in JavaScript's integer representation.
BigInt _sequence(String input) {
  if (!RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(input)) {
    throw const FormatException('Invalid change sequence');
  }
  return BigInt.parse(input);
}

bool _uuid(Object? value) =>
    value is String &&
    RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
        .hasMatch(value);

bool _digest(Object? value) =>
    value is String &&
    RegExp(r'^[0-9a-f]{64}$').hasMatch(value);

class PersonalChangePage {
  const PersonalChangePage({
    required this.events,
    required this.nextSeq,
    required this.untilSeq,
    required this.hasMore,
  });

  final List<Map<String, dynamic>> events;
  final String nextSeq;
  final String untilSeq;
  final bool hasMore;

  factory PersonalChangePage.parse(Object? result) {
    if (result is! Map ||
        result['schema_version'] != 1 ||
        result['events'] is! List ||
        result['next_seq'] is! String ||
        result['until_seq'] is! String ||
        result['has_more'] is! bool) {
      throw const FormatException('Invalid private change-feed envelope');
    }
    final rows = (result['events'] as List).map((entry) {
      if (entry is! Map) {
        throw const FormatException('Invalid change event');
      }
      return Map<String, dynamic>.from(entry);
    }).toList();
    if (rows.length > 200) {
      throw const FormatException('Too many private changes per page');
    }
    return PersonalChangePage(
      events: rows,
      nextSeq: result['next_seq'] as String,
      untilSeq: result['until_seq'] as String,
      hasMore: result['has_more'] as bool,
    );
  }
}

class PersonalChangeProgress {
  const PersonalChangeProgress({
    required this.afterSeq,
    required this.untilSeq,
    required this.active,
  });

  final String afterSeq;
  final String? untilSeq;
  final bool active;
}

/// Stores the authenticated user's private change feed into the SAME
/// read-only replica as the full-scan bootstrap. Never alters editable local
/// records, pending outbox operations, or the online-only global catalog.
class PersonalChangeReplica {
  PersonalChangeReplica(LocalKonvuelaStore local)
      : _local = local,
        _db = local.internalDatabase,
        _bootstrap = PagedPersonalReplica(local);

  final LocalKonvuelaStore _local;
  final Database _db;
  final PagedPersonalReplica _bootstrap;

  static final _items = stringMapStoreFactory.store('personal_full_cloud_items');
  static final _collections =
      stringMapStoreFactory.store('personal_full_cloud_collections');
  static final _state = stringMapStoreFactory.store('personal_change_state');

  Future<PersonalChangeProgress> progress() async {
    return _local.withPrivateDatabase((_) async {
    final state = await _state.record('cursor').get(_db);
    return PersonalChangeProgress(
      afterSeq: state?['after_seq'] as String? ?? '0',
      untilSeq: state?['until_seq'] as String?,
      active: state?['active'] == true,
    );
      });
  }

  Future<void> applyWindow({
    required String requestedAfterSeq,
    required String? requestedUntilSeq,
    required PersonalChangePage page,
  }) async {
    return _local.withPrivateDatabase((_) async {
    final after = _sequence(requestedAfterSeq);
    final until = _sequence(page.untilSeq);
    final next = _sequence(page.nextSeq);
    if (after > next || next > until ||
        (requestedUntilSeq != null &&
            _sequence(requestedUntilSeq) != until)) {
      throw const FormatException('Invalid private change cursor range');
    }
    if (page.hasMore && (page.events.isEmpty || next == until)) {
      throw const FormatException('Incomplete change window has no successor');
    }
    if (!page.hasMore && next != until) {
      throw const FormatException('Complete window did not advance to high water');
    }
    if (page.events.length > 200) {
      throw const FormatException('Change window exceeds page limit');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final validated = <Map<String, Object?>>[];
    var previous = after;
    for (final event in page.events) {
      final seqText = event['seq'];
      final entity = event['entity'];
      final operation = event['operation'];
      final id = event['record_id'];
      final payload = event['row'];
      if (seqText is! String ||
          (entity != 'item' && entity != 'collection') ||
          (operation != 'upsert' && operation != 'delete') ||
          !_uuid(id) ||
          payload is! Map) {
        throw const FormatException('Malformed change event');
      }
      final seq = _sequence(seqText);
      if (seq <= previous || seq > next) {
        throw const FormatException('Unordered or repeated change sequence');
      }
      if (payload['id'] != id ||
          payload['entity'] != entity ||
          !_digest(payload['revision_token']) ||
          (payload['deleted_at'] != null &&
              payload['deleted_at'] is! String)) {
        throw const FormatException('Invalid changed record identity');
      }

      final Map<String, Object?> record;
      if (operation == 'delete') {
        if (payload['deleted_at'] is! String) {
          throw const FormatException('Hard delete missing tombstone');
        }
        // Hard deletes intentionally erase all cached private field contents.
        record = {
          'server_id': id,
          'entity': entity,
          'title': '',
          'description': '',
          'created_at': null,
          'deleted_at': payload['deleted_at'],
          'revision_token': payload['revision_token'],
          'last_seen_at': now,
          'hard_deleted': true,
          'read_only': true,
        };
      } else {
        final title = payload['title'];
        final description = payload['description'];
        if (title is! String ||
            title.trim().isEmpty ||
            title.length > 200 ||
            description is! String ||
            description.length > 5000 ||
            payload['created_at'] is! String ||
            (entity == 'item' && payload['attributes'] is! Map)) {
          throw const FormatException('Invalid changed object fields');
        }
        record = {
          'server_id': id,
          'entity': entity,
          'title': title,
          'description': description,
          'created_at': payload['created_at'],
          'deleted_at': payload['deleted_at'],
          'revision_token': payload['revision_token'],
          'last_seen_at': now,
          'read_only': true,
          if (entity == 'item') ...{
            'updated_at': payload['updated_at'],
            'category_id': payload['category_id'],
            'template_version_id': payload['template_version_id'],
            'source_language': payload['source_language'],
            'attributes': Map<String, dynamic>.from(payload['attributes'] as Map),
          },
        };
      }
      validated.add({
        'entity': entity,
        'record_id': id,
        'record': record,
      });
      previous = seq;
    }
    if (page.hasMore && previous != next) {
      throw const FormatException('Continuation does not match last event');
    }

    // A full snapshot must exist before replaying from seq=0; otherwise old
    // records written before the journal was deployed could be missed.
    final items = await _bootstrap.progress('item');
    final collections = await _bootstrap.progress('collection');
    if (!items.complete || !collections.complete) {
      throw StateError('Complete private snapshot required before change feed');
    }

    await _db.transaction((txn) async {
      final current = await _state.record('cursor').get(txn);
      final savedAfter = current?['after_seq'] as String? ?? '0';
      final savedUntil = current?['until_seq'] as String?;
      if (savedAfter != requestedAfterSeq ||
          savedUntil != requestedUntilSeq) {
        throw StateError('Change cursor advanced; stale page rejected');
      }
      final itemBootstrap = await stringMapStoreFactory
          .store('personal_cloud_pages').record('item').get(txn);
      final collectionBootstrap = await stringMapStoreFactory
          .store('personal_cloud_pages').record('collection').get(txn);
      if (itemBootstrap?['complete'] != true ||
          collectionBootstrap?['complete'] != true) {
        throw StateError('Snapshot reset during change replay');
      }
      for (final change in validated) {
        final target = change['entity'] == 'item' ? _items : _collections;
        await target.record(change['record_id']! as String).put(
              txn, change['record']! as Map<String, Object?>);
      }
      await _state.record('cursor').put(txn, {
        'after_seq': page.nextSeq,
        'until_seq': page.hasMore ? page.untilSeq : null,
        'active': true,
        'last_page_at': now,
      });
    });
      });
  }
}

abstract class PersonalChangeTransport {
  Future<PersonalChangePage> read({
    required String afterSeq,
    required String? untilSeq,
    required int limit,
  });
}

class SupabasePersonalChangeTransport implements PersonalChangeTransport {
  const SupabasePersonalChangeTransport({
    required this.client,
    required this.expectedUserId,
  });

  final SupabaseClient client;
  final String expectedUserId;

  @override
  Future<PersonalChangePage> read({
    required String afterSeq,
    required String? untilSeq,
    required int limit,
  }) async {
    if (client.auth.currentUser?.id != expectedUserId) {
      throw StateError('Authenticated user changed before private feed read');
    }
    final response = await client.rpc(
      'kv_sync_read_personal_changes',
      params: {
        'p_after_seq': afterSeq,
        'p_until_seq': untilSeq,
        'p_limit': limit,
      },
    );
    if (client.auth.currentUser?.id != expectedUserId) {
      throw StateError('Authenticated user changed during private feed read');
    }
    return PersonalChangePage.parse(response);
  }
}

class ChangeFeedReport {
  const ChangeFeedReport({
    required this.eventsApplied,
    required this.pages,
    required this.cursor,
  });

  final int eventsApplied;
  final int pages;
  final String cursor;
}

/// Pull-only. No background polling or upload until the staged RPC and
/// backup/security/device tests have passed.
class PersonalChangePullEngine {
  const PersonalChangePullEngine({
    required this.replica,
    required this.transport,
    required this.accountIsCurrent,
    this.pageSize = 100,
  }) : assert(pageSize > 0 && pageSize <= 200);

  final PersonalChangeReplica replica;
  final PersonalChangeTransport transport;
  final bool Function() accountIsCurrent;
  final int pageSize;

  Future<ChangeFeedReport> poll() async {
    var pages = 0;
    var eventsApplied = 0;
    if (!accountIsCurrent()) throw StateError('Account is not current');
    var state = await replica.progress();
    while (true) {
      if (!accountIsCurrent()) throw StateError('Account changed');
      final page = await transport.read(
        afterSeq: state.afterSeq,
        untilSeq: state.untilSeq,
        limit: pageSize,
      ).timeout(const Duration(seconds: 20));
      if (!accountIsCurrent()) throw StateError('Account changed');
      await replica.applyWindow(
        requestedAfterSeq: state.afterSeq,
        requestedUntilSeq: state.untilSeq,
        page: page,
      );
      eventsApplied += page.events.length;
      pages++;
      if (!page.hasMore) break;
      state = await replica.progress();
    }
    final finalState = await replica.progress();
    return ChangeFeedReport(
      eventsApplied: eventsApplied,
      pages: pages,
      cursor: finalState.afterSeq,
    );
  }
}
