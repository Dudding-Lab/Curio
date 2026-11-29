# Konvuela – verschlüsselte Offline-Datenbank (Phase 14)

Datum: 29. November 2026  
Status: **Im Draft-PR #4 implementiert und mit synthetischen Flutter-Tests geprüft**, jedoch `KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED=false` im Standard-Build. Keine produktiven Supabase-Änderungen, kein Merge.

## Bisheriger Stand

Die bestehende Sembast-Datenbank `konvuela_<account UUID>_v1.db` (Android/iOS/IO) beziehungsweise `konvuela_<account UUID>_v1` (Web/IndexedDB) wird ohne Codec gespeichert. Sie enthält persönliche Objekt- und Sammlungsdaten, ungeprüfte Online-Abbilder, Offline-Synchronisierungsvorgänge, lokale Bearbeitungsentwürfe und Konfliktarchive. Das ist **kein ausreichender Schutz für die öffentliche Freigabe**.

## Neue Architektur (hinter Build-Schalter)

- `data/encrypted_sembast_codec.dart`: AES-256-GCM für jeden serialisierten Sembast-Eintrag; pro Eintrag neue, zufällige Nonce; Integritätsprüfung mittels GCM-MAC; zusätzlich Bindung an die Nutzerkonto-UUID mittels *associated authenticated data* (AAD). Der Sembast-Signaturtext `konvuela-aes256gcm-v2` ist öffentlich und enthält **keinen Schlüssel**.
- `data/encrypted_local_database.dart`: je Konto zufälliger 256-Bit-Datenbankschlüssel. Auf nativen Plattformen wird dieser getrennt von der Datenbank über `flutter_secure_storage` im plattformeigenen geschützten Speicher verwahrt. Der Schlüssel wird weder in Supabase noch in den Sembast-Inhalten, Logs oder Quelltext gespeichert. Bestehende verschlüsselte Datenbanken ohne Schlüssel können **nicht** durch automatische Schlüsselerzeugung ersetzt werden.
- `offline_factory_io.dart` und `offline_factory_web.dart`: neue verschlüsselte Zieldatenbank `v2` auf einem separaten Pfad, nur wenn ausdrücklich mit `--dart-define=KONVUELA_ENCRYPTED_LOCAL_DB_ENABLED=true` gebaut wird. Im normalen Build ist der Schalter `false`.
- Existiert `v2` bereits und der Schalter wird wieder deaktiviert, verweigert die App die Öffnung der veralteten `v1` anstatt stillschweigend neuere private Offline-Änderungen zu verstecken.

## Kopierende und prüfende Migration

1. Vorhandene `v1` wird geöffnet und vollständig **nur gelesen**; alle Stores werden exportiert, ohne eine konkrete Liste von Store-Namen zu verengen.
2. Eine neue, gesonderte `v2` wird mit aktiviertem AES-GCM-Codec importiert. Es wird niemals versucht, die alte `v1` im selben Pfad zu konvertieren.
3. Ein kompletter Re-Export der neuen verschlüsselten Kopie wird mit dem ursprünglichen Export verglichen. Bei Abweichungen scheitert die Migration und wird nicht als fertig markiert.
4. Erst nach erfolgreicher Prüfung wird ein persistenter `complete`-Marker mit Konto-ID und Format `aes256gcm_v2` geschrieben.
5. Nach App-Neustart werden Datenbankschlüssel und Abschlussmarker wieder geprüft. Ein zusätzlicher schlüsselgebundener HMAC-Prüfwert deckt auch einen versehentlich ersetzten Schlüssel bei gecachten Sembast-Inhalten auf. Fehlt der Marker, stimmt der Prüfwert nicht oder ist der geschützte Schlüssel verloren gegangen, erfolgt **kein** automatisches Zurücksetzen und kein Löschen.

Bei Verbindungsabbruch, ungültigem Schlüssel oder unvollständiger Kopie bleiben beide Datenbankpfade erhalten. Fehlersituationen benötigen eine explizite Diagnose/Recovery – eine nicht abgeschlossene `v2` wird nicht still überschrieben.

