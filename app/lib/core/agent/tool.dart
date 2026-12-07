// Agent 工具接口（阶段 2 地基）。
//
// 定义 LLM 可调用的工具抽象。工具是 agent loop 的执行单元：
// LLM 发起 ToolCall → ToolGateway 裁决 → Tool.execute → ToolResult 回灌。
//
// 设计原则：
// - 工具是纯函数：相同输入产生相同输出，无副作用（除了读 DB）
// - 权限由 ToolGateway 裁决，Tool 本身不判断权限
// - 工具按 capability 分组（readonly/mutate），子 Agent 工具集裁剪用
//
// 对齐 denova：denova 的 Go 层提供 15 个文件操作工具（read_file/write_file/grep/...），
// 权限由 tool_decision 裁决。muse 简化为只读工具集 + capability 分组。
library;

import 'dart:async';

import '../llm/tool_call.dart';
import '../db/app_database.dart';
import '../chat/worldbook_scope.dart';
import 'projection.dart';

/// 工具能力类别（用于权限裁决）。
enum ToolCapability {
  /// 只读工具：不修改任何状态（read_history/read_card/grep 等）。
  readonly,

  /// 变更工具：修改 DB 或文件（write_file/update_state 等）。
  mutate,
}

/// 工具执行上下文（提供 DB 访问和会话信息）。
///
/// 工具通过此上下文访问 DB，避免直接依赖全局单例。
/// Agent loop 每次调用时构造一个上下文传入。
class ToolContext {
  final AppDatabase db;
  final String sessionId;
  final String storyLineId;

  /// Frozen capability projection.  Null is reserved for the legacy path so
  /// existing callers remain source-compatible while migrated agent callers
  /// get fail-closed resource checks.
  final AgentProjection? projection;
  final GenerationWorldbookScope? worldbookScope;

  /// A5 补账（3a）：是否向工具放开角色私密卡。仅独立导演轮按
  /// `!directorConfig.isTheaterMode` 传入——全知导演可读（做实「全知」），
  /// theater 保持公开（隔离不变式不动）；其余调用方（审查/测试）缺省
  /// false 维持原口径。
  final bool exposePrivateCard;

  const ToolContext({
    required this.db,
    required this.sessionId,
    this.storyLineId = 'main',
    this.exposePrivateCard = false,
    this.projection,
    this.worldbookScope,
  });

  /// Construct a context whose identity is taken from the projection.  This
  /// avoids accidentally pairing a scope with another session or story line.
  factory ToolContext.scoped({
    required AppDatabase db,
    required AgentProjection projection,
    GenerationWorldbookScope? worldbookScope,
  }) {
    projection.requireWellFormed();
    return ToolContext(
      db: db,
      sessionId: projection.sessionId,
      storyLineId: projection.storyLineId,
      exposePrivateCard: projection.includePrivate,
      projection: projection,
      worldbookScope: worldbookScope,
    );
  }

  bool get isScoped => projection != null;

  /// Whether a built-in reader may include private card text.
  ///
  /// The legacy path keeps its historical explicit bool for compatibility.
  /// Once a projection is present, however, the projection is authoritative:
  /// a forged `exposePrivateCard: true` cannot elevate a public scope.
  bool get permitsPrivateCard {
    final p = projection;
    if (p == null) return exposePrivateCard;
    try {
      p.requireWellFormed();
    } on CapabilityScopeViolation {
      return false;
    }
    if (!exposePrivateCard || !p.includePrivate) return false;
    return (p.role == AgentProjectionRole.director &&
            p.visibility == AgentVisibility.omniscient) ||
        (p.role == AgentProjectionRole.writer &&
            p.visibility == AgentVisibility.privateScoped);
  }

  void requireIdentity() {
    projection?.requireSession(sessionId);
    projection?.requireStoryLine(storyLineId);
  }
}

/// 工具执行结果。
///
/// [content] 是回灌给 LLM 的文本（JSON 字符串或纯文本）。
/// [isError] 标记执行失败，LLM 可据此重试或放弃。
class ToolExecutionResult {
  final String content;
  final bool isError;
  final Object? fatalError;

  const ToolExecutionResult({
    required this.content,
    this.isError = false,
    this.fatalError,
  });

  /// 成功结果。
  factory ToolExecutionResult.success(String content) =>
      ToolExecutionResult(content: content);

  /// 错误结果。
  factory ToolExecutionResult.error(String message) =>
      ToolExecutionResult(content: message, isError: true);

  factory ToolExecutionResult.fatal(Object error, [String? message]) =>
      ToolExecutionResult(
          content: message ?? error.toString(), isError: true, fatalError: error);

  /// 转为 ToolResult（回灌给 LLM 的消息格式）。
  ToolResult toToolResult(String toolCallId) => ToolResult(
        toolCallId: toolCallId,
        content: content,
        isError: isError,
      );
}

/// Agent 工具抽象接口。
///
/// 子类实现 [execute]，通过 [ToolContext] 访问 DB。
/// [capability] 决定工具能否被特定子 Agent 调用（reviewer 只能用 readonly）。
abstract class Tool {
  /// 工具名（LLM 调用时用，全小写下划线分隔，如 read_history）。
  String get name;

  /// 工具描述（LLM 据此判断是否调用）。
  String get description;

  /// 参数 JSON Schema（传给 LLM 的 parameters）。
  Map<String, dynamic> get parameters;

  /// 能力类别（readonly/mutate）。
  ToolCapability get capability;

  /// 转为 ToolDefinition（传给 LLM 的格式）。
  ToolDefinition toDefinition() => ToolDefinition(
        name: name,
        description: description,
        parameters: parameters,
      );

  /// 执行工具。
  ///
  /// [args] 是 LLM 传入的参数（已解析的 JSON 对象）。
  /// [context] 提供 DB 访问和会话信息。
  /// 返回执行结果（成功或失败），由 agent loop 回灌给 LLM。
  Future<ToolExecutionResult> execute(
    Map<String, dynamic> args,
    ToolContext context,
  );
}
