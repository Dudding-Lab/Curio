import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/konvuela_repository.dart';
import '../data/local_konvuela_store.dart';
import '../data/offline_factory.dart';
import '../data/konvuela_sync_engine.dart';
import '../data/cloud_preview_service.dart';
import 'item_capture_screen.dart';
import 'offline_item_edit_screen.dart';
import 'paged_replica_panel.dart';
import 'private_recovery_screen.dart';

final konvuelaRepositoryProvider = Provider<KonvuelaRepository>(
  (ref) => KonvuelaRepository(Supabase.instance.client),
);

// The database provider is keyed by authenticated user to prevent switching
// accounts from accidentally reusing another user's local store.
final localKonvuelaStoreProvider =
    FutureProvider.family<LocalKonvuelaStore, String>(
  (ref, userId) async {
    final auth = Supabase.instance.client.auth;
    if (auth.currentUser?.id != userId) {
      throw StateError('Local data cannot be opened for another account');
    }
    final store = await LocalKonvuelaStore.openForUser(userId);
    if (auth.currentUser?.id != userId) {
      // A sign-out during an asynchronous open must not publish the old
      // private DB into the new account's Riverpod provider cache.
      await closeKonvuelaOfflineDatabase(userId);
      throw StateError('Account changed while opening local data');
    }
    return store;
  },
);

final localPersonalItemsProvider =
    FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>(
  (ref, userId) async {
    final store = await ref.watch(localKonvuelaStoreProvider(userId).future);
    return store.listItems();
  },
);

final localPersonalCollectionsProvider =
    FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>(
  (ref, userId) async {
    final store = await ref.watch(localKonvuelaStoreProvider(userId).future);
    return store.listCollections();
  },
);

final pendingSyncCountProvider =
    FutureProvider.autoDispose.family<int, String>((ref, userId) async {
  final store = await ref.watch(localKonvuelaStoreProvider(userId).future);
  return (await store.pendingOperations()).length;
});

// Remote previews are read-only and cached by authenticated account.
final cloudPreviewProvider =
    FutureProvider.autoDispose.family<CloudPreviewState, String>(
  (ref, userId) async {
    final client = Supabase.instance.client;
    final store = await ref.watch(localKonvuelaStoreProvider(userId).future);
    return CloudPreviewService(
      store: store,
      transport: SupabaseCloudPreviewTransport(
        client: client,
        repository: ref.read(konvuelaRepositoryProvider),
        expectedUserId: userId,
      ),
      accountIsCurrent: () => client.auth.currentUser?.id == userId,
    ).load();
  },
);

class KonvuelaHomeScreen extends ConsumerWidget {
  const KonvuelaHomeScreen({super.key});

