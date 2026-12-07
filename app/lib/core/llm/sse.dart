// SSE（Server-Sent Events）流式解析。
//
// 把 HTTP 响应字节流解析为「SSE 事件」（data 行内容），再由各 provider
// 解释事件的 JSON 结构。从 Python 版 httpx.aiter_lines 的 data: 解析抽出，
// 独立成纯函数以便单测。
library;

import 'dart:convert';

import 'llm.dart';

/// 一个 SSE 事件：由一条或多条 data: 行组成，已合并内容。
class SseEvent {
  final String data;
  const SseEvent(this.data);

  bool get isDone => data == '[DONE]';

  /// 解析为 JSON（无效时返回 null，与 Python 的 try/except continue 一致）。
  Map<String, dynamic>? get json {
    try {
      final decoded = jsonDecode(data);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}

/// 按空行合并 data 字段，兼容 EOF 和旧 Provider 的逐行 JSON 流。
Stream<SseEvent> parseSse(Stream<List<int>> bytes,
    {bool allowUnframedJson = false}) async* {
  final fields = <String>[];
  var first = true;
  await for (var line in bytes
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())) {
    if (first && line.startsWith('\uFEFF')) line = line.substring(1);
    first = false;
    if (line.isEmpty) {
      if (fields.isNotEmpty) yield SseEvent(fields.join('\n'));
      fields.clear();
      continue;
    }
    if (line != 'data' && !line.startsWith('data:')) continue;
    var value = line == 'data' ? '' : line.substring(5);
    if (value.startsWith(' ')) value = value.substring(1);
    if (allowUnframedJson && fields.isEmpty) {
      final event = SseEvent(value);
      if (event.isDone || event.json != null) {
        yield event;
        continue;
      }
    }
    fields.add(value);
  }
  if (fields.isNotEmpty) yield SseEvent(fields.join('\n'));
}

/// 解析 OpenAI 兼容响应的 data 行，返回增量内容（无内容返回空串）。
///
/// 对齐 Python OpenAICompatProvider：
///   delta = obj["choices"][0]["delta"]["content"]
///
/// think 标签处理（附录-7 语义统一）：
/// - [stripper] 非空：跨 chunk 剥离（普通流式路径）
/// - [stripper] 为空且 [stripThink] 为 true：单 chunk 剥离（默认，向后兼容）
/// - [stripThink] 为 false：原样返回（工具调用路径——注释意图是
///   「agent loop 自己处理」，此前退化成单 chunk 剥、跨 chunk 漏的半吊子）
String openaiDelta(Map<String, dynamic> obj,
    {ThinkStripper? stripper, bool stripThink = true}) {
  final choices = obj['choices'];
  if (choices is! List || choices.isEmpty) return '';
  final delta = (choices[0] as Map)['delta'];
  if (delta is! Map) return '';
  final content = (delta['content'] as String?) ?? '';
  if (content.isEmpty) return '';
  if (!stripThink) return content;
  if (stripper != null) return stripper.add(content);
  return stripThinkTags(content);
}

/// 剥离 <think>…</think> 标签（含未闭合、孤儿 </think>）。
/// denova providercompat/polyfill.go stripThinkTagsSimple 的 Dart 版。
String stripThinkTags(String text) {
  if (text.isEmpty) return text;
  // 配对/未闭合 <think>…</think>（dotAll 让 . 匹配换行）
  final paired = RegExp(r'<think>.*?(?:</think>|$)', dotAll: true);
  var cleaned = text.replaceAll(paired, '');
  // 孤儿 </think>
  cleaned = cleaned.replaceAll('</think>', '');
  return cleaned;
}

/// 解析 OpenAI 兼容响应的 finish_reason（无则 null）。
String? openaiFinishReason(Map<String, dynamic> obj) {
  final choices = obj['choices'];
  if (choices is! List || choices.isEmpty) return null;
  return (choices[0] as Map)['finish_reason'] as String?;
}

/// 解析 OpenAI 兼容响应的 usage（无则返回空 Usage）。
///
/// 格式（DeepSeek/Ark 实测）：
///   usage.prompt_tokens / usage.completion_tokens / usage.total_tokens
///   usage.prompt_tokens_details.cached_tokens（缓存命中 token）
Usage openaiUsage(Map<String, dynamic> obj) {
  final usage = obj['usage'];
  if (usage is! Map) return Usage.empty;
  final prompt = (usage['prompt_tokens'] as num?)?.toInt() ?? 0;
  final completion = (usage['completion_tokens'] as num?)?.toInt() ?? 0;
  final details = usage['prompt_tokens_details'];
  final cached = details is Map
      ? (details['cached_tokens'] as num?)?.toInt() ?? 0
      : 0;
  return Usage(
    promptTokens: prompt,
    cachedTokens: cached,
    completionTokens: completion,
  );
}

/// 解析 Anthropic Messages API 响应，返回增量内容。
///
/// 对齐 Python AnthropicProvider：
///   type == "content_block_delta" → delta.text
String anthropicDelta(Map<String, dynamic> obj) {
  if (obj['type'] != 'content_block_delta') return '';
  final delta = obj['delta'];
  if (delta is! Map) return '';
  return (delta['text'] as String?) ?? '';
}

/// 解析 Anthropic 的 usage（T1-8）。
///
/// Anthropic 流式在两处事件携带 usage：
/// - `message_start`：`message.usage` 全量（input_tokens / output_tokens /
///   cache_read_input_tokens / cache_creation_input_tokens）
/// - `message_delta`：`usage` 只带增量后的 `output_tokens`
///
/// 返回 null 表示该事件无 usage。映射：promptTokens=input_tokens、
/// cachedTokens=cache_read_input_tokens（缓存命中）、completionTokens=output_tokens。
Usage? anthropicUsage(Map<String, dynamic> obj) {
  final type = obj['type'];
  if (type == 'message_start') {
    final message = obj['message'];
    if (message is! Map) return null;
    final usage = message['usage'];
    if (usage is! Map) return null;
    return Usage(
      promptTokens: (usage['input_tokens'] as num?)?.toInt() ?? 0,
      cachedTokens: (usage['cache_read_input_tokens'] as num?)?.toInt() ?? 0,
      completionTokens: (usage['output_tokens'] as num?)?.toInt() ?? 0,
    );
  }
  if (type == 'message_delta') {
    final usage = obj['usage'];
    if (usage is! Map) return null;
    final out = (usage['output_tokens'] as num?)?.toInt();
    if (out == null) return null;
    return Usage(completionTokens: out);
  }
  return null;
}

/// 解析 Anthropic 的 stop_reason（message_delta 事件），映射到 finish_reason。
///
/// Python: max_tokens → "length"，其他 → "stop"。
String anthropicFinishReason(Map<String, dynamic> obj) {
  if (obj['type'] != 'message_delta') return 'stop';
  final delta = obj['delta'];
  if (delta is! Map) return 'stop';
  final reason = delta['stop_reason'] as String?;
  return reason == 'max_tokens' ? 'length' : 'stop';
}

/// 跨分片剥离思考段，只缓冲可能构成标签的短尾缀。
class ThinkStripper {
  static const _open = '<think>';
  static const _close = '</think>';

  bool _inside = false;
  String _prefix = '';

  String add(String chunk) {
    final input = _prefix + chunk;
    _prefix = '';
    final out = StringBuffer();
    var cursor = 0;
    while (cursor < input.length) {
      final tag = input.indexOf('<', cursor);
      if (tag < 0) {
        if (!_inside) out.write(input.substring(cursor));
        break;
      }
      if (!_inside) out.write(input.substring(cursor, tag));
      if (input.startsWith(_close, tag)) {
        _inside = false;
        cursor = tag + _close.length;
      } else if (!_inside && input.startsWith(_open, tag)) {
        _inside = true;
        cursor = tag + _open.length;
      } else {
        final remaining = input.length - tag;
        if (remaining < _close.length) {
          final tail = input.substring(tag);
          if (_close.startsWith(tail) || (!_inside && _open.startsWith(tail))) {
            _prefix = tail;
            break;
          }
        }
        if (!_inside) out.write('<');
        cursor = tag + 1;
      }
    }
    return out.toString();
  }

  String flush() {
    final tail = _inside ? '' : _prefix;
    _prefix = '';
    _inside = false;
    return tail;
  }
}