**Datenschutzgrenze:** Die alte `v1` bleibt bewusst unangetastet. Solange diese Klartextdatei auf dem Gerät existiert, ist **nicht der gesamte lokale Altbestand geschützt**. Vor einer breiten Aktivierung sind verschlüsselte Backups, Restore-Tests und ein separat bestätigter Bereinigungsplan erforderlich. Es ist keine automatische Löschung des Altbestands implementiert.

## Web-Plattform: Einschränkung

AES-GCM schützt die gespeicherten IndexedDB-Records vor einer rein passiven Betrachtung. Der Browser bietet jedoch kein gleichwertiges gerätegebundenes Keychain-/Keystore-Äquivalent. Die Web-Implementierung von `flutter_secure_storage` verwendet eine WebCrypto-/LocalStorage-basierte Schlüsselhülle; fremde Skripte im selben Origin (z. B. bei XSS) können dadurch weiterhin auf Daten und/oder Schlüssel zugreifen. **Nicht mit Hardware-geschützter Ende-zu-Ende-Verschlüsselung verwechseln.**

Die Web-Migration darf vor einem XSS-/Origin-/Schlüsselmanagement-Review nicht öffentlich freigeschaltet werden.

## Tests

`test/features/konvuela/encrypted_local_database_test.dart` prüft:
- denselben privaten Datensatz mit zwei unterschiedlichen verschlüsselten Nonces;
- GCM-Integritätsbruch bei Ciphertext-Manipulation und die AAD-Bindung an das jeweilige Nutzerkonto;
- Übernahme und Wiederöffnen von Offline-Objekten, privaten Cloud-Abbildern, allen Outbox-Aufträgen inkl. Attempts, Bearbeitungsentwürfen und Konfliktarchiv;
- Verlust oder falscher Austausch des geschützten Schlüssels mit fail-closed Verhalten statt Datenbankneuanlage und erneutes Öffnen mit dem wiederhergestellten korrekten Schlüssel;
- unvollständige Migration ohne Abschlussmarker, wobei die alte und neue Datenbank bestehen bleiben.

Die Tests laufen mit isolierten In-Memory-Sembast-Factories und einem simulierten Schlüsselspeicher. **Das beweist weder native Keychain-/Keystore-Einbindung noch die Persistenz von echtem IndexedDB nach Browser-/Geräteneustart.**

## Freigabeblockaden

- Echte Android-/iOS-Plattformverzeichnisse und Geräteprojekte müssen erst in das aktuelle Flutter-Repository integriert werden; die derzeitige Codebasis enthält diese nativ generierten Projektdateien nicht.
- Die Plattform-Plugin-Einrichtung für `flutter_secure_storage`, insbesondere Android-Backupausschluss und iOS-Keychain-Entitlements, muss auf Geräten getestet werden.
- Verlust und Wiederherstellung des Schlüssels müssen als Benutzerprozess geklärt sein, bevor die App ausschließlich offline vorhandene Objekte unersetzbar machen könnte.
- Tests mit realen, großen lokalen Datenbanken, App-Absturz während der Migration, mehrfach parallel geöffneten Tabs/Instanzen, Backup-/Restore, Web-Neustart und Plattformwechsel fehlen.
- Der Aufbewahrungs-/Löschplan für die alte unverschlüsselte `v1`, temporäre Sembast-Dateien und lokale Archive muss datenschutzgerecht und ohne Verlust ausstehender Vorgänge umgesetzt werden.
- Keine produktiven Sync-RPCs aktivieren, bevor Supabase-Staging, echte Auth-/RLS-Prüfungen und produktiver Restore-Nachweis vorliegen.

**Die Funktion bleibt standardmäßig ausgeschaltet. Keine Produktivaktivierung und keine Migration echter Nutzerdaten wurden in dieser Entwicklungsphase durchgeführt.**
