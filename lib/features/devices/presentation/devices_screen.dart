import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/networking/endpoint.dart';
import '../../../core/networking/protocol/qr_invitation.dart';
import '../../../core/security/identity/identity.dart';
import '../../../core/widgets/feature_page.dart';
import '../../../core/widgets/local_metadata.dart';
import '../../sharing/application/sharing_service.dart';
import '../../settings/presentation/settings_screen.dart'
    show PrivacyInformation;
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
    this.networks = DevicesController.interfaces,
  });
  final Future<PublicIdentity> Function() loadIdentity;
  final DevicesController? controller;
  final SharingService? sharing;
  final Future<List<LocalNetwork>> Function() networks;
  @override
  State<DevicesScreen> createState() => DevicesScreenState();
}

class DevicesScreenState extends State<DevicesScreen> {
  String? _fingerprint;
  bool _busy = false, _failed = false;
  final _advanced = ExpansibleController();
  @override
  void dispose() {
    _advanced.dispose();
    super.dispose();
  }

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

  String _networkName(String name) {
    final lower = name.toLowerCase();
    if (lower.startsWith('wlan')) return 'Wi-Fi';
    if (lower.startsWith('eth') && !lower.startsWith('ethernet')) {
      return 'Ethernet';
    }
    return name;
  }

  bool _askingForNetwork = false;

