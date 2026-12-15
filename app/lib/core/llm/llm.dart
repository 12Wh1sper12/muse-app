// 统一的 LLM 抽象（翻译自 Python app/llm/base.py）。
//
// 每个 provider 子类实现 stream()，返回 token 增量流。
//
// 阶段 1（2026-08-12）：新增 tools 参数支持（function calling），
// 为后续 agent loop / 导演拆分 / reviewer 工具循环打地基。
// 设计原则：向后兼容——tools 默认 null，旧调用方零改动。
library;

import 'tool_call.dart';

export 'tool_call.dart';

/// Marks a system message that must stay next to the latest chat turns
/// (post-history instructions, Author's Notes, Character's Notes and
/// worldbook entries inserted at a depth).
///
/// Providers whose API keeps only one leading system prompt send these as
/// user messages in place; every provider drops the key from the wire.
const chatAnchoredKey = 'muse_chat_anchored';

/// [message] without the [chatAnchoredKey] marker.
Map<String, dynamic> withoutChatAnchor(Map<String, dynamic> message) =>
    message.containsKey(chatAnchoredKey)
        ? ({...message}..remove(chatAnchoredKey))
        : message;

/// token 用量（OpenAI 兼容响应的 usage 字段）。
class Usage {
  final int promptTokens;
  final int cachedTokens; // prompt_tokens_details.cached_tokens（缓存命中）
  final int completionTokens;
  const Usage({
    this.promptTokens = 0,
    this.cachedTokens = 0,
    this.completionTokens = 0,
  });

  bool get isEmpty =>
      promptTokens == 0 && cachedTokens == 0 && completionTokens == 0;

  static const empty = Usage();
}

/// 完整流收集结果（含 finish_reason + usage + tool_calls）。
///
/// 阶段 1 扩展：新增 [toolCalls] 和 [stopReason] 字段。
/// - [toolCalls]：LLM 发起的工具调用列表（无工具调用时为空）
/// - [stopReason]：统一停止原因（stop/length/toolUse/...），替代字符串 finishReason
class StreamResult {
  final String content;
  final String finishReason; // stop / length / ...（向后兼容）
  // A transport may preserve the legacy 'stop' fallback for missing metadata.
  final bool finishReasonReported;
  final Usage usage;

  /// LLM 发起的工具调用列表（阶段 1 新增）。
  final List<ToolCall> toolCalls;

  /// 统一停止原因（阶段 1 新增）。
  final StopReason stopReason;

  const StreamResult({
    this.content = '',
    this.finishReason = 'stop',
    this.finishReasonReported = true,
    this.usage = Usage.empty,
    this.toolCalls = const [],
    this.stopReason = StopReason.stop,
  });

  /// 是否有工具调用（agent loop 据此判断是否执行工具后继续）。
  bool get hasToolCalls => toolCalls.isNotEmpty;
}

/// 生成取消令牌（UI 停止按钮）。
///
/// 调用方开始生成时创建、停止时调用 [cancel]；流式消费循环在每个 token
/// 边界检查 [isCancelled]，取消时中断消费——级联取消底层 SSE 订阅、
/// 关闭 HTTP 连接，已流出的部分内容照常返回（finishReason='cancel'）。
///
/// T2-12 真取消：新增 listener 机制。provider 在发起请求前注册
/// [addListener]，取消时立刻关闭底层 http.Client——连接挂起/流挂起
/// （长时间无事件，事件循环内的软标志检测点够不到）也能立即中断。
class CancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final l in List.of(_listeners)) {
      l();
    }
  }

  /// 注册取消回调（provider 用来挂接底层连接关闭）。
  /// 已取消时立即触发。
  void addListener(void Function() listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  /// 移除取消回调（请求结束后调用，避免泄漏）。
  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }
}

/// 采样参数（对应 Python Preset.as_params()）。
class LLMParams {
  final double temperature;
  final double topP;
  final int maxTokens;
  final double frequencyPenalty;
  final double presencePenalty;
  final List<String> stop;
  final int? reasoningBudgetTokens; // 思维预算（null=不启用思考，-1=auto）
  final bool bodyMode; // 直出正文模式：关闭思考，直接生成正文（denova 思路）
  /// Local gated-writer policy, never serialized into the provider request.
  final bool requireStreamTerminal;

