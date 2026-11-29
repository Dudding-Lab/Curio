# Darstellung – Integrationsspezifikation v1.1

## Präferenzen
| Feld | Erlaubte Werte | Standard |
|---|---|---|
| `color_theme` | `petrol`, `blue`, `violet` | `petrol` |
| `appearance_mode` | `system`, `light`, `dark` | `system` |

Die Einstellungen gehören zum Benutzerkonto, nicht zum Haushalt. Die Darstellung ist sofort umzustellen, ohne Neustart. Unter Einstellungen → Darstellung beide Optionen unabhängig anbieten, mit Farbvorschau, ausgewähltem Zustand und Rücksetzung auf Standard. Beschriftungen über das vorhandene i18n-System ausgeben.

## Laufzeit
- Vor der Anmeldung Standard oder eindeutig lokal zugeordneten Cache verwenden; beim Kontowechsel keine Einstellungen eines anderen Kontos übernehmen.
- Beim Start lokale zuletzt bekannte Präferenzen laden, dann Profil synchronisieren. Unbekannte oder fehlende Werte auf Standard normalisieren. Systemmodus folgt auch laufenden Änderungen der OS-Präferenz.
- Änderungen optimistisch anwenden, lokal pro Benutzer speichern und authentifiziert an Supabase übertragen. Bei Offline-Nutzung Änderungen als ausstehend markieren und bei Wiederverbindung wiederholen. Bei mehreren Geräten serverseitig zuletzt akzeptierte Änderung pro Feld als Konfliktregel verwenden; ausstehende lokale Änderungen nicht durch bloßes Laden eines älteren Profils überschreiben. Fehler und Synchronisierungsstatus verständlich anzeigen.
- Bei Abmeldung aktive Darstellung auf Standard zurücksetzen; Cache und ausstehende Änderungen strikt kontogetrennt halten.
- Die konkrete Migration erst nach Prüfung des vorhandenen Profilschemas erstellen: nicht-null Felder mit Standardwerten und CHECK-Constraints oder äquivalenten Typen; RLS auf eigenes Profil begrenzen, keine öffentlichen Lese-/Schreibrechte hinzufügen. Keine Haushalts- oder Katalogdaten ändern.

## Plattformneutraler Token-Vertrag
`themes[color_theme][effective_mode]` liefert semantische Farbrollen; `effective_mode` ist `light` oder `dark`, aus Präferenz und System abgeleitet. Markenassets und `brand` bleiben unverändert. Alle übrigen Tokens sind gemeinsam. Im Web `data-color-theme` auf `document.documentElement` setzen, `data-theme` auf `light`, `dark` oder `system` (alternativ im Systemmodus entfernen). Native Implementierungen lesen dieselbe JSON-Quelle und reagieren auf Systemmodusänderungen. Keine hartcodierten UI-Farben in Komponenten; Fehler-/Warn-/Erfolgsrollen bleiben für alle Paletten identisch innerhalb eines Modus.

## Abnahme
- Alle sechs Kombinationen auf Android, iOS und Web testen; Systemmoduswechsel im laufenden Betrieb.
- Sofortige Änderung, Persistenz nach Neustart, Rücksetzung, Offline/Wiederverbindung, Kontowechsel, Gerätewechsel und Zugriffsschutz prüfen.
- Logos, Icons und Splashscreen bei jedem Wechsel unverändert bezüglich Markenpalette; Light/Dark-Varianten zulässig.
- Kontrastprüfung für reale Komponenten, Fokus, Auswahlzustände, Diagramme und Textskalierung. Auswahl nicht ausschließlich farblich darstellen.

Status: Spezifikation und Tokens erstellt; keine Änderungen an App, Repository oder Supabase durchgeführt. Konfliktregel und Cache-Verhalten sind technische Festlegungen für die spätere Integration.
