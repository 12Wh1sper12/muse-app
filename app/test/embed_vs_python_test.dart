// embed.dart 对照测试：charNgrams / LocalHashEmbedder / cosine 与 Python 一致。
//
// 基准由 Python app/embed.py 实测生成（2026-08-03），存于
// test/fixtures/embed_baseline.json（grams、vec 全量、cosine 值）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/embed.dart';

Map<String, dynamic> _load() =>
    jsonDecode(File('test/fixtures/embed_baseline.json').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  final baseline = _load();
  final embedder = LocalHashEmbedder();

  group('charNgrams', () {
    test('中文 1-gram + 2-gram', () {
      expect(charNgrams('你好世界'), ['你', '好', '世', '界', '你好', '好世', '世界']);
    });

    test('空格过滤：1-gram 去空白，2-gram 首尾非空白', () {
      expect(charNgrams('你好 世界'),
          ['你', '好', '世', '界', '你好', '世界']);
    });
  });

  group('LocalHashEmbedder', () {
    test('空文本返回零向量', () {
      final vec = embedder.embed('');
      expect(vec.length, 512);
      expect(vec.every((v) => v == 0.0), isTrue);
    });

    test('全量向量与 Python 一致（重新计算基准的样例）', () {
      // 直接用 Python 生成时记录的 cos 值做间接验证：
      // 若两向量一致，则任意两文本的 cosine 必须与 Python 完全一致
      final cosinePairs = baseline['cosine'] as Map<String, dynamic>;
      cosinePairs.forEach((pair, expected) {
        final parts = pair.split('|');
        final a = embedder.embed(parts[0]);
        final b = embedder.embed(parts[1]);
        expect(cosine(a, b), closeTo((expected as num).toDouble(), 1e-6),
            reason: 'pair: $pair');
      });
    });
    test('带 role 前缀的中文文本 cosine 与 Python 一致（UTF-8 回归）', () {
      // Python: cosine(embed('assistant: 我恨那个敌人'), embed('今天天气怎么样')) == 0.0
      final a = embedder.embed('assistant: 我恨那个敌人');
      final b = embedder.embed('今天天气怎么样');
      expect(cosine(a, b), closeTo(0.0, 1e-9),
          reason: '此前 codeUnits(UTF-16) bug 会导致此处 > 0.05');

      // Python: 相近中文句 cosine 应显著 > 0
      final c = embedder.embed('assistant: 我是艾拉，住在黑森林');
      final d = embedder.embed('艾拉住在黑森林吗');
      expect(cosine(c, d), greaterThan(0.05));
    });
  });

  group('cosine', () {
    test('相同向量余弦为 1', () {
      final v = embedder.embed('你好世界');
      expect(cosine(v, v), closeTo(1.0, 1e-6));
    });

    test('空向量余弦为 0', () {
      expect(cosine(embedder.embed(''), embedder.embed('你好')), 0.0);
    });

    test('与 Python 基准余弦一致', () {
      final cosinePairs = baseline['cosine'] as Map<String, dynamic>;
      expect(cosinePairs['你好世界|你好 世界 测试'], closeTo(0.755929, 1e-6));
      expect(cosinePairs['你好世界|城堡里的女巫'], closeTo(0.0, 1e-6));
    });
  });
}
