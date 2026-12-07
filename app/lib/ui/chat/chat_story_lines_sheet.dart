import 'package:flutter/material.dart';

import '../../application/chat_workspace.dart';
import '../../core/chat/story_line.dart' show defaultStoryLineId;
import '../muse_theme.dart';
import 'chat_design.dart';
import 'workspace_selector.dart';

/// Top slide-down drawer triggered from the center top-bar story line title.
/// Cleanly divided list of story lines + [+ 新建] + rename/delete, zero disclaimer text.
Future<void> showChatStoryLinesSheet(
  BuildContext context, {
  required ChatWorkspace workspace,
  required bool Function() isWorkspaceCurrent,
  required bool Function() ownsRoute,
  required bool Function(BuildContext) ownsSheet,
}) async {
  final controller = workspace.chat;
  if (controller == null || !context.mounted) {
    return;
  }
  FocusManager.instance.primaryFocus?.unfocus();
  final palette = MusePaletteTheme.of(context);
  final duration = MuseMotion.resolve(context, MuseMotion.enter);
  final target = await showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭故事线抽屉',
    barrierColor: Colors.black.withValues(alpha: 0.65),
    transitionDuration: duration,
    pageBuilder: (dialogContext, _, __) => Align(
      alignment: Alignment.topCenter,
      child: Material(
        color: palette.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(bottom: Radius.circular(MuseRadii.sheet)),
        ),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          bottom: false,
          child: WorkspaceSelector(
            workspace: workspace,
            select: (w) => (w.chat?.state, w.canSwitchStoryLine),
            builder: (selectorCtx, _) {
              final state = controller.state;
              final canManage =
                  isWorkspaceCurrent() && workspace.canSwitchStoryLine;
              final rowCount =
                  state.storyLines.isEmpty ? 1 : state.storyLines.length;
              final textScale =
                  (MediaQuery.textScalerOf(dialogContext).scale(16) / 16)
                      .clamp(1.0, 1.8);
              // Strictly cap visible rows to at most 3 full rows; 4+ lines scroll inside.
              final visibleRows = rowCount > 3 ? 3 : rowCount;
              final rowHeight = 68.0 * textScale;
              final listViewportHeight = visibleRows * rowHeight + 2.0;
              final drawerHeight =
                  (66.0 * textScale) + 26.0 + listViewportHeight;
              return SizedBox(
                height: drawerHeight,
                child: ScaffoldMessenger(
                  child: Scaffold(
                    backgroundColor: Colors.transparent,
                    body: Builder(
                      builder: (sheetCtx) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(18, 8, 8, 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    workspace.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: MuseTypography.cardTitle.copyWith(
                                      fontSize: 16,
                                      color: palette.ink,
                                    ),
                                  ),
                                ),
                                TextButton.icon(
                                  key: const Key('story-line-create'),
                                  icon: const Icon(Icons.add, size: 17),
                                  label: const Text('新建空白故事线'),
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(44, 44),
                                    padding: const EdgeInsets.symmetric(horizontal: 8),
                                    textStyle: MuseTypography.label,
                                    foregroundColor: palette.ink2,
                                    visualDensity: VisualDensity.standard,
                                    animationDuration: duration,
                                    splashFactory: NoSplash.splashFactory,
                                  ),
                                  onPressed: canManage
                                      ? () => _editStoryLine(
                                          sheetCtx, workspace, ownsSheet)
                                      : null,
                                ),
                                IconButton(
                                  tooltip: '关闭',
                                  onPressed: () => Navigator.pop(sheetCtx),
                                  constraints: const BoxConstraints(
                                    minWidth: 44,
                                    minHeight: 44,
                                  ),
                                  icon: Icon(Icons.close, size: 19, color: palette.ink2),
                                ),
                              ],
                            ),
                          ),
                          Divider(height: 0.5, color: palette.hairline),
                          Flexible(
                            child: Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 10, 16, 12),
                              child: ConstrainedBox(
                                key: const Key('story-line-list-viewport'),
                                constraints: BoxConstraints(
                                  maxHeight: listViewportHeight,
                                ),
                                child: state.storyLines.isEmpty
                                    ? Center(
                                        child: Text(
                                          '暂无故事线',
                                          textAlign: TextAlign.center,
                                          style: MuseTypography.caption
                                              .copyWith(color: palette.ink3),
                                        ),
                                      )
                                    : ClipRRect(
                                        borderRadius: MuseRadii.cardBorder,
                                        child: Material(
                                          color: palette.surface2,
                                          child: Scrollbar(
                                            thumbVisibility:
                                                state.storyLines.length > 3,
                                            child: ListView.separated(
                                              padding: EdgeInsets.zero,
                                              primary: true,
                                              shrinkWrap: true,
                                              itemCount:
                                                  state.storyLines.length,
                                              separatorBuilder: (_, __) =>
                                                  Divider(
                                                height: 0.5,
                                                thickness: 0.5,
                                                indent: 44,
                                                color: palette.hairline,
                                              ),
                                              itemBuilder: (_, idx) {
                                                final line =
                                                    state.storyLines[idx];
                                                return SizedBox(
                                                  height: rowHeight,
                                                  child: ChatSheetRow(
                                                    key: Key(
                                                        'story-line-${line.id}'),
                                                    icon: line.id ==
                                                            state.storyLineId
                                                        ? Icons.check
                                                        : Icons
                                                            .alt_route_outlined,
                                                    title: line.name,
                                                    selected: line.id ==
                                                        state.storyLineId,
                                                    enabled: line.id !=
                                                            state.storyLineId &&
                                                        canManage,
                                                    trailing:
                                                        PopupMenuButton<String>(
                                                      key: Key(
                                                          'story-line-menu-${line.id}'),
                                                      tooltip: '故事线操作',
                                                      icon: Icon(
                                                          Icons.more_horiz,
                                                          size: 18,
                                                          color: palette.ink2),
                                                      padding: EdgeInsets.zero,
                                                      style: IconButton.styleFrom(
                                                        minimumSize: const Size(44, 44),
                                                        visualDensity: VisualDensity.standard,
                                                        animationDuration: duration,
                                                      ),
                                                      enabled: canManage,
                                                      itemBuilder: (_) => [
                                                        const PopupMenuItem(
                                                          value: 'rename',
                                                          child: Text('重命名故事线'),
                                                        ),
                                                        if (line.id !=
                                                                defaultStoryLineId &&
                                                            state.storyLines
                                                                    .length >
                                                                1)
                                                          PopupMenuItem(
                                                            value: 'delete',
                                                            child: Text(
                                                              '删除故事线',
                                                              style: MuseTypography.body
                                                                  .copyWith(color: palette.danger.fg),
                                                            ),
                                                          ),
                                                      ],
                                                      onSelected: (choice) {
                                                        if (choice ==
                                                            'rename') {
                                                          _editStoryLine(
                                                            sheetCtx,
                                                            workspace,
                                                            ownsSheet,
                                                            lineId: line.id,
                                                            name: line.name,
                                                          );
                                                        } else {
                                                          _deleteStoryLine(
                                                            sheetCtx,
                                                            workspace,
                                                            ownsSheet,
                                                            line.id,
                                                          );
                                                        }
                                                      },
                                                    ),
                                                    onTap: () {
                                                      if (!ownsSheet(sheetCtx)) {
                                                        if (context.mounted &&
                                                            !isWorkspaceCurrent()) {
                                                          ScaffoldMessenger.of(
                                                                  context)
                                                              .showSnackBar(
                                                                  const SnackBar(
                                                                      content: Text(
                                                                          '当前会话已变化，本次未切换故事线。')));
                                                        }
                                                        return;
                                                      }
                                                      if (!workspace
                                                          .canSwitchStoryLine) {
                                                        return;
                                                      }
                                                      Navigator.pop(
                                                          sheetCtx, line.id);
                                                    },
                                                  ),
                                                );
                                              },
                                            ),
                                          ),
                                        ),
                                      ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ),
    transitionBuilder: (context, animation, _, child) {
      if (duration == Duration.zero) return child;
      return SlideTransition(
        position: animation.drive(
          Tween<Offset>(begin: const Offset(0, -1), end: Offset.zero)
              .chain(CurveTween(curve: MuseMotion.emphasizedDecelerate)),
        ),
        child: child,
      );
    },
  );
  if (target == null || !context.mounted) {
    return;
  }
  if (!isWorkspaceCurrent() || !identical(workspace.chat, controller)) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('当前会话已变化，本次未切换故事线。')));
    return;
  }
  if (!ownsRoute() || workspace.draftOwnership.retired) {
    return;
  }
  final result = await workspace.switchStoryLine(target);
  if (!context.mounted ||
      !ownsRoute() ||
      !isWorkspaceCurrent() ||
      !identical(workspace.chat, controller)) {
    return;
  }
  final line =
      controller.state.storyLines.where((l) => l.id == target).firstOrNull;
  final confirmed = line != null && controller.state.storyLineId == target;
  final message = switch (result) {
    ChatLineSwitchResult.done =>
      confirmed ? '已切换到「${line.name}」。' : '故事线已变化，请重新核实当前结果。',
    ChatLineSwitchResult.alreadyCurrent => '已是当前故事线。',
    ChatLineSwitchResult.draftFailed => '当前线草稿未能保存，本次未切换；输入已保留，请重试。',
    ChatLineSwitchResult.notApplied => '切换未能保存，当前线未变化；输入与草稿已保留。',
    ChatLineSwitchResult.refreshUncertain =>
      '切换可能已保存，页面尚未完成核实；请刷新结果后核对。两条线的草稿与输入均未丢弃。',
    ChatLineSwitchResult.draftUnverified =>
      '数据库已切换，但目标线草稿尚未核实；原文件与旧线输入已保留，暂不能发送。',
    ChatLineSwitchResult.notAllowed => '当前状态不可切换故事线。',
  };
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

