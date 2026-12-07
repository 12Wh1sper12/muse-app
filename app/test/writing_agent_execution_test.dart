import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/writing_agent.dart';
import 'package:muse_app/core/writing_agent_protocol.dart';
import 'package:muse_app/core/manuscript.dart';
import 'package:muse_app/application/writing_agent_session.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'support/pre_v26_memory_schema.dart';

class HeldModel extends LLMModel {
  HeldModel() : super(id: 'fixture', label: 'fixture');
  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
          {LLMParams params = const LLMParams()}) =>
      const Stream.empty();
  final entered = Completer<void>(), release = Completer<void>();
  List<Map<String, dynamic>> sent = [];
  String response = '';
  int calls = 0;
  @override
  Future<StreamResult> streamWithResult(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams(),
      void Function(String)? onToken,
      List<ToolDefinition>? tools,
      ToolChoiceConfig? toolChoice,
      CancelToken? cancelToken}) async {
    calls++;
    sent = messages;
    onToken?.call('部分建议');
    entered.complete();
    await release.future;
    onToken?.call('迟到');
    return StreamResult(content: response);
  }
}

class LostReceiptResponse extends QueryInterceptor {
  bool armed = false, enabled = false;
  @override
  Future<int> runUpdate(
      QueryExecutor executor, String sql, List<Object?> args) async {
    final n = await executor.runUpdate(sql, args);
    if (enabled &&
        sql.contains('writing_agent_proposals') &&
        args.contains('accepted')) {
      armed = true;
    }
    return n;
  }

  @override
  Future<void> commitTransaction(TransactionExecutor inner) async {
    await inner.send();
    if (armed) {
      armed = false;
      enabled = false;
      throw StateError('lost commit response');
    }
  }
}

