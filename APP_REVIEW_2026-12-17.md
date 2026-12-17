# Campertronic App · Review vom 17.12.2026

## Umsetzung vom 17.12.2026 · Build 42 und LevelSense RC3

Die folgenden Reviewbefunde beschreiben den Ausgangsstand. Die Änderungen liegen lokal vor. Weder Feldgerät noch veröffentlichtes Release wurden geändert.

| Bereich | Umgesetzt | Ausstehend |
|---|---|---|
| PIN und Reset | Der Dimmer protokolliert den PIN-Befehl und die Antwort nicht mehr. LevelSense trennt frühe Verbindungen bei offener Provisionierung und prüft nach dem Neustart die tatsächliche Modul-PIN. CAN-Diagnosebytes 13 bis 18 bleiben null. | Den ersten Reset mit persönlicher PIN am Laborgerät testen. |
| Sicherung | Gerätekennung im Backup, Kalibrierung nur auf demselben Gerät mit passender HWV und aktiver Zustimmung. Fremde und alte Sicherungen übernehmen nur Tankdaten. Bestätigung und Rücklesen pro Schritt. Name zuletzt mit Bestätigung vor Neustart. Die Firmware meldet fehlgeschlagene Flash-Schreibvorgänge. | Wiederherstellung am Prüfling und Rücklesen nach Powercycle. Die Gerätekennung ist die lokale BLE-ID. Bei Telefon- oder Plattformwechsel kann der Identitätsvergleich fehlschlagen. |
| Update | Getrennte Prüfung für Herstellerpaket und Bootloader. Lokale BINs sind in diesem Build an die drei Hashwerte des RC3-Pakets gebunden. GitHub-Downloads werden anhand der API-Größe und des SHA-256-Digests geprüft. Fehlende Digests sperren auch ältere Downloads. Eine separate Herstellersignatur ist damit nicht umgesetzt. Nach DFUE wird die neue Anwendung abgefragt. | Abbruch und Wiederanlauf am Laborgerät, ältere Bootloader ohne HWV benötigen Serviceprüfung. |
| BLE und Plattformen | Sitzungsgrenzen und Opcode-Prüfung beim Dimmer, Protokollprüfung vor dem Speichern neuer BLE-Geräte, differenzierte Android-Rechte, iOS-Nutzungstext. Neue Relaiskarte 2002 im CAN-Katalog ohne BLE. | Android-Pairing auf mehreren Versionen, iPhone, parallele Geräte und beide Dimmerrevisionen. Für die Relaiskarte fehlen CAN-Gateway und App-Protokoll. |
| Pflege | Restore, Geräteprüfung und Update-Regeln ausgelagert. GitHub-Anfragen je Repository zusammengelegt, 15 Minuten Cache, ETag und manuelle Aktualisierung. Material-Importe migriert. SDK-Untergrenzen auf Dart 3.13 und Flutter 3.47 angehoben. crypto, http, path_provider und shared_preferences innerhalb der Versionsgrenzen aktualisiert. | Große Pluginwechsel mit eigenen Regressionstests planen. Insbesondere package_info_plus löst noch eine Kotlin-Gradle-Migrationswarnung aus. Akkumessungen stehen aus. |
| Release | Manuelle Läufe erzeugen interne Debug-Artefakte. Nur ein geschützter, versionsgleicher Release-Tag darf nach Tests und erfolgreicher Zertifikatsprüfung veröffentlichen. | Vor Freigabe Tag-Regel und Repositoryvariable UPLOAD_CERT_SHA256 mit dem erwarteten Upload-Zertifikat sowie die Signatur-Secrets prüfen. Version ohne RC-Zusatz und freien Store-Buildcode wählen. Veröffentlichung wurde nicht ausgelöst. |

**Prüfergebnis** — 131 App-Tests, vier lokale Prüfungen für drei reale Firmwaredateien und den Workflow sowie statische Analyse bestanden. GitHub-Debug-APK mit Buildcode 42 und enthaltenen SHA-256-Werten geprüft. Das Play-Debug-Manifest enthält kein Installationsrecht. Die Simulation der PIN-Übernahme deckt eine veraltete erste Rückmeldung, eine dauerhafte Abweichung, fehlende Antworten, einen fehlgeschlagenen Flash-Commit und den folgenden Kaltstart ab. Der STM32-Linker meldet weiterhin ein RWX-Ladesegment. Eine Hardwarefreigabe bleibt offen.

## Ursprüngliche Bewertung von Build 41

