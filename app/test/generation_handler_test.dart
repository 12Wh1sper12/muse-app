// generation_handler.dart 集成测试：完整一轮对话编排。
//
// 用 Mock provider（defaultProvider='mock'），验证消息落库、会话世界书命中、
// 导演注入、跨会话记忆、事件序列。
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/isolation.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/memory_vec.dart';
import 'test_ids.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Future<Map<String, dynamic>> assistantProvenance(String sid) async {
    final msgs = await (db.select(db.messages)
          ..where((t) => t.sessionId.equals(sid) & t.role.equals('assistant')))
        .get();
    return jsonDecode(msgs.first.provenance!) as Map<String, dynamic>;
  }

  Future<String> createSession({
    String mode = 'single',
    List<String> memberIds = const ['c1'],
    String strategy = 'manual',
    String? worldbook,
    String? gameEngineConfig,
    String? params,
    List<String>? worldbookIds,
  }) async {
    final id = testId('s');
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: id,
          mode: Value(mode),
          memberIds: Value(memberIds.isEmpty
              ? '[]'
              : '["${memberIds.join('","')}"]'),
          speakerStrategy: Value(strategy),
          worldbook: Value(worldbook ?? '[]'),
          gameEngineConfig: Value(gameEngineConfig),
          params: Value(params),
          worldbookIds: Value(jsonEncode(worldbookIds ?? [])),
        ));
    return id;
  }

  Future<void> createCard(String id, Map<String, dynamic> card) async {
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: id,
          name: card['name']?.toString() ?? id,
          data: Value(jsonEncode(card)),
        ));
  }

  test('完整一轮：用户+助手消息落库，事件序列正确', () async {
    final sid = await createSession();
    await createCard('c1', {'name': '艾拉', 'description': '女巫'});

    final events = <String>[];
    final results = await handleUser(
      db,
      sessionId: sid,
      content: '你好，艾拉',
      cards: {'c1': {'name': '艾拉', 'description': '女巫'}},
      events: _RecordingEvents(events),
      defaultProvider: 'mock',
    );

    // 事件序列
    expect(events, contains('speaker_start'));
    expect(events, contains('speaker_end'));
    expect(events, contains('done'));
    expect(events, isNot(contains('error')));

    // 消息落库
    final msgs = await db.select(db.messages).get();
    expect(msgs.length, 2);
    expect(msgs[0].role, 'user');
    expect(msgs[0].content, '你好，艾拉');
    expect(msgs[1].role, 'assistant');
    expect(msgs[1].content, contains('[mock:'));

    // 结果
    expect(results.length, 1);
    expect(results.first.characterId, 'c1');
  });

  test('会话世界书命中：provenance 记录 session_worldbook', () async {
    final sid = await createSession(
      worldbook:
          '[{"keys":["城堡"],"content":"城堡设定","enabled":true,"order":10}]',
    );
    await createCard('c1', {'name': '艾拉', 'description': '女巫'});

    await handleUser(
      db,
      sessionId: sid,
      content: '我走进城堡',
      cards: {'c1': {'name': '艾拉', 'description': '女巫'}},
      defaultProvider: 'mock',
    );

    final msgs = await db.select(db.messages).get();
    final assistant = msgs.firstWhere((m) => m.role == 'assistant');
    final prov = jsonDecode(assistant.provenance!) as Map<String, dynamic>;
    final sessionWb = prov['session_worldbook'] as List;
    expect(sessionWb, isNotEmpty); // 城堡命中
    expect(sessionWb.first, contains('城堡'));
  });

  test('T0-4: pooled 策略——上一轮已发言者不再首发（spokenSinceUser 生效）', () async {
    final sid = await createSession(
      strategy: 'pooled',
      memberIds: ['c1', 'c2'],
    );
    await createCard('c1', {'name': '艾拉', 'description': '女巫'});
    await createCard('c2', {'name': '库恩', 'description': '黑猫'});

    // 预置上一轮：user 消息 + c1 的 assistant 回复（时间递增，避免同毫秒乱序）
    final t0 = DateTime.now().subtract(const Duration(seconds: 10));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm1_$sid',
          sessionId: sid,
          role: 'user',
          content: const Value('你们好'),
          createdAt: Value(t0),
        ));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm2_$sid',
          sessionId: sid,
          role: 'assistant',
          characterId: const Value('c1'),
          content: const Value('你好~'),
          createdAt: Value(t0.add(const Duration(seconds: 1))),
        ));

    final results = await handleUser(
      db,
      sessionId: sid,
      content: '继续聊',
      cards: {
        'c1': {'name': '艾拉', 'description': '女巫'},
        'c2': {'name': '库恩', 'description': '黑猫'},
      },
      events: _RecordingEvents([]),
      defaultProvider: 'mock',
    );

    // spokenSinceUser 应含 c1（上一轮已说）→ unspoken=[c2] → 首发必 c2
    expect(results, hasLength(1));
    expect(results.first.characterId, 'c2');
  });

  test('导演指令注入：director 配置被用于组装（provenance 无字段但 message 正常）', () async {
    final sid = await createSession(
      // v11：导演配置经 config_overrides 写入（director 用户字段）
      gameEngineConfig: jsonEncode({
        'config_overrides': {
          'director': {
            'enabled': true,
            'director_content': '让冲突升级',
            'review_interval': 1,
          },
        },
        'runtime': <String, dynamic>{},
      }),
    );
    await createCard('c1', {'name': '艾拉', 'description': '女巫'});

    final events = <String>[];
    await handleUser(
      db,
      sessionId: sid,
      content: '继续',
      cards: {'c1': {'name': '艾拉', 'description': '女巫'}},
      events: _RecordingEvents(events),
      defaultProvider: 'mock',
    );
    expect(events, isNot(contains('error')));
    final msgs = await db.select(db.messages).get();
    expect(msgs.where((m) => m.role == 'assistant').length, 1);
  });

  test('F1: 默认系统 bootstrap——从成员卡派生 actor_state（含 story_context）', () async {
    final sid = await createSession(
      gameEngineConfig: jsonEncode({
        'config_overrides': {'actor_state_enabled': true},
        'runtime': <String, dynamic>{},
      }),
    );
    await createCard('c1', {'name': '艾拉', 'description': '女巫'});
    await createCard('c2', {'name': '库恩', 'description': '黑猫'});

    await handleUser(
      db,
      sessionId: sid,
      content: '你们好',
      cards: {
        'c1': {'name': '艾拉', 'description': '女巫'},
        'c2': {'name': '库恩', 'description': '黑猫'},
      },
      defaultProvider: 'mock',
    );

    // actor_state 列应含真实 actor（修复前为空 map 空转）
    final conv = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    expect(conv.actorState, isNotNull);
    final actorState = jsonDecode(conv.actorState!) as Map<String, dynamic>;
    final actors = actorState['actors'] as Map<String, dynamic>;
    expect(actors.keys, containsAll(['c1', 'c2', 'story_context']));
    final c1 = actors['c1'] as Map<String, dynamic>;
    expect(c1['name'], '艾拉');
    expect(c1['template_id'], 'npc');
    expect((c1['state'] as Map)['name'], '艾拉');
    final sc = actors['story_context'] as Map<String, dynamic>;
    expect(sc['template_id'], 'story_context');
  });

  test('剧场模式 A2/A3：私密不误伤正常轮 + 产出后 warn 留痕', () async {
    final sid = await createSession(strategy: 'manual', memberIds: ['c1', 'c2']);
    const cards = {
      'c1': {'name': '艾拉', 'private': '真实身份是卧底警察'},
      'c2': {'name': '库恩', 'private': '左手的旧伤是伪造的'},
    };
    await createCard('c1', cards['c1']!);
    await createCard('c2', cards['c2']!);

    // 正常轮（c2 发言，mock 回复不含 c1 私密）→ 不抛 + provenance 无 leak_warnings
    await handleUser(
      db,
      sessionId: sid,
      content: '晚上好',
      speakerOverride: 'c2',
      cards: cards,
      defaultProvider: 'mock',
    );
    var msgs = await (db.select(db.messages)
          ..where((t) => t.sessionId.equals(sid) & t.role.equals('assistant')))
        .get();
    var prov = jsonDecode(msgs.last.provenance!) as Map<String, dynamic>;
    expect(prov.containsKey('leak_warnings'), isFalse);

    // 泄漏 warn：用户消息带 c1 私密 → mock echo → c2 的 provenance 留痕
    // （非阻断：回合照常落库）
    await handleUser(
      db,
      sessionId: sid,
      content: '我听说她真实身份是卧底警察',
      speakerOverride: 'c2',
      cards: cards,
      defaultProvider: 'mock',
    );
    msgs = await (db.select(db.messages)
          ..where((t) => t.sessionId.equals(sid) & t.role.equals('assistant')))
        .get();
    prov = jsonDecode(msgs.last.provenance!) as Map<String, dynamic>;
    expect((prov['leak_warnings'] as List), isNotEmpty);
  });

  test('剧场模式 A3 tripwire：system 侧混入他人私密 → LeakException', () async {
    final sid = await createSession(strategy: 'manual', memberIds: ['c1', 'c2']);
    await createCard('c1', {'name': '艾拉', 'private': '真实身份是卧底警察代号九'});
    // 构造层被破坏的模拟：c2 的描述里混入了 c1 的私密文本
    await createCard(
        'c2',
        {'name': '库恩', 'description': '身份档案：真实身份是卧底警察代号九'});

    await expectLater(
      handleUser(
        db,
        sessionId: sid,
        content: '开始',
        speakerOverride: 'c2',
        cards: {
          'c1': {'name': '艾拉', 'private': '真实身份是卧底警察代号九'},
          'c2': {'name': '库恩', 'description': '身份档案：真实身份是卧底警察代号九'},
        },
        defaultProvider: 'mock',
      ),
      throwsA(isA<LeakException>()),
    );
  });

  test('跨会话记忆：会话 A 生成 → 会话 B 的 global 记忆检索到', () async {
    final sA = await createSession();
    final sB = await createSession();
    await createCard('c1', {'name': '艾拉', 'description': '女巫'});

    // 会话 A：直接摄入一条角色记忆
    await ingest(db, sA, [
      {'role': 'assistant', 'content': '我是艾拉，住在黑森林', 'character_id': 'c1'},
    ], LocalHashEmbedder());

    // 会话 B：生成一轮（含跨会话检索，但 Mock 输出不含记忆内容，
    // 通过 provenance 验证 global_memories 命中）
    await handleUser(
      db,
      sessionId: sB,
      content: '艾拉你在哪',
      cards: {'c1': {'name': '艾拉', 'description': '女巫'}},
      defaultProvider: 'mock',
    );

    final msgs = await (db.select(db.messages)
          ..where((t) => t.sessionId.equals(sB) & t.role.equals('assistant')))
        .get();
    final prov = jsonDecode(msgs.first.provenance!) as Map<String, dynamic>;
    expect(prov['global_memories'], isNotEmpty); // 跨会话命中
  });

  test('摘要回收：超过阈值触发 memory 写入（mock 占位）', () async {
    final sid = await createSession();
    await createCard('c1', {'name': '艾拉', 'description': '女巫'});
    final cards = {'c1': {'name': '艾拉', 'description': '女巫'}};

    // 预填 20 条消息（触发摘要阈值）
    for (var i = 0; i < 20; i++) {
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'm_$i',
            sessionId: sid,
            role: i.isEven ? 'user' : 'assistant',
            content: Value('第 $i 条'),
          ));
    }

    await handleUser(
      db,
      sessionId: sid,
      content: '再来一条',
      cards: cards,
      defaultProvider: 'mock',
      summaryThreshold: 20,
    );

    final conv = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    expect(conv.memory, contains('[memory]'));
  });

  test('A11 摘要请求同时包含旧摘要和最近 tail', () async {
    final requests = <List<Map<String, dynamic>>>[];
    final result = await summarize(
      db,
      const [
        {'role': 'user', 'content': 'RECENT_TAIL_MARKER'},
      ],
      isMock: false,
      previousSummary: 'OLD_SHARED_SUMMARY_MARKER',
      complete: (messages,
          {int maxTokens = 0, double temperature = 0}) async {
        requests.add(messages);
        return 'NEW_SUMMARY';
      },
    );

    expect(result, 'NEW_SUMMARY');
    expect(requests, hasLength(1));
    final userPrompt = requests.single.last['content'] as String;
    expect(userPrompt, contains('OLD_SHARED_SUMMARY_MARKER'));
    expect(userPrompt, contains('RECENT_TAIL_MARKER'));
  });

  test('会话级上下文窗口：默认窗口保留世界书长条目，小窗口丢弃预算外条目', () async {
    // 长条目 ~60 CJK token；默认窗口(8192) 世界书预算 20%=1638 装得下，
    // contextWindow=100 时预算=20 装不下 → 被丢弃
    const wb = '[{"keys":["要塞"],"content":"这座要塞始建于三百年前，由黑曜石与青铜铸造，'
        '城墙高耸入云，内部迷宫般的通道连接着十二座哨塔，每一座都驻守着古老的灵魂守卫。",'
        '"enabled":true,"order":10}]';
    await createCard('c1', {'name': '艾拉', 'description': '女巫'});

    // 会话 A：默认窗口 → 条目保留
    final sA = await createSession(worldbook: wb);
    await handleUser(
      db,
      sessionId: sA,
      content: '我打算攻打要塞',
      cards: {'c1': {'name': '艾拉', 'description': '女巫'}},
      defaultProvider: 'mock',
    );
    final provA = await assistantProvenance(sA);
    expect(provA['session_worldbook'], isNotEmpty);

    // 会话 B：contextWindow=100 → 预算 20 token，长条目被丢弃
    final sB =
        await createSession(worldbook: wb, params: '{"context_window":100}');
    await handleUser(
      db,
      sessionId: sB,
      content: '我打算攻打要塞',
      cards: {'c1': {'name': '艾拉', 'description': '女巫'}},
      defaultProvider: 'mock',
    );
    final provB = await assistantProvenance(sB);
    expect(provB['session_worldbook'], isEmpty);
  });

  test('会话挂载库书：世界书库条目按 ID 引用注入（不复制进会话 worldbook）', () async {
    // 建一本独立库书
    final bookId = testId('wb');
    await db.into(db.worldbooks).insert(WorldbooksCompanion.insert(
          id: bookId,
          name: '深渊设定',
          entries: Value(jsonEncode([
            {'keys': ['深渊'], 'content': '深渊三层之下的寂静王国', 'enabled': true, 'order': 1},
          ])),
        ));

    // 会话挂载该书；会话内嵌 worldbook 保持空
    final sid = await createSession(worldbookIds: [bookId]);
    await createCard('c1', {'name': '艾拉', 'description': '女巫'});

    await handleUser(
      db,
      sessionId: sid,
      content: '我要下深渊',
      cards: {'c1': {'name': '艾拉', 'description': '女巫'}},
      defaultProvider: 'mock',
    );

    final prov = await assistantProvenance(sid);
    final sessionWb = prov['session_worldbook'] as List;
    expect(sessionWb, isNotEmpty); // 挂载的库书条目被扫描注入
    expect(sessionWb.first, contains('深渊'));
  });

  test('附录-1（P2 候选）：角色书状态逐 turn 落库——后续角色 turn 抛错时已完成的 chars 不丢',
      () async {
    final sid = await createSession(
      mode: 'group',
      memberIds: const ['c1', 'c2'],
      strategy: 'all',
    );
    await createCard('c1', {'name': '角色一'});
    await createCard('c2', {'name': '角色二'});

    // 第二个角色 turn 开始时抛错（模拟该 turn 中途失败的路径）：
    // 旧实现此刻含 chars 的 worldbookState 尚未落库（整轮结束才写），
    // c1 的 sticky/cooldown 丢失；逐 turn 写回后 c1 状态已在库中。
    await expectLater(
      handleUser(
        db,
        sessionId: sid,
        content: '大家好',
        cards: {
          'c1': {'name': '角色一'},
          'c2': {'name': '角色二'},
        },
        events: _ThrowOnSecondSpeakerStart(),
        defaultProvider: 'mock',
      ),
      throwsA(equals('probe: turn2 start')),
    );

    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    final ws =
        jsonDecode(row.worldbookState!) as Map<String, dynamic>;
    final chars = ws['chars'] as Map<String, dynamic>?;
    expect(chars, isNotNull);
    expect(chars!.containsKey('c1'), isTrue,
        reason: 'c1 turn 已完成，其 sticky/cooldown 状态必须已落库');
  });

  group('附录-2：onDone 恒触发（提前 return 路径）', () {
    test('session not found：onError + onDone', () async {
      final events = <String>[];
      final results = await handleUser(
        db,
        sessionId: 'no_such_session',
        content: '你好',
        cards: const {},
        events: _RecordingEvents(events),
        defaultProvider: 'mock',
      );
      expect(results, isEmpty);
      expect(events, contains('error'));
      expect(events, contains('done')); // 修复前不触发
    });

    test('no speakers：onError + onDone', () async {
      // 空成员会话：planSpeakers 返回空序列
      final sid = await createSession(memberIds: const []);
      final events = <String>[];
      final results = await handleUser(
        db,
        sessionId: sid,
        content: '你好',
        cards: const {},
        events: _RecordingEvents(events),
        defaultProvider: 'mock',
      );
      expect(results, isEmpty);
      expect(events, contains('error'));
      expect(events, contains('done')); // 修复前不触发
    });
  });

  group('P3-1：cardDisplayName 卡显示名', () {
    test('归一化卡读顶层 name', () {
      expect(cardDisplayName({'name': '林晚'}), '林晚');
    });

    test('未归一化的 V3 包裹形回退读 data.name', () {
      expect(
        cardDisplayName({
          'spec': 'chara_card_v3',
          'data': {'name': '沈砚'}
        }),
        '沈砚',
      );
    });

    test('顶层优先于嵌套；缺失回 fallback', () {
      expect(
        cardDisplayName({
          'name': '顶层名',
          'data': {'name': '嵌套名'}
        }),
        '顶层名',
      );
      expect(cardDisplayName({'description': '无名卡'}), '');
      expect(cardDisplayName({'description': '无名卡'}, '某角色'), '某角色');
      expect(cardDisplayName(null), '');
    });
  });
}

