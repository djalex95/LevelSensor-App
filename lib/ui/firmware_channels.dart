import 'package:material_ui/material_ui.dart';

import 'dev_mode.dart';
import '../core/device_registry.dart';
import '../core/github_releases.dart';
import '../devices/led_dimmer/dimmer_connection.dart';
import '../devices/level_sensor/sensor_connection.dart';

class FirmwareChannelSettings extends StatelessWidget {
  const FirmwareChannelSettings({
    super.key,
    required this.registry,
    required this.changed,
  });
  final DeviceRegistry registry;
  final VoidCallback? changed;

  void apply() {
    SensorConnection.fwAssets = [];
    DimmerConnection.fwAssets = [];
    for (final device in registry.devices.toList()) {
      device.updateChecked = !FirmwareChannels.automatic;
      device.setUpdateInfo(null, false);
    }
    FirmwareChannels.save();
    changed!();
  }

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Update-Einstellungen'),
      subtitle: Text(
        FirmwareChannels.preview
            ? 'Testversionen aktiviert · für alle Geräte'
            : 'Stabile Releases · für alle Geräte',
        style: TextStyle(
          color: FirmwareChannels.preview ? Colors.deepOrange : null,
        ),
      ),
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'Ältere Firmware wird nur bei geprüftem Rückweg für dieses Gerät angeboten.',
          ),
        ),
        if (DevMode.on) ...[
          SwitchListTile(
            title: const Text('Stabile Releases anzeigen'),
            value: FirmwareChannels.stable,
            onChanged: changed == null || !FirmwareChannels.preview
                ? null
                : (v) {
                    FirmwareChannels.stable = v;
                    apply();
                  },
          ),
          SwitchListTile(
            title: const Text('Testversionen anzeigen'),
            subtitle: const Text(
              'Nur für Prüfgeräte. Keine automatische Installation.',
            ),
            value: FirmwareChannels.preview,
            onChanged: changed == null
                ? null
                : (v) {
                    FirmwareChannels.preview = v;
                    if (!v) FirmwareChannels.stable = true;
                    apply();
                  },
          ),
        ],
        SwitchListTile(
          title: const Text('Automatisch nach Updates suchen'),
          subtitle: const Text('Beim Verbinden nach neuer Firmware suchen.'),
          value: FirmwareChannels.automatic,
          onChanged: changed == null
              ? null
              : (v) {
                  FirmwareChannels.automatic = v;
                  apply();
                },
        ),
      ],
    );
  }
}

Future<bool> confirmFirmware(BuildContext context, FirmwareAsset asset) async {
  if (!asset.enabled) return false;
  if (!asset.preview) return true;
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.warning_amber, color: Colors.deepOrange),
          title: Text(asset.label),
          content: const Text(
            'Diese Firmware ist noch nicht für den Feldeinsatz freigegeben. '
            'Nur an einem separaten Prüfgerät mit gesicherten Einstellungen und Kalibrierwerten testen. '
            'Eine Rückkehr zu älterer Firmware kann Daten unlesbar machen.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Testversion laden'),
            ),
          ],
        ),
      ) ??
      false;
}
