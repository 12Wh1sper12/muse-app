import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/relationships.dart';

void main() {
  group('stageFromAffinity 五档边界', () {
    test('24 → 陌生', () {
      expect(stageFromAffinity(24), '陌生');
    });

    test('25 → 熟识（下限含）', () {
      expect(stageFromAffinity(25), '熟识');
    });

    test('49 → 熟识', () {
      expect(stageFromAffinity(49), '熟识');
    });

    test('50 → 暧昧（下限含）', () {
      expect(stageFromAffinity(50), '暧昧');
    });

    test('74 → 暧昧', () {
      expect(stageFromAffinity(74), '暧昧');
    });

    test('75 → 恋人（下限含）', () {
      expect(stageFromAffinity(75), '恋人');
    });

    test('94 → 恋人', () {
      expect(stageFromAffinity(94), '恋人');
    });

    test('95 → 深爱（下限含）', () {
      expect(stageFromAffinity(95), '深爱');
    });

    test('100 → 深爱（上限含）', () {
      expect(stageFromAffinity(100), '深爱');
    });

    test('越界先箝制再推导', () {
      expect(stageFromAffinity(-5), '陌生');
      expect(stageFromAffinity(150), '深爱');
    });
  });

  group('neutralRelationship 默认起点', () {
    test('默认 25 熟识', () {
      final rel = neutralRelationship('c1', 'c2');
      expect(rel.affinity, 25);
      expect(rel.stage, '熟识');
      expect(rel.from, 'c1');
      expect(rel.to, 'c2');
    });
  });

  group('Relationship/RelationshipDelta 序列化', () {
    test('Relationship toJson/fromJson 往返', () {
      final rel = Relationship(
        from: 'c1',
        to: 'c2',
        affinity: 80,
        stage: stageFromAffinity(80),
        recentEvent: '一起看星星',
      );
      final restored = Relationship.fromJson(rel.toJson());
      expect(restored.from, 'c1');
      expect(restored.to, 'c2');
      expect(restored.affinity, 80);
      expect(restored.stage, '恋人');
      expect(restored.recentEvent, '一起看星星');
    });

    test('Relationship.fromJson 缺 stage 时按 affinity 推导', () {
      final restored = Relationship.fromJson(
          {'from': 'c1', 'to': 'c2', 'affinity': 10});
      expect(restored.stage, '陌生');
    });

    test('RelationshipDelta toJson/fromJson 往返', () {
      const d = RelationshipDelta(from: 'c1', to: 'c2', delta: 3, event: '善意');
      final restored = RelationshipDelta.fromJson(d.toJson());
      expect(restored.from, 'c1');
      expect(restored.delta, 3);
      expect(restored.event, '善意');
    });
  });

  group('applyRelationshipDeltas', () {
    test('无记录补建 neutral 再应用 delta', () {
      final rels = <Relationship>[];
      applyRelationshipDeltas(
        rels,
        [const RelationshipDelta(from: 'c1', to: 'c2', delta: 2, event: 'e')],
      );
      expect(rels, hasLength(1));
      expect(rels.first.affinity, 27); // 25 + 2
      expect(rels.first.stage, '熟识');
      expect(rels.first.recentEvent, 'e');
    });

    test('无序归一：反向 delta 合并到同一条记录', () {
      final rels = <Relationship>[];
      applyRelationshipDeltas(rels, [
        const RelationshipDelta(from: 'c2', to: 'c1', delta: 2),
        const RelationshipDelta(from: 'c1', to: 'c2', delta: 3),
      ]);
      expect(rels, hasLength(1));
      expect(rels.first.from, 'c1');
      expect(rels.first.to, 'c2');
      expect(rels.first.affinity, 30); // 25 + 2 + 3
    });

    test('名字经 nameToId 归一为 id', () {
      final rels = <Relationship>[];
      applyRelationshipDeltas(
        rels,
        [const RelationshipDelta(from: '小明', to: '小红', delta: 2)],
        nameToId: {'小明': 'c1', '小红': 'c2'},
      );
      expect(rels, hasLength(1));
      expect(rels.first.from, 'c1');
      expect(rels.first.to, 'c2');
    });

    test('上界箝制 100 且 stage 重推导为深爱', () {
      final rels = <Relationship>[
        Relationship(
            from: 'c1',
            to: 'c2',
            affinity: 98,
            stage: stageFromAffinity(98)),
      ];
      applyRelationshipDeltas(
        rels,
        [const RelationshipDelta(from: 'c1', to: 'c2', delta: 10)],
      );
      expect(rels.first.affinity, 100);
      expect(rels.first.stage, '深爱');
    });

    test('下界箝制 0 且 stage 重推导为陌生', () {
      final rels = <Relationship>[
        Relationship(
            from: 'c1', to: 'c2', affinity: 2, stage: stageFromAffinity(2)),
      ];
      applyRelationshipDeltas(
        rels,
        [const RelationshipDelta(from: 'c1', to: 'c2', delta: -10)],
      );
      expect(rels.first.affinity, 0);
      expect(rels.first.stage, '陌生');
    });

    test('自环与空 id 被跳过', () {
      final rels = <Relationship>[];
      applyRelationshipDeltas(rels, [
        const RelationshipDelta(from: 'c1', to: 'c1', delta: 5),
        const RelationshipDelta(from: '', to: 'c2', delta: 5),
      ]);
      expect(rels, isEmpty);
    });
  });

  group('relationshipSummaryFor 摘要视角', () {
    test('viewer 视角"你与XX" + 事件渲染', () {
      final rels = <Relationship>[
        Relationship(
            from: 'c1',
            to: 'c2',
            affinity: 80,
            stage: stageFromAffinity(80),
            recentEvent: '一起看星星'),
      ];
      final summary = relationshipSummaryFor(
        'c1',
        rels,
        idToName: {'c2': '小红'},
      );
      expect(summary, contains('你与「小红」'));
      expect(summary, contains('「恋人」'));
      expect(summary, contains('最近：一起看星星'));
    });

    test('反向存储同样命中 viewer（from/to 任一侧）', () {
      final rels = <Relationship>[
        Relationship(
            from: 'c1', to: 'c2', affinity: 10, stage: stageFromAffinity(10)),
      ];
      final summary =
          relationshipSummaryFor('c2', rels, idToName: {'c1': '小明'});
      expect(summary, contains('你与「小明」'));
      expect(summary, contains('「陌生」'));
    });

    test('无相关关系返回空串', () {
      expect(relationshipSummaryFor('c9', <Relationship>[]), '');
      final rels = <Relationship>[
        Relationship(
            from: 'c1', to: 'c2', affinity: 25, stage: stageFromAffinity(25)),
      ];
      expect(relationshipSummaryFor('c9', rels), '');
    });
  });

  group('ruleBasedEvaluateDeltas 规则兜底', () {
    test('积极词 +2 并附善意事件', () {
      final stream = [
        {'kind': 'character', 'speaker': '小明', 'content': '我们出发吧'},
        {'kind': 'character', 'speaker': '小红', 'content': '谢谢你的帮助'},
      ];
      final deltas = ruleBasedEvaluateDeltas(
        stream,
        nameToId: {'小明': 'c1', '小红': 'c2'},
      );
      expect(deltas, hasLength(1));
      expect(deltas.first.delta, 2);
      expect(deltas.first.event, '公开互动中流露善意');
    });

    test('消极词 -2 并附摩擦事件', () {
      final stream = [
        {'kind': 'character', 'speaker': '小明', 'content': '我们出发吧'},
        {'kind': 'character', 'speaker': '小红', 'content': '别这样，我很失望'},
      ];
      final deltas = ruleBasedEvaluateDeltas(
        stream,
        nameToId: {'小明': 'c1', '小红': 'c2'},
      );
      expect(deltas, hasLength(1));
      expect(deltas.first.delta, -2);
      expect(deltas.first.event, '公开互动中出现摩擦');
    });

    test('每对至多 +6（命中封顶）', () {
      final stream = [
        {'kind': 'character', 'speaker': '小明', 'content': '在吗'},
        {
          'kind': 'character',
          'speaker': '小红',
          'content': '微笑 感谢 喜欢 温柔 开心 幸福 想你 守候'
        },
      ];
      final deltas = ruleBasedEvaluateDeltas(
        stream,
        nameToId: {'小明': 'c1', '小红': 'c2'},
      );
      expect(deltas, hasLength(1));
      expect(deltas.first.delta, 6);
    });

    test('每对至多 -6（命中封顶）', () {
      final stream = [
        {'kind': 'character', 'speaker': '小明', 'content': '在吗'},
        {
          'kind': 'character',
          'speaker': '小红',
          'content': '怒 骂 拒绝 生气 失望 讨厌 恨'
        },
      ];
      final deltas = ruleBasedEvaluateDeltas(
        stream,
        nameToId: {'小明': 'c1', '小红': 'c2'},
      );
      expect(deltas, hasLength(1));
      expect(deltas.first.delta, -6);
    });

    test('空流与单发言者返回零 delta', () {
      expect(ruleBasedEvaluateDeltas([]), isEmpty);
      expect(
        ruleBasedEvaluateDeltas([
          {'kind': 'character', 'speaker': '小明', 'content': '微笑，开心'},
        ], nameToId: {'小明': 'c1'}),
        isEmpty,
      );
    });

    test('无情绪信号返回零 delta', () {
      final stream = [
        {'kind': 'character', 'speaker': '小明', 'content': '今天天气不错'},
        {'kind': 'character', 'speaker': '小红', 'content': '嗯，知道了'},
      ];
      expect(
        ruleBasedEvaluateDeltas(stream,
            nameToId: {'小明': 'c1', '小红': 'c2'}),
        isEmpty,
      );
    });
  });
}
