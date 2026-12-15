// SillyTavern regex scripts in three layers: rewrite the saved text, change
// only what the model sees (promptOnly), or change only what is shown
// (markdownOnly). Test data is written for these tests, not copied from cards.
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/greeting_preview.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/cards.dart' show patchCard;
import 'package:muse_app/core/chat/character_turn.dart';
import 'package:muse_app/core/chat/context_truncate.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/llm/chat_params.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/macro.dart';
import 'package:muse_app/core/presets.dart';
import 'package:muse_app/core/regex.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/core/turn_model_snapshot.dart';
import 'package:muse_app/ui/roster/regex_scripts_panel.dart';
import 'package:muse_app/ui/roster/roster_detail_page.dart';
import 'package:muse_app/ui/theme/muse_shell_theme_data.dart';
import 'package:muse_app/ui/theme/muse_shell_tokens.dart';

class _MemoryKeys implements KeyStoreBackend {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _ReplyModel extends LLMModel {
  final String reply;
  _ReplyModel(this.reply) : super(id: 'reply', label: 'Reply');

  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams()}) async* {
    yield reply;
  }
}

Map<String, dynamic> _script(String find, String replace,
        {List<int> placement = const [2],
        bool markdownOnly = false,
        bool promptOnly = false,
        Map<String, dynamic> extra = const {}}) =>
    {
      'scriptName': 'test',
      'findRegex': find,
      'replaceString': replace,
      'placement': placement,
      'markdownOnly': markdownOnly,
      'promptOnly': promptOnly,
      ...extra,
    };

String _all(List<Map<String, dynamic>> messages) =>
    messages.map((m) => '${m['role']}: ${m['content']}').join('\n---\n');

