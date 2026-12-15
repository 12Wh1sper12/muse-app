import 'dart:async';

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/workspace_queries.dart';
import '../components/muse_motion.dart';
import '../components/muse_page_header.dart';
import '../library/global_workspace_navigation.dart';
import '../library/library_navigation.dart';
import '../book/book_page.dart';
import '../library/novel_detail_page.dart';
import '../theme/muse_shell_tokens.dart';

/// Product words for one kind of work.
extension NovelKindWords on NovelKind {
  /// Tab title.
  String get tabTitle => switch (this) {
        NovelKind.game => '游戏',
        NovelKind.book => '写作',
      };

  /// What one work of this kind is called.
  String get noun => switch (this) {
        NovelKind.game => '副本',
        NovelKind.book => '书',
      };

  /// How many conversations, with the right measure word.
  String conversationCount(int count) => switch (this) {
        NovelKind.game => '$count 条故事线',
        NovelKind.book => '$count 个对话',
      };
}

/// The 游戏 or 写作 tab: works of one kind, newest first. A book opens the
/// book page; a 副本 uses the existing work page until phase 5.
class WorksTab extends StatefulWidget {
  final ApiClient api;
  final LibraryNavigation navigation;
  final WorkspaceQueries? queries;
  final NovelKind kind;
  final bool active;
  final VoidCallback onSettings;

  const WorksTab({
    super.key,
    required this.api,
    required this.navigation,
    required this.kind,
    required this.onSettings,
    this.queries,
    this.active = true,
  });

  @override
  State<WorksTab> createState() => _WorksTabState();
}

class _WorksTabState extends State<WorksTab> {
  late Future<List<NovelSummary>> _works = _load();
  StreamSubscription<WorkspaceChange>? _changes;
  WorkspaceQueries? _boundQueries;
  bool _stale = false, _opening = false;

  Future<List<NovelSummary>> _load() async {
    final works = await widget.api.listNovelSummaries(kind: widget.kind);
    works.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return works;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final queries =
        widget.queries ?? GlobalWorkspaceScope.maybeOf(context)?.queries;
    if (identical(queries, _boundQueries)) return;
    _boundQueries = queries;
    unawaited(_changes?.cancel());
    _changes = queries?.changes.listen((change) {
      if (!change.shelf) return;
      if (widget.active) {
        _refresh();
      } else {
        _stale = true;
      }
    });
  }

  @override
  void didUpdateWidget(covariant WorksTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api || oldWidget.kind != widget.kind) {
      _refresh();
    } else if (widget.active && !oldWidget.active && _stale) {
      _refresh();
    }
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    super.dispose();
  }

  Future<void> _refresh() {
    _stale = false;
    final next = _load();
    if (mounted) {
      setState(() {
        _works = next;
      });
    }
    return next.then((_) {}, onError: (_) {});
  }

  Future<void> _open(NovelSummary work) async {
    if (_opening) return;
    _opening = true;
    try {
      await Navigator.of(context).push<void>(MaterialPageRoute<void>(
          builder: (_) => switch (work.kind) {
                NovelKind.book => BookPage(
                    api: widget.api,
                    bookId: work.id,
                    navigation: widget.navigation,
                    initialTitle: work.name,
                  ),
                NovelKind.game => NovelDetailPage(
                    api: widget.api,
                    novelId: work.id,
                    navigation: widget.navigation,
                    initialTitle: work.name,
                  ),
              }));
    } finally {
      _opening = false;
    }
    if (mounted) await _refresh();
  }

  Future<void> _create() async {
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => CreateWorkSheet(api: widget.api, kind: widget.kind),
    );
    if (!mounted || id == null) return;
    await _refresh();
    if (!mounted) return;
    final works = await _works.catchError((_) => <NovelSummary>[]);
    final created = works.where((w) => w.id == id).firstOrNull;
    if (created != null && mounted) await _open(created);
  }

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final kind = widget.kind;
    return SafeArea(
      bottom: false,
      child: FutureBuilder<List<NovelSummary>>(
        future: _works,
        builder: (context, snapshot) {
          final works = snapshot.data;
          final header = MusePageHeader(
            title: kind.tabTitle,
            subtitle: works == null
                ? kind.noun
                : works.isEmpty
                    ? kind.noun
                    : '${works.length} 个${kind.noun}',
            actions: [
              MuseHeaderAction(
                key: Key('create-${kind.name}-work'),
                icon: Icons.add,
                tooltip: '新建${kind.noun}',
                emphasized: true,
                onPressed: _create,
              ),
              MuseHeaderAction(
                key: Key('${kind.name}-settings'),
                icon: Icons.settings_outlined,
                tooltip: '设置',
                onPressed: widget.onSettings,
              ),
            ],
          );
          final Widget body;
          if (snapshot.hasError) {
            body = MuseEmptyState(
              title: '读取失败',
              message: '本地资料没能读出来，请重试。',
              actions: [
                OutlinedButton(onPressed: _refresh, child: const Text('重试')),
              ],
            );
          } else if (works == null) {
            body = const Padding(
              padding: EdgeInsets.only(top: 48),
              child: Center(
                  child: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))),
            );
          } else if (works.isEmpty) {
            body = MuseEmptyState(
              key: Key('${kind.name}-empty'),
              title: '还没有${kind.noun}',
              message: switch (kind) {
                NovelKind.game => '副本是一场角色扮演：放进几个角色，开一条或几条故事线。',
                NovelKind.book => '一本书收着章节、角色和写作对话。',
              },
              actions: [
                FilledButton(
                  onPressed: _create,
                  child: Text('新建${kind.noun}'),
                ),
              ],
            );
          } else {
            body = Column(children: [
              for (final (index, work) in works.indexed)
                MuseRise(
                  key: ValueKey(work.id),
                  delay: Duration(milliseconds: 24 * index.clamp(0, 8)),
                  child: _WorkRow(
                    work: work,
                    onTap: () => _open(work),
                    last: index == works.length - 1,
                  ),
                ),
            ]);
          }
          return RefreshIndicator(
            onRefresh: _refresh,
            color: palette.accent,
            backgroundColor: palette.sheet,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.only(bottom: bottom + 24),
              children: [header, const SizedBox(height: 8), body],
            ),
          );
        },
      ),
    );
  }
}

