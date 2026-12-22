import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/devices/presentation/devices_screen.dart';
import '../../features/indexing/presentation/index_screen.dart';
import '../../features/search/presentation/search_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/transfers/presentation/transfers_screen.dart';
import '../services/app_services.dart';

enum _Destination {
  search('Search', Icons.search_outlined, Icons.search),
  devices('Devices', Icons.devices_outlined, Icons.devices),
  fileIndex('My folders', Icons.folder_outlined, Icons.folder),
  transfers('Transfers', Icons.swap_horiz_outlined, Icons.swap_horiz),
  settings('Settings', Icons.settings_outlined, Icons.settings);

  const _Destination(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.services,
    this.addFirstFolder = false,
    required this.themeMode,
    required this.onThemeModeChanged,
  });

  final AppServices services;
  final bool addFirstFolder;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _wideBreakpoint = 720.0;
  static const _extendedRailBreakpoint = 900.0;

  final _devicesKey = GlobalKey<DevicesScreenState>();
  final _searchKey = GlobalKey<SearchScreenState>();

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKey);
    if (widget.addFirstFolder) {
      _selected = _Destination.fileIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.services.index.add();
      });
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    super.dispose();
  }

  // Flutter events only. The navigation rail may relinquish primary focus
  // when a screen is replaced. Never steal focus from a dialog or menu.
  bool _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent || ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      return false;
    }
    final trigger = keyboard.isControlPressed
        ? LogicalKeyboardKey.keyF
        : LogicalKeyboardKey.f3;
    if (event.logicalKey != trigger) return false;
    _find();
    return true;
  }

  void _find() {
    if (_selected == _Destination.search) {
      _searchKey.currentState?.focusSearch();
      return;
    }
    _select(_Destination.search.index);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _searchKey.currentState?.focusSearch(),
    );
  }

  _Destination _selected = _Destination.search;

  void _select(int index) {
    if (_selected == _Destination.search && index != _selected.index) {
      widget.services.search.leaveScreen();
    }
    setState(() => _selected = _Destination.values[index]);
  }

  @override
  Widget build(BuildContext context) {
    final screen = switch (_selected) {
      _Destination.search => SearchScreen(
        key: _searchKey,
        search: widget.services.search,
        transfers: widget.services.transfers,
        showTransfers: () => _select(_Destination.transfers.index),
        index: widget.services.index,
        openIndex: () {
          _select(_Destination.fileIndex.index);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _selected == _Destination.fileIndex) {
              widget.services.index.add();
            }
          });
        },
        connectDevice: () {
          _select(_Destination.devices.index);
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _devicesKey.currentState?.connect(),
          );
        },
      ),
      _Destination.devices => DevicesScreen(
        key: _devicesKey,
        controller: widget.services.devices,
        sharing: widget.services.sharing,
        loadIdentity: widget.services.identity.initialize,
      ),
      _Destination.fileIndex => IndexScreen(controller: widget.services.index),
      _Destination.transfers => TransfersScreen(
        transfers: widget.services.transfers,
      ),
      _Destination.settings => SettingsScreen(
        themeMode: widget.themeMode,
        onThemeModeChanged: widget.onThemeModeChanged,
      ),
    };

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= _wideBreakpoint;
        final extended = constraints.maxWidth >= _extendedRailBreakpoint;
        return Scaffold(
          body: SafeArea(
            bottom: wide,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (wide)
                  _DesktopNavigation(
                    extended: extended,
                    selected: _selected,
                    onSelect: _select,
                  )
                else
                  const SizedBox.shrink(),
                Expanded(child: screen),
              ],
            ),
          ),
          bottomNavigationBar: wide
              ? null
              : NavigationBar(
                  selectedIndex: _selected.index,
                  onDestinationSelected: _select,
                  destinations: [
                    for (final destination in _Destination.values)
                      NavigationDestination(
                        icon: Icon(destination.icon),
                        selectedIcon: Icon(destination.selectedIcon),
                        label: destination.label,
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _DesktopNavigation extends StatelessWidget {
  const _DesktopNavigation({
    required this.extended,
    required this.selected,
    required this.onSelect,
  });

  final bool extended;
  final _Destination selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      children: [
        NavigationRail(
          extended: extended,
          minExtendedWidth: 208,
          scrollable: true,
          labelType: extended
              ? NavigationRailLabelType.none
              : NavigationRailLabelType.all,
          selectedIndex: selected.index,
          onDestinationSelected: onSelect,
          leading: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              extended ? 16 : 8,
              16,
              extended ? 16 : 8,
              20,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.manage_search,
                    color: colors.onPrimary,
                    semanticLabel: extended ? null : 'Seekspan',
                  ),
                ),
                if (extended) ...[
                  const SizedBox(width: 10),
                  Text('Seekspan', style: theme.textTheme.titleLarge),
                ],
              ],
            ),
          ),
          destinations: [
            for (final destination in _Destination.values)
              NavigationRailDestination(
                icon: Icon(destination.icon),
                selectedIcon: Icon(destination.selectedIcon),
                label: Text(destination.label),
              ),
          ],
        ),
        const VerticalDivider(width: 1),
      ],
    );
  }
}
