// 故事导演系统（参考 denova internal/interactive/director*.go）。
//
// 职责：管理事件卡包、导演运行策略、导演 prompt 注入。
// 引擎层纯逻辑，不依赖 Flutter UI。
library;

import 'dart:convert';
import 'dart:developer' as developer;

import 'director_default_pack.dart';
import 'director_trpg_core_pack.dart';
import 'director_urban_core_pack.dart';
import 'director_western_fantasy_core_pack.dart';
import 'director_apocalypse_core_pack.dart';
import 'director_xiuxian_core_pack.dart';
import 'director_xuanhuan_core_pack.dart';

// ── 常量 ──

const defaultDirectorIntervalTurns = 3;

/// 默认事件评审间隔（回合数）。对齐 denova review_interval=4。
const defaultDirectorReviewInterval = 4;

/// 蓝图字数护栏（denova BranchPlan 护栏版，对齐 thespis DIRECTOR_PLAN_MAX_CHARS）：
/// 注入截断与 plan 超长拒收共用同一口径。plan 是整篇替换通道——超长拒收
/// 保留旧蓝图，不做注入式截断（截断会静默改写规划语义）；注入端（prompt
/// 里的旧蓝图段）超长才截断并提示模型整篇替换。
const directorPlanMaxChars = 4000;

/// 世界游标单字段截断（对齐 thespis parse 侧口径：event 200 / location 100）。
const directorCursorEventMaxChars = 200;
const directorCursorLocationMaxChars = 100;

enum DirectorRunMode { onDemand, manual, interval }

/// 导演知识模式（剧场模式 A5：会话级全知/不知情开关）。
///
/// - [omniscient]（缺省 = denova 模式，现状行为）：导演可见 directorPlan /
///   事件 hiddenTruth 等私密规划。
/// - [theater]（剧场模式）：导演只读公开流——角色私密卡、事件隐藏真相、
///   私密蓝图对导演「不存在」；不读也不写 directorPlan。两种模式数据
///   互不污染：切回全知时旧私密蓝图完好。
enum DirectorKnowledgeMode { omniscient, theater }

// ── 导演运行策略 ──

class DirectorRunPolicy {
  final DirectorRunMode mode;
  final int intervalTurns; // 仅 interval 模式使用

  const DirectorRunPolicy({
    this.mode = DirectorRunMode.onDemand,
    this.intervalTurns = defaultDirectorIntervalTurns,
  });

  static DirectorRunPolicy normalize(DirectorRunPolicy policy) {
    if (policy.mode == DirectorRunMode.interval && policy.intervalTurns <= 0) {
      return DirectorRunPolicy(
        mode: DirectorRunMode.interval,
        intervalTurns: defaultDirectorIntervalTurns,
      );
    }
    return policy;
  }

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        if (mode == DirectorRunMode.interval) 'interval_turns': intervalTurns,
      };

  factory DirectorRunPolicy.fromJson(Map<String, dynamic> json) {
    final modeStr = json['mode'] as String? ?? 'on_demand';
    return DirectorRunPolicy(
      mode: _parseRunMode(modeStr),
      intervalTurns: (json['interval_turns'] as num?)?.toInt() ?? 0,
    );
  }
}

DirectorRunMode _parseRunMode(String s) {
  switch (s) {
    case 'manual':
      return DirectorRunMode.manual;
    case 'interval':
      return DirectorRunMode.interval;
    default:
      return DirectorRunMode.onDemand;
  }
}

/// 解析导演知识模式（缺省/未知值 → 全知，向后兼容旧数据）。
DirectorKnowledgeMode parseDirectorKnowledgeMode(String? s) {
  switch (s) {
    case 'theater':
      return DirectorKnowledgeMode.theater;
    default:
      return DirectorKnowledgeMode.omniscient;
  }
}

/// 判断导演是否应在当前回合后运行。
bool shouldDirectorRun({
  required DirectorRunPolicy policy,
  required int committedTurns,
  String planStatus = 'running',
  bool materialUpdate = false,
  bool eventDue = false,
}) {
  switch (policy.mode) {
    case DirectorRunMode.manual:
      return false;
    case DirectorRunMode.onDemand:
      // 对齐 denova：materialUpdate / eventDue / waiting_opening 均触发导演运行。
      return materialUpdate || eventDue || planStatus == 'waiting_opening';
    case DirectorRunMode.interval:
      if (committedTurns <= 0) return false;
      return committedTurns % policy.intervalTurns == 0;
  }
}

// ── 导演事件卡 ──

enum DirectorEventStatus { available, active, planted, resolved, abandoned }

class DirectorEvent {
  final String id;
  final String name;
  final String category;
  final DirectorEventStatus status;
  final bool enabled;
  final String summary;
  final String publicSummary;
  final String hiddenTruth;
  final String template;
  final String normalizedTrigger;
  final String intensity;
  final List<String> requiredForeshadowing;
  final String payoffTarget;
  final String reward;
  final String cost;
  final String failureLevel;
  final List<String> compatibleGenres;
  final List<String> incompatibleStateFlags;
  final String directorInstructionNote;
  final String descriptionMarkdown;
  final String packId;