/// 今天 HH:mm, M月D日 this year, else Y年M月D日.
String relativeDay(DateTime time, DateTime now) {
  final local = time.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  if (local.year == now.year &&
      local.month == now.month &&
      local.day == now.day) {
    return '今天 ${two(local.hour)}:${two(local.minute)}';
  }
  if (local.year == now.year) return '${local.month}月${local.day}日';
  return '${local.year}年${local.month}月${local.day}日';
}

class _WorkRow extends StatelessWidget {
  final NovelSummary work;
  final VoidCallback onTap;
  final bool last;

  const _WorkRow({required this.work, required this.onTap, required this.last});

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final description = work.description.trim();
    final meta = [
      '${work.cardCount} 个角色',
      work.kind.conversationCount(work.conversationCount),
      if (work.kind == NovelKind.book && (work.recentChapter ?? '').isNotEmpty)
        work.recentChapter!,
      relativeDay(work.updatedAt, DateTime.now()),
    ].join(' · ');
    return InkWell(
      key: Key('work-${work.id}'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
        decoration: BoxDecoration(
          border:
              last ? null : Border(bottom: BorderSide(color: palette.hairline)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(work.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MuseShellType.title.copyWith(color: palette.ink)),
                  if (description.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            MuseShellType.label.copyWith(color: palette.ink2)),
                  ],
                  const SizedBox(height: 6),
                  Text(meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          MuseShellType.caption.copyWith(color: palette.ink3)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, size: 18, color: palette.ink3),
          ],
        ),
      ),
    );
  }
}

/// Name and description for a new work. Returns the new work's id.
class CreateWorkSheet extends StatefulWidget {
  final ApiClient api;
  final NovelKind kind;

  const CreateWorkSheet({super.key, required this.api, required this.kind});

  @override
  State<CreateWorkSheet> createState() => _CreateWorkSheetState();
}

class _CreateWorkSheetState extends State<CreateWorkSheet> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写${widget.kind.noun}的名字。');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final id = await widget.api.createNovel(
        name: name,
        description: _description.text.trim(),
        kind: widget.kind,
        data: {
          'mode': 'group',
          'speakerStrategy': 'manual',
          'autoContinue': false,
        },
      );
      if (mounted) Navigator.of(context).pop(id);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '没能保存，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final noun = widget.kind.noun;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 20, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('新建$noun',
              style: MuseShellType.title.copyWith(color: palette.ink)),
          const SizedBox(height: 16),
          TextField(
            key: const Key('work-name'),
            controller: _name,
            autofocus: true,
            enabled: !_saving,
            maxLength: 120,
            textInputAction: TextInputAction.next,
            style: MuseShellType.body.copyWith(color: palette.ink),
            decoration: InputDecoration(
              hintText: '$noun的名字',
              counterText: '',
              errorText: _error,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('work-description'),
            controller: _description,
            enabled: !_saving,
            minLines: 2,
            maxLines: 4,
            style: MuseShellType.body.copyWith(color: palette.ink),
            decoration: const InputDecoration(hintText: '简介（可不填）'),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('confirm-create-work'),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? '正在建立…' : '建立$noun'),
          ),
        ],
      ),
    );
  }
}
