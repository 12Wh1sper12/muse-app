import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/cold_start_checklist.dart';
import '../../application/provider_settings.dart';
import '../../application/workspace_queries.dart';
import '../characters/character_library_page.dart';
import '../chat/session_management_menu.dart';
import '../components/muse_components.dart';
import '../settings/provider_settings_page.dart';
import '../settings/settings_hub_page.dart';
import '../theme/muse_tokens.dart';
import '../worldbooks/worldbook_management_page.dart';
import '../writing/writing_workbench_page.dart';
import 'bookshelf_candidate_page.dart';
import 'cold_start_checklist_card.dart';
import 'global_workspace_navigation.dart';
import 'library_navigation.dart';
import 'new_novel_page.dart';
import 'novel_detail_page.dart';

class WorkspaceTabs extends StatefulWidget {
  final ApiClient api;
  final WorkspaceQueries? queries;
  final ProviderSettingsService? providerSettings;
  final LibraryNavigation navigation;
  final bool showResume;

  const WorkspaceTabs(
      {super.key,
      required this.api,
      required this.navigation,
      required this.showResume,
      this.queries,
      this.providerSettings});

  @override
  State<WorkspaceTabs> createState() => _WorkspaceTabsState();
}

class _WorkspaceTabsState extends State<WorkspaceTabs> {
  int _tab = 0, _libraryTab = 0;
  final _conversations = GlobalKey<_ConversationsState>();

  Future<void> _settings() async {
    await Navigator.of(context).push<void>(_WorkspaceRoute<void>(
      context: context,
      builder: (_) => SettingsHubPage(service: widget.providerSettings),
    ));
    if (mounted && _tab == 0) await _conversations.currentState?.refresh();
  }

