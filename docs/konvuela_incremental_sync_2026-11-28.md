# Konvuela – privater inkrementeller Änderungsabgleich (Phase 08)

Stand: 28. November 2026  
Status: **Flutter-Code und lokale Tests im Draft-PR #4; SQL ausschließlich als nicht angewendeter Entwurf**. Die produktive Supabase-Datenbank ist unverändert.

## Geltungsbereich

Persönliche Objekte und Sammlungen werden weiterhin *offline-first* erfasst. Die Nutzeraktion **Speichern = Verifizieren** bleibt bestehen. Im Backend veröffentlichte, nutzerverifizierte Sachinformationen im **globalen, ausschließlich online gespeicherten Konvuela-Katalog** sind ein **separater Prozess**; weder der Katalog noch andere Nutzerbereiche werden in dieser privaten Änderungsjournal-Funktion heruntergeladen.

Die bestehende, dauerhaft lokale Sembast-Datenbank enthält:
- persönliche bearbeitbare Datensätze;
- eine atomare Outbox mit noch nicht hochgeladenen lokalen Änderungen;
- eine getrennte, schreibgeschützte Kopie der privaten Cloud-Daten;
- jetzt außerdem den letzten erfolgreich gespeicherten Änderungs-Cursor.

Die Übertragung aus der lokalen Outbox bleibt **deaktiviert**, bis die zuvor entworfene idempotente Upload-RPC tatsächlich überprüft und ausgerollt wurde.

## Warum eine klassische BIGSERIAL-Folge nicht genügt

Die Reihenfolge, in der PostgreSQL Transaktionen eine Sequenznummer zugeteilt bekommen, muss nicht ihrer Commit-Reihenfolge entsprechen. Wird ein Cursor einfach bis zur höchsten gesehenen BIGSERIAL-Nummer vorgerückt, kann ein später committetes Ereignis mit kleinerer Nummer dauerhaft fehlen.

Der Entwurf `supabase/proposed_migrations/20261128180000_konvuela_private_change_feed.sql` verwendet stattdessen einen **transaktional erhöhten Zähler pro persönlichem Workspace**. Jede Änderung sperrt dessen Zählerzeile bis zum Commit. Ein Folge-Commit in diesem Workspace kann daher nicht an der davor liegenden, noch unbestätigten Transaktion vorbeiziehen. Rollbacks nehmen sowohl Zähleränderung als auch Ereignis zurück. Änderungen unterschiedlicher persönlicher Workspaces blockieren einander nicht.

## Staged Serverdesign

- PRIVATE Tabellen: `kovunela.personal_change_counters`, `kovunela.personal_change_events`.
- Trigger auf `kovunela.items` und `kovunela.collections` für INSERT, UPDATE, DELETE; nur persönliche Workspaces werden protokolliert.
- Ereignisse tragen Workspace-Sequenz, Objekttyp, Datensatz-ID, Operation und den unveränderlichen Zustand des betreffenden privaten Objekts zur Änderungszeit. Physische DELETEs erzeugen einen minimalistischen Tombstone ohne alte Notizen/Metadaten im **neuen Löschereignis**. Frühere Journal-Ereignisse können solche Daten weiterhin enthalten; Lösch- und Retentionsrecht muss geklärt werden.
- Trigger und Journal bleiben in nicht als öffentliche REST-Tabellen verwendeten Schemas. RLS und explizite REVOKE verhindern direkte Anon-/Clientzugriffe.
- Nur die authentifizierte RPC `public.kv_sync_read_personal_changes(p_after_seq text,p_until_seq text,p_limit int)` darf durch Flutter verwendet werden. Die Funktion wählt den persönlichen Workspace ausschließlich über `auth.uid()`.
- `p_until_seq` hält den **High-Water-Mark** einer mehrseitigen Lese-Session konstant, auch wenn währenddessen neue Ereignisse entstehen.
- Dezimale Sequenzwerte werden als **Strings** übertragen, damit Browser nicht über die JavaScript-Grenze für exakte Ganzzahlen stolpern.
- Seiten haben maximal 200 Ereignisse und enthalten `schema_version`, `events`, `next_seq`, `until_seq`, `has_more`. Es gibt noch keine serverseitige Journal-Bereinigung.

## Client: vollständiger Bootstrap + Änderungsjournal

