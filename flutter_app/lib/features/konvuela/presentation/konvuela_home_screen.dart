import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/konvuela_repository.dart';
import '../data/local_konvuela_store.dart';
import 'item_capture_screen.dart';

final konvuelaRepositoryProvider = Provider<KonvuelaRepository>(
  (ref) => KonvuelaRepository(Supabase.instance.client),
);

final localKonvuelaStoreProvider = FutureProvider<LocalKonvuelaStore>((ref) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) throw StateError('Authentication required');
  return LocalKonvuelaStore.openForUser(userId);
});

final localPersonalItemsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>(
  (ref) async {
    final store = await ref.watch(localKonvuelaStoreProvider.future);
    return store.listItems();
  },
);

final localPersonalCollectionsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>(
  (ref) async {
    final store = await ref.watch(localKonvuelaStoreProvider.future);
    return store.listCollections();
  },
);

final personalCollectionsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>(
  (ref) => ref.read(konvuelaRepositoryProvider).listCollections(),
);

final personalItemsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>(
  (ref) => ref.read(konvuelaRepositoryProvider).listItems(),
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
      final store = await ref.read(localKonvuelaStoreProvider.future);
      await store.saveCollection(title: name);
      ref.invalidate(localPersonalCollectionsProvider);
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
    final localStore = await ref.read(localKonvuelaStoreProvider.future);
    if (!context.mounted) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => ItemCaptureScreen(
          repository: ref.read(konvuelaRepositoryProvider),
          localStore: localStore,
        ),
      ),
    );
    if (saved == true) {
      ref.invalidate(personalItemsProvider);
      ref.invalidate(localPersonalItemsProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final collections = ref.watch(personalCollectionsProvider);
    final localCollections = ref.watch(localPersonalCollectionsProvider);
    final items = ref.watch(personalItemsProvider);
    final localItems = ref.watch(localPersonalItemsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Konvuela – Persönlicher Bereich'),
        actions: [
          IconButton(
            tooltip: 'Neues Objekt erfassen',
            icon: const Icon(Icons.add_box_outlined),
            onPressed: () => _addItem(context, ref),
          ),
          IconButton(
            tooltip: 'Aktualisieren',
            onPressed: () {
              ref.invalidate(personalCollectionsProvider);
              ref.invalidate(localPersonalCollectionsProvider);
              ref.invalidate(personalItemsProvider);
              ref.invalidate(localPersonalItemsProvider);
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Lokale Sammlungen',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          localCollections.when(
            data: (rows) => rows.isEmpty
                ? const ListTile(title: Text('Noch keine lokalen Sammlungen'))
                : Column(children: rows.map((row) => ListTile(
                    leading: const Icon(Icons.folder_copy_outlined),
                    title: Text(row['title']?.toString() ?? 'Unbenannt'),
                    subtitle: const Text('Lokal gesichert – Cloud-Abgleich ausstehend'),
                  )).toList()),
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => ListTile(
                title: Text('Lokale Sammlungen nicht verfügbar: $e')),
          ),
          const SizedBox(height: 24),
          Text('Bereits in Supabase gespeicherte Sammlungen',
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
                onPressed: () => ref.invalidate(personalCollectionsProvider),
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
                      subtitle: const Text('Lokal gesichert – Cloud-Abgleich ausstehend'),
                    )).toList(),
                  ),
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => ListTile(title: Text(
                'Lokaler Speicher nicht verfügbar: $e')),
          ),
          const SizedBox(height: 24),
          Text('Bereits in Supabase gespeicherte Objekte',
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
                onPressed: () => ref.invalidate(personalItemsProvider),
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
