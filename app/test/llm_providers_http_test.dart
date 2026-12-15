// 2026-08-05 回归测试：A3（Anthropic thinking 载荷）+ A4（HTTP 状态码 / error 事件上抛）
// + B1（OpenAI off→disabled）+ B4（流中途出错保留 partialContent）+ B5（跨 chunk 剥 thinking）。
//
// provider 支持注入 http.Client（MockClient），验证修复不再回归。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:muse_app/core/agent/gateway.dart';
import 'package:muse_app/core/agent/loop.dart';
import 'package:muse_app/core/agent/tool.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/llm/providers.dart';
import 'package:muse_app/core/llm/resolve.dart';
import 'package:muse_app/core/llm/sse.dart';

List<Map<String, dynamic>> wireInput(List<Map<String, Object>> messages) =>
    [for (final m in messages) Map<String, dynamic>.of(m)];

void main() {
  const msgs = [
    {'role': 'system', 'content': 'sys'},
    {'role': 'user', 'content': 'hi'},
  ];

  group('A3 Anthropic thinking 载荷', () {
    test('off(0) 不发送 thinking（避免缺 budget_tokens 的 400）', () async {
      Map<String, dynamic>? captured;
      final client = MockClient((req) async {
        captured = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response('data: {"type":"message_start"}\n\n', 200);
      });
      final p =
          AnthropicProvider(id: 'a', label: 'A', model: 'c', httpClient: client);
      await p.streamWithResult(msgs,
          params: const LLMParams(reasoningBudgetTokens: 0));
      expect(captured!['thinking'], isNull);
    });

    test('未设置（null）不发送 thinking', () async {
      Map<String, dynamic>? captured;
      final client = MockClient((req) async {
        captured = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response('data: {"type":"message_start"}\n\n', 200);
      });
      final p =
          AnthropicProvider(id: 'a', label: 'A', model: 'c', httpClient: client);
      await p.streamWithResult(msgs);
      expect(captured!['thinking'], isNull);
    });

    test('auto(-1) 发送 enabled + 默认预算 2048', () async {
      Map<String, dynamic>? captured;
      final client = MockClient((req) async {
        captured = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response('data: {"type":"message_start"}\n\n', 200);
      });
      final p =
          AnthropicProvider(id: 'a', label: 'A', model: 'c', httpClient: client);
      await p.streamWithResult(msgs,
          params: const LLMParams(reasoningBudgetTokens: -1));
      expect(captured!['thinking'], {
        'type': 'enabled',
        'budget_tokens': 2048,
      });
    });

    test('>0 发送 enabled + 指定预算', () async {
      Map<String, dynamic>? captured;
      final client = MockClient((req) async {
        captured = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response('data: {"type":"message_start"}\n\n', 200);
      });
      final p =
          AnthropicProvider(id: 'a', label: 'A', model: 'c', httpClient: client);
      await p.streamWithResult(msgs,
          params: const LLMParams(reasoningBudgetTokens: 4096));
      expect(captured!['thinking'], {
        'type': 'enabled',
        'budget_tokens': 4096,
      });
    });
  });

  group('A4 HTTP 状态码 / error 事件上抛', () {
    test('OpenAICompat 非 2xx 抛 LLMHttpException', () async {
      final client =
          MockClient((_) async => http.Response('{"error":"bad key"}', 401));
      final p = OpenAICompatProvider(
          id: 'o', label: 'O', model: 'm', apiKey: 'k', httpClient: client);
      await expectLater(
        p.streamWithResult(msgs),
        throwsA(isA<LLMHttpException>()),
      );
    });

    test('OpenAICompat 流内 error 事件抛 LLMHttpException', () async {
      final client = MockClient((_) async =>
          http.Response('data: {"error":{"message":"boom"}}\n\n', 200));
      final p = OpenAICompatProvider(
          id: 'o', label: 'O', model: 'm', apiKey: 'k', httpClient: client);
      await expectLater(
        p.streamWithResult(msgs),
        throwsA(isA<LLMHttpException>()),
      );
    });

    test('Anthropic 非 2xx 抛 LLMHttpException', () async {
      final client =
          MockClient((_) async => http.Response('{"type":"error"}', 429));
      final p = AnthropicProvider(
          id: 'a', label: 'A', model: 'c', apiKey: 'k', httpClient: client);
      await expectLater(
        p.streamWithResult(msgs),
        throwsA(isA<LLMHttpException>()),
      );
    });

    test('Anthropic 流内 type=error 抛 LLMHttpException', () async {
      final client = MockClient((_) async =>
          http.Response('data: {"type":"error","error":{"message":"boom"}}\n\n', 200));
      final p = AnthropicProvider(
          id: 'a', label: 'A', model: 'c', apiKey: 'k', httpClient: client);
      await expectLater(
        p.streamWithResult(msgs),
        throwsA(isA<LLMHttpException>()),
      );
    });
  });

  group('贴着最近对话的 system 消息（后置指令、作者注、角色注释、按深度插入的世界书）', () {
    const anchored = [
      {'role': 'system', 'content': 'sys'},
      {'role': 'user', 'content': 'u1'},
      {'role': 'system', 'content': '作者注', chatAnchoredKey: true},
      {'role': 'assistant', 'content': 'a1'},
      {'role': 'system', 'content': '注册表片段'},
      {'role': 'system', 'content': '世界书深度条目', chatAnchoredKey: true},
      {'role': 'user', 'content': 'u2'},
      {'role': 'system', 'content': '后置指令', chatAnchoredKey: true},
    ];

    test('Anthropic 就地按用户身份发送，其余 system 仍合并进 system 字段', () async {
      Map<String, dynamic>? captured;
      final client = MockClient((req) async {
        captured = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response('data: {"type":"message_start"}\n\n', 200);
      });
      final p =
          AnthropicProvider(id: 'a', label: 'A', model: 'c', httpClient: client);
      await p.streamWithResult(wireInput(anchored));
      expect(captured!['system'], 'sys\n注册表片段');
      expect(captured!['messages'], [
        {'role': 'user', 'content': 'u1'},
        {'role': 'user', 'content': '作者注'},
        {'role': 'assistant', 'content': 'a1'},
        {'role': 'user', 'content': '世界书深度条目'},
        {'role': 'user', 'content': 'u2'},
        {'role': 'user', 'content': '后置指令'},
      ]);
    });

    test('OpenAI 兼容端保持 system 身份和位置，只去掉标记', () async {
      Map<String, dynamic>? captured;
      final client = MockClient((req) async {
        captured = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
            'data: {"choices":[{"finish_reason":"stop","delta":{}}]}\n\n',
            200);
      });
      final p = OpenAICompatProvider(
          id: 'o', label: 'O', model: 'm', apiKey: 'k', httpClient: client);
      await p.streamWithResult(wireInput(anchored));
      expect(captured!['messages'], [
        for (final m in anchored) {'role': m['role'], 'content': m['content']},
      ]);
    });
  });

  group('B1 OpenAI off 关思考', () {
    test('budget=0 发送 thinking disabled', () async {
      Map<String, dynamic>? captured;
      final client = MockClient((req) async {
        captured = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
            'data: {"choices":[{"delta":{"content":"ok"}}]}\n\n'
            'data: {"choices":[{"finish_reason":"stop","delta":{}}]}\n\n',
            200);
      });
      final p = OpenAICompatProvider(
          id: 'o', label: 'O', model: 'm', apiKey: 'k', httpClient: client);
      await p.streamWithResult(msgs,
          params: const LLMParams(reasoningBudgetTokens: 0));
      expect(captured!['thinking'], {'type': 'disabled'});
    });
  });

  group('R2 OpenCode Go 请求头', () {
    test('直连 Go 携带固定 UA 和稳定 session，body 保持原字段', () async {
      http.BaseRequest? capturedRequest;
      Map<String, dynamic>? capturedBody;
      final client = MockClient((request) async {
        capturedRequest = request;
        capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
            'data: {"choices":[{"delta":{"content":"ok"}}]}\n\n'
            'data: {"choices":[{"finish_reason":"stop","delta":{}}]}\n\n',
            200);
      });
      final p = OpenAICompatProvider(
        id: 'o',
        label: 'O',
        model: 'deepseek-v4.1-flash',
        apiKey: 'fake-key',
        baseUrl: 'https://opencode.ai/inference/go/openai/v1',
        httpClient: client,
      );
      const params = LLMParams(
        maxTokens: 512,
        opencodeSession: 'ses_muse_worldbook_req-123',
      );
      await p.streamWithResult(msgs, params: params);

      expect(capturedRequest!.headers['authorization'], 'Bearer fake-key');
      expect(capturedRequest!.headers['content-type'], 'application/json');
      expect(capturedRequest!.headers['user-agent'], 'muse-worldbook/1.0');
      expect(capturedRequest!.headers['x-opencode-session'],
          'ses_muse_worldbook_req-123');
      expect(capturedBody, {
        'model': 'deepseek-v4.1-flash',
        'messages': msgs,
        'stream': true,
        'stream_options': {'include_usage': true},
        'temperature': 0.8,
        'max_tokens': 512,
      });
    });

    test('非 Go host 不携带本单自定义请求头', () async {
      http.BaseRequest? capturedRequest;
      final client = MockClient((request) async {
        capturedRequest = request;
        return http.Response(
            'data: {"choices":[{"finish_reason":"stop","delta":{}}]}\n\n', 200);
      });
      final p = OpenAICompatProvider(
        id: 'o',
        label: 'O',
        model: 'm',
        apiKey: 'k',
        baseUrl: 'https://api.example.com/v1',
        httpClient: client,
      );
      await p.streamWithResult(msgs,
          params: const LLMParams(opencodeSession: 'ses_should_not_leak'));

      expect(capturedRequest!.headers['x-opencode-session'], isNull);
      expect(
          capturedRequest!.headers['user-agent'], isNot('muse-worldbook/1.0'));
    });
  });

  group('B4 流中途出错保留部分内容', () {
    test('OpenAICompat 出错时 partialContent 携带已流出内容', () async {
      final client = MockClient((_) async => http.Response(
          'data: {"choices":[{"delta":{"content":"hello"}}]}\n\n'
          'data: {"choices":[{"delta":{"content":" world"}}]}\n\n'
          'data: {"error":{"message":"mid-stream boom"}}\n\n',
          200));
      final p = OpenAICompatProvider(
          id: 'o', label: 'O', model: 'm', apiKey: 'k', httpClient: client);
      try {
        await p.streamWithResult(msgs);
        fail('应当抛 LLMHttpException');
      } on LLMHttpException catch (e) {
        expect(e.partialContent, 'hello world');
      }
    });
  });

  group('T1-8 Anthropic usage 解析回填', () {
    test('message_start 全量 + message_delta 更新 output，回填 StreamResult.usage',
        () async {
      final client = MockClient((_) async => http.Response(
          'data: {"type":"message_start","message":{"usage":{"input_tokens":120,"output_tokens":1,"cache_read_input_tokens":80}}}\n\n'
          'data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"hi"}}\n\n'
          'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":42}}\n\n',
          200));
      final p = AnthropicProvider(
          id: 'a', label: 'A', model: 'c', apiKey: 'k', httpClient: client);
      final result = await p.streamWithResult(msgs);
      expect(result.content, 'hi');
      expect(result.usage.promptTokens, 120);
      expect(result.usage.cachedTokens, 80);
      expect(result.usage.completionTokens, 42);
      expect(result.finishReason, 'stop');
    });

    test('无 usage 事件时保持 Usage.empty（向后兼容）', () async {
      final client = MockClient((_) async => http.Response(
          'data: {"type":"message_start"}\n\n'
          'data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"ok"}}\n\n',
          200));
      final p = AnthropicProvider(
          id: 'a', label: 'A', model: 'c', apiKey: 'k', httpClient: client);
      final result = await p.streamWithResult(msgs);
      expect(result.usage.isEmpty, isTrue);
    });
  });

  group('附录-7：工具模式 think 不剥离（对齐「agent loop 自己处理」）', () {
    const echoTool = ToolDefinition(
      name: 'echo',
      description: '回显',
      parameters: {'type': 'object'},
    );

    // MockClient.streaming + utf8 字节流（仓库验证过的模式，Response 默认
    // latin1 装不下中文）
    http.Client sseLines(List<String> lines) => MockClient.streaming(
          (_, __) async => http.StreamedResponse(
            Stream<List<int>>.fromIterable(
                lines.map((e) => utf8.encode('data: $e\n\n'))),
            200,
          ),
        );

    test('工具模式：think 标签原样透传（跨 chunk 也不剥）', () async {
      final client = sseLines([
        '{"choices":[{"delta":{"content":"答案是<think>内心"}}]}',
        '{"choices":[{"delta":{"content":"推理</think>正文"}}]}',
      ]);
      final p = OpenAICompatProvider(
          id: 'o', label: 'O', model: 'm', apiKey: 'k', httpClient: client);
      final result = await p.streamWithResult(msgs, tools: const [echoTool]);
      // 修复前：stripper==null 退化成单 chunk 剥——chunk1 未闭合被剥成
      // 「答案是」，chunk2 孤儿闭合残留「推理正文」，跨 chunk 漏剥（半吊子）；
      // 修复后：工具模式完全不剥，原样透传
      expect(result.content, '答案是<think>内心推理</think>正文');
    });

    for (final (chunks, expected) in [
      (['答案是<thi', 'nk>内部推理</thi', 'nk>正文 response 和 思考'], '答案是正文 response 和 思考'),
      (['正文<think>', '未闭合的思考' * 500], '正文'),
      (['正文<', 'thi'], '正文<thi'),
    ]) {
      test('非工具模式流式正文 ${expected.length}', () async {
        final client = sseLines([
          for (final chunk in chunks)
            jsonEncode({'choices': [{'delta': {'content': chunk}}]}),
        ]);
        final provider = OpenAICompatProvider(id: 'o', label: 'O', httpClient: client);
        final observed = StringBuffer();
        final result = await provider.streamWithResult(msgs, onToken: observed.write);
        expect(result.content, expected);
        expect(observed.toString(), expected);
        expect(await provider.stream(msgs).join(), expected);
        expect(await provider.streamLegacy(msgs).join(), expected);
      });
    }
  });

  test('think 剥离与单次清洗一致，覆盖所有切点及逐字符分片', () {
    const raw = 'a response 思考<think>隐</think>b</think><think>另</think>c<thi';
    final expected = stripThinkTags(raw);
    expect(expected, 'a response 思考bc<thi');
    for (var split = 0; split <= raw.length; split++) {
      final stripper = ThinkStripper();
      expect(stripper.add(raw.substring(0, split)) +
          stripper.add(raw.substring(split)) + stripper.flush(), expected);
      expect(stripper.flush(), isEmpty);
    }
    final stripper = ThinkStripper();
    expect(raw.split('').map(stripper.add).join() + stripper.flush(), expected);
  });

  test('SSE 聚合多行 data，并兼容逐行 JSON 和 EOF', () async {
    const raw = 'data: {\r\ndata: "x": 1\r\ndata: }\r\n\r\n'
        'data: {"x":2}\ndata: {"x":3}\ndata: [DONE]';
    final bytes = utf8.encode(raw);
    final events = await parseSse(
      Stream.fromIterable(bytes.map((byte) => [byte])),
      allowUnframedJson: true,
    ).toList();
    expect(events.take(3).map((event) => event.json?['x']), [1, 2, 3]);
    expect(events.first.data, '{\n"x": 1\n}');
    expect(events.last.isDone, isTrue);
    final framed = await parseSse(Stream.value(utf8.encode(
        'data: {"x":1}\ndata:  text  \n\n'))).single;
    expect(framed.data, '{"x":1}\n text  ');
  });

  test('Anthropic stop、采样与最低思考预算', () async {
    final requests = <Map<String, dynamic>>[];
    final client = MockClient((req) async {
      requests.add(jsonDecode(req.body) as Map<String, dynamic>);
      return http.Response('data: {"type":"message_stop"}\n\n', 200);
    });
    final p = AnthropicProvider(id: 'anthropic', label: 'A', httpClient: client);
    await p.complete(msgs, params: const LLMParams(
        maxTokens: 10, temperature: 0.4, topP: 0.8, stop: ['END']));
    await p.complete(msgs, params: const LLMParams(
        maxTokens: 10, reasoningBudgetTokens: 5, stop: ['END']));
    expect(requests[0]['stop_sequences'], ['END']);
    expect(requests[0]['temperature'], 0.4);
    expect(requests[0]['top_p'], 0.8);
    expect(requests[1]['stop_sequences'], ['END']);
    expect(requests[1]['thinking'], {'type': 'enabled', 'budget_tokens': 1024});
    expect(requests[1]['max_tokens'], 1034);
    expect(requests[1], isNot(contains('temperature')));
    expect(requests[1], isNot(contains('top_p')));
  });

  test('官方 OpenAI 的 ID 和主机均禁止发送兼容端 thinking', () async {
    final client = MockClient((req) async {
      expect(jsonDecode(req.body), isNot(contains('thinking')));
      return http.Response('data: [DONE]\n', 200);
    });
    for (final (id, url) in [
      ('openai', 'https://gateway.example/v1'),
      ('custom', 'https://api.openai.com/v1'),
    ]) {
      await OpenAICompatProvider(id: id, label: 'O', baseUrl: url, httpClient: client)
          .complete(msgs, params: const LLMParams(reasoningBudgetTokens: 100));
    }
  });

  test('complete 将取消传给正在读取的 Provider', () async {
    final cancel = CancelToken();
    final client = MockClient.streaming((_, __) async => http.StreamedResponse(
      (() async* {
        yield utf8.encode('data: {"choices":[{"delta":{"content":"first"}}]}\n');
        cancel.cancel();
        yield utf8.encode('data: {"choices":[{"delta":{"content":"late"}}]}\n');
      })(), 200));
    final provider = OpenAICompatProvider(id: 'o', label: 'O', httpClient: client);
    expect(await provider.complete(msgs, cancelToken: cancel), 'first');
  });

  test('非 2xx 错误体限流、截断、脱敏，并保留状态码', () async {
    for (final anthropic in [false, true]) {
      var readPastLimit = false;
      final client = MockClient.streaming((_, __) async => http.StreamedResponse(
        (() async* {
          yield utf8.encode(
              'rate limited Authorization: Bearer auth-secret '
              '"api_key":"arbitrary-secret" sk-synthetic ${'x' * (64 * 1024)}');
          readPastLimit = true;
        })(), 429));
      final LLMModel model = anthropic
          ? AnthropicProvider(id: 'a', label: 'A', httpClient: client)
          : OpenAICompatProvider(id: 'o', label: 'O', httpClient: client);
      try {
        await model.complete(msgs);
        fail('expected HTTP 429');
      } on LLMHttpException catch (error) {
        expect(error.statusCode, 429);
        expect(error.message, contains('rate limited'));
        expect(error.message.length, lessThanOrEqualTo(513));
        for (final secret in ['auth-secret', 'arbitrary-secret', 'sk-synthetic']) {
          expect(error.toString(), isNot(contains(secret)));
        }
      }
      expect(readPastLimit, isFalse);
    }
  });

  test('双 Provider 拒绝损坏或非对象工具 JSON 并回灌错误', () async {
    final db = AppDatabase.forValidation();
    addTearDown(db.close);
    final gateway = ToolGateway()..register(_MustNotExecuteTool());
    for (final (anthropic, arguments) in [
      (false, '{"broken":'),
      (false, '[]'),
      (true, '{"broken":'),
      (true, '42'),
    ]) {
      var calls = 0;
      final client = MockClient((req) async {
        if (calls++ == 0) {
          final events = anthropic ? [
            {'type': 'content_block_start', 'index': 0, 'content_block': {
              'type': 'tool_use', 'id': 'call_1', 'name': 'probe', 'input': <String, dynamic>{},
            }},
            {'type': 'content_block_delta', 'index': 0, 'delta': {
              'type': 'input_json_delta', 'partial_json': arguments,
            }},
          ] : [
            {'choices': [{'delta': {'tool_calls': [
              {'index': 0, 'id': 'call_1', 'function': {'name': 'probe', 'arguments': arguments}},
            ]}, 'finish_reason': 'tool_calls'}]},
          ];
          return http.Response(events.map((e) => 'data: ${jsonEncode(e)}\n\n').join(), 200);
        }
        final wire = (jsonDecode(req.body)['messages'] as List).last;
        if (anthropic) {
          expect(wire['content'].single['is_error'], isTrue);
          expect(wire['content'].single['content'], contains('argument parse error'));
          return http.Response('data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"recovered"}}\n', 200);
        }
        expect(wire['is_error'], isNull);
        expect(wire['content'], contains('argument parse error'));
        return http.Response('data: {"choices":[{"delta":{"content":"recovered"}}]}\n', 200);
      });
      final LLMModel model = anthropic
          ? AnthropicProvider(id: 'a', label: 'A', httpClient: client)
          : OpenAICompatProvider(id: 'o', label: 'O', httpClient: client);
      final result = await runAgentLoop(
        llm: model, messages: [for (final m in msgs) {...m}],
        gateway: gateway, role: AgentRole.body,
        context: ToolContext(db: db, sessionId: 'tool-args'),
      );
      expect(calls, 2);
      expect(result.rounds.first.toolResults.single.isError, isTrue);
      expect(result.content, 'recovered');
    }
  });

  test('HTTPS 与明确的本机回环通过地址校验', () async {
    for (final host in ['localhost', '127.0.0.1', '[::1]', '10.0.2.2']) {
      expect(validateProviderBaseUrl('http://$host:9000/v1'), isNull);
    }
    expect(validateProviderBaseUrl('https://provider.example/v1'), isNull);
    for (final url in ['http://provider.example/v1', 'http://localhost.example/v1',
        'https://user:key@provider.example/v1', 'http://192.168.1.10/v1']) {
      expect(validateProviderBaseUrl(url), isNotNull);
      await expectLater(resolveLlm('custom:m', apiKeyOverride: 'k', baseUrlOverride: url),
          throwsFormatException);
    }
  });
}

class _MustNotExecuteTool extends Tool {
  @override
  String get name => 'probe';

  @override
  String get description => 'Detect malformed arguments reaching the gateway';

  @override
  Map<String, dynamic> get parameters => const {'type': 'object'};

  @override
  ToolCapability get capability => ToolCapability.readonly;

  @override
  Future<ToolExecutionResult> execute(Map<String, dynamic> args, ToolContext context) async {
    fail('Malformed tool arguments reached execution');
  }
}