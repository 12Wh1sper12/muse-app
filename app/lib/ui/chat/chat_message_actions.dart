import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../application/chat_session.dart';
import '../../application/chat_workspace.dart';
import '../../models.dart';
import '../muse_theme.dart';
import 'chat_message_editor.dart';
import 'workspace_selector.dart';

/// Message actions shown at the end of the byline.
class ChatMessageMenu extends StatelessWidget {
  final ChatWorkspace workspace;
  final ChatMessage message;
  final VoidCallback onCopy, onEdit, onDelete;

  const ChatMessageMenu(
      {super.key,
      required this.workspace,
      required this.message,
      required this.onCopy,
      required this.onEdit,
      required this.onDelete});

  @override
  Widget build(BuildContext context) {
    final id = message.messageId;
    if (id == null || message.quarantined) return const SizedBox.shrink();
    return WorkspaceSelector(
      workspace: workspace,
      select: (w) => (w.chat?.state.canSend, w.chat?.canInspectMessages),
      builder: (context, _) {
        final chat = workspace.chat!;
        final canEdit = chat.canInspectMessages;
        final canDelete = chat.state.canSend;
        final palette = MusePaletteTheme.of(context);
        return PopupMenuButton<String>(
          key: Key('message-menu-$id'),
          tooltip: '消息操作',
          icon: Icon(Icons.more_horiz, size: 18, color: palette.ink3),
          constraints: const BoxConstraints(minWidth: 160),
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            minimumSize: const Size(44, 44),
            visualDensity: VisualDensity.standard,
            animationDuration: MuseMotion.resolve(context, MuseMotion.state),
          ),
          onSelected: (value) {
            switch (value) {
              case 'copy':
                onCopy();
              case 'edit':
                onEdit();
              case 'delete':
                onDelete();
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(
                key: Key('msg-copy-$id'),
                value: 'copy',
                child: const Text('复制')),
            PopupMenuItem(
                key: Key('msg-edit-$id'),
                value: 'edit',
                enabled: canEdit,
                child: const Text('编辑消息')),
            PopupMenuItem(
                key: Key('msg-delete-$id'),
                value: 'delete',
                enabled: canDelete,
                child: Text(
                  '删除消息',
                  style: MuseTypography.body.copyWith(color: palette.danger.fg),
                )),
          ],
        );
      },
    );
  }
}

/// Which of the latest reply's actions a [ChatReplyActions] shows.
enum ChatReplyParts {
  /// Versions, 重写 and 继续写 in one row (under the reply).
  all,

  /// The version switcher and the reply's status (under the reply, when
  /// the writing actions sit above the composer).
  versions,

  /// 重写 and 继续写 as quiet tags (above the composer).
  writing,
}

class ChatReplyActions extends StatelessWidget {
  final ChatWorkspace workspace;
  final ChatMessage message;
  final ChatReplyParts parts;
  const ChatReplyActions(
      {super.key,
      required this.workspace,
      required this.message,
      this.parts = ChatReplyParts.all});

