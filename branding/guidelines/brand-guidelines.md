# Konvuela – Brand Guidelines
Version 1.1.0 · Designrichtung 03 – Premium

## 1. Identität
Konvuela verbindet Sammeln, Organisieren und gemeinschaftliches Verwalten von Objekten. Die Marke ist modern, hochwertig, vertrauenswürdig und zugänglich. Das geschwungene K und die drei Knotenpunkte stehen für Struktur, Verbindung und gemeinsame Nutzung. Der Produktname lautet Konvuela; die Wortmarke lautet immer **konvuela**.

Die freigegebene gestalterische Referenz ist `reference/approved-concept-03.png`. Die vorliegenden Vektorpfade sind eine manuelle Rekonstruktion dieser Vorlage, keine pixelidentische Umwandlung. Die Rekonstruktion und das Brand-Kit v1.0 wurden am 29. November 2026 freigegeben.

## 2. Logo und Anwendung
- Primärlogo: `logos/svg/konvuela-logo-light.svg` auf hellen, ruhigen Flächen.
- Negativversion: `logos/svg/konvuela-logo-dark.svg` auf Dark Petrol oder vergleichbar dunklen Flächen.
- Beide SVGs und zugehörigen PNGs haben einen transparenten Hintergrund; die Varianten mit `-background` besitzen eine feste Hintergrundfarbe.
- Einfarbige Varianten (`mono-light` / `mono-dark`) verzichten auf Farbverläufe und reduzieren die Vernetzung auf drei ausgestanzte Knoten. Für Prägung, Druck oder einfarbige Anwendungen.
- Bei kleinen Größen vereinfachte Bildmarken (`symbol-small`) oder das Favicon einsetzen. Unter 48 px keine detaillierte Wortmarke verwenden.
- Richtwert für das vollständige Logo: mindestens 160 px Breite digital, etwa 40 mm im Druck; Bildmarke mindestens 24 px. Favicon separat für 16 px vorgesehen. Abweichende Einsatzgrößen im realen Medium testen.
- Schutzraum: mindestens ein Viertel der sichtbaren Bildmarkenhöhe um das Logo (zusätzlicher Freiraum außerhalb der Datei, falls notwendig).
- Nicht strecken, rotieren, spiegeln, eigenmächtig umfärben, mit Konturen oder Schatten versehen oder den Schriftzug neu setzen. Keine unruhigen Hintergrundfotos ohne ruhige Kontrastfläche.
- Die Wortmarke ist aus individuellen Pfaden aufgebaut. Keine Schriftdatei für die Darstellung erforderlich.

## 3. Markenfarben
| Name | HEX | Verwendung |
|---|---|---|
| Dark Petrol | `#123C40` | Hauptfarbe, Wortmarke, dunkle Flächen |
| Medium Petrol | `#206A70` | Primäraktionen im Light Mode |
| Light Accent | `#60B8AD` | Hervorhebungen, Primäraktionen im Dark Mode |
| Pale Background | `#DCEFEB` | Dezente Sekundärflächen |
| Near White | `#F6F9F8` | Light-Mode-Hintergrund, helle Wortmarke |

Die Logo-Farbverläufe basieren auf dieser Palette. In der UI Volltonfarben bevorzugen. Ergänzende neutrale und semantische Farben (Fehler, Erfolg, Warnung, Rahmen) stehen in den Design-Tokens; sie sind keine zusätzlichen Markenfarben. Keine rein farbliche Zustandskennzeichnung. Light Accent nicht als normalgroßen Text auf hellem Grund verwenden. Kontrastpaare siehe `contrast-check.md`.

## 4. Typografie und UI
Verbindliche UI-Schrift: Inter (400/500/600/700); alternativ die jeweilige Systemschrift. Die Schrift wird nicht mitgeliefert. Die UI-Typografie ist freigegeben, die individuelle Wortmarke bleibt davon unabhängig.

