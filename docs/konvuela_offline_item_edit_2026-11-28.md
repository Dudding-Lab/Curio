# Konvuela – Offline-Bearbeitung und sichere Update-Warteschlange (Phase 12)

Datum: 2026-11-28  
Status: Implementiert im **Draft-PR #4**, Server-SQL nur als **nicht angewendete Migration**, produktive Supabase-Datenbank unverändert.

## Produktverhalten

Die bewusste Nutzeraktion **Speichern** bestätigt die akzeptierten Sachinformationen. Die App erstellt dabei zunächst einen dauerhaften lokalen Datensatz und eine dauerhaft gespeicherte Änderungsoperation. Ein zusätzlicher Verifizieren-Button ist nicht erforderlich.

Zwei Quellen sind zu unterscheiden:

1. **Noch nie hochgeladene lokale Neuanlage:** Solange der Upload nachweislich noch nie begonnen hat (`attempts=0`, kein `last_attempt_at`), kann die Person Titel, Beschreibung und Sachattribute direkt offline ändern. Datensatz und noch ungesendetes Erstellereignis werden gemeinsam überschrieben. Sobald ein erster Übertragungsversuch *vor dem Netzwerkaufruf* dauerhaft vermerkt wurde, ist der ursprüngliche Event-Payload unveränderlich.
2. **Bereits im persönlichen Cloud-Abbild vorhandenes Objekt:** Die App benötigt einen vollständig heruntergeladenen, privaten Objektdatensatz mit einem serverseitigen `revision_token`. Die Nutzeränderungen werden in einem **separaten lokalen Bearbeitungsdatensatz** und in der vorhandenen Outbox gespeichert. Die schreibgeschützte Cloud-Kopie und die ursprünglichen lokalen Erstellereignisse bleiben unangetastet.

Die globale, ausschließlich online gespeicherte Konvuela-Katalogdatenbank wird **nicht** als lokale Bearbeitungskopie heruntergeladen. Private Notizen bleiben private Daten und dürfen niemals automatisch in globale Katalogfakten übergehen.

## Unveränderliche Ereignisse und abhängige Bearbeitungen

Die erste bestätigte Offline-Änderung erhält eine UUID als `event_id`, einen festen Payload einschließlich `server_id`, Titel, Beschreibung, akzeptierter Attribute und **ursprünglichen** `expected_revision_token`.

Weitere lokale Speichervorgänge erzeugen jeweils eine **neue** unveränderliche UUID und einen neuen gespeicherten Payload. Das neue Event enthält `depends_on_event_id` mit Bezug auf die vorherige Operation. Für dieses Event bleibt `expected_revision_token=null`, solange der Vorgänger noch nicht vom Server quittiert wurde.

- Der Upload führt zunächst die erste Operation aus.
- Der Server gibt die neue Revisionskennung zurück.
- Die App speichert die Quittung und trägt diese Revisionskennung im *noch nicht gesendeten* Nachfolgeevent ein – alles in einer lokalen Datenbanktransaktion.
- Erst danach kann der Nachfolger hochgeladen werden.
- Bei verloren gegangener Antwort wird **genau derselbe** vorab gesicherte Payload mit derselben Ereignis-ID wiederholt.

Die lokale Queue legt die Reihenfolge je Objekt durch die explizite `last_event_id`-Verknüpfung und nicht durch identische Zeitstempel fest.

## Neuer, nicht angewendeter Serverentwurf

`supabase/proposed_migrations/20261128210000_konvuela_idempotent_verified_item_edit.sql`

