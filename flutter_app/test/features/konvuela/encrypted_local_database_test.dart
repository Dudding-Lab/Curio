import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:curio/features/konvuela/data/encrypted_local_database.dart';
import 'package:curio/features/konvuela/data/encrypted_sembast_codec.dart';

const _user = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _otherUser = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const _legacy = 'konvuela_test_v1';
const _encrypted = 'konvuela_test_v2';

class _FakeVault implements KonvuelaKeyVault {
  final Map<String, String> keys = {};

  @override
  Future<String?> read(String accountId) async => keys[accountId];

  @override
  Future<void> write(String accountId, String key) async {
    keys[accountId] = key;
  }
}

void main() {
  test('AES-GCM provides different nonces and authenticated, account-bound data',
      () async {
    final key = List<int>.generate(32, (index) => index);
    final codec = KonvuelaAesGcmCodec(
      keyBytes: key,
      accountId: _user,
    );
    final first = await codec.encodeAsync({
      'description': 'Private Nachricht',
      'attributes': {'serial_number': 'Secret 123'},
    });
    final second = await codec.encodeAsync({
      'description': 'Private Nachricht',
      'attributes': {'serial_number': 'Secret 123'},
    });

    expect(first, isNot(second));
    expect(first, isNot(contains('Private Nachricht')));
    expect(first, isNot(contains('Secret 123')));
    expect((await codec.decodeAsync(first) as Map)['description'],
        'Private Nachricht');

    final wrongAccount = KonvuelaAesGcmCodec(
      keyBytes: key,
      accountId: _otherUser,
    );
    await expectLater(
      wrongAccount.decodeAsync(first),
      throwsFormatException,
    );
    final raw = base64Decode(first.substring(4));
    raw[raw.length - 1] ^= 1;
    await expectLater(
      codec.decodeAsync('kv2:' + base64Encode(raw)),
      throwsFormatException,
    );
  });

  test('copy-migrates all legacy stores including outbox and edit history',
      () async {
    final factory = newDatabaseFactoryMemory();
    final vault = _FakeVault();
    final old = await factory.openDatabase(_legacy);
    final items = stringMapStoreFactory.store('personal_items');
    final outbox = stringMapStoreFactory.store('sync_outbox');
    final cloud = stringMapStoreFactory.store('personal_full_cloud_items');
    final drafts = stringMapStoreFactory.store('personal_item_edit_drafts');
    final history = stringMapStoreFactory.store('personal_item_edit_history');

    await items.record('offline-1').put(old, {
      'title': 'Privates Album',
      'description': 'Nicht für den öffentlichen Katalog',
    });
    await outbox.record('event-1').put(old, {
      'event_id': 'event-1',
      'state': 'pending',
      'attempts': 2,
      'payload': {'title': 'Privates Album'},
    });
    await cloud.record('remote-1').put(old, {
      'revision_token': 'revision',
      'description': 'Private Cloud-Kopie',
    });
    await drafts.record('remote-1').put(old, {
      'sync_state': 'conflict',
      'title': 'Meine ungesendete Fassung',
    });
    await history.record('archived-1').put(old, {
      'saved_draft': {'description': 'Archivierte private Notiz'},
    });
    await old.close();

    final encrypted = await openEncryptedKonvuelaDatabase(
      factory: factory,
      legacyPath: _legacy,
      encryptedPath: _encrypted,
      accountId: _user,
      vault: vault,
    );
    expect((await items.record('offline-1').get(encrypted))?['title'],
        'Privates Album');
    expect((await outbox.record('event-1').get(encrypted))?['attempts'], 2);
    expect((await cloud.record('remote-1').get(encrypted))?['description'],
        'Private Cloud-Kopie');
    expect((await drafts.record('remote-1').get(encrypted))?['sync_state'],
        'conflict');
    expect(
      (await history.record('archived-1').get(encrypted))?['saved_draft'],
      {'description': 'Archivierte private Notiz'},
    );
    expect(await factory.databaseExists(_legacy), isTrue);
    final savedKey = vault.keys[_user];
    expect(savedKey, isNotNull);
    expect(base64Decode(savedKey!), hasLength(32));
    await encrypted.close();

    final reopened = await openEncryptedKonvuelaDatabase(
      factory: factory,
      legacyPath: _legacy,
      encryptedPath: _encrypted,
      accountId: _user,
      vault: vault,
    );
    expect((await outbox.record('event-1').get(reopened))?['attempts'], 2);
    expect((await drafts.record('remote-1').get(reopened))?['title'],
        'Meine ungesendete Fassung');
    await reopened.close();

    // A different but syntactically valid key must never decode the old
    // authenticated records or make the database appear empty.
    vault.keys[_user] = base64Encode(List<int>.filled(32, 42));
    await expectLater(
      openEncryptedKonvuelaDatabase(
        factory: factory,
        legacyPath: _legacy,
        encryptedPath: _encrypted,
        accountId: _user,
        vault: vault,
      ),
      throwsA(isA<Exception>()),
    );
    vault.keys[_user] = savedKey;
    final restored = await openEncryptedKonvuelaDatabase(
      factory: factory,
      legacyPath: _legacy,
      encryptedPath: _encrypted,
      accountId: _user,
      vault: vault,
    );
    expect((await outbox.record('event-1').get(restored))?['attempts'], 2);
    await restored.close();
    expect(await factory.databaseExists(_legacy), isTrue);
    expect(await factory.databaseExists(_encrypted), isTrue);

    // Loss of OS-backed key must not result in silently creating a new DB.
    vault.keys.remove(_user);
    await expectLater(
      openEncryptedKonvuelaDatabase(
        factory: factory,
        legacyPath: _legacy,
        encryptedPath: _encrypted,
        accountId: _user,
        vault: vault,
      ),
      throwsStateError,
    );
    expect(await factory.databaseExists(_encrypted), isTrue);
    expect(await factory.databaseExists(_legacy), isTrue);
  });

  test('new private database is initialized with a durable completion marker',
      () async {
    final factory = newDatabaseFactoryMemory();
    final vault = _FakeVault();
    final db = await openEncryptedKonvuelaDatabase(
      factory: factory,
      legacyPath: _legacy,
      encryptedPath: _encrypted,
      accountId: _user,
      vault: vault,
    );
    await stringMapStoreFactory.store('sync_outbox').record('create-1')
        .put(db, {'payload': {'title': 'Private'}, 'state': 'pending'});
    await db.close();

    final again = await openEncryptedKonvuelaDatabase(
      factory: factory,
      legacyPath: _legacy,
      encryptedPath: _encrypted,
      accountId: _user,
      vault: vault,
    );
    expect(
      (await stringMapStoreFactory.store('sync_outbox').record('create-1')
          .get(again))?['state'],
      'pending',
    );
    await again.close();
  });

  test('a marker-less destination refuses to mask or delete legacy data',
      () async {
    final factory = newDatabaseFactoryMemory();
    final vault = _FakeVault();
    final legacy = await factory.openDatabase(_legacy);
    await stringMapStoreFactory.store('sync_outbox')
        .record('cannot-lose').put(legacy, {'state': 'pending'});
    await legacy.close();

    // Simulate process termination after the encrypted copy existed but
    // before the completion marker could be committed.
    final keyBytes = List<int>.filled(32, 7);
    await vault.write(_user, base64Encode(keyBytes));
    final partial = await factory.openDatabase(
      _encrypted,
      codec: konvuelaEncryptedSembastCodec(
        keyBytes: keyBytes,
        accountId: _user,
      ),
    );
    await stringMapStoreFactory.store('partial')
        .record('p').put(partial, {'value': 'incomplete'});
    await partial.close();

    await expectLater(
      openEncryptedKonvuelaDatabase(
        factory: factory,
        legacyPath: _legacy,
        encryptedPath: _encrypted,
        accountId: _user,
        vault: vault,
      ),
      throwsStateError,
    );
    expect(await factory.databaseExists(_legacy), isTrue);
    expect(await factory.databaseExists(_encrypted), isTrue);
  });
}
