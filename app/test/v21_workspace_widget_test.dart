import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/theme_preferences.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/ui/characters/character_detail_page.dart';
import 'package:muse_app/ui/characters/character_import_page.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/muse_app.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/narrative/narrative_text.dart';

void main() {
  late AppDatabase db;
  late ApiClient api;

  late Directory root;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forValidation();
    root = await Directory.systemTemp.createTemp('muse-v21-cards-');
    api = ApiClient.forDatabase(db, cardArtStore: CardArtStore(root.path));
  });

  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 45));
    }
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(target, 170,
          scrollable: find.byType(Scrollable).last);
    }
    await tester.ensureVisible(target.first);
    await tester.tap(target.first);
    await settle(tester);
  }

  testWidgets(
      'tabs preserve source filters and return from the selected session',
      (tester) async {
    final ids = (await tester.runAsync(() async {
      final novel = await api.createNovel(name: '纸灯', data: {});
      final card = (await api.createCard({'name': '林砚'}))['id'] as String;
      final standalone = await api.createSession(
          mode: 'single', memberIds: [card], name: '独立一号');
      final work = await api.createSession(
          mode: 'single', memberIds: [card], novelId: novel, name: '纸灯存档');
      return (standalone.id, work.id);
    }))!;
    await tester.pumpWidget(
        MuseApp(api: api, versionHistory: MessageVersionHistory(db)));
    await settle(tester);
    Finder entry(String id) => find.byKey(ValueKey('workspace-session-$id'));
    await tap(tester, find.text('作品存档'));
    expect(entry(ids.$1), findsNothing);
    expect(entry(ids.$2), findsOneWidget);
    await tap(tester, find.widgetWithText(NavigationDestination, '资料库'));
    await tap(tester, find.widgetWithText(NavigationDestination, '对话'));
    expect(entry(ids.$1), findsNothing);
    await tap(tester, entry(ids.$2));
    expect(find.byType(ChatPage), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    await tap(tester, find.byType(BackButton));
    expect(entry(ids.$2), findsOneWidget);
    expect(entry(ids.$1), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('heavy card starts a preview and theme switching keeps the draft',
      (tester) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final card = (await tester.runAsync(() => api.createCard({
          'name': '纸灯守夜人',
          'description': '',
          'first_mes': '“第一盏灯亮了。”',
          'alternate_greetings': ['“第二盏灯亮了。”'],
          'character_book': {
            'entries': [
              {'name': '守夜的规矩', 'content': '安静。'}
            ]
          },
        })))!;
    await tester.pumpWidget(
        MuseApp(api: api, versionHistory: MessageVersionHistory(db)));
    await settle(tester);
    await tap(tester, find.widgetWithText(NavigationDestination, '资料库'));
    await tap(tester, find.byKey(ValueKey('character-${card['id']}')));
    expect(find.byType(CharacterDetailPage), findsOneWidget);
    expect(find.text('内嵌世界书'), findsOneWidget);
    expect(find.textContaining('守夜的规矩'), findsOneWidget);
    expect(find.text('开场白导读'), findsOneWidget);
    await tap(tester, find.byKey(const Key('start-character-chat')));
    final page = find.byType(ChatPage);
    expect(page, findsOneWidget);
    expect(await tester.runAsync(api.listGameSessions), isEmpty);
    final draft = find.byKey(const Key('chat-draft'));
    await tester.enterText(draft, '保留这段草稿');
    await tap(tester, find.byTooltip('对话菜单'));
    await tap(tester, find.text('阅读外观'));
    await tap(tester, find.text('夜读墨色'));
    await tap(tester, find.text('晨雾稿纸').last);
    expect(await KeyStoreTheme.readMode(), ThemeModePreference.light);
    final colors = Theme.of(tester.element(find.text('保存阅读设置'))).colorScheme;
    expect(colors.brightness, Brightness.light);
    await tap(tester, find.byKey(const Key('reading-cancel')));
    expect(tester.widget<TextField>(draft).controller!.text, '保留这段草稿');
    final paragraph =
        tester.widget<NarrativeText>(find.byType(NarrativeText).first);
    expect(paragraph.style.dialogueColor, museLightDialogue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'both speakers share a reading axis and the author tools stay private',
      (tester) async {
    final id = (await tester.runAsync(() async {
      final card = (await api.createCard({'name': '林砚'}))['id'] as String;
      final session = await api.createSession(
          mode: 'single', memberIds: [card], name: '雨夜档案');
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'v21-user',
          sessionId: session.id,
          role: 'user',
          content: const Value('“有人吗？”')));
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'v21-ai',
          sessionId: session.id,
          role: 'assistant',
          characterId: Value(card),
          content: const Value('“我在这里。”')));
      return session.id;
    }))!;
    await tester.pumpWidget(
        MuseApp(api: api, versionHistory: MessageVersionHistory(db)));
    await settle(tester);
    await tap(tester, find.byKey(ValueKey('workspace-session-$id')));
    final user = find.byKey(const Key('chat-prose-v21-user'));
    final reply = find.byKey(const Key('chat-prose-v21-ai'));
    final userText =
        find.descendant(of: user, matching: find.byType(NarrativeText)).first;
    final replyText =
        find.descendant(of: reply, matching: find.byType(NarrativeText)).first;
    expect(tester.getTopLeft(user).dx, tester.getTopLeft(reply).dx);
    expect(tester.getTopRight(user).dx, tester.getTopRight(reply).dx);
    expect(tester.getTopLeft(userText).dx - tester.getTopLeft(replyText).dx,
        closeTo(14, 1));
    expect(tester.widget<NarrativeText>(userText).style.dialogueColor,
        museDialogueGold);
    expect(tester.widget<NarrativeText>(replyText).style.dialogueColor,
        museDialogueGold);
    expect(find.text('#1'), findsNothing);
    expect(find.text('怀疑台账'), findsNothing);
    await tap(tester, find.byKey(const Key('message-menu-v21-user')));
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('从此分叉故事线'), findsNothing);
    expect(find.text('回档至此'), findsNothing);
    await tester.binding.handlePopRoute();
    await settle(tester);
    await tap(tester, find.byTooltip('对话菜单'));
    await tap(tester, find.text('作者后台'));
    await tap(tester, find.text('全知编剧台与剧情'));
    expect(find.text('全知编剧台'), findsOneWidget);
    expect(find.text('怀疑台账'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('URL import reaches the same preview before any write',
      (tester) async {
    Uri? fetched;
    await tester.pumpWidget(MaterialApp(
        theme: museTheme(),
        home: CharacterImportPage(
          api: api,
          readLink: (url) async {
            fetched = url;
            return (
              bytes: utf8.encode(jsonEncode({
                'spec': 'chara_card_v2',
                'spec_version': '2.0',
                'data': {'name': '远端预览角色', 'first_mes': '窗外传来脚步声。'},
              })),
              name: 'remote.json'
            );
          },
        )));
    await tester.enterText(find.byKey(const Key('character-import-url')),
        'https://example.invalid/shared/remote.json');
    await tap(tester, find.text('读取链接并预览'));
    expect(fetched?.host, 'example.invalid');
    expect(find.text('导入预览'), findsOneWidget);
    expect(find.text('远端预览角色'), findsOneWidget);
    expect(await tester.runAsync(api.listGameCards), isEmpty);
    final confirm = find.byKey(const Key('confirm-character-import'));
    await tester.scrollUntilVisible(confirm, 160,
        scrollable: find.byType(Scrollable).last);
    final button = tester.widget<FilledButton>(confirm);
    expect(button.onPressed, isNotNull);
    // The import route preview is read-only. Existing import tests exercise
    // the same confirmation operation with real file archives and receipts.
  });
}
