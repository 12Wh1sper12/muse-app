import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/card_link.dart';
import '../../application/file_operations.dart';
import '../characters/character_import_page.dart'
    show CharacterFilePicker, pickCharacterFile;
import '../components/muse_motion.dart';
import '../theme/muse_shell_tokens.dart';
import 'card_portrait.dart';
import 'multi_character_panel.dart';
import 'regex_scripts_panel.dart';
import 'web_mode_panel.dart';

/// Imports a SillyTavern card into the library: pick a file or a link,
/// read the preview, decide the multi-character mark, confirm. Parsing,
/// duplicate handling and the transactional save are the existing
/// [CardImportOperation]; this page only presents them. Pops with the
/// saved card id.
class RosterImportPage extends StatefulWidget {
  final ApiClient api;
  final CharacterFilePicker? pickFile;
  final CharacterLinkReader? readLink;

  const RosterImportPage(
      {super.key, required this.api, this.pickFile, this.readLink});

  @override
  State<RosterImportPage> createState() => _RosterImportPageState();
}

class _RosterImportPageState extends State<RosterImportPage> {
  final _link = TextEditingController();
  CardImportOperation? _operation;
  GameCardImportView? _view;
  MultiCharacterMark? _mark;
  bool _web = false;
  bool _busy = false, _saving = false, _allowDuplicate = false;
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _chooseFile() => _preview(widget.pickFile ?? pickCharacterFile);

  Future<void> _chooseLink() => _preview(() {
        final uri = Uri.parse(_link.text.trim());
        validateCharacterLink(uri);
        return (widget.readLink ?? readCharacterLink)(uri);
      });

