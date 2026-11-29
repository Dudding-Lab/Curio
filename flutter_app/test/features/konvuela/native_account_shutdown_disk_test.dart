import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_io.dart';

import 'package:curio/features/konvuela/data/native_private_database_gate_io.dart';

const _account = 'ffffffff-ffff-4fff-8fff-ffffffffffff';

void main() {
  test('logout closes disk DB and later login preserves private outbox',
      () async {
    final root = await Directory.systemTemp.createTemp('konvuela-logout-disk-');
    addTearDown(() => root.delete(recursive: true));
    final databasePath = path.join(root.path, 'personal_v1.db');

    final beforeLogout = await NativePrivateDatabaseGate.open(
      directoryPath: root.path,
      accountId: _account,
      openDatabase: () => databaseFactoryIo.openDatabase(databasePath),
    );
    final outbox = stringMapStoreFactory.store('sync_outbox');
    final privateItems = stringMapStoreFactory.store('personal_items');
    await outbox.record('offline-uuid').put(beforeLogout, {
      'event_id': 'offline-uuid',
      'kind': 'verified_item_update',
      'state': 'pending',
      'attempts': 4,
      'payload': {'description': 'Private unsent content'},
    });
    await privateItems.record('local-uuid').put(beforeLogout, {
      'title': 'Private collection entry',
      'sync_state': 'pending',
    });

    await NativePrivateDatabaseGate.closeAccount(
      directoryPath: root.path,
      accountId: _account,
    );
    expect(await File(databasePath).exists(), isTrue);
    await expectLater(
      outbox.record('closed-write').put(beforeLogout, {'state': 'pending'}),
      throwsA(isA<Exception>()),
    );

    // A fresh app session must be able to operate on the persisted database.
    // Sembast may reuse the Dart object identity when reopening.
    final afterLogin = await NativePrivateDatabaseGate.open(
      directoryPath: root.path,
      accountId: _account,
      openDatabase: () => databaseFactoryIo.openDatabase(databasePath),
    );
    expect((await outbox.record('offline-uuid').get(afterLogin))?['attempts'], 4);
    expect((await outbox.record('offline-uuid').get(afterLogin))?['payload'],
        {'description': 'Private unsent content'});
    expect((await privateItems.record('local-uuid').get(afterLogin))?['title'],
        'Private collection entry');

    await NativePrivateDatabaseGate.closeAccount(
      directoryPath: root.path,
      accountId: _account,
    );
    // No cleanup of user records or the stable lock file on signout.
    expect(await File(databasePath).exists(), isTrue);
    expect(await File(NativePrivateDatabaseLease.lockPath(
      directoryPath: root.path,
      accountId: _account,
    )).exists(), isTrue);
  });
}
