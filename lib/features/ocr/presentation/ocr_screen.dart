import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/local_metadata.dart';
import '../../indexing/presentation/index_controller.dart';
import '../application/ocr_controller.dart';

class OcrScreen extends StatelessWidget {
  const OcrScreen(this.ocr, this.index, {super.key});
  final OcrController ocr;
  final IndexController index;

  Future<void> _confirm(
    BuildContext context, {
    String? root,
    bool rebuild = false,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(rebuild ? 'Rebuild image text?' : 'Remove image text?'),
        content: Text(
          rebuild
              ? 'Existing image text will disappear until the selected folders are processed again. The images will stay in place.'
              : 'Remove searchable text, progress and image text permissions for ${root == null ? "all folders" : "this folder"}? This also stops future processing for the selection. Original images and file names stay in place. Earlier disclosures cannot be recalled.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(rebuild ? 'Rebuild' : 'Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    if (rebuild) {
      await ocr.rebuild();
    } else if (root == null) {
      await ocr.clear();
    } else {
      await ocr.folder(root, false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Image text')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: Listenable.merge([ocr, index]),
        builder: (context, _) {
          final s = ocr.status;
          final busy = ocr.saving || index.busy || index.needsRelease;
          final total = s.counts.values.fold(0, (a, b) => a + b);
          final done =
              total - (s.counts['pending'] ?? 0) - (s.counts['running'] ?? 0);
          const issues = {
            'invalid': 'Damaged or empty image',
            'oversized': 'Above size limits',
            'unsupported': 'Unsupported format or missing metadata',
            'unavailable': 'Read failed. Check access and refresh the folder',
            'interrupted': 'Repeated interruption',
            'recognition': 'Recognition failed or timed out',
          };
          final heading = Theme.of(context).textTheme.titleMedium;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  const Text(
                    'Find English words in pictures. Recognition runs on this device while Seekspan is visible. Search for at least three characters.',
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Read image text'),
                    subtitle: const Text(
                      'Turning this off pauses processing. Existing text stays searchable and shared where permitted.',
                    ),
                    value: s.enabled,
                    onChanged: ocr.saving ? null : ocr.enable,
                  ),
                  const Text(
                    'The local index is unencrypted. Sharing snippets requires separate permission in Devices. Removing text does not guarantee secure erasure.',
                  ),
                  const Divider(height: 32),
                  Text('Folders', style: heading),
                  if (index.folders.isEmpty)
                    const Text('Add a folder in My folders first.'),
                  for (final folder in index.folders.values)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(folder.name),
                      subtitle: Text(folderReference(folder.id)),
                      value: s.roots.contains(folder.id),
                      onChanged:
                          busy ||
                              (!s.roots.contains(folder.id) &&
                                  folder.warning != null)
                          ? null
                          : (v) => v
                                ? ocr.folder(folder.id, true)
                                : _confirm(context, root: folder.id),
                    ),
                  const Divider(height: 32),
                  Text(
                    !s.enabled
                        ? 'Paused'
                        : index.busy
                        ? 'Waiting for scan'
                        : ocr.working
                        ? 'Reading images'
                        : 'Progress',
                    style: heading,
                  ),
                  const SizedBox(height: 8),
                  if (total > 0) LinearProgressIndicator(value: done / total),
                  Text(
                    '$done of $total processed · ${s.counts["ready"] ?? 0} searchable · ${s.counts["empty"] ?? 0} without text',
                  ),
                  if (ocr.error case final message?)
                    Text(
                      message,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  for (final issue in issues.entries)
                    if (s.counts.containsKey(issue.key))
                      Text('${issue.value} · ${s.counts[issue.key]}'),
                  Wrap(
                    spacing: 8,
                    children: [
                      if (ocr.error != null ||
                          issues.keys.any(s.counts.containsKey))
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => ocr.rebuild(failuresOnly: true),
                          child: const Text('Retry failures'),
                        ),
                      if (total > 0)
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => _confirm(context, rebuild: true),
                          child: const Text('Rebuild'),
                        ),
                      if (s.roots.isNotEmpty)
                        TextButton(
                          onPressed: busy ? null : () => _confirm(context),
                          child: const Text('Remove all image text'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'JPEG, PNG, BMP, WebP and basic uncompressed TIFF. Refresh My folders after edits. Images over 12 MiB, 8,192 pixels per side or 13 megapixels are skipped. TIFF is limited to 4 megapixels.',
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}
