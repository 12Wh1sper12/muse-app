import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/worldbook_generation_session.dart';
import '../../core/worldbook_generation_protocol.dart';
import '../components/muse_form_primitives.dart';
import '../components/muse_touch_target.dart';
import '../theme/muse_tokens.dart';
import 'worldbook_widgets.dart';

class WorldbookGeneratePage extends StatefulWidget {
  final ApiClient api;
  final String novelId;
  final String novelName;
  final Future<void> Function(String bookId)? onOpenDetail;
  const WorldbookGeneratePage({
    super.key,
    required this.api,
    required this.novelId,
    required this.novelName,
    this.onOpenDetail,
  });

  @override
  State<WorldbookGeneratePage> createState() => _WorldbookGeneratePageState();
}

class _WorldbookGeneratePageState extends State<WorldbookGeneratePage> {
  late final WorldbookGenerationController controller;
  final description = TextEditingController();
  final bookName = TextEditingController();
  bool dirty = false;

  @override
  void initState() {
    super.initState();
    bookName.text = '${widget.novelName} · AI 世界书';
    controller = WorldbookGenerationController(
      api: widget.api,
      novelId: widget.novelId,
      novelName: widget.novelName,
    )..addListener(changed);
    controller.refreshOutbound();
  }

  void changed() {
    if (mounted) setState(() {});
  }

  bool get descriptionReady => description.text.trim().isNotEmpty;

  Future<void> start() async {
    FocusManager.instance.primaryFocus?.unfocus();
    dirty = true;
    await controller.generate(description: description.text);
  }

