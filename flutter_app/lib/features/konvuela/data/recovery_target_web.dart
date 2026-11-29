import 'dart:typed_data';

Future<void> restoreEmptyKonvuelaDevice({
  required String accountId,
  required String recoveryPassphrase,
  required Uint8List archive,
}) async {
  // Cross-tab locking and browser key-management review are release gates.
  throw UnsupportedError('Recovery on the web is not enabled');
}
