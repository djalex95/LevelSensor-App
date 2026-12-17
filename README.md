# Campertronic-App (Flutter)

Aktuell ist Version 2.3.1 (Build 48). [Änderungen](RELEASE_NOTES.md) · [Firmwareauswahl und Rücksprünge](FIRMWARE_ROLLBACK.md)

Für Android werden die signierte GitHub-APK und das Play-App-Bundle getrennt gebaut. Automatisches Signieren ist geschützten Tags mit hinterlegtem UPLOAD_CERT_SHA256 vorbehalten. Bei lokal signierten Releases die Signaturen beider Dateien mit der letzten veröffentlichten APK abgleichen.

Handy-App für die Campertronic-Geräte über Bluetooth LE (Würth-Proteus-Module).
Mehrere Geräte werden gleichzeitig verbunden und auf der Startseite angezeigt.
Bis Version 2.2 hieß die App LevelSense; die applicationId
`com.levelsense.fluid` bleibt wegen des Play Store unverändert.

Unterstützte Geräte:

- **Füllstandsensor** (NMEA 2000, Proteus-e): Live-Füllstand und Temperatur,
  Konfiguration (Fluidtyp, Kapazität, Instanz), 100%-Kalibrierung,
  Tankform-Kennlinie, Firmware-Update. Protokoll im Firmware-Repository
  (`CAN_FuellstandsensorBLE`) unter `PC_Tools/BLE_Protokoll.md`.
- **LED-Dimmer** (4 Kanäle, CAN/NMEA 2000, Proteus IV): Schalten, Dimmen,
  Strom, Kanal- und Geräteeinstellungen, NMEA 2000, PIN, Werksreset,
  Firmware-Update (.ldimg). Protokoll in `LED_DIMMER_FW/docs/BLE_APP_PROTOCOL.md`.

Das App-Icon ist das Camper-Symbol vom Bestückungsdruck der Dimmer-Platine
(`Camper_PCB_Logo_9mm` in der KiCad-Bibliothek des Dimmers).

## Aufbau

Die App ist für mehrere Gerätetypen gebaut. Alles, was für alle Geräte
gleich ist, liegt in `lib/core/` und `lib/ui/`, jeder Gerätetyp hat einen
eigenen Ordner unter `lib/devices/`.

- `lib/main.dart` – Start der App
- `lib/core/proteus_link.dart` – BLE-Verbindung zu einem Würth-Proteus-Modul
  (Verbinden, Kopplung, Wiederverbinden); UUIDs, Header-Byte und MTU kommen
  aus dem `ProteusProfile` des Gerätetyps
- `lib/core/device_connection.dart` – Basis einer Geräteverbindung
  (Backoff, OS-autoConnect, RSSI, Log, Update-Hinweis)
- `lib/core/device_registry.dart` – bekannte Geräte aller Typen, Speichern,
  gleichzeitiges Verbinden
- `lib/core/device_type.dart` – Schnittstelle eines Gerätetyps (Erkennen beim
  Suchen, Verbindung anlegen, Kachel, Detailseite)
- `lib/ui/` – Startseite, Entwicklermodus, Verbindungsprotokoll, Signalbalken
- `lib/ui/camper/` – Camper-Ansicht: 3D-Modell im WebView
  (`model_viewer_plus`), Markierungen und Bearbeitungsmodus
  (`camper_view.dart`), gespeicherte Positionen (`camper_spots.dart`).
  Seitenlogik und Aussehen der Markierungen in `assets/camper/camper_view.js`
  und `.css`. Welche Teile eines Geräts platziert werden können, liefert
  `DeviceType.camperModules` (`lib/core/camper_module.dart`). Das Modell
  `assets/camper/camper.glb` erzeugt `python3 tools/make_camper_model.py`;
  Außenmaße und Lage beibehalten, sonst sitzen gespeicherte Markierungen
  daneben.
