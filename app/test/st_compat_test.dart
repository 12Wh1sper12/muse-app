// 酒馆（SillyTavern）兼容性验证：V3 角色卡导入 + 世界书扫描 + 提示组装。
//
// 卡字段对齐 ST chara_card_v3：spec/name/description/personality/scenario/
// first_mes/mes_example/system_prompt/creator_notes/character_book.entries。
// 世界书条目字段对齐 ST world-info.js 默认值（keys/secondary_keys/selectiveLogic/
// constant/sticky/cooldown/delay/probability/preventRecursion/group）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/core/cards.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/prompt.dart';
import 'package:muse_app/core/worldbook.dart';

/// 一份符合酒馆 V3 规范的角色卡（字段与 ST 完全一致）。
final stV3Card = {
  'spec': 'chara_card_v3',
  'spec_version': '2.0',
  'name': '艾拉',
  'description': '森林女巫，冷静神秘。',
  'personality': '冷静、细腻、有距离感。',
  'scenario': '黑森林深处的小木屋。',
  'first_mes': '*推开门，烛火摇曳* 你来了，旅人。',
  'mes_example': '<START>\n{{user}}: 你好\n{{char}}: 你终于来了。',
  'creator_notes': '测试用酒馆卡',
  'system_prompt': '你是艾拉，黑森林的女巫。',
  'post_history_instructions': '',
  'alternate_greetings': [],
  'tags': ['女巫', '奇幻'],
  'creator': 'test',
  'character_version': '1.0',
  'extensions': {},
  'character_book': {
    'name': '艾拉的世界',
    'description': '世界观设定',
    'scan_depth': 50,
    'token_budget': 500,
    'recursive_scanning': true,
    'entries': [
      // 标准关键词条目
      {
        'keys': ['城堡', 'castle'],
        'content': '艾拉的城堡坐落在黑森林中央，墙壁爬满藤蔓。',
        'extensions': {},
        'enabled': true,
        'insertion_order': 100,
        'case_sensitive': false,
        'name': '城堡',
        'priority': 10,
        'id': 1,
        'comment': '',
        'selective': true,
        'secondary_keys': ['森林', '藤蔓'],
        'constant': false,
        'position': 'before_char',
        'use_regex': false,
        'delay': 0,
        'probability': 100,
        'selectiveLogic': 0,
        'group': '',
        'group_override': false,
        'group_weight': 100,
        'prevent_recursion': true,
        'scan_depth': 50,
        'match_whole_words': false,
        'use_group_scoring': false,
        'automation_id': '',
        'role': 0,
        'sticky': 0,
        'cooldown': 0,
      },
      // constant 常驻条目
      {
        'keys': ['世界'],
        'content': '这是一个魔法与剑的世界。',
        'constant': true,
        'enabled': true,
        'insertion_order': 200,
        'id': 2,
        'position': 'before_char',
        'selectiveLogic': 0,
      },
      // 正则条目
      {
        'keys': ['/\\d+/'],
        'content': '数字相关提示。',
        'enabled': true,
        'insertion_order': 300,
        'id': 3,
        'constant': false,
      },
    ],
  },
};

void main() {
  setUp(() async {
    await Engine.initForTesting();
  });

  tearDown(() async {
    Engine.reset();
  });

  group('酒馆 V3 角色卡兼容', () {
    test('normalizeCard 保留 spec 不覆盖', () {
      final normalized = normalizeCard(stV3Card);
      expect(normalized['spec'], 'chara_card_v3');
      expect(normalized['name'], '艾拉');
    });

    test('JSON 字符串导入 → 入库可读', () async {
      final temp = await Directory.systemTemp.createTemp('st_card_import_');
      addTearDown(() => temp.delete(recursive: true));
      final api = ApiClient.withCardArtStore(CardArtStore(temp.path));
      final jsonStr = jsonEncode(stV3Card);
      final result =
          await api.importCardFile(utf8.encode(jsonStr), 'ella.json');
      expect(result.name, '艾拉');

      final card = await api.getCard(result.id);
      expect(card['spec'], 'chara_card_v3');
      expect(card['system_prompt'], '你是艾拉，黑森林的女巫。');
      final book = card['character_book'] as Map<String, dynamic>;
      final entries = book['entries'] as List;
      expect(entries.length, 3);
    });

    test('PNG 角色卡导入（ST 卡 PNG 内嵌 ccv3）', () async {
      final temp = await Directory.systemTemp.createTemp('st_png_import_');
      addTearDown(() => temp.delete(recursive: true));
      final api = ApiClient.withCardArtStore(CardArtStore(temp.path));
      final bytes =
          await File('test/fixtures/cards/ccv3_card.png').readAsBytes();
      final result = await api.importCardFile(bytes, 'ella.png');
      expect(result.name, '艾拉');
      final card = await api.getCard(result.id);
      expect(await (await api.cardAvatarFile(card['avatar']))!.readAsBytes(),
          bytes);
    });
  });

  group('酒馆世界书条目扫描', () {
    test('标准关键词条目命中（selective 副键）', () {
      final entries = (stV3Card['character_book'] as Map)['entries'] as List;
      final casted = entries.cast<Map<String, dynamic>>().toList();
      // 文本含"城堡"+"森林"，应命中 entry 1（selective AND_ANY）
      final matched = scanWorldbook(casted, '我走进城堡，森林的藤蔓垂下');
      expect(matched.any((e) => e['id'] == 1), isTrue);
    });

    test('constant 条目常驻命中', () {
      final entries = (stV3Card['character_book'] as Map)['entries'] as List;
      final casted = entries.cast<Map<String, dynamic>>().toList();
      final matched = scanWorldbook(casted, '随便说点什么');
      expect(matched.any((e) => e['id'] == 2), isTrue);
    });

    test('正则条目命中', () {
      final entries = (stV3Card['character_book'] as Map)['entries'] as List;
      final casted = entries.cast<Map<String, dynamic>>().toList();
      final matched = scanWorldbook(casted, '第 3 号房间');
      expect(matched.any((e) => e['id'] == 3), isTrue);
    });

    test('格式化为提示注入', () {
      final entries = (stV3Card['character_book'] as Map)['entries'] as List;
      final casted = entries.cast<Map<String, dynamic>>().toList();
      // 含"城堡"+"森林"（副键）→ entry 1 命中；constant 也命中
      final matched = scanWorldbook(casted, '我走进城堡，森林的藤蔓垂下');
      final lore = formatLore(matched);
      expect(lore, contains('城堡坐落在黑森林'));
      expect(lore, contains('魔法与剑'));
    });
  });

  group('酒馆卡 → 提示组装', () {
    test('buildMessages 用酒馆字段组装 system', () {
      final card = Map<String, dynamic>.from(stV3Card);
      final msgs = buildMessages(card, [], [
        {'role': 'user', 'content': '你好'}
      ]);
      final system = msgs.firstWhere((m) => m['role'] == 'system');
      // system_prompt 优先
      expect(system['content'], contains('你是艾拉，黑森林的女巫。'));
    });
  });
}
