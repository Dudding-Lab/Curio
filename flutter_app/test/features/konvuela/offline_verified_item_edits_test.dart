import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:curio/features/konvuela/data/konvuela_sync_engine.dart';
import 'package:curio/features/konvuela/data/local_konvuela_store.dart';
import 'package:curio/features/konvuela/data/offline_verified_item_edits.dart';
import 'package:curio/features/konvuela/data/paged_personal_replica.dart';
import 'package:curio/features/konvuela/data/verified_item_edit_sync.dart';

const serverId = '11111111-1111-4111-8111-111111111111';
const oldRevision =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const firstRevision =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const secondRevision =
    'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';

Map<String, dynamic> remoteRow({
  String revision = oldRevision,
  String? deletedAt,
}) => {
  'id': serverId,
  'entity': 'item',
  'title': 'Altes Buch',
  'description': 'Alte Privatnotiz',
  'created_at': '2026-11-28T12:00:00Z',
  'updated_at': '2026-11-28T12:00:00Z',
  'deleted_at': deletedAt,
  'revision_token': revision,
  'category_id': null,
  'template_version_id': null,
  'source_language': null,
  'attributes': {'isbn': '9783161484100', 'pages': 100},
};

Future<void> cacheCloudItem(LocalKonvuelaStore store, {
  String revision = oldRevision,
  String? deletedAt,
}) async {
  final replica = PagedPersonalReplica(store);
  if ((await replica.progress('item')).complete) {
    await replica.beginRescan('item');
  }
  await replica.acceptPage(
    kind: 'item',
    requestedAfterId: null,
    page: PersonalCloudPage(
      entity: 'item',
      rows: [remoteRow(revision: revision, deletedAt: deletedAt)],
      nextCursor: serverId,
      hasMore: false,
    ),
  );
}

class FakeVerifiedEditTransport implements VerifiedItemEditTransport {
  final Map<String, VerifiedEditAck> receipts = {};
  final List<Map<String, dynamic>> sent = [];
  bool loseFirstReply = false;
  bool staleConflict = false;

  @override
  Future<VerifiedEditAck> sendEdit(Map<String, dynamic> event) async {
    final payload = Map<String, dynamic>.from(event['payload'] as Map);
    final eventId = event['event_id'] as String;
    sent.add({
      'event_id': eventId,
      'expected_revision_token': payload['expected_revision_token'],
      'title': payload['title'],
    });
    if (staleConflict) {
      throw const PostgrestException(
        message: 'Edit conflict',
        code: 'P0001',
      );
    }
    final existing = receipts[eventId];
    if (existing != null) return existing;
    final revision = receipts.isEmpty ? firstRevision : secondRevision;
    final ack = VerifiedEditAck(
      serverId: payload['server_id'] as String,
      revisionToken: revision,
      replayed: false,
    );
    receipts[eventId] = ack;
    if (loseFirstReply) {
      loseFirstReply = false;
      throw StateError('Connection dropped AFTER server committed');
    }
    return ack;
  }
}

