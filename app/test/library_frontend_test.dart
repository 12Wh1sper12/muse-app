import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/novel_characters.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/muse_app.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/library/bookshelf_candidate_page.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/library/new_novel_page.dart';
import 'package:muse_app/ui/library/novel_detail_page.dart';
import 'package:muse_app/ui/characters/character_library_page.dart';

class _Faults extends QueryInterceptor {
  bool read = false, write = false;
  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String statement, List<Object?> args) {
    if (read && statement.contains('"scenarios"')) {
      throw StateError('test read');
    }
    return executor.runSelect(statement, args);
  }

  @override
  Future<int> runInsert(
      QueryExecutor executor, String statement, List<Object?> args) {
    if (write && statement.contains('"scenarios"')) {
      throw StateError('test write');
    }
    return executor.runInsert(statement, args);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late _Faults faults;
  late MemoryChatDraftStore drafts;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    faults = _Faults();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(faults));
    api = ApiClient.forDatabase(db);
    drafts = MemoryChatDraftStore();
  });
  tearDown(() async {
    await db.close();
  });
  LibraryNavigation navigation() => LibraryNavigation(
      api: api, versionHistory: MessageVersionHistory(db), draftStore: drafts);
  Future<void> settle(WidgetTester t) async {
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await t.pumpAndSettle();
  }

  Future<void> mount(WidgetTester t, {bool works = true}) async {
    await t.pumpWidget(MuseApp(legacyHome: true,
        api: api,
        versionHistory: MessageVersionHistory(db),
        draftStore: drafts));
    await settle(t);
    if (works) {
      await t.tap(find.widgetWithText(NavigationDestination, '作品'));
      await settle(t);
    }
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await t.tap(finder);
    await settle(t);
  }

  Future<({String novel, String card, String session})> seed(
      String label) async {
    final novel = await api.createNovel(
        name: '$label作品', description: '$label简介', data: {'mode': 'single'});
    final card = (await api.createCard({'name': '$label角色', 'first_mes': '开场'},
        novelId: novel))['id'] as String;
    final session = await api.createSessionFromNovel(novel, name: '$label会话');
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: '$label-message',
        sessionId: session.sessionId,
        role: 'assistant',
        characterId: Value(card),
        content: Value('$label已有正文')));
    return (novel: novel, card: card, session: session.sessionId);
  }

  testWidgets('正式书架保留角色库与导入入口，返回仍是正式书架', (t) async {
    await mount(t);
    await tap(t, find.widgetWithText(NavigationDestination, '资料库'));
    expect(find.byType(CharacterLibraryPage), findsOneWidget);
    expect(find.byKey(const Key('import-character')), findsOneWidget);
    await tap(t, find.widgetWithText(NavigationDestination, '作品'));
    expect(find.byType(BookshelfCandidatePage), findsOneWidget);
  });

  testWidgets('空书架 → 校验 → 保存作品，双击仅创建一次，立即刷新真实列表', (t) async {
    await mount(t);
    expect(find.text('还没有作品'), findsOneWidget);
    await tap(t, find.byKey(const Key('create-novel')));
    await tap(t, find.byKey(const Key('save-novel')));
    expect(find.text('请填写书名'), findsOneWidget);
    await t.enterText(find.byKey(const Key('novel-name')), ' 雾港来信 ');
    await t.enterText(
        find.byKey(const Key('novel-description')), ' 旧书房里的一次相遇。 ');
    final button = find.byKey(const Key('save-novel'));
    await t.ensureVisible(button);
    final save = t.widget<FilledButton>(button).onPressed!;
    save();
    save();
    await settle(t);
    expect(find.byType(BookshelfCandidatePage), findsOneWidget);
    expect(find.text('雾港来信'), findsWidgets);
    final list = (await t.runAsync(api.listNovels))!;
    expect(list, hasLength(1));
    final novel =
        (await t.runAsync(() => api.getNovel(list.single['id'] as String)))!;
    expect(novel['description'], '旧书房里的一次相遇。');
    expect(novel['data']['mode'], 'group');
    expect(await t.runAsync(api.listGameSessions), isEmpty);
  });

  testWidgets('详情只显示归属作品的角色和会话，返回书架不改变归属', (t) async {
    final a = (await t.runAsync(() => seed('甲')))!;
    final b = (await t.runAsync(() => seed('乙')))!;
    await t.runAsync(() => api.createCard({'name': '尚未参与的共享角色'}));
    await mount(t);
    await tap(t, find.byKey(Key('novel-${a.novel}')));
    expect(find.text('甲简介'), findsOneWidget);
    expect(find.text('甲角色'), findsWidgets);
    expect(find.text('乙角色'), findsNothing);
    expect(find.text('尚未参与的共享角色'), findsNothing);
    expect(find.byKey(Key('session-${a.session}')), findsOneWidget);
    expect(find.byKey(Key('session-${b.session}')), findsNothing);
    await t.pageBack();
    await settle(t);
    expect(find.byType(BookshelfCandidatePage), findsOneWidget);
    expect((await t.runAsync(() => api.listNovelSessions(a.novel)))!.single.id,
        a.session);
  });

  testWidgets('真实 ChatPage 往返和复开草稿；旧消息保持原样，无新会话', (t) async {
    final a = (await t.runAsync(() => seed('甲')))!;
    await mount(t);
    await tap(t, find.byKey(Key('novel-${a.novel}')));
    await tap(t, find.byKey(Key('session-${a.session}')));
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.textContaining('甲已有正文'), findsWidgets);
    await t.enterText(find.byKey(const Key('chat-draft')), '离开后继续写');
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.byType(NovelDetailPage), findsOneWidget);
    await tap(t, find.byKey(Key('session-${a.session}')));
    expect(
        t
            .widget<EditableText>(find.descendant(
                of: find.byKey(const Key('chat-draft')),
                matching: find.byType(EditableText)))
            .controller
            .text,
        '离开后继续写');
    expect((await t.runAsync(() => api.getMessages(a.session)))!, hasLength(1));
    expect((await t.runAsync(() => api.listNovelSessions(a.novel)))!,
        hasLength(1));
    await t.binding.handlePopRoute();
    await settle(t);
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });

  testWidgets('无角色作品提供空态，新建会话入口不可执行', (t) async {
    final id =
        (await t.runAsync(() => api.createNovel(name: '空作品', data: {})))!;
    await mount(t);
    await tap(t, find.byKey(Key('novel-$id')));
    expect(find.text('需先添加角色'), findsOneWidget);
    await tap(t, find.byKey(const Key('create-novel-session')));
    expect(find.byType(AlertDialog), findsNothing);
    expect(await t.runAsync(() => api.listNovelSessions(id)), isEmpty);
  });

  testWidgets('有角色时真实创建会话，进入原Chat；返回后同一会话可见', (t) async {
    final id = (await t.runAsync(() async {
      final id = await api.createNovel(name: '新故事', data: {'mode': 'single'});
      await api.createCard({'name': '角色一'}, novelId: id);
      await api.createCard({'name': '角色二'}, novelId: id);
      return id;
    }))!;
    await mount(t);
    await tap(t, find.byKey(Key('novel-$id')));
    await tap(t, find.byKey(const Key('create-novel-session')));
    await tap(t, find.widgetWithText(CheckboxListTile, '角色二'));
    await tap(t, find.text('创建并进入'));
    expect(find.byType(ChatPage), findsOneWidget);
    final sessions = (await t.runAsync(() => api.listNovelSessions(id)))!;
    expect(sessions, hasLength(1));
    expect(sessions.single.memberIds, hasLength(1));
    expect(
        await t.runAsync(() => api.getMessages(sessions.single.id)), isEmpty);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.byKey(Key('session-${sessions.single.id}')), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });

  testWidgets('共享角色仅在参与会话后计入作品，创建不改变角色归属', (t) async {
    final ids = (await t.runAsync(() async {
      final novel =
          await api.createNovel(name: '共享角色故事', data: {'mode': 'single'});
      final card = (await api.createCard({'name': '守书人'}))['id'] as String;
      return (novel, card);
    }))!;
    await mount(t);
    await tap(t, find.byKey(Key('novel-${ids.$1}')));
    expect(find.text('守书人'), findsNothing);
    await t.runAsync(() async {
      final source = (await api.globalWritingSources()).single;
      await NovelCharacters(api)
          .add(ids.$1, ids.$2, source['revision_id'] as String);
    });
    await t.pageBack();
    await settle(t);
    await tap(t, find.byKey(Key('novel-${ids.$1}')));
    await tap(t, find.byKey(const Key('create-novel-session')));
    expect(find.widgetWithText(CheckboxListTile, '守书人'), findsOneWidget);
    await tap(t, find.text('创建并进入'));
    expect(find.byType(ChatPage), findsOneWidget);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.text('守书人'), findsWidgets);
    final row = await t.runAsync(() => (db.select(db.characterCards)
          ..where((c) => c.id.equals(ids.$2)))
        .getSingle());
    expect(row!.novelId, isNull);
    expect(
        (await t.runAsync(() => api.listNovelSessions(ids.$1)))!
            .single
            .memberIds,
        [
          (await t.runAsync(() => api.writingCharacters(ids.$1)))!.single['id']
        ]);
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });

  testWidgets('书架保留原独立对话入口，读取已有消息且不收编作品归属', (t) async {
    final sid = (await t.runAsync(() async {
      final card = (await api.createCard({'name': '独立同行者'}))['id'] as String;
      final session = await api.createSession(
          mode: 'single', memberIds: [card], name: '原有独立会话');
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'standalone-message',
          sessionId: session.id,
          role: 'assistant',
          characterId: Value(card),
          content: const Value('原有独立会话的正文')));
      return session.id;
    }))!;
    await mount(t, works: false);
    await tap(t, find.byKey(Key('workspace-session-$sid')));
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.textContaining('原有独立会话的正文'), findsWidgets);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.byKey(Key('workspace-session-$sid')), findsOneWidget);
    expect(await t.runAsync(api.listNovels), isEmpty);
    final row = await t.runAsync(() => (db.select(db.conversations)
          ..where((c) => c.id.equals(sid)))
        .getSingle());
    expect(row!.novelId, isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });

  testWidgets('本地读取失败可以重试，不展示假作品', (t) async {
    faults.read = true;
    await mount(t);
    expect(find.text('书架读取失败'), findsOneWidget);
    faults.read = false;
    await tap(t, find.text('重新读取'));
    expect(find.text('还没有作品'), findsOneWidget);
  });

  testWidgets('保存失败保留输入，可重试保存真实作品', (t) async {
    await mount(t);
    await tap(t, find.byKey(const Key('create-novel')));
    await t.enterText(find.byKey(const Key('novel-name')), '保留的灵感');
    faults.write = true;
    await tap(t, find.byKey(const Key('save-novel')));
    expect(find.text('作品未能保存，请重试。'), findsOneWidget);
    expect(
        t
            .widget<TextFormField>(find.byKey(const Key('novel-name')))
            .controller!
            .text,
        '保留的灵感');
    faults.write = false;
    await tap(t, find.byKey(const Key('save-novel')));
    expect(find.byType(BookshelfCandidatePage), findsOneWidget);
    expect((await t.runAsync(api.listNovels))!, hasLength(1));
  });

  testWidgets('320dp/150% 字号、长标题与键盘下新页面无布局异常', (t) async {
    t.view.physicalSize = const Size(320, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final id = (await t.runAsync(() => api.createNovel(
        name: '很长的作品标题' * 8, description: '很长的简介。' * 30, data: {})))!;
    await t.pumpWidget(MaterialApp(
        theme: museTheme(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!),
        home: BookshelfCandidatePage(
            api: api, navigation: navigation(), production: true)));
    await settle(t);
    expect(t.takeException(), isNull);
    await tap(t, find.byKey(Key('novel-$id')));
    expect(t.takeException(), isNull);
    await t.pageBack();
    await settle(t);
    await tap(t, find.byKey(const Key('create-novel')));
    t.view.viewInsets = const FakeViewPadding(bottom: 260);
    await t.enterText(find.byKey(const Key('novel-name')), '键盘下的新作品');
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const Key('save-novel')), 160,
        scrollable: find.byType(Scrollable).last);
    expect(find.byType(NewNovelPage), findsOneWidget);
    expect(t.takeException(), isNull);
    t.view.resetViewInsets();
  });

  test('文件库关闭重开后，作品/归属会话/消息与schema v22均保留', () async {
    final dir = await Directory.systemTemp.createTemp('muse-fui1-');
    final path = File('${dir.path}${Platform.pathSeparator}library.db');
    var local = AppDatabase.forTesting(NativeDatabase(path));
    var port = ApiClient.forDatabase(local);
    try {
      final id = await port.createNovel(
          name: '重开书房', description: '真实持久化', data: {'mode': 'single'});
      final card =
          (await port.createCard({'name': '守书人'}, novelId: id))['id'] as String;
      final session = await port.createSessionFromNovel(id, name: '夜读');
      await local.into(local.messages).insert(MessagesCompanion.insert(
          id: 'persisted-message',
          sessionId: session.sessionId,
          role: 'assistant',
          characterId: Value(card),
          content: const Value('一页旧书')));
      await local.close();
      local = AppDatabase.forTesting(NativeDatabase(path));
      port = ApiClient.forDatabase(local);
      expect((await port.listNovels()).single['name'], '重开书房');
      expect((await port.getNovel(id))!['description'], '真实持久化');
      expect((await port.listNovelSessions(id)).single.memberIds, [card]);
      expect(
          (await port.getMessages(session.sessionId)).single.content, '一页旧书');
      expect(
          (await local.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          31);
    } finally {
      await local.close();
      await dir.delete(recursive: true);
    }
  });
}
