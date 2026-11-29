import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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
    await first.close();
    // The lifetime gate deliberately keeps its OS process lock until
    // process termination even after a DB close, avoiding a stale reopen.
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
