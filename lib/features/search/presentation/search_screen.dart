import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/local_metadata.dart';
import '../../indexing/domain/folder_summary.dart';
import '../../indexing/domain/indexed_root.dart';
import '../../indexing/presentation/index_controller.dart';
import '../application/federated_search_coordinator.dart';
import '../../transfers/application/transfer_coordinator.dart';
import '../../transfers/data/transfer_storage.dart';
import '../../../core/filename.dart';
import 'filename_search_controller.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.search,
    required this.index,
    required this.openIndex,
    this.connectDevice,
    this.transfers,
    this.showTransfers,
  });
  final FilenameSearchController search;
  final IndexController index;
  final VoidCallback openIndex;
  final VoidCallback? connectDevice;
  final TransferCoordinator? transfers;
  final VoidCallback? showTransfers;

  @override
  State<SearchScreen> createState() => SearchScreenState();
}

class SearchScreenState extends State<SearchScreen> {
  FilenameSearchController get search => widget.search;
  late final _text = TextEditingController(text: search.scope.text);
  final _focus = FocusNode();
  final _scroll = ScrollController(keepScrollOffset: false);
  late int _generation = search.generation;

  @override
  void initState() {
    super.initState();
    search.addListener(_resetScroll);
  }

  void _resetScroll() {
    if (_generation == search.generation) return;
    _generation = search.generation;
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void dispose() {
    search.removeListener(_resetScroll);
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  FolderSummary? get _singleFolder {
    final folders = widget.index.folders;
    return folders[search.scope.rootId] ?? folders.values.singleOrNull;
  }

  void focusSearch() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return LocalPage(
      child: ListenableBuilder(
        listenable: Listenable.merge([search, widget.index]),
        builder: (context, _) => LayoutBuilder(
          builder: (context, box) {
            final scale = MediaQuery.textScalerOf(context).scale(1);
            final wide = box.maxWidth >= 740 * scale;
            final pinned =
                !search.remote &&
                box.maxHeight >= 520 * scale &&
                box.maxWidth >= 540 * scale;
            final single = _singleFolder;
            final header = _header(context, wide, single);
            final list = CustomScrollView(
              controller: _scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                if (!pinned) SliverToBoxAdapter(child: header),
                SliverList.builder(
                  itemCount: search.visibleCount,
                  itemBuilder: (context, i) {
                    final row = search.visible(i);
                    final root = widget.index.folders[row.local?.rootId];
                    return _ResultRow(
                      row: row,
                      term: search.scope.text.trim(),
                      transfers: widget.transfers,
                      showTransfers: widget.showTransfers,
                      key: ValueKey((row.source, row.id)),
                      folder: row.local == null
                          ? row.label
                          : search.remote
                          ? 'This device · ${root?.name ?? 'Unknown folder'}'
                          : root?.name ?? 'Unknown folder',
                      warning:
                          single?.warning == null ||
                              widget.index.session != null
                          ? root?.warning
                          : null,
                      wide: wide,
                    );
                  },
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: _footer(context),
                  ),
                ),
              ],
            );
            return pinned
                ? Column(
                    children: [
                      header,
                      Expanded(child: list),
                    ],
                  )
                : list;
          },
        ),
      ),
    );
  }

  Widget _sources() {
    final f = search.federation;
    if (f == null) return const Text('This device');
    final available = f.enabled && f.peers.isNotEmpty;
    const local = FederatedSearchCoordinator.local,
        all = FederatedSearchCoordinator.all;
    final choices = {
      local: 'This device',
      all: 'All available devices',
      ...f.peers,
    };
    return PopupMenuButton<String>(
      tooltip: 'Search scope',
      onSelected: search.selectSource,
      itemBuilder: (_) => [
        for (final choice in choices.entries)
          CheckedPopupMenuItem(
            value: choice.key,
            checked: choice.key == f.target,
            enabled: choice.key == local || available,
            child: Text(choice.value),
          ),
        PopupMenuItem(
          enabled: false,
          child: Text(
            !f.enabled
                ? 'Turn on Connect nearby devices in Devices to search other devices.'
                : f.peers.isEmpty
                ? 'Pair a device first.'
                : 'Selecting devices sends them your current search and file extension, then each edit after a pause.',
          ),
        ),
      ],
      child: _Filter(
        icon: Icons.devices_outlined,
        label: choices[f.target] ?? 'This device',
        active: f.remote,
      ),
    );
  }

  Widget _progress(FederatedSearchCoordinator f) => Semantics(
    liveRegion: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        if (search.scope.text.trim().isNotEmpty)
          Wrap(
            spacing: 18,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (f.includesLocal &&
                  (search.loading ||
                      search.error != null ||
                      search.length == 0))
                Text(
                  'This device · ${search.loading
                      ? 'Searching…'
                      : search.error != null
                      ? 'Unavailable'
                      : search.length == 0
                      ? 'No matches'
                      : 'Responded'}',
                ),
              for (final p in f.pages)
                if (p.capped || p.status != PeerStatus.responded)
                  Text(
                    '${p.label} · ${p.capped ? 'First 100 shown • narrow the query' : switch (p.status) {
                            PeerStatus.searching => 'Searching…',
                            PeerStatus.responded => 'Responded',
                            PeerStatus.empty => 'No matches',
                            PeerStatus.offline => 'Offline or unreachable',
                            PeerStatus.timeout => 'Timed out',
                            PeerStatus.authentication => 'Could not verify device',
                            PeerStatus.unavailable => 'Search unavailable',
                            PeerStatus.invalid => 'Check name or extension length',
                          }}',
                  ),
              if (!search.waiting)
                TextButton.icon(
                  onPressed: search.refresh,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Search again'),
                ),
            ],
          ),
        if (search.localCapped)
          const Text(
            'This device · First 100 shown. Narrow the query or switch to local search.',
          ),
        if (f.partial || search.error != null)
          const Text(
            'Partial results · Keep both apps open. Check shared folders and Connection help in Devices.',
          ),
        if (search.waiting) const LinearProgressIndicator(),
      ],
    ),
  );

  Widget _header(BuildContext context, bool wide, FolderSummary? single) {
    final theme = Theme.of(context);
    final folders = widget.index.folders;
    final extension = search.scope.extension;
    final root = search.scope.rootId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 28),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            Semantics(
              header: true,
              child: Text('Search', style: theme.textTheme.headlineMedium),
            ),
            _sources(),
          ],
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _text,
          focusNode: _focus,
          onChanged: search.type,
          textInputAction: TextInputAction.search,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          decoration: InputDecoration(
            labelText: 'File name or image text',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: search.scope.text.isNotEmpty
                ? IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _text.clear();
                      search.type('');
                      focusSearch();
                    },
                  )
                : wide
                ? const Padding(padding: EdgeInsets.all(14), child: Text('F3'))
                : null,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (!search.remote && folders.isNotEmpty)
              PopupMenuButton<String>(
                tooltip: 'Filter by folder',
                enabled: folders.isNotEmpty,
                onSelected: (id) => search.filterRoot(id.isEmpty ? null : id),
                itemBuilder: (context) => [
                  CheckedPopupMenuItem(
                    value: '',
                    checked: root == null,
                    child: const Text('All folders'),
                  ),
                  for (final f in folders.values)
                    CheckedPopupMenuItem(
                      value: f.id,
                      checked: root == f.id,
                      child: Text(f.name),
                    ),
                ],
                child: _Filter(
                  icon: Icons.folder_outlined,
                  label: folders[root]?.name ?? 'All folders',
                  active: root != null,
                ),
              ),
            if (folders.isNotEmpty || search.remote || extension != null)
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () async {
                  final choice = await showDialog<({String? extension})>(
                    context: context,
                    builder: (_) => _ExtensionDialog(current: extension),
                  );
                  if (mounted && choice != null) {
                    search.filterExtension(choice.extension);
                  }
                },
                child: _Filter(
                  icon: Icons.filter_list,
                  label: extension == null
                      ? 'Extension'
                      : extension.isEmpty
                      ? 'No extension'
                      : extension,
                  active: extension != null,
                ),
              ),
            if (extension != null || root != null)
              TextButton(
                onPressed: search.clearFilters,
                child: const Text('Reset filters'),
              ),
          ],
        ),
        if (search.remote) _progress(search.federation!),
        if (folders.isNotEmpty || search.remote) ...[
          const SizedBox(height: 12),
          Text(
            'Results reflect the last scan. Files may have moved or changed.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (widget.index.session != null)
            Text(
              'Scanning… Results update when the scan finishes.',
              style: theme.textTheme.bodySmall,
            )
          else if (!search.remote && single?.warning != null)
            Semantics(
              liveRegion: true,
              child: Text(single!.warning!, style: theme.textTheme.labelMedium),
            ),
          const SizedBox(height: 16),
        ],
        if (search.visibleCount > 0) ...[
          if (search.remote && widget.transfers != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                theme.platform == TargetPlatform.android
                    ? 'After download, check the folder in the Android picker before saving. This turns off local networking.'
                    : 'Choose a folder on this PC for your download. Existing files are kept.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (wide)
            DefaultTextStyle(
              style: theme.textTheme.labelMedium!.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              child: _Columns(
                name: Padding(
                  padding: EdgeInsetsDirectional.only(start: 48),
                  child: Text('File name'),
                ),
                folder: Text(search.remote ? 'Source' : 'Folder'),
                size: Text('Size'),
                modified: Text('Modified'),
              ),
            ),
          const Divider(height: 16),
        ],
      ],
    );
  }

  Widget _footer(BuildContext context) {
    if (search.remote) {
      final f = search.federation!;
      if (search.waiting) return const SizedBox.shrink();
      return Column(
        children: [
          if (search.error case final error?) Text(error),
          if (search.scope.text.trim().isEmpty)
            const Text('Type a file name or indexed image text.')
          else if (search.visibleCount == 0)
            Text(
              f.partial || search.error != null
                  ? 'No results available from the responding devices.'
                  : 'No matches on the selected devices.',
            ),
          if (search.hasMore || f.hasMore)
            OutlinedButton(
              onPressed: search.moreSources,
              child: const Text('Load more per device'),
            ),
        ],
      );
    }
    if (search.loading) {
      return const Column(
        children: [
          LinearProgressIndicator(),
          SizedBox(height: 12),
          Text(
            'Searching your folders…',
            semanticsLabel: 'Searching your folders',
          ),
        ],
      );
    }
    if (search.error case final error?) {
      return Column(
        children: [
          Semantics(liveRegion: true, child: Text(error)),
          TextButton(onPressed: search.moreOrRetry, child: const Text('Retry')),
        ],
      );
    }
    if (widget.index.folders.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Find your files',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              const Text('Start with a folder or pair another device.'),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: widget.index.busy || widget.index.needsRelease
                        ? null
                        : widget.openIndex,
                    icon: const Icon(Icons.create_new_folder_outlined),
                    label: const Text('Add a folder'),
                  ),
                  if (widget.connectDevice case final connect?)
                    OutlinedButton.icon(
                      onPressed: connect,
                      icon: const Icon(Icons.devices_outlined),
                      label: const Text('Connect a device'),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    if (search.scope.text.trim().isEmpty) {
      return const EmptyState(
        icon: Icons.manage_search,
        title: 'Find a file',
        description: 'Search file names or indexed image text.',
      );
    }
    if (search.length == 0) {
      return const EmptyState(
        icon: Icons.search_off,
        title: 'No matches',
        description: 'Try a shorter name or change your filters.',
      );
    }
    if (search.hasMore) {
      return Center(
        child: OutlinedButton(
          onPressed: search.moreOrRetry,
          child: const Text('Load more'),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

class _Filter extends StatelessWidget {
  const _Filter({
    required this.icon,
    required this.label,
    required this.active,
  });
  final IconData icon;
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      selected: active,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48, maxWidth: 260),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? colors.secondaryContainer : null,
          border: Border.all(
            color: active ? colors.primary : colors.outlineVariant,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge,
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.expand_more, size: 18),
          ],
        ),
      ),
    );
  }
}

