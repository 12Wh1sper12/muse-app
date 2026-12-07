import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/business.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/writing_agent.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/writing/writing_proposal_review.dart';
import 'package:muse_app/ui/writing/writing_workbench_page.dart';

class _ChapterReadFault extends QueryInterceptor {
  bool enabled = false;
  String? countedProposal;
  int proposalIdentityReads = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String statement, List<Object?> args) async {
    if (enabled && statement.contains('manuscript_chapters')) {
      throw StateError('chapter read failed');
    }
    if (countedProposal != null &&
        statement.contains('writing_agent_proposals') &&
        args.contains(countedProposal)) {
      proposalIdentityReads++;
    }
    return executor.runSelect(statement, args);
  }
}

class _HeldModel extends LLMModel {
  _HeldModel() : super(id: 'fixture', label: 'fixture');

  final entered = Completer<void>();
  final release = Completer<void>();
  int calls = 0;

  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
          {LLMParams params = const LLMParams()}) =>
      const Stream.empty();

  @override
  Future<StreamResult> streamWithResult(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
    void Function(String)? onToken,
    List<ToolDefinition>? tools,
    ToolChoiceConfig? toolChoice,
    CancelToken? cancelToken,
  }) async {
    calls++;
    entered.complete();
    await release.future;
    return const StreamResult(content: '{"suggestion":"建议","proposals":[]}');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sessionId = 'phase-one-assistant';
  const requestId = 'phase-one-request';
  late _ChapterReadFault readFault;
  late AppDatabase db;
  late ApiClient api;
  late String novel, chapter;
  late WritingWorkbenchController workbench;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({'default_model': 'mock:stub'});
    readFault = _ChapterReadFault();
    db = AppDatabase.forTesting(
        NativeDatabase.memory().interceptWith(readFault));
    api = ApiClient.forDatabase(db);
    novel = await api.createNovel(name: '作品', data: {});
    chapter = await api.createChapter(
        novelId: novel, title: '第一章', content: '原 文\n🙂');
    await api.createWritingAgentSession(novelId: novel, operationId: sessionId);
    workbench = WritingWorkbenchController(api: api, novelId: novel);
  });

  tearDown(() async {
    workbench.dispose();
    await db.close();
  });

  Future<String> seedWorldbooks() async {
    final other = await api.createNovel(name: '其他作品', data: {});
    await api.saveWorldbook(name: '全局世界书');
    await api.saveWorldbook(name: '其他作品世界书', novelId: other);
    return api.saveWorldbook(name: '作品私有世界书', novelId: novel);
  }

  Future<void> prepare({
    String task = '润色开头',
    WritingAgentSelection? selection,
    bool allowDraft = true,
    Map<String, dynamic>? excerpt,
  }) async {
    final session = await api.getWritingAgentSession(novel, sessionId);
    final saved = await api.saveWritingAgentDraft(
      novelId: novel, sessionId: sessionId, expectedVersion: session.version,
      name: session.name, taskDraft: task,
      selection: selection ?? WritingAgentSelection(chapterIds: [chapter]),
    );
    await api.prepareWritingAgentRequest(
      novelId: novel, sessionId: sessionId, requestId: requestId,
      expectedVersion: saved.version, model: 'fixture', allowDraft: allowDraft,
      excerpt: excerpt,
    );
    await api.startWritingAgentRequest(novel, sessionId, requestId);
  }

  Future<String> seedProposal() async {
    await prepare();
    await api.finishWritingAgentRequest(novel, sessionId, requestId,
      outcome: 'completed',
      response: jsonEncode({
        'suggestion': '调整叙述',
        'proposals': [
          {
            'kind': 'chapter_replace',
            'targetId': chapter,
            'expectedRevision': 0,
            'summary': '更新整章',
            'content': '新正文',
          }
        ],
      }),
    );
    return (await api.listWritingAgentProposals(novel, sessionId))
        .single['id'] as String;
  }

  Future<WritingProposalReviewController> makeReview({
    Future<WritingFlushOutcome> Function()? flush,
    Future<void> Function()? onApplied,
  }) async {
    final controller = WritingProposalReviewController(
      api: api, novelId: novel, sessionId: sessionId, proposalId: await seedProposal(),
      flushActiveTarget: flush, onApplied: onApplied,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  Future<void> externalEdit() =>
      api.saveChapter(id: chapter, expectedRevision: 0, content: '其他入口的正文');

  test('reference choices stay within the novel and private choices save', () async {
    final privateId = await seedWorldbooks();
    final choices = await workbench.loadReferenceChoices();
    expect(choices.chapters.single.id, chapter);
    expect(choices.chapters.single.wordCount, 3);
    expect(choices.worldbooks.map((book) => book.id), [privateId]);
    await workbench.ensureAgentSession();
    workbench.setReferenceSelection(
        WritingAgentSelection(worldbookIds: [privateId]));
    expect(await workbench.agent!.flush(), isTrue);
    final saved = await api.getWritingAgentSession(novel, sessionId);
    expect(saved.selection.worldbookIds, [privateId]);
  });

  test('flush reports body outcomes while the legacy result means durable', () async {
    final writer = WritingController(api: api, novelId: novel, chapterId: chapter);
    addTearDown(writer.dispose);
    expect(await writer.flushDetailed(), WritingFlushOutcome.notLoaded);
    expect(await writer.flush(), isTrue);
    await writer.load();
    writer.edit('第一章', '提交的正文');
    expect(await writer.flushDetailed(), WritingFlushOutcome.committed);
    expect(writer.revision, 1);
    await db.customStatement(
        "CREATE TRIGGER fail_body BEFORE UPDATE ON manuscript_chapters "
        "BEGIN SELECT RAISE(ABORT, 'body failure'); END");
    writer.edit('第一章', '只保存草稿');
    expect(await writer.flushDetailed(), WritingFlushOutcome.draftOnlyBodyFailed);
    expect(await writer.flush(), isTrue);
    expect((await api.getWritingChapter(novel, chapter))['content'], '提交的正文');
    await db.customStatement('DROP TRIGGER fail_body');
    await api.saveChapter(id: chapter, expectedRevision: 1, content: '竞争正文');
    expect(await writer.flushDetailed(), WritingFlushOutcome.draftOnlyConflict);
    expect(await writer.flush(), isTrue);
    expect(writer.persisted?.content, '只保存草稿');
  });

  test('an undurable draft is distinguished from a failed body write', () async {
    await workbench.loadInitial();
    await db.customStatement(
        "CREATE TRIGGER fail_draft BEFORE INSERT ON writing_drafts "
        "BEGIN SELECT RAISE(ABORT, 'draft failure'); END");
    final writer = workbench.writer!;
    writer.edit('第一章', '未落盘草稿');
    expect(await writer.flushDetailed(), WritingFlushOutcome.draftUnsaved);
    expect(await writer.flush(), isFalse);
    await db.customStatement('DROP TRIGGER fail_draft');
    expect(await writer.flushDetailed(), WritingFlushOutcome.committed);
  });

  test('send stops before freezing a conflicted editor', () async {
    await workbench.loadInitial();
    await workbench.ensureAgentSession();
    await externalEdit();
    workbench.writer!.edit('第一章', '本地草稿');
    expect(await workbench.sendToAgent(task: '润色开头'),
        '当前章节存在修订冲突，请先对照处理后再发送给助手。');
    expect(await api.listWritingAgentRequests(novel, sessionId), isEmpty);
    expect(workbench.writer!.persisted?.content, '本地草稿');
  });

  test('send rejects an excerpt when its text matches but its revision does not',
      () async {
    await workbench.loadInitial();
    await workbench.ensureAgentSession();
    workbench.writer!.edit('第一章', '原 文还在');
    expect(
      await workbench.sendToAgent(
        task: '润色开头',
        excerpt: '原 文',
        excerptChapterId: chapter,
        excerptRevision: 0,
      ),
      '所选片段已变化，请回正文重新选段。',
    );
    expect(workbench.writer?.revision, 1);
    expect(await api.listWritingAgentRequests(novel, sessionId), isEmpty);
  });

  test('authoritative proposal loads the frozen original and applies once', () async {
    var refreshes = 0;
    final review = await makeReview(onApplied: () async { refreshes++; });
    await review.load();
    expect(review.proposal?.requestId, requestId);
    expect(review.proposal?.originalTitle, '第一章');
    expect(review.proposal?.originalContent, '原 文\n🙂');
    expect(review.proposal?.originalRevision, 0);
    expect(review.currentTargetRevision, 0);
    expect(review.currentTargetContent, '原 文\n🙂');
    expect(review.canApply, isTrue);
    expect(await review.apply(), WritingProposalApplyStatus.applied);
    expect(await review.apply(), WritingProposalApplyStatus.notApplicable);
    expect(refreshes, 1);
    final updated = await api.getWritingChapter(novel, chapter);
    expect(updated['content'], '新正文');
    expect(updated['revision'], 1);
  });

  test('a target read failure is retriable and does not imply conflict', () async {
    final review = await makeReview();
    readFault.enabled = true;
    await review.load();
    expect(review.proposal?.originalRevision, 0);
    expect(review.loadError, isNull);
    expect(review.targetReadFailed, isTrue);
    expect(review.revisionConflict, isFalse);
    expect(review.canApply, isFalse);
    readFault.enabled = false;
    await review.retryTargetRead();
    expect(review.targetReadFailed, isFalse);
    expect(review.currentTargetRevision, 0);
    expect(review.canApply, isTrue);
  });

  test('live revision changes disable apply and preserve the frozen original', () async {
    final review = await makeReview();
    await externalEdit();
    await review.load();
    expect(review.revisionConflict, isTrue);
    expect(review.canApply, isFalse);
    expect(review.proposal?.originalContent, '原 文\n🙂');
    expect(review.currentTargetContent, '其他入口的正文');
  });

  test('CAS conflict after loading refreshes live text without applying', () async {
    final review = await makeReview();
    await review.load();
    await externalEdit();
    expect(await review.apply(), WritingProposalApplyStatus.revisionConflict);
    expect(review.revisionConflict, isTrue);
    expect(review.canApply, isFalse);
    expect(review.currentTargetRevision, 1);
  });

  test('review flush conflict preserves a pending proposal', () async {
    final id = await seedProposal();
    await workbench.loadInitial();
    await workbench.ensureAgentSession();
    final review = workbench.openProposalReview(id, isComposing: () => false,
        onTargetChapterReloaded: (_) async {});
    addTearDown(review.dispose);
    await review.load();
    await externalEdit();
    workbench.writer!.edit('第一章', '本地草稿');
    expect(await review.apply(), WritingProposalApplyStatus.draftNotCommitted);
    expect(review.errorMessage, contains('修订冲突'));
    expect((await api.listWritingAgentProposals(novel, sessionId)).single['state'],
        'pending');
  });

  test('confirmed accept with a failed reload only retries the read', () async {
    var refreshes = 0;
    final review = await makeReview(onApplied: () async {
      if (++refreshes == 1) throw StateError('reload failed');
    });
    readFault.countedProposal = review.proposalId;
    await review.load();
    expect(await review.apply(), WritingProposalApplyStatus.appliedNeedsRefresh);
    expect(review.errorMessage, '提案已应用，正文读取失败，请重新读取。');
    expect(review.canApply, isFalse);
    expect(await review.apply(), WritingProposalApplyStatus.notApplicable);
    expect(readFault.proposalIdentityReads, 1);
    expect(await review.reloadAfterApply(), isTrue);
    expect(review.applyStatus, WritingProposalApplyStatus.applied);
    expect(review.proposal?.state, 'accepted');
    expect(review.canApply, isFalse);
    expect(refreshes, 2);
    expect(readFault.proposalIdentityReads, 1);
    expect((await api.getWritingChapter(novel, chapter))['revision'], 1);
  });

  test('an unverified apply requires a read before trying again', () async {
    final review = await makeReview();
    await review.load();
    await db.customStatement(
        "CREATE TRIGGER fail_accept BEFORE UPDATE ON manuscript_chapters "
        "BEGIN SELECT RAISE(ABORT, 'accept failure'); END");
    expect(await review.apply(), WritingProposalApplyStatus.outcomeUnverified);
    expect(review.canApply, isFalse);
    await db.customStatement('DROP TRIGGER fail_accept');
    await review.load();
    expect(review.proposal?.state, 'pending');
    expect(review.canApply, isTrue);
    expect(await review.apply(), WritingProposalApplyStatus.applied);
  });

  test('failed deletion preserves the active editor and successful deletion switches', () async {
    final remaining = await api.createChapter(
        novelId: novel, title: '第二章', content: '待续');
    await workbench.loadInitial(initialChapterId: chapter);
    final writer = workbench.writer!;
    writer.edit('第一章', '未提交的草稿');
    await db.customStatement(
        "CREATE TRIGGER fail_delete BEFORE DELETE ON manuscript_chapters "
        "BEGIN SELECT RAISE(ABORT, 'delete failure'); END");
    await expectLater(workbench.deleteChapter(chapter), throwsA(anything));
    expect(workbench.writer, same(writer));
    expect(writer.content, '未提交的草稿');
    expect(await writer.flushDetailed(), WritingFlushOutcome.committed);
    await db.customStatement('DROP TRIGGER fail_delete');
    await workbench.deleteChapter(chapter);
    expect(() => writer.addListener(() {}), throwsStateError);
    expect(workbench.activeChapterId, remaining);
    expect(workbench.writer?.content, '待续');
    expect(await api.getChapter(chapter), isNull);
  });

  test('rapid chapter opens persist the previous editor and attach the latest target', () async {
    final second = await api.createChapter(novelId: novel, title: '第二章');
    final third = await api.createChapter(novelId: novel, title: '第三章');
    await workbench.loadInitial(initialChapterId: chapter);
    workbench.writer!.edit('第一章', '切换前保存');
    final firstOpen = workbench.openChapter(second);
    final latestOpen = workbench.openChapter(third);
    expect(await firstOpen, isFalse);
    expect(await latestOpen, isTrue);
    expect(workbench.activeChapterId, third);
    expect((await api.getWritingChapter(novel, chapter))['content'], '切换前保存');
  });

  test('conflict copy preserves the source and overwrite uses the compared revision', () async {
    await workbench.loadInitial();
    await externalEdit();
    workbench.writer!.edit('第一章', '草稿');
    expect(await workbench.writer!.flushDetailed(), WritingFlushOutcome.draftOnlyConflict);
    final newChapter = await workbench.saveConflictDraftAsNewChapter();
    expect(newChapter, isNotNull);
    expect(workbench.activeChapterId, newChapter);
    expect((await api.getWritingChapter(novel, newChapter!))['content'], '草稿');
    expect((await api.getWritingChapter(novel, chapter))['content'], '其他入口的正文');
    await workbench.openChapter(chapter);
    final writer = workbench.writer!;
    await writer.restore(writer.recoverable.single);
    final remote = await workbench.readConflictTarget();
    expect(remote?.revision, 1);
    await api.saveChapter(id: chapter, expectedRevision: 1, content: '更晚的正文');
    expect(await workbench.resolveConflictKeepDraft(comparedRevision: 1), isFalse);
    expect((await api.getWritingChapter(novel, chapter))['content'], '更晚的正文');
    expect(await workbench.resolveConflictKeepDraft(), isTrue);
    expect(writer.revision, 3);
    expect((await api.getWritingChapter(novel, chapter))['content'], '草稿');
  });

  test('request restore recovers task, selection and excerpt without replay', () async {
    final privateId = await seedWorldbooks();
    final excerpt = {'chapterId': chapter, 'revision': 0, 'text': '原 文'};
    await prepare(allowDraft: false, excerpt: excerpt,
        selection: WritingAgentSelection(chapterIds: [chapter], worldbookIds: [privateId]));
    var calls = 0;
    final agent = WritingAgentController(
      api: api, novelId: novel, sessionId: sessionId,
      resolver: (_) async { calls++; return _HeldModel(); },
    );
    addTearDown(agent.dispose);
    expect(agent.restoreRequestDraft(requestId), isFalse);
    await agent.load();
    agent.requests.add({'id': 'malformed', 'status': 'interrupted', 'snapshot': '{'});
    final summary = agent.recoverableRequests.single;
    expect(summary.status, 'interrupted');
    expect(summary.createdAt, isNotNull);
    expect(summary.allowDraft, isFalse);
    expect(agent.restoreRequestDraft(requestId), isTrue);
    expect(agent.task, '润色开头');
    expect(agent.selection.chapterIds, [chapter]);
    expect(agent.selection.worldbookIds, [privateId]);
    expect(agent.excerpt, excerpt);
    expect(await agent.flush(), isTrue);
    expect((await api.listWritingAgentRequests(novel, sessionId)).single['id'], requestId);
    expect(calls, 0);
  });

  test('a second controller leaves a live owner running and refresh clears the guard', () async {
    final model = _HeldModel();
    final owner = WritingAgentController(
        api: api, novelId: novel, sessionId: sessionId, resolver: (_) async => model);
    final observer = WritingAgentController(
        api: ApiClient.forDatabase(db), novelId: novel, sessionId: sessionId);
    addTearDown(owner.dispose);
    addTearDown(observer.dispose);
    await owner.load();
    owner.model = model.id;
    owner.edit('正在运行的任务');
    final send = owner.send();
    try {
      await Future.any([model.entered.future, send]);
      expect(model.calls, 1);
      await observer.load();
      expect(observer.liveOwnerActive, isTrue);
      expect(observer.requests.single['status'], 'running');
      expect(observer.recoverableRequests, isEmpty);
    } finally {
      model.release.complete();
      await send;
    }
    await observer.refresh();
    expect(observer.liveOwnerActive, isFalse);
    expect(observer.requests.single['status'], 'completed');
  });

  Future<void> mount(WidgetTester tester, {int initialTab = 0}) async {
    await tester.pumpWidget(MaterialApp(
      theme: museTheme(),
      home: WritingWorkbenchPage(
          api: api, novelId: novel, initialChapterId: chapter, initialTab: initialTab),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('proposal review retries an unreadable target without a conflict notice',
      (tester) async {
    final review = (await tester.runAsync(() async => WritingProposalReviewController(
      api: api, novelId: novel, sessionId: sessionId, proposalId: await seedProposal(),
    )))!;
    readFault.enabled = true;
    await tester.pumpWidget(MaterialApp(
      theme: museTheme(),
      home: WritingProposalReview.controlled(controller: review),
    ));
    await tester.pumpAndSettle();
    expect(find.text('当前章节读取失败'), findsOneWidget);
    expect(find.text('原文修订已变化'), findsNothing);
    expect(review.canApply, isFalse);
    readFault.enabled = false;
    await tester.tap(find.text('重试读取'));
    await tester.pumpAndSettle();
    expect(find.text('当前章节读取失败'), findsNothing);
    expect(review.canApply, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('picker scopes worldbooks and restoring a task leaves the request count unchanged',
      (tester) async {
    final privateId = (await tester.runAsync(seedWorldbooks))!;
    await tester.runAsync(prepare);
    await mount(tester, initialTab: 1);
    await tester.tap(find.text('参考资料 · 1'));
    await tester.pumpAndSettle();
    expect(find.text('全局世界书'), findsNothing);
    expect(find.text('其他作品世界书'), findsNothing);
    expect(find.text('作品私有世界书'), findsOneWidget);
    await tester.tap(find.text('作品私有世界书'));
    final confirm = find.text('确认参考资料');
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    final saved = await tester.runAsync(() => api.getWritingAgentSession(novel, sessionId));
    expect(saved?.selection.worldbookIds, [privateId]);
    await tester.tap(find.text('恢复未完成任务'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '润色开头'));
    await tester.pumpAndSettle();
    final input = tester.widget<TextField>(find.byKey(const Key('writing-agent-input')));
    expect(input.controller?.text, '润色开头');
    expect(find.text('参考资料 · 1'), findsOneWidget);
    final requests = await tester.runAsync(() => api.listWritingAgentRequests(novel, sessionId));
    expect(requests?.single['status'], 'interrupted');
    expect(requests?.single['id'], requestId);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  for (final copy in [true, false]) {
    testWidgets('conflict sheet shows both versions and saves the chosen recovery (copy=$copy)',
        (tester) async {
      await mount(tester);
      await tester.runAsync(externalEdit);
      final body = find.byKey(const Key('writing-chapter-body'));
      await tester.enterText(body, '界面中的草稿');
      await tester.tap(find.byTooltip('保存正文'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('处理冲突'));
      await tester.pumpAndSettle();
      expect(find.text('其他入口的正文'), findsOneWidget);
      expect(find.text('当前草稿'), findsOneWidget);
      final action = find.text(copy ? '另存为新章节' : '以当前草稿覆盖最新修订');
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      final chapters = (await tester.runAsync(() => api.listChapters(novel)))!;
      expect(chapters, hasLength(copy ? 2 : 1));
      expect(chapters.first['content'], copy ? '其他入口的正文' : '界面中的草稿');
      expect(chapters.last['content'], '界面中的草稿');
      if (!copy) expect(chapters.single['revision'], 2);
      expect(tester.widget<TextField>(body).controller?.text, '界面中的草稿');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  test('workbench application facade has no Flutter or UI dependencies', () {
    final source = File('lib/application/writing_workbench.dart').readAsStringSync();
    for (final forbidden in ['package:flutter/', '../ui/', '../screens/', '../widgets/']) {
      expect(source, isNot(contains(forbidden)));
    }
  });
}
