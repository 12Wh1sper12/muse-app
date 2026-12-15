// 多 provider 实现 + 工厂（翻译自 Python app/llm/providers.py）。
//
// - MockProvider：无 key 也能跑通管道
// - OpenAICompatProvider：OpenAI 及兼容端（Ark / 自定义等）
// - AnthropicProvider：Anthropic Messages API
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'llm.dart';
import 'sse.dart';

/// LLM HTTP 层错误（非 2xx 响应 / 流内 error 事件）。
///
/// 让调用方（generation_handler 的 onError）能收到真实失败原因，
/// 而不是静默得到空/截断文本。
class LLMHttpException implements Exception {
  final String message;
  final int? statusCode;

  /// 流式出错前已流出的内容（供调用方保留部分结果，B4）。
  final String partialContent;

  LLMHttpException(String message, {this.statusCode, this.partialContent = ''})
      : message = _sanitizeErrorMessage(message);
  @override
  String toString() => statusCode == null
      ? 'LLM 请求失败: $message'
      : 'LLM 请求失败 (HTTP $statusCode): $message';
}

const _maxErrorBodyBytes = 64 * 1024;
const _errorBodyTimeout = Duration(seconds: 5);

String _sanitizeErrorMessage(String message) {
  final prefix = message.substring(0, math.min(message.length, _maxErrorBodyBytes));
  final redacted = prefix
      .replaceAll(RegExp(r'\bBearer\s+[^\s,;"\x27}]+', caseSensitive: false),
          'Bearer [redacted]')
      .replaceAllMapped(
          RegExp(
              r'((?:api[-_ ]?key|authorization|access[-_ ]?token|password|secret)["\x27]?\s*[:=]\s*)(?:"(?:\\.|[^"\\])*(?:"|$)|\x27[^\x27]*(?:\x27|$)|[^\s,;}]+)',
              caseSensitive: false),
          (match) => '${match[1]}[redacted]')
      .replaceAll(RegExp(r'\bsk-[A-Za-z0-9_-]+'), '[redacted]')
      .replaceAll(RegExp(r'[\x00-\x20\x7f]+'), ' ')
      .trim();
  return redacted.length <= 512 ? redacted : '${redacted.substring(0, 512)}…';
}

Future<Never> _throwHttpResponse(http.StreamedResponse response) async {
  final bytes = <int>[];
  final chunks = StreamIterator(response.stream);
  final elapsed = Stopwatch()..start();
  try {
    while (bytes.length < _maxErrorBodyBytes) {
      final remaining = _errorBodyTimeout - elapsed.elapsed;
      if (remaining <= Duration.zero || !await chunks.moveNext().timeout(remaining)) {
        break;
      }
      bytes.addAll(chunks.current.take(_maxErrorBodyBytes - bytes.length));
    }
  } catch (_) {
    // Preserve the HTTP status and any readable prefix if the error stream fails.
  } finally {
    // A failing transport cancellation must not hide the HTTP status.
    try {
      await chunks.cancel();
    } catch (_) {}
  }
  final body = utf8.decode(bytes, allowMalformed: true);
  throw LLMHttpException(body.isEmpty ? '响应缺少错误摘要' : body,
      statusCode: response.statusCode);
}

/// 流式读取单事件超时（B3）：防止连接挂起/无事件时永久阻塞。
const _streamTimeout = Duration(seconds: 60);

/// 连接期超时默认值（T2-12）：client.send() 到收到响应头的上限。
/// 此前 send() 裸调无超时，连接挂起时永久阻塞（_streamTimeout 只护
/// 已建立连接后的事件流）。provider 构造参数 connectTimeout 可覆盖（测试用）。
const _defaultConnectTimeout = Duration(seconds: 30);

/// 把连接期 TimeoutException 包装为 LLMHttpException（统一错误口径）。
Never _throwConnectTimeout(Duration timeout, TimeoutException e) {
  throw LLMHttpException('连接超时（${timeout.inSeconds}s 未收到响应头）: $e');
}

