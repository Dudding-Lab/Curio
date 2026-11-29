# Phase 09 — Ausführbare SQL-Vertragstests in isoliertem PostgreSQL

Datum: 2026-11-28  
Status: **GitHub-Actions-Testumgebung angelegt; PostgreSQL-Smoketests und parallele Transaktionstests im PR-Zweig.** Die Produktionsdatenbank blieb unverändert.

## Warum diese Testumgebung?

Die drei zuvor vorgeschlagenen Konvuela-Supabase-Schnittstellen waren bis jetzt ausschließlich SQL-Entwürfe und wurden nur auf der Flutter-Seite mit simulierten Transporten geprüft. Ein erfolgreicher Dart-Test beweist nicht, dass die SQL-Funktionen überhaupt ausführbar sind oder dass sie sicher und korrekt parallel arbeiten.

Die neue CI-Konfiguration `.github/workflows/konvuela-sql-contract.yml` startet auf GitHub Actions PostgreSQL 16 mit einer **flüchtigen, synthetischen Datenbank**. Es werden weder echte Daten noch Produktionsschlüssel oder echte Supabase-Projekte verwendet. Die Datenbank wird nach dem Job verworfen.

## Ausgeführte Migrationen

In dieser Reihenfolge:
1. `supabase/proposed_migrations/20261128160000_konvuela_idempotent_offline_create.sql` – sichere Upload-Wiederholungen
2. `supabase/proposed_migrations/20261128170000_konvuela_paged_personal_read.sql` – paginierter privater Erstabruf
3. `supabase/proposed_migrations/20261128180000_konvuela_private_change_feed.sql` – transaktional geordnetes privates Änderungsprotokoll

Alle Dateien verbleiben **außerhalb von `supabase/migrations`**. Kein automatisches Deployment und kein `db push` sind vorgesehen.

## Testdateien

- `supabase/tests/synthetic_bootstrap.sql`: minimale Schemas und Felder, zwei erfundene Auth-Nutzer und persönliche Workspaces. Die bestehenden privaten Erstellfunktionen sind hier bewusst synthetische Platzhalter; der reale produktive Kontext ist damit **nicht** vollständig nachgebildet.
- `supabase/tests/sync_sql_contract_test.sql`: prüft Rollenrechte, zwei Nutzer, identische oder veränderte Event-IDs, abgelehnte unbestätigte Vorschläge, Buchattribute, über 200 Einträge mit Fortsetzungspunkten, Change-Feed-Seiten, Soft-/Hard-Delete und Transaktionsrollback.
- `supabase/tests/sync_concurrency_contract_test.sh`: startet **zwei echte parallele PostgreSQL-Sitzungen**. Ein Writer hält im persönlichen Workspace eine Transaktionssperre; der zweite muss warten, und die Ereignisse erscheinen in Commit-Reihenfolge. Ein analoger Test prüft, dass zwei gleichzeitige Upload-Versuche mit derselben Vorgangs-ID denselben Serverdatensatz verwenden, statt doppelt anzulegen.

Die Tests werden bei relevanten Pull-Request-Änderungen automatisch gestartet.

## Grenzen der Nachweise

- Das **ist kein Restore einer produktiven Datenbanksicherung**. Eine Sicherung, deren Wiederherstellung verifiziert wurde, liegt weiterhin nicht vor.
- Die **ursprünglichen** `kovunela.create_*`-Funktionen und der globale Katalogtrigger werden im CI durch minimale Testversionen ersetzt bzw. nicht vollständig abgebildet. Das Verhalten des echten Katalog-Prozesses muss auf einem abgeschotteten, repräsentativen Staging-System mit den realen Migrationen geprüft werden.
- GitHub-CI testet PostgreSQL, **nicht Supabase Auth, Edge Functions, PostgREST, echte RLS-Rollen, Bildschirm-/Geräteverhalten oder Staging-Infrastruktur als Ganzes**.
- Nach aktueller Supabase-Abfrage existieren die drei vorgeschlagenen Synchronisierungs-RPCs **nicht in Produktion**. Beide Flutter-Schranken für den privaten Download und die Upload-Schranke bleiben deaktiviert.
- Das private Journal speichert Snapshots inkl. persönlicher Daten. Aufbewahrung, Löschbarkeit, Verschlüsselung lokaler Kopien und ein künftiger Resync-/Journal-Retention-Vertrag müssen vor einer Freigabe festgelegt werden.
- Der vorliegende Supabase-Branch-Status in der Admin-Liste lautet `MIGRATIONS_FAILED` für `main`. Die Testumgebung wird daher bewusst **nicht** als kostenpflichtiger Supabase-Branch ohne Rücksprache erstellt.

## Freigabereihenfolge

1. Die synthetischen SQL-CI-Prüfungen sowie Flutter-CI vollständig grün halten.
2. Datenschutzkonzept für globale Katalogbeiträge und privates Änderungsjournal fertigstellen.
3. Einen reproduzierbar wiederherstellbaren, verschlüsselten Produktionsbackup-Workflow und eine isolierte Testumgebung verifizieren.
4. Auf der realen Supabase-Struktur 2-User-Isolation, Katalogtrigger, Auth-/RLS-Berechtigungen und parallele Ereignisse prüfen.
5. Erst danach die Migrationen zu echten versionierten Deployment-Migrationen machen, kontrolliert ausrollen und die Flutter-Feature-Flags selektiv einschalten.
6. Fehlertoleranten automatischen Abgleich, Konflikt-UI und plattformübergreifende Gerätetests abschließen.

**Kein Merge in `main` und keine Produktivaktivierung vor diesen Freigabeschritten.**
