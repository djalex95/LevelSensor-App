import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuellstand_app/devices/level_sensor/sensor_ble.dart';
import 'package:fuellstand_app/devices/level_sensor/sensor_connection.dart';

class RecordingBle extends ProteusBle {
  final calls = <String>[];
  Completer<bool>? removing;
  @override
  Future<void> disconnect() async {
    calls.add('disconnect');
  }

  @override
  Future<bool> forgetBond() async {
    calls.add('forget');
    return await removing?.future ?? true;
  }
}

void main() {
  testWidgets('Slow Android bond removal delays reconnect exactly once',
      (tester) async {
    final transport = RecordingBle()..removing = Completer<bool>();
    final sensor =
        SensorConnection(id: 'd', name: 'Tank', transport: transport);
    var resumes = 0;
    sensor.onReconnectReady = () => resumes++;
    final result = sensor.preparePairing();
    await tester.pump(const Duration(seconds: 5));
    expect(resumes, 0);
    expect(sensor.pairingPaused, isTrue);
    expect(sensor.pairingHint, 'Alte Kopplung wird entfernt …');
    transport.removing!.complete(true);
    expect(await result, isTrue);
    expect(resumes, 1);
    expect(sensor.pairingPaused, isFalse);
    sensor.dispose();
  });

  testWidgets(
      'PIN reset cancels Android autoConnect before removing bond and pauses only this sensor',
      (tester) async {
    final transport = RecordingBle();
    final device =
        SensorConnection(id: 'a', name: 'Tank', transport: transport);
    final second = SensorConnection(id: 'b', name: 'Tank 2');
    var resumes = 0;
    device.onReconnectReady = () => resumes++;
    device.autoPending = true;
    expect(await device.preparePairing(), isTrue);
    expect(device.autoPending, isFalse);
    expect(second.pairingPaused, isFalse);
    expect(second.awaitingPairingStatus, isFalse);
    expect(await device.preparePairing(), isFalse);
    expect(transport.calls, ['disconnect', 'forget']);
    expect(device.pairingHint, 'BLE startet neu …');
    await tester.pump(const Duration(milliseconds: 4999));
    expect(resumes, 0);
    expect(device.pairingPaused, isTrue);
    await device.connect();
    await device.connect(manual: true);
    expect(device.device, isNull);
    await tester.pump(const Duration(milliseconds: 1));
    expect(resumes, 1);
    expect(device.pairingPaused, isFalse);
    expect(device.awaitingPairingStatus, isTrue);
    device.dispose();
    second.dispose();
  });

  testWidgets('Closing the sensor page does not leave a timer after disposal',
      (tester) async {
    final device =
        SensorConnection(id: 'c', name: 'Tank', transport: RecordingBle());
    await device.preparePairing();
    device.dispose();
    await tester.pump(const Duration(seconds: 6));
  });
}
