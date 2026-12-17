import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'debug_log.dart';
import 'device_connection.dart';
import 'device_type.dart';

/// Verwaltet die bekannten Geräte aller Typen: Persistenz
/// (SharedPreferences), gleichzeitige Verbindungen und periodisches
/// Wiederverbinden.
class DeviceRegistry extends ChangeNotifier {
  DeviceRegistry(this.types) {
    assert(types.isNotEmpty);
    // Frische Advertisements sind die verlässlichste Namensquelle: Androids
    // platformName-Cache liefert nach einem Umbenennen/Werksreset oft noch
    // den alten Namen. Läuft irgendwo ein Scan (Sensor-hinzufügen-Dialog
    // oder refreshNamesFromScan), ziehen bekannte Sensoren ohne
    // gespeicherten Namen ihren Anzeigenamen hier automatisch nach.
    _scanSub = FlutterBluePlus.scanResults.listen((results) {
      var changed = false;
      for (final r in results) {
        final s = byId(r.device.remoteId.str);
        if (s == null) continue;
        final adv = r.advertisementData.advName;
        if (adv.isEmpty || adv == s.displayName) continue;
        if (s.nameFromDevice) {
          continue; // gespeicherter Name ist die Wahrheit (z. B. NAME-Abfrage)
        }
        s.displayName = adv;
        changed = true;
      }
      if (changed) {
        save();
        notifyListeners();
      }
    });
  }

  /// Alle bekannten Gerätetypen. Der erste ist der Standard für
  /// gespeicherte Einträge ohne Typ (Listen aus App-Versionen, die nur den
  /// Füllstandsensor kannten).
  final List<DeviceType> types;

  final List<DeviceConnection> devices = [];
  Timer? _reconnectTimer;
  StreamSubscription<List<ScanResult>>? _scanSub;

  /// true, während die App im Hintergrund ist und die Sensoren bewusst
  /// freigegeben wurden (siehe suspend()). Unterdrückt den Auto-Reconnect,
  /// damit ein Handy den einzeln koppelbaren Sensor nicht blockiert.
  bool _suspended = false;
  bool get suspended => _suspended;

