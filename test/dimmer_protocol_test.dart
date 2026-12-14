import 'package:flutter_test/flutter_test.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_protocol.dart';

/// Beispiele aus LED_DIMMER_FW/docs/BLE_APP_PROTOCOL.md, Abschnitt 6.
List<int> hex(String s) => [
      for (final t in s.trim().split(RegExp(r'\s+'))) int.parse(t, radix: 16)
    ];

void main() {
  group('Dimmer-Protokoll: Antworten', () {
    test('GET_INFO', () {
      final m = DimmerMessage.parse(
          hex('81 01 00 01 00 02 00 00 00 02 01 00 1B C2 A9 3F 04 0F 00'))!;
      expect(m.isEvent, isFalse);
      expect(m.op, DimmerOp.getInfo);
      expect(m.seq, 1);
      expect(m.ok, isTrue);
      final i = DimmerInfo.parse(m.data)!;
      expect(i.protocol, 1);
      expect(i.appVersionText, '0.2.0');
      expect(i.bootVersionText, '1.2.0');
      expect(i.serialHex, '3FA9C21B');
      expect(i.channels, 4);
      expect(i.has(DimmerCap.current), isTrue);
      expect(i.has(DimmerCap.bringupLock), isTrue);
      expect(i.has(DimmerCap.config), isTrue);
      expect(i.has(DimmerCap.update), isTrue);
      expect(i.has(DimmerCap.pin), isFalse);
      expect(i.has(DimmerCap.bootloader), isFalse);
    });

    test('GET_INFO im Bootloader', () {
      final m = DimmerMessage.parse(
          hex('81 02 00 01 00 01 00 00 00 02 01 00 1B C2 A9 3F 00 28 00'))!;
      final i = DimmerInfo.parse(m.data)!;
      expect(i.appVersionText, '0.1.0');
      expect(i.channels, 0);
      expect(i.has(DimmerCap.bootloader), isTrue);
      expect(i.has(DimmerCap.update), isTrue);
    });

    test('SET_CHANNEL: Kanaldatensatz nach Ausführung', () {
      final m = DimmerMessage.parse(
          hex('90 02 00 00 19 88 13 88 13 F4 01 00 FF FF FF FF'))!;
      expect(m.op, DimmerOp.setChannel);
      final c = ChannelRecord.parse(m.data)!;
      expect(c.channel, 0);
      expect(c.on, isTrue);
      expect(c.released, isTrue);
      expect(c.enabled, isTrue);
      expect(c.level, 5000);
      expect(c.last, 5000);
      expect(c.lowLight, 500);
      expect(c.hasFault, isFalse);
      expect(c.currentValid, isFalse);
    });

    test('SET_CHANNEL bei gesperrtem Kanal', () {
      final m = DimmerMessage.parse(
          hex('90 02 03 00 30 00 00 10 27 F4 01 00 00 00 00 00'))!;
      expect(m.status, DimmerStatus.notReady);
      final c = ChannelRecord.parse(m.data)!;
      expect(c.on, isFalse);
      expect(c.released, isFalse);
      expect(c.last, 10000);
      expect(c.currentValid, isTrue);
      expect(c.currentMa, 0);
    });

    test('GET_CONFIG und Rückschreiben', () {
      final m = DimmerMessage.parse(hex('A0 09 00 03 01 F4 01 88 13'))!;
      final cfg = ChannelConfig.parse(m.data)!;
      expect(cfg.channel, 3);
      expect(cfg.enabled, isTrue);
      expect(cfg.linear, isFalse);
      expect(cfg.onOff, isFalse);
      expect(cfg.lowLight, 500);
      expect(cfg.tripMa, 5000);
      expect(cfg.copyWith(enabled: false).encode(), hex('03 00 F4 01 88 13'));
      expect(cfg.copyWith(linear: true, onOff: true, tripMa: 2500).encode(),
          hex('03 0D F4 01 C4 09'));
    });

    test('Kanalname', () {
      final r = parseChannelName(hex('01 53 61 6C 6F 6E'))!;
      expect(r.$1, 1);
      expect(r.$2, 'Salon');
    });
  });

  group('Dimmer-Protokoll: Ereignisse', () {
    test('EVT_CHANNEL mit Strom', () {
      final m = DimmerMessage.parse(
          hex('41 00 00 39 88 13 88 13 F4 01 00 E8 03 D0 07'))!;
      expect(m.isEvent, isTrue);
      expect(m.op, DimmerOp.evtChannel);
      expect(m.seq, 0);
      final c = ChannelRecord.parse(m.data)!;
      expect(c.currentValid, isTrue);
      expect(c.currentMa, 1000);
      expect(c.peakMa, 2000);
    });

    test('zu kurze Pakete und Anfrage-Echo werden verworfen', () {
      expect(DimmerMessage.parse([0x81]), isNull);
      expect(DimmerMessage.parse([0x81, 0x01]), isNull);
      expect(DimmerMessage.parse([0x01, 0x01]), isNull);
    });
  });

  group('Dimmer-Protokoll: Anfragen', () {
    test('Argumente wie in der Doku', () {
      expect(DimmerArgs.setChannel(0, true, 5000), hex('00 01 88 13'));
      expect(DimmerArgs.setChannel(0, false, 0), hex('00 00 00 00'));
      expect(DimmerArgs.setAll(false, 0), hex('00 00 00'));
      expect(DimmerArgs.subscribe(1000), hex('E8 03'));
      expect(DimmerArgs.name('Salon'), hex('53 61 6C 6F 6E'));
      expect(DimmerArgs.setN2k(50, 1, 0), hex('32 01 00'));
      expect(DimmerArgs.start(true), hex('01'));
      expect(DimmerArgs.channelName(1, 'Salon'), hex('01 53 61 6C 6F 6E'));
      expect(DimmerArgs.factoryReset(2), hex('02 52 53 54'));
    });

    test('Eingabeprüfungen', () {
      expect(checkDeviceName('LED-Dimmer-3FA9C21B'), isNull);
      expect(checkDeviceName(''), isNotNull);
      expect(checkDeviceName(' Salon'), isNotNull);
      expect(checkDeviceName('Küche'), isNotNull);
      expect(checkDeviceName('x' * 25), isNotNull);
      expect(checkChannelName(''), isNull);
      expect(checkChannelName('Küchenlich'), isNotNull); // 11 Byte
      expect(checkChannelName('Küchenlic'), isNull); // 10 Byte
      expect(checkPin('012345'), isNull);
      expect(checkPin('12345'), isNotNull);
      expect(checkPin('12a456'), isNotNull);
    });
  });
}
