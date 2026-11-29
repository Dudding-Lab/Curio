# Konvuela – native Mehr-Isolate-Kontosperre mit dateideskriptorgebundenem flock (Phase 20)

**Datum:** 29. November 2026  
**Status:** Nur im GitHub-Draft-PR #4; nicht produktiv freigegeben; neue Android-/iOS-Geräteprüfungen fehlen.

## Vorherige Schwachstelle

Darts `RandomAccessFile.lock(FileLock.exclusive)` benutzt auf Linux/macOS traditionell POSIX-`fcntl`-Sperren, die **prozessweit** gelten. Eigenständige Dart-Isolates **im selben Prozess** können beide dieselbe exklusive Datei-Sperre erhalten. Zusätzlich kann das Schließen eines beliebigen weiteren offenen Handles auf dieselbe Datei die `fcntl`-Sperren des gesamten Prozesses freigeben. Ein statischer Dart-`Map`-Cache verhindert solche Zugriffe nur innerhalb **eines** Isolates.

Die OS-Sperre aus Phase 18 war deshalb kein ausreichender Nachweis für Hintergrund-Isolates. Ein separater per Konto exklusiv erstellter Marker ohne OS-Lock ist als Ersatz ebenfalls gefährlich: Nach einem Absturz bleibt ein Marker zurück und kann die Offline-Daten dauerhaft blockieren. Ihn automatisch zu löschen eröffnet Race Conditions bei noch laufenden Prozessen.

Referenzen:
- Dart SDK `RandomAccessFile.lock`: https://api.dart.dev/dart-io/RandomAccessFile/lock.html
- Dart SDK Problem #65009: https://github.com/dart-lang/sdk/issues/65009
- Linux `flock(2)`: https://manpages.ubuntu.com/manpages/jammy/man2/flock.2.html
- Apple `flock(2)`: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/flock.2.html

## Implementierung

`flutter_app/lib/features/konvuela/data/posix_flock_native.dart` führt `open(path,O_RDWR)`, `flock(fd,LOCK_EX|LOCK_NB)`, `flock(fd,LOCK_UN)` und `close(fd)` via `dart:ffi` aus.

- **Eigenes OS-Dateideskriptor:** Anders als Dart-`fcntl` ist BSD-`flock` auf Linux an die *offene Dateibeschreibung* gebunden. Ein anderes unabhängiges Handle, auch aus demselben Dart-Prozess, kann nicht dieselbe Datei mit `LOCK_EX|LOCK_NB` exklusiv belegen.
- **Nicht blockierend:** Wenn ein Konto bereits gesperrt ist, wird vor dem Öffnen privater Sembast-Dateien und vor der Abfrage des Keychain-/Keystore-Schlüssels abgebrochen.
- **Betriebssystemfreigabe bei Prozessende:** Die Sperre wird mit dem Dateideskriptor geschlossen. Ein Prozessabsturz lässt die unverändert vorhandene Lock-Datei auf dem Datenträger zurück, aber die OS-Sperre wird freigegeben. Kein persistenter Lock-Marker mit TTL und kein automatisches Entfernen der Lock-Datei.
- **Bestehender Prozessschutz zusätzlich:** `native_private_database_gate_io.dart` hält auf POSIX zusätzlich die bisherige `FileLock.exclusive`-Sperre, um innerhalb der bekannten Kompatibilitätsgrenzen mit älteren, kooperierenden Prozessen zusammenzuspielen. Dies garantiert **keine** Koexistenz mit App-Binaries, die diese Sperre umgehen.
- **Sperre bleibt durchgehend:** Die neue `flock`-Lease wird für die komplette Lebensdauer einer aktiven persönlichen Datenbank gehalten, auch bei normalen Offline-Schreibvorgängen, Export und Migration. Für Restore muss dieselbe Kontosperre exklusiv erworben werden. Bei Abmeldung wird zuerst die Datenbank geschlossen und danach in `release()` das alte `fcntl`-Handle und schließlich der neue `flock`-Deskriptor freigegeben.
- **Plattformen:** Linux, Android, macOS und iOS benutzen die POSIX-FFI-Schicht. Windows verwendet weiterhin Darts dort **handlegebundene** native Sperre. `ffi: ^2.1.4` ist als direkte Abhängigkeit eingetragen. Verschlüsselte Web-`v2` bleibt ohne geprüfte Browser-Mehr-Tab-Sperre blockiert.

