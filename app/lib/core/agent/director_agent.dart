// 导演 Agent：独立的 LLM 调用，实现物理信息隔离（阶段 3 核心）。
//
// 对齐 denova 双文件架构：
//   director.md（私密规划）→ 仅导演 LLM 可见
//   agent-brief.md（可见简报）→ 注入角色 LLM
//
// muse 实现：
// - 导演 Agent 是独立的 LLM 调用，在角色轮之前运行
// - 导演 LLM 看到完整 directorPlan（含隐藏真相/伏笔）+ hiddenTruth
// - 导演 LLM 产出 <director_update> 标签更新 directorPlan / agentBrief / 事件
// - 角色 LLM 只看 agentBrief，物理上看不到 directorPlan
//
// 设计原则：
// - 不破坏旧流程：directorAgentEnabled 关闭时走旧的单次 LLM 流程
// - 导演 Agent 可调工具（read_history/read_card/read_lore）检索上下文
// - 导演 Agent 输出格式：自由文本（规划思考）+ <director_update> 标签
library;

import 'dart:developer' as developer;

import '../chat/director.dart';
import '../chat/director_memory.dart'; // C12 梗概注入
import '../chat/history_search.dart'; // C11 旧史回响
import '../chat/isolation.dart'; // 剧场模式 A5：导演侧发前断言 + 产出 warn
import '../chat/suspicion.dart'; // M2-B4 T3 怀疑台账（只进导演 prompt）
import '../llm/llm.dart';
import '../llm/providers.dart' show LLMHttpException;
import 'gateway.dart';
import 'loop.dart';
import 'tool.dart';

enum DirectorRunStatus {
  success,
  cancelled,
  unavailable,
  failed,
  invalidOutput,
  skipped
}

enum DirectorFailureStage {
  configuration,
  modelResolution,
  modelEndpoint,
  planning,
  outputValidation,
  commit
}

/// Allowlisted diagnostics: never stringify an exception or retain its payload.
Map<String, Object> directorFailureDiagnostic({
  required DirectorRunStatus status,
  required DirectorFailureStage stage,
  required Object error,
}) =>
    {
      'status': status.name,
      'stage': stage.name,
      'error_type': error.runtimeType.toString(),
      if (error is LLMHttpException && error.statusCode != null)
        'http_status': error.statusCode!,
    };

/// Safe public failure classification; never includes private model output.
class DirectorTurnException implements Exception {
  final DirectorRunStatus status;
  const DirectorTurnException(this.status);
  @override
  String toString() => 'director_${status.name}: 导演本轮未完成，角色生成已停止，请重试';
}

/// 导演 Agent 运行结果。
class DirectorAgentResult {
  final DirectorRunStatus status;

  /// 完整 LLM 回复（含规划思考，可能含工具调用轨迹）。
  final String content;

  /// 解析出的导演更新（null 表示 LLM 未输出 <director_update> 标签）。
  final DirectorUpdate? update;

  /// 总 token 用量。
  final Usage usage;

  /// 是否因 maxRounds 截断。
  final bool truncated;

  /// 剧场模式 A5：产出命中的安全位置标识（不含私密 needle；非阻断 warn，
  /// 供调用方记录）。空列表 = 无命中。
  final List<String> leakWarnings;

  const DirectorAgentResult({
    required this.content,
    this.status = DirectorRunStatus.success,
    this.update,
    this.usage = Usage.empty,
    this.truncated = false,
    this.leakWarnings = const [],
  });

  /// 导演 Agent 是否产出了有效更新。
  bool get hasUpdate => status == DirectorRunStatus.success && update != null;
}

/// 导演轮尾窗：user prompt 只注入最近 N 条消息（C11 检索与 C12 检查点
/// 以本值为界——旧史覆盖 = 检查点 ∪ 尾窗无死角）。
const directorHistoryTail = 6;

