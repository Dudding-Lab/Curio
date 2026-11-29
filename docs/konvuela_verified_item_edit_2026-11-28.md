# Konvuela – atomisches Bearbeiten & Verifizieren (Phase 11)

**Status:** Implementiert als nicht angewendete SQL-Migration im Draft-PR #4, kein produktiver Rollout.  
**Datum:** 28. November 2026

## Produktentscheidung

Die bewusste Nutzeraktion **Speichern** bestätigt die akzeptierten Sachinformationen. Es gibt keinen zweiten Verifizierungsdialog. Ein bloßer Hintergrundabgleich, automatisches Speichern eines Entwurfs oder eine technische Wiederherstellung ist dagegen **keine** neue Verifizierung.

Der globale Konvuela-Katalog bleibt ausschließlich online. Die private Katalogwarteschlange gehört nicht zu veröffentlichten, allgemein nutzbaren Katalogdaten. Der Katalogprozessor darf nur freigegebene, nicht benutzerspezifische Sachinformationen und gültige öffentliche Identifikatoren übernehmen. Private Notizen, Eigentümer, Haushalt, Aufbewahrungsort und private Fotos dürfen nicht als globale Sachfakten übernommen werden.

## Neue, vorerst deaktivierte RPC

`supabase/proposed_migrations/20261128200000_konvuela_atomic_verified_item_edit.sql`

```
public.kv_update_verified_personal_item(
  p_item_id uuid,
  p_title text,
  p_description text,
  p_attributes jsonb,
  p_expected_revision_token text
) -> jsonb
```

Die Funktion:

1. Ermittelt `auth.uid()` selbst; der Client darf weder Eigentümer-ID noch Workspace-ID vorgeben.
2. Sperrt den betroffenen Datensatz mittels `SELECT ... FOR UPDATE`, und zwar nur dann, wenn dessen Ersteller und Eigentümer des **persönlichen** Workspaces der authentifizierte Nutzer sind. Haushaltsmitgliedschaft genügt dafür nicht.
3. Prüft den `revision_token` auf Basis genau derselben JSONB-Felder und desselben SHA-256-Ausdrucks wie die zuvor vorbereitete paginierte persönliche Cloud-Lese-RPC. Ein nicht aktueller Wert löst einen Versionskonflikt aus, **ohne zu speichern**.
4. Validiert Titel (1–200), private Beschreibung (höchstens 5000 Zeichen) und Attribute (JSON-Objekt, maximal 32 KiB) sowie die existente eigene Vorlagenversion, Feldtypen `text/number/boolean/date`, Pflichtfelder und Auswahlwerte.
5. Ändert Titel, Beschreibung, Attribute und `updated_at`. Kategorie und Vorlagenversion können über diese API **nicht** stillschweigend ausgetauscht werden.
6. Ruft die vorhandene intern abgesicherte Bestätigungsfunktion `public.kv_confirm_item_catalog_contribution` **innerhalb derselben Datenbanktransaktion** auf. Erst dadurch wird der neue Stand für die weitere Prüfung in der *privaten* Katalogwarteschlange bestätigt.
7. Liefert die Server-ID, den neuen `revision_token` und den Bestätigungszeitpunkt zurück. Ein Client muss anschließend seinen lokalen Zustand kontrolliert gegen den bestätigten Serverstand abgleichen.

Ein Fehler der Katalogbestätigung muss die gesamte Änderung zurückrollen. Die bestätigende Alt-RPC bleibt **direkt für `authenticated` und `anon` gesperrt**, während die neue owner-gesicherte Edit-RPC ausschließlich für `authenticated` freigegeben wird.

## Beziehung zur vorherigen Trigger-Migration

Die unmittelbar vorherige, ebenfalls **nicht angewendete** Migration `20261128190000_konvuela_catalog_save_verification_gate.sql` schränkt automatische Katalogbestätigungen auf die initiale Erfassung ein und erhält die Löschbereinigung. Hintergrundänderungen dürfen keine Bestätigung erneuern.

Die neue Edit-RPC ist deshalb der kontrollierte, atomare Weg für bewusstes **Bearbeiten und Speichern**. Sie sollte erst ausgerollt werden, wenn beide Migrationen, die realen bestehenden Vorlagenfunktionen, der Katalogprozessor und alte Warteschlangeneinträge im isolierten Staging geprüft sind.

## Testumfang in GitHub Actions

- Auth- und Eigentümerprüfung, auch bei bekanntem fremdem Datensatz;
- serverseitige Versionsprüfung gegen das von der privaten Cloud-Lese-RPC gelieferte Token;
- typisierte Feldvalidierung (Pflichtfelder, Datentypen, erlaubte Optionen, fremde Felder);
- neue Katalogbestätigung exakt auf dem aktualisierten `updated_at`;
- privater Änderungsjournal-Eintrag nach erfolgreichem Edit;
- zwei **parallele** Edits mit identischem Vorversionstoken: der zweite muss auf die erste Transaktion warten und anschließend einen Konflikt melden;
- absichtlich scheiternde Katalogwarteschlange: geänderte Daten und privater Journaleintrag müssen vollständig zurückgerollt werden.

Die synthetische SQL-Testumgebung bildet bestimmte reale Funktionen nach, aber **nicht** den gesamten Katalogprozessor, Supabase Auth oder sämtliche Template-Versions- und RLS-Abhängigkeiten. Die Tests sind keine Produktionsfreigabe.

## Bewusste Nicht-Ziele und Freigabeblockaden

Die Flutter-Erfassungsmaske kann bereits offline **neue** Objekte speichern. Das zuverlässige **Offline-Bearbeiten eines bestehenden Objekts** mit Versionskonflikten braucht dagegen einen eigenen lokalen Revisions-/Änderungs-Outbox-Vertrag und eine Konfliktoberfläche. Die neue Cloud-Edit-RPC darf bis dahin nicht als alleinige Online-Bearbeitungslösung verwendet werden; sonst würde das Offline-First-Versprechen verletzt.

Offen vor der Einführung bleiben eine nachweislich wiederherstellbare verschlüsselte Produktionssicherung, Migrationshistorien-Abgleich, Stagingtests mit zwei echten Auth-Konten, die vollständige Validierung echter Vorlagenversionen, sichere lokale Datenverschlüsselung und Android-/iOS-/Web-Neustarttests. **Weder diese Migration noch der Rest der geplanten Cloud-Synchronisierung wurde produktiv angewendet.**
