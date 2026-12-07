import 'package:flutter/material.dart';

import '../../application/chat_author_notes.dart';
import '../components/muse_status_banner.dart';
import '../theme/muse_tokens.dart';

class ChatAuthorNotesSheet extends StatefulWidget {
  final ChatAuthorNotes editor;
  const ChatAuthorNotesSheet({super.key, required this.editor});
  @override
  State<ChatAuthorNotesSheet> createState() => _ChatAuthorNotesSheetState();
}

class _ChatAuthorNotesSheetState extends State<ChatAuthorNotesSheet> {
  ChatAuthorNotes get e => widget.editor;
  final input = TextEditingController();
  bool seeded = false;
  bool get composing =>
      input.value.composing.isValid && !input.value.composing.isCollapsed;
  @override
  void initState() {
    super.initState();
    e.addListener(changed);
    input.addListener(edited);
    e.load();
  }

  void changed() {
    if (!mounted) return;
    if (!seeded && !e.loading && !e.blocked) {
      seeded = true;
      input.value = TextEditingValue(
          text: e.draft,
          selection: TextSelection.collapsed(offset: e.draft.length));
    }
    setState(() {});
  }

  void edited() {
    if (input.text != e.draft) e.edit(input.text);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final success = e.result == AuthorNotesResult.saved;
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final secondary = TextButton.styleFrom(
      minimumSize: const Size(44, 44),
      visualDensity: VisualDensity.standard,
      foregroundColor: palette.ink2,
      animationDuration: duration,
    );
    const border = OutlineInputBorder(
      borderRadius: MuseRadii.fieldBorder,
      borderSide: BorderSide.none,
    );
    return ClipRRect(
      borderRadius: MuseRadii.sheetTop,
      child: ColoredBox(
        color: palette.backstageCanvas,
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .86),
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width),
                  0,
                  MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width),
                  MuseSpacing.s20,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                  const MuseBackstageHeaderBar(scopeLabel: '幕后调度 · 不会写入公开聊天'),
                  Text('作者笔记',
                      style: MuseTypography.sectionTitle.copyWith(color: palette.ink)),
                  const SizedBox(height: MuseSpacing.s12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.lock_outline, size: 16, color: palette.ink2),
                      const SizedBox(width: MuseSpacing.s8),
                      Expanded(
                        child: Text('幕后调度笔记，不会写入公开聊天。保存后按现有导演规则使用。',
                            style: MuseTypography.label.copyWith(color: palette.ink2)),
                      ),
                    ],
                  ),
                  const SizedBox(height: MuseSpacing.s16),
                  if (e.loading)
                    Padding(
                      padding: const EdgeInsets.all(MuseSpacing.s24),
                      child: Center(child: CircularProgressIndicator(color: palette.ink)),
                    ),
                  if (seeded) ...[
                    ExcludeSemantics(
                      child: Text('本会话作者笔记',
                          style: MuseTypography.label.copyWith(color: palette.ink2)),
                    ),
                    const SizedBox(height: MuseSpacing.s8),
                    Semantics(
                      label: '本会话作者笔记',
                      child: TextField(
                        key: const Key('author-notes-input'),
                        controller: input,
                        minLines: 5,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.newline,
                        readOnly: !e.canSave,
                        style: MuseTypography.body.copyWith(color: palette.ink),
                        cursorColor: palette.ink,
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: palette.surface2,
                          hintText: '写下节奏、氛围或铺垫要求',
                          hintStyle: MuseTypography.body.copyWith(color: palette.ink2),
                          border: border,
                          enabledBorder: border,
                          focusedBorder: border.copyWith(
                            borderSide: BorderSide(color: palette.ink2, width: 1.5),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (composing)
                    Text('请先确认输入法候选，再保存笔记。',
                        style: MuseTypography.label.copyWith(color: palette.ink2)),
                  if (e.notice case final notice?)
                    _status(notice, success ? palette.ok : palette.warn,
                        success ? Icons.lock_outline : Icons.warning_amber_rounded,
                        textKey: const Key('author-notes-result')),
                  for (final warning in e.warnings)
                    _status('泄漏扫描警告：$warning', palette.warn, Icons.warning_amber_rounded,
                        textKey: ValueKey('author-warning-$warning')),
                  if (!e.warningsKnown)
                    _status('泄漏扫描回执尚未核实，不能据此认定没有警告。',
                        palette.warn, Icons.warning_amber_rounded),
                  if (e.saving)
                    Text('正在保存并核实…',
                        style: MuseTypography.label.copyWith(color: palette.ink2)),
                  const SizedBox(height: MuseSpacing.s12),
                  FilledButton(
                    key: const Key('author-notes-save'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(44, 44),
                      visualDensity: VisualDensity.standard,
                      backgroundColor: palette.ink,
                      foregroundColor: palette.backstageCanvas,
                      animationDuration: duration,
                    ),
                    onPressed: e.canSave && e.dirty && !composing
                        ? () {
                            FocusManager.instance.primaryFocus?.unfocus();
                            e.save();
                          }
                        : null,
                    child: const Text('保存作者笔记'),
                  ),
                  if (e.result == AuthorNotesResult.uncertain)
                    TextButton(
                      key: const Key('author-notes-recheck'),
                      style: secondary,
                      onPressed: e.saving
                          ? null
                          : () {
                              FocusManager.instance.primaryFocus?.unfocus();
                              e.recheck();
                            },
                      child: const Text('重新读取保存结果'),
                    ),
                  TextButton(
                    key: const Key('author-notes-cancel'),
                    style: secondary,
                    onPressed: () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      Navigator.pop(context);
                    },
                    child: const Text('关闭 / 取消未保存修改'),
                  ),
                ],
              ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _status(String message, MuseSemanticColor colors, IconData icon,
      {Key? textKey}) {
    final palette = MusePaletteTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: MuseSpacing.s8),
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
                Icon(icon, size: 16, color: colors.mark),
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

  @override
  void dispose() {
    e.removeListener(changed);
    input.removeListener(edited);
    input.dispose();
    super.dispose();
  }
}
