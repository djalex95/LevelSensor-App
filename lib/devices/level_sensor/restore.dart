import 'protocol.dart';

bool canRestoreCalibration(SensorBackup b, String id, int? variant) =>
    b.sourceId == id &&
    variant != null &&
    hwVariantNames.containsKey(variant) &&
    b.hwVariant == variant &&
    b.calibrated &&
    b.calValue != null;

Future<List<String>> restoreSteps(
  List<MapEntry<String, String>> steps,
  Future<String> Function(String command, bool Function(String) accepts)
  exchange,
  bool Function() current,
) async {
  final done = <String>[];
  for (final step in steps) {
    final op = step.value.split(' ').first;
    final value = step.value.substring(op.length + 1);
    try {
      if (!current()) throw StateError('Verbindung gewechselt');
      final reply = await exchange(
        step.value,
        (line) =>
            line == 'OK $op' ||
            line.startsWith('OK $op ') ||
            line == 'ERR $op' ||
            line.startsWith('ERR $op ') ||
            line == 'ERR ?',
      );
      if (!reply.startsWith('OK ') || !current()) {
        throw StateError('Bestätigung fehlt ($op)');
      }
      if (const {'FLUID', 'CAP', 'INST', 'FILT', 'CAL'}.contains(op) &&
          reply != 'OK $op ${value.split(',').first}') {
        throw StateError('Abweichender Wert');
      }
      // NAME may reboot immediately after the acknowledgement.
      if (op != 'NAME') {
        final query = const {'FLUID', 'CAP', 'INST'}.contains(op) ? 'GET' : op;
        final prefix = query == 'GET' ? 'STAT;' : '$query;';
        final line = await exchange(
          query,
          (s) => s.startsWith(prefix) || s.startsWith('ERR '),
        );
        final status = SensorStatus.parse(line);
        final cal = parseCal(line);
        final expected = value.split(',');
        final matches = switch (op) {
          'LIN' => parseLin(line)?.join(',') == value,
          'CAL' =>
            cal != null &&
                cal.calibrated &&
                cal.maxVal.toString() == expected.first &&
                (expected.length == 1 ||
                    cal.offset.toString() == expected.last),
          'FILT' => parseFilt(line).toString() == value,
          'FLUID' => status?.fluidType.toString() == value,
          'CAP' => status?.capacity.toString() == value,
          'INST' => status?.instance.toString() == value,
          _ => false,
        };
        if (!matches || !current()) {
          throw StateError('Rückleseprüfung fehlgeschlagen');
        }
      }
      done.add(step.key);
    } catch (e) {
      final open = steps.skip(done.length).map((s) => s.key).join(', ');
      throw StateError(
        'Bestätigt: ${done.isEmpty ? "keine" : done.join(", ")}. Offen: $open. $e',
      );
    }
  }
  return done;
}
