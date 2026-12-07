// chat_params.dart 测试：JSON 序列化 + 三级回落合并 + Preset 应用。
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/llm/chat_params.dart';
import 'package:muse_app/core/presets.dart';

void main() {
  test('空参数 isEmpty', () {
    const p = ChatParams();
    expect(p.isEmpty, isTrue);
    expect(ChatParams.fromJson(null).isEmpty, isTrue);
    expect(ChatParams.fromJson('').isEmpty, isTrue);
    expect(ChatParams.fromJson('{}').isEmpty, isTrue);
  });

  test('JSON 序列化往返', () {
    const p = ChatParams(
        temperature: 0.7,
        topP: 0.9,
        maxTokens: 2048,
        reasoning: ReasoningLevel.high,
        contextWindow: 256000);
    final json = p.toJson();
    final back = ChatParams.fromJson(json);
    expect(back.temperature, 0.7);
    expect(back.topP, 0.9);
    expect(back.maxTokens, 2048);
    expect(back.reasoning, ReasoningLevel.high);
    expect(back.contextWindow, 256000);
  });

  test('部分字段序列化（缺省不写）', () {
    const p = ChatParams(temperature: 0.5);
    final json = p.toJson();
    expect(json.contains('top_p'), isFalse);
    expect(json.contains('max_tokens'), isFalse);
    final back = ChatParams.fromJson(json);
    expect(back.temperature, 0.5);
    expect(back.topP, isNull);
  });

  test('contextWindow：缺省不写 JSON，fromJson 可空', () {
    const p = ChatParams(temperature: 0.5);
    final json = p.toJson();
    expect(json.contains('context_window'), isFalse);
    final back = ChatParams.fromJson(json);
    expect(back.contextWindow, isNull);
    expect(
        ChatParams.fromJson('{"context_window": 131072}').contextWindow,
        131072);
  });

  test('applyTo：覆盖替换 preset 值', () {
    const override = ChatParams(temperature: 0.3, maxTokens: 500);
    const preset = Preset(temperature: 0.8, maxTokens: 800);
    final applied = override.applyTo(preset);
    expect(applied.temperature, 0.3);
    expect(applied.maxTokens, 500);
    expect(applied.topP, preset.topP); // 未覆盖保留
  });

  test('ReasoningLevel 枚举映射', () {
    expect(ReasoningLevel.fromKey('off'), ReasoningLevel.off);
    expect(ReasoningLevel.fromKey('high'), ReasoningLevel.high);
    expect(ReasoningLevel.fromKey('nonsense'), ReasoningLevel.off);
    expect(ReasoningLevel.medium.budgetTokens, 2000);
    expect(ReasoningLevel.off.budgetTokens, 0);
  });

  test('畸形 JSON 回落空', () {
    expect(ChatParams.fromJson('not json').isEmpty, isTrue);
  });
}
