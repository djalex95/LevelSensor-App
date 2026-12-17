import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'sensor_ble.dart';

/// CRC32 (IEEE/zlib) – identisch zu dfu_common.c und make_meta.py.
int dfuCrc32(List<int> data) {
  int crc = 0xFFFFFFFF;
  for (final b in data) {
    crc ^= b & 0xFF;
    for (int i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
    }
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

List<int> _le32(int v) =>
    [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];

List<int> buildDfuStart(int size, int crc) =>
    [...utf8.encode('DFUS'), ..._le32(size), ..._le32(crc)];

List<int> buildDfuData(int offset, List<int> payload) =>
    [...utf8.encode('DFUD'), ..._le32(offset), ...payload];

List<int> buildDfuEnd() => utf8.encode('DFUE');

/// ---- Plausibilitätsprüfung des App-Images ----
/// Flash-/RAM-Layout des Sensors (muss zu dfu_common.h der Firmware passen).
const int dfuAppAddr = 0x08008000; // Anwendungsstart hinter dem Bootloader
const int dfuAppMax = 90 * 1024; // maximale App-Größe
const int _ramStart = 0x20000000;
const int _ramEnd = 0x20024000; // 144 KB RAM

/// Prüft, ob [fw] plausibel ein App-Image für den Sensor ist.
/// Liefert null wenn ok, sonst eine erklärende Fehlermeldung.
///
/// Fängt die häufigsten Verwechslungen ab (Bootloader-.bin, beliebige
/// Fremddateien), BEVOR etwas in den Flash geschrieben wird – der Bootloader
/// selbst prüft nur die Transfer-CRC, nicht die Sinnhaftigkeit des Inhalts.
/// Genutzt werden die ersten 8 Byte der Vektortabelle: der initiale
/// Stackpointer muss ins RAM zeigen, der Reset-Vektor (Thumb, ungerade) in
/// den App-Bereich.
String? validateAppImage(Uint8List fw) {
  String hex(int v) =>
      '0x${v.toRadixString(16).toUpperCase().padLeft(8, '0')}';
  if (fw.length < 1024) {
    return 'Datei zu klein (${fw.length} Byte) – das ist keine Firmware.';
  }
  if (fw.length > dfuAppMax) {
    return 'Datei zu groß (${fw.length} Byte, max. $dfuAppMax Byte) – '
        'falsche Datei?';
  }
  int le32(int o) =>
      fw[o] | (fw[o + 1] << 8) | (fw[o + 2] << 16) | (fw[o + 3] << 24);
  final sp = le32(0);
  final pc = le32(4);
  if (sp < _ramStart || sp > _ramEnd) {
    return 'Kein App-Image: Initial-Stackpointer ${hex(sp)} zeigt nicht '
        'ins RAM.';
  }
  if ((pc & 1) == 0 || pc < dfuAppAddr || pc >= dfuAppAddr + dfuAppMax) {
    return 'Kein App-Image für ${hex(dfuAppAddr)}: Reset-Vektor ${hex(pc)} '
        'liegt nicht im App-Bereich (Bootloader-Datei gewählt?).';
  }
  return null;
}

/// Führt das komplette OTA-Update durch: DFU anfordern, neu verbinden,
/// Firmware im Lock-Step übertragen (jedes Paket auf die Antwort warten).
class DfuTransfer {
  final ProteusBle ble;
  final BluetoothDevice device;
  final Uint8List firmware;
  final void Function(String status, double progress) onProgress;

  /// Wird mit der Bootloader-Version aufgerufen, sobald sie bekannt ist.
  final void Function(String blVersion)? onBootloaderVersion;

  /// Hardware-Variante, fuer die das Image bestimmt ist (hwv-Kennung aus
  /// dem Dateinamen), oder null wenn unbekannt (alte Dateinamen). Meldet
  /// der Bootloader eine abweichende Geraete-Variante aus dem OTP
  /// (BLV;...;HWV=1003A), wird VOR dem Loeschen des Flash abgebrochen.
  final int? assetHwVariant;

  /// Nutzdaten je DFUD-Paket (passt inkl. Header in einen BLE-Write).
  static const int chunk = 192;

  /// ATT header (3), Proteus (1), DFUD with offset (8).
  static int payloadSize(int mtu) {
    if (mtu < 23) throw StateError('BLE-Paketgröße zu klein');
    return mtu - 12 < chunk ? mtu - 12 : chunk;
  }

  DfuTransfer({
    required this.ble,
    required this.device,
    required this.firmware,
    required this.onProgress,
    this.onBootloaderVersion,
    this.assetHwVariant,
  });

  Future<void> run() async {
    final size = firmware.length;
    final crc = dfuCrc32(firmware);

    // 1+2) In den Bootloader wechseln - geprüft statt getaktet. Nach jedem
    //      Verbinden per VER nachfragen, wer antwortet: die App-Firmware
    //      meldet "VER;...", der Bootloader "BLV;...". Solange die
    //      App-Firmware antwortet, DFU (erneut) anfordern, selbst trennen
    //      (sofort wirksam, unabhängig vom Supervision-Timeout des Handys),
    //      neu verbinden und wieder prüfen. Das deckt auch den Fall ab,
    //      dass ein DFU-Kommando unterwegs verloren geht oder erst
    //      verspätet zugestellt wird.
    onProgress('Update wird vorbereitet…', 0);
    String? peer;
    for (int round = 0; ; round++) {
      if (round > 4) throw StateError('Keine stabile Bootloader-Verbindung');
      if (ble.isConnected) {
        peer = await _probeVer();
        if (peer == null || peer.startsWith('BLV')) {
          // BLV: der Bootloader meldet sich. Keine Antwort: entweder ein
          // alter Bootloader ohne VER-Kommando oder eine tote Verbindung -
          // beides klärt der DFUS-Start unten von selbst.
          break;
        }
        if (round >= 3) {
          throw Exception('Sensor wechselt nicht in den Update-Modus '
              '(antwortet weiterhin als App-Firmware).');
        }
        try {
          await ble.exchange(() => ble.send('DFU'),
              (line) => line == 'OK DFU', const Duration(seconds: 3));
        } catch (_) {/* keine Bestätigung - Sensor resettet trotzdem */}
        try {
          await ble.disconnect();
        } catch (_) {/* war schon getrennt */}
        await Future.delayed(const Duration(seconds: 4));
      }
      onProgress('Neu verbinden…', 0);
      await _reconnect();
      onProgress('Update wird vorbereitet…', 0);
    }
    if (peer != null && peer.startsWith('BLV')) {
      // Bootloader-Version melden (informativ).
      final parts = peer.split(';');
      if (parts.length > 1) onBootloaderVersion?.call(parts[1].trim());

      // Varianten-Wache: ein provisioniertes Geraet meldet seine
      // Hardware-Kennung aus dem OTP mit (BLV;<ver>;HWV=1003A). Passt
      // das gewaehlte Image nicht dazu, JETZT abbrechen - der Flash ist
      // noch unberuehrt, das Geraet bootet einfach zurueck in die App.
      final m = RegExp(r'HWV=(\d+)').firstMatch(peer);
      final deviceHwv = m == null ? null : int.tryParse(m.group(1)!);
      if (assetHwVariant != null &&
          deviceHwv != null &&
          deviceHwv != assetHwVariant) {
        throw Exception(
            'Falsche Firmware-Variante: das Geraet ist laut OTP Variante '
            '$deviceHwv, die gewaehlte Datei ist fuer $assetHwVariant. '
            'Es wurde nichts geflasht.');
      }
    }

    // Check negotiated MTU before DFUS can erase the application.
    if (!ble.isConnected) throw StateError('Bootloader nicht verbunden');
    final blockSize = payloadSize(device.mtuNow);
    // 3) Transfer starten.
    onProgress('Übertragung startet…', 0);
    final s = await _sendAndAwait(buildDfuStart(size, crc),
        (l) => l.startsWith('DFUS'), const Duration(seconds: 12));
    if (!s.contains('OK')) throw Exception('Start abgelehnt: $s');

    // 4) Datenblöcke sequentiell senden. Robust gegen verlorene Bestätigungen:
    //    Bleibt das Ack aus, wird dasselbe Paket erneut gesendet. Die Position
    //    richtet sich immer nach der vom Bootloader gemeldeten Empfangsposition
    //    (er ist idempotent und antwortet bei bereits geschriebenem Offset mit
    //    "DFUD ERR seq <pos>", beim Erfolg mit "DFUD <pos> OK").
    final okRe = RegExp(r'DFUD\s+(\d+)\s+OK');
    final seqRe = RegExp(r'ERR\s+seq\s+(\d+)');
    const maxRetries = 8;
    int off = 0;
    int retries = 0;
    while (off < size) {
      final end = (off + blockSize < size) ? off + blockSize : size;

      String r;
      try {
        r = await _sendAndAwait(buildDfuData(off, firmware.sublist(off, end)),
            (l) => l.startsWith('DFUD'), const Duration(seconds: 5));
      } on TimeoutException {
        if (++retries > maxRetries) {
          throw Exception('Zeitüberschreitung bei '
              '${(off * 100 / size).round()} % (nach $maxRetries Versuchen)');
        }
        onProgress(
            'Aussetzer – wiederhole bei ${(off * 100 / size).round()} % …',
            off / size);
        await Future.delayed(const Duration(milliseconds: 150));
        continue; // dasselbe Paket erneut senden
      }
      final ack = okRe.firstMatch(r) ?? seqRe.firstMatch(r);
      final next = int.tryParse(ack?[1] ?? '');
      if (next == off && ++retries <= maxRetries) continue;
      if (next != end) throw Exception('Ungültige Blockbestätigung bei $off: $r');
      retries = 0;
      off = end;
      onProgress('Übertrage… ${(off * 100 / size).round()} %', off / size);
    }

    // 5) Abschluss + CRC-Prüfung im Bootloader.
    onProgress('Prüfe und schließe ab…', 1);
    final f = await _sendAndAwait(
        buildDfuEnd(), (l) => l.startsWith('DFUE'), const Duration(seconds: 20));
    if (!f.contains('OK')) throw Exception('Abschluss fehlgeschlagen: $f');

    onProgress('Update erfolgreich – Sensor startet neu.', 1);
  }

  Future<void> _reconnect() async {
    Object? last;
    for (int i = 0; i < 6; i++) {
      try {
        if (!ble.isConnected) {
          await ble.connect(device);
        }
        if (ble.isConnected) {
          await Future.delayed(const Duration(milliseconds: 600));
          if (ble.isConnected) return;
        }
      } catch (e) {
        last = e;
      }
      await Future.delayed(const Duration(seconds: 2));
    }
    throw Exception('Neu verbinden fehlgeschlagen ($last)');
  }

  /// Sendet VER und liefert die erste "VER;..."- oder "BLV;..."-Antwort,
  /// null bei Timeout. Listener zuerst, dann senden - sonst kann eine
  /// schnelle Antwort zwischen Write und Listen verloren gehen.
  Future<String?> _probeVer() async {
    try {
      return await ble.exchange(() => ble.send('VER'),
          (l) => l.startsWith('BLV;') || l.startsWith('VER;'),
          const Duration(seconds: 3));
    } catch (_) {
      return null;
    }
  }

  Future<String> _sendAndAwait(
      List<int> data, bool Function(String) match, Duration timeout) =>
      ble.exchange(() => ble.sendData(data), match, timeout);
}
