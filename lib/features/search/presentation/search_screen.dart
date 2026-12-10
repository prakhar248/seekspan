import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/feature_page.dart';

class SearchScreen extends StatelessWidget {
  const SearchScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const FeaturePage(
      title: 'Search',
      description: 'Your files. All your devices. One search.',
      children: [
        TextField(
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            labelText: 'File name or extension',
            helperText: 'Preview only. Search is unavailable in this build.',
            helperMaxLines: 4,
            prefixIcon: Icon(Icons.search),
          ),
        ),
        SizedBox(height: 24),
        EmptyState(
          icon: Icons.find_in_page_outlined,
          title: 'No files indexed yet',
          description:
              'File indexing is planned for a future milestone. '
              'Search will use your index to find files.',
        ),
      ],
    );
  }
}
