import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_connection.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_protocol.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_trace_page.dart';
import 'package:fuellstand_app/devices/led_dimmer/dimmer_trace.dart';

void main() {
  test('VIN-Trend dämpft kurze Einbrüche und behält Rohwerte', () {
    final w = TraceWindow(10, rolling: true);
    w.add(const TracePoint(0, 12850, 12900));
    w.add(const TracePoint(60000, 12640, 12968));
    final p = w.points.last;
    expect(p.trendMv, inInclusiveRange(12810, 12825));
    expect(p.low, 12640);
    expect(p.high, 12968);
    w.add(const TracePoint(660000, 11000, 11100));
    expect(w.points.last.trendMv, 11000);
    expect(voltageBounds(12850, 12640, 12968), (12250, 13250));
    expect(voltageBounds(12850, 10100, 13400), (10000, 13500));
    expect(voltageBounds(0, 0, 10), (0, 1000));
  });

  testWidgets('Zeitfenster wechseln und PWM nur als Einzelaufnahme anbieten', (
    tester,
  ) async {
    final c = DimmerConnection(id: 'test', name: 'Test');
    addTearDown(c.dispose);
    await tester.pumpWidget(MaterialApp(home: DimmerTracePage(conn: c)));
    expect(find.text('Die Aufnahme stoppt nach 10 s.'), findsOneWidget);
    expect(find.textContaining('Spannungstrend'), findsOneWidget);
    await tester.tap(find.text('Kurve glätten'));
    await tester.pumpAndSettle();
    expect(find.text('Tiefste Spannung je Intervall'), findsOneWidget);
    await tester.tap(find.text('30 s'));
    await tester.pumpAndSettle();
    expect(find.text('Die Aufnahme stoppt nach 30 s.'), findsOneWidget);
    await tester.tap(find.text('Live'));
    await tester.pumpAndSettle();
    expect(find.text('1 PWM-Periode'), findsNothing);
    expect(find.textContaining('Nach 30 s'), findsOneWidget);
    await tester.tap(find.text('60 s'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nach 60 s'), findsOneWidget);
    await tester.tap(find.text('Einzelaufnahme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 PWM-Periode'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Zeit in µs'), findsOneWidget);
  });

  for (final seconds in [10, 30, 60]) {
    test('Zeitfenster $seconds s füllt sich und rollt nur im Livemodus', () {
      for (final live in [false, true]) {
        final w = TraceWindow(seconds, rolling: live);
        for (var i = 0; i <= 20 * seconds; i++) {
          final more = w.add(
            TracePoint((4294967290 + i * 50) % 4294967296 * 1000, i, i + 1),
          );
          expect(more, live || i < 20 * seconds);
        }
        expect(w.points.first.us, 0);
        expect(w.points.last.us, seconds * 1000000);
        if (live) {
          w.add(TracePoint((seconds * 1000 + 44) * 1000, 0, 1));
          expect(w.points.first.us, 50000);
          expect(w.points.length, 20 * seconds + 1);
        }
      }
    });
  }
  test('Snapshot schneidet verspätete Punkte ab', () {
    final w = TraceWindow(10, rolling: false);
    for (var i = 0; i <= 9; i++) {
      expect(w.add(TracePoint(i * 1000000, 1, 2)), isTrue);
    }
    expect(w.add(const TracePoint(10012000, 1, 2)), isFalse);
    expect(w.points.last.us, 9000000);
  });
  test('Zeitlücke unterbricht Liveaufnahme', () {
    final w = TraceWindow(10, rolling: true);
    w.add(const TracePoint(0, 1, 2));
    expect(() => w.add(const TracePoint(3001000, 1, 2)), throwsStateError);
  });

  test('Eine Linie erhält Spannungseinbrüche und Stromspitzen', () {
    const dip = TracePoint(200000, 9800, 12400);
    expect(dip.plotValue(current: false), 9800);
    const pwm = TracePoint(200000, 0, 1800);
    expect(pwm.plotValue(current: true), 1800);
  });
  for (final hw061 in [false, true]) {
    testWidgets('Messkanäle für Rev. ${hw061 ? "0.6.1" : "0.5"}', (
      tester,
    ) async {
      final c = DimmerConnection(id: 'test', name: 'Test')
        ..info = DimmerInfo(
          protocol: 1,
          appVersion: 0,
          bootVersion: 0,
          serial: 1,
          channels: 4,
          caps: DimmerCap.trace | (hw061 ? DimmerCap.hw061 : 0),
        );
      for (var ch = 0; ch < 4; ch++) {
        c.configs[ch] = ChannelConfig(
          channel: ch,
          flags: 1,
          lowLight: 500,
          tripMa: 3000,
        );
      }
      addTearDown(c.dispose);
      await tester.pumpWidget(MaterialApp(home: DimmerTracePage(conn: c)));
      final dropdown = tester.widget<DropdownButton<int>>(
        find.byType(DropdownButton<int>),
      );
      expect(dropdown.items!.length, hw061 ? 6 : 2);
      await tester.tap(find.text('Spannung VIN 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Spannung VIN 2').last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButton<int>>(find.byType(DropdownButton<int>))
            .value,
        1,
      );
    });
  }
  test('Einzelaufnahme liest Blöcke mit Punktoffset', () async {
    final trace = DimmerTrace((args, retry) async {
      if (args.first == 0) {
        expect(args, [0, 5]);
        expect(retry, false);
        return [9];
      }
      expect(retry, true);
      expect(args, [2, 9, args[2], 0]);
      return args[2] == 0 ? [2, 0, 20, 0, 0x10, 0x27] : [2, 0, 40, 0, 0, 0];
    });
    final data = await trace.capture(await trace.start(5, false), () => false);
    expect(data.map((p) => p.us), [20, 40]);
    expect(data.map((p) => p.low), [10000, 0]);
  });
  test('Unvollständige und rückwärts laufende Messreihen ablehnen', () async {
    for (final d in [
      [1, 0, 1],
      [2, 0, 9, 0, 0, 0, 8, 0, 0, 0],
      [0, 0, 1, 0, 1, 0],
    ]) {
      await expectLater(
        DimmerTrace((a, r) async => d).capture(1, () => false),
        throwsFormatException,
      );
    }
  });
  test('Live übernimmt Zeit und beide Extremwerte ohne Wiederholung', () async {
    final p = await DimmerTrace((a, r) async {
      expect(a, [3, 7]);
      expect(r, false);
      return [1, 0, 1, 0, 0x10, 0x27, 0xe0, 0x2e];
    }).read(7);
    expect(p.us, 65537000);
    expect(p.low, 10000);
    expect(p.high, 12000);
  });
}
