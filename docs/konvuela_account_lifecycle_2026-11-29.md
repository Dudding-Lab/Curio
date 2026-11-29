# Konvuela – sichere lokale Datenbank-Sitzung und Auth-Kontowechsel (Phase 19)

Datum: 29.11.2026. **Nur im Draft-PR #4; keine Produktivaktivierung, kein Merge.**

## Problem vor Phase 19

Die native OS-Sperre für die persönliche Sembast-Datenbank wurde im laufenden App-Prozess unbegrenzt gehalten, ohne einen geregelten Abmeldepfad. Das bewahrte zwar ein offenes Konto vor einem zweiten OS-Prozess, aber nach einem direkten `Database.close()` blieb derselbe (bereits geschlossene) Handle im Cache und konnte beim Wiederanmelden zurückgegeben werden. Außerdem behielt die nicht automatisch entsorgte Riverpod-Provider-Familie alte Kontodaten nach einem Identitätswechsel im Speicher.

Die lokale Datenbank beinhaltet private Objekte, Sammlungen, Offline-Outbox-Ereignisse, private Cloud-Replikate und Konfliktarchive. Der globale Online-Katalog und die Supabase-Produktivdaten sind nicht Teil dieses Schließvorgangs.

## Implementierung

### Native OS-Sperre kontrolliert freigeben

`native_private_database_gate_io.dart` besitzt nun `NativePrivateDatabaseGate.closeAccount(directoryPath, accountId)`:

1. Reserviert die Kontosperre gegen neue Datenbanköffnungen **synchron vor dem ersten asynchronen `await`**.
2. Wartet auf eine bereits laufende `open()`-Operation, statt deren Sperre während einer v1→v2-Migration freizugeben.
3. Schließt den Sembast-Handle vollständig (`await database.close()`). Danach ist dieser Handle bis zu einer erneuten Öffnung nicht mehr nutzbar.
4. Gibt **erst danach** die OS-Dateisperre frei, entfernt den geöffneten DB-Handle und erlaubt eine frische `open()`-Operation. Ein wiederholter gleichzeitiger Close hängt sich an denselben Vorgang. **Sembast darf intern nach der nächsten Öffnung dieselbe Objektinstanz wiederverwenden**; entscheidend ist, dass die bisherige Session geschlossen und die neue Verbindung funktionsfähig ist.
5. Wenn der DB-Abschluss oder die Lease-Freigabe fehlschlägt, wird das Konto für weitere Zugriffe **in diesem Prozess in Quarantäne** genommen. Keine automatische Neuöffnung, keine erzwungene Löschung, kein Austausch eines möglicherweise aktiven Verschlüsselungsschlüssels.

Der Lock-Dateiname bleibt dauerhaft bestehen. Bei einem normal beendeten Prozess gibt das Betriebssystem auch ohne manuelles Löschen des Lock-Dateinamens die Dateisperre frei.

Der native Plattformadapter `offline_factory_io.dart` delegiert über `closeKonvuelaOfflineDatabase(userId)` dorthin. Der nichtnative Stub besitzt die gleiche, auf nicht unterstützten Plattformen wirkungslose API.

### Browser-Tab kontrolliert schließen

`offline_factory_web.dart` führt nun einen **tablokalen** Datenbank-Handle-Cache, der beim Abmelden seine `v1`-Verbindung schließt und anschließend entfernt. Neue Öffnungen werden während des Abschlusses oder nach einem fehlgeschlagenen Close verweigert. Die verschlüsselte `v2`-Migration im Web bleibt grundsätzlich blockiert, solange keine browserweite Mehr-Tab-Sperre verfügbar und getestet ist. Diese Änderung schützt ausdrücklich **nicht** vor unkooperativen anderen Browser-Tabs mit unverschlüsseltem `v1`.

### Anmelde- und Riverpod-Lebenszyklus

`private_account_lifecycle.dart` enthält einen unabhängigen, testbaren `PrivateAccountLifecycle`:

- Ein Authentifizierungswechsel (A→abgemeldet, A→B, B→abgemeldet) invalidiert zuerst die **privaten** Provider-Caches und führt anschließend den Abschluss des alten Benutzerkontos aus.
- Ein Token-Refresh desselben Kontos löst **keinen** DB-Abschluss und keinen Cache-Neuaufbau aus.
- Schnelle Kontowechsel werden geordnet abgearbeitet; eine vorhergehende fehlgeschlagene Schließung verhindert nicht, dass eine andere Identität trotzdem bereinigt werden kann. Das zuvor betroffene Konto bleibt im jeweiligen DB-Gate gesperrt.

