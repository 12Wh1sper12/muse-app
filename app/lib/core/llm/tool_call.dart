// LLM 工具调用（function calling）数据类。
//
// 阶段 1 地基：统一 OpenAI 和 Anthropic 两种 provider 的工具调用格式。
// 后续阶段（agent loop / 导演拆分 / reviewer 工具循环）都依赖此抽象。
//
// 设计原则：
// - 向后兼容：LLMModel.stream/complete 的 tools 参数默认 null，旧调用方零改动
// - provider 无关：ToolCall 是统一格式，providers.dart 负责格式转换
// - 不可变：所有数据类 const 构造，便于测试和并发
library;

import 'dart:convert';

/// 工具定义（传给 LLM 的 schema，描述工具能力）。
///
/// 对齐 OpenAI function calling 和 Anthropic tools 的并集：
/// - OpenAI: `{"type": "function", "function": {"name", "description", "parameters"}}`
/// - Anthropic: `{"name", "description", "input_schema"}`
class ToolDefinition {
  final String name;
  final String description;
  final Map<String, dynamic> parameters; // JSON Schema 格式

  const ToolDefinition({
    required this.name,
    required this.description,
    required this.parameters,
  });

  /// 转为 OpenAI 格式（嵌套在 function 字段下）。
  Map<String, dynamic> toOpenAI() => {
        'type': 'function',
        'function': {
          'name': name,
          'description': description,
          'parameters': parameters,
        },
      };

  /// 转为 Anthropic 格式（input_schema 字段）。
  Map<String, dynamic> toAnthropic() => {
        'name': name,
        'description': description,
        'input_schema': parameters,
      };

  factory ToolDefinition.fromJson(Map<String, dynamic> json) {
    return ToolDefinition(
      name: json['name'] as String? ?? '',
      description: json['description'] as String? ?? '',
      parameters: (json['parameters'] as Map?)?.cast<String, dynamic>() ??
          (json['input_schema'] as Map?)?.cast<String, dynamic>() ??
          const {},
    );
  }
}

/// 工具选择策略（控制 LLM 是否/如何调用工具）。
enum ToolChoice {
  /// LLM 自行决定是否调工具（默认）。
  auto,
  /// 禁止调工具，强制纯文本回复。
  none,
  /// 必须调工具（至少一个）。
  required,
  /// 指定调用某个工具（配合 specificToolName 使用）。
  specific,
}

/// 工具选择配置。
class ToolChoiceConfig {
  final ToolChoice choice;
  final String? specificToolName; // 仅 choice == specific 时有效

  const ToolChoiceConfig({
    this.choice = ToolChoice.auto,
    this.specificToolName,
  });

  /// auto 策略（默认）。
  static const auto = ToolChoiceConfig(choice: ToolChoice.auto);

  /// none 策略（禁用工具调用）。
  static const none = ToolChoiceConfig(choice: ToolChoice.none);

  /// required 策略（必须调工具）。
  static const required = ToolChoiceConfig(choice: ToolChoice.required);

  /// specific 策略（指定工具）。
  static ToolChoiceConfig specific(String name) =>
      ToolChoiceConfig(choice: ToolChoice.specific, specificToolName: name);

  /// 转为 OpenAI tool_choice 字段。
  dynamic toOpenAI() {
    switch (choice) {
      case ToolChoice.auto:
        return 'auto';
      case ToolChoice.none:
        return 'none';
      case ToolChoice.required:
        return 'required';
      case ToolChoice.specific:
        return {
          'type': 'function',
          'function': {'name': specificToolName ?? ''},
        };
    }
  }

  /// 转为 Anthropic tool_choice 字段。
  Map<String, dynamic> toAnthropic() {
    switch (choice) {
      case ToolChoice.auto:
        return {'type': 'auto'};
      case ToolChoice.none:
        // Anthropic 无 none，用 auto 并由调用方不传 tools 实现
        return {'type': 'auto'};
      case ToolChoice.required:
        return {'type': 'any'};
      case ToolChoice.specific:
        return {
          'type': 'tool',
          'name': specificToolName ?? '',
        };
    }
  }
}

/// LLM 发起的工具调用请求。
///
/// 对齐 OpenAI `tool_calls[].function` 和 Anthropic `tool_use` block。
/// 统一格式后，agent loop 无需关心 provider 差异。
class ToolCall {
  /// 工具调用 ID（OpenAI 和 Anthropic 都有，用于结果回灌）。
  final String id;
  /// 工具名。
  final String name;
  /// 工具参数（已解析的 JSON 对象，非字符串）。
  final Map<String, dynamic> arguments;
  final String? argumentError;

