## App 2.3.1 · Build 48 · 18.12.2026

- **LevelSense** zeigt die BLE-Neustartphase an und prüft beim Wiederherstellen Gerätekennung und Kalibrierung. Der vollständige Entwicklerreset löscht auch Tankdaten, Nullpunkt und 100-%-Wert. Die DAC-Werkskalibrierung bleibt erhalten.
- **Firmwareauswahl** zeigt regulär stabile Releases für die passende Hardware. Testversionen sind optional im Entwicklermodus sichtbar. Nur geprüfte Rücksprünge stehen zur Auswahl. Lokale LevelSense-Updates unterstützen die geprüften BIN-Dateien 2.3.1 für 1000, 1001 und 1003.
- **LED-Dimmer** blendet deaktivierte Ausgänge außerhalb der Einstellungen aus. Low-Light lässt sich gemeinsam für alle Kanäle übernehmen.
- **Messung** bietet Liveverlauf und Einzelaufnahme über 10, 30 oder 60 Sekunden sowie eine einzelne PWM-Periode bei unterstützter Firmware. Die Spannungskurve lässt sich glätten. Minimum und Maximum bleiben ungefiltert.
- **Hinweis zum Dimmer** Nach dem Speichern im neuen EEPROM-Format ab 0.2.6 bzw. 0.3.5 können ältere Firmwarestände die Einstellungen nicht mehr lesen. Kein Downgrade durchführen.

## App 2.3.1-rc.3 · Build 47 · 18.12.2026

- VIN 1 und VIN 2 zeigen bei Live- und zeitgesteuerten Einzelaufnahmen
  standardmäßig einen geglätteten Verlauf der Intervallminima mit mindestens
  1 V Anzeigebereich. „Kurve glätten“ lässt sich auch während der Messung
  abschalten. Der Tiefstwert ist markiert. Min. und Max. bleiben ungefiltert.
- Strommessung und einzelne PWM-Perioden bleiben unverändert.

## App 2.3.1-rc.3 · Build 46 · 18.12.2026

Lokaler Teststand für Android.

- **Dimmer-Messung** mit 10, 30 oder 60 Sekunden für Einzelaufnahme und Live.
  Die Kurve füllt das Diagramm von links nach rechts. Danach endet die
  Einzelaufnahme oder die Liveansicht zeigt fortlaufend das letzte Zeitfenster.
- Die App fragt Messwerte möglichst alle 50 ms ab und zeigt die erreichte
  Abfragerate an. Die ADC-Abtastung der Firmware bleibt unverändert.
- Für kurze Vorgänge bleibt unter Einzelaufnahme die Option „1 PWM-Periode“.

## App 2.3.1-rc.3 · Build 45 · 17.12.2026

Lokaler Teststand für Android. Änderungen seit App 2.3.0.

### LED-Dimmer

- Deaktivierte Kanäle bleiben in den Einstellungen erreichbar. Die Gerätekachel,
  die Bedienseite, die Camper-Ansicht und die Auswahl der Strommessungen zeigen
  nur aktive Kanäle. Die Kanalnummern bleiben erhalten.
- Unter **Low-Light für alle Kanäle** lässt sich die Helligkeit für einen langen
  Tastendruck bei ausgeschaltetem Licht gemeinsam einstellen. Bei unterschiedlichen
  Altwerten schlägt die App den Wert von Kanal 1 vor. Erst **Für alle übernehmen**
  ersetzt die Werte aller vier Kanäle, auch der deaktivierten.
- Die Messansicht zeigt die Eingangsspannungen und bei Rev. 0.6.1 auch die
  Kanalströme, sofern die Firmware diese Messungen unterstützt.
- Der PIN-Befehl und seine Antwort erscheinen nicht mehr im Verbindungsprotokoll.

**Hinweis zum Firmwaretest.** Ab 0.2.6 für Rev. 0.5 und 0.3.5 für Rev. 0.6.1
speichert der Dimmer einen gemeinsamen Low-Light-Wert im EEPROM. Sobald das
neue Format gespeichert ist, können ältere Firmwarestände diese Einstellungen
nicht mehr lesen. Danach kein Downgrade durchführen.

### LevelSense

- Nach einem Reset zeigt die App den BLE-Neustart mit einer kurzen Wartezeit an.
- Der vollständige Entwicklerreset löscht auch Tankdaten, Nullpunkt und
  100-%-Wert. Die DAC-Werkskalibrierung bleibt erhalten.
