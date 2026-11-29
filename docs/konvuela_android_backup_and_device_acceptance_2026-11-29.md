# Konvuela – Android-Backup-Schutz und Geräteprüfung (Phase 23)

Stand: 29. November 2026. Nur Draft-PR #4, keine produktive Freigabe.

## Ausgangspunkt

Phase 22, Commit `debc88ee`: Android-Debug-APK, iOS-Simulator und
Web-Release-Vorschau sind in GitHub Actions erfolgreich kompiliert worden
(Lauf 46240402405). Die Builds verwenden absichtlich ungültige
Supabase-Platzhalter; keine erfolgreiche Anmeldung ist damit nachgewiesen.

## Android-Datenschutz

Der temporäre Plattformgenerator setzt im Hauptmanifest:

- `android:allowBackup="false"`
- `android:fullBackupContent="@xml/konvuela_backup_rules"`
- `android:dataExtractionRules="@xml/konvuela_data_extraction_rules"`

Die beiden Ressourcen werden erzeugt, nicht aus einem bestehenden
nativen Projekt überschrieben. Für Android bis API 30 sowie für
Cloud-Backup und Geräte-zu-Geräte-Transfer ab API 31 werden alle neun
dokumentierten App-Backup-Domänen ausgeschlossen (auch device-protected
storage). Das vermeidet insbesondere die unkontrollierte Wiederherstellung
privater Datenbankdateien, Auth-Token und Schlüsselcontainer. Bei einem
bereits gesetzten Manifest-Attribut oder vorhandenen Ressourcen bricht
der Generator ab, statt eine bestehende Regel zu überschreiben.

Das Verhalten von allowBackup allein ist auf Android 12+ herstellerabhängig;
die expliziten Ausschlussregeln sind deshalb zusätzlich erforderlich.
Quelle: https://developer.android.com/identity/data/autobackup

Dies ist eine konservative Entwicklungsentscheidung, keine nachgewiesene
universelle Gerätesicherheitsgarantie. Auch OEM-Transfers und neuere
plattformübergreifende Transferverfahren müssen geprüft werden. Der
bewusst vom Nutzer exportierte, passwortgeschützte Recovery-Bundle bleibt
der vorgesehene portable Wiederherstellungsweg. Extern ausgewählte
Dateispeicher unterliegen eigenen Regeln; Nutzer dürfen ihre einzige
Sicherung nicht ausschließlich auf dem alten Gerät aufbewahren.

## Prüfungen

```bash
cd flutter_app
python3 -m unittest discover -s tool -p 'test_bootstrap_platform_preview.py' -v
```

Die Tests kontrollieren XML-Attribute, alle Ausschlüsse, unveränderte
Aktivitäts-/Netzwerkattribute und das Verweigern bereits vorhandener Regeln.
Der Android-Preview-CI-Job führt diese Tests vor dem Build aus. Dies ersetzt
keine Prüfung des final zusammengeführten APK-Manifests oder eines Geräts.

## Abnahmeprotokoll (noch offen)

| Gate | Prüfschritt | Erwartung |
|---|---|---|
| A1 | Android APK mit explizit freigegebenem Staging-Backend | Anmeldung auf echtem Gerät, kein produktiver Zugriff |
| A2 | Zwei Staging-Konten, Haushalte/Sammlungen und Accountwechsel | Nur berechtigte Daten; alter lokaler Store wird geschlossen |
| A3 | Android API <=30 und >=31, Backup/Transfer inklusive OEM-Verhalten | Keine private Datenbank, Session oder Schlüsselcontainer durch OS-Backup wiederhergestellt |
| A4 | Kontrolliert aktiviertes v2 + Recovery auf Staging-Android | Export, unabhängige Dateiauswahl, neue Installation/leerem Ziel, neues Gerätekey, vollständige Outbox |
| A5 | iPhone mit Entwicklungs-Signierung | Keychain, Kamera, Dateiauswahl, Sperre, Abmeldung und Recovery prüfen |
| A6 | Web | Auth-/Haushalts-Smoke-Test; v2 bleibt bis Mehr-Tab-Schutz blockiert |
| S1 | Isolierte Supabase-Staging-Instanz | Backup/Restore, Migrationshistorie, echte Auth/RLS, Zwei-Nutzer- und Replay-Tests |
| S2 | Erst nach S1: kontrollierte Sync-Flags | Offline-Neuanlage, verlorene Antwort, Wiederholung, Konflikt und Wiederherstellung |

Für alle Gerätetests nur synthetische Daten und ein explizit freigegebenes
Staging-Projekt verwenden. Keine Produktions-Secrets im Client. Native
Runner und Paketkennungen sind weiterhin vorläufig. Kein Merge, keine
produktiv aktivierten Flags, keine Supabase-Migration und keine Löschung
von v1-Daten im Rahmen dieser Phase.
