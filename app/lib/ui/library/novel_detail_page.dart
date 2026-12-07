import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/greeting_preview.dart';
import '../../application/novel_workspace.dart';
import '../../models.dart';
import '../characters/character_detail_page.dart';
import '../characters/character_editor_page.dart';
import '../characters/character_library_page.dart';
import '../chat/chat_design.dart';
import '../chat/session_management_menu.dart';
import '../components/muse_components.dart';
import '../muse_theme.dart' show destructiveFilledButtonStyle;
import '../theme/muse_tokens.dart';
import '../worldbooks/managed_source_selection.dart';
import '../worldbooks/worldbook_management_page.dart';
import '../writing/writing_workbench_page.dart';
import 'global_workspace_navigation.dart';
import 'library_navigation.dart';
import 'library_widgets.dart';

/// Cleanly separated Novel workspace hub: provides distinct entry into
/// Writing Workbench vs Game/Director sessions, plus book resources.
class NovelDetailPage extends StatefulWidget {
  final ApiClient api;
  final String novelId;
  final LibraryNavigation navigation;
  final CardImagePicker? pickCover;
  final WorkspaceMode? initialMode;
  final String? initialTitle, initialCoverPath;
  final ResolvedNovelCover? initialCover;
  const NovelDetailPage({
    super.key,
    required this.api,
    required this.novelId,
    required this.navigation,
    this.pickCover,
    this.initialMode,
    this.initialTitle,
    this.initialCoverPath,
    this.initialCover,
  });
  @override
  State<NovelDetailPage> createState() => _NovelDetailPageState();
}

class _NovelDetailPageState extends State<NovelDetailPage> {
  late NovelWorkspaceController controller;
  bool opening = false;
  int coverVersion = 0;
  String? error;

  @override
  void initState() {
    super.initState();
    bindController();
  }