/// Mock：固定文案逐字符输出（与 Python 版一致）。
class MockProvider extends LLMModel {
  MockProvider({required super.id, required super.label, super.model = ''});

  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams()}) async* {
    final last =
        messages.isNotEmpty ? (messages.last['content']?.toString() ?? '') : '';
    final text = '[mock:$model] 你刚才说：$last\n'
        '这是 muse 的 Mock 模型在流式输出，用来验证整条管道。'
        '后续接入真实 API（OpenAI / Anthropic / 兼容端）即可无缝替换。';
    for (final ch in text.split('')) {
      yield ch;
      await Future<void>.delayed(const Duration(milliseconds: 8));
    }
  }
}

/// OpenAI 及兼容端（base_url 指向 /v1）。
///
/// 阶段 1（2026-08-12）：新增 tools 参数支持（function calling）。
/// - 请求体加 tools 字段（OpenAI 格式）
/// - 响应解析 tool_calls（delta 增量合并）
/// - streamWithResult 收集 toolCalls 和 stopReason
class OpenAICompatProvider extends LLMModel {
  OpenAICompatProvider({
    required super.id,
    required super.label,
    super.model = '',
    super.apiKey = '',
    super.baseUrl = '',
    http.Client? httpClient,
    Duration? connectTimeout,
  })  : _injectedClient = httpClient,
        _connectTimeout = connectTimeout ?? _defaultConnectTimeout;

  /// 可注入的 http.Client（测试用 MockClient）；null 时自建并自管生命周期。
  final http.Client? _injectedClient;

  /// 连接期超时（T2-12），默认 [_defaultConnectTimeout]。
  final Duration _connectTimeout;

  http.Client _clientFor() => _injectedClient ?? http.Client();
  bool get _ownsClient => _injectedClient == null;

  @override
  bool get supportsTools => true;