  const ToolCall({
    required this.id,
    required this.name,
    required this.arguments,
    this.argumentError,
  });

  factory ToolCall.fromArgumentJson({
    required String id,
    required String name,
    required Object? input,
  }) {
    Object? decoded;
    if (input is String) {
      try {
        decoded = jsonDecode(input);
      } on FormatException {
        // Report the same recoverable tool error for invalid and non-object JSON.
      }
    }
    return ToolCall.fromAnthropic({'id': id, 'name': name, 'input': decoded});
  }

  /// 从 OpenAI tool_calls 数组项解析。
  factory ToolCall.fromOpenAI(Map<String, dynamic> json) {
    final function = json['function'];
    return ToolCall.fromArgumentJson(
      id: (json['id'] as String?) ?? '',
      name: function is Map ? (function['name'] as String?) ?? '' : '',
      input: function is Map ? function['arguments'] : null,
    );
  }

  /// 从 Anthropic tool_use content block 解析。
  factory ToolCall.fromAnthropic(Map<String, dynamic> json) {
    final input = json['input'];
    return ToolCall(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      arguments: input is Map<String, dynamic> ? input : const {},
      argumentError: input is Map<String, dynamic>
          ? null
          : 'Tool argument parse error: expected a valid JSON object.',
    );
  }

  /// 转为 OpenAI assistant message 的 tool_calls 项。
  Map<String, dynamic> toOpenAIMessage() => {
        'id': id,
        'type': 'function',
        'function': {
          'name': name,
          'arguments': jsonEncode(arguments),
        },
      };

  /// 转为 Anthropic assistant message 的 tool_use content block。
  Map<String, dynamic> toAnthropicMessage() => {
        'type': 'tool_use',
        'id': id,
        'name': name,
        'input': arguments,
      };

  @override
  String toString() => 'ToolCall($name, $arguments)';
}

/// 工具执行结果（回灌给 LLM）。
///
/// 对齐 OpenAI `role: tool` message 和 Anthropic `tool_result` content block。
class ToolResult {
  final String toolCallId;
  final String content; // 结果文本（错误时也用文本描述）
  final bool isError; // 是否为执行错误

  const ToolResult({
    required this.toolCallId,
    required this.content,
    this.isError = false,
  });

  /// 转为 OpenAI tool message（回灌到 messages 数组）。
  Map<String, dynamic> toOpenAIMessage() => {
        'role': 'tool',
        'tool_call_id': toolCallId,
        'content': content,
      };

  /// 转为 Anthropic tool_result content block（嵌入 user message）。
  Map<String, dynamic> toAnthropicMessage() => {
        'type': 'tool_result',
        'tool_use_id': toolCallId,
        'content': content,
        if (isError) 'is_error': true,
      };
}

/// LLM 停止原因（统一 OpenAI finish_reason 和 Anthropic stop_reason）。
enum StopReason {
  /// 正常结束（LLM 主动停止）。
  stop,
  /// 达到 max_tokens。
  length,
  /// LLM 发起工具调用（需要执行工具后继续）。
  toolUse,
  /// 内容过滤。
  contentFilter,
  /// 用户取消（glm53 T1-7：停止按钮 CancelToken；此前三处取值不一致）。
  cancel,
  /// 未知原因。
  unknown,
}

/// 把 OpenAI finish_reason 映射到 StopReason。
StopReason parseOpenAIStopReason(String? reason) {
  switch (reason) {
    case 'stop':
      return StopReason.stop;
    case 'length':
      return StopReason.length;
    case 'tool_calls':
      return StopReason.toolUse;
    case 'content_filter':
      return StopReason.contentFilter;
    case 'cancel':
      return StopReason.cancel;
    default:
      return StopReason.unknown;
  }
}

/// 把 Anthropic stop_reason 映射到 StopReason。
StopReason parseAnthropicStopReason(String? reason) {
  switch (reason) {
    case 'end_turn':
    case 'stop_sequence':
      return StopReason.stop;
    case 'max_tokens':
      return StopReason.length;
    case 'tool_use':
      return StopReason.toolUse;
    case 'cancel':
      return StopReason.cancel;
    default:
      return StopReason.unknown;
  }
}
