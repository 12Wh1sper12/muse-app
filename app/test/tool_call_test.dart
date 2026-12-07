// 阶段 1 单元测试：工具调用数据类 + provider 格式转换。
//
// 覆盖：
// - ToolDefinition 的 OpenAI/Anthropic 格式转换
// - ToolChoiceConfig 的策略映射
// - ToolCall 从 OpenAI/Anthropic 响应解析
// - ToolResult 的消息回灌格式
// - StopReason 从 finish_reason/stop_reason 解析
// - 向后兼容：Mock provider 无 tools 时行为不变
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/llm/providers.dart';

void main() {
  group('ToolDefinition', () {
    test('toOpenAI 生成嵌套 function 格式', () {
      const tool = ToolDefinition(
        name: 'grep',
        description: '搜索文本',
        parameters: {
          'type': 'object',
          'properties': {
            'pattern': {'type': 'string'},
          },
          'required': ['pattern'],
        },
      );
      final json = tool.toOpenAI();
      expect(json['type'], 'function');
      final fn = json['function'] as Map<String, dynamic>;
      expect(fn['name'], 'grep');
      expect(fn['description'], '搜索文本');
      expect(fn['parameters'], isA<Map>());
      expect((fn['parameters'] as Map)['required'], ['pattern']);
    });

    test('toAnthropic 生成 input_schema 格式', () {
      const tool = ToolDefinition(
        name: 'read_card',
        description: '读角色卡',
        parameters: {'type': 'object'},
      );
      final json = tool.toAnthropic();
      expect(json['name'], 'read_card');
      expect(json['description'], '读角色卡');
      expect(json['input_schema'], isA<Map>());
    });

    test('fromJson 兼容 OpenAI 和 Anthropic 格式', () {
      // OpenAI 格式
      final openai = ToolDefinition.fromJson({
        'name': 'grep',
        'description': '搜索',
        'parameters': {'type': 'object'},
      });
      expect(openai.name, 'grep');
      expect(openai.parameters, isA<Map>());

      // Anthropic 格式
      final anthropic = ToolDefinition.fromJson({
        'name': 'grep',
        'description': '搜索',
        'input_schema': {'type': 'object'},
      });
      expect(anthropic.name, 'grep');
      expect(anthropic.parameters, isA<Map>());
    });
  });

  group('ToolChoiceConfig', () {
    test('auto 策略', () {
      expect(ToolChoiceConfig.auto.choice, ToolChoice.auto);
      expect(ToolChoiceConfig.auto.toOpenAI(), 'auto');
      expect(ToolChoiceConfig.auto.toAnthropic(), {'type': 'auto'});
    });

    test('none 策略', () {
      expect(ToolChoiceConfig.none.toOpenAI(), 'none');
      // Anthropic 无 none，回落 auto
      expect(ToolChoiceConfig.none.toAnthropic(), {'type': 'auto'});
    });

    test('required 策略', () {
      expect(ToolChoiceConfig.required.toOpenAI(), 'required');
      expect(ToolChoiceConfig.required.toAnthropic(), {'type': 'any'});
    });

    test('specific 策略', () {
      final cfg = ToolChoiceConfig.specific('grep');
      expect(cfg.choice, ToolChoice.specific);
      expect(cfg.specificToolName, 'grep');
      final openai = cfg.toOpenAI() as Map<String, dynamic>;
      expect(openai['type'], 'function');
      expect((openai['function'] as Map)['name'], 'grep');
      expect(cfg.toAnthropic(), {'type': 'tool', 'name': 'grep'});
    });
  });

  group('ToolCall', () {
    test('fromOpenAI 解析 tool_calls 项', () {
      final tc = ToolCall.fromOpenAI({
        'id': 'call_abc123',
        'type': 'function',
        'function': {
          'name': 'grep',
          'arguments': '{"pattern": "——"}',
        },
      });
      expect(tc.id, 'call_abc123');
      expect(tc.name, 'grep');
      expect(tc.arguments, {'pattern': '——'});
    });

    test('fromOpenAI 容错：arguments 非合法 JSON', () {
      final tc = ToolCall.fromOpenAI({
        'id': 'call_x',
        'function': {'name': 'grep', 'arguments': 'not-json'},
      });
      expect(tc.arguments, {});
    });

    test('fromAnthropic 解析 tool_use block', () {
      final tc = ToolCall.fromAnthropic({
        'type': 'tool_use',
        'id': 'toolu_xyz',
        'name': 'read_history',
        'input': {'limit': 10},
      });
      expect(tc.id, 'toolu_xyz');
      expect(tc.name, 'read_history');
      expect(tc.arguments, {'limit': 10});
    });

    test('toOpenAIMessage 生成回灌消息', () {
      const tc = ToolCall(
        id: 'call_1',
        name: 'grep',
        arguments: {'pattern': '——'},
      );
      final msg = tc.toOpenAIMessage();
      expect(msg['id'], 'call_1');
      expect(msg['type'], 'function');
      final fn = msg['function'] as Map<String, dynamic>;
      expect(fn['name'], 'grep');
      expect(fn['arguments'], isA<String>()); // arguments 序列化为字符串
    });

    test('toAnthropicMessage 生成 tool_use block', () {
      const tc = ToolCall(
        id: 'toolu_1',
        name: 'grep',
        arguments: {'pattern': '——'},
      );
      final msg = tc.toAnthropicMessage();
      expect(msg['type'], 'tool_use');
      expect(msg['id'], 'toolu_1');
      expect(msg['name'], 'grep');
      expect(msg['input'], {'pattern': '——'}); // input 保持对象
    });
  });

  group('ToolResult', () {
    test('toOpenAIMessage 生成 tool role 消息', () {
      const result = ToolResult(
        toolCallId: 'call_1',
        content: '找到 2 处匹配',
      );
      final msg = result.toOpenAIMessage();
      expect(msg['role'], 'tool');
      expect(msg['tool_call_id'], 'call_1');
      expect(msg['content'], '找到 2 处匹配');
    });

    test('toAnthropicMessage 生成 tool_result block', () {
      const result = ToolResult(
        toolCallId: 'toolu_1',
        content: '执行失败',
        isError: true,
      );
      final msg = result.toAnthropicMessage();
      expect(msg['type'], 'tool_result');
      expect(msg['tool_use_id'], 'toolu_1');
      expect(msg['content'], '执行失败');
      expect(msg['is_error'], true);
    });
  });

  group('StopReason 解析', () {
    test('parseOpenAIStopReason', () {
      expect(parseOpenAIStopReason('stop'), StopReason.stop);
      expect(parseOpenAIStopReason('length'), StopReason.length);
      expect(parseOpenAIStopReason('tool_calls'), StopReason.toolUse);
      expect(parseOpenAIStopReason('content_filter'), StopReason.contentFilter);
      expect(parseOpenAIStopReason(null), StopReason.unknown);
      expect(parseOpenAIStopReason('weird'), StopReason.unknown);
    });

    test('parseAnthropicStopReason', () {
      expect(parseAnthropicStopReason('end_turn'), StopReason.stop);
      expect(parseAnthropicStopReason('stop_sequence'), StopReason.stop);
      expect(parseAnthropicStopReason('max_tokens'), StopReason.length);
      expect(parseAnthropicStopReason('tool_use'), StopReason.toolUse);
      expect(parseAnthropicStopReason(null), StopReason.unknown);
    });
  });

  group('StreamResult 扩展', () {
    test('默认值向后兼容', () {
      const result = StreamResult(content: 'hello');
      expect(result.toolCalls, isEmpty);
      expect(result.stopReason, StopReason.stop);
      expect(result.hasToolCalls, isFalse);
    });

    test('hasToolCalls 判定', () {
      const withTools = StreamResult(
        content: '',
        toolCalls: [
          ToolCall(id: '1', name: 'grep', arguments: {}),
        ],
        stopReason: StopReason.toolUse,
      );
      expect(withTools.hasToolCalls, isTrue);
      expect(withTools.stopReason, StopReason.toolUse);
    });
  });

  group('向后兼容：Mock provider', () {
    test('不传 tools 时行为不变', () async {
      final m = MockProvider(id: 'mock', label: 'Mock', model: 'test');
      final parts = <String>[];
      await for (final tok in m.stream([
        {'role': 'user', 'content': '你好'}
      ])) {
        parts.add(tok);
      }
      final full = parts.join();
      expect(full, contains('[mock:test] 你刚才说：你好'));
    });

    test('传 tools 时不报错（Mock 不支持，走 legacy）', () async {
      final m = MockProvider(id: 'mock', label: 'Mock', model: 'test');
      const tools = [
        ToolDefinition(
          name: 'grep',
          description: '搜索',
          parameters: {'type': 'object'},
        ),
      ];
      // Mock 不支持 tools，但应该走 legacy 不报错
      final result = await m.streamWithResult(
        [{'role': 'user', 'content': 'test'}],
        tools: tools,
      );
      expect(result.content, isNotEmpty);
      expect(result.toolCalls, isEmpty); // Mock 不返回工具调用
      expect(m.supportsTools, isFalse);
    });

    test('streamLegacy 与 stream 行为一致（无 tools 时）', () async {
      final m = MockProvider(id: 'mock', label: 'Mock', model: 'test');
      final legacyParts = <String>[];
      await for (final tok in m.streamLegacy([
        {'role': 'user', 'content': 'x'}
      ])) {
        legacyParts.add(tok);
      }
      final streamParts = <String>[];
      await for (final tok in m.stream([
        {'role': 'user', 'content': 'x'}
      ])) {
        streamParts.add(tok);
      }
      expect(legacyParts.join(), streamParts.join());
    });
  });

  group('Provider supportsTools', () {
    test('OpenAICompatProvider 声明支持工具', () {
      final p = OpenAICompatProvider(
        id: 'openai',
        label: 'OpenAI',
        model: 'gpt-4o',
        apiKey: 'sk-test',
        baseUrl: 'https://api.openai.com/v1',
      );
      expect(p.supportsTools, isTrue);
    });

    test('AnthropicProvider 声明支持工具', () {
      final p = AnthropicProvider(
        id: 'anthropic',
        label: 'Anthropic',
        model: 'claude-3',
        apiKey: 'sk-test',
        baseUrl: 'https://api.anthropic.com',
      );
      expect(p.supportsTools, isTrue);
    });

    test('MockProvider 不支持工具', () {
      final p = MockProvider(id: 'mock', label: 'Mock');
      expect(p.supportsTools, isFalse);
    });
  });
}
