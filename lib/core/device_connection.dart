import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'debug_log.dart';
import 'github_releases.dart';
import 'proteus_link.dart';

/// Zustand und BLE-Verbindung EINES Geräts im Mehrgeräte-Betrieb, egal
/// welchen Typs: eigener [ProteusLink]-Kanal, Verbindungsverwaltung
/// (Backoff, OS-autoConnect, Verdacht auf veraltete Kopplung), Log und
/// RSSI. Was das Gerät sagt und kann, ergänzt die Unterklasse des
/// jeweiligen Gerätetyps über [onLinkUp], [onLinkDown] und den eigenen
/// Empfangsweg ihres Links. UI-Seiten hören per [addListener] auf
/// Änderungen.
abstract class DeviceConnection extends ChangeNotifier {
  DeviceConnection(
      {required this.id, required String name, required this.link})
      : displayName = name {
    _connSub = link.connected.listen(_onConnected);
  }

  /// Kennung des Gerätetyps (siehe DeviceType.kind), wird mit gespeichert.
  String get kind;

  /// BLE-Geräteadresse (remoteId) – eindeutiger Schlüssel.
  final String id;

  /// Anzeigename (Bluetooth-Name, z. B. "LevelSense-1A2B3C" oder der
  /// vergebene Gerätename). Wird beim Verbinden aktualisiert.
  String displayName;

  /// Name für Kachel und Dialoge. Gerätetypen, die ihren Namen selbst
  /// speichern, liefern hier den gespeicherten Namen.
  String get tileName => displayName;

  /// true, wenn das Gerät seinen Namen selbst gespeichert und gemeldet hat.
  /// Dann übernimmt die Registry keine Namen aus Advertisements mehr.
  bool get nameFromDevice => false;

  final ProteusLink link;
  BluetoothDevice? device;

  bool connected = false;
  bool connecting = false;
  bool _disposed = false;
  int _generation = 0;

  /// Frühestens dann wieder automatisch verbinden (kurzer Backoff nach einem
  /// fehlgeschlagenen Versuch, damit nicht im Sekundentakt neu verbunden wird).
  DateTime? _retryAfter;
  bool get retryDue =>
      _retryAfter == null || DateTime.now().isAfter(_retryAfter!);

  /// Fehlversuche in Folge. Die Pause bis zum naechsten Anlauf waechst
  /// damit: ein Geraet, das aus ist, soll nicht alle acht Sekunden erneut
  /// die Funkstrecke belegen.
  int _failStreak = 0;
  static const List<int> _backoffSec = [8, 16, 32, 64, 120];

  /// Dieses Geraet dem Betriebssystem ueberlassen, auch wenn in dieser
  /// Sitzung noch keine Verbindung stand: gesetzt fuer Geraete, die beim
  /// Suchlauf nicht in der Luft waren, und nach jedem Fehlversuch. Ein
  /// direkter Versuch auf ein abwesendes Geraet belegt den Initiator des
  /// Controllers bis zum Zeitlimit - und der kann immer nur EINE Verbindung
  /// gleichzeitig anbahnen. Genau daran haengen dann die erreichbaren
  /// Geraete fest. Der OS-autoConnect wartet dagegen, ohne zu blockieren.
  bool preferAuto = false;

  /// Der Nutzer hat die Nachfrage nach der veralteten Kopplung für diese
  /// App-Sitzung weggeklickt. Ein zweites Fenster waere Nerverei.
  bool bondPromptSuppressed = false;

  /// Genug Fehlversuche mit demselben Muster, um den Nutzer zu fragen.
  bool get staleBondSuspect => link.staleBondSuspect;

  /// true, solange ein OS-autoConnect-Auftrag läuft. Das OS verbindet dann
  /// selbstständig – auch nach Abriss (schnelleres Wiederverbinden).
  bool autoPending = false;
  DateTime? _autoSince; // seit wann der Auftrag unverbunden wartet