  Future<void> _enable({bool renew = false}) async {
    if (_askingForNetwork) return;
    _askingForNetwork = true;
    setState(() {
      _notice = null;
      _selected = null;
    });
    try {
      final all = await widget.networks();
      if (!mounted) return;
      if (all.isEmpty) throw const FormatException();
      final names = all.map((n) => _networkName(n.name)).toList();
      String label(int i) =>
          names.indexOf(names[i]) == names.lastIndexOf(names[i])
          ? names[i]
          : '${names[i]} (connection ${i + 1})';
      final endpoint = await showDialog<LanEndpoint>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(
            renew
                ? 'Renew certificate and enable'
                : 'Turn on local networking?',
          ),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Text(
                [
                  if (renew) 'Keep this key and issue a new certificate. Remove old pairings on both screens and verify again.',
                  'Use only a private network you control. Nearby devices can see Seekspan and its address. Saved sharing permissions will apply until you hide or close the app.',
                  if (defaultTargetPlatform == TargetPlatform.windows)
                    'If Windows asks, allow access on private networks only.',
                  if (all.length > 1)
                    'Choose the connection you share with your other device.',
                ].join('\n\n'),
              ),
            ),
            if (all.length == 1)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text('Connection · ${names.single}'),
              ),
            for (var i = 0; i < all.length; i++)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, all[i].endpoint),
                child: Text(
                  all.length == 1 ? 'Turn on' : 'Turn on for ${label(i)}',
                ),
              ),
            ExpansionTile(
              title: const Text('Advanced'),
              children: [
                for (var i = 0; i < all.length; i++)
                  Text('${label(i)} · ${_address(all[i].endpoint)}'),
              ],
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
          () => _notice = 'No supported network found. Join your private Wi-Fi and try again.',
        );
      }
    } finally {
      _askingForNetwork = false;
    }
  }

  bool get _canConnect {
    final controller = widget.controller;
    return controller != null &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.android) &&
        !controller.busy &&
        !controller.changing &&
        policy.available &&
        policy.attempt == null;
  }

  Future<void> connect() async {
    if (_canConnect) await _qr(defaultTargetPlatform == TargetPlatform.windows);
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
    if (mounted && manual == true && devices.enabled) {
      _advanced.expand();
      await _manual();
    }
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
        title: Text('Remove ${peer.displayName}?'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This stops connections and removes all folder permissions for this device. The other device keeps its record and any saved copies. To reconnect, verify both devices again.',
            ),
            ExpansionTile(
              title: const Text('Advanced'),
              tilePadding: EdgeInsets.zero,
              children: [_Fingerprint(peer.id)],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep device'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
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
    final theme = Theme.of(context);
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    final paired = controller != null && policy.peers.isNotEmpty;
    final connectButton = Align(
      alignment: AlignmentDirectional.centerStart,
      child: FilledButton.icon(
        onPressed: _canConnect ? connect : null,
        icon: Icon(windows ? Icons.qr_code : Icons.qr_code_scanner),
        label: const Text('Connect a device'),
      ),
    );
    return FeaturePage(
      title: 'Devices',
      description: 'Search and share files across your devices.',
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _deviceHeading(
                  windows
                      ? Icons.laptop_windows_outlined
                      : Icons.smartphone_outlined,
                  'This device',
                  windows ? 'Windows PC' : 'Android device',
                ),
                if (controller != null) ...[
                  const Divider(height: 24),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Connect nearby devices'),
                    subtitle: Text(
                      controller.changing
                          ? 'Updating…'
                          : enabled
                          ? 'On while Seekspan is visible'
                          : 'Off · Search on this device only',
                    ),
                    value: enabled,
                    onChanged:
                        controller.changing || (!enabled && !policy.available)
                        ? null
                        : (on) => on ? _enable() : devices.disable(),
                  ),
                ],
              ],
            ),
          ),
        ),
        _title('My devices'),
        if (controller != null && !policy.ready)
          const Text(
            'Could not load saved devices. Check storage and reopen Seekspan.',
          )
        else if (!paired)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _deviceHeading(
                    Icons.devices_outlined,
                    'No paired devices',
                    'Pair your PC and phone on the same private Wi-Fi. Folders start private.',
                  ),
                  if (controller != null) ...[
                    const SizedBox(height: 14),
                    connectButton,
                  ],
                ],
              ),
            ),
          )
        else ...[
          for (final peer in policy.peers) _peer(peer),
          const SizedBox(height: 4),
          connectButton,
        ],
        if (controller != null) ...[
          if (_notice case final text?) Text(text),
          if (controller.issue case final issue?)
            Semantics(
              liveRegion: true,
              child: Text(
                _error(issue),
                style: TextStyle(color: theme.colorScheme.error),
              ),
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
            ],
          ],
        ],
        const SizedBox(height: 16),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Connection help'),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: const [
            Text(
              'On both devices, join the same private Wi-Fi and select Connect a device. Show the code on your PC and scan it with your phone. Pairing exchanges public device IDs.',
            ),
            SizedBox(height: 10),
            Text(
              'Already paired? Turn on Connect nearby devices on both screens. On the device with the files, choose Manage shared folders.',
            ),
            SizedBox(height: 10),
            Text(
              'If a device is missing, keep both apps visible and avoid guest Wi-Fi. Use Advanced settings for manual pairing or connection checks.',
            ),
            PrivacyInformation(),
          ],
        ),
        ExpansionTile(
          controller: _advanced,
          tilePadding: EdgeInsets.zero,
          title: const Text('Advanced settings'),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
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

            if (controller?.issue == PeerIssue.localExpired &&
                !devices.changing)
              OutlinedButton(
                onPressed: policy.peers.isEmpty
                    ? () => _enable(renew: true)
                    : null,
                child: const Text('Renew expired certificate'),
              ),
            if (controller != null)
              for (final peer in policy.peers) ...[
                _title(peer.displayName),
                _Fingerprint(peer.id),
              ],
            if (enabled) ...[
              _title('This device’s address · ${_address(devices.local!)}'),
              if (policy.attempt == null && !devices.exchanging) ...[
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

                if (remote != null)
                  for (final peer in policy.peers)
                    if (peer.bundle.validAt(DateTime.now()) &&
                        !policy.blocked(peer.id))
                      OutlinedButton(
                        onPressed: devices.busy
                            ? null
                            : () => devices.ping(peer.id, remote),
                        child: Text(
                          'Check ${peer.displayName} at ${_address(remote)}',
                        ),
                      ),
              ],
            ] else
              const Text(
                'Turn on Connect nearby devices for addresses and manual pairing.',
              ),
          ],
        ),
      ],
    );
  }

  Widget _deviceHeading(IconData icon, String title, String detail) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            icon,
            size: 21,
            color: theme.colorScheme.onPrimaryContainer,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleMedium),
              const SizedBox(height: 3),
              Text(
                detail,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _peer(TrustedPeer peer) {
    final valid = peer.bundle.validAt(DateTime.now());
    final blocked = policy.blocked(peer.id);
    final status = blocked
        ? 'Access blocked · retry removal before closing'
        : !valid
        ? 'Cannot verify this device · Check the date and time on both devices'
        : devices.checking == peer.id
        ? 'Checking connection…'
        : policy.recent(peer.id)
        ? 'Verified within the last 15 seconds'
        : devices.enabled
        ? 'Connection unknown · Try a search'
        : 'Offline · Networking off';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _deviceHeading(Icons.devices_outlined, peer.displayName, status),
            const SizedBox(height: 12),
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
                    label: const Text('Manage shared folders'),
                  ),
                TextButton(
                  onPressed: policy.revoking(peer.id)
                      ? null
                      : () => _revoke(peer),
                  child: Text(blocked ? 'Retry removal' : 'Remove device'),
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
            if (a.window == null) ...[
              const Text('This device'),
              _Fingerprint(a.local.bundle.id),
            ],
            Text(
              'Other device',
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
  PairState.verifying => 'Compare all 16 groups with “This device” on the other screen. Reject any difference. This attempt expires in five minutes.',
  PairState.approved => 'Approved here. Approve on the other screen, then choose Finish pairing on one device.',
  PairState.confirming => 'Waiting for the other device…',
  PairState.committing => 'Saving this device…',
  PairState.unresolved => 'No confirmation. The other device may have finished pairing. Check both screens and retry before expiry.',
  PairState.paired => 'Paired on this device. Check both lists before sharing.',
  PairState.rejected => 'Pairing rejected. Start a new exchange to try again.',
  PairState.cancelled => 'Pairing cancelled here. Check whether the other device already saved the pairing.',
  PairState.expired => 'Pairing expired. Restart the exchange on both devices.',
  PairState.storageError =>
    'Could not confirm pairing. Reopen and check both lists.',
};

String _error(PeerIssue issue) => switch (issue) {
  PeerIssue.alreadyPaired => 'Already paired here. If only one device lists the other, remove it there and pair again.',
  PeerIssue.changed => 'The other device’s identity has changed. Stop and check both devices in person before removing the old pairing and pairing again.',
  PeerIssue.authentication => 'Could not verify the device. Check approvals and the date and time on both screens. If the device identity changed, verify it again in person.',
  PeerIssue.networkLost =>
    'Connection lost. Check Wi-Fi and turn on Connect nearby devices again.',
  PeerIssue.localExpired => 'Check the date and time. If they are correct, remove old pairings here and open Advanced settings to renew this device’s identity.',
  PeerIssue.invalid => 'Could not identify the other device. Check both screens and start pairing again.',
  PeerIssue.storage => 'Could not confirm the change. Retry before closing and check My devices after restarting.',
  PeerIssue.identity => 'Could not load this device’s identity. Check storage access and reopen Seekspan.',
  PeerIssue.mismatch =>
    'Verify the entire fingerprint on the other screen first.',
  PeerIssue.scope =>
    'Connect both devices to the same private Wi-Fi and try again.',
  PeerIssue.timeout =>
    'Timed out. Check the network and retry on both devices.',
  PeerIssue.full => 'Device list full. Remove an unused device first.',
  PeerIssue.pending => 'Approve both devices before confirming.',
  PeerIssue.busy => 'Please wait a second and retry.',
  PeerIssue.revoked => 'Device removed here.',
  PeerIssue.unavailable => 'Could not connect. Check Wi-Fi and network permissions on both devices. See Connection help in Devices.',
};
