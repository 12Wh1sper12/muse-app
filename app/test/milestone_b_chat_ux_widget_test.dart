import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/chat/chat_agent_summary_sheet.dart';
import 'package:muse_app/ui/chat/muse_chat_app.dart';
import 'package:muse_app/ui/library/bookshelf_candidate_page.dart';
import 'package:muse_app/ui/library/global_workspace_navigation.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/library/new_novel_page.dart';
import 'package:muse_app/ui/library/novel_detail_page.dart';
import 'package:muse_app/ui/muse_theme.dart';

import 'support/session_isolation_fixture.dart';

Finder _key(String value) => find.byKey(Key(value));

Future<void> _until(WidgetTester t, bool Function() done) async {
  final timer = Stopwatch()..start();
  do {
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 40));
    if (done()) {
      await t.pump(const Duration(milliseconds: 350));
      return;
    }
  } while (timer.elapsed < const Duration(seconds: 5));
  fail('Widget and database state did not settle.');
}

Future<void> _see(WidgetTester t, Finder target) =>
    _until(t, () => target.evaluate().isNotEmpty);

Future<void> _tap(WidgetTester t, Finder target, {Finder? scrollable}) async {
  if (scrollable != null && target.evaluate().isEmpty) {
    await t.scrollUntilVisible(target, 90, scrollable: scrollable);
  }
  await t.ensureVisible(target);
  await t.pump();
  await t.runAsync(() => t.tap(target));
  await t.pump();
  await t.pump(const Duration(milliseconds: 350));
}

Future<void> _mount(
  WidgetTester t,
  Widget page, {
  bool narrow = false,
  TransitionBuilder? shell,
  bool push = false,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(narrow ? 320 : 411, 800);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(MaterialApp(
    key: UniqueKey(),
    theme: museTheme(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(narrow ? 1.5 : 1)),
      child: shell?.call(context, child) ?? child!,
    ),
    home: push
        ? Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push<String>(
                    context, MaterialPageRoute(builder: (_) => page)),
                child: const Text('打开测试页面'),
              ),
            ),
          )
        : page,
  ));
  if (push) {
    await _tap(t, find.text('打开测试页面'));
  } else {
    await t.pump();
  }
}

