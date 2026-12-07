// 剧场模式阶段 2（B6~B10）集成测试：
// - B10 检定双轨：骰子结果落 variant='dice_check' 旁路行（持久化、
//   只进玩家渲染、不进 turnHistory/模型上下文），onDiceResult 事件通知。
// - B9 状态台账：导演轮产出 → onDirectorLedger（瞬态，不落 messages）。
// - schema v12：v11 库 → messages.variant 列迁移。
// - B9 台账构造器单元语义（含 theater/超长拒收）。
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'test_ids.dart';
import 'support/pre_v26_memory_schema.dart';
import 'support/session_isolation_fixture.dart';

/// 记录事件序列（B10 onDiceResult / B9 onDirectorLedger 关注点）。
class _Stage2Events implements GenerationEvents {
  final diceResults = <Map<String, String>>[];
  final ledgers = <Map<String, dynamic>>[];

  @override
  void onDiceResult(String characterId, String messageId, String content) =>
      diceResults.add({
        'character_id': characterId,
        'message_id': messageId,
        'content': content,
      });

  @override
  void onMonologue(String characterId, String messageId, String content) {}

  @override
  void onDirectorLedger(String messageId, String content) =>
      ledgers.add(jsonDecode(content) as Map<String, dynamic>);

  @override
  void onSpeakerStart(String characterId, String characterName) {}

  @override
  void onToken(String characterId, String token) {}

  @override
  void onSpeakerEnd(String characterId, String messageId, String content) {}

  @override
  void onChoices(List<Map<String, String>> choices) {}

  @override
  void onError(String content) {}

  @override
  void onDone() {}

  @override
  void onContentRuleViolations(List<Map<String, dynamic>> violations) {}

  @override
  void onReview(String characterId, Map<String, dynamic> review) {}

  @override
  void onActorStateUpdate(List<Map<String, dynamic>> updates) {}

  @override
  void onRelationshipLedger(String messageId, String content) {}

  @override
  void onSuspicionLedger(String messageId, String content) {}
}

