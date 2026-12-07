// 模型注册表测试：token 匹配推断上下文窗口 / 推理能力。
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/llm/model_registry.dart';

void main() {
  test('已知模型解析出上下文窗口', () {
    expect(resolveContextWindow('deepseek-v4-flash'), 256000);
    expect(resolveContextWindow('openai:deepseek-v4-flash'), 256000);
    expect(resolveContextWindow('gpt-4o'), 128000);
    expect(resolveContextWindow('claude-sonnet-4-5'), 200000);
  });

  test('未命中回落默认 8192', () {
    expect(resolveContextWindow('some-custom-model-xyz'), 8192);
    expect(resolveContextWindow('mock'), 8192);
  });

  test('推理模型识别', () {
    expect(isReasoningModel('deepseek-r1'), isTrue);
    expect(isReasoningModel('o3-mini'), isTrue);
    expect(isReasoningModel('deepseek-v4-flash'), isFalse);
    expect(isReasoningModel('unknown'), isFalse);
  });

  test('各 provider 有内置清单', () {
    for (final p in ['openai', 'anthropic']) {
      expect(providerKnownModels[p], isNotEmpty);
    }
  });
}
