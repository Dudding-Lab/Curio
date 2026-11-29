# Konvuela – kontrolliertes Beenden lokaler Datenbankarbeiten (Phase 21)

**Stand: 29. November 2026 · Draft-PR #4 · keine Aktivierung in Produktion.**

## Ausgangslage

Bis Phase 20 schützte die native Kontosperre die persönliche Sembast-Datenbank gegenüber anderen Prozessen und Isolates. Beim Abmelden konnte `closeAccount()` jedoch bereits laufen, obwohl einzelne lokale Schreibvorgänge, konfliktbezogene Änderungen, Replica-Transaktionen oder Cloud-Cache-Speicherungen noch asynchron ausstanden. Ein abruptes Schließen während einer akzeptierten Datenbanktransaktion riskiert unterbrochene Offline-Vorgänge.

Der gemeinsame Online-Katalog gehört **nicht** zu den privaten lokalen Datenbanken und wird weiterhin ausschließlich online verwaltet.

## Umsetzung

`private_database_work_gate.dart` verwaltet pro angemeldetem Konto einen **Sitzungszaun**:

- `PrivateDatabaseWorkGate.run` registriert jedes zugelassene, asynchrone Datenbankarbeitsstück **synchron vor dem ersten `await`**.
- `sealAndDrain` schließt die Zulassung sofort, lehnt neue Aufgaben mit einem eindeutigen Fehler ab und wartet auf das Ende sämtlicher bereits akzeptierter Aufgaben.
- Für eine zusammengehörige, bereits laufende Arbeit dürfen untergeordnete Datenbankoperationen noch fertig werden. Eine Zone-basierte Berechtigung ist an die aktive Elternoperation gebunden; ein später ausgelöster, nicht erwarteter Callback darf diese Berechtigung **nicht** nach dessen Abschluss wiederverwenden. Auch untergeordnete Operationen zählen separat bis zum wirklichen Ende mit.
- `PrivateDatabaseWorkRegistry.retireAfterClose` setzt die Sitzung **nur nach einem erfolgreichen Datenbankabschluss** zurück; bei einem Fehler bleibt der gesperrte Zustand bestehen, statt eine mögliche alte Schreibverbindung wieder zu öffnen.

`offline_factory.dart` verknüpft den Zaun unmittelbar mit dem Plattform-DB-Abschluss: Erst Drain, dann Sembast-Close, dann Freigabe der OS-Dateisperre. Android/iOS/Linux/macOS besitzen zusätzlich den bereits implementierten POSIX-flock-Schutz; verschlüsselte Web-v2 bleibt bis zur Mehr-Tab-Prüfung gesperrt.

`LocalKonvuelaStore.openForUser` übernimmt den Arbeitszaun **vor** der asynchronen Datenbanköffnung. Wenn währenddessen ein Kontowechsel eintritt, darf die alte Sitzung keinen lokalen Store unter der neuen Anmeldung veröffentlichen.

Alle lokalen asynchronen Datenbankmethoden werden über `withPrivateDatabase` eingekapselt, insbesondere:
- Private Objekte und Sammlungen, einschließlich ihrer atomaren Sync-Outbox-Ereignisse.
- Sync-Versuchszähler, Cloud-Bestätigungen und Fehlerzeiten.
- Read-only Cloud-Vorschau, Template-Zwischenspeicher und Konfliktvergleich.
- `OfflineVerifiedItemEdits`: private Bearbeitungsentwürfe, Edit-Outbox und Konflikt-/Verlaufsdaten.
- `PagedPersonalReplica`: vollständige private Cloud-Repliken und Fortsetzungs-Cursor.
- `PersonalChangeReplica`: privater Änderungsfeed samt gespeichertem Fortschritt.

`main.dart` schließt die Zulassung für das **alte** Konto beim Supabase-Auth-Wechsel unmittelbar synchron, noch vor der asynchronen Bereinigung und Provider-Invalidierung. Token-Refresh im selben Konto hat keinen Effekt. Die separate Recovery-Datei-Auswahl darf den DB-Lock **nicht** minutenlang halten: `private_recovery_session.dart` schützt nur die tatsächliche lokale Snapshot-Erzeugung, nicht den interaktiven Dokumenten-Picker.

