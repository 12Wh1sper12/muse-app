import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/chat_author_notes.dart';
import '../../application/chat_configuration.dart';
import '../../application/chat_reading_preferences.dart';
import '../../application/chat_workspace.dart';
import '../../application/provider_settings.dart';
import '../chat/chat_composer.dart';
import '../chat/chat_header.dart';
import '../chat/chat_host.dart';
import '../chat/chat_message_actions.dart';
import '../chat/chat_reading_view.dart';
import '../chat/workspace_selector.dart';
import '../settings/player_persona_page.dart';
import '../theme/muse_shell_theme_data.dart';
import '../theme/muse_shell_tokens.dart';
import 'collect_chapter_sheet.dart';

/// 写作模式的对话页（书页）。像读一页书：开头是书名、对话名和
/// "角色与你 · 第N回合"，玩家的话是一行行 "› …"，角色写的是正文。
///
/// Lifecycle, drafts, sending and every shared sheet live in [ChatHost];
/// this page is layout plus the book-only actions (收进章节, 玩家设定).
class BookChatPage extends StatelessWidget {
  final ChatWorkspace workspace;
  final ApiClient api;
  final String bookId;
  final String bookName;
  final ChatConfigurationAccess? configurationAccess;
  final ProviderSettingsService? configurationProviders;
  final ChatAuthorNotesAccess? authorNotesAccess;
  final ChatReadingPreferences? readingPreferences;

  const BookChatPage({
    super.key,
    required this.workspace,
    required this.api,
    required this.bookId,
    required this.bookName,
    this.configurationAccess,
    this.configurationProviders,
    this.authorNotesAccess,
    this.readingPreferences,
  });

  static const palette = MuseShellPalette.book;

  @override
  Widget build(BuildContext context) => MuseShellScope(
        palette: palette,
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
          key: const Key('book-chat-back'),
          tooltip: '返回',
          icon: const Icon(Icons.arrow_back),
          onPressed: host.leave,
        ),
        titleSpacing: 0,
        title: Text(
          bookName,
          key: const Key('book-chat-book-name'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MuseShellType.label.copyWith(color: palette.ink3),
        ),
        actions: [
          IconButton(
            key: const Key('book-chat-menu'),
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
                    ChatReadingView(
                      key: ObjectKey(w),
                      viewportKey: host.readerKey,
                      tailEndKey: host.tailEndKey,
                      workspace: w,
                      look: ChatReadingLook.book,
                      header: _BookHeading(workspace: w, bookName: bookName),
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
                      userActions: host.messageActions,
                      actions: (message) =>
                          ChatReplyActions(workspace: w, message: message),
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

  Future<void> _menu(BuildContext context, ChatHostState host) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final w = host.workspace;
    final chat = w.chat;
    final choice = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (_) => MuseShellScope(
        palette: palette,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _MenuRow(
                key: const Key('book-chat-collect'),
                icon: Icons.library_add_outlined,
                title: '收进章节',
                subtitle: '把这段对话整理成正文',
                enabled: chat != null,
                value: 'collect',
              ),
              _MenuRow(
                key: const Key('book-chat-reading'),
                icon: Icons.format_size,
                title: '阅读外观',
                subtitle: '字号、行距与纯文本',
                enabled: host.canReadSettings,
                value: 'reading',
              ),
              _MenuRow(
                key: const Key('book-chat-author-notes'),
                icon: Icons.sticky_note_2_outlined,
                title: '作者注',
                subtitle: '每一轮都提醒模型的话',
                enabled: chat != null,
                value: 'notes',
              ),
              _MenuRow(
                key: const Key('book-chat-settings'),
                icon: Icons.tune,
                title: '对话设置',
                subtitle: '模型、世界书与规则',
                enabled: w.canConfigure,
                value: 'settings',
              ),
              const _MenuRow(
                key: Key('book-chat-persona'),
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
      case 'collect':
        await _collect(context, w);
      case 'reading':
        await host.readingSettings();
      case 'notes':
        await host.authorNotes(w);
      case 'settings':
        await host.configure(w, false);
      case 'persona':
        await Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => PlayerPersonaPage(api: api)));
    }
  }

  Future<void> _collect(BuildContext context, ChatWorkspace w) async {
    final chat = w.chat;
    if (chat == null) return;
    final messenger = ScaffoldMessenger.of(context);
    if (chat.state.busy) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
            const SnackBar(content: Text('正在生成，等这一轮写完再收进章节。')));
      return;
    }
    final result = await showModalBottomSheet<CollectedChapter>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => MuseShellScope(
        palette: palette,
        child: CollectChapterSheet(
          api: api,
          bookId: bookId,
          conversationName: chat.state.sessionName,
          sessionId: chat.sessionId,
          storyLineId: chat.state.storyLineId,
        ),
      ),
    );
    if (result == null || !context.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          key: const Key('book-chat-collected'),
          content: Text('已收进《${result.title}》。')));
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

/// Book name, conversation name and "角色与你 · 第N回合" above the first turn.
class _BookHeading extends StatelessWidget {
  final ChatWorkspace workspace;
  final String bookName;

  const _BookHeading({required this.workspace, required this.bookName});

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return WorkspaceSelector<(String, String, int)>(
      workspace: workspace,
      select: (w) {
        final state = w.chat?.state;
        final names = state == null
            ? [if (w.preview case final p?) p.name]
            : [
                for (final id in state.memberIds)
                  if (state.names[id] case final name?) name,
              ];
        final turns = state?.messages
                .where((m) => m.isUser && m.variant == null)
                .length ??
            0;
        return (w.title, names.join('、'), turns);
      },
      builder: (context, value) {
        final (title, names, turns) = value;
        final who = names.isEmpty ? '你' : '$names与你';
        return Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            key: const Key('book-chat-heading'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(bookName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MuseShellType.overline.copyWith(color: palette.accent)),
              const SizedBox(height: 6),
              Text(title.isEmpty ? '未命名对话' : title,
                  key: const Key('book-chat-title'),
                  style: MuseShellType.display.copyWith(color: palette.ink)),
              const SizedBox(height: 6),
              Text(
                turns == 0 ? '$who · 开场' : '$who · 第$turns回合',
                key: const Key('book-chat-turns'),
                style: MuseShellType.label.copyWith(color: palette.ink3),
              ),
            ],
          ),
        );
      },
    );
  }
}
