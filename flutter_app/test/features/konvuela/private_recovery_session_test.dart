import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:curio/features/konvuela/data/encrypted_local_database.dart';
import 'package:curio/features/konvuela/data/private_recovery_session.dart';
import 'package:curio/features/konvuela/data/recovery_document_gateway.dart';

const user = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const other = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const pass = 'A very long independent recovery password 2026!';

class _Vault implements KonvuelaKeyVault {
  final entries = <String, String>{};
  @override
  Future<String?> read(String id) async => entries[id];
  @override
  Future<void> write(String id, String value) async { entries[id] = value; }
}

class _Documents implements RecoveryDocumentGateway {
  Uint8List? saved;
  Uint8List? selected;
  bool cancelSave = false;
  int savedCount = 0;
  @override
  Future<bool> saveEncryptedArchive(Uint8List archive) async {
    savedCount++;
    if (cancelSave) return false;
    saved = Uint8List.fromList(archive);
    return true;
  }
  @override
  Future<Uint8List?> openEncryptedArchive() async => selected;
}

void main() {
  test('picker save alone is unverified until exact file is reselected',
      () async {
    final factory = newDatabaseFactoryMemory();
    final db = await openEncryptedKonvuelaDatabase(
      factory: factory,
      legacyPath: 'ui-v1',
      encryptedPath: 'ui-v2',
      accountId: user,
      vault: _Vault(),
    );
    final store = stringMapStoreFactory.store('sync_outbox');
    await store.record('event').put(db, {
      'event_id': 'event',
      'payload': {'description': 'Private pending update'},
      'state': 'pending',
    });
    final documents = _Documents();
    var signedIn = user;
    final session = PrivateRecoverySession(
      documents: documents,
      accountIsCurrent: (id) => id == signedIn,
    );
    final checkpoint = await session.save(
      encryptedDatabase: db,
      accountId: user,
      recoveryPassphrase: pass,
    );
    expect(checkpoint, isNotNull);
    expect(documents.savedCount, 1);
    expect(await session.verifySavedFile(
      checkpoint: checkpoint!,
      recoveryPassphrase: pass,
    ), isNull); // User cancelled reselect: no verification.

    final bytes = Uint8List.fromList(documents.saved!);
    bytes[bytes.length - 3] ^= 1;
    documents.selected = bytes;
    await expectLater(
      session.verifySavedFile(checkpoint: checkpoint, recoveryPassphrase: pass),
      throwsStateError,
    );
    documents.selected = documents.saved;
    final verified = await session.verifySavedFile(
      checkpoint: checkpoint,
      recoveryPassphrase: pass,
    );
    expect(verified?.count('sync_outbox'), 1);
    expect((await store.record('event').get(db))?['state'], 'pending');

    signedIn = other;
    await expectLater(
      session.verifySavedFile(checkpoint: checkpoint, recoveryPassphrase: pass),
      throwsStateError,
    );
    await db.close();
  });

  test('cancelled save gives no proof and cannot be mistaken for a backup',
      () async {
    final db = await openEncryptedKonvuelaDatabase(
      factory: newDatabaseFactoryMemory(),
      legacyPath: 'cancel-v1',
      encryptedPath: 'cancel-v2',
      accountId: user,
      vault: _Vault(),
    );
    final docs = _Documents()..cancelSave = true;
    final session = PrivateRecoverySession(
      documents: docs,
      accountIsCurrent: (id) => id == user,
    );
    final result = await session.save(
      encryptedDatabase: db,
      accountId: user,
      recoveryPassphrase: pass,
    );
    expect(result, isNull);
    expect(docs.saved, isNull);
    await db.close();
  });

  test('per-account guard rejects overlap and releases after failure',
      () async {
    final completer = Completer<void>();
    final first = PrivateRecoverySessionGate.runExclusive(user, () async {
      await completer.future;
      return 7;
    });
    await expectLater(
      PrivateRecoverySessionGate.runExclusive(user, () async => 8),
      throwsStateError,
    );
    final independent = await PrivateRecoverySessionGate.runExclusive(
      other, () async => 9,
    );
    expect(independent, 9);
    completer.complete();
    expect(await first, 7);
    await expectLater(
      PrivateRecoverySessionGate.runExclusive(user, () async {
        throw StateError('test failure');
      }),
      throwsStateError,
    );
    expect(
      await PrivateRecoverySessionGate.runExclusive(user, () async => 10),
      10,
    );
  });
}
