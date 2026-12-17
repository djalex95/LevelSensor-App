import 'package:flutter_test/flutter_test.dart';
import 'package:fuellstand_app/devices/level_sensor/sensor_ble.dart';
import 'package:fuellstand_app/devices/level_sensor/sensor_connection.dart';

class RecordingBle extends ProteusBle {
  final calls = <String>[];
  @override
  Future<void> disconnect() async {
    calls.add('disconnect');
  }

  @override
  Future<bool> forgetBond() async {
    calls.add('forget');
    return true;
  }
}

void main() {
  testWidgets(
      'PIN reset cancels Android autoConnect before removing bond and pauses only this sensor',
      (tester) async {
    final transport = RecordingBle();
    final device =
        SensorConnection(id: 'a', name: 'Tank', transport: transport);
    final second = SensorConnection(id: 'b', name: 'Tank 2');
    device.autoPending = true;
    expect(await device.preparePairing(), isTrue);
    expect(device.autoPending, isFalse);
    expect(second.pairingPaused, isFalse);
    expect(await device.preparePairing(), isFalse);
    expect(transport.calls, ['disconnect', 'forget']);
    await tester.pump(const Duration(seconds: 19));
    expect(device.pairingPaused, isTrue);
    await device.connect();
    await device.connect(manual: true);
    expect(device.device, isNull);
    await tester.pump(const Duration(seconds: 1));
    expect(device.pairingPaused, isFalse);
    device.dispose();
    second.dispose();
  });

  testWidgets('Closing the sensor page does not leave a timer after disposal',
      (tester) async {
    final device =
        SensorConnection(id: 'c', name: 'Tank', transport: RecordingBle());
    await device.preparePairing();
    device.dispose();
    await tester.pump(const Duration(seconds: 21));
  });
}
