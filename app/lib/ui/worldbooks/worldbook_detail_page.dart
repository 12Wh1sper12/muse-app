import 'package:flutter/material.dart';
import '../../api.dart';
import '../../application/worldbook_management.dart';
import '../../application/worldbook_entry_editor.dart';
import '../../application/worldbook_entry_list.dart';
import '../components/muse_touch_target.dart';
import '../theme/muse_tokens.dart';
import 'worldbook_entry_editor_page.dart';
import 'worldbook_widgets.dart';

// Existing B2 route name retained; opening a book now shows entries directly.
class WorldbookDetailPage extends StatefulWidget {
  final WorldbookManagementController controller;
  final String bookId;
  const WorldbookDetailPage(
      {super.key, required this.controller, required this.bookId});
  @override
  State<WorldbookDetailPage> createState() => _WorldbookDetailPageState();
}

class _WorldbookDetailPageState extends State<WorldbookDetailPage> {
  late EntryBookController book;
  final search = TextEditingController();
  ScrollController scroll = ScrollController();
  bool opening = false, confirming = false;
  void bind() {
    book = EntryBookController.acquire(
        widget.controller.access.api, widget.controller.scope, widget.bookId);
    book.addListener(changed);
    if (book.document == null) book.load();
  }

  @override
  void initState() {
    super.initState();
    bind();
  }

  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(WorldbookDetailPage old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller || old.bookId != widget.bookId) {
      book.removeListener(changed);
      book.release();
      search.clear();
      final previousScroll = scroll;
      scroll = ScrollController();
      WidgetsBinding.instance
          .addPostFrameCallback((_) => previousScroll.dispose());
      opening = false;
      bind();
    }
  }

  Future<void> edit([int? index]) async {
    if (opening || book.busy || book.document == null) return;
    final owner = book;
    setState(() => opening = true);
    FocusManager.instance.primaryFocus?.unfocus();
    await Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (_) => WorldbookEntryEditorPage(
                book: owner, index: index, owner: widget.controller.owner)));
    if (mounted && identical(owner, book)) setState(() => opening = false);
  }

  Future<void> info() async {
    final d = book.document;
    if (d == null) return;
    final palette = MusePaletteTheme.of(context);
    await showDialog<void>(
      context: context,
      animationStyle: worldbookDialogAnimation(context),
      builder: (context) => AlertDialog(
          backgroundColor: palette.surface,
          surfaceTintColor: Colors.transparent,
          shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
          scrollable: true,
          title: Text(
            '世界书信息',
            style: MuseTypography.sectionTitle.copyWith(color: palette.ink),
          ),
          content: SelectableText(
            '${d.name}\n\n描述：${d.description.isEmpty ? '暂无描述' : d.description}\n\n'
            '归属：${widget.controller.owner}\n条目数：${d.entryCount ?? '未知'}\n'
            '加载模式：${d.loadMode == 'resident' ? '常驻加载' : d.loadMode == 'auto' ? '按需加载' : '无法识别'}\n'
            '内部 ID：${d.bookId}',
            style: MuseTypography.body.copyWith(color: palette.ink2),
          ),
          actions: [
            TextButton(
              style: worldbookButtonStyle(context),
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        ),
    );
  }

  Future<void> deleteBook() async {
    if (book.busy || opening || confirming) return;
    final owner = book;
    setState(() => confirming = true);
    try {
      final summary = await widget.controller.inspectDetail(widget.bookId);
      if (!mounted || !identical(owner, book) || summary == null) return;
      final yes = await worldbookConfirm(context,
          title: '永久删除整本世界书？',
          message:
              '名称：${summary.name}\n归属：${widget.controller.owner}\n世界书 ID：${summary.id}\n\n'
              '将删除整本世界书，无法撤销。有引用或无法核实时会拒绝删除。',
          confirm: '永久删除整本',
          destructive: true,
          confirmKey: const Key('worldbook-delete-confirm'));
      if (!mounted || !yes || !identical(owner, book)) return;
      await owner.managementWrite(() async {
        final result = await widget.controller.delete(summary);
        return result.status == WorldbookWriteStatus.uncertain
            ? null
            : result.status == WorldbookWriteStatus.success;
      });
      if (!mounted || !identical(owner, book)) return;
      if (book.state == EntryEditorState.missing) {
        Navigator.pop(context);
        return;
      }
      final palette = MusePaletteTheme.of(context);
      final colors = palette.danger;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Color.alphaBlend(colors.tint, palette.surface),
          content: Row(
            children: [
              Icon(Icons.error_outline, color: colors.mark, size: 16),
              const SizedBox(width: MuseSpacing.s8),
              Expanded(
                child: Text(
                  widget.controller.notice ?? '未完成删除，请重新读取。',
                  style: MuseTypography.label.copyWith(color: colors.fg),
                ),
              ),
            ],
          ),
        ),
        snackBarAnimationStyle: worldbookDialogAnimation(context),
      );
    } finally {
      if (mounted && identical(owner, book)) setState(() => confirming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final doc = book.document;
    final rows = doc == null ? <EntryListRow>[] : entryListRows(doc, search.text);
    final canDeleteBook = !{
      EntryEditorState.conflict,
      EntryEditorState.uncertain,
      EntryEditorState.savedButChangedAgain,
    }.contains(book.state);
    return PopScope(
      canPop: !book.busy && !confirming,
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: worldbookAppBar(context, doc?.name ?? '世界书', actions: [
          PopupMenuButton<String>(
            key: const Key('worldbook-menu'),
            tooltip: '世界书菜单',
            padding: const EdgeInsets.all(MuseSpacing.s12),
            style: worldbookIconStyle(context),
            color: palette.surface,
            surfaceTintColor: Colors.transparent,
            shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
            popUpAnimationStyle: worldbookDialogAnimation(context),
            enabled: !book.busy && !opening && !confirming,
            onSelected: (value) => value == 'info' ? info() : deleteBook(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'info',
                child: Text('世界书信息', style: MuseTypography.label.copyWith(color: palette.ink)),
              ),
              PopupMenuItem(
                key: const Key('worldbook-detail-delete'),
                value: 'delete',
                enabled: canDeleteBook,
                child: Text('删除整本世界书',
                  style: MuseTypography.label.copyWith(
                    color: canDeleteBook ? palette.danger.fg : palette.ink3,
                  )),
              ),
            ],
          ),
        ]),
        body: worldbookBody(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: MuseSpacing.s20),
              Text(widget.controller.owner,
                style: MuseTypography.label.copyWith(color: palette.ink2)),
              const SizedBox(height: MuseSpacing.s12),
              WorldbookSearchField(
                fieldKey: const Key('entries-search'),
                controller: search,
                onChanged: (_) => setState(() {}),
                label: '搜索标题、关键词和正文',
              ),
              Expanded(
                child: ListView.builder(
                  controller: scroll,
                  key: PageStorageKey(
                    'entries-${widget.controller.scope.novelId}-${widget.bookId}',
                  ),
                  padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
                  itemCount: rows.length + 1,
                  itemBuilder: (context, i) {
                    if (i == 0) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FilledButton.icon(
                            key: const Key('entry-add'),
                            style: worldbookButtonStyle(context, primary: true),
                            onPressed: book.writable && !opening && !confirming
                                ? () => edit()
                                : null,
                            icon: const Icon(Icons.add),
                            label: const Text('新增设定'),
                          ),
                          const SizedBox(height: MuseSpacing.s12),
                          Text('常驻在前，组内按拼音／字母排序。多音字采用固定字音；不改变扫描顺序。',
                            style: MuseTypography.caption.copyWith(color: palette.ink2)),
                          if (doc?.loadMode == 'resident') ...[
                            const SizedBox(height: MuseSpacing.s8),
                            const WorldbookNotice(
                              '本书采用常驻加载，条目即使选择关键词模式也可能由书级规则直接加入；仍受启用、延迟、冷却、分组与预算等限制。',
                              tone: MuseStatusTone.neutral,
                            ),
                          ],
                          if (book.busy || book.state == EntryEditorState.loading)
                            const LinearProgressIndicator(),
                          if (book.state != EntryEditorState.clean &&
                              book.state != EntryEditorState.loading &&
                              book.state != EntryEditorState.saving)
                            WorldbookNotice(
                              entryStateMessage(book.state),
                              action: Wrap(children: [
                                if (book.attempt != null &&
                                    (book.state == EntryEditorState.uncertain ||
                                     book.state == EntryEditorState.savedAndRefreshing))
                                  TextButton(
                                    style: worldbookButtonStyle(context),
                                    onPressed: book.verify,
                                    child: const Text('只读核实'),
                                  ),
                                TextButton(
                                  key: const Key('worldbook-detail-reload'),
                                  style: worldbookButtonStyle(context),
                                  onPressed: book.busy ? null : book.load,
                                  child: const Text('重新读取'),
                                ),
                              ]),
                            ),
                          if (book.reconciliation != null)
                            WorldbookNotice(book.reconciliation ==
                                    WorldbookEntryReconcileState.expectedPresent
                                ? '当前资料与本次预期一致；这不代表永久历史只发生过一次。请重新读取后继续。'
                                : '尚未确认本次历史结果。不会自动再次保存，请查看资料后决定。'),
                          if (doc != null && rows.isEmpty) ...[
                            const SizedBox(height: MuseSpacing.s12),
                            MuseSurfaceBox(
                              padding: const EdgeInsets.all(MuseSpacing.s20),
                              child: Text(
                                doc.entryCount == 0 ? '还没有设定，可以新增第一条。' : '没有匹配的设定。',
                                style: MuseTypography.label.copyWith(color: palette.ink2),
                              ),
                            ),
                          ],
                          const SizedBox(height: MuseSpacing.s16),
                        ],
                      );
                    }
                    final row = rows[i - 1];
                    return Padding(
                      key: Key('entry-row-${row.index}'),
                      padding: const EdgeInsets.only(bottom: MuseSpacing.s12),
                      child: MuseSurfaceBox(
                        child: Material(
                          type: MaterialType.transparency,
                          child: InkWell(
                            borderRadius: MuseRadii.cardBorder,
                            highlightColor: palette.surfaceHover,
                            splashFactory: NoSplash.splashFactory,
                            onTap: opening || book.busy || confirming
                                ? null
                                : () => edit(row.index),
                            child: Padding(
                              padding: const EdgeInsets.all(MuseSpacing.s16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(row.title,
                                    style: MuseTypography.cardTitle.copyWith(color: palette.ink)),
                                  const SizedBox(height: MuseSpacing.s8),
                                  Text(row.content,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: MuseTypography.body.copyWith(color: palette.ink2)),
                                  if (row.compatible)
                                    Text('兼容资料 · 请查看实际规则与限制',
                                      style: MuseTypography.caption.copyWith(color: palette.ink2)),
                                  Wrap(
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    spacing: MuseSpacing.s12,
                                    children: [
                                      Text(
                                        '${row.group == 0 ? '常驻' : row.group == 1 ? '关键词触发' : '触发方式未知'} · ${row.enabled ? '已启用' : '已停用'}',
                                        style: MuseTypography.label.copyWith(color: palette.ink2),
                                      ),
                                      Semantics(
                                        label: row.title,
                                        child: Switch(
                                          key: Key('entry-switch-${row.index}'),
                                          materialTapTargetSize: MaterialTapTargetSize.padded,
                                          value: row.enabled,
                                          onChanged: book.writable && !opening && !confirming
                                              ? (value) => book.setEnabled(row.index, value)
                                              : null,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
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
        ),
      ),
    );
  }

  @override
  void dispose() {
    book.removeListener(changed);
    book.release();
    search.dispose();
    scroll.dispose();
    super.dispose();
  }
}
