// SillyTavern writes V2/V3 cards with the real fields in `data` and a stale
// V1 copy of a few fields at the top level. Import must read `data`; reading
// the top level silently dropped greetings, the system prompt and the
// embedded book.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/application/greeting_preview.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/cards.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/worldbook.dart';

/// Same shape as a SillyTavern export: top-level V1 copy plus `data`.
/// The top-level copy is deliberately stale so the test shows which layer won.
Map<String, dynamic> stExport() => {
      'name': 'Mara',
      'description': 'stale top-level description',
      'personality': '',
      'scenario': '',
      'first_mes': 'stale greeting',
      'mes_example': '',
      'creatorcomment': 'stale note',
      'avatar': 'none',
      'chat': 'Mara - 2026-1-1@00h00m00s',
      'talkativeness': '0.5',
      'fav': false,
      'tags': ['harbor'],
      'create_date': '2026-1-1 @00h 00m 00s 000ms',
      'spec': 'chara_card_v3',
      'spec_version': '3.0',
      'data': {
        'name': 'Mara',
        'description': 'Runs the ferry office at the north pier.',
        'personality': 'Brisk, keeps a ledger of every favor.',
        'scenario': 'The last ferry is delayed by fog.',
        'first_mes': 'Mara looks up from the ledger. "Ticket or complaint?"',
        'mes_example': '<START>\n{{user}}: Is the ferry late?\n'
            '{{char}}: "Fog. Sit down."',
        'creator_notes': 'Test card written for this suite.',
        'system_prompt': 'You are Mara. Never speak for {{user}}.',
        'post_history_instructions': 'Keep replies short.',
        'alternate_greetings': [
          'The office is closed, but the light is on.',
          'Mara is arguing with the harbor radio.',
        ],
        'tags': ['harbor'],
        'creator': 'muse tests',
        'character_version': '1.2',
        'extensions': {
          'talkativeness': '0.5',
          'fav': false,
          'world': 'North Pier',
          'depth_prompt': {'prompt': '', 'depth': 4, 'role': 'system'},
        },
        'group_only_greetings': [],
        'character_book': {
          'name': 'North Pier',
          'entries': [
            {
              'id': 0,
              'keys': ['ferry', 'pier'],
              'secondary_keys': [],
              'comment': 'ferry',
              'content': 'The ferry runs every hour until midnight.',
              'constant': false,
              'selective': true,
              'insertion_order': 100,
              'enabled': true,
              'position': 'before_char',
              'use_regex': true,
              'extensions': {
                'position': 0,
                'exclude_recursion': false,
                'prevent_recursion': false,
                'probability': 100,
                'useProbability': true,
                'depth': 4,
                'selectiveLogic': 0,
              },
            },
            {
              'id': 1,
              'keys': [],
              'secondary_keys': [],
              'comment': 'always',
              'content': 'Fog season lasts all autumn.',
              'constant': true,
              'selective': false,
              'insertion_order': 100,
              'enabled': true,
              'position': 'before_char',
              'use_regex': true,
              'extensions': {'position': 0},
            },
          ],
        },
      },
    };

/// Card-book entries as SillyTavern exports them: the two recursion switches
/// sit in each entry's `extensions`, in snake_case, not at the top level.
///
/// lighthouse -> keeper -> fog -> harbor is a chain: each content names the
/// next key. lighthouse has prevent_recursion and fog has exclude_recursion;
/// with [controls] false both switches are written as false.
List<Map<String, dynamic>> stBookChain({bool controls = true}) {
  Map<String, dynamic> entry(int id, String key, String content,
          {bool prevent = false, bool exclude = false}) =>
      {
        'id': id,
        'keys': [key],
        'secondary_keys': [],
        'comment': key,
        'content': content,
        'constant': false,
        'selective': true,
        'insertion_order': 100,
        'enabled': true,
        'position': 'after_char',
        'use_regex': true,
        'extensions': {
          'position': 1,
          'exclude_recursion': controls && exclude,
          'prevent_recursion': controls && prevent,
          'probability': 100,
          'useProbability': true,
          'depth': 4,
          'selectiveLogic': 0,
        },
      };
  return [
    entry(0, 'lighthouse', 'The keeper lights the lamp.', prevent: true),
    entry(1, 'keeper', 'The keeper hates fog.'),
    entry(2, 'fog', 'Fog closes the harbor.', exclude: true),
    entry(3, 'harbor', 'The harbor master is asleep.'),
  ];
}

Set<Object?> _hitIds(List<Map<String, dynamic>> hits) =>
    {for (final hit in hits) hit['id']};

Uint8List _chunk(String type, List<int> data) {
  final bytes = Uint8List(12 + data.length);
  final view = ByteData.sublistView(bytes);
  view.setUint32(0, data.length);
  bytes.setRange(4, 8, ascii.encode(type));
  bytes.setRange(8, 8 + data.length, data);
  var crc = 0xffffffff;
  for (final byte in bytes.sublist(4, 8 + data.length)) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  view.setUint32(8 + data.length, crc ^ 0xffffffff);
  return bytes;
}

