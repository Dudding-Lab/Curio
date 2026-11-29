import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'private_recovery_bundle.dart';

/// Browser, Android and iOS document-picker abstraction. Saves ONLY already
/// encrypted archive bytes. A successful picker return is NOT proof that the
/// destination is durable; the user must re-open the exact saved archive.
///
/// This is intentionally independent of dart:io and Android cache paths.
abstract class RecoveryDocumentGateway {
  Future<bool> saveEncryptedArchive(Uint8List archive);
  Future<Uint8List?> openEncryptedArchive();
}

class PickerRecoveryDocumentGateway implements RecoveryDocumentGateway {
  const PickerRecoveryDocumentGateway();

  @override
  Future<bool> saveEncryptedArchive(Uint8List archive) async {
    if (archive.isEmpty ||
        archive.length > PrivateRecoveryBundle.maxSnapshotBytes * 2) {
      throw const FormatException('Invalid archive size');
    }
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'Verschlüsseltes Konvuela-Archiv speichern',
      fileName: 'konvuela-recovery.kvbackup',
      type: FileType.custom,
      allowedExtensions: ['kvbackup'],
      bytes: archive,
    );
    return path != null;
  }

  @override
  Future<Uint8List?> openEncryptedArchive() async {
    final selection = await FilePicker.platform.pickFiles(
      dialogTitle: 'Konvuela-Recovery-Datei auswählen',
      type: FileType.custom,
      allowedExtensions: ['kvbackup'],
      allowMultiple: false,
      withData: true,
    );
    if (selection == null || selection.files.isEmpty) return null;
    final selected = selection.files.single;
    if (selected.size > PrivateRecoveryBundle.maxSnapshotBytes * 2) {
      throw const FormatException('Recovery archive too large');
    }
    final bytes = selected.bytes;
    if (bytes == null) {
      // Some platform providers only expose a temporary file path.
      // Do not import dart:io into Web or guess URI semantics; fail closed.
      throw StateError('Archive bytes are not readable through the picker');
    }
    if (bytes.length > PrivateRecoveryBundle.maxSnapshotBytes * 2) {
      throw const FormatException('Recovery archive too large');
    }
    return Uint8List.fromList(bytes);
  }
}