  @override
  void didUpdateWidget(NovelDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api || oldWidget.novelId != widget.novelId) {
      controller.dispose();
      bindController();
    }
  }

  void bindController() {
    controller =
        NovelWorkspaceController(api: widget.api, novelId: widget.novelId);
    controller.load();
    controller.addListener(onWorkspaceChanged);
  }

  void onWorkspaceChanged() => setState(() {});

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> openWritingWorkbench(String novelName,
      {String? chapterId}) async {
    if (opening) return;
    final ctrl = GlobalWorkspaceScope.maybeOf(context)?.controller;
    ctrl?.selectNovel(widget.novelId);
    ctrl?.setMode(WorkspaceMode.writing);
    setState(() => opening = true);
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: '/writing'),
        builder: (_) => WritingWorkbenchPage(
          api: widget.api,
          novelId: widget.novelId,
          novelName: novelName,
          initialChapterId: chapterId,
        ),
      ),
    );
    if (mounted) {
      setState(() => opening = false);
      await refresh();
    }
  }

  Future<void> manageWorldbooks(String novelName) async {
    if (opening) return;
    setState(() => opening = true);
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => WorldbookManagementPage(
          key: ValueKey('novel-worldbooks-${widget.novelId}'),
          api: widget.api,
          scope: WorldbookManagementScope.novel(widget.novelId),
          novelName: novelName,
        ),
      ),
    );
    if (mounted) {
      setState(() => opening = false);
      await refresh();
    }
  }

  Future<void> refresh() => controller.refresh();

  Future<void> open(String id, List<String> members,
      {String? novelName}) async {
    if (opening) return;
    GlobalWorkspaceScope.maybeOf(context)
        ?.controller
        ?.setMode(WorkspaceMode.game);
    setState(() {
      opening = true;
      error = null;
    });
    try {
      await widget.navigation.openChat(
        context,
        id,
        members,
        novelId: widget.novelId,
        novelName: novelName,
      );
    } catch (_) {
      if (mounted) setState(() => error = '暂时无法打开对话。会话与恢复资料已保留，请重试。');
    } finally {
      if (mounted) {
        setState(() => opening = false);
        await refresh();
      }
    }
  }

  Future<void> createSession(
      List<NovelCardRef> cards, bool group, String strategy) async {
    if (opening) return;
    final owner = controller;
    final created = await showDialog<
        ({String sessionId, List<String> memberIds, String mode})>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _NewSessionDialog(
        api: owner.api,
        controller: owner,
        cards: cards,
        group: group,
        initialSpeakerStrategy: strategy,
      ),
    );
    if (!mounted || controller != owner || created == null) return;
    await refresh();
    if (mounted && controller == owner) {
      await open(created.sessionId, created.memberIds);
    }
  }

  Future<void> manageCharacters() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            CharacterLibraryPage(api: widget.api, novelId: widget.novelId),
      ),
    );
    if (mounted) await refresh();
  }

  Future<void> inspectCharacter(String id) async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) =>
            CharacterDetailPage(api: widget.api, cardId: id, allowAdd: false),
      ),
    );
    if (mounted) await refresh();
  }

  Future<void> createCharacter() async {
    await Navigator.push<String>(
      context,
      MaterialPageRoute<String>(
        builder: (_) =>
            CharacterEditorPage(api: widget.api, novelId: widget.novelId),
      ),
    );
    if (mounted) await refresh();
  }

  Future<void> manageNovel(String action, NovelSummary novel) async {
    if (opening) return;
    final owner = controller;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    setState(() => opening = true);
    try {
      switch (action) {
        case 'edit':
          final changes = await showDialog<_NovelChanges>(
            context: context,
            builder: (_) => _EditNovelDialog(novel: novel),
          );
          if (!mounted || controller != owner || changes == null) return;
          await owner.updateMetadata(
            name: changes.name,
            description: changes.description,
            dataPatch: {
              'mode': changes.mode,
              'speakerStrategy':
                  changes.mode == 'group' ? changes.speakerStrategy : 'manual',
            },
          );
        case 'cover':
          final image = await (widget.pickCover ?? pickCardImage)();
          if (!mounted || controller != owner || image == null) return;
          final path = await owner.updateCover(image.bytes, image.ext);
          final file = await owner.coverFile(path);
          if (file != null) {
            MuseMediaRevisions.bumpPath(file.path);
            await FileImage(file).evict();
          }
          if (mounted && controller == owner) setState(() => coverVersion++);
        case 'delete':
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              scrollable: true,
              title: const Text('删除作品？'),
              content: const Text('这部作品及其私有角色、私有世界书和会话将被删除。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  key: const Key('confirm-delete-novel'),
                  style: destructiveFilledButtonStyle(),
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('确认删除'),
                ),
              ],
            ),
          );
          if (!mounted || controller != owner || confirmed != true) return;
          await owner.deleteNovel();
          if (mounted && controller == owner) Navigator.pop(context, true);
          return;
      }
    } catch (e) {
      if (mounted) {
        final task = switch (action) {
          'edit' => '保存作品信息',
          'cover' => '更换封面',
          _ => '删除作品',
        };
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('无法$task：$e')));
      }
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  Future<void> manageConversation(String action, Conversation session) async {
    if (opening) return;
    setState(() {
      opening = true;
      error = null;
    });
    try {
      final changed = await manageSession(
        context,
        api: widget.api,
        action: action,
        id: session.id,
        name: session.name,
      );
      if (mounted && changed) await refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('无法操作会话：$e')));
      }
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final horizontal = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final isGameEntry = widget.initialMode == WorkspaceMode.game;
    final snapshot = controller.snapshot;
    final novel = snapshot?.novel;
    final scope = GlobalWorkspaceScope.maybeOf(context);
    final awaitingIdentity = controller.loading && snapshot == null;
    final novelName = novel?.name ?? (awaitingIdentity ? widget.initialTitle : null);
    final coverPath = novel == null ? widget.initialCoverPath : novel.cover;
    final description = novel?.description.trim();
    final initialCover = coverVersion == 0 && coverPath == widget.initialCoverPath
        ? widget.initialCover
        : null;
    final sections = snapshot == null || novel == null || controller.loadError != null
        ? const <Widget>[]
        : _buildSections(context, snapshot, novel, isGameEntry);
    final progressValue = duration == Duration.zero ? 0.75 : null;

    return PopScope<bool>(
      canPop: !opening,
      child: Scaffold(
        backgroundColor: palette.canvas,
        drawer: isGameEntry && scope != null && !scope.usesTabs
            ? GlobalWorkspaceDrawer(
                api: widget.api,
                inGame: true,
                activeNovelId: widget.novelId,
              )
            : null,
        appBar: AppBar(
          backgroundColor: palette.canvas,
          foregroundColor: palette.ink,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          leading: isGameEntry && scope != null && !scope.usesTabs
              ? Builder(
                  builder: (context) => IconButton(
                    tooltip: '全局导航',
                    icon: const Icon(Icons.menu, size: 21),
                    onPressed: () => Scaffold.of(context).openDrawer(),
                  ),
                )
              : const BackButton(),
          title: Text(
            isGameEntry ? '游戏会话' : '作品',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MuseTypography.cardTitle.copyWith(color: palette.ink),
          ),
          actions: [
            SizedBox.square(
              dimension: 48,
              child: PopupMenuButton<String>(
                key: const Key('novel-more-menu'),
                tooltip: '作品管理',
                popUpAnimationStyle: duration == Duration.zero
                    ? AnimationStyle.noAnimation
                    : null,
                icon: Icon(Icons.more_horiz, size: 20, color: palette.ink2),
                enabled: !opening &&
                    !controller.busy &&
                    novel != null &&
                    !controller.loading &&
                    controller.loadError == null,
                onSelected: (action) {
                  if (novel != null) manageNovel(action, novel);
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('编辑作品信息')),
                  const PopupMenuItem(value: 'cover', child: Text('更换封面')),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(
                      '删除作品',
                      style: MuseTypography.label.copyWith(color: palette.danger.fg),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Stack(
            children: [
              RefreshIndicator(
                onRefresh: refresh,
                child: ListView(
                  padding: EdgeInsets.zero,
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (novelName != null)
                      _NovelIdentityHeader(
                        api: widget.api,
                        novelId: widget.novelId,
                        novelName: novelName,
                        coverPath: coverPath,
                        coverVersion: coverVersion,
                        initialCover: initialCover,
                        description: description,
                        metadata: snapshot == null
                            ? null
                            : '${snapshot.sessions.length} 个会话 · '
                                '${snapshot.visibleCards.length} 位角色 · '
                                '${snapshot.worldbooks.length} 部世界书',
                      ),
                    if (awaitingIdentity)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 96),
                        child: Center(
                          child: CircularProgressIndicator(
                            value: progressValue,
                            strokeWidth: 2,
                          ),
                        ),
                      )
                    else if (controller.loadError != null)
                      LibraryMessage(
                        icon: Icons.error_outline,
                        title: '作品读取失败',
                        message: '本地资料未能读取，请重试。',
                        action: OutlinedButton(
                          onPressed: refresh,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(44, 44),
                            visualDensity: VisualDensity.standard,
                            animationDuration: duration,
                          ),
                          child: const Text('重新读取'),
                        ),
                      )
                    else if (novel == null)
                      const LibraryMessage(
                        title: '没有找到这部作品',
                        message: '它可能已被移除，请返回书架刷新。',
                      )
                    else ...[
                      for (final section in sections)
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: horizontal),
                          child: section,
                        ),
                      const SizedBox(height: 32),
                    ],
                  ],
                ),
              ),
              if (opening)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    value: progressValue,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildSections(
    BuildContext context,
    NovelWorkspaceSnapshot snapshot,
    NovelSummary novel,
    bool isGameEntry,
  ) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final novelName = novel.name;
    final sessions = snapshot.sessions;
    final chapters = snapshot.chapters;
    final cards = snapshot.visibleCards;
    final isGroup = novel.mode == 'group';
    final strategy = normalizeSpeakerStrategy(novel.speakerStrategy);
    final latestSession = snapshot.latestSession;
    final sectionActionStyle = TextButton.styleFrom(
      minimumSize: const Size(44, 44),
      padding: const EdgeInsets.symmetric(horizontal: MuseSpacing.s8),
      foregroundColor: palette.ink,
      disabledForegroundColor: palette.ink3,
      textStyle: MuseTypography.label,
      animationDuration: duration,
      visualDensity: VisualDensity.standard,
    );

    return [
      if (error != null) ...[
        MuseInlineStatusBanner(
          tone: MuseStatusTone.danger,
          message: error!,
        ),
        const SizedBox(height: MuseSpacing.s12),
      ],
      if (isGameEntry)
        FilledButton.icon(
          key: const Key('create-novel-session'),
          onPressed: opening || cards.isEmpty
              ? null
              : () => createSession(cards, isGroup, strategy),
          style: FilledButton.styleFrom(
            minimumSize: const Size(44, 44),
            visualDensity: VisualDensity.standard,
            backgroundColor: palette.ink,
            foregroundColor: palette.canvas,
            animationDuration: duration,
          ),
          icon: const Icon(Icons.play_arrow_rounded, size: 20),
          label: Padding(
            padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
            child: Text(cards.isEmpty ? '需先添加角色' : '开始新游玩会话'),
          ),
        )
      else ...[
        Row(
          children: [
            Expanded(
              child: _WorkspaceEntryCard(
                key: const Key('novel-open-writing'),
                icon: Icons.edit_outlined,
                title: '进入写作台',
                subtitle: chapters.isNotEmpty
                    ? '${chapters.length} 章正文'
                    : '正文与写作助手',
                primary: true,
                onTap: opening ? null : () => openWritingWorkbench(novelName),
              ),
            ),
            if (latestSession != null && latestSession.memberIds.isNotEmpty) ...[
              const SizedBox(width: MuseSpacing.s8),
              Expanded(
                child: _WorkspaceEntryCard(
                  key: const Key('novel-resume-game'),
                  icon: Icons.play_arrow_rounded,
                  title: '继续最近游戏',
                  subtitle: latestSession.name.isEmpty
                      ? '未命名会话'
                      : latestSession.name,
                  primary: false,
                  onTap: opening
                      ? null
                      : () => open(
                            latestSession.id,
                            latestSession.memberIds,
                            novelName: novelName,
                          ),
                ),
              ),
            ],
          ],
        ),
        const LibrarySection('手稿章节'),
        MuseSectionGroup(
          dividerIndent: 52,
          children: [
            if (chapters.isEmpty) const MuseListTileRow(title: '暂无手稿章节'),
            for (final chapter in chapters)
              MuseListTileRow(
                leading: Icon(Icons.description_outlined, color: palette.ink2),
                title: chapter.title,
                onTap: opening
                    ? null
                    : () => openWritingWorkbench(novelName, chapterId: chapter.id),
              ),
          ],
        ),
      ],
      LibrarySection(
        '演绎存档 · ${sessions.length}',
        action: isGameEntry
            ? null
            : TextButton.icon(
                key: const Key('create-novel-session'),
                onPressed: opening || cards.isEmpty
                    ? null
                    : () => createSession(cards, isGroup, strategy),
                style: sectionActionStyle,
                icon: const Icon(Icons.add, size: 16),
                label: Text(cards.isEmpty ? '需先添加角色' : '新建会话'),
              ),
      ),
      if (sessions.isEmpty)
        MuseSurfaceBox(
          padding: const EdgeInsets.all(MuseSpacing.s16),
          child: Text(
            cards.isEmpty
                ? '先在下方添加角色，即可新建游戏会话。'
                : '暂无会话，点击右上角「+ 新建会话」开启互动演绎。',
            style: MuseTypography.label.copyWith(color: palette.ink3, height: 1.5),
          ),
        )
      else
        MuseSectionGroup(
          dividerIndent: 66,
          children: [
            for (final session in sessions)
              _TavernSessionCard(
                key: Key('session-${session.id}'),
                session: session,
                summary: snapshot.sessionSummaries[session.id],
                names: snapshot.cardNames,
                enabled: !opening && session.memberIds.isNotEmpty,
                onTap: () => open(session.id, session.memberIds, novelName: novelName),
                trailing: SizedBox.square(
                  dimension: 44,
                  child: sessionManagementMenu(
                    key: Key('session-menu-${session.id}'),
                    enabled: !opening,
                    onSelected: (action) => manageConversation(action, session),
                  ),
                ),
              ),
          ],
        ),
      LibrarySection(
        '本书角色',
        action: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              key: const Key('manage-novel-characters'),
              onPressed: opening ? null : manageCharacters,
              style: sectionActionStyle,
              child: const Text('添加'),
            ),
            TextButton(
              key: const Key('create-novel-character'),
              onPressed: opening ? null : createCharacter,
              style: sectionActionStyle,
              child: const Text('新建'),
            ),
          ],
        ),
      ),
      if (cards.isEmpty)
        MuseSurfaceBox(
          padding: const EdgeInsets.all(MuseSpacing.s16),
          child: Text(
            '暂无关联角色，可从角色库添加或新建私有角色。',
            style: MuseTypography.label.copyWith(color: palette.ink3),
          ),
        )
      else
        MuseSectionGroup(
          dividerIndent: 64,
          children: [
            for (final card in cards)
              MuseListTileRow(
                title: card.name,
                leading: ChatAvatar(card.name, cardId: card.id, size: 36),
                showChevron: true,
                onTap: opening ? null : () => inspectCharacter(card.id),
              ),
          ],
        ),
      const LibrarySection('本书世界书'),
      MuseSectionGroup(
        children: [
          MuseListTileRow(
            key: const Key('manage-novel-worldbooks'),
            leading: Icon(Icons.public, color: palette.ink2),
            title: '本作品世界书',
            subtitle: '${snapshot.worldbooks.length} 部',
            showChevron: true,
            onTap: opening ? null : () => manageWorldbooks(novelName),
          ),
        ],
      ),
    ];
  }
}

