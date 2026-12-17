import 'image_policy.dart';
import 'restore.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/device_registry.dart';
import '../../core/github_releases.dart';
import '../../core/firmware_policy.dart';
import '../../ui/firmware_channels.dart';
import '../../ui/conn_log_dialog.dart';
import '../../ui/dev_mode.dart';
import '../../ui/widgets/signal_bars.dart';
import 'dfu.dart';
import 'protocol.dart';
import 'sensor_connection.dart';
import 'sensor_widgets.dart';

// ======================================================================
// Detailseite eines Sensors: Live-Anzeige + Einstellungen + OTA-Update
// ======================================================================

class SensorPage extends StatefulWidget {
  const SensorPage({super.key, required this.conn, required this.registry});

  final SensorConnection conn;
  final DeviceRegistry registry;

  @override
  State<SensorPage> createState() => _SensorPageState();
}

class _SensorPageState extends State<SensorPage> {
  SensorConnection get c => widget.conn;

  bool _showSettings = false;
  bool _configInit = false;

  int _fluidSel = 1;
  final TextEditingController _capCtrl = TextEditingController();
  final TextEditingController _instCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController();
  final FocusNode _nameFocus = FocusNode();
  String? _lastSensorName; // zuletzt ins Feld übernommener Name
  bool _nameSeeded = false; // Fallback-Name nur EINMAL eintragen (sonst
  // füllt jede STAT-Zeile ein bewusst geleertes Feld wieder auf)

  // Gemessene Füllhöhe (%) je Schritt für den Tankform-Assistenten
  final List<TextEditingController> _heightCtrls =
      List.generate(11, (_) => TextEditingController());

  // Glättungsfilter (FILT): lokale Auswahl; wird vom Sensorwert vorbelegt,
  // solange der Nutzer den Regler noch nicht angefasst hat.
  int _filtSel = 50;
  bool _filtTouched = false;

  // Eingabefeld der Log-Konsole (Zahnrad -> Log).
  final TextEditingController _consoleCtrl = TextEditingController();

  // Eingabefeld für die Kopplungs-PIN (Zahnrad -> Sicherheit).
  final TextEditingController _pinCtrl = TextEditingController();

  // Firmware-Releases aus GitHub (öffentliches Repo).
  List<FirmwareAsset> _fwAssets = [];
  FirmwareAsset? _fwSel;
  bool _fwLoading = false;
  String? _fwError;

  @override
  void initState() {
    super.initState();
    c.addListener(_onConn);
    // Bereits vorhandene Daten übernehmen (Seite kann jederzeit geöffnet
    // werden), dabei auf die Variante dieses Sensors filtern.
    DevMode.enabled.addListener(_onConn);
    _refreshOptions();
    _seedFromConn();
  }

  void _seedFromConn() {
    final s = c.currentStatus ? c.status : null;
    if (s != null && !_configInit) {
      _fluidSel = fluidNames.containsKey(s.fluidType) ? s.fluidType! : 1;
      _capCtrl.text = (s.capacity ?? 0).toString();
      _instCtrl.text = (s.instance ?? 0).toString();
      _configInit = true;
    }
    if (!_filtTouched && c.filtValue != null) _filtSel = c.filtValue!;
    final nm = c.sensorName;
    if (nm != null && nm.isNotEmpty && nm != _lastSensorName) {
      // Neuer Name vom Sensor (z. B. vom Plotter umbenannt): übernehmen,
      // aber nie während der Nutzer im Feld tippt.
      if (!_nameFocus.hasFocus) _nameCtrl.text = nm;
      _lastSensorName = nm;
    } else if (!_nameSeeded && _nameCtrl.text.isEmpty) {
      // Fallback (noch kein Sensorname bekannt) nur einmal eintragen.
      // Sonst taucht in einem absichtlich geleerten Feld beim nächsten
      // Status-Update sofort wieder der alte Name auf.
      _nameCtrl.text = c.displayName;
    }
    _nameSeeded = true;
  }

  void _refreshOptions() {
    _fwAssets = c.choices(SensorConnection.fwAssets);
    if (!_fwAssets.contains(_fwSel)) _fwSel = _fwAssets.firstOrNull;
  }

  void _onConn() {
    if (!mounted) return;
    setState(() {
      _refreshOptions();
      _seedFromConn();
      if (!c.connected) {
        _configInit = false; // nach Neuverbinden neu übernehmen
        _filtTouched = false;
        // Bei Trennung zurück zur Live-Ansicht (nicht während eines OTA,
        // dort verwaltet der DFU-Transfer die Verbindung selbst).
        if (_showSettings && !c.dfuRunning) _showSettings = false;
      }
    });
  }

  @override
  void dispose() {
    DevMode.enabled.removeListener(_onConn);
    c.removeListener(_onConn);
    _capCtrl.dispose();
    _instCtrl.dispose();
    _nameCtrl.dispose();
    _nameFocus.dispose();
    _consoleCtrl.dispose();
    _pinCtrl.dispose();
    for (final ctrl in _heightCtrls) {
      ctrl.dispose();
    }
    super.dispose();
  }

  String get _title =>
      (c.sensorName != null && c.sensorName!.isNotEmpty)
          ? c.sensorName!
          : c.displayName;

  // ---------------- Senden / Kommandos ----------------

