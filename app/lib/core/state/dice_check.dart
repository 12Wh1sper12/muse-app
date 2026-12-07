// TRPG 检定系统（参考 denova internal/interactive/orchestration.go）。
//
// 职责：d20 掷骰、难度判定、优劣势、状态加成绑定、四档后果。
// 引擎层纯逻辑，不依赖 Flutter UI。
library;

import 'dart:math';

// ── 常量 ──

const defaultDice = '1d20';
const defaultDiceSides = 20;

/// 五档难度 → d20 目标值
const difficultyTargets = {
  'very_easy': 2.0,
  'easy': 5.0,
  'normal': 10.0,
  'hard': 15.0,
  'very_hard': 20.0,
};

enum RollMode { normal, advantage, disadvantage }

enum FailurePolicy { failForward, successAtCost, blocked, hardFailure }

enum CheckOutcome { criticalSuccess, success, failure, criticalFailure }

// ── 数据结构 ──

class TurnCheckRequest {
  final String action;
  final String intent;
  final String challenge;
  final String cost;
  final String state;
  final String difficulty;
  final RollMode rollMode;
  final double modifier;
  final List<TurnCheckBonus> bonuses;
  final TurnCheckOutcomes outcomes;

  const TurnCheckRequest({
    required this.action,
    required this.intent,
    required this.challenge,
    required this.cost,
    this.state = '',
    this.difficulty = 'normal',
    this.rollMode = RollMode.normal,
    this.modifier = 0.0,
    this.bonuses = const [],
    this.outcomes = const TurnCheckOutcomes(),
  });

  static String normalizeDifficulty(String s) {
    switch (s.trim().toLowerCase()) {
      case 'very_easy':
        return 'very_easy';
      case 'easy':
        return 'easy';
      case 'normal':
        return 'normal';
      case 'hard':
        return 'hard';
      case 'very_hard':
        return 'very_hard';
      default:
        return 'normal';
    }
  }

  double get baseTarget =>
      difficultyTargets[normalizeDifficulty(difficulty)] ?? 10.0;
}

class TurnCheckBonus {
  final String kind;
  final String actorId;
  final String fieldId;
  final String reason;
  final double value;

