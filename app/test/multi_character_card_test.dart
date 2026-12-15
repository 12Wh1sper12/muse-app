// Multi-character cards: import only detects them by rules and stores the
// user's decision in `extensions.muse`; it never splits or rewrites a card.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/application/file_operations.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/cards.dart';
import 'package:muse_app/core/engine.dart';

/// A world card: one narrator voicing a cast of NPCs.
Map<String, dynamic> worldCard() => {
      'spec': 'chara_card_v2',
      'spec_version': '2.0',
      'data': {
        'name': 'Harbor Watch',
        'description': '[Harbor Watch]\nPremise: a night shift on the docks.\n'
            '- Marta: harbor master, counts every crate.\n'
            '- Ivo: crane operator, sings off key.\n'
            '- Sela: customs clerk, never sleeps.',
        'personality': '',
        'scenario': '{{user}} joins the night shift.',
        'first_mes': 'The fog horn sounds twice.',
        'system_prompt': 'You are the narrator of Harbor Watch. You run the '
            'docks and voice every NPC; never speak for {{user}}.',
        'tags': ['multi-npc', 'Scenario', 'slice-of-life'],
        'extensions': {'talkativeness': '0.5'},
      },
    };

/// A single character with profile fields in a bullet list.
Map<String, dynamic> singleCard() => {
      'spec': 'chara_card_v2',
      'spec_version': '2.0',
      'data': {
        'name': 'Mara',
        'description': '- Age: 41\n- Appearance: grey coat, ink on her cuffs\n'
            '- Personality: brisk\n- Likes: ledgers, tea',
        'personality': 'Keeps a ledger of every favor.',
        'scenario': 'The ferry office at night.',
        'first_mes': '"Ticket or complaint?"',
        'system_prompt': 'You are Mara. Never speak for {{user}}.',
        'tags': ['modern', 'cozy'],
      },
    };

Map<String, dynamic> card(Map<String, dynamic> wrapped) =>
    normalizeCard(wrapped);