  Future<void> _addCollection(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController();
    try {
      final name = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Neue persönliche Sammlung'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 200,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(controller.text.trim()),
              child: const Text('Erstellen'),
            ),
          ],
        ),
      );
      if (name == null || name.isEmpty) return;
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) throw StateError('Bitte erneut anmelden');
      final store = await ref.read(localKonvuelaStoreProvider(userId).future);
      if (Supabase.instance.client.auth.currentUser?.id != userId) {
        throw StateError('Konto während Speicherung gewechselt');
      }
      await store.saveCollection(title: name);
      ref.invalidate(localPersonalCollectionsProvider(userId));
      ref.invalidate(pendingSyncCountProvider(userId));
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Sammlung konnte nicht erstellt werden: $e')),
        );
      }
    } finally {
      controller.dispose();
    }
  }

  Future<void> _addItem(BuildContext context, WidgetRef ref) async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return;
    final localStore =
        await ref.read(localKonvuelaStoreProvider(userId).future);
    if (!context.mounted ||
        Supabase.instance.client.auth.currentUser?.id != userId) {
      return;
    }
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => ItemCaptureScreen(
          repository: ref.read(konvuelaRepositoryProvider),
          localStore: localStore,
        ),
      ),
    );
    if (saved == true) {
      ref.invalidate(cloudPreviewProvider(userId));
      ref.invalidate(localPersonalItemsProvider(userId));
      ref.invalidate(pendingSyncCountProvider(userId));
    }
  }

  Future<void> _editLocalItem(
    BuildContext context,
    WidgetRef ref,
    String userId,
    Map<String, dynamic> row,
  ) async {
    if (Supabase.instance.client.auth.currentUser?.id != userId) return;
    final store = await ref.read(localKonvuelaStoreProvider(userId).future);
    if (!context.mounted ||
        Supabase.instance.client.auth.currentUser?.id != userId) {
      return;
    }
    final pending = row['sync_state'] == 'pending';
    final id = pending ? row['id'] : row['server_id'];
    if (id is! String) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => OfflineItemEditScreen(
          userId: userId,
          localStore: store,
          localCreateId: pending ? id : null,
          serverId: pending ? null : id,
        ),
      ),
    );
    if (saved == true) {
      ref.invalidate(localPersonalItemsProvider(userId));
      ref.invalidate(pendingSyncCountProvider(userId));
    }
  }

  Future<void> _backupOfflineData(
    BuildContext context,
    WidgetRef ref,
    String userId,
  ) async {
    if (Supabase.instance.client.auth.currentUser?.id != userId) return;
    final store = await ref.read(localKonvuelaStoreProvider(userId).future);
    if (!context.mounted ||
        Supabase.instance.client.auth.currentUser?.id != userId) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => PrivateRecoveryScreen(
          key: ValueKey(userId),
          userId: userId,
          backupDatabase: store.internalDatabase,
        ),
      ),
    );
  }

  Future<void> _syncNow(
    BuildContext context,
    WidgetRef ref,
    String userId,
  ) async {
    // This method is reachable only in builds with the explicit release flag.
    if (Supabase.instance.client.auth.currentUser?.id != userId) return;
    final store = await ref.read(localKonvuelaStoreProvider(userId).future);
    final report = await KonvuelaSyncEngine(
      store: store,
      transport: SupabaseCreateSyncTransport(
        Supabase.instance.client,
        expectedUserId: userId,
      ),
    ).flushPending();
    if (!context.mounted ||
        Supabase.instance.client.auth.currentUser?.id != userId) {
      return;
    }
    ref.invalidate(localPersonalItemsProvider(userId));
    ref.invalidate(localPersonalCollectionsProvider(userId));
    ref.invalidate(pendingSyncCountProvider(userId));
    ref.invalidate(cloudPreviewProvider(userId));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(
        '${report.synchronized} synchronisiert, '
        '${report.remaining} ausstehend'
        '${report.failed > 0 ? ' (Übertragung unterbrochen)' : ''}.',
      )),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) {
      return const Scaffold(
        body: Center(child: Text('Bitte erneut anmelden.')),
      );
    }
    final cloudPreview = ref.watch(cloudPreviewProvider(userId));
    final collections = cloudPreview.whenData((preview) => preview.collections);
    final localCollections = ref.watch(localPersonalCollectionsProvider(userId));
    final items = cloudPreview.whenData((preview) => preview.items);
    final localItems = ref.watch(localPersonalItemsProvider(userId));
    final pendingCount = ref.watch(pendingSyncCountProvider(userId));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Konvuela – Persönlicher Bereich'),
        actions: [
          IconButton(
            tooltip: 'Einstellungen – Darstellung',
            icon: const Icon(Icons.palette_outlined),
            onPressed: () => context.push('/settings/appearance'),
          ),
          if (const bool.fromEnvironment(
                'KONVUELA_RECOVERY_UI_ENABLED', defaultValue: false) &&
              const bool.fromEnvironment(
                'KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED', defaultValue: false))
            IconButton(
              tooltip: 'Private Sicherung (Testmodus)',
              icon: const Icon(Icons.enhanced_encryption_outlined),
              onPressed: () => _backupOfflineData(context, ref, userId),
            ),
          // Deliberately off by default. The new RPC exists only as a
          // migration proposal pending backup, review and server deployment.
          if (const bool.fromEnvironment('KONVUELA_SYNC_ENABLED',
              defaultValue: false))
            IconButton(
              tooltip: 'Ausstehende Änderungen synchronisieren',
              icon: const Icon(Icons.cloud_upload_outlined),
              onPressed: () => _syncNow(context, ref, userId),
            ),
          IconButton(
            tooltip: 'Neues Objekt erfassen',
            icon: const Icon(Icons.add_box_outlined),
            onPressed: () => _addItem(context, ref),
          ),
          IconButton(
            tooltip: 'Aktualisieren',
            onPressed: () {
              ref.invalidate(cloudPreviewProvider(userId));
              ref.invalidate(localPersonalCollectionsProvider(userId));
              ref.invalidate(cloudPreviewProvider(userId));
              ref.invalidate(localPersonalItemsProvider(userId));
              ref.invalidate(pendingSyncCountProvider(userId));
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          pendingCount.when(
            data: (count) => ListTile(
              leading: const Icon(Icons.cloud_upload_outlined),
              title: Text('$count Änderung(en) warten auf Cloud-Abgleich'),
              subtitle: const Text(
                'Synchronisierung wird erst nach den Server-Sicherheitstests aktiviert.',
              ),
            ),
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => const ListTile(
              title: Text('Synchronisierungsstatus nicht verfügbar'),
            ),
          ),
          cloudPreview.when(
            data: (preview) => ListTile(
              leading: Icon(preview.isFresh
                  ? Icons.cloud_done_outlined
                  : Icons.cloud_off_outlined),
              title: Text(preview.isFresh
                  ? 'Cloud-Übersicht abgerufen'
                  : 'Cloud-Übersicht aus lokalem Zwischenspeicher'),
              subtitle: Text(
                'Nur 100 Einträge je Cloud-Abfrage; ältere Cacheeinträge '
                'können veraltet sein. '
                '${preview.potentialConflicts} mögliche '
                'Titel-/Beschreibungsabweichung(en). '
                'Offline-Änderungen bleiben erhalten.',
              ),
            ),
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => ListTile(
              title: const Text('Cloud-Übersicht nicht verfügbar'),
              subtitle: Text(e.toString()),
            ),
          ),
          // The new server endpoint is a STAGED PROPOSAL ONLY. Keep this
          // guarded until it passes backup, staging and two-user tests.
          if (const bool.fromEnvironment('KONVUELA_PAGED_PULL_ENABLED',
              defaultValue: false))
            ref.watch(localKonvuelaStoreProvider(userId)).when(
              data: (store) => PagedReplicaPanel(
                key: ValueKey(userId),
                userId: userId,
                localStore: store,
              ),
              loading: () => const LinearProgressIndicator(),
              error: (error, _) => const ListTile(
                title: Text('Privater Cloud-Abgleich nicht verfügbar'),
              ),
            ),
          const Divider(),
          Text('Lokale Sammlungen',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          localCollections.when(
            data: (rows) => rows.isEmpty
                ? const ListTile(title: Text('Noch keine lokalen Sammlungen'))
                : Column(children: rows.map((row) => ListTile(
                    leading: const Icon(Icons.folder_copy_outlined),
                    title: Text(row['title']?.toString() ?? 'Unbenannt'),
                    subtitle: Text(row['sync_state'] == 'synced'
                        ? 'Mit der Cloud synchronisiert'
                        : 'Lokal gesichert – Cloud-Abgleich ausstehend'),
                  )).toList()),
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => ListTile(
                title: Text('Lokale Sammlungen nicht verfügbar: $e')),
          ),
          const SizedBox(height: 24),
          Text('Cloud-Sammlungen (schreibgeschützte Übersicht)',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          collections.when(
            data: (rows) => rows.isEmpty
                ? const ListTile(title: Text('Noch keine persönlichen Sammlungen'))
                : Column(
                    children: rows.map((row) => ListTile(
                      leading: const Icon(Icons.collections_bookmark_outlined),
                      title: Text(row['title']?.toString() ?? 'Unbenannt'),
                    )).toList(),
                  ),
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => ListTile(
              title: const Text('Sammlungen konnten nicht geladen werden'),
              subtitle: Text(e.toString()),
              trailing: IconButton(
                icon: const Icon(Icons.refresh),
                onPressed: () => ref.invalidate(cloudPreviewProvider(userId)),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text('Auf diesem Gerät gespeichert',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          localItems.when(
            data: (rows) => rows.isEmpty
                ? const ListTile(title: Text('Noch keine lokalen Objekte'))
                : Column(
                    children: rows.map((row) => ListTile(
                      leading: const Icon(Icons.phone_android),
                      title: Text(row['title']?.toString() ?? 'Unbenannt'),
                      subtitle: Text(row['sync_state'] == 'synced'
                          ? 'Cloud-Bestätigung erhalten'
                          : 'Lokal gesichert – Cloud-Abgleich ausstehend'),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => _editLocalItem(context, ref, userId, row),
                    )).toList(),
                  ),
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => ListTile(title: Text(
                'Lokaler Speicher nicht verfügbar: $e')),
          ),
          const SizedBox(height: 24),
          Text('Cloud-Objekte (schreibgeschützte Übersicht)',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          items.when(
            data: (rows) => rows.isEmpty
                ? const ListTile(title: Text('Noch keine Objekte'))
                : Column(
                    children: rows.map((row) => ListTile(
                      leading: const Icon(Icons.inventory_2_outlined),
                      title: Text(row['title']?.toString() ?? 'Unbenannt'),
                      subtitle: Text(row['description']?.toString() ?? ''),
                    )).toList(),
                  ),
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => ListTile(
              title: const Text('Objekte konnten nicht geladen werden'),
              subtitle: Text(e.toString()),
              trailing: IconButton(
                icon: const Icon(Icons.refresh),
                onPressed: () => ref.invalidate(cloudPreviewProvider(userId)),
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addCollection(context, ref),
        label: const Text('Sammlung'),
        icon: const Icon(Icons.add),
      ),
    );
  }
}
