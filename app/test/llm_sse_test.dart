// sse.dart 解析测试：喂真实 SSE 文本，断言事件流与增量提取。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/llm/sse.dart';

void main() {
  group('parseSse', () {
    test('解析 data: 行，忽略空行和注释，[DONE] 终止', () async {
      const raw = '''
: comment line

data: {"type":"ping"}

data: {"choices":[{"delta":{"content":"你"}}]}

data: [DONE]
''';
      final events = await parseSse(Stream.value(utf8.encode(raw))).toList();
      expect(events.length, 3); // ping + content + DONE（注释和空行被忽略）
      expect(events[0].data, '{"type":"ping"}');
      expect(events[1].isDone, isFalse);
      expect(events[2].isDone, isTrue);
    });

    test('data 行带前导空格（data: 与值间空格）', () async {
      const raw = 'data: {"choices":[{"delta":{"content":"好"}}]}\n';
      final events = await parseSse(Stream.value(utf8.encode(raw))).toList();
      expect(events.length, 1);
      expect(events.first.json?['choices'], isA<List>());
    });

    test('事件 json 解析失败返回 null（不抛异常）', () {
      const e = SseEvent('{invalid json');
      expect(e.json, isNull);
    });
  });

  group('OpenAI delta 提取', () {
    test('标准 content delta', () {
      expect(
        openaiDelta({
          'choices': [
            {'delta': {'content': '你好'}}
          ]
        }),
        '你好',
      );
    });

    test('空 choices / 无 content 返回空串', () {
      expect(openaiDelta({'choices': []}), '');
      expect(openaiDelta({'choices': [{}]}), '');
      expect(openaiDelta({'choices': [{'delta': {'role': 'assistant'}}]}), '');
    });

    test('finish_reason 提取', () {
      expect(
        openaiFinishReason({
          'choices': [
            {'finish_reason': 'length'}
          ]
        }),
        'length',
      );
      expect(openaiFinishReason({'choices': []}), isNull);
    });
  });

  group('Anthropic delta 提取', () {
    test('content_block_delta → text', () {
      expect(
        anthropicDelta({
          'type': 'content_block_delta',
          'delta': {'type': 'text_delta', 'text': '你好'}
        }),
        '你好',
      );
    });

    test('非 content_block_delta 返回空串', () {
      expect(anthropicDelta({'type': 'message_start'}), '');
    });

    test('stop_reason 映射 finish_reason', () {
      expect(
        anthropicFinishReason({
          'type': 'message_delta',
          'delta': {'stop_reason': 'max_tokens'}
        }),
        'length',
      );
      expect(
        anthropicFinishReason({
          'type': 'message_delta',
          'delta': {'stop_reason': 'end_turn'}
        }),
        'stop',
      );
      expect(anthropicFinishReason({'type': 'content_block_delta'}), 'stop');
    });
  });
}
