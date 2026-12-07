import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/character_detail.dart';
import '../components/muse_components.dart';
import '../library/global_workspace_navigation.dart';
import '../library/library_navigation.dart';
import '../library/library_widgets.dart';
import '../library/new_novel_page.dart';
import '../muse_theme.dart' show destructiveFilledButtonStyle;
import '../theme/muse_tokens.dart';
import 'character_editor_page.dart';
import 'character_widgets.dart';

/// Character profile, openings and author settings.
class CharacterDetailPage extends StatefulWidget {
  final ApiClient api;
  final String cardId;
  final String? novelId;
  final bool allowAdd;
  final CardImagePicker? pickImage;
  final LibraryNavigation? navigation;
  const CharacterDetailPage({
    super.key,
    required this.api,
    required this.cardId,
    this.novelId,
    this.allowAdd = true,
    this.pickImage,
    this.navigation,
  });
  @override
  State<CharacterDetailPage> createState() => _CharacterDetailPageState();
}

class _CharacterDetailPageState extends State<CharacterDetailPage> {
  late CharacterDetailController controller;
  int _tab = 0;
  int _avatarVersion = 0;
  bool adding = false, managing = false;
  String? error;

  @override
  void initState() {
    super.initState();
    bindController();
  }

  @override
  void didUpdateWidget(CharacterDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api ||
        oldWidget.cardId != widget.cardId ||
        oldWidget.novelId != widget.novelId ||
        oldWidget.allowAdd != widget.allowAdd) {
      controller.dispose();
      bindController();
    }
  }

  void bindController() {
    controller = CharacterDetailController(
      api: widget.api,
      cardId: widget.cardId,
      novelId: widget.novelId,
      allowAdd: widget.allowAdd,
    );
    controller.load();
    controller.addListener(onDetailChanged);
  }

  void onDetailChanged() => setState(() {});

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> replaceAvatar() async {
    if (managing || adding) return;
    final owner = controller;
    setState(() {
      managing = true;
      error = null;
    });
    try {
      final picked = await (widget.pickImage ?? pickCardImage)();
      if (!mounted || controller != owner || picked == null) return;
      final path = await owner.replaceAvatar(picked.bytes, picked.ext);
      final file = await owner.avatarFile(path);
      if (file != null) {
        MuseMediaRevisions.bumpPath(file.path);
        await FileImage(file).evict();
      }
      if (!mounted || controller != owner) return;
      setState(() => _avatarVersion++);
    } catch (e) {
      if (mounted && controller == owner) {
        setState(() => error = '无法更换角色图片：$e');
      }
    } finally {
      if (mounted) setState(() => managing = false);
    }
  }

  Future<void> add() async {
    if (adding || controller.addedToNovel || managing) return;
    final owner = controller;
    String? novelId = widget.novelId;
    if (novelId == null) {
      try {
        final novels = await owner.listTargetNovels();
        if (!mounted || controller != owner) return;
        novelId = await showMuseBottomSheet<String>(
          context: context,
          title: '加入作品',
          maxHeightFactor: 0.65,
          builder: (sheetContext) => MuseSectionGroup(
            children: [
              MuseListTileRow(
                leading: const Icon(Icons.add),
                title: '新建作品并加入',
                onTap: () async {
                  final id = await Navigator.of(sheetContext).push<String>(
                    MaterialPageRoute(
                      builder: (_) => NewNovelPage(api: owner.api),
                    ),
                  );
                  if (sheetContext.mounted && id != null) {
                    Navigator.pop(sheetContext, id);
                  }
                },
              ),
              for (final novel in novels)
                MuseListTileRow(
                  title: novel.name,
                  onTap: () => Navigator.pop(sheetContext, novel.id),
                ),
            ],
          ),
        );
      } catch (_) {
        if (mounted) setState(() => error = '作品列表读取失败，请重试。');
        return;
      }
    }
    if (novelId == null || !mounted || controller != owner) return;
    setState(() {
      adding = true;
      error = null;
    });
    try {
      await owner.addToNovel(novelId);
      if (mounted && controller == owner) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已加入作品')));
      }
    } catch (_) {
      if (mounted) setState(() => error = '未能加入作品，请返回刷新后重试。');
    } finally {
      if (mounted) setState(() => adding = false);
    }
  }

  Future<void> edit() async {
    if (managing || adding) return;
    final owner = controller;
    setState(() => managing = true);
    final id = await Navigator.push<String>(
      context,
      MaterialPageRoute<String>(
        builder: (_) =>
            CharacterEditorPage(api: owner.api, cardId: owner.cardId),
      ),
    );
    if (mounted) {
      setState(() {
        managing = false;
        if (id != null) error = null;
      });
      if (controller != owner) return;
      if (id != null) owner.markChanged();
      await owner.refresh();
    }
  }

  Future<void> showReferences(List<CardReference> refs) =>
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('暂时无法删除角色'),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('仍有 ${refs.length} 段会话正在使用此角色，请先删除对应会话后再移除角色卡。'),
              const SizedBox(height: 12),
              for (final ref in refs.take(5))
                Text(ref.name.isEmpty ? '未命名会话' : ref.name),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('知道了'),
            ),
          ],
        ),
      );

  Future<void> delete() async {
    if (managing || adding) return;
    final owner = controller;
    setState(() => managing = true);
    try {
      final refs = await owner.checkReferencingSessions();
      if (!mounted || controller != owner) return;
      if (refs.isNotEmpty) {
        await showReferences(refs);
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('删除角色？'),
          content: const Text('确定从角色库删除该角色卡吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const Key('confirm-delete-character'),
              style: destructiveFilledButtonStyle(),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认删除'),
            ),
          ],
        ),
      );
      if (!mounted || controller != owner || confirmed != true) return;
      final result = await owner.deleteCard();
      if (!mounted || controller != owner) return;
      if (result.status == CardDeleteStatus.referenced) {
        await showReferences(result.referencingSessions);
      } else {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('无法删除角色：$e')));
      }
    } finally {
      if (mounted) setState(() => managing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final horizontal = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    final secondaryAction = OutlinedButton.styleFrom(
      minimumSize: const Size(44, 44),
      visualDensity: VisualDensity.standard,
      animationDuration: duration,
      foregroundColor: palette.ink,
      backgroundColor: palette.surface,
      side: BorderSide.none,
    );
    final navigation =
        widget.navigation ?? GlobalWorkspaceScope.maybeOf(context)?.navigation;
    final added = controller.addedToNovel;
    final page = Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        foregroundColor: palette.ink,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        title: Text(
          '角色',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MuseTypography.cardTitle.copyWith(color: palette.ink),
        ),
        leading: BackButton(
          onPressed: managing
              ? null
              : () => Navigator.pop(context, controller.changed ? true : null),
        ),
        actions: [
          IconButton(
            key: const Key('edit-character'),
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            tooltip: '编辑',
            onPressed: adding || managing ? null : edit,
            icon: Icon(Icons.edit_outlined,
                size: 20, color: palette.ink),
          ),
          SizedBox.square(
            dimension: 48,
            child: PopupMenuButton<String>(
              key: const Key('character-more-menu'),
              tooltip: '角色管理',
              popUpAnimationStyle: duration == Duration.zero
                  ? AnimationStyle.noAnimation
                  : null,
              icon: Icon(Icons.more_horiz,
                  size: 20,
                  color: palette.ink2),
              enabled: !adding && !managing,
              onSelected: (_) => delete(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'delete',
                  child: Text(
                    '删除角色',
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
        child: Builder(
          builder: (context) {
            final card = controller.card;
            if (controller.loading && card == null) {
              return Center(
                child: CircularProgressIndicator(
                  value: duration == Duration.zero ? 0.75 : null,
                  strokeWidth: 2,
                ),
              );
            }
            if (controller.loadError != null) {
              return LibraryMessage(
                icon: Icons.error_outline,
                title: '角色读取失败',
                message: '本地资料未能读取，请重试。',
                action: OutlinedButton(
                  style: secondaryAction,
                  onPressed: controller.refresh,
                  child: const Text('重试'),
                ),
              );
            }
            if (card == null || card.data.isEmpty) {
              return const LibraryMessage(
                title: '没有找到这个角色',
                message: '请返回角色库刷新。',
              );
            }
            final name = card.data['name']?.toString() ?? '未命名角色';
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, 12),
                  child: Row(
                    children: [
                      CharacterAvatar(
                        key: ValueKey('detail-avatar-$_avatarVersion'),
                        api: widget.api,
                        cardId: widget.cardId,
                        mediaVersion: _avatarVersion,
                        name: name,
                        path: card.avatar,
                        size: 72,
                        showEmptyIcon: true,
                        onTap: managing ? null : replaceAvatar,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: MuseTypography.sectionTitle.copyWith(color: palette.ink),
                            ),
                            if (card.creator.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  card.creator,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: MuseTypography.caption.copyWith(color: palette.ink3),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: horizontal),
                  child: MuseSegmentedPill<int>(
                    segments: const {0: '资料', 1: '开场', 2: '设定'},
                    value: _tab,
                    onChanged: (value) => setState(() => _tab = value),
                  ),
                ),
                const SizedBox(height: MuseSpacing.s8),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 24),
                    children: [
                      if (_tab == 0)
                        ..._buildProfileTab(card)
                      else if (_tab == 1)
                        ..._buildOpeningsTab(card)
                      else
                        ..._buildSettingsTab(card),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (error != null)
                        MuseInlineStatusBanner(
                          tone: MuseStatusTone.danger,
                          message: error!,
                        ),
                      if (navigation != null && widget.allowAdd)
                        FilledButton(
                          key: const Key('start-character-chat'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(44, 44),
                            visualDensity: VisualDensity.standard,
                            backgroundColor: palette.ink,
                            foregroundColor: palette.canvas,
                            animationDuration: duration,
                          ),
                          onPressed: adding || managing
                              ? null
                              : () => navigation.previewChat(
                                  context, widget.cardId),
                          child: const Text('开始对话'),
                        ),
                      if (widget.allowAdd)
                        OutlinedButton(
                          key: const Key('add-character-to-novel'),
                          style: secondaryAction,
                          onPressed: adding || added || managing ? null : add,
                          child: Text(adding
                              ? '正在加入…'
                              : added
                                  ? '已加入作品'
                                  : '加入作品'),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
    return PopScope<bool>(canPop: !managing, child: page);
  }

  List<Widget> _buildProfileTab(CardDetailView card) {
    final fields = [
      ('简介', card.description),
      ('性格', card.personality),
      ('背景与场景', card.scenario),
    ];
    final items = _textBlocks(fields);
    if (card.description.trim().isEmpty) {
      final book = card.data['character_book'];
      final entries = book is Map ? book['entries'] : null;
      final opening = card.firstMes.trim();
      if (entries is List && entries.isNotEmpty) {
        final names = entries
            .whereType<Map>()
            .map((entry) =>
                (entry['name'] ?? entry['comment'] ?? entry['title'] ?? '')
                    .toString()
                    .trim())
            .where((name) => name.isNotEmpty)
            .take(6)
            .join('、');
        items.insert(
            0,
            _LoreTextBlock(
                title: '内嵌世界书',
                body:
                    '包含 ${entries.length} 条设定${names.isEmpty ? '' : ' · $names'}'));
      }
      if (opening.isNotEmpty) {
        items.add(_LoreTextBlock(title: '开场白导读', body: opening));
      }
    }
    if (items.isEmpty) {
      items.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Text('暂无基础资料，点击右上角编辑添加。',
            textAlign: TextAlign.center,
            style: MuseTypography.label.copyWith(color: MusePaletteTheme.of(context).ink3)),
      ));
    }
    return items;
  }

  List<Widget> _buildOpeningsTab(CardDetailView card) {
    final first = card.firstMes.trim();
    final alternates = card.alternateGreetings;
    final items = <Widget>[];
    if (first.isNotEmpty) {
      items.add(_LoreTextBlock(title: '开场白', body: first));
    }
    for (var i = 0; i < alternates.length; i++) {
      final text = alternates[i].trim();
      if (text.isNotEmpty) {
        items.add(_LoreTextBlock(title: '备选开场 ${i + 1}', body: text));
      }
    }
    if (items.isEmpty) {
      items.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Text('暂无开场白。',
            textAlign: TextAlign.center,
            style: MuseTypography.label.copyWith(color: MusePaletteTheme.of(context).ink3)),
      ));
    }
    return items;
  }

  List<Widget> _buildSettingsTab(CardDetailView card) {
    final items = _textBlocks([
      ('私密设定', card.privateText),
      ('对话示例', card.mesExample),
      ('系统提示', card.systemPrompt),
      ('历史后提示', card.postHistoryInstructions),
      ('创作者说明', card.creatorNotes),
    ]);
    if (items.isEmpty) {
      items.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Text('暂无扩展设定。',
            textAlign: TextAlign.center,
            style: MuseTypography.label.copyWith(color: MusePaletteTheme.of(context).ink3)),
      ));
    }
    return items;
  }

  List<Widget> _textBlocks(List<(String, String)> fields) => [
        for (final (title, text) in fields)
          if (text.trim().isNotEmpty)
            _LoreTextBlock(title: title, body: text.trim()),
      ];
}

class _LoreTextBlock extends StatelessWidget {
  final String title, body;

  const _LoreTextBlock({required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: MuseSpacing.s16),
      child: MuseSurfaceBox(
        padding: const EdgeInsets.all(MuseSpacing.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: MuseTypography.caption.copyWith(color: palette.ink3)),
            const SizedBox(height: MuseSpacing.s8),
            SelectableText(
              body,
              style: MuseTypography.body.copyWith(color: palette.ink, height: 1.7),
              textHeightBehavior: museTextHeightBehavior,
            ),
          ],
        ),
      ),
    );
  }
}
