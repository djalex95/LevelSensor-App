import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:model_viewer_plus/model_viewer_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/camper_module.dart';
import '../../core/device_connection.dart';
import '../../core/device_registry.dart';
import 'camper_spots.dart';

/// Zweite Ansicht der Startseite: ein halbdurchsichtiger Camper als
/// 3D-Modell (assets/camper/camper.glb, erzeugt mit
/// tools/make_camper_model.py), in dem die Module als Markierungen sitzen.
///
/// Antippen schaltet ein Licht. Halten und seitlich wischen dimmt es,
/// Halten ohne Wischen öffnet die Detailseite. Im
/// Bearbeitungsmodus wählt man unten ein Modul und tippt auf die Stelle im
/// Modell. Die Positionen speichert CamperSpots auf dem Handy.
///
/// Das Modell läuft in einem WebView (model-viewer). Die Seitenlogik steht
/// in assets/camper/camper_view.js, der Austausch geht über den
/// JavaScript-Kanal "Camper" und runJavaScript.
class CamperView extends StatefulWidget {
  const CamperView({
    super.key,
    required this.registry,
    required this.onOpen,
  });

  final DeviceRegistry registry;

  /// Detailseite eines Geräts öffnen.
  final void Function(DeviceConnection conn) onOpen;

  @override
  State<CamperView> createState() => _CamperViewState();
}

class _CamperViewState extends State<CamperView> {
  static const _model = 'assets/camper/camper.glb';

  final CamperSpots _spots = CamperSpots();
  String? _js;
  String? _css;
  WebViewController? _web;
  bool _ready = false;
  bool _editing = false;
  bool _shellHit = false;
  String? _selected;
  Timer? _pushTimer;

  /// DOM-ID der Markierung -> Modulschlüssel (für Nachrichten der Seite).
  final Map<String, String> _domToKey = {};

  @override
  void initState() {
    super.initState();
    widget.registry.addListener(_schedulePush);
    _init();
  }

  Future<void> _init() async {
    final js = await rootBundle.loadString('assets/camper/camper_view.js');
    final css = await rootBundle.loadString('assets/camper/camper_view.css');
    await _spots.load();
    if (!mounted) return;
    setState(() {
      _js = js;
      _css = css;
    });
  }

  @override
  void dispose() {
    _pushTimer?.cancel();
    widget.registry.removeListener(_schedulePush);
    super.dispose();
  }

  List<CamperModule> _modules() => [
        for (final c in widget.registry.devices)
          ...widget.registry.typeOf(c.kind).camperModules(c),
      ];

  CamperModule? _module(String key) {
    for (final m in _modules()) {
      if (m.key == key) return m;
    }
    return null;
  }

  // ---------------- Dart -> Seite ----------------

  void _schedulePush() {
    if (mounted) setState(() {}); // Auswahlleiste im Bearbeitungsmodus
    _pushTimer ??= Timer(const Duration(milliseconds: 60), () {
      _pushTimer = null;
      _push();
    });
  }

  Future<void> _push() async {
    final web = _web;
    if (web == null || !_ready || !mounted) return;
    _domToKey.clear();
    final list = <Map<String, Object?>>[];
    for (final m in _modules()) {
      final spot = _spots[m.key];
      if (spot == null) continue;
      final dom = camperDomId(m.key);
      _domToKey[dom] = m.key;
      list.add({
        'id': dom,
        'p': spot.position,
        'n': spot.normal,
        'label': m.label,
        'value': m.value,
        'state': m.state.css,
        'sel': _editing && m.key == _selected,
        'dim': m.dim != null,
        'level': m.level,
      });
    }
    await _run('camperSet(${jsonEncode(list)});');
  }

  Future<void> _run(String js) async {
    try {
      await _web?.runJavaScript(js);
    } catch (_) {/* Seite noch nicht bereit oder schon weg */}
  }

  // ---------------- Seite -> Dart ----------------

  void _onMessage(String raw) {
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (msg['t']) {
      case 'ready':
        _ready = true;
        _run('camperEdit($_editing); camperShellHit($_shellHit);');
        _push();
      case 'tap':
        final key = _domToKey[msg['id']];
        if (key != null) _tapSpot(key);
      case 'hold':
        HapticFeedback.mediumImpact();
      case 'dim':
        final key = _domToKey[msg['id']];
        final level = msg['level'];
        if (key != null && level is num && !_editing) {
          _dimTo(key, level.round().clamp(0, 10000));
        }
      case 'long':
        final key = _domToKey[msg['id']];
        final m = key == null ? null : _module(key);
        if (m != null && !_editing) widget.onOpen(m.conn);
      case 'place':
        _place(msg['p'], msg['n']);
      case 'miss':
        _snack('Dort ist keine Fläche – auf ein Teil im Camper tippen.');
    }
  }

  Future<void> _tapSpot(String key) async {
    if (_editing) {
      setState(() => _selected = key);
      _push();
      return;
    }
    final m = _module(key);
    if (m == null) return;
    final toggle = m.toggle;
    if (toggle == null) {
      widget.onOpen(m.conn);
      return;
    }
    HapticFeedback.selectionClick();
    final err = await toggle();
    if (err != null) _snack(err);
  }

  /// Gewünschte Helligkeit je Modul. Es läuft höchstens ein Befehl je
  /// Modul; was beim Wischen dazwischen kommt, ersetzt nur den Wunsch, und
  /// der letzte Wert wird immer noch gesendet.
  final Map<String, int> _dimWant = {};
  final Set<String> _dimBusy = {};