/// 探针：第二个发言人 start 时抛错，模拟「后续角色 turn 中途失败」。
class _ThrowOnSecondSpeakerStart extends _RecordingEvents {
  var _starts = 0;
  _ThrowOnSecondSpeakerStart() : super([]);

  @override
  void onSpeakerStart(String characterId, String characterName) {
    _starts++;
    if (_starts == 2) throw 'probe: turn2 start';
  }
}

class _RecordingEvents implements GenerationEvents {
  final List<String> log;
  _RecordingEvents(this.log);

  @override
  void onSpeakerStart(String characterId, String characterName) =>
      log.add('speaker_start');

  @override
  void onToken(String characterId, String token) => log.add('token');

  @override
  void onSpeakerEnd(String characterId, String messageId, String content) =>
      log.add('speaker_end');

  @override
  void onError(String content) => log.add('error');

  @override
  void onDone() => log.add('done');

  @override
  void onChoices(List<Map<String, String>> choices) =>
      log.add('choices:${choices.length}');

  @override
  void onContentRuleViolations(List<Map<String, dynamic>> violations) =>
      log.add('rule_violations:${violations.length}');

  @override
  void onReview(String characterId, Map<String, dynamic> review) =>
      log.add('review:$characterId:${review['severity']}');

  @override
  void onActorStateUpdate(List<Map<String, dynamic>> updates) =>
      log.add('actor_state_update:${updates.length}');

  @override
  void onDiceResult(String characterId, String messageId, String content) {}

  @override
  void onMonologue(String characterId, String messageId, String content) {}

  @override
  void onDirectorLedger(String messageId, String content) {}

  @override
  void onRelationshipLedger(String messageId, String content) {}

  @override
  void onSuspicionLedger(String messageId, String content) {}
}
