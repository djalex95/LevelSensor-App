import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../../core/proteus_link.dart';
import 'dimmer_protocol.dart';

/// Fehler einer Dimmer-Anfrage: keine Antwort oder nicht verbunden.
class DimmerTimeout implements Exception {
  DimmerTimeout(this.op);
  final int op;
  @override
  String toString() =>
      'Keine Antwort vom Dimmer (Op 0x${op.toRadixString(16).padLeft(2, '0')})';
}

/// BLE-Kanal zum LED-Dimmer (Würth Proteus IV, transparenter Datenkanal).
///
/// Kein Header-Byte: das Modul reicht die GATT-Daten unverändert durch.
/// Die RX-Characteristic kann nur Write Without Response; ProteusLink
/// wählt den Schreibmodus nach den Eigenschaften der Characteristic.
///
/// Anfragen laufen streng nacheinander (die Firmware ersetzt eine
/// unbeantwortete Antwort durch die nächste), Antworten werden über Seq
/// zugeordnet. Ereignisse kommen über [events].
class DimmerLink extends ProteusLink {
  DimmerLink() : super(proteusIV);

  static final ProteusProfile proteusIV = ProteusProfile(
    serviceUuid: Guid('B70C0001-686C-4036-BB28-B797AE6A8D3A'),
    rxUuid: Guid('B70C0002-686C-4036-BB28-B797AE6A8D3A'),
    txUuid: Guid('B70C0003-686C-4036-BB28-B797AE6A8D3A'),
    mtu: 247, // GET_CHANNELS (55 Byte), Namen, Update-Blöcke
  );

  final _events = StreamController<DimmerMessage>.broadcast();
  final Map<int, Completer<DimmerMessage>> _pending = {};
  Future<void> _queue = Future.value();
  int _seq = 0;
  int _session = 0;
  int? _expectedOp;

  /// Ereignisse (EVT_CHANNEL, EVT_STATUS).
  Stream<DimmerMessage> get events => _events.stream;

  /// Wird bei jeder gesendeten Anfrage und jeder Antwort aufgerufen
  /// (Log im Entwicklermodus).
  void Function(String line)? onTrace;

  @override
  void onData(List<int> data) {
    final m = DimmerMessage.parse(data);
    if (m == null) return;
    if (m.isEvent) {
      _events.add(m);
      return;
    }
    if (_expectedOp != m.op || !_pending.containsKey(m.seq)) return;
    if (m.op != DimmerOp.setPin) onTrace?.call('< ${_hex(data)}');
    final c = _pending.remove(m.seq);
    if (c != null && !c.isCompleted) c.complete(m);
  }

  @override
  void onReset() {
    _session++;
    _expectedOp = null;
    final waiting = _pending.values.toList();
    _pending.clear();
    for (final c in waiting) {
      if (!c.isCompleted) c.completeError(StateError('Verbindung getrennt'));
    }
  }

  /// Sendet [op] mit [args] und liefert die Antwort.
  ///
  /// Nach 1 s ohne Antwort wird einmal wiederholt (alle Befehle außer dem
  /// Werksreset setzen einen Zielzustand und sind wiederholbar). Auf BUSY
  /// folgt nach 100 ms ein neuer Versuch. Der Status der Antwort wird nicht
  /// bewertet; das macht der Aufrufer.
  ///
  /// [timeout] gilt je Versuch (BEGIN löscht den Flash und braucht bis
  /// etwa 1 s, FINISH prüft das ganze Image).
  Future<DimmerMessage> request(int op,
      [List<int> args = const [],
      bool repeatable = true,
      Duration timeout = const Duration(seconds: 1)]) {
    final session = _session;
    final run = _queue.then((_) => _request(session, op, args, repeatable, timeout));
    _queue = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<DimmerMessage> _request(
      int session, int op, List<int> args, bool repeatable, Duration timeout) async {
    var timeouts = 0;
    var busy = 0;
    while (true) {
      if (session != _session) throw StateError('Verbindung gewechselt');
      _expectedOp = op;
      final seq = _seq = (_seq + 1) & 0xFF;
      final c = Completer<DimmerMessage>();
      // Reset may reject the response before the write completes.
      c.future.ignore();
      _pending[seq] = c;
      final packet = [op, seq, ...args];
      if (op != DimmerOp.setPin) onTrace?.call('> ${_hex(packet)}');
      try {
        await write(packet);
      } catch (e) {
        _pending.remove(seq);
        rethrow;
      }
      DimmerMessage m;
      try {
        m = await c.future.timeout(timeout);
      } on TimeoutException {
        _pending.remove(seq);
        if (repeatable && ++timeouts < 2) continue;
        throw DimmerTimeout(op);
      }
      if (session != _session) throw StateError('Verbindung gewechselt');
      if (m.status == DimmerStatus.busy && ++busy < 4) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        continue;
      }
      return m;
    }
  }

  static String _hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join(' ').toUpperCase();

  @override
  void dispose() {
    onReset();
    _events.close();
    super.dispose();
  }
}
