import 'dart:async';

import '../../core/device_connection.dart';
import '../../core/github_releases.dart';
import '../../core/firmware_policy.dart';
import 'protocol.dart';
import 'sensor_ble.dart';

/// Füllstandsensor (LevelSense) im Mehrgeräte-Betrieb: Textprotokoll über
/// [ProteusBle], geparster Status, Kalibrierung, Kennlinie. Verbinden,
/// Wiederverbinden, Log und RSSI erbt er von [DeviceConnection].
class SensorConnection extends DeviceConnection {
  SensorConnection({required super.id, required super.name, ProteusBle? transport})
      : super(link: transport ?? ProteusBle()) {
    _lineSub = ble.lines.listen(_onLine);
  }

  // The MCU acknowledges the flash commit before rebooting. The Proteus
  // then needs an idle radio for name, security mode, PIN and bond changes.
  Timer? _pinTimer;
  // A BLE connection alone cannot confirm the firmware has resumed.
  bool _awaitingStatus = false;
  bool get awaitingPairingStatus => _awaitingStatus;

  bool _removingBond = false;
  bool get pairingPaused => _pinTimer != null || _removingBond;
  String get pairingHint => _pinTimer != null
      ? 'BLE startet neu …'
      : 'Alte Kopplung wird entfernt …';

  void _pairingStateChanged() {
    if (_closed) return;
    notifyListeners();
    if (!pairingPaused && !_closed) onReconnectReady?.call();
  }

  @override
  Future<void> connect({bool manual = false}) async {
    if (pairingPaused) return;
    await super.connect(manual: manual);
  }

  /// Call only after a positive PIN or communication reset acknowledgement.
  Future<bool> preparePairing() async {
    if (pairingPaused || _closed) return false;
    _awaitingStatus = true;
    _removingBond = true;
    _pinTimer = Timer(const Duration(seconds: 5), () {
      _pinTimer = null;
      _pairingStateChanged();
    });
    notifyListeners();
    try {
      // Cancel Android's persistent autoConnect first. Waiting only in
      // the registry cannot stop a pending OS connection request.
      try {
        await disconnect();
      } catch (_) {
        if (!_closed) addLog('Trennung nach PIN-Wechsel nicht bestätigt.');
      }
      return await ble.forgetBond();
    } finally {
      _removingBond = false;
      _pairingStateChanged();
    }
  }

  bool _closed = false;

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

  int? _bootVariant;
  int? get firmwareVariant => bootloaderMode ? _bootVariant : status?.hwVariant;
  String? get installedVersion => status?.version;
  List<FirmwareAsset> choices(List<FirmwareAsset> assets) =>
      sensorChoices(assets, firmwareVariant, installedVersion);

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
  int _session = 0;
  bool currentStatus = false;
  int get session => _session;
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
      final token = session;
      for (final cmd in ['VER','LIN','NAME']) {
        if (token != session || dfuRunning || !connected || bootloaderMode) return;
        try {
          final line = await ble.exchange(() => ble.send(cmd),
              (l) => l.startsWith('$cmd;') || l.startsWith('BLV;') || l.startsWith('ERR '),
              const Duration(milliseconds: 900));
          if (line.startsWith('BLV;')) return;
        } on TimeoutException {
          // Some older firmware does not implement all three queries.
        }
      }
    } catch (_) {}
  }

  Future<CalibrationValue?>? _calPending;
  Future<int?>? _filterPending;

  Future<T?> _read<T>(String cmd, T? Function(String) parse, Duration timeout) async {
    if (!connected || dfuRunning) return null;
    try {
      final reply = await ble.exchange(() => send(cmd),
          (line) => parse(line) != null, timeout);
      return parse(reply);
    } catch (_) {
      return null;
    }
  }

  Future<CalibrationValue?> requestCal({Duration timeout = const Duration(seconds: 3)}) {
    final token = session;
    return _calPending ??= _read('CAL', parseCal, timeout).whenComplete(() {
      if (token == session) _calPending = null;
    });
  }

  Future<int?> requestFilt({Duration timeout = const Duration(seconds: 3)}) {
    final token = session;
    return _filterPending ??= _read('FILT', parseFilt, timeout).whenComplete(() {
      if (token == session) _filterPending = null;
    });
  }

  Future<void> _queryV13() async {
    final token = session;
    await _basics;
    if (token != session || dfuRunning) return;
    await requestCal();
    if (token == session && !dfuRunning) await requestFilt();
  }

  Future<void>? _basics;

  /// Kommando senden und im Log vermerken. Wirft bei Sendefehler.
  Future<void> send(String cmd) async {
    addLog(sensorCommandLog(cmd));
    await ble.send(cmd);
  }

  @override
  void onLinkUp() {
    _session++;
    currentStatus=false;
    _basics = _queryBasics();
  }

  @override
  void onLinkDown() {
    _session++;
    currentStatus=false;
    calValue=null;
    _calPending=null;
    _filterPending=null;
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
      final token = session;
      final fresh = await fwRepo.fetchBinAssets();
      if (session != token) return;
      if (!FirmwareChannels.automatic || !connected) return;
      fwAssets = fresh.where((asset) => asset.enabled).toList();
      // Nur Assets der eigenen Hardware-Variante bewerten - sonst meldet
      // die App einem V1-Sensor ein "Update", das es fuer ihn nicht gibt.
      final match = choices(fwAssets);
      if (match.isEmpty) return setUpdateInfo(null, false);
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
      _bootVariant = int.tryParse(RegExp(r';HWV=(\d{4})[A-Z]?$').firstMatch(line)?[1] ?? '');
      bootloaderMode = true;
      bootloaderVersion = parts.length > 1 ? parts[1].trim() : null;
      notifyListeners();
      return;
    }
    final st = SensorStatus.parse(line);
    if (st != null) {
      currentStatus = connected;
      if (currentStatus && !pairingPaused) _awaitingStatus = false;
      status = st;
      bootloaderMode = false; // normale Firmware sendet STAT
      notifyListeners();
      if (!updateChecked && st.version != null) {
        updateChecked = true;
        _checkFirmwareUpdate();
      }
      // Ab Firmware 1.3.0 (P-Feld vorhanden): Nullpunkt und Filterstärke
      // einmal je Verbindung abfragen, damit die Anzeige gefüllt ist.
      if (!dfuRunning && !_v13Queried && st.rawPress != null) {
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
    _session++;
    _closed = true;
    _pinTimer?.cancel();
    _lineSub?.cancel();
    super.dispose();
  }
}
