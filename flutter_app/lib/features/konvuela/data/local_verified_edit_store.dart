import 'package:sembast/sembast.dart';
import 'package:uuid/uuid.dart';

import 'local_konvuela_store.dart';

/// Separate private edit outbox. No uploader until an idempotent edit receipt
/// RPC is available. Never mutate the read-only cloud replica.
class LocalVerifiedEditStore {
  LocalVerifiedEditStore(LocalKonvuelaStore local)
      : _db = local.internalDatabase;

  final Database _db;
  static final _cloud =
      stringMapStoreFactory.store('personal_full_cloud_items');
  static final _edits = stringMapStoreFactory.store('verified_edit_outbox');

  Future<String> save({
    required String serverId,
    required String expectedRevision,
    required String title,
    required String description,
    required Map<String, dynamic> attributes,
  }) async {
    if (!RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
            .hasMatch(serverId) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedRevision) ||
        title.trim().isEmpty || title.trim().length > 200 ||
        description.length > 5000) {
      throw ArgumentError('Invalid verified edit');
    }
    return _db.transaction((txn) async {
      final base = await _cloud.record(serverId).get(txn);
      if (base == null || base['deleted_at'] != null ||
          base['revision_token'] != expectedRevision) {
        throw StateError('Cloud revision changed or is unavailable');
      }
      final existing = await _edits.record(serverId).get(txn);
      if (existing != null &&
          (existing['attempts'] != 0 ||
           existing['expected_revision'] != expectedRevision)) {
        throw StateError('Existing edit requires conflict review');
      }
      final eventId = existing?['event_id'] as String? ?? const Uuid().v4();
      await _edits.record(serverId).put(txn, {
        'event_id': eventId,
        'server_id': serverId,
        'expected_revision': expectedRevision,
        'base': base,
        'title': title.trim(),
        'description': description,
        'attributes': attributes,
        'verified_at': DateTime.now().toUtc().toIso8601String(),
        'attempts': 0,
      });
      return eventId;
    });
  }

  Future<List<Map<String, dynamic>>> pendingEdits() async =>
      (await _edits.find(_db))
          .map((row) => Map<String, dynamic>.from(row.value)).toList();

  /// Read the current remote snapshot and pending local edit together.
  /// Never overwrite or discard either side automatically.
  Future<Map<String, dynamic>?> review(String serverId) =>
      _db.transaction((txn) async {
        final edit = await _edits.record(serverId).get(txn);
        if (edit == null) return null;
        final remote = await _cloud.record(serverId).get(txn);
        return <String, dynamic>{
          'local': edit,
          'remote': remote,
          'conflict': remote == null || remote['deleted_at'] != null ||
              remote['revision_token'] != edit['expected_revision'],
        };
      });
}