  @override
  Widget build(BuildContext context) => WorkspaceSelector(
        workspace: workspace,
        select: (w) => (
          w.chat!.state.versionOf(message),
          w.chat!.state.canSend,
          w.chat!.state.isVersionTarget(message),
          w.chat!.state.completions[message.messageId]
        ),
        builder: (context, _) {
          final chat = workspace.chat!, state = chat.state;
          if (!state.isVersionTarget(message)) return const SizedBox.shrink();
          final version = state.versionOf(message);
          final completion = state.completions[message.messageId];
          final enabled = state.canSwitchVersion(message);
          final palette = MusePaletteTheme.of(context);
          final caption = MuseTypography.caption.copyWith(color: palette.ink3);
          final button = TextButton.styleFrom(
            minimumSize: const Size(44, 44),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            foregroundColor: palette.ink2,
            textStyle: MuseTypography.label,
            visualDensity: VisualDensity.standard,
            animationDuration: MuseMotion.resolve(context, MuseMotion.state),
            splashFactory: NoSplash.splashFactory,
          );
          const arrowTarget = BoxConstraints(minWidth: 44, minHeight: 44);
          final showVersions = parts != ChatReplyParts.writing;
          final showWriting = parts != ChatReplyParts.versions;
          final tags = parts == ChatReplyParts.writing;
          final writeButton = tags
              ? TextButton.styleFrom(
                  minimumSize: const Size(44, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  foregroundColor: palette.ink2,
                  backgroundColor: palette.dialogue.withValues(alpha: 0.08),
                  disabledBackgroundColor: palette.ink.withValues(alpha: 0.03),
                  textStyle: MuseTypography.caption,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  visualDensity: VisualDensity.standard,
                  tapTargetSize: MaterialTapTargetSize.padded,
                  animationDuration:
                      MuseMotion.resolve(context, MuseMotion.state),
                  splashFactory: NoSplash.splashFactory,
                )
              : button;
          return Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              if (showVersions) ...[
                if (completion == MessageCompletion.truncated ||
                    completion == MessageCompletion.truncatedUnverified)
                  Text('已截断', style: caption),
                if (completion == MessageCompletion.stopped)
                  Text('已停止', style: caption),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      tooltip: '上一个回复版本',
                      constraints: arrowTarget,
                      color: palette.ink2,
                      icon: const Icon(Icons.chevron_left, size: 18),
                      onPressed: state.canSwipeLeft(message)
                          ? () => chat.swipeLeft(message)
                          : null),
                  Semantics(
                      liveRegion: true,
                      label: '版本 ${version.index + 1} / ${version.count}',
                      child: Text(
                        '${version.index + 1}/${version.count}',
                        style:
                            MuseTypography.caption.copyWith(color: palette.ink2),
                      )),
                  IconButton(
                      tooltip: '下一个回复版本',
                      constraints: arrowTarget,
                      color: palette.ink2,
                      icon: const Icon(Icons.chevron_right, size: 18),
                      onPressed: state.canSwipeRight(message)
                          ? () => chat.swipeRight(message)
                          : null),
                ]),
              ],
              if (showWriting) ...[
                Tooltip(
                    message: '重写',
                    child: TextButton(
                        key: const Key('msg-regenerate'),
                        style: writeButton,
                        onPressed:
                            enabled ? () => chat.regenerate(message) : null,
                        child: const Text('重写'))),
                if (completion == MessageCompletion.truncated)
                  Tooltip(
                      message: '续写',
                      child: TextButton(
                          style: writeButton,
                          onPressed: enabled
                              ? () => chat.resumePartialReply(message)
                              : null,
                          child: const Text('续写')))
                else
                  Tooltip(
                      message: '接着这条往下写',
                      child: TextButton(
                          key: const Key('msg-continue'),
                          style: writeButton,
                          onPressed: enabled
                              ? () => chat.continueMessage(message)
                              : null,
                          child: const Text('继续写'))),
              ],
            ],
          );
        },
      );
}

class ChatQuarantineActions extends StatelessWidget {
  const ChatQuarantineActions({
    super.key,
    required this.controller,
    required this.message,
    required this.onEdit,
  });

  final ChatController controller;
  final ChatMessage message;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final line = controller.state.storyLineId;
    final enabled = controller.state.canSend;
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final secondary = TextButton.styleFrom(
      minimumSize: const Size(44, 44),
      foregroundColor: palette.ink2,
      visualDensity: VisualDensity.standard,
      animationDuration: duration,
      splashFactory: NoSplash.splashFactory,
    );
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(44, 44),
            backgroundColor: palette.ink,
            foregroundColor: palette.canvas,
            visualDensity: VisualDensity.standard,
            animationDuration: duration,
            splashFactory: NoSplash.splashFactory,
          ),
          onPressed: enabled ? onEdit : null,
          child: const Text('编辑后公开'),
        ),
        TextButton(
          style: secondary,
          onPressed: enabled
              ? () => controller.publishQuarantinedMessage(message, line)
              : null,
          child: const Text('仍要公开'),
        ),
        TextButton(
          style: secondary.copyWith(
            foregroundColor: WidgetStatePropertyAll(palette.danger.fg),
          ),
          onPressed: enabled
              ? () => controller.discardQuarantinedMessage(message, line)
              : null,
          child: const Text('丢弃'),
        ),
      ],
    );
  }
}

Future<void> copyChatMessage(BuildContext context, ChatMessage message) async {
  await Clipboard.setData(ClipboardData(text: message.content));
  if (context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
        content: Text('已复制'),
        duration: Duration(seconds: 1),
      ));
  }
}

