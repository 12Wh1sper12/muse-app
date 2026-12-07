import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/chat_configuration.dart';
import '../components/muse_touch_target.dart';
import '../theme/muse_tokens.dart';
import '../worldbooks/worldbook_management_page.dart';

part 'agent_binding_dialog.dart';
part 'session_model_override_dialog.dart';

/// Native scoped editor. The application owns identity, locking and receipts.
class ChatConfigurationSheet extends StatefulWidget {
  final ChatConfiguration editor;
  final bool focusBindings;
  final bool offerIsolationUpgrade;
  const ChatConfigurationSheet(
      {super.key,
      required this.editor,
      this.focusBindings = false,
      this.offerIsolationUpgrade = false});
  @override
  State<ChatConfigurationSheet> createState() => _ChatConfigurationSheetState();
}

class _ChatConfigurationSheetState extends State<ChatConfigurationSheet> {
  ChatConfiguration get e => widget.editor;
  final inputs = <String, TextEditingController>{};
  final invalid = <String, String>{};
  final agentBindingNotices = <String, String>{};
  bool agentBindingDialogOpen = false;
  String? modelOverrideNotice;
  SessionModelOverrideProposal? _pendingOverride;
  PendingAgentBindingSave? _pendingBinding;
  bool _savingAll = false;

  bool get _canSaveAll =>
      !_savingAll &&
      e.canSave &&
      invalid.isEmpty &&
      (e.booksDirty ||
          e.modelDirty ||
          e.paramsDirty ||
          e.strategyDirty ||
          _pendingBinding != null ||
          _pendingOverride != null);

  Future<void> _saveAll() async {
    if (_savingAll || !e.canSave || invalid.isNotEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _savingAll = true);
    try {
      final result = await e.saveAll(
          pendingBinding: _pendingBinding, pendingOverride: _pendingOverride);
      if (!mounted) return;
      if (result.bindingSaved) _pendingBinding = null;
      if (result.overrideSaved) _pendingOverride = null;
      if (result.bindingCharacterId case final id?) {
        if (result.bindingNotice case final notice?) {
          agentBindingNotices[id] = notice;
        }
      }
      if (result.overrideNotice case final notice?) {
        modelOverrideNotice = notice;
      }
    } finally {
      if (mounted) setState(() => _savingAll = false);
    }
  }

  String? routeVerificationNotice;
  bool verifyingRoutes = false;
  String bookQuery = '';
  static const labels = {
    'temperature': '温度',
    'top_p': 'Top P',
    'max_tokens': '最大输出 token',
    'context_window': '上下文窗口 token'
  };
  @override
  void initState() {
    super.initState();
    e.addListener(changed);
    e.load();
  }

  void changed() {
    if (!mounted) return;
    if (!e.loading && e.error == null) {
      final values = {
        'temperature': e.paramsBase.temperature,
        'top_p': e.paramsBase.topP,
        'max_tokens': e.paramsBase.maxTokens,
        'context_window': e.paramsBase.contextWindow
      };
      for (final k in labels.keys) {
        inputs.putIfAbsent(k, () => TextEditingController());
        if (!e.paramEdits.containsKey(k) && !invalid.containsKey(k)) {
          final next = values[k]?.toString() ?? '';
          if (inputs[k]!.text != next) inputs[k]!.text = next;
        }
      }
    }
    setState(() {});
  }

  void number(String key, String text) {
    final value = text.trim().isEmpty
        ? null
        : (key == 'temperature' || key == 'top_p')
            ? double.tryParse(text)
            : int.tryParse(text);
    final max = key == 'temperature'
        ? 2
        : key == 'top_p'
            ? 1
            : null;
    if (text.trim().isNotEmpty &&
        (value == null ||
            !value.isFinite ||
            (max != null ? value < 0 || value > max : value <= 0))) {
      setState(() =>
          invalid[key] = max == null ? '请输入正整数或留空继承' : '请输入 0–$max 或留空继承');
      return;
    }
    invalid.remove(key);
    e.editParam(key, value);
  }

