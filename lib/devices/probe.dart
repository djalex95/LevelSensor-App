import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../core/device_type.dart';
import 'level_sensor/level_sensor_type.dart';
import 'level_sensor/sensor_ble.dart';
import 'level_sensor/protocol.dart';
import 'led_dimmer/dimmer_type.dart';
import 'led_dimmer/dimmer_protocol.dart';
import 'led_dimmer/dimmer_ble.dart';

bool isSensorResponse(String line) {
  if (RegExp(r'^BLV;\d+\.\d+\.\d+(;HWV=(1000|1001|1003)[A-Z]?)?$')
      .hasMatch(line)) {
    return true;
  }
  final status = SensorStatus.parse(line);
  return line.startsWith('STAT;') &&
      status?.version != null &&
      (status!.hwVariant == null ||
          hwVariantNames.containsKey(status.hwVariant));
}

/// Probe only on explicit selection. Never persist an unconfirmed guess.
Future<DeviceType> probeDevice(BluetoothDevice device) async {
  if (device.isConnected) throw StateError('Gerät ist bereits verbunden.');
  try {
    await device.connect(timeout: const Duration(seconds: 8), mtu: null);
    final services = await device.discoverServices();
    final dimmer = services.any(
      (v) => v.uuid == DimmerLink.proteusIV.serviceUuid,
    );
    final sensor = services.any(
      (v) => v.uuid == ProteusBle.proteusE.serviceUuid,
    );
    if (sensor == dimmer) {
      throw StateError('Kein eindeutiger Campertronic-Dienst.');
    }
    if (sensor) {
      final ble = ProteusBle();
      try {
        await ble.connect(device);
        final ver = await ble.exchange(
          () => ble.send('VER'),
          (s) =>
              s.startsWith('VER;') ||
              s.startsWith('BLV;') ||
              isSensorResponse(s),
          const Duration(seconds: 5),
        );
        if (!isSensorResponse(ver)) {
          await ble.exchange(
            () => ble.send('GET'),
            isSensorResponse,
            const Duration(seconds: 5),
          );
        }
        return const LevelSensorType();
      } finally {
        ble.dispose();
      }
    }
    final ble = DimmerLink();
    try {
      await ble.connect(device);
      final reply = await ble.request(DimmerOp.getInfo);
      if (!reply.ok || DimmerInfo.parse(reply.data) == null) {
        throw StateError('Keine Dimmer-Kennung.');
      }
      return const LedDimmerType();
    } finally {
      ble.dispose();
    }
  } finally {
    await device.disconnect();
  }
}
