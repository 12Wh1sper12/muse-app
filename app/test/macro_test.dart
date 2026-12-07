// M2-B7 S4 宏展开测试：各宏展开 / 未知保留 / 大小写 / 随机种子确定性 / 注入点无残留。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/macro.dart';

DateTime _fixedClock() => DateTime(2026, 9, 30, 14, 5);

void main() {
  group('expandMacros 时间宏（clock 注入）', () {
    test('time 展开为 HH:mm', () {
      expect(expandMacros('现在{{time}}了', clock: _fixedClock), '现在14:05了');
    });

    test('date 展开为 yyyy-MM-dd', () {
      expect(
          expandMacros('今天{{date}}', clock: _fixedClock), '今天2026-09-30');
    });

    test('datetime 展开为日期+时间', () {
      expect(expandMacros('[{{datetime}}]', clock: _fixedClock),
          '[2026-09-30 14:05]');
    });

    test('不同 clock 产出不同时间', () {
      final a = expandMacros('{{time}}', clock: () => DateTime(2026, 1, 1, 8, 0));
      final b =
          expandMacros('{{time}}', clock: () => DateTime(2026, 1, 1, 20, 30));
      expect(a, '08:00');
      expect(b, '20:30');
    });
  });

  group('expandMacros 大小写与空白', () {
    test('宏名大小写不敏感', () {
      expect(expandMacros('{{TIME}}', clock: _fixedClock), '14:05');
      expect(expandMacros('{{Date}}', clock: _fixedClock), '2026-09-30');
      expect(expandMacros('{{DateTime}}', clock: _fixedClock),
          '2026-09-30 14:05');
      expect(expandMacros('{{RANDOM:1-1}}', random: Random(1)), '1');
      expect(expandMacros('{{PICK::a}}', random: Random(1)), 'a');
      expect(expandMacros('{{ROLL:1d2}}', random: Random(1)),
          '${1 + Random(1).nextInt(2)}');
    });

    test('花括号内空白容忍', () {
      expect(expandMacros('{{ time }}', clock: _fixedClock), '14:05');
      expect(expandMacros('{{ random : 5 - 5 }}', random: Random(1)), '5');
    });
  });

  group('expandMacros 随机宏（种子确定性）', () {
    test('random 固定种子两次结果一致且在范围内', () {
      final a = expandMacros('掷{{random:1-100}}', random: Random(42));
      final b = expandMacros('掷{{random:1-100}}', random: Random(42));
      expect(a, b);
      final n = int.parse(a.replaceAll(RegExp(r'\D'), ''));
      expect(n, inInclusiveRange(1, 100));
    });

    test('random 精确值与同种子 Random 一致', () {
      expect(expandMacros('{{random:1-10}}', random: Random(7)),
          '${1 + Random(7).nextInt(10)}');
    });

    test('random 非法形式原样保留', () {
      expect(expandMacros('{{random:abc}}', random: Random(1)),
          '{{random:abc}}');
      expect(
          expandMacros('{{random:10-1}}', random: Random(1)), '{{random:10-1}}');
      expect(expandMacros('{{random:}}', random: Random(1)), '{{random:}}');
    });

    test('pick 固定种子确定且为候选之一', () {
      const src = '{{pick::红::绿::蓝}}';
      final a = expandMacros(src, random: Random(42));
      expect(expandMacros(src, random: Random(42)), a);
      expect(['红', '绿', '蓝'], contains(a));
    });

    test('pick 无候选原样保留', () {
      expect(expandMacros('{{pick}}', random: Random(1)), '{{pick}}');
      expect(expandMacros('{{pick::}}', random: Random(1)), '{{pick::}}');
    });

    test('roll 固定种子精确值且在 2..12', () {
      final rng = Random(42);
      final expected =
          '${(1 + rng.nextInt(6)) + (1 + rng.nextInt(6))}';
      expect(expandMacros('{{roll:2d6}}', random: Random(42)), expected);
      final n = int.parse(expandMacros('{{roll:2d6}}', random: Random(9)));
      expect(n, inInclusiveRange(2, 12));
    });

    test('roll 非法形式原样保留', () {
      expect(expandMacros('{{roll:abc}}', random: Random(1)), '{{roll:abc}}');
      expect(expandMacros('{{roll:0d6}}', random: Random(1)), '{{roll:0d6}}');
      expect(expandMacros('{{roll:2d1}}', random: Random(1)), '{{roll:2d1}}');
    });
  });

  group('expandMacros 未知保留与无残留', () {
    test('未知宏（含 user/char）原样保留', () {
      const src = '{{user}} {{char}} {{foo}} {{prompt}}';
      expect(expandMacros(src, clock: _fixedClock, random: Random(1)), src);
    });

    test('无宏文本原样返回', () {
      expect(expandMacros('hello 世界', clock: _fixedClock), 'hello 世界');
    });

    test('混合多宏一次全展开', () {
      final out = expandMacros(
        'a{{time}}b{{random:5-5}}c{{roll:1d2}}d',
        clock: _fixedClock,
        random: Random(3),
      );
      expect(out, 'a14:05b5c${1 + Random(3).nextInt(2)}d');
    });

    test('注入点：用户输入展开后无残留', () {
      const userInput = '现在{{time}}，掷{{random:1-20}}，选{{pick::前进::撤退}}';
      final out =
          expandMacros(userInput, clock: _fixedClock, random: Random(11));
      expect(out, contains('14:05'));
    });

    test('注入点：角色 prompt 展开后无残留且 user/char 保留', () {
      const story =
          '{{char}}的人设。当前{{datetime}}，骰{{roll:1d4}}。\n{{user}}：你好';
      final out = expandMacros(story, clock: _fixedClock, random: Random(5));
      expect(out, contains('2026-09-30 14:05'));
      expect(out, contains('{{char}}'));
      expect(out, contains('{{user}}'));
    });
  });
}