  Uri get _uri =>
      Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}/chat/completions');

  bool _isOpenCodeGo(Uri uri) =>
      uri.host == 'opencode.ai' && uri.path.startsWith('/inference/go/');

  Map<String, dynamic> _payload(
      List<Map<String, dynamic>> messages, LLMParams params,
      {List<ToolDefinition>? tools, ToolChoiceConfig? toolChoice}) {
    final payload = {
      'model': model,
      'messages': [
        for (final message in messages.map(withoutChatAnchor))
          if (message['role'] == 'tool' && message.containsKey('is_error'))
            {...message}..remove('is_error')
          else
            message,
      ],
      'stream': true,
      'stream_options': {'include_usage': true}, // 让服务端返回 usage（缓存命中统计）
      'temperature': params.temperature,
      'max_tokens': params.maxTokens,
    };
    if (params.topP != 1.0) payload['top_p'] = params.topP;
    if (params.frequencyPenalty != 0.0) {
      payload['frequency_penalty'] = params.frequencyPenalty;
    }
    if (params.presencePenalty != 0.0) {
      payload['presence_penalty'] = params.presencePenalty;
    }
    if (params.stop.isNotEmpty) payload['stop'] = params.stop;
    // 阶段 1：工具调用参数
    if (tools != null && tools.isNotEmpty) {
      payload['tools'] = tools.map((t) => t.toOpenAI()).toList();
      payload['tool_choice'] = (toolChoice ?? ToolChoiceConfig.auto).toOpenAI();
    }
    if (id == 'openai' || _uri.host == 'api.openai.com') return payload;
    // 思维强度：DeepSeek/Ark 用 thinking 参数（budget -1=auto 不传预算）
    final budget = params.reasoningBudgetTokens;
    if (budget != null && budget == 0) {
      // 明确 off：显式关闭思考，避免推理模型按默认思考（B1）
      payload['thinking'] = {'type': 'disabled'};
    } else if (params.bodyMode && budget == null) {
      // 直出正文模式：显式关闭思考（denova InteractiveStory 思路）
      payload['thinking'] = {'type': 'disabled'};
    } else if (budget != null) {
      if (budget < 0) {
        payload['thinking'] = {'type': 'enabled'};
      } else if (budget > 0) {
        payload['thinking'] = {
          'type': 'enabled',
          'budget_tokens': budget,
        };
      }
    }
    return payload;
  }

  Stream<Map<String, dynamic>> _streamEvents(
      List<Map<String, dynamic>> messages, LLMParams params,
      {List<ToolDefinition>? tools,
      ToolChoiceConfig? toolChoice,
      CancelToken? cancelToken}) async* {
    final client = _clientFor();
    // T2-12 真取消：自有 client 时取消即断连（连接挂起/流挂起都能立刻中断）；
    // 注入 client（测试）不动，保持事件边界软取消。
    void closeOnCancel() {
      if (_ownsClient) client.close();
    }

    cancelToken?.addListener(closeOnCancel);
    try {
      final uri = _uri;
      final headers = <String, String>{
        'Authorization': 'Bearer $apiKey',
        'Content-Type': 'application/json',
      };
      if (_isOpenCodeGo(uri) && params.opencodeSession != null) {
        headers['User-Agent'] = 'muse-worldbook/1.0';
        headers['x-opencode-session'] = params.opencodeSession!;
      }
      final request = http.Request('POST', uri)
        ..headers.addAll(headers)
        ..body = jsonEncode(
            _payload(messages, params, tools: tools, toolChoice: toolChoice));
      http.StreamedResponse response;
      try {
        response = await client.send(request).timeout(_connectTimeout);
      } on TimeoutException catch (e) {
        _throwConnectTimeout(_connectTimeout, e);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await _throwHttpResponse(response);
      }
      var terminalSeen = false;
      await for (final event
          in parseSse(response.stream.timeout(_streamTimeout), allowUnframedJson: true)) {
        if (event.isDone) {
          terminalSeen = true;
          break;
        }
        final obj = event.json;
        if (obj == null) continue;
        final err = obj['error'];
        if (err != null) throw LLMHttpException(err.toString());
        final reason = openaiFinishReason(obj);
        if (reason != null && reason.isNotEmpty) terminalSeen = true;
        yield obj;
      }
      if (params.requireStreamTerminal &&
          !terminalSeen &&
          !(cancelToken?.isCancelled ?? false)) {
        throw LLMHttpException('stream ended without a terminal marker');
      }
    } finally {
      cancelToken?.removeListener(closeOnCancel);
      if (_ownsClient) client.close();
    }
  }

  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams()}) async* {
    yield* stream(messages, params: params);
  }

  @override
  Stream<String> stream(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
    List<ToolDefinition>? tools,
    ToolChoiceConfig? toolChoice,
  }) async* {
    // 工具调用时不剥离 think（agent loop 自己处理；附录-7：此前 stripper
    // 为 null 时退化成单 chunk 剥、跨 chunk 漏，现显式不剥）
    final stripper = tools == null ? ThinkStripper() : null;
    await for (final obj in _streamEvents(messages, params,
        tools: tools, toolChoice: toolChoice)) {
      final delta =
          openaiDelta(obj, stripper: stripper, stripThink: tools == null);
      if (delta.isNotEmpty) yield delta;
    }
    final tail = stripper?.flush() ?? '';
    if (tail.isNotEmpty) yield tail;
  }

  @override
  Future<StreamResult> streamWithResult(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
    void Function(String token)? onToken,
    List<ToolDefinition>? tools,
    ToolChoiceConfig? toolChoice,
    CancelToken? cancelToken,
  }) async {
    final parts = <String>[];
    String? finishReason;
    var usage = Usage.empty;
    // 工具调用增量合并：tool_calls 在 delta 里分片到达，按 index 合并
    final toolCallAccumulator = <int, _OpenAIToolCallAccum>{};
    final stripper = tools == null ? ThinkStripper() : null;
    try {
      await for (final obj in _streamEvents(messages, params,
          tools: tools, toolChoice: toolChoice, cancelToken: cancelToken)) {
        // 取消（停止按钮）：中断事件循环。break 会级联取消 _streamEvents
        // 订阅 → finally 关闭 HTTP 连接，已流出部分照常返回。
        if (cancelToken != null && cancelToken.isCancelled) {
          finishReason = 'cancel';
          break;
        }
        // 附录-7：工具模式（stripper==null）显式不剥 think
        final delta =
            openaiDelta(obj, stripper: stripper, stripThink: tools == null);
        if (delta.isNotEmpty) {
          parts.add(delta);
          onToken?.call(delta);
        }
        // 收集工具调用增量
        _collectOpenAIToolCalls(obj, toolCallAccumulator);
        final fr = openaiFinishReason(obj);
        if (fr != null) finishReason = fr;
        final u = openaiUsage(obj);
        if (!u.isEmpty) usage = u;
      }
    } on LLMHttpException catch (e) {
      // 出错但已流出部分内容：上抛时带上已生成部分（B4），调用方可决定保留
      throw LLMHttpException(e.message,
          statusCode: e.statusCode, partialContent: parts.join());
    } catch (_) {
      // T2-12 真取消：cancel 关闭底层连接导致 send/流抛错——按取消处理，
      // 已流出部分照常返回；非取消的异常原样上抛。
      if (cancelToken == null || !cancelToken.isCancelled) rethrow;
      finishReason = 'cancel';
    }
    if (!(cancelToken?.isCancelled ?? false)) {
      final tail = stripper?.flush() ?? '';
      if (tail.isNotEmpty) {
        parts.add(tail);
        onToken?.call(tail);
      }
    }
    if (cancelToken?.isCancelled ?? false) finishReason = 'cancel';
    final toolCalls =
        toolCallAccumulator.values.map((a) => a.toToolCall()).toList();
    return StreamResult(
      content: parts.join(),
      finishReason: finishReason ?? 'stop',
      finishReasonReported: finishReason?.isNotEmpty == true,
      usage: usage,
      toolCalls: toolCalls,
      stopReason: parseOpenAIStopReason(finishReason ?? 'stop'),
    );
  }

  /// GET {baseUrl}/models 拉取模型列表（OpenAI 兼容，含 Ark）。
  @override
  Future<List<String>> listModels() async {
    if (apiKey.isEmpty) return [];
    final client = _clientFor();
    try {
      final uri = Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}/models');
      final res = await client.get(uri, headers: {
        'Authorization': 'Bearer $apiKey',
        'Content-Type': 'application/json',
      }).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return [];
      final obj = jsonDecode(res.body);
      // `data` is dynamic here; an untyped `map` callback is dispatched
      // dynamically and its inferred `(dynamic) => dynamic` signature does not
      // satisfy `where`'s `(dynamic) => bool`, which threw and was swallowed as
      // an empty model list.
      final data = (obj is Map && obj['data'] is List) ? obj['data'] as List : null;
      if (data == null) return [];
      return data
          .map<String>((e) => (e is Map ? e['id'] : null)?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    } finally {
      if (_ownsClient) client.close();
    }
  }
}

