import 'dart:typed_data';

import 'recovery_target_stub.dart'
    if (dart.library.io) 'recovery_target_io.dart'
    if (dart.library.js_interop) 'recovery_target_web.dart' as platform;

/// Opens NO existing database until the user has selected and reviewed the
/// archive. Restore is strictly unavailable on browser in this phase.
Future<void> restoreEmptyKonvuelaDevice({
  required String accountId,
  required String recoveryPassphrase,
  required Uint8List archive,
}) =>
    platform.restoreEmptyKonvuelaDevice(
      accountId: accountId,
      recoveryPassphrase: recoveryPassphrase,
      archive: archive,
    );
