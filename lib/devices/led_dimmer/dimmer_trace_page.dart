import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'dimmer_connection.dart';
import 'dimmer_protocol.dart';
import 'dimmer_trace.dart';

class DimmerTracePage extends StatefulWidget {
  const DimmerTracePage({super.key, required this.conn});
  final DimmerConnection conn;
  @override
  State<DimmerTracePage> createState() => _TraceState();
}

class _TraceState extends State<DimmerTracePage> {
  static const sources = [
    'Spannung VIN 1',
    'Spannung VIN 2',
    'Strom Kanal 1',
    'Strom Kanal 2',
    'Strom Kanal 3',
    'Strom Kanal 4',
  ];
  int source = 0;
  bool smooth = true;
  int initialMv = 0;
  int seconds = 10;
  bool pwm = false;
  bool get timed => live || !pwm;
  bool live = false, running = false, cancelled = false;
  String? error;
  List<TracePoint> points = [];
  String get unit => source < 2 ? 'V' : 'A';

  late final trace = DimmerTrace((args, retry) async {
    final c = widget.conn;
    if (!c.connected ||
        !c.loaded ||
        c.updateRunning ||
        !c.has(DimmerCap.trace)) {
      throw StateError('Dimmer nicht bereit');
    }
    final m = await c.dimmer.request(DimmerOp.trace, args, retry);
    if (!m.ok) throw StateError(DimmerStatus.text(m.status));
    return m.data;
  });

  bool get stopped => !mounted || cancelled;

  Future<void> start() async {
    setState(() {
      running = true;
      cancelled = false;
      points = [];
      error = null;
    });
    int? session;
    try {
      final id = await trace.start(source, timed);
      session = id;
      if (!timed) {
        final data = await trace.capture(id, () => stopped);
        if (!stopped) setState(() => points = data);
      } else {
        final window = TraceWindow(seconds, rolling: live);
        final clock = Stopwatch()..start();
        while (!stopped) {
          // One request at a time. BLE transfer time counts towards the period.
          final wait = 50000 - clock.elapsedMicroseconds;
          if (wait > 0) {
            await Future<void>.delayed(Duration(microseconds: wait));
          }
          if (stopped) break;
          clock.reset();
          final sample = await trace.read(id);
          if (stopped) break;
          if (window.points.isEmpty) initialMv = sample.low;
          final more = window.add(sample);
          setState(() => points = List.of(window.points));
          if (!more) break;
        }
      }
    } catch (e) {
      if (!stopped) setState(() => error = 'Messung unterbrochen – $e');
    } finally {
      if (session != null && widget.conn.connected) {
        try {
          await trace.stop(session);
        } catch (_) {
          // The device expires unattended live sessions automatically.
        }
      }
      if (mounted) setState(() => running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hw061 = widget.conn.has(DimmerCap.hw061);
    final lo = points.isEmpty ? 0 : points.map((p) => p.low).reduce(math.min);
    final hi = points.isEmpty ? 0 : points.map((p) => p.high).reduce(math.max);
    final span = points.isEmpty ? 0 : points.last.us - points.first.us;
    return Scaffold(
      appBar: AppBar(title: const Text('Messung')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButton<int>(
            isExpanded: true,
            value:
                source < 2 || widget.conn.visibleChannels.contains(source - 2)
                ? source
                : null,
            items: [
              for (int i = 0; i < (hw061 ? sources.length : 2); i++)
                if (i < 2 || widget.conn.visibleChannels.contains(i - 2))
                  DropdownMenuItem(value: i, child: Text(sources[i])),
            ],
            onChanged: running
                ? null
                : (i) => setState(() {
                    source = i!;
                    points = [];
                    error = null;
                  }),
          ),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Einzelaufnahme')),
              ButtonSegment(value: true, label: Text('Live')),
            ],
            selected: {live},
            onSelectionChanged: running
                ? null
                : (s) => setState(() {
                    live = s.first;
                    points = [];
                    error = null;
                  }),
          ),
          const SizedBox(height: 12),
          Text('Zeitfenster', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final n in [10, 30, 60, if (!live) 0])
                ChoiceChip(
                  label: Text(n == 0 ? '1 PWM-Periode' : '$n s'),
                  selected: n == 0 ? !timed : timed && seconds == n,
                  onSelected: running
                      ? null
                      : (selected) {
                          if (!selected) return;
                          setState(() {
                            pwm = n == 0;
                            if (n != 0) seconds = n;
                            points = [];
                            error = null;
                          });
                        },
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            timed
                ? source < 2
                      ? smooth
                            ? 'Spannungstrend · geglättete Intervallminima'
                            : 'Tiefste Spannung je Intervall'
                      : 'Spitzenstrom je Intervall'
                : 'Eine PWM-Periode · Zeit in µs',
            style: theme.textTheme.titleSmall,
          ),
          if (timed && source < 2)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Kurve glätten'),
              subtitle: Text(
                smooth
                    ? 'Punkt am Tiefstwert · Min. und Max. ungefiltert'
                    : 'Ungefilterte Werte mit automatischer Skalierung',
              ),
              value: smooth,
              onChanged: (v) => setState(() => smooth = v),
            ),
          if (timed)
            Text(
              live
                  ? 'Nach $seconds s läuft die Kurve nach links weiter.'
                  : 'Die Aufnahme stoppt nach $seconds s.',
            ),
          const SizedBox(height: 8),
          SizedBox(
            height: 245,
            child: points.isEmpty
                ? Center(
                    child: running
                        ? const CircularProgressIndicator()
                        : const Text('Noch keine Messwerte'),
                  )
                : CustomPaint(
                    painter: _Plot(
                      points,
                      timed ? seconds : 0,
                      source >= 2,
                      unit,
                      theme.colorScheme,
                      timed && source < 2 && smooth ? initialMv : null,
                    ),
                  ),
          ),
          if (points.isNotEmpty) ...[
            Text(
              'Min. ${_value(lo)} $unit    Max. ${_value(hi)} $unit',
              style: theme.textTheme.titleMedium,
            ),
            if (span > 0)
              Text(
                timed
                    ? '${_number((points.length - 1) * 1000000 / span, 1)} Abfragen/s · ${points.length} Punkte'
                    : '${points.length} Punkte · ${_number((points.length - 1) * 1000 / span, 1)} kS/s im Mittel',
              ),
          ],
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: running
                ? (cancelled ? null : () => setState(() => cancelled = true))
                : start,
            icon: Icon(running ? Icons.stop : Icons.play_arrow),
            label: Text(
              running
                  ? 'Stopp'
                  : live
                  ? 'Live starten'
                  : 'Aufnehmen',
            ),
          ),
          if (error != null)
            Text(error!, style: TextStyle(color: theme.colorScheme.error)),
          const SizedBox(height: 12),
          Text(
            timed
                ? hw061
                      ? 'Messfenster etwa alle 10 ms. Dazwischen können Einbrüche fehlen. Bei ausgeschalteten Ausgängen nur ein Scan pro Fenster.'
                      : 'Messfenster je nach PWM etwa alle 10–60 ms. Dazwischen können Einbrüche fehlen.'
                : 'Aufnahme im nächsten Messfenster. Kurze Einbrüche außerhalb der Aufnahme bleiben unsichtbar.',
          ),
          if (source >= 2 && !timed)
            const Text('Momentanstrom inklusive PWM-Pausen.'),
        ],
      ),
    );
  }
}

