import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/muse_app.dart';
import 'package:muse_app/ui/library/global_workspace_navigation.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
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
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await t.pumpAndSettle();
  }

  testWidgets(
      'WritingWorkbenchPage loads chapters, creates new chapter in drawer, edits body and switches to Agent tab',
      (t) async {
    final novelId = (await t.runAsync(() async {
      final id = await api.createNovel(name: '雾港手记', data: {'mode': 'group'});
      await api.createChapter(
        novelId: id,
        title: '第一章 雨夜来客',
        content: '雨点敲在铁皮屋顶上。',
      );
      return id;
    }))!;

    final nav = LibraryNavigation(
      api: api,
      versionHistory: MessageVersionHistory(db),
    );
    await t.pumpWidget(MaterialApp(
      theme: museTheme(),
      builder: (context, child) => GlobalWorkspaceScope(
        api: api,
        navigation: nav,
        child: child!,
      ),
      home: WritingWorkbenchPage(
        api: api,
        novelId: novelId,
        novelName: '雾港手记',
      ),
    ));
    await settle(t);

    // Chapter editor loads initial chapter cleanly.
    expect(find.byKey(const Key('writing-chapter-title')), findsOneWidget);
    expect(find.byKey(const Key('writing-chapter-body')), findsOneWidget);
    expect(
      t
          .widget<TextField>(find.byKey(const Key('writing-chapter-title')))
          .controller!
          .text,
      '第一章 雨夜来客',
    );
    expect(
      t
          .widget<TextField>(find.byKey(const Key('writing-chapter-body')))
          .controller!
          .text,
      '雨点敲在铁皮屋顶上。',
    );

    // Open right-side chapter drawer and create chapter 2.
    await t.tap(find.byKey(const Key('writing-chapters-drawer')));
    await settle(t);
    expect(find.text('第一章 雨夜来客'), findsWidgets);
    await t.tap(find.byKey(const Key('writing-drawer-add-chapter')));
    await settle(t);
    await t.enterText(
      find.byKey(const Key('writing-chapter-title-field')),
      '第二章 旧戏票',
    );
    await t.tap(find.byKey(const Key('writing-chapter-create-confirm')));
    await settle(t);

    expect(
      t
          .widget<TextField>(find.byKey(const Key('writing-chapter-title')))
          .controller!
          .text,
      '第二章 旧戏票',
    );
    final chapters = (await t.runAsync(() => api.listChapters(novelId)))!;
    expect(chapters, hasLength(2));

    // Switch to Agent tab and confirm Denova quick writing prompts + floating composer + More tools sheet.
    await t.tap(find.byKey(const Key('writing-tab-agent')));
    await settle(t);
    expect(find.text('快捷创作'), findsOneWidget);
    expect(find.text('下一组细纲'), findsOneWidget);
    expect(find.byKey(const Key('writing-agent-input')), findsOneWidget);
    expect(find.byKey(const Key('writing-agent-more')), findsOneWidget);
    await t.tap(find.byKey(const Key('writing-agent-more')));
    await settle(t);
    expect(find.text('写作助手设置'), findsOneWidget);
    expect(find.text('Agent 权限'), findsOneWidget);
    expect(find.text('叙事风格'), findsOneWidget);
    expect(find.text('写作模型'), findsOneWidget);
    expect(find.byKey(const Key('writing-agent-clear')), findsOneWidget);
    await t.tap(find.byKey(const Key('agent-style-紧凑悬疑')));
    await settle(t);
    Navigator.of(t.element(find.text('写作助手设置'))).pop();
    await settle(t);
    expect(find.text('紧凑悬疑'), findsOneWidget);
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });

  testWidgets(
      'NovelManuscriptController highlights Chinese dialogue in warm gold and formats paragraph indent',
      (t) async {
    expect(
      formatChineseParagraphIndent('第一段正文。\n\n  “你好。”第二段。'),
      '\u3000\u3000第一段正文。\n\n\u3000\u3000“你好。”第二段。',
    );
    final controller =
        NovelManuscriptController(text: '\u3000\u3000窗外下雨。“你终于来了。”她低声说。');
    addTearDown(controller.dispose);
    late TextSpan built;
    await t.pumpWidget(MaterialApp(
      theme: museTheme(),
      home: Builder(builder: (context) {
        built = controller.buildTextSpan(
          context: context,
          style: const TextStyle(color: museText, fontSize: 16),
          withComposing: false,
        );
        return const SizedBox.shrink();
      }),
    ));
    final children = built.children!.cast<TextSpan>();
    expect(children.map((s) => s.text).join(), controller.text);
    final dialogue = children.firstWhere((s) => s.text == '“你终于来了。”');
    expect(dialogue.style?.color, museDialogueGold);
  });

  testWidgets(
      'production tabs enter writing and conversation routes and restore the selected tab',
      (t) async {
    final novelId = (await t.runAsync(() async {
      final id = await api.createNovel(name: '星轨之外', data: {'mode': 'group'});
      await api.createChapter(novelId: id, title: '序章', content: '星光落进船舱。');
      final card = await api.createCard({'name': '林砚'}, novelId: id);
      await api.createSession(
        mode: 'single',
        memberIds: [card['id'] as String],
        novelId: id,
        name: '星轨主线',
      );
      return id;
    }))!;
    await t.pumpWidget(
        MuseApp(legacyHome: true, api: api, versionHistory: MessageVersionHistory(db)));
    await settle(t);

    await t.tap(find.widgetWithText(NavigationDestination, '作品'));
    await settle(t);
    await t.tap(find.byKey(Key('novel-$novelId')));
    await settle(t);
    await t.tap(find.byKey(const Key('novel-open-writing')));
    await settle(t);
    expect(find.byType(WritingWorkbenchPage), findsOneWidget);
    expect(find.byKey(const Key('writing-chapter-body')), findsOneWidget);

    expect(find.byType(NavigationBar), findsNothing);
    await t.pageBack();
    await settle(t);
    await t.pageBack();
    await settle(t);
    await t.tap(find.widgetWithText(NavigationDestination, '对话'));
    await settle(t);
    await t.tap(find.text('星轨主线'));
    await settle(t);
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.text('进入写作台'), findsNothing);
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });
}
