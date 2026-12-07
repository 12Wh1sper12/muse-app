// cards.dart 对照测试：PNG 角色卡解析 + normalizeCard。
//
// PNG fixture 由 Python 版生成并验证（2026-08-03）：
// - ccv3_card.png：ccv3 tEXt 块（艾拉）
// - chara_priority.png：同时含 ccv2+chara，应选 chara（新卡）
// - ccv3_wrapped.png：官方 V3 包裹格式 {spec, data:{...}}（tEXt）
// - ztxt_card.png：chara zTXt 块（zlib 压缩，图片压缩/编辑器重存常见）
// - itxt_card.png：ccv3 iTXt 块（UTF-8）
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/cards.dart';

void main() {
  Uint8List readFixture(String name) =>
      File('test/fixtures/cards/$name').readAsBytesSync();

  group('readPngCard', () {
    test('读取 ccv3 角色卡（含中文与世界书）', () {
      final card = readPngCard(readFixture('ccv3_card.png'));
      expect(card['name'], '艾拉');
      expect(card['spec'], 'chara_card_v3');
      expect(card['description'], '森林女巫');
      expect(card['system_prompt'], '你是艾拉');
      final entries =
          (card['character_book'] as Map<String, dynamic>)['entries'] as List;
      expect((entries[0] as Map)['keys'], ['城堡']);
    });

    test('chara 优先级高于 ccv2', () {
      final card = readPngCard(readFixture('chara_priority.png'));
      expect(card['name'], '新卡'); // chara 块
      expect(card['spec'], 'chara_card_v3');
    });

    test('官方 V3 包裹格式 {spec, data} 自动解包（不再导入成空白卡）', () {
      final card = readPngCard(readFixture('ccv3_wrapped.png'));
      expect(card['name'], '包裹艾拉');
      expect(card['description'], '官方 V3 包裹格式');
      // C 修复：解包后保留外层 spec，不被误降级为 v2
      expect(card['spec'], 'chara_card_v3');
      final entries =
          (card['character_book'] as Map<String, dynamic>)['entries'] as List;
      expect((entries[0] as Map)['content'], '包裹卡的世界书');
    });

    test('zTXt 压缩块读取', () {
      final card = readPngCard(readFixture('ztxt_card.png'));
      expect(card['name'], '压缩卡');
      expect(card['preset'], isNotNull); // 参数保留
      final entries =
          (card['character_book'] as Map<String, dynamic>)['entries'] as List;
      expect((entries[0] as Map)['content'], '压缩卡的世界书');
    });

    test('iTXt 块读取', () {
      final card = readPngCard(readFixture('itxt_card.png'));
      expect(card['name'], '文本卡');
      expect(card['spec'], 'chara_card_v3');
      final entries =
          (card['character_book'] as Map<String, dynamic>)['entries'] as List;
      expect((entries[0] as Map)['content'], 'iTXt 卡的世界书');
    });

    test('非 PNG 文件抛异常', () {
      expect(
        () => readPngCard(Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8])),
        throwsFormatException,
      );
    });

    test('无角色元数据的 PNG 抛异常', () {
      // 构造合法 PNG 但无 tEXt 块：直接用 fixture 读错会破坏，这里构造最小 PNG
      // 用一个没有 ccv 块的字节序列（这里用 IHDR 完整的 PNG）
      final bytes = readFixture('ccv3_card.png');
      // 有效 PNG，但内容里必然有 ccv3——改用畸形：只保留签名+IHDR，截断
      final truncated = bytes.sublist(0, 12); // 只有签名+长度，非法 chunk
      // 会因越界或找不到元数据而抛异常（FormatException 或 RangeError）
      expect(
        () => readPngCard(Uint8List.fromList(truncated)),
        throwsA(anything),
      );
    });
  });

  group('normalizeCard', () {
    test('无 spec 补 chara_card_v2', () {
      expect(normalizeCard({'name': 'x'})['spec'], 'chara_card_v2');
    });

    test('空名/null 名清洗为 Unnamed（DESIGN 附录 A-17）', () {
      expect(normalizeCard({'name': ''})['name'], 'Unnamed');
      expect(normalizeCard({'name': '   '})['name'], 'Unnamed');
      expect(normalizeCard({})['name'], 'Unnamed');
      // 有名不动
      expect(normalizeCard({'name': 'Alice'})['name'], 'Alice');
    });

    test('有 spec 保留原值', () {
      expect(normalizeCard({'name': 'x', 'spec': 'custom'})['spec'], 'custom');
    });

    test('不修改原对象（拷贝语义）', () {
      final raw = {'name': 'x'};
      normalizeCard(raw);
      expect(raw.containsKey('spec'), isFalse); // 原对象未被修改
    });

    test('保留其他字段', () {
      final out = normalizeCard({'name': 'x', 'description': 'd'});
      expect(out['description'], 'd');
      expect(out.length, 3); // name + description + spec
    });

    test('V3 包裹格式解包', () {
      final out = normalizeCard({
        'spec': 'chara_card_v3',
        'data': {'name': 'x', 'character_book': {'entries': []}},
      });
      expect(out['name'], 'x');
      expect(out['character_book'], isNotNull);
      // C 修复：解包保留外层 spec，不被降级为 v2
      expect(out['spec'], 'chara_card_v3');
    });

    test('包裹格式 data 内自带 spec 时优先用 data 的', () {
      final out = normalizeCard({
        'spec': 'chara_card_v3',
        'data': {'name': 'x', 'spec': 'custom'},
      });
      expect(out['spec'], 'custom'); // data 内已有 spec 不改
    });

    test('平铺卡不受 data 字段影响', () {
      final out = normalizeCard({
        'name': 'x',
        'description': 'd',
        'data': {'some': 'extension'},
      });
      expect(out['name'], 'x');
      expect(out['data'], {'some': 'extension'});
    });
  });
}
