import 'package:material_ui/material_ui.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../../core/camper_module.dart';
import '../../core/device_connection.dart';
import '../../core/device_registry.dart';
import '../../core/device_type.dart';
import 'dimmer_ble.dart';
import 'dimmer_connection.dart';
import 'dimmer_page.dart';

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
    final name = adv.advName.isNotEmpty ? adv.advName : r.device.platformName;
    return name.startsWith('LED-Dimmer-');
  }

  @override
  DeviceConnection create(String id, String name) =>
      DimmerConnection(id: id, name: name);

  @override
  Widget buildPage(DeviceConnection conn, DeviceRegistry registry) =>
      DimmerPage(conn: conn as DimmerConnection, registry: registry);

  /// Jeder Kanal ist ein eigenes Modul. Antippen schaltet ihn um, solange
  /// er verbunden, freigegeben und ohne Fehler ist.
  @override
  List<CamperModule> camperModules(DeviceConnection conn) {
    final c = conn as DimmerConnection;
    return [for (final ch in c.visibleChannels) _channelModule(c, ch)];
  }

  CamperModule _channelModule(DimmerConnection c, int ch) {
    final r = c.channels[ch];
    final named = c.channelNames[ch].isNotEmpty;
    final label = named ? c.channelLabel(ch) : '${c.tileName} CH${ch + 1}';
    CamperSpotState state;
    String value;
    Future<String?> Function()? toggle;
    Future<String?> Function(int level)? dim;
    if (!c.connected || c.bootloaderMode) {
      state = CamperSpotState.offline;
      value = c.connected ? 'Update-Modus' : 'getrennt';
    } else if (r == null) {
      state = CamperSpotState.none;
      value = '–';
    } else if (r.hasFault) {
      state = CamperSpotState.fault;
      value = 'Fehler';
    } else if (!r.enabled) {
      state = CamperSpotState.off;
      value = 'deaktiviert';
    } else {
      final onOff = c.configs[ch]?.onOff ?? false;
      state = r.on ? CamperSpotState.on : CamperSpotState.off;
      value = r.on ? (onOff ? 'an' : '${levelPercent(r.level)} %') : 'aus';
      final turnOn = !r.on;
      toggle = () async {
        final res = await c.setChannel(ch, turnOn);
        return res.ok ? null : '${c.channelLabel(ch)}: ${res.text}';
      };
      if (!onOff) {
        dim = (level) async {
          final res = level <= 0
              ? await c.setChannel(ch, false)
              : await c.setChannel(ch, true, level.clamp(100, 10000));
          return res.ok ? null : '${c.channelLabel(ch)}: ${res.text}';
        };
      }
    }
    return CamperModule(
      key: '${c.id}/ch${ch + 1}',
      conn: c,
      label: label,
      icon: r?.on == true ? Icons.lightbulb : Icons.lightbulb_outline,
      state: state,
      value: value,
      toggle: toggle,
      level: r != null && r.on ? r.level : 0,
      dim: dim,
    );
  }

  @override
  Widget buildTileBody(BuildContext context, DeviceConnection conn) {
    final c = conn as DimmerConnection;
    final cs = Theme.of(context).colorScheme;
    final hint = Theme.of(context).hintColor;
    if (c.channels.every((r) => r == null)) {
      return Text(
        'Noch keine Kanaldaten empfangen.',
        style: TextStyle(color: hint, fontSize: 13),
      );
    }
    final visible = c.visibleChannels;
    if (visible.isEmpty) return const Text('Keine aktiven Kanäle');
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
          Icon(
            r?.on == true ? Icons.lightbulb : Icons.lightbulb_outline,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              c.channelLabel(ch),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          Text(
            text,
            style: TextStyle(
              fontSize: 13,
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        for (var row = 0; row < visible.length; row += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                Expanded(child: cell(visible[row])),
                const SizedBox(width: 16),
                Expanded(
                  child: row + 1 < visible.length
                      ? cell(visible[row + 1])
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
