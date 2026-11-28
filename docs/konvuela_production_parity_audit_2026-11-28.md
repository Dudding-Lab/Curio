# Konvuela: Abgleich der SQL-Testumgebung mit dem realen Supabase-Schema

Datum: 2026-11-28  
Status: Umsetzung ausschließlich im Draft-PR #4. Keine Änderung des produktiven Supabase-Schemas, keine Migration angewendet.

## Tatsächliche Struktur, am 28.11.2026 lesend geprüft

- Supabase-Projekt `tgawxheqrcqhcvxaexvd`; die ältere, nicht aktive Projektkennung darf nicht verwendet werden.
- `kovunela.ensure_personal_workspace()` sucht oder erzeugt den persönlichen Workspace des aus `auth.uid()` ermittelten Nutzers und stellt dessen Eigentümer-Mitgliedschaft in `kovunela.workspace_members` sicher.
- `kovunela.create_personal_collection(text,text)` und `kovunela.create_personal_item(text,text)` prüfen Authentifizierung sowie Titel- und Beschreibungslängen und verwenden `ensure_personal_workspace()`.
- Der echte Standardvorlagenweg `kovunela.create_standard_personal_item(text,text,text,jsonb)` erzeugt oder findet Vorlagenversionen und delegiert an die typisierte Speicherung. **Dieser viel umfangreichere Weg bleibt im synthetischen CI noch vereinfacht.**
- Eine partielle Eindeutigkeitsregel `kv_one_personal_workspace` schützt genau einen persönlichen Workspace pro Nutzer. `workspace_members` erzwingt gültige Rollen und eindeutig zugeordnete Mitgliedschaft.
- Die private Katalog-Warteschlange `kovunela_catalog.contribution_queue` referenziert das private Objekt mit `ON DELETE CASCADE`. Ihr Datensatz enthält interne IDs und Verarbeitungsstatus, aber keine unkontrollierten Objektbeschreibungen als publizierte Katalogfakten. Sie darf **nicht** mit der öffentlichen Katalogdatenbank verwechselt werden.
- Der Trigger `kovunela_catalog.enqueue_item_contribution()` hat aktuell sowohl INSERT als auch bestimmte UPDATEs als Auslöser und setzt `confirmed_at` und `confirmed_item_updated_at`. Damit kann eine technische Hintergrundänderung wie eine Verifizierung wirken. Das ist **nicht** die gewünschte Produktregel.
- Der nachgelagerte Prozessor `kovunela_catalog.process_contribution_batch()` prüft bereits, ob `confirmed_item_updated_at` mit `items.updated_at` übereinstimmt und verwirft geänderte/veraltete Kandidaten. In der gegenwärtigen frühen Katalogversion kommen nur ausreichend erkennbare Bücher mit gültiger ISBN für die weitere Verarbeitung infrage.
- `public.kv_confirm_item_catalog_contribution(uuid)` prüft innerhalb der Funktion den erstellenden Nutzer und bestätigt ein nicht gelöschtes Objekt. Sie ist derzeit jedoch **weder für `authenticated` noch `anon` ausführbar**. Sie darf nicht unüberlegt freigeschaltet werden; der künftige verifizierte Bearbeiten-und-Speichern-Workflow soll diesen Schritt kontrolliert und möglichst atomar durchführen.

## Erweiterte synthetische SQL-CI

Unter `supabase/tests/synthetic_bootstrap.sql` wurden echte Strukturmerkmale nachgezogen:
- Teilindex für persönliche Workspaces;
- `workspace_members` mit Eigentümer-, Rollen- und FK-Prüfung;
- dem realen Schema entsprechende `ensure_personal_workspace`-, Collection- und generische Item-Erstellfunktionen;
- Katalogwarteschlange mit realen Verarbeitungsstatus/Fremdschlüsseln und dem tatsächlichen bestehenden Enqueue-Trigger.

Die synthetischen Tests bilden **nicht** die vollständigen Standardvorlagen, das bisherige Curio-Haushaltsmodell, realen Supabase Auth, sämtliche Policies oder den produktiven Katalogprozessor ab. Daher sind sie kein Ersatz für eine realistisch wiederhergestellte Datenbank.

## Neue Staging-Migration für Speichern = Verifizieren

`supabase/proposed_migrations/20261128190000_konvuela_catalog_save_verification_gate.sql` ist **nur ein Vorschlag**:

1. Ein initialer Item-INSERT durch den bewussten Speichervorgang bestätigt den Datensatz.
2. Spätere Hintergrundänderungen von Titel, Attributen usw. bestätigen Katalogbeiträge nicht mehr automatisch.
3. Soft-Deletes räumen ausstehende Kandidaten weiterhin auf. Ein bloßes Hintergrund-Restore bestätigt nicht automatisch erneut.
4. Ein späterer expliziter Nutzer-Speichervorgang zum **Bearbeiten** muss eine abgesicherte Bestätigung in derselben Transaktion wie die Änderung auslösen; diese Bearbeiten-und-Bestätigen-API ist noch nicht umgesetzt.
5. Bereits bestehende Warteschlangeneinträge müssen vor einer produktiven Umstellung auf vorhandene Verifizierungsqualität und Frische geprüft werden. Ohne diese Prüfung ist der Triggerwechsel **nicht** freigabefähig.

SQL-Regressionstests prüfen den geschützten INSERT, nicht-verifizierende Hintergrundänderungen und Löschungen.

## Blocker und nächste Gates

- Eine echte, verschlüsselte Produktionssicherung, die nachweislich in eine unabhängige Umgebung zurückgespielt wurde, ist weiterhin offen.
- Die Supabase-Branch-Übersicht meldete für `main` `MIGRATIONS_FAILED`; Migrationshistorie und GitHub müssen vor Deployment abgeglichen werden.
- Die Upload-, Full-Pull-, inkrementellen Pull- und neue Save-Verification-Migration liegen unter `supabase/proposed_migrations` und werden **nicht** automatisch ausgerollt.
- Eine echte Staging-Probe muss alle verifizierten Felder, Katalog-Privacy, Zwei-Konten-Isolation, gültige ISBN, die originalen typisierten Vorlagenroutinen und konkurrierende Transaktionen prüfen.
- Die clientseitige Offline-Verschlüsselung, Cloud-Restore/Backup-Strategie, Konfliktoberfläche und echte Android-/iOS-/Web-Gerätetests sind ebenfalls noch offen.

**Bis diese Gates erfüllt sind, bleiben PR #4 und der produktive Synchronisierungs-Upload gesperrt.**
