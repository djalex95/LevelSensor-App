import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuellstand_app/ui/dev_mode.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fuellstand_app/core/device_connection.dart';
import 'package:fuellstand_app/core/device_registry.dart';
import 'package:fuellstand_app/core/github_releases.dart';
import 'package:fuellstand_app/ui/firmware_channels.dart';

class EmptyRegistry extends Fake implements DeviceRegistry {
  @override
  final List<DeviceConnection> devices = [];
}

void main() {
  testWidgets('Testkanal aktivieren, Warnung abbrechen, Auswahl speichern', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await FirmwareChannels.load();
    final registry = EmptyRegistry();
    final rc = FirmwareAsset(
      version: '2.3.1-rc.1',
      preview: true,
      releaseName: 'RC',
      assetName: 'test.lsrc',
      url: '',
      size: 1,
    );
    bool? choice;
    late StateSetter refreshPage;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, refresh) {
              refreshPage = refresh;
              return ListView(
                children: [
                  FirmwareChannelSettings(
                    registry: registry,
                    changed: () => refresh(() {}),
                  ),
                  TextButton(
                    onPressed: () async {
                      choice = await confirmFirmware(context, rc);
                    },
                    child: const Text('Laden'),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Update-Einstellungen');
    expect(find.text('Testversionen anzeigen'), findsNothing);
    expect(find.text('Stabile Releases anzeigen'), findsNothing);
    expect(find.text('Automatisch nach Updates suchen'), findsOneWidget);
    DevMode.enabled.value = true;
    refreshPage(() {});
    await tester.pumpAndSettle();
    await tap('Testversionen anzeigen');
    expect(FirmwareChannels.preview, true);
    await tap('Laden');
    expect(find.text('Testversion 2.3.1-rc.1'), findsOneWidget);
    await tap('Abbrechen');
    expect(choice, false);
    await tap('Automatisch nach Updates suchen');
    await tap('Testversionen anzeigen');
    await FirmwareChannels.load();
    expect(FirmwareChannels.preview, false);
    expect(FirmwareChannels.stable, true);
    expect(FirmwareChannels.automatic, false);
    DevMode.enabled.value = false;
  });
}
