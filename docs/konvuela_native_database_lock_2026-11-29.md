# Konvuela – native Kontosperre für Offline-Datenbank und Wiederherstellung (Phase 18)

Datum: 29. November 2026  
Status: **Draft-PR #4, keine Produktivaktivierung oder Datenlöschung**, gesonderte native Gerätetests fehlen.

## Ziel

Die bisherige Sicherungs-/Wiederherstellungsoberfläche blockierte nur gleichzeitige Recovery-Aktionen desselben **Dart-Isolates**. Andere App-Prozesse konnten unabhängig die gleiche private Sembast-Datei öffnen, während ein Export, eine v1→v2-Migration oder ein Restore lief. Ein einfaches Neulesen der Quell-Datenbank entdeckt manche, aber nicht alle Nebenläufigkeitsrennen. Für das sichere Staging gibt es jetzt eine OS-gestützte Kontosperre.

## Neue native Implementierung

`native_private_database_gate_io.dart` führt pro Nutzerkonto eine separate Lock-Datei im App-Support-Verzeichnis. Der Name enthält nur die validierte Nutzer-UUID; die Lock-Datei enthält keine privaten Werte.

- `NativePrivateDatabaseLease.acquire` öffnet die Lock-Datei mit Schreibzugriff und versucht **nicht blockierend** `FileLock.exclusive`. Bei Konflikt wird vor jedem Datenbank- oder Schlüsselspeicherzugriff mit einem neutralen Fehler abgebrochen.
- **Lock-Dateien dürfen niemals gelöscht/umbenannt werden.** Andernfalls kann ein zweiter Prozess eine neue Datei unter demselben Pfad erstellen und eine unabhängige Lock-ID erwerben, obwohl der erste Prozess noch auf der alten Inode arbeitet.
- `NativePrivateDatabaseGate.open` verwahrt das Sperr-Handle per starker Referenz für die **gesamte Nutzungsdauer der lokalen Datenbank**, nicht nur für einen einzelnen Dateizugriff. Die laufende Flutter-Instanz verwendet für wiederholte Öffnungen desselben Kontos dasselbe Datenbankobjekt.
- `NativePrivateDatabaseGate.restoreOnEmptyAccount` erlaubt Restore nur, wenn für dieses Konto weder ein DB-Handle noch eine andere Wiederherstellung aktiv ist. Während der Wiederherstellung bleibt dieselbe native Kontosperre exklusiv bestehen; erst nach dem Schließen der wiederhergestellten Datenbank wird sie freigegeben. Der eigentliche Restore prüft zusätzlich wie zuvor, dass `v1`, `v2` und der geschützte Kontoschlüssel fehlen.
- `offline_factory_io.dart` nutzt die Sperre **auch für normale unverschlüsselte v1-Datenbankzugriffe**; so wird eine Migration gegen gleichzeitig laufende aktuelle App-Prozesse abgesichert.
- `recovery_target_io.dart` verwendet dieselbe Sperre, damit Normalbetrieb und frische Recovery-Ziele sich gegenseitig ausschließen.

Ein App-Prozess, der nach Abschluss des Speicherns weiterlaufen und normale Offline-Änderungen erzeugen kann, behält die Sperre absichtlich. Ein zweiter Prozess wird abgewiesen, bis der erste beendet wird. Sperr-Handles dürfen nicht vorzeitig entsorgt oder vom Garbage Collector geschlossen werden. Ein Absturz gibt den OS-Lock wieder frei; die Datei darf auf der Platte bleiben.

## Teststrategie

`native_private_database_gate_test.dart` überprüft:
1. Eine echte, separat gestartete Dart-Laufzeit versucht auf dieselbe Lock-Datei zuzugreifen und wird während einer aktiven Sperre abgewiesen.
2. Nach ausdrücklichem Freigeben ist dieselbe Lock-Datei wieder erwerbbar; die Datei bleibt bestehen.
3. Mehrfache normale Öffnungen innerhalb desselben Isolates erhalten dieselbe DB-Instanz statt parallele v1/v2-Zugriffe.
4. Ein aktiver Datenbankbetrieb verhindert eine Wiederherstellung für dasselbe Konto.
5. Ein aktiver Restore verhindert normale Datenbanköffnungen und einen zweiten Restore.
6. Bei fehlgeschlagener Recovery wird die OS-Sperre wieder freigegeben, damit ein vom Nutzer neu eingeleiteter Versuch möglich ist.

Diese Tests benutzen temporäre Datei-/Datenbankpfade, nicht das produktive Speicherverzeichnis oder reale Nutzerkonten.

## Browser: bewusst verweigert

`offline_factory_web.dart` verweigert nun den **verschlüsselten `v2`-Modus** selbst bei absichtlich aktiviertem `KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED=true`. Ohne geprüfte Origin-weite Sperre würden zwei Browser-Tabs während der v1→v2-Migration oder beim Speichern der Offline-Outbox konkurrieren. Ein scheiternder Testmodus ist hier sicherer als der Eindruck geschützter Datenhaltung.

Der bisherige Web-Altmodus mit `KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED=false` wird nicht umgestellt und bleibt in seinem bestehenden Umfang nutzbar. **Er ist dadurch weder verschlüsselt noch gegen alle Mehr-Tab-Rennen abgesichert.** Eine sichere, verschlüsselte Web-Migration bleibt ein eigenes Freigabeprojekt.

## Grenzen und Pflichtprüfungen

Dart-Dokumentation: Die `RandomAccessFile.lock(FileLock.exclusive)`-Sperre ist nicht blockierend und wirkt zwischen kooperierenden Prozessen. Unter POSIX/Linux/macOS sind Dateisperren jedoch **advisory, pro Prozess**. Eigenständig laufende Isolates *innerhalb desselben Prozesses* können den Dateilock unter Umständen ebenfalls erlangen; ein älteres App-Binary kann die Sperre vollständig ignorieren. Die in-memory Gate-Registry gilt nur im ausführenden Isolate.

Daher ist die jetzt implementierte Sperre **noch kein vollständiger Isolate-/Tab-weiter Schreibschutz**. Notwendige weitere Gates:

- Android/iOS: Test zweier App-Prozesse, mehrerer Isolates sowie App-Pause, Prozessabsturz, Wiederanlauf und Kontowechsel.
- Korrektes Schließen der aktiven Datenbank und Lebenszyklus der Lease beim Abmelden, App-Schließen und Hot Restart; kein erneutes Öffnen einer bereits geschlossenen gecachten DB.
- Vereinheitlichung aller lokalen Sembast-Schreibwege, damit niemand die Datenbank ohne Gate öffnen kann, und Schutz vor veralteten App-Versionen.
- Browser: Origin-weite Web-Lock-API, Fallback für nicht unterstützte Browser, Wiederherstellung des privaten Schlüssels und überprüfte Multi-Tab-Simulation.
- Android-/iOS-native Projektdateien, Dokumenten-Picker und Keychain/Keystore auf Geräten prüfen.
- Vollständiger Export auf externes Medium und unabhängige Wiederherstellung auf einem zweiten Gerät. Die unverschlüsselte v1 darf **nicht** automatisch gelöscht werden.
- Supabase produktive Backup-/Staging-/Auth/RLS-Vorbedingungen bleiben separat bestehen.

**Die produktive Supabase-Datenbank und `main` wurden nicht verändert.**
