// 工具网关 + 权限裁决（阶段 2）。
//
// 对齐 denova 的 tool_decision 机制：Go 层对每个工具调用做 allowed/denied 裁决，
// 子 Agent 工具集物理裁剪（reviewer 无 write 工具）。
//
// muse 实现：
// - ToolGateway 持有工具注册表（name → Tool）
// - 按子 Agent 角色裁剪可用工具集（director/reviewer/body）
// - 执行时校验工具存在性 + 权限，返回裁决结果
library;

import 'tool.dart';
import '../llm/tool_call.dart';
import '../chat/worldbook_scope.dart';
import '../chat/worldbook_snapshot.dart';
import 'projection.dart';

/// 子 Agent 角色（决定可用工具集）。
enum AgentRole {
  /// 主 Agent（角色 LLM）：可信域，**不限制** capability（只读/mutate 均可，
  /// 仍受角色权限白名单约束）。附录-6 注释修正：旧注释称「只读工具，不能
  /// 改状态」，与 decide 实际行为（只限制 reviewer/director）相反——行为
  /// 是有意的（agent_loop_test「body 可以执行 mutate 工具」锁定），改注释。
  body,

  /// 导演 Agent：只读工具 + 规划
  director,

  /// reviewer 子 Agent：只读工具
  reviewer,
}

/// 工具网关裁决结果。
class GatewayDecision {
  final bool allowed;
  final String? reason; // denied 时的原因
  final Tool? tool; // allowed 时的工具实例

  const GatewayDecision({
    required this.allowed,
    this.reason,
    this.tool,
  });

  factory GatewayDecision.allow(Tool tool) =>
      GatewayDecision(allowed: true, tool: tool);

  factory GatewayDecision.deny(String reason) =>
      GatewayDecision(allowed: false, reason: reason);
}

/// 工具网关：注册 + 权限裁决 + 执行。
///
/// 对齐 denova tool_decision：每个 ToolCall 先裁决，再执行。
/// 子 Agent 按角色裁剪工具集（reviewer 只能用 readonly）。
class ToolGateway {
  /// 工具注册表：name → Tool。
  final Map<String, Tool> _registry = {};

  /// 角色可用工具集：role → allowed tool names。
  /// 未配置的角色默认允许所有已注册工具。
  final Map<AgentRole, Set<String>> _rolePermissions = {};

  /// 注册工具。
  void register(Tool tool) {
    _registry[tool.name] = tool;
  }

  /// 批量注册工具。
  void registerAll(Iterable<Tool> tools) {
    for (final t in tools) {
      register(t);
    }
  }

  /// 注销工具。
  void unregister(String name) {
    _registry.remove(name);
  }

  /// 配置角色可用工具集（白名单模式）。
  ///
  /// 调用后，该角色只能调用 [toolNames] 中的工具。
  /// 未配置的角色默认允许所有已注册工具。
  void setRolePermissions(AgentRole role, Set<String> toolNames) {
    _rolePermissions[role] = toolNames;
  }

  /// 获取角色可用的工具定义列表（传给 LLM 的 tools 参数）。
  ///
  /// 按角色权限裁剪：reviewer 只能拿到 readonly 工具。
  List<ToolDefinition> definitionsForRole(AgentRole role) {
    final allowed = _rolePermissions[role];
    return _registry.values
        .where((t) => allowed == null || allowed.contains(t.name))
        .map((t) => t.toDefinition())
        .toList();
  }

  /// 裁决工具调用（对齐 denova tool_decision）。
  ///
  /// 校验：① 工具存在 ② 角色权限 ③ capability 约束
  GatewayDecision decide(
    ToolCall call,
    AgentRole role, {
    AgentProjection? projection,
  }) {
    final tool = _registry[call.name];
    if (tool == null) {
      return GatewayDecision.deny('未知工具：${call.name}');
    }
    // 角色权限白名单
    final allowed = _rolePermissions[role];
    if (allowed != null && !allowed.contains(call.name)) {
      return GatewayDecision.deny('角色 $role 无权调用 ${call.name}');
    }
    if (projection != null) {
      projection.requireWellFormed();
      if (!projection.permitsLegacyRole(role.name)) {
        throw CapabilityScopeViolation(
            '角色 $role 与 projection ${projection.role.name} 不匹配');
      }
    }
    // reviewer 和 director 只能用 readonly（导演不直接改状态，只产出规划）
    if ((role == AgentRole.reviewer || role == AgentRole.director) &&
        tool.capability != ToolCapability.readonly) {
      return GatewayDecision.deny(
          '$role 只能调用只读工具，${call.name} 是 ${tool.capability} 工具');
    }
    return GatewayDecision.allow(tool);
  }

  /// 执行工具调用（先裁决，再执行）。
  ///
  /// 返回 ToolResult（含 toolCallId，用于回灌给 LLM）。
  /// 受控投影的作用域异常终止执行。普通工具错误可交回模型。
  Future<ToolResult> execute(
    ToolCall call,
    AgentRole role,
    ToolContext context,
  ) async {
    context.requireIdentity();
    final decision = decide(call, role, projection: context.projection);
    if (!decision.allowed) {
      return ToolResult(
        toolCallId: call.id,
        content: '工具调用被拒绝：${decision.reason}',
        isError: true,
      );
    }
    final ToolExecutionResult result;
    try {
      result = await decision.tool!.execute(call.arguments, context);
    } on WorldbookScopeException {
      rethrow;
    } on WorldbookSnapshotException {
      rethrow;
    } on WorldbookSnapshotTooLargeException {
      rethrow;
    } on CapabilityScopeViolation catch (e) {
      if (context.isScoped) rethrow;
      return ToolResult(
        toolCallId: call.id,
        content: '工具执行异常：$e',
        isError: true,
      );
    } catch (e) {
      return ToolResult(
        toolCallId: call.id,
        content: '工具执行异常：$e',
        isError: true,
      );
    }
    final fatalError = result.fatalError;
    if (fatalError != null) throw fatalError;
    if (result.isError &&
        result.content.startsWith('worldbook_scope_invalid:')) {
      throw const WorldbookScopeException();
    }
    if (result.isError &&
        result.content.startsWith('worldbook_snapshot_unavailable:')) {
      throw const WorldbookSnapshotException();
    }
    return result.toToolResult(call.id);
  }

  /// 已注册的工具名列表（调试用）。
  List<String> get registeredNames => _registry.keys.toList();
}
