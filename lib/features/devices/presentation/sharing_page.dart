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
    final retrieval = grant == Grant.searchAndRetrieve;
    if (folder == null || grant.index > folder.grant.index) {
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(
            folder == null
                ? 'Withdraw all permissions?'
                : retrieval
                ? 'Allow file retrieval?'
                : 'Allow metadata search?',
          ),
          content: Text(
            folder == null
                ? 'Remove all folder permissions for ${widget.peer.displayName}? Pairing will stay active.'
                : 'Folder “\u2068${folder.label}\u2069”\n'
                      '${folderReference(folder.id)}\n'
                      'Last indexed ${localTimestamp(context, folder.indexed)}\n\n'
                      'Check the folder ID in Index before sharing. '
                      'This includes indexed subfolders.\n\n'
                      'While networking is on, ${widget.peer.displayName} can '
                      '${retrieval ? 'search names and read actual file contents' : 'search names and metadata without downloading files'}.',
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
                    : retrieval
                    ? 'Allow retrieval'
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
          title: const Text('Folder sharing'),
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
                    const Text('Verified key · SHA-256'),
                    _Fingerprint(widget.peer.id),
                    if (!trusted)
                      const Text(
                        'Device trust is no longer valid. Sharing is blocked.',
                      )
                    else ...[
                      const Text(
                        'These permissions apply only from this device to this peer. Search works while both devices have networking on. Downloads also require retrieval permission.',
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Sharing includes indexed descendants. A shared parent can expose a subfolder even when its own switch is off.',
                      ),
                      const SizedBox(height: 12),
                      Text(
                        widget.devices.enabled
                            ? 'Networking on · Each request will need a live, verified connection.'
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
                              child: const Text('Withdraw all permissions'),
                            ),
                          ),
                        if (page.folders.isEmpty)
                          Text(
                            _number == 0
                                ? 'Add a folder in Index to configure sharing.'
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
    final retrieve = folder.grant == Grant.searchAndRetrieve;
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
                  ? 'Unavailable · Check access and refresh in Index'
                  : !search
                  ? 'Available locally · Private'
                  : !widget.devices.enabled
                  ? 'Available locally · Inactive'
                  : 'Available locally · Permission configured',
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Search metadata'),
              subtitle: const Text(
                'Expose indexed filenames and metadata. Turning this off also withdraws retrieval.',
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
              title: const Text('Retrieve files'),
              subtitle: const Text(
                'Allow access to actual file contents. Requires search.',
              ),
              value: retrieve,
              onChanged: _busy || !search || (!retrieve && !folder.available)
                  ? null
                  : (value) => _change(
                      folder,
                      value ? Grant.searchAndRetrieve : Grant.search,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