  Future<void> commit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final receipt = await controller.commit(name: bookName.text);
    final id = receipt.id;
    if (receipt.status == WorldbookCommitStatus.saved &&
        id != null &&
        widget.onOpenDetail != null) {
      await widget.onOpenDetail!(id);
    }
  }

  Future<void> leave() async {
    if (!dirty || controller.state == WorldbookGenerationState.saved) {
      if (mounted) Navigator.pop(context);
      return;
    }
    final palette = MusePaletteTheme.of(context);
    final discard = await showDialog<bool>(
          context: context,
          animationStyle: worldbookDialogAnimation(context),
          builder: (context) => AlertDialog(
            backgroundColor: palette.surface,
            surfaceTintColor: Colors.transparent,
            shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
            titleTextStyle: MuseTypography.sectionTitle.copyWith(color: palette.ink),
            contentTextStyle: MuseTypography.body.copyWith(color: palette.ink2),
            scrollable: true,
            title: const Text('放弃生成？'),
            content: const Text('尚未保存的候选世界书会被丢弃。'),
            actions: [
              TextButton(
                  style: worldbookButtonStyle(context),
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('继续编辑')),
              FilledButton(
                  style: worldbookButtonStyle(context, primary: true),
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('放弃')),
            ],
          ),
        ) ??
        false;
    if (discard && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final c = controller;
    final generating = c.canCancel;
    final preview = c.state == WorldbookGenerationState.preview ||
        c.state == WorldbookGenerationState.committing ||
        c.state == WorldbookGenerationState.saved;
    return PopScope(
      canPop:
          !generating && (!dirty || c.state == WorldbookGenerationState.saved),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) leave();
      },
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: worldbookAppBar(
          context,
          preview ? '预览 AI 世界书' : 'AI 生成世界书',
          leading: IconButton(
              tooltip: '返回',
              constraints: worldbookIconConstraints,
              style: worldbookIconStyle(context),
              onPressed: generating ? null : leave,
              icon: const Icon(Icons.arrow_back)),
        ),
        body: worldbookBody(
          context,
          child: preview ? _preview(c) : _settings(c, generating),
        ),
      ),
    );
  }

  Widget _settings(WorldbookGenerationController c, bool generating) {
    final palette = MusePaletteTheme.of(context);
    final bodyStyle = MuseTypography.body.copyWith(color: palette.ink);
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s16),
      children: [
        Text('小说私有 · ${widget.novelName}',
          style: MuseTypography.label.copyWith(color: palette.ink2)),
        const SizedBox(height: MuseSpacing.s8),
        Text(
          '先描述这次想补充的世界设定。\n'
          '生成期间不会写入世界书，\n'
          '确认后才会一次保存。',
          style: bodyStyle,
        ),
        const SizedBox(height: MuseSpacing.s20),
        worldbookFieldLabel(
          context,
          label: '本次描述（必填）',
          child: TextField(
            key: const Key('worldbook-ai-description'),
            controller: description,
            enabled: !generating,
            minLines: 4,
            maxLines: null,
            onChanged: (_) => setState(() => dirty = true),
            style: bodyStyle,
            decoration: worldbookFieldDecoration(
              context,
              hint: '例如：补充城邦的政治结构与禁忌。',
            ),
          ),
        ),
        const SizedBox(height: MuseSpacing.s16),
        MuseSectionGroup(
          title: '可选资料',
          showDividers: false,
          children: [
            _materialOption(
              title: '故事简介',
              subtitle: '读取当前小说的故事简介',
              value: c.includeStoryDescription,
              onChanged: generating ? null : (value) {
                c.includeStoryDescription = value ?? false;
                c.refreshOutbound();
              },
            ),
            _materialOption(
              title: '人物设定',
              subtitle: '仅发送当前小说的人物白名单字段',
              value: c.includeCharacters,
              onChanged: generating ? null : (value) {
                c.includeCharacters = value ?? false;
                c.refreshOutbound();
              },
            ),
            _materialOption(
              title: '已有小说私有世界书',
              subtitle: '全局世界书不会被选入',
              value: c.includeExistingWorldbooks,
              onChanged: generating ? null : (value) {
                c.includeExistingWorldbooks = value ?? false;
                c.refreshOutbound();
              },
            ),
          ],
        ),
        const SizedBox(height: MuseSpacing.s16),
        _outboundCard(c),
        const SizedBox(height: MuseSpacing.s12),
        if (c.error != null)
          WorldbookNotice(c.error!, tone: MuseStatusTone.danger),
        if (generating) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: MuseSpacing.s12),
          Text('正在生成候选世界书…', style: bodyStyle),
          const SizedBox(height: MuseSpacing.s4),
          Text(
            _generationProgress(c),
            key: const Key('worldbook-ai-generation-progress'),
            style: MuseTypography.label.copyWith(color: palette.ink2),
          ),
          const SizedBox(height: MuseSpacing.s8),
          OutlinedButton(
            style: worldbookButtonStyle(context, secondary: true, height: 48),
            onPressed: c.cancel,
            child: const Text('取消生成'),
          ),
        ] else
          FilledButton.icon(
            key: const Key('worldbook-ai-generate'),
            style: worldbookButtonStyle(context, primary: true, height: 48),
            onPressed: descriptionReady ? start : null,
            icon: const Icon(Icons.auto_awesome),
            label: const Text('开始生成'),
          ),
      ],
    );
  }

  Widget _materialOption({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool?>? onChanged,
  }) {
    final palette = MusePaletteTheme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: CheckboxListTile(
        value: value,
        onChanged: onChanged,
        title: Text(title, style: MuseTypography.body.copyWith(color: palette.ink)),
        subtitle: Text(subtitle,
          style: MuseTypography.caption.copyWith(color: palette.ink2)),
      ),
    );
  }

  /// Stage line for the in-memory stream. [partial] is already updated per
  /// token and never written to the database; this only counts it.
  String _generationProgress(WorldbookGenerationController c) {
    if (c.state == WorldbookGenerationState.parsing) return '正在整理候选条目…';
    final received = c.partial.runes.length;
    if (received == 0) return '正在等待模型返回';
    return '已收到 $received 字';
  }

  Widget _outboundCard(WorldbookGenerationController c) {
    final palette = MusePaletteTheme.of(context);
    final info = c.outbound;
    final requiredText = info?.requiredMaterials.join('、') ?? '小说名称、本次描述';
    final optionalText = info == null
        ? '读取中'
        : info.optionalMaterials.isEmpty
            ? '无（只发送必发内容）'
            : info.optionalMaterials.join('、');
    final providerColors = info == null
        ? MuseSemanticColor(
            fg: palette.ink2,
            mark: palette.ink2,
            tint: palette.ink.withValues(alpha: 0.06),
          )
        : info.modelConfigured ? palette.ok : palette.danger;
    final providerIcon = info == null
        ? Icons.info_outline
        : info.modelConfigured ? Icons.check_circle_outline : Icons.error_outline;
    final detailStyle = MuseTypography.label.copyWith(color: palette.ink2);
    return MuseSurfaceBox(
      key: const Key('worldbook-ai-outbound'),
      padding: const EdgeInsets.all(MuseSpacing.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('本次外发', style: MuseTypography.cardTitle.copyWith(color: palette.ink)),
          const SizedBox(height: MuseSpacing.s8),
          DecoratedBox(
            decoration: BoxDecoration(
              color: Color.alphaBlend(providerColors.tint, palette.surface),
              borderRadius: MuseRadii.fieldBorder,
            ),
            child: Padding(
              padding: const EdgeInsets.all(MuseSpacing.s8),
              child: Row(
                children: [
                  Icon(providerIcon, color: providerColors.mark, size: 16),
                  const SizedBox(width: MuseSpacing.s8),
                  Expanded(
                    child: Text(
                      info == null
                          ? '正在读取模型配置…'
                          : info.modelConfigured
                              ? '发送至：${info.provider} · ${info.model}'
                              : '尚未配置默认模型：不会发起请求',
                      key: const Key('worldbook-ai-provider'),
                      style: MuseTypography.label.copyWith(color: providerColors.fg),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: MuseSpacing.s8),
          Text('必发：$requiredText', style: detailStyle),
          Text('可选资料：$optionalText',
            key: const Key('worldbook-ai-optional'), style: detailStyle),
        ],
      ),
    );
  }

  Widget _preview(WorldbookGenerationController c) {
    final palette = MusePaletteTheme.of(context);
    final editable = c.state == WorldbookGenerationState.preview;
    final allSelected =
        c.candidates.isNotEmpty && c.selected.length == c.candidates.length;
    return Column(children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s16),
          children: [
            worldbookFieldLabel(
              context,
              label: '世界书名称',
              child: TextField(
                controller: bookName,
                enabled: editable,
                onChanged: (_) => dirty = true,
                style: MuseTypography.body.copyWith(color: palette.ink),
                decoration: worldbookFieldDecoration(context),
              ),
            ),
            const SizedBox(height: MuseSpacing.s8),
            Row(children: [
              Checkbox(
                key: const Key('worldbook-ai-select-all-checkbox'),
                tristate: true,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                value: c.selected.isEmpty
                    ? false
                    : allSelected
                        ? true
                        : null,
                onChanged: editable ? (v) => c.selectAll(v ?? false) : null,
              ),
              Expanded(
                child: Text('${c.selected.length}/${c.candidates.length} 条将被创建',
                    style: MuseTypography.label.copyWith(color: palette.ink2)),
              ),
            ]),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(spacing: MuseSpacing.s4, children: [
                TextButton(
                    key: const Key('worldbook-ai-select-all'),
                    style: worldbookButtonStyle(context),
                    onPressed: editable ? () => c.selectAll(true) : null,
                    child: const Text('全选')),
                TextButton(
                    key: const Key('worldbook-ai-select-none'),
                    style: worldbookButtonStyle(context),
                    onPressed: editable ? () => c.selectAll(false) : null,
                    child: const Text('取消全选')),
              ]),
            ),
            const SizedBox(height: MuseSpacing.s12),
            for (var i = 0; i < c.candidates.length; i++)
              _CandidateEditor(
                key: ValueKey('candidate-$i'),
                index: i,
                item: c.candidates[i],
                editable: editable,
                selected: c.selected.contains(i),
                canDelete: true,
                onSelected: (value) => c.setSelected(i, value),
                onChanged: (value) => c.updateCandidate(i, value),
                onMode: (mode) => c.setCandidateMode(i, mode),
                onKeywords: (keywords) => c.setCandidateKeywords(i, keywords),
                onEnabled: (enabled) => c.setCandidateEnabled(i, enabled),
                onDelete: () => c.removeCandidate(i),
              ),
            if (c.editError != null)
              WorldbookNotice(c.editError!, tone: MuseStatusTone.danger),
            if (c.error != null)
              WorldbookNotice(c.error!, tone: MuseStatusTone.danger),
            if (c.commitStatus == WorldbookCommitStatus.uncertain &&
                c.uncertainCandidates.isNotEmpty)
              WorldbookNotice('只读核实到的候选 ID：${c.uncertainCandidates.join('、')}'),
          ],
        ),
      ),
      ColoredBox(
        color: palette.canvas,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (c.state == WorldbookGenerationState.committing)
              const LinearProgressIndicator(),
            if (c.commitStatus == WorldbookCommitStatus.uncertain)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                    key: const Key('worldbook-ai-recheck'),
                    style: worldbookButtonStyle(context, secondary: true, height: 48),
                    onPressed: c.recheckUncertain,
                    child: const Text('只读核实已保存结果')),
              ),
            if (c.commitStatus == WorldbookCommitStatus.uncertain)
              const SizedBox(height: MuseSpacing.s8),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('worldbook-ai-save'),
                style: worldbookButtonStyle(context, primary: true, height: 48),
                onPressed: c.canCommit ? commit : null,
                child: Text(c.state == WorldbookGenerationState.committing
                    ? '正在创建…'
                    : c.state == WorldbookGenerationState.saved
                        ? '已创建'
                        : c.commitStatus == WorldbookCommitStatus.uncertain
                            ? '结果不明，禁止重复提交'
                            : '创建本小说世界书（${c.selected.length} 条）'),
              ),
            ),
          ]),
        ),
      ),
    ]);
  }

  @override
  void dispose() {
    controller.removeListener(changed);
    controller.dispose();
    description.dispose();
    bookName.dispose();
    super.dispose();
  }
}

