import '../core/device_type.dart';
import 'led_dimmer/dimmer_type.dart';
import 'level_sensor/level_sensor_type.dart';

/// Alle Gerätetypen der App. Der erste Eintrag ist der Standardtyp für
/// gespeicherte Geräte ohne Typkennung und für Suchergebnisse, die kein
/// Typ sicher erkennt (siehe DeviceRegistry).
const List<DeviceType> deviceTypes = [
  LevelSensorType(),
  LedDimmerType(),
];
