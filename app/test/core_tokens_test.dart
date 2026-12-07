// tokens.dart 对照测试：与 Python backend/app/tokens.py 输出一致。
//
// 基准值由 Python 版实测生成（2026-08-03）：
//   '' -> 0, 'hello world' -> 3, '你好世界' -> 4,
//   '城堡里的女巫拿着魔法杖' -> 11, 'a'*100 -> 25, '中文'*50 -> 100,
//   'hello 你好 mixed 文本' -> 8, msg(content=你好) -> 6
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/tokens.dart';

void main() {
  group('countTokens', () {
    test('空串', () => expect(countTokens(''), 0));

    test('纯英文', () {
      expect(countTokens('hello world'), 3);
      expect(countTokens('a' * 100), 25);
    });

    test('纯中文', () {
      expect(countTokens('你好世界'), 4);
      expect(countTokens('中文' * 50), 100);
      expect(countTokens('城堡里的女巫拿着魔法杖'), 11);
    });

    test('中英混合', () => expect(countTokens('hello 你好 mixed 文本'), 8));
  });

  group('countMessageTokens', () {
    test('带 role 开销', () {
      expect(countMessageTokens({'content': '你好', 'role': 'user'}), 6);
      expect(countMessageTokens({'content': '', 'role': 'system'}), 4);
    });
  });

  group('trimHistory', () {
    test('预算为负返回空（max_context < max_response）', () {
      final r = trimHistory(
        [{'role': 'system', 'content': 'sys'}],
        List.generate(10, (i) => {'role': 'user', 'content': 'x' * 20}),
        maxContextTokens: 100,
      );
      expect(r, isEmpty);
    });

    test('按预算保留最新消息', () {
      final system = [{'role': 'system', 'content': 'sys'}]; // 5 tokens
      final history = List.generate(
          10, (i) => {'role': 'user', 'content': '你好', 'id': i});
      // budget = 60 - 800 = -740 → 空? 不，maxResponse 默认 800 会吞掉全部
      // 手动给大 context 验证：60 tokens 预算，系统 5，剩 55
      final r = trimHistory(system, history, maxContextTokens: 860);
      // 每条消息 6 tokens，55 内可放 9 条（54）
      expect(r.length, 9);
      // 保持原序：应保留最新（id 1..9）
      expect(r.first['id'], 1);
      expect(r.last['id'], 9);
    });
  });
}
