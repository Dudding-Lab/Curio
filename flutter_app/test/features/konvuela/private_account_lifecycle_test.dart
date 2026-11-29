import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:curio/features/konvuela/data/private_account_lifecycle.dart';

const _a = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _b = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

void main() {
  test('token refresh keeps DB alive; logout invalidates cache and closes A',
      () async {
    final retired = <String>[];
    var invalidations = 0;
    final lifecycle = PrivateAccountLifecycle(
      initialAccountId: _a,
      closeAccount: (id) async => retired.add(id),
      invalidatePrivateProviders: () => invalidations++,
    );

    await lifecycle.onAuthenticatedAccount(_a);
    expect(invalidations, 0);
    expect(retired, isEmpty);

    await lifecycle.onAuthenticatedAccount(null);
    expect(invalidations, 1);
    expect(retired, [_a]);

    // A new sign-in must not receive the previous account's cache.
    await lifecycle.onAuthenticatedAccount(_b);
    expect(invalidations, 2);
    expect(retired, [_a]);

    await lifecycle.onAuthenticatedAccount(_b);
    expect(invalidations, 2);
    await lifecycle.onAuthenticatedAccount(null);
    expect(retired, [_a, _b]);
    expect(invalidations, 3);
  });

  test('quick A->B->signed out sequences retire databases in order',
      () async {
    final closeAEntered = Completer<void>();
    final releaseA = Completer<void>();
    final closed = <String>[];
    var invalidations = 0;
    final lifecycle = PrivateAccountLifecycle(
      initialAccountId: _a,
      invalidatePrivateProviders: () => invalidations++,
      closeAccount: (id) async {
        if (id == _a) {
          closeAEntered.complete();
          await releaseA.future;
        }
        closed.add(id);
      },
    );

    final old = lifecycle.onAuthenticatedAccount(_b);
    await closeAEntered.future;
    final newLogout = lifecycle.onAuthenticatedAccount(null);
    expect(lifecycle.currentAccountId, isNull);
    expect(invalidations, 2);
    expect(closed, isEmpty);
    releaseA.complete();
    await Future.wait([old, newLogout]);
    expect(closed, [_a, _b]);
  });

  test('a failed close does not skip later identity retirements',
      () async {
    final closed = <String>[];
    final lifecycle = PrivateAccountLifecycle(
      initialAccountId: _a,
      invalidatePrivateProviders: () {},
      closeAccount: (id) async {
        closed.add(id);
        if (id == _a) throw StateError('DB close failure');
      },
    );
    await expectLater(lifecycle.onAuthenticatedAccount(_b), throwsStateError);
    await lifecycle.onAuthenticatedAccount(null);
    expect(closed, [_a, _b]);
  });
}