- Beim Wiederherstellen übernimmt die App Kalibrierwerte nur mit Bestätigung
  für dasselbe Gerät und dieselbe Hardwarevariante. Sie prüft die geschriebenen
  Werte durch erneutes Auslesen.

### Firmwareauswahl

- Die reguläre GitHub-Auswahl zeigt stabile Versionen. Testversionen lassen sich
  im Entwicklermodus unter **Firmware-Update → Update-Einstellungen** zuschalten.
  Die stabile Version hat Vorrang vor einem RC derselben Versionsnummer.
- Die Liste bietet ältere Firmware nur für ausdrücklich geprüfte Rücksprünge
  der passenden Hardwarevariante an. Lokale Dateien werden separat geprüft.

## App 2.3.0

Aus LevelSense wird Campertronic: eine App für alle Geräte, als zweites
Gerät kommt der LED-Dimmer dazu.

- **Neuer Name und neues Symbol.** Die App heißt Campertronic und zeigt das
  Camper-Symbol von der Dimmer-Platine. Die gespeicherte Geräteliste und die
  Play-Store-Kennung bleiben erhalten.
- **LED-Dimmer.** Wird beim Suchen am Werksnamen „LED-Dimmer-…“ erkannt.
  Die Kachel zeigt alle vier Kanäle. Auf der Kanalseite lassen sich die
  Kanäle schalten und dimmen, Strom (Mittel- und Spitzenwert) wird im
  Sekundentakt angezeigt, Fehler lassen sich quittieren.
- **Dimmer-Einstellungen.** Gerätename, Kanalnamen, Kanal aktiviert,
  Dimmen oder nur Ein/Aus, Dimmkurve, Low-Light, Auslösestrom,
  Startverhalten, NMEA-2000-Adresse und Instanzen, PIN, Werksreset.
- **Dimmer-Firmware-Update über Bluetooth** mit der `.ldimg`-Datei aus dem
  Firmware-Release oder vom Handy, mit Fortschritt und Abbrechen.
- **Kacheln sortieren.** Am Griff rechts in der Kachel lässt sich die
  Reihenfolge auf der Startseite per Ziehen ändern; sie bleibt gespeichert.
- **Camper-Ansicht.** Oben auf der Startseite lässt sich zwischen „Liste“
  und „Camper“ umschalten. Die Camper-Ansicht zeigt einen
  halbdurchsichtigen Kastenwagen als 3D-Modell (drehen und zoomen; runde
  Karosserie, getönte Scheiben, Felgen, Studiolicht mit Spiegelungen und
  weichen Schatten), in dem
  Lichtkanäle und Füllstandsensoren als Markierungen mit ihrem Zustand
  sitzen. Antippen schaltet ein Licht, Halten und seitlich Wischen dimmt
  es, Halten ohne Wischen öffnet die Detailseite. Die Felder liegen neben
  dem Fahrzeug (Reihen oben/unten im Hochformat, Spalten links/rechts im
  Querformat) und zeigen per Linie auf ihren Punkt im Modell. Über den Stift werden die Module platziert: Modul wählen,
  Stelle im Camper antippen. Die Positionen bleiben auf dem Handy
  gespeichert. Braucht Android 7.0 oder neuer.
- Intern: Aufbau für mehrere Gerätetypen (`lib/core`, `lib/devices`).

## App 2.2.2

Schneller verbunden, wenn ein Sensor aus der Liste gerade nicht da ist.

- **Erst nachsehen, dann verbinden.** Bisher bekam beim App-Start jeder
  bekannte Sensor sofort einen direkten Verbindungsversuch. Ein
  ausgeschalteter belegte damit den Initiator des Bluetooth-Controllers bis
  zum Zeitlimit – und da der immer nur eine Verbindung gleichzeitig
  anbahnen kann, warteten die erreichbaren Sensoren mit. Jetzt geht ein
  Suchlauf von drei Sekunden voraus; direkt verbunden wird nur, wer
  tatsächlich in der Luft ist. Bei einem einzigen bekannten Sensor entfällt
  der Suchlauf, dort hält ein Fehlversuch niemanden auf.
- **Abwesende übernimmt das Betriebssystem.** Wer beim Suchlauf fehlt oder
  einen Versuch verliert, wird an Androids autoConnect übergeben: das
  wartet, ohne die Funkstrecke zu belegen, und verbindet von selbst, sobald
  der Sensor wieder auftaucht.
