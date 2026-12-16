// 酒馆变量和 MVU 状态接到角色状态引擎：宏读写、更新命令、初始值、回合落库、
// 开场写变量、导入提示和幕后显示。测试数据按酒馆和 MVU 的写法自己写。
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/game_backstage.dart';
import 'package:muse_app/application/game_workspace.dart';
import 'package:muse_app/application/greeting_preview.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/macro.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/core/state/actor_state.dart';
import 'package:muse_app/core/state/story_variables.dart';

class _MemoryKeys implements KeyStoreBackend {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

MacroContext _ctx(MacroVariables? vars) =>
    MacroContext(char: 'Aria', user: '阿澄', variables: vars);

void main() {
  group('variable macros', () {
    test('read, set, add, step; writes are seen later in the same text', () {
      final vars = StoryVariables({'hp': 10, 'name': '雨'});
      final out = expandMacros(
          '{{getvar::hp}}|{{setvar::hp::7}}{{getvar::hp}}|'
          '{{addvar::hp::3}}{{getvar::hp}}|{{incvar::hp}}|{{decvar::hp}}|'
          '{{addvar::name::夜}}{{getvar::name}}|{{getvar::missing}}.',
          context: _ctx(vars));
      expect(out, '10|7|10|11|10|雨夜|.');
      expect(vars.values, {'hp': 10, 'name': '雨夜'});
      expect(vars.ops.map((o) => (o.op, o.fieldId, o.value)), [
        (ActorStateOpType.set, 'hp', 7),
        (ActorStateOpType.add, 'hp', 3),
        (ActorStateOpType.set, 'hp', 11),
        (ActorStateOpType.set, 'hp', 10),
        (ActorStateOpType.set, 'name', '雨夜'),
      ]);
      expect(vars.ops.every((o) => o.actorId == storyVariablesActorId), isTrue);
    });

    test('a read-only view reads but writes nothing', () {
      final vars = StoryVariables({'n': 1});
      final out = expandMacros('{{setvar::n::5}}{{incvar::n}}{{getvar::n}}',
          context: _ctx(vars.readOnly));
      expect(out, '11');
      expect(vars.ops, isEmpty);
    });

    test('without variables the macros stay as written', () {
      expect(
          expandMacros('{{getvar::hp}}{{setvar::a::1}}', context: _ctx(null)),
          '{{getvar::hp}}{{setvar::a::1}}');
    });

    test('values read as text the way they were written', () {
      expect(formatVariable(3.0), '3');
      expect(formatVariable(2.5), '2.5');
      expect(formatVariable([1, 2]), '[1,2]');
      expect(formatVariable(null), '');
      expect(parseVariableValue(' 12 '), 12);
      expect(parseVariableValue('true'), true);
      expect(parseVariableValue('十二'), '十二');
    });
  });

  group('MVU', () {
    test('update commands, in order, with their reasons', () {
      final commands = parseMvuCommands('''
正文。
<UpdateVariable>
_.set('Aria.好感度', 10, 15);//她笑了
_.set("天气", '雨');
_.add('Aria.金币', -3);
_.set('Aria.物品', ["伞", "灯"]);
_.remove('Aria.诅咒');
_.add('天气', '不是数字');
</UpdateVariable>''');
      expect(commands.map((c) => (c.op, c.path, '${c.value}', c.reason)), [
        (ActorStateOpType.set, 'Aria.好感度', '15', '她笑了'),
        (ActorStateOpType.set, '天气', '雨', ''),
        (ActorStateOpType.add, 'Aria.金币', '-3', ''),
        (ActorStateOpType.set, 'Aria.物品', '[伞, 灯]', ''),
        (ActorStateOpType.remove, 'Aria.诅咒', 'null', ''),
      ]);
      expect(commands[0].value, 15);
      expect(commands[3].value, ['伞', '灯']);
      expect(parseMvuCommands('没有命令'), isEmpty);
    });

    test('a path naming a character lands on it; the rest is the story', () {
      const names = {'Aria': 'c1'};
      expect(mvuTarget('Aria.状态.心情', names), (actorId: 'c1', fieldId: '状态.心情'));
      expect(mvuTarget('stat_data.Aria.好感度', names),
          (actorId: 'c1', fieldId: '好感度'));
      expect(mvuTarget('世界.时间', names),
          (actorId: storyVariablesActorId, fieldId: '世界.时间'));
      expect(mvuTarget('Aria', names),
          (actorId: storyVariablesActorId, fieldId: 'Aria'));
    });

    test('initial values come from [initvar] entries written as JSON', () {
      final ops = mvuInitialOps([
        {
          'comment': '[InitVar] 初始变量',
          'content': jsonEncode({
            'stat_data': {
              'Aria': {
                '好感度': [10, '对玩家的好感'],
                '金币': 5,
              },
              '天气': '雨',
            }
          }),
        },
        {'comment': '普通条目', 'content': '{"天气": "晴"}'},
        {'comment': '[initvar]', 'content': '天气: 晴'},
      ], actorIdsByName: {
        'Aria': 'c1'
      });
      expect(ops.map((o) => (o.actorId, o.fieldId, o.value)), [
        ('c1', '好感度', 10),
        ('c1', '金币', 5),
        (storyVariablesActorId, '天气', '雨'),
      ]);
    });

    test('adds to a missing or non-number field become sets', () {
      final state = {
        'actors': {
          'c1': {
            'state': {'金币': 5, '心情': '好'}
          }
        }
      };
      final ops = settleAdds(state, const [
        ActorStateOp(
            op: ActorStateOpType.add, actorId: 'c1', fieldId: '金币', value: 2),
        ActorStateOp(
            op: ActorStateOpType.add, actorId: 'c1', fieldId: '新', value: 2),
        ActorStateOp(
            op: ActorStateOpType.add, actorId: 'c1', fieldId: '新', value: 1),
        ActorStateOp(
            op: ActorStateOpType.add, actorId: 'c1', fieldId: '心情', value: 1),
      ]);
      expect(ops.map((o) => o.op), [
        ActorStateOpType.add,
        ActorStateOpType.set,
        ActorStateOpType.add,
        ActorStateOpType.set,
      ]);
      final after = applyStoryOps(state, ops);
      expect(after['actors']['c1']['state'], {'金币': 7, '心情': 1, '新': 3});
      expect(hasStoryVariables(after), isTrue);
      // The input is not changed.
      expect(state['actors']!['c1']!['state'], {'金币': 5, '心情': '好'});
    });
  });

  test('the import page learns how a card uses variables', () {
    expect(cardVariableUse({'description': '{{getvar::hp}}'}),
        (story: true, global: false));
    expect(cardVariableUse({'first_mes': '{{setglobalvar::a::1}}'}),
        (story: false, global: true));
    expect(
        cardVariableUse({
          'character_book': {
            'entries': [
              {'comment': '[initvar]', 'content': '{}'}
            ]
          }
        }),
        (story: true, global: false));
    expect(cardVariableUse({'description': '平常的卡'}),
        (story: false, global: false));
  });

  test('the backstage shows the story variables', () {
    final snapshot = GameBackstageSnapshot.fromContext({
      'cards': [
        {'id': 'c1', 'name': 'Aria'}
      ],
    }, {
      'actor_state': {
        'actors': {
          storyVariablesActorId: {
            'state': {'天气': '雨', '回合': 3.0}
          },
          'c1': {
            'state': {'好感度': 10}
          },
        }
      }
    });
    expect(snapshot.variables, {'天气': '雨', '回合': '3'});
    expect(snapshot.characters.single.state, {'好感度': 10});
  });

  group('in a turn', () {
    setUp(() async {
      KeyStore.setBackendsForTesting(
          secret: _MemoryKeys(), preferences: _MemoryKeys());
      await Engine.initForTesting();
    });
    tearDown(() {
      Engine.reset();
      KeyStore.resetBackendsForTesting();
    });

    Future<String> session(AppDatabase db) async {
      final id = 's-${DateTime.now().microsecondsSinceEpoch}';
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: id,
          memberIds: const Value('["c1"]'),
          speakerStrategy: const Value('manual')));
      return id;
    }

    Future<Map<String, dynamic>> actorState(AppDatabase db, String id) async {
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals(id)))
          .getSingle();
      return row.actorState == null
          ? {}
          : jsonDecode(row.actorState!) as Map<String, dynamic>;
    }

    // The mock model repeats the last prompt message: here the card's
    // post-history instructions, with their macros expanded.
    Future<String> reply(AppDatabase db, String id, Map<String, dynamic> card,
            {String content = '你好'}) async =>
        (await handleUser(db,
                sessionId: id,
                content: content,
                cards: {'c1': card},
                defaultProvider: 'mock'))
            .single
            .content;

    test('writes are saved with the reply and read next turn', () async {
      final db = Engine.instance.db;
      final id = await session(db);
      const card = {
        'name': 'Aria',
        'description': '{{setvar::地点::森林}}',
        'post_history_instructions': '第{{incvar::回合}}回合，在{{getvar::地点}}',
      };
      expect(await reply(db, id, card), contains('第1回合，在森林'));
      expect(storyVariablesIn(await actorState(db, id)), {'地点': '森林', '回合': 1});
      expect(await reply(db, id, card), contains('第2回合，在森林'));
      expect(storyVariablesIn(await actorState(db, id))['回合'], 2);
    });

    test('a player message does not write again on later turns', () async {
      final db = Engine.instance.db;
      final id = await session(db);
      const card = {
        'name': 'Aria',
        'post_history_instructions': '计数{{getvar::n}}',
      };
      await reply(db, id, card, content: '{{incvar::n}}');
      await reply(db, id, card, content: '再来');
      expect(storyVariablesIn(await actorState(db, id)), isEmpty);
    });

    test('MVU commands in the reply update the character and the story',
        () async {
      final db = Engine.instance.db;
      final id = await session(db);
      const card = {
        'name': 'Aria',
        'post_history_instructions':
            "_.set('Aria.好感度', 0, 5);//开心\n_.set('天气', '雨');",
      };
      await reply(db, id, card);
      final state = await actorState(db, id);
      expect(state['actors']['c1']['state'], {'好感度': 5});
      expect(storyVariablesIn(state), {'天气': '雨'});
    });
  });

  group('openings', () {
    late AppDatabase db;
    late ApiClient api;

    setUp(() async {
      KeyStore.setBackendsForTesting(
          secret: _MemoryKeys(), preferences: _MemoryKeys());
      db = (await Engine.initForTesting()).db;
      api = ApiClient.forDatabase(db, strictSessionAllowed: (_) => false);
    });
    tearDown(() {
      Engine.reset();
      KeyStore.resetBackendsForTesting();
    });

    test('[initvar] values load on the story line\'s first turn', () async {
      final card = (await api.createCard({
        'name': 'Aria',
        'post_history_instructions': '好感{{getvar::天气}}',
        'character_book': {
          'entries': [
            {
              'keys': ['不会命中'],
              'comment': '[initvar] 初始',
              'content': jsonEncode({
                'stat_data': {
                  'Aria': {'好感度': 10},
                  '天气': '雨',
                }
              }),
              'enabled': false,
            }
          ]
        },
      }))['id'] as String;
      final gameId = await api.createNovel(
          name: '雾港', kind: NovelKind.game, data: {'mode': 'group'});
      final game = GameWorkspaceController(api: api, gameId: gameId);
      addTearDown(game.dispose);
      await game.addFromLibrary(card);
      final member = game.snapshot!.members.single.id;
      final line = await game.createStoryLine(
          memberIds: [member], name: '起雾', opening: GameChatOpening.none);
      final results = await handleUser(db,
          sessionId: line,
          content: '你好',
          cards: {member: await api.getCard(member)},
          defaultProvider: 'mock');
      expect(results.single.content, contains('好感雨'));
      final state = (await api.getGameEngineConfig(line))['actor_state'];
      expect(storyVariablesIn(state), {'天气': '雨'});
      expect(state['actors'][member]['state'], {'好感度': 10});
    });

    test('an opening that sets variables starts the story line with them',
        () async {
      final card = (await api.createCard({
        'name': 'Aria',
        'first_mes': '{{setvar::好感度::10}}你来了。',
        'alternate_greetings': ['{{setvar::好感度::0}}又是你。'],
      }))['id'] as String;
      final preview = await GreetingPreview.load(api, card);
      expect(preview.selected.text, '你来了。');
      expect(preview.selectedVariables, {'好感度': 10});
      preview.switchBy(1);
      expect(preview.selectedVariables, {'好感度': 0});
      preview.useOpening(GameChatOpening.custom('我写的。'));
      expect(preview.selectedVariables, isEmpty);

      final gameId = await api.createNovel(
          name: '雾港', kind: NovelKind.game, data: {'mode': 'group'});
      final game = GameWorkspaceController(api: api, gameId: gameId);
      addTearDown(game.dispose);
      await game.addFromLibrary(card);
      final member = game.snapshot!.members.single.id;
      final line = await game.createStoryLine(
          memberIds: [member],
          name: '起雾',
          opening: GameChatOpening.firstMes('你来了。'),
          openingCardId: member,
          initialVariables: const {'好感度': 10});
      final engine = await api.getGameEngineConfig(line);
      expect(storyVariablesIn(engine['actor_state']), {'好感度': 10});
    });
  });
}
