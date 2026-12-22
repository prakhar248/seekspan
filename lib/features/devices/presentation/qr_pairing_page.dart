part of 'devices_screen.dart';

class QrPairingPage extends StatefulWidget {
  const QrPairingPage(this.devices, {super.key, required this.host});
  final DevicesController devices;
  final bool host;
  @override
  State<QrPairingPage> createState() => _QrPairingPageState();
}

class _QrPairingPageState extends State<QrPairingPage> {
  bool _read = false, _leaving = false;
  DevicesController get d => widget.devices;
  void _leave() {
    if (_leaving) return;
    _leaving = true;
    d.leaveQr();
  }

  String _time(Duration left) {
    final seconds = left.isNegative ? 0 : (left.inMilliseconds + 999) ~/ 1000;
    return 'Expires in ${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: d,
    builder: (context, _) {
      final a = d.policy.attempt, qr = d.qr;
      final enabled = d.enabled && !_leaving;
      final fresh = !widget.host && !_read;
      final paired = !fresh && d.policy.outcome == PairState.paired;
      return PopScope<bool>(
        canPop: !d.policy.saving,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) _leave();
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(widget.host ? 'Connect your phone' : 'Scan QR code'),
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!enabled)
                        const Text(
                          'Nearby connections are off. Return to Devices to start again.',
                        )
                      else ...[
                        if (!paired) ...[
                          Text(
                            a == null
                                ? '1  ·  Scan the code'
                                : a.state == PairState.verifying
                                ? '2  ·  Compare both screens'
                                : '3  ·  Finish pairing',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (fresh)
                          const Text(
                            'On your PC, open Devices and select Connect a device. Scan only your own PC on the same private Wi-Fi.',
                          ),
                        if (qr.remaining case final left?)
                          Text(
                            _time(left),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        if (fresh)
                          QrScanner(
                            onRead: (text, model) {
                              if (_read || _leaving || !d.enabled) return;
                              setState(() => _read = true);
                              unawaited(d.scanQr(text, model));
                            },
                          )
                        else if (a != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            'This device · ${widget.host ? 'Windows' : 'Android'}',
                          ),
                          _Fingerprint(a.local.bundle.id),
                          Text(
                            'Pairing request · ${a.window?.name ?? 'Device'}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const Text(
                            'Names alone cannot identify a device. On each screen, match “Other device” to “This device” on the opposite screen.',
                          ),
                          _Verification(
                            key: ObjectKey(a),
                            attempt: a,
                            controller: d,
                          ),
                        ] else if (qr.displayed case final invite?) ...[
                          Text(
                            invite.name,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'On Android, open Devices in Seekspan and select Connect a device. Keep both devices on the same private network.',
                          ),
                          const SizedBox(height: 12),
                          PairingCode(invite),
                          const SizedBox(height: 8),
                          const Text(
                            'Waiting for your phone to scan… Keep this code private. Next, compare both screens.',
                          ),
                        ] else if (qr.active) ...[
                          const LinearProgressIndicator(),
                          Text(
                            widget.host
                                ? 'Preparing code…'
                                : 'Connecting to your PC…',
                          ),
                        ] else if (qr.failure case final error?)
                          Semantics(
                            liveRegion: true,
                            child: Text(_qrError(error)),
                          )
                        else if (paired) ...[
                          Icon(
                            Icons.check_circle_outline,
                            size: 64,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(height: 16),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              'Paired on this device',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Check My devices on both screens. No folders were shared. On the device with the files, choose Manage shared folders. Then in Search, select This device, then All available devices.',
                          ),
                        ] else if (d.policy.outcome case final outcome?)
                          Semantics(
                            liveRegion: true,
                            child: Text(_outcome(outcome)),
                          ),
                        if (d.issue case final issue? when !fresh)
                          Text(_error(issue)),
                      ],
                      if (a == null) ...[
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (enabled && !paired && widget.host)
                              FilledButton.tonalIcon(
                                onPressed: d.presentQr,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Refresh QR'),
                              ),
                            if (enabled &&
                                !paired &&
                                !widget.host &&
                                !fresh &&
                                !qr.active)
                              FilledButton(
                                onPressed: () => setState(() => _read = false),
                                child: const Text('Scan again'),
                              ),
                            if (enabled && !paired)
                              OutlinedButton(
                                onPressed: () => Navigator.pop(context, true),
                                child: const Text('Pair manually'),
                              ),
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: Text(paired ? 'Done' : 'Cancel'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

String _qrError(QrFailure error) => switch (error) {
  QrFailure.invalid => 'Invalid Seekspan code. Check both clocks and scan a fresh code from your PC.',
  QrFailure.version => 'This code needs a different Seekspan version. Update both devices or pair manually.',
  QrFailure.scope =>
    'Join the same private Wi-Fi on both devices and refresh the code.',
  QrFailure.expired =>
    'Code expired. Refresh the code on Windows and scan again.',
  QrFailure.identity =>
    'Identity verification failed. Stop and check the PC and the code.',
  QrFailure.duplicate => 'Already paired here. Check My devices on both screens. If only one lists the other, remove that entry before pairing again.',
  QrFailure.exhausted =>
    'Pairing stopped. Check for other requests and refresh the code.',
  QrFailure.unavailable => 'Could not connect. Keep both apps open on the same private Wi-Fi, avoid guest networks and refresh the code on Windows.',
};
