// M2-B3 怀疑台账 + 真相揭示 core 纯函数层（移植 thespis server/suspicion.ts + server/truths.ts）。
//
// 设计（与 thespis 一致）：
// - 怀疑台账是导演私有调度状态（只进导演 prompt）；怀疑 ≠ 知道真相，素材只能
//   来自公开流；浓度四档 none<20 / noticed≥20 / gossip≥45 / probing≥70，
//   confirmed≥95（证实档刻意放高：长居高位只表示"该摊牌了"）。
// - 真相揭示逐角色知识扩散：被揭示角色的私密文本只有"知情者"的 prompt 能读到；
//   真相文本绝不进公开流。硬门槛：归属角色怀疑值必须已达 confirmed 档。
//
// muse 适配差异记账（vs thespis truths.ts）：
// - thespis 私密是 secrets/plans 列表 + kind（secret|plan）/index 寻址；muse 私密卡
//   是整段自由文本块（B1/B2 已定口径），故本层不做 index 寻址——调用方直接传入
//   privateText 全文，text 快照即其前 400 字；同一 charId 至多一条真相记录，
//   重复揭示合并知情者（kind 白名单/index 在 muse 层无意义，不移植）。
// - 名字→id 归一由调用方传入映射（nameToId / idToName），本层不读 Book。
//
// 引擎层纯逻辑，不依赖 Flutter UI，不做 IO/存储（UI/存储由后续任务负责）。
library;

// ── 怀疑浓度 ──

/// 浓度档 id（阈值见 [stageFromSuspicion]；与 thespis SUSPICION_STAGES 对齐）。
const suspicionStageNone = 'none'; // 0~19：未注意
const suspicionStageNoticed = 'noticed'; // 20~44：侧目
const suspicionStageGossip = 'gossip'; // 45~69：流言
const suspicionStageProbing = 'probing'; // 70~94：当面试探
const suspicionStageConfirmed = 'confirmed'; // 95~100：证实

/// 浓度档中文标签（与 thespis SUSPICION_STAGE_LABELS 对齐）。
const suspicionStageLabels = <String, String>{
  suspicionStageNone: '未注意',
  suspicionStageNoticed: '侧目',
  suspicionStageGossip: '流言',
  suspicionStageProbing: '当面试探',
  suspicionStageConfirmed: '证实',
};

/// 证实档下限（真相揭示硬门槛）。
const suspicionConfirmedThreshold = 95;

/// 当面试探档下限。
const suspicionProbingThreshold = 70;

/// 流言档下限。
const suspicionGossipThreshold = 45;

/// 侧目档下限。
const suspicionNoticedThreshold = 20;

/// 怀疑值下界（结算后箝制）。
const suspicionMinValue = 0;

/// 怀疑值上界（结算后箝制）。
const suspicionMaxValue = 100;

/// 单条增量护栏：防一回合从"未注意"直冲"证实"。
const suspicionMaxDelta = 20;

/// reason 至多保留字数。
const suspicionMaxReasonChars = 100;

/// 台账至多保留条目数（按怀疑值降序截断）。
const suspicionMaxEntries = 12;

// ── 真相揭示 ──

/// 单条真相知情者上限。
const truthMaxKnowers = 6;

/// 真相文本快照上限（揭示时全文前 N 字）。
const truthMaxTextChars = 400;

/// 揭示方式说明上限。
const truthMaxHowChars = 200;

/// 揭示方式缺省文案。
const truthUnknownHow = '（未说明）';

// ── 数据结构：怀疑 ──

/// 单个角色的怀疑条目（导演私有台账一行）。
class SuspicionEntry {
  final String targetId;
  int value;
  String reason;
  int updatedAt;

