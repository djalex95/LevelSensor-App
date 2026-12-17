import 'dart:io';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_protocol.dart';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuellstand_app/core/camper_module.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_connection.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_type.dart';
import 'package:fuellstand_app/devices/level_sensor/level_sensor_type.dart';
import 'package:fuellstand_app/devices/level_sensor/sensor_connection.dart';
import 'package:fuellstand_app/ui/camper/camper_spots.dart';

void main() {
  group('CamperSpots', () {
    test('Kodieren und Lesen', () {
      final m = {
        'AA:BB/ch1': const CamperSpot('0.38m 1.19m 0.5m', '1m 0m 0m'),
        'CC:DD': const CamperSpot('-2.2 0.7 0.5', '0 1 0'),
      };
      final back = CamperSpots.decode(CamperSpots.encode(m));
      expect(back.keys, m.keys);
      expect(back['AA:BB/ch1']!.position, '0.38m 1.19m 0.5m');
      expect(back['CC:DD']!.normal, '0 1 0');
    });

    test('kaputte Einträge werden übersprungen', () {
      expect(CamperSpots.decode(null), isEmpty);
      expect(CamperSpots.decode('kein json'), isEmpty);
      final r = CamperSpots.decode(
          '{"a":{"p":"1 2"},"b":{"p":"1m 2m 3m","n":"x"},"c":5}');
      expect(r.keys, ['b']);
      expect(r['b']!.normal, '0m 1m 0m');
    });

    test('Vektorprüfung', () {
      expect(CamperSpot.isVector('0.1m -2m 3e-2m'), isTrue);
      expect(CamperSpot.isVector('1 2 3'), isTrue);
      expect(CamperSpot.isVector('1 2'), isFalse);
      expect(CamperSpot.isVector('1m 2m NaNm'), isFalse);
      expect(CamperSpot.isVector('1;alert(1) 2 3'), isFalse);
    });

    test('DOM-ID enthält nur sichere Zeichen', () {
      expect(camperDomId('AA:BB:CC/ch2'), 'AA_BB_CC_ch2');
    });
  });

  group('Module', () {
    test('Dimmer liefert vier Kanäle, getrennt = offline ohne Schalten', () {
      final c = DimmerConnection(id: 'AA:BB', name: 'LED-Dimmer-1234');
      for (var ch = 0; ch < 4; ch++) {
        c.configs[ch] = ChannelConfig(channel: ch, flags: 1, lowLight: 500, tripMa: 3000);
      }
      final mods = const LedDimmerType().camperModules(c);
      expect(mods.map((m) => m.key),
          ['AA:BB/ch1', 'AA:BB/ch2', 'AA:BB/ch3', 'AA:BB/ch4']);
      expect(mods.first.label, 'LED-Dimmer-1234 CH1');
      expect(mods.every((m) => m.state == CamperSpotState.offline), isTrue);
      expect(mods.every((m) => m.toggle == null), isTrue);
    });

    test('Sensor ist ein Modul mit der Geräte-ID', () {
      final c = SensorConnection(id: 'CC:DD', name: 'Frischwasser');
      final mods = const LevelSensorType().camperModules(c);
      expect(mods.single.key, 'CC:DD');
      expect(mods.single.label, 'Frischwasser');
      expect(mods.single.toggle, isNull);
    });
  });

  test('Camper-Modell ist ein gültiges GLB', () {
    final f = File('assets/camper/camper.glb').readAsBytesSync();
    expect(String.fromCharCodes(f.sublist(0, 4)), 'glTF');
    final len = f.buffer.asByteData().getUint32(8, Endian.little);
    expect(len, f.length);
  });
}
