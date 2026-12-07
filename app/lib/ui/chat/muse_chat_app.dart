import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../api.dart';
import '../../application/chat_draft_store.dart';
import '../../application/chat_recovery_store.dart';
import '../../application/chat_session.dart';
import '../../application/chat_workspace.dart';
import '../../application/greeting_start.dart';
import 'chat_design.dart';
import 'chat_page.dart';
import 'chat_isolation_upgrade.dart';
import 'session_management_menu.dart';

class MuseChatApp extends StatelessWidget {
  final ApiClient api;
  final MessageVersionHistory versionHistory;
  final ChatDraftStore? draftStore;
  final ChatRecoveryStore? recoveryStore;
  final ChatGateway? gateway;
  final GreetingStartCommand? startCommand;
  final Future<void> Function(ChatWorkspace)? onWorkspaceOpened;
  final bool acceptance;
  final Widget Function(ChatWorkspace)? chatPageBuilder;
  const MuseChatApp(
      {super.key,
      required this.api,
      required this.versionHistory,
      this.draftStore,
      this.recoveryStore,
      this.gateway,
      this.startCommand,
      this.onWorkspaceOpened,
      this.chatPageBuilder,
      this.acceptance = false});
  @override
  Widget build(BuildContext context) {
    final style = immersiveChatStyle;
    return MaterialApp(
      title: 'muse',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          fontFamily: 'NotoSansSC',
          scaffoldBackgroundColor: style.backgroundColor,
          colorScheme: ColorScheme.dark(
              primary: style.dialogueColor,
              onPrimary: style.backgroundColor,
              secondary: const Color(0xFF8FA39B),
              surface: style.surfaceColor,
              onSurface: style.bodyColor),
          appBarTheme: AppBarTheme(
              backgroundColor: style.backgroundColor,
              foregroundColor: style.bodyColor,
              surfaceTintColor: Colors.transparent,
              systemOverlayStyle: SystemUiOverlayStyle(
                  statusBarColor: style.backgroundColor,
                  statusBarIconBrightness: Brightness.light,
                  systemNavigationBarColor: style.surfaceColor,
                  systemNavigationBarIconBrightness: Brightness.light)),
          bottomSheetTheme: BottomSheetThemeData(
              backgroundColor: style.surfaceColor, showDragHandle: true),
          dividerColor: chatLine,
          textTheme: ThemeData.dark().textTheme.apply(
              fontFamily: 'NotoSansSC',
              bodyColor: style.bodyColor,
              displayColor: style.bodyColor)),
      home: ChatEntryPage(
          api: api,
          versionHistory: versionHistory,
          draftStore: draftStore,
          recoveryStore: recoveryStore,
          gateway: gateway,
          startCommand: startCommand,
          onWorkspaceOpened: onWorkspaceOpened,
          acceptance: acceptance,
          chatPageBuilder: chatPageBuilder),
    );
  }
}

/// Minimal real-data entry for this milestone, not the complete library UI.
class ChatEntryPage extends StatefulWidget {
  final ApiClient api;
  final MessageVersionHistory versionHistory;
  final ChatDraftStore? draftStore;
  final ChatRecoveryStore? recoveryStore;
  final ChatGateway? gateway;
  final GreetingStartCommand? startCommand;
  final Future<void> Function(ChatWorkspace)? onWorkspaceOpened;
  final bool acceptance;
  final Widget Function(ChatWorkspace)? chatPageBuilder;
  const ChatEntryPage(
      {super.key,
      required this.api,
      required this.versionHistory,
      required this.acceptance,
      this.draftStore,
      this.recoveryStore,
      this.gateway,
      this.startCommand,
      this.onWorkspaceOpened,
      this.chatPageBuilder});
  @override
  State<ChatEntryPage> createState() => _ChatEntryState();
}

class _ChatEntryState extends State<ChatEntryPage> {
  late Future<(List<GameSessionSummary>, List<GameCardSummary>)> data = load();
  bool opening = false;
  String? entryError;
  Future<(List<GameSessionSummary>, List<GameCardSummary>)> load() async => (
        await widget.api.listGameSessions(includeRepairable: true),
        await widget.api.listGameCards()
      );

