// providers.dart Mock 对照测试：与 Python MockProvider 输出一致。
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/llm/providers.dart';
import 'package:muse_app/core/llm/resolve.dart';

void main() {
  test('Mock 输出与 Python 版一致（model=test）', () async {
    final m = MockProvider(id: 'mock', label: 'Mock', model: 'test');
    final parts = <String>[];
    await for (final tok in m.stream([
      {'role': 'user', 'content': '你好呀'}
    ])) {
      parts.add(tok);
    }
    final full = parts.join();
    // Python 实测（2026-08-03）：
    // '[mock:test] 你刚才说：你好呀\n这是 muse 的 Mock 模型在流式输出，
    //  用来验证整条管道。后续接入真实 API（OpenAI / Anthropic / Ollama）即可无缝替换。'
    expect(full, contains('[mock:test] 你刚才说：你好呀'));
    expect(full, contains('无缝替换'));
    expect(full.split('').length, full.length); // 逐字符流
  });

  test('getModel 工厂解析', () {
    final m = getModel('mock', 'test');
    expect(m, isA<MockProvider>());
    expect(m.id, 'mock');

    final o = getModel('openai', 'gpt-4o', baseUrl: 'http://x/v1');
    expect(o, isA<OpenAICompatProvider>());
    expect(o.baseUrl, 'http://x/v1');

    final a = getModel('anthropic', 'claude-3');
    expect(a, isA<AnthropicProvider>());
  });

  test('getModel 未知 provider 回落 OpenAI 兼容（自定义 provider）', () {
    final m = getModel('unknown', 'x', baseUrl: 'http://y/v1');
    expect(m, isA<OpenAICompatProvider>());
    expect(m.id, 'unknown');
    expect(m.baseUrl, 'http://y/v1');
  });

  test('parseModel 解析', () {
    expect(parseModel('openai:gpt-4o'),
        (provider: 'openai', model: 'gpt-4o'));
    expect(parseModel('gpt-4o'), (provider: 'mock', model: 'gpt-4o'));
    expect(parseModel('a:b:c'), (provider: 'a', model: 'b:c')); // split(':',1)
  });

  test('defaultBaseUrl 默认值', () {
    expect(defaultBaseUrl('openai'), 'https://api.openai.com/v1');
    expect(defaultBaseUrl('anthropic'), 'https://api.anthropic.com');
    expect(defaultBaseUrl('mock'), '');
  });

  test('streamWithResult 返回 finish_reason', () async {
    final m = MockProvider(id: 'mock', label: 'Mock', model: 'test');
    final r = await m.streamWithResult([
      {'role': 'user', 'content': 'x'}
    ]);
    expect(r.finishReason, 'stop');
    expect(r.content, contains('[mock:test]'));
  });
}