  SuspicionEntry({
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

  factory SuspicionEntry.fromJson(Map<String, dynamic> json) {
    final value = (json['value'] as num?)?.toInt() ?? 0;
    return SuspicionEntry(
      targetId: json['targetId'] as String? ?? '',
      value: clampSuspicionValue(value),
      reason: json['reason'] as String? ?? '',
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 导演产出侧的单条怀疑增量（target 用角色名或 id，结算时经映射解析为 id）。
class SuspicionUpdate {
  final String target;
  final int change;
  final String reason;

  const SuspicionUpdate({
    required this.target,
    required this.change,
    this.reason = '',
  });

  Map<String, dynamic> toJson() => {
        'target': target,
        'change': change,
        if (reason.isNotEmpty) 'reason': reason,
      };

  factory SuspicionUpdate.fromJson(Map<String, dynamic> json) {
    return SuspicionUpdate(
      target: json['target'] as String? ?? '',
      change: (json['change'] as num?)?.toInt() ?? 0,
      reason: json['reason'] as String? ?? '',
    );
  }
}

// ── 数据结构：真相 ──

/// 一条已揭示的真相（文本为揭示时的快照，作者改卡不失效）。
class RevealedTruth {
  final String charId;
  final String text;
  String how;
  List<String> knowers;
  int at;

  RevealedTruth({
    required this.charId,
    required this.text,
    required this.how,
    required List<String> knowers,
    this.at = 0,
  }) : knowers = List<String>.from(knowers);

  Map<String, dynamic> toJson() => {
        'charId': charId,
        'text': text,
        'how': how,
        'knowers': List<String>.from(knowers),
        'at': at,
      };

  factory RevealedTruth.fromJson(Map<String, dynamic> json) {
    final rawKnowers = json['knowers'];
    final knowers = rawKnowers is List
        ? rawKnowers
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .take(truthMaxKnowers)
            .toList()
        : <String>[];
    var text = json['text'] as String? ?? '';
    if (text.length > truthMaxTextChars) {
      text = text.substring(0, truthMaxTextChars);
    }
    return RevealedTruth(
      charId: json['charId'] as String? ?? '',
      text: text,
      how: json['how'] as String? ?? truthUnknownHow,
      knowers: knowers,
      at: (json['at'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 某角色视角下的一条已知真相（注入用：文本快照 + 归属者名 + 得知方式）。
class KnownTruth {
  final String text;
  final String from;
  final String how;

  const KnownTruth({
    required this.text,
    required this.from,
    required this.how,
  });
}

/// 真相揭示结算结果（纯函数，不改入参）。
class RevealResult {
  final bool ok;
  final RevealedTruth? truth;
  final bool merged;
  final String error;

  const RevealResult._({
    required this.ok,
    this.truth,
    this.merged = false,
    this.error = '',
  });

  factory RevealResult.success(RevealedTruth truth, {bool merged = false}) =>
      RevealResult._(ok: true, truth: truth, merged: merged);

  factory RevealResult.failure(String error) =>
      RevealResult._(ok: false, error: error);
}

// ── 怀疑：阶段推导与结算 ──

/// 怀疑值箝制到 0~100。
int clampSuspicionValue(int value) => value < suspicionMinValue
    ? suspicionMinValue
    : (value > suspicionMaxValue ? suspicionMaxValue : value);

/// 怀疑值 → 浓度档（none<20 / noticed≥20 / gossip≥45 / probing≥70 /
/// confirmed≥95；越界先箝制再推导）。
String stageFromSuspicion(int value) {
  final clamped = clampSuspicionValue(value);
  if (clamped >= suspicionConfirmedThreshold) return suspicionStageConfirmed;
  if (clamped >= suspicionProbingThreshold) return suspicionStageProbing;
  if (clamped >= suspicionGossipThreshold) return suspicionStageGossip;
  if (clamped >= suspicionNoticedThreshold) return suspicionStageNoticed;
  return suspicionStageNone;
}

/// 硬门槛：怀疑值必须已达"证实"档（非模型说了算）。
bool canReveal(int? suspicionValue) =>
    suspicionValue != null &&
    stageFromSuspicion(suspicionValue) == suspicionStageConfirmed;

/// 应用导演本回合给出的怀疑增量，返回新列表（不改入参；空增量原样返还；
/// 空台账返回 null）。
///
/// - target 解析：[resolveTargetId] 优先（返回 null 即错名跳过，导演只认识名字，
///   错名不该让整包报废）；否则经 [nameToId] 归一——映射命中则转换；未传映射时
///   把非空串视为 id 本身（B1 体例）；传了映射仍未命中则视为错名跳过；
/// - 单条 change 截到 ±[suspicionMaxDelta]，0 增量跳过，结算值箝制 0~100；
/// - 只登记正增量（台账只收"被注意到"的事实）；减到 0 的条目退出台账；
/// - reason 去首尾空白后截断 [suspicionMaxReasonChars] 字，非空才覆盖旧 reason；
/// - 按怀疑值降序、至多 [suspicionMaxEntries] 条；空结果返回 null。
List<SuspicionEntry>? applySuspicionUpdates(
  List<SuspicionEntry>? entries,
  List<SuspicionUpdate> updates, {
  String? Function(String nameOrId)? resolveTargetId,
  Map<String, String> nameToId = const {},
  int now = 0,
}) {
  if (updates.isEmpty) return entries;
  final next = <SuspicionEntry>[
    for (final e in entries ?? const <SuspicionEntry>[])
      SuspicionEntry(
        targetId: e.targetId,
        value: e.value,
        reason: e.reason,
        updatedAt: e.updatedAt,
      ),
  ];
  for (final u in updates) {
    final raw = u.target.trim();
    if (raw.isEmpty) continue;
    final String? id;
    if (resolveTargetId != null) {
      id = resolveTargetId(raw);
    } else if (nameToId.containsKey(raw)) {
      id = nameToId[raw];
    } else {
      // B1 体例：未传映射时非空串视为 id 本身；传了映射仍未命中 = 错名。
      id = nameToId.isEmpty ? raw : null;
    }
    if (id == null || id.isEmpty) continue;
    var delta = u.change;
    if (delta > suspicionMaxDelta) delta = suspicionMaxDelta;
    if (delta < -suspicionMaxDelta) delta = -suspicionMaxDelta;
    if (delta == 0) continue;
    var reason = u.reason.trim();
    if (reason.length > suspicionMaxReasonChars) {
      reason = reason.substring(0, suspicionMaxReasonChars);
    }
    SuspicionEntry? ex;
    for (final e in next) {
      if (e.targetId == id) {
        ex = e;
        break;
      }
    }
    if (ex != null) {
      ex.value = clampSuspicionValue(ex.value + delta);
      if (reason.isNotEmpty) ex.reason = reason;
      ex.updatedAt = now;
    } else if (delta > 0) {
      next.add(SuspicionEntry(
        targetId: id,
        value: delta > suspicionMaxValue ? suspicionMaxValue : delta,
        reason: reason,
        updatedAt: now,
      ));
    }
  }
  next.removeWhere((e) => e.value <= 0);
  // M2 审查修复：加 targetId 次级排序——Dart sort 不稳定，等值条目 tie
  // 抖动会使结算侧 before/after JSON 比较误判"有变化"而落冗余台账行。
  next.sort((a, b) {
    final byValue = b.value.compareTo(a.value);
    return byValue != 0 ? byValue : a.targetId.compareTo(b.targetId);
  });
  if (next.length > suspicionMaxEntries) {
    next.removeRange(suspicionMaxEntries, next.length);
  }
  return next.isEmpty ? null : next;
}

/// 台账渲染为导演 prompt 段（每回合注入）：只描述"破绽被注意到多少"，浓淡调度
/// 交给导演技能；无条目返回空串（调用方整段省略）。
String suspicionSectionForDirector(
  List<SuspicionEntry>? entries, {
  Map<String, String> idToName = const {},
}) {
  if (entries == null || entries.isEmpty) return '';
  final lines = entries.map((e) {
    final name = idToName[e.targetId] ?? e.targetId;
    final label =
        suspicionStageLabels[stageFromSuspicion(e.value)] ?? e.value.toString();
    final tail = e.reason.isNotEmpty ? '——${e.reason}' : '';
    return '$name：${e.value}（$label）$tail';
  }).join('\n');
  final confirmed = entries.any(
      (e) => stageFromSuspicion(e.value) == suspicionStageConfirmed);
  return '\n【角色怀疑台账（你的私有调度状态）】\n$lines\n'
      '（怀疑≠真相：数值只代表"公开剧情流里的可观察破绽被注意到了多少"，'
      '素材只能来自公开流。按浓度安排侧目/流言/试探的浓淡；'
      '${confirmed ? '已有角色到达"证实"档——你可以在公开进程里自然公开相应真相。' : '数值未达"证实"档前，任何角色不得被依猜测语气定罪。'}）';
}

// ── 真相：揭示结算与注入 ──

/// 硬门槛校验 + 知情者解析（纯函数，不改入参）：
/// 目标非空 → 怀疑值达证实档 → 私密文本非空 → 知情者可解析；返回新条目或错误原因。
///
/// - [privateText] 为归属角色私密卡整段自由文本（调用方传入，不做 index 寻址）；
/// - 知情者经 [nameToId] 归一（未命中映射的非空串视为 id 本身，B1 体例），去重，
///   剔除归属者本人（自己不必"得知"自己的秘密），至多 [truthMaxKnowers] 个；
/// - [existing] 中已有同 charId 真相时返回合并结果（知情者并集，文本保留首次快照）。
RevealResult resolveReveal({
  required String targetCharId,
  required String privateText,
  required String how,
  required List<String> knowers,
  required int suspicionValue,
  Map<String, String> nameToId = const {},
  List<RevealedTruth> existing = const [],
  int now = 0,
}) {
  final target = targetCharId.trim();
  if (target.isEmpty) {
    return RevealResult.failure('目标角色不存在：$targetCharId');
  }
  if (!canReveal(suspicionValue)) {
    return RevealResult.failure(
        '怀疑值未达"证实"档（$suspicionValue < $suspicionConfirmedThreshold）');
  }
  final text = privateText.trim();
  if (text.isEmpty) {
    return RevealResult.failure('私密文本不存在（目标角色无可揭示内容）');
  }
  final snapshot = text.length > truthMaxTextChars
      ? text.substring(0, truthMaxTextChars)
      : text;
  var howText = how.trim();
  if (howText.length > truthMaxHowChars) {
    howText = howText.substring(0, truthMaxHowChars);
  }
  if (howText.isEmpty) howText = truthUnknownHow;

  final seen = <String>{};
  final ids = <String>[];
  for (final k in knowers) {
    final raw = k.trim();
    if (raw.isEmpty) continue;
    final id = nameToId[raw] ?? raw;
    if (id == target || !seen.add(id)) continue;
    ids.add(id);
    if (ids.length >= truthMaxKnowers) break;
  }
  if (ids.isEmpty) {
    return RevealResult.failure('知情者名单无法解析（需用角色名字）');
  }

  RevealedTruth? prior;
  for (final t in existing) {
    if (t.charId == target) {
      prior = t;
      break;
    }
  }
  if (prior != null) {
    final mergedKnowers = <String>[...prior.knowers];
    for (final id in ids) {
      if (!mergedKnowers.contains(id)) {
        if (mergedKnowers.length >= truthMaxKnowers) break;
        mergedKnowers.add(id);
      }
    }
    return RevealResult.success(
      RevealedTruth(
        charId: target,
        text: prior.text,
        how: howText,
        knowers: mergedKnowers,
        at: now,
      ),
      merged: true,
    );
  }
  return RevealResult.success(
    RevealedTruth(
      charId: target,
      text: snapshot,
      how: howText,
      knowers: ids,
      at: now,
    ),
  );
}

/// 应用揭示结果（原地写 [truths]；重复揭示合并知情者并更新 how/at，
/// 文本保留首次快照）。
void applyReveal(List<RevealedTruth> truths, RevealedTruth truth) {
  for (final t in truths) {
    if (t.charId == truth.charId) {
      for (final id in truth.knowers) {
        if (!t.knowers.contains(id)) {
          if (t.knowers.length >= truthMaxKnowers) break;
          t.knowers.add(id);
        }
      }
      t.how = truth.how;
      t.at = truth.at;
      return;
    }
  }
  truths.add(RevealedTruth(
    charId: truth.charId,
    text: truth.text,
    how: truth.how,
    knowers: truth.knowers,
    at: truth.at,
  ));
}

/// 某角色应看到的真相（注入用）：以揭示时的文本快照为准（作者改卡不失效）。
List<KnownTruth> truthsKnownBy(
  List<RevealedTruth>? truths,
  String charId, {
  Map<String, String> idToName = const {},
}) {
  if (truths == null || truths.isEmpty) return const [];
  final out = <KnownTruth>[];
  for (final t in truths) {
    if (!t.knowers.contains(charId)) continue;
    out.add(KnownTruth(
      text: t.text,
      from: idToName[t.charId] ?? t.charId,
      how: t.how,
    ));
  }
  return out;
}

/// 某角色在隔离断言里应豁免的文本（知情者的合法知悉，供 isolation 断言 ownTexts 用）。
List<String> truthTextsKnownBy(
    List<RevealedTruth>? truths, String charId) {
  if (truths == null || truths.isEmpty) return const [];
  return truths
      .where((t) => t.knowers.contains(charId))
      .map((t) => t.text)
      .toList();
}

/// 注入段：只对知情者渲染（无真相返回空串，不占 prompt）。
String knownTruthsSection(List<KnownTruth> list) {
  if (list.isEmpty) return '';
  final lines = list
      .map((t) => '· 关于「${t.from}」：${t.text}（你得知于：${t.how}）')
      .join('\n');
  return '【你已知道的真相】\n$lines\n'
      '（这些是你已经知道的事实，可以据此行动或质问；'
      '但不要在言行里复述原文——用你自己的话说。）';
}
