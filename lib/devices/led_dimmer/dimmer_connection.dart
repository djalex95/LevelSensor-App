import 'dart:async';

import '../../core/debug_log.dart';
import '../../core/device_connection.dart';
import '../../core/device_registry.dart';
import '../../core/github_releases.dart';
import '../../ui/dev_mode.dart';
import 'dimmer_ble.dart';
import 'dimmer_firmware.dart';
import 'dimmer_protocol.dart';
import 'dimmer_update.dart';

/// Ergebnis eines Befehls: Status der Antwort, bei Fehlern mit Text.
class DimmerResult {
  const DimmerResult(this.status, [this.error]);

  final int status;

  /// Transportfehler (keine Antwort, getrennt); dann ist [status] -1.
  final Object? error;

  bool get ok => status == DimmerStatus.ok && error == null;

  String get text => error != null ? '$error' : DimmerStatus.text(status);
}

/// LED-Dimmer (4 Kanäle) im Mehrgeräte-Betrieb: Binärprotokoll über
/// [DimmerLink], Kanalzustände, Konfiguration, Name und NMEA 2000.
/// Verbinden, Wiederverbinden, Log und RSSI erbt er von [DeviceConnection].
class DimmerConnection extends DeviceConnection {
  DimmerConnection({required super.id, required super.name})
    : super(link: DimmerLink()) {
    dimmer.onTrace = addLog;
    _evtSub = dimmer.events.listen(_onEvent);
  }

  static const String kindId = 'led-dimmer';

  @override
  String get kind => kindId;

  DimmerLink get dimmer => link as DimmerLink;

  @override
  String get tileName => (deviceName != null && deviceName!.isNotEmpty)
      ? deviceName!
      : displayName;

  @override
  bool get nameFromDevice => deviceName != null && deviceName!.isNotEmpty;

  DimmerInfo? info;
  DimmerDeviceStatus? status;

  /// Letzter bekannter Datensatz je Kanal (bleibt bei Trennung stehen).
  final List<ChannelRecord?> channels = List.filled(dimmerChannels, null);
  final List<ChannelConfig?> configs = List.filled(dimmerChannels, null);
  final List<String> channelNames = List.filled(dimmerChannels, '');

  String? deviceName;
  DimmerN2k? n2k;
  DimmerSecurity? security;

  /// Startverhalten: false = LAST, true = alle bleiben aus.
  bool? startAllOff;
  int? pwmHz;
  int? hwTripMa;

  /// Grunddaten nach dem Verbinden vollständig gelesen.
  bool loaded = false;

  /// Firmware-Releases des Dimmers (.ldimg), für alle Dimmer gemeinsam.
  static const fwRepo = GithubReleases('djalex95', 'LED_DIMMER_FW');
  static List<FirmwareAsset> fwAssets = [];

  /// Laufendes Update (für Abbrechen), sonst null.
  DimmerUpdater? _updater;
  bool get updateRunning => _updater != null;

  int _liveUsers = 0;
  int? _lastEvt;
  StreamSubscription<DimmerMessage>? _evtSub;

  bool has(int cap) => info?.has(cap) ?? false;

  /// Anzeigename eines Kanals: gespeicherter Name oder CH1..CH4.
  String channelLabel(int ch) =>
      channelNames[ch].isNotEmpty ? channelNames[ch] : 'CH${ch + 1}';

  // ---------------------------------------------------------------- Ablauf

  @override
  void onLinkUp() {
    _lastEvt = null;
    _loadAll();
  }

  @override
  void onLinkDown() {
    loaded = false;
    _lastEvt = null;
    security = null;
  }

  Future<void> _loadAll() async {
    if (dfuRunning) return;
    adoptPlatformName();
    addLog('Verbunden mit $displayName');
    try {
      final i = await _get(DimmerOp.getInfo);
      info = i == null ? null : DimmerInfo.parse(i);
      if (info == null) return;
      bootloaderMode = info!.has(DimmerCap.bootloader);
      bootloaderVersion = info!.bootVersion == 0 ? null : info!.bootVersionText;
      notifyListeners();
      if (bootloaderMode) return; // im Bootloader nur GET_INFO und UPDATE

      await refreshChannels();
      await refreshStatus();
      final n = await _get(DimmerOp.getName);
      if (n != null) _setDeviceName(String.fromCharCodes(n));
      if (has(DimmerCap.config)) {
        for (var ch = 0; ch < dimmerChannels; ch++) {
          final c = await _get(DimmerOp.getConfig, DimmerArgs.channel(ch));
          if (c != null) configs[ch] = ChannelConfig.parse(c);
          final cn = await _get(DimmerOp.getChName, DimmerArgs.channel(ch));
          final parsed = cn == null ? null : parseChannelName(cn);
          if (parsed != null && parsed.$1 == ch) channelNames[ch] = parsed.$2;
        }
        final s = await _get(DimmerOp.getStart);
        if (s != null && s.isNotEmpty) startAllOff = s[0] == 1;
        final nk = await _get(DimmerOp.getN2k);
        if (nk != null) n2k = DimmerN2k.parse(nk);
        final p = await _get(DimmerOp.getPwm);
        if (p != null && p.length >= 2) pwmHz = p[0] | (p[1] << 8);
        final t = await _get(DimmerOp.getHwTrip);
        if (t != null && t.length >= 2) hwTripMa = t[0] | (t[1] << 8);
      }
      final sec = await _get(DimmerOp.getSecurity);
      if (sec != null) security = DimmerSecurity.parse(sec);
      loaded = true;
      if (_liveUsers > 0) await _subscribe(1000);
      if (!updateChecked) {
        updateChecked = true;
        _checkFirmwareUpdate();
      }
    } catch (e) {
      addLog('Grunddaten nicht vollständig gelesen: $e');
    }
    notifyListeners();
  }