  Future<void> _send(String cmd) async {
    if (_restoring || _resetBusy || c.dfuRunning) return;
    try {
      await c.send(cmd);
    } catch (e) {
      _snack('Sendefehler: $e');
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  void _changeName() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    _send('NAME $name');
    _snack('Name gesendet. Das Modul startet neu – die Verbindung wird '
        'automatisch wiederhergestellt.');
  }

  bool _resetBusy = false;
  bool _canReset(SensorReset scope) => !_restoring && c.connected && c.currentStatus &&
      !c.bootloaderMode && !c.dfuRunning && scope.allowed(c.status, DevMode.on);

  Future<void> _confirmReset(SensorReset scope) async {
    if (_resetBusy || !_canReset(scope)) return;
    final session = c.session;
    setState(() => _resetBusy = true);
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('${scope.title}?'),
          scrollable: true,
          content: Text('$_title\n\n${scope.description}\n\n'
              'DAC-Werkskalibrierung, OTP und Werks-PIN bleiben erhalten. '
              'Der Sensor startet neu.'
              '${scope.removesBond ? " Danach mit der Werks-PIN vom Etikett oder bei Altgeräten mit 123123 neu koppeln." : ""}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx,false), child: const Text('Abbrechen')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
              onPressed: () => Navigator.pop(ctx,true),
              child: Text(scope == SensorReset.full ? 'Kalibrierwerte löschen' : 'Zurücksetzen'),
            ),
          ],
        ),
      );
      if (!mounted || ok != true) return;
      if (session != c.session || !_canReset(scope)) {
        _snack('Verbindung oder Berechtigung geändert. Bitte erneut prüfen.');
        return;
      }
      final result = await c.ble.exchange(
        () => c.send(scope.command),
        (line) => scope.ack(line) != null,
        const Duration(seconds: 5),
      );
      if (scope.ack(result) != true) {
        _snack('Sensor meldet einen Fehler. Kopplung bleibt erhalten.');
        return;
      }
      if (scope.removesBond) {
        c.sensorName = null;
        final removed = await c.preparePairing();
        if (!mounted) return;
        _snack(removed
            ? 'Reset gespeichert. BLE übernimmt die Werks-PIN. Bitte Neustart abwarten.'
            : 'Reset bestätigt. Alte Kopplung ggf. in den Bluetooth-Einstellungen entfernen. Wartezeit beachten.');
      } else {
        _snack('Tankdaten zurückgesetzt. Die Kopplung bleibt erhalten.');
      }
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (_) {
      _snack('Reset nicht bestätigt. Sensorzustand vor einem neuen Versuch prüfen.');
    } finally {
      if (mounted) setState(() => _resetBusy = false);
    }
  }

  void _captureHeight(int i) {
    final lvl = c.status?.level;
    if (lvl == null) {
      c.addLog('Noch kein Füllstand empfangen');
      return;
    }
    setState(() => _heightCtrls[i].text = lvl.toStringAsFixed(1));
  }

  /// Aus den gemessenen Höhen (bei je 10 % mehr Volumen) das Volumen an den
  /// Höhen-Gitterpunkten 0,10,…,100 % interpolieren (= Firmware-Kennlinie).
  List<int> _resampleToHeightGrid(List<double> heights) {
    final volumes = List.generate(11, (i) => i * 10);
    final table = <int>[];
    for (var h = 0; h <= 100; h += 10) {
      double v;
      if (h <= heights[0]) {
        v = volumes[0].toDouble();
      } else if (h >= heights[10]) {
        v = volumes[10].toDouble();
      } else {
        v = volumes[10].toDouble();
        for (var j = 0; j < 10; j++) {
          if (heights[j] <= h && h <= heights[j + 1]) {
            final span = heights[j + 1] - heights[j];
            v = span <= 0
                ? volumes[j].toDouble()
                : volumes[j] +
                    (volumes[j + 1] - volumes[j]) * (h - heights[j]) / span;
            break;
          }
        }
      }
      table.add(v.round().clamp(0, 100));
    }
    return table;
  }

  Future<void> _sendTankForm() async {
    try {
      final heights = _heightCtrls.map((ctrl) {
        final v = double.tryParse(ctrl.text.trim().replaceAll(',', '.'));
        if (v == null) {
          throw ArgumentError('Alle 11 Felder ausfüllen (»Übernehmen«)');
        }
        return v;
      }).toList();
      for (var i = 0; i < 10; i++) {
        if (heights[i + 1] < heights[i]) {
          throw ArgumentError('Der Füllstand muss von oben nach unten steigen');
        }
      }
      await _sendLin(_resampleToHeightGrid(heights));
    } catch (e) {
      _snack('$e');
    }
  }

  /// Sendet die Kennlinie und wartet auf die Bestätigung des Sensors
  /// (`OK LIN` / `ERR LIN`), zeigt das Ergebnis an.
  Future<void> _sendLin(List<int> pts) async {
    final cmd = buildLinCommand(pts);
    final completer = Completer<bool>();
    final sub = c.ble.lines.listen((line) {
      if (line.contains('OK LIN')) {
        if (!completer.isCompleted) completer.complete(true);
      } else if (line.contains('ERR LIN')) {
        if (!completer.isCompleted) completer.complete(false);
      }
    });
    c.addLog('> $cmd');
    try {
      await c.ble.send(cmd);
    } catch (e) {
      await sub.cancel();
      _snack('Sendefehler: $e');
      return;
    }
    bool? ok;
    try {
      ok = await completer.future.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      ok = null;
    }
    await sub.cancel();
    if (!mounted) return;
    if (ok == null) {
      _snack('Keine Bestätigung erhalten – bitte erneut versuchen.');
    } else if (ok) {
      _snack('Kennlinie übernommen ✓');
      setState(() => c.linCurve = pts); // Status sofort aktualisieren
    } else {
      _snack('Kennlinie abgelehnt (ungültige Werte).');
    }
  }

  void _showCurveGraph(List<int> curve) {
    final cs = Theme.of(context).colorScheme;
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Korrekturlinie'),
        content: SizedBox(
          width: 320,
          height: 300,
          child: Column(
            children: [
              Expanded(
                child: CustomPaint(
                  size: Size.infinite,
                  painter: LinChartPainter(curve, cs.primary),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'X: Füllhöhe %   ·   Y: Volumen %   ·   grau = linear',
                style: TextStyle(
                    fontSize: 11, color: Theme.of(context).hintColor),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.download, size: 18),
                    label: const Text('Export'),
                    onPressed: () => _exportCurveCsv(curve),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.upload_file, size: 18),
                    label: const Text('Import'),
                    onPressed: () {
                      Navigator.pop(context);
                      _importCurveCsv();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Schließen')),
        ],
      ),
    );
  }

  // ---------------- Sicherung der Konfiguration ----------------

  /// Abschnitt „Sicherung": komplette Konfiguration in eine Datei schreiben
  /// oder aus einer Datei zurückspielen (z. B. nach einem Gerätetausch).
  Widget _backupBody() {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Sichert Kalibrierung (100 % und Nullpunkt), Glättung, Tankform, '
          'Fluidtyp, Kapazität, Instanz und Name in eine Datei. Die '
          'NMEA2000-Adresse gehört bewusst nicht dazu – sie wird am Bus '
          'ohnehin neu vergeben. PIN und DAC-Werkskalibrierung sind nicht enthalten.',
          style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                icon: const Icon(Icons.save_alt, size: 18),
                label: const Text('Sichern'),
                onPressed: c.connected ? _saveBackup : null,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.restore, size: 18),
                label: const Text('Einspielen'),
                onPressed: c.connected ? _restoreBackup : null,
              ),
            ),
          ],
        ),
        if (!c.connected) ...[
          const SizedBox(height: 8),
          Text('Dazu muss der Sensor verbunden sein.',
              style: TextStyle(fontSize: 12, color: cs.error)),
        ],
      ],
    );
  }

  /// Alle Werte vom Sensor holen und als JSON-Datei ablegen.
  Future<void> _saveBackup() async {
    final session = c.session;
    final st = c.status;
    if (st == null || !c.currentStatus || !c.connected || c.dfuRunning || _restoring) {
      _snack('Bitte aktuelle Sensordaten abwarten.');
      return;
    }
    List<int>? curve;
    try {
      final line = await c.ble.exchange(() => c.send('LIN'),
          (l) => l.startsWith('LIN;'), const Duration(seconds: 4));
      curve = parseLin(line);
    } catch (_) {}
    if (session != c.session || curve == null || !mounted) {
      _snack('Kennlinie nicht bestätigt. Keine Sicherung erstellt.');
      return;
    }
    final cal = await c.requestCal();
    if (cal == null) {
      _snack('Der Sensor meldet keinen Kalibrierwert – '
          'Firmware 1.2.9 oder neuer nötig.');
      return;
    }

    // Filterstärke (ab Firmware 1.3.0); ältere Firmware kennt FILT nicht.
    final filt =
        c.supportsV13 ? await c.requestFilt() : null;
    if (!mounted || !c.currentStatus || session != c.session || (c.supportsV13 && filt == null)) {
      _snack('Daten unvollständig. Keine Sicherung erstellt.');
      return;
    }

    final backup = SensorBackup(
      sourceId: c.id,
      created: DateTime.now(),
      sourceName: c.sensorName?.isNotEmpty == true
          ? c.sensorName
          : c.displayName,
      firmware: st.version,
      hwVariant: st.hwVariant,
      hwSuffix: st.hwSuffix,
      calibrated: cal.calibrated,
      calValue: cal.maxVal,
      calOffset: cal.offset,
      filter: filt,
      fluidType: st.fluidType,
      capacity: st.capacity,
      instance: st.instance,
      name: c.sensorName,
      curve: curve,
    );

    // Eingerückt schreiben, damit die Datei von Hand lesbar und korrigierbar
    // bleibt – das ist der Sinn des JSON-Formats gegenüber einem Rohabbild.
    final text = const JsonEncoder.withIndent('  ').convert(backup.toJson());
    final stamp = backup.created
        .toIso8601String()
        .substring(0, 16)
        .replaceAll(RegExp(r'[:\-]'), '')
        .replaceAll('T', '_');
    final safeName = (backup.sourceName ?? 'sensor')
        .replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');

    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Sicherung speichern',
        fileName: 'backup_${safeName}_$stamp.json',
        bytes: Uint8List.fromList(utf8.encode(text)),
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (path != null) _snack('Gesichert: ${path.split('/').last}');
    } catch (e) {
      _snack('Sicherung fehlgeschlagen: $e');
    }
  }

  /// Sicherungsdatei wählen, Inhalt zeigen und nach Bestätigung schreiben.
  Future<void> _restoreBackup() async {
    SensorBackup backup;
    try {
      final res = await FilePicker.platform.pickFiles(
          withData: true,
          type: FileType.custom,
          allowedExtensions: const ['json']);
      if (res == null || res.files.single.bytes == null) return;
      final map =
          jsonDecode(utf8.decode(res.files.single.bytes!)) as Map<String, dynamic>;
      backup = SensorBackup.fromJson(map);
    } on FormatException catch (e) {
      _snack(e.message);
      return;
    } catch (e) {
      _snack('Datei konnte nicht gelesen werden: $e');
      return;
    }

    if (!mounted) return;

    if (!c.connected || !c.currentStatus || c.dfuRunning || _restoring) {
      _snack('Bitte aktuelle Sensordaten abwarten.');
      return;
    }
    if (utf8.encode(backup.name ?? '').length > 24) {
      _snack('Name länger als 24 Byte. Sicherung bitte prüfen.');
      return;
    }
    final session = c.session;
    final target = c.status?.hwVariant;
    final mismatch = backup.hwVariant == null || target == null || backup.hwVariant != target;
    final allowCal = canRestoreCalibration(backup, c.id, target) &&
        (backup.calOffset == null || c.supportsV13);
    var includeCal = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('Sicherung einspielen?'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (mismatch) ...[
                Text(
                  'Achtung: Die Sicherung stammt von '
                  '${hwVariantLabel(backup.hwVariant)}, dieser Sensor ist '
                  '${hwVariantLabel(target)}. Die Kalibrierung passt dann '
                  'nicht.',
                  style: TextStyle(
                      color: Theme.of(dctx).colorScheme.error,
                      fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
              ],
              Text('Aus Sicherung vom '
                  '${backup.created.toString().substring(0, 16)}'
                  '${backup.sourceName != null ? " (${backup.sourceName})" : ""}:'),
              const SizedBox(height: 8),
              ..._backupSummary(backup).map(
                (l) => Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text('• $l'),
                ),
              ),
              const SizedBox(height: 12),
              if (backup.sourceId != c.id)
                const Text('Andere oder unbekannte Gerätekennung. Name und Instanz bleiben erhalten.'),
              if (allowCal)
                StatefulBuilder(builder: (_, update) => CheckboxListTile(
                  value: includeCal,
                  onChanged: (v) => update(() => includeCal = v == true),
                  title: const Text('Individuelle Kalibrierung übernehmen'),
                ))
              else
                const Text('Kalibrierung bleibt erhalten. Nur mit passender Gerätekennung und Variante übertragbar.'),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(dctx, true),
              child: const Text('Einspielen')),
        ],
      ),
    );
    if (!mounted || ok != true || _restoring) return;
    _restoring = true;
    showDialog<void>(context: context, barrierDismissible: false,
      builder: (_) => const PopScope(canPop: false, child: AlertDialog(
        title: Text('Werte werden geprüft …'), content: LinearProgressIndicator())));
    try {
      await _applyBackup(backup, session, includeCal && allowCal);
    } catch (e) {
      if (mounted) _snack('$e');
    } finally {
      if (mounted) Navigator.pop(context);
      _restoring = false;
    }
  }

  /// Menschenlesbare Zusammenfassung dessen, was geschrieben wird.
  List<String> _backupSummary(SensorBackup b) {
    final out = <String>[];
    if (b.calibrated && b.calValue != null) {
      out.add('Kalibrierwert: ${b.calValue}'
          '${b.calOffset != null ? ' (Nullpunkt ${b.calOffset})' : ''}');
    } else {
      out.add('Keine Kalibrierung im Backup. Sensorwerte bleiben erhalten.');
    }
    if (b.filter != null) out.add('Glättung: ${b.filter}');
    if (b.curve != null) out.add('Tankform: ${b.curve!.join(", ")}');
    if (b.fluidType != null) {
      out.add('Fluidtyp: ${fluidNames[b.fluidType] ?? b.fluidType}');
    }
    if (b.capacity != null) out.add('Kapazität: ${b.capacity} L');
    if (b.sourceId == c.id && b.instance != null) out.add('Instanz: ${b.instance}');
    if (b.sourceId == c.id && b.name?.isNotEmpty == true) out.add('Name: ${b.name}');
    return out;
  }

  /// Werte der Reihe nach auf den Sensor schreiben.
  ///
  /// Reihenfolge ist wichtig: Der Name kommt zuletzt, weil das BLE-Modul
  /// danach neu startet und die Verbindung trennt – alles davor muss also
  /// schon geschrieben sein.
  bool _restoring = false;
  Future<void> _applyBackup(SensorBackup b, int session, bool calibration) async {
    final steps = <MapEntry<String, String>>[];
    if (b.curve != null) {
      steps.add(MapEntry('Tankform', buildLinCommand(b.curve!)));
    }
    if (b.fluidType != null) steps.add(MapEntry('Fluidtyp', 'FLUID ${b.fluidType}'));
    if (b.capacity != null) steps.add(MapEntry('Kapazität', 'CAP ${b.capacity}'));
    if (b.sourceId == c.id && b.instance != null) steps.add(MapEntry('Instanz', 'INST ${b.instance}'));
    if (b.filter != null) {
      steps.add(MapEntry('Glättung', 'FILT ${b.filter}'));
    }
    if (calibration && b.calibrated && b.calValue != null) {
      // Ab Firmware 1.3.0 nimmt CAL den Nullpunkt als zweiten Wert mit
      // (CAL max,offset). Ältere Firmware liest nur die Zahl bis zum Komma
      // und ignoriert den Rest - das Kommando ist also abwärtskompatibel.
      final ofs = b.calOffset != null ? ',${b.calOffset}' : '';
      steps.add(MapEntry('Kalibrierung', 'CAL ${b.calValue}$ofs'));
    }
    if (b.sourceId == c.id && b.name?.isNotEmpty == true) {
      steps.add(MapEntry('Name', 'NAME ${b.name}'));
    }

    if (steps.isEmpty) throw StateError('Keine übertragbaren Daten.');
    final done = await restoreSteps(steps, (cmd, accepts) =>
        c.ble.exchange(() => c.send(cmd), accepts, const Duration(seconds: 5)),
        () => mounted && session == c.session && c.connected && c.currentStatus && !c.dfuRunning);
    if (mounted) _snack('Vom Sensor bestätigt: ${done.join(", ")}.');
  }

  Future<void> _confirmCalibrationDelete(String command, String field) async {
    final session = c.session;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('$field löschen?'),
      content: const Text('Der Messwert muss danach neu kalibriert werden. Bei Bedarf zuerst unter Wartung eine Sicherung erstellen.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx,false), child: const Text('Abbrechen')),
        FilledButton(onPressed: () => Navigator.pop(ctx,true), child: const Text('Löschen')),
      ]));
    if (ok == true && mounted && c.connected && session == c.session && !c.dfuRunning && !_restoring) _send(command);
  }

  /// Kennlinie als CSV speichern (Spalten: Füllhöhe %, Volumen %).
  Future<void> _exportCurveCsv(List<int> curve) async {
    final sb = StringBuffer('fuellhoehe_prozent,volumen_prozent\n');
    for (var i = 0; i < curve.length; i++) {
      sb.writeln('${i * 10},${curve[i]}');
    }
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Kennlinie speichern',
        fileName: 'kennlinie.csv',
        bytes: Uint8List.fromList(utf8.encode(sb.toString())),
        type: FileType.custom,
        allowedExtensions: const ['csv'],
      );
      if (path != null) _snack('Exportiert: ${path.split('/').last}');
    } catch (e) {
      _snack('Export fehlgeschlagen: $e');
    }
  }

  /// CSV wählen, die 11 Volumen-Werte lesen und als Kennlinie senden.
  Future<void> _importCurveCsv() async {
    try {
      final res = await FilePicker.platform.pickFiles(
          withData: true,
          type: FileType.custom,
          allowedExtensions: const ['csv']);
      if (res == null || res.files.single.bytes == null) return;
      final text = utf8.decode(res.files.single.bytes!);
      final vals = <int>[];
      for (final raw in text.split(RegExp(r'[\r\n]+'))) {
        final line = raw.trim();
        if (line.isEmpty) continue;
        final parts = line.split(RegExp(r'[;,\t]'));
        final v = double.tryParse(parts.last.trim().replaceAll(',', '.'));
        if (v == null) continue; // Kopfzeile / ungültig überspringen
        vals.add(v.round());
      }
      if (vals.length < 11) {
        _snack('CSV: 11 Werte nötig (gefunden: ${vals.length}).');
        return;
      }
      final pts = vals.take(11).map((v) => v.clamp(0, 100)).toList();
      for (var i = 1; i < 11; i++) {
        if (pts[i] < pts[i - 1]) {
          _snack('CSV: Werte müssen von 0 auf 100 steigen.');
          return;
        }
      }
      await _sendLin(pts);
    } catch (e) {
      _snack('Import fehlgeschlagen: $e');
    }
  }

  // ---------------- Aufbau ----------------

  @override
  Widget build(BuildContext context) {
    return _showSettings ? _buildSettingsScaffold() : _buildMainScaffold();
  }

  Widget _buildMainScaffold() {
    return Scaffold(
      appBar: AppBar(
        title: Text(_title),
        actions: [
          IconButton(
            icon: Badge(
              isLabelVisible: c.updateAvailable,
              child: const Icon(Icons.settings),
            ),
            tooltip: c.updateAvailable
                ? 'Wartung – Firmware-Update verfügbar'
                : 'Wartung & Diagnose',
            onPressed: c.connected
                ? () => setState(() => _showSettings = true)
                : null,
          ),
        ],
      ),
      body: _buildMainBody(),
    );
  }

  Widget _buildMainBody() {
    if (!c.connected) return _disconnectedHint();
    if (c.bootloaderMode) return _bootloaderCard();
    // Live-Anzeige plus direkt erreichbare Einstellungen - das Zahnrad
    // behält nur Update, Werksreset und das Log (Diagnose-Konsole).
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        _levelCard(),
        const SizedBox(height: 12),
        _section(
          icon: Icons.tune,
          title: 'Kalibrierung',
          child: _calibBody(),
        ),
        _section(
          icon: Icons.water_drop_outlined,
          title: 'Tankform',
          child: _tankFormBody(),
        ),
        _section(
          icon: Icons.settings_outlined,
          title: 'Konfiguration',
          child: _configBody(),
        ),
        _section(
          icon: Icons.save_outlined,
          title: 'Sicherung',
          child: _backupBody(),
        ),
        _section(
          icon: Icons.bluetooth,
          title: 'Modul & Name',
          child: _moduleBody(),
        ),
      ],
    );
  }

  Widget _disconnectedHint() {
    final hint = Theme.of(context).hintColor;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (c.pairingPaused) ...[
              const CircularProgressIndicator(),
              const SizedBox(height: 12),
              Text(c.pairingHint, textAlign: TextAlign.center),
              const Text('Die App verbindet sich anschließend automatisch.',
                  textAlign: TextAlign.center),
            ] else if (c.connecting) ...[
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text('Verbinde…', style: TextStyle(color: hint)),
            ] else ...[
              Icon(Icons.bluetooth_disabled, size: 48, color: hint),
              const SizedBox(height: 12),
              Text('Verbindung getrennt',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              if (c.awaitingPairingStatus)
                const Text('Neustart noch nicht bestätigt. Bei abgelehnter PIN zuerst den BLE-Neustart abwarten. Keinen weiteren Werksreset auslösen.',
                    textAlign: TextAlign.center),
              Text('Es wird automatisch neu verbunden, sobald der Sensor '
                  'erreichbar ist.',
                  textAlign: TextAlign.center, style: TextStyle(color: hint)),
              const SizedBox(height: 16),
              FilledButton.icon(
                icon: const Icon(Icons.link),
                label: const Text('Jetzt verbinden'),
                onPressed: () => c.connect(manual: true).catchError((_) {}),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _bootloaderCard() {
    final cs = Theme.of(context).colorScheme;
    final hint = Theme.of(context).hintColor;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.system_update_alt, size: 48, color: cs.primary),
            const SizedBox(height: 12),
            Text('Sensor im Bootloader-Modus',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text('Bootloader-Version: ${c.bootloaderVersion ?? '–'}',
                style: TextStyle(color: hint)),
            const SizedBox(height: 6),
            Text('Der Sensor sendet keine Messwerte und wartet auf ein '
                'Firmware-Update.',
                textAlign: TextAlign.center, style: TextStyle(color: hint)),
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.system_update, size: 18),
              label: const Text('Zum Firmware-Update'),
              onPressed: () => setState(() => _showSettings = true),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------- Einstellungen ----------------

  Widget _buildSettingsScaffold() {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) setState(() => _showSettings = false);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => setState(() => _showSettings = false),
          ),
          title: Text('Wartung – $_title'),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(30),
            child: _settingsStatusStrip(),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
          children: [
            _section(
              icon: Icons.system_update,
              title: 'Firmware-Update',
              child: _updateBody(),
              initiallyExpanded: c.updateAvailable,
            ),
            _section(
              icon: Icons.vertical_align_bottom,
              title: 'Nullpunkt-Kalibrierung',
              child: _zeroCalBody(),
            ),
            _section(
              icon: Icons.lock_outline,
              title: 'Sicherheit (Kopplungs-PIN)',
              child: _securityBody(),
            ),
            _section(
              icon: Icons.restart_alt,
              title: 'Zurücksetzen',
              child: _resetBody(),
            ),
            if (DevMode.on) ...[
              _section(
                icon: Icons.article_outlined,
                title: 'Log & Konsole',
                child: _logBody(),
                initiallyExpanded: true,
              ),
              _section(
                icon: Icons.developer_mode,
                title: 'Entwicklermodus',
                child: _devModeBody(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Schmale Leiste oben in den Einstellungen: Füllstand (% / L) + Empfang.
  Widget _settingsStatusStrip() {
    final cs = Theme.of(context).colorScheme;
    final s = c.status;
    String txt;
    if (c.bootloaderMode) {
      txt = 'Bootloader-Modus';
    } else if (s?.level != null) {
      final lvl = s!.level!;
      final liters = s.capacity != null
          ? ' · ${(lvl * s.capacity! / 100).toStringAsFixed(0)} L'
          : '';
      txt = '${lvl.toStringAsFixed(1)} %$liters';
    } else {
      txt = '–';
    }
    return Container(
      height: 30,
      width: double.infinity,
      color: cs.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Icon(Icons.water_drop, size: 15, color: cs.primary),
          const SizedBox(width: 6),
          Text(txt,
              style: const TextStyle(
                  fontSize: 12.5, fontWeight: FontWeight.w600)),
          const Spacer(),
          _signalIndicator(showDbm: false),
        ],
      ),
    );
  }

  /// Empfangsqualität als 5-Balken-Symbol (+ optional dBm).
  Widget _signalIndicator({bool showDbm = true}) {
    final rssi = c.rssi;
    final lit = signalLit(rssi);
    final color = signalColor(lit);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SignalBars(lit: lit, color: color),
        if (showDbm) ...[
          const SizedBox(width: 6),
          Text(rssi != null ? '$rssi dBm' : '–',
              style:
                  TextStyle(fontSize: 11, color: Theme.of(context).hintColor)),
        ],
      ],
    );
  }

  bool _listEq(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Widget _levelCard() {
    final s = c.status;
    final level = (s?.level ?? 0).clamp(0.0, 100.0);
    final color = levelColor(level.toDouble());
    final cs = Theme.of(context).colorScheme;
    final calibrated = s?.calibrated == true;
    final tankform = c.linCurve != null &&
        !_listEq(c.linCurve!, List.generate(11, (i) => i * 10));
    return Card(
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Row(
              children: [
                _miniBadge(Icons.verified, 'Kalibriert', calibrated),
                const SizedBox(width: 12),
                _miniBadge(Icons.timeline, 'Tankform', tankform),
                const Spacer(),
                _signalIndicator(),
              ],
            ),
            Text(
              s?.level != null ? '${s!.level!.toStringAsFixed(1)} %' : '– %',
              style: TextStyle(
                fontSize: 52,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
            if (s != null && s.level != null && s.capacity != null) ...[
              Text(
                '≈ ${(s.level! * s.capacity! / 100).toStringAsFixed(0)} L',
                style: TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurfaceVariant),
              ),
              Text(
                'von ${s.capacity} L Tankvolumen',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: LinearProgressIndicator(
                value: level / 100,
                minHeight: 22,
                backgroundColor: cs.surface,
                valueColor: AlwaysStoppedAnimation(color),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _stat(Icon(Icons.thermostat, size: 22, color: cs.primary),
                    s?.temp != null ? '${s!.temp!.toStringAsFixed(1)} °C' : '–'),
                _stat(Icon(Icons.opacity, size: 22, color: cs.primary),
                    fluidNames[s?.fluidType] ?? '–'),
                _stat(TankGlyph(size: 22, color: cs.primary),
                    s?.capacity != null ? '${s!.capacity} L' : '–'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(Widget icon, String text) {
    return Column(
      children: [
        SizedBox(height: 22, child: icon),
        const SizedBox(height: 4),
        Text(text, style: const TextStyle(fontWeight: FontWeight.w500)),
      ],
    );
  }

  /// Kleines Status-Symbol (aktiv = farbig, sonst ausgegraut).
  Widget _miniBadge(IconData icon, String label, bool active) {
    final col = active
        ? Theme.of(context).colorScheme.primary
        : Theme.of(context).disabledColor;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: col),
        const SizedBox(width: 3),
        Text(label,
            style: TextStyle(
                fontSize: 11, color: col, fontWeight: FontWeight.w500)),
      ],
    );
  }

  Widget _section({
    required IconData icon,
    required String title,
    required Widget child,
    bool initiallyExpanded = false,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        leading: Icon(icon),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        initiallyExpanded: initiallyExpanded,
        children: [child],
      ),
    );
  }

  Widget _configBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('Fluidtyp'),
            const Spacer(),
            DropdownButton<int>(
              value: _fluidSel,
              items: fluidNames.entries
                  .map((e) =>
                      DropdownMenuItem(value: e.key, child: Text(e.value)))
                  .toList(),
              onChanged: (v) => setState(() => _fluidSel = v ?? 1),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: () => _send('FLUID $_fluidSel'),
              child: const Text('Senden'),
            ),
          ],
        ),
        _fieldRow(_capCtrl, 'Kapazität (L)',
            () => _send('CAP ${_capCtrl.text.trim()}')),
        _fieldRow(_instCtrl, 'Instanz (0..15)',
            () => _send('INST ${_instCtrl.text.trim()}')),
        const Divider(height: 24),
        _filterBlock(),
      ],
    );
  }

  /// Glättung des Messwerts (EMA-Filter der Firmware, Kommando FILT).
  Widget _filterBlock() {
    final hint = Theme.of(context).hintColor;
    final v13 = c.supportsV13;
    // Zeitkonstante bei 100-ms-Messtakt: tau ~ -0,1 s / ln(anteil_alt)
    String tau;
    if (_filtSel <= 0) {
      tau = 'aus';
    } else {
      final t = -0.1 / math.log(_filtSel / 1000.0);
      tau = t >= 1 ? '≈ ${t.toStringAsFixed(1)} s' : '≈ ${(t * 1000).round()} ms';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Glättung', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(
          'Dämpft schwappende Füllstände (Wellengang). 0 = aus, hohe Werte '
          'glätten stark, machen die Anzeige aber träger.',
          style: TextStyle(color: hint, fontSize: 13),
        ),
        Row(
          children: [
            Expanded(
              child: Slider(
                value: _filtSel.toDouble(),
                min: 0,
                max: 990,
                divisions: 99,
                label: '$_filtSel',
                onChanged: v13
                    ? (v) => setState(() {
                          _filtSel = (v / 10).round() * 10;
                          _filtTouched = true;
                        })
                    : null,
              ),
            ),
            SizedBox(
              width: 86,
              child: Text('$_filtSel\n$tau',
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: v13
                  ? () async {
                      await _send('FILT $_filtSel');
                      _filtTouched = false; // Sensorwert wieder übernehmen
                      await Future<void>.delayed(
                          const Duration(milliseconds: 300));
                      await c.requestFilt();
                    }
                  : null,
              child: const Text('Senden'),
            ),
          ],
        ),
        if (v13 && c.filtValue != null)
          Text('Im Sensor gespeichert: ${c.filtValue}',
              style: TextStyle(fontSize: 12, color: hint)),
        if (!v13)
          Text('Braucht Firmware 1.3.0 oder neuer.',
              style: TextStyle(fontSize: 12, color: hint)),
      ],
    );
  }

  Widget _fieldRow(
      TextEditingController ctrl, String label, VoidCallback onSend) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: label,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.tonal(onPressed: onSend, child: const Text('Senden')),
        ],
      ),
    );
  }

  Widget _calibBody() {
    final calibrated = c.status?.calibrated == true;
    const okColor = Color(0xFF43A047);
    final hint = Theme.of(context).hintColor;
    final v13 = c.supportsV13;
    final raw = c.status?.rawPress;
    final offset = c.zeroOffset;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: (calibrated ? okColor : hint).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(calibrated ? Icons.check_circle : Icons.info_outline,
                  size: 18, color: calibrated ? okColor : hint),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  calibrated
                      ? 'Sensor ist auf 100 % kalibriert.'
                      : 'Nicht kalibriert – es gilt der Werkswert.',
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: calibrated ? okColor : hint),
                ),
              ),
            ],
          ),
        ),
        if (DevMode.on && v13 && raw != null) ...[
          const SizedBox(height: 10),
          _rawPressLine(raw, offset, hint),
        ],
        const SizedBox(height: 12),
        const Text(
            'Tank vollständig füllen, dann »Voll (100 %)« drücken. Die selten '
            'nötige Nullpunkt-Kalibrierung (leerer Tank) liegt unter dem '
            'Zahnrad oben rechts.',
            style: TextStyle(color: Colors.grey, fontSize: 13)),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: () => _send('CAL100'),
                child: const Text('Voll (100 %)'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                style: _resetButtonStyle(),
                onPressed: () => _confirmCalibrationDelete('CALRESET','100-%-Wert'),
                child: const Text('100%-Reset'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Rohdruck-/Nullpunkt-Zeile (P-Feld) - in der Kalibrierkarte und in der
  /// Nullpunkt-Sektion im Zahnrad. Expanded, damit nichts rechts überläuft.
  Widget _rawPressLine(int raw, int? offset, Color hint) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.speed, size: 18, color: hint),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            'Rohdruck ${(raw / 1000).toStringAsFixed(2)} mBar'
            '${offset != null ? '\nNullpunkt ${(offset / 1000).toStringAsFixed(2)} mBar' : ''}',
            style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  /// Leichter Rotton für Reset-Taster.
  ButtonStyle _resetButtonStyle() {
    final err = Theme.of(context).colorScheme.error;
    return OutlinedButton.styleFrom(
      foregroundColor: err.withValues(alpha: 0.85),
      side: BorderSide(color: err.withValues(alpha: 0.45)),
    );
  }

  /// Nullpunkt-Kalibrierung - im Zahnrad-Menü (wird selten gebraucht).
  Widget _zeroCalBody() {
    final hint = Theme.of(context).hintColor;
    final v13 = c.supportsV13;
    final raw = c.status?.rawPress;
    final offset = c.zeroOffset;
    // Ohne sichtbare Rohdruckzeile waere der Verweis darauf sinnlos.
    final probe = DevMode.on
        ? 'Der Rohdruck muss nach der Kalibrierung etwa 0 zeigen.'
        : 'Der Füllstand muss danach 0 % zeigen.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Setzt den aktuell anliegenden Druck als 0 %. Nur bei LEEREM Tank '
          'ausführen - danach bei vollem Tank die 100%-Kalibrierung. Selten '
          'nötig, z. B. nach einem Sensortausch oder bei Nullpunkt-Drift. '
          '$probe',
          style: TextStyle(color: hint, fontSize: 13),
        ),
        if (DevMode.on && v13 && raw != null) ...[
          const SizedBox(height: 10),
          _rawPressLine(raw, offset, hint),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: v13 ? _confirmZeroCal : null,
                child: const Text('Leer (0 %)'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                style: _resetButtonStyle(),
                onPressed: v13 ? () => _confirmCalibrationDelete('CAL0RESET','Nullpunkt') : null,
                child: const Text('Null-Reset'),
              ),
            ),
          ],
        ),
        if (!v13) ...[
          const SizedBox(height: 8),
          Text('Braucht Firmware 1.3.0 oder neuer.',
              style: TextStyle(fontSize: 12, color: hint)),
        ],
      ],
    );
  }

  /// Sicherheit: Kopplungs-PIN ändern + Bond-Diagnose (ab Firmware 2.0.0).
  Widget _securityBody() {
    final hint = Theme.of(context).hintColor;
    final b = c.bondsInfo;
    String bondText = '–';
    if (b != null) {
      final sec = switch (b.secState) {
        0 => 'Kopplung wiedererkannt',
        1 => 'neu gekoppelt',
        255 => 'noch keine Meldung',
        _ => 'Status ${b.secState}',
      };
      bondText = '${b.count} Gerät(e) im Modul gespeichert · $sec';
    } else if (c.bondsUnsupported) {
      bondText = 'Bond-Abfrage von dieser Funkmodul-Firmware nicht '
          'unterstützt${c.moduleFw != null ? ' (Modul ${c.moduleFw})' : ''} – '
          'für den Betrieb ohne Bedeutung.';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Die Verbindung ist mit einer 6-stelligen Kopplungs-PIN gesichert '
          '(Werks-PIN laut Etikett, bei Altgeräten 123123). Beim ersten Verbinden fragt '
          'das Handy die PIN ab. Nach einer Änderung werden alle bestehenden '
          'Kopplungen gelöscht – jedes Gerät muss sich neu koppeln, auch '
          'dieses.',
          style: TextStyle(color: hint, fontSize: 13),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _pinCtrl,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: const InputDecoration(
                  labelText: 'Neue PIN (6 Ziffern)',
                  border: OutlineInputBorder(),
                  isDense: true,
                  counterText: '',
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _confirmPinChange,
              child: const Text('Ändern'),
            ),
          ],
        ),
        if (DevMode.on) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.link, size: 18),
                label: const Text('Bond-Status'),
                onPressed: () => _send('BONDS'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(bondText,
                    style: TextStyle(fontSize: 12, color: hint)),
              ),
            ],
          ),
        ],
      ],
    );
  }

  /// Sicherheitsabfrage und PIN-Wechsel (Kommando PIN).
  Future<void> _confirmPinChange() async {
    final pin = _pinCtrl.text.trim();
    if (pin.length != 6 || int.tryParse(pin) == null) {
      _snack('Die PIN muss aus genau 6 Ziffern bestehen.');
      return;
    }
    final session = c.session;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Kopplungs-PIN ändern?'),
        content: Text(
            'Neue PIN: $pin\n\n'
            'Der Sensor löscht dabei alle gespeicherten Kopplungen und '
            'startet das Funkmodul neu – die Verbindung trennt sich. Beim '
            'nächsten Verbinden fragt jedes Gerät die neue PIN ab.\n\n'
            'Falls sich ein Gerät danach nicht koppeln will: dort in den '
            'Bluetooth-Einstellungen den Sensor entfernen (die App macht '
            'das auf diesem Gerät automatisch).'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('PIN ändern')),
        ],
      ),
    );
    if (ok != true) return;
    if (!mounted || _restoring || !c.currentStatus || !c.connected || c.dfuRunning || session != c.session) return;
    try {
      final reply = await c.ble.exchange(
        () => c.send(sensorPinCommand(pin, c.status?.version)),
        (line) => parseSensorPinAck(line) != null,
        const Duration(seconds: 5),
      );
      final accepted = parseSensorPinAck(reply) == true;
      if (!accepted) {
        _snack('PIN abgelehnt. Geräteschlüssel und Speicher prüfen. Kopplung bleibt erhalten.');
        return;
      }
    } catch (_) {
      _snack('PIN-Änderung nicht bestätigt. Kopplung prüfen.');
      return;
    }
    if (mounted) _pinCtrl.clear();
    final gone = await c.preparePairing();
    if (!mounted) return;
    _snack(gone
        ? 'PIN gespeichert. Danach mit der neuen PIN koppeln.'
        : 'PIN gespeichert. Alte Kopplung ggf. in den Bluetooth-Einstellungen entfernen. Wartezeit beachten.');
  }

  /// Sicherheitsabfrage und Nullpunkt-Kalibrierung (CAL0).
  Future<void> _confirmZeroCal() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nullpunkt setzen?'),
        content: const Text(
            'Der aktuell anliegende Druck wird als 0 % übernommen.\n\n'
            'Der Tank muss dazu LEER sein (bzw. der Sensor drucklos). '
            'Danach bei vollem Tank die 100%-Kalibrierung ausführen.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Nullpunkt setzen')),
        ],
      ),
    );
    if (ok != true) return;
    await _send('CAL0');
    // Kurz warten und die Kalibrierwerte neu abfragen, damit der
    // angezeigte Nullpunkt stimmt.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await c.requestCal();
  }

  Widget _tankFormBody() {
    final cap = c.status?.capacity;
    final cs = Theme.of(context).colorScheme;
    final identity = List.generate(11, (i) => i * 10);
    final curve = c.linCurve;
    final isCustom = curve != null && !_listEq(curve, identity);
    final statusText = curve == null
        ? 'unbekannt – auf „Auslesen" tippen'
        : (isCustom ? 'angepasst (Tankform aktiv)' : 'Standard (linear)');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(isCustom ? Icons.tune : Icons.timeline,
                size: 18, color: cs.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text('Kennlinie: $statusText',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            IconButton(
              icon: const Icon(Icons.show_chart),
              tooltip: 'Als Graph anzeigen',
              onPressed: curve == null ? null : () => _showCurveGraph(curve),
            ),
            TextButton(
                onPressed: () => _send('LIN'), child: const Text('Auslesen')),
          ],
        ),
        if (curve != null)
          Text('Werte (Vol.-% je 10 % Höhe): ${curve.join(", ")}',
              style: const TextStyle(color: Colors.grey, fontSize: 12)),
        const Divider(height: 20),
        Text(
          cap != null
              ? 'Tank leeren, dann Zeile für Zeile die angegebene Menge einfüllen '
                  'und nach jedem Schritt »Übernehmen« tippen.'
              : 'Erst die Kapazität setzen (oben), dann die Tankform einmessen.',
          style: const TextStyle(color: Colors.grey, fontSize: 13),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.straighten, size: 18),
          label: const Text('Messung vorbereiten'),
          onPressed: () => _sendLin(List.generate(11, (i) => i * 10)),
        ),
        const SizedBox(height: 4),
        const Text(
            'setzt die Kennlinie auf linear – der Sensor zeigt dann die rohe Höhe',
            style: TextStyle(color: Colors.grey, fontSize: 11)),
        const SizedBox(height: 8),
        ...List.generate(11, (i) => _tankRow(i, cap)),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            icon: const Icon(Icons.upload, size: 18),
            label: const Text('Kennlinie berechnen & senden'),
            onPressed: _sendTankForm,
          ),
        ),
      ],
    );
  }

  Widget _tankRow(int i, int? cap) {
    String fill;
    if (cap == null) {
      fill = '${i * 10}% Volumen';
    } else if (i == 0) {
      fill = 'Tank leeren';
    } else {
      final step = cap / 10;
      final total = cap * i / 10;
      fill = '+${step.toStringAsFixed(1)} L  (∑ ${total.toStringAsFixed(1)} L)';
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 38,
            child: Text('${i * 10}%',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          Expanded(child: Text(fill, style: const TextStyle(fontSize: 13))),
          SizedBox(
            width: 60,
            child: TextField(
              controller: _heightCtrls[i],
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              decoration: const InputDecoration(
                isDense: true,
                hintText: '%',
                border: OutlineInputBorder(),
                contentPadding:
                    EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Aktuellen Füllstand übernehmen',
            icon: const Icon(Icons.download),
            onPressed: () => _captureHeight(i),
          ),
        ],
      ),
    );
  }

  Widget _moduleBody() {
    final cs = Theme.of(context).colorScheme;
    final fw = c.status?.version;
    final hwv = c.status?.hwVariant;
    final hws = c.status?.hwSuffix;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.memory, size: 18, color: cs.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text('Firmware-Version: ${fw ?? '–'}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ],
        ),
        // Hardware-Variante (Messprinzip) nur zeigen, wenn der Sensor sie
        // meldet - Firmware vor 1.2.9 kennt das HWV-Feld noch nicht.
        if (hwv != null) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(Icons.category, size: 18, color: cs.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text('HW-Variante: ${hwVariantLabel(hwv, hws)}',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ],
        if (c.updateAvailable) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(Icons.system_update,
                    size: 18, color: cs.onPrimaryContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Update verfügbar: V${c.latestVersion ?? ''} '
                    '– über das Zahnrad oben rechts.',
                    style: TextStyle(
                        color: cs.onPrimaryContainer, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ],
        const Divider(height: 24),
        const Text(
          'Der Name wird im Sensor gespeichert und erscheint als Bluetooth-Name '
          'und in der NMEA2000-Geräteliste (Plotter). Nach dem Ändern startet '
          'das Modul neu und die Verbindung trennt sich – danach neu verbinden.',
          style: TextStyle(color: Colors.grey, fontSize: 13),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _nameCtrl,
                focusNode: _nameFocus,
                maxLength: 20,
                decoration: const InputDecoration(
                  labelText: 'Sensorname',
                  border: OutlineInputBorder(),
                  isDense: true,
                  counterText: '',
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _changeName, child: const Text('Ändern')),
          ],
        ),
      ],
    );
  }

  /// Firmware-Update (OTA) - im Zahnrad-Menü.
  Widget _updateBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Firmware über Bluetooth übertragen. Der Sensor startet dazu neu und '
          'ist währenddessen nicht messbereit.',
          style: TextStyle(color: Colors.grey, fontSize: 13),
        ),
        const SizedBox(height: 12),

        FirmwareChannelSettings(
            registry: widget.registry,
            changed: _fwLoading ? null : () {
              setState(() {
                _fwAssets = [];
                _fwSel = null;
                _fwError = null;
              });
              if (FirmwareChannels.automatic) _loadGithubFirmware();
            },
          ),
        // --- Aus GitHub ---
        Row(
          children: [
            const Text('Aus GitHub-Releases',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const Spacer(),
            IconButton(
              tooltip: 'Verfügbare Versionen laden',
              icon: _fwLoading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh),
              onPressed: _fwLoading ? null : _loadGithubFirmware,
            ),
          ],
        ),
        if (_fwError != null)
          Text(_fwError!,
              style: const TextStyle(color: Colors.red, fontSize: 12)),
        if (_fwAssets.isEmpty && !_fwLoading && _fwError == null)
          const Text('Noch nicht geladen – auf ↻ tippen.',
              style: TextStyle(color: Colors.grey, fontSize: 12)),
        if (_fwAssets.isNotEmpty)
          DropdownButton<FirmwareAsset>(
            isExpanded: true,
            value: _fwSel,
            hint: const Text('Version wählen'),
            items: _fwAssets
                .asMap()
                .entries
                .map((e) => DropdownMenuItem(
                      value: e.value,
                      child: Text(
                        isRollback(c.installedVersion, e.value.version)
                            ? 'Rollback · ${e.value.label}'
                            : e.key == 0
                            ? '${e.value.label}   ·   neueste'
                            : e.value.label,
                        style: e.value.preview ? const TextStyle(color: Colors.deepOrange) : null,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ))
                .toList(),
            onChanged: (v) => setState(() => _fwSel = v),
          ),
        if (_fwAssets.isNotEmpty) const SizedBox(height: 8),
        if (_fwAssets.isNotEmpty)
          FilledButton.icon(
            icon: const Icon(Icons.cloud_download, size: 18),
            label: const Text('Gewählte Version aktualisieren'),
            onPressed: _fwSel == null ? null : () => _updateFromGithub(_fwSel!),
          ),

        const Divider(height: 24),
        // --- Lokale Datei ---
        const Text('Lokale Datei',
            style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          icon: const Icon(Icons.folder_open, size: 18),
          label: const Text('.bin-Datei wählen & aktualisieren'),
          onPressed: _startFirmwareUpdate,
        ),

      ],
    );
  }

  Widget _resetBody() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('DAC-Werkskalibrierung, OTP und Werks-PIN bleiben immer erhalten.'),
      if (!c.currentStatus)
        const Text('Warte auf den aktuellen Sensorstatus …')
      else if (c.status?.resetScopes != true)
        const Text('Die erweiterten Reset-Funktionen benötigen Firmware 2.3.1-rc.2 mit RST-Unterstützung.'),
      for (final scope in SensorReset.values)
        if (scope != SensorReset.full || DevMode.on) ...[
          const Divider(height: 24),
          if (scope == SensorReset.full)
            const Text('Nur im Entwicklermodus', style: TextStyle(fontWeight: FontWeight.bold)),
          Text(scope.description),
          const SizedBox(height: 6),
          OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: _resetBusy || !_canReset(scope) ? null : () => _confirmReset(scope),
            child: Text('${scope.title} …'),
          ),
        ],
    ],
  );

  /// Verfügbare Firmware-Versionen aus den GitHub-Releases laden.
  Future<void> _loadGithubFirmware() async {
    setState(() {
      _fwLoading = true;
      _fwError = null;
    });
    try {
      final assets = await SensorConnection.fwRepo.fetchBinAssets(refresh: true);
      if (!mounted) return;
      SensorConnection.fwAssets = assets; // roh, andere Seiten filtern selbst
      final match = c.choices(assets);
      final current = c.status?.version;
      c.setUpdateInfo(match.firstOrNull?.version, current != null && match.isNotEmpty &&
          isNewerVersion(match.first.version, current));
      setState(() {
        _fwAssets = match;
        _fwSel = match.isNotEmpty ? match.first : null;
        if (match.isEmpty) {
          _fwError = assets.isEmpty
              ? 'Keine Firmware im gewählten Kanal gefunden.'
              : 'Kein passendes Update oder freigegebener Rollback für dieses Gerät.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _fwAssets = [];
        _fwSel = null;
        _fwError = 'Laden fehlgeschlagen: $e';
      });
    } finally {
      if (mounted) setState(() => _fwLoading = false);
    }
  }

  /// Gewählte Firmware herunterladen und das Update starten.
  Future<void> _updateFromGithub(FirmwareAsset a) async {
    if (!c.choices(SensorConnection.fwAssets).contains(a) || c.device == null || !mounted || !await confirmFirmware(context, a) || !mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(children: [
          CircularProgressIndicator(),
          SizedBox(width: 16),
          Expanded(child: Text('Lade Firmware …')),
        ]),
      ),
    );
    Uint8List fw;
    try {
      fw = await GithubReleases.download(a.url);
      a.verify(fw);
    } catch (e) {
      if (mounted) Navigator.pop(context);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Download fehlgeschlagen: $e')));
      }
      return;
    }
    if (mounted) Navigator.pop(context); // Lade-Dialog schließen
    if (!mounted || !a.enabled) return;
    if (a.preview && (fw.length != a.size || !latin1.decode(fw).contains(a.version) ||
        a.hwVariant != c.status?.hwVariant)) {
      _snack('Die heruntergeladene Testversion passt nicht zum Release.');
      return;
    }
    await _runFirmwareUpdate(fw, a.assetName, asset: a);
  }

  // Bildschirm während des OTA anlassen (Method-Channel zur MainActivity,
  // kein Zusatz-Plugin). Auf iOS/ohne Handler einfach wirkungslos.
  static const MethodChannel _screenChannel = MethodChannel('app/screen');
  Future<void> _keepScreenOn(bool on) async {
    try {
      await _screenChannel.invokeMethod(on ? 'keepOn' : 'allowOff');
    } catch (_) {}
  }

  Future<void> _startFirmwareUpdate() async {
    if (c.device == null) return;
    final result = await FilePicker.platform.pickFiles(
        withData: true, type: FileType.custom, allowedExtensions: const ['bin']);
    if (result == null || result.files.single.bytes == null) return;
    await _runFirmwareUpdate(
        result.files.single.bytes!, result.files.single.name);
  }

  /// Gemeinsamer Update-Ablauf für lokale Datei und GitHub-Download.
  Future<void> _runFirmwareUpdate(Uint8List fw, String name, {FirmwareAsset? asset}) async {
    if (c.device == null) return;

    // Es darf nur EIN OTA-Update gleichzeitig laufen (Mehrsensor-Betrieb).
    if (!DevMode.on && name.contains('-rc.')) {
      _snack('Testversionen erfordern den Entwicklermodus.');
      return;
    }
    final activeDfu = widget.registry.dfuActive;
    if (activeDfu != null && activeDfu != c) {
      _snack('Es läuft bereits ein Firmware-Update auf einem anderen Sensor.');
      return;
    }

    final token = c.session;
    if (!c.connected || _restoring || c.dfuRunning || (!c.bootloaderMode && !c.currentStatus)) {
      _snack('Bitte die aktuelle Gerätekennung abwarten.');
      return;
    }
    final targetVersion = checkedSensorImage(fw, name, asset: asset,
        recovery: c.bootloaderMode, variant: c.status?.hwVariant, current: c.status?.version);
    final imgErr = validateAppImage(fw) ?? (targetVersion == null
        ? 'Paket, Version oder Gerätekennung nicht bestätigt. Bitte ein passendes LevelSense-Release oder ein geprüftes lokales Image verwenden.'
        : null);
    if (imgErr != null) {
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('Ungültige Firmware-Datei'),
            content: Text('$name\n\n$imgErr'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('OK')),
            ],
          ),
        );
      }
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Firmware-Update'),
        content: Text('Datei: $name\nGröße: ${fw.length} Byte\n\n'
            'Der Sensor startet neu und ist während des Updates nicht '
            'messbereit. Fortfahren?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Update starten')),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    if (token != c.session || !c.connected || widget.registry.dfuActive != null ||
        _restoring || targetVersion == null || (!DevMode.on && name.contains('-rc.')) ||
        (asset != null && !c.choices(SensorConnection.fwAssets).contains(asset))) {
      _snack('Gerätestatus geändert. Bitte erneut prüfen.');
      return;
    }
    final status = ValueNotifier<String>('Start …');
    final progress = ValueNotifier<double>(0);
    final blVersion = ValueNotifier<String?>(null);

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Firmware-Update'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder<String>(
                  valueListenable: status,
                  builder: (_, v, __) => Text(v, textAlign: TextAlign.center)),
              const SizedBox(height: 14),
              ValueListenableBuilder<double>(
                  valueListenable: progress,
                  builder: (_, v, __) =>
                      LinearProgressIndicator(value: v > 0 ? v : null)),
              ValueListenableBuilder<String?>(
                valueListenable: blVersion,
                builder: (_, v, __) => v == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text('Bootloader v$v',
                            style: const TextStyle(
                                color: Colors.grey, fontSize: 12)),
                      ),
              ),
            ],
          ),
        ),
      ),
    );

    String? error;
    widget.registry.dfuActive = c; // Auto-Reconnect + weitere OTAs sperren
    c.dfuRunning = true;
    await _keepScreenOn(true); // Display während des Updates anlassen
    try {
      await DfuTransfer(
        ble: c.ble,
        device: c.device!,
        firmware: fw,
        assetHwVariant: hwvFromAssetName(name),
        onProgress: (s, p) {
          status.value = s;
          progress.value = p;
        },
        onBootloaderVersion: (v) => blVersion.value = v,
      ).run();
    } catch (e) {
      error = '$e';
    } finally {
      await _keepScreenOn(false);
      c.dfuRunning = false;
      widget.registry.dfuActive = null;
      // Der DFU hat die Verbindung selbst verwaltet -> Auftrag neu aufsetzen,
      // damit der Sensor nach seinem Neustart automatisch wiederkommt.
      c.kickReconnect();
    }

    var started = false;
    if (error == null) {
      status.value = 'Übertragen · Start wird geprüft …';
      for (var i = 0; i < 80 && mounted; i++) {
        if (c.connected && c.session != token && c.currentStatus &&
            c.status?.version == targetVersion && c.status?.hwVariant == hwvFromAssetName(name)) {
          started = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
    if (mounted) Navigator.pop(context);
    if (mounted) {
      showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(error != null ? 'Update fehlgeschlagen' :
              started ? 'Start geprüft' : 'Übertragen · Start ausstehend'),
          content: Text(error == null
              ? (started ? 'Firmware $targetVersion läuft auf diesem Sensor.'
                  : 'Bitte Verbindung und Zielversion $targetVersion prüfen.')
              : 'Fehler: $error\n\nVerbindung und Firmwarestand prüfen. '
                  'Bei weißem Blinken im Bootloader das Update erneut starten.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context), child: const Text('OK')),
          ],
        ),
      );
    }
    status.dispose();
    progress.dispose();
    blVersion.dispose();
  }

  Widget _logBody() {
    final hint = Theme.of(context).hintColor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Alle Nachrichten von und zum Sensor ("> gesendet", "< empfangen"). '
          'Unten lassen sich Kommandos direkt eingeben, z. B. GET, CAL, FILT '
          'oder VER - siehe BLE_Protokoll.md.',
          style: TextStyle(color: hint, fontSize: 12),
        ),
        const SizedBox(height: 8),
        Container(
          height: 320,
          width: double.infinity,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: c.log.isEmpty
              ? const Text('–', style: TextStyle(color: Colors.grey))
              : ListView.builder(
                  itemCount: c.log.length,
                  itemBuilder: (_, i) => Text(
                    c.log[i],
                    style: const TextStyle(
                        fontFamily: 'monospace', fontSize: 12),
                  ),
                ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _consoleCtrl,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _consoleSend(),
                decoration: const InputDecoration(
                  labelText: 'Kommando senden',
                  hintText: 'z. B. GET',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: _consoleSend,
              child: const Icon(Icons.send, size: 18),
            ),
          ],
        ),
      ],
    );
  }

  /// Das dauerhafte Verbindungsprotokoll anzeigen. Der Dialog selbst
  /// steht ausserhalb der Klasse, damit ihn auch die Startseite oeffnen
  /// kann - im Fehlerfall ist diese Seite hier nicht erreichbar.
  Future<void> _showConnLog() => showConnLogDialog(context);

  /// Nur sichtbar, solange der Entwicklermodus läuft: der Weg zurück.
  Widget _devModeBody() {
    final hint = Theme.of(context).hintColor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Der Entwicklermodus blendet die Konsole, die Rohdruckanzeige und '
          'die Bond-Diagnose ein. Für den Betrieb wird nichts davon '
          'gebraucht. Zum Wiedereinschalten siebenmal auf die Versionszeile '
          'unten auf der Startseite tippen.',
          style: TextStyle(color: hint, fontSize: 13),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.history, size: 18),
          label: const Text('Verbindungsprotokoll'),
          onPressed: _showConnLog,
        ),
        const SizedBox(height: 8),
        Text(
          'Das Protokoll haelt fest, wann verbunden, getrennt und gekoppelt '
          'wurde - mit Uhrzeit und ueber den App-Neustart hinweg. Es ist der '
          'Weg, um einer Kopplung nachzugehen, die erst nach Stunden '
          'verschwindet.',
          style: TextStyle(color: hint, fontSize: 13),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.visibility_off_outlined, size: 18),
          label: const Text('Entwicklermodus ausschalten'),
          onPressed: () async {
            await DevMode.set(false);
            if (!mounted) return;
            setState(() => _showSettings = false);
            _snack('Entwicklermodus ausgeschaltet');
          },
        ),
      ],
    );
  }

  /// Kommando aus dem Konsolenfeld senden (landet über [SensorConnection.send]
  /// automatisch im Log).
  Future<void> _consoleSend() async {
    final cmd = _consoleCtrl.text.trim();
    if (cmd.isEmpty) return;
    _consoleCtrl.clear();
    for (final scope in SensorReset.values) {
      final verb = cmd.toUpperCase().split(' ').first;
      if (scope.command.split(' ').first == verb ||
          (verb == 'FACTORYRESET' && scope == SensorReset.communication)) {
        await _confirmReset(scope);
        return;
      }
    }
    await _send(cmd);
  }
}
