import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/feature_page.dart';

class IndexScreen extends StatelessWidget {
  const IndexScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return FeaturePage(
      title: 'Index',
      description:
          'A local index will catalog files in folders you choose so '
          'Seekspan can find them by name or extension.',
      children: [
        const ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.pending_actions_outlined),
          title: Text('Indexing status'),
          subtitle: Text('Scanning and progress tracking are planned.'),
        ),
        const Divider(height: 24),
        Semantics(
          header: true,
          child: Text(
            'Indexed folders',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        const SizedBox(height: 12),
        const EmptyState(
          icon: Icons.create_new_folder_outlined,
          title: 'No indexed folders',
          description: 'Folder selection is unavailable in this build.',
        ),
      ],
    );
  }
}
