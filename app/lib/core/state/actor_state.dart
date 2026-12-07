// Actor State 系统（参考 denova internal/interactive/actor_state.go）。
//
// 职责：管理角色属性模板、状态实例、回合状态更新解析。
// 引擎层纯逻辑，不依赖 Flutter UI。
library;

import 'dart:math';

// ── 常量 ──

const maxActorStateFields = 64;
const maxInteractiveListItems = 24;
const maxInteractiveTextBytes = 4000;
const actorStateSchemaVersion = 3;

// ── 顶层系统 ──

class StoryDirectorActorStateSystem {
  final List<ActorStateTemplate> templates;
  final List<ActorStateInitialActor> initialActors;
  final List<ActorTraitPool> traitPools;

  const StoryDirectorActorStateSystem({
    this.templates = const [],
    this.initialActors = const [],
    this.traitPools = const [],
  });

  bool get isEmpty =>
      templates.isEmpty && initialActors.isEmpty && traitPools.isEmpty;

  Map<String, dynamic> toJson() => {
        'templates': templates.map((t) => t.toJson()).toList(),
        'initial_actors': initialActors.map((a) => a.toJson()).toList(),
        'trait_pools': traitPools.map((p) => p.toJson()).toList(),
      };

  factory StoryDirectorActorStateSystem.fromJson(Map<String, dynamic> json) {
    return StoryDirectorActorStateSystem(
      templates: (json['templates'] as List<dynamic>?)
              ?.map((e) =>
                  ActorStateTemplate.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      initialActors: (json['initial_actors'] as List<dynamic>?)
              ?.map((e) =>
                  ActorStateInitialActor.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      traitPools: (json['trait_pools'] as List<dynamic>?)
              ?.map(
                  (e) => ActorTraitPool.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }

  ActorStateTemplate? templateById(String id) {
    final normalized = normalizeActorStateID(id);
    for (final t in templates) {
      if (t.id == normalized) return t;
    }
    return null;
  }
}

// ── 状态模板 ──

class ActorStateTemplate {
  final String id;
  final String name;
  final String description;
  final List<ActorStateField> fields;
  final List<ActorTraitRule> traitRules;

  const ActorStateTemplate({
    required this.id,
    this.name = '',
    this.description = '',
    this.fields = const [],
    this.traitRules = const [],
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'fields': fields.map((f) => f.toJson()).toList(),
        'trait_rules': traitRules.map((r) => r.toJson()).toList(),
      };

  factory ActorStateTemplate.fromJson(Map<String, dynamic> json) {
    return ActorStateTemplate(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      description: json['description'] as String? ?? '',
      fields: (json['fields'] as List<dynamic>?)
              ?.map(
                  (e) => ActorStateField.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      traitRules: (json['trait_rules'] as List<dynamic>?)
              ?.map(
                  (e) => ActorTraitRule.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }

  /// 按名称/ID 查找字段（大小写不敏感）。
  ActorStateField? fieldByRef(String ref) {
    final key = ref.toLowerCase().trim();
    for (final f in fields) {
      if (f.name.toLowerCase() == key || f.id.toLowerCase() == key) return f;
    }
    return null;
  }
}

// ── 状态字段 ──

enum ActorStateFieldType { number, string, bool_, enum_, object, list }

enum ActorStateFieldDisplay { stat, inline_, block, list }

class ActorStateField {
  final String name;
  final ActorStateFieldType type;
  final dynamic defaultValue;
  final double? min;
  final double? max;
  final List<String> options;
  final String description;
  final String updateInstruction;
  final String group;
  final ActorStateFieldDisplay? display;

  String get id => name;

  const ActorStateField({
    required this.name,
    this.type = ActorStateFieldType.string,
    this.defaultValue,
    this.min,
    this.max,
    this.options = const [],
    this.description = '',
    this.updateInstruction = '',
    this.group = '',
    this.display,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'type': type.name,
        if (defaultValue != null) 'default': defaultValue,
        if (min != null) 'min': min,
        if (max != null) 'max': max,
        if (options.isNotEmpty) 'options': options,
        'description': description,
        'update_instruction': updateInstruction,
        if (group.isNotEmpty) 'group': group,
        if (display != null) 'display': display!.name,
      };

  factory ActorStateField.fromJson(Map<String, dynamic> json) {
    return ActorStateField(
      name: json['name'] as String? ?? '',
      type: _parseFieldType(json['type'] as String?),
      defaultValue: json['default'],
      min: (json['min'] as num?)?.toDouble(),
      max: (json['max'] as num?)?.toDouble(),
      options: (json['options'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      description: json['description'] as String? ?? '',
      updateInstruction: json['update_instruction'] as String? ?? '',
      group: json['group'] as String? ?? '',
      display: _parseFieldDisplay(json['display'] as String?),
    );
  }

  /// 规范化增量值（T1-9）：只做类型强转，**不做 min/max 钳制**。
  ///
  /// 负增量是扣血/扣钱的合法表达；对增量钳制会把 -10 钳成 0（min=0 字段
  /// 完全失效）或钳成 +min（min>0 字段"扣减变增加"）。min/max 钳制应作用于
  /// old+delta 之后的结果值，见 [clampAddOpResults]。
  /// 无法解析为数字的增量按 0（no-op）。
  dynamic normalizeDelta(dynamic value) {
    if (type == ActorStateFieldType.number) {
      return _toNumber(value) ?? 0.0;
    }
    return value;
  }

  /// 规范化字段值。
  dynamic normalizeValue(dynamic value) {
    switch (type) {
      case ActorStateFieldType.number:
        final n = _toNumber(value);
        if (n == null) return defaultValue ?? 0.0;
        if (min != null && n < min!) return min;
        if (max != null && n > max!) return max;
        return n;
      case ActorStateFieldType.bool_:
        return value is bool ? value : (defaultValue ?? false);
      case ActorStateFieldType.enum_:
        final s = value.toString().trim();
        return options.contains(s) ? s : (defaultValue ?? options.firstOrNull);
      case ActorStateFieldType.object:
        return value is Map<String, dynamic> ? value : (defaultValue ?? {});
      case ActorStateFieldType.list:
        return value is List ? value : (defaultValue ?? []);
      case ActorStateFieldType.string:
        return value.toString().trim();
    }
  }
}

ActorStateFieldType _parseFieldType(String? s) {
  switch (s) {
    case 'number':
      return ActorStateFieldType.number;
    case 'bool':
      return ActorStateFieldType.bool_;
    case 'enum':
      return ActorStateFieldType.enum_;
    case 'object':
      return ActorStateFieldType.object;
    case 'list':
      return ActorStateFieldType.list;
    default:
      return ActorStateFieldType.string;
  }
}

ActorStateFieldDisplay? _parseFieldDisplay(String? s) {
  switch (s) {
    case 'stat':
      return ActorStateFieldDisplay.stat;
    case 'inline':
      return ActorStateFieldDisplay.inline_;
    case 'block':
      return ActorStateFieldDisplay.block;
    case 'list':
      return ActorStateFieldDisplay.list;
    default:
      return null;
  }
}

double? _toNumber(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) {
    final parsed = double.tryParse(value);
    if (parsed != null) return parsed;
  }
  return null;
}

// ── Trait 系统 ──

class ActorTraitRule {
  final String poolId;
  final int drawCount;

  const ActorTraitRule({required this.poolId, this.drawCount = 1});

  Map<String, dynamic> toJson() => {
        'pool_id': poolId,
        'draw_count': drawCount,
      };

  factory ActorTraitRule.fromJson(Map<String, dynamic> json) {
    return ActorTraitRule(
      poolId: json['pool_id'] as String? ?? '',
      drawCount: (json['draw_count'] as num?)?.toInt() ?? 1,
    );
  }
}

class ActorTraitPool {
  final String id;
  final String name;
  final String description;
  final List<ActorTraitDefinition> traits;

  const ActorTraitPool({
    required this.id,
    this.name = '',
    this.description = '',
    this.traits = const [],
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'traits': traits.map((t) => t.toJson()).toList(),
      };

  factory ActorTraitPool.fromJson(Map<String, dynamic> json) {
    return ActorTraitPool(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      description: json['description'] as String? ?? '',
      traits: (json['traits'] as List<dynamic>?)
              ?.map((e) =>
                  ActorTraitDefinition.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }
}

class ActorTraitDefinition {
  final String id;
  final String name;
  final String summary;
  final double weight;

  const ActorTraitDefinition({
    required this.id,
    this.name = '',
    this.summary = '',
    this.weight = 1.0,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'summary': summary,
        'weight': weight,
      };

  factory ActorTraitDefinition.fromJson(Map<String, dynamic> json) {
    return ActorTraitDefinition(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      summary: json['summary'] as String? ?? '',
      weight: (json['weight'] as num?)?.toDouble() ?? 1.0,
    );
  }
}

class ActorTraitInstance {
  final String poolId;
  final String poolName;
  final String traitId;
  final String name;
  final String summary;
  final String sourceKind;
  final String sourceId;
  final String sourceTurnId;

  const ActorTraitInstance({
    required this.poolId,
    this.poolName = '',
    required this.traitId,
    required this.name,
    this.summary = '',
    this.sourceKind = '',
    this.sourceId = '',
    this.sourceTurnId = '',
  });

  Map<String, dynamic> toJson() => {
        'pool_id': poolId,
        'pool_name': poolName,
        'trait_id': traitId,
        'name': name,
        'summary': summary,
        'source_kind': sourceKind,
        'source_id': sourceId,
        'source_turn_id': sourceTurnId,
      };

  factory ActorTraitInstance.fromJson(Map<String, dynamic> json) {
    return ActorTraitInstance(
      poolId: json['pool_id'] as String? ?? '',
      poolName: json['pool_name'] as String? ?? '',
      traitId: json['trait_id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      summary: json['summary'] as String? ?? '',
      sourceKind: json['source_kind'] as String? ?? '',
      sourceId: json['source_id'] as String? ?? '',
      sourceTurnId: json['source_turn_id'] as String? ?? '',
    );
  }
}

// ── 初始角色 ──

class ActorStateInitialActor {
  final String id;
  final String name;
  final String templateId;
  final String role;
  final String description;
  final Map<String, dynamic> state;

  const ActorStateInitialActor({
    required this.id,
    this.name = '',
    required this.templateId,
    this.role = '',
    this.description = '',
    this.state = const {},
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'template_id': templateId,
        'role': role,
        'description': description,
        'state': state,
      };

  factory ActorStateInitialActor.fromJson(Map<String, dynamic> json) {
    return ActorStateInitialActor(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      templateId: json['template_id'] as String? ?? '',
      role: json['role'] as String? ?? '',
      description: json['description'] as String? ?? '',
      state: (json['state'] as Map<String, dynamic>?) ?? {},
    );
  }
}

// ── 状态更新（回合提交） ──

enum ActorStateOpType { set, add, remove }

class ActorStateOp {
  final ActorStateOpType op;
  final String actorId;
  final String fieldId;
  final dynamic value;
  final String reason;
  final String sourceTurnId;
  final String sourceKind;
  final String sourceId;

  const ActorStateOp({
    required this.op,
    required this.actorId,
    required this.fieldId,
    this.value,
    this.reason = '',
    this.sourceTurnId = '',
    this.sourceKind = '',
    this.sourceId = '',
  });

  Map<String, dynamic> toJson() => {
        'op': op.name,
        'actor_id': actorId,
        'field_id': fieldId,
        if (value != null) 'value': value,
        'reason': reason,
        'source_turn_id': sourceTurnId,
        'source_kind': sourceKind,
        'source_id': sourceId,
      };

  factory ActorStateOp.fromJson(Map<String, dynamic> json) {
    return ActorStateOp(
      op: _parseOpType(json['op'] as String?),
      actorId: json['actor_id'] as String? ?? '',
      fieldId: json['field_id'] as String? ?? '',
      value: json['value'],
      reason: json['reason'] as String? ?? '',
      sourceTurnId: json['source_turn_id'] as String? ?? '',
      sourceKind: json['source_kind'] as String? ?? '',
      sourceId: json['source_id'] as String? ?? '',
    );
  }
}

ActorStateOpType _parseOpType(String? s) {
  switch (s) {
    case 'add':
      return ActorStateOpType.add;
    case 'remove':
      return ActorStateOpType.remove;
    default:
      return ActorStateOpType.set;
  }
}

class ActorStatePatch {
  final String actorId;
  final String actorName;
  final String templateId;
  final String role;
  final String description;
  final Map<String, dynamic> state;
  final String reason;
  final String sourceTurnId;

  const ActorStatePatch({
    required this.actorId,
    this.actorName = '',
    this.templateId = '',
    this.role = '',
    this.description = '',
    this.state = const {},
    this.reason = '',
    this.sourceTurnId = '',
  });

  Map<String, dynamic> toJson() => {
        'actor_id': actorId,
        if (actorName.isNotEmpty) 'actor_name': actorName,
        if (templateId.isNotEmpty) 'template_id': templateId,
        if (role.isNotEmpty) 'role': role,
        if (description.isNotEmpty) 'description': description,
        if (state.isNotEmpty) 'state': state,
        'reason': reason,
        'source_turn_id': sourceTurnId,
      };

  factory ActorStatePatch.fromJson(Map<String, dynamic> json) {
    return ActorStatePatch(
      actorId: json['actor_id'] as String? ?? '',
      actorName: json['actor_name'] as String? ?? '',
      templateId: json['template_id'] as String? ?? '',
      role: json['role'] as String? ?? '',
      description: json['description'] as String? ?? '',
      state: (json['state'] as Map<String, dynamic>?) ?? {},
      reason: json['reason'] as String? ?? '',
      sourceTurnId: json['source_turn_id'] as String? ?? '',
    );
  }
}

class ActorStatePatchResult {
  final List<String> appliedActors;
  final List<String> createdActors;
  final List<ActorStateOp> ops;

  const ActorStatePatchResult({
    this.appliedActors = const [],
    this.createdActors = const [],
    this.ops = const [],
  });

  bool get isEmpty => appliedActors.isEmpty;
}

// ── 回合状态更新（LLM 输出解析） ──

class TurnStateUpdate {
  final String op; // 'set' | 'delta' | 'remove'
  final String path; // e.g. "actors.protagonist.state.hp"
  final dynamic value;
  final String reason;

  const TurnStateUpdate({
    this.op = 'set',
    required this.path,
    this.value,
    this.reason = '',
  });

  Map<String, dynamic> toJson() => {
        'op': op,
        'path': path,
        if (value != null) 'value': value,
        'reason': reason,
      };

  factory TurnStateUpdate.fromJson(Map<String, dynamic> json) {
    return TurnStateUpdate(
      op: json['op'] as String? ?? 'set',
      path: json['path'] as String? ?? '',
      value: json['value'],
      reason: json['reason'] as String? ?? '',
    );
  }
}

// ── 规范化 / 验证 ──

/// 规范化 Actor ID（只保留 ASCII 字母数字、-、_）。
String normalizeActorStateID(String id) {
  return id.trim().replaceAll(RegExp(r'[^a-zA-Z0-9\-_]'), '');
}

/// 规范化状态面板 Actor ID（移除控制字符和点号）。
String normalizeStatePanelActorID(String id) {
  return id
      .trim()
      .replaceAll(RegExp(r'[\x00-\x1F\x7F.]'), '')
      .trim();
}

/// 规范化字段名。
String normalizeActorStateFieldName(String value) {
  return value.trim();
}

/// 验证字段名。
String? validateActorStateFieldName(String value) {
  final name = normalizeActorStateFieldName(value);
  if (name.isEmpty) return '状态字段名称不能为空';
  if (name.contains('/')) return '状态字段名称不能包含路径分隔符 "/"';
  return null;
}

/// 从系统 + patches 验证并编译 ActorStatePatch。
ActorStatePatchResult validateActorStatePatches(
  StoryDirectorActorStateSystem system,
  List<ActorStatePatch> patches,
  String sourceTurnId,
) {
  final applied = <String>[];
  final created = <String>[];
  final ops = <ActorStateOp>[];
  final seen = <String>{};

  for (final patch in patches.take(maxInteractiveListItems)) {
    final actorId = normalizeStatePanelActorID(patch.actorId);
    if (actorId.isEmpty) continue;

    final templateId = normalizeActorStateID(patch.templateId);
    final template = system.templateById(templateId);
    if (template == null) continue;

    final created_ = !seen.contains(actorId);
    if (created_) {
      seen.add(actorId);
      created.add(actorId);
    }
    applied.add(actorId);

    for (final entry in patch.state.entries) {
      final field = template.fieldByRef(entry.key);
      if (field == null) continue;
      final normalized = field.normalizeValue(entry.value);
      ops.add(ActorStateOp(
        op: ActorStateOpType.set,
        actorId: actorId,
        fieldId: field.id,
        value: normalized,
        reason: patch.reason,
        sourceTurnId: sourceTurnId,
      ));
    }
  }

  return ActorStatePatchResult(
    appliedActors: applied,
    createdActors: created,
    ops: ops,
  );
}

/// 从 JSON 解析回合状态更新列表。
List<TurnStateUpdate> parseTurnStateUpdates(dynamic raw) {
  if (raw is! List) return [];
  return raw
      .whereType<Map<String, dynamic>>()
      .map((e) => TurnStateUpdate.fromJson(e))
      .take(maxInteractiveListItems)
      .toList();
}

/// 将 ActorStateOp 列表应用到状态 Map。
Map<String, dynamic> applyActorStateOps(
  Map<String, dynamic> currentState,
  List<ActorStateOp> ops,
) {
  final state = Map<String, dynamic>.from(currentState);
  final actors = (state['actors'] as Map<String, dynamic>?) ?? {};
  state['actors'] = actors;

  for (final op in ops) {
    final actorId = normalizeStatePanelActorID(op.actorId);
    final actor = (actors[actorId] as Map<String, dynamic>?) ?? {};
    actors[actorId] = actor;

    final actorState =
        (actor['state'] as Map<String, dynamic>?) ?? {};
    actor['state'] = actorState;

    switch (op.op) {
      case ActorStateOpType.set:
        actorState[op.fieldId] = op.value;
      case ActorStateOpType.add:
        final current = actorState[op.fieldId];
        if (current is num && op.value is num) {
          actorState[op.fieldId] = current + (op.value as num);
        }
      case ActorStateOpType.remove:
        actorState.remove(op.fieldId);
    }
  }

  return state;
}

/// 对 add 类型 op 的结果值做 min/max 钳制（T1-9）。
///
/// 增量本身不钳制（见 [ActorStateField.normalizeDelta]）；钳制作用于
/// old+delta 之后的结果值。须在 [applyActorStateOps] 之后调用。
/// [fieldById] 按 fieldId 查字段定义（查不到/非 number 字段跳过）。
void clampAddOpResults(
  Map<String, dynamic> state,
  List<ActorStateOp> ops,
  ActorStateField? Function(String fieldId) fieldById,
) {
  final actors = state['actors'] as Map<String, dynamic>?;
  if (actors == null) return;
  for (final op in ops) {
    if (op.op != ActorStateOpType.add) continue;
    final field = fieldById(op.fieldId);
    if (field == null || field.type != ActorStateFieldType.number) continue;
    final actor = actors[normalizeStatePanelActorID(op.actorId)];
    if (actor is! Map<String, dynamic>) continue;
    final actorState = actor['state'];
    if (actorState is! Map<String, dynamic>) continue;
    final v = actorState[op.fieldId];
    if (v is num) actorState[op.fieldId] = field.normalizeValue(v);
  }
}

/// 生成默认的 Actor State 预设（5 套模板，对齐 denova actor-state.json）。
///
/// 模板清单：
/// - protagonist：主角（姓名/身份/等级/六维属性/AC/DC/HP/MP/持续效果/当前处境/技能/物品/关系）
/// - npc：重要角色（同主角简化 + 好感度 + 对主角已知信息）
/// - story_context：故事上下文（时间/地点/事件/在场角色/可承接钩子/世界局势/当前任务）
/// - opponent：对手（类型/威胁态势/弱点/退场条件）
/// - world_entities：世界实体（地点记录/势力记录）
StoryDirectorActorStateSystem defaultActorStateSystem() {
  return const StoryDirectorActorStateSystem(
    templates: [
      // ── 主角模板（对齐 denova protagonist） ──
      ActorStateTemplate(
        id: 'protagonist',
        name: '主角',
        description: '默认主角模板，适合大多数文字冒险',
        fields: [
          ActorStateField(
            name: 'name',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '姓名',
            updateInstruction: '主角的姓名，开局设定后一般不变。',
            group: '身份',
            display: ActorStateFieldDisplay.inline_,
          ),
          ActorStateField(
            name: 'role',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '身份/职业',
            updateInstruction: '主角的职业或身份头衔，如"剑士""学者"。',
            group: '身份',
            display: ActorStateFieldDisplay.inline_,
          ),
          ActorStateField(
            name: 'level',
            type: ActorStateFieldType.number,
            defaultValue: 1,
            min: 1,
            max: 999,
            description: '等级',
            updateInstruction: '主角等级，重大事件后可+1，不要随意跳级。',
            group: '属性',
            display: ActorStateFieldDisplay.stat,
          ),
          // 六维属性（对齐 denova D&D 风格）
          ActorStateField(
            name: 'str',
            type: ActorStateFieldType.number,
            defaultValue: 10,
            min: 1,
            max: 30,
            description: '力量',
            updateInstruction: '力量值（1-30），10 为常人水平，仅在剧情理由下调整。',
            group: '六维',
            display: ActorStateFieldDisplay.stat,
          ),
          ActorStateField(
            name: 'dex',
            type: ActorStateFieldType.number,
            defaultValue: 10,
            min: 1,
            max: 30,
            description: '敏捷',
            updateInstruction: '敏捷值（1-30），影响潜行/反应/精准。',
            group: '六维',
            display: ActorStateFieldDisplay.stat,
          ),
          ActorStateField(
            name: 'con',
            type: ActorStateFieldType.number,
            defaultValue: 10,
            min: 1,
            max: 30,
            description: '体质',
            updateInstruction: '体质值（1-30），影响耐力和抗性。',
            group: '六维',
            display: ActorStateFieldDisplay.stat,
          ),
          ActorStateField(
            name: 'int',
            type: ActorStateFieldType.number,
            defaultValue: 10,
            min: 1,
            max: 30,
            description: '智力',
            updateInstruction: '智力值（1-30），影响推理和学识。',
            group: '六维',
            display: ActorStateFieldDisplay.stat,
          ),
          ActorStateField(
            name: 'wis',
            type: ActorStateFieldType.number,
            defaultValue: 10,
            min: 1,
            max: 30,
            description: '感知',
            updateInstruction: '感知值（1-30），影响洞察和意志。',
            group: '六维',
            display: ActorStateFieldDisplay.stat,
          ),
          ActorStateField(
            name: 'cha',
            type: ActorStateFieldType.number,
            defaultValue: 10,
            min: 1,
            max: 30,
            description: '魅力',
            updateInstruction: '魅力值（1-30），影响交际和领导。',
            group: '六维',
            display: ActorStateFieldDisplay.stat,
          ),
          // 战斗参数
          ActorStateField(
            name: 'ac',
            type: ActorStateFieldType.number,
            defaultValue: 10,
            min: 0,
            max: 30,
            description: '防御等级（AC）',
            updateInstruction: '防御等级，装备更换时调整，一般 10-20。',
            group: '战斗',
            display: ActorStateFieldDisplay.stat,
          ),
          ActorStateField(
            name: 'dc',
            type: ActorStateFieldType.number,
            defaultValue: 8,
            min: 1,
            max: 30,
            description: '法术/技能难度等级（DC）',
            updateInstruction: '主角施法的难度等级，等级提升时可+1。',
            group: '战斗',
            display: ActorStateFieldDisplay.stat,
          ),
          ActorStateField(
            name: 'hp',
            type: ActorStateFieldType.number,
            defaultValue: 100,
            min: 0,
            max: 9999,
            description: '生命值',
            updateInstruction: '生命值，受伤时减少，治疗时恢复，归零则濒死。',
            group: '战斗',
            display: ActorStateFieldDisplay.stat,
          ),
          ActorStateField(
            name: 'mp',
            type: ActorStateFieldType.number,
            defaultValue: 100,
            min: 0,
            max: 9999,
            description: '魔力/能量',
            updateInstruction: '魔力值，施法时消耗，休息时恢复。',
            group: '战斗',
            display: ActorStateFieldDisplay.stat,
          ),
          // 状态与处境
          ActorStateField(
            name: 'status',
            type: ActorStateFieldType.enum_,
            defaultValue: '正常',
            options: ['正常', '受伤', '中毒', '虚弱', '强化', '无敌'],
            description: '当前状态',
            updateInstruction: '当前状态标识，只能从枚举中选取。',
            group: '属性',
            display: ActorStateFieldDisplay.inline_,
          ),
          ActorStateField(
            name: 'active_effects',
            type: ActorStateFieldType.list,
            defaultValue: [],
            description: '持续效果',
            updateInstruction: '当前附加的持续效果列表，如"中毒(3回合)""祝福"。效果到期自动移除。',
            group: '属性',
            display: ActorStateFieldDisplay.list,
          ),
          ActorStateField(
            name: 'current_situation',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '当前处境',
            updateInstruction: '主角当前所处的处境一句话描述，如"独自潜入密室""与守卫对峙"。',
            group: '信息',
            display: ActorStateFieldDisplay.block,
          ),
          // 资源
          ActorStateField(
            name: 'gold',
            type: ActorStateFieldType.number,
            defaultValue: 0,
            min: 0,
            description: '金币',
            updateInstruction: '金币数量，支出时减少，获取时增加。',
            group: '资源',
            display: ActorStateFieldDisplay.stat,
          ),
          ActorStateField(
            name: 'inventory',
            type: ActorStateFieldType.list,
            defaultValue: [],
            description: '背包物品',
            updateInstruction: '主角持有的物品列表，获得时添加，消耗/丢失时移除。',
            group: '资源',
            display: ActorStateFieldDisplay.list,
          ),
          ActorStateField(
            name: 'skills',
            type: ActorStateFieldType.list,
            defaultValue: [],
            description: '技能',
            updateInstruction: '主角已习得的技能列表，学习时添加，一般不删除。',
            group: '资源',
            display: ActorStateFieldDisplay.list,
          ),
          // 关系
          ActorStateField(
            name: 'reputation',
            type: ActorStateFieldType.number,
            defaultValue: 0,
            min: -100,
            max: 100,
            description: '声望',
            updateInstruction: '声望值（-100 到 100），正面事迹+，负面事件-。',
            group: '关系',
            display: ActorStateFieldDisplay.stat,
          ),
          ActorStateField(
            name: 'relationships',
            type: ActorStateFieldType.list,
            defaultValue: [],
            description: '关系',
            updateInstruction: '与重要角色的关系列表，如"导师：尊敬""宿敌：敌对"。',
            group: '关系',
            display: ActorStateFieldDisplay.list,
          ),
          ActorStateField(
            name: 'notes',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '备注/当前目标',
            updateInstruction: '主角的当前目标或备注，自由文本。',
            group: '信息',
            display: ActorStateFieldDisplay.block,
          ),
        ],
      ),
      // ── NPC / 重要角色模板（对齐 denova important_character） ──
      ActorStateTemplate(
        id: 'npc',
        name: 'NPC',
        description: '非玩家角色模板，含好感度与对主角已知信息',
        fields: [
          ActorStateField(
            name: 'name',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '姓名',
            updateInstruction: 'NPC 姓名。',
            group: '身份',
            display: ActorStateFieldDisplay.inline_,
          ),
          ActorStateField(
            name: 'role',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '当前角色/身份',
            updateInstruction: 'NPC 的身份头衔，如"商人""守卫队长"。',
            group: '身份',
            display: ActorStateFieldDisplay.inline_,
          ),
          ActorStateField(
            name: 'hp',
            type: ActorStateFieldType.number,
            defaultValue: 50,
            min: 0,
            max: 9999,
            description: '生命值',
            updateInstruction: '生命值，受伤时减少。',
            group: '属性',
            display: ActorStateFieldDisplay.stat,
          ),
          ActorStateField(
            name: 'affinity',
            type: ActorStateFieldType.number,
            defaultValue: 0,
            min: -100,
            max: 100,
            description: '对主角好感度',
            updateInstruction: '好感度（-100 到 100），主角行为影响时调整。-100 仇恨，0 中立，100 敬爱。',
            group: '关系',
            display: ActorStateFieldDisplay.stat,
          ),
          ActorStateField(
            name: 'known_about_protagonist',
            type: ActorStateFieldType.list,
            defaultValue: [],
            description: '对主角已知信息',
            updateInstruction: '该 NPC 已知关于主角的信息列表，如"知道主角是剑士""见过主角施法"。未知信息不能填。',
            group: '关系',
            display: ActorStateFieldDisplay.list,
          ),
          ActorStateField(
            name: 'status',
            type: ActorStateFieldType.enum_,
            defaultValue: '正常',
            options: ['正常', '受伤', '中毒', '虚弱', '强化', '敌对', '友善', '死亡'],
            description: '当前状态',
            updateInstruction: 'NPC 状态，包含关系状态（敌对/友善）和生命状态（死亡）。',
            group: '属性',
            display: ActorStateFieldDisplay.inline_,
          ),
          ActorStateField(
            name: 'notes',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '备注',
            updateInstruction: 'NPC 的行为动机或备注，自由文本。',
            group: '信息',
            display: ActorStateFieldDisplay.block,
          ),
        ],
      ),
      // ── 故事上下文模板（对齐 denova story_context） ──
      ActorStateTemplate(
        id: 'story_context',
        name: '故事上下文',
        description: '当前故事的环境与上下文状态',
        fields: [
          ActorStateField(
            name: 'time',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '当前时间',
            updateInstruction: '当前故事内时间，如"第三天黄昏""月圆之夜"。',
            group: '时空',
            display: ActorStateFieldDisplay.inline_,
          ),
          ActorStateField(
            name: 'location',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '当前地点',
            updateInstruction: '当前所在地点，如"王城酒馆""地下迷宫二层"。',
            group: '时空',
            display: ActorStateFieldDisplay.inline_,
          ),
          ActorStateField(
            name: 'current_event',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '当前事件',
            updateInstruction: '正在发生的事件一句话描述。',
            group: '事件',
            display: ActorStateFieldDisplay.block,
          ),
          ActorStateField(
            name: 'present_characters',
            type: ActorStateFieldType.list,
            defaultValue: [],
            description: '在场角色',
            updateInstruction: '当前场景中在场的角色 ID 列表。',
            group: '事件',
            display: ActorStateFieldDisplay.list,
          ),
          ActorStateField(
            name: 'plot_hooks',
            type: ActorStateFieldType.list,
            defaultValue: [],
            description: '可承接钩子',
            updateInstruction: '当前可承接的剧情钩子列表，如"神秘信件未拆封""酒馆传闻"。',
            group: '事件',
            display: ActorStateFieldDisplay.list,
          ),
          ActorStateField(
            name: 'world_situation',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '世界局势',
            updateInstruction: '宏观世界局势一句话描述，如"两国交战""瘟疫蔓延"。',
            group: '世界',
            display: ActorStateFieldDisplay.block,
          ),
          ActorStateField(
            name: 'current_quest',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '当前任务',
            updateInstruction: '主角当前的主要任务或目标。',
            group: '事件',
            display: ActorStateFieldDisplay.block,
          ),
        ],
      ),
      // ── 对手模板（对齐 denova opponent） ──
      ActorStateTemplate(
        id: 'opponent',
        name: '对手',
        description: '敌对角色或势力的状态',
        fields: [
          ActorStateField(
            name: 'name',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '姓名/名称',
            updateInstruction: '对手的姓名或势力名称。',
            group: '身份',
            display: ActorStateFieldDisplay.inline_,
          ),
          ActorStateField(
            name: 'type',
            type: ActorStateFieldType.enum_,
            defaultValue: '个人',
            options: ['个人', '团体', '势力', '怪物', '抽象威胁'],
            description: '类型',
            updateInstruction: '对手的类型，决定后续字段的解读方式。',
            group: '身份',
            display: ActorStateFieldDisplay.inline_,
          ),
          ActorStateField(
            name: 'threat_level',
            type: ActorStateFieldType.enum_,
            defaultValue: '中等',
            options: ['微小', '轻微', '中等', '严重', '致命'],
            description: '威胁态势',
            updateInstruction: '对主角的威胁等级，影响剧情紧张度。',
            group: '威胁',
            display: ActorStateFieldDisplay.stat,
          ),
          ActorStateField(
            name: 'weakness',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '弱点',
            updateInstruction: '对手的弱点或可利用之处，主角未知时填"未知"。',
            group: '威胁',
            display: ActorStateFieldDisplay.block,
          ),
          ActorStateField(
            name: 'exit_condition',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '退场条件',
            updateInstruction: '该对手退场所需的条件，如"被击败""达成协议""真相揭露"。',
            group: '威胁',
            display: ActorStateFieldDisplay.block,
          ),
          ActorStateField(
            name: 'notes',
            type: ActorStateFieldType.string,
            defaultValue: '',
            description: '备注',
            updateInstruction: '对手的动机或额外信息。',
            group: '信息',
            display: ActorStateFieldDisplay.block,
          ),
        ],
      ),
      // ── 世界实体模板（对齐 denova world_entities） ──
      ActorStateTemplate(
        id: 'world_entities',
        name: '世界实体',
        description: '地点与势力的持久记录',
        fields: [
          ActorStateField(
            name: 'places',
            type: ActorStateFieldType.list,
            defaultValue: [],
            description: '地点记录',
            updateInstruction: '已发现的地点列表，每项形如"地点名：一句话描述"。',
            group: '地理',
            display: ActorStateFieldDisplay.list,
          ),
          ActorStateField(
            name: 'factions',
            type: ActorStateFieldType.list,
            defaultValue: [],
            description: '势力记录',
            updateInstruction: '已知势力列表，每项形如"势力名：立场/态度"。',
            group: '势力',
            display: ActorStateFieldDisplay.list,
          ),
          ActorStateField(
            name: 'lore_facts',
            type: ActorStateFieldType.list,
            defaultValue: [],
            description: '世界事实',
            updateInstruction: '已确立的世界设定事实，不可与既有事实矛盾。',
            group: '设定',
            display: ActorStateFieldDisplay.list,
          ),
        ],
      ),
    ],
    traitPools: [
      ActorTraitPool(
        id: 'personality',
        name: '性格特征',
        traits: [
          ActorTraitDefinition(id: 'brave', name: '勇敢', summary: '面对危险不退缩', weight: 1.0),
          ActorTraitDefinition(id: 'cautious', name: '谨慎', summary: '三思而后行', weight: 1.0),
          ActorTraitDefinition(id: 'clever', name: '聪慧', summary: '善于分析和推理', weight: 1.0),
          ActorTraitDefinition(id: 'loyal', name: '忠诚', summary: '对盟友不弃不离', weight: 1.0),
          ActorTraitDefinition(id: 'ambitious', name: '野心', summary: '追求权力和地位', weight: 1.0),
        ],
      ),
    ],
  );
}

/// 构建 Actor State 的 prompt 上下文摘要（注入 LLM）。
///
/// 注入内容包括：
/// - 模板字段清单（含 type/min/max/default/update_instruction）
/// - 当前各 actor 的状态值
///
/// update_instruction 会作为"填值指引"注入，让 LLM 按 schema 填值而非自由发挥。
String buildActorStateContext(
  StoryDirectorActorStateSystem system,
  Map<String, dynamic>? currentState,
) {
  if (system.isEmpty) return '';

  final buf = StringBuffer();
  buf.writeln('## Actor State');
  buf.writeln();

  final actors = (currentState?['actors'] as Map<String, dynamic>?) ?? {};

  for (final template in system.templates) {
    buf.writeln('### ${template.name} (${template.id})');
    if (template.description.isNotEmpty) {
      buf.writeln(template.description);
    }
    buf.writeln('可追踪字段：');
    for (final field in template.fields) {
      final desc = field.description.isNotEmpty ? ' — ${field.description}' : '';
      final constraint = _fieldConstraintSummary(field);
      buf.writeln('- ${field.name} (${field.type.name})$desc$constraint');
      if (field.updateInstruction.isNotEmpty) {
        buf.writeln('  填值指引：${field.updateInstruction}');
      }
    }
    buf.writeln();
  }

  if (actors.isNotEmpty) {
    buf.writeln('### 当前状态');
    for (final entry in actors.entries) {
      final actor = entry.value as Map<String, dynamic>?;
      if (actor == null) continue;
      final name = actor['name'] as String? ?? entry.key;
      final actorState = actor['state'] as Map<String, dynamic>? ?? {};
      buf.writeln('**$name** (${entry.key}):');
      for (final se in actorState.entries) {
        buf.writeln('  ${se.key}: ${se.value}');
      }
      buf.writeln();
    }
  }

  return buf.toString();
}

/// 生成字段约束摘要（min/max/options）。
String _fieldConstraintSummary(ActorStateField field) {
  final parts = <String>[];
  if (field.min != null || field.max != null) {
    final lo = field.min?.toString() ?? '';
    final hi = field.max?.toString() ?? '';
    parts.add('范围 $lo~$hi');
  }
  if (field.options.isNotEmpty) {
    parts.add('枚举[${field.options.join('/')}]');
  }
  if (field.defaultValue != null) {
    parts.add('默认 ${field.defaultValue}');
  }
  if (parts.isEmpty) return '';
  return '（${parts.join('，')}）';
}

// ── Trait 抽取 ──

/// 从 trait 池按 weight 加权随机抽取 n 个 traits（不重复）。
///
/// [pool] trait 池
/// [drawCount] 抽取数量
/// [rng] 随机数生成器（可传入 seed 控制结果，测试用）
/// [sourceKind]/[sourceId]/[sourceTurnId] 源信息写入 trait instance
List<ActorTraitInstance> drawTraitsFromPool(
  ActorTraitPool pool,
  int drawCount, {
  Random? rng,
  String sourceKind = 'initial',
  String sourceId = '',
  String sourceTurnId = '',
}) {
  if (pool.traits.isEmpty || drawCount <= 0) return [];
  final random = rng ?? Random();
  final available = [...pool.traits];
  final drawn = <ActorTraitInstance>[];
  final count = drawCount > available.length ? available.length : drawCount;

  for (var i = 0; i < count; i++) {
    final totalWeight = available.fold(0.0, (s, t) => s + t.weight);
    if (totalWeight <= 0) {
      // 全零权重，均匀随机
      final idx = random.nextInt(available.length);
      final trait = available.removeAt(idx);
      drawn.add(_toTraitInstance(
          pool, trait, sourceKind, sourceId, sourceTurnId));
      continue;
    }
    // 加权随机
    var r = random.nextDouble() * totalWeight;
    for (var j = 0; j < available.length; j++) {
      r -= available[j].weight;
      if (r <= 0) {
        final trait = available.removeAt(j);
        drawn.add(_toTraitInstance(
            pool, trait, sourceKind, sourceId, sourceTurnId));
        break;
      }
    }
  }
  return drawn;
}

ActorTraitInstance _toTraitInstance(
  ActorTraitPool pool,
  ActorTraitDefinition trait,
  String sourceKind,
  String sourceId,
  String sourceTurnId,
) {
  return ActorTraitInstance(
    poolId: pool.id,
    poolName: pool.name,
    traitId: trait.id,
    name: trait.name,
    summary: trait.summary,
    sourceKind: sourceKind,
    sourceId: sourceId,
    sourceTurnId: sourceTurnId,
  );
}

// ── 初始状态生成 ──

/// 从系统配置生成开局 actor state 实例。
///
/// 遍历 [system.initialActors]，对每个用 template defaults + instance overrides
/// + trait 抽取，生成完整的 actor state map。
/// 返回形如 `{"actors": {actor_id: {name, template_id, role, state, traits}}}` 的结构，
/// 可直接作为 [GameEngineConfig.actorState] 使用。
Map<String, dynamic> bootstrapInitialActors(
  StoryDirectorActorStateSystem system, {
  Random? rng,
}) {
  if (system.isEmpty) return {};
  final random = rng ?? Random();
  final actors = <String, dynamic>{};

  for (final initial in system.initialActors) {
    final actorId = normalizeStatePanelActorID(initial.id);
    if (actorId.isEmpty) continue;

    final template = system.templateById(initial.templateId);
    if (template == null) continue;

    // 从 template defaults 生成 state
    final actorState = <String, dynamic>{};
    for (final field in template.fields) {
      actorState[field.id] = field.normalizeValue(field.defaultValue);
    }
    // 用 initial.state 覆盖
    for (final entry in initial.state.entries) {
      final field = template.fieldByRef(entry.key);
      if (field != null) {
        actorState[field.id] = field.normalizeValue(entry.value);
      }
    }

    // Trait 抽取（按 template.traitRules）
    final traits = <ActorTraitInstance>[];
    for (final rule in template.traitRules) {
      final pool =
          system.traitPools.where((p) => p.id == rule.poolId).firstOrNull;
      if (pool == null) continue;
      traits.addAll(drawTraitsFromPool(
        pool,
        rule.drawCount,
        rng: random,
        sourceKind: 'initial',
        sourceId: actorId,
      ));
    }

    actors[actorId] = {
      'name': initial.name,
      'template_id': template.id,
      'role': initial.role,
      'description': initial.description,
      'state': actorState,
      if (traits.isNotEmpty)
        'traits': traits.map((t) => t.toJson()).toList(),
    };
  }

  return {'actors': actors};
}

/// 从会话成员卡派生开局 actor state。
///
/// 默认 5 套模板自身不带 initial_actors，[bootstrapInitialActors] 对默认系统
/// 会空转（F1）。此函数把每个会话成员卡物化为一张 npc 模板 actor（name 取
/// 卡名并预填 state.name），外加一个 story_context 模板 actor 作为时空/事件
/// 锚点；自定义系统应优先走 [bootstrapInitialActors]（initial_actors 优先）。
Map<String, dynamic> bootstrapActorsFromMembers(
  StoryDirectorActorStateSystem system,
  Map<String, Map<String, dynamic>> cards, {
  Random? rng,
}) {
  if (system.isEmpty) return {};
  final initials = <ActorStateInitialActor>[];
  if (system.templateById('npc') != null) {
    for (final entry in cards.entries) {
      final actorId = normalizeStatePanelActorID(entry.key);
      if (actorId.isEmpty) continue;
      final cardName = entry.value['name']?.toString() ?? '';
      initials.add(ActorStateInitialActor(
        id: actorId,
        name: cardName,
        templateId: 'npc',
        state: cardName.isEmpty ? const <String, dynamic>{} : {'name': cardName},
      ));
    }
  }
  if (system.templateById('story_context') != null) {
    initials.add(const ActorStateInitialActor(
        id: 'story_context', templateId: 'story_context'));
  }
  if (initials.isEmpty) return bootstrapInitialActors(system, rng: rng);
  return bootstrapInitialActors(
    StoryDirectorActorStateSystem(
      templates: system.templates,
      initialActors: initials,
      traitPools: system.traitPools,
    ),
    rng: rng,
  );
}