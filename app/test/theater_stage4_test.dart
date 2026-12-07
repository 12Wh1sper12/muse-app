// 剧场模式阶段 4（A4/D15）测试：
// - A4 内心独白：parseGameOutput 提取与剥离（开/关两态）、config 往返、
//   集成（mock 回声 → variant='monologue' 旁路行 + onMonologue 事件 +
//   不进 turnHistory 上下文过滤式）
// - D15 编剧台：parseAuthorReply（JSON/降级/占位）、sanitizeAuthorEdits
//   （四类合法 + 非法丢弃）、extractJsonBlock、notes 泄漏扫描、
//   authorNotes runtime 往返与导演 system 注入、集成（saveAuthorNotes/
//   applyAuthorEdit/appendAuthorChat 封顶）
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/core/agent/director_agent.dart';
import 'package:muse_app/core/agent/tool.dart';
import 'package:muse_app/core/agent/tools/builtin_readonly.dart';
import 'package:muse_app/core/chat/author_desk.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/chat/game_engine_structure.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/isolation.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/game_engine.dart';
import 'package:muse_app/core/util.dart';
import 'test_ids.dart';
import 'support/session_isolation_fixture.dart';

/// 记录 A4 事件。
class _Stage4Events implements GenerationEvents {
  final monologues = <Map<String, String>>[];
  final diceResults = <Map<String, String>>[];
  final ledgers = <Map<String, dynamic>>[];

  @override
  void onMonologue(String characterId, String messageId, String content) =>
      monologues.add({
        'character_id': characterId,
        'message_id': messageId,
        'content': content,
      });

  @override
  void onDiceResult(String characterId, String messageId, String content) =>
      diceResults.add({'character_id': characterId, 'message_id': messageId});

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
  void onDirectorLedger(String messageId, String content) =>
      ledgers.add(jsonDecode(content) as Map<String, dynamic>);

  @override
  void onRelationshipLedger(String messageId, String content) {}

  @override
  void onSuspicionLedger(String messageId, String content) {}
}

