import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuellstand_app/devices/level_sensor/protocol.dart';
import 'package:fuellstand_app/devices/level_sensor/sensor_ble.dart';
import 'package:fuellstand_app/devices/level_sensor/dfu.dart';

void main() {
  test('Extended reset requires explicit support and a current firmware', () {
    final current =
        SensorStatus.parse('STAT;L=50;V=2.3.1-rc.2;HWV=1001A;RST=1');
    final old = SensorStatus.parse('STAT;L=50;V=2.3.1-rc.1;HWV=1001A');
    final field = SensorStatus.parse('STAT;L=50;V=2.2.1;RST=1');
    for (final scope in SensorReset.values) {
      expect(scope.allowed(null, true), false);
      expect(scope.allowed(field, true), false);
      expect(scope.allowed(current, true), true);
      expect(scope.allowed(current, false), scope != SensorReset.full);
      expect(scope.allowed(old, true), scope == SensorReset.communication);
      expect(scope.removesBond, scope != SensorReset.tank);
      expect(scope.ack('OK PIN'), isNull);
      final verb = scope == SensorReset.communication
          ? 'FACTORYRESET'
          : scope.command.split(' ').first;
      expect(scope.ack('OK $verb'), true);
      expect(scope.ack('ERR $verb'), false);
      expect(scope.ack('NAME;OK $verb'), isNull);
    }
    expect(SensorReset.full.command, 'RESETFULL CONFIRM');
    expect(SensorReset.tank.ack('OK FACTORYRESET'), isNull);
  });
  test('Block size obeys ATT, Proteus and DFUD headers', () {
    expect(DfuTransfer.payloadSize(23), 11);
    expect(DfuTransfer.payloadSize(185), 173);
    expect(DfuTransfer.payloadSize(247), 192);
    expect(() => DfuTransfer.payloadSize(22), throwsStateError);
  });
  test('Split UTF-8 and oversize frame recovery', () async {
    final b = ProteusBle();
    final lines = <String>[];
    final sub = b.lines.listen(lines.add);
    b.onData([1, ...utf8.encode('NAME;F'), 0xc3]);
    b.onData([1, 0xbc, ...utf8.encode('llung\n')]);
    b.onData(
        [...List.filled(1100, 65), ...utf8.encode('OK RESETFULL\nOK LIN\n')]);
    await Future<void>.delayed(Duration.zero);
    expect(lines, ['NAME;Füllung', 'OK LIN']);
    await sub.cancel();
    b.dispose();
  });
  test('Write failure and timeout always release response listeners', () async {
    final b = ProteusBle();
    var stale = 0;
    bool watch(String line) {
      stale++;
      return false;
    }

    await expectLater(
        b.exchange(() async => throw StateError('write'), watch,
            const Duration(milliseconds: 5)),
        throwsStateError);
    await expectLater(
        b.exchange(() async {}, watch, const Duration(milliseconds: 5)),
        throwsA(isA<TimeoutException>()));
    final answer = await b.exchange(() async {
      b.onData(utf8.encode('STAT;L=7\nOK RESETTANK\n'));
    }, (l) => SensorReset.tank.ack(l) != null, const Duration(seconds: 1));
    expect(answer, 'OK RESETTANK');
    expect(stale, 0);
    b.dispose();
  });
  test('Disconnect cancels pending command', () async {
    final b = ProteusBle();
    await expectLater(
        b.exchange(b.disconnect, (_) => true, const Duration(seconds: 2)),
        throwsStateError);
    b.dispose();
  });
}
