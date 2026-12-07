import 'package:flutter/material.dart';
import '../../api.dart';
import '../../application/worldbook_management.dart';
import '../components/muse_touch_target.dart';
import '../theme/muse_tokens.dart';
import 'worldbook_create_page.dart';
import 'worldbook_copy_page.dart';
import 'worldbook_detail_page.dart';
import 'worldbook_import_page.dart';
import 'worldbook_generate_page.dart';
import 'worldbook_widgets.dart';

class WorldbookManagementPage extends StatefulWidget {
  final ApiClient api;
  final bool embedded;
  final WorldbookManagementScope scope;
  final String? novelName;
  final WorldbookManagementAccess? access;
  const WorldbookManagementPage(
      {super.key,
      required this.api,
      required this.scope,
      this.embedded = false,
      this.novelName,
      this.access});
  @override
  State<WorldbookManagementPage> createState() =>
      _WorldbookManagementPageState();
}

class _WorldbookManagementPageState extends State<WorldbookManagementPage> {
  late WorldbookManagementController controller;
  final search = TextEditingController();
  ScrollController scroll = ScrollController();
  bool opening = false;
  @override
  void initState() {
    super.initState();
    bind();
  }

  void bind() {
    controller = WorldbookManagementController(
        scope: widget.scope,
        novelName: widget.novelName,
        access: widget.access ?? WorldbookManagementAccess(widget.api));
    controller.addListener(changed);
    controller.refresh();
  }

  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(WorldbookManagementPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope.novelId != widget.scope.novelId ||
        oldWidget.api != widget.api ||
        oldWidget.access != widget.access) {
      controller.removeListener(changed);
      controller.dispose();
      search.clear();
      final previousScroll = scroll;
      scroll = ScrollController();
      WidgetsBinding.instance
          .addPostFrameCallback((_) => previousScroll.dispose());
      opening = false;
      bind();
    }
  }

  Future<void> open(Widget page) async {
    if (opening || controller.busy) return;
    final owner = controller;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => opening = true);
    try {
      final route = MaterialPageRoute<void>(builder: (_) => page);
      await Navigator.push(context, route);
      await route.completed;
    } finally {
      if (mounted && identical(owner, controller)) {
        FocusManager.instance.primaryFocus?.unfocus();
        setState(() => opening = false);
        await controller.refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final rows = c.visible;
    final palette = MusePaletteTheme.of(context);
    final novelId = c.scope.novelId;
    final refreshButton = IconButton(
      key: const Key('worldbooks-refresh'),
      tooltip: '刷新世界书',
      constraints: worldbookIconConstraints,
      style: worldbookIconStyle(context),
      onPressed: c.busy || c.scopeInvalid ? null : c.refresh,
      icon: const Icon(Icons.refresh, size: 20),
    );
    return PopScope(
      canPop: !c.busy,
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: widget.embedded
            ? null
            : worldbookAppBar(
                context,
                novelId == null ? '世界书' : '本小说世界书',
                actions: [refreshButton],
              ),
        body: worldbookBody(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: widget.embedded ? MuseSpacing.s4 : MuseSpacing.s12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c.owner,
                          key: const Key('worldbooks-owner'),
                          style: MuseTypography.label.copyWith(color: palette.ink)),
                        const SizedBox(height: MuseSpacing.s4),
                        Text(
                          novelId == null
                              ? '全局原件可复制到小说，供各作品独立使用。'
                              : '仅管理当前小说的私有资料，不依赖游戏会话。',
                          style: MuseTypography.caption.copyWith(color: palette.ink2),
                        ),
                      ],
                    ),
                  ),
                  if (widget.embedded) refreshButton,
                ],
              ),
              const SizedBox(height: MuseSpacing.s12),
              WorldbookSearchField(
                fieldKey: const Key('worldbooks-search'),
                controller: search,
                onChanged: c.search,
                label: '搜索世界书名称',
                suffixIcon: IconButton(
                  tooltip: '清除世界书搜索',
                  constraints: worldbookIconConstraints,
                  style: worldbookIconStyle(context),
                  onPressed: () {
                    search.clear();
                    c.search('');
                  },
                  icon: Icon(Icons.close, color: palette.ink2),
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: c.refresh,
                  child: ListView.builder(
                    key: PageStorageKey('worldbooks-${c.scope.novelId ?? 'global'}'),
                    controller: scroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s16),
                    itemCount: rows.length + 1,
                    itemBuilder: (context, index) {
                      if (index > 0) {
                        final book = rows[index - 1];
                        return WorldbookTile(
                          key: Key('worldbook-${book.id}'),
                          book: book,
                          selected: c.lastReturnedId == book.id,
                          onTap: opening || c.busy || c.scopeInvalid
                              ? null
                              : () => open(WorldbookDetailPage(controller: c, bookId: book.id)),
                        );
                      }
                      final canOpen = c.canWrite && !opening;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: MuseSpacing.s8,
                            runSpacing: MuseSpacing.s8,
                            children: [
                              FilledButton.icon(
                                key: const Key('worldbooks-create'),
                                style: worldbookButtonStyle(context, primary: true),
                                onPressed: canOpen
                                    ? () => open(WorldbookCreatePage(controller: c))
                                    : null,
                                icon: const Icon(Icons.add),
                                label: const Text('新建空世界书'),
                              ),
                              if (novelId == null)
                                OutlinedButton.icon(
                                  key: const Key('worldbooks-import'),
                                  style: worldbookButtonStyle(context, secondary: true),
                                  onPressed: canOpen
                                      ? () => open(WorldbookImportPage(api: widget.api))
                                      : null,
                                  icon: const Icon(Icons.file_upload_outlined),
                                  label: const Text('导入 JSON'),
                                )
                              else ...[
                                OutlinedButton.icon(
                                  key: const Key('worldbooks-copy'),
                                  style: worldbookButtonStyle(context, secondary: true),
                                  onPressed: canOpen
                                      ? () => open(WorldbookCopyPage(controller: c))
                                      : null,
                                  icon: const Icon(Icons.copy_outlined),
                                  label: const Text('从资料库复制'),
                                ),
                                FilledButton.icon(
                                  key: const Key('worldbooks-ai-generate'),
                                  style: worldbookButtonStyle(context, secondary: true),
                                  onPressed: canOpen
                                      ? () => open(WorldbookGeneratePage(
                                            api: widget.api,
                                            novelId: novelId,
                                            novelName: widget.novelName ?? novelId,
                                            onOpenDetail: (bookId) async {
                                              if (!mounted) return;
                                              await Navigator.of(context).pushReplacement(
                                                MaterialPageRoute<void>(
                                                  builder: (_) => WorldbookDetailPage(
                                                    controller: controller,
                                                    bookId: bookId,
                                                  ),
                                                ),
                                              );
                                            },
                                          ))
                                      : null,
                                  icon: const Icon(Icons.auto_awesome),
                                  label: const Text('AI 生成'),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: MuseSpacing.s20),
                          if (c.notice != null)
                            WorldbookNotice(c.notice!, key: const Key('worldbooks-notice')),
                          if (c.readError != null)
                            WorldbookNotice(
                              c.readError!,
                              tone: MuseStatusTone.danger,
                              action: c.scopeInvalid
                                  ? null
                                  : TextButton(
                                      style: worldbookButtonStyle(context),
                                      onPressed: c.loading || c.busy ? null : c.refresh,
                                      child: const Text('重试读取'),
                                    ),
                            ),
                          if (c.loading || c.busy) ...[
                            const LinearProgressIndicator(),
                            const SizedBox(height: MuseSpacing.s16),
                            Text(c.busy ? '正在提交，请等待结果。' : '正在读取…',
                              style: MuseTypography.label.copyWith(color: palette.ink2)),
                          ],
                          if (c.books != null && !c.scopeInvalid && rows.isEmpty)
                            MuseSurfaceBox(
                              padding: const EdgeInsets.all(MuseSpacing.s20),
                              child: Text(
                                c.books!.isEmpty
                                    ? '暂无世界书。可新建空世界书${novelId == null ? '。' : '，或从资料库复制。'}'
                                    : '没有匹配的世界书。可清除搜索，查看全部。',
                                style: MuseTypography.label.copyWith(color: palette.ink2),
                              ),
                            ),
                          const SizedBox(height: MuseSpacing.s12),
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

  @override
  void dispose() {
    controller.removeListener(changed);
    controller.dispose();
    search.dispose();
    scroll.dispose();
    super.dispose();
  }
}