  /// Liest Daten; null bei Status ungleich OK (z. B. NOT_SUPPORTED).
  Future<List<int>?> _get(int op, [List<int> args = const []]) async {
    final m = await dimmer.request(op, args);
    return m.ok ? m.data : null;
  }

  List<int> get visibleChannels => [
    for (var i = 0; i < dimmerChannels; i++)
      if (channels[i]?.enabled ?? configs[i]?.enabled ?? false) i,
  ];

  void _acceptChannel(ChannelRecord r) {
    final ch = r.channel;
    channels[ch] = r;
    final cfg = configs[ch];
    if (cfg != null &&
        (cfg.enabled != r.enabled || cfg.lowLight != r.lowLight)) {
      configs[ch] = cfg.copyWith(enabled: r.enabled, lowLight: r.lowLight);
    }
  }

  Future<void> refreshChannels() async {
    final d = await _get(DimmerOp.getChannels);
    if (d == null) return;
    for (final r in ChannelRecord.parseAll(d)) {
      if (r.channel < dimmerChannels) _acceptChannel(r);
    }
    notifyListeners();
  }

  Future<void> refreshStatus() async {
    final d = await _get(DimmerOp.getStatus);
    if (d != null) status = DimmerDeviceStatus.parse(d);
    notifyListeners();
  }

  void _setDeviceName(String n) {
    deviceName = n;
    if (n.isNotEmpty && n != displayName) {
      displayName = n;
      onNameChanged?.call(this);
    }
    notifyListeners();
  }

  void _onEvent(DimmerMessage m) {
    // Lücke im Zähler: ein Ereignis ging verloren -> alles neu lesen.
    final expected = _lastEvt == null ? null : (_lastEvt! + 1) & 0xFF;
    _lastEvt = m.seq;
    if (expected != null && m.seq != expected && loaded) {
      refreshChannels().catchError((_) {});
    }
    if (m.op == DimmerOp.evtChannel) {
      final r = ChannelRecord.parse(m.data);
      if (r != null && r.channel < dimmerChannels) {
        _acceptChannel(r);
        notifyListeners();
      }
    } else if (m.op == DimmerOp.evtStatus) {
      final s = DimmerDeviceStatus.parse(m.data);
      if (s != null) {
        status = s;
        notifyListeners();
      }
    }
  }

  /// Neuere Firmware im GitHub-Release? Setzt den Hinweis an der Kachel.
  Future<void> _checkFirmwareUpdate() async {
    if (!FirmwareChannels.automatic) return;
    try {
      final fresh = await fwRepo.fetchAssets('.ldimg');
      if (!FirmwareChannels.automatic || !connected) return;
      fwAssets = fresh.where((asset) => asset.enabled).toList();
      final cur = info?.appVersionText;
      final stable = dimmerChoices(
        fwAssets,
        current: cur,
        developer: false,
        hw061: has(DimmerCap.hw061),
      );
      if (cur == null) return;
      if (stable.isEmpty) return setUpdateInfo(null, false);
      final latest = stable.first.version;
      setUpdateInfo(latest, isNewerVersion(latest, cur));
    } catch (_) {
      /* offline, Repo privat o. ä. – still ignorieren */
    }
  }

  /// Grunddaten neu lesen (nach einem Update).
  Future<void> reload() => _loadAll();

  // ------------------------------------------------------------ Update

