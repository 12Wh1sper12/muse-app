// M2-B5 S1 prompt 分层可视化（X光片）：registry 快照 + Trace 往返。
//
// 约束：provenance 只存元数据（identifier/order/position/depth/chars），
// 不存全文；全文调试时重算。
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/chat/character_turn.dart';
import 'package:muse_app/core/prompt.dart';
import 'package:muse_app/models.dart';

/// 全部 registry 键（character_turn.dart 5d 组装 order 体例）。
PromptRegistry _fullRegistry() {
  final r = PromptRegistry();
  r.set('story_scale', 'scale', order: 10);
  r.set('summary_memory', '[Memory]\nm', order: 60);
  r.set('relationships', 'rel', order: 65);
  r.set('known_truths', 'truth', order: 66);
  r.set('vector_memories', '[Long-term Memory]\nv', order: 70);
  r.set('global_memories', '[Global Memory]\ng', order: 72);
  r.set('session_worldbook', '[Session World Info]\ns', order: 75);
  r.set('worldbook', 'lore', order: 80);
  return r;
}

void main() {
  group('promptLayersSnapshot', () {
    test('分层快照含全部 registry 键', () {
      final layers = promptLayersSnapshot(_fullRegistry());
      final ids = layers.map((l) => l['identifier']).toSet();
      expect(
          ids,
          containsAll([
            'story_scale',
            'summary_memory',
            'relationships',
            'known_truths',
            'vector_memories',
            'global_memories',
            'session_worldbook',
            'worldbook',
          ]));
      expect(layers, hasLength(8));
    });

    test('按 order 升序排序', () {
      final layers = promptLayersSnapshot(_fullRegistry());
      final orders =
          layers.map((l) => l['order'] as int).toList();
      expect(orders, orderedEquals([10, 60, 65, 66, 70, 72, 75, 80]));
    });

    test('空段省略（不进快照）', () {
      final r = PromptRegistry();
      r.set('story_scale', 'scale', order: 10);
      r.set('worldbook', '', order: 80); // 空串
      final layers = promptLayersSnapshot(r);
      expect(layers.map((l) => l['identifier']).toList(), ['story_scale']);
    });

    test('in_chat 段保留 position/depth', () {
      final r = PromptRegistry();
      r.set('authors_note', 'note!',
          position: 'in_chat', depth: 2, order: 200);
      final layers = promptLayersSnapshot(r);
      expect(layers.single['position'], 'in_chat');
      expect(layers.single['depth'], 2);
      expect(layers.single['identifier'], 'authors_note');
    });

    test('chars 为 rune 字数（不存全文）', () {
      final r = PromptRegistry();
      r.set('story_scale', 'ab汉', order: 10);
      final layers = promptLayersSnapshot(r);
      expect(layers.single['chars'], 3);
      expect(layers.single.containsKey('content'), isFalse);
    });

    test('元数据只有五键（防 provenance 膨胀）', () {
      final layers = promptLayersSnapshot(_fullRegistry());
      for (final l in layers) {
        expect(l.keys.toSet(),
            {'identifier', 'order', 'position', 'depth', 'chars'});
      }
    });
  });

  group('Trace prompt_layers', () {
    test('fromJson 解析分层段', () {
      final t = Trace.fromJson({
        'model': 'mock',
        'prompt_layers': [
          {
            'identifier': 'story_scale',
            'order': 10,
            'position': 'relative',
            'depth': 0,
            'chars': 5,
          },
        ],
      });
      expect(t.promptLayers, hasLength(1));
      expect(t.promptLayers.single.identifier, 'story_scale');
      expect(t.promptLayers.single.order, 10);
      expect(t.promptLayers.single.position, 'relative');
      expect(t.promptLayers.single.depth, 0);
      expect(t.promptLayers.single.chars, 5);
    });

    test('缺 prompt_layers 向后兼容为空（旧消息）', () {
      final t = Trace.fromJson({'model': 'mock'});
      expect(t.promptLayers, isEmpty);
    });

    test('toJson/fromJson 往返', () {
      final t = Trace(
        model: 'mock',
        worldbook: ['k1'],
        memories: ['m1'],
        promptLayers: const [
          PromptLayer(
              identifier: 'worldbook',
              order: 80,
              position: 'relative',
              depth: 0,
              chars: 42),
          PromptLayer(
              identifier: 'authors_note',
              order: 200,
              position: 'in_chat',
              depth: 2,
              chars: 7),
        ],
      );
      final back = Trace.fromJson(t.toJson());
      expect(back.model, 'mock');
      expect(back.worldbook, ['k1']);
      expect(back.memories, ['m1']);
      expect(back.promptLayers, hasLength(2));
      expect(back.promptLayers[0].identifier, 'worldbook');
      expect(back.promptLayers[1].position, 'in_chat');
      expect(back.promptLayers[1].depth, 2);
    });

    test('快照直连 Trace 往返（端到端元数据链）', () {
      final layers = promptLayersSnapshot(_fullRegistry());
      final t = Trace.fromJson({'model': 'mock', 'prompt_layers': layers});
      expect(t.promptLayers.map((l) => l.order).toList(),
          orderedEquals([10, 60, 65, 66, 70, 72, 75, 80]));
      expect(t.promptLayers.map((l) => l.identifier).toSet(),
          contains('known_truths'));
    });
  });
}
