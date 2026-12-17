import 'package:material_ui/material_ui.dart';

/// RSSI -> Anzahl leuchtender Balken (0..5).
int signalLit(int? rssi) {
  if (rssi == null) return 0;
  if (rssi >= -55) return 5;
  if (rssi >= -65) return 4;
  if (rssi >= -75) return 3;
  if (rssi >= -85) return 2;
  return 1;
}

/// Farbe der Balken: grün ab 4, orange ab 2, sonst rot.
Color signalColor(int lit) => lit >= 4
    ? const Color(0xFF43A047)
    : lit >= 2
        ? const Color(0xFFFB8C00)
        : const Color(0xFFE53935);

/// Empfangs-Anzeige: 5 Balken, davon [lit] gefüllt (leere sichtbar grau).
class SignalBars extends StatelessWidget {
  final int lit; // 0..5
  final Color color;
  static const double height = 16;
  const SignalBars({super.key, required this.lit, required this.color});

  @override
  Widget build(BuildContext context) {
    const empty = Color(0x33888888);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: List.generate(5, (i) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: Container(
            width: 4,
            height: height * (0.4 + 0.15 * i),
            decoration: BoxDecoration(
              color: i < lit ? color : empty,
              borderRadius: BorderRadius.circular(1.5),
            ),
          ),
        );
      }),
    );
  }
}
