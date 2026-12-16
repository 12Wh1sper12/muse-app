import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/game_workspace.dart';
import '../book/book_add_character_sheet.dart';
import '../chat/session_management_menu.dart';
import '../home/works_tab.dart' show relativeDay;
import '../library/global_workspace_navigation.dart';
import '../library/library_navigation.dart';
import '../roster/card_portrait.dart';
import '../roster/roster_detail_page.dart';
import '../roster/roster_import_page.dart';
import '../roster/roster_tab.dart' show RosterImportPageBuilder;
import '../settings/player_persona_page.dart';
import '../theme/muse_shell_theme_data.dart';
import '../theme/muse_shell_tokens.dart';
import '../worldbooks/worldbook_management_page.dart';
import 'game_chat_page.dart';
import 'game_new_story_line_sheet.dart';
import 'game_rules_page.dart';

/// Opens one story line's chat. The default opens [GameChatPage].
typedef GameChatOpener = Future<void> Function(
    BuildContext context, String sessionId, List<String> memberIds);

/// 副本页（游戏模式）：一个副本的故事线、角色和设定。角色都从角色库来；
/// 多角色卡可以坐主持席位，一个副本最多一个主持。
class GamePage extends StatefulWidget {
  final ApiClient api;
  final String gameId;
  final LibraryNavigation navigation;
  final String? initialTitle;

  /// Injected by tests; default to the real pages.
  final RosterImportPageBuilder? importPageBuilder;
  final GameChatOpener? chatOpener;

  const GamePage({
    super.key,
    required this.api,
    required this.gameId,
    required this.navigation,
    this.initialTitle,
    this.importPageBuilder,
    this.chatOpener,
  });

  @override
  State<GamePage> createState() => _GamePageState();
}

class _GamePageState extends State<GamePage> {
  late GameWorkspaceController _controller = _bind();
  bool _opening = false;

  static const _palette = MuseShellPalette.game;