- Schriftgrößen: 12 / 14 / 16 / 20 / 28 / 36; Standardtext 16, Zeilenhöhe 1,5.
- Abstände: 4 / 8 / 12 / 16 / 24 / 32 / 48; Standardraster 4.
- Radien: 8 / 12 / 16 / 24; Pill-Elemente maximal gerundet.
- Dezente Schatten, klare Hierarchien, ausreichende Weißräume; pro Ansicht eine klar erkennbare Primäraktion.
- Interaktionen: 120 / 200 / 300 ms. Reduzierte Bewegung respektieren.
- Empfohlene Touch-Ziele: mindestens 48 dp auf Android, 44 pt auf iOS; skalierbare Schrift und dynamische Textgrößen unterstützen.
- Light/Dark Mode über semantische Rollen statt fest eingetragener HEX-Werte implementieren. Systempräferenz respektieren und optional manuelle Umschaltung anbieten.

## 5. Plattformen
Android: adaptive Vordergrundgrafik auf 108-dp-Fläche, Hintergrundfarbe separat. Legacy-Icons je Dichte. Adaptive Systemmasken nicht in das Bild einbacken. Android 13+ themed monochrome icon ist nicht enthalten; kann bei der Integration ergänzt werden.

iOS: 1024 × 1024 px, RGB ohne Alpha. Keine eingebrannten Rundungen. Das mitgelieferte AppIcon-Asset-Catalog-Fragment ist für aktuelle Xcode/iOS-Projekte vorgesehen; ältere Zielversionen können zusätzliche Größen benötigen.

Web/PWA: SVG-Favicon, PNG/ICO-Fallbacks, Apple Touch Icon und 192-/512-px-Icons; separate maskable Version. Manifest-Beispielpfade an die tatsächliche App anpassen.

Windows/macOS: ICO und ICNS als vorbereitete Ressourcen für die spätere Desktop-Entwicklung. Integration und Sichtprüfung auf Zielsystemen ausstehend.

Splashscreen: transparente Symbolvarianten für native Splash-Konfigurationen. Die hochformatigen 1080 × 1920 px Dateien sind nur Layout-Vorschauen; keine vollflächigen Bitmaps erzwingen. Betriebssysteme und Frameworks haben unterschiedliche Startbildschirmvorgaben.

## 6. Pflege und Freigabe
- SVG ist die führende Grafikquelle. Rastergrößen immer aus den Vektordateien erzeugen.
- JSON ist die plattformneutrale Token-Quelle, CSS die Web-Umsetzung. Maße sind in logischen Einheiten zu interpretieren (CSS px, native dp/pt).
- Versionsänderungen der Markenassets und Tokens im Projekt dokumentieren.
- Vor öffentlicher Veröffentlichung: Marken-/Ähnlichkeitsrecherche (Wort- und Bildmarke) vornehmen, native Build- und Darstellungstests durchführen sowie den Kontrast aller tatsächlich implementierten Komponenten prüfen.
- Dieses Paket enthält keinen Eingriff in den App-Code oder das GitHub-Repository.

## 7. Personalisierbare Darstellung (v1.1)

Petrol ist die unveränderliche Markenpalette und Standarddarstellung. Blau und Violett sind ausschließlich UI-Paletten, keine Markenvarianten. Die Wahl ist pro Benutzer, unabhängig von Haushalten. Alle drei Paletten unterstützen Hell, Dunkel und System (sechs effektive Themes). Logo, App-Icon, Splashscreen, Typografie und semantische Statusfarben bleiben unabhängig von der Palette. Für Light/Dark dürfen die bestehenden Logo-/Splash-Varianten genutzt werden. Auf alternativen UI-Farben die Marke auf einer geeigneten kontrastreichen neutralen Fläche platzieren.

Die fünf Basisfarben der Alternativen sind Blau: `#142B4D`, `#28558E`, `#649DE2`, `#DDE9F8`, `#F5F8FC`; Violett: `#302344`, `#624693`, `#A28AD4`, `#E9E1F5`, `#F9F7FC`. Weitere funktionale Farben siehe Tokens.

Die Einstellungen, Synchronisierung und Integrationsanforderungen sind in `theme-integration.md` beschrieben.