- **Kürzere Zeitlimits.** Der direkte Versuch wartet 6 statt 15 Sekunden,
  der zweite Anlauf 10 statt 20. Ein Sensor, der da ist, verbindet in ein
  bis drei Sekunden; alles darüber war reine Blockade.
- **Kein sinnloser zweiter Anlauf.** Stand nie eine Funkverbindung, ist der
  Sensor schlicht nicht da – da gibt es nichts zu reparieren.
- **Wachsende Wartezeit.** Nach Fehlversuchen steigt die Pause von 8 über
  16, 32 und 64 auf 120 Sekunden statt immer 8. Ein Erfolg setzt sie
  zurück.

## App 2.2.1

- **Die Nachfrage zur Kopplung springt nicht mehr auf Android-Macken an.**
  Der erste Testlauf zeigte zwei Fehlschläge beim Einrichten (GATT-Fehler
  129 und 133), die sich beide im nächsten Anlauf von selbst erledigten –
  mit der alten Schwelle von drei Fehlern hätte die App irgendwann
  angeboten, eine völlig intakte Kopplung wegzuwerfen. Jetzt braucht der
  Verdacht fünf Fehlschläge in Folge **und** mindestens zwei Minuten Dauer.
  Eine tote Kopplung erfüllt beides mühelos, eine Macke nicht.
- Jeder geglückte Verbindungsaufbau setzt den Verdacht restlos zurück.
- **Der Sensorname bleibt nach dem Umbenennen erhalten.** Bisher zeigte die
  Kachel im getrennten Zustand wieder den alten Namen. Zwei Ursachen: der
  neue Name wurde nur im Arbeitsspeicher geführt und nie gespeichert, und
  bei jedem Verbinden überschrieb ihn Androids Namens-Cache, der nach einem
  Umbenennen noch tagelang den alten Namen liefert. Jetzt gilt die
  NAME-Antwort des Sensors als Wahrheit, sie wird sofort gespeichert, und
  der Cache kommt nur noch bei einem Sensor zum Zug, von dem die App noch
  gar keinen Namen kennt.

## App 2.2.0

Die App löscht keine Kopplung mehr im Stillen, sondern fragt.

- **Nachfrage statt Selbstheilung.** Scheitert die Verbindung dreimal
  hintereinander am selben Muster – die Funkverbindung steht, die
  Einrichtung läuft nicht durch –, meldet sich die App mit einem Fenster.
  Erst auf „Kopplung erneuern“ wird die gespeicherte Kopplung entfernt;
  danach fragt der Sensor wieder nach der PIN. Bisher tat die App das von
  selbst, und wer nicht wusste warum, hielt die PIN-Abfrage für den Fehler.
- Ein Sensor außer Reichweite löst die Nachfrage nicht aus. Gezählt wird
  nur, was auch wirklich nach einer veralteten Kopplung aussieht.
- „Später“ hält für die laufende Sitzung. Auf iOS lässt sich eine Kopplung
  ohnehin nur in den Bluetooth-Einstellungen entfernen; das sagt die App
  jetzt auch.
- Passend dazu räumt Firmware 2.2.0 auf der Sensorseite auf: dort werden
  Bonds nur noch beim Werksreset gelöscht.
- Intern: 68 Unit-Tests.

## App 2.1.2

Schärft das Verbindungsprotokoll, nachdem der erste Blick darauf zwei
Schwächen gezeigt hat.

- **Keine erfundenen Trennungen mehr.** Der Zustandsstrom meldet beim
  Abonnieren sofort den aktuellen Stand; das landete als „Verbindung
  getrennt“ im Protokoll, noch bevor überhaupt eine Verbindung bestand.
  Protokolliert wird eine Trennung jetzt nur, wenn vorher wirklich eine
  Verbindung stand.
- **Trennungen mit Grund.** Android liefert einen Code dazu; er
  unterscheidet die Fälle, auf die es ankommt - vom Sensor beendet,
  Funkstrecke weg oder Verschlüsselung gescheitert. Bisher sahen die im
  Protokoll alle gleich aus.
- Ein gelungener zweiter Anlauf steht jetzt als solcher da. Bisher folgte
  auf „Verbindungsaufbau fehlgeschlagen“ wortlos „Verbunden und
  eingerichtet“, was sich wie ein Widerspruch las.

