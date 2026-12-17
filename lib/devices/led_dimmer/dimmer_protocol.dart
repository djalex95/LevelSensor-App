import 'dart:convert';
import 'dart:typed_data';

/// BLE-App-Protokoll des LED-Dimmers, Version 1.
///
/// Quelle: LED_DIMMER_FW/docs/BLE_APP_PROTOCOL.md (Firmware-Repository).
/// Eine Nachricht ist genau ein GATT-Paket, Mehrbyte-Werte little endian.
/// Anfrage: Op, Seq, Argumente. Antwort: Op|0x80, Seq, Status, Daten.
/// Ereignis: 0x40..0x7F, Zähler, Daten.
///
/// Diese Datei ist reines Dart ohne BLE, damit sie sich mit den Beispielen
/// aus der Doku testen lässt (test/dimmer_protocol_test.dart).
class DimmerOp {
  static const trace = 0x33;
  DimmerOp._();
  static const getInfo = 0x01;
  static const getStatus = 0x02;
  static const getChannel = 0x03;
  static const getChannels = 0x04;
  static const subscribe = 0x05;
  static const setChannel = 0x10;
  static const setAll = 0x11;
  static const resetFault = 0x12;
  static const unlock = 0x13;
  static const getConfig = 0x20;
  static const setConfig = 0x21;
  static const getName = 0x22;
  static const setName = 0x23;
  static const getN2k = 0x24;
  static const setN2k = 0x25;
  static const setPin = 0x26;
  static const factoryReset = 0x27;
  static const getSecurity = 0x28;
  static const getPwm = 0x29;
  static const setPwm = 0x2A;
  static const getHwTrip = 0x2B;
  static const getStart = 0x2D;
  static const setStart = 0x2E;
  static const update = 0x30;
  static const getChName = 0x31;
  static const setChName = 0x32;

  static const evtChannel = 0x41;
  static const evtStatus = 0x42;
}

/// Statuscodes der Antworten (Abschnitt 3 der Protokoll-Doku).
class DimmerStatus {
  DimmerStatus._();
  static const ok = 0;
  static const invalid = 1;
  static const locked = 2;
  static const notReady = 3;
  static const ioError = 4;
  static const unknownOp = 5;
  static const badLength = 6;
  static const busy = 7;
  static const notSupported = 8;
  static const authRequired = 9;
  static const storageError = 10;
  static const disabled = 11;
  static const tooLong = 12;

  /// Text für Meldungen an den Nutzer.
  static String text(int s) => switch (s) {
        ok => 'OK',
        invalid => 'Ungültiger Wert',
        locked => 'Kanal hat einen gespeicherten Fehler',
        notReady => 'Kanal gesperrt (nicht freigegeben)',
        ioError => 'Hardware hat den Befehl abgelehnt',
        unknownOp => 'Befehl unbekannt (Firmware zu alt?)',
        badLength => 'Falsche Nachrichtenlänge',
        busy => 'Dimmer beschäftigt',
        notSupported => 'In dieser Firmware nicht verfügbar',
        authRequired => 'Kopplung nötig',
        storageError => 'Einstellungsspeicher nicht nutzbar',
        disabled => 'Kanal ist deaktiviert',
        tooLong => 'Antwort zu lang (MTU)',
        _ => 'Status $s',
      };
}

/// Fähigkeiten aus GET_INFO.
class DimmerCap {
  static const trace = 1 << 7;
  DimmerCap._();
  static const current = 1 << 0;
  static const bringupLock = 1 << 1;
  static const config = 1 << 2;
  static const update = 1 << 3;
  static const pin = 1 << 4;
  static const bootloader = 1 << 5;
  static const hw061 = 1 << 6;
}

/// Anzahl Kanäle des Dimmers (CH1..CH4).
const int dimmerChannels = 4;

/// Helligkeit in 0,01 %: 100..10000.
const int levelMin = 100;
const int levelMax = 10000;

/// Auslösestrom in mA: 500..9500 in 100-mA-Schritten.
const int tripMinMa = 500;
const int tripMaxMa = 9500;
const int tripStepMa = 100;

/// Ungültiger Strom- oder Spannungswert.
const int dimmerUnknown = 0xFFFF;

