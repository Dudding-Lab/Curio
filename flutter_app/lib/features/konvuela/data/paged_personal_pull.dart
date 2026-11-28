import 'package:supabase_flutter/supabase_flutter.dart';

import 'paged_personal_replica.dart';

/// Strictly private personal-workspace page transport; never queries
/// kovunela_catalog or accesses unexposed tables from a Flutter client.
abstract class PersonalPageTransport {
  Future<PersonalCloudPage> fetchPage({
    required String kind,
    required String? afterId,
    required int limit,
  });
}

class SupabasePersonalPageTransport implements PersonalPageTransport {
  const SupabasePersonalPageTransport({
    required this.client,
    required this.expectedUserId,
  });

  final SupabaseClient client;
  final String expectedUserId;

  @override
  Future<PersonalCloudPage> fetchPage({
    required String kind,
    required String? afterId,
    required int limit,
  }) async {
    if (client.auth.currentUser?.id != expectedUserId) {
      throw StateError('Authenticated account does not own the local replica');
    }
    final result = await client.rpc(
      'kv_sync_list_personal_page',
      params: {
        'p_entity': kind,
        'p_after_id': afterId,
        'p_limit': limit,
      },
    );
    if (client.auth.currentUser?.id != expectedUserId) {
      throw StateError('Account changed during cloud page download');
    }
    return PersonalCloudPage.parse(result, kind);
  }
}

class PersonalPullReport {
  const PersonalPullReport({
    required this.downloadedItems,
    required this.downloadedCollections,
    required this.pages,
  });

  final int downloadedItems;
  final int downloadedCollections;
  final int pages;
}

/// Manual first-run protocol for an eventual continuous private change feed.
/// A complete scan handles more than the former LIMIT 100, and resumes at a
/// committed cursor after interruption. No offline writes are touched.
class PagedPersonalPullEngine {
  const PagedPersonalPullEngine({
    required this.replica,
    required this.transport,
    required this.accountIsCurrent,
    this.pageSize = 100,
  }) : assert(pageSize > 0 && pageSize <= 200);

  final PagedPersonalReplica replica;
  final PersonalPageTransport transport;
  final bool Function() accountIsCurrent;
  final int pageSize;

  Future<PersonalPullReport> pull() async {
    if (!accountIsCurrent()) {
      throw StateError('Cannot download another account\'s private records');
    }
    var pages = 0;
    var items = 0;
    var collections = 0;
    for (final kind in ['collection', 'item']) {
      var state = await replica.progress(kind);
      if (state.complete) {
        // Start a new scan to discover changed revisions. Old rows are not
        // purged: snapshot gaps must never be interpreted as deletions.
        await replica.beginRescan(kind);
        state = await replica.progress(kind);
      }
      while (true) {
        if (!accountIsCurrent()) {
          throw StateError('Account changed before cloud page download');
        }
        final page = await transport.fetchPage(
          kind: kind,
          afterId: state.afterId,
          limit: pageSize,
        ).timeout(const Duration(seconds: 20));
        if (!accountIsCurrent()) {
          throw StateError('Account changed during cloud page download');
        }
        await replica.acceptPage(
          kind: kind,
          requestedAfterId: state.afterId,
          page: page,
        );
        pages++;
        if (kind == 'item') {
          items += page.rows.length;
        } else {
          collections += page.rows.length;
        }
        if (!page.hasMore) break;
        state = await replica.progress(kind);
      }
    }
    return PersonalPullReport(
      downloadedItems: items,
      downloadedCollections: collections,
      pages: pages,
    );
  }
}
