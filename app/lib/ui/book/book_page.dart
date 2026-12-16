import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/book_workspace.dart';
import '../chat/session_management_menu.dart';
import '../home/works_tab.dart' show relativeDay;
import '../library/library_navigation.dart';
import '../roster/card_portrait.dart';
import '../roster/roster_detail_page.dart';
import '../roster/roster_import_page.dart';
import '../roster/roster_tab.dart' show RosterImportPageBuilder;
import '../settings/player_persona_page.dart';
import '../theme/muse_shell_theme_data.dart';
import '../theme/muse_shell_tokens.dart';
import '../worldbooks/worldbook_management_page.dart';
import '../writing/writing_workbench_page.dart';
import 'book_add_character_sheet.dart';
import 'book_chat_page.dart';
import 'book_new_conversation_sheet.dart';

/// Opens the writing desk at a chapter (null: where the desk left off).
typedef BookDeskBuilder = Widget Function(
    ApiClient api, String bookId, String bookName, String? chapterId);

/// 书页（写作模式）：一本书的正文、对话、角色和设定。对话在书页的对话页里
/// 进行，角色都从角色库来。
class BookPage extends StatefulWidget {
  final ApiClient api;
  final String bookId;
  final LibraryNavigation navigation;
  final String? initialTitle;

  /// Injected by tests; default to the real pages.
  final RosterImportPageBuilder? importPageBuilder;
  final BookDeskBuilder? deskBuilder;

  const BookPage({
    super.key,
    required this.api,
    required this.bookId,
    required this.navigation,
    this.initialTitle,
    this.importPageBuilder,
    this.deskBuilder,
  });

  @override
  State<BookPage> createState() => _BookPageState();
}

class _BookPageState extends State<BookPage> {
  late BookWorkspaceController _controller = _bind();
  bool _opening = false;

