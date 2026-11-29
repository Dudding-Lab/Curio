import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_io.dart';

import 'package:curio/features/konvuela/data/encrypted_local_database.dart';
import 'package:curio/features/konvuela/data/private_recovery_file_io.dart';

const _account = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _password = 'Separate strong passphrase for private backup test 2026!';

class _DiskTestVault implements KonvuelaKeyVault {
  final stored = <String, String>{};

  @override
  Future<String?> read(String accountId) async => stored[accountId];

  @override
  Future<void> write(String accountId, String key) async {
    stored[accountId] = key;
  }
}

void main() {
  test('disk database, recovery file and fresh-key restore remain encrypted',
      () async {
    final dir = await Directory.systemTemp.createTemp('konvuela-disk-restore-');
    addTearDown(() => dir.delete(recursive: true));
    final sourceV1 = path.join(dir.path, 'source-v1.db');
    final sourceV2 = path.join(dir.path, 'source-v2.db');
    final targetV1 = path.join(dir.path, 'fresh-v1.db');
    final targetV2 = path.join(dir.path, 'fresh-v2.db');
    final savedFile = path.join(dir.path, 'personal-backup.kvbackup');

    final sourceVault = _DiskTestVault();
    final source = await openEncryptedKonvuelaDatabase(
      factory: databaseFactoryIo,
      legacyPath: sourceV1,
      encryptedPath: sourceV2,
      accountId: _account,
      vault: sourceVault,
    );
    final privateItems = stringMapStoreFactory.store('personal_items');
    final outbox = stringMapStoreFactory.store('sync_outbox');
    await privateItems.record('item-local').put(source, {
      'title': 'Confidential Konvuela collection entry',
      'description': 'Unique privacy test serial 951-XYZ-772',
    });
    await outbox.record('idempotent-retry').put(source, {
      'attempts': 5,
      'event_id': 'idempotent-retry',
      'payload': {'title': 'Confidential Konvuela collection entry'},
      'state': 'pending',
    });

    await PrivateRecoveryFileIO.saveAndReadBack(
      encryptedDatabase: source,
      accountId: _account,
      recoveryPassphrase: _password,
      destinationPath: savedFile,
    );
    await source.close();
    final diskSource = await File(sourceV2).readAsString();
    expect(diskSource, isNot(contains('Confidential Konvuela')));
    expect(diskSource, isNot(contains('951-XYZ-772')));

    final targetVault = _DiskTestVault();
    final restored = await PrivateRecoveryFileIO.restoreFromFileToEmptyDevice(
      selectedFilePath: savedFile,
      accountId: _account,
      recoveryPassphrase: _password,
      factory: databaseFactoryIo,
      legacyPath: targetV1,
      encryptedPath: targetV2,
      vault: targetVault,
    );
    expect(targetVault.stored[_account], isNot(sourceVault.stored[_account]));
    expect((await outbox.record('idempotent-retry').get(restored))?['attempts'],
        5);
    expect(
        (await privateItems.record('item-local').get(restored))?['description'],
        'Unique privacy test serial 951-XYZ-772');
    await restored.close();

    final diskRestored = await File(targetV2).readAsString();
    expect(diskRestored, isNot(contains('Confidential Konvuela')));
    expect(diskRestored, isNot(contains('951-XYZ-772')));

    // Fresh OS/database process semantics: reopen from persisted disk bytes
    // with the independent target key, keeping the outbox retry identity.
    final reopened = await openEncryptedKonvuelaDatabase(
      factory: databaseFactoryIo,
      legacyPath: targetV1,
      encryptedPath: targetV2,
      accountId: _account,
      vault: targetVault,
    );
    expect((await outbox.record('idempotent-retry').get(reopened))?['event_id'],
        'idempotent-retry');
    await reopened.close();
    expect(await File(sourceV2).exists(), isTrue);
    expect(await File(targetV2).exists(), isTrue);
    expect(await File(savedFile).exists(), isTrue);
  });
}
