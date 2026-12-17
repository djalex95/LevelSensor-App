# Firmwareauswahl in App 2.3.1

Die lokale LevelSense-Dateiauswahl prüft die drei stabilen BIN-Dateien 2.3.1 anhand der veröffentlichten SHA-256-Werte. Die Liste der freigegebenen Rücksprünge bleibt leer.

Die Regeln betreffen die GitHub-Auswahllisten, die Updatehinweise und die erneute Prüfung vor der Übertragung aus der Liste. Die Anzeige des tatsächlich installierten Versionsstands bleibt erhalten. Manuelle Dateien und SWD besitzen eigene Prüfpfade. Die Liste ist keine Downgrade-Sperre im Bootloader.

## Kanäle

Im normalen Betrieb sind nur stabile Versionen sichtbar. Im Entwicklermodus lässt sich zusätzlich unter Firmware-Update → Update-Einstellungen die Anzeige von Testversionen einschalten. Eine gespeicherte Testauswahl wirkt nur im Entwicklermodus. Eine stabile Version steht vor ihren RCs. Ein RC derselben Version ist nach der stabilen Installation ein Rückschritt.

## Freigabestand

| Hardware | Geprüfte Rücksprünge |
|---|---|
| LevelSense 1000, 1001, 1003 | Keine |
| LED-Dimmer 2001 Rev. 0.5 | Keine |
| LED-Dimmer 2001 Rev. 0.6.1 | Keine |

LevelSense 2.3.1 kann nach einem PIN-Wechsel einen Datensatz im neueren Speicherformat enthalten. Ein Rücksprung auf 2.3.0 oder älter ist nicht freigegeben. Der erfolgreiche Test von 2.2.1 auf RC3 bestätigt nur die Vorwärtsmigration. Beim Dimmer fehlt der Nachweis, welche früheren Anwendungen alle neueren Einstellungen und PIN-Daten korrekt lesen und wieder speichern können.

Für Geräte mit gemeldeter Version bleiben die aktuelle und neuere passende Versionen sichtbar. Bei unbekannter Ausgangsversion im Bootloader wird höchstens die neueste passende stabile Versionsnummer zur Wiederherstellung angeboten. Eine Hardwarezuordnung bleibt erforderlich. Für Dimmer existieren je nach Modus reguläre und Debug-Binärdateien derselben Version.

## Freigabe ergänzen

Die App verwendet approvedRollbacks in [firmware_policy.dart](lib/core/firmware_policy.dart). Jeder Eintrag bindet Hardware, exakte Ausgangsversion, exakte Zielversion und den SHA-256-Digest des Zielpakets. Eine Freigabe gilt nur in einer Richtung. Es gibt keine automatische Ableitung für Zwischenversionen oder andere Revisionen.

Vor einem Eintrag am Laborgerät Konfiguration, PIN und gegebenenfalls Kalibrierung sichern. Zielversion installieren, nach Kaltstart Werte und Kopplung prüfen, Einstellungen speichern und die Rückkehr zur Ausgangsversion testen. Ergebnis mit Bootloaderstand und Paket-Digest dokumentieren. Freigaben nur aufnehmen, wenn der Pfad für alle von der Regel erfassten Speicherstände funktioniert. Anschließend die Tests in test/firmware_channels_test.dart erweitern und die App neu bauen.