Future<void> _editStoryLine(
  BuildContext sheet,
  ChatWorkspace workspace,
  bool Function(BuildContext) ownsSheet, {
  String? lineId,
  String name = '',
}) async {
  if (!ownsSheet(sheet) || !workspace.canSwitchStoryLine) {
    return;
  }
  final form = GlobalKey<FormState>();
  var draft = name;
  final entered = await showDialog<String>(
    context: sheet,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text(lineId == null ? '新建故事线' : '重命名故事线'),
      content: Form(
        key: form,
        child: TextFormField(
          key: const Key('story-line-name-field'),
          initialValue: name,
          autofocus: true,
          decoration: const InputDecoration(labelText: '故事线名称'),
          onChanged: (value) => draft = value,
          validator: (value) =>
              (value ?? '').trim().isEmpty ? '请输入故事线名称。' : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (form.currentState?.validate() == true) {
              Navigator.pop(dialog, draft.trim());
            }
          },
          child: const Text('保存'),
        ),
      ],
    ),
  );
  if (!sheet.mounted || entered == null || !ownsSheet(sheet)) {
    return;
  }
  await _saveStoryLineChange(
    sheet,
    ownsSheet,
    () async => lineId == null
        ? await workspace.createStoryLine(entered) != null
        : await workspace.renameStoryLine(lineId, entered),
    lineId == null ? '已新建故事线。' : '已重命名故事线。',
  );
}

