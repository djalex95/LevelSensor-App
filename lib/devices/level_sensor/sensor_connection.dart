import 'dart:async';

import '../../core/device_connection.dart';
import '../../core/github_releases.dart';
import 'protocol.dart';
import 'sensor_ble.dart';

/// Füllstandsensor (LevelSense) im Mehrgeräte-Betrieb: Textprotokoll über
/// [ProteusBle], geparster Status, Kalibrierung, Kennlinie. Verbinden,
/// Wiederverbinden, Log und RSSI erbt er von [DeviceConnection].
class SensorConnection extends DeviceConnection {
  SensorConnection({required super.id, required super.name})
      : super(link: ProteusBle()) {
    _lineSub = ble.lines.listen(_onLine);
  }

  /// Kennung in der gespeicherten Geräteliste.
  static const String kindId = 'levelsense';

  @override
  String get kind => kindId;

  /// Der BLE-Kanal mit Zeilenzerlegung und Textkommandos.
  ProteusBle get ble => link as ProteusBle;

  @override
  String get tileName => (sensorName != null && sensorName!.isNotEmpty)
      ? sensorName!
      : displayName;

  @override
  bool get nameFromDevice => sensorName != null && sensorName!.isNotEmpty;

  // Firmware-Releases des Sensors (eine Abfrage, Ergebnis je Sensor bewertet).
  static const fwRepo = GithubReleases('djalex95', 'LevelsensorV1');

  /// Zuletzt geladene Firmware-Assets, für alle Sensoren gemeinsam. Die
  /// Update-Seite filtert selbst nach Hardware-Variante.
  static List<FirmwareAsset> fwAssets = [];

  SensorStatus? status; // letzter STAT (bleibt bei Trennung als "zuletzt" stehen)
  String? sensorName; // im Sensor gespeicherter Name (NAME-Abfrage)
  List<int>? linCurve; // Tankform-Kennlinie
  CalibrationValue? calValue; // Kalibrierwerte (CAL-Abfrage), inkl. Nullpunkt
  int? zeroOffset; // Nullpunkt in µBar - aus der CAL-Antwort ODER direkt aus
  // der Bestätigung "OK CAL0 <n>" (so zeigt die UI den Wert sofort an)
  int? filtValue; // EMA-Filterstärke (FILT-Abfrage), Promille Altanteil
  BondsInfo? bondsInfo; // Antwort der BONDS-Diagnose (Sicherheits-Sektion)
  bool bondsUnsupported = false; // Modul-FW kennt CMD_GETBONDS nicht (1.0.0)
  String? moduleFw; // Firmware des Funkmoduls (MODFW-Zeile der BONDS-Antwort)
  bool _v13Queried = false; // CAL/FILT nach dem ersten 1.3.0-STAT abgefragt

  /// true, wenn die Firmware die 1.3.0-Funktionen kann (CAL0, FILT, P-Feld).
  /// Erkannt am P-Feld der STAT-Zeile - das gibt es genau ab 1.3.0.
  bool get supportsV13 => status?.rawPress != null;

  StreamSubscription<String>? _lineSub;

  /// Nach dem tatsächlichen Verbinden: Grunddaten abfragen
  /// (VER = Bootloader-Erkennung, LIN = Kennlinie, NAME = Sensorname).
  Future<void> _queryBasics() async {
    if (dfuRunning) return; // während OTA keine Kommandos einstreuen
    // Die Wahrheit über den Namen liefert die NAME-Antwort, siehe _onLine.
    adoptPlatformName();
    addLog('Verbunden mit $displayName');
    try {
      await ble.send('VER');
      await ble.send('LIN');
      await ble.send('NAME');
    } catch (_) {}
  }

  /// Wartet auf die Antwort der laufenden CAL-Abfrage (siehe [requestCal]).
  Completer<CalibrationValue>? _calWaiter;

  /// Fragt den Kalibrierwert ab und wartet auf die Antwort. Wird nur für die
  /// Sicherung gebraucht und daher bewusst nicht bei jedem Verbinden gesendet
  /// – Firmware vor 1.2.9 kennt `CAL` nicht und würde mit `ERR ?` antworten.
  /// Null = keine Antwort (zu alte Firmware oder Verbindung weg).
  Future<CalibrationValue?> requestCal(
      {Duration timeout = const Duration(seconds: 3)}) async {
    _calWaiter = Completer<CalibrationValue>();
    try {
      await send('CAL');
      return await _calWaiter!.future.timeout(timeout);
    } catch (_) {
      return null;
    } finally {
      _calWaiter = null;
    }
  }

  /// Nullpunkt und Filterstärke nacheinander abfragen (die Firmware hat
  /// einen einzelnen Kommandopuffer - zwischen den Kommandos etwas Luft).
  Future<void> _queryV13() async {
    try {
      await send('CAL');
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await send('FILT');
    } catch (_) {}
  }

  /// Wartet auf die Antwort der laufenden FILT-Abfrage (siehe [requestFilt]).
  Completer<int>? _filtWaiter;

  /// Fragt die Filterstärke ab und wartet auf die Antwort.
  /// Null = keine Antwort (Firmware vor 1.3.0 oder Verbindung weg).
  Future<int?> requestFilt(
      {Duration timeout = const Duration(seconds: 3)}) async {
    _filtWaiter = Completer<int>();
    try {
      await send('FILT');
      return await _filtWaiter!.future.timeout(timeout);
    } catch (_) {
      return null;
    } finally {
      _filtWaiter = null;
    }
  }

