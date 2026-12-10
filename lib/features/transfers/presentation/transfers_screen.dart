import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/feature_page.dart';

class TransfersScreen extends StatelessWidget {
  const TransfersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const FeaturePage(
      title: 'Transfers',
      description: 'Track files you retrieve from paired devices.',
      children: [
        EmptyState(
          icon: Icons.swap_horiz,
          title: 'No transfers yet',
          description: 'File transfers and transfer history are unavailable in this build.',
        ),
      ],
    );
  }
}
