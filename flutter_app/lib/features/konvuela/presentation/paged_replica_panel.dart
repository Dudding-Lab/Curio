import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/local_konvuela_store.dart';
import '../data/paged_personal_pull.dart';
import '../data/paged_personal_replica.dart';
import '../data/personal_change_feed.dart';

class _ReplicaDashboard {
  const _ReplicaDashboard({
    required this.items,
    required this.collections,
    required this.itemProgress,
    required this.collectionProgress,
    required this.conflicts,
    required this.deleted,
    required this.changeProgress,
  });

  final int items;
  final int collections;
  final PersonalReplicaProgress itemProgress;
  final PersonalReplicaProgress collectionProgress;
  final int conflicts;
  final int deleted;
  final PersonalChangeProgress changeProgress;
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
    return _ReplicaDashboard(
      items: items.length,
      collections: collections.length,
      itemProgress: await replica.progress('item'),
      collectionProgress: await replica.progress('collection'),
      conflicts: conflicts.length,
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
              const SizedBox(height: 6),
              const Text('Diese Funktion benötigt die separat geprüfte '
                  'Supabase-Schnittstelle. Der globale Konvuela-Katalog '
                  'wird nicht lokal heruntergeladen.'),
            ],
          ),
        ),
      );
}
