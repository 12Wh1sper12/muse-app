// Agent 编排器：工具调用循环（阶段 2 核心）。
//
// 对齐 denova agent loop：
//   LLM 调工具 → Go 裁决 → 执行 → 结果回灌 → LLM 继续 → 直到最终回复
//
// muse 实现 runAgentLoop：
//   1. 用 tools 参数调 LLM
//   2. LLM 返回 tool_calls → 逐个执行 → 结果回灌 messages
//   3. 再调 LLM（带工具结果）→ 可能继续调工具或输出最终回复
//   4. maxRounds 上限防止死循环
//
// 设计原则：
// - 不破坏现有 generation_handler：agent loop 是新基础设施
// - 异常容错：工具失败返回 error 结果给 LLM，不中断循环
// - 可观测：每轮工具调用记录到日志
library;

import 'dart:async';

import '../llm/llm.dart';
import 'gateway.dart';
import 'tool.dart';
import 'projection.dart';

/// Agent 循环的单轮日志记录（调试用）。
class AgentLoopRound {
  final int round;
  final List<ToolCall> toolCalls; // 本轮 LLM 发起的工具调用
  final List<ToolResult> toolResults; // 本轮工具执行结果
  final String? finalContent; // 最终回复（仅最后一轮有）

  const AgentLoopRound({
    required this.round,
    this.toolCalls = const [],
    this.toolResults = const [],
    this.finalContent,
  });

  bool get isFinal => finalContent != null;
}

/// Agent 循环最终结果。
class AgentLoopResult {
  /// 最终回复内容（LLM 最后一次输出的文本）。
  final String content;

  /// 完整消息历史（含 system/user/assistant/tool 所有消息）。
  final List<Map<String, dynamic>> messages;

  /// 每轮日志（调试用）。
  final List<AgentLoopRound> rounds;

  /// 总 token 用量（各轮累加）。
  final Usage totalUsage;

  /// 是否因 maxRounds 截断（true 表示 LLM 还想调工具但被强制停止）。
  final bool truncated;

  const AgentLoopResult({
    required this.content,
    required this.messages,
    required this.rounds,
    this.totalUsage = Usage.empty,
    this.truncated = false,
  });
}

