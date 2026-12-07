import 'dart:async';

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/workspace_queries.dart';
import '../characters/character_library_page.dart';
import '../muse_theme.dart';
import '../settings/settings_hub_page.dart';
import '../worldbooks/worldbook_management_page.dart';
import '../writing/writing_workbench_page.dart';
import 'library_navigation.dart';
import 'novel_detail_page.dart';

enum WorkspaceMode { writing, game }

/// Tracks the currently focused work and top-level creation mode (Writing vs Game)
/// cleanly across the app shell without mixing writing chapters into game chat.
class GlobalWorkspaceController extends ChangeNotifier {
  WorkspaceMode _mode = WorkspaceMode.writing;
  String? _activeNovelId;

  WorkspaceMode get mode => _mode;
  String? get activeNovelId => _activeNovelId;

  void setMode(WorkspaceMode next) {
    if (_mode == next) return;
    _mode = next;
    notifyListeners();
  }

  void selectNovel(String id) {
    if (_activeNovelId == id) return;
    _activeNovelId = id;
    notifyListeners();
  }

  void clearActiveNovel() {
    if (_activeNovelId == null) return;
    _activeNovelId = null;
    notifyListeners();
  }
}

// Present only in the production shell (and its isolated device fixture).
// Pushing a destination preserves the underlying route lifetime.
class GlobalWorkspaceScope extends InheritedWidget {
  final ApiClient api;
  final WorkspaceQueries? queries;
  final LibraryNavigation? navigation;
  final GlobalWorkspaceController? controller;
  final bool usesTabs;
  const GlobalWorkspaceScope({
    super.key,
    required this.api,
    this.queries,
    this.navigation,
    this.controller,
    this.usesTabs = false,
    required super.child,
  });

  static GlobalWorkspaceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlobalWorkspaceScope>();

  @override
  bool updateShouldNotify(GlobalWorkspaceScope oldWidget) =>
      api != oldWidget.api ||
      !identical(queries, oldWidget.queries) ||
      navigation != oldWidget.navigation ||
      controller != oldWidget.controller ||
      usesTabs != oldWidget.usesTabs;
}

class GlobalWorkspaceDrawer extends StatefulWidget {
  final ApiClient api;
  final bool inBookshelf;
  final bool inWriting;
  final bool inGame;
  final bool inCharacters;
  final bool inWorldbooks;
  final bool inSettings;
  final bool inLibrary;
  final String? activeNovelId;
  final String? activeNovelName;

  const GlobalWorkspaceDrawer({
    super.key,
    required this.api,
    this.inBookshelf = false,
    this.inWriting = false,
    this.inGame = false,
    this.inCharacters = false,
    this.inWorldbooks = false,
    this.inSettings = false,
    this.inLibrary = false,
    this.activeNovelId,
    this.activeNovelName,
  });

  @override
  State<GlobalWorkspaceDrawer> createState() => _GlobalWorkspaceDrawerState();
}

