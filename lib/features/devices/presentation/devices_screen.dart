import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/security/identity/identity.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/feature_page.dart';

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, required this.loadIdentity});

  final Future<PublicIdentity> Function() loadIdentity;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  String? _fingerprint;
  bool _busy = false;
  bool _failed = false;

  Future<void> _show() async {
    if (_busy) return;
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

  @override
  Widget build(BuildContext context) {
    final platform = switch (defaultTargetPlatform) {
      TargetPlatform.android => 'Android',
      TargetPlatform.fuchsia => 'Fuchsia',
      TargetPlatform.iOS => 'iOS',
      TargetPlatform.linux => 'Linux',
      TargetPlatform.macOS => 'macOS',
      TargetPlatform.windows => 'Windows',
    };

    return FeaturePage(
      title: 'Devices',
      description: 'View your local identity. Network discovery is off.',
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.devices_outlined),
          title: const Text('This device'),
          subtitle: Text(kIsWeb ? 'Web browser' : platform),
        ),
        if (_fingerprint case final id?) ...[
          const Text('Public key fingerprint (SHA-256)'),
          const SizedBox(height: 8),
          Text(
            id,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(fontFamily: 'monospace'),
          ),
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
        const SizedBox(height: 16),
        const EmptyState(
          icon: Icons.link_off,
          title: 'No paired devices',
          description: 'Device pairing is unavailable in this build.',
        ),
      ],
    );
  }
}
