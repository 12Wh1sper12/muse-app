// T2 关系系统 core 纯函数层（移植 thespis server/relationships.ts）。
//
// 设计（与 thespis 一致）：关系是"公开元信息"——只基于公开剧情流里的可观察
// 互动来评估，不读角色私密卡。好感 affinity 0~100，stage 由阈值恒推导：
// 陌生<25 / 熟识<50 / 暧昧<75 / 恋人<95 / 深爱≤100。
//
// 引擎层纯逻辑，不依赖 Flutter UI，不做 IO/存储（UI/存储/备份由后续任务负责）。
// 名字→id 归一由调用方传入映射（nameToId / idToName），本层不读 Book。
library;

// ── 常量 ──

/// 好感度下界（应用 delta 后箝制）。
const minAffinity = 0;

/// 好感度上界（应用 delta 后箝制）。
const maxAffinity = 100;

/// 新建关系/新会话的默认起点（=「熟识」段下限）。
const defaultAffinity = 25;

/// 规则兜底：每个命中词 ±2。
const ruleDeltaPerHit = 2;

/// 规则兜底：每对关系至多计这么多个命中（即每对至多 ±6）。
const ruleMaxHitsPerPair = 3;

/// 规则兜底：单对 delta 上下界（防御性箝制）。
const maxRuleDeltaPerPair = 6;

/// 规则兜底窗口：只看最近 N 条公开流。
const ruleEvaluateWindow = 6;

/// 玩家发言者在规则兜底中的哨兵 id（入库时调用方经 nameToId 映射回玩家角色 id）。
const playerSentinel = '__player__';

// 五档阶段名（阈值见 stageFromAffinity；与 thespis STAGE_THRESHOLDS 对齐）。
const stageStranger = '陌生'; // 0~24
const stageFamiliar = '熟识'; // 25~49
const stageAmbiguous = '暧昧'; // 50~74
const stageLovers = '恋人'; // 75~94
const stageDevoted = '深爱'; // 95~100

/// 积极信号词表（与 thespis 规则兜底 positive 对齐；顺序决定重叠匹配优先级）。
const positiveWords =
    '微笑|笑|感谢|谢谢|喜欢|送|温柔|心疼|关心|理解|点头|搂|握|开心|幸福|想你|守候|不离';

/// 消极信号词表（与 thespis 规则兜底 negative 对齐）。
const negativeWords =
    '怒|骂|嘲讽|冷漠|拒绝|转身|离开|生气|失望|哭|吼|甩|讨厌|恨|隐瞒|撒谎';

/// 积极信号正则（用 allMatches 计数全部出现）。
final positivePattern = RegExp(positiveWords);

/// 消极信号正则（用 allMatches 计数全部出现）。
final negativePattern = RegExp(negativeWords);

/// 善意事件文案（与 thespis 规则兜底对齐）。
const kindlyEvent = '公开互动中流露善意';

/// 摩擦事件文案（与 thespis 规则兜底对齐）。
const frictionEvent = '公开互动中出现摩擦';

// ── 数据结构 ──

/// 一对角色的关系（无序存储：from < to 字典序）。
class Relationship {
  final String from;
  final String to;
  int affinity;
  String stage;
  String? recentEvent;

  Relationship({
    required this.from,
    required this.to,
    required this.affinity,
    required this.stage,
    this.recentEvent,
  });

  Map<String, dynamic> toJson() => {
        'from': from,
        'to': to,
        'affinity': affinity,
        'stage': stage,
        if (recentEvent != null && recentEvent!.isNotEmpty)
          'recentEvent': recentEvent,
      };

  factory Relationship.fromJson(Map<String, dynamic> json) {
    final affinity = (json['affinity'] as num?)?.toInt() ?? defaultAffinity;
    return Relationship(
      from: json['from'] as String? ?? '',
      to: json['to'] as String? ?? '',
      affinity: affinity,
      stage: json['stage'] as String? ?? stageFromAffinity(affinity),
      recentEvent: json['recentEvent'] as String?,
    );
  }
}

/// 一对角色的关系变化（规则/LLM 产出，应用前需归一化）。
class RelationshipDelta {
  final String from;
  final String to;
  final int delta;
  final String event;

