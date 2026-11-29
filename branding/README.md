# Konvuela Brand-Kit · v1.1.0

Freigegebene technische Umsetzung des ausgewählten Logo-Konzepts 03 (Premium). Enthält editierbare SVGs, gerenderte PNGs, Plattform-Icons, Splash-Grafiken, Design-Tokens und Gestaltungsregeln.

## Einstieg
1. `preview/brand-overview.png` – Übersicht der rekonstruierten Marke.
2. `guidelines/brand-guidelines.md` – Einsatzregeln und Gestaltungsprinzipien.
3. `guidelines/contrast-check.md` – rechnerische Kontrastprüfung ausgewählter UI-Farbpaare.
4. `reference/approved-concept-03.png` – freigegebene visuelle Ausgangsvorlage.

## Verzeichnisstruktur
| Pfad | Inhalt |
|---|---|
| `logos/svg/`, `logos/png/` | Hauptlogo und Bildmarke: Light, Dark, transparent, einfarbig, kleine Größen (SVG) |
| `icons/master/` | App-Icon-Master SVG und PNG |
| `icons/android/` | Adaptive Icon XML, Vordergrund-PNGs je Dichte, Legacy-Icons |
| `icons/ios/` | Xcode AppIcon.appiconset mit 1024-px-RGB-PNG |
| `icons/web/` | SVG/ICO/PNG-Favicon, PWA-Icons, Apple Touch, Manifest-Beispiel |
| `icons/windows/`, `icons/macos/` | Desktop-Ressourcen ICO und ICNS |
| `splash/` | Light-/Dark-Mode-Symbole und Layout-Vorschauen |
| `tokens/` | JSON und CSS mit Markenfarben und semantischen UI-Rollen |
| `guidelines/` | Richtlinien und Kontrastprüfung |
| `preview/` | Markenübersicht |
| `reference/` | Ursprünglicher Entwurf |

## Integration (framework-neutral)
- Android: Ressourcen unter `icons/android/res/` mit dem App-Resource-Verzeichnis zusammenführen; Manifest auf `@mipmap/ic_launcher` verweisen lassen. Bestehende Ressourcennamen und Build-Konfiguration prüfen.
- iOS: `AppIcon.appiconset` in den Asset Catalog übernehmen und als AppIcon-Set konfigurieren. Native Light/Dark/Tinted-Icon-Optionen können später ergänzt werden.
- Web: Dateien aus `icons/web/` in öffentliche Asset-Pfade kopieren. Beispielmanifest mit tatsächlichen App-Pfaden, Start-URL und Anzeigeeinstellungen zusammenführen. CSS-Token-Datei einmal global importieren, `data-theme="dark"` oder `data-theme="light"` auf das Wurzelelement setzen; ohne Attribut oder mit `data-theme="system"` greift die Systempräferenz. `data-color-theme="petrol|blue|violet"` wählt die UI-Palette (einzelnen Wert einsetzen, Standard petrol).
- Splash: Hintergrundfarbe und Symbol aus dem gewünschten Modus in der jeweiligen Framework-Konfiguration referenzieren.
- Desktop: ICO bzw. ICNS bei späterem Packaging verwenden.

Status: Vektorreproduktion und technische Ressourcen erstellt; keine Markenrechtsprüfung, keine App-Builds oder Geräteabnahme durchgeführt. Keine Repository-Dateien geändert. Inter und die drei UI-Paletten sind freigegeben. Die ergänzenden technischen Farbwerte wurden auf Kontrast geprüft. Siehe Guidelines.

## Neu in v1.1
- Drei UI-Paletten mit jeweils hellem und dunklem Modus. Markenassets unverändert.
- `tokens/design-tokens.json`: `themes[palette][mode]` für neue Integrationen; `color` bleibt als Petrol-kompatibler Alias für vorhandene Verbraucher erhalten.
- `guidelines/theme-integration.md`: Spezifikation für benutzerbezogene Einstellungen, Synchronisierung und Tests.
- `guidelines/contrast-check.md`: erweiterte Kontrastmatrix.
