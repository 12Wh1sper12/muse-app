// game_engine_config 列（schema v11）的 JSON 结构纯函数。
//
// 与 game_engine_store.dart 的分工：本文件只做结构转换（无 drift / db 依赖），
// 供三处共用——db 迁移（app_database.dart v11）、store（db 读写边界）、
// 备份导入（api.dart importAll）。结构说明见 store 文件头。
//
// 列内 JSON 结构（v11）：
// {
//   "config_overrides": { ... },  // 会话级配置覆盖（sparse patch）
//   "runtime": { "director": { ...运行时字段, event_status: {id: status} } }
// }
//
// 引擎层纯 Dart，不 import Flutter UI / drift。
library;

import 'dart:convert';

import 'director.dart';
import 'relationships.dart';
import 'suspicion.dart';

// ── 结构常量 ────────────────────────────────────────────────────────────────

/// DirectorConfig 用户可编辑键（留在 config / config_overrides）。
const directorUserKeys = {
  'enabled',
  'run_policy',
  'events', // 事件定义（含 enabled）；status 属运行时，存 runtime.event_status
  'director_content',
  'review_interval',
  'content_rules',
  'director_mode', // 剧场模式 A5：导演全知/不知情会话级开关
};

/// DirectorConfig 运行时键（只存 runtime.director）。
const directorRuntimeKeys = {
  'plan_status',
  'plan_summary',
  'last_run_turn',
  'turns_since_review',
  'director_plan',
  'agent_brief',
  // B7：世界状态投影 + 世界游标（对齐 thespis world_state / worldCursor）。
  'world_state',
  'current_event',
  'current_location',
  // C12：导演剧情梗概 + 压缩水位（对齐 thespis directorMemory）。
  'director_memory',
  'director_memory_watermark',
  // D15：作者舞台指令（对齐 thespis directorNotes）。
  'author_notes',
  // M2-B4 T3：怀疑台账 + 已揭示真相（只存 runtime.director，配置层不可见）。
  'suspicion',
  'revealed_truths',
};

// ── 纯函数：结构转换（迁移 / 备份导入 / 容错共用） ──────────────────────────

/// v10 旧 blob（GameEngineConfig.toJson 超集）→ v11 新结构。
/// 按决策 D4：旧 config 整体保留为 config_overrides（迁移后行为不变，
/// 想跟随小说配置的用户在设置页「重置」）。actor_state 子键丢弃（列已有）。
Map<String, dynamic> splitLegacyGameEngineBlob(Map<String, dynamic> legacy) {
  final overrides = normalizeGameEngineConfig(legacy);
  return {
    'config_overrides': overrides,
    'runtime': {'director': _runtimeFromLegacyDirector(legacy)},
  };
}

/// 剥离运行时字段，得到纯用户配置（用作小说级底座 / 剧本包导出 / 迁移 overrides）。
/// - director 子键：剥运行时键（directorRuntimeKeys）
/// - events[].status：剥除（status 属运行时）
/// - actor_state 子键：剥除（当前值只存 actor_state 列）
Map<String, dynamic> normalizeGameEngineConfig(Map<String, dynamic> config) {
  final out = Map<String, dynamic>.from(config)..remove('actor_state');
  final director = out['director'];
  if (director is Map<String, dynamic>) {
    final userDirector = <String, dynamic>{};
    director.forEach((k, v) {
      if (!directorRuntimeKeys.contains(k)) userDirector[k] = v;
    });
    final events = userDirector['events'];
    if (events is List) {
      userDirector['events'] = events
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e)..remove('status'))
          .toList();
    }
    out['director'] = userDirector;
  }
  return out;
}

/// 底座 config + 覆盖 patch 深合并 → 生效的纯用户配置。
/// - 顶层键：patch 有则覆盖（director 特殊深合并）
/// - director 子键：按键覆盖；patch 提供了 events 则整组替换
Map<String, dynamic> mergeGameEngineConfig(
    Map<String, dynamic> base, Map<String, dynamic> patch) {
  final merged = Map<String, dynamic>.from(base);
  for (final entry in patch.entries) {
    if (entry.key == 'director' &&
        entry.value is Map<String, dynamic> &&
        merged['director'] is Map<String, dynamic>) {
      final dirMerged = Map<String, dynamic>.from(merged['director'] as Map);
      (entry.value as Map<String, dynamic>)
          .forEach((k, v) => dirMerged[k] = v);
      merged['director'] = dirMerged;
    } else {
      merged[entry.key] = entry.value;
    }
  }
  return merged;
}

