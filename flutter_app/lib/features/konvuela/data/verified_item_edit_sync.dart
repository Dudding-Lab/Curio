import 'package:supabase_flutter/supabase_flutter.dart';

import 'local_konvuela_store.dart';
import 'offline_verified_item_edits.dart';

class VerifiedEditAck {
  const VerifiedEditAck({
    required this.serverId,
    required this.revisionToken,
    required this.replayed,
  });

  final String serverId;
  final String revisionToken;
  final bool replayed;
}

abstract class VerifiedItemEditTransport {
  Future<VerifiedEditAck> sendEdit(Map<String, dynamic> event);
}

class SupabaseVerifiedItemEditTransport implements VerifiedItemEditTransport {
  const SupabaseVerifiedItemEditTransport({
    required this.client,
    required this.expectedUserId,
  });

  final SupabaseClient client;
  final String expectedUserId;

  @override
  Future<VerifiedEditAck> sendEdit(Map<String, dynamic> event) async {
    if (client.auth.currentUser?.id != expectedUserId) {
      throw StateError('Authenticated user differs from edit owner');
    }
    final payload = event['payload'];
    final eventId = event['event_id'];
    if (event['kind'] != 'verified_item_update' ||
        payload is! Map ||
        eventId is! String ||
        payload['server_id'] is! String ||
        payload['title'] is! String ||
        payload['description'] is! String ||
        payload['attributes'] is! Map ||
        payload['expected_revision_token'] is! String) {
      throw const FormatException('Invalid queued verified edit');
    }
    final response = await client.rpc(
      'kv_sync_apply_verified_item_edit',
      params: {
        'p_event_id': eventId,
        'p_item_id': payload['server_id'],
        'p_title': payload['title'],
        'p_description': payload['description'],
        'p_attributes': Map<String, dynamic>.from(
          payload['attributes'] as Map,
        ),
        'p_expected_revision_token': payload['expected_revision_token'],
      },
    );
    if (client.auth.currentUser?.id != expectedUserId) {
      throw StateError('Account changed during verified edit upload');
    }
    if (response is! Map ||
        response['server_id'] is! String ||
        response['revision_token'] is! String ||
        response['replayed'] is! bool) {
      throw const FormatException('Malformed verified edit acknowledgement');
    }
    return VerifiedEditAck(
      serverId: response['server_id'] as String,
      revisionToken: response['revision_token'] as String,
      replayed: response['replayed'] as bool,
    );
  }
}

class VerifiedEditSyncReport {
  const VerifiedEditSyncReport({
    required this.synchronized,
    required this.failed,
    required this.conflicts,
    required this.remaining,
  });

  final int synchronized;
  final int failed;
  final int conflicts;
  final int remaining;
}

/// Deliberately NOT scheduled automatically: the server migration is only
/// proposed. Gate all UI calls until the reviewed idempotent edit RPC is live.
///
/// Dependent edits are uploaded in order and only AFTER the earlier server
/// revision has been acknowledged locally. An error halts this run.
class VerifiedItemEditSyncEngine {
  const VerifiedItemEditSyncEngine({
    required this.store,
    required this.edits,
    required this.transport,
  });

  final LocalKonvuelaStore store;
  final OfflineVerifiedItemEdits edits;
  final VerifiedItemEditTransport transport;

  Future<VerifiedEditSyncReport> flushPending() async {
    var synchronized = 0;
    var failed = 0;
    var conflicts = 0;

    while (true) {
      final events = await edits.queuedEdits();
      final ready = events.where((e) =>
          e['state'] == 'pending' &&
          e['event_id'] is String &&
          e['payload'] is Map &&
          (e['payload'] as Map)['expected_revision_token'] is String);
      if (ready.isEmpty) break;

      final event = ready.first;
      final eventId = event['event_id'] as String;
      try {
        // Lock the event's saved payload before any network request; failed
        // or lost acknowledgements must always replay the exact same event.
        await store.markSyncAttempt(eventId);
        final receipt = await transport.sendEdit(event);
        await edits.acknowledge(
          eventId: eventId,
          serverId: receipt.serverId,
          revisionToken: receipt.revisionToken,
        );
        synchronized++;
      } on PostgrestException catch (error) {
        if (error.code == 'P0001') {
          await edits.flagConflict(eventId);
          conflicts++;
        } else {
          await store.recordSyncFailure(eventId);
          failed++;
        }
        break;
      } catch (_) {
        await store.recordSyncFailure(eventId);
        failed++;
        break;
      }
    }

    final pending = await edits.queuedEdits();
    return VerifiedEditSyncReport(
      synchronized: synchronized,
      failed: failed,
      conflicts: conflicts,
      remaining: pending.length,
    );
  }
}
