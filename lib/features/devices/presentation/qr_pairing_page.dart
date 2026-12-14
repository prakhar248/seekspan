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
            title: Text(widget.host ? 'Pair a device' : 'Scan QR code'),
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
                          'Local networking is off. Return to Devices and select your private address again.',
                        )
                      else ...[
                        Text(
                          'Local network · ${_address(d.local!)}',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        const SizedBox(height: 8),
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
                            'Authenticated peer · ${a.window?.name ?? 'Device'}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const Text(
                            'Names are labels. Verify the full public keys.',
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
                            'On Android, open Seekspan → Devices → Scan QR code. Keep both devices on the same private network.',
                          ),
                          const SizedBox(height: 12),
                          PairingCode(invite),
                          const SizedBox(height: 8),
                          const Text(
                            'Keep this code private. Verify the phone on the next screen.',
                          ),
                        ] else if (qr.active) ...[
                          const LinearProgressIndicator(),
                          Text(
                            widget.host
                                ? 'Preparing code…'
                                : 'Checking both device identities…',
                          ),
                        ] else if (qr.failure case final error?)
                          Semantics(
                            liveRegion: true,
                            child: Text(_qrError(error)),
                          )
                        else if (d.policy.outcome case final outcome?)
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
    'Choose addresses on the same private network and refresh the code.',
  QrFailure.expired =>
    'Code expired. Refresh the code on Windows and scan again.',
  QrFailure.identity =>
    'Identity verification failed. Stop and check the PC and the code.',
  QrFailure.duplicate => 'This device is already trusted. Check both lists. Revoke one-sided trust before pairing again.',
  QrFailure.exhausted =>
    'Pairing stopped. Check for other requests and refresh the code.',
  QrFailure.unavailable => 'Could not connect. Check Wi-Fi, private firewall access and device isolation. Refresh the code on Windows and try again.',
};
