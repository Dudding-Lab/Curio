import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// A non-blocking BSD flock on a SEPARATE file description.
///
/// Dart's POSIX RandomAccessFile.lock is an fcntl *process* lock, not a safe
/// cross-isolate mutex. flock is associated with the open file description
/// instead, excluding independent file handles in other Dart isolates AND
/// OS processes. A process exit closes the descriptor and releases the lock.
/// Never delete/replace the stable underlying lock file.
///
/// Call only on Linux/Android/macOS/iOS. Windows uses Dart's handle-scoped
/// RandomAccessFile.lock instead. This native adapter is release-gated until
/// Android/iOS plugin, app restart and isolate-termination device testing.
///
/// FFI descriptors cannot be automatically finalized by this pure Dart class
/// when an isolate is killed. Graceful close is required; a killed isolate
/// can leave a lock held until process termination. Keep this fail-closed.
class PosixFlockNative {
  PosixFlockNative._();

  static bool get supported =>
      Platform.isLinux ||
      Platform.isAndroid ||
      Platform.isMacOS ||
      Platform.isIOS;

  static DynamicLibrary _loadLibc() {
    if (Platform.isAndroid) return DynamicLibrary.open('libc.so');
    if (Platform.isLinux) return DynamicLibrary.open('libc.so.6');
    // Darwin system symbols are linked into the running process.
    return DynamicLibrary.process();
  }

  static final DynamicLibrary _libc = _loadLibc();

  // The lock file is pre-created with dart:io, hence open() uses O_RDWR
  // without O_CREAT. The C variadic open(path, flags, ...) receives ONLY
  // its two required arguments: there is no variadic mode parameter.
  static final int Function(Pointer<Utf8>, int) _open = _libc.lookupFunction<
      Int32 Function(Pointer<Utf8>, Int32),
      int Function(Pointer<Utf8>, int)>('open');

  static final int Function(int, int) _flock = _libc.lookupFunction<
      Int32 Function(Int32, Int32),
      int Function(int, int)>('flock');

  static final int Function(int) _close = _libc.lookupFunction<
      Int32 Function(Int32),
      int Function(int)>('close');

  static const int _oRdwr = 2;
  static const int _lockExclusiveNonblocking = 2 | 4; // LOCK_EX | LOCK_NB
  static const int _lockUnlock = 8; // LOCK_UN

  /// Returns a live OS file descriptor. Its ownership is transferred to
  /// the caller, which MUST call [release] exactly once.
  static int acquire(String lockFilePath) {
    if (!supported) {
      throw UnsupportedError('flock only supported on POSIX devices');
    }
    final pathPointer = lockFilePath.toNativeUtf8();
    try {
      final fd = _open(pathPointer, _oRdwr);
      if (fd < 0) {
        throw StateError('Could not open private account lease');
      }
      if (_flock(fd, _lockExclusiveNonblocking) != 0) {
        _close(fd);
        throw StateError('Private account lease is held by another isolate');
      }
      return fd;
    } finally {
      calloc.free(pathPointer);
    }
  }

  static void release(int fd) {
    if (!supported) {
      throw UnsupportedError('flock only supported on POSIX devices');
    }
    try {
      if (_flock(fd, _lockUnlock) != 0) {
        throw StateError('Native private account lock could not be released');
      }
    } finally {
      // Closing the descriptor also releases its flock if explicitly
      // unlocking failed. Always close; never unlink the lock pathname.
      if (_close(fd) != 0) {
        throw StateError('Native private account lock could not be closed');
      }
    }
  }
}
