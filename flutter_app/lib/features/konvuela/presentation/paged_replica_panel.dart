import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/local_konvuela_store.dart';
import '../data/paged_personal_pull.dart';
import '../data/paged_personal_replica.dart';
import '../data/personal_change_feed.dart';
import '../data/offline_verified_item_edits.dart';
import '../data/verified_item_edit_sync.dart';
import 'offline_item_edit_screen.dart';

class _ReplicaDashboard {
  const _ReplicaDashboard({
    required this.items,
    required this.collections,
    required this.itemProgress,
    required this.collectionProgress,
    required this.conflicts,
    required this.deleted,
    required this.changeProgress,
    required this.editableItems,
    required this.localEdits,
    required this.review,
  });

  final int items;
  final int collections;
  final PersonalReplicaProgress itemProgress;
  final PersonalReplicaProgress collectionProgress;
  final int conflicts;
  final int deleted;
  final PersonalChangeProgress changeProgress;
  final List<Map<String, dynamic>> editableItems;
  final List<Map<String, dynamic>> localEdits;
  final List<Map<String, dynamic>> review;
}

/// Deliberately behind KONVUELA_PAGED_PULL_ENABLED, default false.
/// The proposed Supabase RPC does not exist in production until explicitly
/// reviewed and deployed after a verified restorable backup.
class PagedReplicaPanel extends StatefulWidget {
  const PagedReplicaPanel({
    super.key,
    required this.userId,
    required this.localStore,
  });

  final String userId;
  final LocalKonvuelaStore localStore;

  @override
  State<PagedReplicaPanel> createState() => _PagedReplicaPanelState();
}

class _PagedReplicaPanelState extends State<PagedReplicaPanel> {
  late Future<_ReplicaDashboard> _dashboard;
  bool _downloading = false;

  @override
  void initState() {
    super.initState();
    _dashboard = _read();
  }

  Future<_ReplicaDashboard> _read() async {
    final replica = PagedPersonalReplica(widget.localStore);
    final items = await replica.cachedRecords('item');
    final collections = await replica.cachedRecords('collection');
    final allItems =
        await replica.cachedRecords('item', includeDeleted: true);
    final allCollections =
        await replica.cachedRecords('collection', includeDeleted: true);
    final conflicts = await replica.potentialConflicts(widget.localStore);
    final editStore = OfflineVerifiedItemEdits(widget.localStore);
    final editableItems = await editStore.editableCloudItems();
    final localEdits = await editStore.localEdits();
    final review = await editStore.reviewRequired();
    return _ReplicaDashboard(
      items: items.length,
      collections: collections.length,
      itemProgress: await replica.progress('item'),
      collectionProgress: await replica.progress('collection'),
      conflicts: conflicts.length,
      editableItems: editableItems,
      localEdits: localEdits,
      review: review,
      changeProgress: await PersonalChangeReplica(widget.localStore).progress(),
      deleted: allItems.length + allCollections.length -
          items.length - collections.length,
    );
  }

