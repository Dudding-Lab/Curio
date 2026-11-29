# Konvuela – verschlüsseltes Wiederherstellungsarchiv (Phase 15)

Datum: 29.11.2026  
Status: **Nur im Draft-PR #4; nicht für Nutzer aktiviert, keine produktiven Daten bewegt.**

## Hintergrund

Die lokale verschlüsselte `v2`-Datenbank nutzt einen pro Konto erzeugten, gerätegebunden gespeicherten Schlüssel. Bei Verlust dieses Schlüssels (z. B. Gerätewechsel, defekte Installation, fehlende Systemschlüsselsicherung) sind die lokal gespeicherten Daten nicht automatisch rekonstruierbar. Der Online-Katalog ist dafür kein Ersatz, weil private Notizen, ungesendete Bearbeitungen und Warteschlangen dort absichtlich nicht öffentlich stehen.

Die alte unverschlüsselte `v1`-Datenbank darf deshalb **nicht** automatisch gelöscht werden. Bevor sie bereinigt werden darf, brauchen wir eine unabhängig vom Geräteschlüssel lesbare, nachweislich außerhalb des Geräts gespeicherte und erfolgreich zurückgespielte Sicherung.

## Implementierung

`flutter_app/lib/features/konvuela/data/private_recovery_bundle.dart` stellt zwei reine Speicheroperationen bereit:

- `PrivateRecoveryBundle.create(encryptedDatabase, accountId, recoveryPassphrase)`: Gibt ein vollständiges, **nur verschlüsselt** vorliegendes Archiv als Bytes zurück. Es wird **keine Datei geschrieben**, kein Cloud-Upload ausgelöst und kein Nutzerkonto verändert.
- `PrivateRecoveryBundle.inspect(bytes, accountId, recoveryPassphrase)`: Entschlüsselt das Archiv im Arbeitsspeicher, importiert das vollständige Sembast-Exportformat in eine **neue In-Memory-Testdatenbank**, exportiert es erneut und prüft vollständige inhaltliche Gleichheit. Das Ergebnis sind ausschließlich Datensatzanzahlen je Store – keine privaten Feldinhalte. Bestehende lokale Datenbanken werden nicht verändert.

Das gesamte Sembast-Exportformat wird gesichert, nicht nur eine Auswahl der bekannten Stores: persönliche Objekte/Sammlungen, Outbox (einschließlich stabiler Ereignis-IDs und Uploadversuche), private Cloud-Replikate, Bearbeitungsentwürfe, Änderungshistorie, Löschmarkierungen, Templates und der V2-Fertigstellungsmarker.

### Kryptografisches Archivformat

- AES-256-GCM mit neuer Nonce je Archiv;
- 16 Byte zufälliges Salt, PBKDF2-HMAC-SHA256 mit 310.000 Iterationen und 256-Bit-Schlüssel;
- Zuordnung zur Konto-UUID und KDF-Parameter mittels authentifizierter Zusatzdaten (AAD);
- versionierter Header mit Algorithmus und Parametern sowie Base64-kodierten Salt/Nonce/MAC/Ciphertext;
- nur unter dem richtigen Wiederherstellungspasswort lesbar; kein Plattform-/Supabase-Schlüssel wird exportiert;
- vorläufige Größenobergrenze für In-Memory-Sicherungen: 64 MiB Klartext-Snapshot;
- Fehlversuche bei falscher Passphrase, anderem Konto oder beschädigtem Archiv liefern nur generische Fehlermeldungen ohne Datenwerte.

**Wichtig:** PBKDF2 schützt nicht vor schwachen menschlichen Passwörtern. Vor Freigabe ist ein starkes, möglichst zufällig erzeugtes Wiederherstellungsgeheimnis mit sicherer Aufbewahrung erforderlich. Eine künftige Argon2id-/Speicherkosten-Variante kann für neue Archivversionen separat ergänzt werden. Bestehende Archive müssen dauerhaft versionskompatibel bleiben.

## Teststrategie

`flutter_app/test/features/konvuela/private_recovery_bundle_test.dart` prüft:

1. Verschlüsseltes Archiv enthält keine Klartextnotizen, Seriennummern oder Archivtexte.
2. Offline-Daten, Events, Cloud-Kopien, Konfliktentwürfe und Historie sind nach dem vollständigen In-Memory-Restore vorhanden.
3. Archivprüfung gelingt **auch nach simuliertem Verlust des ursprünglichen Geräteschlüssels**, denn die Passphrase leitet einen unabhängig gespeicherten Archivschlüssel ab.
4. Falsches Passwort, anderes Konto und manipuliertes Ciphertext führen zu Ablehnung.
5. Unverschlüsselte Legacy-Datenbanken ohne bestätigten `v2`-Marker können nicht fälschlich als verifiziertes v2-Archiv gesichert werden.
6. Offensichtlich zu schwache Passphrasen werden vor dem Export abgelehnt.

## Wichtig: Noch keine echte Gerätewiederherstellung

Die jetzige `inspect`-Funktion beweist einen vollständigen **isolierten** Datenbank-Roundtrip, aber legt **keine neue verschlüsselte lokale Datenbank auf einem Nutzergerät** an. Ein produktiver Geräte-Restore braucht zusätzlich:

- sichere Auswahl eines vom Nutzer explizit gewählten Archivspeicherorts (Dateisystem, Plattformfreigabe);
- eine nach dem Export tatsächlich abgeschlossene Dateischreibung mit read-back und authentifiziertem Reimport aus **genau dieser gespeicherten Datei**;
- explizite Eingabe der Recovery-Passphrase, sicheren neuen v2-Geräteschlüssel und Umstellung des mitgesicherten alten v2-Markers;
- niemals Überschreiben einer vorhandenen Gerätedatenbank ohne separate Nutzerentscheidung, Backup-Vergleich und kontrollierten Wiederherstellungsplan;
- Schutz vor zwei App-Instanzen/Tabs, die während der Sicherung/Migration neue Offline-Aufträge schreiben; der v1→v2-Umstellungsweg prüft jetzt nach der Kopie ein zweites Mal, ob der komplette v1-Snapshot inzwischen verändert wurde, und verweigert dann den Fertigstellungsmarker, aber dies ersetzt **keine** Cross-Process-/Browser-Tab-Sperre;
- tests mit echten Android-/iOS-Installationen, Web-IndexedDB, App-Neustart, Gerätewechsel, Browser-Datenspeicherung und beschädigten Dateien;
- dokumentierte Aufbewahrungs- und Datenschutzregel für alte `v1`-Daten und auf dem Gerät zurückbleibende temporäre Kopien.

Eine Sicherung **nur im RAM** oder nur auf demselben Gerät gilt nicht als Nachweis einer echten Wiederherstellbarkeit. Allein das Erstellen und erfolgreiche Testen eines Archivs erteilt **keine Löschfreigabe** für `v1`.

## Schutzregeln bis zur Freigabe

- Keine Funktion zum automatischen Löschen der alten lokalen `v1` implementieren.
- Keine stille Migration oder automatische Aktivierung des verschlüsselten Speichers; `KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED` bleibt standardmäßig `false`.
- Keinen privaten Inhalt, Passphrase oder abgeleiteten Schlüssel in Logs, öffentliche Katalogtabellen oder Supabase hochladen.
- SQL-Sync-Migrationen bleiben separat als nicht angewendete Entwürfe; Produktiv-Backup, Supabase-Auth/RLS-Staging und realer Gerätestand sind weiterhin Freigabeblockaden.
