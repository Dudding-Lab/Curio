import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:curio/features/konvuela/data/cloud_preview_service.dart';
import 'package:curio/features/konvuela/data/local_konvuela_store.dart';

class FakePreviewTransport implements CloudPreviewTransport {
  FakePreviewTransport({
    required this.items,
    required this.collections,
  });

  List<Map<String, dynamic>> items;
  List<Map<String, dynamic>> collections;
  bool failItems = false;
  bool failCollections = false;
  void Function()? onItemsFetched;

  @override
  Future<List<Map<String, dynamic>>> fetchItems() async {
    if (failItems) throw StateError('Offline');
    onItemsFetched?.call();
    return items;
  }

  @override
  Future<List<Map<String, dynamic>>> fetchCollections() async {
    if (failCollections) throw StateError('Offline');
    return collections;
  }
}

Map<String, dynamic> cloudRow(String id, String title) => {
      'id': id,
      'title': title,
      'description': 'Servertext',
      'created_at': '2026-11-28T10:00:00Z',
    };

void main() {
  const cloudItemId = '11111111-1111-4111-8111-111111111111';
  const cloudCollectionId = '22222222-2222-4222-8222-222222222222';

  test('cloud preview never overwrites a pending offline item or outbox',
      () async {
    final db = await databaseFactoryMemory.openDatabase('cloud-pending-test');
    final store = LocalKonvuelaStore(db);
    await store.saveVerifiedItem(
      title: 'Nur lokal',
      description: 'Nicht hochgeladen',
      standardCode: 'book',
      attributes: {'isbn': '9783161484100'},
    );
    final transport = FakePreviewTransport(
      items: [cloudRow(cloudItemId, 'Vom Server')],
      collections: [cloudRow(cloudCollectionId, 'Cloud-Sammlung')],
    );
    final service = CloudPreviewService(
      store: store,
      transport: transport,
      accountIsCurrent: () => true,
    );
    final preview = await service.load();
    expect(preview.isFresh, isTrue);
    expect(preview.items.single['server_id'], cloudItemId);
    expect(preview.collections.single['server_id'], cloudCollectionId);
    expect((await store.listItems()).single['title'], 'Nur lokal');
    expect(await store.pendingOperations(), hasLength(1));
    await db.close();
  });

  test('a partial failure keeps the last complete cloud preview', () async {
    final db = await databaseFactoryMemory.openDatabase('cloud-partial-test');
    final store = LocalKonvuelaStore(db);
    final transport = FakePreviewTransport(
      items: [cloudRow(cloudItemId, 'Alter Stand')],
      collections: [cloudRow(cloudCollectionId, 'Sammlung')],
    );
    final service = CloudPreviewService(
      store: store,
      transport: transport,
      accountIsCurrent: () => true,
    );
    expect((await service.load()).isFresh, isTrue);
    transport.collections = [cloudRow(cloudCollectionId, 'Neuer Stand')];
    transport.failItems = true;
    final cached = await service.load();
    expect(cached.isFresh, isFalse);
    expect(cached.items.single['title'], 'Alter Stand');
    expect(cached.collections.single['title'], 'Sammlung');
    await db.close();
  });

  test('synced local title divergence is reported without replacement',
      () async {
    final db = await databaseFactoryMemory.openDatabase('cloud-conflict-test');
    final store = LocalKonvuelaStore(db);
    final localId = await store.saveVerifiedItem(
      title: 'Mein bestätigter Titel',
      description: 'Privat',
      standardCode: 'book',
      attributes: {},
    );
    await store.acknowledgeSyncedOperation(
      eventId: localId,
      serverId: cloudItemId,
    );
    final service = CloudPreviewService(
      store: store,
      transport: FakePreviewTransport(
        items: [cloudRow(cloudItemId, 'Anderer Cloud-Titel')],
        collections: [],
      ),
      accountIsCurrent: () => true,
    );
    final state = await service.load();
    expect(state.potentialConflicts, 1);
    expect((await store.listItems()).single['title'],
        'Mein bestätigter Titel');
    expect(await store.pendingOperations(), isEmpty);
    await db.close();
  });

  test('account changes block cloud cache writes and reads', () async {
    final db = await databaseFactoryMemory.openDatabase('cloud-account-test');
    final store = LocalKonvuelaStore(db);
    var authenticated = true;
    final transport = FakePreviewTransport(
      items: [cloudRow(cloudItemId, 'Unsicher')],
      collections: [],
    )..onItemsFetched = () => authenticated = false;
    final service = CloudPreviewService(
      store: store,
      transport: transport,
      accountIsCurrent: () => authenticated,
    );
    await expectLater(service.load(), throwsStateError);
    expect(await store.cachedCloudItems(), isEmpty);
    await db.close();
  });

  test('cached cloud data remains readable without network', () async {
    final db = await databaseFactoryMemory.openDatabase('cloud-offline-test');
    final store = LocalKonvuelaStore(db);
    final transport = FakePreviewTransport(
      items: [cloudRow(cloudItemId, 'Vom Server')],
      collections: [],
    );
    final service = CloudPreviewService(
      store: store,
      transport: transport,
      accountIsCurrent: () => true,
    );
    await service.load();
    transport.failCollections = true;
    final cached = await service.load();
    expect(cached.isFresh, isFalse);
    expect(cached.items.single['title'], 'Vom Server');
    await db.close();
  });
}
