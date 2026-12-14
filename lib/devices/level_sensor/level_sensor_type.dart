import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../../core/camper_module.dart';
import '../../core/device_connection.dart';
import '../../core/device_registry.dart';
import '../../core/device_type.dart';
import 'protocol.dart';
import 'sensor_connection.dart';
import 'sensor_page.dart';
import 'sensor_widgets.dart';

/// Gerätetyp Füllstandsensor (LevelSense, Würth Proteus-e).
class LevelSensorType extends DeviceType {
  const LevelSensorType();

  @override
  String get kind => SensorConnection.kindId;

  @override
  String get label => 'Füllstandsensor';

  @override
  IconData get icon => Icons.sensors;

  /// Der Sensor wirbt mit dem Namen, den ihm der Nutzer gegeben hat, und
  /// ist daran nicht sicher zu erkennen. Er ist deshalb der Standardtyp
  /// (erster Eintrag in deviceTypes) und meldet hier nie einen Treffer.
  @override
  bool matchesScan(ScanResult r) => false;

  @override
  DeviceConnection create(String id, String name) =>
      SensorConnection(id: id, name: name);

  @override
  Widget buildPage(DeviceConnection conn, DeviceRegistry registry) =>
      SensorPage(conn: conn as SensorConnection, registry: registry);

  /// Ein Sensor ist ein Modul (der Tank). Antippen öffnet die Detailseite.
  @override
  List<CamperModule> camperModules(DeviceConnection conn) {
    final c = conn as SensorConnection;
    final lvl = c.status?.level?.clamp(0.0, 100.0);
    final cap = c.status?.capacity;
    var value = lvl == null ? '–' : '${lvl.toStringAsFixed(0)} %';
    if (lvl != null && cap != null) {
      value += ' · ${(lvl * cap / 100).toStringAsFixed(0)} L';
    }
    return [
      CamperModule(
        key: c.id,
        conn: c,
        label: c.tileName,
        icon: icon,
        state: c.connected ? CamperSpotState.tank : CamperSpotState.offline,
        value: c.connected ? value : 'getrennt',
      ),
    ];
  }

  @override
  Widget buildTileBody(BuildContext context, DeviceConnection conn) {
    final c = conn as SensorConnection;
    final cs = Theme.of(context).colorScheme;
    final hint = Theme.of(context).hintColor;
    final s = c.status;

    if (s?.level != null) {
      final lvl = s!.level!.clamp(0.0, 100.0);
      final color = levelColor(lvl);
      final liters = s.capacity != null
          ? (lvl * s.capacity! / 100).toStringAsFixed(0)
          : null;
      final details = <String>[
        if (s.capacity != null) 'Tank ${s.capacity} L',
        if (s.temp != null) '${s.temp!.toStringAsFixed(1)} °C',
        if (fluidNames.containsKey(s.fluidType)) fluidNames[s.fluidType]!,
        if (s.hwVariant != null) 'HW ${s.hwVariant}${s.hwSuffix ?? ''}',
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('${lvl.toStringAsFixed(1)} %',
                  style: TextStyle(
                      fontSize: 30, fontWeight: FontWeight.w700, color: color)),
              if (liters != null) ...[
                const SizedBox(width: 14),
                Text('≈ $liters L',
                    style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurfaceVariant)),
              ],
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: lvl / 100,
              minHeight: 10,
              backgroundColor: cs.surface,
              valueColor: AlwaysStoppedAnimation(color),
            ),
          ),
          const SizedBox(height: 5),
          Text(details.join('  ·  '),
              style: TextStyle(color: hint, fontSize: 12)),
        ],
      );
    } else {
      return Text('Noch keine Messwerte empfangen.',
          style: TextStyle(color: hint, fontSize: 13));
    }
  }
}