  Future<void> manageConversation(
      String action, GameSessionSummary session) async {
    if (opening) {
      return;
    }
    setState(() {
      opening = true;
      entryError = null;
    });
    try {
      final changed = await manageSession(context,
          api: widget.api, action: action, id: session.id, name: session.name);
      if (mounted && changed) {
        setState(() => data = load());
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('无法操作对话：$error')));
      }
    } finally {
      if (mounted) {
        setState(() => opening = false);
      }
    }
  }
  Future<void> navigate(Future<ChatWorkspace> Function() open,
      {String? sessionId}) async {
    if (opening) return;
    setState(() {
      opening = true;
      entryError = null;
    });
    try {
      late final ChatWorkspace workspace;
      try {
        workspace = await open();
      } catch (error) {
        if (sessionId == null || !mounted) rethrow;
        if (!await showChatEntryRepair(context, widget.api, sessionId, error)) {
          return;
        }
        workspace = await open();
      }
      if (widget.onWorkspaceOpened != null) {
        await widget.onWorkspaceOpened!(workspace);
      }
      if (!mounted) {
        workspace.dispose();
        return;
      }
      await Navigator.push<void>(
          context,
          MaterialPageRoute(
              builder: (_) =>
                  widget.chatPageBuilder?.call(workspace) ??
                  ChatPage(workspace: workspace)));
      if (mounted) {
        setState(() {
          data = load();
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => entryError = '暂时无法打开对话，恢复文件已保留。$error');
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('暂时无法打开对话：$error')));
      }
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('muse · 对话')),
        body: FutureBuilder(
            future: data,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                    child: TextButton(
                        onPressed: () => setState(() {
                              data = load();
                            }),
                        child: const Text('读取失败，点击重试')));
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final (sessions, cards) = snapshot.data!;
              final recent = sessions
                  .where((s) => s.hasHistory && s.memberIds.isNotEmpty)
                  .firstOrNull;
              return ListView(padding: const EdgeInsets.all(18), children: [
                if (widget.acceptance)
                  const Padding(
                      padding: EdgeInsets.only(bottom: 16),
                      child: Text(
                          '验收资料 · 独立资料库 / Mock 模型\n以下进入同一正式 Chat 组件，未写入用户数据库。',
                          style: TextStyle(fontSize: 12))),
                if (opening) const LinearProgressIndicator(),
                if (entryError != null) Text(entryError!),
                if (recent != null) ...[
                  ListTile(
                      key: const Key('resume-last-session'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('继续上次会话'),
                      subtitle: Text(
                          '${recent.memberSummary}\n${recent.lastMessage ?? ''}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis),
                      trailing: const Icon(Icons.chevron_right),
                      enabled: !opening,
                      onTap: () => navigate(
                          () => ChatWorkspace.open(
                              widget.api, recent.id, recent.memberIds,
                              versionHistory: widget.versionHistory,
                              gateway: widget.gateway,
                              draftStore: widget.draftStore,
                              recoveryStore: widget.recoveryStore),
                          sessionId: recent.id)),
                  const SizedBox(height: 16),
                ],
                if (sessions.isNotEmpty) ...[
                  const Text('继续故事', style: TextStyle(fontSize: 18)),
                  const SizedBox(height: 8),
                  for (final session in sessions)
                    ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading:
                            ChatAvatar(session.memberNames.firstOrNull ?? '人'),
                        title: Text(session.name),
                        subtitle: Text(session.lastMessage ?? '尚无消息',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: sessionManagementMenu(
                            key: Key('entry-session-menu-${session.id}'),
                            enabled: !opening,
                            onSelected: (action) =>
                                manageConversation(action, session)),
                        enabled: !opening,
                        onTap: () => navigate(
                            () => ChatWorkspace.open(
                                widget.api, session.id, session.memberIds,
                                versionHistory: widget.versionHistory,
                                gateway: widget.gateway,
                                draftStore: widget.draftStore,
                                recoveryStore: widget.recoveryStore),
                            sessionId: session.id)),
                  const SizedBox(height: 24),
                ],
                const Text('与角色开始', style: TextStyle(fontSize: 18)),
                const SizedBox(height: 8),
                for (final card in cards)
                  ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: ChatAvatar(card.name),
                      title: Text(card.name),
                      subtitle: Text(card.description,
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: const Icon(Icons.chevron_right),
                      enabled: !opening,
                      onTap: () => navigate(() => ChatWorkspace.prepare(
                          widget.api, card.id,
                          versionHistory: widget.versionHistory,
                          gateway: widget.gateway,
                          startCommand: widget.startCommand,
                          draftStore: widget.draftStore,
                          recoveryStore: widget.recoveryStore))),
                if (cards.isEmpty)
                  const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text('当前没有角色卡。角色卡导入与管理将在后续里程碑接入。')),
              ]);
            }),
      );
}
