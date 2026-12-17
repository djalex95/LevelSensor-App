import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/device_registry.dart';
import '../../ui/widgets/signal_bars.dart';
import 'dimmer_connection.dart';

import 'dimmer_trace_page.dart';
import 'dimmer_protocol.dart';
import 'dimmer_settings_page.dart';

/// Strom in mA als "1,25 A".
String formatAmps(int ma) =>
    '${(ma / 1000).toStringAsFixed(2).replaceAll('.', ',')} A';

/// Spannung in mV als "12,4 V", null bei ungültigem Wert.
String? formatVolts(int mv) => mv == dimmerUnknown
    ? null
    : '${(mv / 1000).toStringAsFixed(1).replaceAll('.', ',')} V';

/// Helligkeit in 0,01 % als ganze Prozent.
int levelPercent(int level) => (level / 100).round();

/// Detailseite eines LED-Dimmers: alle Kanäle schalten und dimmen,
/// Strom, Fehler und Freigabe.
class DimmerPage extends StatefulWidget {
  const DimmerPage({super.key, required this.conn, required this.registry});

  final DimmerConnection conn;
  final DeviceRegistry registry;

  @override
  State<DimmerPage> createState() => _DimmerPageState();
}

class _DimmerPageState extends State<DimmerPage> {
  DimmerConnection get c => widget.conn;

  @override
  void initState() {
    super.initState();
    c.addListener(_onConn);
    c.setLive(true);
  }

  @override
  void dispose() {
    c.setLive(false);
    c.removeListener(_onConn);
    super.dispose();
  }

  void _onConn() {
    if (mounted) setState(() {});
  }

  void _snack(String msg) {
    if (!mounted) return;
    final m = ScaffoldMessenger.of(context);
    m.clearSnackBars();
    m.showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _all(bool on) async {
    final r = await c.setAll(on);
    if (!r.ok) _snack('Nicht alle Kanäle geschaltet: ${r.text}');
  }

  @override
  Widget build(BuildContext context) {
    final ready = c.connected && c.loaded && !c.bootloaderMode;
    final lit = signalLit(c.rssi);
    return Scaffold(
      appBar: AppBar(
        title: Text(c.tileName, overflow: TextOverflow.ellipsis),
        actions: [
          if (ready && !c.updateRunning && c.has(DimmerCap.trace))
            IconButton(
              tooltip: 'Messung',
              icon: const Icon(Icons.show_chart),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => DimmerTracePage(conn: c)),
              ),
            ),
          if (c.connected) ...[
            SignalBars(lit: lit, color: signalColor(lit)),
            const SizedBox(width: 8),
          ],
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Einstellungen',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) =>
                    DimmerSettingsPage(conn: c, registry: widget.registry),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          if (!c.connected)
            _hint(
              Icons.bluetooth_disabled,
              c.connecting ? 'Verbinde…' : 'Getrennt – verbinde automatisch neu. Angezeigt wird der letzte bekannte Stand.',
            ),
          if (c.bootloaderMode)
            _hint(
              Icons.system_update_alt,
              'Der Dimmer ist im Update-Modus (Bootloader ${c.bootloaderVersion ?? '?'}). '
              'Das Update startest du in den Einstellungen (Zahnrad oben).',
            ),
          if (c.updateRunning)
            _hint(Icons.system_update, 'Firmware-Update läuft…'),
          _statusStrip(),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.lightbulb_outline),
                  label: const Text('Alle aus'),
                  onPressed: ready && c.visibleChannels.isNotEmpty
                      ? () => _all(false)
                      : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.tonalIcon(
                  icon: const Icon(Icons.lightbulb),
                  label: const Text('Alle an'),
                  onPressed: ready && c.visibleChannels.isNotEmpty
                      ? () => _all(true)
                      : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (c.visibleChannels.isEmpty && c.channels.every((r) => r != null))
            const Text(
              'Alle Kanäle sind deaktiviert. Aktivierung in den Einstellungen.',
            ),
          for (final ch in c.visibleChannels)
            _ChannelCard(
              key: ValueKey(ch),
              conn: c,
              ch: ch,
              ready: ready,
              onMessage: _snack,
            ),
        ],
      ),
    );
  }

  Widget _hint(IconData icon, String text) {
    final hint = Theme.of(context).hintColor;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(icon, color: hint),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  }

  Widget _statusStrip() {
    final s = c.status;
    final cs = Theme.of(context).colorScheme;
    final hint = Theme.of(context).hintColor;
    final parts = <String>[
      if (s != null && formatVolts(s.vin1Mv) != null)
        'VIN1 ${formatVolts(s.vin1Mv)}',
      if (s != null && formatVolts(s.vin2Mv) != null)
        'VIN2 ${formatVolts(s.vin2Mv)}',
      if (c.info != null) 'FW ${c.info!.appVersionText}',
    ];
    final warnings = <String>[
      if (s != null && s.has(DimmerDeviceStatus.flagFault)) 'Kanalfehler',
      if (s != null && s.has(DimmerDeviceStatus.flagStorageError))
        'Speicherfehler',
      if (s != null && s.has(DimmerDeviceStatus.flagCanError)) 'CAN-Fehler',
      if (s != null && s.has(DimmerDeviceStatus.flagBringupLock))
        'Bring-up-Sperre aktiv',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (parts.isNotEmpty)
          Text(
            parts.join('  ·  '),
            style: TextStyle(color: hint, fontSize: 12),
          ),
        if (warnings.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              warnings.join('  ·  '),
              style: TextStyle(color: cs.error, fontSize: 12),
            ),
          ),
      ],
    );
  }
}

