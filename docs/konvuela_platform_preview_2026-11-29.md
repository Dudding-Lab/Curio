# Konvuela – reproduzierbare Android-, Web- und iOS-Vorschau (Phase 22)

Stand: 29. November 2026 · **nur Draft-PR #4 · nicht für produktive Nutzung**

## Verifizierter Ausgangspunkt

GitHub Actions Lauf [46239614718](https://github.com/Dudding-Lab/Curio/actions/runs/46239614718) hat auf dem damaligen Entwicklungscommit **beide** isolierten, unkonfigurierten Android-Debug- und Web-Release-Builds erfolgreich kompiliert. Die beiden Artefakte gehören zur GitHub-Actions-Ausführung und sind zeitlich befristet. Die Android-APK ist **debug-/entwicklungssigniert**, nicht eine veröffentlichbare, produktiv signierte Play-Store-App; der Web-Build verwendet eine absichtlich ungültige Backend-Adresse.

Bislang lagen keine dauerhaft gepflegten `flutter_app/android/`, `flutter_app/ios/` oder `flutter_app/web/` Runner-Dateien im Repository. Ein lokal gestartetes `flutter run` benötigt daher vorerst eine einmalige, nachvollziehbare Plattformgenerierung.

## Neues, versionsgebundenes Bootstrap-Verfahren

`flutter_app/tool/bootstrap_platform_preview.py` gehört zum Repository. Es verwendet ausschließlich die Python-Standardbibliothek und einen installierten Flutter-SDK. CI pinnt aktuell **Flutter 3.50.1** und erstellt für jede Plattform einen frischen, isolierten Runner:

```bash
cd flutter_app
python3 tool/bootstrap_platform_preview.py android  # Linux/macOS
# oder auf einem Mac:
python3 tool/bootstrap_platform_preview.py ios
# oder:
python3 tool/bootstrap_platform_preview.py web
flutter pub get
```

Das Skript führt jeweils `flutter create --platforms=<plattform> --org app.konvuela --project-name curio --no-pub .` aus und setzt anschließend die **sichtbare Bezeichnung „Konvuela“**. `curio` bleibt vorerst der technische Dart-Paketname aus dem bestehenden Repository. Der generierte native Bundle-/Application-Identifier ist deshalb **vorläufig** und muss vor einem Store-Release verbindlich festgelegt werden.

Weitere feste Regeln:
- Bereits vorhandene Runner-Ordner werden **nicht überschrieben**. Das verhindert, dass manuelle Änderungen an Android/iOS in späteren Durchläufen heimlich verschwinden.
- Prüfsummen der Flutter-Quell- und Projektdateien werden vor und nach `flutter create` verglichen. Ändert die Generierung Code oder bestehende Projektdefinitionen, schlägt der Build fehl.
- Android: `android:label=\"Konvuela\"` und eine explizite `android.permission.INTERNET` im **Haupt-Manifest**, damit spätere Release-Builds die für Supabase nötige Netzberechtigung haben.
- iOS: `CFBundleDisplayName`, `CFBundleName` und beschreibende Kamera-/Fotomediathek-Berechtigungstexte für die Objekterfassung. **Kein automatisches Hinzufügen von iCloud-, Keychain-Sharing- oder Hintergrund-Entitlements**.
- Web: Name, Kurzname und HTML-Titel auf Konvuela. Die App wird nicht automatisch veröffentlicht.

## Drei getrennte CI-Builds

`.github/workflows/flutter-platform-preview.yml` baut:
1. **Web**: `flutter build web --release` auf Linux. Der Flutter-Build ist technisch optimiert, **nicht** für produktive Veröffentlichung konfiguriert.
2. **Android**: `flutter build apk --debug` auf Linux/Java 17. Das APK ist zur Entwicklung signiert, aber nicht für einen Store-Release oder Produktion vorgesehen.
3. **iOS**: `flutter build ios --simulator --debug --no-codesign` auf einem GitHub-macOS-Runner. Es ist **kein installierbares, signiertes iPhone-Paket**. Hiermit werden nur Xcode-/CocoaPods-/Plugin-Kompilierungsfehler früh sichtbar.

Alle CI-Kommandos verwenden ausschließlich `https://konvuela-preview.invalid` und einen eindeutig nicht nutzbaren Publishable-Key als `--dart-define`. **Keine produktiven Supabase-Secrets werden verwendet, angefordert oder in Artefakte eingebettet.** Aus diesem Grund lassen sich die Vorschau-Builds nicht sinnvoll anmelden oder synchronisieren. Nach einem erfolgreichen Lauf können die Artefakte direkt auf der GitHub-Actions-Seite heruntergeladen werden; Speicherung maximal fünf Tage.

## Noch offene Schritte, bevor die native Projektstruktur final eingecheckt werden kann

- Native Runner-Dateien **in einem eigenen geprüften Commit dauerhaft übernehmen**, nachdem App-/Bundle-Identifier, minimale Zielversionen und Kamera-/Galerie-Berechtigungen auf echten Geräten geprüft wurden. Das Skript ersetzt diese abschließende Repo-Pflege **nicht**.
- Android-Test auf einem echten Gerät: Datenbank-Sperren, Offline-Objekte/Outbox, Hintergrundbetrieb, Ab-/Anmeldung, Absturz und Recovery-Picker. Erst dann darf der verschlüsselte `v2`-Modus kontrolliert in Staging eingeschaltet werden.
- iOS-Test auf echtem iPhone: Keychain, CocoaPods, Kamera-/Galerie-Berechtigung, Wiederherstellung auf leerem Profil, `flock` und App-Pause/Prozessende. Für TestFlight benötigen wir Apple-Signing/Provisioning, das aktuell **nicht** eingerichtet ist.
- Browser: Echter Mehr-Tab-Schreibschutz, Umgang mit Browser-Storage-Löschung und sichere Schlüsselverwaltung. Verschlüsseltes Web-`v2` bleibt **fail closed**.
- Staging-Supabase-Instanz sowie Zwei-Nutzer-Auth/RLS- und serverseitige idempotente Replay-Tests, mit nachweislichem Backup und Restore; keine automatische Übernahme in Produktion.
- Für `main` gelten weiter: kein Merge aus Draft-PR #4, keine ungesicherte Migration, keine automatische Löschung unverschlüsselter `v1`-Dateien und keine unbeabsichtigte Aktivierung von `KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED`, `KONVUELA_RECOVERY_UI_ENABLED` oder `KONVUELA_SYNC_ENABLED`.