- `lib/devices/device_types.dart` – Liste aller Gerätetypen (der erste ist
  der Standard für alte gespeicherte Einträge ohne Typ)
- `lib/devices/level_sensor/` – Füllstandsensor: Textprotokoll
  (`protocol.dart`), BLE-Kanal mit Zeilenzerlegung (`sensor_ble.dart`),
  Verbindung (`sensor_connection.dart`), Update (`dfu.dart`), Detailseite
  (`sensor_page.dart`), Kachel und Typ (`level_sensor_type.dart`)
- `lib/devices/led_dimmer/` – LED-Dimmer (Proteus IV, Binärprotokoll aus
  `LED_DIMMER_FW/docs/BLE_APP_PROTOCOL.md`): Codec (`dimmer_protocol.dart`),
  BLE-Kanal mit Seq-Zuordnung (`dimmer_ble.dart`), Verbindung
  (`dimmer_connection.dart`), Kanalseite (`dimmer_page.dart`),
  Einstellungen (`dimmer_settings_page.dart`), Kachel und Typ
  (`dimmer_type.dart`). Erkannt wird ein Dimmer beim Suchen am Werksnamen
  `LED-Dimmer-…` oder an der Service-UUID im Advertisement.
  Firmware-Update über BLE mit `.ldimg` (`dimmer_update.dart`, Schema 2
  aus `CAN_UPDATE_PROTOCOL.md` in Op 0x30, Referenz `ble_update.py`):
  Datei vom Handy oder aus den GitHub-Releases von `LED_DIMMER_FW`.
  Die automatische Suche berücksichtigt nur Releases. Im Entwicklermodus
  ist zusätzlich die Debug-Firmware (`-dev.ldimg`, UART aktiv) wählbar.
  Bei lokalen Dateien prüft die App auch die eingebettete Versionskennung.

Ein neuer Gerätetyp bekommt einen eigenen Ordner unter `lib/devices/` mit
einer Unterklasse von `ProteusLink` (Profil + Empfangsweg), einer von
`DeviceConnection` und einem `DeviceType`, und wird in
`lib/devices/device_types.dart` eingetragen.

## Einrichtung

Voraussetzung: Flutter SDK installiert (`flutter --version`).

Die Plattform-Ordner (android/, ios/ usw.) sind im Repository enthalten,
es ist kein `flutter create` nötig:

```bash
cd Fuellstandsensor-App

# 1) Abhängigkeiten holen
flutter pub get

# 2) Auf angeschlossenem Handy starten
flutter run --flavor github --dart-define=APP_CHANNEL=github
```

Der Flavor ist Pflicht, siehe naechster Abschnitt.

## Versionsnummern

Zwischen zwei Releases traegt `pubspec.yaml` die naechste Nummer mit
`-dev`, zum Beispiel `2.1.3-dev+31`. So ist auf dem Handy an der
Versionszeile sofort zu sehen, ob dort ein Zwischenstand oder ein Release
laeuft, und es werden keine Nummern fuer jeden Zwischenschritt verbraucht.

Zum Release wird das Suffix entfernt und die Nummer festgelegt - Fehler-
korrektur als Patch, neue Funktion als Minor. Erst danach wird getaggt.
Die Build-Nummer hinter dem Plus steigt bei jedem Stand, den ein Geraet zu
sehen bekommt; der Play Store nimmt jede nur einmal an.

Der Release-Workflow bricht ab, wenn zum Tag noch ein `-dev` in
`pubspec.yaml` steht.

## Build-Varianten

Die App wird in zwei Varianten gebaut. Inhaltlich sind sie identisch, sie
unterscheiden sich nur im In-App-Updater, der beim Start nach einer neueren
APK im GitHub-Release sucht und sie auf Wunsch installiert.

- `github` - APK fuer die GitHub-Releases, In-App-Updater aktiv.
  Bringt ueber `android/app/src/github/AndroidManifest.xml` die Berechtigung
  `REQUEST_INSTALL_PACKAGES` mit.
