import 'package:supabase_flutter/supabase_flutter.dart';

import 'local_konvuela_store.dart';

/// Result of one idempotent server commit.
class CreateSyncAcknowledgement {
  const CreateSyncAcknowledgement({
    required this.serverId,
    required this.replayed,
  });

  final String serverId;
  final bool replayed;
}

/// Isolated for offline tests. The production implementation calls the
/// proposed public.kv_sync_apply_create RPC only AFTER it is deployed.
abstract class KonvuelaSyncTransport {
  Future<CreateSyncAcknowledgement> sendCreate(
    Map<String, dynamic> event,
  );
}

class SupabaseCreateSyncTransport implements KonvuelaSyncTransport {
  const SupabaseCreateSyncTransport(this.client, {required this.expectedUserId});

  final SupabaseClient client;
  final String expectedUserId;

  @override
  Future<CreateSyncAcknowledgement> sendCreate(
    Map<String, dynamic> event,
  ) async {
    if (client.auth.currentUser?.id != expectedUserId) {
      throw StateError('Authenticated account no longer matches the local store');
    }
    final payload = event['payload'];
    if (payload is! Map ||
        event['event_id'] is! String ||
        event['kind'] is! String) {
      throw const FormatException('Malformed pending sync event');
    }
    final result = await client.rpc(
      'kv_sync_apply_create',
      params: {
        'p_event_id': event['event_id'],
        'p_kind': event['kind'],
        'p_payload': Map<String, dynamic>.from(payload),
      },
    );
    // Never acknowledge an upload after an account switch. The server is
    // responsible for enforcing auth.uid() and ownership independently.
    if (client.auth.currentUser?.id != expectedUserId) {
      throw StateError('Account changed during synchronization');
    }
    if (result is! Map ||
        result['server_id'] is! String ||
        result['replayed'] is! bool) {
      throw const FormatException('Malformed server synchronization receipt');
    }
    return CreateSyncAcknowledgement(
      serverId: result['server_id'] as String,
      replayed: result['replayed'] as bool,
    );
  }
}

class KonvuelaSyncReport {
  const KonvuelaSyncReport({
    required this.synchronized,
    required this.failed,
    required this.remaining,
  });
  final int synchronized;
  final int failed;
  final int remaining;
}

/// Creates are serialized in local event order. On failure, leave the event
/// and remaining queue untouched. The next run replays with the SAME ID.
///
/// This engine does not schedule itself. Never enable remote transport until
/// the server migration, backup, RLS and replay tests are verified.
class KonvuelaSyncEngine {
  const KonvuelaSyncEngine({
    required this.store,
    required this.transport,
  });

  final LocalKonvuelaStore store;
  final KonvuelaSyncTransport transport;

  Future<KonvuelaSyncReport> flushPending() async {
    var synchronized = 0;
    var failed = 0;
    for (final event in await store.pendingOperations()) {
      // This transport only supports idempotent CREATES. Verified edits use
      // their own event-ID receipt RPC and must never reach create RPC.
      if (event['kind'] != 'verified_item_create' &&
          event['kind'] != 'personal_collection_create') continue;
      final eventId = event['event_id'];
      if (eventId is! String) {
        // Unrecognized local corruption requires manual recovery, not deletion.
        failed++;
        break;
      }
      try {
        // Persist the attempt BEFORE sending, so a crash/timeout cannot
        // permit mutation of a possibly committed immutable create event.
        await store.markSyncAttempt(eventId);
        final receipt = await transport.sendCreate(event);
        await store.acknowledgeSyncedOperation(
          eventId: eventId,
          serverId: receipt.serverId,
        );
        synchronized++;
      } catch (_) {
        await store.recordSyncFailure(eventId);
        failed++;
        break;
      }
    }
    return KonvuelaSyncReport(
      synchronized: synchronized,
      failed: failed,
      remaining: (await store.pendingOperations()).length,
    );
  }
}
