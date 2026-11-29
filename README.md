# Konvuela – Sammlungs- und Organisations-App

Konvuela wird zunächst für **Android, iOS und Web** entwickelt. Später sind
Windows und macOS geplant. Das GitHub-Repository heißt aus historischen Gründen
noch `Dudding-Lab/Curio`; auch der interne Flutter-Paketname ist noch `curio`.

## Konzept

- **Haushalte**: Einladungen, Mitgliedschaft und vom Owner kontrollierte Löschung.
- **Persönliche Sammlungen und Objekte**: Private lokale Daten, mit einer
  transaktionalen Offline-Outbox für spätere idempotente Synchronisierung.
- **Konvuela-Onlinekatalog**: Zentral gespeicherte, verifizierte,
  nicht-private Objektdaten. Der Katalog soll durch bewusst beigetragene
  Objekte der Nutzer wachsen; private Haushalts- und Sammlungsdaten dürfen
  dadurch nicht automatisch veröffentlicht werden.
- **Sichere Wiederherstellung**: Verschlüsselte Backup-/Restore-Funktionen
  sind implementiert, aber noch **nicht für produktive Nutzer aktiviert**.

## Technik

Flutter, Riverpod, go_router und Supabase (Auth, PostgreSQL, RLS). Persönliche
Offline-Daten liegen in Sembast; die verschlüsselte v2-Datenbank mit
OS-geschütztem Geräteschlüssel, sicherem Recovery-Archiv und
prozess-/isolatübergreifender Kontosperre befindet sich in der kontrollierten
Testphase.

Die Freigabeschalter
`KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED`,
`KONVUELA_RECOVERY_UI_ENABLED`,
`KONVUELA_SYNC_ENABLED` und
`KONVUELA_PAGED_PULL_ENABLED` sind standardmäßig **deaktiviert**.
Insbesondere ist verschlüsselter Offline-Speicher im Web bis zu einem
nachgewiesenen Mehr-Tab-Schutz blockiert.

## Entwicklungsstart

Voraussetzungen: Flutter SDK (CI verwendet aktuell Version **3.50.1**),
Python 3 und für iOS zusätzlich macOS mit Xcode/CocoaPods.

```bash
git clone https://github.com/Dudding-Lab/Curio.git
cd Curio/flutter_app

# Pin and verify the original Inter font binaries and OFL license once.
# Subsequent preparations use the verified local files without networking.
python3 tool/prepare_inter_fonts.py

# Generiert bei Bedarf den noch nicht dauerhaft eingecheckten nativen Runner
# mit Konvuela-App-Namen, ohne bestehenden App-Code zu überschreiben:
python3 tool/bootstrap_platform_preview.py android
# oder: python3 tool/bootstrap_platform_preview.py web
# oder auf macOS: python3 tool/bootstrap_platform_preview.py ios

flutter pub get
flutter run --dart-define=SUPABASE_URL=STAGING_URL \
  --dart-define=SUPABASE_PUBLISHABLE_KEY=STAGING_PUBLISHABLE_KEY
```

Die Werte `STAGING_URL` und `STAGING_PUBLISHABLE_KEY` sind Platzhalter:
Für einen funktionierenden Start müssen **explizit freigegebene
Staging-Zugangsdaten** verwendet werden. Niemals einen Supabase-`secret`-
oder `service_role`-Schlüssel im Flutter-Client oder Git speichern.

Die Plattformvorschau-Builds in
[GitHub Actions](https://github.com/Dudding-Lab/Curio/actions/workflows/flutter-platform-preview.yml)
kompilieren Android, Web und iOS-Simulator mit absichtlich **unbrauchbaren**
Backend-Platzhaltern. Sie sind keine produktiven Releases und können sich
ohne echte, zulässige Staging-Konfiguration nicht anmelden.

## Entwicklungs- und Freigabeprinzipien

Die laufende Konsolidierung liegt in
[Draft-PR #4](https://github.com/Dudding-Lab/Curio/pull/4) und wird nicht
automatisch in `main` übernommen. Vor dem Release sind unabhängige
Backup-/Restore-Tests, echte Android-/iOS-Gerätetests, iOS-Signierung,
funktionierende Staging-Synchronisierung mit mindestens zwei Nutzern
sowie überprüfte Auth-/RLS-Verträge erforderlich.

**Keine Supabase-Migration direkt in Produktion ausführen.** Historische
Migrationsdateien im Repository können von der aktuellen Datenbank abweichen.
Zuerst müssen Umgebung und Migrationshistorie überprüft und die Rücksicherung
getestet werden. Bestehende Klartext-v1-Daten dürfen nicht automatisch
gelöscht werden.

Weitere technische Entscheidungen und Sicherheitsprüfungen stehen in `docs/`.
