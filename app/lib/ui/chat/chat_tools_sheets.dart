import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/chat_author_notes.dart';
import '../../application/chat_configuration.dart';
import '../../application/chat_reading_preferences.dart';
import '../../application/chat_workspace.dart';
import '../../application/provider_settings.dart';
import '../components/muse_components.dart';
import '../library/global_workspace_navigation.dart';
import '../muse_theme.dart';
import '../narrative/narrative_style.dart';
import '../narrative/narrative_text.dart';
import '../settings/appearance_preferences.dart';
import 'chat_agent_summary_sheet.dart';
import 'chat_author_desk_page.dart';
import 'chat_author_notes_sheet.dart';
import 'chat_configuration_sheet.dart';
import 'chat_design.dart';
import 'chat_isolation_upgrade.dart';
import 'workspace_selector.dart';

Future<String?> showChatMenuSheet(
  BuildContext context, {
  required ChatWorkspace workspace,
  required bool Function() canReadSettings,
  String activeModelLabel = '',
}) {
  return showMuseBottomSheet<String>(
    context: context,
    builder: (context) => MuseSectionGroup(
      dividerIndent: 44,
      children: [
        ChatSheetRow(
          icon: Icons.theater_comedy_outlined,
          title: '作者后台',
          subtitle: '编剧对话、私有记忆与剧情',
          enabled: workspace.chat != null && workspace.chat!.state.canSend,
          onTap: () => Navigator.pop(context, 'author'),
        ),
        ChatSheetRow(
          icon: Icons.tune,
          title: '会话设置',
          subtitle: activeModelLabel.isEmpty
              ? '模型、世界书与规则'
              : '当前：$activeModelLabel · 模型、世界书与规则',
          enabled: workspace.canConfigure,
          onTap: () => Navigator.pop(context, 'settings'),
        ),
        ChatSheetRow(
          icon: Icons.format_size,
          title: '阅读外观',
          subtitle: '字号、配色与纯文本',
          enabled: canReadSettings(),
          onTap: () => Navigator.pop(context, 'reading'),
        ),
      ],
    ),
  );
}

Future<void> showChatAuthorBackstageSheet(
  BuildContext context, {
  required ChatWorkspace workspace,
  required bool Function() isWorkspaceCurrent,
  required Future<void> Function() onAuthorNotes,
}) async {
  final chat = workspace.chat;
  if (chat == null || !chat.state.canSend) return;
  final line = chat.state.storyLineId;
  final choice = await showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    builder: (context) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        const ListTile(title: Text('作者后台')),
        ListTile(
            title: const Text('全知编剧台与剧情'),
            onTap: () => Navigator.pop(context, 'desk')),
        ListTile(
            title: const Text('本线角色私有记忆'),
            onTap: () => Navigator.pop(context, 'summaries')),
        ListTile(
            title: const Text('作者笔记'),
            onTap: () => Navigator.pop(context, 'notes')),
      ]),
    ),
  );
  if (!context.mounted || !isWorkspaceCurrent() || chat.state.storyLineId != line) {
    return;
  }
  if (choice == 'notes') {
    await onAuthorNotes();
  } else if (choice == 'desk') {
    if (!chat.beginInteraction()) return;
    try {
      await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => ChatAuthorDeskPage(
              api: workspace.api, sessionId: chat.sessionId)));
    } finally {
      await chat.endInteraction();
    }
  } else if (choice == 'summaries') {
    if (!chat.beginInteraction()) return;
    try {
      await showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          builder: (_) => ChatAgentSummarySheet(
              api: workspace.api,
              sessionId: chat.sessionId,
              storyLineId: line,
              storyLineName: chat.state.storyLineName,
              avatars: chat.state.avatars));
    } finally {
      await chat.endInteraction();
    }
  }
}

Future<int?> showChatOpeningsSheet(
  BuildContext context,
  ChatWorkspace Function() currentWorkspace,
) async {
  final p = currentWorkspace().preview;
  if (p == null || p.frozen) return null;
  return showMuseBottomSheet<int>(
    context: context,
    title: '选择开场',
    maxHeightFactor: 0.8,
    builder: (context) {
      final labels = ChatLabels.of(currentWorkspace());
      final palette = MusePaletteTheme.of(context);
      return MuseSectionGroup(
        children: [
          for (var i = 0; i < p.openings.length; i++)
            ChatSheetRow(
              title: '${i + 1}. ${labels.openingTitle(i)}',
              subtitle: p.openings[i].text.replaceAll('\n', ' '),
              selected: i == p.index,
              trailing: i == p.index
                  ? Icon(Icons.check, size: 17, color: palette.ink)
                  : null,
              onTap: () => Navigator.pop(context, i),
            ),
        ],
      );
    },
  );
}

