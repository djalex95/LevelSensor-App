# LevelSense · BLE-Update am Altgerät

**Prüfling** ____________________  **Datum** __________  **Telefon / Android** ____________________

**Ziel** — Am separaten alten Sensor den Wechsel von seiner bisherigen Firmware auf 2.3.1-rc.3 über GitHub prüfen. Erst Daten und Kopplung nachweisen, anschließend die PIN-Funktion testen. Beide Feldgeräte bleiben unangetastet.

## 1 · Vorbereiten

- [ ] Nur den alten Prüfling versorgen. Keine zweite App und kein anderes Telefon mit diesem Sensor verbinden. Eine stabile Versorgung und eine möglichst gleichbleibende Messsituation herstellen. Die Messung pausiert beim Update.
- [ ] Campertronic 2.3.1-rc.3 Build 43 auf dem Testtelefon installieren. Bei Signaturkonflikt stoppen und die bestehende Installation samt Einstellungen erhalten.
- [ ] Bluetooth aktivieren, Internetverbindung prüfen. In der App den Sensor öffnen oder über **Gerät hinzufügen** auswählen. Bei einer PIN-Abfrage die bisherige PIN verwenden. Bei einem unveränderten Altgerät ohne individuelle Werks-PIN gilt **123123**.
- [ ] Aktuelle Messwerte abwarten. **Zahnrad → Firmware-Update** öffnen. Firmware-Version und HW-Variante unten eintragen. 1000 ist V1, 1001 ist der ±10-kPa-Sensor, 1003 der ±1-kPa-Sensor.
- [ ] **Stopp bei fehlender, unklarer oder falscher HW-Variante.** Wenn der Sensor bereits RC3 oder eine neuere Firmware hat, eignet er sich nicht für diesen Migrationstest. Kein Downgrade durchführen.
- [ ] Vor dem Update keinen Reset auslösen. Bei Firmware bis einschließlich 2.2.1 kann der Werksreset die Kalibrierung löschen.

## 2 · Ausgangsdaten sichern

- [ ] Über Zurück zur **Sensor-Hauptseite** wechseln. **Sicherung → Sichern** wählen. Die JSON-Datei als **Vorher** ablegen. Speicherort und erfolgreiche Speicherung kontrollieren.
- [ ] Datei öffnen und die Werte unter `quelle` und `konfig` unten eintragen. Die Kennlinie enthält elf Punkte. Bei einer alten Firmware ohne Filter- oder Nullpunktmeldung fehlende Werte ausdrücklich markieren. Wenn keine brauchbare Sicherung möglich ist, hier stoppen.
- [ ] Füllstand bei unveränderter Messsituation dokumentieren. Falls ein DAC-Messplatz vorhanden ist, Ausgangswert unter denselben Bedingungen festhalten. Die App sichert weder DAC-Werkskalibrierung noch PIN. Bei unersetzlicher Kalibrierung vor dem Update zusätzlich die beiden Konfigurationsseiten fachgerecht schreibgeschützt sichern lassen.
- [ ] Bei bisherigen Standardwerten und leerer Kalibrierung den Testumfang als eingeschränkt markieren. Keine Kalibrierung verändern, um den Test zu erzwingen.

| Merkmal | Vorher | Nach Update | Nach Kaltstart |
|---|---|---|---|
| Gerätekennung und HW-Variante | | | |
| Firmware | | 2.3.1-rc.3 | 2.3.1-rc.3 |
| Kalibriert und 100-%-Rohwert | | | |
| Nullpunkt | | | |
| Glättung / Filter | | | |
| Fluidtyp und Kapazität | | | |
| Instanz und gespeicherter Name | | | |
| Kennlinie, alle elf Punkte | | | |
| Füllstand bei gleicher Messsituation | | | |
| DAC-Ausgang, falls messbar | | | |
| Kopplung mit bisheriger PIN erfolgreich | | | |

## 3 · Über GitHub aktualisieren

- [ ] **Zahnrad → Firmware-Update → Update-Einstellungen** öffnen. **Testversionen anzeigen** einschalten. **Stabile Releases anzeigen** darf eingeschaltet bleiben.
- [ ] Bei **Aus GitHub-Releases** auf **↻** tippen. Unter **Version wählen** ausdrücklich **Testversion 2.3.1-rc.3** wählen. Die App filtert nach HW-Variante. Bei fehlendem RC3 stoppen. Keine fremde Datei auswählen oder umbenennen.
- [ ] **Gewählte Version aktualisieren → Testversion laden**. Im letzten Dialog kontrollieren, dass der Dateiname zur Hardware passt, z. B. `Fuellstandsensor_v2.3.1-rc.3_hwv1001.lsrc` für 1001.
- [ ] Erst jetzt **Update starten**. App im Vordergrund lassen, Telefon in Reichweite halten und Spannungsversorgung aufrechterhalten. Der Sensor wechselt in den Bootloader. Eine vorübergehende Trennung ist normal.
- [ ] Build 43 benötigt einen unterstützten 1.x-Bootloader ab 1.1.2 mit passender OTP-Kennung. Die HW-Anzeige aus Schritt 1 allein belegt das nicht. Die App hat keinen separaten Vorabtest für diese Bootloader-Antwort.
- [ ] Ergebnis und gegebenenfalls angezeigte Bootloader-Version dokumentieren. Bei **Start geprüft** weiter mit Schritt 4.

### Wenn das Update stoppt

