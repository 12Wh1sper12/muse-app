import 'package:flutter/material.dart';

import '../../api.dart';
import '../../models.dart' show ChatMessage;
import '../../application/chat_session.dart' show MessageCompletion;
import '../../application/chat_author_notes.dart';
import '../../application/chat_configuration.dart';
import '../../application/chat_reading_preferences.dart';
import '../../application/chat_workspace.dart';
import '../../application/game_workspace.dart';
import '../../application/provider_settings.dart';
import '../chat/chat_agent_summary_sheet.dart';
import '../chat/chat_author_desk_page.dart';
import '../chat/chat_composer.dart';
import '../chat/chat_header.dart';
import '../chat/chat_host.dart';
import '../chat/chat_message_actions.dart';
import '../chat/chat_reading_view.dart';
import '../chat/workspace_selector.dart';
import '../settings/player_persona_page.dart';
import '../muse_theme.dart';
import '../theme/muse_shell_theme_data.dart';
import '../theme/muse_shell_tokens.dart';
import '../web/web_mode_host.dart';
import 'game_backstage_sheet.dart';

/// 游戏模式的聊天页：B 对话流（群聊，带头像和名字）加 C 幕后控制台
/// （导演指令、角色心事、怀疑、已揭示的真相；角色看不到）。
///
/// Lifecycle, drafts, sending and every shared sheet live in [ChatHost];
/// this page is layout plus the game-only actions.
class GameChatPage extends StatelessWidget {
  final ChatWorkspace workspace;
  final ApiClient api;
  final String gameId;
  final String gameName;
  final ChatConfigurationAccess? configurationAccess;
  final ProviderSettingsService? configurationProviders;
  final ChatAuthorNotesAccess? authorNotesAccess;
  final ChatReadingPreferences? readingPreferences;

  const GameChatPage({
    super.key,
    required this.workspace,
    required this.api,
    required this.gameId,
    required this.gameName,
    this.configurationAccess,
    this.configurationProviders,
    this.authorNotesAccess,
    this.readingPreferences,
  });

  static const palette = MuseShellPalette.gameChat;

  @override
  Widget build(BuildContext context) => MuseShellScope(
        palette: palette,
        // The reused chat widgets (reader, composer, message actions, sheets)
        // read the old reader palette; give them the game palette's colours.
        child: Builder(
          builder: (context) => Theme(
            data: Theme.of(context)
                .copyWith(extensions: [museReadingPalette(palette)]),
            child: ChatHost(
              workspace: workspace,
              configurationAccess: configurationAccess,
              configurationProviders: configurationProviders,
              authorNotesAccess: authorNotesAccess,
              readingPreferences: readingPreferences,
              builder: _layout,
            ),
          ),
        ),
      );

