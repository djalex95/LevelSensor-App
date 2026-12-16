import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'dimmer_protocol.dart';

/// Firmware-Update des LED-Dimmers über BLE.
///
/// Die Nachrichten des CAN-Updates (Schema 2, LED_DIMMER_FW/docs/
/// CAN_UPDATE_PROTOCOL.md) laufen unverändert im App-Protokoll-Befehl
/// UPDATE (0x30). Referenz: bootloader/tools/ble_update.py.

/// CRC-32 (IEEE/zlib).
int crc32(List<int> data) {
  var crc = 0xFFFFFFFF;
  for (final b in data) {
    crc ^= b & 0xFF;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
    }
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

int _u16(List<int> b, int o) => b[o] | (b[o + 1] << 8);
int _u32(List<int> b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
List<int> _le32(int v) =>
    [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];

/// Update-Fehler mit Text für den Nutzer.
class DimmerUpdateError implements Exception {
  DimmerUpdateError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Eine .ldimg-Datei: 48 Byte Kopf + App-Image für den Bootslot.
class LdImage {
  LdImage._(this.header, this.payload, this.version, this.minBoot);

  static const int headerSize = 48;
  static const int product = 0x44494D31; // "1MID"
  static const int product061 = 0x4C440061;
  bool get hw061 => _u32(header, 8) == product061;
  static const int appBase = 0x08012000;

  final Uint8List header;
  final Uint8List payload;

  /// App-Version 0x00MMmmpp.
  final int version;

  /// Mindestens nötige Bootloader-Version.
  final int minBoot;

  String get versionText => dimmerVersion(version);

  // Die numerische Version im Manifest ist bei beiden Builds gleich.
  // Auch lokal umbenannte Images anhand des eingebetteten CAN-Versionsstrings
  // erkennen. Das ist eine Auswahlhilfe, keine Signaturprüfung.
  late final bool isDebug = String.fromCharCodes(payload).contains('$versionText-dev');

  /// Prüft Kopf und Prüfsummen wie can_update.py parse_image.
  static LdImage parse(Uint8List data) {
    if (data.length < headerSize + 8) {
      throw DimmerUpdateError('Datei zu kurz für ein .ldimg-Image.');
    }
    final h = Uint8List.sublistView(data, 0, headerSize);
    final p = Uint8List.sublistView(data, headerSize);
    final magic = String.fromCharCodes(h.sublist(0, 4));
    if (magic != 'LDIM' ||
        _u32(h, 4) != 1 ||
        (_u32(h, 8) != product && _u32(h, 8) != product061) ||
        (_u32(h, 8) == product061 && _u32(h, 20) < 0x10300) ||
        _u32(h, 12) != appBase) {
      throw DimmerUpdateError(
          'Das ist kein .ldimg-Image des LED-Dimmers (falsche Datei?).');
    }
    if (_u32(h, 32) != crc32(h.sublist(0, 32)) ||
        h.sublist(36).any((b) => b != 0)) {
      throw DimmerUpdateError('Image-Kopf beschädigt.');
    }
    if (_u32(h, 24) != p.length || _u32(h, 28) != crc32(p)) {
      throw DimmerUpdateError(
          'Länge oder Prüfsumme des Images passt nicht zum Kopf (Datei beschädigt?).');
    }
    return LdImage._(Uint8List.fromList(h), Uint8List.fromList(p),
        _u32(h, 16), _u32(h, 20));
  }
}

/// Schema-2-Operationen und Resultate.
class UpdOp {
  UpdOp._();
  static const info = 1;
  static const enter = 2;
  static const begin = 3;
  static const data = 4;
  static const finish = 5;
  static const abort = 6;
  static const boot = 7;
}

const List<String> updResults = [
  'OK',
  'INVALID',
  'BUSY',
  'SEQUENCE',
  'CRC',
  'IO_ERROR',
  'NOT_ACTIVE',
  'NOT_SUPPORTED',
  'NO_IMAGE',
];

const int updOk = 0;
const int updSequence = 3;
const int updCrc = 4;

/// Modi aus der INFO-Antwort.
const int modeApp = 0;

String updResultText(int r) =>
    r < updResults.length ? updResults[r] : 'Resultat $r';

/// Hersteller 2042 | 3<<11 | Industry 4 << 13 -> FA 9F.
const int updVendor = 2042 | 0x1800 | (4 << 13);
const int updSchema = 2;
const int updBlock = 128;

/// Nötige Nutzlast für DATA mit 128-Byte-Block: op, seq, 14 Byte Kopf, Block.
const int updMinPayload = 2 + 14 + updBlock;

List<int> schema2Head(int op, int ident) =>
    [updVendor & 0xFF, updVendor >> 8, updSchema, op, ident];

/// INFO-Antwort (26 Byte Schema 2).
class UpdInfo {
  UpdInfo(this.mode, this.flags, this.bootVersion, this.appVersion,
      this.appLength, this.nextOffset, this.maxBlock);

  final int mode;
  final int flags;
  final int bootVersion;
  final int appVersion;
  final int appLength;
  final int nextOffset;
  final int maxBlock;

  bool get inApp => mode == modeApp;
  bool get imageValid => flags & 1 != 0;

  static UpdInfo? parse(List<int> d) {
    if (d.length < 26) return null;
    return UpdInfo(d[6], d[7], _u32(d, 8), _u32(d, 12), _u32(d, 16),
        _u32(d, 20), _u16(d, 24));
  }
}

/// Was der Updater vom BLE-Kanal braucht. Im Betrieb DimmerLink plus
/// Neuverbinden, in den Tests ein simulierter Bootloader.
abstract class DimmerUpdateTransport {
  /// App-Protokoll-Anfrage, Antwort mit Status und Daten. Wirft bei
  /// Zeitüberschreitung oder Verbindungsabbruch.
  Future<DimmerMessage> request(int op, List<int> args,
      {required bool repeatable, required Duration timeout});

  /// Nach einem Neustart des Dimmers: alte Verbindung lösen, neu
  /// verbinden (gleiches Gerät). Wirft, wenn er nicht zurückkommt.
  Future<void> reconnect();

  /// Nutzbare Bytes je Nachricht (MTU - 3), null = unbekannt.
  int? get payload;
}

/// Führt ein Update durch: ENTER falls nötig, BEGIN, DATA-Blöcke,
/// FINISH, BOOT, danach Prüfung der laufenden Version.
class DimmerUpdater {
  DimmerUpdater(this.t, this.image,
      {required this.onProgress, math.Random? random})
      : _rnd = random ?? math.Random();

  final DimmerUpdateTransport t;
  final LdImage image;

  /// Statuszeile und Fortschritt 0..1.
  final void Function(String status, double progress) onProgress;

  final math.Random _rnd;
  int _token = 0;
  bool _cancel = false;

  /// Bricht vor dem nächsten Block ab und schickt ABORT.
  void cancel() => _cancel = true;

  Future<List<int>> _schema2(int op, int ident, List<int> tail,
      {Duration timeout = const Duration(seconds: 1),
      bool repeatable = true}) async {
    final m = await t.request(DimmerOp.update,
        [...schema2Head(op, ident), ...tail],
        repeatable: repeatable, timeout: timeout);
    if (!m.ok) {
      throw DimmerUpdateError(
          'Update-Befehl $op: ${DimmerStatus.text(m.status)}');
    }
    final d = m.data;
    final head = schema2Head(op | 0x80, ident);
    if (d.length < 8 || !_eq(d.sublist(0, 5), head)) {
      throw DimmerUpdateError('Unerwartete Antwort auf Update-Befehl $op.');
    }
    return d;
  }

  static bool _eq(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<UpdInfo> info() async {
    _token = (_token + 1) & 0xFF;
    final d = await _schema2(UpdOp.info, _token, const [0xFF, 0xFF, 0xFF]);
    final i = UpdInfo.parse(d);
    if (i == null) throw DimmerUpdateError('INFO-Antwort zu kurz.');
    return i;
  }

  /// ENTER/BOOT: Der Dimmer startet direkt nach der Antwort neu; eine
  /// verlorene Antwort ist deshalb kein Fehler. Danach neu verbinden.
  Future<void> _resetCommand(int op, String tail, String what) async {
    try {
      final d = await _schema2(op, 0, tail.codeUnits,
          timeout: const Duration(seconds: 2), repeatable: false);
      if (d[5] != updOk) {
        throw DimmerUpdateError('$what abgelehnt: ${updResultText(d[5])}');
      }
    } on DimmerUpdateError {
      rethrow;
    } catch (_) {
      // Antwort verloren, der Dimmer startet trotzdem neu.
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    await t.reconnect();
  }

  Future<void> run() async {
    final p = t.payload;
    if (p != null && p < updMinPayload) {
      throw DimmerUpdateError('BLE-Paket zu klein ($p Byte, nötig '
          '$updMinPayload). Die MTU-Anfrage hat nicht geklappt.');
    }
    onProgress('Update wird vorbereitet…', 0);
    void checkBoard(UpdInfo device) {
      if ((device.flags >> 2) != (image.hw061 ? 1 : 0)) {
        throw DimmerUpdateError('Firmware und Platinenrevision passen nicht zusammen.');
      }
      if (device.bootVersion < image.minBoot) {
        throw DimmerUpdateError('Benötigter Bootloader ${dimmerVersion(image.minBoot)}, '
            'vorhanden ${dimmerVersion(device.bootVersion)}.');
      }
    }

    var state = await info();
    checkBoard(state);
    if (state.inApp) {
      onProgress('Firmware ${dimmerVersion(state.appVersion)} läuft, '
          'wechsle in den Bootloader…', 0);
      await _resetCommand(UpdOp.enter, 'UPD', 'Wechsel in den Bootloader');
      onProgress('Neu verbunden, prüfe Bootloader…', 0);
      state = await info();
      checkBoard(state);
    }
    if (state.inApp) {
      throw DimmerUpdateError('Der Dimmer ist nicht in den Bootloader '
          'gewechselt.');
    }

    final session = 1 + _rnd.nextInt(255);
    onProgress('Bootloader ${dimmerVersion(state.bootVersion)}, lösche…', 0);
    var d = await _schema2(UpdOp.begin, session, [0xFF, ...image.header],
        timeout: const Duration(seconds: 10));
    if (d[5] != updOk) {
      throw DimmerUpdateError('Start abgelehnt: ${updResultText(d[5])}'
          '${d[5] == 2 ? ' (läuft schon ein Update über CAN?)' : ''}');
    }

    final payload = image.payload;
    final size = payload.length;
    var offset = 0;
    var retries = 0;
    final started = DateTime.now();
    while (offset < size) {
      if (_cancel) {
        try {
          await _schema2(UpdOp.abort, session, const [0xFF, 0xFF, 0xFF]);
        } catch (_) {}
        throw DimmerUpdateError('Update abgebrochen. Der Dimmer bleibt im '
            'Bootloader, bis ein neues Update kommt.');
      }
      final end = math.min(offset + updBlock, size);
      final chunk = payload.sublist(offset, end);
      final tail = [chunk.length, ..._le32(offset), ..._le32(crc32(chunk)), ...chunk];
      try {
        d = await _schema2(UpdOp.data, session, tail, repeatable: false);
      } on DimmerUpdateError {
        rethrow;
      } catch (_) {
        if (++retries > 8) {
          throw DimmerUpdateError('Keine Antwort bei '
              '${(offset * 100 / size).round()} % (nach 8 Versuchen).');
        }
        continue; // denselben Block noch einmal
      }
      final res = d[5];
      final next = _u16(d, 6) * 16;
      if (res == updOk) {
        offset = end;
        retries = 0;
      } else if (res == updSequence && next <= size) {
        offset = math.min(next, size); // Antwort verloren -> nachziehen
        if (++retries > 8) {
          throw DimmerUpdateError('Der Dimmer meldet immer wieder SEQUENCE.');
        }
      } else if (res == updCrc) {
        if (++retries > 8) {
          throw DimmerUpdateError('Wiederholte Prüfsummenfehler.');
        }
      } else {
        throw DimmerUpdateError(
            'Block bei Offset $offset abgelehnt: ${updResultText(res)}');
      }
      onProgress('Übertrage… ${(offset * 100 / size).round()} %', offset / size);
    }

    onProgress('Prüfe und schließe ab…', 1);
    d = await _schema2(UpdOp.finish, session, const [0xFF, 0xFF, 0xFF],
        timeout: const Duration(seconds: 5));
    if (d[5] != updOk) {
      throw DimmerUpdateError('Abschluss fehlgeschlagen: ${updResultText(d[5])}');
    }
    final secs = DateTime.now().difference(started).inMilliseconds / 1000;
    onProgress('Image übernommen (${secs.toStringAsFixed(1)} s), starte '
        'Firmware…', 1);
    await _resetCommand(UpdOp.boot, 'RUN', 'Start der Firmware');
    state = await info();
    checkBoard(state);
    if (!state.inApp) {
      throw DimmerUpdateError('Die Firmware ist nicht gestartet, der Dimmer '
          'ist noch im Bootloader.');
    }
    if (state.appVersion != image.version) {
      throw DimmerUpdateError('Es läuft Version '
          '${dimmerVersion(state.appVersion)} statt ${image.versionText}.');
    }
    onProgress('Fertig: Firmware ${image.versionText} läuft.', 1);
  }
}