Future<ChatReadingValue?> showChatReadingSettingsSheet(
    BuildContext context, ChatReadingValue initialValue) {
  var buffer = initialValue;
  return showMuseBottomSheet<ChatReadingValue>(
    context: context,
    title: '阅读外观',
    maxHeightFactor: 0.8,
    builder: (context) => StatefulBuilder(
      builder: (context, setBuffer) {
        final palette = MusePaletteTheme.of(context);
        final duration = MuseMotion.resolve(context, MuseMotion.state);
        final chipAnimation = AnimationStyle(
          duration: duration,
          reverseDuration: duration,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ThemePreferenceSelector(),
            const SizedBox(height: MuseSpacing.s12),
            MuseSectionGroup(
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('字号', style: MuseTypography.label.copyWith(color: palette.ink2)),
                      const SizedBox(height: MuseSpacing.s8),
                      Wrap(
                        spacing: MuseSpacing.s8,
                        children: [
                          for (final f in const [1.0, 1.25, 1.5])
                            ChoiceChip(
                              label: Text('${(f * 100).round()}%'),
                              labelStyle: MuseTypography.caption.copyWith(
                                color: f == buffer.factor ? palette.canvas : palette.ink2,
                              ),
                              selected: f == buffer.factor,
                              backgroundColor: palette.surface2,
                              selectedColor: palette.ink,
                              showCheckmark: false,
                              side: BorderSide.none,
                              shape: const StadiumBorder(),
                              visualDensity: VisualDensity.standard,
                              materialTapTargetSize: MaterialTapTargetSize.padded,
                              chipAnimationStyle: ChipAnimationStyle(
                                selectAnimation: chipAnimation,
                                avatarDrawerAnimation: chipAnimation,
                              ),
                              onSelected: (_) => setBuffer(
                                () => buffer = buffer.copyWith(factor: f),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: SwitchListTile(
                    key: const Key('reading-plain'),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                    title: Text(
                      '纯文本阅读',
                      style: MuseTypography.body.copyWith(color: palette.ink),
                    ),
                    subtitle: Text(
                      '保留原始标记',
                      style:
                          MuseTypography.caption.copyWith(color: palette.ink2),
                    ),
                    value: buffer.plain,
                    onChanged: (value) => setBuffer(
                      () => buffer = buffer.copyWith(plain: value),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: MuseSpacing.s16),
            FilledButton(
              key: const Key('reading-save'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(44, 44),
                backgroundColor: palette.ink,
                foregroundColor: palette.canvas,
                animationDuration: duration,
                splashFactory: NoSplash.splashFactory,
              ),
              onPressed: () => Navigator.pop(context, buffer),
              child: const Text('保存阅读设置'),
            ),
            const SizedBox(height: MuseSpacing.s4),
            TextButton(
              key: const Key('reading-cancel'),
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 44),
                foregroundColor: palette.ink2,
                animationDuration: duration,
                splashFactory: NoSplash.splashFactory,
              ),
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
          ],
        );
      },
    ),
  );
}

Future<void> showChatCastSheet(
  BuildContext context,
  ChatWorkspace Function() currentWorkspace,
) async {
  final workspace = currentWorkspace();
  final controller = workspace.chat;
  if (controller != null && !controller.beginInteraction()) return;
  String? action;
  try {
    if (controller != null) await controller.inspectParticipants();
    if (!context.mounted || !identical(currentWorkspace(), workspace)) return;
    final state = controller?.state;
    final members = state?.memberIds ?? [currentWorkspace().preview!.cardId];
    final retrySelection = state?.retryNeedsSpeakerSelection == true;
    action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .8),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            children: [
              DenovaSectionLabel(
                '同行角色',
                trailing: controller?.group == true
                    ? Text(
                        retrySelection
                            ? '选择发言角色'
                            : currentWorkspace().speakerStrategyLabel,
                        style: TextStyle(
                            fontSize: 12, color: museFaintFor(context)),
                      )
                    : null,
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
              ),
              MuseSectionGroup(
                dividerIndent: 52,
                children: [
                  for (final id in members)
                    Material(
                      type: MaterialType.transparency,
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 2),
                        leading: ChatAvatar(
                          state?.names[id] ?? currentWorkspace().preview?.name ?? '角色',
                          cardId: id,
                          avatarPath:
                              state?.avatars[id] ?? currentWorkspace().preview?.avatarPath,
                          size: 30,
                        ),
                        title: Text(
                          state?.names[id] ?? currentWorkspace().preview?.name ?? '角色',
                          style: TextStyle(
                              fontSize: 15,
                              color: Theme.of(context).colorScheme.onSurface),
                        ),
                        trailing: controller?.group == true &&
                                (currentWorkspace().manualSpeakerSelection || retrySelection)
                            ? TextButton(
                                onPressed: () => Navigator.pop(context, id),
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(44, 44),
                                  animationDuration: MuseMotion.resolve(context, MuseMotion.state),
                                ),
                                child: Text(
                                  state?.selectedSpeaker == id ? '已选' : '发言',
                                  style: TextStyle(
                                    color: state?.selectedSpeaker == id
                                        ? Theme.of(context)
                                            .colorScheme
                                            .onSurface
                                        : Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                  ),
                                ),
                              )
                            : null,
                      ),
                    ),
                ],
              ),
              if (controller?.group == true) ...[
                const SizedBox(height: 12),
                MuseSectionGroup(
                  dividerIndent: 48,
                  children: [
                    ChatSheetRow(
                      key: const Key('chat-auto-start'),
                      icon: Icons.play_circle_outline,
                      title: '启动自动发言',
                      subtitle: '最多 3 轮，可随时停止',
                      onTap: () => Navigator.pop(context, ':auto'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('无法核实会话角色：$error')));
    }
  } finally {
    await controller?.endInteraction();
  }
  if (!context.mounted ||
      !identical(currentWorkspace(), workspace) ||
      controller == null ||
      !identical(currentWorkspace().chat, controller)) {
    return;
  }
  if (action == ':auto') {
    controller.toggleAutoMode();
  } else if (action != null) {
    controller.selectSpeaker(action);
  }
}

/// Chat tools available from the composer.
Future<void> showChatToolsSheet(
  BuildContext context, {
  required ChatWorkspace workspace,
  required bool Function() isWorkspaceCurrent,
  required bool Function(BuildContext) ownsSheet,
  required bool Function() canReadSettings,
  required void Function(bool worldbooksOnly) onConfigure,
  required VoidCallback onAuthorNotes,
  required VoidCallback onCast,
  required VoidCallback onOpeningReview,
  required VoidCallback onStoryLines,
  required VoidCallback onReadingSettings,
}) {
  final controller = workspace.chat;
  return showMuseBottomSheet<void>(
    context: context,
    title: '对话工具',
    maxHeightFactor: 0.8,
    builder: (context) => WorkspaceSelector(
      workspace: workspace,
      select: (w) => (
        w.canSwitchStoryLine,
        w.canConfigure,
        w.canEditAuthorNotes,
        w.chat?.state.storyLineName
      ),
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MuseSectionGroup(
            dividerIndent: 48,
            children: [
              ChatSheetRow(
                key: const Key('chat-continue-tool'),
                icon: Icons.play_arrow_outlined,
                title: '继续',
                enabled: isWorkspaceCurrent() &&
                    controller?.state.canSend == true,
                onTap: () {
                  if (!ownsSheet(context) ||
                      !workspace.canSend) {
                    return;
                  }
                  Navigator.pop(context);
                  controller?.continueConversation();
                },
              ),
              ChatSheetRow(
                key: const Key('chat-worldbooks'),
                icon: Icons.public,
                title: '世界书',
                enabled:
                    isWorkspaceCurrent() && workspace.canConfigure,
                onTap: () {
                  if (!ownsSheet(context) ||
                      !workspace.canConfigure) {
                    return;
                  }
                  Navigator.pop(context);
                  onConfigure(true);
                },
              ),
              ChatSheetRow(
                key: const Key('chat-author-notes'),
                icon: Icons.edit_note_outlined,
                title: '作者笔记',
                enabled: isWorkspaceCurrent() &&
                    workspace.canEditAuthorNotes,
                onTap: () {
                  if (!ownsSheet(context) ||
                      !workspace.canEditAuthorNotes) {
                    return;
                  }
                  Navigator.pop(context);
                  onAuthorNotes();
                },
              ),
              ChatSheetRow(
                key: const Key('chat-cast'),
                icon: Icons.people_outline,
                title: '同行角色',
                enabled: isWorkspaceCurrent() &&
                    (controller == null || controller.state.canSend),
                onTap: () {
                  if (!ownsSheet(context)) return;
                  Navigator.pop(context);
                  onCast();
                },
              ),
              ChatSheetRow(
                key: const Key('chat-opening-review'),
                icon: Icons.menu_book_outlined,
                title: '本次开场',
                enabled: controller != null,
                onTap: () {
                  if (!ownsSheet(context)) return;
                  Navigator.pop(context);
                  onOpeningReview();
                },
              ),
              ChatSheetRow(
                key: const Key('chat-story-lines'),
                icon: Icons.alt_route_outlined,
                title: '故事线',
                subtitle: controller?.state.storyLineName,
                enabled: isWorkspaceCurrent() &&
                    workspace.canSwitchStoryLine,
                onTap: () {
                  if (!ownsSheet(context) ||
                      !workspace.canSwitchStoryLine) {
                    return;
                  }
                  Navigator.pop(context);
                  onStoryLines();
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          MuseSectionGroup(
            dividerIndent: 48,
            children: [
              ChatSheetRow(
                key: const Key('chat-reading-settings'),
                icon: Icons.text_fields,
                title: '阅读设置',
                enabled: canReadSettings(),
                onTap: () {
                  if (!ownsSheet(context)) return;
                  Navigator.pop(context);
                  onReadingSettings();
                },
              ),
              ChatSheetRow(
                key: const Key('chat-model-configuration'),
                icon: Icons.tune,
                title: '模型与会话配置',
                enabled:
                    isWorkspaceCurrent() && workspace.canConfigure,
                onTap: () {
                  if (!ownsSheet(context) ||
                      !workspace.canConfigure) {
                    return;
                  }
                  Navigator.pop(context);
                  onConfigure(false);
                },
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

Future<void> showChatOpeningReviewSheet(
    BuildContext context, ChatWorkspace workspace) async {
  if (workspace.chat == null || !context.mounted) return;
  final opening = workspace.savedOpening;
  await showMuseBottomSheet<void>(
    context: context,
    title: '本次开场',
    maxHeightFactor: 0.8,
    builder: (context) => opening.found
        ? NarrativeText(
            data: opening.text,
            style: NarrativeStyle.reading(Theme.of(context).brightness),
            selectable: true,
          )
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Text(
              '无固定开场记录。',
              style: MuseTypography.body.copyWith(
                color: MusePaletteTheme.of(context).ink2,
              ),
            ),
          ),
  );
}

Future<void> showChatConfigurationSheet(
  BuildContext context, {
  required ChatWorkspace workspace,
  required bool worldbooksOnly,
  required bool focusBindings,
  required ChatConfigurationAccess? access,
  required ProviderSettingsService? providers,
  required bool Function() isWorkspaceCurrent,
  required bool Function() ownsWorkspace,
  required bool Function() isRouteCurrent,
  required Future<void> Function() onApplied,
  required Future<void> Function() onUpgrade,
}) async {
  if (!ownsWorkspace() || !isRouteCurrent()) return;
  final editor = await workspace.openConfiguration(
    worldbooksOnly: worldbooksOnly,
    includeWorldbooks: !worldbooksOnly &&
        (GlobalWorkspaceScope.maybeOf(context)?.usesTabs ?? false),
    access: access,
    providers: providers,
    ownsWorkspace: ownsWorkspace,
  );
  if (editor == null) return;
  var upgrade = false;
  try {
    if (!context.mounted || !ownsWorkspace() || !isRouteCurrent()) {
      return;
    }
    upgrade = await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          builder: (_) => ChatConfigurationSheet(
            editor: editor,
            focusBindings: focusBindings,
            offerIsolationUpgrade: !worldbooksOnly &&
                (workspace.isolation?.canUpgrade == true ||
                    workspace.isolation?.linePending == true),
          ),
        ) ==
        true;
  } finally {
    await editor.close();
  }
  if (!context.mounted || !isWorkspaceCurrent()) return;
  workspace.applySavedConfiguration(editor);
  unawaited(onApplied());
  if (!worldbooksOnly && workspace.isolation?.strict == true) {
    await workspace.refreshIsolationStatus();
  }
  if (upgrade) await onUpgrade();
}

Future<void> showChatIsolationUpgradeSheet(
  BuildContext context, {
  required ChatWorkspace workspace,
  required bool Function() ownsWorkspace,
}) async {
  final controller = workspace.chat;
  if (!context.mounted ||
      !workspace.canConfigure ||
      controller == null ||
      !controller.beginInteraction()) {
    return;
  }
  final line = controller.state.storyLineId;
  var committed = false;
  try {
    workspace.dismissIsolationPrompt();
    committed = await showChatIsolationUpgrade(
      context,
      api: workspace.api,
      sessionId: controller.sessionId,
      lineId: line,
      names: controller.state.names,
      ownsWorkspace: () =>
          ownsWorkspace() &&
          controller.state.foreground &&
          controller.state.storyLineId == line,
    );
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('暂时无法读取迁移资料，请刷新后重试。')));
    }
  } finally {
    await controller.endInteraction(refreshHistory: committed);
    await workspace.refreshIsolationStatus();
  }
}

Future<void> showChatAuthorNotesSheet(
  BuildContext context, {
  required ChatWorkspace workspace,
  required ChatAuthorNotesAccess? access,
  required bool Function() ownsWorkspace,
  required bool Function() isRouteCurrent,
}) async {
  if (!ownsWorkspace() || !isRouteCurrent()) return;
  final editor = await workspace.openAuthorNotes(
    access: access,
    ownsWorkspace: ownsWorkspace,
  );
  if (editor == null) return;
  try {
    if (!context.mounted || !ownsWorkspace() || !isRouteCurrent()) {
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ChatAuthorNotesSheet(editor: editor),
    );
  } finally {
    await editor.close();
  }
}