/// Ein Kanal: Schalter, Helligkeit, Strom, Fehler/Freigabe.
class _ChannelCard extends StatefulWidget {
  const _ChannelCard({
    super.key,
    required this.conn,
    required this.ch,
    required this.ready,
    required this.onMessage,
  });

  final DimmerConnection conn;
  final int ch;
  final bool ready;
  final void Function(String) onMessage;

  @override
  State<_ChannelCard> createState() => _ChannelCardState();
}

class _ChannelCardState extends State<_ChannelCard> {
  DimmerConnection get c => widget.conn;
  int get ch => widget.ch;

  /// Reglerwert in %, solange der Nutzer zieht (sonst null = vom Gerät).
  double? _drag;

  /// Zuletzt gewünschte Helligkeit (0,01 %) und ob gerade gesendet wird.
  /// Der Regler schickt höchstens alle 100 ms einen Wert und am Ende den
  /// Endwert (Protokoll 4.5).
  int? _want;
  bool _sending = false;

  Future<void> _pump() async {
    if (_sending) return;
    _sending = true;
    try {
      int? sent;
      while (_want != null && _want != sent) {
        final level = _want!;
        sent = level;
        final r = await c.setChannel(ch, true, level);
        if (!r.ok) {
          _report(r);
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    } finally {
      _sending = false;
    }
  }

  void _report(DimmerResult r) {
    if (r.status == DimmerStatus.locked) {
      widget.onMessage(
        '${c.channelLabel(ch)}: Fehler gelöscht. '
        'Zum Einschalten noch einmal tippen.',
      );
    } else {
      widget.onMessage('${c.channelLabel(ch)}: ${r.text}');
    }
  }

  Future<void> _switch(bool on) async {
    final r = await c.setChannel(ch, on);
    if (!r.ok) _report(r);
  }

  Future<void> _resetFault() async {
    final r = await c.resetFault(ch);
    widget.onMessage(
      r.ok
          ? '${c.channelLabel(ch)}: Fehler quittiert.'
          : '${c.channelLabel(ch)}: ${r.text}',
    );
  }

  Future<void> _unlock() async {
    final r = await c.unlock(ch);
    widget.onMessage(
      r.ok
          ? '${c.channelLabel(ch)} freigegeben (bis zum Neustart).'
          : '${c.channelLabel(ch)}: ${r.text}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hint = Theme.of(context).hintColor;
    final rec = c.channels[ch];
    final cfg = c.configs[ch];
    final ready = widget.ready && rec != null;

    final enabled = rec?.enabled ?? true;
    final onOff = cfg?.onOff ?? false;
    final on = rec?.on ?? false;
    final locked = c.has(DimmerCap.bringupLock) && rec != null && !rec.released;
    final fault = rec?.hasFault ?? false;

    final shownLevel = rec == null ? 0 : (on ? rec.level : rec.last);
    final pct = _drag ?? levelPercent(shownLevel).clamp(1, 100).toDouble();

    String state;
    if (rec == null) {
      state = 'noch keine Daten';
    } else if (!enabled) {
      state = 'deaktiviert';
    } else if (on) {
      state = onOff ? 'an' : 'an · ${levelPercent(rec.level)} %';
    } else {
      state = onOff ? 'aus' : 'aus · zuletzt ${levelPercent(rec.last)} %';
    }

    String? current;
    if (rec != null && c.has(DimmerCap.current)) {
      current = rec.currentValid
          ? 'Ø ${formatAmps(rec.currentMa)} · Spitze ${formatAmps(rec.peakMa)}'
          : 'Strom –';
    }

    return Card(
      color: cs.surfaceContainerHighest,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Opacity(
          opacity: c.connected && enabled ? 1 : 0.55,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    on ? Icons.lightbulb : Icons.lightbulb_outline,
                    color: on ? cs.primary : hint,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.channelLabel(ch),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          state,
                          style: TextStyle(fontSize: 12, color: hint),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: on,
                    onChanged: ready && enabled && !locked ? _switch : null,
                  ),
                ],
              ),
              if (!onOff)
                Slider(
                  value: pct,
                  min: 1,
                  max: 100,
                  divisions: 99,
                  label: '${pct.round()} %',
                  onChanged: ready && enabled && !locked && !fault
                      ? (v) {
                          setState(() => _drag = v);
                          _want = (v.round() * 100).clamp(levelMin, levelMax);
                          _pump();
                        }
                      : null,
                  onChangeEnd: ready && enabled && !locked && !fault
                      ? (v) {
                          _want = (v.round() * 100).clamp(levelMin, levelMax);
                          _pump();
                          setState(() => _drag = null);
                        }
                      : null,
                ),
              if (current != null)
                Padding(
                  padding: const EdgeInsets.only(left: 34, bottom: 2),
                  child: Text(
                    current,
                    style: TextStyle(fontSize: 12, color: hint),
                  ),
                ),
              if (fault)
                Padding(
                  padding: const EdgeInsets.only(left: 34, top: 4),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, size: 18, color: cs.error),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          rec!.faultText,
                          style: TextStyle(color: cs.error, fontSize: 13),
                        ),
                      ),
                      TextButton(
                        onPressed: ready ? _resetFault : null,
                        child: const Text('Quittieren'),
                      ),
                    ],
                  ),
                ),
              if (locked)
                Padding(
                  padding: const EdgeInsets.only(left: 34, top: 4),
                  child: Row(
                    children: [
                      Icon(Icons.lock_outline, size: 18, color: hint),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Text(
                          'Ausgang gesperrt (Bring-up-Sperre)',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                      TextButton(
                        onPressed: ready ? _unlock : null,
                        child: const Text('Freigeben'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