/// 构造导演 Agent 的**稳定槽** system prompt（C13 双槽布局）。
///
/// 对齐 thespis 第二十六批：system 只放跨回合不变的内容（身份规则/四源
/// 认识论/导演指令/事件卡/工具说明/输出格式），吃供应商前缀缓存；
/// 易变段（规划/简报/世界状态/游标/梗概/回响/cadence）整体后移到回合末
/// user 消息，见 [buildDirectorAgentTurnContext]。
///
/// 仍含事件 hiddenTruth（全知模式）——**只**传给独立的导演 LLM，
/// 绝不注入角色 LLM。
String buildDirectorAgentSystemPrompt(DirectorConfig config) {
  if (!config.enabled) return '';

  final theater = config.isTheaterMode;

  final buf = StringBuffer();
  buf.writeln('## 故事导演（独立规划轮）');
  buf.writeln();
  buf.writeln('你是故事导演，负责在角色发言前规划剧情走向。');
  if (theater) {
    // 剧场模式 A5（不知情）：导演只读公开流，角色秘密对其「不存在」。
    buf.writeln('你处于**不知情模式**：你只能依据公开剧情流——用户与各角色已经'
        '公开说过的每一句话、做过的每一件事，以及公开设定与公开卡。');
    buf.writeln('角色的私密卡、事件的隐藏真相、任何私密规划对你都不存在；'
        '你不知道任何未公开的秘密，绝不能虚构或猜测后当作事实写进简报。');
  } else {
    buf.writeln('你看到的信息是**私密**的，角色 LLM 物理上接触不到以下内容。');
  }
  buf.writeln('你的输出不会直接展示给用户，只会提取 <director_update> 标签内的更新。');
  buf.writeln();

  // B8 信息四源认识论（与旧流程共用 writer，防漂移；蓝图条目 theater 省略）
  writeEpistemologyBlock(buf, config);

  // D15 作者舞台指令（幕后作者对本场调度的要求）。放稳定槽：theater
  // 模式下随 system 进发前断言覆盖面（notes 混入私密即硬失败）——比
  // thespis 的回合槽注入更严（muse 有硬 tripwire，thespis 只有 warn）。
  if (config.authorNotes.isNotEmpty) {
    buf.writeln('### 作者舞台指令（幕后作者对本场调度的要求）');
    buf.writeln(config.authorNotes);
    buf.writeln('（按指令调度场面；不要在言行中复述指令本身——'
        '秘密与计划只能通过角色自然言行与破绽呈现。）');
    buf.writeln();
  }

  // 用户自定义导演指令（稳定：跨回合不变）
  if (config.directorContent.isNotEmpty) {
    buf.writeln('### 导演指令');
    buf.writeln(config.directorContent);
    buf.writeln();
  }

  // 完整事件列表（稳定槽：事件状态变化时缓存失效可接受，对齐 thespis
  // 事件素材进 system 的口径；剧场模式不含 hiddenTruth）
  if (config.events.any((e) => e.enabled)) {
    buf.writeln(theater ? '### 事件卡（公开信息）' : '### 事件卡（完整信息，含隐藏真相）');
    for (final event in config.events.where((e) => e.enabled)) {
      buf.writeln('---');
      buf.writeln('**${event.name}**（${event.category}）');
      buf.writeln('状态：${event.status.name}');
      buf.writeln('摘要：${event.summary}');
      buf.writeln('公开摘要（角色可见）：${event.publicSummary}');
      if (!theater && event.hiddenTruth.isNotEmpty) {
        buf.writeln('隐藏真相（角色不可见）：${event.hiddenTruth}');
      }
      if (event.template.isNotEmpty) {
        buf.writeln('模板：${event.template}');
      }
      if (event.descriptionMarkdown.isNotEmpty) {
        buf.writeln('写作指南：${event.descriptionMarkdown}');
      }
      if (event.directorInstructionNote.isNotEmpty) {
        buf.writeln('导演备注：${event.directorInstructionNote}');
      }
      buf.writeln('---');
    }
    buf.writeln();
  }

  // 工具使用说明
  buf.writeln('### 可用工具');
  buf.writeln('你可以调用以下只读工具检索上下文：');
  buf.writeln('- read_history：读最近 N 条对话历史');
  buf.writeln('- read_card：读角色卡内容（仅公开字段）');
  buf.writeln('- read_lore：读世界书条目');
  buf.writeln('建议：在规划前先调用 read_history 回顾最近剧情。');
  buf.writeln();

  // 输出格式（稳定；剧场模式无 plan 字段：导演不维护私密蓝图）
  // B7：新增世界状态与游标字段（全知/不知情都产出——均源自公开流）。
  // M2-B4 T3：怀疑增量走 JSON（suspicion_updates），JSON 容错——解析失败
  // 跳过不抛（结算在 generation_handler）。素材只能来自公开流。
  buf.writeln('### 输出格式');
  buf.writeln('先自由思考剧情走向（这段思考不会展示给用户），然后在回复末尾输出：');
  buf.writeln('<director_update>');
  if (theater) {
    buf.writeln('brief: 更新后的角色可见简报（只含角色当前可感知的信息）');
  } else {
    buf.writeln('plan: 更新后的导演私密规划（含隐藏真相/伏笔，角色不应知道）');
    buf.writeln('brief: 更新后的角色可见简报（只含角色当前可感知的信息）');
  }
  buf.writeln('world_state: 更新后的世界状态要点（≤200 字要点式：在场人物、'
      '已成立的重要事实与约定、悬而未决的线索；剧情无新进展时省略）');
  buf.writeln('current_event: 一句话写明此刻正在进行的事（每回合都要更新，微小推进也算）');
  buf.writeln('current_location: 本回合主要场景所在地点（仅当地点变化时给出，否则省略）');
  buf.writeln('event: <事件ID> <activate|advance|resolve|abandon> <可选备注>');
  buf.writeln(
      'suspicion_updates: [{"target": "角色名", "change": 增量, "reason": "依据（公开流可观察破绽）"}]');
  buf.writeln('</director_update>');
  buf.writeln();
  buf.writeln('注意：');
  buf.writeln('- 每次必须显式提供 brief: 字段；没有公开简报时保留该字段并留空，'
      '表示清除旧简报。不得省略字段来沿用上一轮内容。');
  if (theater) {
    buf.writeln('- 简报是给下一轮用的，不是重复当前值');
    buf.writeln('- 简报只能基于公开剧情流中已发生的可观察事实，不得虚构');
  } else {
    buf.writeln('- plan 和 brief 是给下一轮用的，不是重复当前值');
    buf.writeln('- brief 必须只含角色可感知的信息，不能泄露 plan 中的隐藏真相');
  }
  buf.writeln('- plan 整篇替换且有长度上限（$directorPlanMaxChars 字）：超长会被拒收，'
      '保留旧蓝图——宁可精简');
  buf.writeln('- current_event 每回合给出（哪怕只推进一点点）；'
      'current_location 与世界状态、current_event 缺省时保持旧值，只在有变化时给出');
  buf.writeln('- event 行可多行，每行一个事件变更');
  buf.writeln('- activate 需要事件节奏到期（本轮事件机会：到期）');
  buf.writeln('- suspicion_updates 是 JSON 数组（可空/省略）：单条 change 截到 ±20，'
      '只登记正增量（"被注意到"的事实）；reason ≤100 字；素材只能来自公开流');
  buf.writeln('- suspicion_updates 不是 JSON 或解析失败时整包跳过（不影响其他字段），'
      '错名（target 无法归一）只跳过该条');

  return buf.toString();
}

