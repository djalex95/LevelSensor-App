import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuellstand_app/devices/level_sensor/sensor_ble.dart';

void main() {
  group('ProteusBle Zeilenzerlegung', () {
    test('Zeilen über mehrere Notifications, Header 0x01 entfernt', () async {
      final ble = ProteusBle();
      final lines = <String>[];
      final sub = ble.lines.listen(lines.add);
      ble.onData([0x01, ...utf8.encode('STAT;L=4')]);
      ble.onData(utf8.encode('2.5\nVER;1.3'));
      ble.onData(utf8.encode('.0\n\n'));
      await Future<void>.delayed(Duration.zero);
      expect(lines, ['STAT;L=42.5', 'VER;1.3.0']);
      await sub.cancel();
    });

    test('Reset verwirft halbe Zeile', () async {
      final ble = ProteusBle();
      final lines = <String>[];
      final sub = ble.lines.listen(lines.add);
      ble.onData(utf8.encode('STAT;halb'));
      ble.onReset();
      ble.onData(utf8.encode('NAME;Tank\n'));
      await Future<void>.delayed(Duration.zero);
      expect(lines, ['NAME;Tank']);
      await sub.cancel();
    });

    test('Proteus-e-Profil schreibt mit Header 0x01', () {
      expect(ProteusBle.proteusE.writeHeader, [0x01]);
      expect(ProteusBle.proteusE.serviceUuid.str128.toUpperCase(),
          '6E400001-C352-11E5-953D-0002A5D5C51B');
    });
  });
}
