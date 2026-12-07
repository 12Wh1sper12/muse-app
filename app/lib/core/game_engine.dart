// 游戏引擎串联：Actor State + Director + Choices + Dice Check。
//
// 职责：将 P0 各模块的 prompt 注入统一组装，从 LLM 回复中解析结构化输出。
// 引擎层纯逻辑，不依赖 Flutter UI。
library;

import 'state/actor_state.dart';
import 'state/dice_check.dart';
import 'agent/director_agent.dart';
import 'chat/choices.dart';
import 'chat/director.dart';

// ── 引擎配置（会话级） ──

class GameEngineConfig {
  /// Actor State 系统
  final bool actorStateEnabled;
  final StoryDirectorActorStateSystem actorStateSystem;
  final Map<String, dynamic>? actorState;

  /// 故事导演
  final DirectorConfig directorConfig;

  /// 独立导演 Agent（阶段 3）。
  ///
  /// true 时在角色轮之前运行独立的导演 LLM 调用，实现物理信息隔离：
  /// - 导演 LLM 看到完整 directorPlan + hiddenTruth
  /// - 角色 LLM 只看 agentBrief，物理上看不到 directorPlan
  /// - 角色 LLM 不再产出 <director_update> 标签
  ///
  /// false（默认）时走旧流程：角色 LLM 兼任导演，文字隔离。
  /// 开启后 token 消耗约翻倍（多一次导演 LLM 调用）。
  final bool directorAgentEnabled;

  /// 回合选择
  final bool choicesEnabled;

  /// TRPG 检定
  final bool diceCheckEnabled;

  /// 内心独白通道（剧场模式 A4）。
  ///
  /// 开启后每角色每回合在公开言行之外产出 `<monologue>` 标签独白：
  /// 独白落 messages 表 variant='monologue' 旁路行（B10 列复用）——
  /// 只进玩家渲染，不进公开流、不进任何 agent 上下文（读取方全过滤）。
  /// 默认关闭（会话设置「内心独白」段开启）。
  final bool monologueEnabled;

  /// 检定失败策略（会话级，注入 prompt 指导 LLM）
  final FailurePolicy? failurePolicy;

  const GameEngineConfig({
    this.actorStateEnabled = false,
    this.actorStateSystem = const StoryDirectorActorStateSystem(),
    this.actorState,
    this.directorConfig = const DirectorConfig(),
    this.directorAgentEnabled = false,
    this.choicesEnabled = false,
    this.diceCheckEnabled = false,
    this.monologueEnabled = false,
    this.failurePolicy,
  });

  bool get isEmpty =>
      !actorStateEnabled &&
      !directorConfig.enabled &&
      !choicesEnabled &&
      !diceCheckEnabled &&
      !monologueEnabled;

  Map<String, dynamic> toJson() => {
        'actor_state_enabled': actorStateEnabled,
        'actor_state_system': actorStateSystem.toJson(),
        if (actorState != null) 'actor_state': actorState,
        'director': directorConfig.toJson(),
        'director_agent_enabled': directorAgentEnabled,
        'choices_enabled': choicesEnabled,
        'dice_check_enabled': diceCheckEnabled,
        // A4：内心独白开关（false 缺省不落键——旧会话零行为变化）。
        if (monologueEnabled) 'monologue_enabled': true,
        if (failurePolicy != null) 'failure_policy': failurePolicy!.name,
      };

  factory GameEngineConfig.fromJson(Map<String, dynamic> json) {
    return GameEngineConfig(
      actorStateEnabled: json['actor_state_enabled'] as bool? ?? false,
      actorStateSystem: json['actor_state_system'] != null
          ? StoryDirectorActorStateSystem.fromJson(
              json['actor_state_system'] as Map<String, dynamic>)
          : const StoryDirectorActorStateSystem(),
      actorState: json['actor_state'] as Map<String, dynamic>?,
      directorConfig: json['director'] != null
          ? DirectorConfig.fromJson(json['director'] as Map<String, dynamic>)
          : const DirectorConfig(),
      directorAgentEnabled: json['director_agent_enabled'] as bool? ?? false,
      choicesEnabled: json['choices_enabled'] as bool? ?? false,
      diceCheckEnabled: json['dice_check_enabled'] as bool? ?? false,
      monologueEnabled: json['monologue_enabled'] as bool? ?? false,
      failurePolicy: _parseFailurePolicy(json['failure_policy'] as String?),
    );
  }