Future<void> _select(WidgetTester t, String field, String label) async {
  await _tap(t, _key(field));
  await _tap(t, find.text(label).last);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late AppDatabase db;
  late ApiClient api;
  late LibraryNavigation navigation;

  setUp(() {
    messenger.setMockMethodCallHandler(storage, (_) async => null);
    db = AppDatabase.forValidation();
    api = legacyChatApi(db);
    navigation =
        LibraryNavigation(api: api, versionHistory: MessageVersionHistory(db));
  });

  tearDown(() async {
    await db.close();
    messenger.setMockMethodCallHandler(storage, null);
  });

  Future<String> card(String name, {String? novelId}) async =>
      (await api.createCard({'name': name}, novelId: novelId))['id'] as String;

  Future<ChatWorkspace> openChat(String sid, List<String> members,
          {ChatDraftStore? drafts}) =>
      ChatWorkspace.open(api, sid, members,
          versionHistory: MessageVersionHistory(db), draftStore: drafts);

  test('scoped public summary supersedes the legacy session summary', () async {
    final member = await card('守灯人');
    final session =
        await api.createSession(mode: 'single', memberIds: [member]);
    await (db.update(db.conversations)
          ..where((row) => row.id.equals(session.id)))
        .write(const ConversationsCompanion(memory: Value('旧会话摘要')));
    final legacy = await api.inspectSessionSummaries(session.id, 'main');
    expect(legacy.isolationDecision, 'pending');
    expect(legacy.publicSummary, '旧会话摘要');

    final now = DateTime.now();
    await db.into(db.conversationPublicSummaries).insert(
        ConversationPublicSummariesCompanion.insert(
            sessionId: session.id,
            storyLineId: 'main',
            createdAt: now,
            updatedAt: now));
    final scoped = await api.inspectSessionSummaries(session.id, 'main');
    expect(scoped.publicSummary, isEmpty);
    await (db.delete(db.conversationPublicSummaries)
          ..where((row) => row.sessionId.equals(session.id)))
        .go();
    await markFixtureStrict(db, session.id);
    final strict = await api.inspectSessionSummaries(session.id, 'main');
    expect(strict.isolationDecision, 'born_strict');
    expect(strict.publicSummary, isEmpty);
  });

  for (final narrow in [false, true]) {
    testWidgets(
        'quarantine card and line-scoped Strict summaries, narrow=$narrow',
        (t) async {
      const publicText = '剧团在码头会合。';
      const privateText = '守灯人把钥匙藏在灯下。';
      final (workspace, owner, other) = (await t.runAsync(() async {
        final owner = await card('守灯人');
        final other = await card('记录员');
        final members = [owner, other];
        final sid =
            (await api.createSession(mode: 'group', memberIds: members)).id;
        final otherLine = await api.createStoryLineInSession(sid, '庭院');
        await markFixtureStrict(db, sid);
        final now = DateTime.now();
        for (final (line, summary) in [
          ('main', publicText),
          (otherLine, '其他故事线摘要'),
        ]) {
          await db.into(db.conversationPublicSummaries).insert(
              ConversationPublicSummariesCompanion.insert(
                  sessionId: sid,
                  storyLineId: line,
                  summary: Value(summary),
                  createdAt: now,
                  updatedAt: now));
        }
        for (final (line, cid, summary) in [
          ('main', owner, privateText),
          (otherLine, other, '其他故事线私有摘要'),
        ]) {
          await db.into(db.characterPrivateSummaries).insert(
              CharacterPrivateSummariesCompanion.insert(
                  sessionId: sid,
                  storyLineId: line,
                  characterId: cid,
                  privateSummary: Value(summary),
                  createdAt: now,
                  updatedAt: now));
        }
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: 'quarantine-original',
              sessionId: sid,
              role: 'assistant',
              characterId: Value(owner),
              content: const Value('原公开回复'),
              groupId: const Value('quarantine-original'),
            ));
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: 'quarantine-b',
              sessionId: sid,
              role: 'assistant',
              characterId: Value(owner),
              content: const Value('待核对的候选正文'),
              groupId: const Value('quarantine-original'),
              version: const Value(1),
              isSelected: const Value(false),
              visibility: const Value('quarantined'),
              quarantineReason: const Value('{"own_private":1}'),
            ));
        return (await openChat(sid, members), owner, other);
      }))!;

      await _mount(t, ChatPage(workspace: workspace), narrow: narrow);
      final reading = find.descendant(
          of: _key('chat-reading'), matching: find.byType(Scrollable));
      final quarantine = _key('quarantine-card-quarantine-b');
      await t.scrollUntilVisible(quarantine, 90, scrollable: reading);
      expect(quarantine, findsOneWidget);
      for (final text in [
        '已隔离 · 仅你可见，未进入其他角色上下文',
        '编辑后公开',
        '仍要公开',
        '丢弃',
      ]) {
        expect(find.descendant(of: quarantine, matching: find.text(text)),
            findsOneWidget);
      }
      expect(t.takeException(), isNull);
      // Private details are reachable from the author backstage.
      await _tap(t, find.byTooltip('对话菜单'));
      await _tap(t, find.text('作者后台'));
      await _tap(t, find.text('本线角色私有记忆'));
      await _see(t, find.byType(ChatAgentSummarySheet));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      // Backend read-only summary inspection remains intact.
      final inspected = (await t.runAsync(() =>
          api.inspectSessionSummaries(workspace.chat!.sessionId, 'main')))!;
      expect(inspected.publicSummary, publicText);
      expect(
          inspected.agents
              .firstWhere((a) => a.characterId == owner)
              .privateSummary,
          privateText);
      expect(
          inspected.agents
              .firstWhere((a) => a.characterId == other)
              .privateSummary,
          isEmpty);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('create, rename, switch and delete story line at 320dp and 150%',
      (t) async {
    final drafts = MemoryChatDraftStore();
    final workspace = (await t.runAsync(() async {
      final member = await card('守灯人');
      final session =
          await api.createSession(mode: 'single', memberIds: [member]);
      return openChat(session.id, [member], drafts: drafts);
    }))!;
    final chat = workspace.chat!;
    await _mount(t, ChatPage(workspace: workspace), narrow: true);
    await _tap(t, _key('chat-story-line-trigger'));
    await _tap(t, _key('story-line-create'));
    final field = _key('story-line-name-field');
    await t.enterText(field, '  ');
    await _tap(t, find.text('保存'));
    expect(find.text('请输入故事线名称。'), findsOneWidget);
    await t.enterText(field, ' 支线二 ');
    await _tap(t, find.text('保存'));
    await _see(t, find.text('支线二'));
    await _see(t, find.text('已新建故事线。'));
    final saved =
        (await t.runAsync(() => api.getStoryLineState(chat.sessionId)))!;
    final branch = saved.lines.singleWhere((line) => line.name == '支线二').id;
    expect(saved.currentId, 'main');

    await _tap(t, _key('story-line-menu-main'));
    expect(find.text('重命名故事线'), findsOneWidget);
    expect(find.text('删除故事线'), findsNothing);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();

    await _tap(t, _key('story-line-menu-$branch'));
    await _tap(t, find.text('重命名故事线'));
    await t.enterText(field, '庭院支线');
    await _tap(t, find.text('保存'));
    await _see(t, find.text('庭院支线'));
    await _see(t, find.text('已重命名故事线。'));
    await _tap(t, _key('story-line-$branch'));
    await _until(t,
        () => chat.state.storyLineId == branch && workspace.canSwitchStoryLine);
    final input = _key('chat-draft');
    await t.enterText(input, '待保存的支线草稿');
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pump();

    await _tap(t, _key('chat-story-line-trigger'));
    await _tap(t, _key('story-line-menu-$branch'));
    await _tap(t, find.text('删除故事线'));
    await _tap(t, _key('confirm-delete-story-line'));
    await _until(
        t,
        () =>
            chat.state.ready &&
            chat.state.storyLines.every((line) => line.id != branch));
    await _see(t, find.text('已删除故事线。'));
    expect(chat.state.storyLineId, 'main');
    expect(find.text('庭院支线'), findsNothing);
    final persisted =
        (await t.runAsync(() => api.getStoryLineState(chat.sessionId)))!;
    expect(persisted.currentId, 'main');
    expect(persisted.lines.map((line) => line.id), isNot(contains(branch)));
    final savedDraft = (await t.runAsync(() => drafts.load(
        FormalDraftScope(sessionId: chat.sessionId, storyLineId: branch))))!;
    expect(savedDraft.record?.text, '待保存的支线草稿');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('message deletion cancels cleanly and persists on confirmation',
      (t) async {
    const body = '这句留言可以删除。';
    final workspace = (await t.runAsync(() async {
      final member = await card('守灯人');
      final receipt = await api.startGameChat(
          operationId: 'milestone-b-delete',
          cardId: member,
          opening: GameChatOpening.firstMes('开场'),
          initialUserMessage: body);
      return openChat(receipt.sessionId, [member]);
    }))!;
    final chat = workspace.chat!;
    final mid =
        chat.state.messages.singleWhere((m) => m.content == body).messageId!;
    await _mount(t, ChatPage(workspace: workspace));
    final original = find.text(body, findRichText: true);
    Future<void> confirmDialog() async {
      await _tap(t, _key('message-menu-$mid'));
      await _tap(t, _key('msg-delete-$mid'));
      await _see(t, _key('confirm-delete-message'));
    }

    expect(original, findsOneWidget);
    await confirmDialog();
    await _tap(t, find.text('取消'));
    expect(original, findsOneWidget);
    expect(
        (await t.runAsync(() => api.getMessages(chat.sessionId)))!
            .map((m) => m.messageId),
        contains(mid));

    await confirmDialog();
    await _tap(t, _key('confirm-delete-message'));
    await _until(t, () => chat.state.messages.every((m) => m.messageId != mid));
    expect(original, findsNothing);
    final row = await t.runAsync(() => (db.select(db.messages)
          ..where((m) => m.id.equals(mid)))
        .getSingleOrNull());
    expect(row, isNull);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'minimal Denova new novel form creates a book cleanly at 320dp and 150%',
      (t) async {
    await _mount(t, NewNovelPage(api: api), narrow: true, push: true);
    expect(find.text('故事形式'), findsNothing);
    expect(find.text('群像故事'), findsNothing);
    expect(_key('novel-speaker-strategy'), findsNothing);
    await t.enterText(_key('novel-name'), '剧团夜话');
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pump();
    final formScroll = find.byType(Scrollable).first;
    expect(t.takeException(), isNull);
    await _tap(t, _key('save-novel'), scrollable: formScroll);
    await _see(t, find.text('打开测试页面'));
    final novels = (await t.runAsync(api.listNovels))!;
    expect(novels.single['name'], '剧团夜话');
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('edit group strategy and override it for one conversation',
      (t) async {
    final novel = (await t.runAsync(() async {
      final id = await api.createNovel(
          name: '剧团夜话', data: {'mode': 'group', 'speakerStrategy': 'all'});
      await card('守灯人', novelId: id);
      await card('记录员', novelId: id);
      return id;
    }))!;
    await _mount(
        t, NovelDetailPage(api: api, novelId: novel, navigation: navigation));
    await _see(t, find.text('剧团夜话'));
    await _tap(t, _key('novel-more-menu'));
    await _tap(t, find.text('编辑作品信息'));
    final edit = _key('novel-edit-speaker-strategy');
    expect(edit, findsOneWidget);
    await _select(t, 'novel-edit-speaker-strategy', '轮流发言');
    await _tap(t, find.text('保存'));
    await _until(t, () => find.byType(AlertDialog).evaluate().isEmpty);
    final updated = (await t.runAsync(api.listNovels))!;
    expect(updated.single['speakerStrategy'], 'round_robin');

    await _tap(t, _key('create-novel-session'));
    final strategy = _key('session-create-speaker-strategy');
    expect(t.state<FormFieldState<String>>(strategy).value, 'round_robin');
    await _select(t, 'session-create-speaker-strategy', '自然选择发言');
    await _tap(t, find.text('创建并进入'));
    await _see(t, find.byType(ChatPage));
    final sessions = (await t.runAsync(() => (db.select(db.conversations)
          ..where((row) => row.novelId.equals(novel)))
        .get()))!;
    expect(sessions.single.speakerStrategy, 'natural');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'bookshelf drawer exposes Denova Writing & Game modes at 320dp and 150%',
      (t) async {
    await _mount(
      t,
      BookshelfCandidatePage(
          api: api, navigation: navigation, production: true),
      narrow: true,
      shell: (_, child) =>
          GlobalWorkspaceScope(api: api, navigation: navigation, child: child!),
    );
    await _tap(t, find.byTooltip('全局导航'));
    for (final key in [
      'workspace-mode-writing',
      'workspace-mode-game',
      'workspace-bookshelf',
      'workspace-characters',
      'workspace-worldbooks',
      'workspace-settings',
    ]) {
      expect(_key(key), findsOneWidget);
    }
    expect(t.widget<DenovaGroupedRow>(_key('workspace-bookshelf')).selected,
        isTrue);
    expect(find.textContaining('尚未接入'), findsNothing);
    expect(t.takeException(), isNull);
    await _tap(t, _key('workspace-mode-game'));
    await _see(t, find.byType(ChatEntryPage));
    await _until(
        t, () => find.byType(CircularProgressIndicator).evaluate().isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