/// 运行 Agent 工具调用循环。
///
/// 流程：
/// 1. 用 [gateway] 按角色裁剪工具集，传给 LLM
/// 2. LLM 返回 [StreamResult]，若有 toolCalls 则逐个执行
/// 3. 工具结果回灌 messages，再调 LLM
/// 4. 直到 LLM 不再调工具（stopReason == stop）或达到 [maxRounds]
///
/// [llm] LLM 模型实例（必须 supportsTools）
/// [messages] 初始消息列表（会被修改，追加 assistant/tool 消息）
/// [gateway] 工具网关（已注册工具）
/// [role] 子 Agent 角色（决定工具集裁剪）
/// [context] 工具执行上下文
/// [params] LLM 采样参数
/// [maxRounds] 最大循环轮次（默认 5）
/// [onToken] 可选：最终回复的 token 流回调（仅最后一轮纯文本输出时调用）
/// [onRound] 可选：每轮结束回调（调试/观测用）
Future<AgentLoopResult> runAgentLoop({
  required LLMModel llm,
  required List<Map<String, dynamic>> messages,
  required ToolGateway gateway,
  required AgentRole role,
  required ToolContext context,
  LLMParams params = const LLMParams(),
  int maxRounds = 5,
  void Function(String token)? onToken,
  void Function(AgentLoopRound round)? onRound,
  CancelToken? cancelToken,
  Future<void> Function()? beforeProvider,
}) async {
  Future<StreamResult> request({
    List<ToolDefinition>? tools,
    void Function(String token)? onToken,
  }) async {
    if (beforeProvider != null) await beforeProvider();
    return llm.streamWithResult(messages,
        params: params,
        onToken: onToken,
        tools: tools,
        toolChoice: tools == null ? null : ToolChoiceConfig.auto,
        cancelToken: cancelToken);
  }

  AgentLoopResult cancelled() =>
      AgentLoopResult(content: '', messages: messages, rounds: const []);
  if (cancelToken?.isCancelled ?? false) return cancelled();
  final projection = context.projection;
  if (projection != null) {
    context.requireIdentity();
    if (!projection.permitsLegacyRole(role.name)) {
      throw CapabilityScopeViolation(
          '角色 $role 与 projection ${projection.role.name} 不匹配');
    }
  }
  if (!llm.supportsTools) {
    // Provider 不支持工具调用：直接单次 complete，返回结果
    final result = await request(onToken: onToken);
    if (cancelToken?.isCancelled ?? false) return cancelled();
    final round = AgentLoopRound(
      round: 0,
      finalContent: result.content,
    );
    onRound?.call(round);
    return AgentLoopResult(
      content: result.content,
      messages: messages,
      rounds: [round],
      totalUsage: result.usage,
    );
  }

  final tools = gateway.definitionsForRole(role);
  if (tools.isEmpty) {
    // 无可用工具：直接单次 complete
    final result = await request(onToken: onToken);
    if (cancelToken?.isCancelled ?? false) return cancelled();
    final round = AgentLoopRound(
      round: 0,
      finalContent: result.content,
    );
    onRound?.call(round);
    return AgentLoopResult(
      content: result.content,
      messages: messages,
      rounds: [round],
      totalUsage: result.usage,
    );
  }

  final rounds = <AgentLoopRound>[];
  var totalPrompt = 0;
  var totalCompletion = 0;
  var totalCached = 0;
  var truncated = false;

  // 附录-8：maxRounds<=0 防护——循环体一次不跑，收尾 rounds.last 会抛
  // StateError。钳到 1（至少给 LLM 一轮机会），与默认值同语义。
  final effectiveMaxRounds = maxRounds < 1 ? 1 : maxRounds;

  for (var round = 0; round < effectiveMaxRounds; round++) {
    if (cancelToken?.isCancelled ?? false) return cancelled();
    // 调 LLM（带工具）
    final result = await request(tools: tools);
    if (cancelToken?.isCancelled ?? false) return cancelled();

    totalPrompt += result.usage.promptTokens;
    totalCompletion += result.usage.completionTokens;
    totalCached += result.usage.cachedTokens;

    // 无工具调用：最终回复
    if (!result.hasToolCalls) {
      // 追加最终 assistant 消息到 messages，保证完整对话历史
      messages.add({
        'role': 'assistant',
        'content': result.content,
      });
      final r = AgentLoopRound(
        round: round,
        finalContent: result.content,
      );
      rounds.add(r);
      onRound?.call(r);
      break;
    }

    // 有工具调用：追加 assistant message（含 tool_calls）
    messages.add(_buildAssistantMessage(result));

    // 逐个执行工具
    final toolResults = <ToolResult>[];
    for (final tc in result.toolCalls) {
      if (cancelToken?.isCancelled ?? false) return cancelled();
      final argumentError = tc.argumentError;
      final tr = argumentError == null
          ? await gateway.execute(tc, role, context)
          : ToolResult(toolCallId: tc.id, content: argumentError, isError: true);
      toolResults.add(tr);
      messages.add(_buildToolMessage(tr, llm));
    }

    final r = AgentLoopRound(
      round: round,
      toolCalls: result.toolCalls,
      toolResults: toolResults,
    );
    rounds.add(r);
    onRound?.call(r);

    // 最后一轮仍有工具调用：截断
    if (round == effectiveMaxRounds - 1) {
      truncated = true;
      // 追加一条 system 消息提示 LLM 给出最终回复
      messages.add({
        'role': 'user',
        'content': '已达到工具调用上限（$effectiveMaxRounds 轮），请基于已有信息给出最终回复，不要再调用工具。',
      });
      // 再调一次 LLM（不带工具）拿最终回复
      if (cancelToken?.isCancelled ?? false) return cancelled();
      final finalResult = await request(onToken: onToken);
      if (cancelToken?.isCancelled ?? false) return cancelled();
      totalPrompt += finalResult.usage.promptTokens;
      totalCompletion += finalResult.usage.completionTokens;
      totalCached += finalResult.usage.cachedTokens;
      final finalRound = AgentLoopRound(
        round: round + 1,
        finalContent: finalResult.content,
      );
      rounds.add(finalRound);
      onRound?.call(finalRound);
      return AgentLoopResult(
        content: finalResult.content,
        messages: messages,
        rounds: rounds,
        totalUsage: Usage(
          promptTokens: totalPrompt,
          completionTokens: totalCompletion,
          cachedTokens: totalCached,
        ),
        truncated: truncated,
      );
    }
    // 继续下一轮（messages 已含工具结果，LLM 会基于结果继续）
  }

  return AgentLoopResult(
    content: rounds.last.finalContent ?? '',
    messages: messages,
    rounds: rounds,
    totalUsage: Usage(
      promptTokens: totalPrompt,
      completionTokens: totalCompletion,
      cachedTokens: totalCached,
    ),
    truncated: truncated,
  );
}

/// 构造 OpenAI 规范的 assistant message（含 tool_calls）。
///
/// loop 内部统一用 OpenAI 线格式；Anthropic provider 在 _payload 层经
/// _toAnthropicMessages 转换为 tool_use content block（T3-16 已接线）。
Map<String, dynamic> _buildAssistantMessage(StreamResult result) {
  final msg = <String, dynamic>{
    'role': 'assistant',
    'content': result.content.isEmpty ? null : result.content,
  };
  if (result.hasToolCalls) {
    msg['tool_calls'] =
        result.toolCalls.map((tc) => tc.toOpenAIMessage()).toList();
  }
  return msg;
}

/// 构造工具结果消息（回灌给 LLM），OpenAI 规范格式。
///
/// Anthropic provider 在 _payload 层把连续 role:tool 消息打包为一条
/// user 消息的 tool_result blocks（T3-16 已接线）。[llm] 参数保留供
/// 未来按 provider 定制，当前未使用。
Map<String, dynamic> _buildToolMessage(ToolResult result, LLMModel llm) {
  return {
    ...result.toOpenAIMessage(),
    if (result.isError) 'is_error': true,
  };
}