/// 构造导演 Agent 的**回合槽** user 消息前导（C13 双槽布局：易变段整体
/// 后移回合末，不破坏 system 稳定前缀）。
///
/// 段序对齐 thespis turnContext（lore, worldState, cursor, checkpoint,
/// plan, echo）+ muse 特有段（cadence/brief）：
/// 事件节奏 → 私密规划（B6 截断，theater 省略）→ 可见简报 → 世界状态 →
/// 世界游标 → 更早剧情梗概（C12）→ 旧史回响（C11，已渲染）。
/// [echoBlock] 由调用方用 searchHistory 渲染（纯文本，空命中为空串）。
String buildDirectorAgentTurnContext(
  DirectorConfig config, {
  String echoBlock = '',
  List<SuspicionEntry> suspicionEntries = const [],
  Map<String, String> idToName = const {},
  String castBlock = '',
}) {
  final buf = StringBuffer();

  // 阶段 5：主持席位（谁负责旁白和配角，谁由别的 Agent 扮演）
  if (castBlock.isNotEmpty) {
    buf.writeln(castBlock);
  }

  // cadence 状态（附录-5：公共 writer，单一文案来源）
  writeEventCadenceBlock(buf, config);

  // 当前私密规划（易变；theater 不注入；B6 护栏注入端截断）
  writeDirectorPlanBlock(buf, config, '### 当前导演私密规划');

  // 当前角色可见简报（易变）
  if (config.agentBrief.isNotEmpty) {
    buf.writeln('### 当前角色可见简报（agent_brief）');
    buf.writeln(config.agentBrief);
    buf.writeln();
  }

  // B7：世界状态投影 + 世界游标（与旧流程共用 writer）
  writeWorldStateBlock(buf, config);
  writeWorldCursorBlock(buf, config);

  // C12：更早剧情梗概（尾窗之外的全貌检查点）
  final checkpoint = formatDirectorCheckpoint(config.directorMemory);
  if (checkpoint.isNotEmpty) {
    buf.writeln(checkpoint);
    buf.writeln();
  }

  // C11：旧史回响（尾窗之外的点状检索，调用方已渲染）
  if (echoBlock.isNotEmpty) {
    buf.writeln(echoBlock);
    buf.writeln();
  }

  // M2-B4 T3：怀疑台账（导演私有调度状态：只进导演 prompt，绝不进角色轮）。
  final suspicionSection = suspicionSectionForDirector(
    suspicionEntries,
    idToName: idToName,
  );
  if (suspicionSection.isNotEmpty) {
    buf.writeln(suspicionSection);
    buf.writeln();
  }

  return buf.toString();
}

