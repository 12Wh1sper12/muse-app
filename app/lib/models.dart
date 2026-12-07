// muse 数据模型（对照 backend 协议）。
library;

/// 角色卡（列表项只含 id/name，详情用 get_card）。
class CharacterCard {
  final String id;
  final String name;
  CharacterCard({required this.id, required this.name});
}

/// 会话。
class Conversation {
  final String id;
  final String name;
  final String mode; // single | group
  final List<String> memberIds;
  final String speakerStrategy; // manual | all | round_robin
  final bool autoContinue;
  final DateTime createdAt;
  Conversation({
    required this.id,
    this.name = '',
    required this.mode,
    required this.memberIds,
    required this.speakerStrategy,
    this.autoContinue = false,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();
}

/// 一条消息（及本地流式态）。
class ChatMessage {
  final String role; // user | assistant
  String content;
  String? characterId; // 非空：标识发言角色
  final String? modelId;
  String? messageId; // 服务端分配后回填，用于溯源
  String? groupId; // 分支组（重新生成版本共享）
  final String? characterName;
  final DateTime? createdAt; // 消息时间戳（用于气泡展示）
  // 只渲染旁路行（schema v12）：'dice_check' = 检定结果；null = 公开消息。
  final String? variant;
  String visibility;
  String? quarantineReason;

  ChatMessage({
    required this.role,
    required this.content,
    this.characterId,
    this.modelId,
    this.messageId,
    this.groupId,
    this.characterName,
    this.createdAt,
    this.variant,
    this.visibility = 'public',
    this.quarantineReason,
  });

  bool get isUser => role == 'user';
  bool get isAssistant => role == 'assistant';
  bool get quarantined => visibility == 'quarantined';
}

/// Prompt 分层一层元数据（M2-B5 X光片）。
///
/// 只存元数据不存全文（防 provenance 膨胀）：identifier/order/position/
/// depth/chars。全文调试时重算。
class PromptLayer {
  final String identifier;
  final int order;
  final String position; // relative | in_chat
  final int depth; // in_chat 时从末尾数第 N 条处插入
  final int chars; // 该段字数（rune 数）
  const PromptLayer({
    required this.identifier,
    required this.order,
    required this.position,
    required this.depth,
    required this.chars,
  });
  factory PromptLayer.fromJson(Map<String, dynamic> j) => PromptLayer(
        identifier: j['identifier']?.toString() ?? '',
        order: (j['order'] as num?)?.toInt() ?? 100,
        position: j['position']?.toString() ?? 'relative',
        depth: (j['depth'] as num?)?.toInt() ?? 0,
        chars: (j['chars'] as num?)?.toInt() ?? 0,
      );
  Map<String, dynamic> toJson() => {
        'identifier': identifier,
        'order': order,
        'position': position,
        'depth': depth,
        'chars': chars,
      };
}

/// 世界书条目命中解释（M2-B6 S2：为什么触发 / 为什么没触发）。
///
/// 只存元数据（无 content 全文，防 provenance 膨胀）：uid/keys/命中的
/// 关键词/扫描深度/注入位置/概率/sticky/cooldown + 归因。
class WorldbookHit {
  final String uid;
  final List<String> keys;
  final String matchedKeyword; // 命中的主键（正则模式为命中的正则）
  final int scanDepth; // 条目级扫描深度（0 = 全量）
  final String position; // 注入位置（after_char/before_char/in_chat）
  final num probability; // 配置概率（0-100）
  final int sticky; // 配置 sticky 轮数
  final int cooldown; // 配置 cooldown 轮数
  final bool hit; // 是否命中
  final String hitReason; // constant/library_resident/sticky/keyword/
  // regex/keyword+secondary/regex+secondary/recursive（未命中时为空）
  final String noHitReason; // disabled/delay/cooldown/probability/
  // no_keyword/secondary/group/budget（命中时为空）
  const WorldbookHit({
    required this.uid,
    this.keys = const [],
    this.matchedKeyword = '',
    this.scanDepth = 0,
    this.position = 'after_char',
    this.probability = 100,
    this.sticky = 0,
    this.cooldown = 0,
    this.hit = false,
    this.hitReason = '',
    this.noHitReason = '',
  });
  factory WorldbookHit.fromJson(Map<String, dynamic> j) => WorldbookHit(
        uid: j['uid']?.toString() ?? '',
        keys: ((j['keys'] as List?) ?? const [])
            .map((k) => k.toString())
            .toList(),
        matchedKeyword: j['matchedKeyword']?.toString() ?? '',
        scanDepth: (j['scanDepth'] as num?)?.toInt() ?? 0,
        position: j['position']?.toString() ?? 'after_char',
        probability: (j['probability'] as num?) ?? 100,
        sticky: (j['sticky'] as num?)?.toInt() ?? 0,
        cooldown: (j['cooldown'] as num?)?.toInt() ?? 0,
        hit: j['hit'] == true,
        hitReason: j['hitReason']?.toString() ?? '',
        noHitReason: j['noHitReason']?.toString() ?? '',
      );
  Map<String, dynamic> toJson() => {
        'uid': uid,
        'keys': keys,
        'matchedKeyword': matchedKeyword,
        'scanDepth': scanDepth,
        'position': position,
        'probability': probability,
        'sticky': sticky,
        'cooldown': cooldown,
        'hit': hit,
        'hitReason': hitReason,
        'noHitReason': noHitReason,
      };
}

/// 溯源信息（GET /sessions/{sid}/messages/{mid}/trace）。
class Trace {
  final String model;
  final Map<String, dynamic>? preset;
  final List<dynamic> worldbook;
  final List<dynamic> memories;
  final List<PromptLayer> promptLayers; // M2-B5：分层快照（元数据）
  final List<WorldbookHit> worldbookExplain; // M2-B6：命中解释（元数据）
  Trace({
    required this.model,
    this.preset,
    this.worldbook = const [],
    this.memories = const [],
    this.promptLayers = const [],
    this.worldbookExplain = const [],
  });
  factory Trace.fromJson(Map<String, dynamic> j) => Trace(
        model: j['model']?.toString() ?? '',
        preset: j['preset'] as Map<String, dynamic>?,
        worldbook: (j['worldbook'] as List?) ?? const [],
        memories: (j['memories'] as List?) ?? const [],
        promptLayers: ((j['prompt_layers'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => PromptLayer.fromJson(
                e.map((k, v) => MapEntry(k.toString(), v))))
            .toList(),
        worldbookExplain: ((j['worldbook_explain'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => WorldbookHit.fromJson(
                e.map((k, v) => MapEntry(k.toString(), v))))
            .toList(),
      );
  Map<String, dynamic> toJson() => {
        'model': model,
        if (preset != null) 'preset': preset,
        'worldbook': worldbook,
        'memories': memories,
        'prompt_layers': promptLayers.map((l) => l.toJson()).toList(),
        'worldbook_explain': worldbookExplain.map((h) => h.toJson()).toList(),
      };
}

/// WebSocket 事件（由原始帧解析而来，供 UI 消费）。
sealed class ChatEvent {}

class SpeakerStart extends ChatEvent {
  final String characterId;
  final String characterName;
  SpeakerStart(this.characterId, this.characterName);
}

class Token extends ChatEvent {
  final String characterId;
  final String content;
  Token(this.characterId, this.content);
}

class SpeakerEnd extends ChatEvent {
  final String characterId;
  final String messageId;
  final String content;
  SpeakerEnd(this.characterId, this.messageId, this.content);
}

class QuarantinedMessageEvent extends ChatEvent {
  final String messageId;
  final String reason;
  QuarantinedMessageEvent(this.messageId, this.reason);
}

class Done extends ChatEvent {}

class ErrorEvent extends ChatEvent {
  final String content;
  ErrorEvent(this.content);
}

/// Configuration feedback does not mark a provider attempt as failed.
class ChatModelWarning extends ChatEvent {
  final String content;
  ChatModelWarning(this.content);
}

class ChoicesEvent extends ChatEvent {
  final List<Map<String, String>> choices;
  ChoicesEvent(this.choices);
}

/// 内容规则检查发现违规（非阻断，仅通知）。
class ContentRuleViolationsEvent extends ChatEvent {
  final List<Map<String, dynamic>> violations;
  ContentRuleViolationsEvent(this.violations);
}

/// LLM 综合审查完成（非阻断，仅通知）。
class ReviewEvent extends ChatEvent {
  final String characterId;
  final Map<String, dynamic> review;
  ReviewEvent(this.characterId, this.review);
}

/// Actor State 更新通知（HP 变化等，非阻断）。
class ActorStateUpdateEvent extends ChatEvent {
  final List<Map<String, dynamic>> updates;
  ActorStateUpdateEvent(this.updates);
}

/// 检定结果旁路行（B10 双轨：持久化为 variant='dice_check' 消息，
/// 只进玩家渲染，不进模型上下文）。
class DiceResultEvent extends ChatEvent {
  final String characterId;
  final String messageId;
  final String content;
  DiceResultEvent(this.characterId, this.messageId, this.content);
}

/// 内心独白旁路行（A4：持久化为 variant='monologue' 消息，只进玩家渲染）。
class MonologueEvent extends ChatEvent {
  final String characterId;
  final String messageId;
  final String content;
  MonologueEvent(this.characterId, this.messageId, this.content);
}

/// 导演状态台账旁路行（B9 1a：持久化为 variant='director_ledger' 消息，
/// content 为台账 JSON；只进玩家渲染，不进模型上下文）。
class DirectorLedgerEvent extends ChatEvent {
  final String messageId;
  final String content;
  DirectorLedgerEvent(this.messageId, this.content);
}

/// 关系台账旁路行（M2-B2 T2：持久化为 variant='relationship_ledger' 消息，
/// content 为关系台账 JSON；只进玩家渲染，不进模型上下文）。
class RelationshipLedgerEvent extends ChatEvent {
  final String messageId;
  final String content;
  RelationshipLedgerEvent(this.messageId, this.content);
}

/// 怀疑台账旁路行（M2-B4 T3：持久化为 variant='suspicion_ledger' 消息，
/// content 为怀疑台账 JSON；只进玩家渲染，不进模型上下文）。
class SuspicionLedgerEvent extends ChatEvent {
  final String messageId;
  final String content;
  SuspicionLedgerEvent(this.messageId, this.content);
}
