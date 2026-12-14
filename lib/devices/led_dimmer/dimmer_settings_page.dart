import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/dev_mode.dart';
import 'dimmer_connection.dart';
import 'dimmer_page.dart' show formatAmps, formatVolts, levelPercent;
import 'dimmer_protocol.dart';

/// Einstellungen eines LED-Dimmers: Name, Kanäle, Startverhalten,
/// NMEA 2000, Sicherheit, Info, Werksreset.
class DimmerSettingsPage extends StatefulWidget {
  const DimmerSettingsPage({super.key, required this.conn});

  final DimmerConnection conn;

  @override
  State<DimmerSettingsPage> createState() => _DimmerSettingsPageState();
}

class _DimmerSettingsPageState extends State<DimmerSettingsPage> {
  DimmerConnection get c => widget.conn;

  final _nameCtrl = TextEditingController();
  final _nameFocus = FocusNode();
  String? _nameSeen;

  final List<TextEditingController> _chNameCtrls =
      List.generate(dimmerChannels, (_) => TextEditingController());
  final List<String?> _chNameSeen = List.filled(dimmerChannels, null);

  final _addrCtrl = TextEditingController();
  final _devInstCtrl = TextEditingController();
  final _sysInstCtrl = TextEditingController();
  bool _n2kSeeded = false;

  final _pin1Ctrl = TextEditingController();
  final _pin2Ctrl = TextEditingController();

  /// Reglerwerte während des Ziehens (Kanal -> Wert).
  final Map<int, double> _lowDrag = {};
  final Map<int, double> _tripDrag = {};
  double? _pwmDrag;

  bool get _ready => c.connected && c.loaded && !c.bootloaderMode;

  @override
  void initState() {
    super.initState();
    c.addListener(_onConn);
    _seed();
  }

  @override
  void dispose() {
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

  void _onConn() {
    if (!mounted) return;
    setState(_seed);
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
    return Scaffold(
      appBar: AppBar(title: Text('Einstellungen – ${c.tileName}')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          if (!_ready)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                  c.connected
                      ? 'Daten werden gelesen…'
                      : 'Nicht verbunden – Änderungen sind erst nach dem Verbinden möglich.',
                  style: TextStyle(color: Theme.of(context).hintColor)),
            ),
          _section(
            icon: Icons.badge_outlined,
            title: 'Gerätename',
            child: _nameBody(),
          ),
          if (hasConfig)
            for (var ch = 0; ch < dimmerChannels; ch++)
              _section(
                icon: Icons.tune,
                title: 'Kanal ${c.channelLabel(ch)}'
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
    );
  }

  Widget _section({
    required IconData icon,
    required String title,
    required Widget child,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        leading: Icon(icon),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [child],
      ),
    );
  }

  Widget _hintText(String t) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(t,
            style:
                TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
      );

  // ------------------------------------------------------------ Gerätename