  IconButton get _settingsButton => IconButton(
        tooltip: '设置',
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        onPressed: _settings,
        icon: const Icon(Icons.settings_outlined),
      );

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final horizontal = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    return Scaffold(
      backgroundColor: palette.canvas,
      body: IndexedStack(index: _tab, children: [
        TickerMode(
            enabled: _tab == 0,
            child: _Conversations(
                key: _conversations,
                api: widget.api,
                queries: widget.queries,
                providerSettings: widget.providerSettings,
                active: _tab == 0,
                navigation: widget.navigation,
                showResume: widget.showResume,
                onOpenLibrary: () => setState(() => _tab = 2),
                settings: _settingsButton)),
        TickerMode(
            enabled: _tab == 1,
            child: BookshelfCandidatePage(
                api: widget.api,
                queries: widget.queries,
                navigation: widget.navigation,
                production: true,
                active: _tab == 1,
                onSettings: _settings)),
        TickerMode(
          enabled: _tab == 2,
          child: Scaffold(
            backgroundColor: palette.canvas,
            appBar: AppBar(
              centerTitle: false,
              backgroundColor: palette.canvas,
              scrolledUnderElevation: 0,
              surfaceTintColor: Colors.transparent,
              title: Text(
                '资料库',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MuseTypography.sectionTitle.copyWith(color: palette.ink),
              ),
              actions: [_settingsButton],
            ),
            body: Column(children: [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: horizontal, vertical: MuseSpacing.s8),
                child: MuseSegmentedPill<int>(
                  segments: const {0: '角色卡', 1: '世界书'},
                  value: _libraryTab,
                  onChanged: (value) => setState(() => _libraryTab = value),
                ),
              ),
              Expanded(
                child: IndexedStack(index: _libraryTab, children: [
                  TickerMode(
                    enabled: _libraryTab == 0,
                    child: CharacterLibraryPage(api: widget.api, embedded: true),
                  ),
                  TickerMode(
                    enabled: _libraryTab == 1,
                    child: WorldbookManagementPage(
                      api: widget.api,
                      scope: const WorldbookManagementScope.global(),
                      embedded: true,
                    ),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      ]),
      bottomNavigationBar: NavigationBar(
        animationDuration: MuseMotion.resolve(context, MuseMotion.state),
        selectedIndex: _tab,
        onDestinationSelected: (index) {
          FocusManager.instance.primaryFocus?.unfocus();
          if (index == _tab) {
            if (index == 0) _conversations.currentState?.refresh();
            return;
          }
          setState(() => _tab = index);
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.forum_outlined), label: '对话'),
          NavigationDestination(
              icon: Icon(Icons.auto_stories_outlined), label: '作品'),
          NavigationDestination(
              icon: Icon(Icons.collections_bookmark_outlined), label: '资料库'),
        ],
      ),
    );
  }
}

enum _SessionFilter { all, independent, novel }

class _Conversations extends StatefulWidget {
  final ApiClient api;
  final WorkspaceQueries? queries;
  final ProviderSettingsService? providerSettings;
  final bool active;
  final LibraryNavigation navigation;
  final bool showResume;
  final VoidCallback onOpenLibrary;
  final Widget settings;
  const _Conversations(
      {super.key,
      required this.api,
      required this.queries,
      required this.providerSettings,
      required this.active,
      required this.navigation,
      required this.showResume,
      required this.onOpenLibrary,
      required this.settings});

  @override
  State<_Conversations> createState() => _ConversationsState();
}

class _ConversationsState extends State<_Conversations> {
  late WorkspaceQueries _fallbackQueries = ApiWorkspaceQueries(widget.api);
  WorkspaceQueries? _queries;
  StreamSubscription<WorkspaceChange>? _changes;
  ConversationListSnapshot? _snapshot;
  ColdStartChecklistStatus? _checklist;
  WritingResumeTarget? _resume;
  Future<void>? _inFlight;
  int _loadGeneration = 0;
  bool _loadFailed = false;
  bool _pendingReload = false;
  bool _dirty = false;
  _SessionFilter _filter = _SessionFilter.all;
  bool _resumeDismissed = false;
  bool _checklistDismissed = false;
  bool _opening = false;
  bool _checkedStartup = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindQueries();
  }

  @override
  void didUpdateWidget(covariant _Conversations oldWidget) {
    super.didUpdateWidget(oldWidget);
    final apiChanged = oldWidget.api != widget.api;
    if (apiChanged) _fallbackQueries = ApiWorkspaceQueries(widget.api);
    final rebound = _bindQueries(
      force: apiChanged ||
          oldWidget.showResume != widget.showResume ||
          oldWidget.providerSettings != widget.providerSettings,
    );
    if (!rebound && !oldWidget.active && widget.active && _dirty) {
      unawaited(_startRefresh(fromBuildPhase: true));
    }
  }

  bool _bindQueries({bool force = false}) {
    final queries = widget.queries ??
        GlobalWorkspaceScope.maybeOf(context)?.queries ??
        _fallbackQueries;
    if (!force && identical(_queries, queries)) return false;
    unawaited(_changes?.cancel());
    _queries = queries;
    _changes = queries.changes.listen((change) {
      if (!change.conversations) return;
      if (widget.active) {
        unawaited(refresh());
      } else {
        _dirty = true;
      }
    });
    _snapshot = null;
    _checklist = null;
    _resume = null;
    _loadFailed = false;
    _inFlight = null;
    _pendingReload = false;
    unawaited(_startRefresh(fromBuildPhase: true));
    return true;
  }

  Future<void> refresh() => _startRefresh();

  Future<void> _startRefresh({bool fromBuildPhase = false}) {
    if (!mounted) return Future.value();
    _dirty = false;
    final inFlight = _inFlight;
    if (inFlight != null) {
      _pendingReload = true;
      return inFlight;
    }
    if (_loadFailed) {
      if (fromBuildPhase) {
        _loadFailed = false;
      } else {
        setState(() => _loadFailed = false);
      }
    }
    return _inFlight = _load(_queries!, ++_loadGeneration);
  }

  Future<void> _load(WorkspaceQueries queries, int generation) async {
    try {
      final snapshot = await Future.sync(queries.loadConversations);
      if (!_canPublish(generation)) return;
      final target = widget.showResume
          ? await queries.resolveLastActivity(snapshot: snapshot)
          : null;
      if (!_canPublish(generation)) return;
      final checklist = snapshot.sessions.isEmpty
          ? await loadColdStartChecklist(
              api: widget.api,
              providers: widget.providerSettings,
              snapshot: snapshot,
            )
          : const ColdStartChecklistStatus(
              hasModel: true,
              hasCharacterOrNovel: true,
              hasSession: true,
            );
      if (!_canPublish(generation)) return;
      setState(() {
        _snapshot = snapshot;
        _checklist = checklist;
        _resume = target is WritingResumeTarget ? target : null;
      });
      _checkStartup(target, generation);
    } catch (_) {
      if (_canPublish(generation)) setState(() => _loadFailed = true);
    } finally {
      if (mounted && generation == _loadGeneration) {
        _inFlight = null;
        if (_pendingReload) {
          _pendingReload = false;
          if (widget.active) {
            await refresh();
          } else {
            _dirty = true;
          }
        }
      }
    }
  }

  bool _canPublish(int generation) =>
      mounted && generation == _loadGeneration && !_pendingReload && !_dirty;

  void _checkStartup(ResumeTarget? target, int generation) {
    if (_checkedStartup) return;
    _checkedStartup = true;
    if (target is! GameResumeTarget) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_canPublish(generation) ||
          !widget.active ||
          !TickerMode.valuesOf(context).enabled ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      _open(() => widget.navigation.openChat(
          context, target.sessionId, target.memberIds,
          novelId: target.novelId, novelName: target.novelName));
    });
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    super.dispose();
  }