class _GlobalWorkspaceDrawerState extends State<GlobalWorkspaceDrawer> {
  late WorkspaceQueries _fallbackQueries = ApiWorkspaceQueries(widget.api);
  WorkspaceQueries? _queries;
  StreamSubscription<WorkspaceChange>? _changes;
  GlobalWorkspaceController? _controller;
  List<NovelSummary> _novels = const [];
  int _loadGeneration = 0;
  bool _loaded = false;
  bool _loadFailed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = GlobalWorkspaceScope.maybeOf(context);
    if (!identical(_controller, scope?.controller)) {
      _controller?.removeListener(_onSelectionChanged);
      _controller = scope?.controller;
      _controller?.addListener(_onSelectionChanged);
    }
    _bindQueries(scope?.queries ?? _fallbackQueries);
  }

  @override
  void didUpdateWidget(covariant GlobalWorkspaceDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api) {
      _fallbackQueries = ApiWorkspaceQueries(widget.api);
      _bindQueries(
        GlobalWorkspaceScope.maybeOf(context)?.queries ?? _fallbackQueries,
        force: true,
      );
    }
  }

  void _onSelectionChanged() {
    if (mounted) setState(() {});
  }

  void _bindQueries(WorkspaceQueries queries, {bool force = false}) {
    if (!force && identical(_queries, queries)) return;
    unawaited(_changes?.cancel());
    _queries = queries;
    _novels = const [];
    _loaded = false;
    _loadFailed = false;
    _changes = queries.changes.listen((change) {
      if (change.shelf) unawaited(_loadNovels(queries));
    });
    unawaited(_loadNovels(queries));
  }

  Future<void> _loadNovels(WorkspaceQueries queries) async {
    final generation = ++_loadGeneration;
    try {
      final shelf = await Future.sync(queries.loadShelf);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _novels = shelf.novels;
        _loaded = true;
        _loadFailed = false;
      });
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loadFailed = true);
      }
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onSelectionChanged);
    unawaited(_changes?.cancel());
    super.dispose();
  }

  NovelSummary? _resolveActiveNovel(String? targetId) => targetId == null
      ? _novels.firstOrNull
      : _novels.where((novel) => novel.id == targetId).firstOrNull;

  Future<void> _switchBook(
    BuildContext context,
    GlobalWorkspaceController? ctrl,
    LibraryNavigation? nav,
  ) async {
    if (_novels.isEmpty) return;
    final targetId = widget.activeNovelId ?? ctrl?.activeNovelId;
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheet).height * 0.65,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            children: [
              const DenovaSectionLabel('切换当前作品',
                  padding: EdgeInsets.fromLTRB(12, 6, 12, 10)),
              DenovaGroupedCard(
                dividerIndent: 44,
                children: [
                  for (final n in _novels)
                    DenovaGroupedRow(
                      icon: Icons.menu_book_outlined,
                      title: n.name,
                      selected: n.id == targetId,
                      trailing: n.id == targetId
                          ? const Icon(Icons.check, size: 17, color: museText)
                          : null,
                      onTap: () => Navigator.pop(sheet, n.id),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !context.mounted) return;
    final novel = _resolveActiveNovel(picked);
    if (novel == null) return;
    final id = novel.id;
    final name = novel.name;
    ctrl?.selectNovel(id);
    final navigator = Navigator.of(context);
    navigator.pop(); // close drawer
    if (widget.inWriting) {
      navigator.pushReplacement<void, void>(
        MaterialPageRoute(
          settings: const RouteSettings(name: '/writing'),
          builder: (_) => WritingWorkbenchPage(
            api: widget.api,
            novelId: id,
            novelName: name,
          ),
        ),
      );
    } else if (nav != null) {
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => NovelDetailPage(
            api: widget.api,
            novelId: id,
            navigation: nav,
          ),
        ),
      );
    }
  }

  Future<void> _openWriting(
    BuildContext context,
    GlobalWorkspaceController? ctrl,
    String? id,
    String? name,
  ) async {
    ctrl?.setMode(WorkspaceMode.writing);
    final navigator = Navigator.of(context);
    navigator.pop();
    if (widget.inWriting) return;
    if (id == null) {
      if (!widget.inBookshelf) {
        navigator.popUntil((route) => route.isFirst);
      }
      return;
    }
    ctrl?.selectNovel(id);
    navigator.push<void>(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/writing'),
        builder: (_) => WritingWorkbenchPage(
          api: widget.api,
          novelId: id,
          novelName: name,
        ),
      ),
    );
  }

  Future<void> _openGame(
    BuildContext context,
    GlobalWorkspaceController? ctrl,
    LibraryNavigation? nav,
    String? id,
    String? name,
  ) async {
    ctrl?.setMode(WorkspaceMode.game);
    final navigator = Navigator.of(context);
    final hostContext = navigator.context;
    navigator.pop();
    if (widget.inGame) return;
    if (id != null && nav != null) {
      ctrl?.selectNovel(id);
      // Enter the active game session directly — skip the redundant sessions middleman page.
      try {
        final sessions = await widget.api.listGameSessions();
        final bookSessions =
            sessions.where((s) => s.sourceNovelId == id).toList();
        if (bookSessions.isNotEmpty && hostContext.mounted) {
          bookSessions.sort((a, b) {
            final ta = a.lastTime;
            final tb = b.lastTime;
            if (ta != null && tb != null) return tb.compareTo(ta);
            if (ta != null) return -1;
            if (tb != null) return 1;
            return a.id.compareTo(b.id);
          });
          final target = bookSessions.first;
          await nav.openChat(
            hostContext,
            target.id,
            target.memberIds,
            novelId: id,
            novelName: name,
          );
          return;
        }
      } catch (_) {
        // Fall through to clean game start page if session lookup fails.
      }
      if (!hostContext.mounted) return;
      navigator.push<void>(
        MaterialPageRoute(
          settings: const RouteSettings(name: '/game'),
          builder: (_) => NovelDetailPage(
            api: widget.api,
            novelId: id,
            navigation: nav,
            initialMode: WorkspaceMode.game,
          ),
        ),
      );
      return;
    }
    if (nav != null && hostContext.mounted) {
      await nav.openConversations(hostContext);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = GlobalWorkspaceScope.maybeOf(context);
    final nav = scope?.navigation;
    final ctrl = _controller;
    final targetId = widget.activeNovelId ?? ctrl?.activeNovelId;
    final active = _resolveActiveNovel(targetId);
    final id = active?.id ?? (_loaded ? null : targetId);
    final name = active?.name ??
        (_loaded && targetId != null ? null : widget.activeNovelName);
    final displayBook = name != null && name.isNotEmpty
        ? name
        : (_loaded || _loadFailed ? '尚未选择作品' : '加载中…');

    return Drawer(
      backgroundColor: museCanvas,
      width: MediaQuery.sizeOf(context).width.clamp(280.0, 340.0),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(24)),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Denova top header: < 导航菜单
            SizedBox(
              height: 56,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '返回',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.chevron_left,
                          size: 22, color: museText),
                    ),
                    const SizedBox(width: 4),
                    const Text(
                      '导航菜单',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.3,
                        color: museText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                children: [
                  const DenovaSectionLabel('当前作品',
                      padding: EdgeInsets.fromLTRB(10, 6, 10, 8)),
                  Material(
                    color: museSurface,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const Key('workspace-current-book'),
                      borderRadius: BorderRadius.circular(16),
                      onTap: _novels.isEmpty
                          ? null
                          : () => _switchBook(context, ctrl, nav),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 52),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        child: Row(
                          children: [
                            const Icon(Icons.menu_book_outlined,
                                size: 20, color: museText),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                displayBook,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                  color: museText,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(Icons.keyboard_arrow_down,
                                size: 18, color: museFaint),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const DenovaSectionLabel('创作',
                      padding: EdgeInsets.fromLTRB(10, 20, 10, 8)),
                  Row(
                    children: [
                      Expanded(
                        child: _ModeCard(
                          key: const Key('workspace-mode-writing'),
                          icon: Icons.edit_outlined,
                          label: '写作',
                          active: widget.inWriting,
                          onTap: () => _openWriting(context, ctrl, id, name),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _ModeCard(
                          key: const Key('workspace-mode-game'),
                          icon: Icons.sports_esports_outlined,
                          label: '游戏',
                          active: widget.inGame,
                          onTap: () => _openGame(context, ctrl, nav, id, name),
                        ),
                      ),
                    ],
                  ),
                  const DenovaSectionLabel('工具与资料',
                      padding: EdgeInsets.fromLTRB(10, 22, 10, 8)),
                  DenovaGroupedCard(
                    dividerIndent: 48,
                    children: [
                      DenovaGroupedRow(
                        key: const Key('workspace-bookshelf'),
                        icon: Icons.auto_stories_outlined,
                        title: '书架',
                        selected: widget.inBookshelf,
                        onTap: () {
                          final navigator = Navigator.of(context);
                          navigator.pop();
                          if (!widget.inBookshelf) {
                            navigator.popUntil((route) => route.isFirst);
                          }
                        },
                      ),
                      DenovaGroupedRow(
                        key: const Key('workspace-characters'),
                        icon: Icons.people_outline,
                        title: '角色库',
                        selected: widget.inCharacters,
                        onTap: () {
                          final navigator = Navigator.of(context);
                          navigator.pop();
                          if (!widget.inCharacters) {
                            navigator.push<void>(
                              MaterialPageRoute(
                                settings:
                                    const RouteSettings(name: '/characters'),
                                builder: (_) =>
                                    CharacterLibraryPage(api: widget.api),
                              ),
                            );
                          }
                        },
                      ),
                      DenovaGroupedRow(
                        key: const Key('workspace-worldbooks'),
                        icon: Icons.public,
                        title: '世界书',
                        selected: widget.inWorldbooks || widget.inLibrary,
                        onTap: () {
                          final navigator = Navigator.of(context);
                          navigator.pop();
                          if (!widget.inWorldbooks) {
                            navigator.push<void>(
                              MaterialPageRoute(
                                settings:
                                    const RouteSettings(name: '/worldbooks'),
                                builder: (_) => WorldbookManagementPage(
                                  api: widget.api,
                                  scope:
                                      const WorldbookManagementScope.global(),
                                ),
                              ),
                            );
                          }
                        },
                      ),
                      DenovaGroupedRow(
                        key: const Key('workspace-settings'),
                        icon: Icons.settings_outlined,
                        title: '设置',
                        selected: widget.inSettings,
                        onTap: () {
                          final navigator = Navigator.of(context);
                          navigator.pop();
                          if (!widget.inSettings) {
                            navigator.push<void>(
                              MaterialPageRoute(
                                settings:
                                    const RouteSettings(name: '/settings'),
                                builder: (_) => const SettingsHubPage(),
                              ),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _ModeCard({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = active ? musePrimaryCta : museSurface;
    final fg = active ? museOnPrimaryCta : museText;
    final iconColor = active ? museOnPrimaryCta : museMuted;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          height: 58,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Icon(icon, size: 20, color: iconColor),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
