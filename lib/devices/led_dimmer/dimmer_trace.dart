import 'dart:math' as math;

class TracePoint {
  const TracePoint(this.us, this.low, this.high, {this.trendMv});
  final int? trendMv;
  final int us, low, high;

  // Preserve voltage dips and current peaks. PWM pauses often give 0 mA.
  int plotValue({required bool current}) => current ? high : low;
}

int _word(List<int> d, int i) => d[i] | d[i + 1] << 8;

class DimmerTrace {
  DimmerTrace(this.send);
  final Future<List<int>> Function(List<int> args, bool retry) send;

  Future<int> start(int source, bool live) async {
    final d = await send([live ? 1 : 0, source], false);
    if (d.length != 1) throw const FormatException('Messstart ungültig');
    return d.single;
  }

  Future<List<TracePoint>> capture(int id, bool Function() cancelled) async {
    final points = <TracePoint>[];
    int? total;
    do {
      if (cancelled()) return [];
      final i = points.length;
      final d = await send([2, id, i & 255, i >> 8], true);
      if (d.length < 6 || (d.length - 2) % 4 != 0) {
        throw const FormatException('Messblock unvollständig');
      }
      total ??= _word(d, 0);
      if (total > 512 ||
          total != _word(d, 0) ||
          i + (d.length - 2) ~/ 4 > total) {
        throw const FormatException('Messblock ungültig');
      }
      for (int p = 2; p < d.length; p += 4) {
        final us = _word(d, p), v = _word(d, p + 2);
        if (points.isNotEmpty && us <= points.last.us) {
          throw const FormatException('Zeitstempel ungültig');
        }
        points.add(TracePoint(us, v, v));
      }
    } while (points.length < total);
    if (points.length < 2) throw const FormatException('Zu wenige Messpunkte');
    return points;
  }

  Future<TracePoint> read(int id) async {
    final d = await send([3, id], false);
    if (d.length != 8 || _word(d, 4) > _word(d, 6)) {
      throw const FormatException('Livewerte ungültig');
    }
    return TracePoint(
      (_word(d, 0) + 65536 * _word(d, 2)) * 1000,
      _word(d, 4),
      _word(d, 6),
    );
  }

  Future<void> stop(int id) async {
    await send([4, id], true);
  }
}

/// Device time, relative to the first reading. Preserve real gaps and handle
/// the 32-bit millisecond timer wrapping during a measurement.
class TraceWindow {
  TraceWindow(this.seconds, {required this.rolling});
  final int seconds;
  final bool rolling;
  int get widthUs => seconds * 1000000;
  int? _last;
  double? _trend;
  int elapsed = 0;
  final points = <TracePoint>[];

  bool add(TracePoint sample) {
    final last = _last;
    if (last != null) {
      final delta = (sample.us - last) % (4294967296 * 1000);
      if (delta == 0 || delta > 3000000) {
        throw StateError('Ungültiger Zeitabstand der Messwerte');
      }
      elapsed += delta;
    }
    _last = sample.us;
    if (!rolling && elapsed > widthUs) return false;
    // Keep filter state across scrolling. Reset at the same gaps as the plot.
    final dt = points.isEmpty ? 0 : elapsed - points.last.us;
    final previous = _trend;
    _trend = previous == null || dt >= 500000
        ? sample.low.toDouble()
        : previous + (sample.low - previous) * (1 - math.exp(-dt / 350000));
    points.add(
      TracePoint(elapsed, sample.low, sample.high, trendMv: _trend!.round()),
    );
    while (points.first.us < elapsed - widthUs) {
      points.removeAt(0);
    }
    return rolling || elapsed < widthUs;
  }
}

/// Use a fixed 1 V base range and expand in 250 mV steps for excursions.
(int, int) voltageBounds(int initial, int low, int high) {
  final base = math.max(0, (initial / 250).round() * 250 - 500);
  final bottom = math.max(0, math.min(base, (low ~/ 250) * 250));
  return (bottom, math.max(base + 1000, ((high + 249) ~/ 250) * 250));
}
