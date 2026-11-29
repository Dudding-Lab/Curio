import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/catalog_first_book_lookup.dart';
import '../data/konvuela_repository.dart';
import '../data/local_konvuela_store.dart';
import '../data/vision_suggestion_service.dart';

/// Online implementation of the shared editable item-capture workflow.
/// Durable offline draft/outbox support is tracked separately in ADR-0003.
class ItemCaptureScreen extends StatefulWidget {
  const ItemCaptureScreen({super.key, required this.repository, required this.localStore});

  final KonvuelaRepository repository;
  final LocalKonvuelaStore localStore;

  @override
  State<ItemCaptureScreen> createState() => _ItemCaptureScreenState();
}

class _ItemCaptureScreenState extends State<ItemCaptureScreen> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _isbn = TextEditingController();
  final Map<String, TextEditingController> _textFields = {};
  final Map<String, bool> _booleanFields = {};
  late final Future<List<Map<String, dynamic>>> _templates;
  String? _selectedCode;
  String? _suggestionSource;
  String? _error;
  bool _lookingUp = false;
  bool _analyzing = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _templates = _loadTemplates();
  }

  Future<List<Map<String, dynamic>>> _loadTemplates() async {
    final cached = await widget.localStore.cachedTemplates();
    try {
      final remote = await widget.repository.listStandardTemplates();
      await widget.localStore.cacheTemplates(remote);
      return remote;
    } catch (_) {
      // Never block manual capture merely because templates cannot refresh.
      if (cached.isNotEmpty) return cached;
      return [
        {
          'code': 'local_generic',
          'title': 'Allgemeines Objekt (offline)',
          'field_schema': <String, String>{},
        },
      ];
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _isbn.dispose();
    for (final controller in _textFields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Map<String, String> _schema(List<Map<String, dynamic>> templates) {
    final match = templates.where((row) => row['code'] == _selectedCode);
    if (match.isEmpty) return {};
    final fields = match.first['field_schema'];
    if (fields is! Map) return {};
    return fields.map((key, value) =>
        MapEntry(key.toString(), value.toString()));
  }

  void _chooseTemplate(String? code, List<Map<String, dynamic>> templates) {
    for (final controller in _textFields.values) {
      controller.dispose();
    }
    _textFields.clear();
    _booleanFields.clear();
    setState(() {
      _selectedCode = code;
      _suggestionSource = null;
      _error = null;
      final match = templates.where((t) => t['code'] == code);
      if (match.isEmpty) return;
      final raw = match.first['field_schema'];
      if (raw is! Map) return;
      for (final entry in raw.entries) {
        final key = entry.key.toString();
        if (entry.value == 'boolean') {
          _booleanFields[key] = false;
        } else {
          _textFields[key] = TextEditingController();
        }
      }
    });
  }

  void _applySuggestion({
    required String title,
    required Map<String, dynamic> attributes,
    required String source,
  }) {
    setState(() {
      _title.text = title;
      _suggestionSource = source;
      _error = null;
      for (final entry in attributes.entries) {
        if (_textFields.containsKey(entry.key)) {
          _textFields[entry.key]!.text = entry.value.toString();
        } else if (_booleanFields.containsKey(entry.key) && entry.value is bool) {
          _booleanFields[entry.key] = entry.value as bool;
        }
      }
      if (_textFields.containsKey('isbn') && _isbn.text.trim().isNotEmpty) {
        _textFields['isbn']!.text = _isbn.text.trim();
      }
    });
  }

  Future<void> _lookupBook(List<Map<String, dynamic>> templates) async {
    if (_isbn.text.trim().isEmpty) return;
    setState(() {
      _lookingUp = true;
      _error = null;
    });
    try {
      if (_selectedCode != 'book') _chooseTemplate('book', templates);
      final suggestions = await CatalogFirstBookLookup(
        Supabase.instance.client,
      ).findByIsbn(_isbn.text);
      if (!mounted) return;
      if (suggestions.isEmpty) {
        setState(() => _error =
            'Kein Treffer im Konvuela-Katalog oder in der externen Buchsuche. '
            'Du kannst die Daten selbst eingeben.');
        return;
      }
      final first = suggestions.first;
      _applySuggestion(
        title: first.title,
        attributes: {...first.attributes, 'isbn': _isbn.text.trim()},
        source: first.source == 'konvuela_catalog'
            ? 'Konvuela-Katalog'
            : 'Externe Buchdaten (Google Books)',
      );
    } catch (e) {
      if (mounted) setState(() => _error =
          'Die Suche konnte nicht abgeschlossen werden: $e. '
          'Du kannst das Objekt weiterhin manuell ausfüllen.');
    } finally {
      if (mounted) setState(() => _lookingUp = false);
    }
  }

  Future<void> _analyzeImage(List<Map<String, dynamic>> templates) async {
    if (_analyzing) return;
    setState(() {
      _analyzing = true;
      _error = null;
    });
    try {
      final result = await VisionSuggestionService(
        Supabase.instance.client,
      ).suggest(templates: templates);
      if (!mounted || result == null) return;
      if (_selectedCode != result.templateCode) {
        _chooseTemplate(result.templateCode, templates);
      }
      // AI may recognize a book identifier from the image. Its metadata
      // must go through the same catalog-first pipeline as manual ISBN input.
      if (result.templateCode == 'book' &&
          result.attributes['isbn'] is String &&
          (result.attributes['isbn'] as String).trim().isNotEmpty) {
        final isbn = (result.attributes['isbn'] as String).trim();
        _isbn.text = isbn;
        final books = await CatalogFirstBookLookup(
          Supabase.instance.client,
        ).findByIsbn(isbn);
        if (!mounted) return;
        if (books.isNotEmpty) {
          final book = books.first;
          _applySuggestion(
            title: book.title,
            attributes: {...result.attributes, ...book.attributes, 'isbn': isbn},
            source: book.source == 'konvuela_catalog'
                ? 'Konvuela-Katalog (nach KI-Erkennung)'
                : 'Externe Buchdaten (nach KI-Erkennung)',
          );
          return;
        }
      }
      _applySuggestion(
        title: result.title,
        attributes: result.attributes,
        source: 'KI-Bildanalyse (bitte prüfen)',
      );
    } catch (e) {
      if (mounted) setState(() => _error =
          'Die KI-Bildanalyse ist nicht verfügbar: $e. '
          'Die manuelle Eingabe bleibt möglich.');
    } finally {
      if (mounted) setState(() => _analyzing = false);
    }
  }

  Map<String, dynamic> _typedAttributes(Map<String, String> schema) {
    final result = <String, dynamic>{};
    for (final entry in schema.entries) {
      if (entry.value == 'boolean') {
        result[entry.key] = _booleanFields[entry.key] ?? false;
        continue;
      }
      final text = _textFields[entry.key]?.text.trim() ?? '';
      if (text.isEmpty) continue;
      if (entry.value == 'number') {
        final value = num.tryParse(text.replaceAll(',', '.'));
        if (value == null || !value.isFinite) {
          throw FormatException('Ungültige Zahl für ${entry.key}: $text');
        }
        result[entry.key] = value;
      } else if (entry.value == 'date') {
        if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text) ||
            DateTime.tryParse(text) == null) {
          throw FormatException(
              'Ungültiges Datum für ${entry.key} (JJJJ-MM-TT)');
        }
        result[entry.key] = text;
      } else {
        result[entry.key] = text;
      }
    }
    return result;
  }

  Future<void> _save(Map<String, String> schema) async {
    final code = _selectedCode;
    if (code == null) {
      setState(() => _error = 'Bitte zuerst einen Objekttyp auswählen.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final attributes = _typedAttributes(schema);
      // Save and outbox event commit atomically without requiring internet.
      // The UI's Save action verifies the accepted factual fields.
      await widget.localStore.saveVerifiedItem(
        standardCode: code,
        title: _title.text,
        description: _description.text,
        attributes: attributes,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error =
          'Speichern nicht möglich: $e. '
          'Die Eingaben bleiben in der Maske erhalten.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _templates,
      builder: (context, snapshot) {
        final templates = snapshot.data ?? const <Map<String, dynamic>>[];
        final schema = _schema(templates);
        return Scaffold(
          appBar: AppBar(title: const Text('Objekt erfassen')),
          body: snapshot.hasError
              ? Center(child: Text(
                  'Vorlagen konnten nicht geladen werden: ${snapshot.error}'))
              : snapshot.connectionState != ConnectionState.done
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        const Text('Online können Katalogdaten und KI-Vorschläge '
                            'übernommen werden. Alles bleibt bis zum Speichern '
                            'bearbeitbar.'),
                        const SizedBox(height: 16),
                        DropdownButtonFormField<String>(
                          initialValue: _selectedCode,
                          decoration:
                              const InputDecoration(labelText: 'Objekttyp'),
                          items: templates.map((row) => DropdownMenuItem(
                            value: row['code'].toString(),
                            child: Text(row['title']?.toString() ??
                                row['code'].toString()),
                          )).toList(),
                          onChanged: _saving
                              ? null
                              : (value) => _chooseTemplate(value, templates),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _isbn,
                          decoration: InputDecoration(
                            labelText: 'ISBN (Bücher)',
                            suffixIcon: IconButton(
                              tooltip: 'Zuerst Konvuela, dann externe Buchsuche',
                              icon: const Icon(Icons.search),
                              onPressed: _lookingUp || _saving
                                  ? null
                                  : () => _lookupBook(templates),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _analyzing || _saving
                              ? null
                              : () => _analyzeImage(templates),
                          icon: const Icon(Icons.auto_awesome),
                          label: Text(_analyzing
                              ? 'Foto wird analysiert …'
                              : 'KI-Vorschlag aus Foto'),
                        ),
                        if (_suggestionSource != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text('Vorschlag aus: $_suggestionSource. '
                                'Bitte Angaben prüfen und ggf. korrigieren.'),
                          ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _title,
                          maxLength: 200,
                          decoration:
                              const InputDecoration(labelText: 'Titel *'),
                        ),
                        TextField(
                          controller: _description,
                          maxLength: 5000,
                          minLines: 1,
                          maxLines: 3,
                          decoration: const InputDecoration(
                              labelText: 'Persönliche Beschreibung'),
                        ),
                        ...schema.entries.map((field) {
                          if (field.value == 'boolean') {
                            return SwitchListTile(
                              title: Text(field.key),
                              value: _booleanFields[field.key] ?? false,
                              onChanged: (value) => setState(
                                () => _booleanFields[field.key] = value),
                            );
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: TextField(
                              controller: _textFields[field.key],
                              keyboardType: field.value == 'number'
                                  ? TextInputType.number
                                  : TextInputType.text,
                              decoration: InputDecoration(
                                labelText: field.key,
                                helperText: field.value == 'date'
                                    ? 'JJJJ-MM-TT'
                                    : null,
                              ),
                            ),
                          );
                        }),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(_error!,
                                style: TextStyle(
                                    color: Theme.of(context).colorScheme.error)),
                          ),
                        const SizedBox(height: 20),
                        const Text('Speichern bestätigt die angezeigten '
                            'Sachinformationen. Katalogfähige Daten können '
                            'anschließend geprüft und anonymisiert in den '
                            'Online-Katalog übernommen werden.'),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _saving ? null : () => _save(schema),
                          icon: const Icon(Icons.save),
                          label: Text(_saving
                              ? 'Wird gespeichert …'
                              : 'Speichern und Angaben verifizieren'),
                        ),
                        const SizedBox(height: 12),
                        const Text('Auf diesem Gerät gespeichert. Die Übertragung zur '
                            'Cloud ist noch nicht aktiviert und wird erst mit '
                            'abgesicherter Synchronisierung freigegeben.'),
                      ],
                    ),
        );
      },
    );
  }
}