/// Anthropic Messages API。
///
/// 阶段 1（2026-08-12）：新增 tools 参数支持（function calling）。
/// - 请求体加 tools 字段（Anthropic input_schema 格式）
/// - 响应解析 tool_use content block
/// - 工具结果回灌用 tool_result content block
class AnthropicProvider extends LLMModel {
  AnthropicProvider({
    required super.id,
    required super.label,
    super.model = '',
    super.apiKey = '',
    super.baseUrl = '',
    http.Client? httpClient,
    Duration? connectTimeout,
  })  : _injectedClient = httpClient,
        _connectTimeout = connectTimeout ?? _defaultConnectTimeout;

  /// 可注入的 http.Client（测试用 MockClient）；null 时自建并自管生命周期。
  final http.Client? _injectedClient;

  /// 连接期超时（T2-12），默认 [_defaultConnectTimeout]。
  final Duration _connectTimeout;

  http.Client _clientFor() => _injectedClient ?? http.Client();
  bool get _ownsClient => _injectedClient == null;

  @override
  bool get supportsTools => true;

  Uri get _uri =>
      Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}/v1/messages');

  /// Anthropic thinking 配置：未设置/off(0) → 不启用；auto(-1) → 默认预算；>0 → 指定预算。
  ///
  /// Anthropic Messages API 在 `type: enabled` 时**必须**提供 `budget_tokens`，
  /// 否则返回 400。故 off/未设置一律省略 thinking 字段（等效不启用）。
  Map<String, dynamic>? _thinkingPayload(int? budget) {
    if (budget == null || budget == 0) return null;
    final tokens = budget < 0 ? 2048 : math.max(1024, budget);
    return {'type': 'enabled', 'budget_tokens': tokens};
  }

  /// 构造请求 payload（含可选 tools）。
  Map<String, dynamic> _payload(
      List<Map<String, dynamic>> messages, LLMParams params,
      {List<ToolDefinition>? tools, ToolChoiceConfig? toolChoice}) {
    // Anthropic 的 system 独立字段，其余是 conversation。
    // 后置指令、作者注、角色注释、按深度插入的世界书条目（带 chatAnchoredKey）
    // 要贴着最近的对话，
    // 合进最前面的 system 就失去了位置，所以按用户身份就地发送。
    bool anchored(Map<String, dynamic> m) =>
        m['role'] == 'system' && m[chatAnchoredKey] == true;
    final system = messages
        .where((m) => m['role'] == 'system' && !anchored(m))
        .map((m) => m['content'].toString())
        .join('\n');
    // T3-16（P0）：OpenAI 规范消息 → Anthropic 格式转换（此前原样直传，
    // 工具回路第二轮必 400）
    final conv = _toAnthropicMessages([
      for (final m in messages)
        if (anchored(m))
          {'role': 'user', 'content': m['content']}
        else if (m['role'] != 'system')
          withoutChatAnchor(m),
    ]);
    final thinking = _thinkingPayload(params.reasoningBudgetTokens);
    final budgetTokens = thinking?['budget_tokens'] as int?;
    final maxTokens = budgetTokens == null
        ? params.maxTokens
        : (params.maxTokens > budgetTokens
            ? params.maxTokens
            : budgetTokens + math.max(1, params.maxTokens));
    final payload = {
      'model': model,
      'max_tokens': maxTokens,
      'system': system,
      'messages': conv,
      'stream': true,
      if (thinking != null) 'thinking': thinking,
      if (thinking == null) 'temperature': params.temperature,
      if (thinking == null && params.topP != 1.0) 'top_p': params.topP,
      if (params.stop.isNotEmpty) 'stop_sequences': params.stop,
    };
    if (tools != null && tools.isNotEmpty) {
      payload['tools'] = tools.map((t) => t.toAnthropic()).toList();
      payload['tool_choice'] =
          (toolChoice ?? ToolChoiceConfig.auto).toAnthropic();
    }
    return payload;
  }

  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams()}) async* {
    final client = _clientFor();
    try {
      final payload = _payload(messages, params);
      final request = http.Request('POST', _uri)
        ..headers.addAll({
          'x-api-key': apiKey,
          'anthropic-version': '2023-06-01',
          'content-type': 'application/json',
        })
        ..body = jsonEncode(payload);
      http.StreamedResponse response;
      try {
        response = await client.send(request).timeout(_connectTimeout);
      } on TimeoutException catch (e) {
        _throwConnectTimeout(_connectTimeout, e);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await _throwHttpResponse(response);
      }
      await for (final event
          in parseSse(response.stream.timeout(_streamTimeout), allowUnframedJson: true)) {
        final obj = event.json;
        if (obj == null) continue;
        if (obj['type'] == 'error') throw LLMHttpException(obj.toString());
        final delta = anthropicDelta(obj);
        if (delta.isNotEmpty) yield delta;
      }
    } finally {
      if (_ownsClient) client.close();
    }
  }

  @override
  Stream<String> stream(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
    List<ToolDefinition>? tools,
    ToolChoiceConfig? toolChoice,
  }) async* {
    final client = _clientFor();
    try {
      final payload =
          _payload(messages, params, tools: tools, toolChoice: toolChoice);
      final request = http.Request('POST', _uri)
        ..headers.addAll({
          'x-api-key': apiKey,
          'anthropic-version': '2023-06-01',
          'content-type': 'application/json',
        })
        ..body = jsonEncode(payload);
      http.StreamedResponse response;
      try {
        response = await client.send(request).timeout(_connectTimeout);
      } on TimeoutException catch (e) {
        _throwConnectTimeout(_connectTimeout, e);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await _throwHttpResponse(response);
      }
      await for (final event
          in parseSse(response.stream.timeout(_streamTimeout), allowUnframedJson: true)) {
        final obj = event.json;
        if (obj == null) continue;
        if (obj['type'] == 'error') throw LLMHttpException(obj.toString());
        final delta = anthropicDelta(obj);
        if (delta.isNotEmpty) yield delta;
      }
    } finally {
      if (_ownsClient) client.close();
    }
  }

  @override
  Future<StreamResult> streamWithResult(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
    void Function(String token)? onToken,
    List<ToolDefinition>? tools,
    ToolChoiceConfig? toolChoice,
    CancelToken? cancelToken,
  }) async {
    final parts = <String>[];
    var finishReason = 'stop';
    var usage = Usage.empty;
    // Anthropic tool_use 增量合并：按 content_block index 累加
    String? rawStopReason;
    var terminalSeen = false;
    final toolCallAccumulator = <int, _AnthropicToolCallAccum>{};
    final client = _clientFor();
    // T2-12 真取消：自有 client 时取消即断连；注入 client（测试）不动。
    void closeOnCancel() {
      if (_ownsClient) client.close();
    }

    cancelToken?.addListener(closeOnCancel);
    try {
      final payload =
          _payload(messages, params, tools: tools, toolChoice: toolChoice);
      final request = http.Request('POST', _uri)
        ..headers.addAll({
          'x-api-key': apiKey,
          'anthropic-version': '2023-06-01',
          'content-type': 'application/json',
        })
        ..body = jsonEncode(payload);
      http.StreamedResponse response;
      try {
        response = await client.send(request).timeout(_connectTimeout);
      } on TimeoutException catch (e) {
        _throwConnectTimeout(_connectTimeout, e);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await _throwHttpResponse(response);
      }
      try {
        await for (final event
            in parseSse(response.stream.timeout(_streamTimeout), allowUnframedJson: true)) {
          final obj = event.json;
          if (obj == null) continue;
          if (obj['type'] == 'error') throw LLMHttpException(obj.toString());
          // 取消（停止按钮）：中断事件循环并关闭连接，已流出部分照常返回
          if (cancelToken != null && cancelToken.isCancelled) {
            finishReason = 'cancel';
            break;
          }
          final delta = anthropicDelta(obj);
          if (delta.isNotEmpty) {
            parts.add(delta);
            onToken?.call(delta);
          }
          // 收集工具调用增量
          _collectAnthropicToolCalls(obj, toolCallAccumulator);
          // usage 回填（T1-8）：message_start 给全量，message_delta 只更新
          // output_tokens（completion），非零字段合并保留已有 prompt/cached。
          final u = anthropicUsage(obj);
          if (u != null) {
            usage = Usage(
              promptTokens:
                  u.promptTokens > 0 ? u.promptTokens : usage.promptTokens,
              cachedTokens:
                  u.cachedTokens > 0 ? u.cachedTokens : usage.cachedTokens,
              completionTokens: u.completionTokens > 0
                  ? u.completionTokens
                  : usage.completionTokens,
            );
          }
          if (obj['type'] == 'message_delta') {
            finishReason = anthropicFinishReason(obj);
            final delta = obj['delta'];
            if (delta is Map && delta['stop_reason'] is String) {
              rawStopReason = delta['stop_reason'] as String;
            }
          }
          if (obj['type'] == 'message_stop') {
            terminalSeen = true;
            break;
          }
        }
        if (cancelToken?.isCancelled ?? false) finishReason = 'cancel';
        if (params.requireStreamTerminal &&
            finishReason != 'cancel' &&
            (!terminalSeen || rawStopReason == null)) {
          throw LLMHttpException(
              'stream ended without an Anthropic terminal marker');
        }
      } on LLMHttpException catch (e) {
        // 出错但已流出部分内容：上抛时带上已生成部分（B4），调用方可决定保留
        throw LLMHttpException(e.message,
            statusCode: e.statusCode, partialContent: parts.join());
      }
    } catch (_) {
      // T2-12 真取消：cancel 关闭底层连接导致 send/流抛错——按取消处理，
      // 已流出部分照常返回；非取消的异常原样上抛。
      if (cancelToken == null || !cancelToken.isCancelled) rethrow;
      finishReason = 'cancel';
    } finally {
      cancelToken?.removeListener(closeOnCancel);
      if (_ownsClient) client.close();
    }
    if (cancelToken?.isCancelled ?? false) finishReason = 'cancel';
    final toolCalls =
        toolCallAccumulator.values.map((a) => a.toToolCall()).toList();
    return StreamResult(
      content: parts.join(),
      finishReason: finishReason,
      finishReasonReported: rawStopReason?.isNotEmpty == true,
      usage: usage,
      toolCalls: toolCalls,
      // finishReason keeps the legacy normalized string; stopReason must use
      // Anthropic's original reason, not reparse the normalized 'stop'.
      stopReason: finishReason == 'cancel'
          ? StopReason.cancel
          : parseAnthropicStopReason(rawStopReason),
    );
  }

  /// GET {baseUrl}/v1/models 拉取模型列表。
  @override
  Future<List<String>> listModels() async {
    if (apiKey.isEmpty) return [];
    final client = _clientFor();
    try {
      final uri =
          Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}/v1/models');
      final res = await client.get(uri, headers: {
        'x-api-key': apiKey,
        'anthropic-version': '2023-06-01',
        'content-type': 'application/json',
      }).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return [];
      final obj = jsonDecode(res.body);
      // `data` is dynamic here; an untyped `map` callback is dispatched
      // dynamically and its inferred `(dynamic) => dynamic` signature does not
      // satisfy `where`'s `(dynamic) => bool`, which threw and was swallowed as
      // an empty model list.
      final data = (obj is Map && obj['data'] is List) ? obj['data'] as List : null;
      if (data == null) return [];
      return data
          .map<String>((e) => (e is Map ? e['id'] : null)?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    } finally {
      if (_ownsClient) client.close();
    }
  }
}