void main() {
  const macros = MacroContext(char: 'Aria', user: '阿澄');

  group('one script', () {
    String run(Map<String, dynamic> script, String text,
            {String placement = 'ai_output',
            Set<RegexLayer> layers = const {RegexLayer.saved},
            int? depth,
            bool isEdit = false}) =>
        applyRegexScripts(text, [script],
            placement: placement,
            layers: layers,
            depth: depth,
            isEdit: isEdit,
            macros: macros);

    test('replaceString with \$1, \$<name> and {{match}}', () {
      expect(run(_script(r'/(\d+)金币/g', r'<b>$1</b>枚'), '拿到3金币和5金币'),
          '拿到<b>3</b>枚和<b>5</b>枚');
      expect(run(_script(r'/(?<who>\w+)来了/', r'[$<who>]'), 'Tom来了'), '[Tom]');
      expect(run(_script(r'/好感\+\d+/g', '【{{match}}】'), '好感+5'), '【好感+5】');
      expect(run(_script(r'/(x)/', r'$2|$1'), 'x'), '|x',
          reason: 'a group that does not exist reads as empty');
    });

    test('names in the replacement expand; trimStrings cut the captures', () {
      expect(run(_script('/hi/', '{{char}}对{{user}}说'), 'hi'), 'Aria对阿澄说');
      expect(
          run(
              _script(r'/<status>([\s\S]*?)<\/status>/', r'[$1]',
                  extra: {
                    'trimStrings': ['\n', '{{char}}：']
                  }),
              '<status>\nAria：开心\n</status>'),
          '[开心]');
    });

    test('substituteRegex puts names into the pattern, escaped when asked', () {
      final raw = _script('/{{char}}说/g', '她说', extra: {'substituteRegex': 1});
      expect(run(raw, 'Aria说：走吧'), '她说：走吧');
      const dotted = MacroContext(char: 'A.B', user: 'u');
      final escaped = _script('/{{char}}/g', 'X', extra: {'substituteRegex': 2});
      expect(
          applyRegexScripts('A.B AxB', [escaped],
              placement: 'ai_output',
              layers: const {RegexLayer.saved},
              macros: dotted),
          'X AxB');
      final off = _script('/{{char}}说/g', '她说');
      expect(run(off, 'Aria说'), 'Aria说', reason: 'off by default');
    });

    test('the layer comes from markdownOnly / promptOnly', () {
      final saved = _script('/a/', 'S');
      final prompt = _script('/a/', 'P', promptOnly: true);
      final display = _script('/a/', 'D', markdownOnly: true);
      final both = _script('/a/', 'B', promptOnly: true, markdownOnly: true);
      for (final (script, layers) in [
        (saved, {RegexLayer.saved}),
        (prompt, {RegexLayer.prompt}),
        (display, {RegexLayer.display}),
        (both, {RegexLayer.prompt, RegexLayer.display}),
      ]) {
        expect(regexLayersOf(script), layers);
      }
      expect(run(saved, 'a'), 'S');
      expect(run(prompt, 'a'), 'a');
      expect(run(prompt, 'a', layers: {RegexLayer.prompt}), 'P');
      expect(run(display, 'a', layers: {RegexLayer.prompt}), 'a');
      expect(run(display, 'a', layers: {RegexLayer.display}), 'D');
      expect(run(both, 'a', layers: {RegexLayer.display}), 'B');
    });

    test('placement numbers, depth limits and runOnEdit', () {
      final user = _script('/a/', 'U', placement: [1]);
      expect(run(user, 'a'), 'a');
      expect(run(user, 'a', placement: 'user_input'), 'U');
      final recent = _script('/a/', 'R', extra: {'minDepth': 1, 'maxDepth': 2});
      expect(run(recent, 'a', depth: 0), 'a');
      expect(run(recent, 'a', depth: 1), 'R');
      expect(run(recent, 'a', depth: 3), 'a');
      expect(run(recent, 'a'), 'R', reason: 'no depth, no limit');
      expect(
          run(_script('/a/', 'R', extra: {'maxDepth': null}), 'a', depth: 9),
          'R');
      expect(run(_script('/a/', 'E'), 'a', isEdit: true), 'a');
      expect(
          run(_script('/a/', 'E', extra: {'runOnEdit': true}), 'a',
              isEdit: true),
          'E');
    });

    test('disabled scripts and broken patterns are skipped', () {
      expect(run(_script('/a/', 'X', extra: {'disabled': true}), 'a'), 'a');
      expect(run(_script('/(/', 'X'), 'a'), 'a');
    });
  });

  group('older and risky scripts', () {
    test('substituteRegex stored as true expands macros in the pattern', () {
      final script = _script('/{{char}}：/g', '', extra: {'substituteRegex': true});
      expect(
          applyRegexScripts('Aria：你好', [script],
              placement: 'ai_output',
              layers: const {RegexLayer.saved},
              macros: macros),
          '你好');
      final off = _script('/{{char}}：/g', '', extra: {'substituteRegex': false});
      expect(
          applyRegexScripts('Aria：你好', [off],
              placement: 'ai_output',
              layers: const {RegexLayer.saved},
              macros: macros),
          'Aria：你好');
    });

    test('nested unbounded repeats are recognised', () {
      for (final pattern in [
        r'(a+)+$',
        r'(?:x*y)*',
        r'(\d+)+',
        r'([a-z]+)*',
        r'((ab)+c)+',
        r'(a{2,})+',
        r'(a+){1,}',
      ]) {
        expect(regexMayHang(pattern), isTrue, reason: pattern);
      }
      for (final pattern in [
        r'<status>[\s\S]*?</status>',
        r'(\d+)',
        r'(ab)+',
        r'(a+)?',
        r'(a{1,3})+',
        r'[(+)]+',
        r'\(a+\)+',
        r'^(.*?)：',
      ]) {
        expect(regexMayHang(pattern), isFalse, reason: pattern);
      }
    });

    test('a pattern that could hang is skipped and marked on the list',
        () async {
      final risky = _script(r'/(a+)+$/', 'x', markdownOnly: true);
      final text = '${'a' * 40}b';
      final watch = Stopwatch()..start();
      expect(
          applyRegexScripts(text, [risky],
              placement: 'ai_output', layers: const {RegexLayer.display}),
          text);
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      final described = describeCardRegexScripts({
        'extensions': {
          'regex_scripts': [risky, _script('/a/', 'b')]
        }
      });
      expect(described.map((s) => s.mayHang), [true, false]);
      expect(describeRegexScript(described.first), contains('可能让界面卡死'));
      expect(describeRegexScript(described.last), isNot(contains('卡死')));
    });
  });

  group('scripts in a card', () {
    test('only a switched-on display script needs the persona', () {
      expect(cardHasDisplayRegex(null), isFalse);
      expect(
          cardHasDisplayRegex({
            'regex_scripts': [_script('/a/g', 'b')]
          }),
          isFalse,
          reason: 'a saved-layer script');
      expect(
          cardHasDisplayRegex({
            'extensions': {
              'regex_scripts': [_script('/a/g', 'b', markdownOnly: true)]
            }
          }),
          isTrue);
      expect(
          cardHasDisplayRegex({
            'extensions': {
              'regex_scripts': [
                {..._script('/a/g', 'b', markdownOnly: true), 'disabled': true}
              ]
            }
          }),
          isFalse);
    });

    final card = <String, dynamic>{
      'name': 'Aria',
      'regex_scripts': [
        {'findRegex': 'old', 'replace': 'new', 'placement': 'ai_output'},
      ],
      'extensions': {
        'depth_prompt': {'prompt': 'keep me'},
        'regex_scripts': [
          _script('/a/', 'b'),
          {
            ..._script('/<s>.*<\\/s>/s', '', markdownOnly: true),
            'scriptName': '隐藏状态栏',
            'disabled': true,
          },
          'not a script',
        ],
      },
    };

    test('both places are read, the old top-level list first', () {
      final scripts = cardRegexScripts(card);
      expect(scripts.map((s) => s['findRegex']), ['old', '/a/', '/<s>.*<\\/s>/s']);
      // A bad item in the SillyTavern list is skipped everywhere, generation
      // included; only the old top-level list still fails a turn.
      expect(cardRegexScripts(card, strict: true), hasLength(3));
      expect(
          () => cardRegexScripts({
                'regex_scripts': [null]
              }, strict: true),
          throwsA(isA<FormatException>()));
    });

    test('described for the pages', () {
      final described = describeCardRegexScripts(card);
      expect(described.map((s) => (s.source, s.index, s.name, s.enabled)), [
        ('top', 0, '正则脚本 1', true),
        ('extensions', 0, 'test', true),
        ('extensions', 1, '隐藏状态栏', false),
      ]);
      expect(described[0].placementNames, {'ai_output'});
      expect(described[2].layers, {RegexLayer.display});
    });

    test('a switch rewrites one script and keeps the rest of the card', () {
      final patch = cardRegexTogglePatch(card,
          source: 'extensions', index: 1, enabled: true);
      final next = patchCard(card, patch);
      final list = (next['extensions'] as Map)['regex_scripts'] as List;
      expect((list[1] as Map)['disabled'], isFalse);
      expect((list[1] as Map)['scriptName'], '隐藏状态栏');
      expect(list[0], card['extensions']['regex_scripts'][0]);
      expect(list[2], 'not a script');
      expect((next['extensions'] as Map)['depth_prompt'], {'prompt': 'keep me'});
      expect(
          () => cardRegexTogglePatch(card,
              source: 'extensions', index: 2, enabled: false),
          throwsStateError);
    });
  });

  group('a character turn', () {
    const sessionId = 'regex-session';
    const cardId = 'regex-card';
    late AppDatabase db;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: cardId, name: 'Aria', data: Value(jsonEncode({'name': 'Aria'}))));
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: sessionId, memberIds: Value(jsonEncode([cardId]))));
    });

    Future<(List<Map<String, dynamic>>, String)> turn(
        Map<String, dynamic> card, String reply,
        {List<Map<String, String?>> history = const [],
        String sessionLore = ''}) async {
      final model = _ReplyModel(reply);
      final session = await db.select(db.conversations).getSingle();
      late List<Map<String, dynamic>> sent;
      final result = await runCharacterTurn(CharacterTurnInput(
        db: db,
        sessionId: sessionId,
        characterId: cardId,
        card: card,
        player: const PlayerPersona(name: '阿澄'),
        ctx: GenerationContext.fromConversation(session),
        defaultProvider: model.id,
        frozenModel: (
          modelId: model.id,
          bindingModelId: model.id,
          instance: model,
          parameters: FrozenCharacterParameters(
              defaultPreset, null, 8192, StoryScale.off),
        ),
        chatText: '',
        turnHistory: [...history],
        sessionLore: sessionLore,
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
      return (sent, result.content);
    }

    Map<String, dynamic> cardWith(List<Map<String, dynamic>> scripts) => {
          'name': 'Aria',
          'extensions': {'regex_scripts': scripts},
        };

    test('the saved reply is rewritten; display-only and prompt-only are not',
        () async {
      final (_, saved) = await turn(
          cardWith([
            _script(r'/<status>([\s\S]*?)<\/status>/g', r'（$1）'),
            _script('/开心/g', '😊', markdownOnly: true),
            _script('/（/g', '[', promptOnly: true),
          ]),
          '你好。<status>开心</status>');
      expect(saved, '你好。（开心）');
    });

    test('prompt-only scripts change history by role and depth, not the rows',
        () async {
      final history = <Map<String, String?>>[
        {'role': 'user', 'content': '旧问题'},
        {'role': 'assistant', 'content': '旧回答<s>长状态</s>', 'character_id': cardId},
        {'role': 'user', 'content': '新问题'},
        {'role': 'assistant', 'content': '新回答<s>长状态</s>', 'character_id': cardId},
      ];
      final (sent, _) = await turn(
          cardWith([
            // Drop old status blocks from what the model reads, keep the newest.
            _script(r'/<s>[\s\S]*?<\/s>/g', '', promptOnly: true,
                extra: {'minDepth': 1}),
            _script('/问题/g', '提问', placement: [1], promptOnly: true),
            _script('/回答/g', 'XX', markdownOnly: true),
          ]),
          'ok',
          history: history);
      final text = _all(sent);
      expect(text, contains('旧回答\n'));
      expect(text, isNot(contains('旧回答<s>')));
      expect(text, contains('新回答<s>长状态</s>'));
      expect(text, contains('旧提问'));
      expect(text, contains('新提问'));
      expect(text, isNot(contains('XX')));
      expect(history[1]['content'], '旧回答<s>长状态</s>',
          reason: 'the caller history is not changed');
    });

    test('worldbook text takes rewrite and prompt-only scripts', () async {
      final (sent, _) = await turn(
          cardWith([
            _script('/龙/g', '巨龙', placement: [5]),
            _script('/山/g', '高山', placement: [5], promptOnly: true),
            _script('/洞/g', '深洞', placement: [5], markdownOnly: true),
          ]),
          'ok',
          sessionLore: '龙住在山里的洞');
      expect(_all(sent), contains('巨龙住在高山里的洞'));
    });

    test('a broken script list fails before the model is called', () async {
      final model = _ReplyModel('never');
      final session = await db.select(db.conversations).getSingle();
      var called = false;
      await expectLater(
          runCharacterTurn(CharacterTurnInput(
            db: db,
            sessionId: sessionId,
            characterId: cardId,
            card: const {
              'name': 'Aria',
              'regex_scripts': ['malformed'],
            },
            ctx: GenerationContext.fromConversation(session),
            defaultProvider: model.id,
            frozenModel: (
              modelId: model.id,
              bindingModelId: model.id,
              instance: model,
              parameters: FrozenCharacterParameters(
                  defaultPreset, null, 8192, StoryScale.off),
            ),
            chatText: '',
            turnHistory: [],
            sessionLore: '',
            matchedSession: const [],
            retrievedRows: const [],
            truncator: ContextTruncate(maxContextTokens: 8192),
            contextWindow: 8192,
            charState: {},
            directorData: const {},
            gameEngineJson: const {},
            emb: LocalHashEmbedder(),
            promptLeakGuard: (_) => called = true,
            outputSecretNeedles: const [],
          )),
          throwsA(isA<FormatException>()));
      expect(called, isFalse);
    });
  });

  group('the turn handler', () {
    setUp(() async {
      KeyStore.setBackendsForTesting(
          secret: _MemoryKeys(), preferences: _MemoryKeys());
      await Engine.initForTesting();
    });
    tearDown(() {
      Engine.reset();
      KeyStore.resetBackendsForTesting();
    });

    test('rewrites the player message before it is saved', () async {
      final db = Engine.instance.db;
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's1',
          memberIds: const Value('["c1"]'),
          speakerStrategy: const Value('manual')));
      // The mock model repeats the last prompt message.
      final results = await handleUser(db,
          sessionId: 's1',
          content: '我带了苹果',
          cards: {
            'c1': {
              'name': 'Aria',
              'extensions': {
                'regex_scripts': [
                  _script('/苹果/g', '{{char}}的香蕉', placement: [1]),
                  _script('/香蕉/g', '橘子', placement: [1], promptOnly: true),
                  _script('/我/g', '你', placement: [1], markdownOnly: true),
                ],
              },
            },
          },
          defaultProvider: 'mock');
      final user = await (db.select(db.messages)
            ..where((t) => t.role.equals('user')))
          .getSingle();
      expect(user.content, '我带了Aria的香蕉');
      expect(results.single.content, contains('我带了Aria的橘子'));
    });

    test('a broken item in the SillyTavern list does not stop a turn',
        () async {
      final db = Engine.instance.db;
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's2',
          memberIds: const Value('["c1"]'),
          speakerStrategy: const Value('manual')));
      final results = await handleUser(db,
          sessionId: 's2',
          content: '你好',
          cards: {
            'c1': {
              'name': 'Aria',
              'extensions': {
                'regex_scripts': [
                  null,
                  _script('/你好/g', '早上好', placement: [1]),
                ],
              },
            },
          },
          defaultProvider: 'mock');
      expect(results.single.content, contains('早上好'));
    });

    test('regeneration does not rewrite the saved player message', () {
      const cards = {
        'c1': {
          'name': 'Aria',
          'regex_scripts': [
            {'findRegex': 'a', 'replaceString': 'b', 'placement': [1]},
          ],
        },
      };
      expect(rewriteUserInput('a', cards, const PlayerPersona()), 'b');
      expect(
          rewriteUserInput('a', {...cards, 'c2': cards['c1']!},
              const PlayerPersona()),
          'b',
          reason: 'the same script in two cards runs once');
    });
  });

  group('with the app', () {
    late AppDatabase db;
    late ApiClient api;
    late Directory sandbox;
    setUp(() async {
      KeyStore.setBackendsForTesting(
          secret: _MemoryKeys(), preferences: _MemoryKeys());
      sandbox = await Directory.systemTemp.createTemp('muse-regex-');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      api = ApiClient.forDatabase(db, cardArtStore: CardArtStore(sandbox.path));
    });
    tearDown(() async {
      await db.close();
      await sandbox.delete(recursive: true);
      KeyStore.resetBackendsForTesting();
    });

    Map<String, dynamic> stCard() => {
          'spec': 'chara_card_v2',
          'spec_version': '2.0',
          'data': {
            'name': 'Aria',
            'first_mes': '欢迎。<status>好感 10</status>',
            'extensions': {
              'regex_scripts': [
                {
                  ..._script(r'/<status>([\s\S]*?)<\/status>/g', r'【$1】'),
                  'scriptName': '整理状态栏',
                },
                {
                  ..._script('/好感/g', '♥', markdownOnly: true),
                  'scriptName': '好感图标',
                },
              ],
            },
          },
        };

    test('the first line from the opening preview is rewritten too',
        () async {
      final card = stCard();
      ((card['data'] as Map)['extensions'] as Map)['regex_scripts'] = [
        _script('/苹果/g', '{{char}}的香蕉', placement: [1]),
      ];
      final imported =
          await api.importCardFile(utf8.encode(jsonEncode(card)), 'aria.json');
      Future<({String sessionId, List<String> memberIds, bool reused})>
          start() => api.startGameChat(
              operationId: 'first-line',
              cardId: imported.id,
              opening: GameChatOpening.none,
              initialUserMessage: '我带了苹果');
      final session = await start();
      final saved = await (db.select(db.messages)
            ..where((t) => t.role.equals('user')))
          .getSingle();
      expect(saved.content, '我带了Aria的香蕉');
      // The saved row is still recognised as the pending first line, and
      // replaying the same request reuses the chat.
      final pending = await api.pendingFirstGameReply(session.sessionId, 'main');
      expect(pending, (messageId: saved.id, content: '我带了Aria的香蕉'));
      expect((await start()).reused, isTrue);
    });

    test('import shows the scripts; the switch saves a new revision', () async {
      final bytes = utf8.encode(jsonEncode(stCard()));
      final preview = await api.previewCardImport(bytes, 'aria.json');
      final view = await api.describeCardImport(preview);
      expect(view.regexScripts.map((s) => (s.name, s.enabled)),
          [('整理状态栏', true), ('好感图标', true)]);

      final imported = await api.importCardFile(bytes, 'aria.json');
      final before = (await api.getCardDetail(imported.id))!.currentRevisionId;
      await api.setCardRegexScriptEnabled(imported.id,
          source: 'extensions', index: 1, enabled: false);
      final card = await api.getCard(imported.id);
      expect(describeCardRegexScripts(card).map((s) => s.enabled),
          [true, false]);
      expect((await api.getCardDetail(imported.id))!.currentRevisionId,
          isNot(before));
    });

    test('openings: rewrite layer saved, display layer only shown', () async {
      final imported =
          await api.importCardFile(utf8.encode(jsonEncode(stCard())), 'a.json');
      final preview = await GreetingPreview.load(api, imported.id);
      expect(preview.selected.text, '欢迎。【好感 10】');
      expect(preview.displayText(preview.selected.text), '欢迎。【♥ 10】');
    });

    test('the chat shows display-only changes and keeps the saved text',
        () async {
      final imported =
          await api.importCardFile(utf8.encode(jsonEncode(stCard())), 'a.json');
      final created = await api.createSession(
          mode: 'chat', memberIds: [imported.id], name: 'regex chat');
      final sid = created.id;
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm1',
          sessionId: sid,
          role: 'assistant',
          characterId: Value(imported.id),
          content: const Value('好感 10'),
          storyLineId: const Value('main')));
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm2',
          sessionId: sid,
          role: 'user',
          content: const Value('好感？'),
          storyLineId: const Value('main')));
      final chat = ChatController(
          gateway: ApiChatGateway(api),
          sessionId: sid,
          memberIds: [imported.id]);
      addTearDown(chat.dispose);
      await chat.initialize();
      final messages = chat.state.messages;
      final reply = messages.firstWhere((m) => m.isAssistant);
      final mine = messages.firstWhere((m) => m.isUser);
      expect(chat.displayContent(reply, depth: 1), '♥ 10');
      expect(reply.content, '好感 10');
      expect(chat.displayContent(mine, depth: 0), '好感？',
          reason: 'the script only covers character replies');
    });

    test("display scripts see the player's name", () async {
      await api.savePlayerPersona(const PlayerPersona(name: '阿澄'));
      final card = await api.createCard({
        'name': 'Aria',
        'extensions': {
          'regex_scripts': [
            _script('/旅人/g', '{{user}}', markdownOnly: true),
          ],
        },
      });
      final id = card['id'] as String;
      final sid = (await api.createSession(
              mode: 'chat', memberIds: [id], name: 'persona chat'))
          .id;
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'p1',
          sessionId: sid,
          role: 'assistant',
          characterId: Value(id),
          content: const Value('欢迎，旅人。'),
          storyLineId: const Value('main')));
      final chat = ChatController(
          gateway: ApiChatGateway(api), sessionId: sid, memberIds: [id]);
      addTearDown(chat.dispose);
      await chat.initialize();
      final reply = chat.state.messages.single;
      expect(chat.displayContent(reply, depth: 0), '欢迎，阿澄。');
      expect(reply.content, '欢迎，旅人。');
    });

    testWidgets('detail page lists the scripts and turns one off',
        (tester) async {
      late String id;
      await tester.runAsync(() async {
        id = (await api.importCardFile(
                utf8.encode(jsonEncode(stCard())), 'a.json'))
            .id;
      });
      await tester.pumpWidget(MaterialApp(
          home: MuseShellScope(
              palette: MuseShellPalette.library,
              child: RosterDetailPage(api: api, cardId: id))));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      final toggle = find.byKey(const Key('regex-script-extensions-1'));
      await tester.scrollUntilVisible(toggle, 200,
          scrollable: find.byType(Scrollable).first);
      await Scrollable.ensureVisible(tester.element(toggle), alignment: 0.5);
      await tester.pump();
      expect(find.text('整理状态栏'), findsOneWidget);
      expect(find.text('好感图标'), findsOneWidget);
      await tester.tap(toggle);
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      late Map<String, dynamic> card;
      await tester.runAsync(() async => card = await api.getCard(id));
      expect(describeCardRegexScripts(card).map((s) => s.enabled),
          [true, false]);
      expect(tester.widget<Switch>(toggle).value, isFalse);
    });
  });
}
