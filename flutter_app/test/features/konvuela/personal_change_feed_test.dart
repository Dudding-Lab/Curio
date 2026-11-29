import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:curio/features/konvuela/data/local_konvuela_store.dart';
import 'package:curio/features/konvuela/data/paged_personal_replica.dart';
import 'package:curio/features/konvuela/data/personal_change_feed.dart';

String _id(int index) =>
    '00000000-0000-4000-8000-${index.toString().padLeft(12, '0')}';

Map<String, dynamic> _event(int seq, {
  String entity = 'item',
  String operation = 'upsert',
  bool softDeleted = false,
}) {
  final id = _id(seq);
  return {
    'seq': seq.toString(),
    'entity': entity,
    'record_id': id,
    'operation': operation,
    'row': operation == 'delete'
        ? {
            'id': id,
            'entity': entity,
            'deleted_at': '2026-11-28T12:00:00Z',
            'revision_token': 'a' * 64,
          }
        : {
            'id': id,
            'entity': entity,
            'title': 'Cloud $seq',
            'description': 'Privater Datensatz $seq',
            'created_at': '2026-11-28T10:00:00Z',
            'updated_at': '2026-11-28T11:00:00Z',
            'deleted_at': softDeleted ? '2026-11-28T12:00:00Z' : null,
            'revision_token': 'a' * 64,
            if (entity == 'item') ...{
              'category_id': null,
              'template_version_id': null,
              'source_language': null,
              'attributes': {'pages': seq},
            },
          },
  };
}

Future<void> _completeBootstrap(LocalKonvuelaStore store) async {
  final replica = PagedPersonalReplica(store);
  for (final kind in ['item', 'collection']) {
    await replica.acceptPage(
      kind: kind,
      requestedAfterId: null,
      page: PersonalCloudPage(
        entity: kind,
        rows: const [],
        nextCursor: null,
        hasMore: false,
      ),
    );
  }
}

class _FakeFeed implements PersonalChangeTransport {
  _FakeFeed(this.events);

  final List<Map<String, dynamic>> events;
  final List<String> calls = [];
  bool failAfterFirst = false;
  void Function()? onFirstFetch;

  @override
  Future<PersonalChangePage> read({
    required String afterSeq,
    required String? untilSeq,
    required int limit,
  }) async {
    calls.add('$afterSeq:${untilSeq ?? 'auto'}');
    if (failAfterFirst && afterSeq != '0') {
      failAfterFirst = false;
      throw StateError('Offline after first page');
    }
    final until = untilSeq ??
        (events.isEmpty ? '0' : events.last['seq'] as String);
    final active = events.where((event) {
      final seq = BigInt.parse(event['seq'] as String);
      return seq > BigInt.parse(afterSeq) && seq <= BigInt.parse(until);
    }).take(limit + 1).toList();
    final hasMore = active.length > limit;
    final page = active.take(limit).toList();
    final next = hasMore ? page.last['seq'] as String : until;
    if (calls.length == 1) onFirstFetch?.call();
    return PersonalChangePage(
      events: page,
      nextSeq: next,
      untilSeq: until,
      hasMore: hasMore,
    );
  }
}

