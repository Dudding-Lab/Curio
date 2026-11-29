import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:curio/features/konvuela/data/encrypted_local_database.dart';
import 'package:curio/features/konvuela/data/private_recovery_bundle.dart';

const _user = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _other = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const _passphrase = 'A memorable but independently chosen recovery phrase 2026!';

class _TestKeyVault implements KonvuelaKeyVault {
  final stored = <String, String>{};

  @override
  Future<String?> read(String accountId) async => stored[accountId];

  @override
  Future<void> write(String accountId, String key) async {
    stored[accountId] = key;
  }
}

void main() {
  test('encrypted recovery archive round-trips every private store without '
      'exposing personal data in the exported bytes', () async {
    final factory = newDatabaseFactoryMemory();
    final vault = _TestKeyVault();
    final db = await openEncryptedKonvuelaDatabase(
      factory: factory,
      legacyPath: 'bundle-v1',
      encryptedPath: 'bundle-v2',
      accountId: _user,
      vault: vault,
    );

    final items = stringMapStoreFactory.store('personal_items');
    final outbox = stringMapStoreFactory.store('sync_outbox');
    final cloud = stringMapStoreFactory.store('personal_full_cloud_items');
    final drafts = stringMapStoreFactory.store('personal_item_edit_drafts');
    final history = stringMapStoreFactory.store('personal_item_edit_history');
    await items.record('local-item').put(db, {
      'title': 'My secret private collection',
      'description': 'Private serial number XYZ-987-TEST',
    });
    await outbox.record('event-id').put(db, {
      'event_id': 'event-id',
      'state': 'pending',
      'attempts': 3,
      'payload': {'serial': 'XYZ-987-TEST'},
    });
    await cloud.record('remote-item').put(db, {
      'revision_token': List.filled(64, 'a').join(),
      'title': 'Private cloud snapshot',
    });
    await drafts.record('remote-item').put(db, {
      'sync_state': 'conflict',
      'description': 'Unsent local edit',
    });
    await history.record('archived').put(db, {
      'saved_draft': {'title': 'Old private version'},
    });

    final bundle = await PrivateRecoveryBundle.create(
      encryptedDatabase: db,
      accountId: _user,
      recoveryPassphrase: _passphrase,
    );
    final asText = utf8.decode(bundle);
    expect(asText, isNot(contains('XYZ-987-TEST')));
    expect(asText, isNot(contains('My secret private collection')));
    expect(asText, isNot(contains('Old private version')));
    expect(asText, isNot(contains('Unsent local edit')));
    final decoded = jsonDecode(asText) as Map;
    expect(decoded['kdf'], 'pbkdf2-hmac-sha256');
    expect(decoded['algorithm'], 'aes-256-gcm');
    expect(decoded['iterations'], PrivateRecoveryBundle.kdfIterations);

    final inspected = await PrivateRecoveryBundle.inspect(
      bytes: bundle,
      accountId: _user,
      recoveryPassphrase: _passphrase,
    );
    expect(inspected.count('personal_items'), 1);
    expect(inspected.count('sync_outbox'), 1);
    expect(inspected.count('personal_full_cloud_items'), 1);
    expect(inspected.count('personal_item_edit_drafts'), 1);
    expect(inspected.count('personal_item_edit_history'), 1);

    // The backup remains decryptable with its passphrase even when the
    // source device subsequently loses its unrelated OS-protected v2 key.
    await db.close();
    vault.stored.remove(_user);
    await expectLater(
      openEncryptedKonvuelaDatabase(
        factory: factory,
        legacyPath: 'bundle-v1',
        encryptedPath: 'bundle-v2',
        accountId: _user,
        vault: vault,
      ),
      throwsStateError,
    );
    final second = await PrivateRecoveryBundle.inspect(
      bytes: bundle,
      accountId: _user,
      recoveryPassphrase: _passphrase,
    );
    expect(second.count('sync_outbox'), 1);
    expect(await factory.databaseExists('bundle-v2'), isTrue);
  });

  test('wrong password, wrong account, and changed envelope are rejected',
      () async {
    final factory = newDatabaseFactoryMemory();
    final db = await openEncryptedKonvuelaDatabase(
      factory: factory,
      legacyPath: 'bundle-2-v1',
      encryptedPath: 'bundle-2-v2',
      accountId: _user,
      vault: _TestKeyVault(),
    );
    final bundle = await PrivateRecoveryBundle.create(
      encryptedDatabase: db,
      accountId: _user,
      recoveryPassphrase: _passphrase,
    );
    await db.close();

    await expectLater(
      PrivateRecoveryBundle.inspect(
        bytes: bundle,
        accountId: _user,
        recoveryPassphrase: 'This is a different recovery passphrase!',
      ),
      throwsFormatException,
    );
    await expectLater(
      PrivateRecoveryBundle.inspect(
        bytes: bundle,
        accountId: _other,
        recoveryPassphrase: _passphrase,
      ),
      throwsFormatException,
    );

    final envelope = Map<String, dynamic>.from(
      jsonDecode(utf8.decode(bundle)) as Map,
    );
    final bytes = base64Decode(envelope['ciphertext'] as String);
    bytes[bytes.length - 1] ^= 1;
    envelope['ciphertext'] = base64Encode(bytes);
    await expectLater(
      PrivateRecoveryBundle.inspect(
        bytes: utf8.encode(jsonEncode(envelope)),
        accountId: _user,
        recoveryPassphrase: _passphrase,
      ),
      throwsFormatException,
    );
  });

  test('unprotected legacy database cannot be silently exported as a '
      'verified v2 backup', () async {
    final factory = newDatabaseFactoryMemory();
    final legacy = await factory.openDatabase('unprotected-v1');
    await stringMapStoreFactory.store('personal_items')
        .record('local').put(legacy, {'description': 'Private'});

    await expectLater(
      PrivateRecoveryBundle.create(
        encryptedDatabase: legacy,
        accountId: _user,
        recoveryPassphrase: _passphrase,
      ),
      throwsStateError,
    );
    expect(
      (await stringMapStoreFactory.store('personal_items')
          .record('local').get(legacy))?['description'],
      'Private',
    );
    await legacy.close();
  });

  test('weak recovery passphrases are rejected before export', () async {
    final factory = newDatabaseFactoryMemory();
    final db = await openEncryptedKonvuelaDatabase(
      factory: factory,
      legacyPath: 'weak-v1',
      encryptedPath: 'weak-v2',
      accountId: _user,
      vault: _TestKeyVault(),
    );
    await expectLater(
      PrivateRecoveryBundle.create(
        encryptedDatabase: db,
        accountId: _user,
        recoveryPassphrase: '12345',
      ),
      throwsArgumentError,
    );
    await db.close();
  });
}