Weder private Daten noch der Kontoschlüssel stehen in der Lock-Datei. Ihr Name basiert ausschließlich auf der validierten Konto-UUID.

## Regressionstests

`flutter_app/test/features/konvuela/native_private_database_gate_test.dart` erweitert die bisherigen Tests:

1. Eine zusätzliche **Dart-Isolate im selben OS-Prozess** versucht während einer aktiven Lease die identische Kontodatei zu sperren und wird abgewiesen.
2. Ein parallel laufender Isolate darf weiterhin die Lock-Datei **eines anderen** Kontos halten.
3. Ein zweiter Isolate öffnet das ursprüngliche Lock-Dateihandle und schließt es ohne Lock. Das kann POSIX-`fcntl`-Locks löschen, aber die neue `flock`-Sperre muss **trotzdem** für andere Isolates bestehen bleiben.
4. Nach `release()` kann ein anderer Isolate die Sperre erneut erwerben. Die Lock-Datei wird nicht gelöscht.
5. Unter Linux beendet ein mit `flock` gesperrter externer Prozess sich mit SIGKILL; danach kann der Hauptprozess den OS-Lock sofort wieder übernehmen, ohne stale-Dateien zu bereinigen.
6. Weiter bestehende Tests prüfen zwei getrennte Prozesse, wiederholte lokale DB-Öffnungen, Logout-Schließung, Restore-Exklusivität, gespeicherte Outbox und Wiedereintritt nach Fehlern.

**CI-Linux ist kein Ersatz** für Android/iOS, macOS, Windows oder tatsächliche parallele Hintergrundisolates in der installierten App.

## Nicht gelöste Risiken / Release-Gates

1. **Advisory only:** Code, der unter Umgehung des `NativePrivateDatabaseGate` unmittelbar die Sembast-Datei öffnet, kann die Sperre ignorieren. Alte App-Versionen müssen beim Release kontrolliert abgelöst werden.
2. **Abrupter Isolate-Abbruch:** Ein über FFI erstellter nativer Dateideskriptor wird beim Kill eines einzelnen Isolates innerhalb eines weiter laufenden Prozesses nicht garantiert freigegeben, selbst wenn der Dart-Handle nicht mehr erreichbar ist. Die aktuelle Implementierung akzeptiert dann bewusst einen **Fail-Closed-Lock bis zum Neustart des App-Prozesses**; keine riskanten automatischen Unlocks. Für reife Hintergrundisolates ist ein kontrollierter Lock-Owner oder nativer Finalizer notwendig.
3. **Schreiboperationen drainen:** Schon laufende normale Flutter-Speicher-/Sync-Aufgaben müssen vor `closeAccount()` entweder beendet oder explizit abgebrochen werden. Die native OS-Sperre allein wartet nicht automatisch auf alle logischen DB-Transaktionen in Riverpod-/Feature-Services.
4. **OS-/Dateisystem-Prüfung:** flock ist nicht auf allen Netz-Dateisystemen verfügbar oder könnte anders implementiert sein. Konvuela verwendet private lokale App-Support-Pfade; dennoch braucht es echte Tests unter Android/iOS und weiteren Zielsystemen.
5. **Web:** Origin-übergreifende bzw. Multi-Tab-Sperren fehlen; die Web-v2-Verschlüsselung bleibt weiterhin deaktiviert.
6. **Releasevoraussetzungen:** Sicherer Native-Dokumenten-Picker, OS-Keychain/Keystore, externes Recovery-Archiv mit unabhängigem Zweitgerät-Restore, Datenmigration/RLS-Staging, Backup-/Restore-Nachweis. Niemals automatisch `v1` löschen.

**Keine Änderungen an produktiver Supabase-Datenbank oder `main`; Pull Request #4 bleibt ein Entwurf, alle Release-Feature-Flags bleiben standardmäßig aus.**
