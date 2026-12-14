import 'package:flutter/widgets.dart';

import 'device_connection.dart';

/// Zustand einer Markierung in der 3D-Camper-Ansicht. Die Namen sind die
/// CSS-Klassen in assets/camper/camper_view.css.
enum CamperSpotState {
  on('on'),
  off('off'),
  fault('fault'),
  tank('tank-ok'),
  offline('offline'),
  none('none');

  const CamperSpotState(this.css);
  final String css;
}

/// Ein Teil eines Geräts, das im Camper-Modell platziert werden kann: ein
/// Lichtkanal eines Dimmers oder ein Füllstandsensor.
class CamperModule {
  const CamperModule({
    required this.key,
    required this.conn,
    required this.label,
    required this.icon,
    required this.state,
    this.value = '',
    this.toggle,
  });

  /// Dauerhafter Schlüssel für die gespeicherte Position, z. B.
  /// "<Geräte-ID>" oder "<Geräte-ID>/ch2". Nie ändern.
  final String key;

  /// Gerät, zu dem das Modul gehört (Detailseite bei langem Druck).
  final DeviceConnection conn;

  final String label;
  final IconData icon;
  final CamperSpotState state;

  /// Kurzer Wert unter dem Namen, z. B. "80 %".
  final String value;

  /// Antippen schaltet (Licht an/aus). Liefert eine Fehlermeldung oder
  /// null. Fehlt es, öffnet Antippen die Detailseite.
  final Future<String?> Function()? toggle;
}