/// Validates stored and user-entered endpoints before sending credentials.
String? validateProviderBaseUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      uri.hasQuery ||
      uri.hasFragment) {
    return '请填写不含凭据、查询参数或片段的 HTTP(S) 地址';
  }
  if (uri.scheme == 'http' &&
      !const {'localhost', '127.0.0.1', '::1', '10.0.2.2'}.contains(uri.host)) {
    return '远程模型服务必须使用 HTTPS。';
  }
  return null;
}

/// 工厂：provider:model → LLMModel 实例。
LLMModel getModel(
  String provider,
  String model, {
  String apiKey = '',
  String baseUrl = '',
}) {
  switch (provider) {
    case 'mock':
      return MockProvider(id: provider, label: 'Mock', model: model);
    case 'anthropic':
      return AnthropicProvider(
          id: provider,
          label: 'Anthropic',
          model: model,
          apiKey: apiKey,
          baseUrl: baseUrl);
    default:
      // openai / 以及任意 OpenAI 兼容的自定义 provider（含 ark，本质同属 OpenAI 兼容）
      return OpenAICompatProvider(
          id: provider,
          label: provider == 'openai' ? 'OpenAI' : provider,
          model: model,
          apiKey: apiKey,
          baseUrl: baseUrl);
  }
}

// ── T3-16（P0）：OpenAI 规范消息 → Anthropic Messages API 格式转换 ──

