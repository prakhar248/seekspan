import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/feature_page.dart';

class DevicesScreen extends StatelessWidget {
  const DevicesScreen({super.key});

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
      description: 'Manage the devices you pair with Seekspan.',
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.devices_outlined),
          title: const Text('This device'),
          subtitle: Text(kIsWeb ? 'Web browser' : platform),
        ),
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