  const RelationshipDelta({
    required this.from,
    required this.to,
    required this.delta,
    this.event = '',
  });

  Map<String, dynamic> toJson() => {
        'from': from,
        'to': to,
        'delta': delta,
        if (event.isNotEmpty) 'event': event,
      };

  factory RelationshipDelta.fromJson(Map<String, dynamic> json) {
    return RelationshipDelta(
      from: json['from'] as String? ?? '',
      to: json['to'] as String? ?? '',
      delta: (json['delta'] as num?)?.toInt() ?? 0,
      event: json['event'] as String? ?? '',
    );
  }
}

// ── 阶段推导 ──

/// 好感度箝制到 0~100。
int clampAffinity(int affinity) => affinity < minAffinity
    ? minAffinity
    : (affinity > maxAffinity ? maxAffinity : affinity);

/// 由好感度推导阶段（先箝制；陌生<25 / 熟识<50 / 暧昧<75 / 恋人<95 / 深爱≤100）。
String stageFromAffinity(int affinity) {
  final clamped = clampAffinity(affinity);
  if (clamped >= 95) return stageDevoted;
  if (clamped >= 75) return stageLovers;
  if (clamped >= 50) return stageAmbiguous;
  if (clamped >= 25) return stageFamiliar;
  return stageStranger;
}

/// 新建关系默认值：好感 25 =「熟识」（调用方保证 from/to 已归一为 id 且 from<to）。
Relationship neutralRelationship(String from, String to) {
  return Relationship(
    from: from,
    to: to,
    affinity: defaultAffinity,
    stage: stageFromAffinity(defaultAffinity),
  );
}

// ── 规则兜底 ──

/// 简单启发式：从公开言行抽取"积极/消极"信号，粗估每对关系变化
/// （LLM 评估失败时的兜底；积极词 +2 / 消极词 −2，每对至多 ±6）。
///
/// [recentStream] 条目形态：`{'kind': 'character'|'player'|..., 'speaker': 名字,
/// 'content': 文本}`；只看最近 [ruleEvaluateWindow] 条；名字经 [nameToId]
/// 归一为 id，玩家记为 [playerSentinel]。配对去重无序（同一对只出一笔，
/// 方向为"先发言者→后发言者"，增量按后者文本评估）。
List<RelationshipDelta> ruleBasedEvaluateDeltas(
  List<Map<String, dynamic>> recentStream, {
  Map<String, String> nameToId = const {},
}) {
  final window = recentStream.length > ruleEvaluateWindow
      ? recentStream.sublist(recentStream.length - ruleEvaluateWindow)
      : recentStream;

  // 找出发言者（保序）。
  final speakers = <String>[];
  for (final m in window) {
    final kind = m['kind']?.toString() ?? '';
    if (kind == 'character') {
      final speaker = m['speaker']?.toString().trim() ?? '';
      if (speaker.isEmpty) continue;
      speakers.add(nameToId[speaker] ?? speaker);
    } else if (kind == 'player') {
      speakers.add(playerSentinel);
    }
  }
  if (speakers.length < 2) return const [];

  // 去重保序。
  final ordered = <String>[];
  final seenOrder = <String>{};
  for (final s in speakers) {
    if (seenOrder.add(s)) ordered.add(s);
  }

  // 配对评估（无序去重）。
  final seen = <String>{};
  final deltas = <RelationshipDelta>[];
  for (var i = 0; i < ordered.length; i++) {
    for (var j = 0; j < ordered.length; j++) {
      if (i == j) continue;
      final aId = ordered[i];
      final bId = ordered[j];
      final key = aId.compareTo(bId) < 0 ? '$aId|$bId' : '$bId|$aId';
      if (!seen.add(key)) continue;

      // 评估"后来者 bId 对 aId 言行"的回应（取 bId 发言文本）。
      final buf = StringBuffer();
      for (final m in window) {
        final kind = m['kind']?.toString() ?? '';
        String? id;
        if (kind == 'character') {
          final speaker = m['speaker']?.toString().trim() ?? '';
          if (speaker.isEmpty) continue;
          id = nameToId[speaker] ?? speaker;
        } else if (kind == 'player') {
          id = playerSentinel;
        }
        if (id == bId) {
          if (buf.isNotEmpty) buf.write(' ');
          buf.write(m['content']?.toString() ?? '');
        }
      }
      final bText = buf.toString();
      final posHits = positivePattern.allMatches(bText).length;
      final negHits = negativePattern.allMatches(bText).length;
      var delta = (posHits > ruleMaxHitsPerPair
                  ? ruleMaxHitsPerPair
                  : posHits) *
              ruleDeltaPerHit -
          (negHits > ruleMaxHitsPerPair
                  ? ruleMaxHitsPerPair
                  : negHits) *
              ruleDeltaPerHit;
      if (delta > maxRuleDeltaPerPair) delta = maxRuleDeltaPerPair;
      if (delta < -maxRuleDeltaPerPair) delta = -maxRuleDeltaPerPair;
      if (delta != 0) {
        deltas.add(RelationshipDelta(
          from: aId,
          to: bId,
          delta: delta,
          event: delta > 0 ? kindlyEvent : frictionEvent,
        ));
      }
    }
  }
  return deltas;
}

