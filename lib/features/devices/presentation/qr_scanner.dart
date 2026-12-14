import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Mounted only by the explicit scanner action. Native code owns all buffers,
/// releases the camera before returning a result and delivers at most once.
class QrScanner extends StatefulWidget {
  const QrScanner({super.key, required this.onRead});
  final void Function(String text, String model) onRead;
  @override
  State<QrScanner> createState() => _QrScannerState();
}

class _QrScannerState extends State<QrScanner> {
  static const permissions = MethodChannel('seekspan/camera');
  MethodChannel? _channel;
  String state = 'requesting';
  bool flash = false, torch = false, toggling = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _request();
  }

  Future<void> _request() async {
    final generation = ++_generation;
    setState(() {
      state = 'requesting';
      flash = torch = toggling = false;
    });
    try {
      final value = await permissions.invokeMethod<String>('request');
      if (mounted && _generation == generation) {
        setState(() => state = value ?? 'unavailable');
      }
    } catch (_) {
      if (mounted && _generation == generation) {
        setState(() => state = 'unavailable');
      }
    }
  }

  Future<void> _scan(int viewId) async {
    if (!mounted || state != 'granted' || _channel != null) return;
    final channel = _channel = MethodChannel('seekspan/qr/$viewId');
    bool current() =>
        mounted &&
        channel == _channel &&
        ModalRoute.of(context)?.isCurrent == true;
    channel.setMethodCallHandler((call) async {
      if (current() && call.method == 'ready') {
        setState(() {
          state = 'scanning';
          flash = call.arguments == true;
        });
      }
    });
    try {
      final result = await channel.invokeMapMethod<String, String?>('scan');
      if (!current()) return;
      if (result?['status'] == 'read') {
        _stop();
        widget.onRead(result?['text'] ?? '', result?['model'] ?? 'Android');
      } else {
        setState(() => state = result?['status'] ?? 'unavailable');
      }
    } catch (_) {
      if (current()) setState(() => state = 'unavailable');
    } finally {
      if (channel == _channel) _stop();
    }
  }

  void _stop() {
    final channel = _channel;
    _channel = null;
    channel?.setMethodCallHandler(null);
    if (channel != null) {
      unawaited(channel.invokeMethod<void>('stop').catchError((Object _) {}));
    }
  }

  Future<void> _torch() async {
    final current = _channel;
    setState(() => toggling = true);
    try {
      final ok = await current?.invokeMethod<bool>('torch', !torch);
      if (mounted && current == _channel && ok == true) {
        setState(() => torch = !torch);
      }
    } catch (_) {
      if (mounted && current == _channel) setState(() => flash = false);
    } finally {
      if (mounted && current == _channel) setState(() => toggling = false);
    }
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (state == 'requesting') {
      return const LinearProgressIndicator(
        semanticsLabel: 'Waiting for camera permission',
      );
    }
    if (state != 'granted' && state != 'scanning') {
      return Column(
        children: [
          Text(switch (state) {
            'denied' => 'Camera access was denied. Allow the camera to scan or pair manually.',
            'blocked' => 'Camera access is blocked. In Android Settings, open Apps → Seekspan → Permissions → Camera, then try again.',
            'cancelled' => 'Scanner stopped. Reopen it when you are ready.',
            _ => 'Back camera unavailable. Close other camera apps or pair manually.',
          }),
          TextButton(onPressed: _request, child: const Text('Try again')),
        ],
      );
    }
    return Column(
      children: [
        const Text(
          'Centre the Windows code inside the frame. Keep all four corners visible.',
        ),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: AspectRatio(
            aspectRatio: 1,
            child: Stack(
              fit: StackFit.expand,
              children: [
                AndroidView(
                  viewType: 'seekspan/qr',
                  onPlatformViewCreated: _scan,
                ),
                IgnorePointer(
                  child: Container(
                    margin: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.white, width: 3),
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                if (state == 'granted')
                  const Center(
                    child: CircularProgressIndicator(
                      semanticsLabel: 'Opening camera',
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (flash)
          TextButton.icon(
            onPressed: toggling ? null : _torch,
            icon: Icon(torch ? Icons.flashlight_off : Icons.flashlight_on),
            label: Text(torch ? 'Turn flashlight off' : 'Turn flashlight on'),
          ),
      ],
    );
  }
}