/// agent loop 内部统一用 OpenAI 线格式（assistant.tool_calls / role:tool），
/// Anthropic API 只认 tool_use / tool_result content block——此前 conv 原样
/// 直传，开启导演 Agent / 审查 Agent 时第二轮工具调用必被 400 拒绝。
/// 本函数是唯一转换点（loop 保持 provider 无关）：
/// - assistant + tool_calls → content: [text?, tool_use...]
/// - 连续 role:tool 消息 → 合并打包为一条 user 消息（content: [tool_result...]）
/// - assistant content:null → ''（Anthropic 不接受 null content）
List<Map<String, dynamic>> _toAnthropicMessages(
    List<Map<String, dynamic>> messages) {
  final out = <Map<String, dynamic>>[];
  var pendingToolResults = <Map<String, dynamic>>[];

  void flushToolResults() {
    if (pendingToolResults.isEmpty) return;
    out.add({'role': 'user', 'content': pendingToolResults});
    pendingToolResults = [];
  }

  for (final m in messages) {
    final role = m['role'];
    // OpenAI role:tool → tool_result block，打包进下一条 user 消息
    if (role == 'tool') {
      pendingToolResults.add(ToolResult(
        toolCallId: m['tool_call_id']?.toString() ?? '',
        content: m['content']?.toString() ?? '',
        isError: m['is_error'] == true,
      ).toAnthropicMessage());
      continue;
    }
    flushToolResults();
    // assistant + tool_calls → content blocks（text + tool_use）
    if (role == 'assistant' && m['tool_calls'] is List) {
      final blocks = <Map<String, dynamic>>[];
      final content = m['content'];
      if (content is String && content.isNotEmpty) {
        blocks.add({'type': 'text', 'text': content});
      }
      for (final tc in m['tool_calls'] as List) {
        if (tc is! Map<String, dynamic>) continue;
        blocks.add(ToolCall.fromOpenAI(tc).toAnthropicMessage());
      }
      out.add({'role': 'assistant', 'content': blocks});
      continue;
    }
    // Anthropic 不接受 null content
    if (role == 'assistant' && m['content'] == null) {
      out.add({'role': 'assistant', 'content': ''});
      continue;
    }
    out.add(m);
  }
  flushToolResults();
  return out;
}

