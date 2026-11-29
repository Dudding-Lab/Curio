import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:sembast/sembast.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/private_recovery_session.dart';
import '../data/recovery_document_gateway.dart';
import '../data/recovery_target.dart';

/// Explicit opt-in test UI only. No private text is shown from the archive.
/// Does not exist in normal builds unless BOTH recovery and v2 flags are on.
class PrivateRecoveryScreen extends StatefulWidget {
  const PrivateRecoveryScreen({
    super.key,
    required this.userId,
    this.backupDatabase,
  });

  final String userId;
  final Database? backupDatabase;

  @override
  State<PrivateRecoveryScreen> createState() => _PrivateRecoveryScreenState();
}

class _PrivateRecoveryScreenState extends State<PrivateRecoveryScreen> {
  final _passphrase = TextEditingController();
  final _confirmPassphrase = TextEditingController();
  late final PrivateRecoverySession _session;
  late final StreamSubscription<AuthState> _authSubscription;
  SavedRecoveryCheckpoint? _saved;
  RecoveryFilePreview? _restorePreview;
  bool _busy = false;
  String? _message;

  bool get _authorized =>
      Supabase.instance.client.auth.currentUser?.id == widget.userId;

  bool get _backup => widget.backupDatabase != null;

  @override
  void initState() {
    super.initState();
    _session = PrivateRecoverySession(
      documents: const PickerRecoveryDocumentGateway(),
      accountIsCurrent: (accountId) =>
          Supabase.instance.client.auth.currentUser?.id == accountId,
    );
    _authSubscription =
        Supabase.instance.client.auth.onAuthStateChange.listen((event) {
      if (event.session?.user.id != widget.userId) {
        // The previous account must not leave an unencrypted passphrase or
        // selected recovery archive in a mounted route after sign-out.
        _clearSensitiveInputs();
        if (mounted) setState(() {});
      }
    });
  }

  void _clearSensitiveInputs() {
    _passphrase.clear();
    _confirmPassphrase.clear();
    _saved = null;
    final preview = _restorePreview;
    _restorePreview = null;
    // Best-effort zeroing of the separately allocated selected archive;
    // the VM may retain copies, so this is not a hardware memory wipe.
    if (preview != null) {
      preview.bytes.fillRange(0, preview.bytes.length, 0);
    }
  }