class _ExtensionDialog extends StatefulWidget {
  const _ExtensionDialog({this.current});
  final String? current;
  @override
  State<_ExtensionDialog> createState() => _ExtensionDialogState();
}

class _ExtensionDialogState extends State<_ExtensionDialog> {
  late final _field = TextEditingController(text: widget.current);
  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _field.text.trim();
    if (value.isNotEmpty) Navigator.pop(context, (extension: value));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Filter by extension'),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _field,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          decoration: const InputDecoration(
            labelText: 'Extension',
            hintText: 'pdf',
          ),
          onSubmitted: (_) => _submit(),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => Navigator.pop(context, (extension: '')),
          child: const Text('No extension'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, (extension: null)),
          child: const Text('All extensions'),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _field.text.trim().isEmpty ? null : _submit,
        child: const Text('Apply'),
      ),
    ],
  );
}

class _Columns extends StatelessWidget {
  const _Columns({
    required this.name,
    required this.folder,
    required this.size,
    required this.modified,
  });
  final Widget name, folder, size, modified;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(flex: 4, child: name),
      const SizedBox(width: 16),
      Expanded(flex: 2, child: folder),
      const SizedBox(width: 16),
      SizedBox(width: 104, child: size),
      const SizedBox(width: 12),
      SizedBox(width: 188, child: modified),
    ],
  );
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({
    super.key,
    required this.row,
    required this.term,
    this.transfers,
    this.showTransfers,
    required this.folder,
    required this.warning,
    required this.wide,
  });
  final ResultView row;
  final String term;
  Widget _snippet(ThemeData theme, String text) {
    final start = foldName(text).indexOf(foldName(term));
    if (start < 0) return const SizedBox.shrink();
    final end = start + term.length;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: 'Image text · ',
              style: TextStyle(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            TextSpan(text: text.substring(0, start)),
            TextSpan(
              text: text.substring(start, end),
              style: TextStyle(
                color: theme.colorScheme.onTertiaryContainer,
                backgroundColor: theme.colorScheme.tertiaryContainer,
                fontWeight: FontWeight.bold,
              ),
            ),
            TextSpan(text: text.substring(end)),
          ],
        ),
      ),
    );
  }

  final TransferCoordinator? transfers;
  final VoidCallback? showTransfers;
  final String folder;
  final String? warning;
  final bool wide;

  Widget _source(ThemeData theme) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        row.local == null ? Icons.devices_outlined : Icons.folder_outlined,
        size: 15,
        color: theme.colorScheme.primary,
      ),
      const SizedBox(width: 6),
      Flexible(child: Text(folder, style: theme.textTheme.labelMedium)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final message =
        warning ??
        (row.local?.rootStatus == IndexedRootStatus.inaccessible
            ? 'Access unavailable'
            : null);
    final name = Text(row.name, style: theme.textTheme.titleSmall);
    final fileIcon = Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(
        Icons.insert_drive_file_outlined,
        color: theme.colorScheme.primary,
        size: 19,
      ),
    );
    final type = row.extension.isEmpty
        ? 'No extension'
        : row.extension.toUpperCase();
    final size = fileSize(row.size);
    final time = localTimestamp(context, row.modified);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: DefaultTextStyle(
            style: theme.textTheme.bodySmall!.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!wide) ...[fileIcon, const SizedBox(width: 12)],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (wide)
                        _Columns(
                          name: Row(
                            children: [
                              fileIcon,
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [name, Text(type)],
                                ),
                              ),
                            ],
                          ),
                          folder: _source(theme),
                          size: Text(size),
                          modified: Text(time),
                        )
                      else ...[
                        name,
                        const SizedBox(height: 4),
                        _source(theme),
                        const SizedBox(height: 4),
                        Text('$type · $size'),
                        Text('Modified $time'),
                      ],
                      if (row.snippet case final text?) _snippet(theme, text),
                      if (row.local == null && transfers != null)
                        if (row.reference == null ||
                            !safeDownloadName(row.name))
                          const Text(
                            'Search only · Ask the owner to check download access and refresh the folder.',
                          )
                        else
                          ListenableBuilder(
                            listenable: transfers!,
                            builder: (context, _) => FilledButton.tonalIcon(
                              icon: const Icon(Icons.download_outlined),
                              label: Text(
                                transfers!.busy
                                    ? 'Transfer in progress'
                                    : 'Download',
                              ),
                              onPressed: transfers!.busy
                                  ? null
                                  : () {
                                      transfers!.download(row);
                                      showTransfers?.call();
                                    },
                            ),
                          ),
                      if (message != null)
                        Text(
                          message,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
      ],
    );
  }
}
