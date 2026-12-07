// LLM 综合审查（对齐 denova reviewer 子 Agent 的 LLM 审查层）。
//
// 职责：对生成内容做 LLM 综合审查，判断一致性/合规性/严重性。
// 非阻断——仅记录审查结论，不重试生成。
//
// 对齐 denova 的机制：denova reviewer 子 Agent 读 CREATOR.md + 章节正文 +
// 角色状态 + 资料库，用 LLM 判断一致性。
//
// 阶段 4 升级：从单次 complete 改造为 runAgentLoop，reviewer 可多轮调工具
// 检索历史/角色卡/世界书，对照人设做更深入的审查。
//
// 触发条件：正则检查层（content_rules.dart）发现违规时，可选触发 LLM 审查。
// 也可独立配置为"每轮必审"或"仅违规时审"。
library;

import 'dart:convert';

import '../agent/gateway.dart';
import '../agent/loop.dart';
import '../agent/projection.dart';
import '../agent/tool.dart';
import '../agent/tools/builtin_readonly.dart';
import '../llm/llm.dart';
import '../session_contract.dart' show StrictAgentGateException;
import 'worldbook_scope.dart';
import 'worldbook_snapshot.dart';

/// 审查严重级别。
enum ReviewSeverity { pass, minor, major, critical }

/// LLM 审查结论。
class ReviewResult {
  final ReviewSeverity severity;
  final String summary; // 一句话结论
  final String details; // 详细说明（可含具体问题位置和建议）
  /// 工具调用轨迹（阶段 4 新增，用于 UI 反馈"正在检索历史..."等）。
  /// 每项格式：{'tool': 'read_history', 'round': 1}
  final List<Map<String, dynamic>> toolTrace;

  const ReviewResult({
    this.severity = ReviewSeverity.pass,
    this.summary = '',
    this.details = '',
    this.toolTrace = const [],
  });

  bool get hasIssues => severity != ReviewSeverity.pass;

  Map<String, dynamic> toJson() => {
        'severity': severity.name,
        'summary': summary,
        'details': details,
        if (toolTrace.isNotEmpty) 'tool_trace': toolTrace,
      };

  factory ReviewResult.fromJson(Map<String, dynamic> json) {
    final traceRaw = json['tool_trace'] as List<dynamic>? ?? [];
    return ReviewResult(
      severity: _parseSeverity(json['severity'] as String?),
      summary: json['summary'] as String? ?? '',
      details: json['details'] as String? ?? '',
      toolTrace: traceRaw
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList(),
    );
  }
}

ReviewSeverity _parseSeverity(String? s) {
  switch (s) {
    case 'minor':
      return ReviewSeverity.minor;
    case 'major':
      return ReviewSeverity.major;
    case 'critical':
      return ReviewSeverity.critical;
    default:
      return ReviewSeverity.pass;
  }
}

/// 审查模式。
enum ReviewMode {
  off, // 关闭
  onViolation, // 仅正则检查发现违规时触发
  always, // 每轮必审
}

/// 审查配置。
class ReviewerConfig {
  final ReviewMode mode;
  final int maxTokens;
  final double temperature;

  const ReviewerConfig({
    this.mode = ReviewMode.off,
    this.maxTokens = 300,
    this.temperature = 0.2,
  });

  bool get enabled => mode != ReviewMode.off;

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'max_tokens': maxTokens,
        'temperature': temperature,
      };

  factory ReviewerConfig.fromJson(Map<String, dynamic> json) {
    return ReviewerConfig(
      mode: _parseReviewMode(json['mode'] as String?),
      maxTokens: (json['max_tokens'] as num?)?.toInt() ?? 300,
      temperature: (json['temperature'] as num?)?.toDouble() ?? 0.2,
    );
  }
}

ReviewMode _parseReviewMode(String? s) {
  switch (s) {
    case 'on_violation':
      return ReviewMode.onViolation;
    case 'always':
      return ReviewMode.always;
    default:
      return ReviewMode.off;
  }
}