  @override
  void dispose() {
    unawaited(_authSubscription.cancel());
    _clearSensitiveInputs();
    _passphrase.dispose();
    _confirmPassphrase.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy || !_authorized) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await operation();
    } catch (_) {
      if (mounted) {
        setState(() {
          _message = 'Vorgang nicht abgeschlossen. Die vorhandenen Daten '
              'wurden nicht automatisch gelöscht. Bitte Eingaben, Datei '
              'und freien Ziel-Speicher prüfen.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() => _run(() async {
        if (!_backup || _passphrase.text != _confirmPassphrase.text) {
          throw StateError('Passphrase confirmation does not match');
        }
        final checkpoint = await _session.save(
          encryptedDatabase: widget.backupDatabase!,
          accountId: widget.userId,
          recoveryPassphrase: _passphrase.text,
        );
        if (!mounted || !_authorized) return;
        _passphrase.clear();
        _confirmPassphrase.clear();
        setState(() {
          _saved = checkpoint;
          _message = checkpoint == null
              ? 'Dateiauswahl abgebrochen. Keine Sicherung bestätigt.'
              : 'Speichern angestoßen. Öffne jetzt die eben gespeicherte '
                  'Datei erneut, um genau diese Kopie zu überprüfen. '
                  'Bis dahin ist die Sicherung NICHT bestätigt.';
        });
      });

  Future<void> _verifySaved() => _run(() async {
        final checkpoint = _saved;
        if (checkpoint == null) return;
        final inspected = await _session.verifySavedFile(
          checkpoint: checkpoint,
          recoveryPassphrase: _passphrase.text,
        );
        if (!mounted || !_authorized) return;
        _passphrase.clear();
        setState(() {
          _saved = inspected == null ? checkpoint : null;
          _message = inspected == null
              ? 'Dateiauswahl abgebrochen. Sicherung nicht bestätigt.'
              : 'Gespeicherte Datei erneut geöffnet und geprüft. '
                  'Bewahre Archiv und Passphrase getrennt und sicher auf. '
                  'Es wurden keine alten lokalen Dateien gelöscht.';
        });
      });

  Future<void> _previewRestore() => _run(() async {
        if (kIsWeb) {
          throw UnsupportedError('Recovery restore on web is disabled');
        }
        final preview = await _session.chooseRestoreFile(
          accountId: widget.userId,
          recoveryPassphrase: _passphrase.text,
        );
        if (!mounted || !_authorized) return;
        _passphrase.clear();
        setState(() {
          _restorePreview = preview;
          _message = preview == null
              ? 'Dateiauswahl abgebrochen.'
              : 'Archiv erfolgreich geprüft. Eine Wiederherstellung '
                  'ist nur auf einem Gerät ohne lokale Konvuela-Daten '
                  'zulässig. Bestehende Daten werden nie überschrieben.';
        });
      });

  Future<void> _restore() => _run(() async {
        final preview = _restorePreview;
        if (preview == null || kIsWeb || !_authorized) {
          throw StateError('No approved restore preview');
        }
        final approved = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('Wiederherstellung bestätigen'),
            content: const Text(
              'Nur eine vollständig leere Konvuela-Installation darf '
              'wiederhergestellt werden. Bereits vorhandene Offline-Objekte '
              'und ungesendete Änderungen dürfen nicht überschrieben '
              'werden. Der neue Geräteschlüssel wird separat geschützt.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialog).pop(false),
                child: const Text('Abbrechen'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialog).pop(true),
                child: const Text('Auf leerem Gerät wiederherstellen'),
              ),
            ],
          ),
        );
        if (approved != true || !_authorized) return;
        await PrivateRecoverySessionGate.runExclusive(widget.userId, () async {
          if (!_authorized) {
            throw StateError('Authenticated account changed');
          }
          await restoreEmptyKonvuelaDevice(
            accountId: widget.userId,
            recoveryPassphrase: _passphrase.text,
            archive: preview.bytes,
          );
          if (!_authorized) {
            throw StateError('Authenticated account changed during restore');
          }
        });
        if (!mounted) return;
        _passphrase.clear();
        setState(() {
          _restorePreview = null;
          _message = 'Verschlüsselte Daten auf dem leeren Gerät '
              'wiederhergestellt. Schließe diese Ansicht und lade '
              'den persönlichen Bereich neu.';
        });
      });

  @override
  Widget build(BuildContext context) {
    if (!const bool.fromEnvironment(
            'KONVUELA_RECOVERY_UI_ENABLED', defaultValue: false) ||
        !const bool.fromEnvironment(
            'KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED', defaultValue: false)) {
      return const Scaffold(
        body: Center(child: Text('Recovery-Testmodus nicht aktiviert.')),
      );
    }
    if (!_authorized) {
      return const Scaffold(
        body: Center(child: Text('Bitte erneut anmelden.')),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(_backup ? 'Private Sicherung' : 'Gerätewiederherstellung'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Testfunktion – keine automatische Cloud-Sicherung. '
              'Der private Online-Katalog wird nicht exportiert.'),
          const SizedBox(height: 16),
          Text(
            _backup
                ? 'Das Archiv ist separat verschlüsselt. Die Passphrase '
                  'wird nicht in Supabase gespeichert. Ohne diese ist '
                  'eine Wiederherstellung nicht möglich.'
                : 'Wiederherstellung nur auf einer leeren Installation. '
                  'Bestehende lokale Daten bleiben geschützt. Auf dem Web '
                  'ist diese Funktion noch gesperrt.',
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _passphrase,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: _backup && _saved == null
                  ? 'Neue Sicherungs-Passphrase (mind. 16 Zeichen)'
                  : 'Passphrase des Sicherungsarchivs',
            ),
          ),
          if (_backup && _saved == null) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _confirmPassphrase,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(
                  labelText: 'Sicherungs-Passphrase wiederholen'),
            ),
          ],
          const SizedBox(height: 20),
          if (_busy) const LinearProgressIndicator(),
          if (_backup && _saved == null)
            FilledButton.icon(
              onPressed: _busy ? null : _save,
              icon: const Icon(Icons.file_download_outlined),
              label: const Text('Verschlüsseltes Archiv speichern'),
            ),
          if (_backup && _saved != null)
            FilledButton.icon(
              onPressed: _busy ? null : _verifySaved,
              icon: const Icon(Icons.verified_user_outlined),
              label: const Text('Gespeicherte Datei erneut auswählen und prüfen'),
            ),
          if (!_backup && !kIsWeb && _restorePreview == null)
            FilledButton.icon(
              onPressed: _busy ? null : _previewRestore,
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('Recovery-Datei auswählen und prüfen'),
            ),
          if (!_backup && !kIsWeb && _restorePreview != null) ...[
            const Text('Gültiges, zu diesem Konto gehöriges Archiv erkannt.'),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : _restore,
              icon: const Icon(Icons.settings_backup_restore_outlined),
              label: const Text('Nach Bestätigung wiederherstellen'),
            ),
          ],
          if (_message != null) ...[
            const SizedBox(height: 16),
            Text(_message!),
          ],
          const SizedBox(height: 16),
          const Text('Achtung: Ein erfolgreicher Test ersetzt keine '
              'geräteunabhängig aufbewahrte Sicherung und keinen '
              'vollständigen Android-/iOS-Gerätetest. Die alte v1-Datenbank '
              'wird niemals automatisch gelöscht.'),
        ],
      ),
    );
  }
}