**Empfehlung für 2.3.1** — Den internen Test mit bekannten Geräten fortsetzen. Die stabile App-Freigabe zurückstellen. Drei Fehler im Gerätebetrieb und eine Lücke im Veröffentlichungsprozess sind vorab zu beheben oder die betroffenen Funktionen für den Release zu sperren. Der Befund betrifft die App. Er belegt keinen Fehler im bereits getesteten RC2-Image.

## Prüfstand und Aussagekraft

Geprüft wurden der Flutter-Code für LevelSense und LED-Dimmer, die gemeinsamen BLE- und Updatepfade, die Android- und iOS-Konfiguration, Abhängigkeiten, Tests und der Release-Workflow. Schwerpunkt waren Abläufe, bei denen Daten verloren gehen oder Nutzer einen falschen Erfolg sehen könnten.

| Stand | Automatische Tests | Statische Analyse |
|---|---:|---|
| Commit `2307953`, BLE-Neustart mit fünf Sekunden Wartezeit, Referenz für Build 41 | 116 von 116 bestanden | 17 Hinweise |
| Zusätzlich die fünf lokalen Änderungen für die Dimmer-Messkurve | 122 von 122 bestanden | 19 Hinweise |

Beide Läufe erfolgten in getrennten temporären Kopien mit `flutter pub get --offline`, `dart analyze lib test` und `flutter test --no-pub -r expanded`. Keine Analysefehler oder Warnungen. Die zusätzlichen sechs Tests gehören zur Messkurve. Die APK wurde dabei nicht neu gebaut oder binär mit dem Quellstand verglichen.

Die bisherigen Rückmeldungen vom Prüfling bestätigen BLE-Update, Kopplung, Kalibrierung und Reset im getesteten Ablauf. Nach dem vollständigen Reset funktionierte 123123 erst nach einem Neustart. Ob fünf Sekunden bei verschiedenen Telefonen ausreichen, bleibt offen. In diesem Review gab es keine neuen Hardwareversuche, Laufzeitmessungen, Store-Uploads oder produktiven Workflow-Läufe. Der Bericht trennt Codebefunde von noch zu prüfenden Risiken.

## 🔴 Vor der stabilen Freigabe

### 1 · Dimmer-PIN erscheint im Diagnoseprotokoll