  GameWorkspaceController _bind() {
    final controller =
        GameWorkspaceController(api: widget.api, gameId: widget.gameId)
          ..addListener(_changed);
    controller.refresh();
    return controller;
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant GamePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api || oldWidget.gameId != widget.gameId) {
      _controller.dispose();
      _controller = _bind();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _name =>
      _controller.snapshot?.game.name ?? widget.initialTitle ?? '';

  void _say(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// Runs [action] once at a time; refreshes after it.
  Future<void> _guarded(Future<void> Function() action) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
    if (mounted) await _controller.refresh();
  }

  Future<T?> _sheet<T>(WidgetBuilder builder) => showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) =>
            MuseShellScope(palette: _palette, child: Builder(builder: builder)),
      );

  Future<void> _openStoryLine(String id, List<String> memberIds) =>
      _guarded(() async {
        GlobalWorkspaceScope.maybeOf(context)
            ?.controller
            ?.setMode(WorkspaceMode.game);
        final opener = widget.chatOpener;
        if (opener != null) {
          await opener(context, id, memberIds);
          return;
        }
        final name = _name;
        try {
          await widget.navigation.openChat(
            context,
            id,
            memberIds,
            novelId: widget.gameId,
            novelName: name,
            page: ({required workspace}) => GameChatPage(
              workspace: workspace,
              api: widget.api,
              gameId: widget.gameId,
              gameName: name,
            ),
          );
        } catch (_) {
          if (mounted) _say('暂时打不开这条故事线，请重试。');
        }
      });

  Future<void> _newStoryLine() async {
    final snapshot = _controller.snapshot;
    if (snapshot == null || _opening) return;
    if (snapshot.members.isEmpty) {
      _say('先给这个副本添加角色。');
      return;
    }
    final created = await _sheet<GameStoryLineCreated>((_) =>
        GameNewStoryLineSheet(
            api: widget.api,
            controller: _controller,
            members: snapshot.members));
    if (created == null || !mounted) return;
    await _openStoryLine(created.id, created.memberIds);
  }

  Future<void> _manageStoryLine(String action, GameSessionSummary line) =>
      _guarded(() async {
        try {
          await manageSession(context,
              api: widget.api, action: action, id: line.id, name: line.name);
        } catch (_) {
          if (mounted) _say('没能完成，请重试。');
        }
      });

  String _addedMessage(GameCharacterAdd result, String name,
          {bool imported = false}) =>
      switch (result) {
        GameCharacterAdd.added =>
          imported ? '已加进这个副本，已同时存入角色库。' : '已把$name加进这个副本。',
        GameCharacterAdd.addedAsMember => '已加进这个副本。副本里已经有主持，$name先作为普通角色。',
        GameCharacterAdd.alreadyInGame =>
          imported ? '这张卡已经在这个副本里了，角色库里也有。' : '$name已经在这个副本里了。',
      };

  Future<void> _addCharacter() async {
    final snapshot = _controller.snapshot;
    if (snapshot == null || _opening) return;
    final choice = await _sheet<BookAddCharacterChoice>((_) =>
        BookAddCharacterSheet(
            api: widget.api,
            inBook: snapshot.librarySources,
            noun: '副本',
            keyPrefix: 'game'));
    if (choice == null || !mounted) return;
    switch (choice) {
      case AddFromLibrary(:final cardId, :final name):
        await _guarded(() async {
          try {
            final result = await _controller.addFromLibrary(cardId);
            if (mounted) _say(_addedMessage(result, name));
          } catch (_) {
            if (mounted) _say('没能加进这个副本，请重试。');
          }
        });
      case ImportIntoBook():
        await _guarded(() async {
          final builder =
              widget.importPageBuilder ?? (api) => RosterImportPage(api: api);
          final cardId = await Navigator.of(context).push<String>(
              museShellRoute(context, (_) => builder(widget.api)));
          if (cardId == null || !mounted) return;
          try {
            final result = await _controller.addFromLibrary(cardId);
            if (mounted) _say(_addedMessage(result, '', imported: true));
          } catch (_) {
            if (mounted) _say('角色卡已存入角色库，但没能加进这个副本。请从角色库再加一次。');
          }
        });
    }
  }

  Future<void> _openCharacter(NovelMember member) => _guarded(() async {
        await Navigator.of(context).push<void>(museShellRoute(context,
            (_) => RosterDetailPage(api: widget.api, cardId: member.id)));
      });

  Future<void> _seat(NovelMember member, CardSeat seat) => _guarded(() async {
        try {
          await _controller.setSeat(member.id, seat);
          if (!mounted) return;
          _say(seat == CardSeat.host
              ? '${member.name}现在是主持，负责旁白和卡里的其他角色。'
              : '${member.name}现在只演自己。');
        } catch (_) {
          if (mounted) _say('没能改席位，请重试。');
        }
      });

  Future<void> _openWorldbooks() => _guarded(() async {
        await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => WorldbookManagementPage(
            key: ValueKey('game-worldbooks-${widget.gameId}'),
            api: widget.api,
            scope: WorldbookManagementScope.novel(widget.gameId),
            novelName: _name,
          ),
        ));
      });

  Future<void> _openRules() => _guarded(() async {
        await Navigator.of(context).push<void>(museShellRoute(context,
            (_) => GameRulesPage(api: widget.api, gameId: widget.gameId)));
      });

  Future<void> _openPersona() => _guarded(() async {
        await Navigator.of(context).push<void>(
            museShellRoute(context, (_) => PlayerPersonaPage(api: widget.api)));
      });

  Future<void> _editInfo(NovelSummary game) async {
    final result = await showDialog<({String name, String description})>(
      context: context,
      builder: (_) =>
          MuseShellScope(palette: _palette, child: _EditGameDialog(game: game)),
    );
    if (result == null || !mounted) return;
    try {
      await _controller.updateInfo(
          name: result.name, description: result.description);
    } catch (_) {
      if (mounted) _say('没能保存，请重试。');
    }
  }

  Future<void> _delete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => MuseShellScope(
        palette: _palette,
        child: AlertDialog(
          title: const Text('删除这个副本？'),
          content: const Text('副本里的故事线、角色复制品和私有世界书都会删除。角色库里的原卡不受影响。'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消')),
            TextButton(
              key: const Key('confirm-delete-game'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除'),
            ),
          ],
        ),
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await _controller.deleteGame();
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) _say('没能删除，请重试。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final game = _controller.snapshot?.game;
    return MuseShellScope(
      palette: _palette,
      child: Scaffold(
        backgroundColor: _palette.canvas,
        appBar: AppBar(
          leading: IconButton(
            tooltip: '返回',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          actions: [
            if (game != null)
              PopupMenuButton<String>(
                key: const Key('game-menu'),
                tooltip: '更多',
                icon: const Icon(Icons.more_horiz),
                onSelected: (value) => switch (value) {
                  'edit' => _editInfo(game),
                  _ => _delete(),
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('编辑名字和简介')),
                  PopupMenuItem(
                    key: const Key('game-menu-delete'),
                    value: 'delete',
                    child: Text('删除这个副本',
                        style: TextStyle(color: _palette.danger)),
                  ),
                ],
              ),
          ],
        ),
        body: _body(context, _controller.snapshot),
      ),
    );
  }

  Widget _body(BuildContext context, GameSnapshot? snapshot) {
    const palette = _palette;
    if (_controller.notFound) {
      return _Message(
        key: const Key('game-not-found'),
        text: '这个副本已经不在了。',
        action: TextButton(
            onPressed: () => Navigator.of(context).maybePop(),
            child: const Text('返回')),
      );
    }
    if (snapshot == null) {
      if (_controller.loadError != null) {
        return _Message(
          text: '这个副本没能读出来。',
          action: TextButton(
              onPressed: _controller.refresh, child: const Text('重试')),
        );
      }
      return const Center(
          child: SizedBox.square(
              dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)));
    }
    final game = snapshot.game;
    final latest = snapshot.storyLines.isEmpty
        ? null
        : (List.of(snapshot.storyLines)
              ..sort((a, b) => (b.lastTime ?? b.createdAt)
                  .compareTo(a.lastTime ?? a.createdAt)))
            .first;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return RefreshIndicator(
      onRefresh: _controller.refresh,
      color: palette.accent,
      backgroundColor: palette.sheet,
      child: ListView(
        key: const Key('game-page'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(0, 0, 0, bottom + 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('副本',
                    style:
                        MuseShellType.overline.copyWith(color: palette.accent)),
                const SizedBox(height: 6),
                Text(game.name,
                    key: const Key('game-title'),
                    style: MuseShellType.display.copyWith(color: palette.ink)),
                if (game.description.trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(game.description.trim(),
                      style: MuseShellType.body.copyWith(color: palette.ink2)),
                ],
                const SizedBox(height: 8),
                Text(
                  [
                    '${snapshot.storyLines.length} 条故事线',
                    '${snapshot.members.length} 个角色',
                    if (snapshot.host case final host?) '主持：${host.name}',
                  ].join(' · '),
                  key: const Key('game-summary'),
                  style: MuseShellType.caption.copyWith(color: palette.ink3),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        key: const Key('game-new-story-line'),
                        onPressed: _opening ? null : _newStoryLine,
                        child: const Text('新故事线'),
                      ),
                    ),
                    if (latest != null) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton(
                          key: const Key('game-continue'),
                          onPressed: _opening
                              ? null
                              : () =>
                                  _openStoryLine(latest.id, latest.memberIds),
                          child: const Text('继续上次'),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          _Section(title: '故事线', count: snapshot.storyLines.length),
          if (snapshot.storyLines.isEmpty)
            const _Hint('还没有故事线。点"新故事线"，选好角色和开场就开始。')
          else
            for (final line in snapshot.storyLines)
              _StoryLineRow(
                line: line,
                enabled: !_opening,
                onTap: () => _openStoryLine(line.id, line.memberIds),
                onManage: (action) => _manageStoryLine(action, line),
              ),
          _Section(
            title: '角色',
            count: snapshot.members.length,
            action: TextButton.icon(
              key: const Key('game-add-character'),
              onPressed: _opening ? null : _addCharacter,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('添加角色'),
            ),
          ),
          if (snapshot.members.isEmpty)
            const _Hint('从角色库选角色，或导入一张角色卡。每个角色由一个 Agent 扮演。')
          else
            for (final member in snapshot.members)
              _MemberRow(
                api: widget.api,
                member: member,
                enabled: !_opening,
                onTap: () => _openCharacter(member),
                onSeat: (seat) => _seat(member, seat),
              ),
          const _Section(title: '设定'),
          ListTile(
            key: const Key('game-worldbooks'),
            enabled: !_opening,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            leading: Icon(Icons.public, color: palette.ink2),
            title: Text('世界书',
                style: MuseShellType.body.copyWith(color: palette.ink)),
            subtitle: Text('${game.worldbookCount} 本，只对这个副本生效',
                style: MuseShellType.caption.copyWith(color: palette.ink3)),
            trailing: Icon(Icons.chevron_right, color: palette.ink3),
            onTap: _openWorldbooks,
          ),
          ListTile(
            key: const Key('game-rules-entry'),
            enabled: !_opening,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            leading: Icon(Icons.casino_outlined, color: palette.ink2),
            title: Text('玩法',
                style: MuseShellType.body.copyWith(color: palette.ink)),
            subtitle: Text('导演、角色状态、选项和检定，故事线默认跟着这里',
                style: MuseShellType.caption.copyWith(color: palette.ink3)),
            trailing: Icon(Icons.chevron_right, color: palette.ink3),
            onTap: _openRules,
          ),
          ListTile(
            key: const Key('game-persona'),
            enabled: !_opening,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            leading: Icon(Icons.person_outline, color: palette.ink2),
            title: Text('玩家设定',
                style: MuseShellType.body.copyWith(color: palette.ink)),
            subtitle: Text('{{user}} 的名字、自我介绍和附加指令，所有副本共用',
                style: MuseShellType.caption.copyWith(color: palette.ink3)),
            trailing: Icon(Icons.chevron_right, color: palette.ink3),
            onTap: _openPersona,
          ),
        ],
      ),
    );
  }
}