  Widget _nameBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _nameCtrl,
          focusNode: _nameFocus,
          maxLength: 24,
          decoration: const InputDecoration(labelText: 'Name (BLE und NMEA 2000)'),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: _ready ? _saveName : null,
            child: const Text('Speichern'),
          ),
        ),
        _hintText('1–24 einfache Zeichen, keine Umlaute. Im NMEA 2000 gilt '
            'der Name sofort, in der Bluetooth-Suche erst nach dem Trennen.'),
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

  Widget _channelBody(int ch) {
    final cfg = c.configs[ch];
    if (cfg == null) return _hintText('Konfiguration noch nicht gelesen.');
    final low = _lowDrag[ch] ?? levelPercent(cfg.lowLight).toDouble();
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
                    labelText: 'Kanalname', hintText: 'CH${ch + 1}'),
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
          subtitle: const Text('Deaktiviert = nicht einschaltbar, für unbelegte Ausgänge'),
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
          Text('Low-Light (langer Tastendruck aus AUS): ${low.round()} %'),
          Slider(
            value: low.clamp(1, 100),
            min: 1,
            max: 100,
            divisions: 99,
            label: '${low.round()} %',
            onChanged: _ready ? (v) => setState(() => _lowDrag[ch] = v) : null,
            onChangeEnd: _ready
                ? (v) {
                    _saveCfg(cfg.copyWith(lowLight: v.round() * 100))
                        .whenComplete(() => _lowDrag.remove(ch));
                  }
                : null,
          ),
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
        _hintText('Werkswert 5,0 A. Der Kanal schaltet ab, wenn der '
            'Spitzenstrom zweimal nacheinander darüber liegt.'),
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
    _result(await c.setChannelName(ch, n),
        n.isEmpty ? 'Kanalname gelöscht.' : 'Kanalname gespeichert.');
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
                ? (s) async => _result(
                    await c.setStartAllOff(s.first), 'Gespeichert.')
                : null,
          ),
        _hintText('Gilt für alle Kanäle, wenn die Versorgung eingeschaltet '
            'wird. "Letzter Zustand" schaltet zuvor eingeschaltete Kanäle '
            'mit ihrer letzten Helligkeit wieder ein.'),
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
        Text('Adresse: ${nk.address == 254 ? 'keine' : nk.address} (${nk.stateText})'),
        Text('NAME: ${nk.name}',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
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
                decoration:
                    const InputDecoration(labelText: 'Geräteinstanz'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _sysInstCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: digits,
                decoration:
                    const InputDecoration(labelText: 'Systeminstanz'),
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
        _hintText('Bevorzugte Adresse und Instanzen. Eine Änderung startet '
            'den Address Claim neu.'),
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
          Text(sec.pinRequired
              ? 'Kopplung mit PIN ist eingeschaltet.'
              : 'Kopplung ohne PIN (Entwicklungseinstellung).'),
          if (sec.bonds != 255) Text('Gespeicherte Kopplungen im Dimmer: ${sec.bonds}'),
          if (sec.factoryPin)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Die Werks-PIN 123456 ist noch aktiv. Bitte ändern.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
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
        _hintText('Die neue PIN gilt nach dem Trennen. Der Dimmer löscht dann '
            'alle Kopplungen; danach die Kopplung auch auf dem Handy entfernen '
            'und mit der neuen PIN neu koppeln.'),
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
          Text('PWM-Frequenz einstellen: ${(_pwmDrag ?? c.pwmHz!.toDouble()).round()} Hz '
              '(gilt bis zum Neustart)'),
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
        _resetButton(2, 'Name, NMEA 2000 und PIN zurücksetzen',
            'Name, Kanalnamen, NMEA-2000-Adresse und Instanzen, PIN und alle '
                'Kopplungen gehen auf Werkszustand. Helligkeiten und '
                'Auslöseströme bleiben.'),
        _resetButton(1, 'Kanaleinstellungen, Name, NMEA 2000 und PIN',
            'Zusätzlich letzte Helligkeit, Ein/Aus, Low-Light und Startverhalten. '
                'Auslöseströme und "Kanal aktiviert" bleiben.'),
        _resetButton(3, 'Alles zurücksetzen',
            'Alle Einstellungen gehen auf Werkszustand, auch Auslöseströme '
                'und "Kanal aktiviert".'),
        _hintText('Der Dimmer startet danach neu, die Verbindung bricht kurz '
            'ab. Danach gilt wieder die Werks-PIN 123456; die Kopplung auf '
            'dem Handy muss dann entfernt und neu angelegt werden.'),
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
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Zurücksetzen')),
        ],
      ),
    );
    if (ok != true) return;
    _result(await c.factoryReset(level),
        'Werksreset ausgelöst, der Dimmer startet neu.');
  }

  // ------------------------------------------------------------------- Log

  Widget _logBody() {
    final lines = c.log.take(100).toList();
    return SizedBox(
      height: 300,
      child: ListView.builder(
        itemCount: lines.length,
        itemBuilder: (_, i) => Text(lines[i],
            style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
      ),
    );
  }
}