String _number(num v, int digits) =>
    v.toStringAsFixed(digits).replaceAll('.', ',');
String _value(num v) => _number(v / 1000, 3);

class _Plot extends CustomPainter {
  _Plot(
    this.points,
    this.seconds,
    this.current,
    this.unit,
    this.colors,
    this.initialMv,
  );
  final int? initialMv;
  final List<TracePoint> points;
  final int seconds;
  bool get timed => seconds > 0;
  final bool current;
  final String unit;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Rect.fromLTRB(54, 14, size.width - 24, size.height - 32);
    final anchor = initialMv;
    int value(TracePoint p) =>
        anchor == null ? p.plotValue(current: current) : p.trendMv ?? p.low;
    final lo = points.map(value).reduce(math.min);
    final hi = points.map(value).reduce(math.max);
    final pad = math.max(10, (hi - lo) * 0.08);
    final minimum = points.reduce((a, b) => a.low <= b.low ? a : b);
    final bounds = anchor == null
        ? null
        : voltageBounds(
            anchor,
            math.min(lo, minimum.low),
            math.max(hi, points.map((p) => p.high).reduce(math.max)),
          );
    final num bottom = bounds?.$1 ?? math.max<num>(0, lo - pad);
    final top = bounds?.$2 ?? hi + pad;
    final span = timed
        ? seconds * 1000000
        : math.max(1, points.last.us - points.first.us);
    final origin = timed ? math.max(0, points.last.us - span) : points.first.us;
    double x(TracePoint p) => area.left + area.width * (p.us - origin) / span;
    double y(int v) =>
        area.bottom - area.height * (v - bottom) / (top - bottom);
    void label(String s, double x, double y) {
      final t = TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(fontSize: 11, color: colors.onSurface),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      t.paint(
        canvas,
        Offset(
          (x - t.width / 2).clamp(0.0, math.max(0.0, size.width - t.width)),
          y - t.height / 2,
        ),
      );
      t.dispose();
    }

    final grid = Paint()..color = colors.outlineVariant;
    for (int i = 0; i <= 4; i++) {
      final yy = area.bottom - i * area.height / 4;
      canvas.drawLine(Offset(area.left, yy), Offset(area.right, yy), grid);
      label(_value(bottom + (top - bottom) * i / 4), 22, yy);
      if (timed || points.length > 1) {
        final xx = area.left + i * area.width / 4;
        canvas.drawLine(Offset(xx, area.top), Offset(xx, area.bottom), grid);
        label(
          timed
              ? '${_number((origin + i * span / 4) / 1000000, 1)} s'
              : '${(i * span / 4).round()}',
          xx,
          area.bottom + 16,
        );
      }
    }
    label(unit, 22, 1);
    final line = Paint()
      ..strokeWidth = 1.8
      ..color = colors.primary
      ..strokeCap = StrokeCap.round;
    TracePoint? prev;
    for (final p in points) {
      if (prev != null && (!timed || p.us - prev.us < 500000)) {
        canvas.drawLine(
          Offset(x(prev), y(value(prev))),
          Offset(x(p), y(value(p))),
          line,
        );
      } else if (timed) {
        canvas.drawCircle(Offset(x(p), y(value(p))), 1.5, line);
      }
      prev = p;
    }
    if (anchor != null) {
      canvas.drawCircle(
        Offset(x(minimum), y(minimum.low)),
        3.5,
        Paint()..color = colors.error,
      );
    }
    final marked = timed
        ? points.last
        : points.firstWhere((p) => value(p) == lo);
    canvas.drawCircle(
      Offset(x(marked), y(value(marked))),
      3.5,
      Paint()..color = timed ? colors.primary : colors.error,
    );
  }

  @override
  bool shouldRepaint(_Plot old) =>
      old.points != points ||
      old.colors != colors ||
      old.initialMv != initialMv;
}
