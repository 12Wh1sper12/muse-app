// M2-B6 S2 世界书命中解释：scanWorldbookExplain 归因 + Trace 往返。
//
// 约束：scanWorldbook 本体零改动（只新增解释包装）；explains 只存元数据
// （无 content 全文），可直接进 provenance（worldbook_explain 段）。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/worldbook.dart';
import 'package:muse_app/models.dart';

Map<String, dynamic> _entry(
  String uid,
  List<String> keys,
  String content, {
  int order = 1,
  Map<String, dynamic>? extra,
}) => {
      'uid': uid,
      'keys': keys,
      'content': content,
      'enabled': true,
      'order': order,
      ...?extra,
    };

Map<String, dynamic> _byUid(List<Map<String, dynamic>> explains, String uid) =>
    explains.singleWhere((e) => e['uid'] == uid);

void main() {
  group('scanWorldbookExplain 命中归因', () {
    test('关键词命中：hit + keyword + matchedKeyword', () {
      final r = scanWorldbookExplain(
          [_entry('e1', ['城堡'], '城堡设定')], '我走进城堡的大厅');
      expect(r.matched, hasLength(1));
      final x = _byUid(r.explains, 'e1');
      expect(x['hit'], isTrue);
      expect(x['hitReason'], 'keyword');
      expect(x['noHitReason'], '');
      expect(x['matchedKeyword'], '城堡');
      expect(x['keys'], ['城堡']);
    });

    test('正则命中：hitReason=regex', () {
      final r = scanWorldbookExplain([
        _entry('r1', [r'^第\d+章'], '章节正则', extra: {'match_mode': 'regex'}),
      ], '第3章 开始');
      expect(r.matched, hasLength(1));
      final x = _byUid(r.explains, 'r1');
      expect(x['hit'], isTrue);
      expect(x['hitReason'], 'regex');
      expect(x['matchedKeyword'], r'^第\d+章');
    });

    test('常驻条目：hitReason=constant（无关键词也命中）', () {
      final r = scanWorldbookExplain(
          [_entry('c1', ['无关'], '常驻内容', extra: {'constant': true})],
          '随便说点什么');
      expect(r.matched, hasLength(1));
      expect(_byUid(r.explains, 'c1')['hitReason'], 'constant');
    });

    test('库常驻：hitReason=library_resident', () {
      final r = scanWorldbookExplain([
        _entry('l1', ['未出现'], '世界观必读', extra: {'library_resident': true}),
      ], '无关文本');
      expect(r.matched, hasLength(1));
      expect(_byUid(r.explains, 'l1')['hitReason'], 'library_resident');
    });

    test('sticky 跨轮：第二轮无关键词仍命中，hitReason=sticky', () {
      final entries = [
        _entry('s1', ['标记'], '延续内容', extra: {'sticky': 2}),
      ];
      final state = <String, dynamic>{};
      final r1 = scanWorldbookExplain(entries, '出现标记', state: state);
      expect(r1.matched, hasLength(1));
      // 首轮调用前无 sticky 残留 → 按关键词归因（不记 sticky）。
      expect(_byUid(r1.explains, 's1')['hitReason'], 'keyword');
      final r2 = scanWorldbookExplain(entries, '完全无关文本', state: state);
      expect(r2.matched, hasLength(1));
      final x = _byUid(r2.explains, 's1');
      expect(x['hit'], isTrue);
      expect(x['hitReason'], 'sticky');
      expect(x['sticky'], 2);
    });

    test('递归命中：hitReason=recursive', () {
      final entries = [
        _entry('a', ['alpha'], '触发 深层词 的内容'),
        _entry('b', ['深层词'], '深层设定'),
      ];
      final r = scanWorldbookExplain(entries, 'alpha 来了', recursive: true);
      expect(r.matched.map((e) => e['uid']).toList(), contains('b'));
      final x = _byUid(r.explains, 'b');
      expect(x['hit'], isTrue);
      expect(x['hitReason'], 'recursive');
      expect(x['matchedKeyword'], '深层词');
    });
  });

  group('scanWorldbookExplain 未命中归因', () {
    test('关键词缺失：noHitReason=no_keyword', () {
      final r = scanWorldbookExplain(
          [_entry('e1', ['城堡'], '城堡设定')], '森林里散步');
      expect(r.matched, isEmpty);
      final x = _byUid(r.explains, 'e1');
      expect(x['hit'], isFalse);
      expect(x['hitReason'], '');
      expect(x['noHitReason'], 'no_keyword');
    });

    test('概率掷骰失败：noHitReason=probability（probability=0 必败）', () {
      final r = scanWorldbookExplain([
        _entry('p1', ['标记'], '概率内容', extra: {'probability': 0}),
      ], '出现标记', random: Random(1));
      expect(r.matched, isEmpty);
      final x = _byUid(r.explains, 'p1');
      expect(x['noHitReason'], 'probability');
      expect(x['probability'], 0);
    });

    test('冷却中：noHitReason=cooldown', () {
      final entries = [
        _entry('c1', ['标记'], '冷却内容', extra: {'cooldown': 5}),
      ];
      final state = <String, dynamic>{
        'sticky': <String, int>{},
        'cooldown': <String, int>{'c1': 5},
        'msg_count': 0,
      };
      final r = scanWorldbookExplain(entries, '出现标记', state: state);
      expect(r.matched, isEmpty);
      final x = _byUid(r.explains, 'c1');
      expect(x['noHitReason'], 'cooldown');
      expect(x['cooldown'], 5);
    });

    test('二级条件未通过：noHitReason=secondary', () {
      final r = scanWorldbookExplain([
        _entry('s1', ['剑'], '骑士的剑', extra: {
          'secondary_keys': ['骑士'],
          'selective': true,
          'selectiveLogic': 0,
        }),
      ], '拔出了剑');
      expect(r.matched, isEmpty);
      final x = _byUid(r.explains, 's1');
      expect(x['noHitReason'], 'secondary');
      expect(x['matchedKeyword'], '剑');
    });

    test('二级条件通过：hitReason=keyword+secondary', () {
      final r = scanWorldbookExplain([
        _entry('s1', ['剑'], '骑士的剑', extra: {
          'secondary_keys': ['骑士'],
          'selective': true,
          'selectiveLogic': 0,
        }),
      ], '骑士拔出了剑');
      expect(r.matched, hasLength(1));
      expect(_byUid(r.explains, 's1')['hitReason'], 'keyword+secondary');
    });

    test('预算截断：noHitReason=budget', () {
      final big = List.filled(400, 'X').join();
      final entries = [
        _entry('b1', ['alpha'], 'alpha设定', order: 0),
        _entry('b2', ['beta'], big, order: 1),
      ];
      // budget = 0.2 * 50 = 10 tokens：b1 小内容占住，b2 被裁。
      final r = scanWorldbookExplain(entries, 'alpha beta',
          maxContextTokens: 50, budgetPercent: 0.2);
      expect(r.matched.map((e) => e['uid']).toList(), ['b1']);
      final x = _byUid(r.explains, 'b2');
      expect(x['hit'], isFalse);
      expect(x['noHitReason'], 'budget');
    });

    test('同组落选：noHitReason=group（groupOverride 高 order 胜出）', () {
      final state = <String, dynamic>{};
      final entries = [
        _entry('g1', ['标记'], '低优先级', order: 1,
            extra: {'group': 'g', 'groupOverride': true}),
        _entry('g2', ['标记'], '高优先级', order: 10,
            extra: {'group': 'g', 'groupOverride': true}),
      ];
      final r = scanWorldbookExplain(entries, '出现标记',
          random: Random(0), state: state);
      expect(r.matched.map((e) => e['uid']).toList(), ['g2']);
      expect(_byUid(r.explains, 'g1')['noHitReason'], 'group');
      expect(_byUid(r.explains, 'g2')['hitReason'], 'keyword');
    });

    test('禁用条目：noHitReason=disabled', () {
      final r = scanWorldbookExplain([
        {
          'uid': 'd1',
          'keys': ['标记'],
          'content': '禁用内容',
          'enabled': false,
          'order': 1,
        },
      ], '出现标记');
      expect(r.matched, isEmpty);
      expect(_byUid(r.explains, 'd1')['noHitReason'], 'disabled');
    });

    test('delay 未达：noHitReason=delay', () {
      final r = scanWorldbookExplain([
        _entry('w1', ['标记'], '延迟内容', extra: {'delay': 5}),
      ], '出现标记');
      expect(r.matched, isEmpty);
      expect(_byUid(r.explains, 'w1')['noHitReason'], 'delay');
    });
  });

  group('scanWorldbookExplain 元数据与一致性', () {
    test('元数据齐全：uid/keys/scanDepth/position/probability/sticky/cooldown', () {
      final r = scanWorldbookExplain([
        _entry('m1', ['标记'], '内容', extra: {
          'scan_depth': 2,
          'position': 'before_char',
          'probability': 80,
          'sticky': 1,
          'cooldown': 3,
        }),
      ], '出现标记');
      final x = _byUid(r.explains, 'm1');
      expect(x['uid'], 'm1');
      expect(x['keys'], ['标记']);
      expect(x['scanDepth'], 2);
      expect(x['position'], 'before_char');
      expect(x['probability'], 80);
      expect(x['sticky'], 1);
      expect(x['cooldown'], 3);
    });

    test('explains 与 entries 同序同长；hit 标记与 matched 一致', () {
      final entries = [
        _entry('e1', ['alpha'], 'A', order: 2),
        _entry('e2', ['beta'], 'B', order: 1),
        _entry('e3', ['zzz'], 'C', order: 3),
      ];
      final r = scanWorldbookExplain(entries, 'alpha beta');
      expect(r.explains.map((e) => e['uid']).toList(), ['e1', 'e2', 'e3']);
      expect(
          r.explains.where((e) => e['hit'] == true).length, r.matched.length);
      expect(_byUid(r.explains, 'e3')['noHitReason'], 'no_keyword');
    });

    test('explains 不含 content 全文（防 provenance 膨胀）', () {
      final r = scanWorldbookExplain(
          [_entry('e1', ['标记'], '秘密全文内容')], '出现标记');
      final x = _byUid(r.explains, 'e1');
      expect(x.containsKey('content'), isFalse);
      expect(x.keys.toSet(), {
        'uid',
        'keys',
        'matchedKeyword',
        'scanDepth',
        'position',
        'probability',
        'sticky',
        'cooldown',
        'hit',
        'hitReason',
        'noHitReason',
      });
    });

    test('scan_depth 条目：最近 N 条无关键词时 no_keyword', () {
      final msgs = [
        {'role': 'user', 'content': '古老标记'},
        {'role': 'assistant', 'content': '回复'},
        {'role': 'user', 'content': '普通'},
      ];
      final r = scanWorldbookExplain([
        _entry('d1', ['古老标记'], '只在前两条', extra: {'scan_depth': 2}),
      ], '古老标记', chatMessages: msgs);
      expect(r.matched, isEmpty);
      final x = _byUid(r.explains, 'd1');
      expect(x['noHitReason'], 'no_keyword');
      expect(x['scanDepth'], 2);
    });
  });

  group('Trace worldbook_explain', () {
    test('fromJson 解析命中解释段', () {
      final t = Trace.fromJson({
        'model': 'mock',
        'worldbook_explain': [
          {
            'uid': 'e1',
            'keys': ['城堡'],
            'matchedKeyword': '城堡',
            'scanDepth': 0,
            'position': 'after_char',
            'probability': 100,
            'sticky': 0,
            'cooldown': 0,
            'hit': true,
            'hitReason': 'keyword',
            'noHitReason': '',
          },
        ],
      });
      expect(t.worldbookExplain, hasLength(1));
      final h = t.worldbookExplain.single;
      expect(h.uid, 'e1');
      expect(h.keys, ['城堡']);
      expect(h.matchedKeyword, '城堡');
      expect(h.hit, isTrue);
      expect(h.hitReason, 'keyword');
      expect(h.noHitReason, '');
    });

    test('缺 worldbook_explain 向后兼容为空（旧消息）', () {
      final t = Trace.fromJson({'model': 'mock'});
      expect(t.worldbookExplain, isEmpty);
    });

    test('explain 直连 Trace 往返（端到端元数据链）', () {
      final r = scanWorldbookExplain([
        _entry('e1', ['城堡'], '城堡设定'),
        _entry('e2', ['zzz'], '未命中'),
      ], '走进城堡');
      final t = Trace.fromJson(
          {'model': 'mock', 'worldbook_explain': r.explains});
      expect(t.worldbookExplain, hasLength(2));
      expect(t.worldbookExplain.where((h) => h.hit).length, 1);
      expect(t.worldbookExplain.firstWhere((h) => h.hit).hitReason,
          'keyword');
      expect(
          t.worldbookExplain
              .firstWhere((h) => !h.hit)
              .noHitReason,
          'no_keyword');
      final back = Trace.fromJson(t.toJson());
      expect(back.worldbookExplain, hasLength(2));
      expect(back.worldbookExplain.singleWhere((h) => h.hit).uid, 'e1');
    });
  });
}
