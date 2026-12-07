import 'package:flutter/material.dart';
import '../../api.dart';
import '../../application/worldbook_entry_editor.dart';
import '../../application/worldbook_entry_list.dart';
import '../components/muse_touch_target.dart';
import '../theme/muse_tokens.dart';
import 'worldbook_widgets.dart';

class WorldbookEntryEditorPage extends StatefulWidget {
  final EntryBookController book;
  final int? index;
  final String owner;
  // Deterministic lifecycle seam: awaited after safe leave, before final pop.
  // Production always uses the normal endOfFrame path (null).
  @visibleForTesting
  final Future<void> Function(EntryEditorController)? beforeFinalPop;
  // Synchronous: frozen controller, before leave or the first disabled rebuild.
  @visibleForTesting
  final void Function(EntryEditorController)? afterBeginLeave;
  const WorldbookEntryEditorPage(
      {super.key,
      required this.book,
      this.index,
      required this.owner,
      this.beforeFinalPop,
      this.afterBeginLeave});
  @override
  State<WorldbookEntryEditorPage> createState() =>
      _WorldbookEntryEditorPageState();
}

class _WorldbookEntryEditorPageState extends State<WorldbookEntryEditorPage> {
  late EntryEditorController editor;
  bool allowPop = false,
      leaving = false,
      deleting = false,
      advancedOpen = false;
  @override
  void initState() {
    super.initState();
    editor = EntryEditorController(widget.book, index: widget.index);
    editor.addListener(changed);
  }

  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(WorldbookEntryEditorPage old) {
    super.didUpdateWidget(old);
    if (old.book != widget.book || old.index != widget.index) {
      editor.removeListener(changed);
      editor.dispose();
      editor = EntryEditorController(widget.book, index: widget.index);
      editor.addListener(changed);
      advancedOpen = false;
      allowPop = false;
      leaving = false;
      deleting = false;
    }
  }

  Future<void> pop() async {
    if (!mounted) return;
    final owner = editor;
    owner.beginLeave();
    await widget.beforeFinalPop?.call(owner);
    if (!mounted || !identical(owner, editor)) return;
    setState(() => allowPop = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && identical(owner, editor)) Navigator.pop(context);
  }