/// 旧 blob.director（用户+运行时混居）→ runtime.director（含 event_status）。
Map<String, dynamic> _runtimeFromLegacyDirector(Map<String, dynamic> legacy) {
  final director = legacy['director'];
  final runtime = <String, dynamic>{};
  if (director is Map<String, dynamic>) {
    director.forEach((k, v) {
      if (directorRuntimeKeys.contains(k)) runtime[k] = v;
    });
    final events = director['events'];
    if (events is List) {
      final status = <String, String>{};
      for (final e in events) {
        // 只记非默认状态（与 directorRuntimeJson 对齐；available 是默认，
        // 视图组装时缺失即回退 available）
        if (e is Map &&
            e['id'] is String &&
            e['status'] is String &&
            e['status'] != 'available') {
          status[e['id'] as String] = e['status'] as String;
        }
      }
      if (status.isNotEmpty) runtime['event_status'] = status;
    }
  }
  return runtime;
}

/// DirectorConfig → runtime.director JSON（运行时键 + event_status）。
Map<String, dynamic> directorRuntimeJson(DirectorConfig config) {
  final runtime = <String, dynamic>{
    'plan_status': config.planStatus,
    'plan_summary': config.planSummary,
    'last_run_turn': config.lastRunTurn,
    'turns_since_review': config.turnsSinceReview,
    'director_plan': config.directorPlan,
    'agent_brief': config.agentBrief,
    // B7：世界状态与游标（缺省键不产生——空串不落键）。
    if (config.worldState.isNotEmpty) 'world_state': config.worldState,
    if (config.currentEvent.isNotEmpty) 'current_event': config.currentEvent,
    if (config.currentLocation.isNotEmpty)
      'current_location': config.currentLocation,
    // C12：导演梗概 + 水位（缺省键不产生）。
    if (config.directorMemory.isNotEmpty) 'director_memory': config.directorMemory,
    if (config.directorMemoryWatermark > 0)
      'director_memory_watermark': config.directorMemoryWatermark,
    // D15：作者舞台指令（缺省键不产生）。
    if (config.authorNotes.isNotEmpty) 'author_notes': config.authorNotes,
    // M2-B4 T3：怀疑台账 + 已揭示真相（缺省键不产生——空台账不落键）。
    if (config.suspicion.isNotEmpty)
      'suspicion': [for (final e in config.suspicion) e.toJson()],
    if (config.revealedTruths.isNotEmpty)
      'revealed_truths': [for (final t in config.revealedTruths) t.toJson()],
  };
  final status = <String, String>{};
  for (final e in config.events) {
    if (e.status != DirectorEventStatus.available) {
      status[e.id] = e.status.name;
    }
  }
  if (status.isNotEmpty) runtime['event_status'] = status;
  return runtime;
}

/// 解析当前运行时快照或可核实的历史 DirectorConfig。
///
/// 数据库恢复必须使用 [strict]，损坏或歧义时抛错，不能清空原状态。
/// 默认容错保留旧纯读取调用的空值契约；未知当前运行时键仍原样保留。
Map<String, dynamic> parseDirectorRuntimeJson(String? directorJson,
    {bool strict = false}) {
  if (directorJson == null || directorJson.isEmpty) return {};
  try {
    final parsed = jsonDecode(directorJson);
    if (parsed is! Map<String, dynamic> || !_snapshotJsonValue(parsed)) {
      throw const FormatException('导演快照不是合法JSON对象');
    }
    if (parsed.isEmpty) return {};
    const runtimeOnlyKeys = {...directorRuntimeKeys, 'event_status'};
    final hasConfig = parsed.keys.any(directorUserKeys.contains);
    _checkSnapshotFields(parsed, {
      for (final key in directorRuntimeKeys)
        key: switch (key) {
          'last_run_turn' ||
          'turns_since_review' ||
          'director_memory_watermark' =>
            'number',
          'suspicion' || 'revealed_truths' => 'list',
          _ => 'string',
        },
      'event_status': 'status',
    });
    if (hasConfig) {
      // Historical writers mixed config and runtime; independent event_status
      // or unknown top-level fields have no verifiable legacy interpretation.
      if (parsed.containsKey('event_status') ||
          parsed.keys.any((key) =>
              !directorUserKeys.contains(key) &&
              !runtimeOnlyKeys.contains(key))) {
        throw const FormatException('导演快照混合格式无法安全核实');
      }
      _checkSnapshotFields(parsed, const {
        'enabled': 'bool',
        'run_policy': 'map',
        'events': 'list',
        'director_content': 'string',
        'review_interval': 'number',
        'content_rules': 'list',
        'director_mode': 'string',
      });
      return directorRuntimeJson(DirectorConfig.fromJson(parsed));
    }
    if (!parsed.keys.any(runtimeOnlyKeys.contains)) {
      throw const FormatException('导演快照缺少可核实的运行时结构');
    }
    // Current writers serialize runtime.director directly. A runtime anchor,
    // valid known shapes and absence of config structures permit lossless read.
    return parsed;
  } catch (_) {
    if (strict) {
      // Never include raw potentially private snapshot text in the error.
      throw const FormatException('导演快照格式无法安全核实；原数据已保留');
    }
    return {};
  }
}

