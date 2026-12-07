import 'package:flutter/material.dart';

import '../../api.dart';
import '../theme/muse_tokens.dart';
import 'worldbook_widgets.dart';

class ManagedSourceSelection extends StatefulWidget {
  final ApiClient api;
  final String novelId, sourceId, cardName;
  const ManagedSourceSelection(
      {super.key,
      required this.api,
      required this.novelId,
      required this.sourceId,
      required this.cardName});
  @override
  State<ManagedSourceSelection> createState() => _ManagedSourceSelectionState();
}

class _ManagedSourceSelectionState extends State<ManagedSourceSelection> {
  late Future<List<ManagedWorldbookSummary>> books = widget.api
      .inspectManagedWorldbooks(WorldbookManagementScope.novel(widget.novelId));
  bool busy = false, uncertain = false;
  int epoch = 0;
  String? error;

  @override
  void didUpdateWidget(ManagedSourceSelection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api ||
        oldWidget.novelId != widget.novelId ||
        oldWidget.sourceId != widget.sourceId) {
      epoch++;
      books = widget.api.inspectManagedWorldbooks(
          WorldbookManagementScope.novel(widget.novelId));
      busy = false;
      uncertain = false;
      error = null;
    }
  }

  Future<void> copy() async {
    if (busy || uncertain) return;
    final ownerEpoch = epoch;
    final api = widget.api;
    final novelId = widget.novelId;
    final sourceId = widget.sourceId;
    setState(() => busy = true);
    var decided = false;
    void decide(BuildContext context, bool value) {
      if (decided) return;
      decided = true;
      Navigator.pop(context, value);
    }

    final palette = MusePaletteTheme.of(context);
    final confirmed = await showDialog<bool>(
        context: context,
        animationStyle: worldbookDialogAnimation(context),
        builder: (context) => AlertDialog(
              backgroundColor: palette.surface,
              surfaceTintColor: Colors.transparent,
              shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
              titleTextStyle: MuseTypography.sectionTitle.copyWith(color: palette.ink),
              contentTextStyle: MuseTypography.body.copyWith(color: palette.ink2),
              scrollable: true,
              title: const Text('复制全局书到当前小说'),
              content: Text(
                  '${widget.cardName}\n原件 ID ${widget.sourceId}\n将创建独立私有副本。后续编辑独立保存。'),
              actions: [
                TextButton(
                    style: worldbookButtonStyle(context),
                    onPressed: () => decide(context, false),
                    child: const Text('取消')),
                FilledButton(
                    style: worldbookButtonStyle(context, primary: true),
                    key: const Key('confirm-managed-source-copy'),
                    onPressed: () => decide(context, true),
                    child: const Text('确认复制'))
              ],
            ));
    if (!mounted || ownerEpoch != epoch) return;
    if (confirmed != true) {
      setState(() => busy = false);
      return;
    }
    try {
      final id = await api.copyGlobalWorldbookToNovel(
          novelId: novelId, sourceId: sourceId);
      if (mounted && ownerEpoch == epoch) {
        Navigator.pop(context, (id: id, copied: true));
      }
    } catch (_) {
      if (mounted && ownerEpoch == epoch) {
        setState(() {
          busy = false;
          uncertain = true;
          error = '私有书复制结果暂时无法核实，会话尚未创建/关联。请在本小说世界书管理中核对后再选择。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
        scrollable: true,
        title: Text('选择本小说世界书', style: MuseTypography.sectionTitle.copyWith(color: palette.ink)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${widget.cardName} 的内嵌来源需要选择本小说私有书。', style: MuseTypography.body.copyWith(color: palette.ink2)),
            FutureBuilder<List<ManagedWorldbookSummary>>(
              future: books,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const WorldbookNotice(
                    '私有书列表读取失败，请取消后重试。',
                    tone: MuseStatusTone.danger,
                  );
                }
                if (!snapshot.hasData) return const LinearProgressIndicator();
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final book in snapshot.data!.where((book) => book.issues.isEmpty))
                      Material(
                        type: MaterialType.transparency,
                        child: ListTile(
                          key: ValueKey('managed-source-${book.id}'),
                          minTileHeight: 72,
                          title: Text(book.name, style: MuseTypography.body.copyWith(color: palette.ink)),
                          subtitle: Text(book.id, style: MuseTypography.caption.copyWith(color: palette.ink2)),
                          enabled: !busy,
                          onTap: () {
                            if (busy) return;
                            setState(() => busy = true);
                            Navigator.pop(context, (id: book.id, copied: false));
                          },
                        ),
                      ),
                  ],
                );
              },
            ),
            if (busy) const LinearProgressIndicator(),
            if (error != null) WorldbookNotice(error!, tone: MuseStatusTone.danger),
            const SizedBox(height: MuseSpacing.s8),
            OutlinedButton(
              key: const Key('copy-managed-source'),
              style: worldbookButtonStyle(context, secondary: true),
              onPressed: busy || uncertain ? null : copy,
              child: const Text('复制对应全局书到本小说并使用'),
            ),
          ],
        ),
        actions: [
          TextButton(
            style: worldbookButtonStyle(context),
            onPressed: busy ? null : () => Navigator.pop(context),
            child: const Text('取消来源选择'),
          ),
        ],
      ),
    );
  }
}