## App 2.1.1

- **Das Verbindungsprotokoll ist jetzt von der Startseite aus erreichbar**
  - im Entwicklermodus über das Uhr-Symbol oben rechts. Bisher lag es
  nur in den Wartungseinstellungen des Sensors, und die öffnen sich nur
  bei bestehender Verbindung. Ausgerechnet im Fehlerfall, dem das
  Protokoll gilt, kam man also nicht heran.
- Der bisherige Weg über Wartung → Entwicklermodus bleibt bestehen.

## App 2.1.0

Nur Diagnose. Sichtbar ist die Neuerung ausschließlich im
Entwicklermodus, am normalen Betrieb ändert sich nichts.

- **Verbindungsprotokoll mit Uhrzeit, das den App-Neustart übersteht.**
  Die Konsole zeigt nur, was seit dem letzten Start passiert ist; ein
  Fehler, der erst nach Stunden auftritt, ist damit nicht zu fassen.
  Das neue Protokoll schreibt in eine Datei und hält fest, wann
  verbunden und getrennt wurde, wie jeder gescheiterte
  Verbindungsversuch geendet hat, jeden Wechsel des Systembonds und
  jedes Löschen einer Kopplung - die Selbstheilung mit einer eigenen,
  auffälligen Zeile.
- Zu finden im Entwicklermodus unter „Verbindungsprotokoll“, mit
  Knöpfen zum Kopieren und Leeren. Es fasst 500 Zeilen, danach fallen
  die ältesten heraus.
- Gedacht für die Frage, warum ein gekoppeltes Handy nach etwa einem
  Tag Betrieb wieder nach der PIN gefragt wird. Die Gegenprobe auf der
  Sensorseite liefert Firmware 2.1.0 zusammen mit dem PC-Werkzeug 1.2.0.
- Intern: 68 Unit-Tests.

## App 2.0.1

Reine Bau-Änderung, an der App selbst ändert sich nichts. Die APK hier
im GitHub-Release verhält sich wie 2.0.0.

- Die App wird ab jetzt in zwei Varianten gebaut. Die GitHub-Variante
  meldet sich wie bisher selbst, wenn eine neuere Version vorliegt. Der
  Play-Store-Variante fehlt dieser In-App-Updater, weil Play
  Selbst-Updates am Store vorbei verbietet; dort kommen die Updates aus
  dem Store. Sie fordert dafür auch die Berechtigung zum Installieren
  von Apps nicht mehr an.
- Das Firmware-Update des Sensors ist davon nicht betroffen und läuft in
  beiden Varianten unverändert.
- Intern: 68 Unit-Tests.

## App 2.0.0

Die Verbindung zum Sensor ist ab Firmware 2.0.0 mit einer Kopplungs-PIN
gesichert. Die App führt durch die Kopplung, wechselt die PIN und räumt
veraltete Kopplungen selbst weg. Außerdem sind die Diagnose-Anzeigen aus
der Oberfläche verschwunden, die im Alltag niemand braucht.

### Kopplungs-PIN
- Neuer Abschnitt „Sicherheit (Kopplungs-PIN)" in den Einstellungen. Dort
  lässt sich die sechsstellige PIN ändern; ab Werk ist es 123123. Vor dem
  Senden fragt die App nach, weil der Sensor dabei alle gespeicherten
  Kopplungen löscht und das Funkmodul neu startet.
- Nach einem PIN-Wechsel und nach einem Werksreset entfernt die App die
  Android-Kopplung zu diesem Sensor selbst. Ohne das gehört der
  gespeicherte Bond noch zur alten PIN, und der nächste Verbindungsversuch
  scheitert wortlos. Auf iOS geht das nicht - dort muss der Sensor von
  Hand aus den Bluetooth-Einstellungen entfernt werden.
- **Die App bricht die Kopplung nicht mehr ab, während der PIN-Dialog
  offen steht.** Bisher lief ihr eigener Zeitgeber weiter, während das
  Handy noch auf die Eingabe wartete; sie riss die Verbindung weg, bevor
  die PIN überhaupt eingetippt werden konnte. Das war die Ursache der
  endlosen Kopplungsversuche. Jetzt wartet sie, solange Android eine
  Kopplung meldet, und wertet erst danach aus.
