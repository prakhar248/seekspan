import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/feature_page.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FeaturePage(
      title: 'Settings',
      description: 'Choose how Seekspan looks on this device.',
      children: [
        Semantics(
          header: true,
          child: Text('Appearance', style: theme.textTheme.titleMedium),
        ),
        const SizedBox(height: 8),
        RadioGroup<ThemeMode>(
          groupValue: themeMode,
          onChanged: (mode) {
            if (mode != null) onThemeModeChanged(mode);
          },
          child: const Column(
            children: [
              RadioListTile(value: ThemeMode.system, title: Text('System')),
              RadioListTile(value: ThemeMode.light, title: Text('Light')),
              RadioListTile(value: ThemeMode.dark, title: Text('Dark')),
            ],
          ),
        ),
        const Divider(height: 36),
        Semantics(
          header: true,
          child: Text('About Seekspan', style: theme.textTheme.titleMedium),
        ),
        const SizedBox(height: 8),
        const Text(
          'Seekspan is a file search utility in early development for Windows '
          'and Android. Search locally or download verified copies from paired devices on your private network.',
        ),
      ],
    );
  }
}