class _CandidateEditor extends StatefulWidget {
  final int index;
  final WorldbookGenerationCandidate item;
  final bool editable;
  final bool selected;
  final bool canDelete;
  final ValueChanged<bool> onSelected;
  final ValueChanged<WorldbookGenerationCandidate> onChanged;
  final ValueChanged<String> onMode;
  final ValueChanged<List<String>> onKeywords;
  final ValueChanged<bool> onEnabled;
  final VoidCallback onDelete;

  const _CandidateEditor({
    super.key,
    required this.index,
    required this.item,
    required this.editable,
    required this.selected,
    required this.canDelete,
    required this.onSelected,
    required this.onChanged,
    required this.onMode,
    required this.onKeywords,
    required this.onEnabled,
    required this.onDelete,
  });

  @override
  State<_CandidateEditor> createState() => _CandidateEditorState();
}

/// Keeps a short keyword on one line. Longer keywords still break by
/// character so a 32-character keyword cannot overflow the card.
String _keepPhrase(String text) {
  if (text.runes.length > 8) return text;
  return text.split('').join('\u2060');
}

class _CandidateEditorState extends State<_CandidateEditor> {
  late final TextEditingController title;
  late final TextEditingController content;
  late final TextEditingController keywords;
  final titleFocus = FocusNode();
  final contentFocus = FocusNode();
  final keywordsFocus = FocusNode();
  bool expanded = false;

