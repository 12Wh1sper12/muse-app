// worldbook.dart 与 Python 版对照测试。
//
// 基准由 Python backend/app/worldbook.py 实测生成（2026-08-03）：
// - wb_deterministic.json：确定性场景（CJK/正则/前缀/多词/constant/selective/
//   disabled/delay/拉丁词边界）——逐值比对 uids + lore
// - wb_stateful.json：sticky/cooldown 跨轮状态、token budget、group、递归——
//   比对 uids + 最终 state
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/worldbook.dart';

Map<String, dynamic> _load(String name) =>
    jsonDecode(File('test/fixtures/$name').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  group('确定性场景（与 Python 逐值一致）', () {
    // 用和 Python 生成脚本完全一致的 case 定义
    final deterministicCases = <String, (List<Map<String, dynamic>>, String)>{
      'cjk_basic': (
        [
          {'uid': 'e1', 'keys': ['城堡'], 'content': '城堡设定', 'enabled': true, 'order': 10},
          {'uid': 'e2', 'keys': ['森林'], 'content': '森林设定', 'enabled': true, 'order': 20},
          {'uid': 'e3', 'keys': ['海'], 'content': '大海', 'enabled': true, 'order': 30},
        ],
        '我走进城堡的大厅',
      ),
      'regex': (
        [
          {'uid': 'r1', 'keys': ['/\\d+/'], 'content': '数字相关', 'enabled': true, 'order': 1},
          {'uid': 'r2', 'keys': ['/[a-z]+/'], 'content': '字母', 'enabled': true, 'order': 2},
        ],
        'abc 123',
      ),
      'prefix': (
        [
          {'uid': 'p1', 'keys': ['东*'], 'content': '东方', 'enabled': true, 'order': 1},
          {'uid': 'p2', 'keys': ['west*'], 'content': '西方', 'enabled': true, 'order': 2},
        ],
        '东方之城',
      ),
      'multiword': (
        [
          {'uid': 'm1', 'keys': ['黑暗 森林'], 'content': '黑暗森林', 'enabled': true, 'order': 1},
        ],
        '穿过黑暗 森林',
      ),
      'constant': (
        [
          {'uid': 'c1', 'keys': ['无关'], 'content': '常驻内容', 'enabled': true, 'order': 1, 'constant': true},
          {'uid': 'c2', 'keys': ['城堡'], 'content': '城堡内容', 'enabled': true, 'order': 2},
        ],
        '随便说点什么',
      ),
      'selective': (
        [
          {'uid': 's1', 'keys': ['剑'], 'secondary_keys': ['骑士'], 'selective': true, 'selectiveLogic': 0, 'content': '骑士的剑', 'enabled': true, 'order': 1},
          {'uid': 's2', 'keys': ['剑'], 'secondary_keys': ['法师'], 'selective': true, 'selectiveLogic': 0, 'content': '法师的剑', 'enabled': true, 'order': 2},
          {'uid': 's3', 'keys': ['剑'], 'secondary_keys': ['法师'], 'selective': true, 'selectiveLogic': 2, 'content': 'NOT_ANY法师', 'enabled': true, 'order': 3},
        ],
        '骑士拔出剑',
      ),
      'disabled': (
        [
          {'uid': 'd1', 'keys': ['城堡'], 'content': '被禁用', 'enabled': false, 'order': 1},
          {'uid': 'd2', 'keys': ['城堡'], 'content': '启用', 'enabled': true, 'order': 2},
        ],
        '城堡',
      ),
      'delay': (
        [
          {'uid': 'dl1', 'keys': ['城堡'], 'content': '延迟条目', 'enabled': true, 'order': 1, 'delay': 5},
          {'uid': 'dl2', 'keys': ['城堡'], 'content': '无延迟', 'enabled': true, 'order': 2},
        ],
        '城堡',
      ),
      'latin': (
        [
          {'uid': 'l1', 'keys': ['fire'], 'content': '火', 'enabled': true, 'order': 1},
          {'uid': 'l2', 'keys': ['fireman'], 'content': '消防员', 'enabled': true, 'order': 2},
        ],
        'the fire is burning, fireman comes',
      ),
    };

    final baseline = _load('wb_deterministic.json');

    deterministicCases.forEach((name, tuple) {
      test(name, () {
        final (entries, text) = tuple;
        final matched = scanWorldbook(entries, text);
        final expected = baseline[name] as Map<String, dynamic>;
        final gotUids = matched.map((e) => e['uid']).toList();
        expect(gotUids, expected['uids'], reason: 'uids mismatch: $name');
        expect(formatLore(matched), expected['lore'],
            reason: 'lore mismatch: $name');
      });
    });
  });

  group('跨轮状态 + 预算 + 组 + 递归（与 Python 一致）', () {
    test('sticky：激活后保持 N 轮', () {
      final baseline = _load('wb_stateful.json')['sticky'] as Map<String, dynamic>;
      final entries = [
        {'uid': 'st1', 'keys': ['城堡'], 'content': '城堡设定', 'enabled': true, 'order': 1, 'sticky': 2},
        {'uid': 'st2', 'keys': ['森林'], 'content': '森林设定', 'enabled': true, 'order': 2},
      ];
      final state = <String, dynamic>{};
      final r1 = scanWorldbook(entries, '城堡', state: state);
      final r2 = scanWorldbook(entries, '无关内容', state: state);
      final r3 = scanWorldbook(entries, '无关内容', state: state);

      expect(r1.map((e) => e['uid']).toList(), baseline['r1']);
      expect(r2.map((e) => e['uid']).toList(), baseline['r2']);
      expect(r3.map((e) => e['uid']).toList(), baseline['r3']);
      expect(state['sticky'], baseline['state']['sticky']);
      expect(state['msg_count'], baseline['state']['msg_count']);
    });

    test('cooldown：sticky 到期后压制 N 轮', () {
      final baseline = _load('wb_stateful.json')['cooldown'] as Map<String, dynamic>;
      final entries = [
        {'uid': 'cd1', 'keys': ['城堡'], 'content': '城堡设定', 'enabled': true, 'order': 1, 'sticky': 1, 'cooldown': 2},
      ];
      final state = <String, dynamic>{};
      final r1 = scanWorldbook(entries, '城堡', state: state);
      final r2 = scanWorldbook(entries, '城堡', state: state);
      final r3 = scanWorldbook(entries, '城堡', state: state);

      expect(r1.map((e) => e['uid']).toList(), baseline['r1']);
      expect(r2.map((e) => e['uid']).toList(), baseline['r2']);
      expect(r3.map((e) => e['uid']).toList(), baseline['r3']);
      expect(state['cooldown'], baseline['state']['cooldown']);
      expect(state['msg_count'], baseline['state']['msg_count']);
    });

    test('token 预算裁剪 + ignoreBudget', () {
      final baseline = _load('wb_stateful.json')['budget'] as Map<String, dynamic>;
      final entries = [
        {'uid': 'b1', 'keys': ['a'], 'content': '中文内容' * 50, 'enabled': true, 'order': 1},
        {'uid': 'b2', 'keys': ['b'], 'content': '另一条中文内容' * 50, 'enabled': true, 'order': 2},
        {'uid': 'b3', 'keys': ['c'], 'content': 'ignoreBudget条目', 'enabled': true, 'order': 3, 'ignoreBudget': true},
      ];
      final matched = scanWorldbook(entries, 'a b c',
          budgetPercent: 0.5, maxContextTokens: 100);
      expect(matched.map((e) => e['uid']).toList(), baseline['uids']);
    });

    test('inclusion group: groupOverride 胜出', () {
      final baseline = _load('wb_stateful.json')['group_override'] as Map<String, dynamic>;
      final entries = [
        {'uid': 'g1', 'keys': ['城堡'], 'content': '组A-1', 'enabled': true, 'order': 1, 'group': '场景'},
        {'uid': 'g2', 'keys': ['城堡'], 'content': '组A-2', 'enabled': true, 'order': 5, 'group': '场景', 'groupOverride': true},
        {'uid': 'g3', 'keys': ['城堡'], 'content': '无组', 'enabled': true, 'order': 3},
      ];
      final matched = scanWorldbook(entries, '城堡');
      expect(matched.map((e) => e['uid']).toList(), baseline['uids']);
    });

    test('递归扫描', () {
      final baseline = _load('wb_stateful.json')['recursive'] as Map<String, dynamic>;
      final entries = [
        {'uid': 'rec1', 'keys': ['龙'], 'content': '龙居住在火山', 'enabled': true, 'order': 1},
        {'uid': 'rec2', 'keys': ['火山'], 'content': '火山在北方', 'enabled': true, 'order': 2},
      ];
      final matched = scanWorldbook(entries, '看到一条龙', recursive: true);
      expect(matched.map((e) => e['uid']).toList(), baseline['uids']);
    });
  });

  group('行为验证', () {
    test('空 entries 返回空', () {
      expect(scanWorldbook(null, 'x'), isEmpty);
      expect(scanWorldbook([], 'x'), isEmpty);
    });

    test('概率条目在 seed=42 下可能命中也可能不命中（合法子集）', () {
      final entries = [
        {'uid': 'p1', 'keys': ['城堡'], 'content': 'A', 'enabled': true, 'order': 1, 'probability': 0},
        {'uid': 'p2', 'keys': ['城堡'], 'content': 'B', 'enabled': true, 'order': 2, 'probability': 100},
      ];
      final matched = scanWorldbook(entries, '城堡');
      // probability=0 永不命中，100 必命中
      expect(matched.map((e) => e['uid']), ['p2']);
    });

    test('inclusion 加权随机返回组内条目之一', () {
      final entries = [
        {'uid': 'w1', 'keys': ['城堡'], 'content': 'A', 'enabled': true, 'order': 1, 'group': 'g'},
        {'uid': 'w2', 'keys': ['城堡'], 'content': 'B', 'enabled': true, 'order': 2, 'group': 'g'},
      ];
      final matched = scanWorldbook(entries, '城堡');
      expect(matched.length, 1);
      expect(['w1', 'w2'], contains(matched.first['uid']));
    });

    test('T0-5: constant 条目不被 probability=0 丢弃', () {
      final entries = [
        {'uid': 'c1', 'keys': ['城堡'], 'content': '常驻设定', 'enabled': true, 'order': 1, 'constant': true, 'probability': 0},
      ];
      final matched = scanWorldbook(entries, '城堡');
      expect(matched.map((e) => e['uid']), ['c1']); // 旧行为会因 0% 概率被丢掉
    });

    test('T0-6: 一条目属多组（含独占组）不重复注入', () {
      final entries = [
        // e1 属 A 和 B：A 组内竞争者选中与否，B 组独占 addAll 会再次加入它
        {'uid': 'e1', 'keys': ['城堡'], 'content': 'X', 'enabled': true, 'order': 1, 'group': 'A,B'},
        {'uid': 'e2', 'keys': ['城堡'], 'content': 'Y', 'enabled': true, 'order': 2, 'group': 'A', 'groupOverride': true},
      ];
      final matched = scanWorldbook(entries, '城堡');
      final uids = matched.map((e) => e['uid']).toList();
      expect(uids.toSet().length, uids.length); // 无重复
      expect(uids, contains('e1')); // 独占组 B 保留 e1
      expect(uids, contains('e2')); // A 组 winner 保留
    });
  });
}
