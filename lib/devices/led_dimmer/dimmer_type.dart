import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../../core/device_connection.dart';
import '../../core/device_registry.dart';
import '../../core/device_type.dart';
import 'dimmer_ble.dart';
import 'dimmer_connection.dart';
import 'dimmer_page.dart';
import 'dimmer_protocol.dart';

/// Gerätetyp LED-Dimmer (4 Kanäle, Würth Proteus IV).
class LedDimmerType extends DeviceType {
  const LedDimmerType();

  @override
  String get kind => DimmerConnection.kindId;

  @override
  String get label => 'LED-Dimmer';

  @override
  IconData get icon => Icons.lightbulb_outline;

  /// Werksname "LED-Dimmer-<SN>" oder die Service-UUID im Advertisement.
  /// Ein umbenannter Dimmer, dessen Modul die UUID nicht mitsendet, ist
  /// beim Suchen nicht zu erkennen (siehe Hinweis in der Suchliste).
  @override
  bool matchesScan(ScanResult r) {
    final adv = r.advertisementData;
    if (adv.serviceUuids.contains(DimmerLink.proteusIV.serviceUuid)) {
      return true;
    }
    final name =
        adv.advName.isNotEmpty ? adv.advName : r.device.platformName;
    return name.startsWith('LED-Dimmer-');
  }

  @override
  DeviceConnection create(String id, String name) =>
      DimmerConnection(id: id, name: name);

  @override
  Widget buildPage(DeviceConnection conn, DeviceRegistry registry) =>
      DimmerPage(conn: conn as DimmerConnection, registry: registry);

  @override
  Widget buildTileBody(BuildContext context, DeviceConnection conn) {
    final c = conn as DimmerConnection;
    final cs = Theme.of(context).colorScheme;
    final hint = Theme.of(context).hintColor;
    if (c.channels.every((r) => r == null)) {
      return Text('Noch keine Kanaldaten empfangen.',
          style: TextStyle(color: hint, fontSize: 13));
    }
    Widget cell(int ch) {
      final r = c.channels[ch];
      final onOff = c.configs[ch]?.onOff ?? false;
      String text;
      Color color = hint;
      if (r == null) {
        text = '–';
      } else if (r.hasFault) {
        text = 'Fehler';
        color = cs.error;
      } else if (!r.enabled) {
        text = 'deaktiviert';
      } else if (r.on) {
        text = onOff ? 'an' : '${levelPercent(r.level)} %';
        color = cs.primary;
      } else {
        text = 'aus';
      }
      return Row(
        children: [
          Icon(r?.on == true ? Icons.lightbulb : Icons.lightbulb_outline,
              size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(c.channelLabel(ch),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13)),
          ),
          Text(text,
              style: TextStyle(
                  fontSize: 13, color: color, fontWeight: FontWeight.w600)),
        ],
      );
    }

    return Column(
      children: [
        for (var row = 0; row < dimmerChannels; row += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                Expanded(child: cell(row)),
                const SizedBox(width: 16),
                Expanded(child: cell(row + 1)),
              ],
            ),
          ),
      ],
    );
  }
}
