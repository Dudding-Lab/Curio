import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:curio/features/konvuela/data/native_private_database_gate_io.dart';

const _a = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _b = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const _c = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const _d = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';

void main() {
  test('OS lock refuses another PROCESS and releases when handle closes',
      () async {
    final root = await Directory.systemTemp.createTemp('konvuela-os-lock-');
    addTearDown(() => root.delete(recursive: true));
    final probe = File('${root.path}/lock_probe.dart');
    await probe.writeAsString('''
import 'dart:io';

Future<void> main(List<String> args) async {
  final file = await File(args.single).open(mode: FileMode.append);
  try {
    await file.lock(FileLock.exclusive);
    stdout.write('acquired');
    await file.unlock();
  } on FileSystemException {
    stdout.write('blocked');
  } finally {
    await file.close();
  }
}
''');
    final filename = NativePrivateDatabaseLease.lockPath(
      directoryPath: root.path,
      accountId: _a,
    );
    final lock = await NativePrivateDatabaseLease.acquire(
      directoryPath: root.path,
      accountId: _a,
    );

    Future<String> tryOtherProcess() async {
      // Flutter tests can run under flutter_tester rather than the Dart
      // command-line runtime. Spawn the SDK's dart CLI explicitly.
      final flutterRoot = Platform.environment['FLUTTER_ROOT'];
      final dartExecutable = flutterRoot == null
          ? 'dart'
          : '$flutterRoot/bin/cache/dart-sdk/bin/dart';
      final result = await Process.run(
        dartExecutable,
        [probe.path, filename],
        workingDirectory: root.path,
      );
      expect(result.exitCode, 0, reason: result.stderr.toString());
      return result.stdout.toString();
    }

    expect(await tryOtherProcess(), 'blocked');
    await lock.release();
    expect(await tryOtherProcess(), 'acquired');
    // Never delete the access.lock inode to "unlock" an account.
    expect(await File(filename).exists(), isTrue);
  });

  test('one isolate reuses same live Database and refuses restore',
      () async {
    final root = await Directory.systemTemp.createTemp('konvuela-db-owner-');
    addTearDown(() => root.delete(recursive: true));
    final factory = newDatabaseFactoryMemory();
    var openCount = 0;
    final first = await NativePrivateDatabaseGate.open(
      directoryPath: root.path,
      accountId: _b,
      openDatabase: () async {
        openCount++;
        return factory.openDatabase('private-b');
      },
    );
    final second = await NativePrivateDatabaseGate.open(
      directoryPath: root.path,
      accountId: _b,
      openDatabase: () async {
        openCount++;
        return factory.openDatabase('private-b-should-not-open');
      },
    );
    expect(identical(first, second), isTrue);
    expect(openCount, 1);

    await expectLater(
      NativePrivateDatabaseGate.restoreOnEmptyAccount<void>(
        directoryPath: root.path,
        accountId: _b,
        restore: () async {
          fail('existing database must never be overwritten');
        },
      ),
      throwsStateError,
    );
    await NativePrivateDatabaseGate.closeAccount(
      directoryPath: root.path,
      accountId: _b,
    );

    // The closed handle cannot serve private writes before re-login.
    await expectLater(
      stringMapStoreFactory.store('sync_outbox')
          .record('closed-rejected').put(first, {'state': 'pending'}),
      throwsA(isA<Exception>()),
    );

    // Sembast may re-open the same Dart object: operational state and
    // preserved records matter, not referential identity.
    final third = await NativePrivateDatabaseGate.open(
      directoryPath: root.path,
      accountId: _b,
      openDatabase: () async {
        openCount++;
        return factory.openDatabase('private-b');
      },
    );
    expect(openCount, 2);
    await stringMapStoreFactory.store('sync_outbox')
        .record('after-login').put(third, {'state': 'pending'});
    expect((await stringMapStoreFactory.store('sync_outbox')
        .record('after-login').get(third))?['state'], 'pending');
    await NativePrivateDatabaseGate.closeAccount(
      directoryPath: root.path,
      accountId: _b,
    );
    expect(await File(NativePrivateDatabaseLease.lockPath(
      directoryPath: root.path,
      accountId: _b,
    )).exists(), isTrue);
  });

  test('restore reservation refuses overlapping opens until it completes',
      () async {
    final root = await Directory.systemTemp.createTemp('konvuela-restoring-');
    addTearDown(() => root.delete(recursive: true));
    final entered = Completer<void>();
    final release = Completer<void>();

    final restoring = NativePrivateDatabaseGate.restoreOnEmptyAccount<void>(
      directoryPath: root.path,
      accountId: _c,
      restore: () async {
        entered.complete();
        await release.future;
      },
    );
    await entered.future;
    await expectLater(
      NativePrivateDatabaseGate.open(
        directoryPath: root.path,
        accountId: _c,
        openDatabase: () =>
            newDatabaseFactoryMemory().openDatabase('never-open'),
      ),
      throwsStateError,
    );
    await expectLater(
      NativePrivateDatabaseGate.restoreOnEmptyAccount<void>(
        directoryPath: root.path,
        accountId: _c,
        restore: () async => fail('second restore must never enter'),
      ),
      throwsStateError,
    );
    release.complete();
    await restoring;

    var reached = false;
    await NativePrivateDatabaseGate.restoreOnEmptyAccount<void>(
      directoryPath: root.path,
      accountId: _c,
      restore: () async {
        reached = true;
      },
    );
    expect(reached, isTrue);
  });

  test('signout waits for an in-flight open and blocks new opens',
      () async {
    final root = await Directory.systemTemp.createTemp('konvuela-open-race-');
    addTearDown(() => root.delete(recursive: true));
    const accountId = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
    final factory = newDatabaseFactoryMemory();
    final entered = Completer<void>();
    final release = Completer<void>();

    final opening = NativePrivateDatabaseGate.open(
      directoryPath: root.path,
      accountId: accountId,
      openDatabase: () async {
        entered.complete();
        await release.future;
        return factory.openDatabase('race-v1');
      },
    );
    await entered.future;
    final retiring = NativePrivateDatabaseGate.closeAccount(
      directoryPath: root.path,
      accountId: accountId,
    );
    await expectLater(
      NativePrivateDatabaseGate.open(
        directoryPath: root.path,
        accountId: accountId,
        openDatabase: () => factory.openDatabase('never-while-closing'),
      ),
      throwsStateError,
    );
    release.complete();
    final original = await opening;
    await retiring;
    // The DB was closed even though it was still being opened when signout
    // began, and neither the old object nor OS lease can be reused.
    await expectLater(
      stringMapStoreFactory.store('sync_outbox')
          .record('test').put(original, {'state': 'pending'}),
      throwsA(isA<Exception>()),
    );
    final reopened = await NativePrivateDatabaseGate.open(
      directoryPath: root.path,
      accountId: accountId,
      openDatabase: () => factory.openDatabase('race-v1'),
    );
    await stringMapStoreFactory.store('sync_outbox')
        .record('new-login').put(reopened, {'state': 'pending'});
    expect((await stringMapStoreFactory.store('sync_outbox')
        .record('new-login').get(reopened))?['state'], 'pending');
    await NativePrivateDatabaseGate.closeAccount(
      directoryPath: root.path,
      accountId: accountId,
    );
  });

  test('failed restoration releases OS lock for explicit retry',
      () async {
    final root = await Directory.systemTemp.createTemp('konvuela-failed-');
    addTearDown(() => root.delete(recursive: true));
    await expectLater(
      NativePrivateDatabaseGate.restoreOnEmptyAccount<void>(
        directoryPath: root.path,
        accountId: _d,
        restore: () async => throw StateError('invalid archive'),
      ),
      throwsStateError,
    );
    final lease = await NativePrivateDatabaseLease.acquire(
      directoryPath: root.path,
      accountId: _d,
    );
    await lease.release();
    expect(
      () => NativePrivateDatabaseLease.lockPath(
        directoryPath: root.path,
        accountId: '../invalid',
      ),
      throwsArgumentError,
    );
  });
}