- Private, RLS-geschützte Tabelle `kovunela.verified_item_edit_receipts` mit `primary key(user_id,event_id)`. Die Quittung speichert eine SHA-256-Payload-Prüfsumme, Zielobjekt und neue Revisionskennung, aber **keinen Klartext der privaten Beschreibung**.
- `public.kv_sync_apply_verified_item_edit` ist nur für authentifizierte Nutzer freigegeben.
- Identische wiederholte Events liefern denselben `revision_token` und `replayed=true`, ohne eine zweite Änderung oder erneute Katalogbestätigung auszulösen.
- Der Versuch, dieselbe Event-ID mit anderem Payload zu verwenden, wird abgelehnt.
- Neue Ereignisse mit einer veralteten Versionskennung erhalten einen Konfliktfehler `P0001`, **ohne** den Serverdatensatz zu verändern.
- Der bestehende, owner-validierte atomare Bearbeiten-und-Verifizieren-Vorgang wird ausschließlich intern durch die neue idempotente RPC aufgerufen. Direkte Client-Ausführung der ursprünglichen nicht-idempotenten Bearbeitungsfunktion bleibt verwehrt.
- Das Nachtragen einer Quittung und die private Änderung committen bzw. rollen **gemeinsam** zurück. Der private Katalogprozessor erhält nur über den bestehenden geprüften Freigabeprozess Beiträge; die Edit-RPC veröffentlicht keine Sachinformationen direkt.

## Konflikte und Fehler

Ein verifizierter Serverkonflikt `P0001` markiert die betroffene lokale Operation als `conflict` und behält ihren Payload sowie die lokale Fassung. Automatische Wiederholungen dieser Operation sind gesperrt. Die lokale Anzeige stellt gespeicherte eigene Angaben und die zuletzt bekannte Cloud-Fassung gegenüber.

Bei fehlender Verbindung bleibt das Event `pending` mit derselben ID; es wird bei einem späteren ausdrücklich freigegebenen Upload erneut übertragen. Ein unbekannter Serverfehler führt **nicht** zum Löschen lokaler Daten. Ein serverseitig gelöschtes Objekt kann als Konflikt sichtbar werden, aber niemals den lokalen Entwurf automatisch beseitigen.

Eine automatische **3-Wege-Zusammenführung einzelner Sachfelder** ist noch nicht implementiert. Für eindeutig vom Server bestätigte Versionskonflikte stehen jedoch bereits zwei ausdrücklich bestätigte Gesamtfassungsentscheidungen mit lokaler Archivierung bereit.

## Bewusste Entscheidung nach einem eindeutigen Serverkonflikt

Der Flutter-Dialog erlaubt inzwischen **nur bei einem tatsächlich vom Server bestätigten Konflikt (`P0001`)** zwei bewusste Optionen:

1. **Cloud-Fassung übernehmen:** Die vorherigen konfliktbehafteten und noch ungesendeten Folgeoperationen werden in einer lokalen Historie gesichert und aus der aktuellen Warteschlange genommen. Die schreibgeschützte Cloud-Kopie wird nicht überschrieben.
2. **Eigene Fassung behalten:** Die bisherige Ereigniskette wird archiviert. Ein **neuer** unveränderlicher Bearbeitungsauftrag erhält eine neue Event-UUID und die ausdrücklich ausgewählte Cloud-Revisionskennung als Voraussetzung. Beim späteren Upload führt der Server die Versionsprüfung erneut aus; weitere inzwischen eingetroffene Fremdänderungen bleiben geschützt.

Vor jeder Entscheidung erscheint eine Bestätigung. **Eine nach dem Konflikt neu abgerufene private Cloud-Kopie ist zwingend erforderlich**; ein davor gespeicherter Cache reicht nicht. Das lokale Archiv `personal_item_edit_history` speichert die bisherige Fassung und sämtliche verworfenen Event-Payloads, sodass der frühere Stand nachträglich lesbar bleibt. Ein späteres Wiederherstellen aus diesem Archiv ist noch nicht als eigener Workflow implementiert. Solange die lokale Datenbank nicht verschlüsselt ist, ist das Archiv ebenfalls **nicht ausreichend für eine öffentliche Freigabe geschützt**.

