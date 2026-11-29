import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:curio/features/konvuela/data/local_konvuela_store.dart';
import 'package:curio/features/konvuela/data/konvuela_sync_engine.dart';
import 'package:curio/features/konvuela/data/offline_verified_item_edits.dart';
import 'package:curio/features/konvuela/data/paged_personal_replica.dart';
import 'package:curio/features/konvuela/data/personal_change_feed.dart';
import 'package:curio/features/konvuela/data/private_database_work_gate.dart';

class _DeferredReceiptTransport implements KonvuelaSyncTransport {
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<CreateSyncAcknowledgement> sendCreate(
      Map<String, dynamic> event) async {
    entered.complete();
    await release.future;
    return const CreateSyncAcknowledgement(
      serverId: '88888888-8888-4888-8888-888888888888',
      replayed: false,
    );
  }
}

void main() {
  test('drain waits for admitted DB write; rejects all newer writes',
      () async {
    final factory = newDatabaseFactoryMemory();
    final db = await factory.openDatabase('write-drain');
    final fence = PrivateDatabaseWorkGate();
    final store = LocalKonvuelaStore(db, workGate: fence);
    final blockerStarted = Completer<void>();
    final finishBlocker = Completer<void>();
    final blocker = db.transaction((txn) async {
      blockerStarted.complete();
      await finishBlocker.future;
    });
    await blockerStarted.future;

    // This operation is admitted, but Sembast is waiting for an earlier
    // transaction and cannot commit to disk yet.
    final saving = store.saveCollection(title: 'Meine unsynchrone Sammlung');
    expect(fence.activeOperations, greaterThan(0));

    final drained = fence.sealAndDrain();
    expect(fence.isSealed, isTrue);
    var closedEarly = false;
    drained.then((_) => closedEarly = true);
    await Future<void>.delayed(Duration.zero);
    expect(closedEarly, isFalse);

    await expectLater(
      store.saveCollection(title: 'Muss gesperrt sein'),
      throwsStateError,
    );
    await expectLater(store.listItems(), throwsStateError);

    finishBlocker.complete();
    await blocker;
    await saving;
    await drained;
    expect(fence.activeOperations, 0);
    await db.close();
    final reopened = await factory.openDatabase('write-drain');
    final rows = await stringMapStoreFactory.store('sync_outbox')
        .find(reopened);
    expect(rows.length, 1);
    expect(rows.single.value['state'], 'pending');
    expect(rows.single.value['payload'], containsPair(
        'title', 'Meine unsynchrone Sammlung'));
    await reopened.close();
  });

  test('late server receipt after logout never deletes the offline outbox',
      () async {
    final factory = newDatabaseFactoryMemory();
    final db = await factory.openDatabase('logout-mid-rpc');
    final fence = PrivateDatabaseWorkGate();
    final store = LocalKonvuelaStore(db, workGate: fence);
    final localId = await store.saveVerifiedItem(
      title: 'Offline vor Abmeldung',
      description: 'Private Beschreibung',
      standardCode: '',
      attributes: const {},
    );

    final transport = _DeferredReceiptTransport();
    final pendingSync = KonvuelaSyncEngine(
      store: store,
      transport: transport,
    ).flushPending();
    await transport.entered.future;
    // The attempted event is persisted before the network request. Closing
    // can proceed because only the network Future is still unresolved.
    await fence.sealAndDrain();
    await expectLater(store.pendingOperations(), throwsStateError);

    transport.release.complete();
    // The engine may report closure as an error; it must NEVER apply a late
    // receipt to a closed local account or delete the pending event.
    await expectLater(pendingSync, throwsStateError);
    final rawEvent = await stringMapStoreFactory.store('sync_outbox')
        .record(localId).get(db);
    expect(rawEvent?['state'], 'pending');
    expect(rawEvent?['attempts'], 1);
    expect(rawEvent?['event_id'], localId);
    await db.close();

    final reopened = await factory.openDatabase('logout-mid-rpc');
    final event = await stringMapStoreFactory.store('sync_outbox')
        .record(localId).get(reopened);
    expect(event?['state'], 'pending');
    expect(event?['payload'], containsPair(
      'description', 'Private Beschreibung'));
    await reopened.close();
  });

  test('nested operation already admitted may finish after shutdown starts',
      () async {
    final gate = PrivateDatabaseWorkGate();
    final started = Completer<void>();
    final release = Completer<void>();
    var nestedFinished = false;
    final work = gate.run(() async {
      started.complete();
      await release.future;
      await gate.run(() async {
        nestedFinished = true;
      });
    });
    await started.future;
    final drained = gate.sealAndDrain();
    await expectLater(gate.run(() async => 99), throwsStateError);
    release.complete();
    await work;
    await drained;
    expect(nestedFinished, isTrue);
    expect(gate.activeOperations, 0);
  });

  test('stale detached callbacks cannot inherit completed admission',
      () async {
    final gate = PrivateDatabaseWorkGate();
    late Future<void> Function() detached;
    await gate.run(() async {
      detached = () => gate.run(() async {});
    });
    await gate.sealAndDrain();
    await expectLater(detached(), throwsStateError);
  });

  test('full replica, edit drafts and change feed use same fence',
      () async {
    final factory = newDatabaseFactoryMemory();
    final db = await factory.openDatabase('fenced-other-stores');
    final fence = PrivateDatabaseWorkGate();
    final store = LocalKonvuelaStore(db, workGate: fence);
    final edits = OfflineVerifiedItemEdits(store);
    final replica = PagedPersonalReplica(store);
    final feed = PersonalChangeReplica(store);
    await fence.sealAndDrain();
    await expectLater(edits.localEdits(), throwsStateError);
    await expectLater(replica.progress('item'), throwsStateError);
    await expectLater(feed.progress(), throwsStateError);
    await expectLater(store.pendingOperations(), throwsStateError);
    await db.close();
  });

  test('registry never silently unseals a failed close', () async {
    const account = '99999999-9999-4999-8999-999999999999';
    final gate = PrivateDatabaseWorkRegistry.forAccount(account);
    final entered = Completer<void>();
    final finish = Completer<void>();
    final running = gate.run(() async {
      entered.complete();
      await finish.future;
    });
    await entered.future;
    final closing = PrivateDatabaseWorkRegistry.sealAndDrain(account);
    expect(
      () => PrivateDatabaseWorkRegistry.retireAfterClose(account, gate),
      throwsStateError,
    );
    finish.complete();
    await running;
    await closing;
    expect(identical(PrivateDatabaseWorkRegistry.forAccount(account), gate),
        isTrue);
    await expectLater(gate.run(() async => 1), throwsStateError);
    PrivateDatabaseWorkRegistry.retireAfterClose(account, gate);
    expect(identical(PrivateDatabaseWorkRegistry.forAccount(account), gate),
        isFalse);
  });
}
