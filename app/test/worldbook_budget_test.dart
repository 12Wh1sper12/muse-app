// 2026-08-05 B9 回归：constant 条目不被 token 预算裁剪。
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/worldbook.dart';

void main() {
  test('constant 条目始终包含，普通条目超预算被裁掉', () {
    final entries = [
      {
        'keys': ['alpha'],
        'content': List.filled(400, 'A').join(), // 大内容，远超预算
        'enabled': true,
        'order': 0,
      },
      {
        'keys': ['beta'],
        'content': List.filled(400, 'B').join(),
        'constant': true, // 常驻，不受预算裁剪
        'enabled': true,
        'order': 1,
      },
    ];
    // budget = 0.2 * 50 = 10 tokens，普通条目必超预算
    final result = scanWorldbook(entries, 'alpha beta',
        maxContextTokens: 50, budgetPercent: 0.2);
    expect(result.length, 1);
    expect(result.first['constant'], true);
    expect(result.first['keys'], ['beta']);
  });

  test('无 constant 时超预算条目全部被裁', () {
    final entries = [
      {
        'keys': ['alpha'],
        'content': List.filled(400, 'A').join(),
        'enabled': true,
        'order': 0,
      },
    ];
    final result = scanWorldbook(entries, 'alpha',
        maxContextTokens: 50, budgetPercent: 0.2);
    expect(result, isEmpty);
  });

  test('library_resident 跳过关键词扫描但仍受预算约束（对齐 denova resident）', () {
    // resident 模式：整本常驻，无需关键词命中；但预算不够时仍被裁。
    final entries = [
      {
        'keys': ['未出现的关键词'],
        'content': '世界观必读 1',
        'library_resident': true, // 库级 resident 标记（由 fetchMountedEntries 注入）
        'enabled': true,
        'order': 0,
      },
      {
        'keys': ['另一个不出现的关键词'],
        'content': List.filled(400, 'X').join(), // 远超预算
        'library_resident': true,
        'enabled': true,
        'order': 1,
      },
    ];
    // chatText 里没有任何关键词，但 resident 应该全部命中。
    // budget = 0.2 * 50 = 10 tokens，第二条 400 字符必超预算。
    final result = scanWorldbook(entries, '无关文本',
        maxContextTokens: 50, budgetPercent: 0.2);
    // 第一条小内容，命中且不超预算。
    expect(result.any((e) => e['content'] == '世界观必读 1'), isTrue);
    // 第二条 400 字符超预算，应被裁掉（区别于 constant: true 完全跳过预算）。
    expect(result.any((e) => (e['content'] as String).startsWith('X')), isFalse);
  });

  test('library_resident 与 constant: true 共存时按 constant 行为（跳过预算）', () {
    // 用户在 resident 库里又对某条目勾选 constant，应取更宽松的行为（跳过预算）。
    final entries = [
      {
        'keys': ['未出现'],
        'content': List.filled(400, 'Y').join(),
        'library_resident': true,
        'constant': true, // 用户显式常驻
        'enabled': true,
        'order': 0,
      },
    ];
    final result = scanWorldbook(entries, '无关文本',
        maxContextTokens: 50, budgetPercent: 0.2);
    expect(result.length, 1); // constant 跳过预算
  });
}