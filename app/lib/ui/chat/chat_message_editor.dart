import 'package:flutter/material.dart';

import '../../application/chat_session.dart';

/// A modal buffer is owned by this editor, including selection/composition.
/// Failure never replaces its TextEditingValue or mutates the chat composer.
class ChatMessageEditor extends StatefulWidget {
  final ChatController controller;
  final ChatMessageEdit edit;
  const ChatMessageEditor(
      {super.key, required this.controller, required this.edit});

  @override
  State<ChatMessageEditor> createState() => _ChatMessageEditorState();
}

class _ChatMessageEditorState extends State<ChatMessageEditor> {
  late final text = TextEditingController(text: widget.edit.initialText)
    ..selection =
        TextSelection.collapsed(offset: widget.edit.initialText.length);
  bool saving = false, stale = false;
  String? error;

  bool get composing =>
      text.value.composing.isValid && !text.value.composing.isCollapsed;

  Future<void> save() async {
    if (saving || stale || composing || text.text.trim().isEmpty) return;
    setState(() => saving = true);
    final result =
        await widget.controller.saveMessageEdit(widget.edit, text.text);
    if (!mounted) return;
    if (result == ChatMessageEditResult.saved) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      saving = false;
      stale = result == ChatMessageEditResult.stale;
      error = stale ? '原文或会话已变化，内容已保留；请复制后取消重开。' : '保存失败，内容已保留；可重试。';
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !saving,
      child: AlertDialog(
          key: const Key('message-edit-dialog'),
          scrollable: true,
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          title: Text(widget.edit.publishQuarantine ? '编辑后公开' : '编辑末条消息'),
          content: SizedBox(
              width: double.maxFinite,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(
                    key: const Key('message-edit-text'),
                    controller: text,
                    autofocus: true,
                    readOnly: saving,
                    minLines: 2,
                    maxLines: MediaQuery.viewInsetsOf(context).bottom > 0
                        ? (error == null ? 3 : 2)
                        : 6,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        labelText:
                            widget.edit.publishQuarantine ? '公开正文' : null),
                    style: const TextStyle(fontSize: 16, height: 1.5)),
                if (error != null)
                  Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(error!,
                          key: const Key('message-edit-error'),
                          style: TextStyle(
                              fontSize: 12,
                              height: 1.5,
                              color: Theme.of(context).colorScheme.error))),
              ])),
          actions: [
            TextButton(
                key: const Key('message-edit-cancel'),
                onPressed: saving ? null : () => Navigator.pop(context, false),
                child: const Text('取消')),
            ValueListenableBuilder<TextEditingValue>(
                valueListenable: text,
                builder: (context, value, _) => TextButton(
                    key: const Key('message-edit-save'),
                    onPressed: saving ||
                            stale ||
                            composing ||
                            value.text.trim().isEmpty
                        ? null
                        : save,
                    child: Text(saving
                        ? '正在保存…'
                        : error == null
                            ? (widget.edit.publishQuarantine ? '公开' : '保存')
                            : '重试保存'))),
          ]));

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }
}
