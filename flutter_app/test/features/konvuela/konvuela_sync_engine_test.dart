import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:curio/features/konvuela/data/konvuela_sync_engine.dart';
import 'package:curio/features/konvuela/data/local_konvuela_store.dart';

class FakeIdempotentTransport implements KonvuelaSyncTransport {
  final Map<String, String> committed = {};
  final List<String> calls = [];
  bool dropFirstReply = false;

  @override
  Future<CreateSyncAcknowledgement> sendCreate(
    Map<String, dynamic> event,
  ) async {
    final eventId = event['event_id'] as String;
    calls.add(eventId);
    final existing = committed[eventId];
    final id = existing ?? '22222222-2222-4222-8222-222222222222';
    committed[eventId] = id;
    if (dropFirstReply) {
      dropFirstReply = false;
      // The server committed; the client never received the acknowledgement.
      throw StateError('Simulated connection drop after remote commit');
    }
    return CreateSyncAcknowledgement(
      serverId: id,
      replayed: existing != null,
    );
  }
}

void main() {
  test('retry after a lost reply does not lose the pending item', () async {
    final db = await databaseFactoryMemory.openDatabase('sync-lost-reply');
    final store = LocalKonvuelaStore(db);
    final localId = await store.saveVerifiedItem(
      title: 'Mein offline erfasstes Buch',
      description: 'Persönliche Notiz',
      standardCode: 'book',
      attributes: {'author': 'Testautor'},
    );
    final remote = FakeIdempotentTransport()..dropFirstReply = true;
    final engine = KonvuelaSyncEngine(store: store, transport: remote);

    final first = await engine.flushPending();
    expect(first.synchronized, 0);
    expect(first.failed, 1);
    expect(first.remaining, 1);
    expect((await store.pendingOperations()).single['attempts'], 1);

    final second = await engine.flushPending();
    expect(second.synchronized, 1);
    expect(second.failed, 0);
    expect(second.remaining, 0);
    expect(remote.committed, hasLength(1));
    expect(remote.calls, [localId, localId]);

    final item = (await store.listItems()).single;
    expect(item['sync_state'], 'synced');
    expect(item['server_id'], remote.committed[localId]);
    expect(await store.pendingOperations(), isEmpty);
    await db.close();
  });

  test('collection acknowledgement updates its local record only', () async {
    final db = await databaseFactoryMemory.openDatabase('sync-collection');
    final store = LocalKonvuelaStore(db);
    await store.saveCollection(title: 'Sammlung');
    final engine = KonvuelaSyncEngine(
      store: store,
      transport: FakeIdempotentTransport(),
    );
    final result = await engine.flushPending();
    expect(result.synchronized, 1);
    expect(result.remaining, 0);
    expect((await store.listCollections()).single['sync_state'], 'synced');
    expect(await store.listItems(), isEmpty);
    await db.close();
  });

  test('corrupt receipt does not delete or acknowledge local data', () async {
    final db = await databaseFactoryMemory.openDatabase('sync-invalid-id');
    final store = LocalKonvuelaStore(db);
    final id = await store.saveCollection(title: 'Sicher');
    await expectLater(
      store.acknowledgeSyncedOperation(
        eventId: id,
        serverId: 'not-a-uuid',
      ),
      throwsArgumentError,
    );
    expect((await store.listCollections()).single['sync_state'], 'pending');
    expect(await store.pendingOperations(), hasLength(1));
    await db.close();
  });
}