  Widget _status(String message, {bool saved = false, Key? textKey}) {
    final palette = MusePaletteTheme.of(context);
    final colors = saved ? palette.ok : palette.warn;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s8),
      child: Semantics(
        liveRegion: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Color.alphaBlend(colors.tint, palette.surface),
            borderRadius: MuseRadii.fieldBorder,
          ),
          child: Padding(
            padding: const EdgeInsets.all(MuseSpacing.s12),
            child: Row(
              children: [
                Icon(
                  saved ? Icons.check_circle_outline : Icons.warning_amber_rounded,
                  size: 16,
                  color: colors.mark,
                ),
                const SizedBox(width: MuseSpacing.s8),
                Expanded(
                  child: Text(message, key: textKey,
                      style: MuseTypography.label.copyWith(color: colors.fg)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget notice(ConfigurationField field) {
    final message = e.notices[field];
    if (message == null ||
        (field == ConfigurationField.params && invalid.isNotEmpty)) {
      return const SizedBox.shrink();
    }
    return _status(message,
        saved: e.results[field] == ConfigurationResult.saved,
        textKey: Key('config-notice-${field.name}'));
  }

  Widget _section(List<Widget> children) => MuseSurfaceBox(
        padding: const EdgeInsets.all(MuseSpacing.s16),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      );

  Widget _labeledField(String label, Widget child) {
    final palette = MusePaletteTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(label,
              style: MuseTypography.label.copyWith(color: palette.ink2)),
        ),
        const SizedBox(height: MuseSpacing.s8),
        Semantics(label: label, child: child),
      ],
    );
  }

  InputDecoration _decoration({String? hint, String? error, Widget? prefix}) {
    final palette = MusePaletteTheme.of(context);
    const border = OutlineInputBorder(
      borderRadius: MuseRadii.fieldBorder,
      borderSide: BorderSide.none,
    );
    final errorBorder = border.copyWith(
      borderSide: BorderSide(color: palette.danger.mark, width: 1.5),
    );
    return InputDecoration(
      filled: true,
      fillColor: palette.surface2,
      constraints: const BoxConstraints(minHeight: 52),
      hintText: hint,
      hintStyle: MuseTypography.body.copyWith(color: palette.ink2),
      prefixIcon: prefix,
      error: error == null
          ? null
          : Row(
              children: [
                Icon(Icons.error_outline, size: 16, color: palette.danger.mark),
                const SizedBox(width: MuseSpacing.s4),
                Expanded(
                  child: Text(error,
                      style: MuseTypography.caption.copyWith(color: palette.danger.fg)),
                ),
              ],
            ),
      border: border,
      enabledBorder: border,
      disabledBorder: border,
      focusedBorder: border.copyWith(
          borderSide: BorderSide(color: palette.ink2, width: 1.5)),
      errorBorder: errorBorder,
      focusedErrorBorder: errorBorder,
    );
  }

  Widget save(ConfigurationField field, String label, bool dirty) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        notice(field),
        if (!e.includeWorldbooks)
          FilledButton(
              key: Key('config-save-${field.name}'),
              onPressed: e.canSave &&
                      dirty &&
                      invalid.isEmpty &&
                      (field != ConfigurationField.worldbooks ||
                          e.manualReadable)
                  ? () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      e.save(field);
                    }
                  : null,
              child: Text(label)),
      ]);
  String issue(WorldbookReferenceIssue value) => switch (value) {
        WorldbookReferenceIssue.valid => '合法引用',
        WorldbookReferenceIssue.missing => '世界书不存在',
        WorldbookReferenceIssue.novelGlobal => '小说不能直接挂载全局原件；需先显式复制为本小说副本',
        WorldbookReferenceIssue.foreignPrivate => '引用属于其他小说，不能读取',
        WorldbookReferenceIssue.independentPrivate => '独立游戏不能读取小说私有书',
        WorldbookReferenceIssue.malformed => '引用数据形状损坏，保留原始数据',
        WorldbookReferenceIssue.unverified => '无法安全核实此来源',
      };
  Future<void> removeManual(String id) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('移除此手动挂载？'),
                content: SingleChildScrollView(
                    child: Text(
                        '$id\n\n仅移除当前会话的这项手动挂载；不会删除世界书，也不会修改角色绑定、内嵌引用或历史生成快照。\n\n确认后仍需保存挂载。')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消')),
                  TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('确认移除'))
                ]));
    if (mounted && confirmed == true) e.removeManualBook(id);
  }

  bool openingNovel = false;
  Future<void> manageNovelWorldbooks() async {
    if (openingNovel) return;
    setState(() => openingNovel = true);
    try {
      final owner = await e.novelWorldbookContext();
      if (!mounted || owner == null) return;
      final route = MaterialPageRoute<void>(
          builder: (_) => WorldbookManagementPage(
              api: e.api,
              scope: WorldbookManagementScope.novel(owner.id),
              novelName: owner.name));
      await Navigator.of(context).push(route);
      await route.completed;
      if (mounted) await e.refreshWorldbookSources();
    } finally {
      if (mounted) setState(() => openingNovel = false);
    }
  }

  Widget embeddedEntry(Object? entry, int index, String source) {
    final key = Key('$source-entry-$index');
    if (entry is! Map) {
      final type = entry == null
          ? 'null'
          : entry is List
              ? 'List'
              : entry is num
                  ? '数字'
                  : entry is String
                      ? '字符串'
                      : '非对象';
      return Padding(
          key: key,
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text('条目 ${index + 1}：数据结构异常，无法安全读取（只读） · $type'));
    }
    return ExpansionTile(
        key: key,
        tilePadding: EdgeInsets.zero,
        title: Text((entry['name'] is String &&
                    (entry['name'] as String).trim().isNotEmpty
                ? entry['name']
                : entry['title'] is String &&
                        (entry['title'] as String).trim().isNotEmpty
                    ? entry['title']
                    : entry['comment'] is String &&
                            (entry['comment'] as String).trim().isNotEmpty
                        ? entry['comment']
                        : entry['keys'] is List &&
                                (entry['keys'] as List)
                                    .whereType<String>()
                                    .any((k) => k.trim().isNotEmpty)
                            ? (entry['keys'] as List)
                                .whereType<String>()
                                .firstWhere((k) => k.trim().isNotEmpty)
                            : '未命名条目')
            .toString()),
        children: [SelectableText((entry['content'] ?? '').toString())]);
  }

  List<Widget> boundSource(BoundWorldbookSource source) {
    final inner = source.characterBook;
    final entries = inner is Map ? inner['entries'] : null;
    return [
      Text('角色卡自带 · ${source.name}'),
      ExpansionTile(
          key: ValueKey('bound-diagnostics-${source.characterId}'),
          title: const Text('诊断详情'),
          children: [
            Text('绑定角色：${source.name} · ${source.characterId}'),
            Text('实际绑定修订：${source.revisionId ?? '旧版未固定修订'}'),
            if (inner != null) const Text('card.character_book.entries'),
          ]),
      if (inner != null) ...[
        if (inner is! Map || entries != null && entries is! List)
          const Text('character_book 数据结构异常，无法安全读取（只读）'),
        if (entries is List)
          for (var i = 0; i < entries.length; i++)
            embeddedEntry(entries[i], i, 'character-${source.characterId}'),
      ] else
        const Text('当前固定修订没有 character_book。'),
    ];
  }

  Widget worldbookNotice() => notice(ConfigurationField.worldbooks);

  Widget worldbookSaveButton() => Align(
      alignment: Alignment.centerLeft,
      child: FilledButton(
          key: const Key('config-save-worldbooks'),
          onPressed:
              e.canSave && e.booksDirty && invalid.isEmpty && e.manualReadable
                  ? () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      e.save(ConfigurationField.worldbooks);
                    }
                  : null,
          child: const Text('保存挂载')));

  Widget worldbookCandidate(Map<String, dynamic> book) {
    final id = book['id'] as String;
    final selected = e.selectedBooks.contains(id);
    final enabled = e.canSave && e.manualReadable;
    final scope = book['novel_id'] == null ? '全局原件' : '本小说私有副本';
    final mode = book['load_mode'] == 'resident' ? '常驻' : '按需';
    return InkWell(
        key: Key('worldbook-$id'),
        highlightColor: MusePaletteTheme.of(context).surfaceHover,
        onTap: enabled ? () => e.selectBook(id, !selected) : null,
        child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              IgnorePointer(
                  child: Checkbox(
                      value: selected,
                      onChanged: enabled
                          ? (value) => e.selectBook(id, value ?? false)
                          : null)),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Row(children: [
                          Expanded(
                              child: Text('${book['name']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis)),
                          const SizedBox(width: 8),
                          Text('${book['entry_count']} 条'),
                        ])),
                    Text('$scope · $mode',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall),
                  ])),
            ])));
  }

  List<Widget> worldbookCandidates() {
    final shown = e.books
        .where((b) => '${b['name']} ${b['description']}'
            .toLowerCase()
            .contains(bookQuery))
        .toList();
    return [
      Text('手动挂载 · 合法候选', style: MuseTypography.cardTitle),
      if (e.books.isEmpty) const Text('此会话作用域暂无可用世界书。'),
      if (e.books.isNotEmpty && shown.isEmpty) const Text('没有匹配的合法世界书。'),
      for (final book in shown) worldbookCandidate(book),
    ];
  }

  List<Widget> worldbooks() => [
        ...worldbookCandidates(),
        for (final item in e.managedReplacements) ...[
          Text(
              '正在替代角色 ${item['cardId']} 的内嵌世界书\n${item['selectedWorldbookId']}'),
          TextButton(
              onPressed: !e.canSave || e.booksDirty
                  ? null
                  : () async {
                      final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                                  title: const Text('恢复原角色卡内嵌来源？'),
                                  content: const Text(
                                      '将原子恢复此角色的内嵌来源，并卸载该替代管理书。其他仍使用同书的替代来源会保留挂载。'),
                                  actions: [
                                    TextButton(
                                        onPressed: () =>
                                            Navigator.pop(context, false),
                                        child: const Text('取消')),
                                    TextButton(
                                        onPressed: () =>
                                            Navigator.pop(context, true),
                                        child: const Text('恢复并卸载'))
                                  ]));
                      if (mounted && confirmed == true) {
                        await e.changeManagedSource(item['cardId']!, null);
                      }
                    },
              child: const Text('恢复内嵌来源并卸载管理书')),
          TextButton(
              onPressed: !e.canSave || e.booksDirty
                  ? null
                  : () async {
                      final selected = await showDialog<String>(
                          context: context,
                          builder: (context) => AlertDialog(
                                  scrollable: true,
                                  title: const Text('改用合法管理书'),
                                  content: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        for (final book in e.books)
                                          TextButton(
                                              onPressed: () => Navigator.pop(
                                                  context,
                                                  book['id'] as String),
                                              child: Text(
                                                  '${book['name']}\n${book['id']}'))
                                      ]),
                                  actions: [
                                    TextButton(
                                        onPressed: () => Navigator.pop(context),
                                        child: const Text('取消'))
                                  ]));
                      if (mounted && selected != null) {
                        await e.changeManagedSource(item['cardId']!, selected);
                      }
                    },
              child: const Text('改用另一合法管理书')),
        ],
        Text('当前会话：${e.mountState?.sessionName ?? e.sessionId}'),
        Text(e.novelId == null
            ? '独立游戏 · 仅可新增全局世界书'
            : '小说：${e.mountState?.novelName ?? e.novelId}\n仅可新增本小说私有副本'),
        if (e.novelId != null && e.mountState?.novelName != null)
          TextButton(
              key: const Key('open-novel-worldbooks'),
              onPressed:
                  e.canSave && !openingNovel ? manageNovelWorldbooks : null,
              child: const Text('前往本小说世界书'))
        else
          const Text('无有效小说上下文，不能从此处进入小说私有世界书管理。'),
        const Text('复制成功不等于挂载成功。返回后需手动选择本小说副本并保存挂载；不会自动替换或清理异常引用。'),
        const SizedBox(height: 8),
        const Text('保存影响之后的新操作；原轮重试、未完成回复续写仍使用原快照。不会修改当前已准备的生成。'),
        if (!e.manualReadable)
          const Text('手动挂载 JSON 无法可靠解析，不能保存；原数据完整保留。',
              key: Key('worldbook-unresolved')),
        if (e.references.any((r) => !r.legal))
          const Text('仍有异常关联；移除手动来源不会修复角色绑定或内嵌来源。',
              key: Key('worldbook-issues')),
        const SizedBox(height: 12),
        for (final id in e.addedBooks)
          Text(
              '新增：${e.books.where((b) => b['id'] == id).firstOrNull?['name'] ?? id}'),
        for (final id in e.removedBooks) Text('移除手动引用：$id'),
        for (final source in WorldbookReferenceSource.values) ...[
          const Divider(height: 28),
          Text(
              switch (source) {
                WorldbookReferenceSource.manual => '本会话挂载',
                WorldbookReferenceSource.boundCard => '角色卡自带',
                WorldbookReferenceSource.sessionEmbedded => '会话内嵌外链 · 只读',
                WorldbookReferenceSource.characterEmbedded => '角色内嵌外链 · 只读',
              },
              style: MuseTypography.cardTitle),
          if (source != WorldbookReferenceSource.manual)
            Text(switch (source) {
              WorldbookReferenceSource.boundCard =>
                '只读原因：固定修订属于会话角色绑定。此处只能诊断，不能重绑、替换或修改角色卡。',
              WorldbookReferenceSource.sessionEmbedded =>
                '当前会话内嵌来源：session.worldbook。只读原因：内嵌资料有独立生命周期，此处不能修改或清理外部 ID。',
              _ => '只读原因：character_book 属于实际绑定的角色卡修订，此处不能修改内嵌资料或嵌套外部 ID。',
            }),
          if (source == WorldbookReferenceSource.boundCard)
            for (final bound
                in e.mountState?.boundSources ?? <BoundWorldbookSource>[])
              ...boundSource(bound),
          if (source != WorldbookReferenceSource.manual)
            const Text('可执行操作：查看来源和归属问题；仅手动挂载可单独选择并明确保存。历史引用及已提交生成快照保持只读。'),
          if (!e.references.any((r) => r.source == source))
            const Text('未发现此类外部引用。'),
          for (final r in e.references.where((r) => r.source == source))
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(r.name ?? r.id ?? '无法核实的引用'),
                      ExpansionTile(
                          key: ValueKey('reference-diagnostics-${r.path}'),
                          title: const Text('诊断详情'),
                          children: [
                            if (r.id != null) Text('外部 ID：${r.id}'),
                            Text('引用位置：${r.path}'),
                            if (r.characterId != null)
                              Text('角色 ID · ${r.characterId}'),
                          ]),
                      Text(issue(r.issue),
                          style: TextStyle(
                              color: r.legal
                                  ? null
                                  : Theme.of(context).colorScheme.error)),
                      if (source == WorldbookReferenceSource.manual &&
                          r.id != null &&
                          !r.legal)
                        TextButton(
                            key: Key('worldbook-remove-${r.id}'),
                            onPressed: e.canSave &&
                                    e.manualReadable &&
                                    e.selectedBooks.contains(r.id)
                                ? () => removeManual(r.id!)
                                : null,
                            child: Text(e.selectedBooks.contains(r.id)
                                ? '移除此手动引用…'
                                : '已选择移除，等待保存')),
                    ])),
        ],
        const Divider(height: 28),
        Text('会话内嵌资料 · ${e.embedded.length} 条 · 只读'),
        for (var i = 0; i < e.embedded.length; i++)
          embeddedEntry(e.embedded[i], i, 'session'),
      ];
  Widget enumField(String key, String label,
          List<({String key, String label})> options, String? value) =>
      _labeledField(label, DropdownButtonFormField<String>(
          key: Key('config-$key'),
          initialValue: value ?? '',
          isExpanded: true,
          decoration: _decoration(),
          items: [
            if (value == null)
              const DropdownMenuItem(
                  value: '', enabled: false, child: Text('未覆盖')),
            for (final o in options)
              DropdownMenuItem(value: o.key, child: Text(o.label))
          ],
          onChanged: e.canSave ? (v) => e.editParam(key, v) : null));

  Future<void> editAgentBinding(
      String id, String name, AgentBindingAction action) async {
    if (agentBindingDialogOpen) return;
    setState(() {
      agentBindingDialogOpen = true;
      agentBindingNotices.remove(id);
    });
    try {
      final base = e.agentBindings[id]!;
      final AgentBindingProposal? proposal;
      if (action == AgentBindingAction.restoreInheritance) {
        proposal = await e.previewAgentBinding(id, action: action);
      } else {
        proposal = await showDialog<AgentBindingProposal>(
            context: context,
            builder: (context) => _AgentBindingEditDialog(
                  name: name,
                  models: e.models,
                  base: base,
                  preview: (modelId, sampling) => e.previewAgentBinding(id,
                      action: action, modelId: modelId, sampling: sampling),
                ));
      }
      if (!mounted || proposal == null) return;
      final approved = await _confirmAgentBinding(context, name, proposal);
      if (!mounted || approved == null) return;
      if (e.includeWorldbooks) {
        _pendingBinding = (id: id, proposal: proposal, authorize: approved);
        agentBindingNotices[id] = '基础绑定已核对，等待保存。';
        return;
      }
      await e.saveAgentBinding(proposal, authorizePrivateContext: approved);
      if (mounted) agentBindingNotices[id] = '已保存并读取基础绑定。';
    } on AgentBindingException catch (issue) {
      if (mounted) agentBindingNotices[id] = issue.message;
    } catch (_) {
      if (mounted) agentBindingNotices[id] = '无法确认保存结果，请重新读取该角色。';
    } finally {
      if (mounted) setState(() => agentBindingDialogOpen = false);
    }
  }

  Future<void> reloadAgentBinding(String id) async {
    try {
      await e.reloadAgentBinding(id);
      if (mounted) setState(() => agentBindingNotices.remove(id));
    } on AgentBindingException catch (issue) {
      if (mounted) setState(() => agentBindingNotices[id] = issue.message);
    } catch (_) {
      if (mounted) setState(() => agentBindingNotices[id] = '无法读取该角色的基础绑定。');
    }
  }

  Future<void> verifyAgentState(String id, String name) async {
    if (agentBindingDialogOpen) return;
    setState(() => agentBindingDialogOpen = true);
    try {
      final proposal = await e.previewAgentStateVerification(id);
      if (!mounted) return;
      final approved =
          await _confirmAgentStateVerification(context, name, proposal);
      if (!mounted || approved != true) return;
      await e.saveAgentStateVerification(proposal,
          disposeLegacyMemory: proposal.requiresLegacyDisposition);
      if (mounted) agentBindingNotices[id] = 'Agent 状态已验源。';
    } on AgentBindingException catch (issue) {
      if (mounted) agentBindingNotices[id] = issue.message;
    } catch (_) {
      if (mounted) agentBindingNotices[id] = '无法确认验源结果，请重新读取该角色。';
    } finally {
      if (mounted) setState(() => agentBindingDialogOpen = false);
    }
  }

  Future<void> editModelOverride(SessionModelOverrideAction action,
      {String? characterId}) async {
    if (agentBindingDialogOpen) return;
    setState(() {
      agentBindingDialogOpen = true;
      modelOverrideNotice = null;
    });
    try {
      final selects = action == SessionModelOverrideAction.setAgent ||
          action == SessionModelOverrideAction.setAll;
      final model =
          selects ? await _selectOverrideModel(context, e.models) : null;
      if (!mounted || (selects && model == null)) return;
      final proposal = await e.previewModelOverride(
          action: action, characterId: characterId, modelId: model);
      if (!mounted) return;
      final confirmed = await _confirmModelOverride(context, proposal, {
        for (final card in e.cardModels) card.id: card.name,
      });
      if (!mounted || confirmed != true) return;
      if (e.includeWorldbooks) {
        _pendingOverride = proposal;
        modelOverrideNotice = '模型覆盖已核对，等待保存。';
        return;
      }
      await e.saveModelOverride(proposal);
      if (mounted) modelOverrideNotice = '已保存并读取模型覆盖。';
    } on AgentBindingException catch (issue) {
      if (mounted) modelOverrideNotice = issue.message;
    } catch (_) {
      if (mounted) modelOverrideNotice = '无法确认保存结果，请重新读取模型覆盖。';
    } finally {
      if (mounted) setState(() => agentBindingDialogOpen = false);
    }
  }

  Future<void> reloadModelOverrides() async {
    try {
      await e.reloadModelOverrides();
      if (mounted) setState(() => modelOverrideNotice = null);
    } catch (_) {
      if (mounted) setState(() => modelOverrideNotice = '会话设置已变化，请重新打开。');
    }
  }

  bool get canEditModelOverrides =>
      e.canSave &&
      !agentBindingDialogOpen &&
      _pendingOverride == null &&
      e.modelOverrides != null;

  bool get hasOverrideModels => e.models
      .any((entry) => entry['enabled'] == true && entry['id'] is String);

  List<Widget> modelOverrideFields() {
    final saved = e.modelOverrides;
    final legacy = saved?.pendingLegacyModel;
    final canEdit =
        canEditModelOverrides && (saved?.members.isNotEmpty ?? false);
    return [
      const Text('角色会话模型', style: TextStyle(fontSize: 18)),
      const Text('覆盖仅用于当前故事线的新回合。统一覆盖只保存到确认时列出的成员。'),
      if (legacy != null) ...[
        Text('旧会话模型待确认 · $legacy', key: const Key('model-override-legacy')),
        Wrap(children: [
          TextButton(
            key: const Key('model-override-adopt-legacy'),
            onPressed: canEdit
                ? () =>
                    editModelOverride(SessionModelOverrideAction.adoptLegacy)
                : null,
            child: const Text('采用旧值并统一覆盖'),
          ),
          TextButton(
            key: const Key('model-override-dismiss-legacy'),
            onPressed: canEdit
                ? () =>
                    editModelOverride(SessionModelOverrideAction.dismissLegacy)
                : null,
            child: const Text('保留当前角色设置'),
          ),
        ]),
      ],
      Wrap(children: [
        TextButton(
          key: const Key('model-override-set-all'),
          onPressed: canEdit && hasOverrideModels
              ? () => editModelOverride(SessionModelOverrideAction.setAll)
              : null,
          child: const Text('统一覆盖当前成员'),
        ),
        if (saved?.byCharacter.isNotEmpty == true)
          TextButton(
            key: const Key('model-override-clear-all'),
            onPressed: canEdit
                ? () => editModelOverride(SessionModelOverrideAction.clearAll)
                : null,
            child: const Text('清除本线全部覆盖'),
          ),
      ]),
      if (e.modelOverridesIssue case final issue?) Text(issue),
      if (modelOverrideNotice case final notice?)
        Text(notice, key: const Key('model-override-notice')),
      if (e.modelOverridesIssue != null || modelOverrideNotice != null)
        TextButton(
          onPressed: e.canSave && !agentBindingDialogOpen
              ? reloadModelOverrides
              : null,
          child: const Text('重新读取模型覆盖'),
        ),
    ];
  }

  List<Widget> memberOverrideFields(String id) {
    final settings = e.modelOverrides;
    if (settings == null) return [];
    final override = settings.byCharacter[id];
    final binding = e.agentBindings[id]?.binding;
    final source = switch (override?.source) {
      SessionModelSource.agent => '仅此角色覆盖',
      SessionModelSource.all => '统一覆盖',
      null => '基础绑定',
    };
    final model = override?.modelId ?? binding?.modelId;
    return [
      Text(model == null ? '当前模型待确认' : '当前模型：$model（$source）',
          key: Key('model-override-effective-$id')),
      if (override != null)
        if (settings.modelIssues[model] case final issue?) Text(issue.message),
      Wrap(children: [
        TextButton(
          key: Key('model-override-set-$id'),
          onPressed: canEditModelOverrides && hasOverrideModels
              ? () => editModelOverride(SessionModelOverrideAction.setAgent,
                  characterId: id)
              : null,
          child: const Text('只改当前角色'),
        ),
        if (override != null)
          TextButton(
            key: Key('model-override-clear-$id'),
            onPressed: canEditModelOverrides
                ? () => editModelOverride(SessionModelOverrideAction.clearAgent,
                    characterId: id)
                : null,
            child: const Text('清除该角色覆盖'),
          ),
      ]),
    ];
  }

  List<Widget> agentBindingFields() {
    final canEdit =
        e.canSave && !agentBindingDialogOpen && _pendingBinding == null;
    return [
      Text('角色基础绑定', style: MuseTypography.cardTitle),
      for (final card in e.cardModels)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(card.name,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              ...memberOverrideFields(card.id),
              if (e.agentBindings[card.id] case final base?) ...[
                Text(base.binding?.modelId ?? '待确认基础绑定',
                    key: Key('agent-binding-value-${card.id}')),
                if (base.modelIssue case final issue?) Text(issue.message),
                if (base.presetIssue case final issue?) Text(issue.message),
                if (base.stateIssue case final issue?) Text(issue.message),
                Wrap(children: [
                  TextButton(
                    key: Key('agent-binding-edit-${card.id}'),
                    onPressed: canEdit
                        ? () => editAgentBinding(
                            card.id,
                            card.name,
                            base.binding == null
                                ? AgentBindingAction.initialize
                                : AgentBindingAction.edit)
                        : null,
                    child: Text(base.binding == null ? '设置基础绑定' : '修改模型与采样'),
                  ),
                  if (base.binding != null)
                    TextButton(
                      key: Key('agent-state-verify-${card.id}'),
                      onPressed: canEdit &&
                              base.modelIssue == null &&
                              base.presetIssue == null
                          ? () => verifyAgentState(card.id, card.name)
                          : null,
                      child: Text(
                          base.stateIssue == null ? '重新验源' : '验源 Agent 状态'),
                    ),
                  if (base.binding != null)
                    TextButton(
                      key: Key('agent-binding-restore-${card.id}'),
                      onPressed: canEdit
                          ? () => editAgentBinding(card.id, card.name,
                              AgentBindingAction.restoreInheritance)
                          : null,
                      child: const Text('恢复继承'),
                    ),
                ]),
              ],
              if (e.agentBindingIssues[card.id] case final issue?)
                Text(issue.message),
              if (agentBindingNotices[card.id] case final notice?)
                Text(notice, key: Key('agent-binding-notice-${card.id}')),
              if (e.agentBindingIssues.containsKey(card.id) ||
                  agentBindingNotices.containsKey(card.id))
                TextButton(
                  onPressed: canEdit ? () => reloadAgentBinding(card.id) : null,
                  child: const Text('重新读取角色绑定'),
                ),
            ],
          ),
        ),
      const Divider(height: 28),
    ];
  }

  List<Widget> models() => [
        if (e.allowsAgentBindings) ...[
          if (e.restoredRoutesPending)
            TextButton(
                key: const Key('verify-restored-model-routes'),
                onPressed:
                    e.canSave && !verifyingRoutes ? verifyRestoredRoutes : null,
                child: const Text('核验本机模型路由')),
          if (routeVerificationNotice case final text?) Text(text),
          if (widget.focusBindings) ...agentBindingFields(),
          ...modelOverrideFields(),
          const Divider(height: 28),
          if (!widget.focusBindings) ...agentBindingFields(),
          const Text('独立导演启用时使用此模型设置。角色的会话采样在下方单独保存。'),
        ] else
          const Text('模型覆盖与参数分别保存。保存一项不会同时保存另一项，请分别确认结果。'),
        if (!e.allowsAgentBindings)
          for (final source in e.modelSources)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(source.name,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                          '当前有效模型：${source.effective.isEmpty ? '未配置' : source.effective}'),
                      Text('来源：${source.source}'),
                      if (source.issue != null)
                        _status(source.issue!),
                      Text('清除会话覆盖后：${source.fallback}'),
                    ])),
        if (e.models.isEmpty)
          const Text('模型列表为空；请先在已有模型配置中配置模型服务。', key: Key('models-empty')),
        _labeledField(
          e.allowsAgentBindings ? '独立导演模型' : '会话模型覆盖',
          DropdownButtonFormField<String>(
            key: ValueKey('config-model-${e.modelDraft}'),
            initialValue: e.modelDraft,
            isExpanded: true,
            decoration: _decoration(),
            items: [
              DropdownMenuItem(
                  value: '',
                  child:
                      Text(e.allowsAgentBindings ? '使用全局默认模型' : '不覆盖，沿用继承链')),
              if (e.modelDraft.isNotEmpty &&
                  !e.models.any((m) => m['id'] == e.modelDraft))
                DropdownMenuItem(
                    value: e.modelDraft,
                    enabled: false,
                    child: Text('失效覆盖：${e.modelDraft}',
                        overflow: TextOverflow.ellipsis)),
              for (final id in e.models
                  .map((m) => m['id']?.toString() ?? '')
                  .where((s) => s.isNotEmpty)
                  .toSet())
                DropdownMenuItem(
                    value: id,
                    child: Text(id, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: e.canSave ? (v) => e.selectModel(v ?? '') : null),
        ),
        if (e.modelDraft.isNotEmpty && e.modelIssues[e.modelDraft] != null)
          _status(e.modelIssues[e.modelDraft]!),
        save(ConfigurationField.model,
            e.allowsAgentBindings ? '保存导演模型' : '保存模型覆盖', e.modelDirty),
      ];

  List<Widget> parameters() => [
        Text('会话参数', style: MuseTypography.cardTitle),
        if (e.allowsAgentBindings)
          const Text('数值留空时继承各角色的基础采样。会话参数在每个新回合开始时固定。')
        else
          const Text('数值留空表示继承角色卡或全局参数；仅保存本次明确修改的字段。思维强度与创作尺度可明确选择关闭。'),
        for (final k in labels.keys)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: _labeledField(labels[k]!, TextField(
                  key: Key('config-$k'),
                  controller: inputs[k],
                  readOnly: !e.canSave,
                  keyboardType: TextInputType.numberWithOptions(
                      decimal: k == 'temperature' || k == 'top_p'),
                  decoration: _decoration(hint: '继承', error: invalid[k]),
                  onChanged: (v) => number(k, v)))),
        enumField(
            'reasoning',
            '思维强度',
            [for (final v in ReasoningLevel.values) (key: v.key, label: v.key)],
            e.paramEdits.containsKey('reasoning')
                ? e.paramEdits['reasoning'] as String?
                : e.paramsBase.reasoning?.key),
        const SizedBox(height: 14),
        enumField(
            'story_scale',
            '创作尺度',
            const [
              (key: 'off', label: '关闭'),
              (key: 'standard', label: '标准'),
              (key: 'direct', label: '直白')
            ],
            e.paramEdits.containsKey('story_scale')
                ? e.paramEdits['story_scale'] as String?
                : e.paramsBase.storyScale?.key),
        const SizedBox(height: 12),
        save(ConfigurationField.params, '保存会话参数', e.paramsDirty),
      ];
  Future<void> verifyRestoredRoutes() async {
    setState(() => verifyingRoutes = true);
    try {
      await e.verifyRestoredRoutes();
      if (mounted) setState(() => routeVerificationNotice = '本机模型路由已核验。');
    } catch (error) {
      if (mounted) setState(() => routeVerificationNotice = error.toString());
    } finally {
      if (mounted) setState(() => verifyingRoutes = false);
    }
  }

  Widget modelBody() => SingleChildScrollView(
          key: const Key('chat-configuration-scroll'),
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
            Text(e.includeWorldbooks ? '会话设置' : '模型与会话配置',
                style: MuseTypography.sectionTitle),
            const SizedBox(height: 12),
            if (e.loading)
              const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator())),
            if (e.error != null) ...[
              Text(e.error!, key: const Key('config-error')),
              TextButton(
                  onPressed:
                      e.canRecheck ? (e.uncertain ? e.recheck : e.load) : null,
                  child: const Text('重新读取'))
            ],
            if (!e.loading && e.error == null) ...[
              if (e.isolationLinePending)
                const Text('完成当前故事线的升级后，即可配置模型、角色绑定与采样。')
              else ...[
                _section(models()),
                const SizedBox(height: MuseSpacing.s12),
                _section(parameters()),
              ],
            ],
            if (e.includeWorldbooks && !e.loading && e.error == null) ...[
              if (e.strategyDraft case final strategy?) ...[
                const SizedBox(height: 12),
                _labeledField('群聊发言策略', DropdownButtonFormField<String>(
                  initialValue: strategy,
                  isExpanded: true,
                  decoration: _decoration(),
                  items: [
                    for (final item in {
                      'manual': '手动选择发言角色',
                      'all': '全员依次发言',
                      'round_robin': '轮流发言',
                      'natural': '自然选择发言',
                      'pooled': '综合发言',
                      if (!const {
                        'manual',
                        'all',
                        'round_robin',
                        'natural',
                        'pooled'
                      }.contains(strategy))
                        strategy: '当前旧版策略',
                    }.entries)
                      DropdownMenuItem(
                          value: item.key, child: Text(item.value)),
                  ],
                  onChanged: e.canSave
                      ? (value) {
                          if (value != null) e.editSpeakerStrategy(value);
                        }
                      : null,
                )),
                notice(ConfigurationField.speakerStrategy),
              ],
              const SizedBox(height: MuseSpacing.s12),
              MuseSurfaceBox(
                child: Material(
                  type: MaterialType.transparency,
                  child: ExpansionTile(
                    title: Text('世界书', style: MuseTypography.cardTitle),
                    childrenPadding: const EdgeInsets.all(MuseSpacing.s16),
                    expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _labeledField('搜索世界书', TextField(
                        decoration: _decoration(),
                        onChanged: (value) =>
                            setState(() => bookQuery = value.trim().toLowerCase()),
                      )),
                      ...worldbooks(),
                    ],
                  ),
                ),
              ),
              if (_pendingBinding != null || _pendingOverride != null)
                TextButton(
                  onPressed: _savingAll
                      ? null
                      : () => setState(() {
                            if (_pendingBinding case final binding?) {
                              agentBindingNotices.remove(binding.id);
                            }
                            if (_pendingOverride != null) {
                              modelOverrideNotice = null;
                            }
                            _pendingBinding = null;
                            _pendingOverride = null;
                          }),
                  child: const Text('撤回待保存的角色设置'),
                ),
              worldbookNotice(),
              FilledButton(
                key: const Key('config-save-all'),
                onPressed: _canSaveAll ? _saveAll : null,
                child: const Text('保存更改'),
              ),
            ],
            if (e.saving)
              const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('正在保存并核实…')),
            if (e.uncertain)
              TextButton(
                  key: const Key('config-recheck'),
                  onPressed: e.canRecheck ? e.recheck : null,
                  child: const Text('重新读取保存结果')),
            if (widget.offerIsolationUpgrade || e.isolationLinePending)
              TextButton(
                  key: const Key('config-upgrade-isolation'),
                  onPressed: e.canSave && !e.modelDirty && !e.paramsDirty
                      ? () => Navigator.pop(context, true)
                      : null,
                  child: const Text('本线角色使用独立记忆')),
            const SizedBox(height: 10),
            TextButton(
                key: const Key('config-cancel'),
                onPressed: () => Navigator.pop(context),
                child: const Text('关闭 / 取消未保存修改')),
          ]));

  Widget worldbookBody() {
    final ready = !e.loading && e.error == null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 0),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('会话世界书', style: MuseTypography.sectionTitle),
            const SizedBox(height: 12),
            if (e.loading)
              const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator())),
            if (e.error != null) ...[
              Text(e.error!, key: const Key('config-error')),
              TextButton(
                  onPressed:
                      e.canRecheck ? (e.uncertain ? e.recheck : e.load) : null,
                  child: const Text('重新读取')),
            ],
            if (ready) ...[
              _labeledField('搜索合法世界书', TextField(
                key: const Key('worldbook-search'),
                decoration: _decoration(prefix: const Icon(Icons.search)),
                onChanged: (value) =>
                    setState(() => bookQuery = value.trim().toLowerCase()),
              )),
              const SizedBox(height: 8),
              Text(
                  '待保存：新增 ${e.addedBooks.length} 项 · 移除 ${e.removedBooks.length} 项',
                  key: const Key('worldbook-diff')),
              worldbookNotice(),
              worldbookSaveButton(),
            ],
          ])),
      Expanded(
          child: SingleChildScrollView(
              key: const Key('chat-configuration-scroll'),
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (ready) _section(worldbooks()),
                    if (e.saving)
                      const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text('正在保存并核实…')),
                    if (e.uncertain)
                      TextButton(
                          key: const Key('config-recheck'),
                          onPressed: e.canRecheck ? e.recheck : null,
                          child: const Text('重新读取保存结果')),
                    const SizedBox(height: 10),
                    TextButton(
                        key: const Key('config-cancel'),
                        onPressed: () => Navigator.pop(context),
                        child: const Text('关闭 / 取消未保存修改')),
                  ]))),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            minimumSize: const Size(44, 44),
            foregroundColor: palette.ink2,
            animationDuration: duration,
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size(44, 44),
            backgroundColor: palette.ink,
            foregroundColor: palette.canvas,
            animationDuration: duration,
          ),
        ),
        expansionTileTheme: theme.expansionTileTheme.copyWith(
          shape: const Border(),
          collapsedShape: const Border(),
          expansionAnimationStyle: AnimationStyle(duration: duration),
        ),
        visualDensity: VisualDensity.standard,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        splashColor: palette.surfaceHover,
        highlightColor: palette.surfaceHover,
      ),
      child: Material(
        color: palette.canvas,
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .86),
              child: PopScope(
                canPop: !_savingAll && !e.saving,
                child: e.worldbooksOnly ? worldbookBody() : modelBody(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    e.removeListener(changed);
    for (final c in inputs.values) {
      c.dispose();
    }
    super.dispose();
  }
}