void main() {
  late AppDatabase db;
  late ApiClient api;
  late String work, other, chapter;
  setUp(() async {
    db = AppDatabase.forValidation();
    api = ApiClient.forDatabase(db);
    work = await api.createNovel(name: '作品', data: {});
    other = await api.createNovel(name: '其他作品', data: {});
    chapter =
        await api.createChapter(novelId: work, title: '第一章', content: '旧正文');
    await api.createChapter(
        novelId: work, title: '未选择', content: 'UNSELECTED_SENTINEL');
    await api.createChapter(
        novelId: other, title: '其他作品', content: 'OTHER_WORK_SENTINEL');
    await api.createWritingAgentSession(novelId: work, operationId: 'session');
  });
  tearDown(() => db.close());
  Future<Map<String, dynamic>> prepare(
      {String id = 'request', bool select = true}) async {
    final s = await api.getWritingAgentSession(work, 'session');
    final saved = await api.saveWritingAgentDraft(
        novelId: work,
        sessionId: 'session',
        expectedVersion: s.version,
        name: s.name,
        taskDraft: '任务',
        selection: WritingAgentSelection(chapterIds: select ? [chapter] : []));
    return api.prepareWritingAgentRequest(
        novelId: work,
        sessionId: 'session',
        requestId: id,
        expectedVersion: saved.version,
        model: 'fixture');
  }

  String output({bool card = false, String? target, int revision = 0}) =>
      jsonEncode({
        'suggestion': '这是建议',
        'proposals': [
          {
            'kind': 'chapter_replace',
            'targetId': target ?? chapter,
            'expectedRevision': revision,
            'summary': '续写',
            'content': '旧正文\n新正文'
          },
          if (card)
            {
              'kind': 'character_create',
              'summary': '增加角色',
              'name': '新角色',
              'description': '描述',
              'personality': '性格'
            }
        ]
      });
  Future<List<Map<String, dynamic>>> complete(
      {bool card = false, String id = 'request'}) async {
    await prepare(id: id);
    await api.startWritingAgentRequest(work, 'session', id);
    await api.finishWritingAgentRequest(work, 'session', id,
        response: output(card: card), outcome: 'completed');
    return api.listWritingAgentProposals(work, 'session');
  }

  test(
      'frozen read-only request keeps suggestion and rejects an injected proposal',
      () async {
    final response = output();
    final model = HeldModel()..response = response;
    final controller = WritingAgentController(
        api: api,
        novelId: work,
        sessionId: 'session',
        resolver: (_) async => model);
    addTearDown(controller.dispose);
    await controller.load();
    controller.edit('任务',
        selected: WritingAgentSelection(chapterIds: [chapter]));
    model.release.complete();
    await controller.send(allowDraft: false);

    final request = (await api.listWritingAgentRequests(work, 'session')).single;
    final requestId = request['id'] as String;
    final snapshot =
        jsonDecode(request['snapshot'] as String) as Map<String, dynamic>;
    expect(snapshot['allowDraft'], isFalse);
    expect(request['status'], 'completed');
    expect(model.sent.first['content'], contains('仅提供只读建议'));
    expect(model.calls, 1);
    Future<Map<String, dynamic>> replay(bool allowDraft) =>
        api.prepareWritingAgentRequest(
            novelId: work,
            sessionId: 'session',
            requestId: requestId,
            expectedVersion: snapshot['version'] as int,
            model: snapshot['model'] as String,
            assistant: snapshot['assistant'] as String,
            generationParams: snapshot['generationParams'] as String,
            allowDraft: allowDraft);
    expect((await replay(false))['id'], requestId);
    await expectLater(replay(true), throwsA(isA<WritingAgentConflict>()));

    expect(await api.listWritingAgentProposals(work, 'session'), isEmpty);
    expect((await api.listWritingAgentMessages(work, 'session')).last.content,
        '这是建议');
    final backup = await api.exportAll();
    await api.importAll(backup);
    expect(
        (await api.listWritingAgentRequests(work, 'session')).single['snapshot'],
        request['snapshot']);
    expect(await api.listWritingAgentProposals(work, 'session'), isEmpty);
    expect((await api.listWritingAgentMessages(work, 'session')).last.content,
        '这是建议');

    final proposalId = '$requestId:proposal:0';
    final payload = (jsonDecode(response) as Map)['proposals'][0];
    await db.into(db.writingAgentProposals).insert(
          WritingAgentProposalsCompanion.insert(
            id: proposalId,
            novelId: work,
            sessionId: 'session',
            requestId: requestId,
            payload: jsonEncode(payload),
            state: 'pending',
          ),
        );
    await expectLater(
        api.acceptWritingAgentProposal(work, 'session', proposalId),
        throwsA(isA<WritingAgentConflict>()));
    expect((await api.getChapter(chapter))!['content'], '旧正文');
    await expectLater(api.exportAll(), throwsFormatException);
  });

  test(
      'freeze scope user intent and request version are durable and no provider call occurs',
      () async {
    final r = await prepare();
    final snapshot =
        jsonDecode(r['snapshot'] as String) as Map<String, dynamic>;
    expect(snapshot['task'], '任务');
    expect(snapshot['version'], 1);
    final sent = jsonEncode(writingAgentMessages(snapshot));
    expect(sent, contains('旧正文'));
    expect(sent, isNot(contains('UNSELECTED_SENTINEL')));
    expect(sent, isNot(contains('OTHER_WORK_SENTINEL')));
    expect(
        (await api.getWritingAgentSession(work, 'session')).taskDraft, isEmpty);
    expect((await api.listWritingAgentMessages(work, 'session')).single.id,
        'request:user');
    await expectLater(
        api.prepareWritingAgentRequest(
            novelId: other,
            sessionId: 'session',
            requestId: 'request',
            expectedVersion: 1,
            model: 'fixture'),
        throwsA(anything));
    await expectLater(api.startWritingAgentRequest(other, 'session', 'request'),
        throwsA(anything));
    await api.startWritingAgentRequest(work, 'session', 'request');
    await expectLater(api.startWritingAgentRequest(work, 'session', 'request'),
        throwsA(isA<WritingAgentConflict>()));
  });
  test(
      'draft and request preparation roll back together after SQL post-insert failure; identity retry',
      () async {
    final s = await api.saveWritingAgentDraft(
        novelId: work,
        sessionId: 'session',
        expectedVersion: 0,
        name: '',
        taskDraft: '保留',
        selection: WritingAgentSelection());
    await db.customStatement(
        "CREATE TRIGGER fail AFTER INSERT ON writing_agent_messages BEGIN SELECT RAISE(ABORT,'fault'); END");
    Future<Map<String, dynamic>> send() => api.prepareWritingAgentRequest(
        novelId: work,
        sessionId: 'session',
        requestId: 'same',
        expectedVersion: s.version,
        model: 'fixture');
    await expectLater(send(), throwsA(anything));
    expect(await api.listWritingAgentRequests(work, 'session'), isEmpty);
    expect((await api.getWritingAgentSession(work, 'session')).taskDraft, '保留');
    await db.customStatement('DROP TRIGGER fail');
    final r = await send();
    expect((await send())['id'], r['id']);
    expect((await api.listWritingAgentMessages(work, 'session')).length, 1);
  });
  test(
      'chapter and character proposals do not write until accepted; repeated accepted receipt persists through JSON',
      () async {
    final p = await complete(card: true);
    expect((await api.getChapter(chapter))!['content'], '旧正文');
    expect(await api.writingCharacters(work), isEmpty);
    final a = await api.acceptWritingAgentProposal(
        work, 'session', p[0]['id'] as String);
    expect(
        await api.acceptWritingAgentProposal(
            work, 'session', p[0]['id'] as String),
        a);
    final b = await api.acceptWritingAgentProposal(
        work, 'session', p[1]['id'] as String);
    expect(
        await api.acceptWritingAgentProposal(
            work, 'session', p[1]['id'] as String),
        b);
    expect((await api.getChapter(chapter))!['revision'], 1);
    expect((await api.writingCharacters(work)).length, 1);
    final backup = await api.exportAll();
    await api.importAll(backup);
    expect(
        await api.acceptWritingAgentProposal(
            work, 'session', p[0]['id'] as String),
        a);
    expect(
        await api.acceptWritingAgentProposal(
            work, 'session', p[1]['id'] as String),
        b);
    expect((await api.writingCharacters(work)).length, 1);
  });
  test(
      'chapter receipt SQL failure rolls back body and same proposal retries once',
      () async {
    final p = (await complete()).single;
    final id = p['id'] as String;
    await db.customStatement(
        "CREATE TRIGGER receipt AFTER UPDATE ON writing_agent_proposals BEGIN SELECT RAISE(ABORT,'receipt'); END");
    await expectLater(
        api.acceptWritingAgentProposal(work, 'session', id), throwsA(anything));
    expect((await api.getChapter(chapter))!['revision'], 0);
    expect((await api.getChapter(chapter))!['content'], '旧正文');
    await db.customStatement('DROP TRIGGER receipt');
    await api.acceptWritingAgentProposal(work, 'session', id);
    expect((await api.getChapter(chapter))!['content'], '旧正文\n新正文');
    expect((await api.getChapter(chapter))!['revision'], 1);
  });
  test(
      'character receipt SQL failure rolls back new card and immutable revision',
      () async {
    final id = (await complete(card: true))[1]['id'] as String;
    final before = (await db.select(db.cardRevisions).get()).length;
    await db.customStatement(
        "CREATE TRIGGER receipt AFTER UPDATE ON writing_agent_proposals BEGIN SELECT RAISE(ABORT,'receipt'); END");
    await expectLater(
        api.acceptWritingAgentProposal(work, 'session', id), throwsA(anything));
    expect(await api.writingCharacters(work), isEmpty);
    expect((await db.select(db.cardRevisions).get()).length, before);
    await db.customStatement('DROP TRIGGER receipt');
    await api.acceptWritingAgentProposal(work, 'session', id);
    await api.acceptWritingAgentProposal(work, 'session', id);
    expect((await api.writingCharacters(work)).length, 1);
  });
  test(
      'rejected and conflicted proposals do not mutate body or silently rebase',
      () async {
    final id = (await complete()).single['id'] as String;
    await api.saveChapter(id: chapter, expectedRevision: 0, content: '另稿');
    await expectLater(api.acceptWritingAgentProposal(work, 'session', id),
        throwsA(isA<ChapterConflictException>()));
    expect((await api.getChapter(chapter))!['content'], '另稿');
    await api.rejectWritingAgentProposal(work, 'session', id);
    await api.rejectWritingAgentProposal(work, 'session', id);
    await expectLater(api.acceptWritingAgentProposal(work, 'session', id),
        throwsA(isA<WritingAgentConflict>()));
    expect((await api.getChapter(chapter))!['revision'], 1);
  });
  test(
      'cross-work, unknown target, mismatched revision, extra authority are invalid responses',
      () async {
    final foreign = await api.createChapter(novelId: other, title: '其他');
    final variants = [
      output(target: foreign),
      output(target: 'unknown'),
      output(revision: 1),
      jsonEncode({
        'suggestion': '建议',
        'proposals': [
          {'kind': 'execute_sql', 'sql': 'DELETE'}
        ]
      }),
      jsonEncode({'suggestion': '建议', 'proposals': [], 'novelId': other}),
      '拒绝输出',
      '{"suggestion":"半截'
    ];
    for (var i = 0; i < variants.length; i++) {
      final id = 'bad$i';
      await prepare(id: id);
      await api.startWritingAgentRequest(work, 'session', id);
      await api.finishWritingAgentRequest(work, 'session', id,
          response: variants[i], outcome: 'completed');
      expect(
          (await api.listWritingAgentRequests(work, 'session')).last['status'],
          'invalid');
    }
    expect(await api.listWritingAgentProposals(work, 'session'), isEmpty);
    expect((await api.getChapter(chapter))!['revision'], 0);
  });
  test(
      'stopped incomplete text cannot create proposals or publish late completion',
      () async {
    await prepare();
    await api.startWritingAgentRequest(work, 'session', 'request');
    await api.finishWritingAgentRequest(work, 'session', 'request',
        response: '部分建议', outcome: 'stopped');
    await expectLater(
        api.finishWritingAgentRequest(work, 'session', 'request',
            response: output(), outcome: 'completed'),
        throwsA(isA<WritingAgentConflict>()));
    expect(await api.listWritingAgentProposals(work, 'session'), isEmpty);
    expect((await api.listWritingAgentMessages(work, 'session')).last.content,
        contains('输出不完整'));
  });
  test('target deletion forbids late response and never creates sessions',
      () async {
    await prepare();
    await api.startWritingAgentRequest(work, 'session', 'request');
    await api.deleteWritingAgentSession(work, 'session');
    await expectLater(
        api.finishWritingAgentRequest(work, 'session', 'request',
            response: output(), outcome: 'completed'),
        throwsA(anything));
    expect(await api.listWritingAgentSessions(work), isEmpty);
    expect(await db.select(db.writingAgentRequests).get(), isEmpty);
  });
  test('only adapted selected card facts reach model slot', () async {
    final card = await api.createWritingCharacter(work, {
      'name': '引用角色',
      'description': '允许事实',
      'system_prompt': 'FORBIDDEN_PROMPT',
      'private': 'FORBIDDEN_PRIVATE',
      'extensions': {'evil': 'FORBIDDEN_EXTENSION'}
    });
    final row = (await api.writingCharacters(work)).single;
    await api.saveWritingAgentDraft(
        novelId: work,
        sessionId: 'session',
        expectedVersion: 0,
        name: '',
        taskDraft: '任务',
        selection: WritingAgentSelection(cards: [
          WritingAgentCardSelection(card, row['revision_id'] as String)
        ]));
    final r = await api.prepareWritingAgentRequest(
        novelId: work,
        sessionId: 'session',
        requestId: 'request',
        expectedVersion: 1,
        model: 'fixture');
    final sent = jsonEncode(writingAgentMessages(
        jsonDecode(r['snapshot'] as String) as Map<String, dynamic>));
    expect(sent, contains('允许事实'));
    expect(sent, isNot(contains('FORBIDDEN_')));
  });
  test('read-only excerpt must match saved body and revision', () async {
    await api.saveWritingAgentDraft(
        novelId: work,
        sessionId: 'session',
        expectedVersion: 0,
        name: '',
        taskDraft: '任务',
        selection: WritingAgentSelection());
    for (final excerpt in [
      {'chapterId': chapter, 'revision': 0, 'text': '未保存的新文字'},
      {'chapterId': chapter, 'revision': 1, 'text': '旧正文'}
    ]) {
      await expectLater(
          api.prepareWritingAgentRequest(
              novelId: work,
              sessionId: 'session',
              requestId: 'request',
              expectedVersion: 1,
              model: 'fixture',
              excerpt: excerpt),
          throwsA(anything));
    }
    await api.prepareWritingAgentRequest(
        novelId: work,
        sessionId: 'session',
        requestId: 'request',
        expectedVersion: 1,
        model: 'fixture',
        excerpt: {'chapterId': chapter, 'revision': 0, 'text': '正文'});
  });
  test(
      'backup active request becomes interrupted and cannot be started or completed',
      () async {
    await prepare();
    await api.startWritingAgentRequest(work, 'session', 'request');
    final backup = await api.exportAll();
    await api.importAll(backup);
    expect(
        (await api.listWritingAgentRequests(work, 'session')).single['status'],
        'interrupted');
    await expectLater(api.startWritingAgentRequest(work, 'session', 'request'),
        throwsA(anything));
    await expectLater(
        api.finishWritingAgentRequest(work, 'session', 'request',
            response: output(), outcome: 'completed'),
        throwsA(anything));
  });
  test(
      'execution backup corruption rejected atomically and export refuses corrupt proposal',
      () async {
    await complete(card: true);
    final source = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    final mutations = <void Function(Map<String, dynamic>)>[
      (m) => m.remove('writingAgentExecutionVersion'),
      (m) => m.remove('writing_agent_requests'),
      (m) => m['writingAgentExecutionVersion'] = 99,
      (m) => (m['writing_agent_requests'] as List).first['novelId'] = other,
      (m) => (m['writing_agent_requests'] as List).first['status'] = 'stopped',
      (m) => (m['writing_agent_proposals'] as List).first['payload'] = '{}',
      (m) => (m['writing_agent_proposals'] as List).first['state'] = 'accepted',
      (m) =>
          (m['writing_agent_proposals'] as List).first['requestId'] = 'missing',
      (m) => (m['writing_agent_requests'] as List)
          .add((m['writing_agent_requests'] as List).first),
    ];
    for (final mutation in mutations) {
      final m = jsonDecode(jsonEncode(source)) as Map<String, dynamic>;
      mutation(m);
      await expectLater(api.importAll(jsonEncode(m)), throwsA(anything));
      expect((await api.listWritingAgentProposals(work, 'session')).length, 2);
    }
    await db.customStatement("UPDATE writing_agent_proposals SET payload='{}'");
    await expectLater(api.exportAll(), throwsA(anything));
  });
  test('restore SQL post-insert failure preserves prior state and retries',
      () async {
    await complete();
    final backup = await api.exportAll();
    await db.customStatement(
        "CREATE TRIGGER restore AFTER INSERT ON writing_agent_proposals BEGIN SELECT RAISE(ABORT,'restore'); END");
    await expectLater(api.importAll(backup), throwsA(anything));
    expect((await api.listWritingAgentProposals(work, 'session')).length, 1);
    await db.customStatement('DROP TRIGGER restore');
    await api.importAll(backup);
    expect((await api.listWritingAgentProposals(work, 'session')).length, 1);
  });
  test('legacy v20 backup without execution keys remains compatible', () async {
    final m = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    m.remove('writingAgentExecutionVersion');
    m.remove('writing_agent_requests');
    m.remove('writing_agent_proposals');
    await api.importAll(jsonEncode(m));
    expect((await api.listWritingAgentSessions(work)).length, 1);
  });
  test(
      'controller freezes sent task, preserves new input, rejects double send and scopes history',
      () async {
    final model = HeldModel()..response = output();
    final c = WritingAgentController(
        api: api,
        novelId: work,
        sessionId: 'session',
        resolver: (_) async => model);
    await c.load();
    c.edit('发送任务', selected: WritingAgentSelection(chapterIds: [chapter]));
    await c.flush();
    final first = c.send();
    await model.entered.future;
    await c.send();
    c.edit('发送期间的新输入');
    await c.flush();
    model.release.complete();
    await first;
    expect(model.calls, 1);
    expect(c.task, '发送期间的新输入');
    expect(
        (await api.getWritingAgentSession(work, 'session')).taskDraft, c.task);
    expect(jsonEncode(model.sent), isNot(contains('UNSELECTED_SENTINEL')));
    expect(c.proposals.length, 1);
    c.dispose();
  });
  test(
      'controller stop ignores provider late tokens and result; next session unchanged',
      () async {
    await api.createWritingAgentSession(novelId: work, operationId: 'second');
    final model = HeldModel()..response = output();
    final c = WritingAgentController(
        api: api,
        novelId: work,
        sessionId: 'session',
        resolver: (_) async => model);
    await c.load();
    c.edit('任务');
    await c.flush();
    final sent = c.send();
    await model.entered.future;
    await c.stop();
    model.release.complete();
    await sent;
    expect(c.partial, '部分建议');
    expect(c.proposals, isEmpty);
    expect(await api.listWritingAgentMessages(work, 'second'), isEmpty);
    c.dispose();
  });
  test(
      'controller dispose or deletion while provider pending cannot revive target',
      () async {
    final model = HeldModel()..response = output();
    final c = WritingAgentController(
        api: api,
        novelId: work,
        sessionId: 'session',
        resolver: (_) async => model);
    await c.load();
    c.edit('任务');
    await c.flush();
    final sent = c.send();
    await model.entered.future;
    c.dispose();
    await api.deleteWritingAgentSession(work, 'session');
    model.release.complete();
    await sent;
    expect(await api.listWritingAgentSessions(work), isEmpty);
  });
  test(
      'stop immediately unlocks task and older callback cannot clear a newer active request',
      () async {
    final first = HeldModel()..response = output();
    final second = HeldModel()..response = output();
    var resolves = 0;
    final c = WritingAgentController(
        api: api,
        novelId: work,
        sessionId: 'session',
        resolver: (_) async => resolves++ == 0 ? first : second);
    await c.load();
    c.edit('第一任务', selected: WritingAgentSelection(chapterIds: [chapter]));
    await c.flush();
    final one = c.send();
    await first.entered.future;
    await c.stop();
    expect(c.busy, isFalse);
    c.edit('明确发送第二任务');
    await c.flush();
    final two = c.send();
    await second.entered.future;
    first.release.complete();
    await one;
    expect(c.busy, isTrue);
    expect(c.partial, '部分建议');
    second.release.complete();
    await two;
    expect(c.busy, isFalse);
    expect(c.proposals.length, 1);
    expect(c.requests.map((r) => r['status']), ['stopped', 'completed']);
    c.dispose();
  });
  test('portable package round trip preserves reviewed proposals and receipt',
      () async {
    final dir = await Directory.systemTemp.createTemp('agent21-package-');
    final target = AppDatabase.forValidation();
    try {
      final props = await complete(card: true);
      final receipt = await api.acceptWritingAgentProposal(
          work, 'session', props[0]['id'] as String);
      final source = ApiClient.forDatabase(db,
          cardArtStore: CardArtStore('${dir.path}/source'));
      final restore = ApiClient.forDatabase(target,
          cardArtStore: CardArtStore('${dir.path}/target'));
      final pack = await source.exportPortableBackup();
      await restore.importPortableBackup(pack, operationId: 'restore21');
      expect(
          await restore.acceptWritingAgentProposal(
              work, 'session', props[0]['id'] as String),
          receipt);
      await restore.acceptWritingAgentProposal(
          work, 'session', props[1]['id'] as String);
      expect((await restore.writingCharacters(work)).length, 1);
    } finally {
      await target.close();
      await dir.delete(recursive: true);
    }
  });
  test(
      'accepted SQL commit response loss replays original receipt without second write',
      () async {
    final gate = LostReceiptResponse();
    final localDb =
        AppDatabase.forTesting(NativeDatabase.memory().interceptWith(gate));
    final local = ApiClient.forDatabase(localDb);
    try {
      final w = await local.createNovel(name: 'response loss', data: {});
      await local.createWritingAgentSession(novelId: w, operationId: 's');
      await local.saveWritingAgentDraft(
          novelId: w,
          sessionId: 's',
          expectedVersion: 0,
          name: '',
          taskDraft: 'task',
          selection: WritingAgentSelection());
      await local.prepareWritingAgentRequest(
          novelId: w,
          sessionId: 's',
          requestId: 'r',
          expectedVersion: 1,
          model: 'fixture');
      await local.startWritingAgentRequest(w, 's', 'r');
      await local.finishWritingAgentRequest(w, 's', 'r',
          response: jsonEncode({
            'suggestion': 'suggestion',
            'proposals': [
              {
                'kind': 'character_create',
                'summary': 'new',
                'name': '唯一角色',
                'description': '',
                'personality': ''
              }
            ]
          }),
          outcome: 'completed');
      gate.enabled = true;
      await expectLater(
          local.acceptWritingAgentProposal(w, 's', 'r:proposal:0'),
          throwsA(anything));
      final receipt =
          await local.acceptWritingAgentProposal(w, 's', 'r:proposal:0');
      expect(await local.acceptWritingAgentProposal(w, 's', 'r:proposal:0'),
          receipt);
      expect((await local.writingCharacters(w)).length, 1);
    } finally {
      await localDb.close();
    }
  });
  test(
      'cross work and tampered persisted proposal parameters cannot be accepted; work delete scoped',
      () async {
    final id = (await complete()).single['id'] as String;
    await expectLater(api.acceptWritingAgentProposal(other, 'session', id),
        throwsA(anything));
    await db.customStatement("UPDATE writing_agent_proposals SET payload='{}'");
    await expectLater(
        api.acceptWritingAgentProposal(work, 'session', id), throwsA(anything));
    expect((await api.getChapter(chapter))!['revision'], 0);
    await api.createWritingAgentSession(
        novelId: other, operationId: 'other-session');
    await api.deleteNovel(work);
    expect(await db.select(db.writingAgentProposals).get(), isEmpty);
    expect(await db.select(db.writingAgentRequests).get(), isEmpty);
    expect(
        (await api.listWritingAgentSessions(other)).single.id, 'other-session');
  });
  test('v20 physical migration and accepted receipts survive database reopen',
      () async {
    final dir = await Directory.systemTemp.createTemp('muse-writing-agent21-');
    final file = File('${dir.path}/test.sqlite');
    var physical = AppDatabase.forTesting(NativeDatabase(file));
    var local = ApiClient.forDatabase(physical);
    final w = await local.createNovel(name: '迁移作品', data: {});
    await physical.close();
    final raw = sql.sqlite3.open(file.path);
    raw.execute('DROP TABLE writing_agent_requests');
    raw.execute('DROP TABLE writing_agent_proposals');
    raw.execute('DROP TABLE deleted_chapter_sources');
    for (final statement in removeV26MemorySchema) {
      raw.execute(statement);
    }
    raw.execute('PRAGMA user_version=20');
    raw.dispose();
    physical = AppDatabase.forTesting(NativeDatabase(file));
    local = ApiClient.forDatabase(physical);
    expect(await local.listWritingAgentSessions(w), isEmpty);
    expect(
        (await physical.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        30);
    await local.createWritingAgentSession(novelId: w, operationId: 's');
    await local.saveWritingAgentDraft(
        novelId: w,
        sessionId: 's',
        expectedVersion: 0,
        name: '',
        taskDraft: '角色',
        selection: WritingAgentSelection());
    await local.prepareWritingAgentRequest(
        novelId: w,
        sessionId: 's',
        requestId: 'r',
        expectedVersion: 1,
        model: 'fixture');
    await local.startWritingAgentRequest(w, 's', 'r');
    await local.finishWritingAgentRequest(w, 's', 'r',
        response: jsonEncode({
          'suggestion': '角色建议',
          'proposals': [
            {
              'kind': 'character_create',
              'summary': '创建',
              'name': '小明',
              'description': '',
              'personality': ''
            }
          ]
        }),
        outcome: 'completed');
    final receipt =
        await local.acceptWritingAgentProposal(w, 's', 'r:proposal:0');
    await physical.close();
    physical = AppDatabase.forTesting(NativeDatabase(file));
    local = ApiClient.forDatabase(physical);
    expect(await local.acceptWritingAgentProposal(w, 's', 'r:proposal:0'),
        receipt);
    expect((await local.writingCharacters(w)).length, 1);
    await physical.close();
    await dir.delete(recursive: true);
  });
}