  Future<void> _preview(CharacterFilePicker load) async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await load();
      if (file == null || !mounted) return;
      final operation = CardImportOperation(widget.api);
      final preview = await operation.preview(file.bytes, file.name);
      final view = await widget.api.describeCardImport(preview);
      if (!mounted) return;
      setState(() {
        _operation = operation;
        _view = view;
        _mark = view.suggestedMark;
        _web = false;
        _allowDuplicate = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _operation = null;
        _view = null;
        _error = switch (error) {
          CardImportException() => error.toString(),
          FormatException(:final message) =>
            '读不了这个文件：文件损坏、不是角色卡，或者超过大小上限。\n$message',
          _ => '文件没能读取，请重新选择。',
        };
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    final operation = _operation, view = _view;
    if (_busy || operation == null || view == null) return;
    if (view.hasDuplicates && !_allowDuplicate) return;
    setState(() {
      _busy = true;
      _saving = true;
      _error = null;
    });
    try {
      final saved = await operation.confirm(mark: _mark);
      var webSaved = true;
      if (_web) {
        try {
          await widget.api.setCardWebSettings(
              saved.id, const WebCardSettings(enabled: true));
        } catch (_) {
          webSaved = false;
        }
      }
      final receipt =
          await widget.api.inspectCardImportReceipt(operation.operationId);
      if (!mounted) return;
      final book = receipt.managedWorldbookName;
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.showSnackBar(SnackBar(
        content: Text(receipt.reused
            ? '这个文件导入过，已沿用原来的角色${book == null ? '' : '和世界书'}。'
            : book == null
                ? '已存入角色库。'
                : '已存入角色库。内嵌世界书另存为《$book》。'),
      ));
      if (!webSaved) {
        messenger?.showSnackBar(const SnackBar(
            content: Text('网页模式没能打开，可以在角色详情里再打开。')));
      }
      Navigator.of(context).pop(saved.id);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error is CardImportException
            ? error.toString()
            : '导入结果暂时无法确认，请再点一次导入。';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final view = _view;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: AppBar(title: Text(view == null ? '导入角色卡' : '导入预览')),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                children: [
                  Text(
                    '支持酒馆角色卡：PNG（图里带资料）或 JSON（V2 / V3）。'
                    'JSON 最大 32 MiB，PNG 最大 64 MiB。原文件会完整保留。',
                    style: MuseShellType.label.copyWith(color: palette.ink2),
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    key: const Key('roster-pick-file'),
                    onPressed: _busy ? null : _chooseFile,
                    icon: const Icon(Icons.folder_open_outlined, size: 18),
                    label: Text(view == null ? '选择文件' : '换一个文件'),
                  ),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                      child: TextField(
                        key: const Key('roster-import-url'),
                        controller: _link,
                        enabled: !_busy,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        style: MuseShellType.body.copyWith(color: palette.ink),
                        decoration: const InputDecoration(
                            isDense: true, hintText: '或者粘贴角色卡链接'),
                        onSubmitted: (_) => _chooseLink(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      key: const Key('roster-read-link'),
                      onPressed: _busy ? null : _chooseLink,
                      child: const Text('读取'),
                    ),
                  ]),
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.only(top: 16),
                      child: LinearProgressIndicator(minHeight: 2),
                    ),
                  if (_error case final message?)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        message,
                        key: const Key('roster-import-error'),
                        style:
                            MuseShellType.label.copyWith(color: palette.danger),
                      ),
                    ),
                  if (view != null) ...[
                    const SizedBox(height: 24),
                    MuseRise(
                      key: ValueKey(view.preview.fingerprint),
                      child: _PreviewBody(
                        view: view,
                        mark: _mark,
                        web: _web,
                        onWebChanged: _saving
                            ? null
                            : (value) => setState(() => _web = value),
                        onMarkChanged: _saving
                            ? null
                            : (mark) => setState(() => _mark = mark),
                        allowDuplicate: _allowDuplicate,
                        onAllowDuplicate: _busy
                            ? null
                            : (value) =>
                                setState(() => _allowDuplicate = value),
                        onOpenDuplicate: (id) => Navigator.of(context).pop(id),
                      ),
                    ),
                    const SizedBox(height: 24),
                    FilledButton(
                      key: const Key('confirm-roster-import'),
                      onPressed:
                          _busy || (view.hasDuplicates && !_allowDuplicate)
                              ? null
                              : _confirm,
                      child: Text(_saving ? '正在保存…' : '导入到角色库'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewBody extends StatelessWidget {
  final GameCardImportView view;
  final MultiCharacterMark? mark;
  final ValueChanged<MultiCharacterMark>? onMarkChanged;
  final bool web;
  final ValueChanged<bool>? onWebChanged;
  final bool allowDuplicate;
  final ValueChanged<bool>? onAllowDuplicate;
  final ValueChanged<String> onOpenDuplicate;

  const _PreviewBody({
    required this.view,
    required this.mark,
    required this.onMarkChanged,
    required this.web,
    required this.onWebChanged,
    required this.allowDuplicate,
    required this.onAllowDuplicate,
    required this.onOpenDuplicate,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final card = view.preview.card;
    final tags = [
      if (card['tags'] case final List list)
        for (final tag in list)
          if (tag is String && tag.trim().isNotEmpty) tag.trim(),
    ];
    final opening = card['first_mes']?.toString().trim() ?? '';
    final description = view.description.trim();
    final hasLore = view.embeddedLoreCount > 0;
    final rule = Container(
        height: 1,
        margin: const EdgeInsets.symmetric(vertical: 20),
        color: palette.hairline);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            SizedBox(
              width: 112,
              child: AspectRatio(
                aspectRatio: 3 / 4,
                child: ClipRRect(
                  borderRadius: const BorderRadius.all(Radius.circular(6)),
                  child: CardArt(
                    name: view.name,
                    bytes: view.preview.format == 'png'
                        ? view.preview.bytes
                        : null,
                    maxDimension: 448,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (multiCharacterLabel(mark) case final label?) ...[
                    PortraitLabel(label, accent: true),
                    const SizedBox(height: 8),
                  ],
                  Text(
                    view.name.isEmpty ? '未命名' : view.name,
                    key: const Key('roster-import-name'),
                    style: MuseShellType.display
                        .copyWith(fontSize: 22, color: palette.ink),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    [
                      '${view.greetingCount} 个开场',
                      if (hasLore) '内嵌世界书 ${view.embeddedLoreCount} 条',
                      view.preview.fileName,
                    ].join(' · '),
                    style: MuseShellType.caption.copyWith(color: palette.ink3),
                  ),
                  if (tags.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      tags.take(8).map((t) => '#$t').join('  '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          MuseShellType.caption.copyWith(color: palette.ink2),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (view.name == 'Unnamed') ...[
          const SizedBox(height: 12),
          Text('这张卡没有名字，会先存为 Unnamed，之后可以改。',
              style: MuseShellType.label.copyWith(color: palette.danger)),
        ],
        if (description.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(description,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: MuseShellType.body.copyWith(color: palette.ink)),
        ],
        if (opening.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('开场白',
              style: MuseShellType.overline.copyWith(color: palette.ink3)),
          const SizedBox(height: 6),
          Text(opening,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: MuseShellType.body.copyWith(color: palette.ink2)),
        ],
        rule,
        MultiCharacterPanel(
          key: const Key('roster-import-multi'),
          value: mark,
          detection: view.multiCharacter,
          onChanged: onMarkChanged,
        ),
        if (view.regexScripts.isNotEmpty) ...[
          rule,
          RegexScriptsPanel(
            key: const Key('roster-import-regex'),
            scripts: view.regexScripts,
          ),
        ],
        if (readWebCardSignals(card) case final signals
            when signals.isFrontEnd) ...[
          rule,
          WebModePanel(
            key: const Key('roster-import-web'),
            signals: signals,
            settings: WebCardSettings(enabled: web),
            onChanged: onWebChanged == null
                ? null
                : (settings) => onWebChanged!(settings.enabled),
          ),
        ],
        if (view.usesStoryVariables || view.usesGlobalVariables) ...[
          rule,
          Text('变量',
              style: MuseShellType.title.copyWith(color: palette.ink)),
          const SizedBox(height: 4),
          Text(
            [
              if (view.usesStoryVariables)
                '卡里用到了变量（{{getvar}}、{{setvar}} 或 MVU）。每条故事线各存一份，'
                    '幕后的"故事变量"里能看到。',
              if (view.usesGlobalVariables)
                '卡里用到了全局变量（{{getglobalvar}} 等），Muse 不支持跨对话共享的变量，'
                    '这些宏会原样留在文字里。',
            ].join('\n'),
            key: const Key('roster-import-variables'),
            style: MuseShellType.label.copyWith(
                color: view.usesGlobalVariables ? palette.danger : palette.ink2),
          ),
        ],
        if (hasLore) ...[
          rule,
          Text('内嵌世界书',
              style: MuseShellType.title.copyWith(color: palette.ink)),
          const SizedBox(height: 4),
          Text(
            '${view.embeddedLoreCount} 条。导入后另存为一本世界书《${view.name} · 内嵌世界书》，'
            '在“世界书”里可以单独编辑；卡里的原文不变。',
            key: const Key('roster-import-lore'),
            style: MuseShellType.label.copyWith(color: palette.ink2),
          ),
        ],
        if (view.hasDuplicates) ...[
          rule,
          Text('导入过同一个文件',
              style: MuseShellType.title.copyWith(color: palette.ink)),
          const SizedBox(height: 4),
          Text(
            hasLore
                ? '确认后会沿用上次导入的角色和世界书，不会再存一份，也不会覆盖你后来的修改。'
                : '可以去看已有的角色，或者再存一份独立的副本；原来的卡不受影响。',
            style: MuseShellType.label.copyWith(color: palette.ink2),
          ),
          for (final duplicate in view.duplicates)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => onOpenDuplicate(duplicate.cardId),
                child: Text('查看已有的「${duplicate.cardName}」'),
              ),
            ),
          MergeSemantics(
            child: Row(children: [
              Expanded(
                child: Text(hasLore ? '沿用上次的导入结果' : '仍然再存一份',
                    style: MuseShellType.body.copyWith(color: palette.ink)),
              ),
              Switch(
                key: const Key('roster-allow-duplicate'),
                value: allowDuplicate,
                onChanged: onAllowDuplicate,
              ),
            ]),
          ),
        ],
        rule,
        _CompatibilityNotes(view: view),
      ],
    );
  }
}

class _CompatibilityNotes extends StatefulWidget {
  final GameCardImportView view;

  const _CompatibilityNotes({required this.view});

  @override
  State<_CompatibilityNotes> createState() => _CompatibilityNotesState();
}

class _CompatibilityNotesState extends State<_CompatibilityNotes> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final view = widget.view;
    final style = MuseShellType.caption.copyWith(color: palette.ink2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: const Key('roster-import-compat'),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Expanded(
                child: Text('字段兼容情况',
                    style: MuseShellType.label.copyWith(color: palette.ink)),
              ),
              AnimatedRotation(
                turns: _open ? 0.5 : 0,
                duration:
                    MuseShellMotion.resolve(context, MuseShellMotion.state),
                curve: MuseShellMotion.ease,
                child: Icon(Icons.expand_more, size: 18, color: palette.ink3),
              ),
            ]),
          ),
        ),
        MuseCollapse(
          open: _open,
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '按现有提示词规则生效：${view.effectiveFields.join('、')}\n'
              '保留，部分要换算：${view.needsMappingFields.join('、')}\n'
              '只保存：${view.savedOnlyFields.join('、')}\n'
              '不运行卡里的脚本，不下载外部资源；写了 system_prompt 时，它会代替默认的简介、性格、场景槽位。',
              style: style,
            ),
          ),
        ),
      ],
    );
  }
}
