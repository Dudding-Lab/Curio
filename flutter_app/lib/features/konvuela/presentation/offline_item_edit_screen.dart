import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/local_konvuela_store.dart';
import '../data/offline_verified_item_edits.dart';

/// Offline editor for either a never-sent local create or an authenticated
/// private full-cloud item with a server revision token. It performs no
/// network requests and never writes into the shared global catalog.
class OfflineItemEditScreen extends StatefulWidget {
  const OfflineItemEditScreen({
    super.key,
    required this.userId,
    required this.localStore,
    this.serverId,
    this.localCreateId,
  }) : assert((serverId == null) != (localCreateId == null));

  final String userId;
  final LocalKonvuelaStore localStore;
  final String? serverId;
  final String? localCreateId;

  @override
  State<OfflineItemEditScreen> createState() => _OfflineItemEditScreenState();
}

class _OfflineItemEditScreenState extends State<OfflineItemEditScreen> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _fields = <String, TextEditingController>{};
  final _booleans = <String, bool>{};
  final _fieldKinds = <String, String>{};
  bool _loading = true;
  bool _loadFailed = false;
  bool _saving = false;
  String? _error;
  String? _conflictReason;
  Map<String, dynamic>? _cloudComparison;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      if (Supabase.instance.client.auth.currentUser?.id != widget.userId) {
        throw StateError('Das angemeldete Konto hat sich geändert');
      }
      final edits = OfflineVerifiedItemEdits(widget.localStore);
      Map<String, dynamic>? row;
      if (widget.serverId != null) {
        row = await edits.itemForEditing(widget.serverId!);
        final issues = await edits.reviewRequired();
        for (final conflict in issues) {
          if (conflict['server_id'] == widget.serverId) {
            _conflictReason = conflict['reason'] as String?;
            final remote = conflict['remote'];
            if (remote is Map) {
              _cloudComparison = Map<String, dynamic>.from(remote);
            }
          }
        }
      } else {
        for (final local in await widget.localStore.listItems()) {
          if (local['id'] == widget.localCreateId) {
            row = local;
            break;
          }
        }
      }
      if (row == null) {
        throw StateError('Kein bearbeitbarer lokaler Datensatz vorhanden. '
            'Zuerst die vollständige private Cloud-Kopie abrufen.');
      }
      if (!mounted ||
          Supabase.instance.client.auth.currentUser?.id != widget.userId) {
        return;
      }
      _title.text = row['title']?.toString() ?? '';
      _description.text = row['description']?.toString() ?? '';
      final attributes = row['attributes'];
      if (attributes is Map) {
        for (final entry in attributes.entries) {
          final key = entry.key.toString();
          final value = entry.value;
          if (value is bool) {
            _booleans[key] = value;
            _fieldKinds[key] = 'boolean';
          } else {
            final kind = value is num
                ? 'number'
                : value is String
                    ? 'text'
                    : 'json';
            _fieldKinds[key] = kind;
            _fields[key] = TextEditingController(
              text: kind == 'json' ? jsonEncode(value) : value.toString(),
            );
          }
        }
      }
    } catch (e) {
      if (mounted) {
        _loadFailed = true;
        _error = 'Objekt konnte nicht geladen werden: $e';
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Map<String, dynamic> _readAttributes() {
    final result = <String, dynamic>{..._booleans};
    for (final entry in _fields.entries) {
      final key = entry.key;
      final value = entry.value.text;
      switch (_fieldKinds[key]) {
        case 'number':
          final number = num.tryParse(value.replaceAll(',', '.'));
          if (number == null || !number.isFinite) {
            throw FormatException('Ungültige Zahl für $key');
          }
          result[key] = number;
        case 'json':
          result[key] = jsonDecode(value);
        default:
          result[key] = value;
      }
    }
    return result;
  }

  Future<void> _save() async {
    if (_saving || _loading || _loadFailed || _conflictReason != null) {
      return;
    }
    if (Supabase.instance.client.auth.currentUser?.id != widget.userId) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final attributes = _readAttributes();
      if (widget.serverId != null) {
        await OfflineVerifiedItemEdits(widget.localStore).save(
          serverId: widget.serverId!,
          title: _title.text,
          description: _description.text,
          attributes: attributes,
        );
      } else {
        await widget.localStore.reviseUnsentItem(
          localId: widget.localCreateId!,
          title: _title.text,
          description: _description.text,
          attributes: attributes,
        );
      }
      if (!mounted ||
          Supabase.instance.client.auth.currentUser?.id != widget.userId) {
        return;
      }
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() =>
          _error = 'Änderung nicht gespeichert: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Objekt offline bearbeiten')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'Alle Änderungen bleiben zunächst auf diesem Gerät. '
                  'Speichern bestätigt die angezeigten Sachinformationen. '
                  'Ein späterer Cloud-Abgleich prüft die Versionskennung.',
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _title,
                  enabled: !_loadFailed && _conflictReason == null,
                  maxLength: 200,
                  decoration: const InputDecoration(labelText: 'Titel *'),
                ),
                TextField(
                  controller: _description,
                  enabled: !_loadFailed && _conflictReason == null,
                  maxLength: 5000,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Persönliche Beschreibung',
                  ),
                ),
                ..._booleans.keys.map((key) => SwitchListTile(
                  title: Text(key),
                  value: _booleans[key] ?? false,
                  onChanged: _conflictReason == null && !_loadFailed
                      ? (value) => setState(() => _booleans[key] = value)
                      : null,
                )),
                ..._fields.entries.map((entry) => Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: TextField(
                    controller: entry.value,
                    enabled: !_loadFailed && _conflictReason == null,
                    keyboardType: _fieldKinds[entry.key] == 'number'
                        ? TextInputType.number
                        : TextInputType.text,
                    decoration: InputDecoration(
                      labelText: entry.key,
                      helperText: _fieldKinds[entry.key] == 'json'
                          ? 'JSON-Wert'
                          : null,
                    ),
                  ),
                )),
                if (_conflictReason != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _conflictReason == 'remote_deleted'
                        ? 'Konflikt: Dieses Objekt wurde in der Cloud gelöscht.'
                        : 'Möglicher Konflikt: Die Cloud-Version wurde '
                            'zwischenzeitlich verändert.',
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                  const Text(
                    'Die lokale Fassung bleibt erhalten. Kein automatisches '
                    'Überschreiben oder Löschen erfolgt.',
                  ),
                  if (_cloudComparison != null)
                    ListTile(
                      title: Text('Cloud: ${_cloudComparison!['title'] ?? 'Gelöscht'}'),
                      subtitle: Text(
                          _cloudComparison!['description']?.toString() ?? ''),
                    ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ],
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: _saving || _loadFailed ||
                          _conflictReason != null
                      ? null : _save,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(_saving
                      ? 'Wird lokal gespeichert …'
                      : 'Speichern und verifizieren'),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Der automatische Upload und die Konfliktauflösung bleiben '
                  'bis zur Sicherheitsfreigabe deaktiviert.',
                ),
              ],
            ),
    );
  }
}
