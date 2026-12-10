import 'package:material_ui/material_ui.dart';

import '../../features/devices/presentation/devices_screen.dart';
import '../../features/indexing/presentation/index_screen.dart';
import '../../features/search/presentation/search_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/transfers/presentation/transfers_screen.dart';

enum _Destination {
  search('Search', Icons.search_outlined, Icons.search),
  devices('Devices', Icons.devices_outlined, Icons.devices),
  fileIndex('Index', Icons.folder_outlined, Icons.folder),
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
    required this.themeMode,
    required this.onThemeModeChanged,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _wideBreakpoint = 720.0;
  static const _extendedRailBreakpoint = 900.0;

  _Destination _selected = _Destination.search;

  void _select(int index) {
    setState(() => _selected = _Destination.values[index]);
  }

  @override
  Widget build(BuildContext context) {
    final screen = switch (_selected) {
      _Destination.search => const SearchScreen(),
      _Destination.devices => const DevicesScreen(),
      _Destination.fileIndex => const IndexScreen(),
      _Destination.transfers => const TransfersScreen(),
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
                    color: colors.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.manage_search,
                    color: colors.onPrimaryContainer,
                    semanticLabel: extended ? null : 'Seekspan',
                  ),
                ),
                if (extended) ...[
                  const SizedBox(width: 10),
                  Text('Seekspan', style: theme.textTheme.titleMedium),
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
