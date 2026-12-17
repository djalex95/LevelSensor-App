import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/device_registry.dart';
import '../../core/github_releases.dart';
import '../../core/firmware_policy.dart';
import '../../ui/firmware_channels.dart';
import '../../ui/dev_mode.dart';
import 'dimmer_connection.dart';
import 'dimmer_firmware.dart';
import 'dimmer_page.dart' show formatAmps, formatVolts;
import 'dimmer_protocol.dart';
import 'dimmer_update.dart';

/// Einstellungen eines LED-Dimmers: Name, Kanäle, Startverhalten,
/// NMEA 2000, Sicherheit, Info, Werksreset.
class DimmerSettingsPage extends StatefulWidget {
  const DimmerSettingsPage({
    super.key,
    required this.conn,
    required this.registry,
  });

  final DimmerConnection conn;
  final DeviceRegistry registry;

  @override
  State<DimmerSettingsPage> createState() => _DimmerSettingsPageState();
}

class _DimmerSettingsPageState extends State<DimmerSettingsPage> {
  DimmerConnection get c => widget.conn;

  final _nameCtrl = TextEditingController();
  final _nameFocus = FocusNode();
  String? _nameSeen;

  final List<TextEditingController> _chNameCtrls = List.generate(
    dimmerChannels,
    (_) => TextEditingController(),
  );
  final List<String?> _chNameSeen = List.filled(dimmerChannels, null);

  final _addrCtrl = TextEditingController();
  final _devInstCtrl = TextEditingController();
  final _sysInstCtrl = TextEditingController();
  bool _n2kSeeded = false;

  final _pin1Ctrl = TextEditingController();
  final _pin2Ctrl = TextEditingController();

  /// Reglerwerte während des Ziehens (Kanal -> Wert).
  double? _lowDrag;
  bool _savingLow = false;
  final Map<int, double> _tripDrag = {};
  double? _pwmDrag;

  // Firmware-Update
  List<FirmwareAsset> _fwAssets = [];
  FirmwareAsset? _fwSel;
  bool _fwLoading = false;
  String? _fwError;
  String? _updStatus;
  double _updProgress = 0;
  bool _updDone = false;

  bool get _ready =>
      !_savingLow && c.connected && c.loaded && !c.bootloaderMode;

  @override
  void initState() {
    super.initState();
    c.addListener(_onConn);
    DevMode.enabled.addListener(_onDevMode);
    _refreshOptions();
    _seed();
  }

  @override
  void dispose() {
    DevMode.enabled.removeListener(_onDevMode);
    c.removeListener(_onConn);
    _nameCtrl.dispose();
    _nameFocus.dispose();
    for (final t in _chNameCtrls) {
      t.dispose();
    }
    _addrCtrl.dispose();
    _devInstCtrl.dispose();
    _sysInstCtrl.dispose();
    _pin1Ctrl.dispose();
    _pin2Ctrl.dispose();
    super.dispose();
  }

  String? get _installed => c.bootloaderMode ? null : c.info?.appVersionText;
  void _refreshOptions() {
    _fwAssets = dimmerChoices(
      DimmerConnection.fwAssets,
      current: _installed,
      developer: DevMode.on,
      hw061: c.has(DimmerCap.hw061),
    );
    if (!_fwAssets.contains(_fwSel)) {
      _fwSel = _fwAssets.isEmpty ? null : _fwAssets.first;
    }
  }

  void _onDevMode() {
    setState(() {
      _refreshOptions();
      _fwError = null;
    });
  }

  void _onConn() {
    if (!mounted) return;
    setState(() {
      _refreshOptions();
      _seed();
    });
  }

