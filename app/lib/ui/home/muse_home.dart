import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/provider_settings.dart';
import '../../application/workspace_queries.dart';
import '../components/muse_tab_bar.dart';
import '../library/library_navigation.dart';
import '../roster/roster_tab.dart';
import '../settings/settings_hub_page.dart';
import '../theme/muse_shell_theme_data.dart';
import '../theme/muse_shell_tokens.dart';
import 'works_tab.dart';

/// The tabs of the new home, in bar order.
enum MuseHomeTab { game, book, roster }

/// Root of the redesigned app: 游戏 | 写作 | 角色. Each tab is drawn with
/// the palette of its mode, and the bar follows the active tab.
///
/// The 写作 tab opens books in the book page; the 游戏 tab opens the
/// existing work page until phase 5 replaces it.
class MuseHome extends StatefulWidget {
  final ApiClient api;
  final LibraryNavigation navigation;
  final WorkspaceQueries? queries;
  final ProviderSettingsService? providerSettings;
  final MuseHomeTab initialTab;

  const MuseHome({
    super.key,
    required this.api,
    required this.navigation,
    this.queries,
    this.providerSettings,
    this.initialTab = MuseHomeTab.game,
  });

  @override
  State<MuseHome> createState() => _MuseHomeState();
}

class _MuseHomeState extends State<MuseHome> {
  late var _tab = widget.initialTab;

  static const _palettes = {
    MuseHomeTab.game: MuseShellPalette.game,
    MuseHomeTab.book: MuseShellPalette.book,
    MuseHomeTab.roster: MuseShellPalette.library,
  };

  Future<void> _openSettings() =>
      Navigator.of(context).push<void>(MaterialPageRoute<void>(
          builder: (_) => SettingsHubPage(
              service: widget.providerSettings, api: widget.api)));

  Widget _page(MuseHomeTab tab) {
    final active = tab == _tab;
    final child = switch (tab) {
      MuseHomeTab.game => WorksTab(
          key: const Key('home-game-tab'),
          api: widget.api,
          navigation: widget.navigation,
          queries: widget.queries,
          kind: NovelKind.game,
          active: active,
          onSettings: _openSettings,
        ),
      MuseHomeTab.book => WorksTab(
          key: const Key('home-book-tab'),
          api: widget.api,
          navigation: widget.navigation,
          queries: widget.queries,
          kind: NovelKind.book,
          active: active,
          onSettings: _openSettings,
        ),
      MuseHomeTab.roster => RosterTab(
          key: const Key('home-roster-tab'),
          api: widget.api,
          onSettings: _openSettings,
        ),
    };
    return TickerMode(
      enabled: active,
      child: ExcludeFocus(
        excluding: !active,
        child: MuseShellScope(palette: _palettes[tab]!, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = _palettes[_tab]!;
    return MuseShellScope(
      palette: palette,
      child: Scaffold(
        backgroundColor: palette.canvas,
        extendBody: true,
        body: IndexedStack(
          index: _tab.index,
          children: [for (final tab in MuseHomeTab.values) _page(tab)],
        ),
        bottomNavigationBar: MuseTabBar(
          index: _tab.index,
          onSelected: (index) {
            FocusManager.instance.primaryFocus?.unfocus();
            setState(() => _tab = MuseHomeTab.values[index]);
          },
          items: const [
            MuseTabItem(
              key: Key('home-tab-game'),
              icon: Icons.explore_outlined,
              activeIcon: Icons.explore,
              label: '游戏',
              palette: MuseShellPalette.game,
            ),
            MuseTabItem(
              key: Key('home-tab-book'),
              icon: Icons.menu_book_outlined,
              activeIcon: Icons.menu_book,
              label: '写作',
              palette: MuseShellPalette.book,
            ),
            MuseTabItem(
              key: Key('home-tab-roster'),
              icon: Icons.people_alt_outlined,
              activeIcon: Icons.people_alt,
              label: '角色',
              palette: MuseShellPalette.library,
            ),
          ],
        ),
      ),
    );
  }
}
