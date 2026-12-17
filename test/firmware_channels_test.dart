import 'package:flutter_test/flutter_test.dart';
import 'package:fuellstand_app/ui/dev_mode.dart';
import 'package:fuellstand_app/core/firmware_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fuellstand_app/core/github_releases.dart';
import 'package:fuellstand_app/devices/level_sensor/protocol.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_firmware.dart';

void main() {
  setUp(() async {
    DevMode.enabled.value = true;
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
                  : 'Fuellstandsensor_v2.2.1_hwv$v.bin',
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
        {'name': 'draft.bin'},
      ],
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

  test('Stable supersedes its RC only for the matching sensor variant', () {
    FirmwareChannels.preview = true;
    final stable = {
      'tag_name': 'v2.3.1',
      'name': 'From 2.3.1-rc.3 to final',
      'assets': [
        {'name': 'Fuellstandsensor_v2.3.1_hwv1001.bin'},
        {'name': 'Fuellstandsensor_v2.2.1_hwv1003.bin'},
      ],
    };
    for (final data in [
      [stable, ...feed],
      [...feed, stable],
    ]) {
      final all = GithubReleases.parseAssets(data, '.bin').reversed.toList();
      final latest = assetsForVariant(all, 1001).first;
      expect(latest.version, '2.3.1');
      expect(latest.preview, false);
      expect(isNewerVersion(latest.version, '2.3.1-rc.3'), true);
      expect(isNewerVersion(latest.version, '2.3.1'), false);
      expect(assetsForVariant(all, 1003).first.version, '2.3.1-rc.1');
    }
    expect(isNewerVersion('2.3.2-rc.1', '2.3.1'), true);
  });

  test('Stable dimmer build wins over RC of same revision only', () {
    FirmwareChannels.preview = true;
    final data = [
      for (final rc in [true, false])
        {
          'tag_name': rc ? 'v0.3.4-rc.1' : 'v0.3.4',
          'prerelease': rc,
          'assets': [
            if (rc) {'name': 'LED_Dimmer_app_v0.3.4-rc.1.ldimg'},
            {
              'name': rc
                  ? 'LED_Dimmer_hw061_app_v0.3.4-rc.1.ldimg'
                  : 'LED_Dimmer_hw061_app_v0.3.4.ldimg',
            },
          ],
        },
    ];
    final options = GithubReleases.parseAssets(data, '.ldimg').reversed;
    expect(
      dimmerFirmwareOptions(
        options,
        developer: false,
        hw061: true,
      ).first.version,
      '0.3.4',
    );
    expect(
      dimmerFirmwareOptions(options, developer: false).first.version,
      '0.3.4-rc.1',
    );
  });

  test('RC order, field PIN and reset', () {
    expect(isNewerVersion('2.3.1-rc.10', '2.3.1-rc.2'), true);
    expect(isNewerVersion('2.3.1', '2.3.1-rc.2'), true);
    expect(isNewerVersion('2.3.1-rc.1', '2.3.1'), false);
    expect(supportsSensorCommunicationReset('2.3.1-rc.1'), true);
    expect(supportsSensorFieldPin('2.3.1-rc.1'), true);
    expect(sensorPinCommand('000007', '2.3.1-rc.1'), startsWith('PINSET '));
    expect(
      sensorUpdateKeepsPinFormat('2.3.1-rc.1', 'RESETCOMM\x00'.codeUnits),
      false,
    );
  });

  test('Dimmer prerelease remains hardware-specific', () {
    final releases = [
      {
        'tag_name': 'v0.3.4-rc.1',
        'prerelease': true,
        'assets': [
          {'name': 'LED_Dimmer_hw061_app_v0.3.4-rc.1.ldimg'},
        ],
      },
    ];
    expect(GithubReleases.parseAssets(releases, '.ldimg'), isEmpty);
    FirmwareChannels.preview = true;
    final items = GithubReleases.parseAssets(releases, '.ldimg');
    expect(dimmerFirmwareOptions(items, developer: false), isEmpty);
    expect(
      dimmerFirmwareOptions(
        items,
        developer: false,
        hw061: true,
      ).single.preview,
      true,
    );
  });
  test('Persisted RC-only preference cannot escape developer mode', () async {
    SharedPreferences.setMockInitialValues({
      'fw.preview': true,
      'fw.stable': false,
    });
    await FirmwareChannels.load();
    final cached = GithubReleases.parseAssets(feed, '.bin');
    expect(cached.every((a) => a.preview), true);
    DevMode.enabled.value = false;
    expect(cached.first.enabled, false);
    expect(sensorChoices(cached, 1001, '2.2.1'), isEmpty);
    expect(FirmwareChannels.stable, true);
    final normal = GithubReleases.parseAssets(feed, '.bin');
    expect(normal, hasLength(3));
    expect(normal.any((a) => a.preview), false);
  });

  test(
    'No downgrade for either product even with developer mode and previews',
    () {
      FirmwareChannels.preview = true;
      final sensors = GithubReleases.parseAssets(feed, '.bin');
      expect(sensorChoices(sensors, 1000, '2.3.1'), isEmpty);
      expect(sensorChoices(sensors, 1000, '2.2.1'), hasLength(2));
      expect(sensorChoices(sensors, 1000, 'unknown'), isEmpty);
      expect(sensorChoices(sensors, 1000, null), hasLength(1));
      expect(sensorChoices(sensors, 1000, null).single.preview, false);
      for (final hw in [true, false]) {
        final assets = [
          for (final v in ['0.2.1', '0.2.2', '0.2.3'])
            FirmwareAsset(
              version: v,
              releaseName: v,
              assetName: 'LED_Dimmer_${hw ? "hw061_" : ""}app_v$v.ldimg',
              url: '',
              size: 5,
            ),
        ];
        expect(
          dimmerChoices(
            assets,
            developer: true,
            hw061: hw,
            current: '0.2.2',
          ).map((a) => a.version),
          ['0.2.3', '0.2.2'],
        );
        expect(
          dimmerChoices(assets, developer: false, hw061: hw, current: '0.2.4'),
          isEmpty,
        );
      }
    },
  );

  test(
    'Rollback requires exact source, hardware, target and binary digest',
    () {
      final hash = 'sha256:${"a" * 64}';
      final rule = (
        hardware: 'test/1',
        from: '3.0.0',
        to: '2.9.9',
        digest: hash,
      );
      List<FirmwareAsset> choices(
        String hw,
        String from,
        String to,
        String? digest,
      ) => firmwareChoices(
        [
          FirmwareAsset(
            version: to,
            releaseName: 'fixture',
            assetName: 'test.bin',
            url: '',
            size: 1,
            digest: digest,
          ),
        ],
        hw,
        from,
        approved: {rule},
      );
      expect(choices('test/1', '3.0.0', '2.9.9', hash), hasLength(1));
      expect(choices('test/2', '3.0.0', '2.9.9', hash), isEmpty);
      expect(choices('test/1', '3.0.1', '2.9.9', hash), isEmpty);
      expect(choices('test/1', '3.0.0', '2.9.8', hash), isEmpty);
      expect(choices('test/1', '3.0.0', '2.9.9', null), isEmpty);
      expect(
        choices('test/1', '3.0.0', '2.9.9', 'sha256:${"b" * 64}'),
        isEmpty,
      );
    },
  );
}