| Anzeige oder Verhalten | Vorgehen |
|---|---|
| Keine Versionsantwort, Bootloader zu alt, HWV fehlt oder passt nicht, ausdrücklich kein Löschbefehl gesendet | Meldung fotografieren. Die App sperrt den Start vor dem Löschen. Bei Bootloader 1.1.2/1.1.3 mit gültiger alter Anwendung bis zu zwei Minuten auf die automatische Rückkehr warten. Alte Version kontrollieren. Keine Sperre umgehen. |
| Übertragen · Start ausstehend | Wiederverbindung abwarten, danach Version und Messwert prüfen. Keine zweite Übertragung starten, solange der Zustand unklar ist. |
| Übertragung hat begonnen und bricht ab | Versorgung beibehalten, Fehlermeldung sichern. Bei bestätigtem Bootloader-Modus über **Zum Firmware-Update** nur dasselbe passende Paket erneut verwenden. Bei fehlender eindeutiger Zuordnung stoppen. Nach dem Löschen ist eine automatische Rückkehr zur alten Anwendung nicht garantiert. |
| PIN abgelehnt | Den angezeigten Zustand und die Resetart festhalten. Keine weiteren Resets. Erst nach beendetem Update und vollständigem BLE-Neustart die gespeicherte Android-Kopplung entfernen und mit der für diesen Schritt erwarteten PIN erneut koppeln. |

## 4 · Migration prüfen, bevor etwas geändert wird

- [ ] Version **2.3.1-rc.3** und richtige HW-Variante prüfen. Eine zweite Sicherung als **Nach Update** speichern und vergleichen. Dateinamen enthalten die Zeit nur minutengenau. Vorherige Datei nicht überschreiben.
- [ ] Erst nach abgeschlossenem Update die Versorgung abschalten, vollständiges Erlöschen abwarten und wieder einschalten. Verbindung, Version und Messwerte erneut prüfen. Dritte Sicherung als **Nach Kaltstart** speichern.
- [ ] Die Konfigurationswerte müssen übereinstimmen. Zeitstempel und Firmwareversion dürfen abweichen. Live-Messwerte unter gleichen Bedingungen mit der üblichen Messschwankung vergleichen. **Keine Sicherung einspielen**, bevor der Vergleich abgeschlossen ist.
- [ ] Für eine echte PIN-Prüfung die alte Kopplung des Prüflings in Android entfernen und erneut koppeln. Die bisherige PIN muss weiterhin funktionieren. Eine automatische Verbindung mit vorhandenem Bond belegt das nicht.
- [ ] **Bei Abweichung stoppen** und die drei Dateien getrennt behalten. Keine PIN ändern und keinen Reset auslösen. PINs und Sicherungsdateien vertraulich behandeln.

## 5 · PIN-Fehler gezielt nachstellen, nur am Laborgerät

- [ ] **Zahnrad → Sicherheit (Kopplungs-PIN) → Neue PIN (6 Ziffern)**. Eigene Test-PIN mit führender Null wählen. **Ändern → PIN ändern**. Den Wartekreis und den erneuten Status abwarten. Mit der neuen PIN koppeln.
- [ ] Nach Kaltstart die Kopplung mit der neuen PIN erneut prüfen. Optional den Vorgang mit einer zweiten eigenen PIN wiederholen. Keine PIN in den Prüfbericht schreiben.
- [ ] **Zahnrad → Zurücksetzen → Kommunikation zurücksetzen** genau einmal bestätigen. Dieser Schritt setzt Name, NMEA-Adresse, Instanz und persönliche PIN zurück. Kalibrierung und Tankdaten müssen erhalten bleiben.
- [ ] Nach dem BLE-Neustart mit der Werks-PIN vom Etikett oder bei Altgeräten ohne individuelle Werks-PIN mit **123123** koppeln. Die erste frische Kopplung muss funktionieren. Bei Ablehnung keinen zweiten Reset auslösen. Meldung und Zeitpunkt dokumentieren.
- [ ] Kaltstart und erneute Kopplung prüfen. 100-%-Wert, Nullpunkt, Kennlinie, Filter, Fluidtyp und Kapazität vergleichen.
- [ ] Optional nur bei bewusst verzichtbaren Tankdaten den ursprünglichen Ablauf mit einer erneut gesetzten persönlichen PIN und einmal **Werkseinstellungen** wiederholen. Die Tankwerte gehen auf Standard, Nullpunkt und 100-%-Wert bleiben erhalten. **Keinen vollständigen Entwicklerreset** für diesen Test verwenden.

## 6 · Ergebnis und Entscheidung

- [ ] Altstand, HWV, Bootloader-Antwort soweit sichtbar, Erstkopplung, Kaltstart und Datenvergleich dokumentiert.
- [ ] **Bestanden** / **Blockiert vor dem Schreiben** / **Fehler nach dem Schreiben** / **Teilprüfung** markieren.
- [ ] Erst bei bestandener Prüfung die stabile Firmware 2.3.1 aus dem getesteten Stand freigeben. Den Wechsel RC3 → 2.3.1 am Prüfgerät und die Auswahl der stabilen Version in der App bestätigen.
- [ ] Vor jedem Feldgerät dessen eigene Ausgangswerte und Hardwarekennung prüfen. Erst ein Gerät aktualisieren und die Messung bestätigen, danach das zweite. Keine PIN-Experimente, keine Resets und keine RC-Version auf den Feldgeräten.

**Notizen / Abweichungen** ______________________________________________________
