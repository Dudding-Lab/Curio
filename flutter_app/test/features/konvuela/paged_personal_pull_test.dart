import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:curio/features/konvuela/data/local_konvuela_store.dart';
import 'package:curio/features/konvuela/data/paged_personal_pull.dart';
import 'package:curio/features/konvuela/data/paged_personal_replica.dart';

String testId(int n) =>
    '00000000-0000-4000-8000-' + n.toString().padLeft(12, '0');

Map<String, dynamic> testRow(
  String kind,
  int number, {
  bool deleted = false,
  String? title,
}) => {
      'id': testId(number),
      'entity': kind,
      'title': title ?? 'Eintrag $number',
      'description': 'Privat $number',
      'created_at': '2026-11-28T10:00:00Z',
      'deleted_at': deleted ? '2026-11-28T12:00:00Z' : null,
      'revision_token': List.filled(64, 'a').join(),
      if (kind == 'item') ...{
        'updated_at': '2026-11-28T11:00:00Z',
        'category_id': null,
        'template_version_id': null,
        'source_language': null,
        'attributes': {'publication_year': number},
      },
    };

class FakePagedTransport implements PersonalPageTransport {
  FakePagedTransport({
    required this.items,
    required this.collections,
  });

  final List<Map<String, dynamic>> items;
  final List<Map<String, dynamic>> collections;
  final List<String> requests = [];
  bool failAfterFirstItemPage = false;
  bool Function()? afterFetch;

  @override
  Future<PersonalCloudPage> fetchPage({
    required String kind,
    required String? afterId,
    required int limit,
  }) async {
    requests.add('$kind:${afterId ?? 'start'}');
    if (kind == 'item' &&
        afterId != null &&
        failAfterFirstItemPage) {
      failAfterFirstItemPage = false;
      throw StateError('Temporary network outage');
    }
    final records = kind == 'item' ? items : collections;
    final eligible = records
        .where((r) => afterId == null ||
            (r['id'] as String).compareTo(afterId) > 0)
        .toList();
    eligible.sort((a, b) => (a['id'] as String)
        .compareTo(b['id'] as String));
    final pageRows = eligible.take(limit).toList();
    afterFetch?.call();
    return PersonalCloudPage(
      entity: kind,
      rows: pageRows,
      nextCursor: pageRows.isEmpty ? null : pageRows.last['id'] as String,
      hasMore: eligible.length > limit,
    );
  }
}