  /// In dieser App-Sitzung wurde schon mindestens einmal erfolgreich
  /// verbunden. Erst dann wird der OS-autoConnect genutzt (der erste Versuch
  /// läuft direkt, damit ein Verbindungsproblem sofort sichtbar wird).
  bool _proven = false;

  /// autoConnect wartet ungewöhnlich lange -> Auftrag neu aufsetzen.
  ///
  /// Bei einem Geraet, das in dieser Sitzung schon einmal verbunden war,
  /// ist eine Minute Warten verdaechtig. Bei einem, das noch nie da war,
  /// ist es der Normalfall - das ist vermutlich schlicht ausgeschaltet, und
  /// jedes Neuaufsetzen kostet wieder Funkzeit.
  bool get autoStale =>
      autoPending &&
      !connected &&
      _autoSince != null &&
      DateTime.now().difference(_autoSince!) >
          (_proven ? const Duration(seconds: 60) : const Duration(minutes: 5));

  /// Während eines Firmware-Updates ruhen Auto-Reconnect und RSSI-Polling
  /// (der Update-Transfer verwaltet die Verbindung selbst).
  bool dfuRunning = false;

  /// Das Gerät meldet sich aus seinem Bootloader (wartet auf ein Update).
  bool bootloaderMode = false;
  String? bootloaderVersion;

  int? rssi;
  final List<String> log = [];

  // Firmware-Update-Prüfung (vom Gerätetyp gesetzt, siehe setUpdateInfo).
  bool updateChecked = false;
  bool _updateAvailable = false;
  bool get updateAvailable => _updateAvailable &&
      (latestVersion?.contains('-rc.') == true ? FirmwareChannels.preview : FirmwareChannels.stable);
  set updateAvailable(bool value) => _updateAvailable = value;
  String? latestVersion;

  /// Der Anzeigename hat sich geaendert und gehoert dauerhaft gemerkt.
  /// Ohne das steht nach dem naechsten App-Start wieder der alte Name da:
  /// gespeichert wird die Geraeteliste nur von der Registry.
  void Function(DeviceConnection)? onNameChanged;
  void Function()? onReconnectReady;

  StreamSubscription<bool>? _connSub;
  Timer? _rssiTimer;