- **Selbstheilung bei veralteter Kopplung.** Scheitert die
  Verschlüsselung, löscht die App einmal je Verbindungsanlauf den
  Android-Bond und versucht es erneut - das Modul fragt dann wieder nach
  der PIN. Das greift genau in dem Fall, in dem das Handy noch einen Bond
  hat, den das Modul nicht mehr kennt: nach PIN-Wechsel, nach Werksreset
  oder wenn der Sensor mit einem anderen Gerät neu gekoppelt wurde.

### Entwicklermodus
- **Die Diagnose-Anzeigen sind im Normalbetrieb ausgeblendet:** der
  Abschnitt „Log & Konsole" samt Eingabefeld, die Rohdruck-Zeile in den
  beiden Kalibrierkarten und die Zeile „Bond-Status" unter Sicherheit.
  Keine davon wird im Betrieb gebraucht, und das Konsolenfeld schickt
  beliebige Kommandos an den Sensor.
- Freigeschaltet wird durch siebenmaliges Tippen auf die Versionszeile
  unten auf der Startseite. Ist der Modus an, steht das in der
  Versionszeile, und ein eigener Abschnitt „Entwicklermodus" in den
  Einstellungen schaltet ihn wieder ab. Der Zustand überlebt den
  Neustart.
- Werksreset und PIN-Wechsel bleiben sichtbar. Beides gehört zum
  normalen Betrieb; hier ging es nur darum, die Oberfläche aufzuräumen.

- Passend zu Sensor-Firmware 2.0.0; ältere Firmware wird weiter
  unterstützt, dort entfällt der Abschnitt Sicherheit.
- Intern: 68 Unit-Tests.

## App 1.4.9

- **Update-Angebot nach Hardware-Variante gefiltert.** Die App bietet nur
  noch Firmware an, die zur gemeldeten Variante des Sensors passt
  (hwv-Kennung im Dateinamen der Release-Assets). Releases der alten
  V1-Linie (bis Firmware 1.2.9, ohne Kennung) sehen nur V1-Sensoren.
  Damit kann insbesondere die Verwechslung 1001/1003 nicht mehr
  passieren, die nicht als Fehler auffiele, sondern nur als zehnfach
  falscher Fuellstand. Auch die Update-Benachrichtigung bewertet nur
  noch passende Releases.
- **Firmware-Update robuster.** Beim Wechsel in den Update-Modus fragt
  die App nach jedem Verbinden nach, ob sie mit der App-Firmware oder
  dem Bootloader spricht, und fordert den Update-Modus bei Bedarf erneut
  an. Verlorene oder verspaetet zugestellte Kommandos fuehren nicht mehr
  zum Timeout-Abbruch. Zusaetzlich trennt die App die Verbindung selbst,
  statt auf den Bluetooth-Timeout des Handys zu warten - der Wechsel in
  den Bootloader dauert damit zuverlaessig nur wenige Sekunden.
- Unter „Modul" wird die Hardware-Variante mit Platinen-Stand angezeigt,
  z. B. „Drucksensor V2 ±1 kPa (1003A)". Die Variantennamen nennen jetzt
  den Messbereich (±10 kPa / ±1 kPa). Die separate Zeile „HW-Revision"
  entfaellt (Firmware ab 1.2.10 meldet das Feld nicht mehr; bei aelterer
  Firmware trug es keine Information).
- Sicherungsdateien speichern den Platinen-Stand (`hw_platine`) statt der
  frueheren `hw_revision`; alte Sicherungen bleiben lesbar.
- Passend zu Sensor-Firmware 1.2.10; aeltere Firmware (STAT ohne
  Buchstaben oder ohne HWV-Feld) wird weiter unterstuetzt.
- Intern: 68 Unit-Tests.

## App 1.4.8

- **Neu: Sicherung der Konfiguration** (Einstellungen → Sicherung).
  „Sichern" liest Kalibrierwert, Tankform, Fluidtyp, Kapazität, Instanz und
  Name aus dem Sensor und legt sie als lesbare JSON-Datei ab. „Einspielen"
  prüft die Datei, zeigt alle Werte zur Bestätigung und schreibt sie dann
  auf den verbundenen Sensor. Gedacht für Gerätetausch, Wiederherstellung
  nach einem Werksreset und das Einrichten eines zweiten identischen Tanks.
  Stammt die Sicherung von einer anderen Hardware-Variante, warnt die App.
  Benötigt Sensor-Firmware ab 1.2.9.