bool _snapshotJsonValue(Object? value) => switch (value) {
      null || String() || bool() => true,
      num n => n.isFinite,
      List values => values.every(_snapshotJsonValue),
      Map values => values.keys.every((key) => key is String) &&
          values.values.every(_snapshotJsonValue),
      _ => false,
    };

void _checkSnapshotFields(
    Map<String, dynamic> data, Map<String, String> kinds) {
  for (final entry in kinds.entries) {
    final value = data[entry.key];
    if (value == null) continue; // historical optional fields may be null
    final valid = switch (entry.value) {
      'string' => value is String,
      'number' => value is num,
      'list' => value is List,
      'map' => value is Map,
      'bool' => value is bool,
      'status' => value is Map && value.values.every((v) => v is String),
      _ => false,
    };
    if (!valid) throw const FormatException('导演快照字段结构不合法');
  }
}

// ── T2 关系运行时（M2-B2：runtime.relationships） ────────────────────────────
// 关系是"公开元信息"（只基于本轮公开消息评估——玩家输入 + 角色正文；
// variant 旁路行天然不在评估输入内，不读私密卡）。
// 只用规则兜底（relationships.dart），不调 LLM。持久化位置：列内
// runtime.relationships = [Relationship JSON]（与 runtime.director 平级，
// 配置层不可见——小说底座/normalize/merge 均不感知，视图组装由调用方注入）。

/// runtime 命名空间下关系表的键名。
const relationshipRuntimeKey = 'relationships';

/// 玩家在关系台账里的显示名（存储 id 仍为 [playerSentinel]）。
const relationshipPlayerName = '玩家';