  /// Provider transport session metadata, never serialized into the request body.
  final String? opencodeSession;

  const LLMParams({
    this.temperature = 0.8,
    this.topP = 1.0,
    this.maxTokens = 800,
    this.frequencyPenalty = 0.0,
    this.presencePenalty = 0.0,
    this.stop = const [],
    this.reasoningBudgetTokens,
    this.bodyMode = false,
    this.requireStreamTerminal = false,
    this.opencodeSession,
  });
}

/// LLM 抽象基类。
///
/// 阶段 1 扩展：stream/streamWithResult/complete 新增可选 tools 参数，
/// 支持 function calling。旧调用方不传 tools 时行为不变。
abstract class LLMModel {
  final String id;
  final String label;
  final String model;
  final String apiKey;
  final String baseUrl;

  LLMModel({
    required this.id,
    required this.label,
    this.model = '',
    this.apiKey = '',
    this.baseUrl = '',
  });

  /// 该 provider 是否支持工具调用（function calling）。
  /// 子类按实际能力覆盖。默认 false（保守降级）。
  bool get supportsTools => false;

  /// 流式生成，逐 token 产出增量字符串。
  ///
  /// [tools] 可选：工具定义列表，传入时 LLM 可发起工具调用。
  /// [toolChoice] 可选：工具选择策略，默认 auto。
  /// 不传 tools 时行为与旧版完全一致（向后兼容）。
  Stream<String> stream(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
    List<ToolDefinition>? tools,
    ToolChoiceConfig? toolChoice,
  }) {
    // 默认实现：忽略 tools，走旧逻辑。子类覆盖以支持工具调用。
    return streamLegacy(messages, params: params);
  }

  /// 旧版 stream 签名（无 tools），保留供子类实现和旧调用方使用。
  /// 子类应实现此方法而非 stream（除非要支持工具调用）。
  Stream<String> streamLegacy(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
  });

  /// 收集完整流并返回 StreamResult（含 finish_reason + usage + tool_calls）。
  ///
  /// [onToken] 可选回调：每个 token 产出时调用（用于 UI 逐 token 渲染）。
  /// [tools] 可选：工具定义列表，传入时 LLM 可发起工具调用。
  /// [toolChoice] 可选：工具选择策略。
  /// [cancelToken] 可选：取消令牌（停止按钮）。取消时中断消费并返回已
  /// 流出的部分内容，finishReason='cancel'（Mock 及未覆盖 streamWithResult
  /// 的 provider 走本实现）。
  Future<StreamResult> streamWithResult(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
    void Function(String token)? onToken,
    List<ToolDefinition>? tools,
    ToolChoiceConfig? toolChoice,
    CancelToken? cancelToken,
  }) async {
    final parts = <String>[];
    await for (final tok in stream(messages,
        params: params, tools: tools, toolChoice: toolChoice)) {
      if (cancelToken != null && cancelToken.isCancelled) {
        return StreamResult(
            content: parts.join(),
            finishReason: 'cancel',
            stopReason: StopReason.cancel);
      }
      parts.add(tok);
      onToken?.call(tok);
    }
    return StreamResult(content: parts.join());
  }

  /// 非流式生成（收集全部 token）。
  ///
  /// [tools] 可选：工具定义列表。
  Future<String> complete(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
    List<ToolDefinition>? tools,
    ToolChoiceConfig? toolChoice,
    CancelToken? cancelToken,
  }) async {
    final result = await streamWithResult(messages,
        params: params, tools: tools, toolChoice: toolChoice, cancelToken: cancelToken);
    return result.content;
  }

  /// 从 provider API 实时拉取可用模型 id 列表（kelivo listModels）。
  /// 不支持/未配置返回空列表，由调用方回落注册表清单。
  Future<List<String>> listModels() async => [];
}
