import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/last_activity_store.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/chat/chat_reading_view.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/library/novel_detail_page.dart';
import 'package:muse_app/ui/muse_app.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/writing/writing_workbench_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ApiClient api;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forValidation();
    api = ApiClient.forDatabase(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> settle(WidgetTester t) async {
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await t.pumpAndSettle();
  }

  testWidgets('MuseApp auto-resumes last game session on startup', (t) async {
    final ids = (await t.runAsync(() async {
      final novelId =
          await api.createNovel(name: '暗夜酒馆', data: {'mode': 'single'});
      final card = await api.createCard({'name': '林砚'}, novelId: novelId);
      final cardId = card['id'] as String;
      final session = await api.createSession(
        mode: 'single',
        memberIds: [cardId],
        novelId: novelId,
        name: '雨夜初见',
      );
      await LastActivityStore.save(LastActivity.game(
        sessionId: session.id,
        memberIds: [cardId],
        novelId: novelId,
        novelName: '暗夜酒馆',
      ));
      return (novelId: novelId, sessionId: session.id);
    }))!;

    await t.pumpWidget(MuseApp(legacyHome: true,
      api: api,
      versionHistory: MessageVersionHistory(db),
    ));
    await settle(t);

    expect(find.byType(ChatPage), findsOneWidget);
    // No horizontal Divider between messages in tavern bubble reading stream.
    expect(
      find.descendant(
        of: find.byType(ChatReadingView),
        matching: find.byType(Divider),
      ),
      findsNothing,
    );
    expect(ids.sessionId, isNotEmpty);

    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });

  testWidgets(
      'MuseApp offers the last writing chapter from the conversations tab',
      (t) async {
    await t.runAsync(() async {
      final novelId =
          await api.createNovel(name: '雾港手记', data: {'mode': 'group'});
      await api.createChapter(
        novelId: novelId,
        title: '第一章 码头',
        content: '雾气很重。',
      );
      final ch2 = await api.createChapter(
        novelId: novelId,
        title: '第二章 旧钟',
        content: '钟摆停在三点。',
      );
      await LastActivityStore.save(LastActivity.writing(
        novelId: novelId,
        novelName: '雾港手记',
        chapterId: ch2,
      ));
    });

    await t.pumpWidget(MuseApp(legacyHome: true,
      api: api,
      versionHistory: MessageVersionHistory(db),
    ));
    await settle(t);

    expect(find.byType(WritingWorkbenchPage), findsNothing);
    await t.tap(find.text('上次写到：《雾港手记 · 第二章 旧钟》'));
    await settle(t);
    expect(find.byType(WritingWorkbenchPage), findsOneWidget);
    expect(
      t
          .widget<TextField>(find.byKey(const Key('writing-chapter-title')))
          .controller!
          .text,
      '第二章 旧钟',
    );

    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });

  testWidgets('MuseApp clears stale last activity and lands on conversations',
      (t) async {
    await t.runAsync(() async {
      await LastActivityStore.save(const LastActivity.game(
        sessionId: 'missing-session',
        memberIds: ['missing-card'],
      ));
    });

    await t.pumpWidget(MuseApp(legacyHome: true,
      api: api,
      versionHistory: MessageVersionHistory(db),
    ));
    await settle(t);

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(
        t.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 0);
    final remaining = await t.runAsync(LastActivityStore.load);
    expect(remaining, isNull);
  });

  testWidgets(
      'NovelDetailPage keeps single create-novel-session action and tavern session card',
      (t) async {
    final novelId = (await t.runAsync(() async {
      final id = await api.createNovel(name: '雨夜档案馆', data: {'mode': 'group'});
      final c1 = await api.createCard({'name': '林砚'}, novelId: id);
      final c2 = await api.createCard({'name': '沈青'}, novelId: id);
      await api.createSession(
        mode: 'group',
        memberIds: [c1['id'] as String, c2['id'] as String],
        novelId: id,
        name: '档案室夜谈',
      );
      return id;
    }))!;

    final nav = LibraryNavigation(
      api: api,
      versionHistory: MessageVersionHistory(db),
    );
    await t.pumpWidget(MaterialApp(
      theme: museTheme(),
      home: NovelDetailPage(
        api: api,
        novelId: novelId,
        navigation: nav,
      ),
    ));
    await settle(t);

    expect(find.byKey(const Key('create-novel-session')), findsOneWidget);
    expect(find.byKey(const Key('novel-open-writing')), findsOneWidget);
    expect(find.byKey(const Key('novel-resume-game')), findsOneWidget);
    expect(find.text('档案室夜谈'), findsWidgets);
    expect(find.text('群聊'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
