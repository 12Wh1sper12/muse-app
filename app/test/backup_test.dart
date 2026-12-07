// 备份/恢复测试：exportAll → 清库 → importAll → 数据一致。
import 'dart:convert';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';
import 'support/pre_v29_fixture.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    await Engine.initForTesting();
    db = Engine.instance.db;
  });

  tearDown(() async {
    Engine.reset();
  });

  test('恢复与生成、直接 legacy 写入互斥，失败后释放栅栏', () async {
    final api = ApiClient();
    await db.into(db.conversations).insert(ConversationsCompanion.insert(id: 'legacy'));
    final backup = await api.exportAll();
    enterSessionGeneration(db, 'legacy');
    try {
      await expectLater(api.importAll(backup), throwsStateError);
    } finally {
      leaveSessionGeneration(db, 'legacy');
    }

    final restoring = api.importAll(backup);
    expect(() => enterSessionGeneration(db, 'other'), throwsStateError);
    await expectLater(
      legacyGenerationWrite(db, 'legacy', () async => fail('unexpected write')),
      throwsStateError,
    );
    await restoring;

    await expectLater(api.importAll('{'), throwsFormatException);
    enterSessionGeneration(db, 'legacy');
    leaveSessionGeneration(db, 'legacy');
    await legacyGenerationWrite(db, 'legacy', () async {});
  });

  test('拒绝孤儿消息和同组多选，跨线及旁路版本可以导入', () async {
    final api = ApiClient();
    await db.into(db.conversations).insert(ConversationsCompanion.insert(id: 'target'));
    final before = await api.exportAll();
    final incoming = <String, dynamic>{
      'version': 1,
      'conversations': [{'id': 'source'}],
      'messages': [
        {'id': 'm0', 'role': 'assistant', 'session_id': 'source', 'group_id': 'g'},
        {'id': 'm1', 'role': 'assistant', 'session_id': 'target', 'group_id': 'g', 'version': 1},
      ],
    };
    final second = (incoming['messages'] as List)[1] as Map;
    await expectLater(api.importAll(jsonEncode(incoming)), throwsFormatException);
    expect(await api.exportAll(), before);
    second['session_id'] = 'source';
    await expectLater(api.importAll(jsonEncode(incoming)), throwsFormatException);
    expect(await api.exportAll(), before);

    second['story_line_id'] = 'branch';
    (incoming['messages'] as List).add({
      'id': 'm2', 'role': 'assistant', 'session_id': 'source',
      'group_id': 'g', 'version': 2, 'variant': 'monologue',
    });
    await api.importAll(jsonEncode(incoming));
    expect(await db.select(db.messages).get(), hasLength(3));
  });

  test('exportAll → importAll 往返一致', () async {
    final api = ApiClient();
    // 建卡 + 会话 + 消息
    final created = await api.createCard({'name': '艾拉', 'description': '女巫'});
    final conv = await api.createSession(
      mode: 'group',
      memberIds: [created['id'] as String],
      speakerStrategy: 'natural',
      name: '测试会话',
    );
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'msg1',
          sessionId: conv.id,
          role: 'user',
          content: const Value('你好'),
        ));

    // 导出
    final backup = await api.exportAll();
    expect(backup, contains('艾拉'));
    expect(backup, contains('测试会话'));
    expect(backup, contains('你好'));

    // 破坏：清库
    await db.delete(db.characterCards).go();
    await db.delete(db.conversations).go();
    await db.delete(db.messages).go();
    expect(await api.listCards(), isEmpty);

    // 恢复
    await api.importAll(backup);
    final cards = await api.listCards();
    expect(cards.length, 1);
    expect(cards.first.name, '艾拉');
    final sessions = await api.listSessions();
    expect(sessions.length, 1);
    expect(sessions.first['name'], '测试会话');
    final msgs = await api.getMessages(conv.id);
    expect(msgs.length, 1);
    expect(msgs.first.content, '你好');
  });

  test('故事线与小说归属往返（story_line_id / novel_id 补漏回归）', () async {
    final api = ApiClient();
    // 小说 + 私有卡
    final novel = await api.createNovel(name: '测试小说', data: {});
    final card = await api.createCard({'name': '私有卡'}, novelId: novel);
    final conv = await api.createSession(mode: 'single', memberIds: const []);
    // 非主线消息 + 分线消息
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm_main',
          sessionId: conv.id,
          role: 'user',
          content: const Value('主线消息'),
          storyLineId: const Value('main'),
        ));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm_branch',
          sessionId: conv.id,
          role: 'user',
          content: const Value('分线消息'),
          storyLineId: const Value('line_b'),
        ));

    final backup = await api.exportAll();
    final backupJson = jsonDecode(backup) as Map<String, dynamic>;
    final exportedCards = (backupJson['cards'] as List).first as Map;
    expect(exportedCards['novel_id'], novel); // 此前缺失 → 私有卡变全局
    final exportedMsgs = backupJson['messages'] as List;
    expect(
      exportedMsgs.any((m) => (m as Map)['story_line_id'] == 'line_b'),
      isTrue,
    ); // 此前缺失 → 分线消息回退 main

    await api.importAll(backup);

    // 卡归属还原
    final cardRow = await (db.select(db.characterCards)
          ..where((t) => t.id.equals(card['id'] as String)))
        .getSingle();
    expect(cardRow.novelId, novel);
    // 消息故事线还原
    final branch = await (db.select(db.messages)
          ..where((t) => t.id.equals('m_branch')))
        .getSingle();
    expect(branch.storyLineId, 'line_b');
    final main = await (db.select(db.messages)
          ..where((t) => t.id.equals('m_main')))
        .getSingle();
    expect(main.storyLineId, 'main');
  });

  test('当前 schema 三张新增表导出导入并覆盖已有数据', () async {
    final api = ApiClient();
    final novel = await api.createNovel(name: '备份小说', data: {'k': 'v'});
    final chapter = await api.createChapter(
        novelId: novel, volume: '第一卷', title: '第一章', content: '正文');
    await db.into(db.actorStateTemplates).insert(
        ActorStateTemplatesCompanion.insert(
            id: 'template-1',
            name: '模板',
            description: const Value('模板说明'),
            systemJson: const Value('{"hp":10}')));
    final backup = await api.exportAll();
    final json = jsonDecode(backup) as Map<String, dynamic>;
    expect((json['scenarios'] as List), hasLength(1));
    expect((json['manuscript_chapters'] as List).single['id'], chapter);
    expect((json['actor_state_templates'] as List).single['id'], 'template-1');
    await db
        .into(db.scenarios)
        .insert(ScenariosCompanion.insert(id: 'stale-novel', name: '残留小说'));
    await db.into(db.actorStateTemplates).insert(
        ActorStateTemplatesCompanion.insert(
            id: 'stale-template', name: '残留模板'));
    await api.importAll(backup);
    expect((await api.listNovels()).map((e) => e['id']), [novel]);
    expect((await api.listChapters(novel)).single['content'], '正文');
    final templates = await db.select(db.actorStateTemplates).get();
    expect(templates.map((e) => e.id), ['template-1']);
  });

  test('importAll 非法版本抛异常', () async {
    final api = ApiClient();
    expect(() => api.importAll('{"version": 99}'), throwsException);
  });

  test('importAll 畸形 JSON 抛异常', () async {
    final api = ApiClient();
    expect(() => api.importAll('not json'), throwsException);
  });

  test('v14 journal 导出导入：终态可恢复，active run 显式 abandoned', () async {
    final api = ApiClient();
    final repository = TurnRepository(db);

    final committed = await repository.acquire(
      sessionId: 'journal-session',
      storyLineId: 'main',
      runId: 'journal-committed',
      ownerId: 'owner',
    );
    await repository.startAttempt(
      runId: committed.runId,
      ownerId: 'owner',
      attemptId: 'attempt-committed',
    );
    await repository.stageEffect(
      const TurnEffect(
        effectId: 'effect-committed',
        runId: 'journal-committed',
        attemptId: 'attempt-committed',
        storyLineId: 'main',
        kind: 'assistant_message',
        fingerprint: 'fingerprint-1',
      ),
      ownerId: 'owner',
    );
    await repository.beginCommit(
      runId: 'journal-committed',
      ownerId: 'owner',
      attemptId: 'attempt-committed',
    );
    await repository.commit(
      runId: 'journal-committed',
      ownerId: 'owner',
      attemptId: 'attempt-committed',
      baseRevision: committed.baseRevision,
    );
    await repository.appendEvents([
      const TurnEvent(
        runId: 'journal-committed',
        attemptId: 'attempt-committed',
        sessionId: 'journal-session',
        storyLineId: 'main',
        sequence: 0,
        baseRevision: TurnRevision(),
        kind: TurnEventKind.effectCommitted,
        semantics: TurnEventSemantics.committed,
      ),
      const TurnEvent(
        runId: 'journal-committed',
        attemptId: 'attempt-committed',
        sessionId: 'journal-session',
        storyLineId: 'main',
        sequence: 1,
        baseRevision: TurnRevision(),
        kind: TurnEventKind.turnCompleted,
        semantics: TurnEventSemantics.committed,
      ),
    ]);

    await repository.acquire(
      sessionId: 'journal-active-session',
      storyLineId: 'branch',
      runId: 'journal-active',
      ownerId: 'owner',
      leaseDuration: const Duration(minutes: 5),
    );
    await repository.startAttempt(
      runId: 'journal-active',
      ownerId: 'owner',
      attemptId: 'attempt-active',
    );
    await repository.stageEffect(
      const TurnEffect(
        effectId: 'effect-active',
        runId: 'journal-active',
        attemptId: 'attempt-active',
        storyLineId: 'branch',
        kind: 'assistant_message',
        fingerprint: 'fingerprint-active',
      ),
      ownerId: 'owner',
    );
    await repository.appendEvents([
      const TurnEvent(
        runId: 'journal-active',
        attemptId: 'attempt-active',
        sessionId: 'journal-active-session',
        storyLineId: 'branch',
        sequence: 0,
        baseRevision: TurnRevision(),
        kind: TurnEventKind.provisionalToken,
        semantics: TurnEventSemantics.provisional,
      ),
    ]);

    final backup = await api.exportAll();
    final backupJson = jsonDecode(backup) as Map<String, dynamic>;
    expect(backupJson['formatVersion'], 6);
    expect(backupJson['manifest'], isA<Map<String, dynamic>>());
    expect((backupJson['turn_runs'] as List), hasLength(2));
    expect((backupJson['turn_effects'] as List), hasLength(2));
    expect((backupJson['turn_events'] as List), hasLength(3));

    // Add a local ghost that is absent from the backup. Import must clear it.
    await repository.acquire(
      sessionId: 'local-only',
      storyLineId: 'main',
      runId: 'local-ghost',
      ownerId: 'owner',
    );
    await api.importAll(backup);

    expect((await repository.getRun('local-ghost')), isNull);
    expect((await repository.getRun('journal-committed'))?.phase,
        TurnRunPhase.committed);
    final active = await repository.getRun('journal-active');
    expect(active?.phase, TurnRunPhase.failed);
    expect(active?.errorCode, startsWith('backup_abandoned_'));
    expect(
        (await repository.getEffect(
            'journal-active', 'effect-active'))?['status'],
        'abandoned');
    expect((await repository.readCommittedEvents('journal-active')), isEmpty);
    expect((await repository.readCommittedEvents('journal-committed')),
        hasLength(2));

    // Re-importing the same backup keeps committed effect/event cardinality
    // stable; primary keys and the clear-first policy make this idempotent.
    await api.importAll(backup);
    expect((await repository.readEvents('journal-committed')), hasLength(2));
    expect(
        (await repository.getEffect(
            'journal-committed', 'effect-committed'))?['status'],
        'committed');
  });

  test('过期 active run 导入为 stale abandoned 且不保留可提交状态', () async {
    final api = ApiClient();
    final repository = TurnRepository(db);
    await repository.acquire(
      sessionId: 'stale-backup-session',
      storyLineId: 'main',
      runId: 'stale-backup-run',
      ownerId: 'owner',
      leaseDuration: const Duration(minutes: 5),
    );
    await repository.startAttempt(
      runId: 'stale-backup-run',
      ownerId: 'owner',
      attemptId: 'stale-backup-attempt',
    );
    await repository.stageEffect(
      const TurnEffect(
        effectId: 'stale-backup-effect',
        runId: 'stale-backup-run',
        attemptId: 'stale-backup-attempt',
        storyLineId: 'main',
        kind: 'assistant_message',
        fingerprint: 'stale-backup',
      ),
      ownerId: 'owner',
    );
    await repository.appendEvents([
      const TurnEvent(
        runId: 'stale-backup-run',
        attemptId: 'stale-backup-attempt',
        sessionId: 'stale-backup-session',
        storyLineId: 'main',
        sequence: 0,
        baseRevision: TurnRevision(),
        kind: TurnEventKind.provisionalToken,
        semantics: TurnEventSemantics.provisional,
      ),
    ]);
    final backup = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    final runs = backup['turn_runs'] as List;
    (runs.single as Map<String, dynamic>)['lease_expires_at'] = 0;

    await api.importAll(jsonEncode(backup));
    final run = await repository.getRun('stale-backup-run');
    expect(run?.phase, TurnRunPhase.failed);
    expect(run?.errorCode, 'backup_abandoned_stale_lease');
    expect(run?.leaseExpiresAt,
        lessThanOrEqualTo(DateTime.now().millisecondsSinceEpoch));
    final attempt = await db
        .customSelect(
          "SELECT phase, error_code FROM turn_attempts WHERE run_id = 'stale-backup-run'",
        )
        .getSingle();
    expect(attempt.read<String>('phase'), 'failed');
    expect(attempt.read<String>('error_code'), 'backup_abandoned_stale_lease');
    expect(
        (await repository.getEffect(
            'stale-backup-run', 'stale-backup-effect'))?['status'],
        'abandoned');
    expect(await repository.readCommittedEvents('stale-backup-run'), isEmpty);
  });

  test('旧 v1 备份无 journal 字段时清理本地 journal 并保持兼容', () async {
    final api = ApiClient();
    final repository = TurnRepository(db);
    await repository.acquire(
      sessionId: 'old-backup-session',
      storyLineId: 'main',
      runId: 'old-local-run',
      ownerId: 'owner',
    );
    final oldBackup = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    oldBackup.remove('formatVersion');
    oldBackup.remove('physicalSchemaVersion');
    removeV29SnapshotFields(oldBackup);
    for (final row in (oldBackup['conversations'] as List).cast<Map>()) {
      row.remove('strict_model_overrides');
    }
    oldBackup.remove('character_agent_bindings');
    oldBackup.remove('character_agent_states');
    oldBackup.remove('character_private_summaries');
    oldBackup.remove('effectiveHistoryDigestVersion');
    oldBackup.remove('effective_history_scopes');
    oldBackup.remove('conversation_public_summaries');
    oldBackup.remove('manifest');
    for (final key in const [
      'turn_session_revisions',
      'turn_story_revisions',
      'turn_runs',
      'turn_attempts',
      'turn_effects',
      'turn_events',
    ]) {
      oldBackup.remove(key);
    }
    await api.importAll(jsonEncode(oldBackup));
    expect((await repository.getRun('old-local-run')), isNull);
    expect(
      (await db
              .customSelect('SELECT COUNT(*) AS count FROM turn_runs')
              .getSingle())
          .read<int>('count'),
      0,
    );
  });

  test('畸形 journal fail closed 且不会删除原有 journal', () async {
    final api = ApiClient();
    final repository = TurnRepository(db);
    await repository.acquire(
      sessionId: 'malformed-session',
      storyLineId: 'main',
      runId: 'keep-run',
      ownerId: 'owner',
    );
    final malformed = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    final runs = malformed['turn_runs'] as List;
    runs.first['phase'] = 'provider_running_unknown';
    expect(() => api.importAll(jsonEncode(malformed)), throwsException);
    expect((await repository.getRun('keep-run'))?.phase, TurnRunPhase.created);
  });

  test('journal 中途校验失败时回滚业务表和旧 journal', () async {
    final api = ApiClient();
    final repository = TurnRepository(db);
    await api.createCard({'name': 'keep-card'});
    final run = await repository.acquire(
      sessionId: 'rollback-session',
      storyLineId: 'main',
      runId: 'rollback-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
      runId: 'rollback-run',
      ownerId: 'owner',
      attemptId: 'rollback-attempt',
    );
    await repository.beginCommit(
      runId: 'rollback-run',
      ownerId: 'owner',
      attemptId: 'rollback-attempt',
    );
    await repository.commit(
      runId: 'rollback-run',
      ownerId: 'owner',
      attemptId: 'rollback-attempt',
      baseRevision: run.baseRevision,
    );
    await repository.appendEvents([
      const TurnEvent(
        runId: 'rollback-run',
        attemptId: 'rollback-attempt',
        sessionId: 'rollback-session',
        storyLineId: 'main',
        sequence: 0,
        baseRevision: TurnRevision(),
        kind: TurnEventKind.turnCompleted,
        semantics: TurnEventSemantics.committed,
      ),
    ]);

    final malformed = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    final events = malformed['turn_events'] as List;
    (events.single as Map<String, dynamic>)['semantics'] = 'provisional';

    // Ensure the target backup differs from the current database so a partial
    // restore would be observable if transaction rollback regressed.
    await api.createCard({'name': 'local-only'});
    expect(() => api.importAll(jsonEncode(malformed)), throwsException);

    final cards = await api.listCards();
    expect(cards.map((card) => card.name),
        containsAll(<String>['keep-card', 'local-only']));
    expect((await repository.getRun('rollback-run'))?.phase,
        TurnRunPhase.committed);
    expect(await repository.readCommittedEvents('rollback-run'), hasLength(1));
  });

  test('listSessions 单查询返回每会话最后一条消息（C5 回归）', () async {
    final api = ApiClient();
    final convA = await api.createSession(
        mode: 'single', memberIds: const [], name: '会话A');
    final convB = await api.createSession(
        mode: 'single', memberIds: const [], name: '会话B');
    final convEmpty = await api.createSession(
        mode: 'single', memberIds: const [], name: '会话C');
    // 显式时间戳保证确定性（默认 currentDateAndTime 可能同毫秒）
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'a1',
          sessionId: convA.id,
          role: 'user',
          content: const Value('第一条'),
          createdAt: Value(DateTime(2026, 1, 1, 10, 0, 0)),
        ));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'a2',
          sessionId: convA.id,
          role: 'assistant',
          content: const Value('第二条'),
          createdAt: Value(DateTime(2026, 1, 1, 10, 0, 1)),
        ));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'b1',
          sessionId: convB.id,
          role: 'user',
          content: const Value('B消息'),
          createdAt: Value(DateTime(2026, 1, 1, 10, 0, 2)),
        ));

    final sessions = await api.listSessions();
    expect(sessions.length, 3);
    // 有消息的排前面、按最后时间倒序；每会话取最后一条
    expect(sessions[0]['id'], convB.id);
    expect(sessions[0]['last_message'], 'B消息');
    expect(sessions[1]['id'], convA.id);
    expect(sessions[1]['last_message'], '第二条');
    // 无消息会话排最后（isNull 与 drift 导出同名，用字面 null 比较）
    expect(sessions[2]['id'], convEmpty.id);
    expect(sessions[2]['last_message'], null);
    expect(sessions[2]['last_time'], null);
  });
}
