import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuellstand_app/core/github_releases.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_firmware.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_protocol.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_update.dart';

List<int> le32(int v) =>
    [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];
int u32(List<int> b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

/// Wie bootloader/tools/package_image.py: Kopf + Image.
Uint8List makeImage(List<int> data, int version, {int minBoot = 0x10000, int product = LdImage.product}) {
  final h = <int>[
    ...'LDIM'.codeUnits,
    ...le32(1),
    ...le32(product),
    ...le32(0x08012000),
    ...le32(version),
    ...le32(minBoot),
    ...le32(data.length),
    ...le32(crc32(data)),
  ];
  return Uint8List.fromList([...h, ...le32(crc32(h)), ...List.filled(12, 0), ...data]);
}

/// Simulierter Dimmer mit Bootloader (Schema 2 hinter Op 0x30).
class FakeDimmer implements DimmerUpdateTransport {
  FakeDimmer({required this.appVersion});

  int appVersion;
  int revision = 0;
  int? bootRevision;
  bool inBootloader = false;
  bool linkUp = true;
  int reconnects = 0;
  int? session;
  int expected = 0;
  List<int> written = [];
  int imageLength = 0;
  int imageCrc = 0;
  int imageVersion = 0;
  int dataCalls = 0;

  /// Bei diesen DATA-Aufrufen (1-basiert) geht die Antwort verloren,
  /// nachdem der Block geschrieben wurde.
  Set<int> dropReplyAt = {};

  @override
  int? get payload => 244;

  @override
  Future<void> reconnect() async {
    reconnects++;
    linkUp = true;
  }

  DimmerMessage reply(int seq, List<int> data) =>
      DimmerMessage.parse([0xB0, seq, 0, ...data])!;

  List<int> ctrl(int op, int ident, int result, [int b6 = 0, int b7 = 0]) =>
      [0xFA, 0x9F, 2, op | 0x80, ident, result, b6, b7];

  int seq = 0;

  @override
  Future<DimmerMessage> request(int op, List<int> args,
      {required bool repeatable, required Duration timeout}) async {
    if (!linkUp) throw StateError('getrennt');
    expect(op, DimmerOp.update);
    expect(args.sublist(0, 3), [0xFA, 0x9F, 2]);
    seq = (seq + 1) & 0xFF;
    final o = args[3];
    final id = args[4];
    switch (o) {
      case UpdOp.info:
        final mode = inBootloader ? (session != null ? 3 : 1) : 0;
        return reply(seq, [
          ...[0xFA, 0x9F, 2, 0x81, id, 0, mode, (inBootloader ? bootRevision ?? revision : revision) << 2],
          ...le32(revision == 1 ? 0x10300 : 0x10202),
          ...le32(appVersion),
          ...le32(0),
          ...le32(0xFFFFFFFF),
          128, 0,
        ]);
      case UpdOp.enter:
        expect(String.fromCharCodes(args.sublist(5)), 'UPD');
        inBootloader = true;
        linkUp = false; // Neustart
        return reply(seq, ctrl(o, id, 0, 1, 0xFF));
      case UpdOp.begin:
        expect(inBootloader, isTrue);
        expect(args.length, 5 + 1 + 48);
        final h = args.sublist(6);
        session = id;
        expected = 0;
        written = [];
        imageLength = u32(h, 24);
        imageCrc = u32(h, 28);
        imageVersion = u32(h, 16);
        return reply(seq, ctrl(o, id, 0));
      case UpdOp.data:
        dataCalls++;
        expect(id, session);
        final n = args[5];
        final off = u32(args, 6);
        final crc = u32(args, 10);
        final chunk = args.sublist(14);
        expect(chunk.length, n);
        expect(crc32(chunk), crc);
        if (off < expected) {
          return reply(seq, ctrl(o, id, 0, ((expected + 15) ~/ 16) & 0xFF,
              ((expected + 15) ~/ 16) >> 8));
        }
        if (off > expected) {
          final u = (expected + 15) ~/ 16;
          return reply(seq, ctrl(o, id, 3, u & 0xFF, u >> 8));
        }
        written.addAll(chunk);
        expected += n;
        if (dropReplyAt.contains(dataCalls)) {
          throw TimeoutException('Antwort verloren');
        }
        final u = (expected + 15) ~/ 16;
        return reply(seq, ctrl(o, id, 0, u & 0xFF, u >> 8));
      case UpdOp.finish:
        final ok = written.length == imageLength && crc32(written) == imageCrc;
        return reply(seq, ctrl(o, id, ok ? 0 : 4));
      case UpdOp.abort:
        session = null;
        return reply(seq, ctrl(o, id, 0));
      case UpdOp.boot:
        expect(String.fromCharCodes(args.sublist(5)), 'RUN');
        inBootloader = false;
        appVersion = imageVersion;
        session = null;
        linkUp = false;
        return reply(seq, ctrl(o, id, 0, 0, 0xFF));
    }
    fail('unbekannte Operation $o');
  }
}

void main() {
  test('Release first, debug only with developer options, even from cache', () {
    FirmwareAsset asset(String suffix) => FirmwareAsset(
        version: '0.2.1',
        releaseName: 'LED Dimmer v0.2.1',
        assetName: 'LED_Dimmer_app_v0.2.1$suffix.ldimg',
        url: 'https://example.org/fw',
        size: 100);
    final debug = asset('-dev'), release = asset('');
    final cache = [debug, asset('-unknown'), release];
    expect(dimmerFirmwareOptions(cache, developer: false), [release]);
    expect(dimmerFirmwareOptions(cache, developer: true), [release, debug]);
    expect(dimmerFirmwareOptions([debug], developer: false), isEmpty);
    expect(dimmerFirmwareOptions(cache, developer: false), [release]);
    expect(isDimmerDebugName(debug.assetName), isTrue);
    expect(isDimmerDebugName(release.assetName), isFalse);
  });

  test('Local image identifies debug independently of filename', () {
    LdImage image(String version) => LdImage.parse(
        makeImage('LED-Dimmer App $version'.codeUnits, 0x201));
    expect(image('0.2.1-dev').isDebug, isTrue);
    expect(image('0.2.1').isDebug, isFalse);
  });

  final rnd = Random(7);
  final data = List.generate(3000, (_) => rnd.nextInt(256));
  final file = makeImage(data, 0x00000202);

  group('LdImage', () {
    test('gültiges Image', () {
      final img = LdImage.parse(file);
      expect(img.versionText, '0.2.2');
      expect(img.payload.length, 3000);
      expect(img.header.length, 48);
    });

    test('beschädigte Dateien werden abgelehnt', () {
      final bad = Uint8List.fromList(file);
      bad[100] ^= 0xFF;
      expect(() => LdImage.parse(bad), throwsA(isA<DimmerUpdateError>()));
      final badHead = Uint8List.fromList(file);
      badHead[16] ^= 1; // Version geändert, Kopf-CRC passt nicht
      expect(() => LdImage.parse(badHead), throwsA(isA<DimmerUpdateError>()));
      expect(() => LdImage.parse(Uint8List(20)),
          throwsA(isA<DimmerUpdateError>()));
      final wrong = Uint8List.fromList(file);
      wrong[0] = 0x58;
      expect(() => LdImage.parse(wrong), throwsA(isA<DimmerUpdateError>()));
    });
  });

  group('DimmerUpdater', () {
    final newer = LdImage.parse(makeImage(data, 0x300,
        minBoot: 0x10300, product: LdImage.product061));
    test('Rev 0.6.1 akzeptiert passendes Image', () async {
      final dev = FakeDimmer(appVersion: 0x201)..revision = 1;
      await DimmerUpdater(dev, newer, onProgress: (_, __) {}).run();
      expect(dev.appVersion, 0x300);
    });
    test('Falsche Revision in beiden Richtungen vor ENTER ablehnen', () async {
      for (final rev in [0, 1, 2]) {
        final dev = FakeDimmer(appVersion: 0x201)..revision = rev;
        final up = DimmerUpdater(dev, rev == 0 ? newer : LdImage.parse(file),
            onProgress: (_, __) {});
        await expectLater(up.run(), throwsA(isA<DimmerUpdateError>()));
        expect(dev.inBootloader, isFalse);
        expect(dev.session, isNull);
      }
    });
    test('Andere Platine nach Reconnect vor BEGIN abweisen', () async {
      final dev = FakeDimmer(appVersion: 0x201)..revision = 1..bootRevision = 0;
      final up = DimmerUpdater(dev, newer, onProgress: (_, __) {});
      await expectLater(up.run(), throwsA(isA<DimmerUpdateError>()));
      expect(dev.session, isNull);
      expect(dev.written, isEmpty);
    });
    test('kompletter Ablauf aus der laufenden App', () async {
      final dev = FakeDimmer(appVersion: 0x00000201);
      final steps = <String>[];
      final up = DimmerUpdater(dev, LdImage.parse(file),
          onProgress: (s, _) => steps.add(s), random: Random(1));
      await up.run();
      expect(dev.written, data);
      expect(dev.appVersion, 0x00000202);
      expect(dev.reconnects, 2); // nach ENTER und nach BOOT
      expect(steps.last, contains('0.2.2'));
    });

    test('verlorene Antworten werden nachgeholt', () async {
      final dev = FakeDimmer(appVersion: 0x00000201)
        ..dropReplyAt = {3, 4, 10};
      final up = DimmerUpdater(dev, LdImage.parse(file),
          onProgress: (_, __) {}, random: Random(2));
      await up.run();
      expect(dev.written, data);
      expect(dev.appVersion, 0x00000202);
    });

    test('Gerät schon im Bootloader: kein ENTER', () async {
      final dev = FakeDimmer(appVersion: 0)..inBootloader = true;
      final up = DimmerUpdater(dev, LdImage.parse(file),
          onProgress: (_, __) {}, random: Random(3));
      await up.run();
      expect(dev.reconnects, 1); // nur nach BOOT
      expect(dev.appVersion, 0x00000202);
    });

    test('zu alter Bootloader wird vor dem Löschen erkannt', () async {
      final dev = FakeDimmer(appVersion: 0)..inBootloader = true;
      final img = LdImage.parse(makeImage(data, 0x00000300, minBoot: 0x00020000));
      final up = DimmerUpdater(dev, img, onProgress: (_, __) {});
      await expectLater(up.run(), throwsA(isA<DimmerUpdateError>()));
      expect(dev.session, isNull);
    });

    test('Abbrechen schickt ABORT', () async {
      final dev = FakeDimmer(appVersion: 0)..inBootloader = true;
      late DimmerUpdater up;
      up = DimmerUpdater(dev, LdImage.parse(file), onProgress: (s, p) {
        if (p > 0.3) up.cancel();
      });
      await expectLater(up.run(), throwsA(isA<DimmerUpdateError>()));
      expect(dev.session, isNull);
    });
  });
}