class _MemberRow extends StatelessWidget {
  final ApiClient api;
  final NovelMember member;
  final bool enabled;
  final VoidCallback onTap;
  final ValueChanged<CardSeat> onSeat;

  const _MemberRow({
    required this.api,
    required this.member,
    required this.enabled,
    required this.onTap,
    required this.onSeat,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final multi = member.multiCharacter?.multiCharacter == true;
    final role = !multi
        ? '一个 Agent 扮演'
        : member.isHost
            ? '主持 · 负责旁白和卡里的其他角色'
            : '多角色卡 · 只演卡名这一位';
    return ListTile(
      key: Key('game-member-${member.id}'),
      enabled: enabled,
      contentPadding: const EdgeInsets.only(left: 20, right: 4),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox.square(
          dimension: 40,
          child: CardArt(
            api: api,
            name: member.name,
            path: member.avatar,
            maxDimension: 120,
          ),
        ),
      ),
      title: Text(member.name,
          style: MuseShellType.body.copyWith(color: palette.ink)),
      subtitle: Text(
        [role, if (!member.copiedFromLibrary) '只在这个副本里'].join(' · '),
        key: Key('game-member-role-${member.id}'),
        style: MuseShellType.caption
            .copyWith(color: member.isHost ? palette.accent : palette.ink3),
      ),
      trailing: multi
          ? PopupMenuButton<CardSeat>(
              key: Key('game-member-seat-${member.id}'),
              tooltip: '席位',
              enabled: enabled,
              icon: Icon(Icons.more_vert, color: palette.ink3, size: 20),
              onSelected: onSeat,
              itemBuilder: (_) => [
                CheckedPopupMenuItem(
                  key: Key('game-seat-host-${member.id}'),
                  value: CardSeat.host,
                  checked: member.isHost,
                  child: const Text('坐主持席位'),
                ),
                CheckedPopupMenuItem(
                  key: Key('game-seat-member-${member.id}'),
                  value: CardSeat.member,
                  checked: !member.isHost,
                  child: const Text('只演自己'),
                ),
              ],
            )
          : null,
      onTap: onTap,
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final int? count;
  final Widget? action;

  const _Section({required this.title, this.count, this.action});

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 8, 4),
      child: Row(
        children: [
          Text(title, style: MuseShellType.title.copyWith(color: palette.ink)),
          if (count != null && count! > 0) ...[
            const SizedBox(width: 8),
            Text('$count',
                style: MuseShellType.caption.copyWith(color: palette.ink3)),
          ],
          const Spacer(),
          if (action != null) action!,
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  final String text;
  const _Hint(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
        child: Text(text,
            style: MuseShellType.label
                .copyWith(color: MuseShellPalette.of(context).ink3)),
      );
}

class _Message extends StatelessWidget {
  final String text;
  final Widget action;
  const _Message({super.key, required this.text, required this.action});

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text,
                style: MuseShellType.body
                    .copyWith(color: MuseShellPalette.of(context).ink2)),
            const SizedBox(height: 8),
            action,
          ],
        ),
      );
}

