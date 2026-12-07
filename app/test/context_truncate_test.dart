// context_truncate.dart 测试：滞回阶梯截断。
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/chat/context_truncate.dart';

void main() {
  List<Map<String, dynamic>> genHistory(int n) =>
      List.generate(n, (i) => {'role': 'user', 'content': '你好'});

  test('首次调用精确截断到预算内', () {
    final t = ContextTruncate(maxContextTokens: 100, maxResponseTokens: 800);
    // budget = 100 - 800 = -700 → 0（maxResponse 太大）
    expect(t.keepCount([], genHistory(10)), 0);
  });

  test('正常预算下保留最多条数', () {
    final t = ContextTruncate(maxContextTokens: 860, maxResponseTokens: 800);
    // budget = 60；每条消息 6 tokens（content 2 + 4 开销）→ 10 条
    final hist = genHistory(20);
    final keep = t.keepCount([], hist);
    expect(keep, 10);
  });

  test('滞回：预算增加时指针逐步跟进（非一步到位）', () {
    // 构造：消息很短（1 token + 4 开销 = 5），预算能装下很多
    final t = ContextTruncate(maxContextTokens: 1005, maxResponseTokens: 800);
    List<Map<String, dynamic>> gen(int n) =>
        List.generate(n, (i) => {'role': 'user', 'content': 'x'});
    // budget = 205；每条 5 tokens → affordable 41
    // 首轮 30 条 → keep 30（首轮直接 affordable）
    expect(t.keepCount([], gen(30)), 30);
    // 第二轮 50 条：affordable 41 > keep 30，前进 growth = (50*0.25)=12 → 42，clamp 到 41
    expect(t.keepCount([], gen(50)), 41);
    // 第三轮历史缩短到 20：affordable 20，keep 41 > history.length 20 → 回退 20
    expect(t.keepCount([], gen(20)), 20);
  });

  test('相同消息条数的正文变长时立即回退', () {
    final t = ContextTruncate(maxContextTokens: 860, maxResponseTokens: 800);
    final history = genHistory(10);
    expect(t.keepCount([], history), 10);
    history.last['content'] = '字' * 36;
    expect(t.keepCount([], history), 4);
  });

  test('system 增大时下钳到新预算，耗尽后从零恢复滞回', () {
    final t = ContextTruncate(maxContextTokens: 860, maxResponseTokens: 800);
    final history = genHistory(10);
    expect(t.keepCount([], history), 10);
    expect(t.keepCount([{'role': 'system', 'content': '字' * 26}], history), 5);
    expect(t.keepCount([{'role': 'system', 'content': '字' * 60}], history), 0);
    expect(t.keepCount([], history), 3);
  });

  test('truncate 返回最近 keep 条（保持原序）', () {
    final t = ContextTruncate(maxContextTokens: 860, maxResponseTokens: 800);
    final hist = genHistory(20);
    final r = t.truncate([], hist);
    expect(r.length, 10);
    expect(r.last, hist.last);
  });

  test('system 预扣后可用预算减少', () {
    final t = ContextTruncate(maxContextTokens: 860, maxResponseTokens: 800);
    final sys = [
      {'role': 'system', 'content': 's' * 10} // 3 tokens + 4 = 7
    ];
    final keep = t.keepCount(sys, genHistory(20));
    expect(keep, lessThan(10)); // system 占了 7 tokens
  });

  test('附录-4：首轮 affordable=0 也视为已初始化（滞回不重取）', () {
    // budget = 900 - 800 = 100
    final t = ContextTruncate(maxContextTokens: 900, maxResponseTokens: 800);
    // 首轮：唯一消息 400 CJK 字（404 tokens）超预算 → affordable=0
    final big = {'role': 'user', 'content': '字' * 400};
    expect(t.keepCount([], [big]), 0);
    // 次轮：补 60 条小消息（每条 5 tokens），affordable=20。
    // 修复前 0 被当作「未初始化」→ 直接重取 20；
    // 修复后按滞回从 0 步进：growth = (61 × 0.25).round() = 15。
    final history = [big, for (var i = 0; i < 60; i++) {'role': 'user', 'content': 'a'}];
    expect(t.keepCount([], history), 15);
  });
}
