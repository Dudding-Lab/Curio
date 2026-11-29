# Konvuela – Staging-Bedienung für verschlüsselte Sicherung und Recovery (Phase 17)

Stand 29. November 2026; **Draft PR #4**, KEINE Produktivaktivierung, KEINE Datenbanklöschung, KEINE Supabase-Migration.

## Umsetzung

Die zwei voneinander unabhängigen Build-Schalter bleiben standardmäßig **false**:
- `KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED`
- `KONVUELA_RECOVERY_UI_ENABLED`

Nur wenn **beide** bewusst auf `true` gesetzt werden, erscheinen Recovery-Bedienelemente:
- Im persönlichen Konvuela-Bereich: eine Schaltfläche zum Erstellen eines *verschlüsselten* Archivs aus der aktuellen `v2`-Datenbank.
- In der Haushaltsübersicht: eine separate Wiederherstellungsseite **vor** dem erstmaligen Öffnen der lokalen Konvuela-Datenbank. Die Route `/konvuela/recovery` darf keinesfalls über den privaten Datenbankprovider laufen, sonst würde eine leere `v2` angelegt und Recovery scheitern.

## Dateiauswahl und Sicherungsnachweis

`recovery_document_gateway.dart` integriert `file_picker` für Android, iOS, Desktop und Web, ohne rohe lokale Datenbankpfade zu erraten. Der Dateidialog erhält ausschließlich **bereits verschlüsselte** Archive. Import begrenzt die Größe, liest die Bytes über den plattformabhängigen Picker und erzeugt selbst keine Text-/Katalogdaten.

Der Sicherungsdialog unterscheidet streng:
1. **Speichern angestoßen:** Das Archiv ist AES-256-GCM-verschlüsselt und wurde vom Dokumenten-Picker gespeichert bzw. zum Download übergeben. Das allein bestätigt keine dauerhafte externe Sicherung.
2. **Datei erneut ausgewählt:** Der Nutzer muss dieselbe Datei selbst auswählen. Der Byte-Hash wird mit dem im RAM behaltenen Hash genau dieses soeben erzeugten Archivs verglichen.
3. **Kryptografisch und logisch geprüft:** Das erneut eingelesene Archiv wird mit der Recovery-Passphrase authentifiziert und in eine isolierte Sembast-Testdatenbank importiert, exportiert und verglichen. Erst danach meldet die UI eine erfolgreich geprüfte Datei.

Eine Bestätigung beweist noch nicht, dass die Sicherung auf einem **anderen**, unabhängigen Datenträger existiert. Die Passphrase muss gesondert verwahrt werden. Weder Archiv-Passphrase noch Klartextattribute werden im Online-Katalog oder in Supabase gespeichert. Bei Abbruch, falschem Passwort oder anderer Datei bleibt die Sicherung **nicht bestätigt**.

## Wiederherstellung

Der Restore-Dialog nimmt auf Dart/IO-Plattformen ein ausgewähltes Archiv entgegen, prüft Konto-UUID/Passphrase und zeigt ausschließlich eine neutrale Erfolgsmeldung, **keinen** privaten Inhalt. Die Wiederherstellung erfordert eine zweite ausdrückliche Bestätigung und die Passphrase erneut.

`recovery_target.dart` delegiert über bedingte Imports:
- Dart/IO: `recovery_target_io.dart` verwendet genau die bestehenden personenbezogenen `v1`-/`v2`-Pfade aus `offline_factory_io.dart`, überprüft die Leerheit, erzeugt einen neuen Geräteschlüssel, importiert/prüft in `v2` und schließt die neue DB wieder.
- Browser: `recovery_target_web.dart` verweigert die Wiederherstellung ausdrücklich, solange Origin-/Key-/Multi-Tab-Risiken nicht geprüft sind.
- Andere Plattformen: `recovery_target_stub.dart` verweigert ebenfalls.

Niemals bestehende `v1`/`v2` überschreiben, weder ungeprüfte Archive installieren noch ungesendete lokale Aufträge löschen.

## Gleichzeitig laufende Vorgänge

`PrivateRecoverySessionGate.runExclusive` verweigert parallele Recovery-/Backup-Aktionen desselben Kontos **innerhalb eines Dart-Isolates** und entsperrt nach Abschluss oder Fehler. Die Schaltflächen sind während der Aktion deaktiviert. Bei der Archiv-Erstellung wird zusätzlich die Quelle nach der kryptografischen Verschlüsselung vollständig neu exportiert und gegen den Ausgangssnapshot verglichen, sodass eine zwischenzeitliche Änderung im Export erkannt und die Sicherung als ungültig abgelehnt werden kann.

**Dies ist noch kein cross-process Lock!** Zwei Flutter-Isolates, Android-App-Prozesse oder Browser-Tabs und normale App-Objektänderungen sind nicht umfassend synchronisiert. Deren exklusive Sperre und eine durchgehende Server-/Sync-Outbox-Integritätsprüfung sind unverändert Release-Blockaden.

## Tests

`private_recovery_session_test.dart` testet:
- bloße Übergabe an den Save-Picker ergibt noch keine bestätigte Sicherung,
- Abbruch der manuellen Neuauswahl bleibt unbestätigt,
- falsch ausgewählte/veränderte Datei wird trotz gültiger Archivstruktur vor einer Prüfung abgelehnt,
- die richtige erneut gelesene Datei ist authentifizierbar und enthält die private Outbox,
- Kontowechsel blockiert den Abschluss,
- gleichzeitige Vorgänge desselben Kontos werden verweigert und die Sperre nach Fehlern wieder freigegeben.

Die bisherigen Tests für echte lokale verschlüsselte Datenbankdateien, vollständige Offline-Outbox-Erhaltung und Restore mit unabhängigem neuen Schlüssel bleiben bestehen.

## Noch offene Release-Blockaden

1. Android-/iOS-Flutter-Projekte und nativer Dokumenten-Picker samt OS-Keychain-/Keystore-Konfiguration auf echten Geräten testen.
2. Offizielle Datenschutz- und Accessibility-Prüfung des Recovery-Dialogs; für iOS und Browser prüfen, ob Save-Dialog wirklich persistenten Export ermöglicht.
3. Plattformübergreifende exklusive Schreibsperre für **alle** persönlichen Offline-Änderungen während Backup, Migration und Restore; Test mit mehreren Instanzen und Browser-Tabs.
4. Wirkliche externe, unabhängig gespeicherte Sicherung samt Restore auf zweitem Gerät und vollständiger Überprüfung der ausstehenden Offline-Events.
5. Sicherer, ausdrücklich bestätigter Plan für die alte unverschlüsselte `v1` und temporäre Dateien; keine automatische Löschung vorher.
6. Produktive Supabase-Staging-/RLS-/Auth- und Backup-/Restore-Gates bleiben separat bestehen.

**`main` und die produktive Datenbank bleiben unverändert.**
