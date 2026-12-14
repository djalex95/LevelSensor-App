import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ======================================================================
// Entwicklermodus
// ======================================================================

/// Schaltet die Diagnose-Anzeigen frei, die im Alltag niemand braucht und
/// die mehr Schaden anrichten als helfen: die Konsole mit dem Freitextfeld,
/// die Rohdruckanzeige und die Bond-Diagnose.
///
/// Freigeschaltet wird durch siebenmaliges Tippen auf die Versionszeile
/// unten auf der Startseite - derselbe Griff wie bei Android. Der Zustand
/// bleibt erhalten und laesst sich im Wartungsbildschirm wieder abschalten.
///
/// Bewusst KEINE Sperre fuer gefaehrliche Funktionen: Werksreset und
/// PIN-Wechsel bleiben sichtbar, die gehoeren zum normalen Betrieb. Hier
/// geht es nur darum, die Oberflaeche aufzuraeumen.
class DevMode {
  DevMode._();

  static const String _prefKey = 'dev_mode';

  /// Anzahl der noetigen Tipper auf die Versionszeile.
  static const int tapsNeeded = 7;

  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);

  static bool get on => enabled.value;

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled.value = prefs.getBool(_prefKey) ?? false;
    } catch (_) {
      // Ohne gespeicherten Zustand startet die App im Kundenmodus - das ist
      // die sichere Richtung, also kein Grund, den Start scheitern zu lassen.
      enabled.value = false;
    }
  }

  static Future<void> set(bool value) async {
    enabled.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKey, value);
    } catch (_) {
      // Nicht schlimm: der Modus gilt dann nur bis zum naechsten Start.
    }
  }
}
