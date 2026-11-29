/// One app-level observer for authentication identity changes.
///
/// Invalidates the previous user's cached UI providers immediately, then
/// closes that account's local Sembast database before releasing any OS
/// lock. Token refreshes for the same account must not close the database.
///
/// A failed close is NOT retried implicitly: the platform database gate
/// quarantines that account to avoid silently reusing a possibly live handle.
class PrivateAccountLifecycle {
  PrivateAccountLifecycle({
    required this.initialAccountId,
    required this.closeAccount,
    required this.invalidatePrivateProviders,
    this.beginRetirement,
  }) : _currentAccountId = initialAccountId;

  final String? initialAccountId;
  final Future<void> Function(String accountId) closeAccount;
  final void Function() invalidatePrivateProviders;
  /// Synchronously seals a retiring account before any asynchronous DB work.
  final void Function(String accountId)? beginRetirement;

  String? _currentAccountId;
  Future<void> _tail = Future<void>.value();

  String? get currentAccountId => _currentAccountId;

  /// Returns when all previously retired accounts have finished closing.
  /// The new account is never given access to cached records of the old one.
  Future<void> onAuthenticatedAccount(String? accountId) {
    if (accountId == _currentAccountId) return _tail;

    final retiring = _currentAccountId;
    _currentAccountId = accountId;
    if (retiring != null) beginRetirement?.call(retiring);
    invalidatePrivateProviders();

    if (retiring == null) return _tail;
    final closing = _tail.then((_) => closeAccount(retiring));
    // Still attempt later account retirement even if one close fails.
    // The failing account remains quarantined by the database gate.
    _tail = closing.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return closing;
  }
}
