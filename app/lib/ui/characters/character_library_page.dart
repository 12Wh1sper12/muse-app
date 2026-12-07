import 'package:flutter/material.dart';

import '../../api.dart';
import '../library/global_workspace_navigation.dart';
import '../library/library_widgets.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';
import 'character_detail_page.dart';
import 'character_editor_page.dart';
import 'character_import_page.dart';
import 'character_widgets.dart';

class CharacterLibraryPage extends StatefulWidget {
  final ApiClient api;
  final String? novelId;
  final bool embedded;
  const CharacterLibraryPage(
      {super.key, required this.api, this.novelId, this.embedded = false});
  @override
  State<CharacterLibraryPage> createState() => _CharacterLibraryPageState();
}

class _CharacterLibraryPageState extends State<CharacterLibraryPage> {
  late Future<(List<GameCardSummary>, Set<String>)> data = load();
  final search = TextEditingController();
  bool searching = false;
  bool navigating = false;
  int _mediaVersion = 0;

  Future<(List<GameCardSummary>, Set<String>)> load() async => (
        await widget.api.listGameCards(),
        widget.novelId == null
            ? <String>{}
            : (await widget.api.writingCharacters(widget.novelId!))
                .map((c) => c['source_card_id'])
                .whereType<String>()
                .toSet()
      );