  /// Spielt [image] per BLE ein. Während des Updates ruhen Auto-Reconnect
  /// und Live-Werte; der Updater verbindet nach ENTER und BOOT selbst neu.
  Future<void> runUpdate(
    LdImage image,
    DeviceRegistry registry,
    void Function(String status, double progress) onProgress,
  ) async {
    if (image.isDebug && !DevMode.on) {
      throw DimmerUpdateError('Debug-Firmware erfordert den Entwicklermodus.');
    }
    final active = registry.dfuActive;
    if (active != null && active != this) {
      throw DimmerUpdateError(
        'Es läuft bereits ein Firmware-Update auf einem anderen Gerät.',
      );
    }
    if (!connected || device == null) {
      throw DimmerUpdateError('Nicht verbunden.');
    }
    final up = DimmerUpdater(
      _BleUpdateTransport(this),
      image,
      onProgress: (st, p) {
        addLog('Update: $st');
        onProgress(st, p);
      },
    );
    _updater = up;
    dfuRunning = true;
    registry.dfuActive = this;
    notifyListeners();
    DebugLog.add('Dimmer-Update ${image.versionText} auf $id gestartet');
    try {
      await up.run();
      DebugLog.add('Dimmer-Update ${image.versionText} erfolgreich');
      updateAvailable = false;
    } catch (e) {
      DebugLog.add('Dimmer-Update abgebrochen: $e');
      rethrow;
    } finally {
      _updater = null;
      dfuRunning = false;
      registry.dfuActive = null;
      notifyListeners();
      if (connected) {
        reload().catchError((_) {});
      } else {
        connect(manual: true).catchError((_) {});
      }
    }
  }

  /// Bricht ein laufendes Update vor dem nächsten Block ab.
  void cancelUpdate() => _updater?.cancel();

  // ---------------------------------------------------------- Live-Werte

  /// Eine Seite mit Stromwerten ist sichtbar (true) bzw. wieder zu (false).
  /// Solange mindestens eine offen ist, schickt der Dimmer jede Sekunde die
  /// Kanaldaten mit Strom.
  void setLive(bool on) {
    _liveUsers += on ? 1 : -1;
    if (_liveUsers < 0) _liveUsers = 0;
    if (!connected || !loaded) return; // _loadAll abonniert selbst
    if (on && _liveUsers == 1) {
      _subscribe(1000).catchError((_) {});
    } else if (!on && _liveUsers == 0) {
      _subscribe(0).catchError((_) {});
    }
  }

  Future<void> _subscribe(int ms) =>
      dimmer.request(DimmerOp.subscribe, DimmerArgs.subscribe(ms));

  // -------------------------------------------------------------- Befehle

  Future<DimmerResult> _cmd(
    int op,
    List<int> args, {
    bool repeatable = true,
    void Function(DimmerMessage m)? onReply,
  }) async {
    try {
      final m = await dimmer.request(op, args, repeatable);
      onReply?.call(m);
      if (!m.ok) {
        addLog(
          'Befehl 0x${op.toRadixString(16)}: ${DimmerStatus.text(m.status)}',
        );
      }
      return DimmerResult(m.status);
    } catch (e) {
      return DimmerResult(-1, e);
    }
  }

  void _takeChannel(DimmerMessage m) {
    final r = ChannelRecord.parse(m.data);
    if (r != null && r.channel < dimmerChannels) {
      _acceptChannel(r);
      notifyListeners();
    }
  }

  /// Schalten/Dimmen. [level] 100..10000, 0 = beim Einschalten LAST.
  Future<DimmerResult> setChannel(int ch, bool on, [int level = 0]) => _cmd(
    DimmerOp.setChannel,
    DimmerArgs.setChannel(ch, on, level),
    onReply: _takeChannel,
  );

  Future<DimmerResult> setAll(bool on, [int level = 0]) =>
      _cmd(DimmerOp.setAll, DimmerArgs.setAll(on, level));

  Future<DimmerResult> resetFault(int ch) async {
    final r = await _cmd(DimmerOp.resetFault, DimmerArgs.channel(ch));
    await refreshChannels().catchError((_) {});
    return r;
  }

  Future<DimmerResult> unlock(int ch) async {
    final r = await _cmd(DimmerOp.unlock, DimmerArgs.channel(ch));
    await refreshChannels().catchError((_) {});
    return r;
  }

  // Reread before writing: newer firmware mirrors the first change across
  // all channels. Older versions require one write per differing channel.
  Future<DimmerResult> setGlobalLowLight(int level) async {
    try {
      for (var ch = 0; ch < dimmerChannels; ch++) {
        final data = await _get(DimmerOp.getConfig, DimmerArgs.channel(ch));
        final cfg = data == null ? null : ChannelConfig.parse(data);
        if (cfg == null || cfg.channel != ch) {
          return DimmerResult(-1, 'Kanal ${ch + 1} nicht lesbar');
        }
        configs[ch] = cfg;
        if (cfg.lowLight != level) {
          final result = await setConfig(cfg.copyWith(lowLight: level));
          if (!result.ok) return result;
          if (configs[ch]?.lowLight != level) {
            return const DimmerResult(-1, 'Low-Light nicht bestätigt');
          }
        }
      }
      return const DimmerResult(0);
    } catch (e) {
      return DimmerResult(-1, e);
    } finally {
      notifyListeners();
    }
  }

