// 副本里的主持席位（阶段 5）：主持的提示列出别的 Agent 扮演的角色，没人被
// 点名时主持先说，导演知道谁负责旁白和配角，内置旁白模板也坐主持。
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/agent/director_agent.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/chat/character_turn.dart';
import 'package:muse_app/core/chat/context_truncate.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/chat/speaker_planner.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/llm/chat_params.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/presets.dart';
import 'package:muse_app/core/turn_model_snapshot.dart';

class _EchoModel extends LLMModel {
  _EchoModel() : super(id: 'echo', label: 'Echo');

  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams()}) async* {
    yield 'ok';
  }
}

const _hostMark = {
  'muse': {'multi_character': true, 'seat': 'host'},
};

Map<String, dynamic> _host(String name) =>
    {'name': name, 'extensions': _hostMark};

void main() {
  group('seat helpers', () {
    final cards = <String, Map<String, dynamic>>{
      'w': _host('雾港'),
      'a': {'name': '林砚'},
      'b': {'name': '阿澄'},
    };

    test('the host of a group, none for one character', () {
      expect(isHostCard(cards['w']), isTrue);
      expect(isHostCard(cards['a']), isFalse);
      expect(
          isHostCard({
            'extensions': {
              'muse': {'multi_character': true, 'seat': 'member'},
            },
          }),
          isFalse);
      expect(hostMemberId(['a', 'w', 'b'], cards), 'w');
      expect(hostMemberId(['w'], cards), isNull,
          reason: 'one character has nobody else to leave lines to');
      expect(hostMemberId(['a', 'b'], cards), isNull);
    });

    test('the host prompt names who the others play', () {
      final prompt = hostSeatPrompt(['林砚', '阿澄']);
      expect(prompt, contains('林砚、阿澄'));
      expect(prompt, contains('不要替他们说话'));
      expect(hostSeatPrompt(const []), isEmpty);
    });

    test('the director is told who narrates and who plays themselves', () {
      final block = directorCastBlockFor(
          ['a', 'w', 'b'], cards, {'a': '林砚', 'w': '雾港', 'b': '阿澄'});
      expect(block, contains('主持：雾港'));
      expect(block, contains('林砚、阿澄'));
      expect(directorCastBlockFor(['a', 'b'], cards, const {}), isEmpty);

      final context = buildDirectorAgentTurnContext(defaultDirectorConfig(),
          castBlock: block);
      expect(context, contains('### 出场与席位'));
      expect(buildDirectorAgentTurnContext(defaultDirectorConfig()),
          isNot(contains('出场与席位')));
    });
  });

  group('speaker planning with a host', () {
    final cards = <String, Map<String, dynamic>>{
      'w': _host('雾港'),
      'a': {
        'name': '林砚',
        'extensions': {'talkativeness': '0'},
      },
      'b': {
        'name': '阿澄',
        'extensions': {'talkativeness': '1'},
      },
    };

    test('nobody named: the host speaks first, the others may follow', () {
      for (var seed = 0; seed < 20; seed++) {
        final plan = planSpeakers(
          strategy: 'natural',
          members: const ['a', 'w', 'b'],
          cards: cards,
          userContent: '我推开门。',
          hostId: 'w',
          random: Random(seed),
        );
        expect(plan.speakers.first, 'w');
        expect(plan.speakers, contains('b'), reason: 'always talkative');
        expect(plan.speakers, isNot(contains('a')), reason: 'never talks');
      }
    });

    test('a named character answers without the host', () {
      final plan = planSpeakers(
        strategy: 'natural',
        members: const ['a', 'w', 'b'],
        cards: cards,
        userContent: '林砚，你怎么看？',
        hostId: 'w',
        random: Random(1),
      );
      expect(plan.speakers, ['a']);
    });

    test('the last speaker does not speak again unless they host', () {
      final plan = planSpeakers(
        strategy: 'natural',
        members: const ['a', 'w', 'b'],
        cards: cards,
        lastSpeaker: 'b',
        hostId: 'w',
        random: Random(2),
      );
      expect(plan.speakers, ['w']);
    });

    test('manual without a choice starts with the host', () {
      expect(
          planSpeakers(
                  strategy: 'manual', members: const ['a', 'w'], hostId: 'w')
              .speakers,
          ['w']);
      expect(
          planSpeakers(
                  strategy: 'manual',
                  members: const ['a', 'w'],
                  speakerOverride: 'a',
                  hostId: 'w')
              .speakers,
          ['a']);
    });

    test('without a host nothing changes', () {
      final plan = planSpeakers(
        strategy: 'natural',
        members: const ['a', 'b'],
        cards: cards,
        random: Random(3),
      );
      expect(plan.speakers, ['b']);
    });
  });

  group('the host turn', () {
    late AppDatabase db;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's', memberIds: Value(jsonEncode(['w', 'a', 'b']))));
    });

    Future<String> systemText(String speaker, Map<String, dynamic> card,
        {List<String>? members}) async {
      if (members != null) {
        await (db.update(db.conversations)..where((t) => t.id.equals('s')))
            .write(
                ConversationsCompanion(memberIds: Value(jsonEncode(members))));
      }
      final model = _EchoModel();
      final session = await db.select(db.conversations).getSingle();
      late List<Map<String, dynamic>> sent;
      await runCharacterTurn(CharacterTurnInput(
        db: db,
        sessionId: 's',
        characterId: speaker,
        card: card,
        player: const PlayerPersona(name: '旅人'),
        ctx: GenerationContext.fromConversation(session),
        defaultProvider: model.id,
        frozenModel: (
          modelId: model.id,
          bindingModelId: model.id,
          instance: model,
          parameters: FrozenCharacterParameters(
              defaultPreset, null, 8192, StoryScale.off),
        ),
        chatText: '我推开门。',
        turnHistory: [
          {'role': 'user', 'content': '我推开门。'}
        ],
        sessionLore: '',
        matchedSession: const [],
        retrievedRows: const [],
        truncator: ContextTruncate(maxContextTokens: 8192),
        contextWindow: 8192,
        charState: {},
        directorData: const {},
        gameEngineJson: const {},
        emb: LocalHashEmbedder(),
        characterNames: const {'w': '雾港', 'a': '林砚', 'b': '阿澄'},
        promptLeakGuard: (messages) =>
            sent = messages.map((m) => Map<String, dynamic>.from(m)).toList(),
        outputSecretNeedles: const [],
      ));
      return sent
          .where((m) => m['role'] == 'system')
          .map((m) => m['content'])
          .join('\n');
    }

    test('the host is told who the other agents play', () async {
      final text = await systemText('w', _host('雾港'));
      expect(text, contains('[主持席位]'));
      expect(text, contains('林砚、阿澄'));
      expect(text, isNot(contains('{{user}}')));
      expect(text, contains('旅人'));
    });

    test('an ordinary member and a lone host get no seat prompt', () async {
      expect(await systemText('a', {'name': '林砚'}), isNot(contains('[主持席位]')));
      expect(await systemText('w', _host('雾港'), members: ['w']),
          isNot(contains('[主持席位]')));
    });
  });

  test('the built-in narrator templates host', () async {
    final root = await Directory.systemTemp.createTemp('muse-host-');
    addTearDown(() => root.delete(recursive: true));
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final api =
        ApiClient.forDatabase(db, cardArtStore: CardArtStore(root.path));
    for (final template in await api.listTemplates()) {
      final created =
          await api.createCardFromTemplate(template['name'] as String);
      final card = await api.getCard(created['id'] as String);
      expect(readMultiCharacterMark(card!),
          const MultiCharacterMark.multi(seat: CardSeat.host),
          reason: template['name'] as String);
    }
  });
}
