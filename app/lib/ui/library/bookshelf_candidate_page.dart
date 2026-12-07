import 'dart:async';

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/novel_workspace.dart';
import '../../application/workspace_queries.dart';
import '../characters/character_editor_page.dart' show CardImagePicker;
import '../characters/character_library_page.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';
import 'global_workspace_navigation.dart';
import 'library_navigation.dart';
import 'library_widgets.dart';
import 'new_novel_page.dart';
import 'novel_detail_page.dart';

enum CandidateShelfOrder { activity, name }

/// Browsable shelf of works with illustrated or cloth covers.
class BookshelfCandidatePage extends StatefulWidget {
  final ApiClient api;
  final WorkspaceQueries? queries;
  final LibraryNavigation navigation;
  final bool production, active;
  final VoidCallback? onSettings;
  final CardImagePicker? pickCover;

  /// Defaults to the real API. Allows tests to vary projection order without
  /// changing any persisted conversation or the API's own sorting contract.
  final Future<List<GameSessionSummary>> Function()? sessionLoader;
  const BookshelfCandidatePage({
    super.key,
    required this.api,
    required this.navigation,
    this.queries,
    this.sessionLoader,
    this.production = false,
    this.active = true,
    this.onSettings,
    this.pickCover,
  });
  @override
  State<BookshelfCandidatePage> createState() => _BookshelfCandidatePageState();
}