int _u16(List<int> b, int o) => b[o] | (b[o + 1] << 8);
int _u32(List<int> b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
List<int> _le16(int v) => [v & 0xFF, (v >> 8) & 0xFF];

/// Version 0x00MMmmpp als "M.m.p".
String dimmerVersion(int v) =>
    '${(v >> 16) & 0xFF}.${(v >> 8) & 0xFF}.${v & 0xFF}';

// ----------------------------------------------------------------------
// Nachrichten zerlegen
// ----------------------------------------------------------------------

/// Eine empfangene Nachricht: Antwort oder Ereignis.
class DimmerMessage {
  DimmerMessage._(this.op, this.seq, this.status, this.data, this.isEvent);

  /// Anfrage-Op (ohne Bit 7) bzw. Ereigniscode.
  final int op;

  /// Seq der Antwort bzw. Zähler des Ereignisses.
  final int seq;

  /// Status der Antwort; bei Ereignissen 0.
  final int status;

  /// Antwortdaten bzw. Ereignisdaten.
  final Uint8List data;

  final bool isEvent;

  bool get ok => status == DimmerStatus.ok;

  /// null bei unbrauchbaren Paketen (zu kurz, Anfrage-Echo).
  static DimmerMessage? parse(List<int> p) {
    if (p.length < 2) return null;
    final b0 = p[0];
    if (b0 & 0x80 != 0) {
      if (p.length < 3) return null;
      return DimmerMessage._(b0 & 0x7F, p[1], p[2],
          Uint8List.fromList(p.sublist(3)), false);
    }
    if (b0 >= 0x40) {
      return DimmerMessage._(
          b0, p[1], 0, Uint8List.fromList(p.sublist(2)), true);
    }
    return null;
  }
}

/// GET_INFO (16 Byte).
class DimmerInfo {
  const DimmerInfo({
    required this.protocol,
    required this.appVersion,
    required this.bootVersion,
    required this.serial,
    required this.channels,
    required this.caps,
  });

  final int protocol;
  final int appVersion;
  final int bootVersion;
  final int serial;
  final int channels;
  final int caps;

  static const int size = 16;

  static DimmerInfo? parse(List<int> d) {
    if (d.length < size) return null;
    return DimmerInfo(
      protocol: d[0],
      appVersion: _u32(d, 1),
      bootVersion: _u32(d, 5),
      serial: _u32(d, 9),
      channels: d[13],
      caps: _u16(d, 14),
    );
  }

  bool has(int cap) => caps & cap != 0;

  /// Seriennummer als 8 Hex-Zeichen, z. B. 3FA9C21B.
  String get serialHex =>
      serial.toRadixString(16).toUpperCase().padLeft(8, '0');

  String get appVersionText => dimmerVersion(appVersion);
  String get bootVersionText => dimmerVersion(bootVersion);
}

/// Statusdatensatz (12 Byte), GET_STATUS und EVT_STATUS.
class DimmerDeviceStatus {
  const DimmerDeviceStatus({
    required this.flags,
    required this.uptimeS,
    required this.vin1Mv,
    required this.vin2Mv,
    required this.storage,
    required this.n2kAddress,
  });

  final int flags;
  final int uptimeS;
  final int vin1Mv;
  final int vin2Mv;
  final int storage;
  final int n2kAddress;

  static const int size = 12;

  static const flagStorageError = 1 << 0;
  static const flagCanError = 1 << 1;
  static const flagN2kClaimed = 1 << 2;
  static const flagBringupLock = 1 << 3;
  static const flagFault = 1 << 4;

  static DimmerDeviceStatus? parse(List<int> d) {
    if (d.length < size) return null;
    return DimmerDeviceStatus(
      flags: _u16(d, 0),
      uptimeS: _u32(d, 2),
      vin1Mv: _u16(d, 6),
      vin2Mv: _u16(d, 8),
      storage: d[10],
      n2kAddress: d[11],
    );
  }

  bool has(int flag) => flags & flag != 0;
}

/// Kanaldatensatz (13 Byte).
class ChannelRecord {
  const ChannelRecord({
    required this.channel,
    required this.flags,
    required this.level,
    required this.last,
    required this.lowLight,
    required this.faults,
    required this.currentMa,
    required this.peakMa,
  });

  final int channel;
  final int flags;

  /// Angesteuerte Helligkeit in 0,01 % (0 = aus).
  final int level;

  /// Letzte Helligkeit, auch im ausgeschalteten Zustand.
  final int last;
  final int lowLight;

  /// Fehlerbits, 0 = kein Fehler.
  final int faults;
  final int currentMa;
  final int peakMa;

  static const int size = 13;

  static const flagOn = 1 << 0;
  static const flagRestorePending = 1 << 2;
  static const flagReleased = 1 << 3;
  static const flagEnabled = 1 << 4;
  static const flagCurrentValid = 1 << 5;

  static const faultOvercurrent = 1 << 0;
  static const faultDriver = 1 << 1;
  static const faultSwitch = 1 << 2;

  static ChannelRecord? parse(List<int> d, [int o = 0]) {
    if (d.length < o + size) return null;
    return ChannelRecord(
      channel: d[o],
      flags: d[o + 1],
      level: _u16(d, o + 2),
      last: _u16(d, o + 4),
      lowLight: _u16(d, o + 6),
      faults: d[o + 8],
      currentMa: _u16(d, o + 9),
      peakMa: _u16(d, o + 11),
    );
  }

  /// Alle Datensätze aus GET_CHANNELS.
  static List<ChannelRecord> parseAll(List<int> d) {
    final out = <ChannelRecord>[];
    for (var o = 0; o + size <= d.length; o += size) {
      out.add(parse(d, o)!);
    }
    return out;
  }

  bool get on => flags & flagOn != 0;
  bool get released => flags & flagReleased != 0;
  bool get enabled => flags & flagEnabled != 0;
  bool get currentValid =>
      flags & flagCurrentValid != 0 && currentMa != dimmerUnknown;
  bool get hasFault => faults != 0;

  /// Fehlerbits als Text, z. B. "Überstrom, Treiberfehler".
  String get faultText => [
        if (faults & faultOvercurrent != 0) 'Überstrom',
        if (faults & faultDriver != 0) 'Treiberfehler',
        if (faults & faultSwitch != 0) 'Ausgang schaltet nicht',
      ].join(', ');
}

/// Konfigurationsdatensatz eines Kanals (6 Byte).
class ChannelConfig {
  const ChannelConfig({
    required this.channel,
    required this.flags,
    required this.lowLight,
    required this.tripMa,
  });

  final int channel;
  final int flags;

  /// Low-Light in 0,01 % (100..10000).
  final int lowLight;

  /// Auslösestrom in mA (500..9500, 100-mA-Schritte).
  final int tripMa;

  static const int size = 6;

  static const flagEnabled = 1 << 0;
  static const flagLinear = 1 << 2;
  static const flagOnOff = 1 << 3;

  static ChannelConfig? parse(List<int> d) {
    if (d.length < size) return null;
    return ChannelConfig(
      channel: d[0],
      flags: d[1],
      lowLight: _u16(d, 2),
      tripMa: _u16(d, 4),
    );
  }

  bool get enabled => flags & flagEnabled != 0;
  bool get linear => flags & flagLinear != 0;
  bool get onOff => flags & flagOnOff != 0;

  ChannelConfig copyWith({
    bool? enabled,
    bool? linear,
    bool? onOff,
    int? lowLight,
    int? tripMa,
  }) {
    var f = flags;
    void set(int bit, bool? v) {
      if (v == null) return;
      f = v ? (f | bit) : (f & ~bit);
    }

    set(flagEnabled, enabled);
    set(flagLinear, linear);
    set(flagOnOff, onOff);
    return ChannelConfig(
      channel: channel,
      flags: f,
      lowLight: lowLight ?? this.lowLight,
      tripMa: tripMa ?? this.tripMa,
    );
  }

  List<int> encode() =>
      [channel, flags, ..._le16(lowLight), ..._le16(tripMa)];
}

/// NMEA-2000-Datensatz (19 Byte).
class DimmerN2k {
  const DimmerN2k({
    required this.address,
    required this.preferred,
    required this.deviceInstance,
    required this.systemInstance,
    required this.state,
    required this.name,
    required this.manufacturer,
    required this.uniqueNumber,
  });

  final int address;
  final int preferred;
  final int deviceInstance;
  final int systemInstance;
  final int state;

  /// 64-Bit-NAME als Hex-Text (16 Zeichen), damit es auch im Web passt.
  final String name;
  final int manufacturer;
  final int uniqueNumber;

  static const int size = 19;

  static DimmerN2k? parse(List<int> d) {
    if (d.length < size) return null;
    final nameHex = [
      for (var i = 12; i >= 5; i--) d[i].toRadixString(16).padLeft(2, '0')
    ].join().toUpperCase();
    return DimmerN2k(
      address: d[0],
      preferred: d[1],
      deviceInstance: d[2],
      systemInstance: d[3],
      state: d[4],
      name: nameHex,
      manufacturer: _u16(d, 13),
      uniqueNumber: _u32(d, 15),
    );
  }

  String get stateText => switch (state) {
        0 => 'Adresse wird beansprucht',
        1 => 'Address Claim wartet',
        2 => 'bereit',
        3 => 'keine Adresse frei',
        4 => 'NAME doppelt',
        _ => 'Zustand $state',
      };
}

/// GET_SECURITY (3 Byte).
class DimmerSecurity {
  const DimmerSecurity(
      {required this.secFlags, required this.bonds, required this.flags});

  final int secFlags;

  /// Gespeicherte Kopplungen im Modul, 255 = unbekannt.
  final int bonds;
  final int flags;

  static DimmerSecurity? parse(List<int> d) {
    if (d.length < 3) return null;
    return DimmerSecurity(secFlags: d[0], bonds: d[1], flags: d[2]);
  }

  bool get pinRequired => secFlags != 0;
  bool get factoryPin => flags & 0x01 != 0;
}

/// GET_CH_NAME: Kanal + Name (UTF-8).
(int, String)? parseChannelName(List<int> d) {
  if (d.isEmpty) return null;
  return (d[0], utf8.decode(d.sublist(1), allowMalformed: true));
}

// ----------------------------------------------------------------------
// Anfragen bauen (ohne Op und Seq, die setzt der Link)
// ----------------------------------------------------------------------

class DimmerArgs {
  DimmerArgs._();

  static List<int> channel(int ch) => [ch];

  static List<int> subscribe(int intervalMs) => _le16(intervalMs);

  /// [level] 100..10000, oder 0 = beim Einschalten LAST verwenden.
  static List<int> setChannel(int ch, bool on, int level) =>
      [ch, on ? 1 : 0, ..._le16(level)];

  static List<int> setAll(bool on, int level) => [on ? 1 : 0, ..._le16(level)];

  static List<int> name(String name) => ascii.encode(name);

  static List<int> setN2k(int address, int deviceInstance, int systemInstance) =>
      [address, deviceInstance, systemInstance];

  static List<int> pin(String pin) => ascii.encode(pin);

  /// Stufe 1..3 (A..C) + Schutzwort "RST".
  static List<int> factoryReset(int level) => [level, ...ascii.encode('RST')];

  static List<int> pwm(int hz) => _le16(hz);

  static List<int> start(bool allOff) => [allOff ? 1 : 0];

  static List<int> channelName(int ch, String name) => [ch, ...utf8.encode(name)];
}

// ----------------------------------------------------------------------
// Prüfungen für Eingaben (wie in der Firmware)
// ----------------------------------------------------------------------

/// Gerätename: 1..24 druckbare ASCII-Zeichen, kein Leerzeichen am Rand.
/// null = gültig, sonst Grund.
String? checkDeviceName(String n) {
  if (n.isEmpty) return 'Name darf nicht leer sein.';
  if (n.length > 24) return 'Höchstens 24 Zeichen.';
  if (n.trim() != n) return 'Kein Leerzeichen am Anfang oder Ende.';
  for (final c in n.codeUnits) {
    if (c < 0x20 || c > 0x7E) {
      return 'Nur einfache Zeichen (keine Umlaute).';
    }
  }
  return null;
}

/// Kanalname: 0..10 Byte UTF-8, keine Steuerzeichen.
String? checkChannelName(String n) {
  if (utf8.encode(n).length > 10) {
    return 'Höchstens 10 Byte (Umlaute zählen doppelt).';
  }
  for (final c in n.runes) {
    if (c < 0x20 || c == 0x7F) return 'Keine Steuerzeichen.';
  }
  return null;
}

/// PIN: genau 6 Ziffern.
String? checkPin(String p) =>
    RegExp(r'^\d{6}$').hasMatch(p) ? null : 'Die PIN hat genau 6 Ziffern.';
