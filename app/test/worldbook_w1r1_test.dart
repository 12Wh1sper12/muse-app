import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/writing_agent.dart';

void main() {
  late AppDatabase db;
  late ApiClient api;
  late String novel, other;

  setUp(() async {
    db = AppDatabase.forValidation();
    api = ApiClient.forDatabase(db);
    novel = await api.createNovel(name: 'A', data: {'mode': 'single'});
    other = await api.createNovel(name: 'B', data: {'mode': 'single'});
  });
  tearDown(() => db.close());

  Future<String> book() => api.saveWorldbook(novelId: novel, name: 'book');
  Future<String> card(String work, [Map<String, dynamic> data = const {}]) =>
      api.createWritingCharacter(work, {'name': 'card', ...data});
  Future<String> ownSession(String member) async =>
      (await api.createSessionFromNovel(novel, memberIds: [member])).sessionId;

  test('自动挂载的本作品会话及角色引用随作品一起删除', () async {
    final wb = await book();
    final member = await card(novel, {
      'worldbook_ids': [wb]
    });
    final sid = await ownSession(member);
    expect(await api.getSessionWorldbookIds(sid), [wb]);
    await expectLater(
        api.deleteNovelWorldbook(novelId: novel, bookId: wb), throwsStateError);
    await api.deleteNovel(novel);
    expect(await api.getNovel(novel), isNull);
    expect(await api.getWorldbookMeta(wb), isNull);
    expect(await api.listNovelSessions(novel), isEmpty);
    expect(await api.getCard(member), isEmpty);
    expect(await api.getNovel(other), isNotNull);
  });

  test('内部和独立会话共同引用时拒绝且不改变数据', () async {
    final wb = await book();
    final member = await card(novel);
    final own = await ownSession(member);
    final global = (await api.createCard({'name': 'global'}))['id'] as String;
    final external = await api
        .createSession(mode: 'single', memberIds: [global], worldbookIds: [wb]);
    await expectLater(api.deleteNovel(novel),
        throwsA(predicate((e) => e.toString().contains(external.id))));
    expect(await api.getNovel(novel), isNotNull);
    expect(await api.getSessionWorldbookIds(own), [wb]);
    expect(await api.getSessionWorldbookIds(external.id), [wb]);
    expect(await api.getWorldbookMeta(wb), isNotNull);
  });

  test('其他作品角色引用时拒绝且不改其他作品', () async {
    final wb = await book();
    final foreign = await card(other, {
      'worldbook_ids': [wb]
    });
    await expectLater(api.deleteNovel(novel),
        throwsA(predicate((e) => e.toString().contains(foreign))));
    expect(await api.getWorldbookMeta(wb), isNotNull);
    expect(await api.getCard(foreign), isNotEmpty);
  });

  test('其他作品会话引用时拒绝且保留两作品', () async {
    final wb = await book();
    final member = await card(other);
    final external = await api.createSession(
        mode: 'single',
        novelId: other,
        memberIds: [member],
        worldbookIds: [wb]);
    await expectLater(api.deleteNovel(novel),
        throwsA(predicate((e) => e.toString().contains(external.id))));
    expect(await api.getNovel(novel), isNotNull);
    expect(await api.getNovel(other), isNotNull);
    expect(await api.getSessionWorldbookIds(external.id), [wb]);
  });

  test('作品内空闲写作选择随作品删除，单独删除仍受保护', () async {
    final wb = await book();
    final agent = await api.createWritingAgentSession(
        novelId: novel, operationId: 'agent');
    await api.saveWritingAgentDraft(
        novelId: novel,
        sessionId: 'agent',
        expectedVersion: agent.version,
        name: 'agent',
        taskDraft: '',
        selection: WritingAgentSelection(worldbookIds: [wb]));
    await expectLater(
        api.deleteNovelWorldbook(novelId: novel, bookId: wb), throwsStateError);
    await api.deleteNovel(novel);
    expect(await api.getNovel(novel), isNull);
    expect(await db.select(db.writingAgentSessions).get(), isEmpty);
  });

  test('无法解析外部引用时保守拒绝', () async {
    final wb = await book();
    final member = await card(novel);
    final own = await ownSession(member);
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
        id: 'broken', worldbookIds: const Value('{bad')));
    await expectLater(api.deleteNovel(novel), throwsFormatException);
    expect(await api.getNovel(novel), isNotNull);
    expect(await api.getSessionWorldbookIds(own), [wb]);
  });

  for (final state in ['prepared', 'running']) {
    test('$state 写作请求无世界书也阻止，结束后可删除', () async {
      final agent = await api.createWritingAgentSession(
          novelId: novel, operationId: 'agent');
      final draft = await api.saveWritingAgentDraft(
          novelId: novel,
          sessionId: 'agent',
          expectedVersion: agent.version,
          name: 'agent',
          taskDraft: '任务',
          selection: WritingAgentSelection());
      await api.prepareWritingAgentRequest(
          novelId: novel,
          sessionId: 'agent',
          requestId: 'request',
          expectedVersion: draft.version,
          model: 'mock');
      if (state == 'running') {
        await api.startWritingAgentRequest(novel, 'agent', 'request');
      }
      await expectLater(api.deleteNovel(novel), throwsStateError);
      expect(await api.getNovel(novel), isNotNull);
      expect(
          (await api.listWritingAgentRequests(novel, 'agent')).single['status'],
          state);
      await api.recoverWritingAgentRequests(novel, 'agent');
      await api.deleteNovel(novel);
      expect(await api.getNovel(novel), isNull);
    });
  }

  test('无法识别的写作请求状态保守阻止删除', () async {
    final agent = await api.createWritingAgentSession(
        novelId: novel, operationId: 'agent');
    final draft = await api.saveWritingAgentDraft(
        novelId: novel,
        sessionId: 'agent',
        expectedVersion: agent.version,
        name: 'agent',
        taskDraft: '任务',
        selection: WritingAgentSelection());
    await api.prepareWritingAgentRequest(
        novelId: novel,
        sessionId: 'agent',
        requestId: 'request',
        expectedVersion: draft.version,
        model: 'mock');
    await (db.update(db.writingAgentRequests)
          ..where((t) => t.id.equals('request')))
        .write(const WritingAgentRequestsCompanion(status: Value('unknown')));
    await expectLater(api.deleteNovel(novel),
        throwsA(predicate((e) => e.toString().contains('无法核实'))));
    expect(await api.getNovel(novel), isNotNull);
  });

  test('会话生成锁拒绝删除，解除后删除成功', () async {
    final wb = await book();
    final sid = await ownSession(await card(novel));
    enterSessionGeneration(db, sid);
    try {
      await expectLater(api.deleteNovel(novel), throwsStateError);
      expect(await api.getSessionWorldbookIds(sid), [wb]);
      expect(() => requireSessionIdle(db, sid), throwsStateError);
    } finally {
      leaveSessionGeneration(db, sid);
    }
    await api.deleteNovel(novel);
    expect(await api.getNovel(novel), isNull);
  });

  test('删除中 SQL 失败回滚所有数据和会话锁', () async {
    final wb = await book();
    final member = await card(novel);
    final sid = await ownSession(member);
    await db.customStatement(
        "CREATE TRIGGER w1r1_abort BEFORE DELETE ON worldbooks BEGIN SELECT RAISE(ABORT, 'fault'); END");
    await expectLater(api.deleteNovel(novel), throwsA(anything));
    expect(await api.getNovel(novel), isNotNull);
    expect(await api.getCard(member), isNotEmpty);
    expect(await api.getSessionWorldbookIds(sid), [wb]);
    expect(await api.getWorldbookMeta(wb), isNotNull);
    requireSessionIdle(db, sid);
  });

  test('无引用世界书和空小说维持删除能力', () async {
    final wb = await book();
    await api.deleteNovel(novel);
    expect(await api.getWorldbookMeta(wb), isNull);
    await api.deleteNovel(other);
    expect(await api.getNovel(other), isNull);
  });
}
