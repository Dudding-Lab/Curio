import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:curio/features/konvuela/data/local_konvuela_store.dart';

void main() {
  test('saves an offline item and one pending sync event atomically', () async {
    final db = await databaseFactoryMemory.openDatabase('offline-item-test');
    final store = LocalKonvuelaStore(db);
    final id = await store.saveVerifiedItem(
      title: 'Offline-Buch',
      description: 'Privat',
      standardCode: 'book',
      attributes: {'isbn': '9783161484100', 'author': 'Beispiel'},
    );
    final items = await store.listItems();
    final queue = await store.pendingOperations();
    expect(items, hasLength(1));
    expect(items.single['id'], id);
    expect(items.single['sync_state'], 'pending');
    expect(items.single['verified_at'], isNotNull);
    expect(queue, hasLength(1));
    expect(queue.single['record_id'], id);
    expect(queue.single['kind'], 'verified_item_create');
    await db.close();
  });

  test('stores collections offline with a separate outbox event', () async {
    final db = await databaseFactoryMemory.openDatabase('offline-collection-test');
    final store = LocalKonvuelaStore(db);
    final id = await store.saveCollection(title: 'Meine Sammlung');
    expect((await store.listCollections()).single['id'], id);
    expect((await store.pendingOperations()).single['kind'],
        'personal_collection_create');
    await db.close();
  });

  test('rejects invalid data without adding an outbox event', () async {
    final db = await databaseFactoryMemory.openDatabase('offline-validation-test');
    final store = LocalKonvuelaStore(db);
    await expectLater(
      store.saveVerifiedItem(
        title: '   ',
        description: '',
        standardCode: 'book',
        attributes: {},
      ),
      throwsArgumentError,
    );
    expect(await store.pendingOperations(), isEmpty);
    await db.close();
  });

  test('caches template schema without a global catalog copy', () async {
    final db = await databaseFactoryMemory.openDatabase('offline-template-test');
    final store = LocalKonvuelaStore(db);
    await store.cacheTemplates([
      {
        'code': 'book',
        'title': 'Buch',
        'field_schema': {'isbn': 'text'},
      },
    ]);
    expect((await store.cachedTemplates()).single['code'], 'book');
    expect(await store.pendingOperations(), isEmpty);
    await db.close();
  });
}
