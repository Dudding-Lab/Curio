import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:curio/features/konvuela/data/local_konvuela_store.dart';
import 'package:curio/features/konvuela/data/local_verified_edit_store.dart';

void main() {
  test('keeps reviewed edits separate and detects newer remote revisions',
      () async {
    final db = await databaseFactoryMemory.openDatabase('verified-edit-test');
    addTearDown(db.close);
    final local = LocalKonvuelaStore(db);
    final edits = LocalVerifiedEditStore(local);
    const id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    final revision = List.filled(64, 'a').join();
    final cloud = stringMapStoreFactory.store('personal_full_cloud_items');
    await cloud.record(id).put(db, {
      'server_id': id,
      'title': 'Original',
      'revision_token': revision,
      'attributes': {'author': 'Original'},
    });
    Future<String> save(String title) => edits.save(
      serverId: id,
      expectedRevision: revision,
      title: title,
      description: 'Private note',
      attributes: {'author': 'Corrected'},
    );
    final event = await save('Edited');
    expect(await save('Edited again'), event);
    expect((await edits.pendingEdits()).single['title'], 'Edited again');
    expect((await cloud.record(id).get(db))?['title'], 'Original');
    expect(await local.pendingOperations(), isEmpty);
    expect((await edits.review(id))?['conflict'], false);

    await cloud.record(id).update(db, {
      'title': 'Other device',
      'revision_token': List.filled(64, 'b').join(),
    });
    expect((await edits.review(id))?['conflict'], true);
    await expectLater(save('Stale edit'), throwsStateError);
    expect((await edits.pendingEdits()).single['title'], 'Edited again');
    expect((await cloud.record(id).get(db))?['title'], 'Other device');
  });
}
