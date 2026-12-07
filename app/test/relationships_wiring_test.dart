// M2-B2 T2 关系系统接线测试：运行时持久化 + 回合末评估 + 台账卡 JSON。
//
// 约束：只用规则兜底（不调 LLM，mock provider）；只基于公开文本；
// 台账卡只读（本文件只断言 JSON 形状与落库行为，不测 widget）。
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/chat/character_turn.dart'
    show GenerationEvents, SpeakerResult;
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/game_engine_structure.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/relationships.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'test_ids.dart';

void main() {
  group('M2-B2 relationships runtime JSON（纯函数）', () {
    test('parse 空/坏数据 → [] 不抛错', () {
      expect(parseRelationshipsRuntime(null), isEmpty);
      expect(parseRelationshipsRuntime('bad'), isEmpty);
      expect(parseRelationshipsRuntime({'relationships': 'bad'}), isEmpty);
      expect(parseRelationshipsRuntime([]), isEmpty);
    });

    test('runtimeJson 往返 + parse 兼容裸 List', () {
      final rels = <Relationship>[
        Relationship(
            from: 'c1',
            to: 'c2',
            affinity: 80,
            stage: stageFromAffinity(80),
            recentEvent: '一起看星星'),
      ];
      final json = relationshipsRuntimeJson(rels);
      expect(
          parseRelationshipsRuntime({'relationships': json}).first.affinity,
          80);
      // 裸 List（历史形状容忍）
      expect(parseRelationshipsRuntime(json).first.stage, '恋人');
    });

    test('ledgerJson 只含公开侧信息（无私密卡字段）', () {
      final rels = <Relationship>[
        Relationship(
            from: 'c1', to: 'c2', affinity: 27, stage: stageFromAffinity(27)),
      ];
      const deltas = [
        RelationshipDelta(from: 'c1', to: 'c2', delta: 2, event: '公开互动中流露善意'),
      ];
      final ledger = relationshipLedgerJson(rels, deltas,
          idToName: {'c1': '艾拉', 'c2': '小红'});
      final raw = jsonEncode(ledger);
      expect(raw, isNot(contains('private')));
      expect(raw, isNot(contains('director_plan')));
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      expect(decoded['relationships'].first['from_name'], '艾拉');
      expect(decoded['deltas'].first['delta'], 2);
    });
  });

  group('M2-B2 writeRelationships/loadRelationships（内存库）', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    Future<String> insertSession() async {
      const id = 's_rel';
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: id,
            mode: const Value('single'),
            memberIds: const Value('["c1"]'),
            gameEngineConfig: Value(jsonEncode({
              'config_overrides': {'choices_enabled': true},
              'runtime': {
                'director': {'plan_status': 'running'}
              },
            })),
          ));
      return id;
    }

    test('空会话读出 []', () async {
      final sid = await insertSession();
      expect(await loadRelationships(db, sid), isEmpty);
    });

    test('写关系不碰 config_overrides 与 director 运行时', () async {
      final sid = await insertSession();
      await writeRelationships(db, sid, [
        Relationship(
            from: 'c1', to: 'c2', affinity: 30, stage: stageFromAffinity(30)),
      ]);
      expect(await loadRelationships(db, sid), hasLength(1));
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals(sid)))
          .getSingle();
      final structure = decodeGameEngineColumn(row.gameEngineConfig);
      expect(
          (structure['config_overrides'] as Map)['choices_enabled'], true);
      expect(
          (structure['runtime'] as Map<String, dynamic>)['director']
              ['plan_status'],
          'running');
      expect(
          ((structure['runtime'] as Map)['relationships'] as List),
          hasLength(1));
    });

    test('不存在的会话读写 no-op 不抛错', () async {
      expect(await loadRelationships(db, 'nope'), isEmpty);
      await writeRelationships(db, 'nope', []);
    });
  });

  group('M2-B2 evaluateRelationshipsEndOfRound（规则兜底直调）', () {
    test('积极文本 → delta 并归一玩家哨兵', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      const sid = 's_direct';
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: sid,
            mode: const Value('single'),
            memberIds: const Value('["c1"]'),
          ));
      final events = _RelEvents();
      // 玩家"谢谢" + 角色回显"谢谢"：both 命中积极词 → 成对 delta。
      await evaluateRelationshipsEndOfRound(
        db,
        sessionId: sid,
        storyLineId: 'main',
        memberIds: const ['c1'],
        cards: {
          'c1': {'name': '艾拉', 'description': '女巫'}
        },
        playerText: '谢谢你的帮助',
        results: [
          SpeakerResult(
              characterId: 'c1',
              messageId: 'm1',
              content: '谢谢你，我们一起加油',
              modelName: 'mock'),
        ],
        events: events,
      );
      final rels = await loadRelationships(db, sid);
      expect(rels, hasLength(1));
      expect(rels.first.affinity, greaterThan(25));
      expect(events.ledgerContents, hasLength(1));
      await db.close();
    });

    test('单发言者（纯玩家自言）→ 静默无 delta', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      const sid = 's_solo';
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: sid,
            mode: const Value('single'),
            memberIds: const Value('["c1"]'),
          ));
      await evaluateRelationshipsEndOfRound(
        db,
        sessionId: sid,
        storyLineId: 'main',
        memberIds: const ['c1'],
        cards: {
          'c1': {'name': '艾拉'}
        },
        playerText: '谢谢你',
        results: const <SpeakerResult>[],
      );
      expect(await loadRelationships(db, sid), isEmpty);
      await db.close();
    });
  });

  group('M2-B2 handleUser 回合末评估（mock，不调 LLM）', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    Future<String> createSession() async {
      final id = testId('s_e2e');
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: id,
            mode: const Value('single'),
            memberIds: const Value('["c1"]'),
            speakerStrategy: const Value('manual'),
          ));
      return id;
    }

    Future<int> ledgerCount(String sid) async {
      final rows = await (db.select(db.messages)
            ..where((t) =>
                t.sessionId.equals(sid) &
                t.variant.equals('relationship_ledger')))
          .get();
      return rows.length;
    }

    test('积极互动 → 持久化 + 落台账行 + 触发事件', () async {
      final sid = await createSession();
      final events = _RelEvents();
      await handleUser(
        db,
        sessionId: sid,
        content: '谢谢你的帮助',
        cards: {
          'c1': {'name': '艾拉', 'description': '女巫'}
        },
        events: events,
        defaultProvider: 'mock',
      );
      // 玩家"谢谢" + mock 助手回显（含"谢谢"）→ 规则兜底 +2
      final rels = await loadRelationships(db, sid);
      expect(rels, hasLength(1));
      expect(rels.first.affinity, 27); // 25 + 2
      // 台账行持久化且只进玩家渲染（variant 旁路行，公开流查询滤除）
      expect(await ledgerCount(sid), 1);
      final ctxRows = await (db.select(db.messages)
            ..where((t) =>
                t.sessionId.equals(sid) & t.variant.isNull()))
          .get();
      expect(ctxRows.where((m) => m.variant == 'relationship_ledger'),
          isEmpty);
      expect(events.ledgerContents, hasLength(1));
      final ledger =
          jsonDecode(events.ledgerContents.first) as Map<String, dynamic>;
      expect(ledger['deltas'].first['delta'], 2);
    });

    test('无情绪信号 → 静默（不写回、不落行）', () async {
      final sid = await createSession();
      await handleUser(
        db,
        sessionId: sid,
        content: '今天天气不错',
        cards: {
          'c1': {'name': '艾拉', 'description': '女巫'}
        },
        defaultProvider: 'mock',
      );
      expect(await loadRelationships(db, sid), isEmpty);
      expect(await ledgerCount(sid), 0);
    });

    test('第二轮无变化不追加台账行（幂等静默）', () async {
      final sid = await createSession();
      await handleUser(
        db,
        sessionId: sid,
        content: '谢谢你的帮助',
        cards: {
          'c1': {'name': '艾拉', 'description': '女巫'}
        },
        defaultProvider: 'mock',
      );
      expect(await ledgerCount(sid), 1);
      await handleUser(
        db,
        sessionId: sid,
        content: '今天天气不错',
        cards: {
          'c1': {'name': '艾拉', 'description': '女巫'}
        },
        defaultProvider: 'mock',
      );
      expect(await ledgerCount(sid), 1); // 无新增
    });

    test('取消时跳过评估（不落行）', () async {
      final sid = await createSession();
      final cancel = CancelToken()..cancel();
      await handleUser(
        db,
        sessionId: sid,
        content: '谢谢你的帮助',
        cards: {
          'c1': {'name': '艾拉', 'description': '女巫'}
        },
        defaultProvider: 'mock',
        cancelToken: cancel,
      );
      expect(await ledgerCount(sid), 0);
    });
  });
}

class _RelEvents implements GenerationEvents {
  final ledgerContents = <String>[];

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
  void onDiceResult(String characterId, String messageId, String content) {}

  @override
  void onMonologue(String characterId, String messageId, String content) {}

  @override
  void onDirectorLedger(String messageId, String content) {}

  @override
  void onRelationshipLedger(String messageId, String content) {
    ledgerContents.add(content);
  }

  @override
  void onSuspicionLedger(String messageId, String content) {}
}
