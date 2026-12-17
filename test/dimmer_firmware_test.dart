import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuellstand_app/core/device_registry.dart';
import 'package:fuellstand_app/core/github_releases.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_connection.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_firmware.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_settings_page.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_update.dart';
import 'package:fuellstand_app/ui/dev_mode.dart';

class _Registry extends Fake implements DeviceRegistry {}

void main() {
  test('Release-Auswahl trennt Rev 0.5 und 0.6.1', () {
    final assets = [
      for (final tag in ['', 'hw061_', 'hw099_'])
        FirmwareAsset(version: '0.3.0', releaseName: 'Test',
            assetName: 'LED_Dimmer_${tag}app_v0.3.0.ldimg',
            url: 'https://example.org/fw', size: 100),
    ];
    expect(dimmerFirmwareOptions(assets, developer: false), [assets[0]]);
    expect(dimmerFirmwareOptions(assets, developer: true, hw061: true), [assets[1]]);
  });

  testWidgets('Developer toggle removes an already selected debug update',
      (tester) async {
    final connection = DimmerConnection(id: 'test', name: 'Test')
      ..bootloaderMode = true;
    final cached = DimmerConnection.fwAssets;
    final mode = DevMode.on;
    addTearDown(() {
      DimmerConnection.fwAssets = cached;
      DevMode.enabled.value = mode;
      connection.dispose();
    });
    DevMode.enabled.value = false;
    DimmerConnection.fwAssets = [
      for (final suffix in ['-dev', ''])
        FirmwareAsset(
            version: '0.2.1',
            releaseName: 'LED Dimmer v0.2.1',
            assetName: 'LED_Dimmer_app_v0.2.1$suffix.ldimg',
            url: 'https://example.org/fw',
            size: 100)
    ];
    await tester.pumpWidget(MaterialApp(
        home: DimmerSettingsPage(conn: connection, registry: _Registry())));
    await tester.pumpAndSettle();
    DropdownButton<FirmwareAsset> menu() =>
        tester.widget(find.byType(DropdownButton<FirmwareAsset>));
    expect(menu().items, hasLength(1));
    DevMode.enabled.value = true;
    await tester.pumpAndSettle();
    expect(menu().items, hasLength(2));
    expect(isDimmerDebugName(menu().value!.assetName), isFalse);
    menu().onChanged!(menu().items!.last.value);
    await tester.pump();
    expect(isDimmerDebugName(menu().value!.assetName), isTrue);
    DevMode.enabled.value = false;
    await tester.pumpAndSettle();
    expect(menu().items, hasLength(1));
    expect(isDimmerDebugName(menu().value!.assetName), isFalse);
  });

  // Optional integration check against tools/ci/collect_variants.py output.
  const path = String.fromEnvironment('DIMMER_IMAGES');
  if (path.isNotEmpty) {
    test('Both packaged update images agree with their filenames', () {
      final images = Directory(path).listSync().whereType<File>()
          .where((f) => f.path.endsWith('.ldimg'));
      expect(images, hasLength(2));
      final variants = <bool>{};
      for (final file in images) {
        final image = LdImage.parse(file.readAsBytesSync());
        expect(image.isDebug, isDimmerDebugName(file.path));
        expect(file.path, contains('app_v${image.versionText}'));
        variants.add(image.isDebug);
      }
      expect(variants, {true, false});
    });
  }
}