  GameEngineConfig copyWith({
    bool? actorStateEnabled,
    StoryDirectorActorStateSystem? actorStateSystem,
    Map<String, dynamic>? actorState,
    DirectorConfig? directorConfig,
    bool? directorAgentEnabled,
    bool? choicesEnabled,
    bool? diceCheckEnabled,
    bool? monologueEnabled,
    FailurePolicy? failurePolicy,
  }) {
    return GameEngineConfig(
      actorStateEnabled: actorStateEnabled ?? this.actorStateEnabled,
      actorStateSystem: actorStateSystem ?? this.actorStateSystem,
      actorState: actorState ?? this.actorState,
      directorConfig: directorConfig ?? this.directorConfig,
      directorAgentEnabled: directorAgentEnabled ?? this.directorAgentEnabled,
      choicesEnabled: choicesEnabled ?? this.choicesEnabled,
      diceCheckEnabled: diceCheckEnabled ?? this.diceCheckEnabled,
      monologueEnabled: monologueEnabled ?? this.monologueEnabled,
      failurePolicy: failurePolicy ?? this.failurePolicy,
    );
  }
}

FailurePolicy? _parseFailurePolicy(String? s) {
  switch (s) {
    case 'failForward':
      return FailurePolicy.failForward;
    case 'successAtCost':
      return FailurePolicy.successAtCost;
    case 'blocked':
      return FailurePolicy.blocked;
    case 'hardFailure':
      return FailurePolicy.hardFailure;
    default:
      return null;
  }
}

// ── Prompt 组装 ──

/// 组装所有已启用模块的 prompt 注入。
String buildGameEnginePrompt(GameEngineConfig config,
    {String? directorVisiblePrompt}) {
  if (config.isEmpty) return '';

  final buf = StringBuffer();

  // Actor State
  if (config.actorStateEnabled) {
    // 若用户未自定义模板，用默认 5 套模板（protagonist/npc/story_context/opponent/world_entities）。
    final system = config.actorStateSystem.isEmpty
        ? defaultActorStateSystem()
        : config.actorStateSystem;
    buf.writeln(buildActorStateContext(system, config.actorState));
  }

  // 故事导演
  if (config.directorConfig.enabled) {
    if (config.directorAgentEnabled) {
      // 阶段 3：独立导演 Agent 模式——角色 LLM 只看可见信息，不含私密规划
      buf.writeln(directorVisiblePrompt ??
          buildDirectorVisiblePrompt(config.directorConfig));
    } else {
      // 旧流程：角色 LLM 兼任导演，文字隔离
      buf.writeln(buildDirectorPrompt(config.directorConfig));
    }
  }

  // 回合选择
  if (config.choicesEnabled) {
    buf.writeln(buildChoicesPrompt());
  }

  // TRPG 检定
  if (config.diceCheckEnabled) {
    buf.writeln(buildDiceCheckPrompt(policy: config.failurePolicy));
  }

  // 内心独白通道（剧场模式 A4：双输出，独白只进玩家渲染）
  if (config.monologueEnabled) {
    buf.writeln(_monologuePromptSection);
  }

  return buf.toString();
}

/// A4 独白协议文案（对齐 thespis charSystem 的 public_action/inner_monologue
/// 契约：独白可透露自己秘密，公开言行绝不说破；独白不进公开流）。
const _monologuePromptSection = '''### 内心独白（每回合产出）
在回复末尾用 <monologue> 标签输出该角色此刻的内心独白：
- 第一人称，写角色此刻不说出口的真实想法、情绪、盘算、对他人言行的私下反应；
- 独白只给玩家看：不进公开流，其他角色与导演都看不到，剧情中绝不能引用独白内容；
- 可以透露你自己的秘密与真实动机，但只基于你所能感知的信息（公开剧情流 + 你自己的私密卡），不得虚构他人秘密；
- 标签外的正文仍是公开言行（可被其他角色感知），绝不能说破自己的秘密。''';

// ── 回复解析 ──

/// 从 LLM 回复中解析所有结构化输出。
class ParsedGameOutput {
  final DirectorUpdate? directorUpdate;
  final TurnChoices choices;
  final TurnCheckRequest? diceCheckRequest;
  final List<ActorStateUpdate> stateUpdates;

  /// A4：内心独白（<monologue> 标签内文本；开启时落 variant='monologue'
  /// 旁路行，未开启时标签仍剥离但内容丢弃——防协议元文本漏进公开正文）。
  final String monologue;
  final String cleanedContent; // 剥离标签后的纯文本

  const ParsedGameOutput({
    this.directorUpdate,
    this.choices = const TurnChoices(),
    this.diceCheckRequest,
    this.stateUpdates = const [],
    this.monologue = '',
    this.cleanedContent = '',
  });
}