class _BookshelfCandidatePageState extends State<BookshelfCandidatePage> {
  late WorkspaceQueries _fallbackQueries = ApiWorkspaceQueries(widget.api);
  WorkspaceQueries? _queries;
  StreamSubscription<WorkspaceChange>? _changes;
  ShelfSnapshot? _snapshot;
  Future<void>? _inFlight;
  int _loadGeneration = 0;
  int _mediaVersion = 0;
  bool _loadFailed = false;
  bool _pendingReload = false;
  bool _dirty = false;
  final search = TextEditingController();
  bool searching = false, navigating = false;
  CandidateShelfOrder order = CandidateShelfOrder.activity;
  String? navigationError;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindQueries();
  }

  @override
  void didUpdateWidget(BookshelfCandidatePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final apiChanged = oldWidget.api != widget.api;
    if (apiChanged) _fallbackQueries = ApiWorkspaceQueries(widget.api);
    final rebound = _bindQueries(
      force: apiChanged || oldWidget.sessionLoader != widget.sessionLoader,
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
      if (!change.shelf) return;
      if (widget.active) {
        unawaited(refresh());
      } else {
        _dirty = true;
      }
    });
    _snapshot = null;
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
    void invalidateMedia() {
      _loadFailed = false;
      _mediaVersion++;
    }

    if (fromBuildPhase) {
      invalidateMedia();
    } else {
      setState(invalidateMedia);
    }
    return _inFlight = _load(_queries!, ++_loadGeneration);
  }

  Future<void> _load(WorkspaceQueries queries, int generation) async {
    final sessionLoader = widget.sessionLoader;
    try {
      final snapshot = await Future.sync(() => sessionLoader != null
          ? loadShelfSnapshot(widget.api, sessionLoader: sessionLoader)
          : queries.loadShelf());
      if (_canPublish(generation)) setState(() => _snapshot = snapshot);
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

  Future<void> navigate(Future<void> Function() action) async {
    if (navigating) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      navigating = true;
      navigationError = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => navigationError = '暂时无法打开作品，请刷新后重试。');
    } finally {
      if (mounted) {
        setState(() => navigating = false);
        await refresh();
      }
    }
  }

  Future<void> create() => navigate(() async {
        final id = await Navigator.push<String>(context,
            MaterialPageRoute(builder: (_) => NewNovelPage(api: widget.api)));
        if (id != null && mounted) {
          setState(() {
            search.clear();
            searching = false;
            order = CandidateShelfOrder.activity;
          });
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('已创建作品')));
        }
      });

  Future<void> openDetail(NovelSummary book, ResolvedNovelCover? cover) =>
      navigate(() async {
        final id = book.id;
        GlobalWorkspaceScope.maybeOf(context)?.controller?.selectNovel(id);
        await Navigator.push<bool>(
          context,
          _NovelCoverRoute(
            duration: MuseMotion.resolve(context, MuseMotion.route),
            builder: (_) => NovelDetailPage(
              api: widget.api,
              novelId: id,
              initialTitle: book.name,
              initialCoverPath: book.cover,
              initialCover: cover,
              pickCover: widget.pickCover,
              navigation: widget.navigation,
            ),
          ),
        );
      });

  void closeSearch() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      searching = false;
      search.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final width = MediaQuery.sizeOf(context).width;
    final side = MuseSpacing.pageHorizontal(width);
    const actionConstraints = BoxConstraints(minWidth: 44, minHeight: 44);
    return PopScope(
      canPop: !searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && searching) closeSearch();
      },
      child: Scaffold(
        backgroundColor: palette.canvas,
        floatingActionButton: null,
        drawer: widget.production && widget.onSettings == null
            ? GlobalWorkspaceDrawer(api: widget.api, inBookshelf: true)
            : null,
        appBar: AppBar(
          centerTitle: false,
          backgroundColor: palette.canvas,
          foregroundColor: palette.ink,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          automaticallyImplyLeading:
              widget.production && widget.onSettings == null,
          leading: widget.production && widget.onSettings == null
              ? Builder(
                  builder: (context) => IconButton(
                    tooltip: '全局导航',
                    constraints: actionConstraints,
                    icon: Icon(Icons.menu,
                        size: 21,
                        color: palette.ink),
                    onPressed: () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      Scaffold.of(context).openDrawer();
                    },
                  ),
                )
              : null,
          title: Text(
            widget.onSettings == null ? '书架' : '作品',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MuseTypography.sectionTitle.copyWith(color: palette.ink),
          ),
          bottom: searching
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(64),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(side, 0, side, MuseSpacing.s8),
                    child: TextField(
                      key: const Key('candidate-search'),
                      controller: search,
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                      style: MuseTypography.body.copyWith(color: palette.ink),
                      decoration: librarySearchDecoration(
                        context,
                        hintText: '搜索作品名称或简介',
                        suffixIcon: IconButton(
                          tooltip: '清除搜索',
                          constraints: actionConstraints,
                          onPressed: () => setState(() => search.clear()),
                          icon: Icon(Icons.clear, size: 18, color: palette.ink2),
                        ),
                      ),
                    ),
                  ),
                )
              : null,
          actions: [
            IconButton(
              tooltip: searching ? '关闭搜索' : '搜索作品',
              constraints: actionConstraints,
              onPressed: navigating
                  ? null
                  : () => searching
                      ? closeSearch()
                      : setState(() => searching = true),
              icon: Icon(
                searching ? Icons.close : Icons.search,
                size: 20,
                color: palette.ink2,
              ),
            ),
            IconButton(
              key: Key(
                  widget.production ? 'create-novel' : 'candidate-create'),
              tooltip: '新建作品',
              constraints: actionConstraints,
              onPressed: navigating ? null : create,
              icon: Icon(Icons.add,
                  size: 22, color: palette.ink),
            ),
            SizedBox.square(
              dimension: 48,
              child: PopupMenuButton<String>(
                key: const Key('candidate-sort'),
                tooltip: '更多',
                popUpAnimationStyle: duration == Duration.zero
                    ? AnimationStyle.noAnimation
                    : null,
                icon: Icon(Icons.more_horiz,
                    size: 20,
                    color: palette.ink2),
                onSelected: (value) {
                  if (value == 'sort-activity') {
                    setState(() => order = CandidateShelfOrder.activity);
                  } else if (value == 'sort-name') {
                    setState(() => order = CandidateShelfOrder.name);
                  } else if (value == 'characters') {
                    navigate(() => Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                CharacterLibraryPage(api: widget.api),
                          ),
                        ));
                  } else if (value == 'conversations') {
                    navigate(
                        () => widget.navigation.openConversations(context));
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'sort-activity',
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '最近活动',
                            style: TextStyle(
                              fontWeight: order == CandidateShelfOrder.activity
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (order == CandidateShelfOrder.activity)
                          Icon(Icons.check,
                              size: 16,
                              color: palette.ink),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'sort-name',
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '按名称',
                            style: TextStyle(
                              fontWeight: order == CandidateShelfOrder.name
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (order == CandidateShelfOrder.name)
                          Icon(Icons.check,
                              size: 16,
                              color: palette.ink),
                      ],
                    ),
                  ),
                  if (widget.production && widget.onSettings == null) ...[
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                        value: 'characters', child: Text('角色库')),
                    const PopupMenuItem(
                        value: 'conversations', child: Text('全部对话')),
                  ],
                ],
              ),
            ),
            if (widget.onSettings != null)
              IconButton(
                  tooltip: '设置',
                  constraints: actionConstraints,
                  onPressed: widget.onSettings,
                  icon: const Icon(Icons.settings_outlined)),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          top: false,
          child: RefreshIndicator(
            onRefresh: refresh,
            child: Builder(
              builder: (context) {
                final shelf = _snapshot;
                final books = shelf?.visible(
                      query: search.text,
                      order: switch (order) {
                        CandidateShelfOrder.activity => ShelfSortOrder.activity,
                        CandidateShelfOrder.name => ShelfSortOrder.name,
                      },
                    ) ??
                    const <NovelSummary>[];
                final columns = width > 560 ? 3 : 2;
                const columnGap = MuseSpacing.s12;
                final scaler = MediaQuery.textScalerOf(context);
                final titleHeight = (scaler.scale(14) * 2 * 1.4).ceilToDouble();
                final metaHeight = (scaler.scale(12) * 1.45).ceilToDouble();
                return CustomScrollView(
                  key: const Key('candidate-shelf-scroll'),
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    if (_loadFailed)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: LibraryMessage(
                          icon: Icons.error_outline,
                          title: '书架读取失败',
                          message: '本地资料未能读取，请重试。',
                          action: OutlinedButton(
                            onPressed: refresh,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(44, 44),
                              visualDensity: VisualDensity.standard,
                              animationDuration: duration,
                              side: BorderSide.none,
                              backgroundColor: palette.surface,
                            ),
                            child: const Text('重新读取'),
                          ),
                        ),
                      )
                    else if (shelf == null)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            value: duration == Duration.zero ? 0.75 : null,
                          ),
                        ),
                      )
                    else ...[
                      if (navigationError != null)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(side, 12, side, 0),
                            child: MuseInlineStatusBanner(
                              tone: MuseStatusTone.danger,
                              message: navigationError!,
                            ),
                          ),
                        ),
                      if (books.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: LibraryMessage(
                            title: shelf.novels.isEmpty
                                ? '还没有作品'
                                : '没有找到相关作品',
                            message: shelf.novels.isEmpty
                                ? '点击右上角或下方按钮新建第一部作品。'
                                : '换个关键词试试，或清除搜索。',
                            action: FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(44, 44),
                                visualDensity: VisualDensity.standard,
                                animationDuration: duration,
                              ),
                              onPressed: navigating
                                  ? null
                                  : shelf.novels.isEmpty
                                      ? create
                                      : closeSearch,
                              child: Text(
                                  shelf.novels.isEmpty ? '新建作品' : '清除搜索'),
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(side, 16, side, 28),
                          sliver: SliverLayoutBuilder(
                            builder: (context, constraints) {
                              final tileWidth = (constraints.crossAxisExtent -
                                      columnGap * (columns - 1)) /
                                  columns;
                              return SliverGrid(
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columns,
                                  crossAxisSpacing: columnGap,
                                  mainAxisSpacing: MuseSpacing.s16,
                                  mainAxisExtent: tileWidth * 4 / 3 +
                                      MuseSpacing.s8 + titleHeight + 2 + metaHeight,
                                ),
                                delegate: SliverChildBuilderDelegate(
                                  (context, index) {
                                    final book = books[index];
                                    final bookId = book.id;
                                    final sessionCount = shelf.sessions
                                        .where(
                                            (s) => s.sourceNovelId == bookId)
                                        .length;
                                    return _BookTile(
                                      key: Key(
                                          '${widget.production ? 'novel' : 'candidate-book'}-$bookId'),
                                      api: widget.api,
                                      book: book,
                                      sessionCount: sessionCount,
                                      titleHeight: titleHeight,
                                      metaHeight: metaHeight,
                                      mediaVersion: _mediaVersion,
                                      onTap: navigating
                                          ? null
                                          : (cover) => openDetail(book, cover),
                                    );
                                  },
                                  childCount: books.length,
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    search.dispose();
    super.dispose();
  }
}

class _NovelCoverRoute extends MaterialPageRoute<bool> {
  final Duration duration;

  _NovelCoverRoute({required super.builder, required this.duration})
      : super(allowSnapshotting: false);

  @override
  Duration get transitionDuration => duration;

  @override
  Duration get reverseTransitionDuration => duration;
}

class _BookTile extends StatefulWidget {
  final ApiClient api;
  final NovelSummary book;
  final int sessionCount, mediaVersion;
  final double titleHeight, metaHeight;
  final ValueChanged<ResolvedNovelCover?>? onTap;

  const _BookTile({
    super.key,
    required this.api,
    required this.book,
    required this.sessionCount,
    required this.mediaVersion,
    required this.titleHeight,
    required this.metaHeight,
    this.onTap,
  });

  @override
  State<_BookTile> createState() => _BookTileState();
}

class _BookTileState extends State<_BookTile> {
  final _coverKey = GlobalKey<_CandidateBookCoverState>();

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final book = widget.book;
    final onTap = widget.onTap;
    return Semantics(
      button: true,
      label: book.name,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap == null
              ? null
              : () => onTap(_coverKey.currentState?._resolved),
          borderRadius: MuseRadii.cardBorder,
          highlightColor: palette.surfaceHover,
          splashFactory: NoSplash.splashFactory,
          splashColor: Colors.transparent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CandidateBookCover(
                key: _coverKey,
                api: widget.api,
                novelId: book.id,
                title: book.name,
                path: book.cover,
                subtitle: book.recentChapter,
                heroTag: 'novel-cover-${book.id}',
                cacheWidth: MuseBookCover.heroCacheWidthFor(context),
                mediaVersion: widget.mediaVersion,
              ),
              const SizedBox(height: MuseSpacing.s8),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: widget.titleHeight),
                child: Text(
                  book.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MuseTypography.style(14, 1.35, FontWeight.w500)
                      .copyWith(color: palette.ink),
                ),
              ),
              const SizedBox(height: 2),
              SizedBox(
                height: widget.metaHeight,
                child: Text(
                  widget.sessionCount > 0
                      ? '${widget.sessionCount} 个存档'
                      : book.recentChapter ?? '暂无手稿',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MuseTypography.caption.copyWith(color: palette.ink3),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CandidateBookCover extends StatefulWidget {
  final ApiClient api;
  final String novelId, title;
  final String? path, activity, subtitle, heroTag;
  final int? cacheWidth;
  final int mediaVersion;

  const CandidateBookCover({
    super.key,
    required this.api,
    required this.novelId,
    required this.title,
    this.path,
    this.activity,
    this.subtitle,
    this.heroTag,
    this.cacheWidth,
    this.mediaVersion = 0,
  });

  @override
  State<CandidateBookCover> createState() => _CandidateBookCoverState();
}

class _CandidateBookCoverState extends State<CandidateBookCover> {
  late Future<ResolvedNovelCover>? _cover = _resolve();
  ResolvedNovelCover? _resolved;
  int _resolvedRevision = 0;

  Future<ResolvedNovelCover>? _resolve() => (widget.path?.isEmpty ?? true)
      ? null
      : resolveNovelCover(widget.api, widget.path);

  @override
  void initState() {
    super.initState();
    MuseMediaRevisions.changes.addListener(_refreshRevisedCover);
  }

  void _refreshRevisedCover() {
    final file = _resolved?.$1;
    if (file == null) return;
    final revision = MuseMediaRevisions.revisionForPath(file.path);
    if (revision == _resolvedRevision) return;
    _resolvedRevision = revision;
    setState(() {
      // Refresh the stat tag while the detail route still owns the screen,
      // so the return flight can also share the same image cache key.
      _cover = MuseMediaRevisions.resolveVersionTag(file)
          .then((version) => (file, version));
    });
  }

  @override
  void dispose() {
    MuseMediaRevisions.changes.removeListener(_refreshRevisedCover);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CandidateBookCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api ||
        oldWidget.path != widget.path ||
        oldWidget.mediaVersion != widget.mediaVersion) {
      _cover = _resolve();
    }
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
        key: Key('candidate-cover-${widget.novelId}'),
        aspectRatio: 3 / 4,
        child: FutureBuilder<ResolvedNovelCover>(
          key: ValueKey((widget.api, widget.path)),
          future: _cover,
          builder: (context, snapshot) {
            // The destination can use the same provider on its first frame.
            _resolved = snapshot.data;
            final (file, version) = _resolved ?? (null, null);
            _resolvedRevision = file == null
                ? 0
                : MuseMediaRevisions.revisionForPath(file.path);
            return MuseBookCover(
              novelId: widget.novelId,
              title: widget.title,
              subtitle: widget.subtitle ?? widget.activity,
              file: file,
              fileVersion: version,
              heroTag: widget.heroTag,
              cacheWidth: widget.cacheWidth,
            );
          },
        ),
      );
}
