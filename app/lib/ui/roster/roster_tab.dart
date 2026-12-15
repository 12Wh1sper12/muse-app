import 'package:flutter/material.dart';

import '../../api.dart';
import '../characters/character_editor_page.dart';
import '../components/muse_motion.dart';
import '../components/muse_page_header.dart';
import '../theme/muse_shell_theme_data.dart';
import '../theme/muse_shell_tokens.dart';
import '../worldbooks/worldbook_management_page.dart';
import 'card_portrait.dart';
import 'roster_detail_page.dart';
import 'roster_import_page.dart';

enum RosterSection { cards, worldbooks }

/// The 角色 tab: the character library, and the global worldbooks beside it.
/// Importing a card happens only here in the new home.
class RosterTab extends StatefulWidget {
  final ApiClient api;
  final VoidCallback onSettings;

  /// Injected by tests; defaults to the platform pickers.
  final RosterImportPageBuilder? importPageBuilder;

  const RosterTab({
    super.key,
    required this.api,
    required this.onSettings,
    this.importPageBuilder,
  });

  @override
  State<RosterTab> createState() => _RosterTabState();
}

typedef RosterImportPageBuilder = Widget Function(ApiClient api);

class _RosterTabState extends State<RosterTab> {
  var _section = RosterSection.cards;
  late Future<List<GameCardSummary>> _cards = widget.api.listGameCards();
  final _query = TextEditingController();
  bool _searching = false, _multiOnly = false, _busy = false;
  int _mediaVersion = 0;

  @override
  void didUpdateWidget(covariant RosterTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api) _refresh();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _refresh() {
    final next = widget.api.listGameCards();
    if (mounted) {
      setState(() {
        _cards = next;
        _mediaVersion++;
      });
    }
    return next.then((_) {}, onError: (_) {});
  }