  /// Felder mit den Werten des Geräts füllen, ohne laufende Eingaben zu
  /// überschreiben.
  void _seed() {
    final n = c.deviceName;
    if (n != null && n != _nameSeen && !_nameFocus.hasFocus) {
      _nameCtrl.text = n;
      _nameSeen = n;
    }
    for (var ch = 0; ch < dimmerChannels; ch++) {
      final cn = c.channelNames[ch];
      if (c.loaded && cn != _chNameSeen[ch]) {
        _chNameCtrls[ch].text = cn;
        _chNameSeen[ch] = cn;
      }
    }
    final nk = c.n2k;
    if (nk != null && !_n2kSeeded) {
      _addrCtrl.text = '${nk.preferred}';
      _devInstCtrl.text = '${nk.deviceInstance}';
      _sysInstCtrl.text = '${nk.systemInstance}';
      _n2kSeeded = true;
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    final m = ScaffoldMessenger.of(context);
    m.clearSnackBars();
    m.showSnackBar(SnackBar(content: Text(msg)));
  }

  void _result(DimmerResult r, String okText) =>
      _snack(r.ok ? okText : 'Fehler: ${r.text}');

  // ----------------------------------------------------------------- Aufbau

  @override
  Widget build(BuildContext context) {
    final hasConfig = c.has(DimmerCap.config);
    return PopScope(
      canPop: !c.updateRunning,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _snack('Bitte warten, bis das Update fertig ist.');
      },
      child: Scaffold(
        appBar: AppBar(title: Text('Einstellungen – ${c.tileName}')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
          children: [
            if (c.has(DimmerCap.update) || c.bootloaderMode || c.updateRunning)
              _section(
                icon: Icons.system_update,
                title: 'Firmware-Update',
                child: _updateBody(),
                initiallyExpanded:
                    c.updateAvailable || c.bootloaderMode || c.updateRunning,
              ),
            if (!_ready)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  c.connected ? 'Daten werden gelesen…' : 'Nicht verbunden – Änderungen sind erst nach dem Verbinden möglich.',
                  style: TextStyle(color: Theme.of(context).hintColor),
                ),
              ),
            _section(
              icon: Icons.badge_outlined,
              title: 'Gerätename',
              child: _nameBody(),
            ),
            if (hasConfig)
              _section(
                icon: Icons.brightness_low,
                title: 'Low-Light für alle Kanäle',
                child: _lowBody(),
              ),
            if (hasConfig)
              for (var ch = 0; ch < dimmerChannels; ch++)
                _section(
                  icon: Icons.tune,
                  title:
                      'Kanal ${c.channelLabel(ch)}'
                      '${c.channelNames[ch].isNotEmpty ? ' (CH${ch + 1})' : ''}',
                  child: _channelBody(ch),
                ),
            if (hasConfig)
              _section(
                icon: Icons.power_settings_new,
                title: 'Verhalten beim Einschalten',
                child: _startBody(),
              ),
            if (hasConfig)
              _section(
                icon: Icons.lan_outlined,
                title: 'NMEA 2000',
                child: _n2kBody(),
              ),
            _section(
              icon: Icons.lock_outline,
              title: 'Sicherheit (Kopplungs-PIN)',
              child: _securityBody(),
            ),
            _section(
              icon: Icons.info_outline,
              title: 'Geräteinfo',
              child: _infoBody(),
            ),
            _section(
              icon: Icons.restart_alt,
              title: 'Werksreset',
              child: _resetBody(),
            ),
            if (DevMode.on)
              _section(
                icon: Icons.article_outlined,
                title: 'Log',
                child: _logBody(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _section({
    required IconData icon,
    required String title,
    required Widget child,
    bool initiallyExpanded = false,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        leading: Icon(icon),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        initiallyExpanded: initiallyExpanded,
        children: [child],
      ),
    );
  }

  Widget _hintText(String t) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(
      t,
      style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12),
    ),
  );

  // -------------------------------------------------------- Firmware-Update

  bool get _canUpdate =>
      c.connected &&
      c.info != null &&
      !c.updateRunning &&
      (c.has(DimmerCap.update) || c.bootloaderMode);

  Widget _updateBody() {
    final i = c.info;
    final running = c.updateRunning;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (i != null)
          Text(
            c.bootloaderMode
                ? 'Der Dimmer ist im Bootloader ${c.bootloaderVersion ?? ''} '
                      'und wartet auf eine Firmware.'
                : 'Installiert: Firmware ${i.appVersionText}, Bootloader '
                      '${i.bootVersion == 0 ? 'keiner' : i.bootVersionText}',
          ),
        if (c.updateAvailable && c.latestVersion != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Neue Firmware ${c.latestVersion} verfügbar.',
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
            ),
          ),
        if (_updStatus != null) ...[
          const SizedBox(height: 10),
          Text(_updStatus!),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: running ? _updProgress : (_updDone ? 1 : null),
          ),
          if (running)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: c.cancelUpdate,
                child: const Text('Abbrechen'),
              ),
            ),
        ],
        if (!running) ...[
          const SizedBox(height: 12),
          FirmwareChannelSettings(
            registry: widget.registry,
            changed: _fwLoading
                ? null
                : () {
                    setState(() {
                      _fwAssets = [];
                      _fwSel = null;
                      _fwError = null;
                    });
                    if (FirmwareChannels.automatic) _loadReleases();
                  },
          ),
          if (_fwAssets.isNotEmpty)
            DropdownButton<FirmwareAsset>(
              isExpanded: true,
              value: _fwSel,
              items: [
                for (final a in _fwAssets)
                  DropdownMenuItem(
                    value: a,
                    child: Text(
                      isRollback(_installed, a.version)
                          ? 'Rollback · ${a.label}'
                          : isDimmerDebugName(a.assetName)
                          ? 'Debug · ${a.label} · UART aktiv'
                          : a.preview
                          ? a.label
                          : 'Release · ${a.label}',
                      style: a.preview
                          ? const TextStyle(color: Colors.deepOrange)
                          : null,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (a) => setState(() => _fwSel = a),
            ),
          if (_fwError != null) _hintText(_fwError!),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: _fwLoading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_download_outlined),
                  label: Text(
                    _fwAssets.isEmpty ? 'Releases laden' : 'Neu laden',
                  ),
                  onPressed: _fwLoading ? null : _loadReleases,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: _canUpdate && _fwSel != null
                      ? _installRelease
                      : null,
                  child: const Text('Installieren'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.folder_open),
            label: const Text('.ldimg-Datei wählen und installieren'),
            onPressed: _canUpdate ? _installFile : null,
          ),
          _hintText(
            'Der Dimmer startet für das Update in den Bootloader '
            'neu, alle Kanäle sind dabei etwa eine Minute aus. Die App '
            'verbindet sich danach selbst neu. Bricht das Update ab, '
            'bleibt der Dimmer im Bootloader und das Update lässt sich '
            'einfach wiederholen.',
          ),
        ],
      ],
    );
  }

  Future<void> _loadReleases() async {
    setState(() {
      _fwLoading = true;
      _fwError = null;
    });
    try {
      final assets = await DimmerConnection.fwRepo.fetchAssets(
        '.ldimg',
        refresh: true,
      );
      if (!mounted) return;
      DimmerConnection.fwAssets = assets;
      _refreshOptions();
      final current = c.info?.appVersionText;
      final latest = dimmerChoices(
        assets,
        current: _installed,
        developer: false,
        hw061: c.has(DimmerCap.hw061),
      ).firstOrNull?.version;
      c.setUpdateInfo(
        latest,
        current != null && latest != null && isNewerVersion(latest, current),
      );
      if (_fwAssets.isEmpty) _fwError = 'Kein passendes Update oder freigegebener Rollback für diese Revision.';
    } catch (e) {
      _fwError =
          'Releases nicht abrufbar ($e). Ist das Firmware-Repository '
          'öffentlich? Sonst die .ldimg-Datei aufs Handy kopieren und '
          'unten wählen.';
    }
    if (mounted) setState(() => _fwLoading = false);
  }

  Future<void> _installRelease() async {
    final a = _fwSel;
    if (a == null ||
        !a.enabled ||
        !_fwAssets.contains(a) ||
        (!DevMode.on && isDimmerDebugName(a.assetName))) {
      return;
    }
    if (!await confirmFirmware(context, a) || !mounted) return;
    setState(() {
      _updStatus = 'Lade ${a.assetName}…';
      _updDone = false;
    });
    try {
      final bytes = await GithubReleases.download(a.url);
      a.verify(bytes);
      await _install(bytes, a.assetName, asset: a);
    } catch (e) {
      if (mounted) setState(() => _updStatus = 'Download fehlgeschlagen: $e');
    }
  }

  Future<void> _installFile() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        withData: true,
        type: FileType.any,
      );
      final f = res?.files.single;
      if (f == null || f.bytes == null) return;
      if (!f.name.toLowerCase().endsWith('.ldimg')) {
        return _snack('Bitte eine .ldimg-Datei wählen (nicht .hex oder .bin).');
      }
      await _install(f.bytes!, f.name);
    } catch (e) {
      _snack('Datei konnte nicht gelesen werden: $e');
    }
  }

  Future<void> _install(
    Uint8List bytes,
    String name, {
    FirmwareAsset? asset,
  }) async {
    LdImage img;
    try {
      img = LdImage.parse(bytes);
    } on DimmerUpdateError catch (e) {
      if (mounted) setState(() => _updStatus = '$name: ${e.message}');
      return;
    }
    if (!mounted) return;
    if (img.hw061 != c.has(DimmerCap.hw061)) {
      setState(
        () => _updStatus = 'Diese Firmware passt nicht zur Platinenrevision.',
      );
      return;
    }
    if (asset != null &&
        (asset.version.split('-rc.').first != img.versionText ||
            isDimmerDebugName(name) != img.isDebug)) {
      return _snack(
        'Version oder Build stimmt nicht mit dem Download überein.',
      );
    }
    if (name.contains('-rc.') && !DevMode.on) {
      return _snack('Testversionen erfordern den Entwicklermodus.');
    }
    final debug = img.isDebug || isDimmerDebugName(name);
    if (debug && !DevMode.on) {
      setState(() => _updStatus = null);
      return _snack('Debug-Firmware erfordert den Entwicklermodus.');
    }
    final cur = c.bootloaderMode ? null : c.info?.appVersionText;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          debug ? 'Debug-Firmware installieren?' : 'Firmware installieren?',
        ),
        content: Text(
          '$name\nVersion ${img.versionText}'
          '${cur != null ? ' (installiert: $cur)' : ''}\n\n'
          "${debug ? 'Dieser Build ist für die Entwicklung bestimmt.\\n\\n' : ''}"
          'Alle Kan\u00e4le sind w\u00e4hrend des Updates aus. Die App in dieser '
          'Zeit bitte im Vordergrund lassen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Installieren'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (ok != true ||
        ((debug || name.contains('-rc.')) && !DevMode.on) ||
        (asset != null &&
            !dimmerChoices(
              DimmerConnection.fwAssets,
              developer: DevMode.on,
              hw061: c.has(DimmerCap.hw061),
              current: _installed,
            ).contains(asset))) {
      setState(() => _updStatus = null);
      return;
    }
    setState(() {
      _updStatus = 'Update startet…';
      _updProgress = 0;
      _updDone = false;
    });
    try {
      await c.runUpdate(img, widget.registry, (st, p) {
        if (mounted) {
          setState(() {
            _updStatus = st;
            _updProgress = p;
          });
        }
      });
      if (mounted) setState(() => _updDone = true);
    } catch (e) {
      if (mounted) setState(() => _updStatus = 'Update fehlgeschlagen: $e');
    }
  }

  // ------------------------------------------------------------ Gerätename

  Widget _nameBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _nameCtrl,
          focusNode: _nameFocus,
          maxLength: 24,
          decoration: const InputDecoration(
            labelText: 'Name (BLE und NMEA 2000)',
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: _ready ? _saveName : null,
            child: const Text('Speichern'),
          ),
        ),
        _hintText(
          '1–24 einfache Zeichen, keine Umlaute. Im NMEA 2000 gilt '
          'der Name sofort, in der Bluetooth-Suche erst nach dem Trennen.',
        ),
      ],
    );
  }

  Future<void> _saveName() async {
    final n = _nameCtrl.text;
    final err = checkDeviceName(n);
    if (err != null) return _snack(err);
    _nameFocus.unfocus();
    _result(await c.setDeviceName(n), 'Name gespeichert.');
  }

  // ----------------------------------------------------------------- Kanal

  Widget _lowBody() {
    if (c.configs.contains(null)) {
      return _hintText('Konfiguration noch nicht gelesen.');
    }
    final levels = c.configs.map((cfg) => cfg!.lowLight).toSet();
    final low = _lowDrag ?? levels.first / 100;
    final ready = _ready;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Helligkeit bei langem Tastendruck aus dem ausgeschalteten Zustand.',
        ),
        if (levels.length > 1)
          _hintText(
            'Bisher unterschiedliche Werte. Vorschlag von Kanal 1. Erst Übernehmen ersetzt alle Werte, auch für deaktivierte Kanäle.',
          ),
        Text('${low.toStringAsFixed(low == low.round() ? 0 : 2)} %'),
        Slider(
          value: low.clamp(1, 100),
          min: 1,
          max: 100,
          divisions: 99,
          onChanged: ready
              ? (v) => setState(() => _lowDrag = v.roundToDouble())
              : null,
        ),
        FilledButton(
          onPressed: ready && (levels.length > 1 || _lowDrag != null)
              ? () async {
                  setState(() => _savingLow = true);
                  final result = await c.setGlobalLowLight((low * 100).round());
                  if (!mounted) return;
                  setState(() {
                    _savingLow = false;
                    if (result.ok) _lowDrag = null;
                  });
                  _result(result, 'Low-Light für alle Kanäle gespeichert.');
                }
              : null,
          child: Text(_savingLow ? 'Speichere…' : 'Für alle übernehmen'),
        ),
      ],
    );
  }

  Widget _channelBody(int ch) {
    final cfg = c.configs[ch];
    if (cfg == null) return _hintText('Konfiguration noch nicht gelesen.');
    final trip = _tripDrag[ch] ?? cfg.tripMa / 1000;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _chNameCtrls[ch],
                decoration: InputDecoration(
                  labelText: 'Kanalname',
                  hintText: 'CH${ch + 1}',
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: _ready ? () => _saveChName(ch) : null,
              child: const Text('Speichern'),
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Kanal aktiviert'),
          subtitle: const Text(
            'Deaktiviert = nicht einschaltbar, für unbelegte Ausgänge',
          ),
          value: cfg.enabled,
          onChanged: _ready ? (v) => _saveCfg(cfg.copyWith(enabled: v)) : null,
        ),
        const SizedBox(height: 4),
        const Text('Funktion'),
        const SizedBox(height: 4),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Dimmen')),
            ButtonSegment(value: true, label: Text('Nur Ein/Aus')),
          ],
          selected: {cfg.onOff},
          onSelectionChanged: _ready
              ? (s) => _saveCfg(cfg.copyWith(onOff: s.first))
              : null,
        ),
        if (!cfg.onOff) ...[
          const SizedBox(height: 12),
          const Text('Dimmkurve'),
          const SizedBox(height: 4),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Augenrichtig (CIE)')),
              ButtonSegment(value: true, label: Text('Linear')),
            ],
            selected: {cfg.linear},
            onSelectionChanged: _ready
                ? (s) => _saveCfg(cfg.copyWith(linear: s.first))
                : null,
          ),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 4),
        Text('Auslösestrom: ${trip.toStringAsFixed(1).replaceAll('.', ',')} A'),
        Slider(
          value: trip.clamp(tripMinMa / 1000, tripMaxMa / 1000),
          min: tripMinMa / 1000,
          max: tripMaxMa / 1000,
          divisions: (tripMaxMa - tripMinMa) ~/ tripStepMa,
          label: '${trip.toStringAsFixed(1).replaceAll('.', ',')} A',
          onChanged: _ready ? (v) => setState(() => _tripDrag[ch] = v) : null,
          onChangeEnd: _ready
              ? (v) {
                  final ma = ((v * 1000) / tripStepMa).round() * tripStepMa;
                  _saveCfg(cfg.copyWith(tripMa: ma))
                      .whenComplete(() => _tripDrag.remove(ch));
                }
              : null,
        ),
        _hintText(
          'Werkswert 5,0 A. Der Kanal schaltet ab, wenn der '
          'Spitzenstrom zweimal nacheinander darüber liegt.',
        ),
      ],
    );
  }

  Future<void> _saveCfg(ChannelConfig cfg) async {
    final r = await c.setConfig(cfg);
    if (!r.ok) _snack('Nicht gespeichert: ${r.text}');
    if (mounted) setState(() {});
  }

  Future<void> _saveChName(int ch) async {
    final n = _chNameCtrls[ch].text.trim();
    final err = checkChannelName(n);
    if (err != null) return _snack(err);
    FocusScope.of(context).unfocus();
    _result(
      await c.setChannelName(ch, n),
      n.isEmpty ? 'Kanalname gelöscht.' : 'Kanalname gespeichert.',
    );
  }

  // ----------------------------------------------------------------- Start

  Widget _startBody() {
    final v = c.startAllOff;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (v == null)
          _hintText('Noch nicht gelesen.')
        else
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Letzter Zustand')),
              ButtonSegment(value: true, label: Text('Alle aus')),
            ],
            selected: {v},
            onSelectionChanged: _ready
                ? (s) async =>
                      _result(await c.setStartAllOff(s.first), 'Gespeichert.')
                : null,
          ),
        _hintText(
          'Gilt für alle Kanäle, wenn die Versorgung eingeschaltet '
          'wird. "Letzter Zustand" schaltet zuvor eingeschaltete Kanäle '
          'mit ihrer letzten Helligkeit wieder ein.',
        ),
      ],
    );
  }

  // ------------------------------------------------------------------ NMEA

  Widget _n2kBody() {
    final nk = c.n2k;
    if (nk == null) return _hintText('Noch nicht gelesen.');
    final digits = [FilteringTextInputFormatter.digitsOnly];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Adresse: ${nk.address == 254 ? 'keine' : nk.address} (${nk.stateText})',
        ),
        Text(
          'NAME: ${nk.name}',
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _addrCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: digits,
                decoration: const InputDecoration(labelText: 'Adresse 0–251'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _devInstCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: digits,
                decoration: const InputDecoration(labelText: 'Geräteinstanz'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _sysInstCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: digits,
                decoration: const InputDecoration(labelText: 'Systeminstanz'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: _ready ? _saveN2k : null,
            child: const Text('Speichern'),
          ),
        ),
        _hintText(
          'Bevorzugte Adresse und Instanzen. Eine Änderung startet '
          'den Address Claim neu.',
        ),
      ],
    );
  }

  Future<void> _saveN2k() async {
    final a = int.tryParse(_addrCtrl.text);
    final d = int.tryParse(_devInstCtrl.text);
    final s = int.tryParse(_sysInstCtrl.text);
    if (a == null || a > 251) return _snack('Adresse 0–251.');
    if (d == null || d > 255) return _snack('Geräteinstanz 0–255.');
    if (s == null || s > 15) return _snack('Systeminstanz 0–15.');
    FocusScope.of(context).unfocus();
    _result(await c.setN2k(a, d, s), 'Gespeichert.');
  }

  // ------------------------------------------------------------ Sicherheit

  Widget _securityBody() {
    final sec = c.security;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (sec != null) ...[
          Text(
            sec.pinRequired
                ? 'Kopplung mit PIN ist eingeschaltet.'
                : 'Kopplung ohne PIN (Entwicklungseinstellung).',
          ),
          if (sec.bonds != 255)
            Text('Gespeicherte Kopplungen im Dimmer: ${sec.bonds}'),
          if (sec.factoryPin)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Die Werks-PIN ist noch aktiv. Bitte ändern.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 8),
        ],
        TextField(
          controller: _pin1Ctrl,
          keyboardType: TextInputType.number,
          obscureText: true,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(labelText: 'Neue PIN (6 Ziffern)'),
        ),
        TextField(
          controller: _pin2Ctrl,
          keyboardType: TextInputType.number,
          obscureText: true,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(labelText: 'PIN wiederholen'),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: _ready ? _savePin : null,
            child: const Text('PIN ändern'),
          ),
        ),
        _hintText(
          'Die neue PIN gilt nach dem Trennen. Der Dimmer löscht dann '
          'alle Kopplungen; danach die Kopplung auch auf dem Handy entfernen '
          'und mit der neuen PIN neu koppeln.',
        ),
      ],
    );
  }

  Future<void> _savePin() async {
    final p = _pin1Ctrl.text;
    final err = checkPin(p);
    if (err != null) return _snack(err);
    if (p != _pin2Ctrl.text) return _snack('Die beiden PINs sind verschieden.');
    FocusScope.of(context).unfocus();
    final r = await c.setPin(p);
    if (r.ok) {
      _pin1Ctrl.clear();
      _pin2Ctrl.clear();
    }
    _result(r, 'PIN gespeichert. Sie gilt nach dem Trennen.');
  }

  // ------------------------------------------------------------------ Info

  Widget _infoBody() {
    final i = c.info;
    final s = c.status;
    final rows = <(String, String)>[
      if (i != null) ...[
        ('Seriennummer', i.serialHex),
        ('Firmware', i.appVersionText),
        ('Bootloader', i.bootVersion == 0 ? 'keiner' : i.bootVersionText),
        ('Protokoll', '${i.protocol}'),
      ],
      if (s != null) ...[
        ('Laufzeit', _uptime(s.uptimeS)),
        ('VIN1', formatVolts(s.vin1Mv) ?? '–'),
        ('VIN2', formatVolts(s.vin2Mv) ?? '–'),
      ],
      if (c.hwTripMa != null) ('HW-Auslösestrom', formatAmps(c.hwTripMa!)),
      if (c.pwmHz != null) ('PWM-Frequenz', '${c.pwmHz} Hz'),
      ('BLE-Adresse', c.id),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                SizedBox(width: 140, child: Text(r.$1)),
                Expanded(child: SelectableText(r.$2)),
              ],
            ),
          ),
        if (DevMode.on && c.pwmHz != null) ...[
          const SizedBox(height: 8),
          Text(
            'PWM-Frequenz einstellen: ${(_pwmDrag ?? c.pwmHz!.toDouble()).round()} Hz '
            '(gilt bis zum Neustart)',
          ),
          Slider(
            value: (_pwmDrag ?? c.pwmHz!.toDouble()).clamp(200, 2000),
            min: 200,
            max: 2000,
            divisions: 18,
            label: '${(_pwmDrag ?? c.pwmHz!.toDouble()).round()} Hz',
            onChanged: _ready ? (v) => setState(() => _pwmDrag = v) : null,
            onChangeEnd: _ready
                ? (v) async {
                    final r = await c.setPwm(v.round());
                    if (!r.ok) _snack('Fehler: ${r.text}');
                    if (mounted) setState(() => _pwmDrag = null);
                  }
                : null,
          ),
        ],
      ],
    );
  }

  String _uptime(int s) {
    final d = s ~/ 86400;
    final h = (s % 86400) ~/ 3600;
    final m = (s % 3600) ~/ 60;
    return d > 0 ? '$d d $h h' : '$h h $m min';
  }

  // ------------------------------------------------------------- Werksreset

  Widget _resetBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _resetButton(
          2,
          'Name, NMEA 2000 und PIN zurücksetzen',
          'Name, Kanalnamen, NMEA-2000-Adresse und Instanzen, PIN und alle '
              'Kopplungen gehen auf Werkszustand. Helligkeiten und '
              'Auslöseströme bleiben.',
        ),
        _resetButton(
          1,
          'Kanaleinstellungen, Name, NMEA 2000 und PIN',
          'Zusätzlich letzte Helligkeit, Ein/Aus, Low-Light und Startverhalten. '
              'Auslöseströme und "Kanal aktiviert" bleiben.',
        ),
        _resetButton(
          3,
          'Alles zurücksetzen',
          'Alle Einstellungen gehen auf Werkszustand, auch Auslöseströme '
              'und "Kanal aktiviert".',
        ),
        _hintText(
          'Der Dimmer startet danach neu, die Verbindung bricht kurz '
          'ab. Danach gilt die Werks-PIN vom Etikett (ohne individuelle PIN 123456). Die Kopplung auf '
          'dem Handy muss dann entfernt und neu angelegt werden.',
        ),
      ],
    );
  }

  Widget _resetButton(int level, String label, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: OutlinedButton(
        onPressed: _ready ? () => _confirmReset(level, label, text) : null,
        child: Text(label, textAlign: TextAlign.center),
      ),
    );
  }

  Future<void> _confirmReset(int level, String label, String text) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$label?'),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Zurücksetzen'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    _result(
      await c.factoryReset(level),
      'Werksreset ausgelöst, der Dimmer startet neu.',
    );
  }

  // ------------------------------------------------------------------- Log

  Widget _logBody() {
    final lines = c.log.take(100).toList();
    return SizedBox(
      height: 300,
      child: ListView.builder(
        itemCount: lines.length,
        itemBuilder: (_, i) => Text(
          lines[i],
          style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
        ),
      ),
    );
  }
}
