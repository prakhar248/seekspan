import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/networking/endpoint.dart';
import '../../../core/networking/protocol/qr_invitation.dart';
import '../../../core/security/identity/identity.dart';
import '../../../core/widgets/feature_page.dart';
import '../../../core/widgets/local_metadata.dart';
import '../../sharing/application/sharing_service.dart';
import '../application/devices_controller.dart';
import '../application/pairing_policy.dart';
import '../data/peer_registry.dart';
import 'pairing_code.dart';
import 'qr_scanner.dart';

part 'qr_pairing_page.dart';
part 'sharing_page.dart';

String _address(LanEndpoint endpoint) =>
    '${endpoint.address.address}:${endpoint.port}';
String groupedFingerprint(String id) =>
    [for (var i = 0; i < 64; i += 4) id.substring(i, i + 4)].join(' ');

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({
    super.key,
    required this.loadIdentity,
    this.controller,
    this.sharing,
  });
  final Future<PublicIdentity> Function() loadIdentity;
  final DevicesController? controller;
  final SharingService? sharing;
  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  String? _fingerprint;
  bool _busy = false, _failed = false;
  String? _notice;
  LanEndpoint? _selected;
  LanEndpoint? _bound;
  DevicesController get devices => widget.controller!;
  PairingPolicy get policy => devices.policy;

  Future<void> _show() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final identity = await widget.loadIdentity();
      if (mounted) setState(() => _fingerprint = identity.deviceId);
    } on IdentityFailure {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enable({bool renew = false}) async {
    setState(() {
      _notice = null;
      _selected = null;
    });
    try {
      final all = await DevicesController.interfaces();
      if (!mounted) return;
      if (all.isEmpty) throw const FormatException();
      final endpoint = await showDialog<LanEndpoint>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(
            renew
                ? 'Renew certificate and enable'
                : 'Select this device’s private address',
          ),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Text(
                renew
                    ? 'Keep this key and issue a new certificate. Revoke old pairings on both screens and verify again.'
                    : 'Use a private network you control. This advertises a temporary label and address while the app is visible. Windows firewall access should be limited to this private network.',
              ),
            ),
            for (final entry in all)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, entry),
                child: Text(_address(entry)),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          ],
        ),
      );
      if (mounted &&
          endpoint != null &&
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.hidden &&
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused) {
        await devices.enable(endpoint, renew: renew);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _notice =
              'No private IPv4 address available. Check Wi-Fi and try again.',
        );
      }
    }
  }

  Future<void> _qr(bool host) async {
    if (!devices.enabled) await _enable();
    if (!mounted ||
        !devices.enabled ||
        devices.busy ||
        policy.attempt != null) {
      return;
    }
    if (host) unawaited(devices.presentQr());
    final manual = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => QrPairingPage(devices, host: host)),
    );
    if (mounted && manual == true && devices.enabled) await _manual();
  }

  void _select(LanEndpoint endpoint) {
    setState(() {
      _selected = endpoint;
      _bound = devices.local;
      _notice = null;
    });
  }

  Future<void> _manual() async {
    final local = devices.local!;
    final result = await showDialog<LanEndpoint>(
      context: context,
      builder: (_) => _EndpointDialog(local),
    );
    if (mounted && result != null && local == devices.local) _select(result);
  }

  Future<void> _revoke(TrustedPeer peer) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Revoke this device?'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This stops active connections and deletes all its folder permissions and local trust. The other device keeps its own record. Pairing again requires fresh verification.',
            ),
            const SizedBox(height: 16),
            _Fingerprint(peer.id),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep device'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Revoke device'),
          ),
        ],
      ),
    );
    if (mounted && confirm == true) await devices.revoke(peer.id);
  }

  @override
  Widget build(BuildContext context) => widget.controller == null
      ? _view(context)
      : ListenableBuilder(
          listenable: devices,
          builder: (context, _) => _view(context),
        );

  Widget _title(String label) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(label, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _view(BuildContext context) {
    final controller = widget.controller;
    final id = controller?.publicIdentity?.id ?? _fingerprint;
    final remote = controller != null && controller.local == _bound
        ? _selected
        : null;
    final enabled = controller?.enabled ?? false;
    return FeaturePage(
      title: 'Devices',
      description: 'Pairing verifies devices. In Folder sharing, allow searches and downloads separately.',
      children: [
        Text(
          'This device · ${defaultTargetPlatform.name}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (id != null) ...[
          const Text('This device’s public key (SHA-256)'),
          _Fingerprint(id),
        ] else ...[
          if (_failed)
            const Text(
              'Could not load the local identity. Check protected storage and try again.',
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
              onPressed: _busy ? null : _show,
              child: Text(
                _busy
                    ? 'Loading…'
                    : _failed
                    ? 'Retry'
                    : 'Show fingerprint',
              ),
            ),
          ),
        ],
        if (controller != null) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Local networking'),
            subtitle: Text(
              controller.changing
                  ? 'Updating network…'
                  : enabled
                  ? 'Listening on ${_address(devices.local!)} · Turns off when hidden or closed'
                  : 'Off · Enable only on a private network. Nearby devices can see this service.',
            ),
            value: enabled,
            onChanged: controller.changing || (!enabled && !policy.available)
                ? null
                : (on) => on ? _enable() : devices.disable(),
          ),
          if ((defaultTargetPlatform == TargetPlatform.windows ||
                  defaultTargetPlatform == TargetPlatform.android) &&
              policy.attempt == null &&
              !devices.exchanging) ...[
            FilledButton.icon(
              onPressed:
                  devices.busy || controller.changing || !policy.available
                  ? null
                  : () => _qr(defaultTargetPlatform == TargetPlatform.windows),
              icon: Icon(
                defaultTargetPlatform == TargetPlatform.windows
                    ? Icons.qr_code
                    : Icons.qr_code_scanner,
              ),
              label: Text(
                defaultTargetPlatform == TargetPlatform.windows
                    ? 'Pair a device'
                    : 'Scan QR code',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              enabled
                  ? 'Recommended · Scan only a code on your own PC. Pairing exchanges public device certificates on this network. You can also pair manually below.'
                  : 'Choose a private address to enable local networking before pairing.',
            ),
          ],
          if (_notice case final text?) Text(text),
          if (controller.issue case final issue?)
            Semantics(
              liveRegion: true,
              child: Text(
                _error(issue),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (controller.issue == PeerIssue.localExpired &&
              !controller.changing)
            OutlinedButton(
              onPressed: policy.peers.isEmpty
                  ? () => _enable(renew: true)
                  : null,
              child: const Text('Renew expired certificate'),
            ),
          if (enabled) ...[
            if (policy.attempt case final a?)
              _Verification(
                key: ObjectKey(a),
                attempt: a,
                controller: controller,
              )
            else if (devices.exchanging) ...[
              _title('Waiting for the other device'),
              const Text(
                'Start Exchange public identities there within 45 seconds.',
              ),
              TextButton(
                onPressed: () => devices.cancel(),
                child: const Text('Cancel exchange'),
              ),
            ] else ...[
              if (policy.outcome case final outcome?)
                Semantics(liveRegion: true, child: Text(_outcome(outcome))),
              _title('Nearby · Untrusted'),
              if (!devices.discovery.active)
                const Text(
                  'Discovery unavailable. Try the other device’s address.',
                )
              else if (devices.discovery.observations.isEmpty)
                const Text('Looking for nearby devices…'),
              for (final item in devices.discovery.observations)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.wifi_find),
                  title: Text(_address(item.endpoint)),
                  subtitle: Text(
                    item.compatible
                        ? 'Unverified address'
                        : 'Incompatible version',
                  ),
                  onTap: item.compatible && !devices.busy
                      ? () => _select(item.endpoint)
                      : null,
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton(
                  onPressed: devices.busy ? null : _manual,
                  child: const Text('Enter address'),
                ),
              ),
              if (remote != null) ...[
                _title('Selected address · ${_address(remote)}'),
                const Text(
                  'To pair, exchange public identities on both screens. This sends your stable public certificate to the selected address. You will verify it next.',
                ),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: devices.busy
                      ? null
                      : () => devices.exchange(remote),
                  child: const Text('Exchange public identities'),
                ),
              ],
            ],
          ],
        ],
        _title('Trusted devices'),
        if (controller != null && !policy.ready)
          const Text(
            'Trust storage unavailable. Networking is locked. Check storage and reopen Seekspan.',
          )
        else if (controller == null || policy.peers.isEmpty)
          const Text('No paired devices')
        else ...[
          if (enabled && remote == null)
            const Text(
              'Select a nearby address or enter one to check a connection.',
            ),
          for (final peer in policy.peers) _peer(peer, enabled ? remote : null),
        ],
      ],
    );
  }

  Widget _peer(TrustedPeer peer, LanEndpoint? remote) {
    final valid = peer.bundle.validAt(DateTime.now());
    final blocked = policy.blocked(peer.id);
    final status = blocked
        ? 'Access blocked · retry revocation before closing'
        : !valid
        ? 'Certificate expired or not yet valid · check clocks or revoke and pair again'
        : devices.checking == peer.id
        ? 'Checking connection…'
        : policy.recent(peer.id)
        ? 'Online · Authenticated in the last 15 seconds'
        : devices.enabled
        ? 'Offline or not checked'
        : 'Offline · Networking off';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              peer.displayName,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(status, style: Theme.of(context).textTheme.titleSmall),
            _Fingerprint(peer.id),
            Text(
              'Paired locally ${peer.pairedAt.toLocal().toString().split(' ').first}',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (widget.sharing case final sharing?)
                  OutlinedButton.icon(
                    onPressed: sharing.canConfigure(peer)
                        ? () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  SharingScreen(devices, sharing, peer),
                            ),
                          )
                        : null,
                    icon: const Icon(Icons.folder_shared_outlined),
                    label: const Text('Folder sharing'),
                  ),
                if (remote != null &&
                    valid &&
                    !blocked &&
                    policy.attempt == null)
                  OutlinedButton(
                    onPressed: devices.busy
                        ? null
                        : () => devices.ping(peer.id, remote),
                    child: Text('Check ${_address(remote)}'),
                  ),
                TextButton(
                  onPressed: policy.revoking(peer.id)
                      ? null
                      : () => _revoke(peer),
                  child: Text(blocked ? 'Retry revocation' : 'Revoke'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Fingerprint extends StatelessWidget {
  const _Fingerprint(this.id);
  final String id;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      groupedFingerprint(id),
      textDirection: TextDirection.ltr,
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(fontFamily: 'monospace', height: 1.5),
    ),
  );
}

