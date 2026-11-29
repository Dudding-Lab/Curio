import 'dart:typed_data';

Future<void> restoreEmptyKonvuelaDevice({
  required String accountId,
  required String recoveryPassphrase,
  required Uint8List archive,
}) async {
  throw UnsupportedError('Recovery is not supported on this platform');
}
