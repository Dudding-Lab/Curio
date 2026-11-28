import 'package:supabase_flutter/supabase_flutter.dart';

import 'konvuela_repository.dart';
import 'local_konvuela_store.dart';

/// Limited private server summaries: the current kv_list_personal_* RPCs
/// return at most 100 rows and do not include full item attributes or deletes.
/// Do not mistake these read-only previews for a complete bidirectional sync.
abstract class CloudPreviewTransport {
  Future<List<Map<String, dynamic>>> fetchItems();
  Future<List<Map<String, dynamic>>> fetchCollections();
}

class SupabaseCloudPreviewTransport implements CloudPreviewTransport {
  const SupabaseCloudPreviewTransport({
    required this.client,
    required this.repository,
    required this.expectedUserId,
  });

  final SupabaseClient client;
  final KonvuelaRepository repository;
  final String expectedUserId;

  Future<T> _guard<T>(Future<T> Function() fetch) async {
    if (client.auth.currentUser?.id != expectedUserId) {
      throw StateError('Cloud preview account changed before request');
    }
    final rows = await fetch();
    if (client.auth.currentUser?.id != expectedUserId) {
      throw StateError('Cloud preview account changed during request');
    }
    return rows;
  }

  @override
  Future<List<Map<String, dynamic>>> fetchItems() =>
      _guard(repository.listItems);

  @override
  Future<List<Map<String, dynamic>>> fetchCollections() =>
      _guard(repository.listCollections);
}

class CloudPreviewState {
  const CloudPreviewState({
    required this.items,
    required this.collections,
    required this.isFresh,
    required this.potentialConflicts,
  });

  final List<Map<String, dynamic>> items;
  final List<Map<String, dynamic>> collections;
  final bool isFresh;
  final int potentialConflicts;
}

class CloudPreviewService {
  const CloudPreviewService({
    required this.store,
    required this.transport,
    required this.accountIsCurrent,
  });

  final LocalKonvuelaStore store;
  final CloudPreviewTransport transport;
  final bool Function() accountIsCurrent;

  /// Reads both lists before one local transaction. When the network fails,
  /// returns the last safe cache. A partial remote response is never applied.
  /// Missing rows are NEVER used to infer server-side deletion.
  Future<CloudPreviewState> load({bool refresh = true}) async {
    if (!accountIsCurrent()) {
      throw StateError('Cloud preview account no longer authenticated');
    }
    if (!refresh) return await _cached(isFresh: false);
    try {
      final collections = await transport.fetchCollections()
          .timeout(const Duration(seconds: 10));
      final items = await transport.fetchItems()
          .timeout(const Duration(seconds: 10));
      if (!accountIsCurrent()) {
        throw StateError('Cloud preview account changed');
      }
      await store.cacheCloudPreview(
        items: items,
        collections: collections,
      );
      return await _cached(isFresh: true);
    } catch (_) {
      // The fallback is only permitted for the SAME authenticated user.
      if (!accountIsCurrent()) {
        throw StateError('Cloud preview account changed');
      }
      return await _cached(isFresh: false);
    }
  }

  Future<CloudPreviewState> _cached({required bool isFresh}) async {
    final items = await store.cachedCloudItems();
    final collections = await store.cachedCloudCollections();
    final differences = await store.potentialCloudConflicts();
    if (!accountIsCurrent()) {
      throw StateError('Cloud preview account changed');
    }
    return CloudPreviewState(
      items: items,
      collections: collections,
      isFresh: isFresh,
      potentialConflicts: differences.length,
    );
  }
}
