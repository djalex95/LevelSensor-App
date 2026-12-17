import 'package:material_ui/material_ui.dart';

/// Ampelfarbe für einen Füllstand in %.
Color levelColor(double v) {
  if (v < 20) return const Color(0xFFE53935);
  if (v < 50) return const Color(0xFFFB8C00);
  return const Color(0xFF43A047);
}

/// Zeichnet die Korrekturlinie: X = Füllhöhe %, Y = Volumen %.
/// Graue Diagonale = linear (ohne Korrektur), farbige Linie = aktuelle Kennlinie.
class LinChartPainter extends CustomPainter {
  final List<int> pts; // 11 Werte (0..100)
  final Color color;
  LinChartPainter(this.pts, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 10.0;
    final rect = Rect.fromLTRB(pad, pad, size.width - pad, size.height - pad);

    Offset at(double hx, double vy) => Offset(
          rect.left + rect.width * hx / 100,
          rect.bottom - rect.height * vy / 100,
        );

    // Gitter (25 %)
    final grid = Paint()
      ..color = const Color(0x22000000)
      ..strokeWidth = 0.5;
    for (var g = 0; g <= 4; g++) {
      final x = rect.left + rect.width * g / 4;
      final y = rect.bottom - rect.height * g / 4;
      canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), grid);
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), grid);
    }
    // Rahmen / Achsen
    final axis = Paint()
      ..color = const Color(0xFF9E9E9E)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    canvas.drawRect(rect, axis);

    // Lineare Vergleichslinie (gestrichelt grau)
    final ref = Paint()
      ..color = const Color(0xFFBDBDBD)
      ..strokeWidth = 1;
    _dash(canvas, at(0, 0), at(100, 100), ref);

    // Kennlinie
    final line = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    for (var i = 0; i < pts.length; i++) {
      final o = at(i * 10.0, pts[i].toDouble());
      i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(path, line);
    final dot = Paint()..color = color;
    for (var i = 0; i < pts.length; i++) {
      canvas.drawCircle(at(i * 10.0, pts[i].toDouble()), 2.5, dot);
    }
  }

  void _dash(Canvas c, Offset a, Offset b, Paint p,
      {double dash = 5, double gap = 3}) {
    final total = (b - a).distance;
    if (total == 0) return;
    final dir = (b - a) / total;
    var d = 0.0;
    while (d < total) {
      final e = (d + dash) < total ? d + dash : total;
      c.drawLine(a + dir * d, a + dir * e, p);
      d += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant LinChartPainter old) =>
      old.pts != pts || old.color != color;
}

/// Kleines Wassertank-Symbol (Behälter mit Wasserlinie), gezeichnet statt Icon.
class TankGlyph extends StatelessWidget {
  final double size;
  final Color color;
  const TankGlyph({super.key, this.size = 22, required this.color});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(size: Size(size, size), painter: _TankPainter(color));
  }
}

class _TankPainter extends CustomPainter {
  final Color color;
  _TankPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final body = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.18, h * 0.10, w * 0.64, h * 0.80),
      Radius.circular(w * 0.14),
    );

    // Wasserfüllung (untere ~55 %) mit Welle, in den Tank geclippt
    canvas.save();
    canvas.clipRRect(body);
    final waterTop = h * 0.45;
    final water = Path()
      ..moveTo(0, waterTop)
      ..cubicTo(w * 0.30, waterTop - h * 0.07, w * 0.55, waterTop + h * 0.07,
          w * 0.75, waterTop)
      ..cubicTo(w * 0.85, waterTop - h * 0.04, w * 0.95, waterTop + h * 0.02, w,
          waterTop)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(water, Paint()..color = color.withValues(alpha: 0.35));
    canvas.restore();

    // Tank-Umriss
    canvas.drawRRect(
      body,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * 0.08
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _TankPainter oldDelegate) =>
      oldDelegate.color != color;
}
