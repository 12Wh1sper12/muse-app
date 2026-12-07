import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/writing_agent.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/writing/writing_workbench_page.dart';

void main() {
  late AppDatabase db;
  late ApiClient api;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'default_model': 'mock:stub'});
    db = AppDatabase.forValidation();
    api = ApiClient.forDatabase(db);
  });
  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pumpAndSettle();
    }
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(finder, 180,
          scrollable: find.byType(Scrollable).last);
    }
    await Scrollable.ensureVisible(tester.element(finder), alignment: .4);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await settle(tester);
  }

  testWidgets('native selection freezes an excerpt into its own request',
      (tester) async {
    final work = (await tester.runAsync(() async {
      final novel = await api.createNovel(name: '纸上夜行', data: {});
      final chapter = await api.createChapter(
          novelId: novel, title: '第一章', content: '窗外远去的灯光');
      return (novel, chapter);
    }))!;
    await tester.pumpWidget(MaterialApp(
        theme: museTheme(),
        home: WritingWorkbenchPage(
            api: api, novelId: work.$1, initialChapterId: work.$2)));
    await settle(tester);
    final body = find.byKey(const Key('writing-chapter-body'));
    await tester.showKeyboard(body);
    final input =
        find.descendant(of: body, matching: find.byType(EditableText));
    tester.widget<EditableText>(input).controller.selection =
        const TextSelection(baseOffset: 0, extentOffset: 2);
    tester.state<EditableTextState>(input).showToolbar();
    await tester.pumpAndSettle();
    await tap(tester, find.text('请助手修改所选片段'));
    expect(find.text('原文摘录'), findsOneWidget);
    expect(find.text('窗外'), findsOneWidget);
    await tester.enterText(
        find.byKey(const Key('writing-agent-input')), '让这句更自然');
    await tap(tester, find.byKey(const Key('writing-agent-send')));
    List<Map<String, dynamic>> requests = const [];
    for (var attempt = 0; attempt < 20 && requests.isEmpty; attempt++) {
      requests = (await tester.runAsync(() async {
        final session = (await api.listWritingAgentSessions(work.$1)).single;
        return api.listWritingAgentRequests(work.$1, session.id);
      }))!;
      await settle(tester);
    }
    expect(requests, hasLength(1),
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((text) => text.data)
            .whereType<String>()
            .join(' | '));
    final snapshot = jsonDecode(requests.single['snapshot'] as String) as Map;
    expect(snapshot['excerpt'],
        {'chapterId': work.$2, 'revision': 0, 'text': '窗外'});
    expect(
        (await tester.runAsync(
            () => api.getWritingChapter(work.$1, work.$2)))!['content'],
        '窗外远去的灯光');
    for (var tick = 0;
        tick < 100 && find.byTooltip('停止生成').evaluate().isNotEmpty;
        tick++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(find.byTooltip('停止生成'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 25));
  });

  testWidgets('whole chapter review applies the frozen proposal revision',
      (tester) async {
    final work = (await tester.runAsync(() async {
      final novel = await api.createNovel(name: '纸上夜行', data: {});
      final chapter = await api.createChapter(
          novelId: novel, title: '第一章', content: '旧正文。');
      final session = await api.createWritingAgentSession(
          novelId: novel, operationId: 'review-session');
      final saved = await api.saveWritingAgentDraft(
          novelId: novel,
          sessionId: session.id,
          expectedVersion: session.version,
          name: session.name,
          taskDraft: '改写',
          selection: WritingAgentSelection(chapterIds: [chapter]));
      await api.prepareWritingAgentRequest(
          novelId: novel,
          sessionId: session.id,
          requestId: 'review-request',
          expectedVersion: saved.version,
          model: 'fixture');
      await api.startWritingAgentRequest(novel, session.id, 'review-request');
      await api.finishWritingAgentRequest(novel, session.id, 'review-request',
          outcome: 'completed',
          response: jsonEncode({
            'suggestion': '调整叙述',
            'proposals': [
              {
                'kind': 'chapter_replace',
                'targetId': chapter,
                'expectedRevision': 0,
                'summary': '更新整章',
                'content': '新正文。',
              }
            ]
          }));
      return (novel, chapter);
    }))!;
    await tester.pumpWidget(MaterialApp(
        theme: museTheme(),
        home: WritingWorkbenchPage(
            api: api,
            novelId: work.$1,
            initialChapterId: work.$2,
            initialTab: 1)));
    await settle(tester);
    await tap(tester, find.text('查看整章改动'));
    expect(find.text('原文'), findsOneWidget);
    expect(find.text('旧正文。'), findsOneWidget);
    expect(find.text('新稿'), findsOneWidget);
    expect(find.text('新正文。'), findsOneWidget);
    await tap(tester, find.text('应用到《第一章》'));
    final chapter =
        (await tester.runAsync(() => api.getWritingChapter(work.$1, work.$2)))!;
    expect(chapter['revision'], 1);
    expect(chapter['content'], '新正文。');
    expect(tester.takeException(), isNull);
  });
}