/// 构造审查 system prompt。
///
/// 对齐 denova reviewer 子 Agent 的职责：检查设定一致性、禁用句式、
/// 角色行为合理性。审查员只读，不重写。
///
/// [enableTools] 为 true 时（阶段 4），prompt 会包含工具使用说明，
/// 鼓励 reviewer 先调工具检索上下文再下结论。
String buildReviewerSystemPrompt({
  String? directorContent,
  String? characterName,
  bool enableTools = false,
}) {
  final buf = StringBuffer();
  buf.writeln('你是内容审查员。你的职责是审查角色发言的合规性，只读不写。');
  buf.writeln();
  buf.writeln('审查维度：');
  buf.writeln('1. 设定一致性：角色行为是否符合其人设和背景。');
  buf.writeln('2. 禁用句式：是否包含破折号"——"、"不是...是..."句式等。');
  buf.writeln('3. 行为合理性：角色反应是否符合当前情境和剧情逻辑。');
  buf.writeln('4. 信息隔离：角色是否表现出知道不该知道的私密信息。');
  buf.writeln();
  if (characterName != null && characterName.isNotEmpty) {
    buf.writeln('当前发言角色：$characterName');
    buf.writeln();
  }
  if (directorContent != null && directorContent.isNotEmpty) {
    buf.writeln('创作者指令（参考）：');
    buf.writeln(directorContent);
    buf.writeln();
  }
  if (enableTools) {
    buf.writeln('### 可用工具');
    buf.writeln('你可以调用以下只读工具检索上下文，对照人设和历史做更深入的审查：');
    buf.writeln('- read_history：读最近 N 条对话历史，检查行为一致性');
    buf.writeln('- read_card：读角色卡完整内容，对照人设设定');
    buf.writeln('- read_lore：读世界书条目，检查设定一致性');
    buf.writeln('- grep：正则检索历史消息，查找特定句式或剧情线索');
    buf.writeln();
    buf.writeln('建议流程：先调 read_card 读取当前角色人设，再调 read_history 回顾最近剧情，');
    buf.writeln('最后对照审查。工具调用完成后，输出最终 JSON 结论。');
    buf.writeln();
  }
  buf.writeln('输出格式（严格 JSON，不要其他内容）：');
  buf.writeln('{');
  buf.writeln('  "severity": "pass" | "minor" | "major" | "critical",');
  buf.writeln('  "summary": "一句话结论",');
  buf.writeln('  "details": "详细说明，含具体问题位置和改进建议（无问题则留空）"');
  buf.writeln('}');
  buf.writeln();
  buf.writeln('严重级别定义：');
  buf.writeln('- pass：无问题');
  buf.writeln('- minor：轻微瑕疵（如个别禁用句式），不影响整体');
  buf.writeln('- major：明显问题（设定不一致、行为不合理）');
  buf.writeln('- critical：严重问题（信息隔离泄露、严重违规）');
  return buf.toString();
}

/// 执行 LLM 综合审查（旧版，单次 complete，保留用于降级）。
///
/// 返回审查结论。若 LLM 调用失败或解析失败，返回 pass（非阻断）。
///
/// 阶段 4 后优先使用 [runReviewerAgent]，provider 不支持 tools 时降级到此函数。
Future<ReviewResult> runReviewer({
  required LLMModel llm,
  required String content,
  String? directorContent,
  String? characterName,
  int maxTokens = 300,
  double temperature = 0.2,
  CancelToken? cancelToken,
}) async {
  if (content.trim().isEmpty) {
    return const ReviewResult();
  }

  try {
    final systemPrompt = buildReviewerSystemPrompt(
      directorContent: directorContent,
      characterName: characterName,
    );
    final messages = [
      {'role': 'system', 'content': systemPrompt},
      {'role': 'user', 'content': '请审查以下角色发言：\n\n$content'},
    ];
    final response = await llm.complete(
      messages,
      cancelToken: cancelToken,
      params: LLMParams(maxTokens: maxTokens, temperature: temperature),
    );
    return _parseReviewResponse(response);
  } on CapabilityScopeViolation {
    rethrow;
  } catch (_) {
    // 审查失败不影响主流程。
    return const ReviewResult();
  }
}