void main() {
  test('paginates 205 private items without the former 100-row ceiling',
      () async {
    final db = await databaseFactoryMemory.openDatabase('paged-over-100');
    final store = LocalKonvuelaStore(db);
    final replica = PagedPersonalReplica(store);
    final remote = FakePagedTransport(
      items: List.generate(205, (i) => testRow('item', i + 1)),
      collections: List.generate(3, (i) => testRow('collection', i + 1)),
    );

    final report = await PagedPersonalPullEngine(
      replica: replica,
      transport: remote,
      accountIsCurrent: () => true,
      pageSize: 100,
    ).pull();

    expect(report.downloadedItems, 205);
    expect(report.downloadedCollections, 3);
    expect(report.pages, 4); // 1 collection page, 3 item pages.
    expect(await replica.cachedRecords('item'), hasLength(205));
    expect((await replica.progress('item')).complete, isTrue);
    expect((await replica.progress('collection')).complete, isTrue);
    expect(await store.pendingOperations(), isEmpty);
    await db.close();
  });

  test('recovers from a second-page failure using committed cursor',
      () async {
    final db = await databaseFactoryMemory.openDatabase('paged-retry');
    final store = LocalKonvuelaStore(db);
    final replica = PagedPersonalReplica(store);
    final remote = FakePagedTransport(
      items: List.generate(205, (i) => testRow('item', i + 1)),
      collections: [],
    )..failAfterFirstItemPage = true;
    final engine = PagedPersonalPullEngine(
      replica: replica,
      transport: remote,
      accountIsCurrent: () => true,
      pageSize: 100,
    );

    await expectLater(engine.pull(), throwsStateError);
    expect(await replica.cachedRecords('item'), hasLength(100));
    expect((await replica.progress('item')).afterId, testId(100));
    expect((await replica.progress('item')).complete, isFalse);

    final resumed = await engine.pull();
    expect(resumed.downloadedItems, 105);
    expect(await replica.cachedRecords('item'), hasLength(205));
    expect((await replica.progress('item')).complete, isTrue);
    await db.close();
  });

  test('explicit remote tombstone remains cached but hidden by default',
      () async {
    final db = await databaseFactoryMemory.openDatabase('paged-deleted');
    final store = LocalKonvuelaStore(db);
    final replica = PagedPersonalReplica(store);
    final remote = FakePagedTransport(
      items: [
        testRow('item', 1),
        testRow('item', 2, deleted: true),
      ],
      collections: [],
    );
    await PagedPersonalPullEngine(
      replica: replica,
      transport: remote,
      accountIsCurrent: () => true,
    ).pull();

    expect(await replica.cachedRecords('item'), hasLength(1));
    final all = await replica.cachedRecords('item', includeDeleted: true);
    expect(all, hasLength(2));
    expect(all.last['deleted_at'], isNotNull);
    await db.close();
  });

  test('cloud pages never overwrite unuploaded local item or outbox',
      () async {
    final db = await databaseFactoryMemory.openDatabase('paged-preserve');
    final store = LocalKonvuelaStore(db);
    final localId = await store.saveVerifiedItem(
      title: 'Offline gespeichert',
      description: 'Eigene Notiz',
      standardCode: 'book',
      attributes: {'author': 'Eine Person'},
    );
    final replica = PagedPersonalReplica(store);
    await PagedPersonalPullEngine(
      replica: replica,
      transport: FakePagedTransport(
        items: [testRow('item', 1)],
        collections: [],
      ),
      accountIsCurrent: () => true,
    ).pull();

    expect((await store.listItems()).single['id'], localId);
    expect((await store.listItems()).single['title'], 'Offline gespeichert');
    expect(await store.pendingOperations(), hasLength(1));
    expect(await replica.cachedRecords('item'), hasLength(1));
    await db.close();
  });

  test('account switch blocks a returned page before local commit',
      () async {
    final db = await databaseFactoryMemory.openDatabase('paged-switch');
    final store = LocalKonvuelaStore(db);
    final replica = PagedPersonalReplica(store);
    var loggedIn = true;
    final remote = FakePagedTransport(
      items: [testRow('item', 1)],
      collections: [],
    )..afterFetch = () => loggedIn = false;
    final engine = PagedPersonalPullEngine(
      replica: replica,
      transport: remote,
      accountIsCurrent: () => loggedIn,
    );
    await expectLater(engine.pull(), throwsStateError);
    expect(await replica.cachedRecords('item'), isEmpty);
    await db.close();
  });

  test('incorrect continuation token never advances the cursor',
      () async {
    final db = await databaseFactoryMemory.openDatabase('paged-invalid');
    final store = LocalKonvuelaStore(db);
    final replica = PagedPersonalReplica(store);
    await expectLater(
      replica.acceptPage(
        kind: 'item',
        requestedAfterId: null,
        page: PersonalCloudPage(
          entity: 'item',
          rows: [testRow('item', 1)],
          nextCursor: testId(2),
          hasMore: false,
        ),
      ),
      throwsFormatException,
    );
    expect((await replica.progress('item')).afterId, isNull);
    expect(await replica.cachedRecords('item'), isEmpty);
    await db.close();
  });

  test('remote deletion creates a review conflict, never a local deletion',
      () async {
    final db = await databaseFactoryMemory.openDatabase('paged-conflict');
    final store = LocalKonvuelaStore(db);
    final localId = await store.saveVerifiedItem(
      title: 'Buch lokal',
      description: 'Notiz',
      standardCode: 'book',
      attributes: {},
    );
    await store.acknowledgeSyncedOperation(
      eventId: localId,
      serverId: testId(1),
    );
    final replica = PagedPersonalReplica(store);
    await PagedPersonalPullEngine(
      replica: replica,
      transport: FakePagedTransport(
        items: [testRow('item', 1, deleted: true)],
        collections: [],
      ),
      accountIsCurrent: () => true,
    ).pull();

    final conflicts = await replica.potentialConflicts(store);
    expect(conflicts, hasLength(1));
    expect(conflicts.single['reason'], 'remote_deleted');
    expect((await store.listItems()).single['title'], 'Buch lokal');
    expect(await store.pendingOperations(), isEmpty);
    await db.close();
  });
}
