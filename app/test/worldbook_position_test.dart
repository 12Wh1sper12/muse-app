// 世界书注入位置 / 匹配模式 / 扫描深度 测试（问题 10）。
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/prompt.dart';
import 'package:muse_app/core/worldbook.dart';

void main() {
  test('世界书按注入位置分组：before_char/after_char 进 system，in_chat 插对话', () {
    final msgs = buildMessages(
      {'name': '艾拉', 'description': '女巫'},
      [
        {
          'keys': ['秘密'],
          'content': '这里的秘密是…',
          'enabled': true,
          'position': 'in_chat',
          'depth': 0,
        },
        {
          'keys': ['背景'],
          'content': '这是背景设定',
          'enabled': true,
          'position': 'before_char',
        },
        {'keys': ['世界'], 'content': '这是世界设定', 'enabled': true},
      ],
      [
        {'role': 'user', 'content': 'a'},
        {'role': 'assistant', 'content': 'b'},
        {'role': 'user', 'content': 'c'},
      ],
    );

    final system =
        msgs.firstWhere((m) => m['role'] == 'system')['content'] as String;
    expect(system, contains('这是背景设定')); // before_char
    expect(system, contains('这是世界设定')); // after_char（默认）
    expect(system, isNot(contains('这里的秘密是'))); // in_chat 不进 system
    expect(msgs.last['content'], '这里的秘密是…'); // depth 0 → 对话末尾
  });

  test('match_mode=regex 时关键词按正则匹配', () {
    final matched = scanWorldbook([
      {
        'keys': [r'^第\d+章'],
        'content': '章节正则',
        'enabled': true,
        'match_mode': 'regex',
      },
      {'keys': ['普通词'], 'content': '字面', 'enabled': true},
    ], '第3章 开始');
    expect(matched.length, 1);
    expect(matched.first['content'], '章节正则');
  });

  test('scan_depth 只扫最近 N 条消息', () {
    final msgs = [
      {'role': 'user', 'content': '古老标记'},
      {'role': 'assistant', 'content': '回复'},
      {'role': 'user', 'content': '普通'},
    ];
    final matched = scanWorldbook(
      [
        {
          'keys': ['古老标记'],
          'content': '只在前两条',
          'enabled': true,
          'scan_depth': 2,
        },
        {'keys': ['古老标记'], 'content': '全量可见', 'enabled': true},
      ],
      '古老标记',
      chatMessages: msgs,
    );
    final contents = matched.map((e) => e['content']).toList();
    expect(contents, contains('全量可见')); // 全量扫到
    expect(contents, isNot(contains('只在前两条'))); // 最近 2 条不含该词
  });
}