- `play` - AAB fuer den Google Play Store, In-App-Updater abgeschaltet und
  die Berechtigung nicht im Manifest. Play verbietet Apps, die sich am
  Store-Update-Mechanismus vorbei selbst aktualisieren; dort kommen
  App-Updates ueber den Store.

Das Firmware-Update des Sensors (`.bin` ueber BLE) ist davon nicht betroffen
und laeuft in beiden Varianten unveraendert.

Der Schalter im Dart-Code steht in `lib/core/build_config.dart`
(`BuildConfig.selfUpdate`). Weil er `const` ist, entfernt der Compiler den
Updater im Play-Build vollstaendig. Flavor und `--dart-define` muessen
zusammenpassen; `android/app/build.gradle.kts` bricht den Build sonst mit
einer Meldung ab.

```bash
# GitHub-Variante
flutter run --flavor github --dart-define=APP_CHANNEL=github
flutter build apk --release --flavor github --dart-define=APP_CHANNEL=github

# Play-Variante
flutter build appbundle --release --flavor play --dart-define=APP_CHANNEL=play
```

Der Release-Workflow (`.github/workflows/release.yml`) baut beim Tag beides:
die APK aus dem Flavor `github` und das AAB aus dem Flavor `play`.

## Berechtigungen

### Android — `android/app/src/main/AndroidManifest.xml`

Innerhalb von `<manifest>` (vor `<application>`) ergänzen:

```xml
<uses-permission android:name="android.permission.BLUETOOTH_SCAN"
    android:usesPermissionFlags="neverForLocation" />
<uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
<!-- Für Android 11 und älter zusätzlich: -->
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"
    android:maxSdkVersion="30" />
```

Mindest-SDK in `android/app/build.gradle` auf 21 oder höher setzen
(`minSdkVersion 21`).

### iOS — `ios/Runner/Info.plist`

```xml
<key>NSBluetoothAlwaysUsageDescription</key>
<string>Die App verbindet sich per Bluetooth mit dem Füllstandsensor.</string>
```

## Bedienung

1. „Nach Sensor suchen" → Gerät in der Liste antippen (Proteus-Modul, meist mit
   Namen „Proteus-e…"). Nach dem Verbinden erscheint das Dashboard.
2. Füllstand und Temperatur aktualisieren sich automatisch (ca. jede Sekunde).
3. Konfiguration ändern → jeweils „Senden". Werte werden dauerhaft gespeichert.
4. Kalibrierung: Tank voll → „Als 100 % setzen".
5. Tankform: „Lesen" holt die aktuelle Kennlinie, nach dem Bearbeiten
   „Kennlinie senden" (11 Werte 0..100, von links nach rechts steigend).

## Nächste Ausbaustufen (optional)

- Verlaufsgraph des Füllstands (Werte aus dem STAT-Stream puffern)
- Tankform-Assistent wie im PC-Tool („X Liter einfüllen → aktuellen Wert
  übernehmen"), inkl. Liter-Anzeige aus der Kapazität
- Automatisches Wiederverbinden, Anzeige des Verbindungsstatus

## Versionsnummern

Die Nummer hat drei Stellen, X.Y.Z, und jede Stelle hat eine feste Bedeutung:
**X** steigt bei einer größeren Änderung, **Y** wenn ein kleineres Feature
dazukommt, **Z** bei Bugfixes. Das gilt gleich in allen drei Repositories
(Firmware, Bootloader, App).

Die App zählt in `version:` in `pubspec.yaml`. Die Zahl hinter dem `+` ist der
Build-Zähler für die Stores und läuft unabhängig davon weiter. Freigegeben wird
über einen Tag `vX.Y.Z`; die CI bricht ab, wenn Tag und `pubspec.yaml` nicht
zusammenpassen.
