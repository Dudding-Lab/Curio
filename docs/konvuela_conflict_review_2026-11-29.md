# Konvuela – Konsolidierung und Feldvergleich bei Bearbeitungskonflikten (Phase 13)

Datum: 29. November 2026  
Status: Änderungen im Draft-PR #4, **keine produktive Datenbankmigration**, kein Merge.

## Bestand, vor dieser Phase überprüft

Die vorherige Phase hatte bereits folgende echte, im GitHub-Zweig vorhandene Komponenten eingeführt:
- `OfflineVerifiedItemEdits`: lokale, per Konto isolierte Bearbeitungsentwürfe, immutable Event-IDs, verkettete Abhängigkeiten und kontrollierte Konfliktauflösung;
- `VerifiedItemEditSyncEngine`: RPC-Transport mit idempotenter Ereignis-ID und Server-Revisionsprüfung;
- `OfflineItemEditScreen`: Offline-Editor für bestehende private Cloud-Objekte und neue, noch nicht gesendete lokale Objekte;
- `PagedReplicaPanel`: manuell gestarteter privater Cloud-Abgleich, Konfliktprüfung und zwei ausdrücklich bestätigte Entscheidungen;
- `20261128210000_konvuela_idempotent_verified_item_edit.sql`: nicht produktiv ausgerollte serverseitige Wiederholungssicherung.

Die davor zusätzlich vorhandene Datei `local_verified_edit_store.dart` war ein **unbenutzter zweiter Entwurfs- und Outbox-Weg** mit einem anderen Store-Namen. Sie und ihr ausschließlich dazugehöriger Test wurden entfernt, um keine unterschiedlichen, möglicherweise auseinanderlaufenden lokalen Warteschlangen zu unterhalten. Der eingebaute `OfflineVerifiedItemEdits`-Pfad und sein Archiv wurden **nicht** verändert oder gelöscht.

## Neue Konfliktansicht

`presentation/private_item_version_comparison.dart` vergleicht die **bereits gespeicherten privaten** lokalen und zuletzt empfangenen Cloud-Werte. Es werden ausschließlich tatsächlich unterschiedliche Felder angezeigt:

- Titel und private Beschreibung;
- die Vereinigung der vorhandenen Attributschlüssel, alphabetisch sortiert;
- Zahl, Boolesche Werte, Text, JSON-Listen und verschachtelte Strukturen;
- fehlende Felder getrennt von `null` und leeren Strings.

`presentation/paged_replica_panel.dart` nutzt diesen Vergleich im bestehenden Konfliktdialog und zeigt lokale und Cloud-Werte in zwei Textspalten. Fehlende Felder und Tombstones bleiben sichtbar. Die App **führt die Attribute nicht automatisch zusammen**. Sie bietet weiterhin erst nach einem autoritativen Serverkonflikt, einem anschließenden frischen Cloud-Abruf und bewusster Bestätigung die ganze lokale bzw. die ganze Cloud-Fassung an. Der bisherige Archivierungs- und Datenschutzmechanismus bleibt unverändert.

Die Funktion liest nur `personal_full_cloud_items` und lokale private Entwürfe. Sie schreibt nichts in den öffentlichen Konvuela-Katalog und fordert keine Freigabe fremder Daten an.

## Tests

`test/features/konvuela/private_item_version_comparison_test.dart` prüft:
- gleichbleibende Attribute ohne falsch positive Unterschiede;
- alle abweichenden Felder inklusive Titel/Beschreibung, Feldentfernungen, `null`, booleschen und numerischen Werten;
- tief verschachtelte JSON-Objekte mit unterschiedlicher Schlüsselreihenfolge;
- entfernte Cloud-Objekte, wobei private lokale Angaben sichtbar bleiben.

Daneben bleiben die bestehenden Tests für sequenzierte Offline-Änderungen, wiederholte Uploads nach Antwortverlust, absichtlich erzeugte Versionenkonflikte, Archivierung, Rechteprüfung und parallele SQL-Transaktionen bestehen.

## Grenzen und nächste Gates

- Die Konfliktansicht ist weiterhin an die nur für Testzwecke freigegebene private Cloud-Kopieroberfläche gebunden; Standard-Feature-Flags bleiben **deaktiviert**.
- Die Edit-RPCs sind ausschließlich unter `supabase/proposed_migrations`; keine produktive Supabase-Funktion wurde installiert.
- Es gibt noch **keine per Attribut auswählbare Drei-Wege-Zusammenführung**, keine automatische Hintergrundsynchronisierung und keine durchgehend verschlüsselte lokale Datenbank.
- Für reale Staging- und Gerätetests ist eine nachgewiesen wiederherstellbare Sicherung erforderlich. Repräsentative Supabase Auth-/RLS-, Typvorlagen-, Datenschutz- und Zwei-Konten-Integrationstests bleiben Freigabeblockaden.