/// 构造角色可见的导演 prompt（只含可见信息，不含私密规划）。
///
/// 阶段 3 替换 [buildDirectorPrompt] 注入角色 system prompt。
/// 关键区别：
/// - **不含 directorPlan**（私密规划，物理隔离）
/// - **不含 hiddenTruth**（事件隐藏真相）
/// - **不含 <director_update> 标签说明**（角色不再产出导演更新）
/// - 只含 agentBrief + cadence 状态 + 事件 publicSummary
String buildDirectorVisiblePrompt(DirectorConfig config) {
  if (!config.enabled) return '';

  final buf = StringBuffer();
  buf.writeln('## 故事导演');
  buf.writeln();

  // Director instructions are planning inputs; only agentBrief publishes them.
  // 角色可见简报（不含私密规划）
  final brief = config.visibleBrief;
  if (brief.isNotEmpty) {
    buf.writeln('### 当前剧情简报（角色可见）');
    buf.writeln(brief);
    buf.writeln();
  }

  // Independent role projection never uses the legacy event writers.
  writeEventCadenceBlock(buf, config);
  writeDirectorPublicEventsBlock(buf, config);

  // 注意：不包含 directorPlan 私密区域
  // 注意：不包含 <director_update> 标签说明（角色不再产出导演更新）

  return buf.toString();
}