/// 容忍解析运行时中的关系表：
/// - Map 含 relationships 键 → 解析该键（List）
/// - List → 直接逐项解析
/// - 其他形状/坏数据 → []（绝不抛错）。
List<Relationship> parseRelationshipsRuntime(dynamic raw) {
  try {
    final list = raw is Map<String, dynamic>
        ? raw[relationshipRuntimeKey]
        : raw;
    if (list is! List) return [];
    return list
        .whereType<Map>()
        .map((e) => Relationship.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  } catch (_) {
    return [];
  }
}

/// 关系表 → 可存 runtime.relationships 的 JSON list。
List<Map<String, dynamic>> relationshipsRuntimeJson(
        List<Relationship> relationships) =>
    relationships.map((r) => r.toJson()).toList();

/// 关系台账行 content JSON（只读卡渲染源，只含公开侧信息）：
/// {relationships: [{from,to,from_name,to_name,affinity,stage,recent_event?}],
///  deltas: [{from,to,delta,event,from_name,to_name}]}。
Map<String, dynamic> relationshipLedgerJson(
  List<Relationship> after,
  List<RelationshipDelta> deltas, {
  Map<String, String> idToName = const {},
}) {
  String nameOf(String id) => idToName[id] ?? id;
  return {
    'relationships': [
      for (final r in after)
        {
          'from': r.from,
          'to': r.to,
          'from_name': nameOf(r.from),
          'to_name': nameOf(r.to),
          'affinity': r.affinity,
          'stage': r.stage,
          if (r.recentEvent != null && r.recentEvent!.isNotEmpty)
            'recent_event': r.recentEvent,
        },
    ],
    'deltas': [
      for (final d in deltas)
        {
          ...d.toJson(),
          'from_name': nameOf(d.from),
          'to_name': nameOf(d.to),
        },
    ],
  };
}

// ── T3 怀疑台账 + 真相揭示运行时（M2-B4：runtime.director 子键） ──────────
// 怀疑是导演私有调度状态：只进导演 prompt（suspicionSectionForDirector），
// 绝不进角色轮（character_turn.dart 不感知本键）。真相文本绝不进公开流，
// 只按知情者注入角色轮（truthTextsKnownBy/truthsKnownBy）。
// 持久化形状：runtime.director 内
//   suspicion = [SuspicionEntry JSON]、revealed_truths = [RevealedTruth JSON]。
// 配置层不可见（小说底座/normalize/merge 均不感知，normalize 剥运行时键；
// directorUserKeys 白名单不含本键——导演侧读写走展开视图/运行时键全量提取）。

/// runtime.director 内怀疑台账的键名。
const suspicionRuntimeKey = 'suspicion';

/// runtime.director 内已揭示真相的键名。
const revealedTruthsRuntimeKey = 'revealed_truths';

/// 容忍解析运行时中的怀疑台账：
/// - Map 含 suspicion 键 → 解析该键（List）
/// - List → 直接逐项解析
/// - 其他形状/坏数据 → []（绝不抛错）。
List<SuspicionEntry> parseSuspicionRuntime(dynamic raw) {
  try {
    final list = raw is Map<String, dynamic> ? raw[suspicionRuntimeKey] : raw;
    if (list is! List) return [];
    return list
        .whereType<Map>()
        .map((e) => SuspicionEntry.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  } catch (_) {
    return [];
  }
}

/// 容忍解析运行时中的已揭示真相（同口径：Map 键 / 裸 List / 坏数据 → []）。
List<RevealedTruth> parseRevealedTruthsRuntime(dynamic raw) {
  try {
    final list =
        raw is Map<String, dynamic> ? raw[revealedTruthsRuntimeKey] : raw;
    if (list is! List) return [];
    return list
        .whereType<Map>()
        .map((e) => RevealedTruth.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  } catch (_) {
    return [];
  }
}

/// 怀疑台账 → 可存 runtime.director.suspicion 的 JSON list。
List<Map<String, dynamic>> suspicionRuntimeJson(
        List<SuspicionEntry> entries) =>
    entries.map((e) => e.toJson()).toList();

/// 已揭示真相 → 可存 runtime.director.revealed_truths 的 JSON list。
List<Map<String, dynamic>> revealedTruthsRuntimeJson(
        List<RevealedTruth> truths) =>
    truths.map((t) => t.toJson()).toList();

/// 怀疑台账行 content JSON（只读卡渲染源，只含导演调度侧信息：怀疑值是
/// "公开流可观察破绽被注意多少"的调度计数，不含私密卡原文）：
/// {suspicion: [{target_id,target_name,value,stage,reason?,updated_at}]}。
Map<String, dynamic> suspicionLedgerJson(
  List<SuspicionEntry> after, {
  Map<String, String> idToName = const {},
}) {
  String nameOf(String id) => idToName[id] ?? id;
  return {
    'suspicion': [
      for (final e in after)
        {
          'target_id': e.targetId,
          'target_name': nameOf(e.targetId),
          'value': e.value,
          'stage': stageFromSuspicion(e.value),
          if (e.reason.isNotEmpty) 'reason': e.reason,
          'updated_at': e.updatedAt,
        },
    ],
  };
}

// ── 列 JSON 编解码（容忍旧结构与脏数据） ───────────────────────────────────

/// 解析 game_engine_config 列原文 → {config_overrides, runtime}。
/// - null / 空 / 非法 JSON → 空结构
/// - 新结构（含 config_overrides 或 runtime 键）→ 原样返回（补齐缺失命名空间）
/// - 旧结构（v10 blob，异常数据兜底）→ splitLegacyGameEngineBlob 升级
Map<String, dynamic> decodeGameEngineColumn(String? raw) {
  if (raw == null || raw.isEmpty) return emptyGameEngineStructure();
  try {
    final parsed = jsonDecode(raw);
    if (parsed is! Map<String, dynamic>) return emptyGameEngineStructure();
    if (parsed.containsKey('config_overrides') ||
        parsed.containsKey('runtime')) {
      return {
        'config_overrides':
            (parsed['config_overrides'] as Map<String, dynamic>?) ?? {},
        'runtime': (parsed['runtime'] as Map<String, dynamic>?) ?? {},
      };
    }
    // 旧结构兜底：视为全量 overrides（与 v11 迁移的 D4 语义一致）
    return splitLegacyGameEngineBlob(parsed);
  } catch (_) {
    return emptyGameEngineStructure();
  }
}

Map<String, dynamic> emptyGameEngineStructure() => {
      'config_overrides': <String, dynamic>{},
      'runtime': <String, dynamic>{},
    };

String encodeGameEngineColumn(Map<String, dynamic> structure) =>
    jsonEncode(structure);