  const TurnCheckBonus({
    this.kind = '',
    this.actorId = '',
    this.fieldId = '',
    this.reason = '',
    required this.value,
  });

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'actor_id': actorId,
        'field_id': fieldId,
        'reason': reason,
        'value': value,
      };

  factory TurnCheckBonus.fromJson(Map<String, dynamic> json) {
    return TurnCheckBonus(
      kind: json['kind'] as String? ?? '',
      actorId: json['actor_id'] as String? ?? '',
      fieldId: json['field_id'] as String? ?? '',
      reason: json['reason'] as String? ?? '',
      value: (json['value'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class TurnCheckOutcomes {
  final TurnCheckOutcome criticalSuccess;
  final TurnCheckOutcome success;
  final TurnCheckOutcome failure;
  final TurnCheckOutcome criticalFailure;

  const TurnCheckOutcomes({
    this.criticalSuccess = const TurnCheckOutcome(result: '大成功！行动完美达成，并获得额外收益。'),
    this.success = const TurnCheckOutcome(result: '行动成功，达成预期目标。'),
    this.failure = const TurnCheckOutcome(result: '行动失败，面临代价或阻碍。'),
    this.criticalFailure = const TurnCheckOutcome(result: '大失败！行动不仅失败，还带来严重后果。'),
  });

  TurnCheckOutcome forName(String name) {
    switch (name) {
      case 'critical_success':
        return criticalSuccess;
      case 'success':
        return success;
      case 'critical_failure':
        return criticalFailure;
      default:
        return failure;
    }
  }
}

class TurnCheckOutcome {
  final String result;
  final List<TurnCheckStateChange> stateChanges;

  const TurnCheckOutcome({
    this.result = '',
    this.stateChanges = const [],
  });
}

class TurnCheckStateChange {
  final String actorId;
  final String fieldId;
  final double change;
  final String reason;

  const TurnCheckStateChange({
    required this.actorId,
    required this.fieldId,
    required this.change,
    this.reason = '',
  });
}

class RuleResult {
  final String id;
  final String label;
  final String dice;
  final RollMode rollMode;
  final List<int> rolls;
  final int keptRoll;
  final double bonusTotal;
  final double baseTarget;
  final double modifier;
  final double target;
  final double total;
  final CheckOutcome outcome;
  final String result;
  final List<TurnCheckStateChange> stateChanges;
  final int seed;

  const RuleResult({
    required this.id,
    this.label = '',
    this.dice = defaultDice,
    this.rollMode = RollMode.normal,
    this.rolls = const [],
    this.keptRoll = 0,
    this.bonusTotal = 0.0,
    this.baseTarget = 10,
    this.modifier = 0.0,
    this.target = 10,
    this.total = 0.0,
    this.outcome = CheckOutcome.failure,
    this.result = '',
    this.stateChanges = const [],
    this.seed = 0,
  });

  /// 人类可读的检定结果摘要。
  String get summary {
    final outcomeText = switch (outcome) {
      CheckOutcome.criticalSuccess => '大成功',
      CheckOutcome.success => '成功',
      CheckOutcome.criticalFailure => '大失败',
      CheckOutcome.failure => '失败',
    };
    final rollStr = rollMode == RollMode.normal
        ? '${rolls.firstOrNull ?? keptRoll}'
        : '${rolls.join(', ')} → $keptRoll';
    final bonusStr = bonusTotal != 0 ? '${bonusTotal > 0 ? '+' : ''}${bonusTotal.toStringAsFixed(0)}' : '';
    return '🎲 $dice($rollStr)$bonusStr = ${total.toStringAsFixed(0)} / 目标 $target → $outcomeText';
  }
}

// ── 核心引擎 ──

/// 执行 d20 检定。
RuleResult resolveDiceCheck({
  required TurnCheckRequest request,
  int? seed,
}) {
  final rngSeed = seed ?? _cryptoRandomSeed();
  final rng = Random(rngSeed);
  final difficulty = TurnCheckRequest.normalizeDifficulty(request.difficulty);
  final baseTarget = difficultyTargets[difficulty] ?? 10.0;

  // 掷骰
  final rolls = <int>[];
  final rollCount = request.rollMode == RollMode.normal ? 1 : 2;
  for (var i = 0; i < rollCount; i++) {
    rolls.add(rng.nextInt(defaultDiceSides) + 1);
  }

  // 确定保留的掷骰结果
  int keptRoll;
  switch (request.rollMode) {
    case RollMode.advantage:
      keptRoll = rolls.reduce(max);
    case RollMode.disadvantage:
      keptRoll = rolls.reduce(min);
    case RollMode.normal:
      keptRoll = rolls.first;
  }

  // 计算加成
  final bonusTotal = request.bonuses.fold(0.0, (sum, b) => sum + b.value);
  final target = baseTarget + request.modifier;
  final total = keptRoll + bonusTotal;

  // 判定结果
  final outcome = _resolveOutcome(keptRoll, total, target);
  final oc = request.outcomes.forName(outcome.name);

  return RuleResult(
    id: 'check_1',
    label: request.challenge.isNotEmpty ? request.challenge : request.action,
    dice: defaultDice,
    rollMode: request.rollMode,
    rolls: rolls,
    keptRoll: keptRoll,
    bonusTotal: bonusTotal,
    baseTarget: baseTarget,
    modifier: request.modifier,
    target: target,
    total: total,
    outcome: outcome,
    result: oc.result,
    stateChanges: oc.stateChanges,
    seed: rngSeed,
  );
}

CheckOutcome _resolveOutcome(int keptRoll, double total, double target) {
  if (keptRoll == 20) return CheckOutcome.criticalSuccess;
  if (keptRoll == 1) return CheckOutcome.criticalFailure;
  if (total >= target + 10) return CheckOutcome.criticalSuccess;
  if (total >= target) return CheckOutcome.success;
  if (total <= target - 10) return CheckOutcome.criticalFailure;
  return CheckOutcome.failure;
}

int _cryptoRandomSeed() {
  return DateTime.now().microsecondsSinceEpoch ^
      (identityHashCode(Object()) & 0x7FFFFFFF);
}

// ── 检定 Prompt 构造 ──

/// 构建检定系统的 prompt 注入（告诉模型何时需要检定）。
///
/// [policy] 失败策略：注入对应的叙事指导，让 LLM 知道检定失败时如何推进剧情。
String buildDiceCheckPrompt({FailurePolicy? policy}) {
  final policyGuide = switch (policy) {
    FailurePolicy.failForward => '''
### 失败策略：失败推进（fail_forward）
检定失败时，**不要直接否定玩家行动**。优先让失败带来：时间压力增加、敌意上升、警戒度提高、资源消耗、关系损伤或后续劣势。让失败推动剧情向前，而不是让故事停滞。
''',
    FailurePolicy.successAtCost => '''
### 失败策略：代价成功（success_at_cost）
检定失败时，玩家可以**部分达成目标但付出代价**。代价可以是资源、关系、时间、健康或后续隐患。让失败变成"有条件成功"，保持故事节奏。
''',
    FailurePolicy.hardFailure => '''
### 失败策略：硬失败（hard_failure）
检定失败时，**直接否定行动并施加严重后果**。失败就是失败，不妥协。适用于生存恐怖、硬核写实战。
''',
    FailurePolicy.blocked => '''
### 失败策略：阻塞（blocked）
检定失败时，**行动无法进行**，玩家必须选择其他路径。不要让玩家反复尝试同一行动，引导其寻找替代方案。适用于解谜、OSR 风格。
''',
    null => '',
  };

  return '''
## TRPG 检定系统

当玩家尝试有风险、有阻碍或可能失败的行动时，需要进行 d20 检定。

### 检定格式
在需要检定时，使用以下格式：
```
<dice_check>
action: 玩家行动描述
intent: 行动意图
challenge: 风险/阻碍
cost: 失败代价
difficulty: very_easy|easy|normal|hard|very_hard
roll_mode: normal|advantage|disadvantage
</dice_check>
```

### 难度参考
- very_easy (DC 2): 几乎不可能失败
- easy (DC 5): 简单任务
- normal (DC 10): 需要一定能力
- hard (DC 15): 需要专业能力
- very_hard (DC 20): 接近极限的挑战

### 优劣势
- normal: 正常掷一次 d20
- advantage: 掷两次取高（有利条件）
- disadvantage: 掷两次取低（不利条件）

### 检定结果
- 自然 20: 大成功（自动）
- 自然 1: 大失败（自动）
- 总值 ≥ 目标 + 10: 大成功
- 总值 ≥ 目标: 成功
- 总值 ≤ 目标 - 10: 大失败
- 其他: 失败
$policyGuide''';
}

/// 从 LLM 回复中解析检定请求。
TurnCheckRequest? parseDiceCheckRequest(String content) {
  final regex = RegExp(r'<dice_check>(.*?)</dice_check>', dotAll: true);
  final match = regex.firstMatch(content);
  if (match == null) return null;

  final block = match.group(1) ?? '';
  final action = _extractField(block, 'action');
  final intent = _extractField(block, 'intent');
  final challenge = _extractField(block, 'challenge');
  final cost = _extractField(block, 'cost');

  if (action.isEmpty || intent.isEmpty || challenge.isEmpty || cost.isEmpty) {
    return null;
  }

  final difficulty = _extractField(block, 'difficulty');
  final rollModeStr = _extractField(block, 'roll_mode');

  RollMode rollMode = RollMode.normal;
  switch (rollModeStr.toLowerCase().trim()) {
    case 'advantage':
      rollMode = RollMode.advantage;
    case 'disadvantage':
      rollMode = RollMode.disadvantage;
  }

  return TurnCheckRequest(
    action: action,
    intent: intent,
    challenge: challenge,
    cost: cost,
    difficulty: difficulty.isNotEmpty ? difficulty : 'normal',
    rollMode: rollMode,
  );
}

String _extractField(String block, String fieldName) {
  final regex = RegExp('$fieldName:\\s*(.+?)(?:\\n|\\r|\$)',
      multiLine: true, caseSensitive: false);
  final match = regex.firstMatch(block);
  return match?.group(1)?.trim() ?? '';
}

/// 将检定结果格式化为人类可读的叙述。
String formatDiceCheckResult(RuleResult result) {
  final buf = StringBuffer();
  buf.writeln('🎲 **检定结果**');
  buf.writeln();
  buf.writeln('| 项目 | 值 |');
  buf.writeln('|------|-----|');
  buf.writeln('| 掷骰 | ${result.dice}(${result.rolls.join(', ')}) → **${result.keptRoll}** |');
  if (result.bonusTotal != 0) {
    final sign = result.bonusTotal > 0 ? '+' : '';
    buf.writeln('| 加成 | $sign${result.bonusTotal.toStringAsFixed(0)} |');
  }
  buf.writeln('| 总值 | **${result.total.toStringAsFixed(0)}** |');
  buf.writeln('| 目标 | ${result.target.toStringAsFixed(0)} |');
  final outcomeText = switch (result.outcome) {
    CheckOutcome.criticalSuccess => '🌟 大成功',
    CheckOutcome.success => '✅ 成功',
    CheckOutcome.criticalFailure => '💀 大失败',
    CheckOutcome.failure => '❌ 失败',
  };
  buf.writeln('| 结果 | $outcomeText |');
  buf.writeln();
  if (result.result.isNotEmpty) {
    buf.writeln('> ${result.result}');
  }
  return buf.toString();
}

// ── Rule State Binding 辅助 ──

/// 从 actor state 读取某 actor 的某字段数值。
///
/// muse 的 Rule State Binding 采用 LLM 自主模式：actor state 已通过
/// `buildActorStateContext` 注入 prompt，LLM 在 `<dice_check>` 标签里
/// 自行计算 bonuses。本函数供引擎侧或测试读取字段值用，不强制绑定规则。
double? readActorStateValue(
  Map<String, dynamic>? actorState,
  String actorId,
  String fieldId,
) {
  if (actorState == null) return null;
  final actors = actorState['actors'];
  if (actors is! Map) return null;
  final actor = actors[actorId];
  if (actor is! Map) return null;
  final state = actor['state'];
  if (state is! Map) return null;
  final value = state[fieldId];
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}