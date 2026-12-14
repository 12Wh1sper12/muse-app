import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/writing_workbench.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/writing_agent.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/writing/writing_conflict_compare_page.dart';
import 'package:muse_app/ui/writing/writing_editor_bars.dart';
import 'package:muse_app/ui/writing/writing_proposal_review.dart';
import 'package:muse_app/ui/writing/writing_workbench_page.dart';

const _bodyKey = Key('writing-chapter-body');
const _titleKey = Key('writing-chapter-title');
const _directoryKey = Key('writing-chapters-drawer');
const _accessoryKey = Key('writing-keyboard-accessory');
const _conflictKey = Key('writing-conflict-page');
const _agentTabKey = Key('writing-tab-agent');

const _title = '第一章';
const _sessionId = 'phase-d-session';
const _requestId = 'phase-d-request';

void main() {
  late AppDatabase db;
  late ApiClient api;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'default_model': 'mock:stub'});
    db = AppDatabase.forValidation();
    api = ApiClient.forDatabase(db);
  });

  tearDown(() => db.close());

  Future<({String novel, String chapter})> seed(String content) async {
    final novel = await api.createNovel(name: '雾港手记', data: {});
    final chapter = await api.createChapter(
      novelId: novel,
      title: _title,
      content: content,
    );
    return (novel: novel, chapter: chapter);
  }

  Future<String> seedProposal({
    required String novel,
    required String chapter,
    required String proposed,
  }) async {
    final session = await api.createWritingAgentSession(
      novelId: novel,
      operationId: _sessionId,
    );
    final saved = await api.saveWritingAgentDraft(
      novelId: novel,
      sessionId: session.id,
      expectedVersion: session.version,
      name: session.name,
      taskDraft: '改写正文',
      selection: WritingAgentSelection(chapterIds: [chapter]),
    );
    await api.prepareWritingAgentRequest(
      novelId: novel,
      sessionId: session.id,
      requestId: _requestId,
      expectedVersion: saved.version,
      model: 'fixture',
    );
    await api.startWritingAgentRequest(novel, session.id, _requestId);
    await api.finishWritingAgentRequest(
      novel,
      session.id,
      _requestId,
      outcome: 'completed',
      response: jsonEncode({
        'suggestion': '调整叙述',
        'proposals': [
          {
            'kind': 'chapter_replace',
            'targetId': chapter,
            'expectedRevision': 0,
            'summary': '更新整章',
            'content': proposed,
          },
        ],
      }),
    );
    final proposals = await api.listWritingAgentProposals(novel, session.id);
    return proposals.single['id'] as String;
  }

  Future<void> mount(
    WidgetTester tester, {
    required String novel,
    required String chapter,
    int initialTab = 0,
    bool reduceMotion = false,
  }) async {
    await _mountPage(
      tester,
      WritingWorkbenchPage(
        api: api,
        novelId: novel,
        initialChapterId: chapter,
        initialTab: initialTab,
      ),
      reduceMotion: reduceMotion,
    );
  }

  test('proposal offsets trim shared text and keep deletions and Unicode safe',
      () {
    expect(computeProposalHighlightRange('正文', '正文'), isNull);
    expect(computeProposalHighlightRange('正文', ''), isNull);
    expect(
      computeProposalHighlightRange('开篇\n旧段\n尾声', '开篇\n新稿\n尾声'),
      const TextRange(start: 3, end: 5),
    );
    expect(
      computeProposalHighlightRange('删掉本段\n尾声', '本段\n尾声'),
      const TextRange(start: 0, end: 2),
    );
    expect(
      computeProposalHighlightRange('首段\n尾声\n删除', '首段\n尾声'),
      const TextRange(start: 3, end: 5),
    );
    expect(
      computeProposalHighlightRange('夜🙂深', '夜🙃深'),
      const TextRange(start: 1, end: 3),
    );
  });

  testWidgets('title opens the directory and the manuscript keeps composing and highlight ranges',
      (tester) async {
    const content = '雨。“请进。”';
    final work = await seed(content);
    await mount(tester, novel: work.novel, chapter: work.chapter);

    final bodyFinder = find.byKey(_bodyKey);
    final field = tester.widget<TextField>(bodyFinder);
    final controller = field.controller! as NovelManuscriptController;
    final original = controller.buildTextSpan(
      context: tester.element(bodyFinder),
      style: field.style,
      withComposing: false,
    );
    expect(original.toPlainText(), content);

    controller.value = controller.value.copyWith(
      composing: const TextRange(start: 2, end: 4),
    );
    controller.setInkHighlight(const TextRange(start: 3, end: 6), 0.5);
    final composed = controller.buildTextSpan(
      context: tester.element(bodyFinder),
      style: field.style,
      withComposing: true,
    );
    expect(composed.toPlainText(), content);
    final slices = composed.children!.whereType<TextSpan>().toList();
    final overlap = slices.singleWhere((span) => span.text == '请');
    expect(overlap.style?.decoration, TextDecoration.underline);
    expect(
      slices
          .where((span) => span.style?.backgroundColor != null)
          .map((span) => span.text)
          .join(),
      content.substring(3, 6),
    );
    controller.value = controller.value.copyWith(composing: TextRange.empty);
    controller.setInkHighlight(null, 0);

    final title = find.byKey(_directoryKey);
    expect(find.descendant(of: title, matching: find.text(_title)), findsOneWidget);
    await tester.tap(title);
    await tester.pumpAndSettle();

    expect(find.text('雾港手记'), findsOneWidget);
    final row = find.byKey(Key('writing-chapter-item-${work.chapter}'));
    expect(find.descendant(of: row, matching: find.text('7 字')), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('keyboard accessory follows focus and wraps Chinese quotes',
      (tester) async {
    final work = await seed('雨夜来客');
    await mount(tester, novel: work.novel, chapter: work.chapter);
    final body = find.byKey(_bodyKey);
    final accessory = find.byKey(_accessoryKey);
    expect(accessory, findsNothing);

    await tester.showKeyboard(body);
    await tester.pump();
    expect(accessory, findsOneWidget);
    final quotes = find.descendant(
      of: accessory,
      matching: find.widgetWithText(TextButton, '“”'),
    );
    final field = tester.widget<TextField>(body);
    final controller = field.controller!;
    controller.selection = const TextSelection.collapsed(offset: 1);
    await tester.tap(quotes);
    await tester.pump();
    expect(controller.text, '雨“”夜来客');
    expect(controller.selection, const TextSelection.collapsed(offset: 2));
    expect(field.focusNode?.hasFocus, isTrue);

    controller.selection = const TextSelection(baseOffset: 5, extentOffset: 3);
    await tester.tap(quotes);
    await tester.pump();
    expect(controller.text, '雨“”“夜来”客');
    expect(controller.selection, const TextSelection.collapsed(offset: 7));

    await tester.tap(find.byTooltip('收起键盘'));
    await tester.pump();
    expect(field.focusNode?.hasFocus, isFalse);
    expect(accessory, findsNothing);

    await tester.showKeyboard(body);
    await tester.pump();
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    expect(field.focusNode?.hasFocus, isFalse);
    expect(body, findsOneWidget);

    await tester.tap(find.byTooltip('写作操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('展开标点'));
    await tester.pumpAndSettle();
    expect(accessory, findsOneWidget);
    expect(find.byKey(const Key('writing-format-indent')), findsOneWidget);
    await tester.tap(find.byTooltip('写作操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收起标点'));
    await tester.pumpAndSettle();
    expect(accessory, findsNothing);
    await tester.tap(find.byTooltip('保存正文'));
    await tester.pumpAndSettle();
    await _unmount(tester);
  });

  testWidgets('changing only IME insets docks the accessory without page builds',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    final work = await seed('雨夜来客');
    await mount(tester, novel: work.novel, chapter: work.chapter);

    var workbenchBuilds = 0;
    final original = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      original?.call(element, builtOnce);
      if (element.widget is WritingWorkbenchPage) workbenchBuilds++;
    };
    try {
      final strip = find.byKey(_accessoryKey);
      for (final bottom in [60.0, 180.0, 280.0, 160.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pump();
        if (bottom > 0) {
          expect(strip, findsOneWidget);
          expect(tester.getBottomLeft(strip).dy, closeTo(740 - bottom, 1));
        } else {
          expect(strip, findsNothing);
        }
        expect(tester.takeException(), isNull);
      }
      await tester.showKeyboard(find.byKey(_bodyKey));
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pump();
      expect(find.byKey(const Key('writing-chapter-title')), findsNothing);
      expect(find.byKey(_directoryKey), findsOneWidget);
      expect(strip, findsOneWidget);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump();
      expect(find.byKey(const Key('writing-chapter-title')), findsOneWidget);
      expect(workbenchBuilds, 0);
    } finally {
      debugOnRebuildDirtyWidget = original;
    }
    await _unmount(tester);
  });

  for (final copy in [false, true]) {
    testWidgets('full-screen conflict comparison resolves copy=$copy',
        (tester) async {
      final work = await seed('初稿');
      await mount(tester, novel: work.novel, chapter: work.chapter);
      await api.saveChapter(
        id: work.chapter,
        expectedRevision: 0,
        content: '其他入口的正文',
      );
      final body = find.byKey(_bodyKey);
      await tester.enterText(body, '界面中的草稿');
      await tester.tap(find.byTooltip('保存正文'));
      await tester.pumpAndSettle();

      expect(find.text('处理冲突'), findsOneWidget);
      expect(tester.widget<TextField>(body).readOnly, isTrue);
      expect(tester.widget<TextField>(find.byKey(_titleKey)).readOnly, isTrue);
      await tester.tap(find.text('处理冲突'));
      await tester.pumpAndSettle();
      expect(find.byKey(_conflictKey), findsOneWidget);
      expect(find.byType(WritingConflictComparePage), findsOneWidget);
      expect(find.text('最新正文 · 修订 1'), findsOneWidget);
      expect(find.text('当前草稿'), findsOneWidget);
      final remote = find.widgetWithText(SelectableText, '其他入口的正文');
      final draft = find.widgetWithText(SelectableText, '界面中的草稿');
      expect(remote, findsOneWidget);
      expect(draft, findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(body).readOnly, isTrue);
      await tester.tap(find.text('处理冲突'));
      await tester.pumpAndSettle();
      final action = copy
          ? find.widgetWithText(TextButton, '另存为新章节')
          : find.widgetWithText(FilledButton, '以当前草稿覆盖最新修订');
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.byKey(_conflictKey), findsNothing);
      expect(tester.widget<TextField>(body).readOnly, isFalse);
      expect(tester.widget<TextField>(body).controller?.text, '界面中的草稿');

      final chapters = await api.listChapters(work.novel);
      expect(chapters, hasLength(copy ? 2 : 1));
      expect(chapters.first['content'], copy ? '其他入口的正文' : '界面中的草稿');
      expect(chapters.last['content'], '界面中的草稿');
      if (!copy) expect(chapters.single['revision'], 2);
      await _unmount(tester);
    });
  }

  testWidgets('unreadable conflict target still offers a copy of the whole draft',
      (tester) async {
    bool? result;
    await _mountPage(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              result = await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => const WritingConflictComparePage(
                    chapterTitle: _title,
                    remote: null,
                    draftContent: '第一段\n第二段',
                  ),
                ),
              );
            },
            child: const Text('打开对照'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开对照'));
    await tester.pumpAndSettle();
    expect(find.text('当前章节读取失败'), findsOneWidget);
    expect(find.text('以当前草稿覆盖最新修订'), findsNothing);
    expect(find.widgetWithText(SelectableText, '第一段\n第二段'), findsOneWidget);
    await tester.tap(find.text('另存为新章节'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
    await _unmount(tester);
  });

  testWidgets('retrying a confirmed apply returns the original highlight range',
      (tester) async {
    const before = '首段\n旧稿\n结尾';
    const proposed = '首段\n新稿\n结尾';
    final work = await seed(before);
    final proposalId = await seedProposal(
      novel: work.novel,
      chapter: work.chapter,
      proposed: proposed,
    );
    var refreshes = 0;
    WritingProposalAppliedHighlight? result;
    await _mountPage(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              result = await Navigator.of(context).push(
                MaterialPageRoute<WritingProposalAppliedHighlight>(
                  builder: (_) => WritingProposalReview.controlled(
                    controller: WritingProposalReviewController(
                      api: api,
                      novelId: work.novel,
                      sessionId: _sessionId,
                      proposalId: proposalId,
                      onApplied: () async {
                        if (++refreshes == 1) throw StateError('读取失败');
                      },
                    ),
                  ),
                ),
              );
            },
            child: const Text('打开提案'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开提案'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用到《$_title》'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(find.byType(WritingProposalReview), findsOneWidget);
    await tester.tap(find.text('重新读取'));
    await tester.pumpAndSettle();
    final range = computeProposalHighlightRange(before, proposed)!;
    expect(result?.chapterId, work.chapter);
    expect(result?.start, range.start);
    expect(result?.end, range.end);
    expect((await api.getWritingChapter(work.novel, work.chapter))['revision'], 1);
    expect(refreshes, 2);
    await _unmount(tester);
  });

  for (final reduceMotion in [false, true]) {
    testWidgets('proposal lands on its paragraph with reduced motion=$reduceMotion',
        (tester) async {
      final lines = List.generate(38, (i) => '段落 ${i + 1} 风吹过窗前。');
      const target = '雾从石阶漫上来。';
      final previous = lines.join('\n');
      final oldParagraph = lines[23];
      lines[23] = target;
      final proposed = lines.join('\n');
      final work = await seed(previous);
      await seedProposal(
        novel: work.novel,
        chapter: work.chapter,
        proposed: proposed,
      );
      await mount(
        tester,
        novel: work.novel,
        chapter: work.chapter,
        initialTab: 1,
        reduceMotion: reduceMotion,
      );
      final field = tester.widget<TextField>(
        find.byKey(_bodyKey, skipOffstage: false),
      );
      final controller = field.controller! as NovelManuscriptController;
      final scroll = field.scrollController!;
      expect(scroll.offset, 0);

      final open = find.text('查看整章改动');
      await _revealInList(tester, open, find.byType(WritingWorkbenchPage));
      await tester.tap(open);
      await tester.pumpAndSettle();
      final review = find.byType(WritingProposalReview);
      expect(review, findsOneWidget);
      expect(find.text('未修改段落'), findsWidgets);
      final changed = find.widgetWithText(SelectableText, target);
      await _revealInList(tester, changed, review);
      expect(find.text(oldParagraph), findsOneWidget);
      expect(find.text('原文'), findsOneWidget);
      expect(find.text('新稿'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '应用到《$_title》'));
      final editor = find.byKey(_agentTabKey, skipOffstage: false);
      for (var frame = 0; frame < 15 && editor.evaluate().isEmpty; frame++) {
        await tester.pump();
      }
      await tester.pump();
      expect(editor, findsOneWidget);
      expect(controller.text, proposed);
      if (reduceMotion) {
        expect(scroll.offset, greaterThan(0));
        expect(controller.inkHighlightRange, isNull);
        expect(controller.inkHighlightOpacity, 0);
      } else {
        await tester.pump(const Duration(milliseconds: 100));
        expect(scroll.offset, greaterThan(0));
        expect(
          controller.inkHighlightRange,
          computeProposalHighlightRange(previous, proposed),
        );
      }
      await tester.pumpAndSettle();
      expect(controller.inkHighlightRange, isNull);
      expect(review, findsNothing);
      expect(find.byKey(_bodyKey), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
      await _unmount(tester);
    });
  }

  testWidgets('save confirmation shows the saved revision and leaves no running animation',
      (tester) async {
    final work = await seed('初稿');
    await mount(tester, novel: work.novel, chapter: work.chapter);
    expect(find.text('2 字'), findsOneWidget);
    await tester.enterText(find.byKey(_bodyKey), '保存后的正文');
    await tester.tap(find.byTooltip('保存正文'));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('已保存 r1'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
    await _unmount(tester);
  });
}

Future<void> _mountPage(
  WidgetTester tester,
  Widget home, {
  bool reduceMotion = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: museTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: reduceMotion,
        ),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _revealInList(
  WidgetTester tester,
  Finder target,
  Finder page,
) async {
  if (target.evaluate().isEmpty) {
    final list = find.descendant(of: page, matching: find.byType(ListView)).first;
    final scrollable = find.descendant(
      of: list,
      matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(target, 240, scrollable: scrollable);
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}
