import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:cryptography/cryptography.dart';
import 'package:sembast/sembast.dart';

import 'private_recovery_bundle.dart';
import 'private_database_work_gate.dart';
import 'recovery_document_gateway.dart';

/// Serializes backup/restore workflows within this Dart isolate per account.
/// It is NOT a lock against other app isolates, browser tabs or normal DB
/// writers. Real release needs a cross-process reader/writer migration gate.
class PrivateRecoverySessionGate {
  static final Set<String> _active = <String>{};

  static Future<T> runExclusive<T>(
    String accountId,
    Future<T> Function() operation,
  ) async {
    if (!_active.add(accountId)) {
      throw StateError('Another recovery operation is active');
    }
    try {
      return await operation();
    } finally {
      _active.remove(accountId);
    }
  }
}

/// A successful document picker save only means "attempted". Until a user
/// explicitly reselects the file and the bytes are independently checked,
/// there is NO verified external backup.
class SavedRecoveryCheckpoint {
  const SavedRecoveryCheckpoint({
    required this.accountId,
    required this.archiveDigest,
  });

  final String accountId;
  final List<int> archiveDigest;
}

class PrivateRecoverySession {
  const PrivateRecoverySession({
    required this.documents,
    required this.accountIsCurrent,
  });

  final RecoveryDocumentGateway documents;
  final bool Function(String accountId) accountIsCurrent;

  void _checkAccount(String accountId) {
    if (!accountIsCurrent(accountId)) {
      throw StateError('Authenticated account changed during recovery');
    }
  }

  Future<SavedRecoveryCheckpoint?> save({
    required Database encryptedDatabase,
    required String accountId,
    required String recoveryPassphrase,
  }) =>
      PrivateRecoverySessionGate.runExclusive(accountId, () async {
        _checkAccount(accountId);
        // Only the Sembast snapshot/encryption holds a DB work lease. The
        // subsequent document picker may wait for user interaction and must
        // not prevent signout from closing the local database indefinitely.
        final archive = await PrivateDatabaseWorkRegistry
            .forAccount(accountId)
            .run(() => PrivateRecoveryBundle.create(
              encryptedDatabase: encryptedDatabase,
              accountId: accountId,
              recoveryPassphrase: recoveryPassphrase,
            ));
        _checkAccount(accountId);
        // The user selects a destination; do not silently save private
        // archives in app caches, cloud storage or global catalog.
        final saved = await documents.saveEncryptedArchive(archive);
        _checkAccount(accountId);
        if (!saved) return null;
        final digest = await Sha256().hash(archive);
        return SavedRecoveryCheckpoint(
          accountId: accountId,
          archiveDigest: List<int>.unmodifiable(digest.bytes),
        );
      });

  Future<RecoveryBundleInspection?> verifySavedFile({
    required SavedRecoveryCheckpoint checkpoint,
    required String recoveryPassphrase,
  }) =>
      PrivateRecoverySessionGate.runExclusive(checkpoint.accountId, () async {
        _checkAccount(checkpoint.accountId);
        final archive = await documents.openEncryptedArchive();
        _checkAccount(checkpoint.accountId);
        if (archive == null) return null;
        final digest = await Sha256().hash(archive);
        if (!const ListEquality<int>()
            .equals(checkpoint.archiveDigest, digest.bytes)) {
          throw StateError('Selected file is not the newly saved backup');
        }
        final result = await PrivateRecoveryBundle.inspect(
          bytes: archive,
          accountId: checkpoint.accountId,
          recoveryPassphrase: recoveryPassphrase,
        );
        _checkAccount(checkpoint.accountId);
        return result;
      });

  /// Preview-only. This has no write access and cannot create a database.
  Future<RecoveryFilePreview?> chooseRestoreFile({
    required String accountId,
    required String recoveryPassphrase,
  }) =>
      PrivateRecoverySessionGate.runExclusive(accountId, () async {
        _checkAccount(accountId);
        final archive = await documents.openEncryptedArchive();
        _checkAccount(accountId);
        if (archive == null) return null;
        final inspection = await PrivateRecoveryBundle.inspect(
          bytes: archive,
          accountId: accountId,
          recoveryPassphrase: recoveryPassphrase,
        );
        _checkAccount(accountId);
        return RecoveryFilePreview(
          accountId: accountId,
          bytes: Uint8List.fromList(archive),
          inspection: inspection,
        );
      });
}

class RecoveryFilePreview {
  const RecoveryFilePreview({
    required this.accountId,
    required this.bytes,
    required this.inspection,
  });

  final String accountId;
  final Uint8List bytes;
  final RecoveryBundleInspection inspection;
}
