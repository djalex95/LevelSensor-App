import 'dart:async';
import 'dart:convert';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../../core/proteus_link.dart';

/// BLE-Kanal zum Füllstandsensor (Würth Proteus-e, SPP-like Profil).
///
/// Der Sensor spricht ein Textprotokoll: empfangene Notifications werden an
/// `\n` in einzelne Textzeilen zerlegt und über [lines] ausgegeben.
class ProteusBle extends ProteusLink {
  ProteusBle() : super(proteusE);

  /// UUIDs aus dem Proteus-e Referenzhandbuch (siehe BLE_Protokoll.md).
  /// Dem Proteus-e-Datenpaket muss das Header-Byte 0x01 vorangestellt werden
  /// (0x01 = Nutzdaten laut Referenzhandbuch). Ohne diesen Header verwirft
  /// das Modul den Write stillschweigend.
  static final ProteusProfile proteusE = ProteusProfile(
    serviceUuid: Guid('6E400001-C352-11E5-953D-0002A5D5C51B'),
    rxUuid: Guid('6E400002-C352-11E5-953D-0002A5D5C51B'),
    txUuid: Guid('6E400003-C352-11E5-953D-0002A5D5C51B'),
    writeHeader: const [0x01],
    mtu: 247, // längere Kommandos (LIN …)
  );

  final _lines = _LineSplitter();

  /// Stream vollständiger empfangener Textzeilen (ohne Zeilenende).
  Stream<String> get lines => _lines.stream;

  @override
  void onData(List<int> data) => _lines.add(data);

  @override
  void onReset() => _lines.reset();

  /// Sendet ein Kommando (Zeilenende wird ergänzt).
  Future<void> send(String cmd) => write(utf8.encode('$cmd\n'));

  /// Sendet rohe Nutzdaten (mit Proteus-Header 0x01, ohne Zeilenende).
  /// Für das binäre DFU-Transferprotokoll.
  Future<void> sendData(List<int> payload) => write(payload);

  @override
  void dispose() {
    _lines.close();
    super.dispose();
  }
}

class _LineSplitter {
  final _controller = StreamController<String>.broadcast();
  String _buffer = '';

  Stream<String> get stream => _controller.stream;

  void add(List<int> data) {
    _buffer += utf8.decode(data, allowMalformed: true);
    int idx;
    while ((idx = _buffer.indexOf('\n')) >= 0) {
      // Steuerzeichen entfernen – u. a. den 0x01-Datenheader, den das
      // Proteus-Modul jeder Notification voranstellt.
      final line = _buffer
          .substring(0, idx)
          .replaceAll(RegExp(r'[\x00-\x1F]'), '')
          .trim();
      _buffer = _buffer.substring(idx + 1);
      if (line.isNotEmpty) _controller.add(line);
    }
  }

  void reset() => _buffer = '';

  void close() => _controller.close();
}
