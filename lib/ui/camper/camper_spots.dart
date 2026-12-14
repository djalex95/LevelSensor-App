import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Position einer Markierung im Camper-Modell, in Modellkoordinaten so wie
/// model-viewer sie liefert ("0.38m 1.19m 0.50m").
class CamperSpot {
  const CamperSpot(this.position, this.normal);

  final String position;
  final String normal;

  Map<String, String> toJson() => {'p': position, 'n': normal};

  static CamperSpot? fromJson(Object? j) {
    if (j is! Map) return null;
    final p = j['p'];
    final n = j['n'];
    if (p is! String || !isVector(p)) return null;
    return CamperSpot(p, n is String && isVector(n) ? n : '0m 1m 0m');
  }

  /// Drei Zahlen, optional mit "m" dahinter, durch Leerzeichen getrennt.
  static bool isVector(String s) {
    final parts = s.trim().split(RegExp(r'\s+'));
    if (parts.length != 3) return false;
    return parts.every(
        (v) => double.tryParse(v.endsWith('m') ? v.substring(0, v.length - 1) : v)
            ?.isFinite ==
            true);
  }
}

/// Gespeicherte Positionen der Module im Camper-Modell (nur auf diesem
/// Handy). Schlüssel = CamperModule.key.
class CamperSpots {
  static const prefsKey = 'camper_spots';

  final Map<String, CamperSpot> _spots = {};

  Map<String, CamperSpot> get all => Map.unmodifiable(_spots);

  CamperSpot? operator [](String key) => _spots[key];

  static Map<String, CamperSpot> decode(String? raw) {
    final out = <String, CamperSpot>{};
    if (raw == null || raw.isEmpty) return out;
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return out;
      j.forEach((k, v) {
        final s = CamperSpot.fromJson(v);
        if (k is String && s != null) out[k] = s;
      });
    } catch (_) {/* kaputter Eintrag -> leer anfangen */}
    return out;
  }

  static String encode(Map<String, CamperSpot> spots) =>
      jsonEncode(spots.map((k, v) => MapEntry(k, v.toJson())));

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _spots
      ..clear()
      ..addAll(decode(prefs.getString(prefsKey)));
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, encode(_spots));
  }

  Future<void> set(String key, CamperSpot spot) {
    _spots[key] = spot;
    return _save();
  }

  Future<void> remove(String key) {
    _spots.remove(key);
    return _save();
  }
}

/// Name für das HTML-Slot-Attribut (nur Buchstaben, Ziffern, "-", "_").
String camperDomId(String key) =>
    key.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