  @override
  void initState() {
    super.initState();
    title = TextEditingController(text: widget.item.title);
    content = TextEditingController(text: widget.item.content);
    keywords = TextEditingController(text: widget.item.keywords.join('，'));
  }

  @override
  void didUpdateWidget(covariant _CandidateEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync(title, titleFocus, widget.item.title);
    _sync(content, contentFocus, widget.item.content);
    _sync(keywords, keywordsFocus, widget.item.keywords.join('，'));
  }

  void _sync(TextEditingController controller, FocusNode focus, String value) {
    if (controller.text == value || focus.hasFocus) return;
    controller.text = value;
  }

  static List<String> _splitKeywords(String raw) => [
        for (final part in raw.split(RegExp(r'[,，、\n]')))
          if (part.trim().isNotEmpty) part.trim(),
      ];

  @override
  void dispose() {
    title.dispose();
    content.dispose();
    keywords.dispose();
    titleFocus.dispose();
    contentFocus.dispose();
    keywordsFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final editable = widget.editable;
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final bodyStyle = MuseTypography.body.copyWith(color: palette.ink);
    return Padding(
      padding: const EdgeInsets.only(bottom: MuseSpacing.s12),
      child: MuseSurfaceBox(
        child: Material(
          type: MaterialType.transparency,
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            expansionAnimationStyle: AnimationStyle(duration: duration),
            tilePadding: const EdgeInsets.symmetric(horizontal: MuseSpacing.s8),
            onExpansionChanged: (value) => setState(() => expanded = value),
            trailing: SizedBox.square(
              dimension: 44,
              child: AnimatedRotation(
                turns: expanded ? 0.5 : 0,
                duration: duration,
                child: Icon(Icons.expand_more, color: palette.ink2),
              ),
            ),
            leading: Checkbox(
              materialTapTargetSize: MaterialTapTargetSize.padded,
              value: widget.selected,
              onChanged: editable ? (value) => widget.onSelected(value ?? false) : null,
            ),
            title: Text(item.title,
              style: MuseTypography.cardTitle.copyWith(color: palette.ink)),
            subtitle: Text(
              item.constant
                  ? '常驻条目 · ${item.enabled ? '启用' : '停用'}'
                  : '关键词 · ${item.keywords.map(_keepPhrase).join('、')}',
              style: MuseTypography.caption.copyWith(color: palette.ink2),
            ),
            childrenPadding: const EdgeInsets.fromLTRB(
              MuseSpacing.s12, 0, MuseSpacing.s12, MuseSpacing.s12,
            ),
            children: [
              worldbookFieldLabel(
                context,
                label: '标题',
                child: TextFormField(
                  key: Key('worldbook-ai-title-${widget.index}'),
                  controller: title,
                  focusNode: titleFocus,
                  enabled: editable,
                  style: bodyStyle,
                  decoration: worldbookFieldDecoration(context),
                  onChanged: (value) => widget.onChanged(item.copyWith(title: value)),
                ),
              ),
              const SizedBox(height: MuseSpacing.s12),
              worldbookFieldLabel(
                context,
                label: '内容',
                child: TextFormField(
                  key: Key('worldbook-ai-content-${widget.index}'),
                  controller: content,
                  focusNode: contentFocus,
                  enabled: editable,
                  minLines: 3,
                  maxLines: null,
                  style: bodyStyle,
                  decoration: worldbookFieldDecoration(context),
                  onChanged: (value) => widget.onChanged(item.copyWith(content: value)),
                ),
              ),
              const SizedBox(height: MuseSpacing.s12),
              worldbookFieldLabel(
                context,
                label: '关键词',
                child: TextFormField(
                  key: Key('worldbook-ai-keywords-${widget.index}'),
                  controller: keywords,
                  focusNode: keywordsFocus,
                  enabled: editable && !item.constant,
                  style: bodyStyle,
                  decoration: worldbookFieldDecoration(
                    context,
                    hint: item.constant ? '常驻条目不带关键词' : '用逗号分隔，最多 6 个',
                  ),
                  onChanged: (value) => widget.onKeywords(_splitKeywords(value)),
                ),
              ),
              const SizedBox(height: MuseSpacing.s12),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: SegmentedButton<String>(
                  key: Key('worldbook-ai-mode-${widget.index}'),
                  style: worldbookButtonStyle(context, secondary: true).copyWith(
                    backgroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? palette.surfaceHover
                          : palette.surface2,
                    ),
                    shape: const WidgetStatePropertyAll(StadiumBorder()),
                  ),
                  showSelectedIcon: true,
                  segments: const [
                    ButtonSegment(value: 'keyword', label: Text('关键词触发')),
                    ButtonSegment(value: 'constant', label: Text('常驻')),
                  ],
                  selected: {item.mode},
                  onSelectionChanged: editable
                      ? (selection) => widget.onMode(selection.first)
                      : null,
                ),
              ),
              SwitchListTile(
                key: Key('worldbook-ai-enabled-${widget.index}'),
                contentPadding: EdgeInsets.zero,
                title: Text('启用此条', style: bodyStyle),
                value: item.enabled,
                onChanged: editable ? widget.onEnabled : null,
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  key: Key('worldbook-ai-delete-${widget.index}'),
                  style: worldbookButtonStyle(context, destructive: true),
                  onPressed: editable && widget.canDelete ? widget.onDelete : null,
                  icon: Icon(Icons.delete_outline, color: editable && widget.canDelete
                      ? palette.danger.mark : palette.ink2),
                  label: const Text('删除此条'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