// ── 阶段 1：OpenAI 工具调用增量合并工具 ──

/// OpenAI 流式 tool_calls 增量累加器。
///
/// OpenAI 的 tool_calls 在流式响应里按 index 分片到达：
/// - 第 1 个 chunk：`{"index":0, "id":"call_xxx", "function":{"name":"grep"}}`
/// - 后续 chunk：`{"index":0, "function":{"arguments":"{\"pattern\""}}`
/// - 后续 chunk：`{"index":0, "function":{"arguments":":\"——\"}"}}`
///
/// 需要按 index 累加 id/name/arguments，最终合并成完整 ToolCall。
class _OpenAIToolCallAccum {
  String id = '';
  String name = '';
  final StringBuffer arguments = StringBuffer();

  bool invalidArguments = false;

  ToolCall toToolCall() => ToolCall.fromArgumentJson(
      id: id, name: name, input: invalidArguments ? null : arguments.toString());
}

/// 从 OpenAI 流式 chunk 收集 tool_calls 增量到累加器。
void _collectOpenAIToolCalls(
    Map<String, dynamic> obj, Map<int, _OpenAIToolCallAccum> accumulator) {
  final choices = obj['choices'];
  if (choices is! List || choices.isEmpty) return;
  final delta = (choices[0] as Map)['delta'];
  if (delta is! Map) return;
  final toolCalls = delta['tool_calls'];
  if (toolCalls is! List) return;
  for (final tc in toolCalls) {
    if (tc is! Map) continue;
    final index = (tc['index'] as num?)?.toInt() ?? 0;
    final accum = accumulator.putIfAbsent(index, () => _OpenAIToolCallAccum());
    final id = tc['id'] as String?;
    if (id != null && id.isNotEmpty) accum.id = id;
    final function = tc['function'];
    if (function is Map) {
      final name = function['name'] as String?;
      if (name != null && name.isNotEmpty) accum.name = name;
      final args = function['arguments'];
      if (args is String) {
        accum.arguments.write(args);
      } else if (args != null) {
        accum.invalidArguments = true;
      }
    }
  }
}