/// 运行导演 Agent。
///
/// 流程（C13 双槽布局）：
/// 1. 构造稳定槽 system prompt（身份/四源/指令/事件卡/工具/输出格式）
/// 2. 构造回合槽 user 消息（cadence/规划/简报/世界状态/游标/梗概/回响 +
///    最近剧情）——易变段整体后移，不破坏 system 缓存前缀
/// 3. 用 [runAgentLoop] 调用（可调工具检索上下文）
/// 4. 解析 <director_update> 标签
/// 5. 返回 [DirectorAgentResult]
///
/// C11 旧史回响：查询 = 本回合用户输入 + 当前游标事件，检索尾窗
/// （[directorHistoryTail]）之外的会话历史（纯函数，无工具调用）。
///
/// [llm] 导演 LLM 实例（建议用低成本模型，导演不需要太强）
/// [config] 当前导演配置
/// [gateway] 工具网关（已注册只读工具）
/// [context] 工具执行上下文（含 DB 和 sessionId）
/// [history] 完整会话历史（用于构造 user prompt 与 C11 检索；须已过滤
/// 只渲染旁路行）
/// [params] LLM 采样参数（默认 800 token，温度 0.7）
/// [maxRounds] 最大工具调用轮次（默认 3，导演不需要太多轮）
/// [secretNeedles] 全场成员卡的私密 needle（剧场模式 A5 用）：不知情模式下
/// 对导演 system prompt 跑发前断言（构造层兜底 tripwire），产出后
/// findLeakHits 记 warn。全知模式忽略本参数。
Future<DirectorAgentResult> runDirectorAgent({
  required LLMModel llm,
  required DirectorConfig config,
  required ToolGateway gateway,
  required ToolContext context,
  required List<Map<String, dynamic>> history,
  LLMParams params = const LLMParams(
      maxTokens: 800, temperature: 0.7, requireStreamTerminal: true),
  int maxRounds = 3,
  List<String> secretNeedles = const [],
  // M2-B4 T3：怀疑台账（只进导演 prompt，绝不进角色轮）。
  List<SuspicionEntry> suspicionEntries = const [],
  Map<String, String> idToName = const {},
  String castBlock = '',
  CancelToken? cancelToken,
  Future<void> Function()? beforeProvider,
}) async {
  if (cancelToken?.isCancelled ?? false) {
    return const DirectorAgentResult(
        content: '', status: DirectorRunStatus.cancelled);
  }
  final systemPrompt = buildDirectorAgentSystemPrompt(config);
  if (systemPrompt.isEmpty) {
    return const DirectorAgentResult(
        content: '', status: DirectorRunStatus.skipped);
  }

  // 剧场模式 A5：不知情导演的 system prompt 是构造产物，必须不携带任何
  // 角色私密（directorPlan/hiddenTruth/私密卡文本均已按模式剔除）。发前
  // 断言是纵深防御兜底：命中说明构造层被破坏，硬失败。
  // 注意只断言 system 稳定槽——回合槽含旧史回响/最近剧情等历史摘录，
  // 历史按 A3 口径视为公开流不扫（避免历史残留泄漏文本导致每轮硬失败）。
  if (config.isTheaterMode && secretNeedles.isNotEmpty) {
    assertNoLeak([systemPrompt], secretNeedles, label: 'director(theater)');
  }

  // C11 旧史回响：查询 = 本回合用户输入（最后一条 user 消息）+ 当前游标。
  // Avoid lastWhere's covariant orElse callback: production history can be a
  // List<Map<String, String?>>, whose runtime callback type is narrower.
  Map<String, dynamic> lastUser = const {};
  for (final message in history.reversed) {
    if (message['role']?.toString() == 'user') {
      lastUser = message;
      break;
    }
  }
  final query = [
    lastUser['content']?.toString() ?? '',
    config.currentEvent,
  ].where((s) => s.isNotEmpty).join(' ');
  final echoBlock = formatHistoryEcho(
    searchHistory(history, query,
        opts: const HistorySearchOpts(tailWindow: directorHistoryTail)),
  );

  // 回合槽：易变段前导 + 最近剧情 + 指令
  final turnContext = buildDirectorAgentTurnContext(
    config,
    echoBlock: echoBlock,
    suspicionEntries: suspicionEntries,
    idToName: idToName,
    castBlock: castBlock,
  );
  final recentMessages = history.length > directorHistoryTail
      ? history.sublist(history.length - directorHistoryTail)
      : history;
  final buf = StringBuffer();
  if (turnContext.isNotEmpty) {
    buf.writeln(turnContext);
  }
  buf.writeln('### 最近剧情');
  if (recentMessages.isEmpty) {
    buf.writeln('（暂无历史消息，这是开场。）');
  } else {
    for (final msg in recentMessages) {
      final role = msg['role']?.toString() ?? 'unknown';
      final content = msg['content']?.toString() ?? '';
      if (role == 'user') {
        buf.writeln('[用户] $content');
      } else if (role == 'assistant') {
        buf.writeln('[角色] $content');
      }
    }
  }
  buf.writeln();
  buf.writeln('请结合以上当前状态与最近剧情，评估当前剧情走向，'
      '决定是否需要更新规划、简报或事件状态。');
  buf.writeln('在回复末尾输出 <director_update> 标签。');

  final messages = <Map<String, dynamic>>[
    {'role': 'system', 'content': systemPrompt},
    {'role': 'user', 'content': buf.toString()},
  ];

  final result = await runAgentLoop(
    llm: llm,
    messages: messages,
    gateway: gateway,
    role: AgentRole.director,
    context: context,
    params: params,
    maxRounds: maxRounds,
    cancelToken: cancelToken,
    beforeProvider: beforeProvider,
  );

  if (cancelToken?.isCancelled ?? false) {
    return const DirectorAgentResult(
        content: '', status: DirectorRunStatus.cancelled);
  }

  // 解析 <director_update> 标签
  final update = parseDirectorUpdate(result.content);

  // 剧场模式 A5：产出后泄漏 warn（非阻断）——不知情导演从历史公开流的
  // 泄漏残留里摘抄私密时留痕。全知模式导演合法引用私密，不扫描。
  final leakWarnings = config.isTheaterMode
      ? leakWarningIds(findLeakHits(result.content, secretNeedles).length)
      : const <String>[];
  if (leakWarnings.isNotEmpty) {
    developer.log(
        'privacy_leak category=director_output count=${leakWarnings.length}',
        name: 'muse.core.isolation',
        level: 900); // WARNING
  }

  return DirectorAgentResult(
    content: result.content,
    status: update != null && update.hasAgentBrief && !result.truncated
        ? DirectorRunStatus.success
        : DirectorRunStatus.invalidOutput,
    update: update,
    usage: result.totalUsage,
    truncated: result.truncated,
    leakWarnings: leakWarnings,
  );
}