  Future<void> _pull() async {
    final client = Supabase.instance.client;
    if (_downloading || client.auth.currentUser?.id != widget.userId) {
      return;
    }
    setState(() => _downloading = true);
    try {
      final report = await PagedPersonalPullEngine(
        replica: PagedPersonalReplica(widget.localStore),
        transport: SupabasePersonalPageTransport(
          client: client,
          expectedUserId: widget.userId,
        ),
        accountIsCurrent: () => client.auth.currentUser?.id == widget.userId,
      ).pull();
      if (!mounted || client.auth.currentUser?.id != widget.userId) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Cloud-Abgleich: ${report.downloadedItems} Objekte, '
            '${report.downloadedCollections} Sammlungen '
            'in ${report.pages} Seite(n) verarbeitet.'),
      ));
    } catch (error) {
      if (!mounted || client.auth.currentUser?.id != widget.userId) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Cloud-Download unterbrochen. Der letzte gesicherte '
            'Fortsetzungspunkt bleibt erhalten.'),
      ));
    } finally {
      if (mounted) {
        setState(() {
          _downloading = false;
          _dashboard = _read();
        });
      }
    }
  }

  /// Only accessible in an explicitly staged build where BOTH the paged
  /// bootstrap RPC and the private change-feed RPC have been deployed.
  Future<void> _pullChanges() async {
    final client = Supabase.instance.client;
    if (_downloading || client.auth.currentUser?.id != widget.userId) {
      return;
    }
    setState(() => _downloading = true);
    try {
      final report = await PersonalChangePullEngine(
        replica: PersonalChangeReplica(widget.localStore),
        transport: SupabasePersonalChangeTransport(
          client: client,
          expectedUserId: widget.userId,
        ),
        accountIsCurrent: () => client.auth.currentUser?.id == widget.userId,
      ).poll();
      if (!mounted || client.auth.currentUser?.id != widget.userId) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Privater Änderungsabgleich: '
            '${report.eventsApplied} Ereignisse in '
            '${report.pages} Seite(n); Stand ${report.cursor}.'),
      ));
    } catch (_) {
      if (!mounted || client.auth.currentUser?.id != widget.userId) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Änderungsabgleich unterbrochen. Der bereits '
            'bestätigte Fortsetzungspunkt bleibt erhalten.'),
      ));
    } finally {
      if (mounted) {
        setState(() {
          _downloading = false;
          _dashboard = _read();
        });
      }
    }
  }

  Future<void> _editItem(String serverId) async {
    if (_downloading ||
        Supabase.instance.client.auth.currentUser?.id != widget.userId) {
      return;
    }
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => OfflineItemEditScreen(
          userId: widget.userId,
          localStore: widget.localStore,
          serverId: serverId,
        ),
      ),
    );
    if (saved == true && mounted) {
      setState(() => _dashboard = _read());
    }
  }

  void _showReview(Map<String, dynamic> review) {
    final local = review['local'] as Map?;
    final cloud = review['remote'] as Map?;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Änderungskonflikt prüfen'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Lokale bestätigte Fassung:',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              Text(local?['title']?.toString() ?? 'Unbekannt'),
              Text(local?['description']?.toString() ?? ''),
              const SizedBox(height: 12),
              const Text('Zuletzt abgerufene Cloud-Fassung:',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              Text(cloud?['deleted_at'] != null
                  ? 'In der Cloud gelöscht'
                  : cloud?['title']?.toString() ?? 'Nicht verfügbar'),
              Text(cloud?['description']?.toString() ?? ''),
              const SizedBox(height: 12),
              const Text('Keine Fassung wird automatisch verworfen. '
                  'Der Konflikt bleibt erhalten, bis die spätere '
                  'Zusammenführungsfunktion freigegeben ist.'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Schließen'),
          ),
        ],
      ),
    );
  }

  Future<void> _syncEdits() async {
    if (_downloading ||
        Supabase.instance.client.auth.currentUser?.id != widget.userId) {
      return;
    }
    setState(() => _downloading = true);
    try {
      final report = await VerifiedItemEditSyncEngine(
        store: widget.localStore,
        edits: OfflineVerifiedItemEdits(widget.localStore),
        transport: SupabaseVerifiedItemEditTransport(
          client: Supabase.instance.client,
          expectedUserId: widget.userId,
        ),
      ).flushPending();
      if (!mounted ||
          Supabase.instance.client.auth.currentUser?.id != widget.userId) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${report.synchronized} Bearbeitung(en) synchronisiert; '
            '${report.conflicts} neue Konflikte, '
            '${report.remaining} ausstehend.'),
      ));
    } catch (_) {
      if (!mounted ||
          Supabase.instance.client.auth.currentUser?.id != widget.userId) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Bearbeitungsabgleich nicht verfügbar. '
            'Die lokalen Änderungen bleiben erhalten.'),
      ));
    } finally {
      if (mounted) {
        setState(() {
          _downloading = false;
          _dashboard = _read();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Vollständige private Cloud-Kopie (Testmodus)',
                  style: Theme.of(context).textTheme.titleMedium),
              const Text('Schreibgeschützte Datenkopie mit Revisionen '
                  'und Löschmarkierungen; ausstehende Offline-Eingaben '
                  'bleiben unverändert.'),
              const SizedBox(height: 8),
              FutureBuilder<_ReplicaDashboard>(
                future: _dashboard,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Text('Lokale Cloud-Kopie nicht lesbar.');
                  }
                  final data = snapshot.data;
                  if (data == null) return const LinearProgressIndicator();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Cloud-Kopie: ${data.items} Objekte, '
                          '${data.collections} Sammlungen, '
                          '${data.deleted} Löschmarkierungen.'),
                      Text('Mögliche Konflikte: ${data.conflicts} '
                          '(keine automatische Überschreibung).'),
                      Text('Privater Änderungsstand: '
                          '${data.changeProgress.afterSeq}'
                          '${data.changeProgress.active ? ' (inkrementell)' : ' (noch nicht initialisiert)'}.'),

                      Text('Objekte: ${data.itemProgress.complete ? 'Seiten vollständig' : 'Abruf offen'}; '
                          'Sammlungen: ${data.collectionProgress.complete ? 'Seiten vollständig' : 'Abruf offen'}.'),
                      const SizedBox(height: 12),
                      Text('Offline-Bearbeitungen: ${data.localEdits.length}'),
                      if (data.review.isNotEmpty)
                        const Text('Achtung: Mögliche Versionskonflikte '
                            'müssen einzeln geprüft werden.'),
                      for (final issue in data.review)
                        ListTile(
                          leading: const Icon(Icons.warning_amber_outlined),
                          title: Text('Konflikt: '
                              '${(issue['local'] as Map?)?['title'] ?? 'Objekt'}'),
                          subtitle: Text(issue['reason'] == 'remote_deleted'
                              ? 'In der Cloud gelöscht'
                              : 'Cloud-Version weicht ab'),
                          trailing: const Icon(Icons.compare_arrows_outlined),
                          onTap: () => _showReview(issue),
                        ),
                      if (data.localEdits.isNotEmpty) ...[
                        const Text('Lokal bestätigte Bearbeitungen:'),
                        ...data.localEdits.map((draft) => ListTile(
                          leading: const Icon(Icons.edit_note),
                          title: Text(draft['title']?.toString() ?? 'Objekt'),
                          subtitle: Text(draft['sync_state'] == 'synced'
                              ? 'Cloud-Bestätigung erhalten'
                              : draft['sync_state'] == 'conflict'
                                  ? 'Konflikt – lokale Fassung erhalten'
                                  : 'Lokal gespeichert – Upload ausstehend'),
                          onTap: () => _editItem(draft['server_id'] as String),
                        )),
                      ],
                      if (data.editableItems.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        const Text('Cloud-Objekte offline bearbeiten:'),
                        SizedBox(
                          height: 240,
                          child: ListView.builder(
                            itemCount: data.editableItems.length,
                            itemBuilder: (context, index) {
                              final item = data.editableItems[index];
                              return ListTile(
                                leading: const Icon(Icons.edit_outlined),
                                title: Text(item['title']?.toString() ?? 'Objekt'),
                                subtitle: const Text(
                                  'Private Cloud-Kopie · offline bearbeitbar',
                                ),
                                onTap: () => _editItem(item['server_id'] as String),
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              FutureBuilder<_ReplicaDashboard>(
                future: _dashboard,
                builder: (context, snapshot) => FilledButton.icon(
                  onPressed: _downloading ||
                          snapshot.data?.changeProgress.active == true
                      ? null
                      : _pull,
                  icon: const Icon(Icons.cloud_download_outlined),
                  label: const Text('Private Cloud-Erstkopie laden'),
                ),
              ),
              if (const bool.fromEnvironment(
                  'KONVUELA_CHANGE_FEED_ENABLED', defaultValue: false))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton.icon(
                    onPressed: _downloading ? null : _pullChanges,
                    icon: const Icon(Icons.sync),
                    label: const Text('Neue private Änderungen abrufen'),
                  ),
                ),
              if (const bool.fromEnvironment(
                  'KONVUELA_VERIFIED_EDIT_SYNC_ENABLED',
                  defaultValue: false))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton.icon(
                    onPressed: _downloading ? null : _syncEdits,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: const Text('Bestätigte Bearbeitungen hochladen'),
                  ),
                ),
              const SizedBox(height: 6),
              const Text('Diese Funktion benötigt die separat geprüfte '
                  'Supabase-Schnittstelle. Der globale Konvuela-Katalog '
                  'wird nicht lokal heruntergeladen.'),
            ],
          ),
        ),
      );
}