**Wichtig:** Eine rein aus zwischengespeicherten Cloud-Daten vermutete Abweichung ist **kein** Beweis dafür, dass ein Server-Edit fehlgeschlagen ist. In diesem Fall sind beide potentiell datenverwerfenden Entscheidungen gesperrt. Ebenso werden abhängige Operationen, deren Upload möglicherweise bereits begonnen hat, nicht automatisch verworfen. Beim serverseitig gelöschten Objekt kann keine alte Fassung mittels Update wiederhergestellt werden; dafür wäre ein separater bewusst bestätigter Neuerfassungsprozess erforderlich.

Die neuen Tests decken beide Entscheidungen, Archivierung, unbestätigte Cache-Konflikte und möglicherweise schon versendete Folgeoperationen ab.

## Flutter-Implementierung

- `data/local_konvuela_store.dart`: Korrektur sicher noch nicht gesendeter Erstellungen, Vorab-Markierung von Uploadversuchen.
- `data/offline_verified_item_edits.dart`: private bearbeitbare Kopie, unveränderliche abhängige Events, atomare Serverquittungen, Konfliktbewahrung.
- `data/verified_item_edit_sync.dart`: separater authentifizierter Update-RPC-Transport und sequenzierter Uploader.
- `data/konvuela_sync_engine.dart`: Erstellung und Bearbeitung werden strikt getrennt; der alte Create-Uploader darf keine Update-Events an die falsche RPC senden.
- `presentation/offline_item_edit_screen.dart`: offlinefähige Bearbeitungsmaske, Bearbeitung vorhandener Attribute und lokales Speichern.
- `presentation/paged_replica_panel.dart`: privates Cloud-Abbild und Offline-Bearbeitungsstände mit Konfliktvergleich.
- `presentation/konvuela_home_screen.dart`: Bearbeitung noch nicht gesendeter lokaler Neuanlagen.

Der bestehende `KONVUELA_PAGED_PULL_ENABLED`-Schalter ist standardmäßig **false**. Der zusätzliche Uploadschalter `KONVUELA_VERIFIED_EDIT_SYNC_ENABLED` ist ebenfalls **false**. Die neuen RPCs sind nicht produktiv installiert; keine der beiden Uploadfunktionen darf vor der Stagingfreigabe aktiviert werden.

## Tests

Dart-/Flutter-Unit-Tests prüfen: Offline-Speicherung ohne Änderungen an der Cloud-Kopie, zwei aufeinanderfolgende unveränderliche Bearbeitungen, sukzessive Versionsfreigabe, verlorene Serverantwort mit derselben ID, definitiven Versionskonflikt, Cloud-Löschmarkierung, Korrektur noch nie gesendeter Erstellungen und Trennung der Create- und Edit-Transporte.

PostgreSQL-CI prüft darüber hinaus: private RPC-Rechte, Wiederholungen nach verloren gegangener Quittung, Verweigerung veränderter Payloads mit alter Ereignis-ID, Versionskonflikte, Eigentumsrechte und die Deduplication bei echten parallelen Datenbankverbindungen.

**Diese Prüfungen laufen auf einer synthetischen isolierten PostgreSQL-Testdatenbank, nicht auf einer mit produktiven Daten restaurierten Supabase-Umgebung.**

## Freigabeblockaden

- Nachweislich wiederherstellbares und verschlüsseltes Supabase-Backup;
- Abgleich der fehlgeschlagenen Remote-Migrationshistorie;
- realistische, isolierte Supabase-Staging-Umgebung mit echten Vorlagen, Auth, RLS und Katalogprozessor;
- Test paralleler Geräte unter schwankender Verbindung und nach App-Neustart;
- Verschlüsselung privater lokaler Daten;
- vollständige manuelle Konfliktauflösung;
- Revision-/Update-/Delete-Protokolle für sämtliche bereits existierenden Haushalts- und Sammlungsfunktionen.

Bis dahin: **Draft PR, keine Freigabe, kein Merge, keine produktiven Änderungen.**
