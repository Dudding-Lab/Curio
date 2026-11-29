# Konvuela – Recovery-Datei und Wiederherstellung mit neuem Geräteschlüssel (Phase 16)

**Stand 29.11.2026:** Implementierter, testbarer **Dart/IO-Kern im Draft-PR #4**. Kein produktiver Rollout, keine UI-Aktivierung, keine echten Nutzerdaten übertragen oder gelöscht.

## Ziel

Die verschlüsselte lokale Offline-Datenbank `v2` kann mithilfe einer separaten, durch die Nutzer-Passphrase geschützten Recovery-Datei auf eine **andere, noch leere Geräteinstallation** zurückgespielt werden. Die alte System-Keychain/Keystore-Schlüsseldatei wird dabei nicht benötigt oder exportiert: Für das Ziel wird ein neuer zufälliger AES-256-GCM-Geräteschlüssel erzeugt und separat im vorgesehenen geschützten Speichersystem abgelegt.

Der ausschließlich online bereitgestellte globale Konvuela-Katalog wird nicht Bestandteil der Sicherung. Alle **privaten** lokalen Datenbank-Stores werden dagegen bewahrt, insbesondere ausstehende Offline-Events, deren Retry-IDs und Attempts, Cloud-Replikate, private Bearbeitungen, Konfliktarchiv, Vorlagen und lokale Fortschrittspunkte.

## Implementierung

- `private_recovery_bundle.dart`:
  - Die bestehende, authentifizierte und versions-/konto-gebundene Entschlüsselung wird unverändert für die Archivprüfung verwendet und als privater In-Memory-Decoder gemeinsam genutzt.
  - `restoreToEmptyDevice(...)` verlangt **leeren v1-Pfad, leeren v2-Pfad und fehlenden Geräteschlüssel**. Existierende lokale Daten werden niemals überschrieben. Vor irgendeiner Änderung wird das Archiv komplett kryptografisch geprüft und in einer isolierten Sembast-In-Memory-Datenbank verlustfrei rückimportiert.
  - Danach wird ein neuer zufälliger 256-Bit-Geräteschlüssel erzeugt, geschützt gespeichert, das gesamte Backup nach `v2` importiert und durch Re-Export verglichen.
  - **Erst danach** wird der alte gerätegebundene `v2`-Fertigstellungsmarker durch einen neuen Marker mit korrektem, frisch berechnetem HMAC-Schlüsselprüfwert ersetzt. Der neue v2-Datenbestand muss sich danach über die reguläre Datenbanköffnung erneut authentifizieren lassen.
  - Bei Fehlern bleiben eine eventuell unvollständige Zieldatenbank und der vorhandene Schlüsselspeichereintrag zur Diagnose unverändert. Keine automatische Löschung, kein Überschreiben, keine vermeintliche Freigabe durch bloße Datei-Existenz.

- `private_recovery_file_io.dart`:
  - `saveAndReadBack(... destinationPath)` erzeugt ausschließlich an einem **vorher ausdrücklich ausgewählten Dateipfad** eine **neue** Datei mit `exclusive: true`; eine bereits vorhandene Datei darf nicht überschrieben werden.
  - Die Datei wird nach dem Schreiben mit `flush: true` vollständig wieder eingelesen, byteweise mit dem Archiv verglichen und aus genau diesen erneut gelesenen Bytes mit der Recovery-Passphrase entschlüsselt und isoliert zurückgespielt.
  - `restoreFromFileToEmptyDevice(... selectedFilePath)` liest eine zuvor ausgewählte Archivdatei mit Größenbeschränkung ein und ruft die sichere Neu-Geräte-Wiederherstellung auf. Bestehende v1/v2-Datenbanken sind **keine** gültigen Restore-Ziele.
  - Der Adapter verwendet `dart:io` und ist aktuell **nicht** in einen plattformübergreifenden Dokumenten-Picker/Dateifreigabedialog eingebunden. Der öffentliche Workflow ist weiterhin deaktiviert. Web-Downloads/-Uploads benötigen einen separaten Adapter und eine Sicherheitsprüfung.

