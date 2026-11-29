import 'dart:async';

/// Logical operation fence for personal offline records in one Dart isolate.
///
/// An operation already accepted can finish its Sembast transaction. Once
/// closing begins, all NEW operations are rejected immediately. The closing
/// caller waits for accepted operations before closing Sembast and releasing
/// its OS account lock.
///
/// Not a cross-isolate mutex: native account lock handles process/isolate
/// exclusivity, and browser multi-tab v2 remains disabled.
class _AdmittedPrivateOperation {
  _AdmittedPrivateOperation(this.owner);

  final PrivateDatabaseWorkGate owner;
  bool active = true;
}

class PrivateDatabaseWorkGate {
  static const Object _contextKey = #konvuelaPrivateDatabaseOperation;
  int _active = 0;
  bool _sealed = false;
  Completer<void>? _drained;

  bool get isSealed => _sealed;
  int get activeOperations => _active;

  Future<T> run<T>(Future<T> Function() operation) async {
    // Admission is synchronous: no logout can enter between testing the
    // state and registering the operation.
    // An already admitted operation may need a nested local DB call after
    // shutdown starts (for example a read followed by its transaction).
    // Its Zone context is valid ONLY while the parent remains active.
    final parent = Zone.current[_contextKey] as _AdmittedPrivateOperation?;
    final continuation = parent != null && parent.active &&
        identical(parent.owner, this);
    if (_sealed && !continuation) {
      throw StateError('Personal offline database is closing');
    }
    _active++;
    final context = _AdmittedPrivateOperation(this);
    try {
      return await runZoned<Future<T>>(
        operation,
        zoneValues: {_contextKey: context},
      );
    } finally {
      // A detached, unawaited task cannot use a completed parent's context
      // to bypass the closing barrier at a later time.
      context.active = false;
      _active--;
      if (_active == 0) {
        final waiting = _drained;
        if (waiting != null && !waiting.isCompleted) waiting.complete();
      }
    }
  }

  Future<void> sealAndDrain() {
    _sealed = true;
    if (_active == 0) return Future<void>.value();
    return (_drained ??= Completer<void>()).future;
  }
}

/// An account is retired only after the underlying platform DB has been
/// closed successfully. If close fails, its sealed work gate stays in place
/// to avoid writing through an unknown live handle.
class PrivateDatabaseWorkRegistry {
  PrivateDatabaseWorkRegistry._();

  static final Map<String, PrivateDatabaseWorkGate> _accounts = {};

  static PrivateDatabaseWorkGate forAccount(String accountId) =>
      _accounts.putIfAbsent(accountId, PrivateDatabaseWorkGate.new);

  static Future<void> sealAndDrain(String accountId) =>
      forAccount(accountId).sealAndDrain();

  static void retireAfterClose(
    String accountId,
    PrivateDatabaseWorkGate expected,
  ) {
    if (!expected.isSealed || expected.activeOperations != 0) {
      throw StateError('Cannot retire active private database operations');
    }
    if (identical(_accounts[accountId], expected)) {
      _accounts.remove(accountId);
    }
  }
}