  BookWorkspaceController _bind() {
    final controller =
        BookWorkspaceController(api: widget.api, bookId: widget.bookId)
          ..addListener(_changed);
    controller.refresh();
    return controller;
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant BookPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api || oldWidget.bookId != widget.bookId) {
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
      _controller.snapshot?.book.name ?? widget.initialTitle ?? '';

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

  Future<T?> _sheet<T>(WidgetBuilder builder, {bool scroll = true}) =>
      showModalBottomSheet<T>(
        context: context,
        isScrollControlled: scroll,
        useSafeArea: true,
        builder: (_) => MuseShellScope(
            palette: MuseShellPalette.book, child: Builder(builder: builder)),
      );

  Future<void> _openDesk({String? chapterId}) => _guarded(() async {
        final builder = widget.deskBuilder ??
            (api, id, name, chapter) => WritingWorkbenchPage(
                api: api,
                novelId: id,
                novelName: name,
                initialChapterId: chapter);
        await Navigator.of(context).push<void>(MaterialPageRoute(
          settings: const RouteSettings(name: '/writing'),
          builder: (_) =>
              builder(widget.api, widget.bookId, _name, chapterId),
        ));
      });

  Future<void> _openConversation(String id, List<String> memberIds) =>
      _guarded(() async {
        final name = _name;
        await widget.navigation.openChat(
          context,
          id,
          memberIds,
          novelId: widget.bookId,
          novelName: name,
          page: ({required workspace}) => BookChatPage(
            workspace: workspace,
            api: widget.api,
            bookId: widget.bookId,
            bookName: name,
          ),
        );
      });

  Future<void> _newConversation() async {
    final snapshot = _controller.snapshot;
    if (snapshot == null || _opening) return;
    if (snapshot.members.isEmpty) {
      _say('先给这本书添加角色。');
      return;
    }
    final created = await _sheet<BookConversationCreated>((_) =>
        BookNewConversationSheet(
            api: widget.api,
            controller: _controller,
            members: snapshot.members));
    if (created == null || !mounted) return;
    await _openConversation(created.id, created.memberIds);
  }

  Future<void> _manageConversation(
          String action, GameSessionSummary conversation) =>
      _guarded(() async {
        try {
          await manageSession(context,
              api: widget.api,
              action: action,
              id: conversation.id,
              name: conversation.name);
        } catch (_) {
          if (mounted) _say('没能完成，请重试。');
        }
      });

  Future<void> _addCharacter() async {
    final snapshot = _controller.snapshot;
    if (snapshot == null || _opening) return;
    final choice = await _sheet<BookAddCharacterChoice>((_) =>
        BookAddCharacterSheet(
            api: widget.api, inBook: snapshot.librarySources));
    if (choice == null || !mounted) return;
    switch (choice) {
      case AddFromLibrary(:final cardId, :final name):
        await _guarded(() async {
          try {
            final result = await _controller.addFromLibrary(cardId);
            if (!mounted) return;
            _say(result == BookCharacterAdd.added
                ? '已把$name加进这本书。'
                : '$name已经在这本书里了。');
          } catch (_) {
            if (mounted) _say('没能加进这本书，请重试。');
          }
        });
      case ImportIntoBook():
        await _guarded(() async {
          final builder = widget.importPageBuilder ??
              (api) => RosterImportPage(api: api);
          final cardId = await Navigator.of(context).push<String>(
              museShellRoute(context, (_) => builder(widget.api)));
          if (cardId == null || !mounted) return;
          try {
            final result = await _controller.addFromLibrary(cardId);
            if (!mounted) return;
            _say(result == BookCharacterAdd.added
                ? '已加进这本书，已同时存入角色库。'
                : '这张卡已经在这本书里了，角色库里也有。');
          } catch (_) {
            if (mounted) _say('角色卡已存入角色库，但没能加进这本书。请从角色库再加一次。');
          }
        });
    }
  }

  Future<void> _openCharacter(NovelMember member) => _guarded(() async {
        await Navigator.of(context).push<void>(museShellRoute(
            context, (_) => RosterDetailPage(api: widget.api, cardId: member.id)));
      });

  Future<void> _openWorldbooks() => _guarded(() async {
        await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => WorldbookManagementPage(
            key: ValueKey('book-worldbooks-${widget.bookId}'),
            api: widget.api,
            scope: WorldbookManagementScope.novel(widget.bookId),
            novelName: _name,
          ),
        ));
      });

  Future<void> _openPersona() => _guarded(() async {
        await Navigator.of(context).push<void>(museShellRoute(
            context, (_) => PlayerPersonaPage(api: widget.api)));
      });

  Future<void> _editInfo(NovelSummary book) async {
    final result = await showDialog<({String name, String description})>(
      context: context,
      builder: (_) => MuseShellScope(
          palette: MuseShellPalette.book, child: _EditBookDialog(book: book)),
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
        palette: MuseShellPalette.book,
        child: AlertDialog(
          title: const Text('删除这本书？'),
          content: const Text('书里的章节、对话、角色副本和私有世界书都会删除。角色库里的原卡不受影响。'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消')),
            TextButton(
              key: const Key('confirm-delete-book'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除'),
            ),
          ],
        ),
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await _controller.deleteBook();
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) _say('没能删除，请重试。');
    }
  }

  @override
  Widget build(BuildContext context) {
    const palette = MuseShellPalette.book;
    final snapshot = _controller.snapshot;
    final book = snapshot?.book;
    return MuseShellScope(
      palette: palette,
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: AppBar(
          leading: IconButton(
            tooltip: '返回',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          actions: [
            if (book != null)
              PopupMenuButton<String>(
                key: const Key('book-menu'),
                tooltip: '更多',
                icon: const Icon(Icons.more_horiz),
                onSelected: (value) => switch (value) {
                  'edit' => _editInfo(book),
                  _ => _delete(),
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('编辑书名和简介')),
                  PopupMenuItem(
                    key: const Key('book-menu-delete'),
                    value: 'delete',
                    child: Text('删除这本书',
                        style: TextStyle(color: palette.danger)),
                  ),
                ],
              ),
          ],
        ),
        body: _body(context, snapshot),
      ),
    );
  }

  Widget _body(BuildContext context, BookSnapshot? snapshot) {
    const palette = MuseShellPalette.book;
    if (_controller.notFound) {
      return _Message(
        key: const Key('book-not-found'),
        text: '这本书已经不在了。',
        action: TextButton(
            onPressed: () => Navigator.of(context).maybePop(),
            child: const Text('返回')),
      );
    }
    if (snapshot == null) {
      if (_controller.loadError != null) {
        return _Message(
          text: '这本书没能读出来。',
          action: TextButton(
              onPressed: _controller.refresh, child: const Text('重试')),
        );
      }
      return const Center(
          child: SizedBox.square(
              dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)));
    }
    final book = snapshot.book;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return RefreshIndicator(
      onRefresh: _controller.refresh,
      color: palette.accent,
      backgroundColor: palette.sheet,
      child: ListView(
        key: const Key('book-page'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(0, 0, 0, bottom + 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('书',
                    style: MuseShellType.overline.copyWith(color: palette.accent)),
                const SizedBox(height: 6),
                Text(book.name,
                    key: const Key('book-title'),
                    style: MuseShellType.display.copyWith(color: palette.ink)),
                if (book.description.trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(book.description.trim(),
                      style: MuseShellType.body.copyWith(color: palette.ink2)),
                ],
                const SizedBox(height: 8),
                Text(
                  '${snapshot.chapters.length} 章 · '
                  '${snapshot.conversations.length} 个对话 · '
                  '${snapshot.members.length} 个角色',
                  style: MuseShellType.caption.copyWith(color: palette.ink3),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        key: const Key('book-new-conversation'),
                        onPressed: _opening ? null : _newConversation,
                        child: const Text('新对话'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('book-open-desk'),
                        onPressed: _opening ? null : () => _openDesk(),
                        child: const Text('写作台'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          _Section(title: '对话', count: snapshot.conversations.length),
          if (snapshot.conversations.isEmpty)
            const _Hint('还没有对话。点"新对话"，和书里的角色一起写。')
          else
            for (final conversation in snapshot.conversations)
              _ConversationRow(
                conversation: conversation,
                enabled: !_opening,
                onTap: () => _openConversation(
                    conversation.id, conversation.memberIds),
                onManage: (action) =>
                    _manageConversation(action, conversation),
              ),
          _Section(title: '正文', count: snapshot.chapters.length),
          if (snapshot.chapters.isEmpty)
            const _Hint('还没有章节。在写作台里写，或在对话里把内容收进章节。')
          else
            for (final chapter in snapshot.chapters)
              ListTile(
                key: Key('book-chapter-${chapter.id}'),
                enabled: !_opening,
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                title: Text(chapter.title.isEmpty ? '未命名章节' : chapter.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MuseShellType.body.copyWith(color: palette.ink)),
                subtitle: Text(
                  [
                    if (chapter.volume.isNotEmpty) chapter.volume,
                    relativeDay(chapter.updatedAt, DateTime.now()),
                  ].join(' · '),
                  style: MuseShellType.caption.copyWith(color: palette.ink3),
                ),
                trailing: Icon(Icons.chevron_right, color: palette.ink3),
                onTap: () => _openDesk(chapterId: chapter.id),
              ),
          _Section(
            title: '角色',
            count: snapshot.members.length,
            action: TextButton.icon(
              key: const Key('book-add-character'),
              onPressed: _opening ? null : _addCharacter,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('添加角色'),
            ),
          ),
          if (snapshot.members.isEmpty)
            const _Hint('从角色库选角色，或导入一张角色卡。')
          else
            for (final member in snapshot.members)
              ListTile(
                key: Key('book-member-${member.id}'),
                enabled: !_opening,
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: SizedBox.square(
                    dimension: 40,
                    child: CardArt(
                      api: widget.api,
                      name: member.name,
                      path: member.avatar,
                      maxDimension: 120,
                    ),
                  ),
                ),
                title: Text(member.name,
                    style: MuseShellType.body.copyWith(color: palette.ink)),
                subtitle: Text(
                  member.copiedFromLibrary ? '来自角色库' : '只在这本书里',
                  style: MuseShellType.caption.copyWith(color: palette.ink3),
                ),
                onTap: () => _openCharacter(member),
              ),
          const _Section(title: '设定'),
          ListTile(
            key: const Key('book-worldbooks'),
            enabled: !_opening,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            leading: Icon(Icons.public, color: palette.ink2),
            title: Text('世界书',
                style: MuseShellType.body.copyWith(color: palette.ink)),
            subtitle: Text('${book.worldbookCount} 本，只对这本书生效',
                style: MuseShellType.caption.copyWith(color: palette.ink3)),
            trailing: Icon(Icons.chevron_right, color: palette.ink3),
            onTap: _openWorldbooks,
          ),
          ListTile(
            key: const Key('book-persona'),
            enabled: !_opening,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            leading: Icon(Icons.person_outline, color: palette.ink2),
            title: Text('玩家设定',
                style: MuseShellType.body.copyWith(color: palette.ink)),
            subtitle: Text('{{user}} 的名字、自我介绍和附加指令，所有书共用',
                style: MuseShellType.caption.copyWith(color: palette.ink3)),
            trailing: Icon(Icons.chevron_right, color: palette.ink3),
            onTap: _openPersona,
          ),
        ],
      ),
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

class _ConversationRow extends StatelessWidget {
  final GameSessionSummary conversation;
  final bool enabled;
  final VoidCallback onTap;
  final ValueChanged<String> onManage;

  const _ConversationRow({
    required this.conversation,
    required this.enabled,
    required this.onTap,
    required this.onManage,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final last = conversation.lastMessage?.trim() ?? '';
    final meta = [
      if (conversation.memberNames.isNotEmpty)
        conversation.memberNames.join('、'),
      relativeDay(conversation.lastTime ?? conversation.createdAt,
          DateTime.now()),
    ].join(' · ');
    return InkWell(
      key: Key('book-conversation-${conversation.id}'),
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 4, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      conversation.name.isEmpty
                          ? '未命名对话'
                          : conversation.name,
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
              key: Key('book-conversation-menu-${conversation.id}'),
              tooltip: '对话操作',
              enabled: enabled,
              icon: Icon(Icons.more_vert, color: palette.ink3, size: 20),
              onSelected: onManage,
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'rename', child: Text('重命名')),
                PopupMenuItem(
                    value: 'delete',
                    child: Text('删除',
                        style: TextStyle(color: palette.danger))),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EditBookDialog extends StatefulWidget {
  final NovelSummary book;
  const _EditBookDialog({required this.book});

  @override
  State<_EditBookDialog> createState() => _EditBookDialogState();
}

class _EditBookDialogState extends State<_EditBookDialog> {
  late final _name = TextEditingController(text: widget.book.name);
  late final _description =
      TextEditingController(text: widget.book.description);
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
        title: const Text('编辑书名和简介'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('book-edit-name'),
              controller: _name,
              maxLength: 120,
              decoration: InputDecoration(
                  hintText: '书名', counterText: '', errorText: _error),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('book-edit-description'),
              controller: _description,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(hintText: '简介（可不填）'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消')),
          TextButton(
            key: const Key('book-edit-save'),
            onPressed: () {
              final name = _name.text.trim();
              if (name.isEmpty) {
                setState(() => _error = '请填写书名。');
                return;
              }
              Navigator.pop(context,
                  (name: name, description: _description.text.trim()));
            },
            child: const Text('保存'),
          ),
        ],
      );
}
