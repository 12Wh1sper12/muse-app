import 'package:flutter/material.dart';
import '../../api.dart';
import '../../application/worldbook_management.dart';
import '../components/muse_touch_target.dart';
import '../theme/muse_tokens.dart';
import 'worldbook_widgets.dart';

class WorldbookCopyPage extends StatefulWidget {
  final WorldbookManagementController controller;
  final ManagedWorldbookSummary? source;
  const WorldbookCopyPage({super.key, required this.controller, this.source});
  @override
  State<WorldbookCopyPage> createState() => _WorldbookCopyPageState();
}

class _WorldbookCopyPageState extends State<WorldbookCopyPage> {
  final search = TextEditingController();
  List<Map<String, dynamic>>? novels;
  List<ManagedWorldbookSummary>? sources;
  ManagedWorldbookSummary? source;
  Map<String, dynamic>? target;
  String? error;
  bool loading = true, submitting = false, terminal = false, confirming = false;
  int epoch = 0;
  @override
  void initState() {
    super.initState();
    source = widget.source;
    if (widget.controller.scope.novelId != null) {
      target = {
        'id': widget.controller.scope.novelId,
        'name': widget.controller.novelName
      };
    }
    load();
  }

  Future<void> load() async {
    final current = ++epoch;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      if (widget.source == null) {
        final rows = await widget.controller.access
            .inspect(const WorldbookManagementScope.global());
        if (!mounted || current != epoch) return;
        sources = rows;
      } else {
        final rows = await widget.controller.access.novels();
        if (!mounted || current != epoch) return;
        novels = rows;
      }
    } catch (_) {
      if (!mounted || current != epoch) return;
      error = '选择列表读取失败，请重试。';
    }
    if (mounted && current == epoch) setState(() => loading = false);
  }

  Future<void> copy() async {
    if (submitting ||
        terminal ||
        confirming ||
        source == null ||
        target == null) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    confirming = true;
    final selectedSource = source!;
    final selectedTarget = Map<String, dynamic>.of(target!);
    final confirmed = await worldbookConfirm(context,
        title: '确认复制到小说',
        message: '原件：${selectedSource.name}\n原件 ID：${selectedSource.id}\n\n'
            '目标小说：${selectedTarget['name']}\n小说 ID：${selectedTarget['id']}\n\n'
            '$worldbookCopyExplanation',
        confirm: '确认复制',
        confirmKey: const Key('worldbook-copy-confirm'));
    confirming = false;
    if (!mounted || !confirmed) return;
    setState(() => submitting = true);
    final receipt = await widget.controller
        .copy(selectedSource, selectedTarget['id'] as String);
    if (!mounted) return;
    if (receipt.status == WorldbookWriteStatus.success) {
      setState(() => submitting = false);
      Navigator.pop(context);
    } else {
      setState(() {
        submitting = false;
        terminal = receipt.status == WorldbookWriteStatus.uncertain;
        error = widget.controller.notice ?? '当前资料不可复制，请返回列表重新读取。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final query = search.text.trim().toLowerCase();
    final filteredSources =
        sources?.where((s) => s.name.toLowerCase().contains(query)).toList();
    final filteredNovels = novels
        ?.where((n) => (n['name'] as String).toLowerCase().contains(query))
        .toList();
    final ready = source != null && target != null;
    return PopScope(
      canPop: !submitting,
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: worldbookAppBar(context, '复制世界书'),
        body: worldbookBody(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s20),
                  children: [
                    Text(
                      widget.source == null
                          ? '复制到：${widget.controller.novelName}\n当前小说私有副本'
                          : '全局原件：${widget.source!.name}',
                      style: MuseTypography.body.copyWith(color: palette.ink),
                    ),
                    const SizedBox(height: MuseSpacing.s16),
                    Text(worldbookCopyExplanation, style: MuseTypography.label.copyWith(color: palette.ink2)),
                    const SizedBox(height: MuseSpacing.s16),
                    worldbookFieldLabel(
                      context,
                      label: widget.source == null ? '搜索全局原件' : '搜索目标小说',
                      child: TextField(
                        key: const Key('worldbook-copy-search'),
                        controller: search,
                        enabled: !submitting,
                        onChanged: (_) => setState(() {}),
                        style: MuseTypography.body.copyWith(color: palette.ink),
                        decoration: worldbookFieldDecoration(
                          context,
                          prefixIcon: Icon(Icons.search, color: palette.ink2),
                        ),
                      ),
                    ),
                    const SizedBox(height: MuseSpacing.s16),
                    if (loading || submitting) const LinearProgressIndicator(),
                    if (error != null)
                      WorldbookNotice(
                        error!,
                        tone: MuseStatusTone.danger,
                        action: terminal
                            ? null
                            : TextButton(
                                style: worldbookButtonStyle(context),
                                onPressed: submitting || loading ? null : load,
                                child: const Text('重新读取选择列表'),
                              ),
                      ),
                    if (filteredSources?.isEmpty == true || filteredNovels?.isEmpty == true)
                      Text('没有可选择的资料。请检查搜索或返回。', style: MuseTypography.label.copyWith(color: palette.ink2)),
                    for (final book in filteredSources ?? <ManagedWorldbookSummary>[])
                      WorldbookTile(
                        key: Key('copy-source-${book.id}'),
                        book: book,
                        selected: source?.id == book.id,
                        onTap: submitting || terminal || book.issues.isNotEmpty
                            ? null
                            : () => setState(() => source = book),
                      ),
                    for (final novel in filteredNovels ?? <Map<String, dynamic>>[])
                      Padding(
                        padding: const EdgeInsets.only(bottom: MuseSpacing.s8),
                        child: MuseSurfaceBox(
                          color: target?['id'] == novel['id'] ? palette.surfaceHover : null,
                          child: Material(
                            type: MaterialType.transparency,
                            child: ListTile(
                              key: Key('copy-target-${novel['id']}'),
                              minTileHeight: 72,
                              selected: target?['id'] == novel['id'],
                              title: Text(novel['name'] as String, style: MuseTypography.body.copyWith(color: palette.ink)),
                              subtitle: Text('小说 ID：${novel['id']}', style: MuseTypography.caption.copyWith(color: palette.ink2)),
                              trailing: target?['id'] == novel['id']
                                  ? Icon(Icons.check_circle_outline, color: palette.ink)
                                  : null,
                              onTap: submitting || terminal
                                  ? null
                                  : () => setState(() => target = novel),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              ColoredBox(
                color: palette.canvas,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (ready) ...[
                        Text('已选择：${source!.name}\n复制到：${target!['name']}',
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: MuseTypography.label.copyWith(color: palette.ink2)),
                        const SizedBox(height: MuseSpacing.s8),
                      ],
                      FilledButton(
                        key: const Key('worldbook-copy-submit'),
                        style: worldbookButtonStyle(context, primary: true, height: 48),
                        onPressed: loading || submitting || terminal || !ready ? null : copy,
                        child: Text(submitting ? '正在复制…' : '下一步：确认复制'),
                      ),
                      TextButton(
                        style: worldbookButtonStyle(context),
                        onPressed: submitting ? null : () => Navigator.pop(context),
                        child: Text(terminal ? '返回列表核实' : '取消'),
                      ),
                    ],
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
    ++epoch;
    search.dispose();
    super.dispose();
  }
}