// ── 应用 ──

/// 把规则/LLM 产出的 deltas 规范化并应用到关系表（原地修改 [relationships]）：
/// 名字经 [nameToId] 归一为 id（'玩家'/'你'/哨兵由调用方在映射中指向玩家角色 id，
/// 未命中映射的非空串视为 id 本身）；同一关系统一无序存储（from<to 字典序）；
/// 无记录补建 [neutralRelationship]；affinity 箝制 0~100；stage 重推导；
/// recentEvent 有事件文案时更新。
void applyRelationshipDeltas(
  List<Relationship> relationships,
  List<RelationshipDelta> deltas, {
  Map<String, String> nameToId = const {},
}) {
  for (final d in deltas) {
    final from = _resolveRelationshipId(d.from, nameToId);
    final to = _resolveRelationshipId(d.to, nameToId);
    if (from == null || to == null || from == to) continue;
    // 无序化：固定 from < to（字典序），避免同对关系两条记录。
    final a = from.compareTo(to) < 0 ? from : to;
    final b = from.compareTo(to) < 0 ? to : from;
    var rel = _findRelationship(relationships, a, b);
    if (rel == null) {
      rel = neutralRelationship(a, b);
      relationships.add(rel);
    }
    rel.affinity = clampAffinity(rel.affinity + d.delta);
    rel.stage = stageFromAffinity(rel.affinity);
    if (d.event.isNotEmpty) rel.recentEvent = d.event;
  }
}

/// 名字→id 归一：映射命中则转换，否则把非空串视为 id 本身；空串返回 null（跳过）。
String? _resolveRelationshipId(String raw, Map<String, String> nameToId) {
  final v = raw.trim();
  if (v.isEmpty) return null;
  return nameToId[v] ?? v;
}

Relationship? _findRelationship(
    List<Relationship> relationships, String a, String b) {
  for (final r in relationships) {
    if (r.from == a && r.to == b) return r;
  }
  return null;
}

// ── 摘要 ──

/// 生成某角色视角的关系摘要（公开关系状态），用于注入该角色 prompt。
/// [viewer] 为查看者角色 id（生成"你与XX"视角）；[idToName] 把对方 id 还原为
/// 名字，未命中则直接显示 id；无相关关系返回空串（调用方整段省略）。
String relationshipSummaryFor(
  String viewer,
  List<Relationship> relationships, {
  Map<String, String> idToName = const {},
}) {
  final relevant =
      relationships.where((r) => r.from == viewer || r.to == viewer).toList();
  if (relevant.isEmpty) return '';
  final lines = relevant.map((r) {
    final otherId = r.from == viewer ? r.to : r.from;
    final otherName = idToName[otherId] ?? otherId;
    final event = r.recentEvent != null && r.recentEvent!.isNotEmpty
        ? '（最近：${r.recentEvent}）'
        : '';
    return '- 你与「$otherName」目前是「${r.stage}」关系。$event';
  }).join('\n');
  return '【你与其他角色的当前关系】\n$lines';
}