class _NovelIdentityHeader extends StatefulWidget {
  final ApiClient api;
  final String novelId, novelName;
  final String? coverPath, metadata, description;
  final int coverVersion;
  final ResolvedNovelCover? initialCover;

  const _NovelIdentityHeader({
    required this.api,
    required this.novelId,
    required this.novelName,
    required this.coverPath,
    required this.coverVersion,
    this.initialCover,
    this.metadata,
    this.description,
  });

  @override
  State<_NovelIdentityHeader> createState() => _NovelIdentityHeaderState();
}

class _NovelIdentityHeaderState extends State<_NovelIdentityHeader> {
  late Future<ResolvedNovelCover>? _cover = _resolve();

  Future<ResolvedNovelCover>? _resolve() => (widget.coverPath?.isEmpty ?? true)
      ? null
      : resolveNovelCover(widget.api, widget.coverPath);

  @override
  void didUpdateWidget(covariant _NovelIdentityHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api ||
        oldWidget.coverPath != widget.coverPath ||
        oldWidget.coverVersion != widget.coverVersion) {
      _cover = _resolve();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final horizontal = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    return FutureBuilder<ResolvedNovelCover>(
      key: ValueKey((widget.api, widget.coverPath)),
      future: _cover,
      initialData: widget.initialCover,
      builder: (context, snapshot) {
        final (file, version) = snapshot.data ?? (null, null);
        final metadata = widget.metadata;
        final description = widget.description;
        return Stack(
          children: [
            Positioned.fill(
              child: MuseCoverBackdrop(
                file: file,
                fileVersion: version,
                tintColor: MuseBookCover.clothAccentColorFor(widget.novelId),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, 20),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NovelCover(
                    api: widget.api,
                    novelId: widget.novelId,
                    title: widget.novelName,
                    path: widget.coverPath,
                    preResolvedFile: file,
                    preResolvedVersion: version ?? 'missing',
                    heroTag: 'novel-cover-${widget.novelId}',
                    cacheWidth: MuseBookCover.heroCacheWidthFor(context),
                    mediaVersion: widget.coverVersion,
                    width: 84,
                    height: 112,
                  ),
                  const SizedBox(width: MuseSpacing.s16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.novelName,
                          style: MuseTypography.sectionTitle.copyWith(color: palette.ink),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (metadata != null) ...[
                          const SizedBox(height: MuseSpacing.s4),
                          Text(
                            metadata,
                            style: MuseTypography.caption.copyWith(color: palette.ink3),
                          ),
                        ],
                        if (description != null && description.isNotEmpty) ...[
                          const SizedBox(height: MuseSpacing.s8),
                          Text(
                            description,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: MuseTypography.label.copyWith(color: palette.ink2, height: 1.5),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _WorkspaceEntryCard extends StatelessWidget {
  final IconData icon;
  final String title, subtitle;
  final bool primary;
  final VoidCallback? onTap;

  const _WorkspaceEntryCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.primary,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final isPrimary = primary && onTap != null;
    final ink = isPrimary ? palette.canvas : palette.ink;
    final muted = isPrimary ? palette.canvas : palette.ink3;
    return MuseSurfaceBox(
      color: isPrimary ? palette.ink : palette.surface,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: MuseRadii.cardBorder,
          highlightColor: isPrimary
              ? palette.surfaceHover.withValues(alpha: 0.20)
              : palette.surfaceHover,
          splashColor: Colors.transparent,
          splashFactory: NoSplash.splashFactory,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 44, minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.all(MuseSpacing.s12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 20, color: muted),
                  const SizedBox(height: MuseSpacing.s8),
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MuseTypography.style(14, 1.35, FontWeight.w600)
                        .copyWith(color: onTap == null ? muted : ink),
                  ),
                  const SizedBox(height: MuseSpacing.s4),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MuseTypography.caption.copyWith(color: muted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TavernSessionCard extends StatelessWidget {
  final Conversation session;
  final GameSessionSummary? summary;
  final Map<String, String> names;
  final bool enabled;
  final VoidCallback onTap;
  final Widget trailing;

  const _TavernSessionCard({
    super.key,
    required this.session,
    required this.summary,
    required this.names,
    required this.enabled,
    required this.onTap,
    required this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final leadId = session.memberIds.firstOrNull ?? session.id;
    final leadName = names[leadId] ?? (session.name.isNotEmpty ? session.name : '角');
    final cast = session.memberIds.isEmpty
        ? '暂无成员'
        : session.memberIds.map((id) => names[id] ?? '角色').join('、');
    final preview = (summary?.lastMessage ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: enabled ? onTap : null,
        highlightColor: palette.surfaceHover,
        splashColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
          child: Row(
            children: [
              ChatAvatar(leadName, cardId: leadId, size: 42),
              const SizedBox(width: MuseSpacing.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            session.name.isEmpty ? '未命名会话' : session.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MuseTypography.style(15, 1.4, FontWeight.w500)
                                .copyWith(color: enabled ? palette.ink : palette.ink3),
                          ),
                        ),
                        const SizedBox(width: MuseSpacing.s8),
                        Text(
                          session.mode == 'group' ? '群聊' : '单聊',
                          style: MuseTypography.caption.copyWith(color: palette.ink3),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    if (preview.isEmpty)
                      Text(
                        cast,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MuseTypography.caption.copyWith(color: palette.ink3),
                      )
                    else
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              cast,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MuseTypography.caption
                                  .copyWith(color: palette.ink3),
                            ),
                          ),
                          Text(
                            ' · ',
                            style: MuseTypography.caption
                                .copyWith(color: palette.ink3),
                          ),
                          Flexible(
                            flex: 2,
                            child: Text(
                              preview,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MuseTypography.caption
                                  .copyWith(color: palette.ink2),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              trailing,
            ],
          ),
        ),
      ),
    );
  }
}

typedef _NovelChanges = ({
  String name,
  String description,
  String mode,
  String speakerStrategy,
});

class _EditNovelDialog extends StatefulWidget {
  final NovelSummary novel;

  const _EditNovelDialog({required this.novel});

  @override
  State<_EditNovelDialog> createState() => _EditNovelDialogState();
}

class _EditNovelDialogState extends State<_EditNovelDialog> {
  final form = GlobalKey<FormState>();
  late final name =
      TextEditingController(text: widget.novel.name);
  late final description =
      TextEditingController(text: widget.novel.description);
  late String mode = widget.novel.mode == 'single' ? 'single' : 'group';
  late String speakerStrategy =
      normalizeSpeakerStrategy(widget.novel.speakerStrategy);

  void submit() {
    if (form.currentState!.validate()) {
      Navigator.pop(context, (
        name: name.text.trim(),
        description: description.text.trim(),
        mode: mode,
        speakerStrategy: speakerStrategy,
      ));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: const Text('编辑作品信息'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: const Key('novel-edit-name'),
                controller: name,
                decoration: const InputDecoration(labelText: '作品名称'),
                validator: (value) =>
                    value == null || value.trim().isEmpty ? '请填写作品名称' : null,
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('novel-edit-description'),
                controller: description,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(labelText: '作品简介'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const Key('novel-edit-speaker-strategy'),
                initialValue: speakerStrategy,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '默认群聊发言策略'),
                items: novelSpeakerStrategyItems(),
                onChanged: (value) => setState(() {
                  mode = 'group';
                  speakerStrategy = value ?? speakerStrategy;
                }),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(onPressed: submit, child: const Text('保存')),
        ],
      );

  @override
  void dispose() {
    name.dispose();
    description.dispose();
    super.dispose();
  }
}

class _NewSessionDialog extends StatefulWidget {
  final ApiClient api;
  final NovelWorkspaceController controller;
  final List<NovelCardRef> cards;
  final bool group;
  final String initialSpeakerStrategy;
  const _NewSessionDialog({
    required this.api,
    required this.controller,
    required this.cards,
    required this.group,
    this.initialSpeakerStrategy = 'manual',
  });
  @override
  State<_NewSessionDialog> createState() => _NewSessionDialogState();
}

class _NewSessionDialogState extends State<_NewSessionDialog> {
  final name = TextEditingController();
  late String speakerStrategy =
      normalizeSpeakerStrategy(widget.initialSpeakerStrategy);
  late final selected = <String>{widget.cards.first.id};
  late Future<GreetingPreview> opening =
      GreetingPreview.load(widget.api, selected.first);
  ({String sessionId, List<String> memberIds, String mode})? created;
  bool saving = false;
  final managedSelections = <String, String?>{};
  final copiedBooks = <String>{};
  String? error;

  Future<void> save() async {
    if (saving || selected.isEmpty) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final preview = await opening;
      for (final id in selected) {
        final sourceId = await widget.controller.managedWorldbookSourceId(id);
        if (!mounted) return;
        if (sourceId == null || managedSelections.containsKey(id)) continue;
        final choice = await showDialog<({String id, bool copied})>(
          context: context,
          barrierDismissible: false,
          builder: (_) => ManagedSourceSelection(
            api: widget.api,
            novelId: widget.controller.novelId,
            sourceId: sourceId,
            cardName: widget.cards.firstWhere((card) => card.id == id).name,
          ),
        );
        if (!mounted) return;
        if (choice == null) {
          setState(() {
            saving = false;
            error =
                copiedBooks.isEmpty ? '来源选择已取消，会话尚未创建。' : '副本已创建，但会话尚未创建/关联。';
          });
          return;
        }
        managedSelections[id] = choice.id;
        if (choice.copied) copiedBooks.add(choice.id);
      }
      created ??= await widget.controller.createSession(
        memberIds: selected.toList(),
        mode: '',
        speakerStrategy:
            (widget.group || selected.length > 1) ? speakerStrategy : 'manual',
        managedBookSelections: {
          for (final id in selected)
            if (managedSelections.containsKey(id)) id: managedSelections[id],
        },
        openingCardId: selected.first,
        selectedOpening: preview.selected,
        name: name.text.trim().isEmpty ? '新会话' : name.text.trim(),
      );
      if (!mounted) return;
      setState(() => saving = false);
      Navigator.pop(context, created);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = copiedBooks.isEmpty ? '会话未能创建，请重试。' : '副本已创建，但会话尚未创建/关联。请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !saving,
        child: AlertDialog(
          scrollable: true,
          title: const Text('新建游戏会话'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: name,
              enabled: !saving,
              decoration: const InputDecoration(labelText: '会话名称（选填）'),
            ),
            if (widget.group || selected.length > 1) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const Key('session-create-speaker-strategy'),
                initialValue: speakerStrategy,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '发言策略'),
                items: novelSpeakerStrategyItems(),
                onChanged: saving
                    ? null
                    : (value) => setState(
                        () => speakerStrategy = value ?? speakerStrategy),
              ),
            ],
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                widget.group ? '选择角色（可多选）' : '选择角色',
                style: TextStyle(
                    fontSize: 12.5,
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
            for (final card in widget.cards)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(card.name),
                value: selected.contains(card.id),
                onChanged: saving
                    ? null
                    : (v) => setState(() {
                          final previous = selected.firstOrNull;
                          if (v == true) {
                            if (!widget.group) selected.clear();
                            selected.add(card.id);
                          } else {
                            selected.remove(card.id);
                          }
                          if (selected.isNotEmpty &&
                              previous != selected.first) {
                            opening = GreetingPreview.load(
                                widget.api, selected.first);
                          }
                        }),
              ),
            if (selected.isNotEmpty)
              FutureBuilder<GreetingPreview>(
                future: opening,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Text('开场读取失败，请重新选择角色。');
                  }
                  if (!snapshot.hasData) {
                    return const LinearProgressIndicator(minHeight: 2);
                  }
                  final preview = snapshot.data!;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('开场 · ${preview.name}',
                          style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant)),
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 160),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            preview.selected.text.isEmpty
                                ? '该角色暂无开场白。'
                                : preview.selected.text,
                            style:
                                const TextStyle(fontSize: 13.5, height: 1.65),
                          ),
                        ),
                      ),
                      if (preview.showSwitcher)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              tooltip: '上一个开场',
                              onPressed: saving
                                  ? null
                                  : () => setState(() => preview.switchBy(-1)),
                              icon: const Icon(Icons.chevron_left),
                            ),
                            Text(
                                '${preview.index + 1} / ${preview.openings.length}'),
                            IconButton(
                              key: const Key('novel-opening-next'),
                              tooltip: '下一个开场',
                              onPressed: saving
                                  ? null
                                  : () => setState(() => preview.switchBy(1)),
                              icon: const Icon(Icons.chevron_right),
                            ),
                          ],
                        ),
                    ],
                  );
                },
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: MuseSpacing.s8),
                child: MuseInlineStatusBanner(
                  tone: MuseStatusTone.danger,
                  message: error!,
                ),
              ),
          ]),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: saving || selected.isEmpty ? null : save,
              child: Text(saving ? '正在创建…' : '创建并进入'),
            ),
          ],
        ),
      );

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }
}