`dimmer_connection.dart:33,409–410` verbindet den Trace mit `addLog`. `dimmer_protocol.dart:489` kodiert die PIN als ASCII. [dimmer_ble.dart](lib/devices/led_dimmer/dimmer_ble.dart#L97) protokolliert das gesamte ausgehende Paket in Hex. Daraus lassen sich alle sechs Ziffern ablesen. [DeviceConnection](lib/core/device_connection.dart#L200) hält bis zu 300 Einträge im Speicher und schreibt sie im Debugbetrieb zusätzlich ins Terminal. Die Dimmer-Seite zeigt bis zu 100 Einträge. Eine dauerhafte Speicherung der PIN in einer Logdatei ist dadurch nicht belegt.

**Änderung** — Beim PIN-Befehl ausschließlich Befehlsname, Sequenz und Ergebnis protokollieren. Die Filterung muss vor der Hexformatierung greifen, auch bei Wiederholungen und Fehlern. Als Vorlage dient `sensorCommandLog` im LevelSense-Protokoll. Die Dimmer-Texte in [dimmer_settings_page.dart](lib/devices/led_dimmer/dimmer_settings_page.dart#L879) nennen pauschal 123456. Bei individualisierten Geräten auf die Werks-PIN vom Etikett verweisen. 123456 gilt nur als Rückfallwert ohne individuelle Belegung.

**Abnahme** — Test-PIN setzen, BUSY und Timeout simulieren. Weder Ziffern noch deren Hexdarstellung dürfen in Trace, Bildschirmprotokoll oder Debugausgabe vorkommen. Bis dahin nach PIN-Wechseln keine ungefilterten BLE-Logs weitergeben.

### 2 · LevelSense meldet eine Wiederherstellung zu früh als erfolgreich

[Die Vorschau](lib/devices/level_sensor/sensor_page.dart#L515) warnt bei abweichender Variante, erlaubt aber das Einspielen einschließlich Kalibrierung. Bei fehlender Kennung entfällt der Vergleich. Ein Beispiel sind 1001A und 1003A mit unterschiedlichen Druckbereichen. Auch zwei Sensoren desselben Typs können unterschiedliche Nullpunkte haben.

[Die Wiederherstellung](lib/devices/level_sensor/sensor_page.dart#L601) zählt nach `await c.send(...)` hoch und wartet 350 ms. Ein erfolgreicher BLE-Schreibvorgang bestätigt lediglich die Übertragung. Der Zähler wartet weder auf das passende Geräte-OK noch auf einen Rücklesevergleich. Ein zurückgewiesener Wert kann in der Erfolgsmeldung auftauchen.

**Änderung** — Tankkonfiguration und individuelle Kalibrierung getrennt anbieten. Bei unbekannter oder abweichender Variante Kalibrierung sperren. Bei anderer Geräteidentität standardmäßig nur Tankdaten übernehmen. Jeden Schritt bestätigen lassen, beim ersten Fehler anhalten, übernommene und offene Werte einzeln anzeigen. Namenswechsel mit Neustart zuletzt durchführen. PIN und DAC-Werkskalibrierung sind nicht Bestandteil dieser Sicherung.

**Abnahme** — In einer Simulation den dritten Befehl ablehnen, die Verbindung trennen und ein verspätetes OK liefern. Nur bestätigte Werte zählen. Eine 1001A-Sicherung auf 1003A darf keinen CAL-Befehl auslösen. Keine destruktiven Tests an den beiden Feldgeräten.

### 3 · LevelSense-Update kann ohne gesicherte Zuordnung starten

[Dateiauswahl](lib/devices/level_sensor/sensor_page.dart#L1922) und [DFU](lib/devices/level_sensor/dfu.dart#L121) vergleichen Varianten, wenn beide Kennungen vorliegen. Eine umbenannte lokale BIN ohne Kennung oder eine ausbleibende Versionsantwort kann die Prüfung auslassen. Nach einem Timeout kann der Ablauf bis `DFUS` gelangen. Hier kann das Löschen beginnen. Ob der jeweilige Bootloader ein falsches Image zusätzlich abweist, wurde nicht am Gerät getestet.

[Die Prüfung des PIN-Formats](lib/devices/level_sensor/protocol.dart#L456) sucht nach Textmarkern im Image und greift bei unbekanntem Ausgangsstand nicht zuverlässig. Die Transfer-CRC prüft die übertragenen Bytes. Die App hat damit keinen belastbaren Nachweis für Produkt, Speicherformat und Version. Nach `DFUE` meldet sie Erfolg, bevor die neu gestartete Anwendung ihre Version bestätigt hat.

**Änderung** — Vor `DFUS` Produkt, Variante, Speicherformat und Mindest-Bootloader anhand vertrauenswürdiger Metadaten prüfen. Release-Dateien an Länge und SHA-256 binden. Bei fehlenden Angaben im normalen Update stoppen. Für Altgeräte einen gesonderten Wiederherstellungsweg mit nachweislich passendem Paket erhalten. Nach dem Neustart dieselbe Geräteidentität und Zielversion erneut lesen. Bis dahin „Übertragen · Start ausstehend“ anzeigen. Als Vorlage dient [das Dimmer-Update](lib/devices/led_dimmer/dimmer_update.dart#L258).

**Abnahme** — Falsche Variante, fehlende Kennung, Timeout und geänderte Datei müssen vor dem ersten Löschbefehl stoppen. Bei ausbleibendem Neustart darf kein grüner Abschluss erscheinen. Wiederherstellung mit einem Testgerät separat nachweisen.

### 4 · Manueller GitHub-Lauf kann veröffentlichen und die Signatur ist optional

[release.yml](.github/workflows/release.yml) prüft den Versionsabgleich nur bei Tags. Der Veröffentlichungsschritt läuft auch bei manuellem Start und verwendet die Version aus `pubspec.yaml`. Damit kann ein Testlauf ein bestehendes Release adressieren. Eine tatsächliche Überschreibung wurde nicht beobachtet. Bei fehlender Keystore-Konfiguration verwendet [Gradle](android/app/build.gradle.kts#L95) den Debug-Schlüssel. Tests und statische Analyse fehlen als Voraussetzung für die Veröffentlichung.

**Änderung** — Manuelle Builds ausschließlich als interne Artefakte ablegen. Veröffentlichung nur für passende geschützte Tags mit geprüftem Schlüssel und erwarteter Zertifikatskennung zulassen. Fehlende Signatur muss den Release-Build stoppen. Tests voranstellen, Schreibrechte und Secrets auf den erforderlichen Job begrenzen und externe Actions auf Commit-IDs fixieren. Siehe [Android App Signing](https://developer.android.com/studio/publish/app-signing) und [GitHub Actions absichern](https://docs.github.com/en/actions/reference/security/secure-use).

**Abnahme** — In einem isolierten Test ohne Veröffentlichung müssen manueller Start, falscher Tag und fehlender Schlüssel jeweils ohne Release enden. Vor Verteilung Installation über die bisherige signierte App mit erhaltenen Einstellungen prüfen.

## 🟠 Kurzfristig

| Bereich | Befund und nächster Prüfschritt |
|---|---|
| BLE-Neustart und Kopplung | [sensor_connection.dart](lib/devices/level_sensor/sensor_connection.dart#L42) startet den Fünf-Sekunden-Timer vor Abschluss der Trennung. Das Entfernen der Kopplung hat eine eigene Sperre. Den Wartekreis bis zur Freigabe beider Bedingungen zeigen. Im Test die Zeit von der Reset-Antwort bis zur ersten erfolgreichen Kopplung erfassen. Bei Fehlschlag eine gezielte Wiederholung anbieten. |
| Dimmer und Verbindungsabbruch | [dimmer_ble.dart](lib/devices/led_dimmer/dimmer_ble.dart#L56) ordnet Antworten über die Sequenz zu. Beim Reset werden ausstehende Antworten beendet. Bereits eingereihte Befehle und verzögerte BUSY-Wiederholungen haben dort keine eigene Sitzungsprüfung. Mittels simuliertem Reconnect während BUSY nachweisen, dass kein alter Schaltbefehl nach Wiederverbindung ausgeführt wird. Sequenz und erwartete Antwort zusammen prüfen. Das ist ein offenes Risiko, kein beobachteter Schaltvorgang. |
| Geräteerkennung | [Dashboard](lib/ui/dashboard_page.dart#L382) zeigt benannte BLE-Geräte. [Registry](lib/core/device_registry.dart#L89) behandelt nicht erkannte Typen standardmäßig als LevelSense. Für neue Geräte „Unbekannt“ anzeigen und erst nach eindeutiger Protokollantwort speichern. Bestehende Einträge ohne Typ getrennt migrieren. |
| Tankdaten und Reset | `CALRESET` und `CAL0RESET` sind in [sensor_page.dart](lib/devices/level_sensor/sensor_page.dart#L1267) direkt auslösbar. Betroffenen Wert, Auswirkung und Sicherungsoption vor dem Löschen zeigen. Beim Entwicklerreset 100-%-Wert und Nullpunkt prüfen. DAC-Werkskalibrierung, OTP und Werks-PIN müssen erhalten bleiben. Der Entwicklermodus ist eine Bedienhilfe und keine Geräteautorisierung. |
| Android | [Berechtigungsabfrage](lib/ui/dashboard_page.dart#L245) fordert Scan, Verbindung und Standort zusammen an und wertet die Einzelergebnisse dort nicht aus. Nach Android-Version differenzieren. Ablehnung, dauerhafte Ablehnung und ausgeschaltetes Bluetooth mit verständlicher Abhilfe testen. Im fertigen Play-Manifest die Abwesenheit des APK-Installationsrechts prüfen. |
| iOS | In [Info.plist](ios/Runner/Info.plist) fehlt die Bluetooth-Nutzungsbeschreibung. Vor einer iOS-Freigabe `NSBluetoothAlwaysUsageDescription` ergänzen und den gebauten App-Bundle prüfen. Siehe [Apple-Dokumentation](https://developer.apple.com/documentation/bundleresources/information-property-list/nsbluetoothalwaysusagedescription). Auf einem iPhone Erstfreigabe, PIN-Wechsel, erneute Kopplung und DFU testen. Das ist ein eigener iOS-Freigabepunkt. |
| Mehrgerätebetrieb | Zwei Sensoren und einen Dimmer parallel verbinden. Während eines Updates das andere Gerät außer Reichweite bringen, App wechseln und zurückkehren. Genau eine aktive DFU, korrekte Zuordnung der Messwerte und keine parallelen Wiederverbindungsversuche für dasselbe Gerät erwarten. |

## 🟡 Mittelfristig und Aufräumen

- **Architektur** — [sensor_page.dart](lib/devices/level_sensor/sensor_page.dart) bündelt Bedienung, Sicherung, Wiederherstellung und Updates auf über 2.100 Zeilen. Zuerst Restore und Update als getrennte, ohne Widget testbare Abläufe herauslösen. Gemeinsame Zustände für Übertragung, Gerätebestätigung und Neustart einführen. Unterschiedliche Geräteprotokolle beibehalten.
- **Akku und Datenverkehr** — Sensor und Dimmer fragen bei Verbindungsaufbau jeweils GitHub ab. Zeitgleiche Anfragen je Repository zusammenfassen und mit Ablaufzeit und ETag zwischenspeichern. Manuelle Aktualisierung erhalten. Für Einzelgerät, drei Geräte und schwaches Signal über je 30 Minuten Scanzeit, RSSI-Abfragen, Netzwerkzugriffe und Bildaufbau messen. Die 3D-Ansicht separat vergleichen. Ein erhöhter Verbrauch ist bisher nicht gemessen.
- **Abhängigkeiten** — Im Lockfile stehen `flutter_blue_plus 1.36.8`, `permission_handler 11.4.0` und `model_viewer_plus 1.10.0`. Das sind Bestandswerte. Aktualität und veröffentlichte Schwachstellen wurden nicht vollständig geprüft. Vor Upgrades `flutter pub outdated` mit dem CI-SDK ausführen, Pakete einzeln aktualisieren und die zugehörigen Plattformtests wiederholen. Die Analysehinweise betreffen veraltete APIs und fehlende Blockklammern. Getrennt von BLE-Fixes bereinigen.
- **Messkurve** — Die fünf lokalen Dateien für den Dimmer zusammen in einem eigenen Commit halten. Vor Aufnahme in 2.3.1 Abbruch während der Messung, Seitenwechsel, ältere Firmware ohne Messfunktion und Wiederverbindung testen. Keine offenen Dateien verwerfen.
- **Relaiskarte 2002** — [device_types.dart](lib/devices/device_types.dart) kennt bisher LevelSense und LED-Dimmer. Eigenen Gerätetyp mit Erkennung, Fähigkeiten, Firmwarezuordnung und Testantworten ergänzen. Gemeinsamen Verbindungsaufbau wiederverwenden. Vor echten Schaltversuchen sicherstellen, dass ein Reconnect keine alten Ausgabebefehle wiederholt.

## 🟢 Beibehalten

- [ProteusLink](lib/core/proteus_link.dart) trennt Verbindungsversuche und wartet auf die Einrichtung der Benachrichtigungen. Die Registry koordiniert Hintergrundpause und laufende Updates.
- Beim LevelSense werden PIN-Kommandos vor dem Protokollieren gefiltert. Die Trennung von Kommunikationsreset und Entwicklerreset schützt den normalen Bedienablauf.
- Der Dimmer prüft Hardwaremerkmale und Mindest-Bootloader vor dem Löschen sowie die App-Version nach dem Neustart.
- Die Android-Varianten trennen die GitHub-Installation vom Play-Kanal. Die 3D-Ansicht bündelt schnelle Änderungen. Diese Trennung und die vorhandenen Protokolltests sind eine gute Basis für weitere Geräte.

## Release-Stand und Arbeitsfolge

Der lokale Branch `release/2.3.0` lag bei der Prüfung acht Commits vor dem lokalen Vergleichsstand `origin/release/2.3.0`. Die [pubspec.yaml](pubspec.yaml) enthält noch `2.3.0+36`. Die Debug-APK `Campertronic-2.3.1-41-BLE-debug.apk` trägt abweichende Buildparameter. Eine Versionsangabe auf der Test-APK allein legt die Version für GitHub nicht fest. Die Belegung von Versionscodes in der Play Console wurde nicht geprüft.

1. **Tag 1 · App und Build** — PIN-Log schließen, Werks-PIN-Hinweise berichtigen, manuelle Veröffentlichung ausschließen und Signatur erzwingen. Negativtests ergänzen. Messkurve getrennt halten.
2. **Tag 2 · LevelSense** — Wiederherstellung und Update absichern. Erst simulierte Fehlerfälle, anschließend am Laborgerät mit gesicherten Ausgangswerten RC2 prüfen. Normales Update muss Tankwerte und Kalibrierung erhalten. Kommunikationsreset und vollständigen Entwicklerreset getrennt testen. Nach jeder Variante ohne manuelles Aus- und Einschalten erneut koppeln.
3. **Tag 3 · Dimmer und Plattformen** — Rev. 0.5 ohne Last für PIN, Schaltprotokoll, Update und Wiederverbindung testen. Rev. 0.6.1 benötigt trotz gemeinsamem Mechanismus eine eigene Prüfung von Imagezuordnung, Start und Ausgängen. Ohne Muster diesen Test ausdrücklich offenlassen. Android bis einschließlich 11 und ab 12 berücksichtigen.
4. **Freigabe** — Fehlerfälle und Gerätetests am endgültigen Commit wiederholen. Freien Buildcode und Zielversion eintragen, signierte APK und AAB prüfen, Update über die vorige Version testen und erst danach den passenden Tag freigeben. Firmware-RC, App-Version und Hardwarefreigaben getrennt dokumentieren.