Future<void> _editTailMessage(
  BuildContext context,
  ChatMessage message,
  ChatController? Function() currentChat,
  int Function() workspaceAction,
) async {
  final controller = currentChat();
  if (controller == null || !controller.beginMessageInspection()) return;
  final line = controller.state.storyLineId;
  final action = workspaceAction();
  try {
    final fresh = await controller.inspectMessage(message, line);
    if (!context.mounted ||
        !identical(currentChat(), controller) ||
        action != workspaceAction()) {
      return;
    }
    final target = await controller.prepareMessageEdit(fresh, line);
    if (!context.mounted ||
        !identical(currentChat(), controller) ||
        action != workspaceAction()) {
      return;
    }
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ChatMessageEditor(controller: controller, edit: target),
    );
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('消息或作用域已变化，请刷新后重试；未修改原文。')),
      );
    }
  } finally {
    await controller.endMessageInspection();
  }
}

Future<void> deleteChatMessage(
  BuildContext context,
  ChatMessage message, {
  required ChatController? Function() currentChat,
  required bool Function() ownsRoute,
}) async {
  final controller = currentChat();
  if (controller == null ||
      !controller.canInspectMessages ||
      message.quarantined ||
      message.messageId == null) {
    return;
  }
  final line = controller.state.storyLineId;
  bool ownsDeleteScope() =>
      context.mounted &&
      identical(currentChat(), controller) &&
      controller.state.storyLineId == line &&
      controller.state.canSend &&
      ownsRoute();
  final confirmed = await showChatDeleteMessageDialog(context);
  if (confirmed == true && ownsDeleteScope()) {
    await controller.delete(message, line);
  }
}

/// Direct edit for historical user/assistant messages outside the M2-4
/// tail-user transactional editor. Tail user messages still route through
/// [_editTailMessage] to preserve the M2-4 verification contract.
Future<void> editChatMessage(
  BuildContext context,
  ChatMessage message, {
  required ChatController? Function() currentChat,
  required int Function() workspaceAction,
}) async {
  final controller = currentChat();
  if (controller == null ||
      !controller.state.canSend ||
      message.quarantined ||
      message.messageId == null) {
    return;
  }
  final isTailUser = controller.versionHistory != null &&
      message.isUser &&
      message.variant == null &&
      controller.state.messages.lastOrNull?.messageId == message.messageId;
  if (isTailUser) {
    await _editTailMessage(context, message, currentChat, workspaceAction);
    return;
  }
  final line = controller.state.storyLineId;
  if (!controller.beginMessageInspection()) return;
  try {
    final fresh = await controller.inspectMessage(message, line);
    if (!context.mounted || !identical(currentChat(), controller)) return;
    var draft = fresh.content;
    final updated = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('编辑消息'),
        content: TextFormField(
          initialValue: draft,
          autofocus: true,
          minLines: 3,
          maxLines: 10,
          onChanged: (v) => draft = v,
          decoration: const InputDecoration(hintText: '输入消息内容'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final text = draft.trim();
              if (text.isNotEmpty) Navigator.pop(dialog, text);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (updated == null || !context.mounted || !identical(currentChat(), controller)) return;
    await controller.editInspectedMessage(fresh, updated, line);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('消息编辑未能确认，请刷新后重试。')));
    }
  } finally {
    await controller.endMessageInspection();
  }
}

/// Branch a new story line directly from the chat reading view.
Future<void> editChatQuarantinedMessage(
  BuildContext context,
  ChatMessage message,
  ChatController? Function() currentChat,
) async {
  final controller = currentChat();
  if (controller == null ||
      !controller.state.canSend ||
      !controller.beginMessageInspection()) {
    return;
  }
  try {
    final target = await controller.prepareQuarantineEdit(
        message, controller.state.storyLineId);
    if (!context.mounted || !identical(currentChat(), controller)) return;
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ChatMessageEditor(controller: controller, edit: target),
    );
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('隔离消息已变化，请刷新对话。')));
    }
  } finally {
    await controller.endMessageInspection();
  }
}

Future<bool?> showChatDeleteMessageDialog(BuildContext context) =>
    showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('删除这条消息？'),
        content: const Text('删除后无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('confirm-delete-message'),
            style: destructiveFilledButtonStyle(),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
