// 角色卡内容进提示词：{{char}}/{{user}} 等宏、玩家设定、系统提示不再顶掉
// 描述、后置指令、角色注释、带标志的世界书正则关键词、群聊积极度位置。
// 测试数据按酒馆的写法自己写，不放真卡原文。
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/greeting_preview.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/chat/character_turn.dart';
import 'package:muse_app/core/chat/context_truncate.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/speaker_planner.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/llm/chat_params.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/macro.dart';
import 'package:muse_app/core/presets.dart';
import 'package:muse_app/core/prompt.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/core/services/persona_store.dart';
import 'package:muse_app/core/turn_model_snapshot.dart';
import 'package:muse_app/core/worldbook.dart';

class _MemoryKeys implements KeyStoreBackend {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _EchoModel extends LLMModel {
  _EchoModel() : super(id: 'echo', label: 'Echo');

  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams()}) async* {
    yield 'ok';
  }
}

String _all(List<Map<String, dynamic>> messages) =>
    messages.map((m) => '${m['role']}: ${m['content']}').join('\n---\n');

void main() {
  group('macros with a context', () {
    const ctx = MacroContext(
      char: 'Aria',
      user: '阿澄',
      persona: '{{user}}是旅人',
      description: '{{char}}是森林女巫',
      personality: '冷静',
      scenario: '黑森林',
      mesExamples: '{{char}}: 你好',
      lastMessage: '最后一句',
      lastUserMessage: '玩家说的',
      lastCharMessage: '角色说的',
    );

    test('{{char}} / {{user}}, any case, and the old <BOT> / <USER> tags', () {
      expect(
          expandMacros('{{char}} 看向 {{USER}}；<BOT> 对 <user> 说', context: ctx),
          'Aria 看向 阿澄；Aria 对 阿澄 说');
    });

    test('card text macros insert the text, then expand the macros inside', () {
      expect(expandMacros('{{description}} / {{persona}}', context: ctx),
          'Aria是森林女巫 / 阿澄是旅人');
      expect(
          expandMacros('{{personality}}|{{scenario}}|{{mesExamples}}',
              context: ctx),
          '冷静|黑森林|Aria: 你好');
    });

    test('last-message macros and {{original}}', () {
      expect(
          expandMacros(
              '{{lastMessage}}|{{lastUserMessage}}|{{lastCharMessage}}|{{original}}',
              context: ctx),
          '最后一句|玩家说的|角色说的|');
    });

    test('comments, trim, newline and noop', () {
      expect(expandMacros('a{{// 作者备注：\n别删 }}b', context: ctx), 'ab');
      expect(expandMacros('上\n\n{{trim}}\n下'), '上下');
      expect(expandMacros('一{{newline}}二{{noop}}'), '一\n二');
    });

    test('{{random}} with a list picks one; single words stay as written', () {
      final picked = expandMacros('{{random:红,绿,蓝}}', random: Random(4));
      expect(['红', '绿', '蓝'], contains(picked));
      final colons = expandMacros('{{random::甲::乙}}', random: Random(4));
      expect(['甲', '乙'], contains(colons));
      expect(
          expandMacros('{{random:abc}}', random: Random(1)), '{{random:abc}}');
      expect(expandMacros('{{random:1-1}}', random: Random(1)), '1');
    });

    test('without a context the names stay as written', () {
      expect(
          expandMacros('{{char}} {{user}} <USER>'), '{{char}} {{user}} <USER>');
    });
  });

  group('prompt assembly', () {
    Map<String, dynamic> card({
      String systemPrompt = '',
      String postHistory = '',
      Map<String, dynamic>? depthPrompt,
      String examples = '',
    }) =>
        {
          'name': 'Aria',
          if (systemPrompt.isNotEmpty) 'system_prompt': systemPrompt,
          'description': '{{char}}是森林女巫，认识{{user}}很多年',
          'personality': '冷静',
          'scenario': '{{user}}在黑森林迷路',
          if (examples.isNotEmpty) 'mes_example': examples,
          if (postHistory.isNotEmpty) 'post_history_instructions': postHistory,
          if (depthPrompt != null) 'extensions': {'depth_prompt': depthPrompt},
        };

    final history = [
      {'role': 'user', 'content': '你好'},
      {'role': 'assistant', 'content': '欢迎'},
      {'role': 'user', 'content': '这里是哪'},
    ];

    test('a card system prompt comes first and keeps the description', () {
      final out = buildMessages(
          card(systemPrompt: '你扮演{{char}}，不替{{user}}说话'), const [], history);
      final system = out.first['content'] as String;
      expect(out.first['role'], 'system');
      expect(system, startsWith('你扮演Aria，不替玩家说话'));
      expect(system, contains('Aria是森林女巫，认识玩家很多年'));
      expect(system, contains("Aria's personality: 冷静"));
      expect(system, contains('Scenario: 玩家在黑森林迷路'));
      expect(system.indexOf('你扮演'), lessThan(system.indexOf('森林女巫')));
    });

    test('nothing card-shaped reaches the model with {{char}} or {{user}}', () {
      final out = buildMessages(
        card(
            systemPrompt: '{{char}} / {{user}}',
            examples: '<START>\n{{user}}: 嗨\n{{char}}: 嗨',
            postHistory: '{{char}}只写{{user}}能看到的',
            depthPrompt: {'prompt': '{{char}}记得{{user}}的名字', 'depth': 1}),
        [
          {'content': '{{char}}的家', 'position': 'before_char'},
          {'content': '{{user}}的家', 'position': 'after_char'},
          {'content': '{{char}}在附近', 'position': 'in_chat', 'depth': 2},
        ],
        history,
        authorsNote: const AuthorsNote(content: '{{char}}紧张', interval: 1),
        player: const PlayerPersona(name: '阿澄'),
      );
      final text = _all(out);
      expect(text, isNot(contains('{{char}}')));
      expect(text, isNot(contains('{{user}}')));
      expect(text, contains('Aria的家'));
      expect(text, contains('阿澄的家'));
      expect(text, contains('Aria在附近'));
      expect(text, contains('Aria紧张'));
      expect(text, contains('阿澄: 嗨'));
    });

    test('player persona: its name in {{user}}, its description after the card',
        () {
      final out = buildMessages(card(), const [], history,
          player: const PlayerPersona(
              name: '阿澄', description: '{{user}}是迷路的旅人，怕{{char}}'));
      final system = out.first['content'] as String;
      expect(system, contains('认识阿澄很多年'));
      expect(system, contains('[User Persona · 阿澄]\n阿澄是迷路的旅人，怕Aria'));
      expect(system.indexOf('Scenario:'),
          lessThan(system.indexOf('[User Persona')));
    });

    test('no persona: {{user}} reads 玩家 and no persona block is added', () {
      final out = buildMessages(card(), const [], history);
      expect(out.first['content'], contains('认识玩家很多年'));
      expect(out.first['content'], isNot(contains('[User Persona')));
    });

    test('example dialogue drops the <START> markers and keeps every block',
        () {
      final out = buildMessages(
          card(
              examples: '<START>\n{{user}}: 一\n{{char}}: 二\n<start>\n'
                  '{{user}}: 三\n{{char}}: 四\n'),
          const [],
          history);
      final system = out.first['content'] as String;
      expect(system, isNot(contains('<START>')));
      expect(system, isNot(contains('<start>')));
      expect(system,
          contains('[Conversation Example]\n玩家: 一\nAria: 二\n\n玩家: 三\nAria: 四'));
    });

    test('post-history instructions are the last message, as system', () {
      final out = buildMessages(
          card(postHistory: '{{original}}\n每次回复后写状态栏，称呼{{user}}为同伴'),
          const [],
          history,
          player: const PlayerPersona(name: '阿澄'));
      expect(out.last, {
        'role': 'system',
        'content': '每次回复后写状态栏，称呼阿澄为同伴',
        chatAnchoredKey: true,
      });
      expect(out[out.length - 2], {'role': 'user', 'content': '这里是哪'});
    });

    test('character note goes in at its depth with its role', () {
      final out = buildMessages(
          card(depthPrompt: {
            'prompt': '{{char}}在隐瞒什么',
            'depth': 1,
            'role': 'user'
          }),
          const [],
          history);
      final chat = out
          .where((m) =>
              m['role'] != 'system' || m['content'] != out.first['content'])
          .toList();
      // depth 1: just before the last message.
      expect(chat[chat.length - 2], {'role': 'user', 'content': 'Aria在隐瞒什么'});
      expect(chat.last, {'role': 'user', 'content': '这里是哪'});
    });

    test('notes that stay next to the latest turns are marked', () {
      final out = buildMessages(
          card(depthPrompt: {'prompt': '角色注释', 'depth': 1}),
          const [
            {'content': '世界书深度条目', 'position': 'in_chat', 'depth': 0},
            {'content': '世界书角色后条目', 'position': 'after_char'},
          ],
          history,
          authorsNote: const AuthorsNote(content: '作者注', interval: 1));
      Map<String, dynamic> find(String text) =>
          out.singleWhere((m) => m['content'] == text);
      expect(find('角色注释')[chatAnchoredKey], isTrue);
      expect(find('作者注')[chatAnchoredKey], isTrue);
      expect(find('世界书深度条目')[chatAnchoredKey], isTrue);
      // The leading system prompt, with the lore that belongs in it, keeps
      // its plain shape.
      expect(out.first['content'], contains('世界书角色后条目'));
      expect(out.first.containsKey(chatAnchoredKey), isFalse);
      // A note that already speaks as user or assistant needs no marker.
      final asUser = buildMessages(
          card(depthPrompt: {'prompt': '用户注释', 'depth': 1, 'role': 'user'}),
          const [],
          history);
      expect(
          asUser
              .singleWhere((m) => m['content'] == '用户注释')
              .containsKey(chatAnchoredKey),
          isFalse);
    });

    test('the global instruction goes in at its depth every turn, marked', () {
      final out = buildMessages(card(postHistory: '后置'), const [], history,
          player: const PlayerPersona(name: '阿澄'),
          instruction:
              const GlobalInstruction(content: '多写{{user}}的动作', depth: 1));
      final at = out.indexWhere((m) => m['content'] == '多写阿澄的动作');
      expect(out[at], {
        'role': 'system',
        'content': '多写阿澄的动作',
        chatAnchoredKey: true,
      });
      // depth 1: just before the latest message; post-history stays last.
      expect(out[at + 1]['content'], '这里是哪');
      expect(out.last['content'], '后置');

      final atEnd = buildMessages(card(), const [], history,
          instruction: const GlobalInstruction(content: '收尾', depth: 0));
      expect(atEnd.last['content'], '收尾');
      // Empty instructions add nothing.
      final none = buildMessages(card(), const [], history,
          instruction: const GlobalInstruction(content: '  '));
      expect(none.length, buildMessages(card(), const [], history).length);
    });

    test(
        'character note defaults: depth 4, role system; empty notes are skipped',
        () {
      final note = characterNoteSegment(
          card(depthPrompt: {'prompt': '提示', 'role': 'narrator'}))!;
      expect(note.depth, 4);
      expect(note.role, 'system');
      expect(characterNoteSegment(card(depthPrompt: {'prompt': '  '})), isNull);
      expect(characterNoteSegment(card()), isNull);
    });
  });

  group('worldbook regex keys with flags', () {
    List<String> hits(List<String> keys, String text,
            {List<String> secondary = const []}) =>
        scanWorldbook([
          for (final key in keys)
            {
              'keys': [key],
              'content': key,
              'enabled': true,
              if (secondary.isNotEmpty) ...{
                'selective': true,
                'secondary_keys': secondary,
              },
            }
        ], text)
            .map((e) => e['content'] as String)
            .toList();

    test('/x/i matches in any case', () {
      expect(hits(['/dragon/i'], 'A Dragon appears'), ['/dragon/i']);
    });

    test('flags without i are case-sensitive, as in SillyTavern', () {
      expect(hits(['/Dragon/g'], 'a dragon appears'), isEmpty);
      expect(hits(['/Dragon/g'], 'A Dragon appears'), ['/Dragon/g']);
    });

    test('a bare /x/ keeps matching in any case', () {
      expect(hits(['/dragon/'], 'A Dragon appears'), ['/dragon/']);
    });

    test('s lets . cross a line break', () {
      expect(hits(['/龙.来/s'], '龙\n来了'), ['/龙.来/s']);
      expect(hits(['/龙.来/i'], '龙\n来了'), isEmpty);
    });

    test('unknown flags make it a plain keyword', () {
      expect(hits(['/龙/z'], '龙来了'), isEmpty);
      expect(hits(['/龙/z'], '写着/龙/z的牌子'), ['/龙/z']);
    });

    test('secondary keys accept flags too', () {
      expect(hits(['城堡'], '城堡里有 DRAGON', secondary: ['/dragon/i']), ['城堡']);
      expect(hits(['城堡'], '城堡里很安静', secondary: ['/dragon/i']), isEmpty);
    });
  });

  group('group talkativeness', () {
    List<String> natural(Map<String, Map<String, dynamic>> cards, int seed) =>
        planSpeakers(
          strategy: 'natural',
          members: cards.keys.toList(),
          cards: cards,
          random: Random(seed),
        ).speakers;

    test('read from extensions, including text values', () {
      final cards = {
        'a': {
          'name': '甲',
          'extensions': {'talkativeness': '1'}
        },
        'b': {
          'name': '乙',
          'extensions': {'talkativeness': 0}
        },
      };
      for (var seed = 0; seed < 20; seed++) {
        expect(natural(cards, seed), ['a'], reason: 'seed $seed');
      }
    });

    test('top-level values from older cards still count', () {
      final cards = {
        'a': {'name': '甲', 'talkativeness': 0},
        'b': {'name': '乙', 'talkativeness': 1.0},
      };
      for (var seed = 0; seed < 20; seed++) {
        expect(natural(cards, seed), ['b'], reason: 'seed $seed');
      }
    });
  });

  group('player persona storage', () {
    late _MemoryKeys prefs;
    setUp(() {
      prefs = _MemoryKeys();
      KeyStore.setBackendsForTesting(secret: _MemoryKeys(), preferences: prefs);
    });
    tearDown(KeyStore.resetBackendsForTesting);

    test('missing or unreadable reads as the default', () async {
      expect(await readPlayerPersona(), const PlayerPersona());
      prefs.values['pref_player_persona'] = 'not json';
      expect(await readPlayerPersona(), const PlayerPersona());
      expect(const PlayerPersona().promptName, '玩家');
      expect(const PlayerPersona().openingName, '你');
    });

    test('saves trimmed and reads back', () async {
      final saved = await writePlayerPersona(
          const PlayerPersona(name: ' 阿澄 ', description: ' 旅人 '));
      expect(saved, const PlayerPersona(name: '阿澄', description: '旅人'));
      expect(await readPlayerPersona(), saved);
      expect(saved.promptName, '阿澄');
      expect(saved.openingName, '阿澄');
    });

    test('an empty persona clears the setting', () async {
      await writePlayerPersona(const PlayerPersona(name: '阿澄'));
      await writePlayerPersona(const PlayerPersona(name: '  '));
      expect(prefs.values, isNot(contains('pref_player_persona')));
    });

    test('the global instruction is kept in the same record', () async {
      final saved = await writePromptPreferences(const PromptPreferences(
        player: PlayerPersona(name: '阿澄'),
        instruction: GlobalInstruction(content: ' 简短 ', depth: 2),
      ));
      expect(saved.instruction, const GlobalInstruction(content: '简短', depth: 2));
      expect(prefs.values.keys, ['pref_player_persona']);
      // Saving only the persona keeps the instruction.
      await writePlayerPersona(const PlayerPersona(name: '小林'));
      final read = await readPromptPreferences();
      expect(read.player.name, '小林');
      expect(read.instruction, saved.instruction);
      // Clearing the persona keeps the instruction too.
      await writePlayerPersona(const PlayerPersona());
      expect((await readPromptPreferences()).instruction, saved.instruction);
      await writePromptPreferences(const PromptPreferences());
      expect(prefs.values, isEmpty);
    });

    test('an instruction too long or too deep is refused', () async {
      await expectLater(
          writePromptPreferences(PromptPreferences(
              instruction: GlobalInstruction(content: '令' * 4001))),
          throwsFormatException);
      await expectLater(
          writePromptPreferences(const PromptPreferences(
              instruction: GlobalInstruction(content: '令', depth: 101))),
          throwsFormatException);
      await expectLater(
          writePromptPreferences(const PromptPreferences(
              instruction: GlobalInstruction(content: '令', depth: -1))),
          throwsFormatException);
      expect(prefs.values, isEmpty);
    });

    test('too long is refused and nothing is saved', () async {
      await expectLater(writePlayerPersona(PlayerPersona(name: '名' * 41)),
          throwsFormatException);
      await expectLater(
          writePlayerPersona(PlayerPersona(description: '设' * 4001)),
          throwsFormatException);
      expect(prefs.values, isEmpty);
    });
  });

  group('a character turn', () {
    const sessionId = 'compat-session';
    const cardId = 'compat-card';
    late AppDatabase db;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: cardId, name: 'Aria', data: Value(jsonEncode({'name': 'Aria'}))));
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: sessionId, memberIds: Value(jsonEncode([cardId]))));
    });

    test('expands every card, lore and player text with the persona', () async {
      final model = _EchoModel();
      final session = await db.select(db.conversations).getSingle();
      late List<Map<String, dynamic>> sent;
      await runCharacterTurn(CharacterTurnInput(
        db: db,
        sessionId: sessionId,
        characterId: cardId,
        card: const {
          'name': 'Aria',
          'system_prompt': '你是{{char}}',
          'description': '{{char}}认识{{user}}',
          'post_history_instructions': '称呼{{user}}为同伴',
          'extensions': {
            'depth_prompt': {'prompt': '{{char}}在隐瞒什么', 'depth': 0},
          },
        },
        player: const PlayerPersona(name: '阿澄', description: '{{user}}是旅人'),
        ctx: GenerationContext.fromConversation(session),
        defaultProvider: model.id,
        frozenModel: (
          modelId: model.id,
          bindingModelId: model.id,
          instance: model,
          parameters: FrozenCharacterParameters(
              defaultPreset, null, 8192, StoryScale.off),
        ),
        chatText: '{{user}}来了',
        turnHistory: [
          {'role': 'user', 'content': '我是{{user}}，你是{{char}}吗'}
        ],
        sessionLore: '{{char}}的家乡在下雨',
        matchedSession: const [],
        retrievedRows: const [],
        truncator: ContextTruncate(maxContextTokens: 8192),
        contextWindow: 8192,
        charState: {},
        directorData: const {},
        gameEngineJson: const {},
        emb: LocalHashEmbedder(),
        promptLeakGuard: (messages) =>
            sent = messages.map((m) => Map<String, dynamic>.from(m)).toList(),
        outputSecretNeedles: const [],
      ));
      final text = _all(sent);
      expect(text, isNot(contains('{{')));
      expect(text, contains('你是Aria'));
      expect(text, contains('Aria认识阿澄'));
      expect(text, contains('阿澄是旅人'));
      expect(text, contains('Aria的家乡在下雨'));
      expect(text, contains('我是阿澄，你是Aria吗'));
      expect(text, contains('Aria在隐瞒什么'));
      expect(sent.last,
          {'role': 'system', 'content': '称呼阿澄为同伴', chatAnchoredKey: true});
    });
  });

  group('the turn handler reads the saved persona', () {
    late _MemoryKeys prefs;
    setUp(() async {
      prefs = _MemoryKeys();
      KeyStore.setBackendsForTesting(secret: _MemoryKeys(), preferences: prefs);
      await Engine.initForTesting();
    });
    tearDown(() {
      Engine.reset();
      KeyStore.resetBackendsForTesting();
    });

    Future<String> reply({Map<String, dynamic>? card}) async {
      final db = Engine.instance.db;
      final id = 's-${DateTime.now().microsecondsSinceEpoch}';
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: id,
          memberIds: const Value('["c1"]'),
          speakerStrategy: const Value('manual')));
      // The mock model repeats the last prompt message: here the card's
      // post-history instructions.
      final results = await handleUser(db,
          sessionId: id,
          content: '你好',
          cards: {
            'c1': card ??
                {'name': 'Aria', 'post_history_instructions': '称呼{{user}}为同伴'}
          },
          defaultProvider: 'mock');
      return results.single.content;
    }

    test('saved name', () async {
      await writePlayerPersona(const PlayerPersona(name: '阿澄'));
      expect(await reply(), contains('你刚才说：称呼阿澄为同伴'));
    });

    test('no name saved', () async {
      expect(await reply(), contains('你刚才说：称呼玩家为同伴'));
    });

    test('the global instruction reaches the model', () async {
      await writePromptPreferences(const PromptPreferences(
        player: PlayerPersona(name: '阿澄'),
        instruction: GlobalInstruction(content: '{{user}}在听', depth: 0),
      ));
      expect(await reply(card: const {'name': 'Aria'}),
          contains('你刚才说：阿澄在听'));
    });
  });

  group('openings', () {
    late AppDatabase db;
    late ApiClient api;
    late Directory sandbox;
    setUp(() async {
      KeyStore.setBackendsForTesting(
          secret: _MemoryKeys(), preferences: _MemoryKeys());
      sandbox = await Directory.systemTemp.createTemp('muse-persona-');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      api = ApiClient.forDatabase(db, cardArtStore: CardArtStore(sandbox.path));
    });
    tearDown(() async {
      await db.close();
      await sandbox.delete(recursive: true);
      KeyStore.resetBackendsForTesting();
    });

    Future<String> opening() async {
      final id = (await api.createCard({
        'name': 'Aria',
        'description': '森林女巫',
        'first_mes': '{{char}}看向{{user}}。（{{description}}）',
      }))['id'] as String;
      return (await GreetingPreview.load(api, id)).selected.text;
    }

    test('speak to the player as 你 until a name is saved', () async {
      expect(await opening(), 'Aria看向你。（森林女巫）');
    });

    test('use the saved name', () async {
      await api.savePlayerPersona(const PlayerPersona(name: '阿澄'));
      expect(await api.playerPersona(), const PlayerPersona(name: '阿澄'));
      expect(await opening(), 'Aria看向阿澄。（森林女巫）');
    });
  });
}