  Future<void> back() async {
    if (leaving || deleting) return;
    if (MediaQuery.viewInsetsOf(context).bottom > 0) {
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    final owner = editor;
    setState(() => leaving = true);
    owner.beginLeave();
    widget.afterBeginLeave?.call(owner);
    final safe = await owner.leave();
    if (!mounted || !identical(owner, editor)) return;
    if (safe) {
      await pop();
      return;
    }
    final discard = await worldbookConfirm(context,
        title: '保留草稿还是离开？',
        message:
            '${entryStateMessage(editor.state)}\n\n未保存的草稿会被放弃。已经提交的修改不会撤销；离开页面也不能取消正在提交的操作。',
        confirm: '明确放弃并离开',
        confirmKey: const Key('entry-discard-leave'));
    if (mounted && identical(owner, editor) && discard && !widget.book.busy) {
      await pop();
    } else if (mounted && identical(owner, editor)) {
      owner.cancelLeave();
      setState(() => leaving = false);
    }
  }

  Future<void> reload() async {
    final owner = editor;
    final yes = await worldbookConfirm(context,
        title: '放弃草稿并重新读取？',
        message: '将放弃本页未保存草稿并返回条目列表。已提交的修改不会撤销。重新打开条目后可编辑最新资料。',
        confirm: '放弃并重载');
    if (!mounted || !yes || !identical(owner, editor)) return;
    await owner.discardAndReload();
    if (mounted && identical(owner, editor)) await pop();
  }

  Future<void> preview() async {
    final owner = editor;
    final doc = await widget.book.preview();
    if (!mounted || !identical(owner, editor)) return;
    final palette = MusePaletteTheme.of(context);
    await showDialog<void>(
        context: context,
        animationStyle: worldbookDialogAnimation(context),
        builder: (context) => AlertDialog(
                backgroundColor: palette.surface,
                surfaceTintColor: Colors.transparent,
                shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
                titleTextStyle: MuseTypography.sectionTitle.copyWith(color: palette.ink),
                contentTextStyle: MuseTypography.body.copyWith(color: palette.ink2),
                scrollable: true,
                title: const Text('最新资料（只读）'),
                content: doc == null
                    ? const Text('暂时无法读取最新资料。')
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                            Text(doc.name),
                            const Text('以下为当前整本资料；不会把旧草稿自动覆盖到这些内容。'),
                            for (final row in entryListRows(doc))
                              Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
                                  child: SelectableText(
                                      '${row.index + 1}. ${row.title}\n${row.content}',
                                      style: MuseTypography.body.copyWith(color: palette.ink)))
                          ]),
                actions: [
                  TextButton(
                      style: worldbookButtonStyle(context),
                      onPressed: () => Navigator.pop(context),
                      child: const Text('继续保留草稿'))
                ]));
  }

  Future<void> delete() async {
    if (deleting || leaving) return;
    final owner = editor;
    setState(() => deleting = true);
    if (!await owner.beginDelete()) {
      if (mounted && identical(owner, editor)) setState(() => deleting = false);
      return;
    }
    if (!mounted || !identical(owner, editor)) return;
    final yes = await worldbookConfirm(context,
        title: '删除这条设定？',
        message: '世界书：${owner.base.name}\n归属：${widget.owner}\n'
            '条目名：${owner.text('name').isEmpty ? '未命名条目' : owner.text('name')}\n条目位置：第 ${owner.index! + 1} 条\n\n'
            '${owner.hasUnstoredInput ? '本条未保存草稿将被放弃，不会先保存草稿。\n' : ''}'
            '只删除这一条设定，不删除整本世界书。此操作无法撤销。',
        confirm: '删除这条设定',
        destructive: true,
        confirmKey: const Key('entry-delete-confirm'));
    if (!mounted || !identical(owner, editor)) return;
    if (!yes) {
      owner.cancelDelete();
      setState(() => deleting = false);
      return;
    }
    final success = await owner.deleteConfirmed();
    if (!mounted || !identical(owner, editor)) return;
    setState(() => deleting = false);
    if (success) await pop();
  }

  Widget text(String key, String label, {bool multiline = false}) {
    final owner = editor;
    return EntryTextInput(
        key: Key('entry-field-$key'),
        revision: owner.inputRevision,
        bufferRevision: owner.bufferRevision,
        readCurrentValue: () =>
            key == 'comment' ? owner.memoText() : owner.text(key),
        readCurrentComposing: () => owner.isComposing(key),
        isAcceptingInput: () => owner.acceptsInput && !deleting,
        value: key == 'comment' ? owner.memoText() : owner.text(key),
        label: label,
        enabled: owner.acceptsInput && !deleting,
        minLines: multiline ? 5 : 1,
        onValue: (value, composing) => key == 'comment'
            ? owner.changeMemo(value, composing: composing)
            : owner.change(key, value, composing: composing),
        onComposing: (value) => owner.setComposing(key, value));
  }

  Widget boolean(String key, String label, {String? description}) {
    final palette = MusePaletteTheme.of(context);
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label, style: MuseTypography.body.copyWith(color: palette.ink)),
      subtitle: description == null
          ? null
          : Text(description, style: MuseTypography.caption.copyWith(color: palette.ink2)),
      value: editor.value(key) == true,
      onChanged: !editor.acceptsInput || deleting ? null : (value) => editor.change(key, value),
    );
  }

  Widget number(String key, String label, String explanation,
      {num defaultValue = 0,
      bool integer = true,
      bool positive = false,
      num? max}) {
    final owner = editor;
    final raw = owner.value(key);
    if (raw != null &&
        (raw is! num ||
            !raw.isFinite ||
            integer && raw is! int ||
            key != 'order' && raw < 0)) {
      return WorldbookNotice('$label：历史数值无法安全编辑，保留原值。');
    }
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s8),
        child: EntryTextInput(
            key: Key('entry-field-$key'),
            revision: owner.inputRevision,
            bufferRevision: owner.bufferRevision,
            readCurrentValue: () =>
                owner.numericInputText(key, defaultValue: defaultValue),
            readCurrentComposing: () => owner.isComposing(key),
            isAcceptingInput: () => owner.acceptsInput && !deleting,
            value: owner.numericInputText(key, defaultValue: defaultValue),
            label: label,
            enabled: owner.acceptsInput && !deleting,
            help: explanation,
            numeric: true,
            onValue: (s, composing) {
              final value = integer ? int.tryParse(s) : num.tryParse(s);
              final valid = value != null &&
                  value.isFinite &&
                  (!positive || value > 0) &&
                  (key == 'order' || value >= 0) &&
                  (max == null || value <= max);
              if (valid) {
                owner.change(key, value, composing: composing);
              } else {
                owner.setInvalidNumericInput(
                    key, s, '请填写符合说明的${integer ? '整数' : '数值'}。',
                    composing: composing);
              }
            },
            onComposing: (v) => owner.setComposing(key, v)));
  }

  Widget tags(String key, String label) {
    final owner = editor;
    return _EntryTags(
        key: ValueKey('tags-$key'),
        label: label,
        values: owner.tags(key),
        enabled: owner.acceptsInput && !deleting && owner.tagWritable(key),
        legacy: !owner.tagWritable(key),
        pending: owner.pendingTags[key] ?? '',
        bufferRevision: owner.bufferRevision,
        readCurrentPending: () => owner.pendingTags[key] ?? '',
        readCurrentComposing: () => owner.isComposing('tag-$key'),
        isAcceptingInput: () =>
            owner.acceptsInput && !deleting && owner.tagWritable(key),
        onPending: (text, composing) => owner.rememberTag(key, text, composing),
        onChange: (v) => owner.change(key, v));
  }

  Widget _choice<T>({
    required T value,
    required T? groupValue,
    required Widget title,
    required ValueChanged<T?>? onChanged,
    EdgeInsetsGeometry? contentPadding,
  }) {
    final palette = MusePaletteTheme.of(context);
    final selected = value == groupValue;
    return Semantics(
      checked: selected,
      enabled: onChanged != null,
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding: contentPadding,
          title: title,
          titleTextStyle: MuseTypography.body.copyWith(color: palette.ink),
          leading: Icon(
            selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
            color: selected ? palette.ink : palette.ink3,
          ),
          onTap: onChanged == null ? null : () => onChanged(value),
        ),
      ),
    );
  }

  Widget advanced() {
    final palette = MusePaletteTheme.of(context);
    final keyword = editor.keywordMatching;
    final resident = editor.libraryResident;
    return MuseSurfaceBox(
      key: const ValueKey('entry-advanced-card'),
      child: Material(
        type: MaterialType.transparency,
        child: ExpansionTile(
          key: const Key('entry-advanced'),
          initiallyExpanded: advancedOpen,
          onExpansionChanged: (value) => advancedOpen = value,
          shape: const Border(),
          collapsedShape: const Border(),
          expansionAnimationStyle: AnimationStyle(
            duration: MuseMotion.resolve(context, MuseMotion.state),
          ),
          childrenPadding: const EdgeInsets.fromLTRB(
            MuseSpacing.s16, 0, MuseSpacing.s16, MuseSpacing.s16,
          ),
          title: Text('高级设置', style: MuseTypography.body.copyWith(color: palette.ink)),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: editor.base.editable
              ? _advancedFields(keyword, resident, palette)
              : const [
                  WorldbookNotice(
                    '当前资料仅可查看，历史规则与扩展数据均保留，不提供修复或强制修改。',
                    tone: MuseStatusTone.neutral,
                  ),
                ],
        ),
      ),
    );
  }

  List<Widget> _advancedFields(
    bool keyword,
    bool resident,
    MusePaletteTheme palette,
  ) => [
    if (keyword) ...[
      boolean('selective', '启用附加关键词条件',
          description: '主要关键词先命中，再由附加关键词按以下规则过滤。没有附加词时不额外过滤。'),
      if (editor.value('selective') == true) ...[
        tags('secondary_keys', '附加关键词'),
        Text('主词任一命中后，副词如何过滤：', style: MuseTypography.label.copyWith(color: palette.ink2)),
        for (final item in const [
          (0, '任一副词命中（AND_ANY）'),
          (1, '副词未全部命中（NOT_ALL）'),
          (2, '副词均未命中（NOT_ANY）'),
          (3, '全部副词命中（AND_ALL）')
        ])
          _choice<int>(
              contentPadding: EdgeInsets.zero,
              value: item.$1,
              groupValue: editor.value('selectiveLogic') as int? ?? 0,
              title: Text(item.$2),
              onChanged: !editor.acceptsInput || deleting
                  ? null
                  : (v) => editor.change('selectiveLogic', v)),
      ],
    ],
    if (keyword && !resident)
      number('probability', '触发概率（%）', '0–100；未修改时保留原值。延续命中等情况可能绕过概率。',
          defaultValue: 100, integer: false, max: 100)
    else
      Text('触发概率：当前常驻规则下不适用，原值保留。', style: MuseTypography.label.copyWith(color: palette.ink2)),
    const SizedBox(height: MuseSpacing.s12),
    Text('扫描范围（不是注入深度）', style: MuseTypography.label.copyWith(color: palette.ink2)),
    if (editor.value('scan_depth') != null &&
        (editor.value('scan_depth') is! int ||
            (editor.value('scan_depth') as num) < 0))
      const WorldbookNotice('历史扫描范围数值异常，仅保留原值。')
    else ...[
      _choice<bool>(
          contentPadding: EdgeInsets.zero,
          title: const Text('全部可用扫描文本'),
          value: false,
          groupValue: (editor.value('scan_depth') as num? ??
                  (editor.isNew && keyword ? 10 : 0)) >
              0,
          onChanged: !editor.acceptsInput || deleting
              ? null
              : (_) => editor.change('scan_depth', 0)),
      _choice<bool>(
          contentPadding: EdgeInsets.zero,
          title: const Text('最近 N 条可用聊天消息'),
          value: true,
          groupValue: (editor.value('scan_depth') as num? ??
                  (editor.isNew && keyword ? 10 : 0)) >
              0,
          onChanged: !editor.acceptsInput || deleting
              ? null
              : (_) => editor.change('scan_depth', 10)),
      if ((editor.value('scan_depth') as num? ??
              (editor.isNew && keyword ? 10 : 0)) >
          0)
        number('scan_depth', '最近消息条数', '非负整数；0 表示全部可用文本。',
            defaultValue: editor.isNew && keyword ? 10 : 0),
    ],
    const SizedBox(height: MuseSpacing.s12),
    Text('匹配方式', style: MuseTypography.label.copyWith(color: palette.ink2)),
    _choice<String>(
        contentPadding: EdgeInsets.zero,
        title: const Text('普通关键词'),
        value: '',
        groupValue: editor.text('match_mode') == 'regex' ? 'regex' : '',
        onChanged: !editor.acceptsInput || deleting
            ? null
            : (v) => editor.change('match_mode', v)),
    _choice<String>(
        contentPadding: EdgeInsets.zero,
        title: const Text('Dart 正则表达式'),
        value: 'regex',
        groupValue: editor.text('match_mode') == 'regex' ? 'regex' : '',
        onChanged: !editor.acceptsInput || deleting
            ? null
            : (v) => editor.change('match_mode', v)),
    Text('普通关键词也识别 /表达式/ 与末尾 *。Dart 正则不等同于 JavaScript 正则或完整外部世界书规则。', style: MuseTypography.label.copyWith(color: palette.ink2)),
    number('order', '扫描排序', '整数，可为负数；不改变条目列表展示次序。'),
    number('sticky', '命中延续计数', '非负整数；按现有扫描状态延续，修改不会清空会话已有状态。'),
    number('cooldown', '延续结束后的冷却计数', '非负整数；不是每次普通命中都自动进入冷却。'),
    number('delay', '开始生效的消息计数', '非负整数；依据当前扫描状态的消息计数，不是秒数。'),
    text('group', '分组（多个组名以逗号区分）'),
    boolean('groupOverride', '分组内按扫描排序优先选取',
        description: '优先选取扫描排序较大的条目；并列沿用当前引擎规则。'),
    number('groupWeight', '分组随机权重', '有限正数；仅在使用分组随机选择时参与。',
        defaultValue: 100, integer: false, positive: true),
    boolean('ignoreBudget', '忽略世界书预算',
        description: '可能增加上下文用量与模型成本，仍不代表绕过模型上下文限制。'),
    const WorldbookNotice(
      '兼容信息仅供阅读：条目身份、扩展数据、递归规则、位置与深度由原资料保留，本页不提供这些控制项。',
      tone: MuseStatusTone.neutral,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final e = editor;
    final mode = e.value('constant') ?? (e.isNew ? null : false);
    final fieldNote = MuseTypography.label.copyWith(color: palette.ink2);
    return PopScope(
      canPop: allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: worldbookAppBar(
          context,
          e.isNew ? '新增设定' : '编辑设定',
          leading: BackButton(
            style: worldbookIconStyle(context),
            onPressed: back,
          ),
          actions: [
            IconButton(
              key: const Key('entry-undo'),
              constraints: worldbookIconConstraints,
              style: worldbookIconStyle(context),
              tooltip: '撤销本次会话修改',
              onPressed: e.canUndo && !deleting ? e.undo : null,
              icon: const Icon(Icons.undo),
            ),
            IconButton(
              key: const Key('entry-redo'),
              constraints: worldbookIconConstraints,
              style: worldbookIconStyle(context),
              tooltip: '重做本次会话修改',
              onPressed: e.canRedo && !deleting ? e.redo : null,
              icon: const Icon(Icons.redo),
            ),
          ],
        ),
        body: worldbookBody(
          context,
          child: ListView(
            key: ValueKey(editor),
            padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
            children: [
              WorldbookNotice(
                e.inputFrozen
                    ? '正在安全离开，编辑已暂停…'
                    : widget.book.state == EntryEditorState.clean &&
                            !e.dirty &&
                            (e.errors.isNotEmpty || e.hasPendingTags)
                        ? '有效修改已保存；仍有未应用的输入。'
                        : entryStateMessage(e.state),
                key: const Key('entry-status'),
                tone: e.blocked ? MuseStatusTone.warn : MuseStatusTone.neutral,
              ),
              if (widget.book.busy) const LinearProgressIndicator(),
              Text('${e.base.name} · ${widget.owner}', style: fieldNote),
              const SizedBox(height: MuseSpacing.s16),
              text('name', '条目名'),
              const SizedBox(height: MuseSpacing.s12),
              text('comment', '酒馆备注（comment）'),
              const SizedBox(height: MuseSpacing.s16),
              text('content', '正文', multiline: true),
              const SizedBox(height: MuseSpacing.s16),
              Text('触发方式', style: fieldNote),
              ChipTheme(
                data: worldbookChipTheme(context),
                child: Wrap(
                  spacing: MuseSpacing.s12,
                  runSpacing: MuseSpacing.s8,
                  children: [
                    ChoiceChip(
                      key: const Key('entry-constant'),
                      label: const Text('常驻'),
                      chipAnimationStyle: worldbookChipAnimation(context),
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      selected: mode == true,
                      onSelected: !e.acceptsInput || deleting
                          ? null
                          : (_) => e.change('constant', true),
                    ),
                    ChoiceChip(
                      key: const Key('entry-keyword'),
                      label: const Text('关键词触发'),
                      chipAnimationStyle: worldbookChipAnimation(context),
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      selected: mode == false && !e.libraryResident,
                      onSelected: !e.acceptsInput || deleting
                          ? null
                          : (_) => e.change('constant', false),
                    ),
                  ],
                ),
              ),
              if (e.isNew && mode == null)
                Text('请手动选择一种触发方式后才会自动创建。', style: fieldNote),
              if (mode == false && !e.libraryResident) ...[
                const SizedBox(height: MuseSpacing.s16),
                tags('keys', '触发关键词'),
                if (e.tags('keys').isEmpty)
                  Text('尚未添加关键词，这条设定暂时不会因关键词触发。', style: fieldNote),
              ],
              if (mode == true)
                Text(
                  '常驻绕过关键词与概率；仍受启用、延迟、冷却与分组等限制，并非无条件注入。',
                  style: fieldNote,
                ),
              if (e.base.loadMode == 'resident' ||
                  (e.index != null &&
                      e.base.value(e.index!, 'library_resident') == true))
                const WorldbookNotice(
                  '本书或历史条目另有常驻来源。仅修改本条触发方式不能关闭全部常驻行为；书级常驻仍可能受预算限制。',
                  tone: MuseStatusTone.neutral,
                ),
              const SizedBox(height: MuseSpacing.s12),
              MuseSurfaceBox(
                child: Material(
                  type: MaterialType.transparency,
                  child: SwitchListTile(
                    title: Text(
                      '启用这条设定',
                      style: MuseTypography.body.copyWith(color: palette.ink),
                    ),
                    value: e.enabled,
                    onChanged: !e.acceptsInput || deleting
                        ? null
                        : (value) => e.change('enabled', value),
                  ),
                ),
              ),
              if (e.errors.isNotEmpty)
                WorldbookNotice(e.errors.values.join('\n'), tone: MuseStatusTone.danger),
              if (e.rejectedChanges.isNotEmpty)
                WorldbookNotice(
                  '${e.rejectedChanges.values.join('\n')}\n其他有效字段仍可自动保存。',
                  tone: MuseStatusTone.danger,
                ),
              if (e.blocked || e.state == EntryEditorState.savedAndRefreshing)
                Wrap(
                  spacing: MuseSpacing.s8,
                  runSpacing: MuseSpacing.s8,
                  children: [
                    TextButton(
                      style: worldbookButtonStyle(context),
                      onPressed: widget.book.busy || leaving ? null : preview,
                      child: const Text('查看最新资料'),
                    ),
                    if (e.state == EntryEditorState.uncertain ||
                        e.state == EntryEditorState.savedAndRefreshing)
                      TextButton(
                        style: worldbookButtonStyle(context),
                        onPressed: widget.book.busy || leaving ? null : e.verify,
                        child: const Text('只读核实结果'),
                      ),
                    TextButton(
                      style: worldbookButtonStyle(context),
                      onPressed: widget.book.busy || leaving ? null : reload,
                      child: const Text('放弃草稿并重载'),
                    ),
                  ],
                ),
              if (widget.book.reconciliation != null)
                WorldbookNotice(
                  widget.book.reconciliation ==
                          WorldbookEntryReconcileState.expectedPresent
                      ? '当前与本次预期一致；无法据此证明永久历史精确一次。请明确放弃旧草稿并重载后继续。'
                      : '历史结果仍无法确认，不会重放。可查看最新资料，继续保留草稿或明确放弃。',
                ),
              const SizedBox(height: MuseSpacing.s16),
              advanced(),
              const SizedBox(height: MuseSpacing.s24),
              if (!e.isNew)
                OutlinedButton.icon(
                  key: const Key('entry-delete'),
                  style: worldbookButtonStyle(
                    context, secondary: true, destructive: true, height: 48,
                  ),
                  onPressed: !e.acceptsInput || deleting ? null : delete,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('删除这条设定'),
                ),
              const SizedBox(height: MuseSpacing.s24),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    editor.removeListener(changed);
    editor.dispose();
    super.dispose();
  }
}

// Retain only an already accepted, still-authoritative composing range. A
// rejected event never supplies editing metadata for the restored value.
TextRange _acceptedComposition(
        TextEditingValue accepted, String authority, bool composing) =>
    composing &&
            accepted.text == authority &&
            accepted.composing.isValid &&
            accepted.composing.end <= authority.length
        ? accepted.composing
        : TextRange.empty;

typedef EntryValueChanged = void Function(String, bool);

class EntryTextInput extends StatefulWidget {
  final String value, label;
  final String? help;
  final bool enabled, numeric;
  final int minLines, revision, bufferRevision;
  final String Function() readCurrentValue;
  final bool Function() isAcceptingInput, readCurrentComposing;
  final EntryValueChanged onValue;
  final ValueChanged<bool> onComposing;
  const EntryTextInput(
      {super.key,
      required this.value,
      required this.label,
      this.help,
      this.enabled = true,
      this.numeric = false,
      this.minLines = 1,
      this.revision = 0,
      this.bufferRevision = 0,
      required this.readCurrentValue,
      required this.isAcceptingInput,
      required this.readCurrentComposing,
      required this.onValue,
      required this.onComposing});
  @override
  State<EntryTextInput> createState() => _EntryTextInputState();
}

class _EntryTextInputState extends State<EntryTextInput> {
  late final TextEditingController controller;
  bool syncing = false, lastComposing = false;
  late String lastText;
  late TextEditingValue acceptedValue;
  @override
  void initState() {
    super.initState();
    lastText = widget.value;
    controller = TextEditingController(text: widget.value);
    acceptedValue = controller.value;
    controller.addListener(changed);
  }

  void changed() {
    if (syncing) return;
    final composing = controller.value.composing.isValid &&
        !controller.value.composing.isCollapsed;
    if (controller.text == lastText && composing == lastComposing) return;
    lastText = controller.text;
    lastComposing = composing;
    widget.onValue(controller.text, composing);
    if (!widget.isAcceptingInput()) {
      syncCurrentValue();
      return;
    }
    widget.onComposing(composing);
    acceptedValue = controller.value;
  }

  void syncCurrentValue() {
    final value = widget.readCurrentValue();
    final composing = _acceptedComposition(
        acceptedValue, value, widget.readCurrentComposing());
    syncing = true;
    try {
      controller.value = TextEditingValue(
          text: value,
          selection: TextSelection.collapsed(offset: value.length),
          composing: composing);
      acceptedValue = controller.value;
      lastText = value;
      lastComposing = composing.isValid && !composing.isCollapsed;
    } finally {
      syncing = false;
    }
  }

  @override
  void didUpdateWidget(EntryTextInput old) {
    super.didUpdateWidget(old);
    if (old.revision != widget.revision ||
        old.bufferRevision != widget.bufferRevision ||
        old.value != widget.value && controller.text != widget.value) {
      syncCurrentValue();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return worldbookFieldLabel(
      context,
      label: widget.label,
      child: TextField(
        controller: controller,
        enabled: widget.enabled,
        minLines: widget.minLines,
        maxLines: widget.numeric ? 1 : null,
        keyboardType: widget.numeric
            ? const TextInputType.numberWithOptions(signed: true, decimal: true)
            : TextInputType.multiline,
        style: MuseTypography.body.copyWith(color: palette.ink),
        decoration: worldbookFieldDecoration(context, helper: widget.help)
            .copyWith(helperMaxLines: 8),
      ),
    );
  }

  @override
  void dispose() {
    controller.removeListener(changed);
    controller.dispose();
    super.dispose();
  }
}

class _EntryTags extends StatefulWidget {
  final String label;
  final List<String> values;
  final bool enabled, legacy;
  final String pending;
  final int bufferRevision;
  final String Function() readCurrentPending;
  final bool Function() isAcceptingInput, readCurrentComposing;
  final void Function(String, bool) onPending;
  final bool Function(List<String>) onChange;
  const _EntryTags(
      {super.key,
      required this.label,
      required this.values,
      required this.enabled,
      required this.legacy,
      required this.pending,
      required this.bufferRevision,
      required this.readCurrentPending,
      required this.isAcceptingInput,
      required this.readCurrentComposing,
      required this.onPending,
      required this.onChange});
  @override
  State<_EntryTags> createState() => _EntryTagsState();
}

class _EntryTagsState extends State<_EntryTags> {
  late final TextEditingController input;
  late TextEditingValue acceptedValue;
  bool syncing = false;
  @override
  void initState() {
    super.initState();
    input = TextEditingController(text: widget.pending);
    acceptedValue = input.value;
    input.addListener(remember);
  }

  void remember() {
    if (syncing) return;
    widget.onPending(input.text,
        input.value.composing.isValid && !input.value.composing.isCollapsed);
    if (!widget.isAcceptingInput()) {
      syncCurrentPending();
    } else {
      acceptedValue = input.value;
    }
  }

  void syncCurrentPending() {
    final pending = widget.readCurrentPending();
    final composing = _acceptedComposition(
        acceptedValue, pending, widget.readCurrentComposing());
    syncing = true;
    try {
      input.value = TextEditingValue(
          text: pending,
          selection: TextSelection.collapsed(offset: pending.length),
          composing: composing);
      acceptedValue = input.value;
    } finally {
      syncing = false;
    }
  }

  @override
  void didUpdateWidget(_EntryTags old) {
    super.didUpdateWidget(old);
    if (old.pending != widget.pending && input.text != widget.pending ||
        old.bufferRevision != widget.bufferRevision) {
      syncCurrentPending();
    }
  }

  void add() {
    // An onSubmitted/button callback captured before the freeze is still stale.
    if (!widget.isAcceptingInput()) {
      syncCurrentPending();
      return;
    }
    if (!widget.enabled ||
        input.text.isEmpty ||
        input.value.composing.isValid && !input.value.composing.isCollapsed) {
      return;
    }
    if (widget.onChange([...widget.values, input.text])) input.clear();
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.legacy ? '${widget.label}（历史原文，非逐项词表）' : widget.label,
          style: MuseTypography.label.copyWith(color: palette.ink2),
        ),
        const SizedBox(height: MuseSpacing.s8),
        ChipTheme(
          data: worldbookChipTheme(context),
          child: Wrap(
            spacing: MuseSpacing.s8,
            runSpacing: MuseSpacing.s8,
            children: [
              for (var i = 0; i < widget.values.length; i++)
                InputChip(
                  label: Text(widget.values[i], softWrap: true),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  chipAnimationStyle: worldbookChipAnimation(context),
                  onDeleted: widget.enabled
                      ? () {
                          final next = [...widget.values]..removeAt(i);
                          widget.onChange(next);
                        }
                      : null,
                ),
            ],
          ),
        ),
        if (widget.legacy)
          Text(
            '引擎仍按原逗号规则解析此字符串。本页不拆分或重写，避免改变正则或文本含义；本字段只读。',
            style: MuseTypography.caption.copyWith(color: palette.ink2),
          )
        else ...[
          const SizedBox(height: MuseSpacing.s8),
          worldbookFieldLabel(
            context,
            label: '新关键词',
            child: TextField(
              controller: input,
              enabled: widget.enabled,
              style: MuseTypography.body.copyWith(color: palette.ink),
              decoration: worldbookFieldDecoration(context, helper: '一次添加一个关键词'),
              onSubmitted: (_) => add(),
            ),
          ),
          TextButton.icon(
            style: worldbookButtonStyle(context),
            onPressed: widget.enabled ? add : null,
            icon: const Icon(Icons.add),
            label: const Text('添加关键词'),
          ),
        ],
      ],
    );
  }

  @override
  void dispose() {
    input.removeListener(remember);
    input.dispose();
    super.dispose();
  }
}