/// 解析 LLM 回复中的游戏引擎输出。
ParsedGameOutput parseGameOutput(String content, GameEngineConfig config) {
  DirectorUpdate? directorUpdate;
  TurnChoices choices = const TurnChoices();
  TurnCheckRequest? diceCheckRequest;
  var cleaned = content;

  // A4：独白最先剥离——独白内不应出现其他协议标签，剥离后防其他解析器
  // 误食独白内文本；未开启时同样剥离（模型幻觉输出的协议元文本不进正文）。
  String monologue = '';
  final monologueMatch =
      RegExp(r'<monologue>(.*?)</monologue>', dotAll: true).firstMatch(cleaned);
  if (monologueMatch != null) {
    monologue = monologueMatch.group(1)?.trim() ?? '';
    cleaned = cleaned
        .replaceAll(RegExp(r'<monologue>.*?</monologue>', dotAll: true), '')
        .replaceAll('<monologue>', '')
        .replaceAll('</monologue>', '');
  }

  if (config.directorConfig.enabled && !config.directorAgentEnabled) {
    // 旧流程：角色 LLM 兼任导演，从回复中解析 <director_update> 标签
    // 阶段 3 独立导演 Agent 模式下，角色 LLM 不产出此标签，无需解析
    directorUpdate = parseDirectorUpdate(cleaned);
    cleaned = cleaned.replaceAll(
        RegExp(r'<director_update>.*?</director_update>', dotAll: true), '');
  }

  if (config.choicesEnabled) {
    choices = parseTurnChoices(cleaned);
    cleaned = cleaned.replaceAll(
        RegExp(r'```json\s*\n.*?\n\s*```', dotAll: true), '');
    cleaned =
        cleaned.replaceAll(RegExp(r'<choices>.*?</choices>', dotAll: true), '');
  }

  if (config.diceCheckEnabled) {
    diceCheckRequest = parseDiceCheckRequest(cleaned);
    cleaned = cleaned.replaceAll(
        RegExp(r'<dice_check>.*?</dice_check>', dotAll: true), '');
  }

  // 清理 state_update 标签（在解析前先提取，防止被 cleaned 误删）。
  // T2-10：与解析器同一标签正则，自闭合/非自闭合写法都剥干净。
  final stateUpdates = parseStateUpdates(cleaned);
  cleaned = cleaned
      .replaceAll(_stateUpdateTagRegex, '')
      .replaceAll('</state_update>', '');

  return ParsedGameOutput(
    directorUpdate: directorUpdate,
    choices: choices,
    diceCheckRequest: diceCheckRequest,
    stateUpdates: stateUpdates,
    monologue: monologue,
    cleanedContent: cleaned.trim(),
  );
}

/// 应用解析输出到引擎配置（Director 更新）。
GameEngineConfig applyGameOutput(
    GameEngineConfig config, ParsedGameOutput output) {
  var updated = config;

  if (output.directorUpdate != null) {
    final newDirector =
        applyDirectorUpdate(config.directorConfig, output.directorUpdate!);
    // glm53 T0-2：旧实现手写重建 GameEngineConfig 漏传 directorAgentEnabled，
    // 任何开启导演 Agent 的配置经此函数后会被静默关掉。copyWith 字段全保留。
    updated = config.copyWith(directorConfig: newDirector);
  }

  return updated;
}

// ── Actor State 更新解析 ──

/// 从 LLM 回复中提取的状态更新。
class ActorStateUpdate {
  final String actorId;
  final String field;
  final String op; // set | add | remove
  final dynamic value;
  final String reason;

  const ActorStateUpdate({
    required this.actorId,
    required this.field,
    this.op = 'set',
    this.value,
    this.reason = '',
  });
}

/// `<state_update ...>` 标签头匹配（T2-10：自闭合 `/ >` 与非自闭合 `>` 均可），
/// 属性段为 group(1)。
final _stateUpdateTagRegex = RegExp(r'<state_update\b([^>]*)>', dotAll: true);

/// 属性按 `key="value"` / `key='value'` 逐对提取（乱序、单双引号兼容）。
final _stateUpdateAttrRegex =
    RegExp(r'''([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''');

/// 解析 `<state_update actor_id="hero" field="hp" op="set" value="80" reason="damage"/>` 格式。
///
/// T2-10：固定序正则（强制 actor_id→field→op→value→reason 顺序 + 双引号 +
/// `/>` 自闭合，偏离即静默丢弃）重写为「先取标签头、再按 key=value 逐对提取」，
/// 兼容属性乱序、单/双引号、非自闭合写法。
List<ActorStateUpdate> parseStateUpdates(String content) {
  final updates = <ActorStateUpdate>[];

  for (final match in _stateUpdateTagRegex.allMatches(content)) {
    final attrs = <String, String>{};
    for (final a in _stateUpdateAttrRegex.allMatches(match.group(1)!)) {
      attrs[a.group(1)!] = a.group(2) ?? a.group(3) ?? '';
    }

    final actorId = (attrs['actor_id'] ?? '').trim();
    final field = (attrs['field'] ?? '').trim();
    final op = (attrs['op'] ?? 'set').trim();
    final valueStr = attrs['value']?.trim();
    final reason = (attrs['reason'] ?? '').trim();

    if (actorId.isEmpty || field.isEmpty) continue;

    // 尝试解析 value 为数字
    dynamic value = valueStr;
    if (valueStr != null) {
      final numVal = double.tryParse(valueStr);
      if (numVal != null) value = numVal;
    }

    updates.add(ActorStateUpdate(
      actorId: actorId,
      field: field,
      op: op,
      value: value,
      reason: reason,
    ));
  }

  return updates;
}