class _Verification extends StatefulWidget {
  const _Verification({
    super.key,
    required this.attempt,
    required this.controller,
  });
  final PairingAttempt attempt;
  final DevicesController controller;
  @override
  State<_Verification> createState() => _VerificationState();
}

class _VerificationState extends State<_Verification> {
  bool compared = false;
  @override
  Widget build(BuildContext context) {
    final a = widget.attempt, d = widget.controller;
    final verifying = a.state == PairState.verifying;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Other device · ${_address(a.endpoint)}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            _Fingerprint(a.remote.bundle.id),
            Text(
              a.window != null && verifying
                  ? 'Compare all 16 groups directly. Reject any difference.'
                  : a.window?.host == true && a.state == PairState.approved
                  ? 'Approved here. Confirm on Android and tap Finish pairing there.'
                  : _outcome(a.state),
            ),
            if (verifying)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: compared,
                onChanged: (value) => setState(() => compared = value ?? false),
                title: const Text(
                  'I compared all 16 groups with “This device” on the other screen. They match.',
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (verifying)
                  FilledButton(
                    onPressed: compared
                        ? () => d.approve(a, comparedAllDigits: compared)
                        : null,
                    child: Text(
                      a.window?.host == false
                          ? 'Confirm pairing'
                          : 'Approve pairing',
                    ),
                  ),
                if (a.window?.host != true &&
                    (a.state == PairState.approved ||
                        a.state == PairState.unresolved))
                  FilledButton(
                    onPressed: d.busy ? null : () => d.confirm(a),
                    child: Text(
                      a.state == PairState.unresolved
                          ? 'Retry confirmation'
                          : 'Finish pairing',
                    ),
                  ),
                if (verifying || a.state == PairState.approved)
                  TextButton(
                    onPressed: () => d.cancel(reject: true),
                    child: const Text('Reject'),
                  ),
                if (!d.policy.saving)
                  TextButton(
                    onPressed: () => d.cancel(),
                    child: const Text('Cancel pairing'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EndpointDialog extends StatefulWidget {
  const _EndpointDialog(this.local);
  final LanEndpoint local;
  @override
  State<_EndpointDialog> createState() => _EndpointDialogState();
}

class _EndpointDialogState extends State<_EndpointDialog> {
  String text = '';
  bool error = false;
  void submit() {
    try {
      final endpoint = LanEndpoint.parse(text.trim());
      if (!widget.local.permits(endpoint.address)) {
        throw const FormatException();
      }
      Navigator.pop(context, endpoint);
    } on FormatException {
      setState(() => error = true);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Other device’s address'),
    content: TextField(
      autofocus: true,
      maxLength: 21,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        hintText: '192.168.1.20:47281',
        errorMaxLines: 4,
        errorText: error
            ? 'Use another private IPv4 address on this /24 and its port.'
            : null,
      ),
      onChanged: (v) => text = v,
      onSubmitted: (_) => submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: submit, child: const Text('Select address')),
    ],
  );
}

String _outcome(PairState state) => switch (state) {
  PairState.verifying => 'Compare this full SHA-256 fingerprint directly with the other device. Reject any difference. This attempt expires in five minutes.',
  PairState.approved => 'Approved here. Approve on the other screen, then choose Finish pairing on one device.',
  PairState.confirming => 'Waiting for authenticated confirmation…',
  PairState.committing => 'Saving local trust…',
  PairState.unresolved => 'No confirmation. The other device may have saved trust. Check both screens and retry before expiry.',
  PairState.paired =>
    'Paired locally. Check both lists and run a connection check.',
  PairState.rejected => 'Pairing rejected. Start a new exchange to try again.',
  PairState.cancelled => 'Pairing cancelled here. Check the other device for a possible earlier commit.',
  PairState.expired => 'Pairing expired. Restart the exchange on both devices.',
  PairState.storageError =>
    'Could not confirm trust storage. Reopen and check both lists.',
};

String _error(PeerIssue issue) => switch (issue) {
  PeerIssue.alreadyPaired => 'Already trusted here. For one-sided trust, revoke here before a fresh exchange.',
  PeerIssue.changed => 'The certificate changed for this key. Verify the change, revoke the old record and pair again.',
  PeerIssue.authentication => 'Authentication failed. Check the address, both approvals and clocks. A changed key or certificate requires fresh verification.',
  PeerIssue.networkLost => 'The interface changed or the listener stopped. Check Wi-Fi and enable networking again.',
  PeerIssue.localExpired => 'Check the clock. If the certificate has expired, revoke all old pairings here, enable networking again and choose renewal.',
  PeerIssue.invalid =>
    'Invalid, expired or self identity. Check both devices and exchange again.',
  PeerIssue.storage => 'Could not confirm the storage change. Retry before closing. After restart check the trusted list.',
  PeerIssue.identity => 'Identity unavailable or changed. Check protected storage. No key was reset.',
  PeerIssue.mismatch =>
    'Verify the entire fingerprint on the other screen first.',
  PeerIssue.scope => 'Select a different address on the same private /24.',
  PeerIssue.timeout =>
    'Timed out. Check the network and retry on both devices.',
  PeerIssue.full => 'The trusted list is full. Revoke an unused device first.',
  PeerIssue.pending => 'Approve both devices before confirming.',
  PeerIssue.busy => 'Please wait a second and retry.',
  PeerIssue.revoked => 'Trust withdrawn here.',
  PeerIssue.unavailable => 'Connection unavailable. Check both addresses, approvals, network permissions and private firewall settings.',
};
