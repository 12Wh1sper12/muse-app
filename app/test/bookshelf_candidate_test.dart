import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/main_bookshelf_candidate.dart'
    show BookshelfCandidateApi, seedBookshelfCandidate;
import 'package:muse_app/ui/library/bookshelf_candidate_page.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/library/novel_detail_page.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/muse_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late Directory root;
  late MemoryChatDraftStore drafts;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('muse-bookshelf-candidate-');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = BookshelfCandidateApi(db, root.path);
    drafts = MemoryChatDraftStore();
  });
  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 60; i++) {
      await t.pump(const Duration(milliseconds: 30));
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)));
    }
    await t.pumpAndSettle();
  }

  Future<void> mount(WidgetTester t,
      {double width = 411,
      double scale = 1,
      List<GameSessionSummary>? sessionOrder}) async {
    t.view.physicalSize = Size(width, 850);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
        theme: museTheme(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!),
        home: BookshelfCandidatePage(
            api: api,
            sessionLoader:
                sessionOrder == null ? null : () async => sessionOrder,
            navigation: LibraryNavigation(
                api: api,
                versionHistory: MessageVersionHistory(db),
                draftStore: drafts))));
    await settle(t);
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    if (target.evaluate().isEmpty) {
      await t.scrollUntilVisible(target, 170,
          scrollable: find.byType(Scrollable).last);
    }
    await t.ensureVisible(target);
    await t.runAsync(() async {
      await t.tap(target);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await settle(t);
  }

  Future<List<String>> books() async => [
        await api.createNovel(name: '雾港来信', description: '雨中的书房', data: {}),
        await api.createNovel(name: '长夜里的第十三封信：那些没有说出口的话', data: {}),
        await api.createNovel(name: '雨停以前：写给远行者的最后一封信', data: {}),
        await api.createNovel(name: '封面读取样本', data: {})
      ];

  Future<String> history(String label, DateTime time) async {
    final novel = await api.createNovel(name: label, data: {});
    final card = (await api
        .createCard({'name': '$label角色'}, novelId: novel))['id'] as String;
    final session = await api.createSessionFromNovel(novel, memberIds: [card]);
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: '$label-message',
        sessionId: session.sessionId,
        role: 'assistant',
        characterId: Value(card),
        content: Value('$label正文'),
        createdAt: Value(time)));
    return session.sessionId;
  }

  testWidgets('Denova书架移除继续故事大卡与冗余统计，仍可通过作品进入会话', (t) async {
    const newerTitle = '长夜里的第十三封信：那些没有说出口的话';
    final stamp = DateTime.utc(2026, 10, 20);
    await t.runAsync(() => history('较旧作品', stamp));
    final newerId = (await t.runAsync(
        () => history(newerTitle, stamp.add(const Duration(days: 1)))))!;
    final real = (await t.runAsync(api.listGameSessions))!;
    final supplied = real.reversed.toList();
    expect(supplied.first.lastTime, isNot(real.first.lastTime));
    await mount(t, width: 320, scale: 1.5, sessionOrder: supplied);
    expect(find.byKey(const Key('candidate-continue')), findsNothing);
    expect(find.textContaining('继续故事'), findsNothing);
    expect(find.textContaining('我的作品'), findsNothing);
    expect(find.textContaining('段对话'), findsNothing);
    expect(t.takeException(), isNull);
    final novels = (await t.runAsync(api.listNovels))!;
    final newerNovel =
        novels.firstWhere((n) => n['name'] == newerTitle)['id'] as String;
    await tap(t, find.byKey(Key('candidate-book-$newerNovel')));
    expect(find.byType(NovelDetailPage), findsOneWidget);
    await tap(t, find.byKey(Key('session-$newerId')));
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.textContaining('$newerTitle正文'), findsWidgets);
    await t.pageBack();
    await settle(t);
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });

  for (final width in [320.0, 360.0, 411.0, 430.0]) {
    for (final scale in [1.0, 1.5]) {
      testWidgets('${width}dp/$scale 响应式书架网格、3:4封面、长标题与安全区域无溢出', (t) async {
        final ids = (await t.runAsync(books))!;
        await mount(t, width: width, scale: scale);
        final grid = t.widget<SliverGrid>(find.byType(SliverGrid));
        expect(
            (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
                .crossAxisCount,
            width <= 500 ? 2 : 3);
        final covers = find.byType(CandidateBookCover);
        final a = t.getRect(covers.at(0)), b = t.getRect(covers.at(1));
        expect(a.top, b.top);
        expect(b.left, greaterThan(a.right));
        expect(a.width / a.height, closeTo(.75, .001));
        await t.scrollUntilVisible(
            find.byKey(Key('candidate-book-${ids.last}')), 170,
            scrollable: find
                .descendant(
                    of: find.byKey(const Key('candidate-shelf-scroll')),
                    matching: find.byType(Scrollable))
                .first);
        expect(t.takeException(), isNull);
        expect(t.widget<Scaffold>(find.byType(Scaffold)).floatingActionButton,
            isNull);
      });
    }
  }

  testWidgets('空库无继续故事，真实创建刷新后可进入原作品详情并返回', (t) async {
    await mount(t);
    expect(find.byKey(const Key('candidate-continue')), findsNothing);
    await tap(t, find.text('新建作品'));
    expect(
        t
            .widget<TextFormField>(find.byKey(const Key('novel-name')))
            .controller!
            .text,
        isEmpty);
    await t.enterText(find.byKey(const Key('novel-name')), '新建的作品');
    await tap(t, find.byKey(const Key('save-novel')));
    final saved = (await t.runAsync(api.listNovels))!.single;
    await tap(t, find.byKey(Key('candidate-book-${saved['id']}')));
    expect(find.byType(NovelDetailPage), findsOneWidget);
    await t.pageBack();
    await settle(t);
    expect(find.byType(BookshelfCandidatePage), findsOneWidget);
    expect((await t.runAsync(api.listNovels))!, hasLength(1));
  });
  testWidgets('搜索只过滤实际作品；按名称排序稳定；退出搜索恢复列表', (t) async {
    await t.runAsync(books);
    await mount(t);
    await tap(t, find.byTooltip('搜索作品'));
    await t.enterText(find.byKey(const Key('candidate-search')), '雨中的书房');
    await t.pumpAndSettle();
    expect(find.byType(CandidateBookCover), findsOneWidget);
    await tap(t, find.byTooltip('关闭搜索'));
    await tap(t, find.byKey(const Key('candidate-sort')));
    await tap(t, find.text('按名称').last);
    final list = (await t.runAsync(api.listNovels))!;
    list.sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
    final first =
        t.widget<CandidateBookCover>(find.byType(CandidateBookCover).first);
    expect(first.title, list.first['name']);
    expect((await t.runAsync(api.listNovels))!, hasLength(4));
  });
  testWidgets('真实封面读取、文字封面、进入会话及草稿往返', (t) async {
    await t.runAsync(() => seedBookshelfCandidate(api));
    await mount(t);
    await t.scrollUntilVisible(find.byType(Image).first, 140,
        scrollable: find
            .descendant(
                of: find.byKey(const Key('candidate-shelf-scroll')),
                matching: find.byType(Scrollable))
            .first);
    await settle(t);
    expect(find.byType(Image), findsOneWidget);
    final session = (await t.runAsync(api.listGameSessions))!.single;
    await tap(t, find.byKey(Key('candidate-book-${session.sourceNovelId}')));
    await tap(t, find.byKey(Key('session-${session.id}')));
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.textContaining('灯还亮着'), findsWidgets);
    await t.enterText(find.byKey(const Key('chat-draft')), '回到书架仍保留');
    await t.pageBack();
    await settle(t);
    expect(find.byType(NovelDetailPage), findsOneWidget);
    await tap(t, find.byKey(Key('session-${session.id}')));
    expect(find.byType(ChatPage), findsOneWidget);
    expect(
        t
            .widget<EditableText>(find.descendant(
                of: find.byKey(const Key('chat-draft')),
                matching: find.byType(EditableText)))
            .controller
            .text,
        '回到书架仍保留');
    expect((await t.runAsync(api.listGameSessions))!, hasLength(1));
    await t.pageBack();
    await settle(t);
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });
  testWidgets('没有消息的会话不显示继续故事', (t) async {
    final novel =
        (await t.runAsync(() => api.createNovel(name: '尚未开始', data: {})))!;
    await t.runAsync(() async {
      final card = (await api.createCard({'name': '同行者'}, novelId: novel))['id']
          as String;
      await api.createSessionFromNovel(novel, memberIds: [card]);
    });
    await mount(t);
    expect(find.byKey(const Key('candidate-continue')), findsNothing);
  });
}
