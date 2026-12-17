import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_ble.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_protocol.dart';
import 'package:fuellstand_app/devices/level_sensor/protocol.dart';
import 'package:fuellstand_app/devices/level_sensor/restore.dart';
import 'package:fuellstand_app/devices/level_sensor/dfu.dart';
import 'package:fuellstand_app/devices/level_sensor/image_policy.dart';
import 'package:fuellstand_app/devices/probe.dart';
import 'package:fuellstand_app/core/github_releases.dart';

class FakeLink extends DimmerLink {
  final packets = <List<int>>[];
  late void Function(List<int>) answer;
  @override
  Future<void> write(List<int> payload) async {
    packets.add(payload);
    answer(payload);
  }
}

void main() {
  test(
    'PIN payload and echo never reach trace, wrong opcode ignored',
    () async {
      final link = FakeLink();
      final trace = <String>[];
      link.onTrace = trace.add;
      link.answer = (p) {
        link.onData([0x81, p[1], 0]);
        link.onData([0x80 | p.first, p[1], 0, ...p.skip(2)]);
      };
      final reply = await link.request(
        DimmerOp.setPin,
        DimmerArgs.pin('234567'),
      );
      expect(reply.op, DimmerOp.setPin);
      expect(trace, isEmpty);
      link.dispose();
    },
  );
  test('BUSY and queued operations cannot cross sessions', () async {
    final link = FakeLink();
    link.answer = (p) => link.onData([0x80 | p.first, p[1], DimmerStatus.busy]);
    final first = expectLater(link.request(1), throwsStateError);
    final second = expectLater(link.request(2), throwsStateError);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    link.onReset();
    await Future.wait([first, second]);
    expect(link.packets, hasLength(1));
    link.dispose();
  });
  test('Calibration bound to device and HWV', () {
    final b = SensorBackup.fromJson(
      SensorBackup(
        created: DateTime(2026),
        sourceId: 'a',
        hwVariant: 1001,
        calibrated: true,
        calValue: 90,
      ).toJson(),
    );
    expect(canRestoreCalibration(b, 'a', 1001), isTrue);
    expect(canRestoreCalibration(b, 'b', 1001), isFalse);
    expect(canRestoreCalibration(b, 'a', 1003), isFalse);
    expect(canRestoreCalibration(b, 'a', null), isFalse);
  });
  test(
    'Restore refuses wrong acknowledgements, aborts before rename',
    () async {
      final sent = <String>[];
      await expectLater(
        restoreSteps(
          const [
            MapEntry('Fluid', 'FLUID 1'),
            MapEntry('Tank', 'CAP 45'),
            MapEntry('Filter', 'FILT 20'),
            MapEntry('Name', 'NAME Tank'),
          ],
          (cmd, ok) async {
            if (cmd == 'GET') return 'STAT;L=50;F=1;C=45';
            sent.add(cmd);
            expect(ok('OK CAL 90'), isFalse);
            final reply = cmd.startsWith('FILT') ? 'ERR FILT' : 'OK $cmd';
            expect(ok(reply), isTrue);
            return reply;
          },
          () => true,
        ),
        throwsStateError,
      );
      expect(sent, hasLength(3));
    },
  );
  test('Restore rejects wrong value and expired session', () async {
    for (final current in [true, false]) {
      await expectLater(
        restoreSteps(
          const [MapEntry('Tank', 'CAP 42')],
          (cmd, ok) async => 'OK CAP 43',
          () => current,
        ),
        throwsStateError,
      );
    }
  });
  test('A matching OK cannot override stale calibration readback', () async {
    await expectLater(
      restoreSteps(
        const [MapEntry('Kalibrierung', 'CAL 100,9')],
        (cmd, accepts) async => cmd == 'CAL' ? 'CAL;1;100;8' : 'OK CAL 100',
        () => true,
      ),
      throwsStateError,
    );
  });

  test('Recovery requires identified compatible bootloader', () {
    expect(requireBootloader('BLV;1.1.2;HWV=1001A', 1001), '1.1.2');
    for (final response in [
      null,
      '',
      'BLV;1.1.3',
      'BLV;1.1.1;HWV=1001A',
      'BLV;1.1.3;HWV=1003A',
      'BLV;1.1.3;HWV=1001A0',
    ]) {
      expect(() => requireBootloader(response, 1001), throwsStateError);
    }
  });
  test('Sensor package bound to version, size, hash, and board', () {
    const name = 'Fuellstandsensor_v2.3.1_hwv1001.bin';
    final data = '2.3.1 RESETCOMM\x00PINSET \x00'.codeUnits;
    final asset = FirmwareAsset(
      version: '2.3.1',
      releaseName: '2.3.1',
      assetName: name,
      url:
          'https://github.com/djalex95/LevelsensorV1/releases/download/v2.3.1/$name',
      size: data.length,
      digest: 'sha256:${sha256.convert(data)}',
    );
    String? verify(List<int> bytes, int id) => checkedSensorImage(
      bytes,
      name,
      asset: asset,
      recovery: false,
      current: '2.3.1-rc.2',
      variant: id,
    );
    expect(verify(data, 1001), '2.3.1');
    expect(verify(data, 1003), isNull);
    expect(verify([0, ...data.skip(1)], 1001), isNull);
    expect(verify([...data, 0], 1001), isNull);
    expect(checkedSensorImage(data, 'firmware.bin', recovery: true), isNull);
  });
  test('Unknown services are not a sensor identity', () {
    expect(isSensorResponse('VER;2.3.1'), isFalse);
    expect(isSensorResponse('STAT;L=50;V=2.3.1;HWV=1001A'), isTrue);
    expect(isSensorResponse('STAT;L=50;V=2.3.1;HWV=2002'), isFalse);
  });
}