  @override
  void didUpdateWidget(covariant CharacterLibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api || oldWidget.novelId != widget.novelId) {
      data = load();
      _mediaVersion++;
    }
  }

  Future<void> refresh() async {
    final next = load();
    setState(() {
      data = next;
      _mediaVersion++;
    });
    try {
      await next;
    } catch (_) {/* FutureBuilder reports failure. */}
  }

  void closeSearch() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      searching = false;
      search.clear();
    });
  }

  Future<void> open(String id) async {
    if (navigating) return;
    setState(() => navigating = true);
    await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => CharacterDetailPage(
          api: widget.api,
          cardId: id,
          novelId: widget.novelId,
        ),
      ),
    );
    if (mounted) {
      setState(() => navigating = false);
      await refresh();
    }
  }

  Future<void> importCard() async {
    if (navigating) return;
    setState(() => navigating = true);
    final id = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => CharacterImportPage(api: widget.api),
      ),
    );
    if (!mounted) return;
    setState(() => navigating = false);
    await refresh();
    if (id != null && mounted) await open(id);
  }

  Future<void> createCard() async {
    if (navigating) return;
    setState(() => navigating = true);
    final id = await Navigator.push<String>(
      context,
      MaterialPageRoute<String>(
        builder: (_) => CharacterEditorPage(api: widget.api),
      ),
    );
    if (!mounted) return;
    setState(() => navigating = false);
    await refresh();
    if (id != null && mounted) await open(id);
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final horizontal = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    const actionConstraints = BoxConstraints(minWidth: 44, minHeight: 44);
    final secondaryAction = OutlinedButton.styleFrom(
      minimumSize: const Size(44, 44),
      visualDensity: VisualDensity.standard,
      animationDuration: duration,
      backgroundColor: palette.surface,
      side: BorderSide.none,
    );
    final scope = GlobalWorkspaceScope.maybeOf(context);
    final showDrawer = !widget.embedded &&
        widget.novelId == null &&
        scope != null &&
        !Navigator.canPop(context);
    final actions = [
      IconButton(
        key: const Key('character-search-toggle'),
        constraints: actionConstraints,
        tooltip: searching ? '关闭搜索' : '搜索角色',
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
        key: const Key('create-character'),
        constraints: actionConstraints,
        tooltip: '新建角色',
        onPressed: navigating ? null : createCard,
        icon: Icon(Icons.add, size: 22, color: palette.ink),
      ),
      IconButton(
        key: const Key('import-character'),
        constraints: actionConstraints,
        tooltip: '导入角色',
        onPressed: navigating ? null : importCard,
        icon: Icon(Icons.file_download_outlined,
            size: 20, color: palette.ink2),
      ),
    ];
    return PopScope(
      canPop: !searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && searching) closeSearch();
      },
      child: Scaffold(
        backgroundColor: palette.canvas,
        drawer: showDrawer
            ? GlobalWorkspaceDrawer(api: widget.api, inCharacters: true)
            : null,
        appBar: widget.embedded
            ? null
            : AppBar(
                backgroundColor: palette.canvas,
                foregroundColor: palette.ink,
                surfaceTintColor: Colors.transparent,
                scrolledUnderElevation: 0,
                leading: showDrawer
                    ? Builder(
                        builder: (context) => IconButton(
                          tooltip: '全局导航',
                          constraints: actionConstraints,
                          icon: const Icon(Icons.menu, size: 21),
                          onPressed: () {
                            FocusManager.instance.primaryFocus?.unfocus();
                            Scaffold.of(context).openDrawer();
                          },
                        ),
                      )
                    : const BackButton(),
                title: Text(
                  widget.novelId == null ? '角色库' : '从角色库添加',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MuseTypography.cardTitle.copyWith(color: palette.ink),
                ),
                actions: actions,
              ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if (widget.embedded)
                Padding(
                  padding: EdgeInsets.fromLTRB(horizontal, MuseSpacing.s4, horizontal - 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '角色原件',
                          style: MuseTypography.label.copyWith(color: palette.ink2),
                        ),
                      ),
                      ...actions,
                    ],
                  ),
                ),
              if (searching)
                Padding(
                  padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 8),
                  child: TextField(
                    key: const Key('character-search'),
                    controller: search,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    style: MuseTypography.body.copyWith(color: palette.ink),
                    decoration: librarySearchDecoration(
                      context,
                      hintText: '搜索角色名称或简介',
                      suffixIcon: search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清除',
                              constraints: actionConstraints,
                              onPressed: () => setState(() => search.clear()),
                              icon: Icon(Icons.clear, size: 18, color: palette.ink2),
                            ),
                    ),
                  ),
                ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: refresh,
                  child: FutureBuilder<(List<GameCardSummary>, Set<String>)>(
                    key: ValueKey((widget.api, widget.novelId)),
                    future: data,
                    builder: (context, snapshot) {
                      if (!snapshot.hasData && !snapshot.hasError) {
                        return Center(
                          child: CircularProgressIndicator(
                            value: duration == Duration.zero ? 0.75 : null,
                            strokeWidth: 2,
                          ),
                        );
                      }
                      if (snapshot.hasError) {
                        return ListView(children: [
                          LibraryMessage(
                            icon: Icons.error_outline,
                            title: '角色库读取失败',
                            message: '本地资料未能读取，请重试。',
                            action: OutlinedButton(
                                style: secondaryAction,
                                onPressed: refresh, child: const Text('重试')),
                          ),
                        ]);
                      }
                      final (all, associated) = snapshot.data!;
                      final query = search.text.trim().toLowerCase();
                      final cards = all
                          .where((c) => '${c.name}\n${c.description}'
                              .toLowerCase()
                              .contains(query))
                          .toList();
                      if (all.isEmpty) {
                        return ListView(
                          padding: const EdgeInsets.fromLTRB(20, 48, 20, 32),
                          children: [
                            LibraryMessage(
                              icon: Icons.people_outline,
                              title: '暂无角色',
                              message: '',
                              action: Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 10,
                                runSpacing: 10,
                                children: [
                                  FilledButton(
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size(44, 44),
                                      visualDensity: VisualDensity.standard,
                                      animationDuration: duration,
                                      backgroundColor: palette.ink,
                                      foregroundColor: palette.canvas,
                                    ),
                                    onPressed: navigating ? null : createCard,
                                    child: const Text('新建角色'),
                                  ),
                                  OutlinedButton(
                                    style: secondaryAction,
                                    onPressed: navigating ? null : importCard,
                                    child: const Text('导入角色卡'),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      }
                      if (cards.isEmpty) {
                        return ListView(
                          padding: const EdgeInsets.fromLTRB(20, 48, 20, 32),
                          children: const [
                            LibraryMessage(
                              icon: Icons.search_off,
                              title: '未找到匹配角色',
                              message: '',
                            ),
                          ],
                        );
                      }
                      return ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, 28),
                        children: [
                          MuseSectionGroup(
                            dividerIndent: 72,
                            children: [
                              for (final card in cards)
                                _characterRow(palette, card, associated.contains(card.id)),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _characterRow(MusePaletteTheme palette, GameCardSummary card, bool added) {
    final description = card.description.trim();
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: Key('character-${card.id}'),
        onTap: navigating ? null : () => open(card.id),
        borderRadius: MuseRadii.cardBorder,
        highlightColor: palette.surfaceHover,
        splashColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: MuseSpacing.s12,
              vertical: MuseSpacing.s8,
            ),
            child: Row(
              children: [
                CharacterAvatar(
                  api: widget.api,
                  cardId: card.id,
                  name: card.name,
                  path: card.avatarPath,
                  size: 48,
                  mediaVersion: _mediaVersion,
                ),
                const SizedBox(width: MuseSpacing.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              card.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MuseTypography.style(15, 1.4, FontWeight.w600)
                                  .copyWith(color: palette.ink),
                            ),
                          ),
                          if (added) ...[
                            const SizedBox(width: MuseSpacing.s4),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: palette.surface2,
                                borderRadius: MuseRadii.pillBorder,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: MuseSpacing.s8,
                                  vertical: 2,
                                ),
                                child: Text(
                                  '已加入',
                                  style: MuseTypography.caption.copyWith(color: palette.ink2),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (description.isNotEmpty) ...[
                        const SizedBox(height: MuseSpacing.s4),
                        Text(
                          description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MuseTypography.caption.copyWith(color: palette.ink3),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: MuseSpacing.s4),
                Icon(Icons.chevron_right, size: 16, color: palette.ink3),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }
}