`main.dart` bindet den Lifecycle an den vorhandenen `Supabase.auth.onAuthStateChange`-basierten Riverpod-Auth-Stream. Die in `konvuela_home_screen.dart` registrierte `localKonvuelaStoreProvider` prüft das aktuell authentifizierte Nutzerkonto **vor und nach** einer asynchronen Datenbanköffnung und gibt bei Kontowechsel kein privates DB-Objekt an einen falschen Provider zurück. `household_list_screen.dart` wartet beim expliziten Logout nach `auth.signOut()` zusätzlich auf den lokalen, nichtdestruktiven DB-Abschluss.

Alle persönlichen Cloud-Preview-, Sammlungs-, Objekt- und Outbox-Zähler-Provider werden bei Identitätswechsel invalidiert. Die Recovery-Oberfläche `private_recovery_screen.dart` entfernt bei Identitätswechsel außerdem eingegebene Passphrasen, Archivprüfwerte und den ausgewählten, separat angelegten verschlüsselten Archivpuffer; letzterer wird soweit in Dart möglich vor dem Freigeben überschrieben. Eine garantierte Speicherlöschung über alle VM-Kopien ist dadurch **nicht** belegt. Die Authentifizierung und das lokale Datenbankende sind zwei getrennte Schritte: Wenn der lokale Abschluss fehlschlägt, bleibt die alte DB für diesen Prozess gesperrt und es gibt keine automatische Wiederherstellung oder unsichtbare Löschung.

## Neue Regressionstests

- `native_private_database_gate_test.dart`: Normaler Logout macht den aktuellen DB-Handle bis zur Wiederanmeldung unbrauchbar; erneutes Öffnen funktioniert (auch wenn Sembast dieselbe Dart-Objektinstanz intern erneut verwendet); ein Close wartet auf laufende Open-Vorgänge, blockiert Zwischenöffnungen und ermöglicht erst danach einen neuen Zugriff.
- `private_account_lifecycle_test.dart`: Token-Refresh ohne Schließung; Logout und A→B→Logout mit sofortiger Cache-Invalidierung; schnell aufeinanderfolgende Auth-Events werden in korrekter Reihenfolge geschlossen; Fehler beim Schließen von A lassen die unabhängige Bereinigung von B zu.
- `native_account_shutdown_disk_test.dart`: Wirkliche Sembast-Datei, vollständiger Close, erneute Öffnung und Erhaltung des Offline-Events samt unveränderter ID, Retry-Zähler und privatem Payload sowie des persönlichen Objektes. Weder DB noch Lock-Datei werden beim Abmelden gelöscht.
- Alle bisherigen Recovery-, AES-GCM-, OS-Mehrprozess- und PostgreSQL-Vertragstests bleiben Bestandteil der CI.

## Noch bestehende Freigabeblockaden

1. **Keine vollständig abgesicherte Mehr-Isolate-/Mehr-Tab-Sperre.** Native POSIX-Dateisperren sind pro Prozess beratend; anderer Code kann den Gate-Pfad umgehen. Im Web ist die v1-Nutzung nicht durch diese Änderung tabübergreifend abgesichert.
2. Direkte Aufrufe von `Database.close()` außerhalb des zentralen Lifecycle-Managers können den Gate-Cache noch ungültig machen. Alle produktiven Aufrufpfade müssen den zentralen Shutdown verwenden; Geräteintegration und Code-Audit bleiben erforderlich.
3. Ein DB-Abschluss während laufender Aktionen verwirft/unterbindet mögliche späte Zugriffe. Ein globales Write-Drain für alle Flutter-Features und tatsächliche mobile Hintergrundisolate fehlt noch.
4. Schlüsselverluste, echte Native-Keychain-/Keystore-Restore-Fälle, Dokumenten-Picker, verlorene Geräte und App-Hot-Restart brauchen reale Android-/iOS-Gerätetests.
5. Keine automatische Bereinigung der unverschlüsselten `v1`: Für die Freigabe braucht es ein extern nachweislich lesbares Backup, einen unabhängigen Restore-Test und einen kontrollierten Löschplan.
6. Keine SQL-Migration in Produktion. Auth/RLS-Staging mit zwei Nutzern, Server-Backup/Restore-Nachweis und vollständige Migrationshistorie bleiben separate Gates.

**Produktiv-Supabase und `main` bleiben unverändert; Build-Feature-Flags bleiben deaktiviert.**