  /// Kommando senden und im Log vermerken. Wirft bei Sendefehler.
  Future<void> send(String cmd) async {
    addLog(sensorCommandLog(cmd));
    await ble.send(cmd);
  }

  @override
  void onLinkUp() {
    _queryBasics();
  }

  @override
  void onLinkDown() {
    linCurve = null;
    sensorName = null;
    filtValue = null;
    zeroOffset = null;
    bondsInfo = null;
    bondsUnsupported = false;
    moduleFw = null;
    _v13Queried = false;
  }

  /// Beim ersten STAT mit Versionsnummer je Verbindung: neuere Firmware
  /// für die eigene Hardware-Variante im GitHub-Release?
  Future<void> _checkFirmwareUpdate() async {
    if (!FirmwareChannels.automatic) return;
    try {
      final fresh = await fwRepo.fetchBinAssets();
      if (!FirmwareChannels.automatic || !connected) return;
      fwAssets = fresh.where((asset) => asset.enabled).toList();
      // Nur Assets der eigenen Hardware-Variante bewerten - sonst meldet
      // die App einem V1-Sensor ein "Update", das es fuer ihn nicht gibt.
      final match = assetsForVariant(fwAssets, status?.hwVariant);
      if (match.isEmpty) return;
      final latest = match.first.version; // neueste zuerst
      final cur = status?.version;
      if (cur == null) return;
      setUpdateInfo(latest, isNewerVersion(latest, cur));
    } catch (_) {/* offline o. ä. – still ignorieren */}
  }

  void _onLine(String line) {
    // Alles Empfangene ins Log - das Log-Fenster ist zugleich die
    // Diagnose-Konsole. Die STAT-Flut begrenzt der Log-Puffer (300 Zeilen).
    addLog('< $line');
    // Bootloader meldet sich mit "BLV;x.y.z" (statt STAT).
    if (line.startsWith('BLV')) {
      final parts = line.split(';');
      bootloaderMode = true;
      bootloaderVersion = parts.length > 1 ? parts[1].trim() : null;
      notifyListeners();
      return;
    }
    final st = SensorStatus.parse(line);
    if (st != null) {
      status = st;
      bootloaderMode = false; // normale Firmware sendet STAT
      notifyListeners();
      if (!updateChecked && st.version != null) {
        updateChecked = true;
        _checkFirmwareUpdate();
      }
      // Ab Firmware 1.3.0 (P-Feld vorhanden): Nullpunkt und Filterstärke
      // einmal je Verbindung abfragen, damit die Anzeige gefüllt ist.
      if (!_v13Queried && st.rawPress != null) {
        _v13Queried = true;
        _queryV13();
      }
      return;
    }
    final lin = parseLin(line);
    if (lin != null) {
      linCurve = lin;
      notifyListeners();
      return;
    }
    // Antwort auf die CAL-Abfrage. Muss vor der allgemeinen Log-Ausgabe
    // stehen; "OK CAL …" enthält kein "CAL;" und landet weiterhin im Log.
    final cal = parseCal(line);
    if (cal != null) {
      calValue = cal;
      if (cal.offset != null) zeroOffset = cal.offset;
      if (_calWaiter != null && !_calWaiter!.isCompleted) {
        _calWaiter!.complete(cal);
      }
      notifyListeners();
      return;
    }
    // Bestätigungen der Nullpunkt-Kommandos: Offset direkt übernehmen,
    // ohne auf eine eigene CAL-Abfrage zu warten.
    final z = parseCal0Ack(line);
    if (z != null) {
      zeroOffset = z;
      notifyListeners();
      return;
    }
    if (line.contains('OK CAL0RESET')) {
      zeroOffset = 0;
      notifyListeners();
      return;
    }
    final bonds = parseBonds(line);
    if (bonds != null) {
      bondsInfo = bonds;
      bondsUnsupported = false;
      notifyListeners();
      return;
    }
    if (line.contains('ERR BONDS st=255')) {
      bondsUnsupported = true;
      notifyListeners();
      return;
    }
    if (line.startsWith('MODFW;')) {
      moduleFw = line.substring(6).trim();
      notifyListeners();
      return;
    }
    // Antwort auf die FILT-Abfrage ("OK FILT …" matcht bewusst nicht).
    final filt = parseFilt(line);
    if (filt != null) {
      filtValue = filt;
      if (_filtWaiter != null && !_filtWaiter!.isCompleted) {
        _filtWaiter!.complete(filt);
      }
      notifyListeners();
      return;
    }
    final nm = parseName(line);
    if (nm != null) {
      sensorName = nm;
      // Der gespeicherte Sensorname ist die einzige Quelle der Wahrheit:
      // die Firmware haelt den BLE-Modulnamen damit synchron (Boot-Abgleich
      // + sofortiges Umbenennen). Androids platformName kann nach einem
      // Umbenennen noch den alten Namen aus dem Cache liefern - daher
      // displayName hier nachziehen statt dem Cache zu glauben - und den
      // neuen Namen gleich dauerhaft merken, sonst zeigt die Kachel im
      // getrennten Zustand wieder den alten (sensorName gilt nur, solange
      // die Verbindung steht).
      if (nm.isNotEmpty && nm != displayName) {
        displayName = nm;
        onNameChanged?.call(this);
      }
      notifyListeners();
      return;
    }
    // Schon oben ins Log übernommen - hier nichts weiter zu tun.
  }

  @override
  void dispose() {
    _lineSub?.cancel();
    super.dispose();
  }
}
