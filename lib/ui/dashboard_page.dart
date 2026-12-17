import '../devices/probe.dart';
import 'dart:async';
import 'dart:io' show File, Platform;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/build_config.dart';
import '../core/device_connection.dart';
import '../core/device_registry.dart';
import '../core/github_releases.dart';
import '../devices/device_types.dart';
import '../devices/level_sensor/sensor_connection.dart';
import 'camper/camper_view.dart';
import 'conn_log_dialog.dart';
import 'dev_mode.dart';
import 'widgets/signal_bars.dart';

// ======================================================================
// Dashboard: eine Kachel je bekanntem Sensor, alle gleichzeitig verbunden
// ======================================================================

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage>
    with WidgetsBindingObserver {
  final DeviceRegistry _registry = DeviceRegistry(deviceTypes);
  String? _appVersion;

  /// Zweite Ansicht: Camper als 3D-Modell statt Kachelliste. Die Wahl
  /// bleibt gespeichert.
  bool _camperView = false;
  static const _viewPrefsKey = 'dashboard_view';

  // Nach diesem Hintergrund-Verzug werden die Sensoren freigegeben, damit ein
  // im Hintergrund liegendes Handy den Sensor nicht dauerhaft belegt.
  static const _bgReleaseDelay = Duration(seconds: 15);
  Timer? _bgTimer;

  // Siebenmal auf die Versionszeile tippen schaltet den Entwicklermodus
  // frei. Der Zaehler faellt nach zwei Sekunden Pause zurueck, damit ein
  // versehentliches Antippen nichts anhaeuft.
  int _verTaps = 0;
  Timer? _verTapTimer;

  /// Es steht schon eine Nachfrage zur Kopplung offen.
  bool _bondDialogOpen = false;

  // App-eigene Updates (APK) aus dem App-Repo. Nur im GitHub-Build,
  // siehe BuildConfig.selfUpdate.
  static const _appRepo = GithubAppUpdate('djalex95', 'LevelSensor-App');
  static const MethodChannel _installerChannel = MethodChannel('app/installer');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _registry.addListener(_onChange);
    _init();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        // Wieder im Vordergrund: geplante Freigabe abbrechen und – falls die
        // Sensoren im Hintergrund schon freigegeben wurden – sofort wieder
        // verbinden.
        _bgTimer?.cancel();
        _bgTimer = null;
        _registry.resume();
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        // In den Hintergrund geschoben: nicht sofort trennen (kurzes Wegtippen
        // soll die Verbindung nicht kosten), sondern erst nach kurzer Zeit die
        // Sensoren freigeben – so blockiert dieses Handy den nur einzeln
        // koppelbaren Sensor nicht für andere.
        _bgTimer ??= Timer(_bgReleaseDelay, () {
          _bgTimer = null;
          _registry.suspend();
        });
        break;
      case AppLifecycleState.detached:
        // App wird beendet: sofort alle Verbindungen freigeben.
        _bgTimer?.cancel();
        _bgTimer = null;
        _registry.disconnectAll();
        break;
    }
  }

  void _onChange() {
    if (mounted) setState(() {});
    _maybeAskStaleBond();
  }

  /// Fragt nach, wenn ein Sensor mehrfach hintereinander am selben Muster
  /// gescheitert ist: Funkverbindung stand, Einrichtung nicht. Das deutet
  /// auf eine Kopplung, die nur noch das Handy kennt.
  ///
  /// Frueher hat die App den Systembond in dieser Lage still geloescht.
  /// Das Loeschen ist die richtige Reparatur, aber nichts, was hinter dem
  /// Ruecken des Nutzers passieren sollte - danach fragt der Sensor wieder
  /// nach der PIN, und wer nicht weiss warum, haelt das fuer einen Fehler.
  Future<void> _maybeAskStaleBond() async {
    if (_bondDialogOpen || !mounted) return;
    DeviceConnection? target;
    for (final c in _registry.devices) {
      if (c.staleBondSuspect && !c.bondPromptSuppressed && !c.connected) {
        target = c;
        break;
      }
    }
    if (target == null) return;
    final c = target;
    _bondDialogOpen = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Kopplung erneuern?'),
        content: Text(
            'Die Verbindung zu „${c.tileName}“ scheitert wiederholt, '
            'obwohl das Gerät in Reichweite ist. Meist passt dann die auf '
            'diesem Handy gespeicherte Kopplung nicht mehr zum Gerät – '
            'etwa nach einem Werksreset oder einem PIN-Wechsel.\n\n'
            'Beim Erneuern wird die gespeicherte Kopplung entfernt. Der '
            'Gerät fragt danach wieder nach der PIN.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Später')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Kopplung erneuern')),
        ],
      ),
    );
    _bondDialogOpen = false;
    if (!mounted) return;
    if (ok != true) {
      c.bondPromptSuppressed = true;
      return;
    }
    final gone = await c.link.forgetBond();
    if (!mounted) return;
    if (!gone) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Die Kopplung liess sich nicht entfernen. Auf iOS '
              'geht das nur in den Bluetooth-Einstellungen.')));
      c.bondPromptSuppressed = true;
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Kopplung entfernt – das Gerät fragt jetzt die PIN ab.')));
    c.connect(manual: true).catchError((_) {});
  }

  Future<void> _loadViewMode() async {
    final prefs = await SharedPreferences.getInstance();
    final camper = prefs.getString(_viewPrefsKey) == 'camper';
    if (mounted && camper != _camperView) {
      setState(() => _camperView = camper);
    }
  }

  Future<void> _setViewMode(bool camper) async {
    setState(() => _camperView = camper);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_viewPrefsKey, camper ? 'camper' : 'list');
  }

  void _openDevice(DeviceConnection c) {
    final type = _registry.typeOf(c.kind);
    Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => type.buildPage(c, _registry)));
  }

  Future<void> _init() async {
    _loadViewMode();
    final granted = await _requestPermissions();
    _loadAppVersion();
    if (BuildConfig.selfUpdate) {
      _checkAppUpdate(); // unabhängig von den Sensorverbindungen, parallel
    }
    await _registry.load();
    if (mounted && granted) _registry.start(); // alle bekannten Sensoren verbinden + Auto-Reconnect
  }

  @override
  void dispose() {
    _bgTimer?.cancel();
    _verTapTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _registry.removeListener(_onChange);
    _registry.dispose();
    super.dispose();
  }

  void _versionTapped() {
    if (DevMode.on) return;
    _verTapTimer?.cancel();
    _verTapTimer = Timer(const Duration(seconds: 2), () => _verTaps = 0);
    _verTaps++;
    final left = DevMode.tapsNeeded - _verTaps;
    if (left > 0) {
      // Erst ab der Haelfte einen Hinweis geben, sonst stolpert jeder
      // Kunde beim ersten Fehltipper darueber.
      if (_verTaps >= 4) {
        _devSnack('Noch $left Mal tippen');
      }
      return;
    }
    _verTaps = 0;
    _verTapTimer?.cancel();
    _verTapTimer = null;
    DevMode.set(true).then((_) {
      if (!mounted) return;
      setState(() {});
      _devSnack('Entwicklermodus eingeschaltet - Konsole, Rohdruck und '
          'Bond-Diagnose sind jetzt sichtbar.');
    });
  }

  void _devSnack(String msg) {
    if (!mounted) return;
    final m = ScaffoldMessenger.of(context);
    m.clearSnackBars();
    m.showSnackBar(SnackBar(
      content: Text(msg),
      duration: const Duration(seconds: 2),
    ));
  }

  Future<bool> _requestPermissions() async {
    if (!Platform.isAndroid) return true;
    final sdk = await const MethodChannel('app/screen').invokeMethod<int>('sdk');
    final required = (sdk ?? 31) >= 31
        ? [Permission.bluetoothScan, Permission.bluetoothConnect]
        : [Permission.locationWhenInUse];
    final result = await required.request();
    if (required.every((p) => result[p]?.isGranted == true)) return true;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text((sdk ?? 31) >= 31 ? 'Bitte Zugriff auf Geräte in der Nähe erlauben.' :
          'Android benötigt die Standortfreigabe zur Bluetooth-Suche.'),
      action: const SnackBarAction(label: 'Einstellungen', onPressed: openAppSettings)));
    }
    return false;
  }

  Future<void> _loadAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() =>
            _appVersion = '${info.version} (Build ${info.buildNumber})');
      }
    } catch (_) {/* z. B. auf nicht unterstützten Plattformen – ignorieren */}
  }

  /// Beim Start prüfen, ob im App-Repo eine neuere App-Version (APK) liegt,
  /// und bei Zustimmung herunterladen + Installer öffnen (nur Android/Sideload).
  ///
  /// Wird nur im GitHub-Build aufgerufen (BuildConfig.selfUpdate); der
  /// Play-Build bekommt seine Updates aus dem Store.
  Future<void> _checkAppUpdate() async {
    if (!Platform.isAndroid) return;
    try {
      final info = await _appRepo.fetchLatest();
      if (info == null || info.apkUrl.isEmpty || !mounted) return;
      final current = (await PackageInfo.fromPlatform()).version;
      if (!isNewerVersion(info.version, current) || !mounted) return;

      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('App-Update verfügbar'),
          content: Text(
              'Version ${info.version} ist verfügbar (installiert: $current).\n\n'
              'Jetzt herunterladen und installieren?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Später')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Aktualisieren')),
          ],
        ),
      );
      if (ok == true) await _downloadAndInstall(info);
    } catch (_) {/* offline o. ä. – still ignorieren */}
  }

  Future<void> _downloadAndInstall(AppUpdateInfo info) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(children: [
          CircularProgressIndicator(),
          SizedBox(width: 16),
          Expanded(child: Text('Lade Update …')),
        ]),
      ),
    );
    try {
      final bytes = await GithubReleases.download(info.apkUrl);
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/app-update.apk');
      await file.writeAsBytes(bytes);
      if (mounted) Navigator.pop(context); // Ladedialog schließen
      await _installerChannel.invokeMethod('install', {'path': file.path});
    } catch (e) {
      if (mounted) Navigator.pop(context);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Update fehlgeschlagen: $e')));
      }
    }
  }

  // ---------------- Sensor suchen / hinzufügen ----------------

  Future<void> _startScan() async {
    if (!await _requestPermissions() || !mounted || _probing) return;
    _registry.start();
    try {
      if (FlutterBluePlus.adapterStateNow == BluetoothAdapterState.off) {
        throw StateError('Bitte Bluetooth einschalten.');
      }
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 8));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Scan-Fehler: $e')));
      }
    }
  }

  void _openScanSheet() {
    _startScan();
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final hint = Theme.of(ctx).hintColor;
        return SafeArea(
          child: SizedBox(
            height: 420,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Row(
                    children: [
                      Text('BLE-Gerät hinzufügen',
                          style: Theme.of(ctx).textTheme.titleMedium),
                      const Spacer(),
                      StreamBuilder<bool>(
                        stream: FlutterBluePlus.isScanning,
                        initialData: true,
                        builder: (_, snap) => snap.data == true
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : TextButton.icon(
                                icon: const Icon(Icons.refresh, size: 18),
                                label: const Text('Erneut suchen'),
                                onPressed: _startScan,
                              ),
                      ),
                    ],
                  ),
                ),
                Padding(padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text('${CanProduct.relay.name} ${CanProduct.relay.board} benötigt ein CAN-Gateway.')),
                const Divider(height: 1),
                Expanded(
                  child: StreamBuilder<List<ScanResult>>(
                    stream: FlutterBluePlus.scanResults,
                    initialData: const [],
                    builder: (_, snap) {
                      final results = (snap.data ?? const <ScanResult>[])
                          .where((r) => r.device.platformName.isNotEmpty)
                          .toList();
                      if (results.isEmpty) {
                        return Center(
                            child: Text('Suche…',
                                style: TextStyle(color: hint)));
                      }
                      return ListView(
                        children: results.map((r) {
                          final known =
                              _registry.byId(r.device.remoteId.str) != null;
                          return ListTile(
                            leading: Icon(_registry.typeForScan(r)?.icon ?? Icons.help_outline),
                            title: Text(r.device.platformName),
                            subtitle: Text(known
                                ? 'bereits in der Liste'
                                : _registry.typeForScan(r)?.label ?? 'Unbekannt · zum Prüfen antippen'),
                            trailing: Text('${r.rssi} dBm'),
                            enabled: !known,
                            onTap: () => _addFromScan(r),
                          );
                        }).toList(),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  bool _probing = false;
  Future<void> _addFromScan(ScanResult r) async {
    if (_probing || _registry.dfuActive != null) return;
    _probing = true;
    Navigator.pop(context);
    try {
      await FlutterBluePlus.stopScan();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Gerät wird geprüft …')));
      final type = await probeDevice(r.device);
      if (!mounted || _registry.dfuActive != null || _registry.byId(r.device.remoteId.str) != null) return;
      final conn = _registry.addDevice(r.device.remoteId.str, r.device.platformName, type);
      await conn.connect(manual: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Geräteprüfung fehlgeschlagen: $e')));
    } finally { _probing = false; }
  }

  // ---------------- Kachel-Menü (langer Druck) ----------------

  void _tileMenu(DeviceConnection c) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(c.connected ? Icons.link_off : Icons.link),
              enabled: c is! SensorConnection || !c.pairingPaused,
              title: Text(c.connected ? 'Trennen' : 'Jetzt verbinden'),
              onTap: () {
                Navigator.pop(ctx);
                if (c.connected) {
                  c.disconnect();
                } else {
                  c.connect(manual: true).catchError((_) {});
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Aus der Liste entfernen'),
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (dctx) => AlertDialog(
                    title: const Text('Gerät entfernen?'),
                    content: Text(
                        '„${c.tileName}" wird aus der Liste entfernt und '
                        'nicht mehr automatisch verbunden. Am Gerät selbst '
                        'ändert sich nichts.'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dctx, false),
                          child: const Text('Abbrechen')),
                      FilledButton(
                          onPressed: () => Navigator.pop(dctx, true),
                          child: const Text('Entfernen')),
                    ],
                  ),
                );
                if (ok == true) await _registry.removeDevice(c);
              },
            ),
          ],
        ),
      ),
    );
  }

  // ---------------- Aufbau ----------------

  @override
  Widget build(BuildContext context) {
    final sensors = _registry.devices;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Campertronic'),
        actions: [
          // Im Entwicklermodus von hier aus erreichbar, weil die
          // Sensorseite bei gestoerter Verbindung zu ist.
          if (DevMode.on)
            IconButton(
              icon: const Icon(Icons.history),
              tooltip: 'Verbindungsprotokoll',
              onPressed: () => showConnLogDialog(context),
            ),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: 'Gerät hinzufügen',
            onPressed: _openScanSheet,
          ),
        ],
        bottom: sensors.isEmpty
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(52),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                          value: false,
                          icon: Icon(Icons.view_agenda_outlined),
                          label: Text('Liste')),
                      ButtonSegment(
                          value: true,
                          icon: Icon(Icons.airport_shuttle_outlined),
                          label: Text('Camper')),
                    ],
                    selected: {_camperView},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) => _setViewMode(v.first),
                  ),
                ),
              ),
      ),
      body: sensors.isEmpty
          ? _emptyHint()
          : _camperView
              ? CamperView(registry: _registry, onOpen: _openDevice)
              : _sensorList(sensors),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 6),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _versionTapped,
            child: Text(
              'App-Version ${_appVersion ?? '–'}'
              '${DevMode.on ? '  ·  Entwicklermodus' : ''}',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Theme.of(context).hintColor, fontSize: 12),
            ),
          ),
        ),
      ),
    );
  }

  Widget _emptyHint() {
    final hint = Theme.of(context).hintColor;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.devices_other, size: 48, color: hint),
            const SizedBox(height: 12),
            Text('Noch kein Gerät eingerichtet',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
                'Füge deine Geräte hinzu – sie werden dann alle '
                'gleichzeitig verbunden und hier angezeigt.',
                textAlign: TextAlign.center, style: TextStyle(color: hint)),
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.bluetooth_searching),
              label: const Text('Nach Geräten suchen'),
              onPressed: _openScanSheet,
            ),
          ],
        ),
      ),
    );
  }

  /// Kacheln lassen sich am Griff rechts oben verschieben; die Reihenfolge
  /// wird gespeichert. Langer Druck auf die Kachel bleibt das Menü.
  Widget _sensorList(List<DeviceConnection> sensors) {
    return ReorderableListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      buildDefaultDragHandles: false,
      itemCount: sensors.length,
      itemBuilder: (_, i) => KeyedSubtree(
        key: ValueKey(sensors[i].id),
        child: _sensorTile(sensors[i], i),
      ),
      onReorderItem: _registry.reorder,
      proxyDecorator: (child, _, __) =>
          Material(color: Colors.transparent, elevation: 6, child: child),
    );
  }

  Widget _sensorTile(DeviceConnection c, int index) {
    final cs = Theme.of(context).colorScheme;
    final hint = Theme.of(context).hintColor;
    final type = _registry.typeOf(c.kind);

    String stateText;
    Color stateColor;
    final restarting = c is SensorConnection && c.pairingPaused;
    if (restarting) {
      stateText = c.pairingHint;
      stateColor = cs.tertiary;
    } else if (c is SensorConnection && c.awaitingPairingStatus && !c.bootloaderMode) {
      stateText = 'Neustart noch nicht bestätigt';
      stateColor = cs.tertiary;
    } else if (c.connected) {
      stateText = c.bootloaderMode ? 'Bootloader-Modus' : 'verbunden';
      stateColor = c.bootloaderMode ? cs.tertiary : const Color(0xFF43A047);
    } else if (c.connecting) {
      stateText = 'verbinde…';
      stateColor = hint;
    } else {
      stateText = 'getrennt – verbinde automatisch neu';
      stateColor = hint;
    }

    final lit = signalLit(c.rssi);
    final sigColor = signalColor(lit);

    Widget dataRow;
    if (c.bootloaderMode) {
      dataRow = Row(
        children: [
          Icon(Icons.system_update_alt, size: 20, color: cs.tertiary),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Wartet auf ein Firmware-Update.',
                style: TextStyle(color: hint, fontSize: 13)),
          ),
        ],
      );
    } else {
      dataRow = type.buildTileBody(context, c);
    }

    return Card(
      color: cs.surfaceContainerHighest,
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openDevice(c),
        onLongPress: () => _tileMenu(c),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Opacity(
            opacity: c.connected || restarting ? 1 : 0.55,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (restarting)
                      SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: stateColor),
                      )
                    else
                      Icon(type.icon,
                          size: 20,
                          color: c.connected ? cs.primary : hint),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(c.tileName,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.w600)),
                          Text(stateText,
                              style:
                                  TextStyle(fontSize: 12, color: stateColor)),
                        ],
                      ),
                    ),
                    if (c.updateAvailable)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Badge(
                          label: Text(c.latestVersion?.contains('-rc.') == true ? 'Testversion' : 'Update'),
                          backgroundColor: c.latestVersion?.contains('-rc.') == true ? Colors.deepOrange : cs.primary,
                        ),
                      ),
                    if (c.connected) SignalBars(lit: lit, color: sigColor),
                    if (_registry.devices.length > 1)
                      ReorderableDragStartListener(
                        index: index,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 10),
                          child: Icon(Icons.drag_handle, color: hint),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                dataRow,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
