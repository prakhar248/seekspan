import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/local_metadata.dart';
import '../application/indexing_session.dart';
import '../domain/folder_summary.dart';
import 'index_controller.dart';

class IndexScreen extends StatelessWidget {
  const IndexScreen({super.key, required this.controller});
  final IndexController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LocalPage(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final folders = controller.folders.values.toList();
          final enabled = !controller.busy && !controller.needsRelease;
          return ListView.builder(
            key: ValueKey(controller.session?.runId),
            padding: const EdgeInsets.symmetric(vertical: 28),
            itemCount: folders.length + 1,
            itemBuilder: (context, i) {
              if (i != 0) {
                return _Folder(
                  folder: folders[i - 1],
                  controller: controller,
                  enabled: enabled,
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          'Index',
                          style: theme.textTheme.headlineMedium,
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: enabled ? controller.add : null,
                        icon: const Icon(Icons.create_new_folder_outlined),
                        label: const Text('Add folder'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'New folders are indexed immediately. Refresh a folder to pick up changes.',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (controller.error case final error?)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        error,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  if (controller.needsRelease) ...[
                    Text(
                      controller.unresolved
                          ? 'Folder registration or removal is unconfirmed. Retry the check or reopen Seekspan.'
                          : 'Android permission cleanup pending. Retry to check registered folders and finish cleanup.',
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: controller.busy
                            ? null
                            : controller.retryRelease,
                        child: const Text('Retry check'),
                      ),
                    ),
                  ],
                  if (controller.session case final session?)
                    _Progress(session: session, controller: controller)
                  else if (controller.busy)
                    const LinearProgressIndicator(
                      semanticsLabel: 'Updating folders',
                    ),
                  if (folders.isEmpty &&
                      !controller.busy &&
                      !controller.needsRelease)
                    const EmptyState(
                      icon: Icons.folder_open_outlined,
                      title: 'No indexed folders',
                      description: 'Choose a local folder and allow read access. Seekspan indexes filenames in its subfolders too. New folders start private.',
                    )
                  else if (folders.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Folders · ${folders.length}',
                      style: theme.textTheme.titleMedium,
                    ),
                    const Divider(height: 24),
                  ],
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.session, required this.controller});
  final IndexSession session;
  final IndexController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder(
      valueListenable: session.progress,
      builder: (context, progress, _) {
        final stats = progress.observed;
        final label = controller.cancelling
            ? 'Cancelling…'
            : switch (progress.phase) {
                IndexPhase.validating => 'Checking folder',
                IndexPhase.scanning => 'Scanning',
                IndexPhase.staging => 'Staging metadata',
                IndexPhase.checkingAccess => 'Rechecking access',
                IndexPhase.publishing =>
                  'Finalizing index · cancellation closed',
                IndexPhase.finished => 'Finishing',
              };
        return ColoredBox(
          color: theme.colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  controller.folders[session.rootId]!.name,
                  style: theme.textTheme.titleMedium,
                ),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      label,
                      style: TextStyle(color: theme.colorScheme.primary),
                    ),
                    TextButton.icon(
                      onPressed: controller.canCancel
                          ? controller.cancel
                          : null,
                      icon: const Icon(Icons.stop_circle_outlined),
                      label: const Text('Cancel indexing'),
                    ),
                  ],
                ),
                const LinearProgressIndicator(),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 20,
                  runSpacing: 6,
                  children: [
                    Text('${stats.filesDiscovered} found'),
                    Text('${progress.staged} staged'),
                    Text('${stats.directoriesVisited} folders visited'),
                    Text('${stats.filesSkipped} files skipped'),
                    Text('${stats.directoriesSkipped} folders skipped'),
                    Text('${stats.errors} issues'),
                    Text('${progress.elapsed.inSeconds}s elapsed'),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Folder extends StatelessWidget {
  const _Folder({
    required this.folder,
    required this.controller,
    required this.enabled,
  });
  final FolderSummary folder;
  final IndexController controller;
  final bool enabled;

  Future<void> _confirm(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Remove folder?'),
        content: Text(
          'Seekspan will remove “${folder.name}”, its indexed metadata and all its sharing permissions from this device. Your actual files and folders will not be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep folder'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove folder'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await controller.remove(folder.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final success = folder.lastSuccess;
    final previous =
        success != null && folder.outcome != IndexOutcome.unresolved;
    final details = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.folder_outlined, color: theme.colorScheme.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(folder.name, style: theme.textTheme.titleMedium),
              Text(
                folderReference(folder.id),
                style: theme.textTheme.labelMedium,
              ),
              const SizedBox(height: 4),
              Text(
                folder.outcome == IndexOutcome.unresolved
                    ? 'Current file count and publication time unknown'
                    : '${folder.files} ${folder.files == 1 ? 'file' : 'files'} · ${success == null ? 'No successful index yet' : 'Last indexed ${localTimestamp(context, success)}'}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (folder.needsIdentityRefresh)
                const Text(
                  'Refresh this folder for secure downloads. The older index '
                  'lacks file identity checks. You can still search the names.',
                ),
              if (folder.warning case final warning?) ...[
                const SizedBox(height: 6),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    previous
                        ? '$warning. Previous index still searchable.'
                        : warning,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    final actions = Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          onPressed: enabled ? () => controller.refresh(folder.id) : null,
          icon: const Icon(Icons.refresh),
          label: Text(success == null ? 'Index now' : 'Refresh'),
        ),
        IconButton(
          tooltip: 'Remove ${folder.name}',
          onPressed: enabled ? () => _confirm(context) : null,
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          if (box.maxWidth >= 600 * MediaQuery.textScalerOf(context).scale(1))
            Row(
              children: [
                Expanded(child: details),
                const SizedBox(width: 16),
                actions,
              ],
            )
          else ...[
            details,
            const SizedBox(height: 12),
            actions,
          ],
          const Divider(height: 32),
        ],
      ),
    );
  }
}