  /// Verbindet das Gerät (falls nicht schon verbunden).
  ///
  /// Der ERSTE Versuch je App-Sitzung (und jede manuelle Aktion) läuft direkt,
  /// damit ein Verbindungsproblem sofort sichtbar wird. Erst NACH einer
  /// erfolgreichen Verbindung nutzen die folgenden Wiederverbindungen den
  /// OS-autoConnect – das verbindet nach einem Abriss deutlich schneller.
  Future<void> connect({bool manual = false}) async {
    if (_disposed || connected || connecting || dfuRunning) return;
    final generation = ++_generation;
    connecting = true;
    notifyListeners();
    try {
      final d = device ??= BluetoothDevice.fromId(id);
      final auto = !manual && Platform.isAndroid && (_proven || preferAuto);
      await link.connect(d, autoConnect: auto);
      if (generation != _generation) return;
      autoPending = auto;
      if (auto) _autoSince = DateTime.now();
      _retryAfter = null;
      _failStreak = 0;
    } catch (e) {
      if (generation != _generation) return;
      DebugLog.add('Geraet $id: Verbindungsversuch gescheitert: $e');
      final idx =
          _failStreak < _backoffSec.length ? _failStreak : _backoffSec.length - 1;
      _retryAfter = DateTime.now().add(Duration(seconds: _backoffSec[idx]));
      _failStreak++;
      /* Ab jetzt soll das Betriebssystem warten, nicht die App. */
      if (Platform.isAndroid) preferAuto = true;
      rethrow;
    } finally {
      connecting = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> disconnect() {
    _generation++;
    autoPending = false;
    _autoSince = null;
    return link.disconnect();
  }

  /// Verbindungsauftrag frisch aufsetzen (z. B. nach einem OTA, das den
  /// autoConnect gekappt hat, oder wenn er ins Leere läuft). Erst trennen,
  /// damit ein evtl. hängender OS-Auftrag sicher storniert ist.
  void kickReconnect() {
    autoPending = false;
    _autoSince = null;
    final generation = ++_generation;
    link.disconnect().catchError((_) {}).whenComplete(() {
      if (generation == _generation) connect().catchError((_) {});
    });
  }

  /// Nach dem tatsächlichen Verbinden: Androids platformName übernehmen,
  /// solange vom Gerät noch gar kein Name bekannt ist.
  ///
  /// Androids platformName kommt aus dem Cache und haelt nach einem
  /// Umbenennen hartnaeckig den alten Namen fest. Er taugt deshalb nur
  /// fuer ein Geraet, von dem wir noch gar keinen Namen kennen - sonst
  /// ueberschreibt er bei jedem Verbinden den richtigen, und im getrennten
  /// Zustand bleibt der alte stehen. Die Wahrheit liefert das Geraet selbst.
  @protected
  void adoptPlatformName() {
    final d = device;
    if (d == null) return;
    final pn = d.platformName;
    if (pn.isNotEmpty && (displayName.isEmpty || displayName == id)) {
      displayName = pn;
      onNameChanged?.call(this);
    }
  }

  void addLog(String msg) {
    if (kDebugMode) {
      // Im Debug-Lauf (flutter run) den kompletten BLE-Verkehr mit
      // Zeitstempel ins Terminal spiegeln - zum Nachvollziehen von
      // Timing-Fragen (z. B. CAL0 -> OK CAL0).
      final t = DateTime.now().toIso8601String().substring(11, 23);
      debugPrint('[BLE $t] [$displayName] $msg');
    }
    log.insert(0, msg);
    if (log.length > 300) log.removeLast();
    notifyListeners();
  }

  /// Nach der Prüfung auf neue Firmware aufgerufen.
  void setUpdateInfo(String? latest, bool available) {
    if (_disposed) return;
    latestVersion = latest;
    updateAvailable = available;
    notifyListeners();
  }

  /// Verbindung steht und ist eingerichtet. Hier fragt der Gerätetyp seine
  /// Grunddaten ab.
  @protected
  void onLinkUp();

  /// Verbindung ist weg. Hier verwirft der Gerätetyp alles, was nur
  /// während einer Verbindung gilt.
  @protected
  void onLinkDown();

  void _onConnected(bool c) {
    connected = c;
    if (c) {
      _proven = true; // erste erfolgreiche Verbindung -> autoConnect jetzt nutzen
      preferAuto = false;
      _failStreak = 0;
      _autoSince = null;
      _startRssi();
      onLinkUp();
    } else {
      if (autoPending) _autoSince = DateTime.now(); // OS verbindet weiter
      _stopRssi();
      rssi = null;
      updateChecked = false;
      updateAvailable = false;
      latestVersion = null;
      bootloaderMode = false;
      bootloaderVersion = null;
      onLinkDown();
    }
    notifyListeners();
  }

  void _startRssi() {
    _rssiTimer?.cancel();
    _readRssi();
    _rssiTimer =
        Timer.periodic(const Duration(seconds: 3), (_) => _readRssi());
  }

  void _stopRssi() {
    _rssiTimer?.cancel();
    _rssiTimer = null;
  }

  Future<void> _readRssi() async {
    final d = device;
    if (d == null || !connected || dfuRunning) return;
    try {
      final generation = _generation;
      final value = await d.readRssi();
      if (_disposed || generation != _generation || !connected || dfuRunning) return;
      rssi = value;
      notifyListeners();
    } catch (_) {/* Verbindung evtl. instabil – ignorieren */}
  }

  @override
  void dispose() {
    _rssiTimer?.cancel();
    _disposed = true;
    _generation++;
    _connSub?.cancel();
    link.dispose();
    super.dispose();
  }
}
