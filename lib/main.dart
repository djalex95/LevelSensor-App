import 'package:material_ui/material_ui.dart';

import 'core/debug_log.dart';
import 'core/github_releases.dart';
import 'ui/dashboard_page.dart';
import 'ui/dev_mode.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DevMode.load();
  await FirmwareChannels.load();
  await DebugLog.load();
  runApp(const CampertronicApp());
}

class CampertronicApp extends StatelessWidget {
  const CampertronicApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF0A84FF);
    return MaterialApp(
      title: 'Campertronic',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: ThemeData(
        colorSchemeSeed: seed,
        brightness: Brightness.light,
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: seed,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: const DashboardPage(),
    );
  }
}