## Netzwerksynchronisierung: Besonderheit

Die Netzwerk-RPC selbst wird nicht unter einer lokalen DB-Lease offengehalten: sonst könnte eine hängende Übertragung die Abmeldung unbegrenzt verzögern. Stattdessen sind lokale Outbox-Versuchsmarkierung und Empfangsbestätigung eigenständige, einzeln gefenzte Transaktionen. Wenn die Abmeldung eine spätere Bestätigung verhindert, bleibt die gespeicherte Event-ID samt Retry-/Replay-Zustand lokal erhalten. Ein eventuell auf dem Server bereits angenommener Vorgang muss beim nächsten Login **mit derselben Event-ID idempotent erneut abgeglichen werden**. Die produktive Synchronisierung bleibt hinter dem separaten `KONVUELA_SYNC_ENABLED=false`-Flag.

## Regressionstests

`private_database_work_gate_test.dart` prüft:

1. Eine bereits angenommene Sammlungs-Speicherung hängt hinter einer bewusst blockierten Sembast-Transaktion; der Drain wartet, anstatt die DB vorzeitig zu schließen.
2. Nach der Abmeldung sind neue private Schreib- und Lesevorgänge abgewiesen, auch während ein älterer Vorgang noch wartet.
3. Schon akzeptierte verschachtelte Datenbankzugriffe dürfen geordnet fertig werden, ohne eine neue Sitzung zu eröffnen.
4. Später gestartete Callbacks können nicht die abgelaufene Berechtigung eines früheren Vorgangs übernehmen.
5. Persönliche Bearbeitungen, paginierte Repliken, der private Change Feed und die Outbox unterliegen demselben Zaun.
6. Der Registry-Zustand bleibt bei unvollständigem Abschluss gesperrt; nach nachgewiesenem Drain und erfolgreichem Close darf ein frischer Login einen **neuen** Work-Gate erhalten.

Bestehende Tests zu AES-GCM, unabhängigen Wiederherstellungsarchiven, tatsächlichen Sembast-Disk-Dateien, Betriebssystem-/Isolate-Dateisperren und SQL-Vertragstests bleiben unverändert im CI.

## Weiterhin offene Freigabegrenzen

- Die Isolate-übergreifende OS-Dateisperre ist technisch separat; der logische Work-Gate gilt nur innerhalb **einer** Flutter-Dart-Isolate und ausschließlich für Code, der den `LocalKonvuelaStore` oder die umgestellten Replica-Dienste benutzt. Unkooperative direkte Sembast-/Dateizugriffe müssen im Release-Audit ausgeschlossen werden.
- Vorzeitiges Töten eines Isolates mit einem nativen FFI-Deskriptor kann die Sperre bis zu einem vollständigen Prozessneustart zurücklassen. Daher keine automatischen Hintergrund-Isolate mit eigenem DB-Zugriff freigeben; stattdessen künftige Worker auf Berechnung begrenzen und alle DB-Änderungen durch einen kontrollierten Owner leiten.
- In-flight Netzwerkanfragen, die bereits an Supabase versendet wurden, können vor dem nächsten Login serverseitig abgeschlossen werden; Outbox-ID/Receipt-Replay müssen dafür verlässlich funktionieren. Bei einem Auth-Wechsel darf keine spätere lokale Bestätigung ohne einen neuen aktuellen Benutzerkontext erfolgen.
- Nicht alle noch künftig entstehenden, direkten DB-Zugriffspfade sind abgesichert; neue Dienste müssen `withPrivateDatabase` verwenden. Authentifizierungs- und Lebenszyklustests auf echten Android-/iOS-Geräten fehlen.
- Die verschlüsselte Browser-Migration braucht einen separaten Origin-weiten Mehr-Tab-Schutz; der alte `v1`-Web-Modus ist nicht verschlüsselt.
- Keine automatische Löschung der Klartext-`v1`, keine produktive Supabase-Migration, keine Release-Flags, kein Merge.

**Empfohlener nächster Schritt:** Reproduzierbare Android-/Web-Builds auf CI etablieren, anschließend echte Android- und iOS-Geräte für Offline-Keychain/Keystore, Dokumenten-Picker, Prozess-Neustart und Zweitgerät-Recovery verwenden.
