// RP 特调验证：mes_example 注入 + 滞回截断接入（跨轮前缀稳定）。
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/chat/context_truncate.dart';
import 'package:muse_app/core/prompt.dart';

void main() {
  group('mes_example 注入', () {
    test('有 mes_example 时注入 system 尾部', () {
      final card = {
        'name': '艾拉',
        'description': '女巫',
        'mes_example': '<START>\n{{user}}: 你好\n{{char}}: 你来了。',
      };
      final msgs = buildMessages(card, [], [
        {'role': 'user', 'content': '你好'}
      ]);
      final system = msgs.firstWhere((m) => m['role'] == 'system');
      expect(system['content'], contains('[Conversation Example]'));
      expect(system['content'], contains('你来了。'));
    });

    test('无 mes_example 不注入', () {
      final card = {'name': '艾拉', 'description': '女巫'};
      final msgs = buildMessages(card, [], [
        {'role': 'user', 'content': '你好'}
      ]);
      final system = msgs.firstWhere((m) => m['role'] == 'system');
      expect(system['content'], isNot(contains('Conversation Example')));
    });

    test('mes_example 在 story 之后、其他片段之前', () {
      final card = {
        'name': '艾拉',
        'description': '女巫',
        'mes_example': '样例',
      };
      final msgs = buildMessages(card, [], [
        {'role': 'user', 'content': '你好'}
      ]);
      final system = msgs.firstWhere((m) => m['role'] == 'system');
      final content = system['content'] as String;
      expect(content.indexOf('女巫'), lessThan(content.indexOf('Conversation Example')));
    });
  });

  group('滞回截断接入 buildMessages', () {
    test('同一实例跨轮前缀稳定（不随预算波动回缩）', () {
      final t = ContextTruncate(maxContextTokens: 860, maxResponseTokens: 800);
      final card = {'name': '卡', 'description': '测试角色'};
      List<Map<String, dynamic>> gen(int n) =>
          List.generate(n, (i) => {'role': 'user', 'content': '你好'});

      // budget=60，system('测试角色'=4 tokens+4=8) 后剩 52，每条 6 token → affordable 8
      // 第一轮 20 条 → keep 8
      final r1 = buildMessages(card, [], gen(20), truncate: t);
      expect(r1.length, 1 + 8); // system + 8 条
      // 第二轮 30 条，affordable 仍 8，指针不前进（前缀稳定）
      final r2 = buildMessages(card, [], gen(30), truncate: t);
      expect(r2.length - 1, 8);
      // 第三轮历史变短到 5 条 → 回退到 5
      final r3 = buildMessages(card, [], gen(5), truncate: t);
      expect(r3.length - 1, 5);
    });

    test('不传 truncate 时行为不变（普通裁剪）', () {
      final card = {'name': '卡', 'description': '测试角色'};
      final msgs = buildMessages(card, [], [
        {'role': 'user', 'content': '你好'},
        {'role': 'assistant', 'content': '你好呀'},
      ]);
      expect(msgs.length, 3); // system + 2 条
    });
  });
}
