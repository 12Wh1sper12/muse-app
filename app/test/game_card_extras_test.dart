// 阶段 5 顺手项：昵称进 {{char}}、仅群聊开场白、世界书"只对指定角色生效"。
// 测试数据按酒馆的写法自己写，不放真卡原文。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/greeting_preview.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/prompt.dart';
import 'package:muse_app/core/services/key_store.dart';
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

void main() {
  group('nickname', () {
    test('{{char}} reads the nickname, the name stays the name', () {
      final card = {'name': '林砚之', 'nickname': ' 阿砚 '};
      expect(macroCharName(card), '阿砚');
      final macros = promptMacroContext(card, const PlayerPersona());
      expect(macros.char, '阿砚');
      expect(macroCharName({'name': '林砚之', 'nickname': ''}), '林砚之');
      expect(macroCharName({'name': '林砚之'}), '林砚之');
    });
  });

  group('openings', () {
    late ApiClient api;
    late Directory root;

    setUp(() async {
      KeyStore.setBackendsForTesting(
          secret: _MemoryKeys(), preferences: _MemoryKeys());
      root = await Directory.systemTemp.createTemp('muse-extras-');
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      api = ApiClient.forDatabase(db, cardArtStore: CardArtStore(root.path));
    });

    tearDown(() async {
      KeyStore.resetBackendsForTesting();
      await root.delete(recursive: true);
    });

    test('group-only greetings are offered only to a group', () async {
      final id = (await api.createCard({
        'name': '林砚之',
        'nickname': '阿砚',
        'first_mes': '{{char}}点亮了灯。',
        'alternate_greetings': ['雨停了。'],
        'group_only_greetings': ['{{char}}看了看在场的每个人。', '  '],
      }))['id'] as String;

      final solo = await GreetingPreview.load(api, id);
      expect(solo.openings.map((o) => o.text), ['阿砚点亮了灯。', '雨停了。']);

      final group = await GreetingPreview.load(api, id, group: true);
      expect(group.openings.map((o) => o.text),
          ['阿砚点亮了灯。', '雨停了。', '阿砚看了看在场的每个人。']);
      expect(group.openings.last.kind, GameOpeningKind.custom);
      expect(group.name, '林砚之', reason: 'labels keep the name');
    });
  });

  group('only for some characters', () {
    Map<String, dynamic> entry(Map<String, dynamic> filter) =>
        {'content': 'x', 'characterFilter': filter};

    test('names and tags, in any case, or excluded', () {
      final onlyLin = entry({
        'isExclude': false,
        'names': ['林砚'],
        'tags': [],
      });
      expect(worldbookEntryAppliesTo(onlyLin, names: ['林砚']), isTrue);
      expect(worldbookEntryAppliesTo(onlyLin, names: ['阿澄']), isFalse);

      final byTag = entry({
        'names': [],
        'tags': ['Sailor'],
      });
      expect(worldbookEntryAppliesTo(byTag, names: ['阿澄'], tags: ['sailor']),
          isTrue);
      expect(worldbookEntryAppliesTo(byTag, names: ['林砚']), isFalse);

      final notLin = entry({
        'isExclude': true,
        'names': ['林砚'],
      });
      expect(worldbookEntryAppliesTo(notLin, names: ['林砚']), isFalse);
      expect(worldbookEntryAppliesTo(notLin, names: ['阿澄']), isTrue);

      expect(worldbookEntryAppliesTo({'content': 'x'}, names: ['林砚']), isTrue);
      expect(
          worldbookEntryAppliesTo(entry({'names': [], 'tags': []}),
              names: ['林砚']),
          isTrue,
          reason: 'an empty filter applies to everyone');
      expect(
          worldbookEntryAppliesTo({
            'content': 'x',
            'extensions': {
              'character_filter': {
                'names': ['阿澄'],
              },
            },
          }, names: [
            '林砚'
          ]),
          isFalse,
          reason: 'card books keep the filter in extensions');
    });

    test('a speaker sees the matched entries meant for them', () {
      final all = {'content': '雾很浓'};
      final lin = entry({
        'names': ['阿砚'],
      });
      final notLin = entry({
        'isExclude': true,
        'names': ['林砚之'],
      });
      final matched = [all, lin, notLin];
      final card = {
        'name': '林砚之',
        'nickname': '阿砚',
        'tags': ['守灯人'],
      };
      expect(worldbookEntriesFor(matched, card), [all, lin]);
      final other = worldbookEntriesFor(matched, {'name': '阿澄'});
      expect(other, [all, notLin]);
      final plain = [all];
      expect(identical(worldbookEntriesFor(plain, card), plain), isTrue,
          reason: 'nothing filtered: the same list');
    });
  });
}