void main() {
  group('rule-based detection', () {
    test('a world card is suggested with each reason', () {
      final result = detectMultiCharacter(card(worldCard()));
      expect(result.likely, isTrue);
      final kinds = result.evidence.map((e) => e.kind).toSet();
      expect(kinds, {
        MultiCharacterEvidenceKind.tag,
        MultiCharacterEvidenceKind.prompt,
        MultiCharacterEvidenceKind.cast,
      });
      expect(
          result.evidence
              .where((e) => e.kind == MultiCharacterEvidenceKind.tag)
              .map((e) => e.detail),
          ['multi-npc', 'Scenario']);
      expect(
          result.evidence
              .firstWhere((e) => e.kind == MultiCharacterEvidenceKind.cast)
              .detail,
          'Marta、Ivo、Sela');
    });

    test('Chinese prompts and a numbered cast are recognised', () {
      final result = detectMultiCharacter({
        'name': '夜市',
        'system_prompt': '你是这座夜市的世界执行者，负责扮演夜市的一切。'
            '核心 NPC：①灯婆——提灯人；②阿肆——食摊主；③无面先生——旧物摊主。',
        'tags': ['治愈'],
      });
      expect(result.likely, isTrue);
      expect(result.evidence.map((e) => e.kind),
          contains(MultiCharacterEvidenceKind.prompt));
      expect(
          result.evidence
              .firstWhere((e) => e.kind == MultiCharacterEvidenceKind.cast)
              .detail,
          '灯婆、阿肆、无面先生');
      expect(
          detectMultiCharacter({
            'name': 'x',
            'system_prompt': '请扮演镇上所有的居民，轮流说话。',
          }).likely,
          isTrue);
    });

    test('twins listed with Name: lines count as a cast', () {
      final result = detectMultiCharacter({
        'name': 'The Vale Twins',
        'description': 'Name: Aki\nAge: 19\n\nName: Yuki\nAge: 19',
      });
      expect(result.likely, isTrue);
      expect(result.evidence.single.detail, 'Aki、Yuki');
    });

    test('a single character with profile bullets is not suggested', () {
      final result = detectMultiCharacter(card(singleCard()));
      expect(result.evidence, isEmpty);
      expect(result.likely, isFalse);
    });

    test('an explicit single-character tag wins over other signals', () {
      final wrapped = worldCard();
      ((wrapped['data'] as Map)['tags'] as List).add('Single Character');
      final result = detectMultiCharacter(card(wrapped));
      expect(result.evidence, isNotEmpty);
      expect(result.singleTag, 'Single Character');
      expect(result.likely, isFalse);
    });
  });

  group('the mark in extensions.muse', () {
    test('writing keeps other extensions and reads back', () {
      final marked = withMultiCharacterMark(card(worldCard()),
          const MultiCharacterMark.multi(seat: CardSeat.member));
      final extensions = marked['extensions'] as Map;
      expect(extensions['talkativeness'], '0.5');
      expect(extensions['muse'], {'multi_character': true, 'seat': 'member'});
      expect(readMultiCharacterMark(marked),
          const MultiCharacterMark.multi(seat: CardSeat.member));

      final single =
          withMultiCharacterMark(marked, const MultiCharacterMark.single());
      expect((single['extensions'] as Map)['muse'],
          {'multi_character': false, 'seat': null});
      expect(readMultiCharacterMark(single), const MultiCharacterMark.single());
    });

    test('a missing or malformed mark reads as unset', () {
      expect(readMultiCharacterMark({'name': 'x'}), isNull);
      expect(
          readMultiCharacterMark({
            'extensions': {
              'muse': {'multi_character': 'yes'}
            }
          }),
          isNull);
      // An unknown seat on a multi card falls back to host.
      expect(
          readMultiCharacterMark({
            'extensions': {
              'muse': {'multi_character': true, 'seat': 'pilot'}
            }
          }),
          const MultiCharacterMark.multi());
    });
  });

  group('import and library', () {
    late Directory temp;
    late ApiClient api;

    setUp(() async {
      await Engine.initForTesting();
      temp = await Directory.systemTemp.createTemp('multi_character_');
      api = ApiClient.withCardArtStore(CardArtStore(temp.path));
    });
    tearDown(() async {
      Engine.reset();
      await temp.delete(recursive: true);
    });

    List<int> bytes(Map<String, dynamic> card) => utf8.encode(jsonEncode(card));

    test('the import preview carries the detection and a host suggestion',
        () async {
      final preview =
          await api.previewCardImport(bytes(worldCard()), 'harbor.json');
      final view = await api.describeCardImport(preview);
      expect(view.multiCharacter.likely, isTrue);
      expect(view.existingMark, isNull);
      expect(view.suggestedMark, const MultiCharacterMark.multi());

      final single = await api.describeCardImport(
          await api.previewCardImport(bytes(singleCard()), 'mara.json'));
      expect(single.multiCharacter.likely, isFalse);
      expect(single.suggestedMark, isNull);
    });

    test('a mark already in the file is offered as is', () async {
      final wrapped = worldCard();
      (wrapped['data'] as Map)['extensions'] = {
        'muse': {'multi_character': false, 'seat': null}
      };
      final view = await api.describeCardImport(
          await api.previewCardImport(bytes(wrapped), 'harbor.json'));
      expect(view.multiCharacter.likely, isTrue);
      expect(view.suggestedMark, const MultiCharacterMark.single());
    });

    test('confirming writes the chosen mark; no mark writes nothing', () async {
      final operation = CardImportOperation(api);
      await operation.preview(bytes(worldCard()), 'harbor.json');
      final saved = await operation.confirm(
          mark: const MultiCharacterMark.multi(seat: CardSeat.member));
      final stored = await api.getCard(saved.id);
      expect(readMultiCharacterMark(stored),
          const MultiCharacterMark.multi(seat: CardSeat.member));
      expect((stored['extensions'] as Map)['talkativeness'], '0.5');

      final plain = await api.importCardFile(bytes(singleCard()), 'mara.json');
      final plainCard = await api.getCard(plain.id);
      expect(readMultiCharacterMark(plainCard), isNull);

      final summaries = {
        for (final summary in await api.listGameCards()) summary.id: summary
      };
      expect(summaries[saved.id]!.isMultiCharacter, isTrue);
      expect(summaries[saved.id]!.multiCharacter!.seat, CardSeat.member);
      expect(summaries[saved.id]!.tags,
          ['multi-npc', 'Scenario', 'slice-of-life']);
      expect(summaries[plain.id]!.isMultiCharacter, isFalse);
    });

    test('changing the mark makes a revision and leaves copies alone',
        () async {
      final saved = await api.importCardFile(bytes(worldCard()), 'harbor.json',
          mark: const MultiCharacterMark.multi());
      final novel = await api.createNovelFromLibrary(
          kind: NovelKind.game, name: 'Docks', sourceCardIds: [saved.id]);
      final before = await api.getCardDetail(saved.id);

      await api.setCardMultiCharacterMark(
          saved.id, const MultiCharacterMark.single());

      final after = await api.getCardDetail(saved.id);
      expect(after!.currentRevisionId, isNot(before!.currentRevisionId));
      final library = await api.getCard(saved.id);
      expect(
          readMultiCharacterMark(library), const MultiCharacterMark.single());
      expect((library['extensions'] as Map)['talkativeness'], '0.5');

      final copy = await api.getCard(novel.memberIds.single);
      expect(readMultiCharacterMark(copy), const MultiCharacterMark.multi());
    });
  });
}