  Future<void> _dimTo(String key, int level) async {
    _dimWant[key] = level;
    if (!_dimBusy.add(key)) return;
    try {
      int? sent;
      while (_dimWant[key] != null && _dimWant[key] != sent) {
        final want = _dimWant[key]!;
        sent = want;
        final m = _module(key);
        final dim = m?.dim;
        if (dim == null) break;
        final err = await dim(want);
        if (err != null) {
          _snack(err);
          break;
        }
      }
    } finally {
      _dimBusy.remove(key);
      _dimWant.remove(key);
    }
  }

  Future<void> _place(Object? p, Object? n) async {
    final key = _selected;
    if (key == null) {
      _snack('Erst unten ein Modul auswählen.');
      return;
    }
    if (p is! String || !CamperSpot.isVector(p)) return;
    final normal = n is String && CamperSpot.isVector(n) ? n : '0m 1m 0m';
    await _spots.set(key, CamperSpot(p, normal));
    HapticFeedback.selectionClick();
    // Gleich das nächste noch nicht platzierte Modul anbieten.
    final mods = _modules();
    final i = mods.indexWhere((m) => m.key == key);
    String? next;
    for (var k = 1; k <= mods.length; k++) {
      final cand = mods[(i + k) % mods.length];
      if (_spots[cand.key] == null) {
        next = cand.key;
        break;
      }
    }
    if (!mounted) return;
    setState(() => _selected = next ?? key);
    _push();
  }

  Future<void> _removeSelected() async {
    final key = _selected;
    if (key == null) return;
    await _spots.remove(key);
    if (!mounted) return;
    setState(() {});
    _push();
  }

  void _setEditing(bool on) {
    setState(() {
      _editing = on;
      if (on) {
        _selected ??= _modules()
            .where((m) => _spots[m.key] == null)
            .map((m) => m.key)
            .firstOrNull;
      }
    });
    _run('camperEdit($on);');
    _push();
  }

  void _setShellHit(bool on) {
    setState(() => _shellHit = on);
    _run('camperShellHit($on);');
  }

  void _snack(String text) {
    if (!mounted) return;
    final m = ScaffoldMessenger.of(context);
    m.clearSnackBars();
    m.showSnackBar(SnackBar(
        content: Text(text), duration: const Duration(seconds: 2)));
  }

  // ---------------- Aufbau ----------------

  @override
  Widget build(BuildContext context) {
    if (_js == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final modules = _modules();
    final placed = modules.where((m) => _spots[m.key] != null).length;
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: ModelViewer(
                  id: 'camper',
                  src: _model,
                  alt: 'Camper',
                  backgroundColor: Colors.transparent,
                  cameraControls: true,
                  disableTap: true,
                  cameraOrbit: '35deg 62deg auto',
                  minCameraOrbit: 'auto 5deg auto',
                  maxCameraOrbit: 'auto 175deg auto',
                  interactionPrompt: InteractionPrompt.none,
                  exposure: 1.1,
                  // Schatten und Deckkraft der Markierungen setzen
                  // camper_view.js/.css: model_viewer_plus 1.10.0 schreibt
                  // diese Attribute fehlerhaft ins HTML.
                  relatedJs: _js,
                  relatedCss: _css,
                  debugLogging: false,
                  javascriptChannels: {
                    JavascriptChannel('Camper',
                        onMessageReceived: (msg) => _onMessage(msg.message)),
                  },
                  onWebViewCreated: (WebViewController c) => _web = c,
                ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: _editing
                    ? FilledButton.icon(
                        icon: const Icon(Icons.check),
                        label: const Text('Fertig'),
                        onPressed: () => _setEditing(false),
                      )
                    : IconButton.filledTonal(
                        icon: const Icon(Icons.edit_location_alt_outlined),
                        tooltip: 'Module platzieren',
                        onPressed: () => _setEditing(true),
                      ),
              ),
              if (!_editing && placed == 0 && modules.isNotEmpty)
                Positioned(
                  left: 16,
                  right: 72,
                  top: 12,
                  child: Text(
                    'Noch keine Module im Camper. Über den Stift rechts '
                    'oben Lichtkanäle und Tanks platzieren.',
                    style: TextStyle(color: Theme.of(context).hintColor),
                  ),
                ),
            ],
          ),
        ),
        if (_editing) _editPanel(modules),
      ],
    );
  }

  Widget _editPanel(List<CamperModule> modules) {
    final cs = Theme.of(context).colorScheme;
    final hint = Theme.of(context).hintColor;
    final sel = _selected == null ? null : _module(_selected!);
    final selPlaced = sel != null && _spots[sel.key] != null;
    return Material(
      color: cs.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              sel == null
                  ? (modules.isEmpty
                      ? 'Noch keine Geräte – erst in der Liste hinzufügen.'
                      : 'Modul auswählen, dann im Camper auf die Stelle tippen.')
                  : selPlaced
                      ? '„${sel.label}“: neue Stelle antippen oder entfernen.'
                      : '„${sel.label}“: jetzt im Camper auf die Stelle tippen.',
              style: TextStyle(color: hint, fontSize: 13),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final m in modules)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        avatar: Icon(
                            _spots[m.key] != null ? Icons.place : m.icon,
                            size: 18),
                        label: Text(m.label),
                        selected: m.key == _selected,
                        onSelected: (_) {
                          setState(() => _selected = m.key);
                          _push();
                        },
                      ),
                    ),
                ],
              ),
            ),
            Row(
              children: [
                FilterChip(
                  label: const Text('Außenhaut antippbar'),
                  selected: _shellHit,
                  onSelected: _setShellHit,
                  tooltip: 'Für Leuchten außen am Fahrzeug',
                ),
                const Spacer(),
                if (selPlaced)
                  TextButton.icon(
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Entfernen'),
                    onPressed: _removeSelected,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