void main() {
  group('A4 纯函数（parseGameOutput 独白）', () {
    test('开启时提取独白并从正文剥离', () {
      const config = GameEngineConfig(monologueEnabled: true);
      final output = parseGameOutput(
        '她推开门。「谁在里面？」\n'
        '<monologue>心跳如鼓——她其实怕极了，但绝不能让声音发颤。</monologue>',
        config,
      );
      expect(output.monologue, contains('她其实怕极了'));
      expect(output.cleanedContent, contains('谁在里面'));
      expect(output.cleanedContent.contains('<monologue>'), isFalse);
      expect(output.cleanedContent.contains('怕极了'), isFalse);
    });

    test('未开启时标签仍剥离但内容不产出（防协议元文本漏进正文）', () {
      const config = GameEngineConfig();
      final output = parseGameOutput(
        '正文一段<monologue>不该出现的内容</monologue>',
        config,
      );
      expect(output.monologue, contains('不该出现的内容')); // 解析层仍捕获
      expect(output.cleanedContent.contains('monologue'), isFalse);
      expect(output.cleanedContent, contains('正文一段'));
    });

    test('独白里的其他协议标签不会被二次解析', () {
      const config =
          GameEngineConfig(monologueEnabled: true, diceCheckEnabled: true);
      final output = parseGameOutput(
        '正文<monologue>想着<dice_check>action: 假的</dice_check></monologue>结尾',
        config,
      );
      // 独白先剥离 → 假检定请求不进解析
      expect(output.diceCheckRequest, isNull);
      expect(output.monologue, contains('action: 假的'));
    });

    test('GameEngineConfig monologue_enabled 往返（缺省键不产生）', () {
      const off = GameEngineConfig();
      expect(off.toJson().containsKey('monologue_enabled'), isFalse);
      expect(GameEngineConfig.fromJson(off.toJson()).monologueEnabled, isFalse);

      const on = GameEngineConfig(monologueEnabled: true);
      expect(on.toJson()['monologue_enabled'], true);
      expect(GameEngineConfig.fromJson(on.toJson()).monologueEnabled, isTrue);
      expect(on.isEmpty, isFalse); // 仅独白开启也算非空（prompt 要注入）
    });
  });

  group('A4 集成（mock 回声 → monologue 旁路行）', () {
    late AppDatabase db;

    setUp(() async {
      await Engine.initForTesting();
      db = Engine.instance.db;
    });
    tearDown(() async {
      Engine.reset();
    });

    test('开启独白：正文不含独白文本、旁路行落库、事件通知', () async {
      final sid = testId('s');
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: sid,
            memberIds: const Value('["c1"]'),
            speakerStrategy: const Value('manual'),
            gameEngineConfig: const Value('{"monologue_enabled": true}'),
          ));

      final events = _Stage4Events();
      await handleUser(
        db,
        sessionId: sid,
        content: '<monologue>她心里其实害怕极了</monologue>',
        cards: {
          'c1': {'name': '艾拉', 'description': '女巫'}
        },
        events: events,
        defaultProvider: 'mock',
      );

      final msgs = await (db.select(db.messages)
            ..where((t) => t.sessionId.equals(sid))
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .get();
      expect(msgs, hasLength(3)); // user / assistant 正文 / monologue 旁路行
      final assistant = msgs[1];
      expect(assistant.variant, isNull);
      expect(assistant.content, isNot(contains('害怕极了')));
      expect(assistant.content, isNot(contains('<monologue>')));
      final monoRow = msgs[2];
      expect(monoRow.variant, 'monologue');
      expect(monoRow.content, contains('害怕极了'));
      expect(monoRow.characterId, 'c1');

      expect(events.monologues, hasLength(1));
      expect(events.monologues.first['message_id'], monoRow.id);

      // 上下文过滤式（与 generation_handler 相同）不取旁路行
      final ctxRows = await (db.select(db.messages)
            ..where((t) => t.sessionId.equals(sid) & t.variant.isNull()))
          .get();
      expect(ctxRows, hasLength(2));
    });

    test('未开启独白（引擎路径激活）：标签剥离、不落旁路行', () async {
      final sid = testId('s');
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: sid,
            memberIds: const Value('["c1"]'),
            speakerStrategy: const Value('manual'),
            // 引擎路径激活（dice）但独白开关关闭 → 解析剥离、不落独白行
            gameEngineConfig: const Value('{"dice_check_enabled": true}'),
          ));
      final events = _Stage4Events();
      await handleUser(
        db,
        sessionId: sid,
        content: '<monologue>不该产出的独白</monologue>',
        cards: {
          'c1': {'name': '艾拉'}
        },
        events: events,
        defaultProvider: 'mock',
      );
      final msgs = await (db.select(db.messages)
            ..where((t) => t.sessionId.equals(sid)))
          .get();
      expect(msgs, hasLength(2)); // 无旁路行
      expect(events.monologues, isEmpty);
      expect(msgs[1].content.contains('不该产出的独白'), isFalse);
      expect(msgs[1].content.contains('<monologue>'), isFalse);
    });
  });

  group('D15 纯函数', () {
    test('parseAuthorReply：JSON 三通道解析', () {
      final reply = parseAuthorReply(
        '{"reply": "节奏偏快，建议铺垫一回合。", '
        '"edits": [{"kind":"character_public","charId":"c1","field":"description","value":"新描述"}], '
        '"notes": "下回合放缓，铺垫两人的紧张。"}',
      );
      expect(reply.reply, contains('节奏偏快'));
      expect(reply.edits, hasLength(1));
      expect(reply.edits.first.kind, 'character_public');
      expect(reply.notes, contains('放缓'));
    });

    test('parseAuthorReply：非 JSON 降级为纯 reply', () {
      final reply = parseAuthorReply('这段剧情的动机链有点跳。');
      expect(reply.reply, '这段剧情的动机链有点跳。');
      expect(reply.edits, isEmpty);
      expect(reply.notes, isNull);
    });

    test('parseAuthorReply：JSON 合法但缺 reply → 占位文案（绝不展示 JSON 原文）', () {
      final reply = parseAuthorReply(
          '{"edits": [{"kind":"novel","field":"name","value":"新书名"}]}');
      expect(reply.reply, '（助手这次只给出了结构化产出，没有附文字。）');
      expect(reply.edits, hasLength(1));
    });

    test('parseAuthorReply：```json 包裹 + 前后缀文本', () {
      final reply = parseAuthorReply(
        '好的，提案如下：\n```json\n{"reply": "改好了"}\n```\n请确认。',
      );
      expect(reply.reply, '改好了');
    });

    test('sanitizeAuthorEdits：四类合法提案通过，非法丢弃', () {
      final edits = sanitizeAuthorEdits([
        {
          'kind': 'character_public',
          'charId': 'c1',
          'field': 'personality',
          'value': '新性格'
        },
        {'kind': 'character_private', 'charId': 'c1', 'value': '新私密整段'},
        {
          'kind': 'worldbook',
          'op': 'add',
          'name': '新条目',
          'keys': ['触发', '词二'],
          'value': '内容'
        },
        {
          'kind': 'worldbook',
          'op': 'update',
          'id': 'uid-9',
          'name': '旧条目',
          'value': '新内容'
        },
        {'kind': 'novel', 'field': 'name', 'value': '新书名'},
        // 非法：丢
        {
          'kind': 'character_public',
          'charId': '',
          'field': 'description',
          'value': 'x'
        },
        {
          'kind': 'character_public',
          'charId': 'c1',
          'field': 'hack',
          'value': 'x'
        },
        {'kind': 'character_private', 'charId': 'c1', 'value': ''},
        {'kind': 'worldbook', 'op': 'add', 'name': '', 'value': 'x'},
        {'kind': 'worldbook', 'op': 'delete', 'name': 'x', 'value': 'y'},
        {'kind': 'novel', 'field': 'title', 'value': 'x'},
        {'kind': 'event-card', 'op': 'add', 'name': '自定义事件卡', 'value': 'x'},
      ]);
      expect(edits, hasLength(5));
      expect(edits.map((e) => e.kind).toSet(),
          {'character_public', 'character_private', 'worldbook', 'novel'});
    });

    test('sanitizeAuthorEdits：world_state 提案（空值丢弃、超长截断）', () {
      final edits = sanitizeAuthorEdits([
        {'kind': 'world_state', 'value': '在场：艾拉与酒保；悬而未决：地下室的声音'},
        {'kind': 'world_state', 'value': ''}, // 清空走编辑器，提案层丢弃
        {'kind': 'world_state', 'value': '长' * 5000},
      ]);
      expect(edits, hasLength(2));
      expect(edits.first.kind, 'world_state');
      expect(edits.last.value.length, lessThanOrEqualTo(4000));
    });

    test('sanitizeAuthorEdits：event_card 提案（add/update/intensity 归一）', () {
      final edits = sanitizeAuthorEdits([
        {
          'kind': 'event_card',
          'op': 'add',
          'name': '新事件',
          'value': '内容',
          'intensity': 'high'
        },
        {'kind': 'event_card', 'op': 'update', 'id': 'ev9', 'value': '新内容'},
        {
          'kind': 'event_card',
          'op': 'add',
          'name': '坏',
          'value': 'x',
          'intensity': 'ultra'
        },
        {'kind': 'event_card', 'op': 'update', 'value': '无定位'},
        {'kind': 'event_card', 'op': 'remove', 'name': 'x', 'value': 'y'},
      ]);
      expect(edits, hasLength(3));
      expect(edits.first.intensity, 'high');
      expect(edits[1].eventId, 'ev9');
      expect(edits[2].intensity, ''); // 非法 intensity 归空（应用层取 medium）
    });

    test('sanitizeAuthorEdits：超长文本截断防灌水', () {
      final edits = sanitizeAuthorEdits([
        {'kind': 'character_private', 'charId': 'c1', 'value': '长' * 5000},
      ]);
      expect(edits.first.value.length, lessThanOrEqualTo(4000));
    });

    test('extractJsonBlock：嵌套括号与字符串内花括号', () {
      final obj =
          extractJsonBlock('前言 {"reply": "有 {嵌套} 的文本", "notes": null} 后缀');
      expect(obj, isNotNull);
      expect(obj!['reply'], '有 {嵌套} 的文本');
      expect(extractJsonBlock('没有括号'), isNull);
    });

    test('scanAuthorNotesLeaks：私密 needle 命中', () {
      final needles = secretNeedles('反派其实是主角的哥哥');
      expect(needles, isNotEmpty);
      expect(scanAuthorNotesLeaks('铺垫两人的紧张与欲言又止', needles), isEmpty);
      expect(scanAuthorNotesLeaks('暗示反派其实是主角的哥哥这件事', needles), isNotEmpty);
    });

    test('summarizeAuthorEdit 人话描述', () {
      final s1 = summarizeAuthorEdit(
        const AuthorEdit(
            kind: 'character_public', charId: 'c1', field: 'personality'),
        charNames: {'c1': '艾拉'},
      );
      expect(s1, contains('艾拉'));
      expect(s1, contains('性格'));
      final s2 = summarizeAuthorEdit(
        const AuthorEdit(
            kind: 'character_private', charId: 'c1', value: '她其实早就认识幕后黑手'),
        charNames: {'c1': '艾拉'},
      );
      expect(s2, contains('🔒私密卡'));
      final s3 = summarizeAuthorEdit(
          const AuthorEdit(kind: 'worldbook', op: 'add', name: '新条目'));
      expect(s3, contains('新增世界书条目'));
      final s4 = summarizeAuthorEdit(
          const AuthorEdit(kind: 'world_state', value: '艾拉与酒保对峙'));
      expect(s4, contains('世界状态'));
      expect(s4, contains('艾拉与酒保对峙'));
    });

    test('authorNotes runtime 往返 + 导演 system 注入（双模式）', () {
      const filled = DirectorConfig(
        enabled: true,
        authorNotes: '下回合放缓节奏，铺垫雨夜。',
      );
      final json = directorRuntimeJson(filled);
      expect(json['author_notes'], '下回合放缓节奏，铺垫雨夜。');
      final empty = directorRuntimeJson(const DirectorConfig(enabled: true));
      expect(empty.containsKey('author_notes'), isFalse);

      final omniscient = buildDirectorAgentSystemPrompt(filled);
      expect(omniscient, contains('### 作者舞台指令'));
      expect(omniscient, contains('下回合放缓节奏'));
      // theater：notes 在 system（进发前断言覆盖面）
      final theater = buildDirectorAgentSystemPrompt(const DirectorConfig(
        enabled: true,
        knowledgeMode: DirectorKnowledgeMode.theater,
        authorNotes: '放缓节奏',
      ));
      expect(theater, contains('放缓节奏'));
      // normalize 从用户配置剥离
      final cleaned = normalizeGameEngineConfig({
        'director': {'enabled': true, 'author_notes': '不该在配置层'},
      });
      expect((cleaned['director'] as Map).containsKey('author_notes'), isFalse);
    });
  });

  group('D15 集成（DB 全链路）', () {
    late AppDatabase db;
    late ApiClient api;

    setUp(() async {
      await Engine.initForTesting();
      db = Engine.instance.db;
      api = legacyChatApi(Engine.instance.db);
    });
    tearDown(() async {
      Engine.reset();
    });

    Future<String> createSessionWithCard() async {
      final card = await api.createCard({
        'name': '艾拉',
        'description': '女巫',
        'private': '她其实是主角的亲姐姐',
      });
      final conv = await api.createSession(
        mode: 'single',
        memberIds: [card['id'] as String],
        speakerStrategy: 'manual',
      );
      return conv.id;
    }

    test('saveAuthorNotes 写 runtime.director + 泄漏扫描 warn', () async {
      final sid = await createSessionWithCard();

      // 干净指令：无命中
      final clean = await api.saveAuthorNotes(sid, '放缓节奏，铺垫雨夜。');
      expect(clean, isEmpty);
      final engine = await api.getGameEngineConfig(sid);
      final director = engine['director'] as Map<String, dynamic>;
      expect(director['author_notes'], '放缓节奏，铺垫雨夜。');

      // 混入私密：warn 命中（不拦截）
      final leaks = await api.saveAuthorNotes(sid, '暗示她其实是主角的亲姐姐这件事');
      expect(leaks, isNotEmpty);
    });

    test('applyAuthorEdit：公开卡/私密卡替换 + 非法跳过', () async {
      final sid = await createSessionWithCard();
      final conv = await (db.select(db.conversations)
            ..where((t) => t.id.equals(sid)))
          .getSingle();
      final members = decodeStrList(conv.memberIds);
      expect(members, hasLength(1));
      final cid = members.first;

      // 空角色（apply 层兜底：sanitize 层不会产生这种提案）
      final r1 = await api.applyAuthorEdit(
        sid,
        const AuthorEdit(
            kind: 'character_public',
            charId: '',
            field: 'description',
            value: ''),
      );
      expect(r1['ok'], isFalse);

      final r2 = await api.applyAuthorEdit(
        sid,
        AuthorEdit(
            kind: 'character_public',
            charId: cid,
            field: 'description',
            value: '雨夜出没的女巫'),
      );
      expect(r2['ok'], isTrue);
      final card = await api.getCard(cid);
      expect(card['description'], '雨夜出没的女巫');

      // 私密卡整段替换
      final r3 = await api.applyAuthorEdit(
        sid,
        AuthorEdit(kind: 'character_private', charId: cid, value: '新的私密设定'),
      );
      expect(r3['ok'], isTrue);
      final card2 = await api.getCard(cid);
      expect(card2['private'], '新的私密设定');

      // 不存在的角色
      final r4 = await api.applyAuthorEdit(
        sid,
        const AuthorEdit(
            kind: 'character_public',
            charId: 'ghost',
            field: 'description',
            value: 'x'),
      );
      expect(r4['ok'], isFalse);
      expect(r4['reason'], '角色不存在');
    });

    test('applyAuthorEdit：世界书条目 add 落挂载库书', () async {
      final sid = await createSessionWithCard();
      final wid = await api.saveWorldbook(name: '测试书', entries: []);
      await api.updateSessionWorldbookIds(sid, [wid]);

      final r = await api.applyAuthorEdit(
        sid,
        const AuthorEdit(
            kind: 'worldbook',
            op: 'add',
            name: '雨夜酒馆',
            keys: ['酒馆', '雨夜'],
            value: '城里唯一的深夜酒馆。'),
        expectedWorldbookBase:
            (await api.getAuthorDeskEditingContext(sid)).worldbookBase,
      );
      expect(r['ok'], isTrue);
      final entries = await api.getWorldbook(wid);
      expect(entries, hasLength(1));
      expect(entries.first['name'], '雨夜酒馆');
      expect((entries.first['keys'] as List), contains('酒馆'));

      // 同名防重 → 跳到下一本（无）→ skip
      final r2 = await api.applyAuthorEdit(
        sid,
        const AuthorEdit(
            kind: 'worldbook', op: 'add', name: '雨夜酒馆', value: '重复'),
        expectedWorldbookBase:
            (await api.getAuthorDeskEditingContext(sid)).worldbookBase,
      );
      expect(r2['ok'], isFalse);
    });

    test('appendAuthorChat 封顶 40 条', () async {
      final sid = await createSessionWithCard();
      final turns = List.generate(
          45,
          (i) => {
                'role': i.isEven ? 'user' : 'assistant',
                'content': '消息$i',
              });
      await api.appendAuthorChat(sid, turns);
      final chat = await api.getAuthorChat(sid);
      expect(chat, hasLength(40));
      expect(chat.first['content'], '消息5'); // 老 5 条被挤掉
      expect(chat.last['content'], '消息44');
    });

    test('applyAuthorEdit world_state：整篇替换写 runtime + 泄漏扫描返回', () async {
      final sid = await createSessionWithCard();
      // 先开导演并写一份世界状态
      await api.updateGameEngineConfig(sid, {
        'director': {'enabled': true}
      });
      final r = await api.applyAuthorEdit(
        sid,
        const AuthorEdit(kind: 'world_state', value: '在场：艾拉；雨夜，酒馆打烊。'),
      );
      expect(r['ok'], isTrue);
      expect((r['leaks'] as List), isEmpty);

      final engine = await api.getGameEngineConfig(sid);
      final director = engine['director'] as Map<String, dynamic>;
      expect(director['world_state'], '在场：艾拉；雨夜，酒馆打烊。');

      // 混入私密 → ok 但 leaks 非空（warn 不拦截）
      final r2 = await api.applyAuthorEdit(
        sid,
        const AuthorEdit(kind: 'world_state', value: '雨夜——她其实是主角的亲姐姐。'),
      );
      expect(r2['ok'], isTrue);
      expect((r2['leaks'] as List), isNotEmpty);
    });

    test('legacy 导演回合产出后台账落 director_ledger 旁路行', () async {
      final sid = await createSessionWithCard();
      await api.updateGameEngineConfig(sid, {
        'director': {'enabled': true}
      });

      final events = _Stage4Events();
      await handleUser(
        db,
        sessionId: sid,
        content: '<director_update>\nbrief: 艾拉压低声音\n</director_update>',
        cards: {
          (await (db.select(db.conversations)..where((t) => t.id.equals(sid)))
                      .getSingle())
                  .memberIds
                  .isNotEmpty
              ? decodeStrList((await (db.select(db.conversations)
                            ..where((t) => t.id.equals(sid)))
                          .getSingle())
                      .memberIds)
                  .first
              : 'c1': {'name': '艾拉'},
        },
        events: events,
        defaultProvider: 'mock',
      );

      expect(events.ledgers, hasLength(1));
      // B9 1a：台账行持久化（runtime 不再存 last_ledger）
      final rows = await (db.select(db.messages)
            ..where((t) =>
                t.sessionId.equals(sid) & t.variant.equals('director_ledger')))
          .get();
      expect(rows, hasLength(1));
      final ledger = jsonDecode(rows.first.content) as Map<String, dynamic>;
      expect(ledger['brief_updated'], isTrue);
      expect(ledger['world_state_updated'], isFalse);
    });

    test('ReadCardTool：exposePrivateCard 按上下文放开私密（A5 补账 3a）', () async {
      await createSessionWithCard();
      final tool = ReadCardTool();
      final cardId = (await (db.select(db.characterCards)).get()).first.id;
      final omniscient = await tool.execute(
        {'card_id': cardId},
        ToolContext(db: db, sessionId: 's', exposePrivateCard: true),
      );
      expect(omniscient.content, contains('私密卡'));
      expect(omniscient.content, contains('亲姐姐'));
      final theater = await tool.execute(
        {'card_id': cardId},
        ToolContext(db: db, sessionId: 's'),
      );
      expect(theater.content, contains('女巫'));
      expect(theater.content.contains('亲姐姐'), isFalse);
    });

    test('applyAuthorEdit event_card：自定义卡 add/update', () async {
      final sid = await createSessionWithCard();
      await api.updateGameEngineConfig(sid, {
        'director': {'enabled': true}
      });

      final r1 = await api.applyAuthorEdit(
        sid,
        const AuthorEdit(
            kind: 'event_card',
            op: 'add',
            name: '雨夜伏击',
            value: '触发：雨夜独行。后果：受伤但获得线索。',
            intensity: 'high'),
      );
      expect(r1['ok'], isTrue);

      var engine = await api.getGameEngineConfig(sid);
      var events =
          (engine['director']['events'] as List).whereType<Map>().toList();
      final custom = events.firstWhere((e) => e['pack_id'] == 'custom');
      expect(custom['name'], '雨夜伏击');
      expect(custom['intensity'], 'high');
      expect(custom['status'], 'available');

      final r2 = await api.applyAuthorEdit(
        sid,
        const AuthorEdit(
            kind: 'event_card', op: 'update', name: '雨夜伏击', value: '完整新内容'),
      );
      expect(r2['ok'], isTrue);
      engine = await api.getGameEngineConfig(sid);
      events = (engine['director']['events'] as List).whereType<Map>().toList();
      final updated = events.firstWhere((e) => e['pack_id'] == 'custom');
      expect(updated['description_markdown'], '完整新内容');

      // 导演未启用 → 跳过
      final sid2 = await createSessionWithCard();
      final r3 = await api.applyAuthorEdit(
        sid2,
        const AuthorEdit(kind: 'event_card', op: 'add', name: 'x', value: 'y'),
      );
      expect(r3['ok'], isFalse);
      expect(r3['reason'], contains('导演未启用'));
    });

    test('getAuthorDeskContext 形状（卡含私密/导演状态/公开流过滤）', () async {
      final sid = await createSessionWithCard();
      await api.saveAuthorNotes(sid, '测试指令');
      final ctx = await api.getAuthorDeskContext(sid);
      expect(ctx['director_enabled'], isFalse); // 导演未开
      expect(ctx['author_notes'], '测试指令');
      final cards = ctx['cards'] as List;
      expect(cards, hasLength(1));
      expect((cards.first as Map)['private'], contains('亲姐姐'));
      expect((ctx['recent_messages'] as List), isEmpty);
    });
  });
}