  const DirectorEvent({
    required this.id,
    this.name = '',
    this.category = '',
    this.status = DirectorEventStatus.available,
    this.enabled = true,
    this.summary = '',
    this.publicSummary = '',
    this.hiddenTruth = '',
    this.template = '',
    this.normalizedTrigger = '',
    this.intensity = 'medium',
    this.requiredForeshadowing = const [],
    this.payoffTarget = '',
    this.reward = '',
    this.cost = '',
    this.failureLevel = '',
    this.compatibleGenres = const [],
    this.incompatibleStateFlags = const [],
    this.directorInstructionNote = '',
    this.descriptionMarkdown = '',
    this.packId = 'default',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category,
        'status': status.name,
        'enabled': enabled,
        'summary': summary,
        'public_summary': publicSummary,
        'hidden_truth': hiddenTruth,
        'template': template,
        'normalized_trigger': normalizedTrigger,
        'intensity': intensity,
        'required_foreshadowing': requiredForeshadowing,
        'payoff_target': payoffTarget,
        'reward': reward,
        'cost': cost,
        'failure_level': failureLevel,
        'compatible_genres': compatibleGenres,
        'incompatible_state_flags': incompatibleStateFlags,
        'director_instruction_note': directorInstructionNote,
        'description_markdown': descriptionMarkdown,
        'pack_id': packId,
      };

  factory DirectorEvent.fromJson(Map<String, dynamic> json) {
    return DirectorEvent(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      category: json['category'] as String? ?? '',
      status: _parseEventStatus(json['status'] as String?),
      enabled: json['enabled'] as bool? ?? true,
      summary: json['summary'] as String? ?? '',
      publicSummary: json['public_summary'] as String? ?? '',
      hiddenTruth: json['hidden_truth'] as String? ?? '',
      template: json['template'] as String? ?? '',
      normalizedTrigger: json['normalized_trigger'] as String? ?? '',
      intensity: json['intensity'] as String? ?? 'medium',
      requiredForeshadowing: (json['required_foreshadowing'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      payoffTarget: json['payoff_target'] as String? ?? '',
      reward: json['reward'] as String? ?? '',
      cost: json['cost'] as String? ?? '',
      failureLevel: json['failure_level'] as String? ?? '',
      compatibleGenres: (json['compatible_genres'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      incompatibleStateFlags:
          (json['incompatible_state_flags'] as List<dynamic>?)
                  ?.map((e) => e.toString())
                  .toList() ??
              const [],
      directorInstructionNote:
          json['director_instruction_note'] as String? ?? '',
      descriptionMarkdown: json['description_markdown'] as String? ?? '',
      packId: json['pack_id'] as String? ?? 'default',
    );
  }

  DirectorEvent copyWith({
    String? id,
    String? name,
    String? category,
    DirectorEventStatus? status,
    bool? enabled,
    String? summary,
    String? publicSummary,
    String? hiddenTruth,
    String? template,
    String? normalizedTrigger,
    String? intensity,
    List<String>? requiredForeshadowing,
    String? payoffTarget,
    String? reward,
    String? cost,
    String? failureLevel,
    List<String>? compatibleGenres,
    List<String>? incompatibleStateFlags,
    String? directorInstructionNote,
    String? descriptionMarkdown,
    String? packId,
  }) {
    return DirectorEvent(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      status: status ?? this.status,
      enabled: enabled ?? this.enabled,
      summary: summary ?? this.summary,
      publicSummary: publicSummary ?? this.publicSummary,
      hiddenTruth: hiddenTruth ?? this.hiddenTruth,
      template: template ?? this.template,
      normalizedTrigger: normalizedTrigger ?? this.normalizedTrigger,
      intensity: intensity ?? this.intensity,
      requiredForeshadowing:
          requiredForeshadowing ?? this.requiredForeshadowing,
      payoffTarget: payoffTarget ?? this.payoffTarget,
      reward: reward ?? this.reward,
      cost: cost ?? this.cost,
      failureLevel: failureLevel ?? this.failureLevel,
      compatibleGenres: compatibleGenres ?? this.compatibleGenres,
      incompatibleStateFlags:
          incompatibleStateFlags ?? this.incompatibleStateFlags,
      directorInstructionNote:
          directorInstructionNote ?? this.directorInstructionNote,
      descriptionMarkdown: descriptionMarkdown ?? this.descriptionMarkdown,
      packId: packId ?? this.packId,
    );
  }
}

DirectorEventStatus _parseEventStatus(String? s) {
  switch (s) {
    case 'active':
      return DirectorEventStatus.active;
    case 'planted':
      return DirectorEventStatus.planted;
    case 'resolved':
      return DirectorEventStatus.resolved;
    case 'abandoned':
      return DirectorEventStatus.abandoned;
    default:
      return DirectorEventStatus.available;
  }
}

// ── 导演配置（会话级） ──

class DirectorConfig {
  final bool enabled;
  final DirectorRunPolicy runPolicy;
  final List<DirectorEvent> events;
  final String directorContent; // 用户自定义导演指令
  final String planStatus; // waiting_opening | running | ready | skipped
  final String planSummary; // 当前导演计划摘要（向后兼容）
  final int lastRunTurn; // 上次导演运行的回合数
  // cadence 调度（对齐 denova event_opportunity）。
  final int turnsSinceReview; // 自上次事件评审以来的回合数
  final int reviewInterval; // 事件评审间隔（回合数）
  // 信息隔离（对齐 denova director.md / agent-brief.md）。
  final String directorPlan; // 导演私密规划（含隐藏真相/伏笔，不注入角色可见区域）
  final String agentBrief; // 角色可见简报（只含角色当前可感知的信息）
  // 剧场模式 A5：全知/不知情会话级开关（缺省全知 = 现状行为）。
  final DirectorKnowledgeMode knowledgeMode;
  // B7 世界状态与游标（对齐 thespis world_state / worldCursor）。
  // world_state 是导演维护的「现状投影摘要」（≤200 字要点式，来源于公开流，
  // 不是历史真相也不是未来意图）；游标是「此刻锚点」。都随 runtime.director
  // 持久化（缺省键不产生）并自动进故事线快照。
  final String worldState;
  final String currentEvent; // 当前事件（每回合更新；空 = 无游标）
  final String currentLocation; // 当前地点（仅变化时更新）
  // C12 导演剧情梗概（旧史检查点，对齐 thespis directorMemory）：
  // 尾窗之外故事全貌的压缩摘要（公开流中立视角），与旧史回响检索互补
  // （全貌 vs 点状）；旧史覆盖 = 检查点 ∪ 尾窗无死角。
  final String directorMemory;
  final int directorMemoryWatermark; // 上次压缩覆盖到的消息条数（0 = 从未压缩）
  // D15 作者舞台指令（对齐 thespis directorNotes）：幕后作者对场面的调度
  // 要求（节奏/氛围/谁做什么/铺垫什么），注入导演 prompt。作者全知——
  // 保存时做 warn 级泄漏扫描；theater 模式下随 system 进发前断言覆盖面
  // （notes 混入私密即硬失败，与 directorContent 同口径）。
  final String authorNotes;
  // M2-B4 T3 怀疑台账 + 已揭示真相（runtime.director 子键 suspicion /
  // revealed_truths）：导演私有调度状态。怀疑只进导演 prompt，绝不进角色轮；
  // 真相文本绝不进公开流，只按知情者注入角色轮。配置层不可见（缺省键不产生）。
  final List<SuspicionEntryLite> suspicion;
  final List<RevealedTruthLite> revealedTruths;

  const DirectorConfig({
    this.enabled = false,
    this.runPolicy = const DirectorRunPolicy(),
    this.events = const [],
    this.directorContent = '',
    this.planStatus = 'waiting_opening',
    this.planSummary = '',
    this.lastRunTurn = 0,
    this.turnsSinceReview = 0,
    this.reviewInterval = defaultDirectorReviewInterval,
    this.directorPlan = '',
    this.agentBrief = '',
    this.knowledgeMode = DirectorKnowledgeMode.omniscient,
    this.worldState = '',
    this.currentEvent = '',
    this.currentLocation = '',
    this.directorMemory = '',
    this.directorMemoryWatermark = 0,
    this.authorNotes = '',
    this.suspicion = const [],
    this.revealedTruths = const [],
  });

  /// 是否处于不知情（剧场）模式。
  bool get isTheaterMode => knowledgeMode == DirectorKnowledgeMode.theater;

  /// 本轮是否有事件机会（cadence 到期）。
  bool get eventDue => turnsSinceReview >= reviewInterval;

  /// Only the explicitly public field is suitable for character injection.
  String get visibleBrief => agentBrief;

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'run_policy': runPolicy.toJson(),
        'events': events.map((e) => e.toJson()).toList(),
        'director_content': directorContent,
        'plan_status': planStatus,
        'plan_summary': planSummary,
        'last_run_turn': lastRunTurn,
        'turns_since_review': turnsSinceReview,
        'review_interval': reviewInterval,
        'director_plan': directorPlan,
        'agent_brief': agentBrief,
        // 「缺省键不产生」：全知是缺省，只有剧场模式才落键（thespis 纪律）。
        if (isTheaterMode) 'director_mode': knowledgeMode.name,
        // B7：世界状态与游标（缺省键不产生——空串不落键，旧快照保持干净）。
        if (worldState.isNotEmpty) 'world_state': worldState,
        if (currentEvent.isNotEmpty) 'current_event': currentEvent,
        if (currentLocation.isNotEmpty) 'current_location': currentLocation,
        // C12：导演剧情梗概 + 压缩水位（缺省键不产生）。
        if (directorMemory.isNotEmpty) 'director_memory': directorMemory,
        if (directorMemoryWatermark > 0)
          'director_memory_watermark': directorMemoryWatermark,
        // D15：作者舞台指令（缺省键不产生）。
        if (authorNotes.isNotEmpty) 'author_notes': authorNotes,
        // M2-B4 T3：怀疑台账 + 已揭示真相（缺省键不产生——空台账不落键）。
        if (suspicion.isNotEmpty)
          'suspicion': [for (final e in suspicion) e.toJson()],
        if (revealedTruths.isNotEmpty)
          'revealed_truths': [for (final t in revealedTruths) t.toJson()],
      };

  factory DirectorConfig.fromJson(Map<String, dynamic> json) {
    return DirectorConfig(
      enabled: json['enabled'] as bool? ?? false,
      runPolicy: json['run_policy'] != null
          ? DirectorRunPolicy.fromJson(
              json['run_policy'] as Map<String, dynamic>)
          : const DirectorRunPolicy(),
      events: (json['events'] as List<dynamic>?)
              ?.map((e) => DirectorEvent.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      directorContent: json['director_content'] as String? ?? '',
      planStatus: json['plan_status'] as String? ?? 'waiting_opening',
      planSummary: json['plan_summary'] as String? ?? '',
      lastRunTurn: (json['last_run_turn'] as num?)?.toInt() ?? 0,
      turnsSinceReview: (json['turns_since_review'] as num?)?.toInt() ?? 0,
      reviewInterval: (json['review_interval'] as num?)?.toInt() ??
          defaultDirectorReviewInterval,
      directorPlan: json['director_plan'] as String? ?? '',
      agentBrief: json['agent_brief'] as String? ?? '',
      knowledgeMode:
          parseDirectorKnowledgeMode(json['director_mode'] as String?),
      worldState: json['world_state'] as String? ?? '',
      currentEvent: json['current_event'] as String? ?? '',
      currentLocation: json['current_location'] as String? ?? '',
      directorMemory: json['director_memory'] as String? ?? '',
      directorMemoryWatermark:
          (json['director_memory_watermark'] as num?)?.toInt() ?? 0,
      authorNotes: json['author_notes'] as String? ?? '',
      suspicion: _parseSuspicionLite(json['suspicion']),
      revealedTruths: _parseRevealedTruthsLite(json['revealed_truths']),
    );
  }

  DirectorConfig copyWith({
    bool? enabled,
    DirectorRunPolicy? runPolicy,
    List<DirectorEvent>? events,
    String? directorContent,
    String? planStatus,
    String? planSummary,
    int? lastRunTurn,
    int? turnsSinceReview,
    int? reviewInterval,
    String? directorPlan,
    String? agentBrief,
    DirectorKnowledgeMode? knowledgeMode,
    String? worldState,
    String? currentEvent,
    String? currentLocation,
    String? directorMemory,
    int? directorMemoryWatermark,
    String? authorNotes,
    List<SuspicionEntryLite>? suspicion,
    List<RevealedTruthLite>? revealedTruths,
  }) {
    return DirectorConfig(
      enabled: enabled ?? this.enabled,
      runPolicy: runPolicy ?? this.runPolicy,
      events: events ?? this.events,
      directorContent: directorContent ?? this.directorContent,
      planStatus: planStatus ?? this.planStatus,
      planSummary: planSummary ?? this.planSummary,
      lastRunTurn: lastRunTurn ?? this.lastRunTurn,
      turnsSinceReview: turnsSinceReview ?? this.turnsSinceReview,
      reviewInterval: reviewInterval ?? this.reviewInterval,
      directorPlan: directorPlan ?? this.directorPlan,
      agentBrief: agentBrief ?? this.agentBrief,
      knowledgeMode: knowledgeMode ?? this.knowledgeMode,
      worldState: worldState ?? this.worldState,
      currentEvent: currentEvent ?? this.currentEvent,
      currentLocation: currentLocation ?? this.currentLocation,
      directorMemory: directorMemory ?? this.directorMemory,
      directorMemoryWatermark:
          directorMemoryWatermark ?? this.directorMemoryWatermark,
      authorNotes: authorNotes ?? this.authorNotes,
      suspicion: suspicion ?? this.suspicion,
      revealedTruths: revealedTruths ?? this.revealedTruths,
    );
  }
}

// ── M2-B4 T3 怀疑台账 + 真相揭示的 DirectorConfig 轻量承载 ─────────────────
// director.dart 不 import suspicion.dart（两层同为引擎纯函数，防互相 import
// 成环）：这里是字段同构的 lite 结构，toJson/fromJson 与原类型键对齐
// （targetId/value/reason/updatedAt；charId/text/how/knowers/at），
// directorRuntimeJson 全量提取保证 writeDirectorRuntime 不抹本键。

/// SuspicionEntry 的 lite 镜像（键与原类型 toJson 对齐）。
class SuspicionEntryLite {
  final String targetId;
  final int value;
  final String reason;
  final int updatedAt;

  const SuspicionEntryLite({
    required this.targetId,
    required this.value,
    this.reason = '',
    this.updatedAt = 0,
  });

  Map<String, dynamic> toJson() => {
        'targetId': targetId,
        'value': value,
        if (reason.isNotEmpty) 'reason': reason,
        'updatedAt': updatedAt,
      };

  factory SuspicionEntryLite.fromJson(Map<String, dynamic> json) {
    var value = (json['value'] as num?)?.toInt() ?? 0;
    if (value < 0) value = 0;
    if (value > 100) value = 100;
    return SuspicionEntryLite(
      targetId: json['targetId'] as String? ?? '',
      value: value,
      reason: json['reason'] as String? ?? '',
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// RevealedTruth 的 lite 镜像（键与原类型 toJson 对齐）。
class RevealedTruthLite {
  final String charId;
  final String text;
  final String how;
  final List<String> knowers;
  final int at;

  const RevealedTruthLite({
    required this.charId,
    required this.text,
    required this.how,
    required this.knowers,
    this.at = 0,
  });

  Map<String, dynamic> toJson() => {
        'charId': charId,
        'text': text,
        'how': how,
        'knowers': [...knowers],
        'at': at,
      };

  factory RevealedTruthLite.fromJson(Map<String, dynamic> json) {
    final rawKnowers = json['knowers'];
    final knowers = rawKnowers is List
        ? rawKnowers
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .take(6)
            .toList()
        : <String>[];
    return RevealedTruthLite(
      charId: json['charId'] as String? ?? '',
      text: json['text'] as String? ?? '',
      how: json['how'] as String? ?? '',
      knowers: knowers,
      at: (json['at'] as num?)?.toInt() ?? 0,
    );
  }
}

List<SuspicionEntryLite> _parseSuspicionLite(dynamic raw) {
  if (raw is! List) return const [];
  final out = <SuspicionEntryLite>[];
  for (final item in raw) {
    if (item is! Map) continue;
    try {
      out.add(SuspicionEntryLite.fromJson(Map<String, dynamic>.from(item)));
    } catch (_) {
      continue;
    }
  }
  return out;
}

List<RevealedTruthLite> _parseRevealedTruthsLite(dynamic raw) {
  if (raw is! List) return const [];
  final out = <RevealedTruthLite>[];
  for (final item in raw) {
    if (item is! Map) continue;
    try {
      out.add(RevealedTruthLite.fromJson(Map<String, dynamic>.from(item)));
    } catch (_) {
      continue;
    }
  }
  return out;
}

// ── 事件卡包加载（数据见 director_*_pack.dart） ──

/// 默认事件卡包（22 种，对齐 denova default.json，含 descriptionMarkdown）。
List<DirectorEvent> defaultDirectorEventTemplates() => defaultPackEvents();

/// 所有事件卡包（7 包 68 事件，对齐 denova）。
List<DirectorEvent> allDirectorEventTemplates() => [
      ...defaultPackEvents(),
      ...trpgCorePackEvents(),
      ...urbanCorePackEvents(),
      ...westernFantasyCorePackEvents(),
      ...apocalypseCorePackEvents(),
      ...xiuxianCorePackEvents(),
      ...xuanhuanCorePackEvents(),
    ];

/// 事件包元信息（用于 UI 展示与勾选）。
class DirectorEventPack {
  final String id;
  final String name;
  final String description;
  const DirectorEventPack({
    required this.id,
    required this.name,
    required this.description,
  });
}

/// 7 个事件包的元信息（用于 UI 勾选列表）。
List<DirectorEventPack> allDirectorEventPacks() => const [
      DirectorEventPack(
          id: 'default',
          name: '默认事件包',
          description: '通用剧情事件（打脸反转/伏笔/感情推进等 22 种）'),
      DirectorEventPack(
          id: 'trpg-core', name: 'TRPG 核心', description: '检定/战斗/任务相关事件（8 种）'),
      DirectorEventPack(
          id: 'urban-core', name: '都市核心', description: '现代都市背景事件（7 种）'),
      DirectorEventPack(
          id: 'western-fantasy-core',
          name: '西幻核心',
          description: '西方奇幻背景事件（8 种）'),
      DirectorEventPack(
          id: 'apocalypse-core', name: '末世核心', description: '末世生存背景事件（8 种）'),
      DirectorEventPack(
          id: 'xiuxian-core', name: '修仙核心', description: '修仙背景事件（8 种）'),
      DirectorEventPack(
          id: 'xuanhuan-core', name: '玄幻核心', description: '玄幻背景事件（7 种）'),
    ];

/// 根据选中的事件包 ID 列表，同步 DirectorConfig.events。
/// - 保留已有事件的状态（available/active/resolved 等），避免重置 LLM 推进过的事件。
/// - 新增选中包中尚未存在的事件（status=available）。
/// - 移除未选中包的事件（除非已被 LLM 激活——active 状态的事件不移除，避免剧情断裂）。
List<DirectorEvent> syncEventsFromPacks(
  List<DirectorEvent> existingEvents,
  List<String> selectedPackIds,
) {
  if (selectedPackIds.isEmpty) return existingEvents;
  final allTemplates = allDirectorEventTemplates();
  final existingById = {for (final e in existingEvents) e.id: e};
  final result = <DirectorEvent>[];
  // 1) 从模板添加选中包的事件（保留已有状态）
  for (final tmpl in allTemplates) {
    if (!selectedPackIds.contains(tmpl.packId)) continue;
    final existing = existingById[tmpl.id];
    if (existing != null) {
      // 保留 LLM 推进的状态，但更新模板字段（summary/descriptionMarkdown 等）
      result.add(DirectorEvent(
        id: existing.id,
        name: tmpl.name,
        category: tmpl.category,
        intensity: tmpl.intensity,
        summary: tmpl.summary,
        publicSummary: tmpl.publicSummary,
        descriptionMarkdown: tmpl.descriptionMarkdown,
        packId: tmpl.packId,
        enabled: existing.enabled,
        status: existing.status,
        directorInstructionNote: existing.directorInstructionNote,
      ));
    } else {
      // 新事件，默认 available
      result.add(tmpl.copyWith(status: DirectorEventStatus.available));
    }
  }
  // 2) 保留 active/resolved 状态的事件（即使其包未被选中，避免剧情断裂）；
  //    编剧台自定义事件（packId=custom）始终保留——自定义卡不属于任何
  //    模板包，不随勾选变化（D15 2a）。
  for (final e in existingEvents) {
    if (e.status == DirectorEventStatus.active ||
        e.status == DirectorEventStatus.resolved ||
        e.packId == 'custom') {
      if (!result.any((r) => r.id == e.id)) {
        result.add(e);
      }
    }
  }
  return result;
}

// ── 导演 Prompt 构造 ──

/// 事件节奏（cadence）区块（附录-5：三处 prompt 文案单一来源，防漂移）。
/// 对齐 denova event_opportunity。
void writeEventCadenceBlock(StringBuffer buf, DirectorConfig config) {
  buf.writeln('### 事件节奏');
  if (config.eventDue) {
    buf.writeln('本轮事件机会：到期——可以激活或推进事件。');
  } else {
    final remaining = config.reviewInterval - config.turnsSinceReview;
    buf.writeln('本轮事件机会：未到期（剩 $remaining 回合）——不要激活新事件，仅可推进已激活事件。');
  }
  buf.writeln();
}

/// 进行中的事件区块（publicSummary + descriptionMarkdown + 导演备注，
/// 不含 hiddenTruth）。
void writeActiveEventsBlock(StringBuffer buf, DirectorConfig config) {
  final activeEvents = config.events
      .where((e) => e.enabled && e.status == DirectorEventStatus.active)
      .toList();
  if (activeEvents.isEmpty) return;
  buf.writeln('### 进行中的事件');
  for (final event in activeEvents) {
    buf.writeln('- **${event.name}**：${event.publicSummary}');
    if (event.descriptionMarkdown.isNotEmpty) {
      buf.writeln();
      buf.writeln(event.descriptionMarkdown);
    }
    if (event.directorInstructionNote.isNotEmpty) {
      buf.writeln();
      buf.writeln('导演备注：${event.directorInstructionNote}');
    }
    buf.writeln();
  }
}

/// 可用事件卡区块（仅 summary，不含 hiddenTruth）。
void writeAvailableEventsBlock(StringBuffer buf, DirectorConfig config) {
  final availableEvents = config.events
      .where((e) => e.enabled && e.status == DirectorEventStatus.available)
      .toList();
  if (availableEvents.isEmpty) return;
  buf.writeln('### 可用事件卡');
  for (final event in availableEvents) {
    buf.writeln('- **${event.name}**（${event.category}）：${event.summary}');
  }
  buf.writeln();
}

/// Independent role allowlist: explicit public content and shipped descriptions.
/// Custom/legacy summaries and notes remain director-only. Legacy writers above
/// intentionally retain their existing co-director semantics.
void writeDirectorPublicEventsBlock(StringBuffer buf, DirectorConfig config) {
  final templates = allDirectorEventTemplates();
  for (final status in [
    DirectorEventStatus.active,
    DirectorEventStatus.available
  ]) {
    final events = config.events.where((e) => e.enabled && e.status == status);
    if (events.isEmpty) continue;
    buf.writeln(
        status == DirectorEventStatus.active ? '### 进行中的事件' : '### 可用事件卡');
    for (final event in events) {
      if (event.publicSummary.trim().isEmpty) continue;
      buf.writeln(
          '- **${event.name}**（${event.category}）：${event.publicSummary}');
      if (event.descriptionMarkdown.isNotEmpty &&
          templates.any((template) =>
              template.id == event.id &&
              template.packId == event.packId &&
              template.descriptionMarkdown == event.descriptionMarkdown)) {
        buf.writeln(event.descriptionMarkdown);
      }
    }
    buf.writeln();
  }
}

/// 按字符数截断（末尾落在 UTF-16 代理对内则回退一步，避免拆散 Emoji）。
String truncateByChars(String s, int maxChars) {
  if (s.length <= maxChars) return s;
  var end = maxChars;
  while (end > 0 &&
      s.codeUnitAt(end - 1) >= 0xD800 &&
      s.codeUnitAt(end - 1) <= 0xDBFF) {
    end--;
  }
  return s.substring(0, end);
}

/// 信息四源认识论区块（B8，对齐 thespis DIRECTOR_SYSTEM）。
/// 剧场模式（A5）下蓝图通道整体关闭，蓝图一条省略；秘密禁令由 A5 自身的
/// 「不知情模式」段承担，不在此重复。
void writeEpistemologyBlock(StringBuffer buf, DirectorConfig config) {
  buf.writeln('### 信息四源（不得混淆）');
  buf.writeln('- 公开剧情流 = 唯一的历史真相；');
  buf.writeln('- 当前世界状态 = 你对现状的投影摘要，与公开流冲突时以公开流为准；');
  if (!config.isTheaterMode) {
    buf.writeln('- 剧情蓝图 = 未来意图（你的规划），绝不是已发生的事实；');
  }
  buf.writeln('- 世界观与相关设定 = 稳定正典。');
  buf.writeln();
}

/// 世界状态（投影摘要）区块（B7，对齐 thespis worldState 段）。
void writeWorldStateBlock(StringBuffer buf, DirectorConfig config) {
  buf.writeln('### 当前世界状态（你此前沉淀的要点）');
  buf.writeln(config.worldState.isNotEmpty ? config.worldState : '（暂无，这是开局）');
  buf.writeln('（以上为投影摘要：与公开流冲突时，以公开流为准。）');
  buf.writeln();
}

/// 世界游标（此刻锚点）区块（B7，对齐 thespis worldCursor 段）。
/// 事件为空 = 无游标，整段省略；地点为空只省地点行。
void writeWorldCursorBlock(StringBuffer buf, DirectorConfig config) {
  if (config.currentEvent.isEmpty) return;
  buf.writeln('### 世界游标（此刻锚点）');
  buf.writeln('当前事件：${config.currentEvent}');
  if (config.currentLocation.isNotEmpty) {
    buf.writeln('当前地点：${config.currentLocation}');
  }
  buf.writeln();
}

/// 导演私密规划注入区块（B6 护栏注入端）：超长截断并提示整篇替换。
/// [header] 由调用方传入（旧流程/独立导演轮措辞不同）。
void writeDirectorPlanBlock(
    StringBuffer buf, DirectorConfig config, String header) {
  if (config.isTheaterMode || config.directorPlan.isEmpty) return;
  buf.writeln(header);
  final overlong = config.directorPlan.length > directorPlanMaxChars;
  buf.writeln(overlong
      ? truncateByChars(config.directorPlan, directorPlanMaxChars)
      : config.directorPlan);
  if (overlong) {
    buf.writeln('（过长已截断：可用 plan 整篇替换为精简版）');
  }
  buf.writeln();
}

/// 输出标签可用字段说明（B6/B7：双流程共用同一份，防漂移）。
void writeDirectorOutputFormatLine(StringBuffer buf, DirectorConfig config) {
  buf.writeln('导演在每回合后评估剧情走向，可以激活、推进或回收事件。');
  buf.writeln('在回复末尾用 <director_update> 标签输出导演更新（可选）。');
  final fields = <String>[
    'brief（角色可见简报）',
    'world_state（世界状态要点，无变化可省略）',
    'current_event（当前事件，每回合更新）',
    'current_location（当前地点，仅变化时给出）',
    if (!config.isTheaterMode) 'plan（私密规划）',
    'event: <id> <action> <note>',
    // M2-B4 T3：怀疑增量（JSON 数组；解析失败整包跳过）。
    'suspicion_updates（JSON 数组，可选；素材只能来自公开流）',
  ];
  buf.writeln('标签内可用字段：${fields.join('、')}。');
}

/// 构建导演 prompt 注入到系统提示词中。
///
/// 信息隔离（对齐 denova director.md / agent-brief.md）：
/// - agentBrief（可见简报）注入"角色可见"区域，角色可据此演绎。
/// - directorPlan（私密规划）注入"导演私密"区域，标注"角色不应在叙事中表现出知道这些信息"。
/// - 活跃事件只注入 publicSummary 和 descriptionMarkdown（写作指南），不注入 hiddenTruth。
String buildDirectorPrompt(DirectorConfig config) {
  if (!config.enabled) return '';

  final buf = StringBuffer();
  buf.writeln('## 故事导演');
  buf.writeln();

  if (config.directorContent.isNotEmpty) {
    buf.writeln('### 导演指令');
    buf.writeln(config.directorContent);
    buf.writeln();
  }

  // ── 角色可见区域 ──
  // agentBrief（可见简报）：只含角色当前可感知的信息。
  // 向后兼容：agentBrief 为空时用 planSummary。
  final brief =
      config.agentBrief.isNotEmpty ? config.agentBrief : config.planSummary;
  if (brief.isNotEmpty) {
    buf.writeln('### 当前剧情简报（角色可见）');
    buf.writeln(brief);
    buf.writeln();
  }

  // cadence 状态 + 事件渲染（附录-5：公共 writer，单一文案来源）
  // B7/B8：信息四源 + 世界状态投影 + 世界游标进旧流程（角色兼任导演）——
  // 与独立导演轮共用同一组 writer，双保险不分叉。
  writeEpistemologyBlock(buf, config);
  writeWorldStateBlock(buf, config);
  writeWorldCursorBlock(buf, config);
  writeEventCadenceBlock(buf, config);
  // 活跃事件（注入完整 descriptionMarkdown 长文档，指导 LLM 推进事件）
  writeActiveEventsBlock(buf, config);
  // 可用事件（供导演选择激活）
  writeAvailableEventsBlock(buf, config);

  // ── 导演私密区域 ──
  // directorPlan（私密规划）：含隐藏真相/伏笔/反转条件。
  // 标注"角色不应在叙事中表现出知道这些信息"实现软隔离。
  // 剧场模式 A5（不知情）：私密规划对导演不存在，不注入（读侧过滤，
  // 数据不销毁——切回全知旧蓝图仍在）。
  // B6 护栏注入端：超长截断并提示整篇替换。
  writeDirectorPlanBlock(buf, config, '### 导演私密规划（角色不应在叙事中表现出知道以下信息）');

  writeDirectorOutputFormatLine(buf, config);

  return buf.toString();
}

/// 解析 LLM 回复中的导演更新标签。
///
/// 支持字段：
/// - `plan:`：导演私密规划（含隐藏真相/伏笔），写入 [DirectorUpdate.directorPlan]，
///   同时为向后兼容镜像写入 [DirectorUpdate.planSummary]。
/// - `brief:`：角色可见简报，写入 [DirectorUpdate.agentBrief]。
/// - `world_state:`：世界状态投影摘要（B7），写入 [DirectorUpdate.worldState]。
/// - `current_event:` / `current_location:`：世界游标（B7；event 截 200 字、
///   location 截 100 字，对齐 thespis 口径）。
/// - `event: <id> <action> <note>`：事件状态变更。
DirectorUpdate? parseDirectorUpdate(String content) {
  final regex =
      RegExp(r'<director_update>(.*?)</director_update>', dotAll: true);
  final match = regex.firstMatch(content);
  if (match == null) return null;

  final raw = match.group(1) ?? '';
  final plan = _extractField(raw, 'plan');
  final brief = _extractField(raw, 'brief');
  final worldState = _extractField(raw, 'world_state');
  final currentEvent = _clampCursorValue(
      _extractField(raw, 'current_event'), directorCursorEventMaxChars);
  final currentLocation = _clampCursorValue(
      _extractField(raw, 'current_location'), directorCursorLocationMaxChars);
  // M2-B4 T3：怀疑增量（JSON 容错：解析失败整包跳过，绝不抛错）。
  final suspicionUpdates =
      parseSuspicionUpdatesField(_extractField(raw, 'suspicion_updates'));

  return DirectorUpdate(
    rawContent: raw.trim(),
    // plan 同时镜像到 planSummary 以保持向后兼容（旧调用方仍读 planSummary）。
    planSummary: plan,
    directorPlan: plan ?? '',
    agentBrief: brief ?? '',
    hasAgentBrief: RegExp(r'^brief[ \t]*:', multiLine: true).hasMatch(raw),
    worldState: worldState,
    currentEvent: currentEvent,
    currentLocation: currentLocation,
    eventChanges: _extractEventChanges(raw),
    suspicionUpdates: suspicionUpdates,
  );
}

/// 行首字段行（字段名 + 冒号）：多行字段值的边界。
final _fieldLineRegex =
    RegExp(r'^[ \t]*([A-Za-z_][A-Za-z0-9_-]*)[ \t]*:', multiLine: true);

/// 提取字段值（多行版，B6 修复）。
///
/// 旧实现 lazy + `\n` 终止符只取到首个换行——plan/brief 这类整篇/多行字段
/// 会被静默截成第一行。现改为：值运行到下一个字段行（行首标识符+冒号）或
/// 标签块结尾为止；值内部行首的 `something:`（如英文小标题）会截断值，为
/// 行式协议的可接受边界。缺字段返回 null。
String? _extractField(String text, String fieldName) {
  final match = RegExp('^$fieldName[ \t]*:', multiLine: true).firstMatch(text);
  if (match == null) return null;
  final rest = text.substring(match.end);
  final next = _fieldLineRegex.firstMatch(rest);
  final value = next != null ? rest.substring(0, next.start) : rest;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// 游标字段规整（对齐 thespis parse 侧）：空白折叠 + 定长截断；
/// 空值视为缺字段（null——apply 侧按「保留旧值」处理）。
String? _clampCursorValue(String? raw, int maxChars) {
  if (raw == null) return null;
  final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty) return null;
  return truncateByChars(collapsed, maxChars);
}

List<DirectorEventChange> _extractEventChanges(String text) {
  final changes = <DirectorEventChange>[];
  // 行首锚定（B7）：`current_event:` 行内含子串 "event:"，不锚定会解析出
  // 伪事件变更（eventId = 游标事件的第一个词）。
  final regex = RegExp(r'^[ \t]*event:\s*(\S+)\s+(\S+)\s*(.+?)(?=\n\S+:|$)',
      multiLine: true);
  for (final match in regex.allMatches(text)) {
    changes.add(DirectorEventChange(
      eventId: match.group(1)?.trim() ?? '',
      action: match.group(2)?.trim() ?? '',
      note: match.group(3)?.trim() ?? '',
    ));
  }
  return changes;
}

class DirectorUpdate {
  /// Presence is separate from value: `brief:` explicitly clears the brief.
  final bool hasAgentBrief;
  final String rawContent;
  final String? planSummary; // 向后兼容字段（= directorPlan 的镜像）
  final String directorPlan; // 导演私密规划（含隐藏真相/伏笔）
  final String agentBrief; // 角色可见简报
  // B7：世界状态与游标（null/空 = 本回合缺字段，apply 侧保留旧值）。
  final String? worldState;
  final String? currentEvent;
  final String? currentLocation;
  final List<DirectorEventChange> eventChanges;
  // M2-B4 T3：怀疑增量（导演 LLM 产出，JSON 容错解析；空 = 无增量）。
  final List<SuspicionUpdateLike> suspicionUpdates;

  const DirectorUpdate({
    this.rawContent = '',
    this.planSummary,
    this.directorPlan = '',
    this.agentBrief = '',
    this.hasAgentBrief = false,
    this.worldState,
    this.currentEvent,
    this.currentLocation,
    this.eventChanges = const [],
    this.suspicionUpdates = const [],
  });
}

class DirectorEventChange {
  final String eventId;
  final String action; // activate | advance | resolve | abandon
  final String note;

  const DirectorEventChange({
    required this.eventId,
    this.action = '',
    this.note = '',
  });
}

/// M2-B4 T3：导演产出的单条怀疑增量（target 用角色名或 id，结算时经映射
/// 解析为 id；change 截 ±20；reason ≤100 字；素材只能来自公开流）。
///
/// director.dart 不 import suspicion.dart（两层同为引擎纯函数，防互相 import
/// 成环的轻量结构——字段与 SuspicionUpdate 同构，结算侧再转一次）。
class SuspicionUpdateLike {
  final String target;
  final int change;
  final String reason;

  const SuspicionUpdateLike({
    required this.target,
    required this.change,
    this.reason = '',
  });

  Map<String, dynamic> toJson() => {
        'target': target,
        'change': change,
        if (reason.isNotEmpty) 'reason': reason,
      };

  factory SuspicionUpdateLike.fromJson(Map<String, dynamic> json) {
    return SuspicionUpdateLike(
      target: json['target'] as String? ?? '',
      change: (json['change'] as num?)?.toInt() ?? 0,
      reason: json['reason'] as String? ?? '',
    );
  }
}

/// 导演 LLM 产出的 suspicion_updates 行 JSON 容错解析：
/// - 缺字段/空串/非法 JSON/非 List → []（绝不抛错，整包跳过不影响其他字段）
/// - 单项非 Map/坏形状跳过该项。
List<SuspicionUpdateLike> parseSuspicionUpdatesField(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw.trim());
    if (decoded is! List) return const [];
    final out = <SuspicionUpdateLike>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      try {
        out.add(SuspicionUpdateLike.fromJson(Map<String, dynamic>.from(item)));
      } catch (_) {
        continue; // 单项坏数据跳过该项
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

// ── 两阶段校验（对齐 denova 工具级 + 持久化级校验） ──

/// 单条事件变更的校验结果。
class DirectorChangeValidation {
  final DirectorEventChange change;
  final bool valid;
  final String reason; // 校验失败原因（valid=false 时非空）

  const DirectorChangeValidation({
    required this.change,
    required this.valid,
    this.reason = '',
  });
}

/// 一轮导演更新的整体校验结果。
class DirectorValidationResult {
  /// 全部变更的逐条校验结果。
  final List<DirectorChangeValidation> changes;

  const DirectorValidationResult({this.changes = const []});

  /// 是否全部合法。
  bool get allValid => changes.every((c) => c.valid);

  /// 被拒绝的变更（含原因），可在下一轮 prompt 反馈给 LLM。
  List<DirectorChangeValidation> get rejected =>
      changes.where((c) => !c.valid).toList();

  /// 被接受的变更。
  List<DirectorChangeValidation> get accepted =>
      changes.where((c) => c.valid).toList();

  /// 拼接拒绝原因摘要，供 prompt 反馈。
  String get rejectedSummary {
    final items = rejected;
    if (items.isEmpty) return '';
    final buf = StringBuffer();
    buf.writeln('上一轮导演更新被拒绝的决策：');
    for (final r in items) {
      buf.writeln('- event ${r.change.eventId} ${r.change.action}：${r.reason}');
    }
    return buf.toString();
  }
}

/// 校验单个事件状态流转是否合法。
///
/// 合法流转（denova 对齐）：
/// - activate：available/planted → active
/// - advance：active → active（推进已激活事件）
/// - resolve：active/planted → resolved
/// - abandon：active/planted → abandoned
///
/// 非法流转：
/// - resolved/abandoned → 任何（已退场事件不能复活）
/// - available → advance/resolve/abandon（未激活事件不能直接推进/回收）
bool _isStatusTransitionValid(DirectorEventStatus current, String action) {
  switch (action) {
    case 'activate':
      return current == DirectorEventStatus.available ||
          current == DirectorEventStatus.planted;
    case 'advance':
      return current == DirectorEventStatus.active;
    case 'resolve':
    case 'abandon':
      return current == DirectorEventStatus.active ||
          current == DirectorEventStatus.planted;
    default:
      return false;
  }
}

/// 校验导演更新（两阶段校验入口）。
///
/// 校验规则：
/// 1. 事件 ID 存在性：eventId 必须在 config.events 中存在。
/// 2. 状态流转合法性：available→active 合法，resolved→active 非法等。
/// 3. cadence 门控：activate 需要 config.eventDue=true（对齐 T1）。
///
/// 返回每条变更的校验结果。校验失败的变更不会被 [applyDirectorUpdate] 应用。
DirectorValidationResult validateDirectorUpdate(
    DirectorConfig config, DirectorUpdate update) {
  final eventIds = config.events.map((e) => e.id).toSet();
  final results = <DirectorChangeValidation>[];

  for (final change in update.eventChanges) {
    // 规则 1：事件 ID 存在性
    if (!eventIds.contains(change.eventId)) {
      results.add(DirectorChangeValidation(
        change: change,
        valid: false,
        reason: '事件 ID 不存在',
      ));
      continue;
    }

    final event = config.events.firstWhere((e) => e.id == change.eventId);

    // 规则 2：状态流转合法性
    if (!_isStatusTransitionValid(event.status, change.action)) {
      results.add(DirectorChangeValidation(
        change: change,
        valid: false,
        reason: '状态流转非法：${event.status.name} → ${change.action}',
      ));
      continue;
    }

    // 规则 3：cadence 门控（仅 activate）
    if (change.action == 'activate' && !config.eventDue) {
      results.add(DirectorChangeValidation(
        change: change,
        valid: false,
        reason: 'cadence 未到期，不允许激活新事件',
      ));
      continue;
    }

    results.add(DirectorChangeValidation(change: change, valid: true));
  }

  return DirectorValidationResult(changes: results);
}

/// activate 是否真正被接受（T2-11）。
///
/// 复用 [validateDirectorUpdate] 校验结果：只有校验通过的 activate 才算数。
/// character_turn 的 cadence 计数据此决定是否跳过 +1——不能用原始
/// eventChanges 判断，否则 cadence 到期时一条被拒绝的 activate
/// （事件不存在/流转非法）会把已到期的计数误清零。
bool directorActivateAccepted(DirectorConfig config, DirectorUpdate? update) {
  if (update == null) return false;
  return validateDirectorUpdate(config, update)
      .accepted
      .any((v) => v.change.action == 'activate');
}

/// 应用导演更新到事件配置。
///
/// 两阶段校验（对齐 denova）：
/// 1. 先调用 [validateDirectorUpdate] 校验每条变更。
/// 2. 只应用校验通过的变更，被拒绝的变更保留原状态。
///
/// cadence 校验：activate（激活新事件）需要 eventDue=true；
/// advance/resolve/abandon（推进或回收已激活事件）不受 cadence 限制。
/// 当有 activate 操作且 eventDue=true 时，重置 turnsSinceReview=0。
DirectorConfig applyDirectorUpdate(DirectorConfig config, DirectorUpdate update,
    {bool replaceAgentBrief = false}) {
  // 两阶段校验：先校验，再应用。
  final validation = validateDirectorUpdate(config, update);
  final acceptedChanges = {
    for (final v in validation.accepted) v.change.eventId: v.change
  };

  var hasActivated = false; // 是否有成功的新事件激活

  final events = config.events.map((e) {
    final change = acceptedChanges[e.id];
    if (change == null) return e;

    DirectorEventStatus newStatus;
    switch (change.action) {
      case 'activate':
        newStatus = DirectorEventStatus.active;
        hasActivated = true;
      case 'advance':
        newStatus = DirectorEventStatus.active;
      case 'resolve':
        newStatus = DirectorEventStatus.resolved;
      case 'abandon':
        newStatus = DirectorEventStatus.abandoned;
      default:
        newStatus = e.status;
    }

    return DirectorEvent(
      id: e.id,
      name: e.name,
      category: e.category,
      status: newStatus,
      enabled: e.enabled,
      summary: e.summary,
      publicSummary: e.publicSummary,
      hiddenTruth: e.hiddenTruth,
      template: e.template,
      normalizedTrigger: e.normalizedTrigger,
      intensity: e.intensity,
      requiredForeshadowing: e.requiredForeshadowing,
      payoffTarget: e.payoffTarget,
      reward: e.reward,
      cost: e.cost,
      failureLevel: e.failureLevel,
      compatibleGenres: e.compatibleGenres,
      incompatibleStateFlags: e.incompatibleStateFlags,
      directorInstructionNote:
          change.note.isNotEmpty ? change.note : e.directorInstructionNote,
    );
  }).toList();

  // 信息隔离：directorPlan 非空时镜像到 planSummary（向后兼容旧调用方）。
  // 剧场模式 A5（不知情）：导演不读也不写私密蓝图——plan 字段整体忽略，
  // directorPlan/planSummary 保持原值（两种模式数据互不污染）。
  // B6 护栏拒收端：plan 超长 → 拒收保留旧蓝图（整篇替换通道不允许截断——
  // 截断会静默改写规划语义），告警留痕（对齐 thespis applyDirectorStatePatch）。
  final planOverlong = update.directorPlan.length > directorPlanMaxChars;
  if (planOverlong && !config.isTheaterMode) {
    developer.log(
        '蓝图 plan 超长（${update.directorPlan.length} > $directorPlanMaxChars 字），'
        '本回合拒收，保留旧蓝图',
        name: 'muse.core.director',
        level: 900); // WARNING
  }
  final planAccepted =
      !config.isTheaterMode && update.directorPlan.isNotEmpty && !planOverlong;
  final newDirectorPlan =
      planAccepted ? update.directorPlan : config.directorPlan;
  // planSummary 是 plan 的向后兼容镜像（parseDirectorUpdate 双写）：
  // 旧调用方可能只带 planSummary（directorPlan 为空）——保留原镜像语义，
  // 仅在超长拒收/theater 时保旧值（镜像不携带被拒的超长文本）。
  final newPlanSummary =
      planAccepted || (!config.isTheaterMode && !planOverlong)
          ? (update.planSummary ??
              (update.directorPlan.isNotEmpty
                  ? update.directorPlan
                  : config.planSummary))
          : config.planSummary;

  // B7 世界状态与游标（对齐 thespis applyDirectorStatePatch）：
  // - world_state 非空 → 整篇替换（投影摘要）；
  // - 游标缺字段容错=保留旧值；只给其一也更新游标（首回合只给 location 也
  //   建立游标，地点不丢——空事件在注入侧按无游标处理）；
  // - 两字段都缺 → 游标整体不动。
  final ws = (update.worldState?.isNotEmpty ?? false)
      ? update.worldState!
      : config.worldState;
  final evGiven = update.currentEvent?.isNotEmpty ?? false;
  final locGiven = update.currentLocation?.isNotEmpty ?? false;
  final newCurrentEvent = evGiven ? update.currentEvent! : config.currentEvent;
  final newCurrentLocation =
      locGiven ? update.currentLocation! : config.currentLocation;

  return config.copyWith(
    events: events,
    planSummary: newPlanSummary,
    planStatus: 'running',
    // 信息隔离：分别保存私密规划与可见简报。
    directorPlan: newDirectorPlan,
    agentBrief: (replaceAgentBrief && update.hasAgentBrief) ||
            update.agentBrief.isNotEmpty
        ? update.agentBrief
        : config.agentBrief,
    // B7：世界状态与游标。
    worldState: ws,
    currentEvent: newCurrentEvent,
    currentLocation: newCurrentLocation,
    // 有新事件激活时重置 cadence 计数。
    turnsSinceReview: hasActivated ? 0 : config.turnsSinceReview,
  );
}

/// 构建默认导演配置（含 22 个事件模板）。
DirectorConfig defaultDirectorConfig() {
  return DirectorConfig(
    enabled: false,
    runPolicy: const DirectorRunPolicy(mode: DirectorRunMode.onDemand),
    events: defaultDirectorEventTemplates(),
  );
}

// ── B9 状态台账 ──────────────────────────────────────────────────────────────

/// B9 状态台账：从「应用前/应用后配置 + 本回合更新」提炼导演动作摘要。
///
/// 供 GenerationEvents.onDirectorLedger → variant='director_ledger' 旁路
/// 行（B9 1a：持久化到 messages 表但被上下文读取方全过滤；独立导演轮与
/// 旧「角色兼任导演」流程共用）。只含公开侧信息（游标/简报/
/// 事件变更）与布尔标记（蓝图是否更新/拒收），绝不携带 plan 原文——
/// 台账可能被 UI 直接展示，必须对不知情玩家安全。
Map<String, dynamic> directorLedgerJson({
  required DirectorConfig before,
  required DirectorConfig after,
  required DirectorUpdate update,
  bool publicOnly = false,
}) {
  final accepted = validateDirectorUpdate(before, update).accepted;
  final cursor = <String, dynamic>{
    if (after.currentEvent.isNotEmpty) 'current_event': after.currentEvent,
    if (after.currentLocation.isNotEmpty)
      'current_location': after.currentLocation,
  };
  return {
    if (cursor.isNotEmpty) 'world_cursor': cursor,
    'world_state_updated': after.worldState != before.worldState,
    'plan_updated': after.directorPlan != before.directorPlan,
    'plan_rejected': !before.isTheaterMode &&
        update.directorPlan.length > directorPlanMaxChars,
    'brief_updated': after.agentBrief != before.agentBrief,
    'events': [
      for (final v in accepted)
        {
          'event_id': v.change.eventId,
          'action': v.change.action,
          if (!publicOnly && v.change.note.isNotEmpty) 'note': v.change.note,
        },
    ],
  };
}
