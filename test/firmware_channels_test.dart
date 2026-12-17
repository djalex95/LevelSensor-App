import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fuellstand_app/core/github_releases.dart';
import 'package:fuellstand_app/devices/level_sensor/protocol.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_firmware.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await FirmwareChannels.load();
  });

  final feed = [
    for (final preview in [false, true])
      {
        'tag_name': preview ? 'v2.3.1-rc.1' : 'v2.2.1',
        'prerelease': preview,
        'assets': [
          for (final v in [1000, 1001, 1003])
            {
              'name': preview
                  ? 'Fuellstandsensor_v2.3.1-rc.1_hwv$v.lsrc'
                  : 'Fuellstandsensor_v2.2.1_hwv$v.bin'
            },
          if (preview) ...[
            {'name': 'Fuellstandsensor_v2.3.1-rc.2_hwv1001.lsrc'},
            {'name': 'unqualified.bin'},
          ],
        ],
      },
    {
      'draft': true,
      'assets': [
        {'name': 'draft.bin'}
      ]
    },
  ];

  test('Opt-in, variant matching and saved settings', () async {
    expect(FirmwareChannels.automatic, true);
    expect(FirmwareChannels.preview, false);
    expect(GithubReleases.parseAssets(feed, '.bin').length, 3);
    FirmwareChannels.preview = true;
    FirmwareChannels.automatic = false;
    await FirmwareChannels.save();
    await FirmwareChannels.load();
    expect(FirmwareChannels.automatic, false);
    final assets = GithubReleases.parseAssets(feed, '.bin');
    expect(assets.length, 6);
    expect(assetsForVariant(assets, null), isEmpty);
    for (final hw in [1000, 1001, 1003]) {
      final match = assetsForVariant(assets, hw);
      expect(match.first.preview, true);
      expect(match.first.version, '2.3.1-rc.1');
      expect(match.last.version, '2.2.1');
      expect(match.length, 2);
    }
    FirmwareChannels.preview = false;
    expect(assets.first.enabled, false);
  });

  test('RC order, field PIN and reset', () {
    expect(isNewerVersion('2.3.1-rc.10', '2.3.1-rc.2'), true);
    expect(isNewerVersion('2.3.1', '2.3.1-rc.2'), true);
    expect(isNewerVersion('2.3.1-rc.1', '2.3.1'), false);
    expect(supportsSensorCommunicationReset('2.3.1-rc.1'), true);
    expect(supportsSensorFieldPin('2.3.1-rc.1'), true);
    expect(sensorPinCommand('000007', '2.3.1-rc.1'), startsWith('PINSET '));
    expect(sensorUpdateKeepsPinFormat('2.3.1-rc.1', 'RESETCOMM\x00'.codeUnits),
        false);
  });

  test('Dimmer prerelease remains hardware-specific', () {
    final releases = [
      {
        'tag_name': 'v0.3.4-rc.1',
        'prerelease': true,
        'assets': [
          {'name': 'LED_Dimmer_hw061_app_v0.3.4-rc.1.ldimg'}
        ]
      }
    ];
    expect(GithubReleases.parseAssets(releases, '.ldimg'), isEmpty);
    FirmwareChannels.preview = true;
    final items = GithubReleases.parseAssets(releases, '.ldimg');
    expect(dimmerFirmwareOptions(items, developer: false), isEmpty);
    expect(
        dimmerFirmwareOptions(items, developer: false, hw061: true)
            .single
            .preview,
        true);
  });
}