  Widget _layout(BuildContext context, ChatHostState host) {
    final w = host.workspace;
    final textScale = MediaQuery.textScalerOf(context);
    final scale = textScale.scale(17) / 17 * host.factor;
    final readingFeedback = host.readingFeedback;
    return Scaffold(
      backgroundColor: palette.canvas,
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        automaticallyImplyLeading: false,
        leading: IconButton(
          key: const Key('game-chat-back'),
          tooltip: '返回',
          icon: const Icon(Icons.arrow_back),
          onPressed: host.leave,
        ),
        titleSpacing: 0,
        title: _GameTitle(workspace: w, gameName: gameName),
        actions: [
          WorkspaceSelector<bool>(
            workspace: w,
            select: (w) => w.chat != null,
            builder: (context, live) => IconButton(
              key: const Key('game-chat-backstage'),
              tooltip: '幕后',
              icon: const Icon(Icons.theater_comedy_outlined),
              onPressed: live ? () => _backstage(context, host) : null,
            ),
          ),
          IconButton(
            key: const Key('game-chat-menu'),
            tooltip: '更多',
            icon: const Icon(Icons.more_horiz),
            onPressed: () => _menu(context, host),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  host.instrumentReader(
                    WebModeHost(
                      key: ObjectKey(w),
                      api: api,
                      child: ChatReadingView(
                        key: ObjectKey(w),
                        viewportKey: host.readerKey,
                        tailEndKey: host.tailEndKey,
                        workspace: w,
                        look: ChatReadingLook.portrait,
                        pagePalette: true,
                        onInspectWorldbooks: () => host.configure(w, true),
                        onConfigureBindings: () =>
                            host.configure(w, false, focusBindings: true),
                        onProviderSettings: host.providerSettings,
                        onUpgrade: host.upgradeIsolation,
                        onRetainLegacy: host.retainLegacyIsolation,
                        scroll: host.scroll,
                        scale: scale,
                        plain: host.plain,
                        preferenceNotice: readingFeedback == null
                            ? null
                            : Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 10),
                                child: Text(
                                  readingFeedback,
                                  key: const Key('reading-result'),
                                  style: MuseShellType.caption
                                      .copyWith(color: palette.ink2),
                                ),
                              ),
                        quarantineActions: host.quarantineActions,
                        userActions: (message) =>
                            host.messageActions(message, editButton: true),
                        // The version arrows sit at the reply's right edge;
                        // 重写 / 继续写 are in the composer's ☰ menu.
                        actions: (message) => Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: ChatReplyActions(
                              workspace: w,
                              message: message,
                              parts: ChatReplyParts.versions),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: ChatJumpLatestOverlay(
                      workspace: w,
                      tailFollow: host.tailFollow,
                      canvas: palette.canvas,
                    ),
                  ),
                ],
              ),
            ),
            WorkspaceSelector(
              workspace: w,
              select: (w) => (
                w.isPreview,
                w.preview?.index,
                w.canChangeOpening,
                w.preview?.frozen
              ),
              builder: (context, _) => w.isPreview
                  ? ChatOpeningNav(workspace: w, onChoose: host.openings)
                  : const SizedBox.shrink(),
            ),
            WorkspaceSelector(
              workspace: w,
              select: (w) => w.composerState,
              builder: (context, composer) => ChatComposer(
                workspace: w,
                composer: composer,
                factor: host.factor,
                flat: true,
                leading: _OptionsMenu(
                  workspace: w,
                  onClose: host.leave,
                  onAuthorNotes: () => host.authorNotes(w),
                  onStoryLines: () => host.storyLines(expected: w),
                ),
                activeModelRouteListenable: host.activeModelRoute,
                onCast: host.cast,
                onTools: host.tools,
                onConfigure: () => host.configure(w, false),
                onSending: host.beginExplicitTurn,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _backstage(BuildContext context, ChatHostState host) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final w = host.workspace;
    final chat = w.chat;
    if (chat == null) return;
    final choice = await showModalBottomSheet<BackstageLink>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => MuseShellScope(
        palette: palette,
        child: GameBackstageSheet(api: api, sessionId: chat.sessionId),
      ),
    );
    if (choice == null || !context.mounted || !identical(host.workspace, w)) {
      return;
    }
    switch (choice) {
      case BackstageLink.desk:
        await _authorDesk(context, w);
      case BackstageLink.memories:
        await _memories(context, w);
    }
  }

  Future<void> _authorDesk(BuildContext context, ChatWorkspace w) async {
    final chat = w.chat;
    if (chat == null || !chat.beginInteraction()) return;
    try {
      await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) =>
              ChatAuthorDeskPage(api: api, sessionId: chat.sessionId)));
    } finally {
      await chat.endInteraction();
    }
  }

  Future<void> _memories(BuildContext context, ChatWorkspace w) async {
    final chat = w.chat;
    if (chat == null || !chat.beginInteraction()) return;
    try {
      await showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          builder: (_) => ChatAgentSummarySheet(
              api: api,
              sessionId: chat.sessionId,
              storyLineId: chat.state.storyLineId,
              storyLineName: chat.state.storyLineName,
              avatars: chat.state.avatars));
    } finally {
      await chat.endInteraction();
    }
  }

  Future<void> _menu(BuildContext context, ChatHostState host) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final w = host.workspace;
    final chat = w.chat;
    final group = chat != null && chat.group;
    final choice = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (_) => MuseShellScope(
        palette: palette,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (group)
                _MenuRow(
                  key: const Key('game-chat-strategy'),
                  icon: Icons.forum_outlined,
                  title: '发言方式',
                  subtitle: w.speakerStrategyLabel,
                  enabled: !chat.state.busy,
                  value: 'strategy',
                ),
              _MenuRow(
                key: const Key('game-chat-author-notes'),
                icon: Icons.sticky_note_2_outlined,
                title: '作者注',
                subtitle: '每一轮都提醒模型的话',
                enabled: chat != null,
                value: 'notes',
              ),
              _MenuRow(
                key: const Key('game-chat-settings'),
                icon: Icons.tune,
                title: '故事线设置',
                subtitle: '模型、世界书与规则',
                enabled: w.canConfigure,
                value: 'settings',
              ),
              _MenuRow(
                key: const Key('game-chat-reading'),
                icon: Icons.format_size,
                title: '阅读外观',
                subtitle: '字号、行距与纯文本',
                enabled: host.canReadSettings,
                value: 'reading',
              ),
              const _MenuRow(
                key: Key('game-chat-persona'),
                icon: Icons.person_outline,
                title: '玩家设定',
                subtitle: '{{user}} 的名字、自我介绍和附加指令',
                value: 'persona',
              ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted || !identical(host.workspace, w)) return;
    switch (choice) {
      case 'strategy':
        await _strategy(context, w);
      case 'notes':
        await host.authorNotes(w);
      case 'settings':
        await host.configure(w, false);
      case 'reading':
        await host.readingSettings();
      case 'persona':
        await Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => PlayerPersonaPage(api: api)));
    }
  }

  Future<void> _strategy(BuildContext context, ChatWorkspace w) async {
    final chat = w.chat;
    if (chat == null) return;
    final current = w.speakerStrategy;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (_) => MuseShellScope(
        palette: palette,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in gameSpeakerStrategies.entries)
                ListTile(
                  key: Key('game-chat-strategy-${entry.key}'),
                  title: Text(entry.value),
                  trailing: entry.key == current
                      ? Icon(Icons.check, color: palette.accent)
                      : null,
                  onTap: () => Navigator.of(context).pop(entry.key),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || chosen == current || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (chat.state.busy) throw StateError('busy');
      await api.saveGroupSpeakerStrategy(chat.sessionId,
          expected: current, strategy: chosen);
      w.adoptSavedSpeakerStrategy(chosen);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
            SnackBar(content: Text('已改为${w.speakerStrategyLabel}。')));
    } catch (_) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('没能改发言方式，请等这一轮结束再试。')));
    }
  }
}