  Future<void> _open(Future<void> Function() action) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        await refresh();
      }
    }
  }

  Future<void> _configureModel() => _open(() async {
        FocusManager.instance.primaryFocus?.unfocus();
        await Navigator.of(context).push<void>(_WorkspaceRoute<void>(
          context: context,
          settings: const RouteSettings(name: '/settings/providers'),
          builder: (_) => ProviderSettingsPage(service: widget.providerSettings),
        ));
      });

  Future<void> _addMaterial() => _open(() async {
        FocusManager.instance.primaryFocus?.unfocus();
        final choice = await showMuseBottomSheet<String>(
          context: context,
          title: '新建作品或导入角色',
          maxHeightFactor: 0.55,
          builder: (context) {
            final palette = MusePaletteTheme.of(context);
            return MuseSectionGroup(
              dividerIndent: 52,
              children: [
                MuseListTileRow(
                  key: const Key('cold-start-action-new-novel'),
                  leading: Icon(Icons.book_outlined, color: palette.ink2),
                  title: '新建作品',
                  subtitle: '开始长篇写作与作品内演绎',
                  showChevron: true,
                  onTap: () => Navigator.pop(context, 'novel'),
                ),
                MuseListTileRow(
                  key: const Key('cold-start-action-library'),
                  leading: Icon(
                    Icons.collections_bookmark_outlined,
                    color: palette.ink2,
                  ),
                  title: '前往资料库',
                  subtitle: '新建或导入角色卡与世界书',
                  showChevron: true,
                  onTap: () => Navigator.pop(context, 'library'),
                ),
              ],
            );
          },
        );
        if (!mounted) return;
        if (choice == 'novel') {
          await Navigator.of(context).push<String>(_WorkspaceRoute<String>(
            context: context,
            builder: (_) => NewNovelPage(api: widget.api),
          ));
        } else if (choice == 'library') {
          widget.onOpenLibrary();
        }
      });

  Future<void> _startConversation(List<NovelSummary> novels) async {
    try {
      await _newChat(novels);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('无法读取角色，请重试。')),
        );
      }
    }
  }

  Future<void> _newChat(List<NovelSummary> novels) => _open(() async {
        final cards = await widget.api.listGameCards();
        if (!mounted) return;
        final choice = await showMuseBottomSheet<({String id, bool novel})>(
          context: context,
          title: '选择角色或作品',
          maxHeightFactor: 0.72,
          builder: (context) => MuseSectionGroup(
            dividerIndent: 56,
            children: [
              for (final card in cards)
                MuseListTileRow(
                  leading: MuseCharacterAvatar(
                    cardId: card.id,
                    name: card.name,
                    file: _mediaFile(card.avatarPath),
                    size: 32,
                  ),
                  title: card.name,
                  onTap: () => Navigator.pop(context, (id: card.id, novel: false)),
                ),
              for (final book in novels)
                MuseListTileRow(
                  leading: SizedBox(
                    width: 32,
                    child: MuseBookCover(
                      novelId: book.id,
                      title: book.name,
                      file: _mediaFile(book.cover),
                      compact: true,
                    ),
                  ),
                  title: book.name,
                  subtitle: '前往作品新建存档',
                  onTap: () => Navigator.pop(context, (id: book.id, novel: true)),
                ),
              if (cards.isEmpty && novels.isEmpty)
                const MuseListTileRow(title: '可先在资料库新建或导入角色卡。'),
            ],
          ),
        );
        if (!mounted || choice == null) return;
        if (choice.novel) {
          await Navigator.of(context).push<void>(MaterialPageRoute(
              builder: (_) => NovelDetailPage(
                  api: widget.api,
                  novelId: choice.id,
                  navigation: widget.navigation)));
        } else {
          await widget.navigation.previewChat(context, choice.id);
        }
      });

  File? _mediaFile(String? path) =>
      path == null || path.isEmpty ? null : File(path);

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final horizontal = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        centerTitle: false,
        title: Text(
          '对话',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MuseTypography.sectionTitle.copyWith(color: palette.ink),
        ),
        backgroundColor: palette.canvas,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        actions: [
          TextButton.icon(
            style: TextButton.styleFrom(
              minimumSize: const Size(44, 44),
              padding: const EdgeInsets.symmetric(horizontal: MuseSpacing.s8),
              foregroundColor: palette.ink,
              textStyle: MuseTypography.label,
              visualDensity: VisualDensity.standard,
              animationDuration: duration,
              splashFactory: NoSplash.splashFactory,
            ),
            onPressed: _opening || _snapshot == null
                ? null
                : () => _startConversation(_snapshot!.novels),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('发起对话'),
          ),
          widget.settings,
        ],
      ),
      body: Builder(
        builder: (context) {
          final data = _snapshot;
          if (_loadFailed) {
            return Center(
                child: TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    foregroundColor: palette.ink2,
                    animationDuration: duration,
                  ),
                  onPressed: refresh,
                  child: const Text('对话读取失败，重试'),
                ));
          }
          if (data == null) {
            return Center(
              child: CircularProgressIndicator(
                value: duration == Duration.zero ? 0.75 : null,
                color: palette.ink2,
              ),
            );
          }
          final resume = _resume;
          final checklist = _checklist;
          final novelCovers = {
            for (final book in data.novels) book.id: book.cover,
          };
          final showFilter = data.novels.isNotEmpty ||
              data.sessions.any((s) => s.sourceNovelId != null);
          final sessions = data.sessions
              .where((session) =>
                  !showFilter ||
                  switch (_filter) {
                    _SessionFilter.all => true,
                    _SessionFilter.independent =>
                      session.sourceNovelId == null,
                    _SessionFilter.novel => session.sourceNovelId != null,
                  })
              .toList();
          return RefreshIndicator(
              onRefresh: refresh,
              child: CustomScrollView(
                key: const PageStorageKey('workspace-conversations'),
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, 8),
                    sliver: SliverList.list(children: [
                      if (resume != null && !_resumeDismissed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: MuseSpacing.s8),
                          child: MuseSurfaceBox(
                            child: Material(
                              type: MaterialType.transparency,
                              child: ListTile(
                                minTileHeight: 56,
                                leading: Icon(Icons.edit_note_outlined, color: palette.ink2),
                                title: Text(
                                  '上次写到：《${resume.novelName} · ${resume.chapterTitle}》',
                                  style: MuseTypography.body.copyWith(color: palette.ink),
                                ),
                                onTap: _opening
                                    ? null
                                    : () => _open(() => Navigator.of(context)
                                        .push<void>(MaterialPageRoute(
                                          builder: (_) => WritingWorkbenchPage(
                                            api: widget.api,
                                            novelId: resume.novelId,
                                            novelName: resume.novelName,
                                            initialChapterId: resume.chapterId,
                                          ),
                                        ))),
                                trailing: IconButton(
                                  tooltip: '关闭续接提示',
                                  constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                                  onPressed: () => setState(() => _resumeDismissed = true),
                                  icon: Icon(Icons.close, size: 18, color: palette.ink2),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (showFilter) ...[
                        MuseSegmentedPill<_SessionFilter>(
                          segments: const {
                            _SessionFilter.all: '全部',
                            _SessionFilter.independent: '独立对话',
                            _SessionFilter.novel: '作品存档',
                          },
                          value: _filter,
                          onChanged: (value) => setState(() => _filter = value),
                        ),
                      ],
                      if (sessions.isEmpty)
                        if (_filter == _SessionFilter.all &&
                            !_checklistDismissed &&
                            checklist != null &&
                            checklist.shouldShow)
                          ColdStartChecklistCard(
                            status: checklist,
                            onConfigureModel: _opening ? null : _configureModel,
                            onAddMaterial: _opening ? null : _addMaterial,
                            onStartConversation: _opening
                                ? null
                                : checklist.hasCharacterOrNovel
                                    ? () => _startConversation(data.novels)
                                    : _addMaterial,
                            onDismiss: () => setState(() => _checklistDismissed = true),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 28),
                            child: Text(
                              '这里还没有对话。',
                              textAlign: TextAlign.center,
                              style: MuseTypography.body.copyWith(color: palette.ink2),
                            ),
                          ),
                    ]),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: horizontal),
                    sliver: SliverList.separated(
                      itemCount: sessions.length,
                      separatorBuilder: (_, __) => Divider(
                        height: 1,
                        thickness: 0.5,
                        indent: 54,
                        color: palette.hairline,
                      ),
                      itemBuilder: (context, index) {
                        final session = sessions[index];
                        final novelId = session.sourceNovelId;
                        return Material(
                          type: MaterialType.transparency,
                          child: InkWell(
                            key: ValueKey('workspace-session-${session.id}'),
                            borderRadius: MuseRadii.cardBorder,
                            highlightColor: palette.surfaceHover,
                            splashFactory: NoSplash.splashFactory,
                            onTap: _opening
                                ? null
                                : () => _open(() => widget.navigation.openChat(
                                      context,
                                      session.id,
                                      session.memberIds,
                                      novelId: novelId,
                                      novelName: session.sourceNovelName,
                                    )),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 72),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                child: Row(
                                  children: [
                                    if (novelId != null)
                                      SizedBox(
                                        width: 42,
                                        child: Center(
                                          child: SizedBox(
                                            width: 36,
                                            child: MuseBookCover(
                                              novelId: novelId,
                                              title: session.sourceNovelName ?? session.name,
                                              file: _mediaFile(novelCovers[novelId]),
                                              compact: true,
                                            ),
                                          ),
                                        ),
                                      )
                                    else
                                      MuseCharacterAvatar(
                                        cardId: session.memberIds.firstOrNull ?? session.id,
                                        name: session.memberNames.firstOrNull ?? session.name,
                                        size: 42,
                                      ),
                                    const SizedBox(width: MuseSpacing.s12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            session.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: MuseTypography.style(
                                              15,
                                              1.5,
                                              FontWeight.w500,
                                            ).copyWith(color: palette.ink),
                                          ),
                                          Text(
                                            [
                                              session.sourceNovelName ?? session.memberSummary,
                                              if (session.lastMessage case final message?) message,
                                            ].join(' · '),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: MuseTypography.caption.copyWith(color: palette.ink2),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: MuseSpacing.s4),
                                    SizedBox.square(
                                      dimension: 44,
                                      child: sessionManagementMenu(
                                        key: ValueKey('workspace-session-menu-${session.id}'),
                                        enabled: !_opening,
                                        onSelected: (action) async {
                                          try {
                                            await manageSession(
                                              context,
                                              api: widget.api,
                                              id: session.id,
                                              name: session.name,
                                              action: action,
                                            );
                                          } catch (_) {
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                const SnackBar(
                                                  content: Text('对话修改失败，请重试。'),
                                                ),
                                              );
                                            }
                                          }
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
          );
        },
      ),
    );
  }
}

class _WorkspaceRoute<T> extends MaterialPageRoute<T> {
  final Duration _duration;

  _WorkspaceRoute({
    required BuildContext context,
    required super.builder,
    super.settings,
  }) : _duration = MuseMotion.resolve(context, MuseMotion.route);

  @override
  Duration get transitionDuration => _duration;

  @override
  Duration get reverseTransitionDuration => _duration;
}