  Future<T?> _guarded<T>(Future<T?> Function() action) async {
    if (_busy) return null;
    setState(() => _busy = true);
    try {
      return await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(String id) async {
    await _guarded(() => Navigator.of(context).push<void>(museShellRoute(
        context, (_) => RosterDetailPage(api: widget.api, cardId: id))));
    await _refresh();
  }

  Future<void> _import() async {
    final id = await _guarded(() => Navigator.of(context).push<String>(
        museShellRoute(
            context,
            (_) =>
                widget.importPageBuilder?.call(widget.api) ??
                RosterImportPage(api: widget.api))));
    await _refresh();
    if (id != null && mounted) await _open(id);
  }

  Future<void> _create() async {
    final id = await _guarded(() => Navigator.of(context).push<String>(
        MaterialPageRoute<String>(
            builder: (_) => CharacterEditorPage(api: widget.api))));
    await _refresh();
    if (id != null && mounted) await _open(id);
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) _query.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FutureBuilder<List<GameCardSummary>>(
            future: _cards,
            builder: (context, snapshot) => MusePageHeader(
              title: '角色',
              subtitle: switch (_section) {
                RosterSection.cards => snapshot.data == null
                    ? '角色库'
                    : '角色库 · ${snapshot.data!.length} 张卡',
                RosterSection.worldbooks => '全局世界书',
              },
              actions: [
                if (_section == RosterSection.cards) ...[
                  MuseHeaderAction(
                    key: const Key('roster-search-toggle'),
                    icon: _searching ? Icons.close : Icons.search,
                    tooltip: _searching ? '关闭搜索' : '搜索角色',
                    onPressed: _toggleSearch,
                  ),
                  MuseHeaderAction(
                    key: const Key('roster-create'),
                    icon: Icons.edit_outlined,
                    tooltip: '新建角色',
                    onPressed: _busy ? null : _create,
                  ),
                  MuseHeaderAction(
                    key: const Key('roster-import'),
                    icon: Icons.file_download_outlined,
                    tooltip: '导入角色卡',
                    emphasized: true,
                    onPressed: _busy ? null : _import,
                  ),
                ],
                MuseHeaderAction(
                  key: const Key('roster-settings'),
                  icon: Icons.settings_outlined,
                  tooltip: '设置',
                  onPressed: widget.onSettings,
                ),
              ],
            ),
          ),
          _SectionSwitch(
            value: _section,
            onChanged: (section) => setState(() => _section = section),
          ),
          Expanded(
            child: IndexedStack(
              index: _section.index,
              children: [
                TickerMode(
                  enabled: _section == RosterSection.cards,
                  child: _cardsBody(palette),
                ),
                TickerMode(
                  enabled: _section == RosterSection.worldbooks,
                  child: WorldbookManagementPage(
                    api: widget.api,
                    scope: const WorldbookManagementScope.global(),
                    embedded: true,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cardsBody(MuseShellPalette palette) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return FutureBuilder<List<GameCardSummary>>(
      future: _cards,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return ListView(children: [
            MuseEmptyState(
              title: '角色库读取失败',
              message: '本地资料没能读出来，请重试。',
              actions: [
                OutlinedButton(onPressed: _refresh, child: const Text('重试')),
              ],
            ),
          ]);
        }
        final all = snapshot.data;
        if (all == null) {
          return const Center(
              child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2)));
        }
        if (all.isEmpty) {
          return ListView(children: [
            MuseEmptyState(
              key: const Key('roster-empty'),
              title: '角色库是空的',
              message: '导入酒馆角色卡（PNG 或 JSON），或者新建一个角色。'
                  '副本和书里的角色都从这里复制过去。',
              actions: [
                FilledButton(
                  onPressed: _busy ? null : _import,
                  child: const Text('导入角色卡'),
                ),
                OutlinedButton(
                  onPressed: _busy ? null : _create,
                  child: const Text('新建角色'),
                ),
              ],
            ),
          ]);
        }
        final query = _query.text.trim().toLowerCase();
        final multiCount = all.where((c) => c.isMultiCharacter).length;
        final cards = [
          for (final card in all)
            if ((!_multiOnly || card.isMultiCharacter) &&
                (query.isEmpty ||
                    '${card.name}\n${card.description}\n${card.tags.join(' ')}'
                        .toLowerCase()
                        .contains(query)))
              card,
        ];
        return RefreshIndicator(
          onRefresh: _refresh,
          color: palette.accent,
          backgroundColor: palette.sheet,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: MuseCollapse(
                  open: _searching,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    child: TextField(
                      key: const Key('roster-search'),
                      controller: _query,
                      autofocus: _searching,
                      onChanged: (_) => setState(() {}),
                      style: MuseShellType.body.copyWith(color: palette.ink),
                      decoration: const InputDecoration(
                        isDense: true,
                        prefixIcon: Icon(Icons.search, size: 18),
                        hintText: '名字、简介或标签',
                      ),
                    ),
                  ),
                ),
              ),
              if (multiCount > 0)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                    child: Row(children: [
                      _FilterText(
                        key: const Key('roster-filter-all'),
                        label: '全部',
                        selected: !_multiOnly,
                        onTap: () => setState(() => _multiOnly = false),
                      ),
                      const SizedBox(width: 18),
                      _FilterText(
                        key: const Key('roster-filter-multi'),
                        label: '多角色 $multiCount',
                        selected: _multiOnly,
                        onTap: () => setState(() => _multiOnly = true),
                      ),
                    ]),
                  ),
                ),
              if (cards.isEmpty)
                const SliverToBoxAdapter(
                  child: MuseEmptyState(
                    key: Key('roster-no-match'),
                    title: '没有匹配的角色',
                    message: '换个关键词试试。',
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, bottom + 24),
                  sliver: SliverGrid(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 220,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 3 / 4,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final card = cards[index];
                        return MuseRise(
                          key: ValueKey(card.id),
                          delay:
                              Duration(milliseconds: 24 * index.clamp(0, 10)),
                          child: CardPortrait(
                            key: Key('roster-card-${card.id}'),
                            api: widget.api,
                            card: card,
                            mediaVersion: _mediaVersion,
                            onTap: _busy ? null : () => _open(card.id),
                          ),
                        );
                      },
                      childCount: cards.length,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// 角色卡 | 世界书 as two words with a sliding rule under the active one.
class _SectionSwitch extends StatelessWidget {
  final RosterSection value;
  final ValueChanged<RosterSection> onChanged;

  const _SectionSwitch({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Row(children: [
        for (final (section, label) in const [
          (RosterSection.cards, '角色卡'),
          (RosterSection.worldbooks, '世界书'),
        ]) ...[
          _FilterText(
            key: Key('roster-section-${section.name}'),
            label: label,
            selected: value == section,
            large: true,
            onTap: () => onChanged(section),
          ),
          const SizedBox(width: 22),
        ],
        Expanded(child: Container(height: 1, color: palette.hairline)),
      ]),
    );
  }
}

class _FilterText extends StatelessWidget {
  final String label;
  final bool selected, large;
  final VoidCallback onTap;

  const _FilterText({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.large = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final duration = MuseShellMotion.resolve(context, MuseShellMotion.quick);
    final style = (large ? MuseShellType.title : MuseShellType.label).copyWith(
      fontSize: large ? 15 : 13,
      color: selected ? palette.ink : palette.ink3,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
    );
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedDefaultTextStyle(
                  duration: duration, style: style, child: Text(label)),
              const SizedBox(height: 4),
              AnimatedContainer(
                duration: duration,
                curve: MuseShellMotion.ease,
                height: 2,
                width: selected ? 16 : 0,
                color: palette.accent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