/// The composer's ☰ menu, grouped and ordered as SillyTavern's options
/// menu, with what Muse has: 关闭聊天; 作者注; 管理故事线 (its chat files);
/// and, nearest the button, 重写 and 继续写 (or 续写) for the latest reply.
class _OptionsMenu extends StatelessWidget {
  final ChatWorkspace workspace;
  final VoidCallback onClose, onAuthorNotes, onStoryLines;

  const _OptionsMenu({
    required this.workspace,
    required this.onClose,
    required this.onAuthorNotes,
    required this.onStoryLines,
  });

  /// The latest reply, while nothing is being prepared or written.
  static ChatMessage? _target(ChatWorkspace w) {
    final state = w.chat?.state;
    if (state == null ||
        w.isPreview ||
        state.preparingTurn ||
        state.streamingIndex != null) {
      return null;
    }
    final messages = state.messages;
    final i =
        messages.lastIndexWhere((m) => m.variant == null && !m.quarantined);
    if (i < 0) return null;
    final m = messages[i];
    return m.isAssistant && m.messageId != null ? m : null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return PopupMenuButton<String>(
      key: const Key('game-chat-options'),
      tooltip: '选项',
      icon: Icon(Icons.menu, size: 22, color: palette.ink3),
      position: PopupMenuPosition.over,
      constraints: const BoxConstraints(minWidth: 180),
      color: Color.alphaBlend(
          palette.ink.withValues(alpha: 0.06), palette.surface),
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      style: IconButton.styleFrom(
        minimumSize: const Size(44, 44),
        visualDensity: VisualDensity.standard,
      ),
      onSelected: (value) {
        switch (value) {
          case 'close':
            return onClose();
          case 'notes':
            return onAuthorNotes();
          case 'story-lines':
            return onStoryLines();
        }
        final chat = workspace.chat, message = _target(workspace);
        if (chat == null || message == null) return;
        switch (value) {
          case 'regenerate':
            chat.regenerate(message);
          case 'continue':
            chat.continueMessage(message);
          case 'resume':
            chat.resumePartialReply(message);
        }
      },
      itemBuilder: (_) {
        final message = _target(workspace);
        final state = workspace.chat?.state;
        final live = state != null;
        final enabled = message != null &&
            state != null &&
            state.isVersionTarget(message) &&
            state.canSwitchVersion(message);
        final truncated = message != null &&
            state?.completions[message.messageId] ==
                MessageCompletion.truncated;
        PopupMenuItem<String> item(
                Key key, String value, IconData icon, String label,
                {bool on = true}) =>
            PopupMenuItem(
              key: key,
              value: value,
              enabled: on,
              child: Row(children: [
                Icon(icon, size: 18, color: on ? palette.ink2 : palette.ink3),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MuseTypography.body.copyWith(
                          color: on ? palette.ink : palette.ink3)),
                ),
              ]),
            );
        return [
          item(const Key('game-chat-close'), 'close', Icons.close, '关闭聊天'),
          const PopupMenuDivider(),
          item(const Key('game-chat-options-notes'), 'notes',
              Icons.sticky_note_2_outlined, '作者注',
              on: live),
          const PopupMenuDivider(),
          item(const Key('game-chat-options-story-lines'), 'story-lines',
              Icons.folder_open_outlined, '管理故事线',
              on: live),
          const PopupMenuDivider(),
          item(const Key('msg-regenerate'), 'regenerate', Icons.refresh,
              '重写', on: enabled),
          if (truncated)
            item(const Key('msg-resume'), 'resume', Icons.east, '续写',
                on: enabled)
          else
            item(const Key('msg-continue'), 'continue', Icons.east, '继续写',
                on: enabled),
        ];
      },
    );
  }
}

