part of 'devices_screen.dart';

class SharingScreen extends StatefulWidget {
  const SharingScreen(this.devices, this.service, this.peer, {super.key});
  final DevicesController devices;
  final SharingService service;
  final TrustedPeer peer;
  @override
  State<SharingScreen> createState() => _SharingScreenState();
}

class _SharingScreenState extends State<SharingScreen> {
  SharingPage? _page;
  int _number = 0;
  bool _busy = true;
  String? _notice, _changedFolder;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load(0));
  }

  Future<void> _load(int number, {String? message, bool failed = false}) async {
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final page = await widget.service.list(widget.peer, page: number);
      if (!mounted) return;
      setState(() {
        _page = page;
        _number = number;
        _notice = message;
        _failed = failed;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _page = null;
        _failed = true;
        _notice =
            '${message ?? ''} Could not load permissions. Check storage and retry.'
                .trim();
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _change(FolderPolicy? folder, Grant grant) async {
    final page = _page!;
    if (_busy) return;
    final retrieval = grant.downloads && !(folder?.grant.downloads ?? false);
    final images = grant.images && !(folder?.grant.images ?? false);
    if (folder == null ||
        retrieval ||
        images ||
        folder.grant == Grant.none && grant != Grant.none) {
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(
            folder == null
                ? 'Stop all sharing?'
                : images
                ? 'Allow image text searches?'
                : retrieval
                ? 'Allow downloads?'
                : 'Allow searches?',
          ),
          content: Text(
            folder == null
                ? 'Remove all folder permissions for ${widget.peer.displayName}? Pairing will stay active.'
                : 'Folder “\u2068${folder.label}\u2069”\n'
                      '${folderReference(folder.id)}\n'
                      'Last scanned ${localTimestamp(context, folder.indexed)}\n\n'
                      'Check the folder ID in My folders before sharing. '
                      'This includes scanned subfolders.\n\n'
                      'While networking is on, ${widget.peer.displayName} can '
                      '${images
                          ? 'find current and future indexed image text and retain snippets, even without download permission. Repeated searches could reveal sensitive contents'
                          : retrieval
                          ? 'search file names and download copies to read actual file contents'
                          : 'see file names, sizes and dates without downloading files'}.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                folder == null
                    ? 'Withdraw'
                    : images
                    ? 'Allow image text'
                    : retrieval
                    ? 'Allow download'
                    : 'Allow search',
              ),
            ),
          ],
        ),
      );
      if (!mounted || approved != true) return;
    }
    setState(() {
      _busy = true;
      _notice = null;
      _changedFolder = folder?.id;
    });
    var success = false;
    try {
      if (folder == null) {
        await widget.service.withdrawAll(widget.peer, revision: page.revision);
      } else {
        await widget.service.setGrant(
          widget.peer,
          folder.id,
          grant,
          revision: page.revision,
        );
      }
      success = true;
    } catch (_) {
      // Always refresh from durable policy. Never leave an optimistic switch.
    }
    if (mounted) {
      await _load(
        _number,
        failed: !success,
        message: success ? 'Permissions saved on this device.' : 'Change unconfirmed. Previous permissions may still apply. Review and retry.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.devices,
    builder: (context, _) {
      final trusted = widget.service.canConfigure(widget.peer);
      final theme = Theme.of(context);
      return Scaffold(
        appBar: AppBar(
          title: const Text('Manage shared folders'),
          actions: [
            IconButton(
              tooltip: 'Refresh permissions',
              onPressed: _busy || !trusted ? null : () => _load(_number),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      widget.peer.displayName,
                      style: theme.textTheme.titleLarge,
                    ),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: const Text('Advanced'),
                      children: [
                        const Text('Verified key · SHA-256'),
                        _Fingerprint(widget.peer.id),
                      ],
                    ),
                    if (!trusted)
                      const Text(
                        'Device trust is no longer valid. Sharing is blocked.',
                      )
                    else ...[
                      const Text(
                        'Pairing shares no folders. Choose what the paired device can find here. To share in the other direction, change settings on the other device.',
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Sharing includes subfolders. If you share a parent folder, its subfolders are included even if their own switches are off.',
                      ),
                      const SizedBox(height: 12),
                      Text(
                        widget.devices.enabled
                            ? 'Networking on · Keep both apps open to search or download.'
                            : 'Networking off · Saved permissions are inactive.',
                      ),
                      if (_busy)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: LinearProgressIndicator(),
                        ),
                      if (_notice != null &&
                          (_page == null || _changedFolder == null))
                        _feedback(),
                      if (_page case final page?) ...[
                        const SizedBox(height: 12),
                        Text(
                          page.total == 0
                              ? 'No folders shared'
                              : 'Folders configured · ${page.total}',
                          style: theme.textTheme.titleMedium,
                        ),
                        if (page.total >= SharingService.maxGrants)
                          const Text(
                            'Sharing limit reached. Withdraw a folder to add another.',
                          ),
                        if (page.total > 0)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _change(null, Grant.none),
                              child: const Text('Stop all sharing'),
                            ),
                          ),
                        if (page.folders.isEmpty)
                          Text(
                            _number == 0
                                ? 'Add a folder in My folders to configure sharing.'
                                : 'No more folders.',
                          ),
                        for (final folder in page.folders)
                          _folder(folder, page.total),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          children: [
                            if (_number > 0)
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _load(_number - 1),
                                child: const Text('Previous folders'),
                              ),
                            if (page.hasNext)
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _load(_number + 1),
                                child: const Text('Next folders'),
                              ),
                          ],
                        ),
                      ] else if (!_busy)
                        OutlinedButton(
                          onPressed: () => _load(0),
                          child: const Text('Retry'),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _feedback() {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          _notice!,
          style: TextStyle(color: _failed ? colors.error : colors.primary),
        ),
      ),
    );
  }

  Widget _folder(FolderPolicy folder, int count) {
    final search = folder.grant != Grant.none;
    final retrieve = folder.grant.downloads;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(folder.label, style: Theme.of(context).textTheme.titleMedium),
            Text(
              folderReference(folder.id),
              style: Theme.of(context).textTheme.labelMedium,
            ),
            Text(
              !folder.available
                  ? 'Unavailable · Check access and refresh in My folders'
                  : !search
                  ? 'Off for this folder'
                  : !widget.devices.enabled
                  ? 'Sharing paused while offline'
                  : 'Sharing enabled',
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Allow searches'),
              subtitle: const Text(
                'Show file names, sizes and dates. Turning this off also stops image text searches and downloads from this folder.',
              ),
              value: search,
              onChanged:
                  _busy ||
                      (!search &&
                          (!folder.available ||
                              count >= SharingService.maxGrants))
                  ? null
                  : (value) =>
                        _change(folder, value ? Grant.search : Grant.none),
            ),
            if (_notice != null && _changedFolder == folder.id) _feedback(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Allow downloads'),
              subtitle: const Text(
                'Let the paired device save copies. Allow searches first. Copies already saved stay on that device.',
              ),
              value: retrieve,
              onChanged: _busy || !search || (!retrieve && !folder.available)
                  ? null
                  : (value) => _change(
                      folder,
                      Grant.permissions(
                        images: folder.grant.images,
                        downloads: value,
                      ),
                    ),
            ),
            if (search)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Allow image text searches'),
                subtitle: const Text(
                  'Share matching snippets from this folder. Enable local recognition in Settings.',
                ),
                value: folder.grant.images,
                onChanged: _busy || (!folder.grant.images && !folder.available)
                    ? null
                    : (value) => _change(
                        folder,
                        Grant.permissions(images: value, downloads: retrieve),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}
