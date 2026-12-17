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

  /// Subscribe before writing. A failed write must never leave a timeout
  /// or a listener waiting for an answer from the next connection.
  Future<String> exchange(Future<void> Function() writeRequest,
      bool Function(String) matches, Duration timeout) async {
    final answer = Completer<String?>();
    void finish(String? line) {
      if (!answer.isCompleted) answer.complete(line);
    }
    final sub = lines.listen((line) {
      if (matches(line)) finish(line);
    }, onDone: () => finish(null));
    final state = connected.listen((up) {
      if (!up) finish(null);
    });
    try {
      await writeRequest();
      final line = await answer.future.timeout(timeout);
      if (line == null) throw StateError('BLE-Verbindung getrennt');
      return line;
    } finally {
      await sub.cancel();
      await state.cancel();
    }
  }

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
  // Collect bytes first. A UTF-8 character may span two notifications.
  final _buffer = <int>[];
  bool _discard = false;

  Stream<String> get stream => _controller.stream;

  void add(List<int> data) {
    for (final byte in data) {
      if (byte == 10) {
        if (!_discard && _buffer.isNotEmpty) {
          final line = utf8.decode(_buffer, allowMalformed: true).trim();
          if (line.isNotEmpty) _controller.add(line);
        }
        reset();
      } else if (!_discard && byte >= 32) {
        if (_buffer.length >= 1024) {
          _discard = true;
          _buffer.clear();
        } else {
          _buffer.add(byte);
        }
      }
    }
  }

  void reset() {
    _buffer.clear();
    _discard = false;
  }

  void close() => _controller.close();
}