/// Anthropic 流式 tool_use 增量累加器。
///
/// Anthropic 的 tool_use 在流式响应里通过多个事件类型分片到达：
/// - `content_block_start`: `{"index":0, "content_block":{"type":"tool_use","id":"xxx","name":"grep"}}`
/// - `content_block_delta`: `{"index":0, "delta":{"type":"input_json_delta","partial_json":"..."}}`
/// - `content_block_stop`: `{"index":0}`
class _AnthropicToolCallAccum {
  String id = '';
  String name = '';
  final StringBuffer partialJson = StringBuffer();

  Object? initialInput;
  bool hasPartialJson = false;
  bool invalidArguments = false;

  ToolCall toToolCall() {
    if (hasPartialJson || invalidArguments) {
      return ToolCall.fromArgumentJson(
          id: id, name: name, input: invalidArguments ? null : partialJson.toString());
    }
    return ToolCall.fromAnthropic({'id': id, 'name': name, 'input': initialInput});
  }
}

/// 从 Anthropic 流式事件收集 tool_use 增量到累加器。
void _collectAnthropicToolCalls(
    Map<String, dynamic> obj, Map<int, _AnthropicToolCallAccum> accumulator) {
  final type = obj['type'];
  if (type == 'content_block_start') {
    final index = (obj['index'] as num?)?.toInt() ?? 0;
    final block = obj['content_block'];
    if (block is! Map) return;
    if (block['type'] != 'tool_use') return;
    final accum =
        accumulator.putIfAbsent(index, () => _AnthropicToolCallAccum());
    accum.id = (block['id'] as String?) ?? '';
    accum.name = (block['name'] as String?) ?? '';
    accum.initialInput = block['input'];
  } else if (type == 'content_block_delta') {
    final index = (obj['index'] as num?)?.toInt() ?? 0;
    final delta = obj['delta'];
    if (delta is! Map) return;
    if (delta['type'] != 'input_json_delta') return;
    final accum = accumulator[index];
    if (accum == null) return;
    final partial = delta['partial_json'];
    if (partial is String) {
      accum.hasPartialJson = true;
      accum.partialJson.write(partial);
    } else {
      accum.invalidArguments = true;
    }
  }
}
