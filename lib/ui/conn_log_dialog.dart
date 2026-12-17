import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/debug_log.dart';

/// Zeigt das dauerhafte Verbindungsprotokoll (neueste Zeile oben).
///
/// Bewusst nicht an eine Seite gebunden: gerade wenn die Kopplung streikt,
/// laesst sich die Sensorseite nicht oeffnen - erreichbar sein muss das
/// Protokoll aber genau dann.
Future<void> showConnLogDialog(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Verbindungsprotokoll'),
      content: SizedBox(
        width: double.maxFinite,
        height: 400,
        child: ValueListenableBuilder<int>(
          valueListenable: DebugLog.revision,
          builder: (_, __, ___) {
            final lines = DebugLog.lines.reversed.toList();
            if (lines.isEmpty) {
              return const Text('Noch nichts aufgezeichnet.');
            }
            return ListView.builder(
              itemCount: lines.length,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  lines[i],
                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                ),
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            Navigator.pop(ctx);
            await Clipboard.setData(ClipboardData(text: DebugLog.text));
            messenger.showSnackBar(const SnackBar(
                content: Text('Protokoll in die Zwischenablage kopiert')));
          },
          child: const Text('Kopieren'),
        ),
        TextButton(
          onPressed: () async {
            Navigator.pop(ctx);
            await DebugLog.clear();
            messenger.showSnackBar(
                const SnackBar(content: Text('Protokoll geleert')));
          },
          child: const Text('Leeren'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Schließen'),
        ),
      ],
    ),
  );
}