void main() {
  test('requires completed private snapshot before first change replay',
      () async {
    final db = await databaseFactoryMemory.openDatabase('feed-bootstrap');
    final local = LocalKonvuelaStore(db);
    final replica = PersonalChangeReplica(local);
    await expectLater(
      replica.applyWindow(
        requestedAfterSeq: '0',
        requestedUntilSeq: null,
        page: const PersonalChangePage(
          events: [],
          nextSeq: '0',
          untilSeq: '0',
          hasMore: false,
        ),
      ),
      throwsStateError,
    );
    expect((await replica.progress()).active, false);
    await db.close();
  });

  test('205 events paginate and a later event waits for the next window',
      () async {
    final db = await databaseFactoryMemory.openDatabase('feed-205');
    final local = LocalKonvuelaStore(db);
    await _completeBootstrap(local);
    final remote = _FakeFeed(
      List.generate(205, (i) => _event(i + 1)),
    )..onFirstFetch = () {
        // Created during the first request, after fixed high-water 205.
      };
    remote.onFirstFetch = () => remote.events.add(_event(206));

    final replica = PersonalChangeReplica(local);
    final engine = PersonalChangePullEngine(
      replica: replica,
      transport: remote,
      accountIsCurrent: () => true,
      pageSize: 100,
    );

    final first = await engine.poll();
    expect(first.eventsApplied, 205);
    expect(first.pages, 3);
    expect(first.cursor, '205');
    expect(await PagedPersonalReplica(local).cachedRecords('item'),
        hasLength(205));
    expect((await replica.progress()).untilSeq, isNull);

    final second = await engine.poll();
    expect(second.eventsApplied, 1);
    expect(second.cursor, '206');
    expect(await PagedPersonalReplica(local).cachedRecords('item'),
        hasLength(206));
    expect(await local.pendingOperations(), isEmpty);
    await db.close();
  });

  test('interruptions resume from committed seq without data loss', () async {
    final db = await databaseFactoryMemory.openDatabase('feed-resume');
    final local = LocalKonvuelaStore(db);
    await _completeBootstrap(local);
    final remote = _FakeFeed(List.generate(205, (i) => _event(i + 1)))
      ..failAfterFirst = true;
    final replica = PersonalChangeReplica(local);
    final engine = PersonalChangePullEngine(
      replica: replica,
      transport: remote,
      accountIsCurrent: () => true,
      pageSize: 100,
    );

    await expectLater(engine.poll(), throwsStateError);
    expect((await replica.progress()).afterSeq, '100');
    expect((await replica.progress()).untilSeq, '205');
    expect(await PagedPersonalReplica(local).cachedRecords('item'),
        hasLength(100));

    final resumed = await engine.poll();
    expect(resumed.eventsApplied, 105);
    expect(resumed.cursor, '205');
    expect(await PagedPersonalReplica(local).cachedRecords('item'),
        hasLength(205));
    await db.close();
  });

  test('hard-delete tombstone erases private cached fields but not outbox',
      () async {
    final db = await databaseFactoryMemory.openDatabase('feed-tombstone');
    final local = LocalKonvuelaStore(db);
    await local.saveVerifiedItem(
      title: 'Noch offline',
      description: 'Persönliche Notiz',
      standardCode: 'book',
      attributes: {'author': 'Test'},
    );
    await _completeBootstrap(local);
    final replica = PersonalChangeReplica(local);
    await replica.applyWindow(
      requestedAfterSeq: '0',
      requestedUntilSeq: null,
      page: PersonalChangePage(
        events: [_event(1), _event(2, operation: 'delete')],
        nextSeq: '2',
        untilSeq: '2',
        hasMore: false,
      ),
    );

    final all = await PagedPersonalReplica(local)
        .cachedRecords('item', includeDeleted: true);
    expect(all, hasLength(2));
    expect(all.last['hard_deleted'], isTrue);
    expect(all.last['title'], '');
    expect(all.last.containsKey('attributes'), isFalse);
    expect(await PagedPersonalReplica(local).cachedRecords('item'),
        hasLength(1));
    expect((await local.listItems()).single['title'], 'Noch offline');
    expect(await local.pendingOperations(), hasLength(1));
    await db.close();
  });

  test('invalid sequence never changes records or saved cursor', () async {
    final db = await databaseFactoryMemory.openDatabase('feed-sequence');
    final local = LocalKonvuelaStore(db);
    await _completeBootstrap(local);
    final replica = PersonalChangeReplica(local);
    final bad = _event(1)..['seq'] = '2';
    await expectLater(
      replica.applyWindow(
        requestedAfterSeq: '0',
        requestedUntilSeq: null,
        page: PersonalChangePage(
          events: [bad],
          nextSeq: '1',
          untilSeq: '1',
          hasMore: false,
        ),
      ),
      throwsFormatException,
    );
    expect((await replica.progress()).afterSeq, '0');
    expect(await PagedPersonalReplica(local).cachedRecords('item'), isEmpty);
    await db.close();
  });

  test('an active feed prevents stale full-scan replay', () async {
    final db = await databaseFactoryMemory.openDatabase('feed-scan-guard');
    final local = LocalKonvuelaStore(db);
    await _completeBootstrap(local);
    final replica = PersonalChangeReplica(local);
    await replica.applyWindow(
      requestedAfterSeq: '0',
      requestedUntilSeq: null,
      page: const PersonalChangePage(
        events: [],
        nextSeq: '0',
        untilSeq: '0',
        hasMore: false,
      ),
    );
    expect((await replica.progress()).active, true);
    await expectLater(
      PagedPersonalReplica(local).beginRescan('item'),
      throwsStateError,
    );
    await db.close();
  });

  test('account switch aborts without committing a returned event',
      () async {
    final db = await databaseFactoryMemory.openDatabase('feed-user-switch');
    final local = LocalKonvuelaStore(db);
    await _completeBootstrap(local);
    var authenticated = true;
    final transport = _FakeFeed([_event(1)])
      ..onFirstFetch = () => authenticated = false;
    final engine = PersonalChangePullEngine(
      replica: PersonalChangeReplica(local),
      transport: transport,
      accountIsCurrent: () => authenticated,
    );
    await expectLater(engine.poll(), throwsStateError);
    expect(await PagedPersonalReplica(local).cachedRecords('item'), isEmpty);
    expect((await PersonalChangeReplica(local).progress()).afterSeq, '0');
    await db.close();
  });
}
