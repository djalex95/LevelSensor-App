import 'package:flutter/widgets.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'camper_module.dart';
import 'device_connection.dart';
import 'device_registry.dart';

/// Beschreibt einen Gerätetyp der App (Füllstandsensor, später LED-Dimmer
/// usw.): wie er beim Suchen erkannt wird, wie seine Verbindung entsteht
/// und wie er auf der Startseite und in seiner Detailseite aussieht.
///
/// Neue Gerätetypen bekommen einen eigenen Ordner unter lib/devices/ und
/// werden in lib/devices/device_types.dart eingetragen. Die Startseite und
/// die Registry kennen nur diese Schnittstelle.
abstract class DeviceType {
  const DeviceType();

  /// Kennung in der gespeicherten Geräteliste. Nie ändern.
  String get kind;

  /// Bezeichnung für Menschen, z. B. "Füllstandsensor".
  String get label;

  /// Symbol für Kachel und Suchliste.
  IconData get icon;

  /// Erkennt der Typ das Gerät in einem Suchergebnis sicher (Service-UUID
  /// im Advertisement, Namensmuster)? Kein Treffer bei allen Typen ->
  /// Standardtyp, siehe DeviceRegistry.typeForScan.
  bool matchesScan(ScanResult r);

  /// Neue Verbindung für ein Gerät dieses Typs.
  DeviceConnection create(String id, String name);

  /// Inhalt der Kachel auf der Startseite unter Name und Zustand
  /// (Messwerte). Rahmen, Name, Zustand und Signal zeichnet die Startseite.
  Widget buildTileBody(BuildContext context, DeviceConnection conn);

  /// Detailseite beim Antippen der Kachel.
  Widget buildPage(DeviceConnection conn, DeviceRegistry registry);

  /// Teile des Geräts, die in der 3D-Camper-Ansicht platziert werden
  /// können (Lichtkanäle, Tanks). Standard: keine.
  List<CamperModule> camperModules(DeviceConnection conn) => const [];
}
