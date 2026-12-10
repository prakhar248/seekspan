import 'package:material_ui/material_ui.dart';

import 'navigation/app_shell.dart';
import 'theme/app_theme.dart';

class SeekspanApp extends StatefulWidget {
  const SeekspanApp({super.key});

  @override
  State<SeekspanApp> createState() => _SeekspanAppState();
}

class _SeekspanAppState extends State<SeekspanApp> {
  ThemeMode _themeMode = ThemeMode.system;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Seekspan',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: _themeMode,
      home: AppShell(
        themeMode: _themeMode,
        onThemeModeChanged: (mode) => setState(() => _themeMode = mode),
      ),
    );
  }
}