void main() {
  test('editing a cached cloud item is offline and preserves cloud copy',
      () async {
    final db = await databaseFactoryMemory.openDatabase('verified-edit-base');
    final local = LocalKonvuelaStore(db);
    await cacheCloudItem(local);
    final edits = OfflineVerifiedItemEdits(local);
    final id = await edits.save(
      serverId: serverId,
      title: '  Mein geprüftes Buch  ',
      description: 'Private Bearbeitung',
      attributes: {'isbn': '9783161484100', 'pages': 200},
    );
    final event = (await edits.queuedEdits()).single;
    expect(event['event_id'], id);
    expect(event['kind'], 'verified_item_update');
    expect((event['payload'] as Map)['expected_revision_token'], oldRevision);
    expect((event['payload'] as Map)['title'], 'Mein geprüftes Buch');
    expect((await edits.localEdits()).single['sync_state'], 'pending_edit');
    expect((await PagedPersonalReplica(local).cachedRecords('item'))
        .single['title'], 'Altes Buch');
    expect(await local.pendingOperations(), hasLength(1));
    await db.close();
  });

  test('repeat offline Saves append immutable dependent events', () async {
    final db = await databaseFactoryMemory.openDatabase('verified-edit-chain');
    final local = LocalKonvuelaStore(db);
    await cacheCloudItem(local);
    final edits = OfflineVerifiedItemEdits(local);
    final firstId = await edits.save(
      serverId: serverId,
      title: 'Erste Fassung',
      description: 'Notiz A',
      attributes: {'pages': 1},
    );
    final secondId = await edits.save(
      serverId: serverId,
      title: 'Zweite Fassung',
      description: 'Notiz B',
      attributes: {'pages': 2},
    );
    expect(firstId, isNot(secondId));
    final before = await edits.queuedEdits();
    final first = before.firstWhere((e) => e['event_id'] == firstId);
    final second = before.firstWhere((e) => e['event_id'] == secondId);
    expect((first['payload'] as Map)['title'], 'Erste Fassung');
    expect((first['payload'] as Map)['expected_revision_token'], oldRevision);
    expect(second['depends_on_event_id'], firstId);
    expect((second['payload'] as Map)['expected_revision_token'], isNull);

    final remote = FakeVerifiedEditTransport();
    final report = await VerifiedItemEditSyncEngine(
      store: local,
      edits: edits,
      transport: remote,
    ).flushPending();
    expect(report.synchronized, 2);
    expect(report.remaining, 0);
    expect(remote.sent.map((event) => event['title']),
        ['Erste Fassung', 'Zweite Fassung']);
    expect(remote.sent.map((event) => event['expected_revision_token']),
        [oldRevision, firstRevision]);
    expect((await edits.localEdits()).single['sync_state'], 'synced');
    expect((await edits.localEdits()).single['last_acked_revision_token'],
        secondRevision);
    await db.close();
  });

  test('lost acknowledgement replays the SAME verified edit event', () async {
    final db = await databaseFactoryMemory.openDatabase('verified-edit-replay');
    final local = LocalKonvuelaStore(db);
    await cacheCloudItem(local);
    final edits = OfflineVerifiedItemEdits(local);
    final id = await edits.save(
      serverId: serverId,
      title: 'Gespeichert',
      description: '',
      attributes: {},
    );
    final remote = FakeVerifiedEditTransport()..loseFirstReply = true;
    final engine = VerifiedItemEditSyncEngine(
      store: local, edits: edits, transport: remote,
    );
    final first = await engine.flushPending();
    expect(first.synchronized, 0);
    expect(first.failed, 1);
    expect((await edits.queuedEdits()).single['attempts'], 1);

    final second = await engine.flushPending();
    expect(second.synchronized, 1);
    expect(second.remaining, 0);
    expect(remote.receipts, hasLength(1));
    expect(remote.sent.map((e) => e['event_id']), [id, id]);
    expect(remote.sent.map((e) => e['expected_revision_token']),
        [oldRevision, oldRevision]);
    expect((await edits.localEdits()).single['sync_state'], 'synced');
    await db.close();
  });

  test('stale server revision flags conflict without deleting private edits',
      () async {
    final db = await databaseFactoryMemory.openDatabase('verified-edit-conflict');
    final local = LocalKonvuelaStore(db);
    await cacheCloudItem(local);
    final edits = OfflineVerifiedItemEdits(local);
    await edits.save(
      serverId: serverId,
      title: 'Eigene Version',
      description: 'Nicht überschreiben',
      attributes: {},
    );
    final remote = FakeVerifiedEditTransport()..staleConflict = true;
    final report = await VerifiedItemEditSyncEngine(
      store: local, edits: edits, transport: remote,
    ).flushPending();
    expect(report.conflicts, 1);
    expect(report.remaining, 1);
    expect((await edits.queuedEdits()).single['state'], 'conflict');
    expect((await edits.localEdits()).single['title'], 'Eigene Version');
    expect((await edits.reviewRequired()).single['reason'], 'stale_revision');
    await expectLater(edits.save(
      serverId: serverId, title: 'Nochmals', description: '',
      attributes: {},
    ), throwsStateError);
    await db.close();
  });

  test('explicit remote tombstone never deletes an offline edit', () async {
    final db = await databaseFactoryMemory.openDatabase('verified-edit-delete');
    final local = LocalKonvuelaStore(db);
    await cacheCloudItem(local);
    final edits = OfflineVerifiedItemEdits(local);
    await edits.save(
      serverId: serverId,
      title: 'Lokal verifiziert',
      description: 'Wichtig',
      attributes: {},
    );
    await cacheCloudItem(
      local,
      revision: firstRevision,
      deletedAt: '2026-11-28T13:00:00Z',
    );
    final conflicts = await edits.reviewRequired();
    expect(conflicts.single['reason'], 'remote_deleted');
    expect((await edits.localEdits()).single['title'], 'Lokal verifiziert');
    expect(await edits.queuedEdits(), hasLength(1));
    await db.close();
  });

  test('unsent local create may be revised but sent create is immutable',
      () async {
    final db = await databaseFactoryMemory.openDatabase('verified-edit-new');
    final local = LocalKonvuelaStore(db);
    final id = await local.saveVerifiedItem(
      title: 'Frühe Fassung',
      description: '',
      standardCode: 'book',
      attributes: {'pages': 1},
    );
    await local.reviseUnsentItem(
      localId: id,
      title: 'Korrigierte Fassung',
      description: 'Privat',
      attributes: {'pages': 2},
    );
    expect((await local.listItems()).single['title'], 'Korrigierte Fassung');
    expect((await local.pendingOperations()).single['payload'],
        containsPair('title', 'Korrigierte Fassung'));
    await local.markSyncAttempt(id);
    await expectLater(
      local.reviseUnsentItem(
        localId: id, title: 'Unzulässige Mutation', description: '',
        attributes: {},
      ),
      throwsStateError,
    );
    expect((await local.pendingOperations()).single['attempts'], 1);
    expect((await local.listItems()).single['title'], 'Korrigierte Fassung');
    await db.close();
  });

  test('create transport never consumes verified edit events', () async {
    final db = await databaseFactoryMemory.openDatabase('verified-edit-isolation');
    final local = LocalKonvuelaStore(db);
    await cacheCloudItem(local);
    final edits = OfflineVerifiedItemEdits(local);
    await edits.save(
      serverId: serverId, title: 'Gesichert', description: '',
      attributes: {},
    );
    final report = await KonvuelaSyncEngine(
      store: local,
      transport: _NeverCreateTransport(),
    ).flushPending();
    expect(report.synchronized, 0);
    expect((await edits.queuedEdits()).single['state'], 'pending');
    await db.close();
  });

  test('confirmed stale conflict can preserve local version as a NEW event',
      () async {
    final db = await databaseFactoryMemory.openDatabase('edit-choice-local');
    final store = LocalKonvuelaStore(db);
    await cacheCloudItem(store);
    final edits = OfflineVerifiedItemEdits(store);
    final oldEventId = await edits.save(
      serverId: serverId, title: 'Mein gewählter Titel',
      description: 'Lokale private Fassung', attributes: {'pages': 256},
    );
    final remote = FakeVerifiedEditTransport()..staleConflict = true;
    await VerifiedItemEditSyncEngine(
      store: store, edits: edits, transport: remote,
    ).flushPending();
    await cacheCloudItem(store, revision: firstRevision);
    await edits.resolveDefiniteConflict(
      serverId: serverId,
      expectedCloudRevision: firstRevision,
      keepLocal: true,
    );
    final current = (await edits.queuedEdits()).single;
    expect(current['event_id'], isNot(oldEventId));
    expect(current['state'], 'pending');
    expect(current['depends_on_event_id'], isNull);
    expect((current['payload'] as Map)['expected_revision_token'],
        firstRevision);
    expect((current['payload'] as Map)['title'], 'Mein gewählter Titel');
    expect((await edits.localEdits()).single['sync_state'], 'pending_edit');
    final archive = (await edits.archivedEdits()).single;
    expect(archive['decision'], 'keep_local');
    expect((archive['superseded_events'] as List), hasLength(1));
    await db.close();
  });

  test('cloud choice archives local conflict instead of destroying it',
      () async {
    final db = await databaseFactoryMemory.openDatabase('edit-choice-cloud');
    final store = LocalKonvuelaStore(db);
    await cacheCloudItem(store);
    final edits = OfflineVerifiedItemEdits(store);
    await edits.save(
      serverId: serverId, title: 'Bitte aufbewahren',
      description: 'Archivierter Text', attributes: {'pages': 5},
    );
    await VerifiedItemEditSyncEngine(
      store: store, edits: edits,
      transport: FakeVerifiedEditTransport()..staleConflict = true,
    ).flushPending();
    await cacheCloudItem(store, revision: secondRevision);
    await edits.resolveDefiniteConflict(
      serverId: serverId,
      expectedCloudRevision: secondRevision,
      keepLocal: false,
    );
    expect(await edits.localEdits(), isEmpty);
    expect(await edits.queuedEdits(), isEmpty);
    final archived = (await edits.archivedEdits()).single;
    expect((archived['saved_draft'] as Map)['description'], 'Archivierter Text');
    expect((await PagedPersonalReplica(store).cachedRecords('item'))
        .single['revision_token'], secondRevision);
    await db.close();
  });

  test('possible cache mismatch cannot discard edits without server conflict',
      () async {
    final db = await databaseFactoryMemory.openDatabase('edit-choice-uncertain');
    final store = LocalKonvuelaStore(db);
    await cacheCloudItem(store);
    final edits = OfflineVerifiedItemEdits(store);
    await edits.save(
      serverId: serverId, title: 'Bewahren', description: '',
      attributes: {},
    );
    await cacheCloudItem(store, revision: firstRevision);
    await expectLater(
      edits.resolveDefiniteConflict(
        serverId: serverId,
        expectedCloudRevision: firstRevision,
        keepLocal: false,
      ),
      throwsStateError,
    );
    expect(await edits.localEdits(), hasLength(1));
    expect(await edits.queuedEdits(), hasLength(1));
    expect(await edits.archivedEdits(), isEmpty);
    await db.close();
  });

  test('definite conflict still requires a post-conflict fresh cloud copy',
      () async {
    final db = await databaseFactoryMemory.openDatabase('edit-stale-cloud');
    final store = LocalKonvuelaStore(db);
    await cacheCloudItem(store);
    final edits = OfflineVerifiedItemEdits(store);
    await edits.save(
      serverId: serverId, title: 'Lokale Variante',
      description: 'Geschützt', attributes: {},
    );
    await VerifiedItemEditSyncEngine(
      store: store, edits: edits,
      transport: FakeVerifiedEditTransport()..staleConflict = true,
    ).flushPending();

    // A cached page downloaded before the server rejection cannot be used
    // to choose either version, even with explicit user confirmation.
    await expectLater(
      edits.resolveDefiniteConflict(
        serverId: serverId,
        expectedCloudRevision: oldRevision,
        keepLocal: false,
      ),
      throwsStateError,
    );
    expect(await edits.queuedEdits(), hasLength(1));
    expect(await edits.archivedEdits(), isEmpty);
    await db.close();
  });

  test('cannot discard a possibly transmitted dependent edit', () async {
    final db = await databaseFactoryMemory.openDatabase('edit-choice-uncertain-ack');
    final store = LocalKonvuelaStore(db);
    await cacheCloudItem(store);
    final edits = OfflineVerifiedItemEdits(store);
    await edits.save(
      serverId: serverId, title: 'Erster', description: '', attributes: {},
    );
    final later = await edits.save(
      serverId: serverId, title: 'Zweiter', description: '', attributes: {},
    );
    await VerifiedItemEditSyncEngine(
      store: store, edits: edits,
      transport: FakeVerifiedEditTransport()..staleConflict = true,
    ).flushPending();
    // Deliberately simulate a possibly transmitted dependent edit. Even
    // malformed state must fail closed instead of discarding its data.
    await store.markSyncAttempt(later);
    await cacheCloudItem(store, revision: firstRevision);
    await expectLater(
      edits.resolveDefiniteConflict(
        serverId: serverId,
        expectedCloudRevision: firstRevision,
        keepLocal: true,
      ),
      throwsStateError,
    );
    expect(await edits.queuedEdits(), hasLength(2));
    expect(await edits.archivedEdits(), isEmpty);
    await db.close();
  });

}

class _NeverCreateTransport implements KonvuelaSyncTransport {
  @override
  Future<CreateSyncAcknowledgement> sendCreate(
      Map<String, dynamic> event) {
    throw StateError('Create transport must never receive update event');
  }
}
