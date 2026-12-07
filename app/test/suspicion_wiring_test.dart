// M2-B4 T3 怀疑台账 + 真相揭示接线测试：运行时持久化 + 导演轮注入 +
// 知情者注入 + 隔离豁免 + 只读台账 JSON + 编剧台手动 reveal。
//
// 约束：怀疑只进导演 prompt（suspicionSectionForDirector），绝不进角色轮；
// 真相文本绝不进公开流，只按知情者注入；导演 LLM 产出 suspicion_updates
// 走 JSON 容错（解析失败跳过不抛）。
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/character_turn.dart'
    show GenerationEvents, cardDisplayName;
import 'package:muse_app/core/agent/director_agent.dart'
    show buildDirectorAgentTurnContext;
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/game_engine_structure.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/isolation.dart';
import 'package:muse_app/core/chat/suspicion.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';

void main() {
  group('M2-B4 suspicion runtime JSON（纯函数）', () {
    test('parse 空/坏数据 → [] 不抛错', () {
      expect(parseSuspicionRuntime(null), isEmpty);
      expect(parseSuspicionRuntime('bad'), isEmpty);
      expect(parseSuspicionRuntime({'suspicion': 'bad'}), isEmpty);
      expect(parseSuspicionRuntime([]), isEmpty);
      expect(parseRevealedTruthsRuntime(null), isEmpty);
      expect(parseRevealedTruthsRuntime({'revealed_truths': 'bad'}), isEmpty);
    });

    test('runtimeJson 往返 + parse 兼容裸 List', () {
      final entries = [
        SuspicionEntry(targetId: 'c1', value: 50, reason: '眼神躲闪'),
      ];
      final json = suspicionRuntimeJson(entries);
      expect(parseSuspicionRuntime({'suspicion': json}).first.value, 50);
      expect(parseSuspicionRuntime(json).first.targetId, 'c1');
      final truths = [
        RevealedTruth(
            charId: 'c1', text: '秘密', how: '目击', knowers: ['c2'], at: 1),
      ];
      final tjson = revealedTruthsRuntimeJson(truths);
      expect(
          parseRevealedTruthsRuntime({'revealed_truths': tjson}).first.text,
          '秘密');
      expect(parseRevealedTruthsRuntime(tjson).first.knowers, ['c2']);
    });

    test('ledgerJson 只含调度侧信息（无私密卡字段）', () {
      final ledger = suspicionLedgerJson(
        [SuspicionEntry(targetId: 'c1', value: 50, reason: '避重就轻')],
        idToName: {'c1': '小红'},
      );
      final raw = jsonEncode(ledger);
      expect(raw, isNot(contains('private')));
      expect(raw, isNot(contains('director_plan')));
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      expect(decoded['suspicion'].first['target_name'], '小红');
      expect(decoded['suspicion'].first['stage'], 'gossip');
    });
  });

  group('M2-B4 parseDirectorUpdate suspicion_updates JSON 容错', () {
    test('合法 JSON 解析出增量', () {
      final u = parseDirectorUpdate(
          '<director_update>\nbrief: b\nsuspicion_updates: [{"target": "小红", "change": 10, "reason": "r"}]\n</director_update>');
      expect(u, isNotNull);
      expect(u!.suspicionUpdates, hasLength(1));
      expect(u.suspicionUpdates.first.target, '小红');
      expect(u.suspicionUpdates.first.change, 10);
    });

    test('缺字段 → 空（不抛）', () {
      final u =
          parseDirectorUpdate('<director_update>\nbrief: b\n</director_update>');
      expect(u, isNotNull);
      expect(u!.suspicionUpdates, isEmpty);
    });

    test('非法 JSON → 空（不抛，不影响 brief）', () {
      final u = parseDirectorUpdate(
          '<director_update>\nbrief: b\nsuspicion_updates: 不是json\n</director_update>');
      expect(u, isNotNull);
      expect(u!.suspicionUpdates, isEmpty);
      expect(u.agentBrief, 'b');
    });

    test('非 List（对象）→ 空', () {
      final u = parseDirectorUpdate(
          '<director_update>\nbrief: b\nsuspicion_updates: {"target": "c1"}\n</director_update>');
      expect(u!.suspicionUpdates, isEmpty);
    });

    test('单项坏形状跳过该项', () {
      final u = parseDirectorUpdate(
          '<director_update>\nbrief: b\nsuspicion_updates: ["bad", {"target": "c1", "change": 5}]\n</director_update>');
      expect(u!.suspicionUpdates, hasLength(1));
      expect(u.suspicionUpdates.first.target, 'c1');
    });
  });

  group('M2-B4 writeSuspicion/loadSuspicion（内存库）', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    Future<String> insertSession() async {
      const id = 's_sus';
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
      expect(await loadSuspicion(db, sid), isEmpty);
      expect(await loadRevealedTruths(db, sid), isEmpty);
    });

    test('存取往返：写台账不碰 overrides 与 director 其余运行时', () async {
      final sid = await insertSession();
      await writeSuspicion(db, sid,
          [SuspicionEntry(targetId: 'c1', value: 50, reason: 'r')]);
      expect(await loadSuspicion(db, sid), hasLength(1));
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals(sid)))
          .getSingle();
      final structure = decodeGameEngineColumn(row.gameEngineConfig);
      expect((structure['config_overrides'] as Map)['choices_enabled'], true);
      final dir =
          (structure['runtime'] as Map<String, dynamic>)['director'] as Map;
      expect(dir['plan_status'], 'running');
      expect((dir['suspicion'] as List), hasLength(1));
    });

    test('结算落库：settleSuspicionFromDirector 写回 + 落台账行', () async {
      final sid = await insertSession();
      final events = _SusEvents();
      final update = DirectorUpdate(
        agentBrief: 'b',
        suspicionUpdates: const [
          SuspicionUpdateLike(target: '艾拉', change: 10, reason: '避重就轻'),
        ],
      );
      await settleSuspicionFromDirector(
        db,
        sessionId: sid,
        storyLineId: 'main',
        update: update,
        memberIds: const ['c1'],
        cards: {
          'c1': {'name': '艾拉', 'description': '女巫'}
        },
        suspicionSnapshot: const [],
        events: events,
      );
      final entries = await loadSuspicion(db, sid);
      expect(entries, hasLength(1));
      expect(entries.first.targetId, 'c1');
      expect(entries.first.value, 10);
      // 台账行持久化且只进玩家渲染（variant 旁路行，公开流查询滤除）
      final ledgerRows = await (db.select(db.messages)
            ..where((t) =>
                t.sessionId.equals(sid) & t.variant.equals('suspicion_ledger')))
          .get();
      expect(ledgerRows, hasLength(1));
      expect(events.ledgerContents, hasLength(1));
      final ledger =
          jsonDecode(events.ledgerContents.first) as Map<String, dynamic>;
      expect(ledger['suspicion'].first['target_name'], '艾拉');
    });

    test('错名整包跳过：不写回、不落行', () async {
      final sid = await insertSession();
      final events = _SusEvents();
      await settleSuspicionFromDirector(
        db,
        sessionId: sid,
        storyLineId: 'main',
        update: const DirectorUpdate(
          suspicionUpdates: [SuspicionUpdateLike(target: '陌生人', change: 10)],
        ),
        memberIds: const ['c1'],
        cards: {
          'c1': {'name': '艾拉'}
        },
        suspicionSnapshot: const [],
        events: events,
      );
      expect(await loadSuspicion(db, sid), isEmpty);
      expect(events.ledgerContents, isEmpty);
    });

    test('不存在的会话读写 no-op 不抛错', () async {
      expect(await loadSuspicion(db, 'nope'), isEmpty);
      await writeSuspicion(db, 'nope', []);
      await writeRevealedTruths(db, 'nope', []);
    });
  });

  group('M2-B4 导演注入含台账 / 角色轮隔离', () {
    test('导演回合槽含台账段（只进导演 prompt）', () {
      const config = DirectorConfig(enabled: true);
      final ctx = buildDirectorAgentTurnContext(
        config,
        suspicionEntries: [
          SuspicionEntry(targetId: 'c1', value: 50, reason: '避重就轻')
        ],
        idToName: {'c1': '小红'},
      );
      expect(ctx, contains('怀疑台账'));
      expect(ctx, contains('小红'));
    });

    test('角色轮不知情者无真相段', () {
      final truths = [
        RevealedTruth(
            charId: 'c1', text: '秘密A', how: '目击', knowers: ['c2'], at: 1),
      ];
      expect(truthsKnownBy(truths, 'c9'), isEmpty);
      expect(knownTruthsSection(truthsKnownBy(truths, 'c9')), '');
    });

    test('角色轮知情者有真相段', () {
      final truths = [
        RevealedTruth(
            charId: 'c1', text: '秘密A', how: '目击', knowers: ['c2'], at: 1),
      ];
      final section = knownTruthsSection(
          truthsKnownBy(truths, 'c2', idToName: {'c1': '阿甲'}));
      expect(section, contains('你已知道的真相'));
      expect(section, contains('秘密A'));
    });

    test('隔离豁免：知情者 ownTexts 含真相文本不抛', () {
      final truths = [
        RevealedTruth(
            charId: 'c1', text: '秘密A知情豁免', how: 'h', knowers: ['c2'], at: 1),
      ];
      final needles = ['秘密a知情豁免'];
      assertNoLeak(
        ['【你已知道的真相】秘密A知情豁免'],
        needles,
        label: 'character:c2',
        ownTexts: [cardPrivateText(null), ...truthTextsKnownBy(truths, 'c2')],
      );
    });

    test('角色名归一：settle 经显示名解析为 id', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: 's_name',
            mode: const Value('single'),
            memberIds: const Value('["c1"]'),
          ));
      await settleSuspicionFromDirector(
        db,
        sessionId: 's_name',
        storyLineId: 'main',
        update: const DirectorUpdate(
          suspicionUpdates: [SuspicionUpdateLike(target: '小红', change: 8)],
        ),
        memberIds: const ['c1'],
        cards: {
          'c1': {'name': '小红'}
        },
        suspicionSnapshot: const [],
      );
      final entries = await loadSuspicion(db, 's_name');
      expect(entries.first.targetId, 'c1');
      await db.close();
    });
  });

  group('M2-B4 编剧台 revealTruth（内存库 + ApiClient）', () {
    late AppDatabase db;

    setUp(() async {
      await Engine.initForTesting();
      db = Engine.instance.db;
    });

    tearDown(() async {
      Engine.reset();
    });

    Future<String> insertSessionWithCard() async {
      const sid = 's_reveal';
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: sid,
            mode: const Value('single'),
            memberIds: const Value('["c1","c2"]'),
          ));
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
            id: 'c1',
            name: '阿甲',
            data: const Value(
                '{"name":"阿甲","description":"d","private":"我是卧底潜伏多年"}'),
          ));
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
            id: 'c2',
            name: '小红',
            data: const Value('{"name":"小红","description":"d"}'),
          ));
      return sid;
    }

    test('硬门槛拒绝：怀疑值未达证实档', () async {
      final sid = await insertSessionWithCard();
      await writeSuspicion(db, sid,
          [SuspicionEntry(targetId: 'c1', value: 94, reason: 'r')]);
      final api = ApiClient();
      final res = await api.revealTruth(sid,
          targetCharId: 'c1', knowerNames: ['小红'], how: '亲眼所见');
      expect(res['ok'], isFalse);
      expect(res['error'], contains('证实'));
      expect(await loadRevealedTruths(db, sid), isEmpty);
    });

    test('达证实档通过：落库 + 快照含知情者', () async {
      final sid = await insertSessionWithCard();
      await writeSuspicion(db, sid,
          [SuspicionEntry(targetId: 'c1', value: 95, reason: 'r')]);
      final api = ApiClient();
      final res = await api.revealTruth(sid,
          targetCharId: 'c1', knowerNames: ['小红'], how: '亲眼所见');
      expect(res['ok'], isTrue);
      expect(res['merged'], isFalse);
      final truths = await loadRevealedTruths(db, sid);
      expect(truths, hasLength(1));
      expect(truths.first.knowers, ['c2']);
      expect(truths.first.text, contains('卧底'));
    });

    test('重复揭示合并知情者（文本保留首次快照）', () async {
      final sid = await insertSessionWithCard();
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
            id: 'c3',
            name: '阿强',
            data: const Value('{"name":"阿强","description":"d"}'),
          ));
      await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
          .write(const ConversationsCompanion(
              memberIds: Value('["c1","c2","c3"]')));
      await writeSuspicion(db, sid,
          [SuspicionEntry(targetId: 'c1', value: 100, reason: 'r')]);
      final api = ApiClient();
      await api.revealTruth(sid,
          targetCharId: 'c1', knowerNames: ['小红'], how: '旧');
      final res = await api.revealTruth(sid,
          targetCharId: 'c1', knowerNames: ['阿强'], how: '新');
      expect(res['ok'], isTrue);
      expect(res['merged'], isTrue);
      final truths = await loadRevealedTruths(db, sid);
      expect(truths, hasLength(1));
      expect(truths.first.knowers, containsAll(['c2', 'c3']));
      expect(truths.first.text, contains('卧底'));
    });

    test('clearTruth 撤回扩散', () async {
      final sid = await insertSessionWithCard();
      await writeSuspicion(db, sid,
          [SuspicionEntry(targetId: 'c1', value: 100, reason: 'r')]);
      final api = ApiClient();
      await api.revealTruth(sid,
          targetCharId: 'c1', knowerNames: ['小红'], how: 'h');
      expect(await loadRevealedTruths(db, sid), hasLength(1));
      await api.clearTruth(sid, 'c1');
      expect(await loadRevealedTruths(db, sid), isEmpty);
      // 不存在的 charId 静默 no-op
      await api.clearTruth(sid, 'cX');
    });

    test('getAuthorDeskContext 含 suspicion/truths 只读段', () async {
      final sid = await insertSessionWithCard();
      await writeSuspicion(db, sid,
          [SuspicionEntry(targetId: 'c1', value: 50, reason: '避重就轻')]);
      final api = ApiClient();
      final ctx = await api.getAuthorDeskContext(sid);
      final sus = ctx['suspicion'] as Map<String, dynamic>;
      expect((sus['suspicion'] as List).first['target_name'], '阿甲');
      expect(ctx['revealed_truths'], isEmpty);
    });
  });

  group('M2-B4 DirectorConfig suspicion/truths 运行时往返（防抹键）', () {
    test('directorRuntimeJson 空台账不落键，非空落键', () {
      final empty =
          directorRuntimeJson(const DirectorConfig(enabled: true));
      expect(empty.containsKey('suspicion'), isFalse);
      expect(empty.containsKey('revealed_truths'), isFalse);
      final filled = directorRuntimeJson(const DirectorConfig(
        enabled: true,
        suspicion: [
          SuspicionEntryLite(targetId: 'c1', value: 50, reason: 'r')
        ],
        revealedTruths: [
          RevealedTruthLite(
              charId: 'c1', text: '秘密', how: '目击', knowers: ['c2'], at: 1),
        ],
      ));
      expect((filled['suspicion'] as List), hasLength(1));
      expect((filled['revealed_truths'] as List), hasLength(1));
      final restored = DirectorConfig.fromJson({
        'enabled': true,
        ...filled,
      });
      expect(restored.suspicion.first.targetId, 'c1');
      expect(restored.revealedTruths.first.knowers, ['c2']);
    });

    test('normalizeGameEngineConfig 从用户配置剥离台账键', () {
      final cleaned = normalizeGameEngineConfig({
        'director': {
          'enabled': true,
          'suspicion': [
            {'targetId': 'c1', 'value': 50}
          ],
          'revealed_truths': [
            {
              'charId': 'c1',
              'text': 'X',
              'how': 'h',
              'knowers': ['c2'],
              'at': 1
            }
          ],
        },
      });
      expect(
          (cleaned['director'] as Map).containsKey('suspicion'), isFalse);
      expect(
          (cleaned['director'] as Map).containsKey('revealed_truths'),
          isFalse);
    });
  });

  group('M2-B4 cardDisplayName 供映射（回归）', () {
    test('顶层 name 优先', () {
      expect(cardDisplayName({'name': '艾拉'}, 'c1'), '艾拉');
      expect(cardDisplayName(null, 'c1'), 'c1');
    });
  });
}

class _SusEvents implements GenerationEvents {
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
  void onRelationshipLedger(String messageId, String content) {}

  @override
  void onSuspicionLedger(String messageId, String content) {
    ledgerContents.add(content);
  }
}
