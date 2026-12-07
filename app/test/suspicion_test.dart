import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/chat/suspicion.dart';

void main() {
  group('stageFromSuspicion 四档+证实边界', () {
    test('19 → none', () {
      expect(stageFromSuspicion(19), suspicionStageNone);
    });
    test('20 → noticed（下限含）', () {
      expect(stageFromSuspicion(20), suspicionStageNoticed);
    });
    test('44 → noticed', () {
      expect(stageFromSuspicion(44), suspicionStageNoticed);
    });
    test('45 → gossip（下限含）', () {
      expect(stageFromSuspicion(45), suspicionStageGossip);
    });
    test('69 → gossip', () {
      expect(stageFromSuspicion(69), suspicionStageGossip);
    });
    test('70 → probing（下限含）', () {
      expect(stageFromSuspicion(70), suspicionStageProbing);
    });
    test('94 → probing', () {
      expect(stageFromSuspicion(94), suspicionStageProbing);
    });
    test('95 → confirmed（下限含）', () {
      expect(stageFromSuspicion(95), suspicionStageConfirmed);
    });
    test('越界先箝制再推导', () {
      expect(stageFromSuspicion(-5), suspicionStageNone);
      expect(stageFromSuspicion(150), suspicionStageConfirmed);
    });
  });

  group('SuspicionEntry/SuspicionUpdate 序列化', () {
    test('SuspicionEntry toJson/fromJson 往返', () {
      final e = SuspicionEntry(
          targetId: 'c1', value: 50, reason: '眼神躲闪', updatedAt: 123);
      final restored = SuspicionEntry.fromJson(e.toJson());
      expect(restored.targetId, 'c1');
      expect(restored.value, 50);
      expect(restored.reason, '眼神躲闪');
      expect(restored.updatedAt, 123);
    });
    test('SuspicionUpdate toJson/fromJson 往返', () {
      const u = SuspicionUpdate(target: '小红', change: 10, reason: 'r');
      final restored = SuspicionUpdate.fromJson(u.toJson());
      expect(restored.target, '小红');
      expect(restored.change, 10);
      expect(restored.reason, 'r');
    });
  });

  group('applySuspicionUpdates', () {
    test('正增量建账', () {
      final next = applySuspicionUpdates(
        null,
        [const SuspicionUpdate(target: 'c1', change: 10, reason: '侧目')],
        now: 7,
      );
      expect(next, hasLength(1));
      expect(next!.first.targetId, 'c1');
      expect(next.first.value, 10);
      expect(next.first.reason, '侧目');
      expect(next.first.updatedAt, 7);
    });
    test('单条截幅 +20（change 50 只加 20）', () {
      final next = applySuspicionUpdates(
        null,
        [const SuspicionUpdate(target: 'c1', change: 50)],
      );
      expect(next!.first.value, 20);
    });
    test('单条截幅 -20（change -50 只减 20）', () {
      final base = [
        SuspicionEntry(targetId: 'c1', value: 50, reason: 'r', updatedAt: 1)
      ];
      final next = applySuspicionUpdates(
        base,
        [const SuspicionUpdate(target: 'c1', change: -50)],
      );
      expect(next!.first.value, 30); // 50 - 20
    });
    test('负增量不建账（无记录时纯减记跳过）', () {
      final next = applySuspicionUpdates(
        null,
        [const SuspicionUpdate(target: 'c1', change: -5)],
      );
      expect(next, isNull);
    });
    test('减到 0 退账（空台账返回 null）', () {
      final base = [SuspicionEntry(targetId: 'c1', value: 10)];
      final next = applySuspicionUpdates(
        base,
        [const SuspicionUpdate(target: 'c1', change: -10)],
      );
      expect(next, isNull);
    });
    test('减记未到 0 保留其余条目', () {
      final base = [
        SuspicionEntry(targetId: 'c1', value: 10),
        SuspicionEntry(targetId: 'c2', value: 60),
      ];
      final next = applySuspicionUpdates(
        base,
        [const SuspicionUpdate(target: 'c1', change: -10)],
      );
      expect(next!.map((e) => e.targetId), ['c2']);
    });
    test('12 封顶且降序', () {
      final updates = [
        for (var i = 0; i < 13; i++)
          SuspicionUpdate(target: 'c$i', change: 5 + i),
      ];
      final next = applySuspicionUpdates(null, updates);
      expect(next, hasLength(12));
      for (var i = 0; i + 1 < next!.length; i++) {
        expect(next[i].value, greaterThanOrEqualTo(next[i + 1].value));
      }
      // 最小的一条（change 5 → value 5）被截掉
      expect(next.any((e) => e.value == 5), isFalse);
    });
    test('错名跳过（resolveTargetId 返回 null 不让整包报废）', () {
      final next = applySuspicionUpdates(
        null,
        [
          const SuspicionUpdate(target: '错名', change: 10),
          const SuspicionUpdate(target: 'c1', change: 10),
        ],
        resolveTargetId: (raw) => raw == 'c1' ? 'c1' : null,
      );
      expect(next!.map((e) => e.targetId), ['c1']);
    });
    test('错名跳过（nameToId 未命中）', () {
      final next = applySuspicionUpdates(
        null,
        [
          const SuspicionUpdate(target: '陌生人', change: 10),
          const SuspicionUpdate(target: '小红', change: 10),
        ],
        nameToId: {'小红': 'c2'},
      );
      expect(next!.map((e) => e.targetId), ['c2']);
    });
    test('名字经 nameToId 归一', () {
      final next = applySuspicionUpdates(
        null,
        [const SuspicionUpdate(target: '小红', change: 8)],
        nameToId: {'小红': 'c2'},
      );
      expect(next!.first.targetId, 'c2');
    });
    test('reason 截断 100 字且空 reason 不覆盖旧值', () {
      final long = 'r' * 150;
      final next = applySuspicionUpdates(
        [SuspicionEntry(targetId: 'c1', value: 10, reason: '旧')],
        [SuspicionUpdate(target: 'c1', change: 5, reason: long)],
      );
      expect(next!.first.reason.length, suspicionMaxReasonChars);
      final kept = applySuspicionUpdates(
        [SuspicionEntry(targetId: 'c1', value: 10, reason: '旧')],
        [const SuspicionUpdate(target: 'c1', change: 5)],
      );
      expect(kept!.first.reason, '旧');
    });
    test('空增量原样返还（同一实例）', () {
      final base = [SuspicionEntry(targetId: 'c1', value: 10)];
      expect(applySuspicionUpdates(base, const []), same(base));
      expect(applySuspicionUpdates(null, const []), isNull);
    });
    test('上界箝制 100', () {
      final next = applySuspicionUpdates(
        [SuspicionEntry(targetId: 'c1', value: 95)],
        [const SuspicionUpdate(target: 'c1', change: 20)],
      );
      expect(next!.first.value, 100);
    });
  });

  group('suspicionSectionForDirector', () {
    test('空台账返回空串', () {
      expect(suspicionSectionForDirector(null), '');
      expect(suspicionSectionForDirector(const []), '');
    });
    test('含"怀疑≠真相"禁令文案与未达证实定罪禁令', () {
      final section = suspicionSectionForDirector(
        [SuspicionEntry(targetId: 'c1', value: 50, reason: '交谈避重就轻')],
        idToName: {'c1': '小红'},
      );
      expect(section, contains('怀疑≠真相'));
      expect(section, contains('小红'));
      expect(section, contains('流言'));
      expect(section, contains('数值未达"证实"档前，任何角色不得被依猜测语气定罪'));
    });
    test('证实档渲染可公开文案', () {
      final section = suspicionSectionForDirector(
        [SuspicionEntry(targetId: 'c1', value: 96)],
      );
      expect(section, contains('证实'));
      expect(section, contains('可以在公开进程里自然公开相应真相'));
    });
  });

  group('canReveal 硬门槛', () {
    test('94 拒绝', () {
      expect(canReveal(94), isFalse);
    });
    test('95 通过', () {
      expect(canReveal(95), isTrue);
    });
    test('null 拒绝', () {
      expect(canReveal(null), isFalse);
    });
  });

  group('resolveReveal', () {
    test('未达证实档拒绝', () {
      final r = resolveReveal(
        targetCharId: 'c1',
        privateText: '我是卧底',
        how: '亲眼所见',
        knowers: ['小红'],
        suspicionValue: 94,
        nameToId: {'小红': 'c2'},
      );
      expect(r.ok, isFalse);
      expect(r.error, contains('证实'));
    });
    test('达证实档通过：知情者归一 + how 保留', () {
      final r = resolveReveal(
        targetCharId: 'c1',
        privateText: '我是卧底',
        how: '亲眼所见',
        knowers: ['小红'],
        suspicionValue: 95,
        nameToId: {'小红': 'c2'},
        now: 9,
      );
      expect(r.ok, isTrue);
      expect(r.merged, isFalse);
      expect(r.truth!.charId, 'c1');
      expect(r.truth!.text, '我是卧底');
      expect(r.truth!.knowers, ['c2']);
      expect(r.truth!.how, '亲眼所见');
      expect(r.truth!.at, 9);
    });
    test('归属者本人剔除后为空则失败', () {
      final r = resolveReveal(
        targetCharId: 'c1',
        privateText: '我是卧底',
        how: '自述',
        knowers: ['本人'],
        suspicionValue: 100,
        nameToId: {'本人': 'c1'},
      );
      expect(r.ok, isFalse);
      expect(r.error, contains('知情者'));
    });
    test('空知情者失败', () {
      final r = resolveReveal(
        targetCharId: 'c1',
        privateText: '我是卧底',
        how: '自述',
        knowers: const [],
        suspicionValue: 100,
      );
      expect(r.ok, isFalse);
    });
    test('空私密文本失败', () {
      final r = resolveReveal(
        targetCharId: 'c1',
        privateText: '   ',
        how: '自述',
        knowers: ['c2'],
        suspicionValue: 100,
      );
      expect(r.ok, isFalse);
    });
    test('快照截断 400 字', () {
      final long = '秘' * 500;
      final r = resolveReveal(
        targetCharId: 'c1',
        privateText: long,
        how: 'h',
        knowers: ['c2'],
        suspicionValue: 100,
      );
      expect(r.ok, isTrue);
      expect(r.truth!.text.length, truthMaxTextChars);
    });
    test('重复揭示合并知情者（文本保留首次快照）', () {
      final prior = RevealedTruth(
          charId: 'c1', text: '旧快照', how: '旧', knowers: ['c2'], at: 1);
      final r = resolveReveal(
        targetCharId: 'c1',
        privateText: '新文本不覆盖快照',
        how: '新方式',
        knowers: ['小红'],
        suspicionValue: 100,
        nameToId: {'小红': 'c3'},
        existing: [prior],
        now: 2,
      );
      expect(r.ok, isTrue);
      expect(r.merged, isTrue);
      expect(r.truth!.text, '旧快照');
      expect(r.truth!.knowers, containsAll(['c2', 'c3']));
      expect(r.truth!.how, '新方式');
    });
    test('知情者上限 6', () {
      final r = resolveReveal(
        targetCharId: 'c1',
        privateText: '秘密',
        how: 'h',
        knowers: ['k1', 'k2', 'k3', 'k4', 'k5', 'k6', 'k7'],
        suspicionValue: 100,
      );
      expect(r.truth!.knowers, hasLength(truthMaxKnowers));
    });
    test('how 为空回退缺省文案', () {
      final r = resolveReveal(
        targetCharId: 'c1',
        privateText: '秘密',
        how: '   ',
        knowers: ['c2'],
        suspicionValue: 100,
      );
      expect(r.truth!.how, truthUnknownHow);
    });
  });

  group('applyReveal / truthsKnownBy / knownTruthsSection', () {
    test('applyReveal 新增后 truthsKnownBy 按知情者过滤', () {
      final truths = <RevealedTruth>[];
      applyReveal(
          truths,
          RevealedTruth(
              charId: 'c1', text: '秘密', how: '目击', knowers: ['c2'], at: 1));
      final forC2 =
          truthsKnownBy(truths, 'c2', idToName: {'c1': '阿甲'});
      expect(forC2, hasLength(1));
      expect(forC2.first.from, '阿甲');
      expect(forC2.first.text, '秘密');
      expect(truthsKnownBy(truths, 'c9'), isEmpty);
    });
    test('applyReveal 重复合并知情者', () {
      final truths = <RevealedTruth>[
        RevealedTruth(
            charId: 'c1', text: '秘密', how: '旧', knowers: ['c2'], at: 1),
      ];
      applyReveal(
          truths,
          RevealedTruth(
              charId: 'c1', text: '秘密', how: '新', knowers: ['c2', 'c3'],
              at: 2));
      expect(truths, hasLength(1));
      expect(truths.first.knowers, containsAll(['c2', 'c3']));
      expect(truths.first.how, '新');
    });
    test('truthTextsKnownBy 隔离断言豁免用：只返知情者文本', () {
      final truths = [
        RevealedTruth(
            charId: 'c1', text: '秘密A', how: 'h', knowers: ['c2'], at: 1),
      ];
      expect(truthTextsKnownBy(truths, 'c2'), ['秘密A']);
      expect(truthTextsKnownBy(truths, 'c9'), isEmpty);
      expect(truthTextsKnownBy(null, 'c2'), isEmpty);
    });
    test('knownTruthsSection 空返回空串', () {
      expect(knownTruthsSection(const []), '');
    });
    test('knownTruthsSection 含"你已知道的真相"与转述禁令', () {
      final section = knownTruthsSection([
        const KnownTruth(text: '秘密', from: '阿甲', how: '目击'),
      ]);
      expect(section, contains('你已知道的真相'));
      expect(section, contains('阿甲'));
      expect(section, contains('用你自己的话说'));
    });
    test('RevealedTruth toJson/fromJson 往返', () {
      final t = RevealedTruth(
          charId: 'c1', text: '秘密', how: '目击', knowers: ['c2'], at: 3);
      final restored = RevealedTruth.fromJson(t.toJson());
      expect(restored.charId, 'c1');
      expect(restored.text, '秘密');
      expect(restored.how, '目击');
      expect(restored.knowers, ['c2']);
      expect(restored.at, 3);
    });
  });
}