Future<void> _deleteStoryLine(BuildContext sheet, ChatWorkspace workspace,
    bool Function(BuildContext) ownsSheet, String lineId) async {
  if (!ownsSheet(sheet) || !workspace.canSwitchStoryLine) {
    return;
  }
  final confirmed = await showDialog<bool>(
    context: sheet,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: const Text('删除故事线？'),
      content: const Text('删除后该故事线的消息、摘要与私有状态将被清理，且不可撤销。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('confirm-delete-story-line'),
          style: destructiveFilledButtonStyle(),
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('确认删除'),
        ),
      ],
    ),
  );
  if (!sheet.mounted || confirmed != true || !ownsSheet(sheet)) {
    return;
  }
  await _saveStoryLineChange(sheet, ownsSheet,
      () => workspace.deleteStoryLine(lineId), '已删除故事线。');
}

Future<void> _saveStoryLineChange(
  BuildContext sheet,
  bool Function(BuildContext) ownsSheet,
  Future<bool> Function() save,
  String success,
) async {
  var notice = '无法确认故事线操作结果，请核对列表后重试。';
  try {
    if (await save()) {
      notice = success;
    } else {
      notice = '当前状态无法修改故事线，请核对后重试。';
    }
  } catch (_) {}
  if (sheet.mounted && ownsSheet(sheet)) {
    ScaffoldMessenger.of(sheet)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(notice)));
  }
}