class _StoryLineRow extends StatelessWidget {
  final GameSessionSummary line;
  final bool enabled;
  final VoidCallback onTap;
  final ValueChanged<String> onManage;

  const _StoryLineRow({
    required this.line,
    required this.enabled,
    required this.onTap,
    required this.onManage,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final last = line.lastMessage?.trim() ?? '';
    final meta = [
      if (line.memberNames.isNotEmpty) line.memberNames.join('、'),
      relativeDay(line.lastTime ?? line.createdAt, DateTime.now()),
    ].join(' · ');
    return InkWell(
      key: Key('game-story-line-${line.id}'),
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 4, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(line.name.isEmpty ? '未命名故事线' : line.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MuseShellType.body.copyWith(color: palette.ink)),
                  if (last.isNotEmpty)
                    Text(last.replaceAll('\n', ' '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            MuseShellType.label.copyWith(color: palette.ink2)),
                  Text(meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          MuseShellType.caption.copyWith(color: palette.ink3)),
                ],
              ),
            ),
            PopupMenuButton<String>(
              key: Key('game-story-line-menu-${line.id}'),
              tooltip: '故事线操作',
              enabled: enabled,
              icon: Icon(Icons.more_vert, color: palette.ink3, size: 20),
              onSelected: onManage,
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'rename', child: Text('重命名')),
                PopupMenuItem(
                    value: 'delete',
                    child: Text('删除', style: TextStyle(color: palette.danger))),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EditGameDialog extends StatefulWidget {
  final NovelSummary game;
  const _EditGameDialog({required this.game});

  @override
  State<_EditGameDialog> createState() => _EditGameDialogState();
}

class _EditGameDialogState extends State<_EditGameDialog> {
  late final _name = TextEditingController(text: widget.game.name);
  late final _description =
      TextEditingController(text: widget.game.description);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: const Text('编辑名字和简介'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('game-edit-name'),
              controller: _name,
              maxLength: 120,
              decoration: InputDecoration(
                  hintText: '副本名', counterText: '', errorText: _error),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('game-edit-description'),
              controller: _description,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(hintText: '简介（可不填）'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          TextButton(
            key: const Key('game-edit-save'),
            onPressed: () {
              final name = _name.text.trim();
              if (name.isEmpty) {
                setState(() => _error = '请填写副本名。');
                return;
              }
              Navigator.pop(
                  context, (name: name, description: _description.text.trim()));
            },
            child: const Text('保存'),
          ),
        ],
      );
}
