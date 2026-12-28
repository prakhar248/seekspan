import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/feature_page.dart';
import '../../../core/widgets/seekspan_mark.dart';
import '../../../app/navigation/introduction.dart';
import '../../indexing/presentation/index_controller.dart';
import '../../ocr/application/ocr_controller.dart';
import '../../ocr/presentation/ocr_screen.dart';

// Checked against pubspec.yaml in the release metadata test.
const seekspanVersion = '1.0.0+1';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    this.ocr,
    this.index,
    required this.themeMode,
    required this.onThemeModeChanged,
  });

  final OcrController? ocr;
  final IndexController? index;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FeaturePage(
      title: 'Settings',
      description: 'Choose an appearance for this session.',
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
        if (index != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.image_search_outlined),
            title: const Text('Image text'),
            subtitle: Text(
              ocr == null
                  ? 'Requires Android 10 or later.'
                  : 'Offline recognition and searchable folders',
            ),
            trailing: ocr == null ? null : const Icon(Icons.chevron_right),
            onTap: ocr == null
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => OcrScreen(ocr!, index!),
                    ),
                  ),
          ),
        const Divider(height: 36),
        Semantics(
          header: true,
          child: Text('About Seekspan', style: theme.textTheme.titleMedium),
        ),
        const SizedBox(height: 8),
        const Row(
          children: [
            SeekspanMark(size: 44),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Seekspan $seekspanVersion'),
                  Text(seekspanTagline),
                ],
              ),
            ),
          ],
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.explore_outlined),
          title: const Text('Show introduction'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const Introduction())),
        ),
        const Text('Windows x64 · Android ARM64'),
        const Text('Android file transfers require Android 10 or later.'),
        const SizedBox(height: 12),
        const SelectionArea(
          child: Text('https://github.com/prakhar248/seekspan'),
        ),
        const SizedBox(height: 12),
        const PrivacyInformation(),
        const _Document('Third-party notices', 'THIRD_PARTY_NOTICES.md'),
        const _Document('License texts', 'THIRD_PARTY_LICENSES.txt'),
        ListTile(
          title: const Text('Flutter and package licenses'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showLicensePage(
            context: context,
            applicationName: 'Seekspan',
            applicationVersion: seekspanVersion,
            applicationIcon: const SeekspanMark(size: 44),
          ),
        ),
      ],
    );
  }
}

class PrivacyInformation extends StatelessWidget {
  const PrivacyInformation({super.key});

  @override
  Widget build(BuildContext context) =>
      const _Document('Privacy and sharing', 'docs/PRIVACY.txt');
}

class _Document extends StatelessWidget {
  const _Document(this.title, this.asset);

  final String title;
  final String asset;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(title),
    trailing: const Icon(Icons.chevron_right),
    onTap: () {
      final text = DefaultAssetBundle.of(context).loadString(asset);
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (context) => Scaffold(
            appBar: AppBar(title: Text(title)),
            body: SafeArea(
              child: FutureBuilder<String>(
                future: text,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Center(
                      child: Text(
                        'This document could not be opened. Check the installed files.',
                      ),
                    );
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: SelectableText(snapshot.requireData),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
    },
  );
}
