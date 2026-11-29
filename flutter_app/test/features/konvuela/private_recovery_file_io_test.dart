import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:curio/features/konvuela/data/encrypted_local_database.dart';
import 'package:curio/features/konvuela/data/private_recovery_file_io.dart';

const _user = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _password = 'Independent and sufficiently long backup recovery phrase 2026!';

class _KeyVault implements KonvuelaKeyVault {
  final values = <String, String>{};

  @override
  Future<String?> read(String accountId) async => values[accountId];

  @override
  Future<void> write(String accountId, String key) async {
    values[accountId] = key;
  }
}

void main() {
  test('real archive file is read back and restored to fresh encrypted v2',
      () async {
    final temporary = await Directory.systemTemp
        .createTemp('konvuela-private-recovery-file-');
    addTearDown(() => temporary.delete(recursive: true));
    final filePath = '${temporary.path}/recovery.kvbackup';
    final sourceFactory = newDatabaseFactoryMemory();
    final sourceVault = _KeyVault();
    final source = await openEncryptedKonvuelaDatabase(
      factory: sourceFactory,
      legacyPath: 'source-v1',
      encryptedPath: 'source-v2',
      accountId: _user,
      vault: sourceVault,
    );
    final items = stringMapStoreFactory.store('personal_items');
    final outbox = stringMapStoreFactory.store('sync_outbox');
    final drafts = stringMapStoreFactory.store('personal_item_edit_drafts');
    final archive = stringMapStoreFactory.store('personal_item_edit_history');
    await items.record('device-item').put(source, {
      'title': 'Very private name',
      'description': 'Private description not for Konvuela catalog',
    });
    await outbox.record('event-99').put(source, {
      'event_id': 'event-99',
      'kind': 'verified_item_update',
      'attempts': 3,
      'state': 'pending',
      'payload': {'title': 'Very private name'},
    });
    await drafts.record('remote-id').put(source, {
      'sync_state': 'conflict',
      'title': 'My retained local edit',
    });
    await archive.record('prior').put(source, {
      'saved_draft': {'title': 'Private previous version'},
    });

    final inspection = await PrivateRecoveryFileIO.saveAndReadBack(
      encryptedDatabase: source,
      accountId: _user,
      recoveryPassphrase: _password,
      destinationPath: filePath,
    );
    expect(inspection.count('sync_outbox'), 1);
    expect(inspection.count('personal_item_edit_history'), 1);
    final saved = await File(filePath).readAsString();
    expect(saved, isNot(contains('Very private name')));
    expect(saved, isNot(contains('Private previous version')));
    expect(saved, isNot(contains('Private description')));
    final sourceKey = sourceVault.values[_user];
    await source.close();

    // The target is a separate simulated device. It has no old device key.
    final targetFactory = newDatabaseFactoryMemory();
    final targetVault = _KeyVault();
    final recovered = await PrivateRecoveryFileIO.restoreFromFileToEmptyDevice(
      selectedFilePath: filePath,
      accountId: _user,
      recoveryPassphrase: _password,
      factory: targetFactory,
      legacyPath: 'target-v1',
      encryptedPath: 'target-v2',
      vault: targetVault,
    );
    expect(targetVault.values[_user], isNotNull);
    expect(targetVault.values[_user], isNot(sourceKey));
    expect((await items.record('device-item').get(recovered))?['title'],
        'Very private name');
    expect((await outbox.record('event-99').get(recovered))?['attempts'], 3);
    expect((await drafts.record('remote-id').get(recovered))?['sync_state'],
        'conflict');
    expect((await archive.record('prior').get(recovered))?['saved_draft'],
        {'title': 'Private previous version'});
    await recovered.close();

    // Reopening v2 uses the target device's brand-new protected key.
    final reopened = await openEncryptedKonvuelaDatabase(
      factory: targetFactory,
      legacyPath: 'target-v1',
      encryptedPath: 'target-v2',
      accountId: _user,
      vault: targetVault,
    );
    expect((await outbox.record('event-99').get(reopened))?['event_id'],
        'event-99');
    await reopened.close();
    expect(await targetFactory.databaseExists('target-v1'), isFalse);
    expect(await targetFactory.databaseExists('target-v2'), isTrue);
  });

  test('archive file writer never overwrites an existing user file',
      () async {
    final temporary = await Directory.systemTemp
        .createTemp('konvuela-recovery-existing-');
    addTearDown(() => temporary.delete(recursive: true));
    final filePath = '${temporary.path}/existing.kvbackup';
    await File(filePath).writeAsString('do not overwrite');
    final source = await openEncryptedKonvuelaDatabase(
      factory: newDatabaseFactoryMemory(),
      legacyPath: 'source-v1',
      encryptedPath: 'source-v2',
      accountId: _user,
      vault: _KeyVault(),
    );
    await expectLater(
      PrivateRecoveryFileIO.saveAndReadBack(
        encryptedDatabase: source,
        accountId: _user,
        recoveryPassphrase: _password,
        destinationPath: filePath,
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(await File(filePath).readAsString(), 'do not overwrite');
    await source.close();
  });

  test('occupied destination is refused without touching old local data',
      () async {
    final temporary = await Directory.systemTemp
        .createTemp('konvuela-recovery-occupied-');
    addTearDown(() => temporary.delete(recursive: true));
    final filePath = '${temporary.path}/source.kvbackup';
    final original = await openEncryptedKonvuelaDatabase(
      factory: newDatabaseFactoryMemory(),
      legacyPath: 'origin-v1',
      encryptedPath: 'origin-v2',
      accountId: _user,
      vault: _KeyVault(),
    );
    await PrivateRecoveryFileIO.saveAndReadBack(
      encryptedDatabase: original,
      accountId: _user,
      recoveryPassphrase: _password,
      destinationPath: filePath,
    );
    await original.close();
    final targetFactory = newDatabaseFactoryMemory();
    final old = await targetFactory.openDatabase('target-v1');
    final oldStore = stringMapStoreFactory.store('sync_outbox');
    await oldStore.record('unsent').put(old, {
      'attempts': 8,
      'payload': {'note': 'must never be replaced'},
    });
    await old.close();
    final vault = _KeyVault();
    await expectLater(
      PrivateRecoveryFileIO.restoreFromFileToEmptyDevice(
        selectedFilePath: filePath,
        accountId: _user,
        recoveryPassphrase: _password,
        factory: targetFactory,
        legacyPath: 'target-v1',
        encryptedPath: 'target-v2',
        vault: vault,
      ),
      throwsStateError,
    );
    expect(vault.values, isEmpty);
    expect(await targetFactory.databaseExists('target-v2'), isFalse);
    final stillThere = await targetFactory.openDatabase('target-v1');
    expect((await oldStore.record('unsent').get(stillThere))?['attempts'], 8);
    await stillThere.close();
  });

  test('incorrect passphrase and damaged file cannot create recovery target',
      () async {
    final temporary = await Directory.systemTemp
        .createTemp('konvuela-recovery-damage-');
    addTearDown(() => temporary.delete(recursive: true));
    final filePath = '${temporary.path}/source.kvbackup';
    final source = await openEncryptedKonvuelaDatabase(
      factory: newDatabaseFactoryMemory(),
      legacyPath: 'origin-v1',
      encryptedPath: 'origin-v2',
      accountId: _user,
      vault: _KeyVault(),
    );
    await PrivateRecoveryFileIO.saveAndReadBack(
      encryptedDatabase: source,
      accountId: _user,
      recoveryPassphrase: _password,
      destinationPath: filePath,
    );
    await source.close();

    final targetFactory = newDatabaseFactoryMemory();
    final vault = _KeyVault();
    Future<void> mustFail(String passphrase) async {
      await expectLater(
        PrivateRecoveryFileIO.restoreFromFileToEmptyDevice(
          selectedFilePath: filePath,
          accountId: _user,
          recoveryPassphrase: passphrase,
          factory: targetFactory,
          legacyPath: 'target-v1',
          encryptedPath: 'target-v2',
          vault: vault,
        ),
        throwsFormatException,
      );
      expect(vault.values, isEmpty);
      expect(await targetFactory.databaseExists('target-v2'), isFalse);
    }

    await mustFail('An entirely different passphrase and password!!!');
    final payload = Map<String, dynamic>.from(
      jsonDecode(await File(filePath).readAsString()) as Map,
    );
    final corrupted = base64Decode(payload['ciphertext'] as String);
    corrupted[corrupted.length - 1] ^= 1;
    payload['ciphertext'] = base64Encode(corrupted);
    await File(filePath).writeAsString(jsonEncode(payload));
    await mustFail(_password);
  });
}
