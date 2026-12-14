import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';

import 'navigation/app_shell.dart';
import 'services/app_services.dart';
import 'theme/app_theme.dart';

class SeekspanApp extends StatefulWidget {
  const SeekspanApp({super.key, this.initialize = AppServices.open});
  final Future<AppServices> Function() initialize;

  @override
  State<SeekspanApp> createState() => _SeekspanAppState();
}

class _SeekspanAppState extends State<SeekspanApp> {
  ThemeMode _themeMode = ThemeMode.system;
  late Future<AppServices> _opening;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _opening = widget.initialize();
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        await _shutdown();
        return AppExitResponse.exit;
      },
      onHide: () => unawaited(_hide()),
      onDetach: () => unawaited(_shutdown()),
    );
  }

  Future<void> _hide() async {
    try {
      await (await _opening).devices?.disable();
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
            return const Scaffold(
              body: Center(
                child: CircularProgressIndicator(
                  semanticsLabel: 'Opening local index',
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
                          'Could not open the local index',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Close any other Seekspan window and check storage access. Your database has not been reset.',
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
          return AppShell(
            services: snapshot.requireData,
            themeMode: _themeMode,
            onThemeModeChanged: (mode) => setState(() => _themeMode = mode),
          );
        },
      ),
    );
  }
}
