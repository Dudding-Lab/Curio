import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef CollectionScope = ({String householdId, String collectionId});

final collectionItemsProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, CollectionScope>((ref, scope) async {
  final client = Supabase.instance.client;
  final collection = await client
      .from('collections')
      .select('id')
      .eq('id', scope.collectionId)
      .eq('household_id', scope.householdId)
      .maybeSingle();
  if (collection == null) {
    throw StateError('Sammlung nicht verfügbar');
  }

  // Page through the API rather than silently losing objects above its limit.
  final items = <Map<String, dynamic>>[];
  const pageSize = 100;
  for (var offset = 0;; offset += pageSize) {
    final page = await client
        .from('items')
        .select('id,title,description,isbn,authors')
        .eq('collection_id', scope.collectionId)
        .order('created_at', ascending: false)
        .order('id')
        .range(offset, offset + pageSize - 1);
    items.addAll(List<Map<String, dynamic>>.from(page));
    if (page.length < pageSize) break;
  }
  return items;
});

class CollectionItemsScreen extends ConsumerStatefulWidget {
  final String householdId;
  final String collectionId;
  final String? collectionName;

  const CollectionItemsScreen({
    super.key,
    required this.householdId,
    required this.collectionId,
    this.collectionName,
  });

  @override
  ConsumerState<CollectionItemsScreen> createState() =>
      _CollectionItemsScreenState();
}

class _CollectionItemsScreenState
    extends ConsumerState<CollectionItemsScreen> {
  bool _creating = false;

  CollectionScope get _scope => (
        householdId: widget.householdId,
        collectionId: widget.collectionId,
      );

  Future<void> _createItem() async {
    if (_creating) return;
    final scope = _scope;
    setState(() => _creating = true);
    try {
      final data = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (context) => const _CreateItemDialog(),
      );
      if (!mounted || data == null || scope != _scope) return;

      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user == null) throw StateError('Anmeldung erforderlich');
      final collection = await client
          .from('collections')
          .select('id')
          .eq('id', scope.collectionId)
          .eq('household_id', scope.householdId)
          .maybeSingle();
      if (!mounted) return;
      if (collection == null) throw StateError('Sammlung nicht verfügbar');
      if (client.auth.currentUser?.id != user.id) {
        throw StateError('Anmeldung geändert');
      }
      await client.from('items').insert({
        ...data,
        'collection_id': scope.collectionId,
        'created_by': user.id,
      });
      if (!mounted) return;
      ref.invalidate(collectionItemsProvider(scope));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Objekt wurde angelegt.')),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(
            'Objekt konnte nicht gespeichert werden. Bitte erneut versuchen.',
          )),
        );
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(collectionItemsProvider(_scope));
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.collectionName ?? 'Objekte'),
        actions: [
          IconButton(
            tooltip: 'Aktualisieren',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(collectionItemsProvider(_scope)),
          ),
        ],
      ),
      body: items.when(
        data: (rows) {
          if (rows.isEmpty) {
            return const Center(child: Text('Noch keine Objekte vorhanden.'));
          }
          return ListView.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final item = rows[index];
              final details = [
                item['authors'] as String?,
                item['isbn'] == null ? null : 'ISBN: ${item['isbn']}',
                item['description'] as String?,
              ].whereType<String>().where((s) => s.isNotEmpty).join('\n');
              return ListTile(
                leading: const Icon(Icons.inventory_2_outlined),
                title: Text(item['title'] as String? ?? 'Unbenannt'),
                subtitle: details.isEmpty ? null : Text(details),
                isThreeLine: details.contains('\n'),
              );
            },
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Objekte konnten nicht geladen werden.'),
              FilledButton(
                onPressed: () => ref.invalidate(collectionItemsProvider(_scope)),
                child: const Text('Erneut versuchen'),
              ),
            ],
          ),
        ),
      ),
      floatingActionButton: items.hasValue
          ? FloatingActionButton.extended(
              onPressed: _creating ? null : _createItem,
              icon: const Icon(Icons.add),
              label: Text(_creating ? 'Bitte warten' : 'Objekt anlegen'),
            )
          : null,
    );
  }
}

class _CreateItemDialog extends StatefulWidget {
  const _CreateItemDialog();

  @override
  State<_CreateItemDialog> createState() => _CreateItemDialogState();
}

class _CreateItemDialogState extends State<_CreateItemDialog> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _isbn = TextEditingController();
  final _authors = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _isbn.dispose();
    _authors.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    String? optional(TextEditingController controller) {
      final value = controller.text.trim();
      return value.isEmpty ? null : value;
    }
    Navigator.of(context).pop({
      'title': _title.text.trim(),
      'description': optional(_description),
      'isbn': optional(_isbn),
      'authors': optional(_authors),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Neues Objekt'),
        content: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _title,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Titel / Name *'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Bitte einen Namen eingeben.'
                      : null,
                ),
                TextFormField(
                  controller: _description,
                  decoration: const InputDecoration(labelText: 'Beschreibung'),
                  maxLines: 3,
                ),
                TextFormField(
                  controller: _authors,
                  decoration: const InputDecoration(labelText: 'Autor(en)'),
                ),
                TextFormField(
                  controller: _isbn,
                  decoration: const InputDecoration(labelText: 'ISBN'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Abbrechen'),
          ),
          FilledButton(onPressed: _submit, child: const Text('Anlegen')),
        ],
      );
}