## Tests in GitHub Actions

`private_recovery_file_io_test.dart` testet mit echten temporären Dateien auf dem Dart-Testsystem:
1. Dateierstellung, vollständiges Zurücklesen, Klartextfreiheit des verschlüsselten Archivs.
2. Datenrestauration in einer **separaten simulierten Geräteinstallation** mit unabhängigem neuem Geräteschlüssel; Offline-Aufträge/Attempts, konfliktbehaftete Entwürfe und Archivfassungen bleiben erhalten.
3. Erneutes Öffnen des wiederhergestellten Zielbestands mit dem neuen Schlüssel.
4. Verweigerung des Exports auf eine bereits belegte Datei ohne Veränderung ihres Inhalts.
5. Verweigerung des Imports auf ein Gerät mit existierender v1-Datenbank, wobei bereits wartende Offline-Aufträge erhalten bleiben.
6. Falsche Passphrase oder beschädigtes Ciphertext: weder Ziel-Datenbank noch Geräteschlüssel werden angelegt.

`private_recovery_disk_io_test.dart` erweitert die Prüfung auf **echte Sembast-Dateien im temporären Dateisystem**. Der Test kontrolliert, dass private Objekttexte weder in der ursprünglichen verschlüsselten Datenbankdatei noch in der wiederhergestellten Datei im Klartext auftauchen, und dass ein ausstehender Upload mit derselben Ereignis-ID nach erneutem Öffnen der neuen Datei erhalten bleibt. Dies ist ein Dart/IO-Test, kein Test einer installierten Android-/iOS-App.\n\nDie früheren Tests aus Phase 14/15 für den AES-GCM-Datenbankcodec, beschädigte lokale Datensätze, abhandengekommene Schlüssel und den unabhängigen Recovery-Archiv-Roundtrip bleiben bestehen.

## Freigabegrenzen

- Diese Phase stellt **keine UI** zum Auswählen einer externen Datei oder einer benutzerfreundlichen Wiederherstellungsbestätigung bereit. Bei Android/iOS fehlen im aktuellen Repository weiterhin die nativen Flutter-Projektdateien. Ein passender Systemdatei-Picker sowie gerätespezifische Keychain-/Keystore-Einstellungen müssen geprüft und eingebunden werden.
- Keine Wiederherstellung über schon existierende lokale Daten. Es fehlt ein expliziter und sicherer Zusammenführungs-/Gerätewechsel-Workflow.
- Es gibt noch keine plattformübergreifende exklusiv ausgeführte Sicherungs- und Migrationssitzung (Android, iOS, mehrere Browser-Tabs); `File.flush` und die erneute Quellprüfung ersetzen keine solchen Schreibsperren.
- Das passphrasebasierte Archiv und die Sicherungsdatei dürfen nicht mit automatischen synchronisierten Cloud-Katalogdaten verwechselt werden. Nutzer müssen die Sicherung selbst auf einem anderen vertrauenswürdigen Medium aufbewahren. **Für Passwortverlust gibt es keinen stillen Recovery-Backdoor.**
- Die alte unverschlüsselte `v1` wird weiterhin **nicht gelöscht**. Für eine später sichere Bereinigung sind ein vollständiger Gerätetest, ein echter externer Restore-Nachweis, ein Abschlussbericht der Outbox-Integrität und ein abgesicherter Löschplan erforderlich.
- Die bereits vorbereiteten Supabase-Sync-Migrationen bleiben im vorgeschlagenen Bereich und sind nicht live aktiviert. Reale Auth-/RLS-Staging-Tests und ein nachweislich restaurierbares produktives Serverbackup bleiben notwendige Gates.

**Kein Merge in `main`, kein Produktivzugriff, keine automatische Aktivierung.**