void main() {
  late AppDatabase db;

  setUp(() async {
    // ApiClient（备份测试）读 Engine.instance.db，统一走 forTesting 单例。
    await Engine.initForTesting();
    db = Engine.instance.db;
  });

  tearDown(() async {
    Engine.reset();
  });

  Future<String> createSession({String? gameEngineConfig}) async {
    final id = testId('s');
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: id,
          memberIds: const Value('["c1"]'),
          speakerStrategy: const Value('manual'),
          gameEngineConfig: Value(gameEngineConfig),
        ));
    return id;
  }

  /// mock provider 回声上一条消息——把协议标签放进用户输入即可让
  /// 助手回复携带标签（mock 无需真实 LLM）。
  Future<List<SpeakerResult>> runTurn(String sid, String content,
      [_Stage2Events? events]) async {
    return handleUser(
      db,
      sessionId: sid,
      content: content,
      cards: {
        'c1': {'name': '艾拉', 'description': '女巫'}
      },
      events: events,
      defaultProvider: 'mock',
    );
  }

  group('B10 检定双轨（variant 旁路行）', () {
    test('骰子结果落 variant 行：正文不含骰子数学、事件通知、上下文过滤', () async {
      final sid = await createSession(gameEngineConfig:
          '{"dice_check_enabled": true}');
      final events = _Stage2Events();
      await runTurn(sid, '<dice_check>\n'
          'action: 攻击石门\n'
          'intent: 打开通道\n'
          'challenge: 石门坚固\n'
          'cost: 虎口震裂\n'
          'difficulty: normal\n'
          '</dice_check>', events);

      final msgs = await (db.select(db.messages)
            ..where((t) => t.sessionId.equals(sid))
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .get();

      // 3 行：user / assistant（正文）/ dice_check 旁路行
      expect(msgs, hasLength(3));
      final assistant = msgs[1];
      expect(assistant.role, 'assistant');
      expect(assistant.variant, isNull);
      // 正文不再携带骰子数学（旧行为 append 进 full → 落库 → 进下轮 prompt）
      expect(assistant.content, isNot(contains('检定结果')));
      expect(assistant.content, isNot(contains('🎲')));
      expect(assistant.content, isNot(contains('<dice_check>')));

      final diceRow = msgs[2];
      expect(diceRow.variant, 'dice_check');
      expect(diceRow.role, 'assistant');
      expect(diceRow.characterId, 'c1');
      expect(diceRow.content, contains('🎲'));
      expect(diceRow.content, contains('检定结果'));
      expect(diceRow.groupId, isNull); // 旁路行不参与分支

      // 事件通知：onDiceResult 与旁路行一一对应
      expect(events.diceResults, hasLength(1));
      expect(events.diceResults.first['message_id'], diceRow.id);
      expect(events.diceResults.first['content'], diceRow.content);

      // 上下文读取方（与 generation_handler 相同过滤式）不取旁路行
      final ctxRows = await (db.select(db.messages)
            ..where((t) =>
                t.sessionId.equals(sid) & t.variant.isNull()))
          .get();
      expect(ctxRows, hasLength(2)); // user + assistant
    });

    test('无检定请求时不落旁路行、不发事件', () async {
      final sid = await createSession(gameEngineConfig:
          '{"dice_check_enabled": true}');
      final events = _Stage2Events();
      await runTurn(sid, '普通对话，没有检定。');
      final msgs = await (db.select(db.messages)
            ..where((t) => t.sessionId.equals(sid)))
          .get();
      expect(msgs, hasLength(2)); // user + assistant
      expect(events.diceResults, isEmpty);
    });
  });

  group('B9 状态台账（engine 事件）', () {
    test('旧流程导演更新 → onDirectorLedger（brief_updated 标记）', () async {
      final sid = await createSession(
          gameEngineConfig: '{"director": {"enabled": true}}');
      final events = _Stage2Events();
      await runTurn(sid, '<director_update>\n'
          'brief: 艾拉察觉石门后有低语声\n'
          '</director_update>', events);

      expect(events.ledgers, hasLength(1));
      final ledger = events.ledgers.first;
      expect(ledger['brief_updated'], isTrue);
      expect(ledger['plan_updated'], isFalse);
      expect(ledger['world_state_updated'], isFalse);
      expect(ledger.containsKey('world_cursor'), isFalse);
      expect(ledger['events'], isEmpty);

      // B9 1a：台账落 variant='director_ledger' 旁路行（持久化、只渲染）
      final msgs = await (db.select(db.messages)
            ..where((t) => t.sessionId.equals(sid))
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .get();
      expect(msgs, hasLength(3)); // user + assistant 正文 + 台账行
      final ledgerRow = msgs[2];
      expect(ledgerRow.variant, 'director_ledger');
      final ledgerFromRow =
          jsonDecode(ledgerRow.content) as Map<String, dynamic>;
      expect(ledgerFromRow['brief_updated'], isTrue);

      // 上下文过滤式不取台账行
      final ctxRows = await (db.select(db.messages)
            ..where((t) =>
                t.sessionId.equals(sid) & t.variant.isNull()))
          .get();
      expect(ctxRows, hasLength(2));
    });

    test('旧流程游标更新 → 台账携带 world_cursor', () async {
      final sid = await createSession(
          gameEngineConfig: '{"director": {"enabled": true}}');
      final events = _Stage2Events();
      await runTurn(sid, '<director_update>\n'
          'current_event: 石门轰然洞开\n'
          'current_location: 遗迹前厅\n'
          '</director_update>', events);

      expect(events.ledgers, hasLength(1));
      final cursor = events.ledgers.first['world_cursor'] as Map;
      expect(cursor['current_event'], '石门轰然洞开');
      expect(cursor['current_location'], '遗迹前厅');
      // 台账行落库
      final allRows = await (db.select(db.messages)
            ..where((t) => t.sessionId.equals(sid) &
                t.variant.equals('director_ledger')))
          .get();
      expect(allRows, hasLength(1));

      // 游标随 runtime.director 持久化（writeDirectorRuntime → 列）
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals(sid)))
          .getSingle();
      final runtime =
          decodeGameEngineColumn(row.gameEngineConfig)['runtime']
              as Map<String, dynamic>;
      final director = runtime['director'] as Map<String, dynamic>;
      expect(director['current_event'], '石门轰然洞开');
      expect(director['current_location'], '遗迹前厅');
    });
  });

  group('B9 台账构造器（directorLedgerJson）', () {
    test('plan 应用 / 拒收 / theater 三态', () {
      const before = DirectorConfig(enabled: true, directorPlan: '旧');
      final applied = directorLedgerJson(
        before: before,
        after: applyDirectorUpdate(
            before, const DirectorUpdate(directorPlan: '新')),
        update: const DirectorUpdate(directorPlan: '新'),
      );
      expect(applied['plan_updated'], isTrue);
      expect(applied['plan_rejected'], isFalse);

      final overlong = 'x' * (directorPlanMaxChars + 1);
      final rejected = directorLedgerJson(
        before: before,
        after: applyDirectorUpdate(before, DirectorUpdate(directorPlan: overlong)),
        update: DirectorUpdate(directorPlan: overlong),
      );
      expect(rejected['plan_updated'], isFalse);
      expect(rejected['plan_rejected'], isTrue);

      const theater = DirectorConfig(
        enabled: true,
        knowledgeMode: DirectorKnowledgeMode.theater,
      );
      final theaterLedger = directorLedgerJson(
        before: theater,
        after: applyDirectorUpdate(
            theater, const DirectorUpdate(directorPlan: '不该被写')),
        update: const DirectorUpdate(directorPlan: '不该被写'),
      );
      expect(theaterLedger['plan_updated'], isFalse);
      expect(theaterLedger['plan_rejected'], isFalse);
    });

    test('事件变更只记被接受的部分', () {
      const before = DirectorConfig(
        enabled: true,
        turnsSinceReview: 4,
        events: [
          DirectorEvent(id: 'legal', name: '合法事件'),
          DirectorEvent(
              id: 'resolved',
              name: '已结束',
              status: DirectorEventStatus.resolved),
        ],
      );
      final after = applyDirectorUpdate(
        before,
        const DirectorUpdate(eventChanges: [
          DirectorEventChange(eventId: 'legal', action: 'activate', note: '开演'),
          DirectorEventChange(eventId: 'resolved', action: 'advance'),
          DirectorEventChange(eventId: 'ghost', action: 'activate'),
        ]),
      );
      final ledger = directorLedgerJson(
        before: before,
        after: after,
        update: const DirectorUpdate(eventChanges: [
          DirectorEventChange(eventId: 'legal', action: 'activate', note: '开演'),
          DirectorEventChange(eventId: 'resolved', action: 'advance'),
          DirectorEventChange(eventId: 'ghost', action: 'activate'),
        ]),
      );
      final events = ledger['events'] as List;
      expect(events, hasLength(1));
      expect(events.first['event_id'], 'legal');
      expect(events.first['action'], 'activate');
      expect(events.first['note'], '开演');
    });
  });

  group('schema v12 迁移（v11 → variant 列）', () {
    late Directory tmpDir;
    late String dbPath;

    setUp(() {
      tmpDir = Directory.systemTemp.createTempSync('muse_v12_migration');
      dbPath = '${tmpDir.path}/muse.db';
    });

    tearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    /// 手工建 v11 形状库（messages 无 variant 列），user_version=11。
    void createV11Database() {
      final sdb = sqlite3.sqlite3.open(dbPath);
      sdb.execute('''
        CREATE TABLE conversations (
          id TEXT NOT NULL PRIMARY KEY,
          name TEXT NOT NULL DEFAULT '',
          novel_id TEXT NULL,
          mode TEXT NOT NULL DEFAULT 'single',
          member_ids TEXT NOT NULL DEFAULT '[]',
          speaker_strategy TEXT NOT NULL DEFAULT 'manual',
          auto_continue INTEGER NOT NULL DEFAULT 0,
          rotation_index INTEGER NOT NULL DEFAULT 0,
          model_override TEXT NULL,
          params TEXT NULL,
          memory TEXT NULL,
          worldbook TEXT NOT NULL DEFAULT '[]',
          worldbook_state TEXT NULL,
          worldbook_ids TEXT NOT NULL DEFAULT '[]',
          game_engine_config TEXT NULL,
          actor_state TEXT NULL,
          story_lines TEXT NULL,
          created_at INTEGER NOT NULL
        );
        CREATE TABLE messages (
          id TEXT NOT NULL PRIMARY KEY,
          session_id TEXT NOT NULL,
          role TEXT NOT NULL,
          character_id TEXT NULL,
          content TEXT NOT NULL DEFAULT '',
          model_id TEXT NULL,
          provenance TEXT NULL,
          group_id TEXT NULL,
          version INTEGER NOT NULL DEFAULT 0,
          is_selected INTEGER NOT NULL DEFAULT 1,
          story_line_id TEXT NOT NULL DEFAULT 'main',
          created_at INTEGER NOT NULL
        );
      ''');
      final stmt = sdb.prepare(
          'INSERT INTO messages (id, session_id, role, content, created_at) '
          'VALUES (?, ?, ?, ?, ?)');
      stmt.execute(['m1', 's1', 'user', '旧消息', 1700000000]);
      stmt.dispose();
      sdb.execute(createPreV26Memories);
      sdb.execute('PRAGMA user_version = 11');
      sdb.dispose();
    }

    test('v11 → v12：messages 加 variant 列，旧数据原样保留', () async {
      createV11Database();

      final migrated = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
      addTearDown(() => migrated.close());

      final cols =
          await migrated.customSelect('PRAGMA table_info(messages)').get();
      final names = cols.map((r) => r.read<String>('name')).toSet();
      expect(names.contains('variant'), isTrue);

      // 旧行可读，variant 为 null（公开消息）
      final old = await (migrated.select(migrated.messages)
            ..where((t) => t.id.equals('m1')))
          .getSingle();
      expect(old.content, '旧消息');
      expect(old.variant, isNull);

      // 新写入可带 variant，过滤式取公开行不含旁路行
      await migrated.into(migrated.messages).insert(MessagesCompanion.insert(
            id: 'm2',
            sessionId: 's1',
            role: 'assistant',
            content: const Value('🎲 检定结果'),
            variant: const Value('dice_check'),
            createdAt: Value(DateTime.fromMillisecondsSinceEpoch(
                1700000001 * 1000)), // 自建表无 SQL 默认值，显式给
          ));
      final publicRows = await (migrated.select(migrated.messages)
            ..where((t) => t.variant.isNull()))
          .get();
      expect(publicRows.map((r) => r.id), ['m1']);

      final version =
          await migrated.customSelect('PRAGMA user_version').getSingle();
      // ≥12 即可：v13 起迁移链继续走 manuscript_chapters 建表，最终落到
      // 当前 schemaVersion（此处只验 v12 语义，版本号不断言精确值）。
      expect(version.read<int>('user_version'), greaterThanOrEqualTo(12));
    });
  });

  group('B10 备份往返（variant 字段）', () {
    test('exportAll 带出 variant，importAll 还原旁路行', () async {
      final sid = await createSession();
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'm_pub',
            sessionId: sid,
            role: 'assistant',
            content: const Value('正文'),
          ));
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'm_dice',
            sessionId: sid,
            role: 'assistant',
            content: const Value('🎲 检定结果'),
            variant: const Value('dice_check'),
          ));

      final api = legacyChatApi(Engine.instance.db);
      final backup = await api.exportAll();
      final backupJson = jsonDecode(backup) as Map<String, dynamic>;
      final msgs = backupJson['messages'] as List;
      final diceEntry =
          msgs.firstWhere((m) => (m as Map)['id'] == 'm_dice') as Map;
      expect(diceEntry['variant'], 'dice_check');
      final pubEntry = msgs.firstWhere((m) => (m as Map)['id'] == 'm_pub') as Map;
      expect(pubEntry.containsKey('variant'), isFalse); // 缺省键不产生

      // 清库 → 导入 → 旁路行还原
      await api.importAll(backup);
      final restored = await (db.select(db.messages)
            ..where((t) => t.id.equals('m_dice')))
          .getSingle();
      expect(restored.variant, 'dice_check');
      expect(restored.content, '🎲 检定结果');
      final restoredPub = await (db.select(db.messages)
            ..where((t) => t.id.equals('m_pub')))
          .getSingle();
      expect(restoredPub.variant, isNull);
    });
  });
}