1. Erst den vorhandenen, gesperrten paginierten Vollabgleich für persönliche Sammlungen **und** Objekte abschließen. Dieser Vollabgleich ist ebenfalls erst ein nicht ausgerollter Server-Migrationsentwurf.
2. Danach den Änderungs-Feed **ab Sequenz 0** vollständig abspielen. So werden Änderungen aufgeholt, die während der mehrseitigen Erstkopie stattgefunden haben.
3. Für eine Feed-Session die vom Server gewählte Obergrenze `until_seq` bei allen Folgeseiten unverändert angeben. Nach der letzten Seite den Cursor atomar auf die High-Water-Marke setzen.
4. Jedes Ereignis und der neue Cursor werden gemeinsam in derselben lokalen Datenbanktransaktion gespeichert. Wiederholte Seiten mit veralteten Cursorwerten werden zurückgewiesen.
5. Ein hart gelöschtes Cloud-Objekt wird **nur im schreibgeschützten Cloud-Spiegel** durch einen minimalistischen Tombstone ersetzt. Pending-Offline-Eingaben und ihre Outbox dürfen niemals gelöscht werden.
6. Solange der inkrementelle Stream aktiv ist, ist ein alter vollständiger Cloud-Rescan in derselben lokalen Kopie gesperrt, damit kein veralteter Snapshot eine neuere Journalversion überschreibt.
7. Titel-, Beschreibungs-, Metadaten- und Löschkonflikte werden zur Nutzerprüfung markiert. Es wird **kein automatischer Konfliktentscheid** und **kein Cloud-Update** durchgeführt.

Die Implementierung liegt in:
- `flutter_app/lib/features/konvuela/data/personal_change_feed.dart`
- `flutter_app/lib/features/konvuela/data/paged_personal_replica.dart`
- `flutter_app/lib/features/konvuela/presentation/paged_replica_panel.dart`
- `flutter_app/test/features/konvuela/personal_change_feed_test.dart`

Die UI ist nur erreichbar, wenn die bereits existierende Paged-Pull-Schranke `KONVUELA_PAGED_PULL_ENABLED=true` **und** zusätzlich `KONVUELA_CHANGE_FEED_ENABLED=true` gesetzt werden. **Beide sind standardmäßig deaktiviert.**

## Geprüfte Client-Szenarien

- Full-Snapshot-Bootstrap als Voraussetzung;
- 205 Ereignisse in drei Seiten;
- neue Ereignisse jenseits des fixierten High-Water-Marks erst im *nächsten* Poll;
- Verbindungsabbruch nach Seite 1 und Wiederaufnahme mit derselben Obergrenze;
- echte Löschmarkierung im Cloud-Spiegel, keine Löschung lokaler Offline-Eingaben;
- Rückweisung unsortierter oder ungültiger Sequenzwerte ohne Cursorverlust;
- Blockieren veralteter Vollscan-Daten nach Aktivierung des Change-Feeds;
- Kontowechsel vor lokalem Commit verhindert die Übernahme.

**Die Flutter-Unit-Tests sind keine SQL-Ausführung und ersetzen keine 2-User-Integrationstests auf einer wiederhergestellten Staging-Datenbank.**

## Zwingende Freigabeschritte

1. Wiederherstellbares verschlüsseltes Backup der produktiven Supabase-Datenbank erstellen **und erfolgreich in einer isolierten Umgebung wiederherstellen**.
2. Unvollständige remote Migrationshistorie mit dem GitHub-Schema abgleichen; vorgeschlagene Dateien nicht blind `db push`-en.
3. Erst den paginierten Vollabgleich und die idempotente Upload-Schnittstelle separat in Staging ausführen; Auth, RLS, Trigger, Katalogdatenschutz und Mehrnutzertrennung prüfen.
4. Den privaten Journalentwurf im Staging ausführen, Commit-/Rollback-Reihenfolge unter konkurrierenden Transaktionen prüfen und prüfen, ob jede Änderung nach der Migration zuverlässig erfasst wird.
5. Triggerlast, Journalwachstum, private Datenaufbewahrung und physische Löschung klären. Eine spätere Journalkürzung braucht einen zwingenden Reset-/Bootstrapmechanismus.
6. App-Neustart, Verbindungswechsel, verschlüsselte lokale Speicherung, Auth-Session und Android-/iOS-/Web-Browserlaufzeit auf echten Geräten testen.
7. Erst dann Serverfunktionen produktiv freigeben und die entsprechenden Feature-Flags kontrolliert aktivieren.

Bis zu diesen Schritten verbleibt PR #4 im Draft-Zustand; **keine automatische oder produktive Zwei-Wege-Synchronisierung** wird behauptet.
