import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:sembast/sembast.dart';

import 'posix_flock_native.dart';

/// OS-process lease for a single account's v1 AND v2 local databases.
///
/// All normal app opens must go through [NativePrivateDatabaseGate.open].
/// Recovery uses [NativePrivateDatabaseGate.restoreOnEmptyAccount] instead.
/// The lock file MUST NEVER be removed: deleting/recreating a locked inode
/// could let a second process acquire an unrelated lock on the same pathname.
///
/// On POSIX, additionally uses a file-description-scoped BSD flock (FFI)
/// so independent Dart isolates sharing the same OS process are excluded.
/// The old fcntl lock remains for compatibility with cooperating older
/// binaries. This is advisory and cannot protect code bypassing the gate.
/// Killed isolates with native FDs need a process restart to drop their lock.
class NativePrivateDatabaseLease {
  NativePrivateDatabaseLease._(this._file, this._posixFd);

  final RandomAccessFile _file;
  final int? _posixFd;
  bool _released = false;

  static final _validUser = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  static String lockPath({
    required String directoryPath,
    required String accountId,
  }) {
    if (!_validUser.hasMatch(accountId)) {
      throw ArgumentError('Authenticated user UUID required');
    }
    if (directoryPath.isEmpty || !path.isAbsolute(directoryPath)) {
      throw ArgumentError('Absolute application support directory required');
    }
    return path.join(directoryPath, 'konvuela_${accountId}_access.lock');
  }

  static Future<NativePrivateDatabaseLease> acquire({
    required String directoryPath,
    required String accountId,
  }) async {
    final filename = lockPath(
      directoryPath: directoryPath,
      accountId: accountId,
    );
    // The append handle creates this stable lock file when absent. The
    // secondary POSIX descriptor opens the SAME pathname without replacing
    // its inode, so its flock is OS-released on normal process termination.
    final handle = await File(filename).open(mode: FileMode.append);
    int? posixFd;
    try {
      // On POSIX, fcntl is process-wide and insufficient for Dart isolates.
      // flock owns a separate OS file description and refuses another isolate
      // BEFORE the existing fcntl lock is attempted.
      if (PosixFlockNative.supported) {
        posixFd = PosixFlockNative.acquire(filename);
      }
      await handle.lock(FileLock.exclusive);
      return NativePrivateDatabaseLease._(handle, posixFd);
    } on FileSystemException {
      if (posixFd != null) PosixFlockNative.release(posixFd);
      await handle.close();
      throw StateError(
        'Private Konvuela database is already in use by another process',
      );
    } catch (_) {
      if (posixFd != null) PosixFlockNative.release(posixFd);
      await handle.close();
      rethrow;
    }
  }

  Future<void> release() async {
    if (_released) return;
    _released = true;
    try {
      await _file.unlock();
    } finally {
      try {
        await _file.close();
      } finally {
        // Hold flock until the legacy fcntl handle is fully released.
        if (_posixFd != null) PosixFlockNative.release(_posixFd);
      }
    }
  }
}

/// Owns a per-account exclusive lock for the entire lifetime of the personal
/// Database handle. A second local open returns the SAME Database instance.
///
/// Never release this lock merely because a backup finished: an ordinary
/// local-item write can occur at any time on that open handle.
class NativePrivateDatabaseGate {
  NativePrivateDatabaseGate._();

  static final Map<String, Future<Database>> _opened = {};
  // Keep a strong reference to the RandomAccessFile so its OS file lock is
  // never finalized while an app database handle is still active.
  static final Map<String, NativePrivateDatabaseLease> _heldLeases = {};
  static final Map<String, Future<void>> _closing = {};
  // A failed close may leave active writes or an unknown OS lock state.
  // Refuse to reopen until the process restarts and Sembast reloads safely.
  static final Set<String> _quarantined = {};
  static final Set<String> _restoring = {};

  static Future<Database> open({
    required String directoryPath,
    required String accountId,
    required Future<Database> Function() openDatabase,
  }) async {
    final identity = NativePrivateDatabaseLease.lockPath(
      directoryPath: directoryPath,
      accountId: accountId,
    );
    if (_restoring.contains(identity) ||
        _closing.containsKey(identity) ||
        _quarantined.contains(identity)) {
      throw StateError('Personal database is closing or unavailable');
    }
    return await _opened.putIfAbsent(identity, () async {
      NativePrivateDatabaseLease? lease;
      try {
        lease = await NativePrivateDatabaseLease.acquire(
          directoryPath: directoryPath,
          accountId: accountId,
        );
        // Retain the lease while the Database is live. Repeated app routes
        // receive this same instance instead of taking a second OS lock.
        final db = await openDatabase();
        _heldLeases[identity] = lease;
        return db;
      } catch (_) {
        _opened.remove(identity);
        _heldLeases.remove(identity);
        if (lease != null) await lease.release();
        rethrow;
      }
    });
  }

  /// Flush and close the account's DB BEFORE releasing its OS lock.
  ///
  /// Called after authentication changes or during explicit sign-out. If
  /// opening is still in progress, wait for it rather than releasing the
  /// lease underneath a pending migration. A second close joins the first.
  /// Never clear sync_outbox, personal edits, keys or the lock file.
  static Future<void> closeAccount({
    required String directoryPath,
    required String accountId,
  }) async {
    final identity = NativePrivateDatabaseLease.lockPath(
      directoryPath: directoryPath,
      accountId: accountId,
    );
    final ongoing = _closing[identity];
    if (ongoing != null) return ongoing;
    if (_restoring.contains(identity)) {
      throw StateError('Cannot close account while recovery is active');
    }
    if (_quarantined.contains(identity)) {
      throw StateError('Previous database shutdown failed; restart required');
    }

    // Reserve before the first asynchronous wait. open() must fail from now
    // until Sembast has flushed/closed and the OS lease has been released.
    final completed = Completer<void>();
    _closing[identity] = completed.future;
    try {
      final opening = _opened[identity];
      if (opening != null) {
        Database? database;
        try {
          database = await opening;
        } catch (_) {
          // Opening failed: open() already releases any acquired lease.
        }
        if (database != null) {
          await database.close();
        }
        final lease = _heldLeases[identity];
        if (lease != null) await lease.release();
        _heldLeases.remove(identity);
        _opened.remove(identity);
      }
      completed.complete();
    } catch (error, stack) {
      // Leave unknown DB and lease state intact; never let another account
      // handler overwrite unsent edits through a potentially live handle.
      _quarantined.add(identity);
      completed.completeError(error, stack);
    } finally {
      _closing.remove(identity);
    }
    return completed.future;
  }

  /// Only on a genuinely empty app profile. The restore operation must
  /// check BOTH v1/v2 paths and vault state before writing any bytes.
  static Future<T> restoreOnEmptyAccount<T>({
    required String directoryPath,
    required String accountId,
    required Future<T> Function() restore,
  }) async {
    final identity = NativePrivateDatabaseLease.lockPath(
      directoryPath: directoryPath,
      accountId: accountId,
    );
    if (_restoring.contains(identity) ||
        _opened.containsKey(identity) ||
        _closing.containsKey(identity) ||
        _quarantined.contains(identity)) {
      throw StateError('The local account is already in use or unavailable');
    }
    // Reserve this identity synchronously before any async lock acquisition.
    _restoring.add(identity);
    NativePrivateDatabaseLease? lease;
    try {
      lease = await NativePrivateDatabaseLease.acquire(
        directoryPath: directoryPath,
        accountId: accountId,
      );
      return await restore();
    } finally {
      if (lease != null) await lease.release();
      _restoring.remove(identity);
    }
  }
}