  /// Kurzen Scan starten, um Anzeigenamen bekannter Sensoren aufzufrischen
  /// (z. B. nach einem Werksreset: der Sensor advertised wieder als
  /// "LevelSense-<UID>"). Die Übernahme erledigt der scanResults-Listener.
  Future<void> refreshNamesFromScan() async {
    if (FlutterBluePlus.isScanningNow) return;
    try {
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 8));
    } catch (_) {/* z. B. Bluetooth aus – dann eben beim nächsten Scan */}
  }

  /// Sensor, auf dem gerade ein Firmware-Update läuft (global max. eines –
  /// zwei parallele OTA-Transfers will man nicht).
  DeviceConnection? dfuActive;

  static const _prefKnown = 'known_sensors';
  // Alt-Schlüssel (Einzelsensor bis App 1.4.5) – werden einmalig migriert.
  static const _prefLastId = 'last_device_id';
  static const _prefLastName = 'last_device_name';

  /// Gerätetyp zu einer gespeicherten Kennung; unbekannt oder fehlend ->
  /// Standardtyp.
  DeviceType typeOf(String? kind) {
    for (final t in types) {
      if (t.kind == kind) return t;
    }
    return types.first;
  }

  /// Gerätetyp zu einem Suchergebnis. Erkennt kein Typ das Gerät sicher,
  /// gilt der Standardtyp - der Füllstandsensor wirbt mit dem Namen, den
  /// ihm der Nutzer gegeben hat, und ist daran nicht zu erkennen.
  DeviceType typeForScan(ScanResult r) {
    for (final t in types) {
      if (t.matchesScan(r)) return t;
    }
    return types.first;
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefKnown);
    if (raw != null && raw.isNotEmpty) {
      try {
        for (final e in (jsonDecode(raw) as List)) {
          _add(e['id'] as String, (e['name'] as String?) ?? '',
              typeOf(e['kind'] as String?));
        }
      } catch (_) {/* kaputte Prefs -> leer starten */}
    } else {
      // Migration: zuletzt verbundener Sensor aus App <= 1.4.5.
      final id = prefs.getString(_prefLastId);
      if (id != null && id.isNotEmpty) {
        _add(id, prefs.getString(_prefLastName) ?? '', types.first);
        await save();
      }
    }
    notifyListeners();
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _prefKnown,
        jsonEncode([
          for (final s in devices)
            {'id': s.id, 'name': s.displayName, 'kind': s.kind}
        ]));
  }

  DeviceConnection _add(String id, String name, DeviceType type) {
    final conn = type.create(id, name.isNotEmpty ? name : id);
    conn.onNameChanged = (_) {
      save();
    };
    // Resume immediately after a BLE restart instead of waiting up to
    // five more seconds for the registry's periodic scan.
    conn.onReconnectReady = () {
      if (_suspended || dfuActive != null || !devices.contains(conn) ||
          conn.connected || conn.connecting || conn.autoPending ||
          conn.dfuRunning || !conn.retryDue) return;
      conn.connect().catchError((_) {});
    };
    conn.addListener(notifyListeners);
    devices.add(conn);
    return conn;
  }

  DeviceConnection? byId(String id) {
    for (final s in devices) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Gerät in die Liste aufnehmen (oder das vorhandene liefern).
  DeviceConnection addDevice(String id, String name, DeviceType type) {
    final existing = byId(id);
    if (existing != null) return existing;
    final conn = _add(id, name, type);
    save();
    notifyListeners();
    return conn;
  }

  /// Reihenfolge auf der Startseite ändern (Indizes wie bei
  /// ReorderableListView: [newIndex] zählt vor dem Entfernen).
  void reorder(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= devices.length) return;
    if (newIndex > oldIndex) newIndex--;
    newIndex = newIndex.clamp(0, devices.length - 1);
    if (newIndex == oldIndex) return;
    final d = devices.removeAt(oldIndex);
    devices.insert(newIndex, d);
    save();
    notifyListeners();
  }

  Future<void> removeDevice(DeviceConnection conn) async {
    devices.remove(conn);
    await save();
    try {
      await conn.disconnect();
    } catch (_) {}
    conn.removeListener(notifyListeners);
    conn.dispose();
    notifyListeners();
  }

  /// Beim App-Start alle bekannten Sensoren verbinden und getrennte danach
  /// zügig (alle 5 s) erneut versuchen. Ein laufender Versuch blockiert nicht
  /// (connecting-Guard in connect()); zusammen mit dem aktiven Trennen beim
  /// App-Schließen advertised der Sensor beim nächsten Öffnen schon wieder,
  /// sodass der erste Versuch meist sofort greift.
  void start() {
    connectKnown();
    _reconnectTimer ??= Timer.periodic(const Duration(seconds: 5), (_) {
      if (_suspended) return; // App im Hintergrund -> Sensor bewusst freigeben
      if (dfuActive != null) return; // während OTA nichts anfassen
      for (final s in devices) {
        if (s.connected || s.connecting) continue;
        if (s.autoPending) {
          // OS-autoConnect läuft; nur eingreifen, wenn er hängt
          if (s.autoStale) s.kickReconnect();
        } else if (s.retryDue) {
          s.connect().catchError((_) {});
        }
      }
    });
  }

  /// Erst nachsehen, wer ueberhaupt da ist, dann verbinden.
  ///
  /// Ohne diesen Suchlauf bekommt JEDER bekannte Sensor einen direkten
  /// Verbindungsversuch, und ein ausgeschalteter belegt damit den Initiator
  /// des Bluetooth-Controllers bis zum Zeitlimit. Da der immer nur eine
  /// Verbindung gleichzeitig anbahnen kann, warten die erreichbaren
  /// Sensoren so lange mit. Ein Suchlauf von drei Sekunden ersetzt diese
  /// unbestimmte Wartezeit durch eine feste und kurze.
  Future<void> connectKnown() async {
    if (_suspended || dfuActive != null || devices.isEmpty) return;
    if (devices.length == 1) {
      /* Bei einem einzigen Sensor gibt es niemanden, den ein Fehlversuch
       * aufhalten koennte - da waere der Suchlauf nur drei Sekunden
       * Verzoegerung fuer nichts. */
      final only = devices.first;
      if (!only.connected && !only.connecting && !only.dfuRunning) {
        only.connect().catchError((_) {});
      }
      return;
    }
    final present = await _scanForKnown();
    if (_suspended || dfuActive != null) return;
    for (final s in devices) {
      if (s.connected || s.connecting || s.dfuRunning) continue;
      /* Nicht gesehen heisst nicht "gibt es nicht": ein Sensor, der gerade
       * mit einem anderen Handy verbunden ist, wirbt nicht. Auch der ist
       * beim Betriebssystem besser aufgehoben als in einem direkten
       * Versuch, der ins Zeitlimit laeuft. */
      s.preferAuto = !present.contains(s.id);
      s.connect().catchError((_) {});
    }
  }

  /// Kurzer Suchlauf: welche der bekannten Sensoren sind gerade in der Luft?
  Future<Set<String>> _scanForKnown(
      {Duration dauer = const Duration(seconds: 3)}) async {
    final seen = <String>{};
    var startedHere = false;
    StreamSubscription<List<ScanResult>>? sub;
    try {
      sub = FlutterBluePlus.scanResults.listen((results) {
        for (final r in results) {
          seen.add(r.device.remoteId.str);
        }
      });
      if (!FlutterBluePlus.isScanningNow) {
        await FlutterBluePlus.startScan(timeout: dauer);
        startedHere = true;
      }
      await Future<void>.delayed(dauer);
    } catch (e) {
      /* Bluetooth aus, Berechtigung fehlt: dann eben ohne Vorwissen -
       * verbunden wird trotzdem, nur ohne die Abkuerzung. */
      DebugLog.add('Suchlauf vor dem Verbinden nicht moeglich: $e');
    } finally {
      await sub?.cancel();
      try {
        if (startedHere && FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
      } catch (_) {}
    }
    return seen;
  }

  /// Alle Verbindungen aktiv trennen (beim Beenden der App).
  void disconnectAll() {
    for (final s in devices) {
      s.disconnect().catchError((_) {});
    }
  }

  /// App ist (länger) im Hintergrund: Sensoren freigeben, damit sie nicht von
  /// diesem Handy blockiert werden (der Proteus lässt nur EINE Verbindung zu).
  /// Der Auto-Reconnect pausiert, bis resume() aufgerufen wird. Ein laufendes
  /// OTA wird nicht unterbrochen.
  void suspend() {
    if (_suspended || dfuActive != null) return;
    _suspended = true;
    for (final s in devices) {
      s.disconnect().catchError((_) {});
    }
    notifyListeners();
  }

  /// App ist wieder im Vordergrund: Auto-Reconnect fortsetzen und bekannte
  /// Sensoren sofort neu verbinden (statt bis zum nächsten Timer-Tick zu warten).
  void resume() {
    if (!_suspended) return;
    _suspended = false;
    connectKnown();
    notifyListeners();
  }

  @override
  void dispose() {
    _suspended = true;
    _reconnectTimer?.cancel();
    _scanSub?.cancel();
    for (final s in devices) {
      s.removeListener(notifyListeners);
      s.dispose();
    }
    super.dispose();
  }
}