/// 执行 LLM 综合审查（阶段 4 升级版，用 runAgentLoop 支持工具循环）。
///
/// 与 [runReviewer] 的区别：
/// - reviewer 可多轮调 grep/read_history/read_card/read_lore 检索上下文
/// - 对照人设和历史做更深入的一致性审查
/// - 返回的 [ReviewResult.toolTrace] 含工具调用轨迹，供 UI 反馈
///
/// 降级策略：
/// - provider 不支持 tools（`supportsTools=false`）→ 自动降级到 [runReviewer]
/// - LLM 调用失败 → 返回 pass（非阻断，同旧版）
///
/// [gateway] 应已注册只读工具集（[builtinReadonlyTools]）。
/// [context] 提供 DB 访问（用于 read_history 等工具执行）。
/// [maxRounds] 默认 3（reviewer 不需要太多轮，控制成本）。
Future<ReviewResult> runReviewerAgent({
  required LLMModel llm,
  required String content,
  required ToolGateway gateway,
  required ToolContext context,
  String? directorContent,
  String? characterName,
  int maxTokens = 600,
  double temperature = 0.2,
  int maxRounds = 3,
  CancelToken? cancelToken,
  Future<void> Function()? beforeProvider,
}) async {
  context.requireIdentity();
  if (context.projection?.permitsLegacyRole(AgentRole.reviewer.name) == false) {
    throw const CapabilityScopeViolation('projection 无权执行 Reviewer');
  }
  if (content.trim().isEmpty) {
    return const ReviewResult();
  }

  // 降级：provider 不支持 tools 时走旧版单次 complete
  if (!llm.supportsTools) {
    if (beforeProvider != null) await beforeProvider();
    return runReviewer(
      llm: llm,
      content: content,
      directorContent: directorContent,
      characterName: characterName,
      maxTokens: maxTokens,
      temperature: temperature,
      cancelToken: cancelToken,
    );
  }

  try {
    final systemPrompt = buildReviewerSystemPrompt(
      directorContent: directorContent,
      characterName: characterName,
      enableTools: true,
    );
    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': systemPrompt},
      {'role': 'user', 'content': '请审查以下角色发言：\n\n$content'},
    ];

    final loopResult = await runAgentLoop(
      llm: llm,
      messages: messages,
      gateway: gateway,
      role: AgentRole.reviewer,
      context: context,
      params: LLMParams(maxTokens: maxTokens, temperature: temperature),
      maxRounds: maxRounds,
      cancelToken: cancelToken,
      beforeProvider: beforeProvider,
    );

    // 解析最终回复为 ReviewResult
    final review = _parseReviewResponse(loopResult.content);

    // 收集工具调用轨迹（供 UI 反馈）
    final toolTrace = <Map<String, dynamic>>[];
    for (var i = 0; i < loopResult.rounds.length; i++) {
      final round = loopResult.rounds[i];
      for (final tc in round.toolCalls) {
        toolTrace.add({'tool': tc.name, 'round': i + 1});
      }
    }

    return ReviewResult(
      severity: review.severity,
      summary: review.summary,
      details: review.details,
      toolTrace: toolTrace,
    );
  } on WorldbookScopeException {
    rethrow;
  } on WorldbookSnapshotException {
    // W2-1b：快照异常必须终止回合，不得吞掉后 pass。
    rethrow;
  } on WorldbookSnapshotTooLargeException {
    rethrow;
  } on StrictAgentGateException {
    rethrow;
  } on CapabilityScopeViolation {
    rethrow;
  } catch (_) {
    // 审查失败不影响主流程。
    return const ReviewResult();
  }
}

/// 解析 LLM 审查响应。
///
/// 容错策略：尝试从响应中提取 JSON，失败则按 pass 处理。
ReviewResult _parseReviewResponse(String response) {
  final trimmed = response.trim();

  // 尝试直接解析为 JSON。
  final json = _extractJson(trimmed);
  if (json != null) {
    return ReviewResult.fromJson(json);
  }

  // 无 JSON 可解析，检查是否包含明显的关键词。
  final lower = trimmed.toLowerCase();
  if (lower.contains('critical') || lower.contains('严重')) {
    return ReviewResult(
      severity: ReviewSeverity.critical,
      summary: '审查响应无法解析，但检测到严重问题关键词',
      details: trimmed,
    );
  }
  if (lower.contains('major') || lower.contains('明显')) {
    return ReviewResult(
      severity: ReviewSeverity.major,
      summary: '审查响应无法解析，但检测到明显问题关键词',
      details: trimmed,
    );
  }
  if (lower.contains('minor') || lower.contains('轻微')) {
    return ReviewResult(
      severity: ReviewSeverity.minor,
      summary: '审查响应无法解析，但检测到轻微问题关键词',
      details: trimmed,
    );
  }

  // 默认 pass。
  return const ReviewResult();
}

/// 从文本中提取 JSON 对象。
Map<String, dynamic>? _extractJson(String text) {
  // 找第一个 { 和匹配的 }。
  final start = text.indexOf('{');
  if (start < 0) return null;
  var depth = 0;
  var end = -1;
  for (var i = start; i < text.length; i++) {
    if (text[i] == '{') {
      depth++;
    } else if (text[i] == '}') {
      depth--;
      if (depth == 0) {
        end = i;
        break;
      }
    }
  }
  if (end < 0) return null;
  final jsonStr = text.substring(start, end + 1);
  try {
    final decoded = jsonDecode(jsonStr);
    return decoded is Map<String, dynamic> ? decoded : null;
  } catch (_) {
    return null;
  }
}
