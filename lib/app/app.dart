import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';

import '../core/widgets/seekspan_mark.dart';
import 'navigation/app_shell.dart';
import 'navigation/introduction.dart';
import 'services/app_services.dart';
import 'theme/app_theme.dart';

class SeekspanApp extends StatefulWidget {
  const SeekspanApp({super.key, this.initialize = AppServices.open});
  final Future<AppServices> Function() initialize;

  @override
  State<SeekspanApp> createState() => _SeekspanAppState();
}

class _SeekspanAppState extends State<SeekspanApp> with WidgetsBindingObserver {
  bool _addFirstFolder = false;
  ThemeMode _themeMode = ThemeMode.system;
  late Future<AppServices> _opening;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _opening = widget.initialize();
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        await _shutdown();
        return AppExitResponse.exit;
      },
      onHide: () => unawaited(_hide()),
      onShow: () => unawaited(_show()),
      onDetach: () => unawaited(_shutdown()),
    );
  }

  @override
  void didHaveMemoryPressure() {
    unawaited(
      _opening.then<void>((s) => s.ocr?.memoryPressure(), onError: (_) {}),
    );
  }

  Future<void> _show() async {
    try {
      (await _opening).ocr?.visible(true);
    } catch (_) {
      // No active services after a startup failure.
    }
  }

  Future<void> _hide() async {
    try {
      final services = await _opening;
      services.ocr?.visible(false);
      await services.devices?.disable();
    } catch (_) {
      // Startup failures have no active listeners.
    }
  }

  Future<void> _shutdown() async {
    try {
      await (await _opening).close();
    } catch (_) {
      // Startup failure or worker loss. Recovery runs on the next open.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lifecycle.dispose();
    unawaited(_shutdown());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Seekspan',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: _themeMode,
      home: FutureBuilder<AppServices>(
        future: _opening,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return Scaffold(
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (Platform.isWindows) ...[
                      const SeekspanMark(size: 72, semanticLabel: 'Seekspan'),
                      const SizedBox(height: 20),
                    ],
                    const CircularProgressIndicator(
                      semanticsLabel: 'Opening your folders',
                    ),
                  ],
                ),
              ),
            );
          }
          if (snapshot.hasError) {
            return Scaffold(
              body: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Could not open your saved folders',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Close any other Seekspan window and check storage access. Your saved settings have been kept.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () => setState(() {
                            _opening = widget.initialize();
                          }),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }
          final services = snapshot.requireData;
          if (services.pendingIntroduction case final preference?) {
            return Introduction(
              onFinish: (addFolder) async {
                final saved = await preference.complete();
                if (!mounted) return;
                setState(() {
                  services.pendingIntroduction = null;
                  _addFirstFolder = addFolder;
                });
                if (!saved && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Could not save your preference. The introduction may appear again.',
                      ),
                    ),
                  );
                }
              },
            );
          }
          return AppShell(
            services: services,
            addFirstFolder: _addFirstFolder,
            themeMode: _themeMode,
            onThemeModeChanged: (mode) => setState(() => _themeMode = mode),
          );
        },
      ),
    );
  }
}