- **Neu: Verbindung im Hintergrund freigeben.** Läuft die App länger als
  15 Sekunden im Hintergrund, trennt sie die Verbindung, damit ein anderes
  Handy an den Sensor kommt. Kommt die App vorher zurück, bleibt die
  Verbindung bestehen; ein laufendes Firmware-Update wird nie unterbrochen.
- Unter „Modul" wird zusätzlich die Hardware-Variante angezeigt
  (z. B. „Drucksensor V1 (1000)"), sofern der Sensor sie meldet.
- Passend zu Sensor-Firmware 1.2.9.
- Intern: 57 Unit-Tests.

## App 1.4.7

- Nach einem Werksreset zeigt die App den Sensor automatisch wieder mit
  seinem Standardnamen („LevelSense-…") an – Entfernen und Neu-Hinzufügen
  ist nicht mehr nötig. Anzeigenamen bekannter Sensoren werden bei jedem
  Scan aus frischen Bluetooth-Advertisements aktualisiert.
- Irreführender Hinweis „Bluetooth-Name weicht ab" nach dem Umbenennen
  entfernt: Der im Sensor gespeicherte Name ist die einzige Quelle der
  Wahrheit, die Anzeige folgt ihm jetzt direkt (der Namens-Cache des
  Systems lieferte nach dem Umbenennen oft noch den alten Namen).
- Passend zu Sensor-Firmware 1.2.8 (Namensstand sofort auf dem NMEA-Bus).

## App 1.4.6

- **Mehrsensor-Dashboard:** Mehrere Sensoren werden jetzt gleichzeitig
  verbunden und als Kacheln angezeigt (Name, Füllstand, Liter, Temperatur,
  Verbindungsstatus). Tippen öffnet die Detail-/Einstellungsansicht eines
  Sensors; Sensoren lassen sich per „+" hinzufügen und per langem Druck
  entfernen.
- Der aktuelle Füllstand in Litern wird genauso prominent angezeigt wie die
  Prozentanzeige; die Tankgröße bleibt klein daneben. Die App-Version steht
  fest am unteren Bildschirmrand.
- Schnelleres automatisches Wiederverbinden nach dem Öffnen der App.
- Intern: Die Bluetooth-Verbindung nutzt kein erzwungenes Pairing mehr –
  dadurch verbindet sich die App zuverlässig (passend zu Sensor-Firmware 1.2.7).

## App 1.4.5

- Neu: Werksreset des Sensors (Einstellungen → Modul, mit Sicherheitsabfrage).
  Löscht Kalibrierung, Tankform, Konfiguration, Name und gespeicherte
  Adresse; danach startet der Sensor neu, die Verbindung trennt sich und
  die App kehrt zur Suchseite zurück. Benötigt Sensor-Firmware ab 1.2.6.
- Hinweis: Fabrikneue oder zurückgesetzte Sensoren erscheinen beim Scan als
  `LevelSense-<UID>` (ab Firmware 1.2.6).
- Intern: 40 Unit-Tests.

## App 1.4.4

- Sensorname: Der im Sensor gespeicherte Name wird beim Verbinden abgefragt
  und im Einstellungsfeld angezeigt; Umbenennen setzt Bluetooth-Namen und
  NMEA2000-Installation-Description (Geräteliste am Plotter) in einem Schritt
- Hinweis, wenn Bluetooth-Name und gespeicherter Name voneinander abweichen
  (z. B. nach Umbenennung vom Plotter aus)
- Hinweis: Die Namensabfrage benötigt Sensor-Firmware ab 1.2.5 – mit älterer
  Firmware verhält sich die App wie bisher
  
## App 1.4.3

- Schutz vor falschen Firmware-Dateien: vor dem OTA-Update wird geprüft, ob
  die .bin ein gültiges App-Image für den Sensor ist (fängt z. B. die
  Bootloader-Datei ab); die Dateiauswahl zeigt nur noch .bin-Dateien
- Zuverlässigeres OTA-Update: sporadische Timeouts durch verloren gegangene
  Antworten behoben
- GitHub-Abfragen und -Downloads mit Zeitlimit – kein endlos hängender
  Ladedialog mehr bei schlechter Verbindung
- Intern: 25 Unit-Tests für Protokoll-Parser, DFU-Pakete, CRC32
  (Referenzwert-geprüft) und Versionsvergleich