/// A 1x1 PNG with both `chara` (V2) and `ccv3` text chunks, as ST writes.
Uint8List _stPng(Map<String, dynamic> card) {
  final v2 = Map<String, dynamic>.from(card)
    ..['spec'] = 'chara_card_v2'
    ..['spec_version'] = '2.0';
  List<int> text(String key, Map<String, dynamic> json) => [
        ...ascii.encode(key),
        0,
        ...ascii.encode(base64.encode(utf8.encode(jsonEncode(json)))),
      ];
  return Uint8List.fromList([
    137, 80, 78, 71, 13, 10, 26, 10,
    ..._chunk('IHDR', [0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0]),
    ..._chunk('tEXt', text('chara', v2)),
    ..._chunk('tEXt', text('ccv3', card)),
    ..._chunk('IDAT', zlib.encode([0, 10, 20, 30, 255])),
    ..._chunk('IEND', []),
  ]);
}

void main() {
  setUp(() async => Engine.initForTesting());
  tearDown(() async => Engine.reset());

  group('reading the data layer', () {
    test('V2/V3 export reads data, not the stale top-level copy', () {
      final card = normalizeCard(stExport());
      expect(card['description'], 'Runs the ferry office at the north pier.');
      expect(card['first_mes'], startsWith('Mara looks up'));
      expect(card['alternate_greetings'], hasLength(2));
      expect(card['system_prompt'], 'You are Mara. Never speak for {{user}}.');
      expect(card['post_history_instructions'], 'Keep replies short.');
      expect(card['creator_notes'], 'Test card written for this suite.');
      expect(card['creator'], 'muse tests');
      expect(card['character_version'], '1.2');
      expect((card['extensions'] as Map)['world'], 'North Pier');
      expect((card['character_book'] as Map)['entries'], hasLength(2));
      expect(card['spec'], 'chara_card_v3');
      expect(card['spec_version'], '3.0');
      // Top-level export bookkeeping is not carried into the card.
      for (final key in ['data', 'chat', 'create_date', 'creatorcomment']) {
        expect(card.containsKey(key), isFalse, reason: key);
      }
    });

    test('a V2 spec whose data has no name keeps the top level', () {
      final card = normalizeCard({
        'spec': 'chara_card_v2',
        'name': 'Flat',
        'description': 'd',
        'data': {'note': 'not a card body'},
      });
      expect(card['name'], 'Flat');
      expect(card['data'], {'note': 'not a card body'});
    });

    test('cards without a V2/V3 spec keep the older rule', () {
      expect(cardFieldsInDataLayer({'name': 'x', 'data': {'name': 'y'}}),
          isFalse);
      expect(cardFieldsInDataLayer({'data': {'name': 'y'}}), isTrue);
      expect(cardFieldsInDataLayer({'name': 'x'}), isFalse);
    });

    test('preview validates the data layer', () {
      final bad = stExport();
      (bad['data'] as Map)['alternate_greetings'] = 'not a list';
      expect(
          () => previewCardFile(utf8.encode(jsonEncode(bad)), 'mara.json'),
          throwsFormatException);
    });
  });

  group('importing a SillyTavern export', () {
    late Directory temp;
    late ApiClient api;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('st_export_');
      api = ApiClient.withCardArtStore(CardArtStore(temp.path));
    });
    tearDown(() async => temp.delete(recursive: true));

    Future<void> expectFullImport(String id) async {
      final card = await api.getCard(id);
      expect(card['description'], 'Runs the ferry office at the north pier.');
      expect(card['alternate_greetings'], hasLength(2));
      expect(card['system_prompt'], 'You are Mara. Never speak for {{user}}.');
      expect(card['creator_notes'], 'Test card written for this suite.');
      expect((card['character_book'] as Map)['entries'], hasLength(2));
      expect(card.containsKey('data'), isFalse);

      final books = await api.listWorldbooks();
      final managed =
          books.where((b) => b['name'] == 'Mara · 内嵌世界书').toList();
      expect(managed, hasLength(1));
      expect(managed.single['entry_count'], 2);

      // Both greetings reach the opening switcher.
      final greeting = await GreetingPreview.load(api, id);
      expect(greeting.openings, hasLength(3));
      expect(greeting.openings.first.text, startsWith('Mara looks up'));
    }

    test('JSON export keeps every data field and the embedded book', () async {
      final bytes = utf8.encode(jsonEncode(stExport()));
      final preview = previewCardFile(bytes, 'mara.json');
      expect(preview.compatibility['parser_version'], 'muse-card-2');
      final result = await api.importCardFile(bytes, 'mara.json');
      expect(result.name, 'Mara');
      await expectFullImport(result.id);
    });

    test('PNG export (chara + ccv3 chunks) keeps the same fields', () async {
      final result = await api.importCardFile(_stPng(stExport()), 'mara.png');
      expect(result.name, 'Mara');
      await expectFullImport(result.id);
      final card = await api.getCard(result.id);
      expect(await api.cardAvatarFile(card['avatar']?.toString()), isNotNull);
    });

    test('copying into a work keeps the book and greetings', () async {
      final result = await api.importCardFile(
          utf8.encode(jsonEncode(stExport())), 'mara.json');
      final novel = await api.createNovelFromLibrary(
          kind: NovelKind.game, name: 'Pier', sourceCardIds: [result.id]);
      final members = await api.listNovelMembers(novel.novelId);
      final copy = await api.getCard(members.single.id);
      expect((copy['character_book'] as Map)['entries'], hasLength(2));
      expect(copy['alternate_greetings'], hasLength(2));
      expect(copy['system_prompt'], 'You are Mara. Never speak for {{user}}.');
    });
  });

  group('recursion switches inside a card book', () {
    Set<Object?> scan(List<Map<String, dynamic>> book, String text) =>
        _hitIds(scanWorldbook(book, text, recursive: true));

    test('prevent_recursion stops the entry content from triggering more', () {
      expect(scan(stBookChain(controls: false), 'At the lighthouse.'),
          containsAll([0, 1, 2]));
      expect(scan(stBookChain(), 'At the lighthouse.'), {0});
    });

    test('exclude_recursion blocks only hits that come from recursion', () {
      expect(scan(stBookChain(controls: false), 'Ask the keeper.'),
          containsAll([1, 2, 3]));
      expect(scan(stBookChain(), 'Ask the keeper.'), {1});
      // A direct hit still works, and its own content still recurses.
      expect(scan(stBookChain(), 'More fog tonight.'), {2, 3});
    });

    test('a top-level boolean wins over the extensions value', () {
      final keepGoing = stBookChain()..[0]['preventRecursion'] = false;
      expect(scan(keepGoing, 'At the lighthouse.'), contains(1));
      final stop = stBookChain(controls: false)..[0]['preventRecursion'] = true;
      expect(scan(stop, 'At the lighthouse.'), {0});
      final reachable = stBookChain()..[2]['excludeRecursion'] = false;
      expect(scan(reachable, 'Ask the keeper.'), contains(2));
      // A null top-level value falls back to extensions.
      final unset = stBookChain()..[0]['preventRecursion'] = null;
      expect(scan(unset, 'At the lighthouse.'), {0});
    });

    test('the explain view attributes hits the same way', () {
      Map<String, dynamic> explainOf(String text, String uid) =>
          scanWorldbookExplain(stBookChain(), text, recursive: true)
              .explains
              .singleWhere((entry) => entry['uid'] == uid);
      final keeper = explainOf('At the lighthouse.', '1');
      expect(keeper['hit'], isFalse);
      expect(keeper['noHitReason'], 'no_keyword');
      final harbor = explainOf('More fog tonight.', '3');
      expect(harbor['hit'], isTrue);
      expect(harbor['hitReason'], 'recursive');
    });

    group('after importing a SillyTavern card', () {
      late Directory temp;
      late ApiClient api;

      setUp(() async {
        temp = await Directory.systemTemp.createTemp('st_card_book_');
        api = ApiClient.withCardArtStore(CardArtStore(temp.path));
      });
      tearDown(() async => temp.delete(recursive: true));

      Map<String, dynamic> chainCard() {
        final card = stExport();
        final data = card['data'] as Map<String, dynamic>;
        data['character_book'] = {
          'name': 'North Pier',
          'recursive_scanning': true,
          'entries': stBookChain(),
        };
        return card;
      }

      test('the runtime scope of the card honours both switches', () async {
        final result = await api.importCardFile(
            utf8.encode(jsonEncode(chainCard())), 'mara.json');
        final card = await api.getCard(result.id);
        final book = card['character_book'] as Map;
        final scope = GenerationWorldbookScope.fromFrozen(
          sessionId: 's',
          novelId: null,
          cards: {'c': card},
          books: const [],
          sessionWorldbookIds: const [],
          characterWorldbookIds: const {'c': []},
          sessionEmbeddedEntries: const [],
          characterEmbeddedEntries: {
            'c': [
              for (final entry in book['entries'] as List)
                Map<String, dynamic>.from(entry as Map),
            ],
          },
        );
        final entries = scope.characterScanEntries('c');
        // The card book turns recursion on by itself (recursive_scanning).
        expect(_hitIds(scanWorldbook(entries, 'At the lighthouse.')), {0});
        expect(_hitIds(scanWorldbook(entries, 'Ask the keeper.')), {1});
        expect(_hitIds(scanWorldbook(entries, 'More fog tonight.')), {2, 3});
      });

      test('the managed book made from the card keeps them', () async {
        await api.importCardFile(
            utf8.encode(jsonEncode(chainCard())), 'mara.json');
        final books = await api.listWorldbooks();
        final managed = books.singleWhere((b) => b['name'] == 'Mara · 内嵌世界书');
        final entries = await api.getWorldbook(managed['id'].toString());
        expect(scan(entries, 'At the lighthouse.'), {0});
        expect(scan(entries, 'Ask the keeper.'), {1});
      });
    });
  });
}
