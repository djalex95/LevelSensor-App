import '../core/device_type.dart';
import 'led_dimmer/dimmer_type.dart';
import 'level_sensor/level_sensor_type.dart';

/// Alle Gerätetypen der App. Der erste Eintrag ist der Standardtyp für
/// gespeicherte Geräte ohne Typkennung (Altbestand).
const List<DeviceType> deviceTypes = [
  LevelSensorType(),
  LedDimmerType(),
];

/// CAN-only products must never be treated as BLE endpoints.
enum CanProduct {
  relay(2002, 'CAN Relay', 4);
  const CanProduct(this.board, this.name, this.channels);
  final int board;
  final String name;
  final int channels;
  bool get supportsBle => false;
  bool get supportsBleUpdate => false;
}