class _MenuRow extends StatelessWidget {
  final IconData icon;
  final String title, subtitle, value;
  final bool enabled;

  const _MenuRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return ListTile(
      enabled: enabled,
      leading: Icon(icon, color: enabled ? palette.ink2 : palette.ink3),
      title: Text(title,
          style: MuseShellType.body
              .copyWith(color: enabled ? palette.ink : palette.ink3)),
      subtitle: Text(subtitle,
          style: MuseShellType.caption.copyWith(color: palette.ink3)),
      onTap: () => Navigator.of(context).pop(value),
    );
  }
}

/// Story line name over "副本名 · 林砚、阿澄与你".
class _GameTitle extends StatelessWidget {
  final ChatWorkspace workspace;
  final String gameName;

  const _GameTitle({required this.workspace, required this.gameName});

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return WorkspaceSelector<(String, String)>(
      workspace: workspace,
      select: (w) {
        final state = w.chat?.state;
        final names = state == null
            ? [if (w.preview case final p?) p.name]
            : [
                for (final id in state.memberIds)
                  if (state.names[id] case final name?) name,
              ];
        return (w.title, names.join('、'));
      },
      builder: (context, value) {
        final (title, names) = value;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title.isEmpty ? '未命名故事线' : title,
                key: const Key('game-chat-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MuseShellType.title.copyWith(color: palette.ink)),
            Text(
              [
                if (gameName.isNotEmpty) gameName,
                names.isEmpty ? '你' : '$names与你',
              ].join(' · '),
              key: const Key('game-chat-cast'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MuseShellType.caption.copyWith(color: palette.ink3),
            ),
          ],
        );
      },
    );
  }
}