  Future<DimmerResult> setConfig(ChannelConfig cfg) async {
    final r = await _cmd(
      DimmerOp.setConfig,
      cfg.encode(),
      onReply: (m) {
        final c = ChannelConfig.parse(m.data);
        if (c != null && c.channel < dimmerChannels) configs[c.channel] = c;
      },
    );
    await refreshChannels().catchError((_) {});
    return r;
  }

  Future<DimmerResult> setChannelName(int ch, String name) async {
    final r = await _cmd(DimmerOp.setChName, DimmerArgs.channelName(ch, name));
    if (r.ok) {
      channelNames[ch] = name;
      notifyListeners();
    }
    return r;
  }

  /// Name für BLE und NMEA 2000. Das Modul wirbt erst nach dem Trennen
  /// mit dem neuen Namen.
  Future<DimmerResult> setDeviceName(String name) async {
    final r = await _cmd(DimmerOp.setName, DimmerArgs.name(name));
    if (r.ok) {
      try {
        final n = await _get(DimmerOp.getName);
        _setDeviceName(n != null ? String.fromCharCodes(n) : name);
      } catch (_) {
        _setDeviceName(name);
      }
    }
    return r;
  }

  Future<DimmerResult> setN2k(
    int address,
    int deviceInstance,
    int systemInstance,
  ) async {
    final r = await _cmd(
      DimmerOp.setN2k,
      DimmerArgs.setN2k(address, deviceInstance, systemInstance),
    );
    // Der Address Claim braucht einen Moment; danach neu lesen.
    Future<void>.delayed(const Duration(seconds: 2), refreshN2k);
    return r;
  }

  Future<void> refreshN2k() async {
    if (!connected) return;
    try {
      final nk = await _get(DimmerOp.getN2k);
      if (nk != null) n2k = DimmerN2k.parse(nk);
      notifyListeners();
    } catch (_) {}
  }

  Future<DimmerResult> setStartAllOff(bool allOff) async {
    final r = await _cmd(DimmerOp.setStart, DimmerArgs.start(allOff));
    if (r.ok) {
      startAllOff = allOff;
      notifyListeners();
    }
    return r;
  }

  /// PWM-Frequenz 200..2000 Hz, gilt bis zum nächsten Neustart.
  Future<DimmerResult> setPwm(int hz) async {
    final r = await _cmd(DimmerOp.setPwm, DimmerArgs.pwm(hz));
    if (r.ok) {
      pwmHz = hz;
      notifyListeners();
    }
    return r;
  }

  /// Neue PIN; gilt nach dem Trennen, alle Kopplungen im Modul werden
  /// gelöscht.
  Future<DimmerResult> setPin(String pin) =>
      _cmd(DimmerOp.setPin, DimmerArgs.pin(pin));

  /// Werksreset Stufe 1..3 (A..C). Der Dimmer startet danach neu.
  Future<DimmerResult> factoryReset(int level) => _cmd(
    DimmerOp.factoryReset,
    DimmerArgs.factoryReset(level),
    repeatable: false,
  );

  @override
  void dispose() {
    _evtSub?.cancel();
    super.dispose();
  }
}

/// Update-Transport über den BLE-Kanal des Dimmers.
class _BleUpdateTransport implements DimmerUpdateTransport {
  _BleUpdateTransport(this.c);

  final DimmerConnection c;

  @override
  int? get payload {
    final d = c.device;
    if (d == null) return null;
    return d.mtuNow - 3;
  }

  @override
  Future<DimmerMessage> request(
    int op,
    List<int> args, {
    required bool repeatable,
    required Duration timeout,
  }) => c.dimmer.request(op, args, repeatable, timeout);

  /// Nach dem Neustart des Dimmers (ENTER, BOOT): Das Modul startet neu
  /// und wirbt nach 1–2 s wieder. Bis zu 30 s lang neu verbinden.
  @override
  Future<void> reconnect() async {
    final d = c.device!;
    try {
      await c.dimmer.disconnect();
    } catch (_) {}
    final end = DateTime.now().add(const Duration(seconds: 30));
    Object? last;
    while (DateTime.now().isBefore(end)) {
      try {
        await c.dimmer.connect(d);
        if (c.dimmer.isConnected) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
          return;
        }
      } catch (e) {
        last = e;
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    throw DimmerUpdateError(
      'Der Dimmer ist nach dem Neustart nicht '
      'zurückgekommen ($last).',
    );
  }
}
