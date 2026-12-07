// game_engine_config 列（schema v11）的 db 读写边界。
//
// 背景（tech-debt-actor-state-system.md + ui4-game-engine-split-plan.md）：
// 旧列 actor_state_system 是「游戏引擎总 blob」，配置与运行时混居，四个写点
// 整块覆盖，已产生 Bug A（Actor State 写回抹掉 directorAgentEnabled/reviewer）
// 与 Bug B（故事线快照读废弃 director 列）。v11 起列内 JSON 物理分层
// （结构见 game_engine_structure.dart 文件头），本文件是唯一的 db 读写入口：
//
// - 引擎读：loadGameEngineView（组装「展开视图」，形状与 v10 旧 blob 一致，
//   GameEngineConfig.fromJson / 既有 UI 读方无感消费）
// - 引擎写：writeDirectorRuntime / writeActorState（只碰运行时，配置不可能被抹）
// - UI 写：writeConfigOverrides / resetConfigOverrides（只碰配置覆盖）
// - 快照：currentRuntimeDirectorJson / restoreDirectorRuntimeFromJson
//
// 生效配置 = 小说级 config（scenarios.data.gameEngineConfig，规范化）
//          + config_overrides 深合并；actor_state 当前值只存
//          conversations.actor_state 列（单源，v11 收敛双写）。
//
// 引擎层纯 Dart，不 import Flutter UI。
library;

import 'dart:convert';

import 'package:drift/drift.dart';

import '../db/app_database.dart';
import '../util.dart';
import 'director.dart';
import 'game_engine_structure.dart';
import 'relationships.dart';
import 'suspicion.dart';

export 'game_engine_structure.dart';
export 'suspicion.dart';

// ── 视图组装（向后兼容旧形状的展开视图） ───────────────────────────────────

/// 组装「展开视图」：形状与 v10 旧 blob 一致（GameEngineConfig.fromJson 可直接
/// 解析），供引擎运行时（handleUser → character_turn）与 UI（会话设置 /
/// actor_state_panel）无感消费。内容 = 生效用户配置 + runtime.director 运行时
/// 字段合入 + actor_state 列值注入。
///
/// [novelConfigOverride]：调用方已持有小说级底座时传入，跳过 scenarios
/// 查询（附录-9：handleUser 每角色 turn 重读视图，novel 底座一轮只查一次）。
Future<Map<String, dynamic>> loadGameEngineView(
    AppDatabase db, Conversation row,
    {Map<String, dynamic>? novelConfigOverride}) async {
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  final overrides = structure['config_overrides'] as Map<String, dynamic>;
  final runtime = structure['runtime'] as Map<String, dynamic>;

  // 小说级底座（novelId 为空或小说无配置时为空 Map）
  var novelConfig = <String, dynamic>{};
  if (novelConfigOverride != null) {
    novelConfig = novelConfigOverride;
  } else if (row.novelId != null) {
    final srow = await (db.select(db.scenarios)
          ..where((t) => t.id.equals(row.novelId!)))
        .getSingleOrNull();
    if (srow != null) {
      try {
        final data = jsonDecode(srow.data) as Map<String, dynamic>;
        final cfg = data['gameEngineConfig'];
        if (cfg is Map<String, dynamic>) {
          novelConfig = normalizeGameEngineConfig(cfg);
        }
      } catch (e) {
        logSwallowed('loadGameEngineView(novel ${row.novelId})', e, redact: true); // T2-15
      }
    }
  }

  final config = mergeGameEngineConfig(novelConfig, overrides);

  // 组装视图
  final view = Map<String, dynamic>.from(config);

  // director：用户字段（config.director）+ 运行时字段（runtime.director）+
  // events 按 event_status 恢复 status。
  // M2-B4 T3：suspicion / revealed_truths 随 runtime.director 进展开视图
  // （只读透传：怀疑只进导演轮 prompt，真相按知情者进角色轮；角色轮绝不
  // 直接读本键——透传由 generation_handler 快照 + 注册表注入完成）。
  final userDirector =
      (config['director'] as Map<String, dynamic>?) ?? <String, dynamic>{};
  final runtimeDirector =
      (runtime['director'] as Map<String, dynamic>?) ?? <String, dynamic>{};
  final directorView = Map<String, dynamic>.from(userDirector);
  runtimeDirector.forEach((k, v) {
    if (k != 'event_status') directorView[k] = v;
  });
  final events = directorView['events'];
  if (events is List) {
    // 事件 status 统一规范化：runtime.event_status 有记录用之，否则默认
    // available（config 层的事件定义不带 status——normalize 已剥除）
    final eventStatus = runtimeDirector['event_status'];
    final statusMap = eventStatus is Map ? eventStatus : null;
    directorView['events'] = events
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .map((e) {
      final id = e['id'];
      final s = statusMap != null && id is String ? statusMap[id] : null;
      if (s is String) {
        e['status'] = s;
      } else {
        e['status'] ??= DirectorEventStatus.available.name;
      }
      return e;
    }).toList();
  }
  view['director'] = directorView;

  // actor_state：从列注入（单源）
  if (row.actorState != null) {
    try {
      view['actor_state'] = jsonDecode(row.actorState!);
    } catch (e) {
      logSwallowed('loadGameEngineView(actor_state)', e, redact: true); // T2-15
    }
  }
  return view;
}

/// 读取会话生效配置的纯用户部分（剧本包导出 / UI-4 layers 用：
/// 无运行时字段、无 actor_state）。
Future<Map<String, dynamic>> loadEffectiveUserConfig(
    AppDatabase db, Conversation row) async {
  final view = await loadGameEngineView(db, row);
  return normalizeGameEngineConfig(view);
}

/// 读取配置分层（UI-4「共享值 + 覆盖项」渲染用）：
/// {novel: 小说级 config（规范化）, overrides: 会话覆盖}。
Future<Map<String, dynamic>> loadGameEngineConfigLayers(
    AppDatabase db, Conversation row) async {
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  var novelConfig = <String, dynamic>{};
  if (row.novelId != null) {
    final srow = await (db.select(db.scenarios)
          ..where((t) => t.id.equals(row.novelId!)))
        .getSingleOrNull();
    if (srow != null) {
      try {
        final data = jsonDecode(srow.data) as Map<String, dynamic>;
        final cfg = data['gameEngineConfig'];
        if (cfg is Map<String, dynamic>) {
          novelConfig = normalizeGameEngineConfig(cfg);
        }
      } catch (e) {
        logSwallowed(
            'loadGameEngineConfigLayers(novel ${row.novelId})', e, redact: true); // T2-15
      }
    }
  }
  return {
    'novel': novelConfig,
    'overrides': structure['config_overrides'],
  };
}

// ── 写入助手（引擎运行时 / UI 配置保存的唯一入口） ─────────────────────────

/// 更新会话级配置覆盖（UI 保存入口）：patch 深合并进 config_overrides，
/// runtime 原样保留。director 子键按键合并（events 整组替换）。
Future<void> writeConfigOverrides(
    AppDatabase db, String sessionId, Map<String, dynamic> patch) async {
  final row = await _conversationsRow(db, sessionId);
  if (row == null) return;
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  final overrides = structure['config_overrides'] as Map<String, dynamic>;
  final merged = mergeGameEngineConfig(overrides, normalizeGameEngineConfig(patch));
  structure['config_overrides'] = merged;
  await _writeColumn(db, sessionId, structure);
}

/// 清空会话级覆盖（UI「重置为小说配置」）：overrides 清空，runtime 保留。
Future<void> resetConfigOverrides(AppDatabase db, String sessionId) async {
  final row = await _conversationsRow(db, sessionId);
  if (row == null) return;
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  structure['config_overrides'] = <String, dynamic>{};
  await _writeColumn(db, sessionId, structure);
}

/// 删除部分覆盖键（UI-4 行内「重置该段」：删键后该段回到跟随小说）。
/// runtime 保留。
Future<void> removeConfigOverrideKeys(
    AppDatabase db, String sessionId, List<String> keys) async {
  if (keys.isEmpty) return;
  final row = await _conversationsRow(db, sessionId);
  if (row == null) return;
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  final overrides = structure['config_overrides'] as Map<String, dynamic>;
  overrides.removeWhere((k, _) => keys.contains(k));
  await _writeColumn(db, sessionId, structure);
}

/// 写导演运行时（引擎写点）：以 DirectorConfig 全量提取运行时字段 +
/// event_status 写入 runtime.director。config_overrides 不动。
Future<void> writeDirectorRuntime(
    AppDatabase db, String sessionId, DirectorConfig config) async {
  final row = await _conversationsRow(db, sessionId);
  if (row == null) return;
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  final previous = _directorRuntimeOf(structure);
  // Keep future extension keys; replace only the runtime fields we own.
  previous.removeWhere(
      (key, _) => directorRuntimeKeys.contains(key) || key == 'event_status');
  previous.addAll(directorRuntimeJson(config));
  await _writeColumn(db, sessionId, structure);
}

/// 写当前角色状态值（引擎写点）：只写 actor_state 列（v11 单源，
/// blob 内不再有副本）。
Future<void> writeActorState(
    AppDatabase db, String sessionId, Map<String, dynamic> state) async {
  await (db.update(db.conversations)..where((t) => t.id.equals(sessionId)))
      .write(ConversationsCompanion(actorState: Value(jsonEncode(state))));
}

/// 读 T2 关系表（M2-B2：runtime.relationships，与 runtime.director 平级）。
/// 无记录/坏数据 → []（绝不抛错）。
Future<List<Relationship>> loadRelationships(
    AppDatabase db, String sessionId) async {
  final row = await _conversationsRow(db, sessionId);
  if (row == null) return [];
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  final runtime = structure['runtime'] as Map<String, dynamic>;
  return parseRelationshipsRuntime(runtime);
}

/// 写 T2 关系表（M2-B2：只碰 runtime.relationships，配置与 director 运行时不动）。
Future<void> writeRelationships(
    AppDatabase db, String sessionId, List<Relationship> relationships) async {
  final row = await _conversationsRow(db, sessionId);
  if (row == null) return;
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  (structure['runtime'] as Map<String, dynamic>)[relationshipRuntimeKey] =
      relationshipsRuntimeJson(relationships);
  await _writeColumn(db, sessionId, structure);
}

// ── M2-B4 T3 怀疑台账 + 真相揭示（runtime.director 子键） ───────────────────
// 怀疑只进导演 prompt，绝不进角色轮；真相文本绝不进公开流，只按知情者注入。
// 只碰 runtime.director 的 suspicion / revealed_truths 子键，其余运行时字段
// （plan/event_status/…）与 config_overrides 原样保留。

Map<String, dynamic> _directorRuntimeOf(Map<String, dynamic> structure) {
  final runtime = structure['runtime'] as Map<String, dynamic>;
  final dir = runtime['director'];
  if (dir is Map<String, dynamic>) return dir;
  if (dir is Map) return Map<String, dynamic>.from(dir);
  final fresh = <String, dynamic>{};
  runtime['director'] = fresh;
  return fresh;
}

/// 读怀疑台账（runtime.director.suspicion）。无记录/坏数据 → []（绝不抛错）。
Future<List<SuspicionEntry>> loadSuspicion(
    AppDatabase db, String sessionId) async {
  final row = await _conversationsRow(db, sessionId);
  if (row == null) return [];
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  return parseSuspicionRuntime(_directorRuntimeOf(structure));
}

/// 写怀疑台账（只碰 runtime.director.suspicion）。
Future<void> writeSuspicion(
    AppDatabase db, String sessionId, List<SuspicionEntry>? entries) async {
  final row = await _conversationsRow(db, sessionId);
  if (row == null) return;
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  final dirRuntime = _directorRuntimeOf(structure);
  // M2 审查修复：空台账删键、不落 'suspicion': []（与 directorRuntimeJson
  // "缺省键不产生"惯例对齐；解析侧缺键/空 list 本就同义）。
  final json = suspicionRuntimeJson(entries ?? const <SuspicionEntry>[]);
  if (json.isEmpty) {
    dirRuntime.remove(suspicionRuntimeKey);
  } else {
    dirRuntime[suspicionRuntimeKey] = json;
  }
  await _writeColumn(db, sessionId, structure);
}

/// 读已揭示真相（runtime.director.revealed_truths）。无记录/坏数据 → []。
Future<List<RevealedTruth>> loadRevealedTruths(
    AppDatabase db, String sessionId) async {
  final row = await _conversationsRow(db, sessionId);
  if (row == null) return [];
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  return parseRevealedTruthsRuntime(_directorRuntimeOf(structure));
}

/// 写已揭示真相（只碰 runtime.director.revealed_truths）。
Future<void> writeRevealedTruths(
    AppDatabase db, String sessionId, List<RevealedTruth> truths) async {
  final row = await _conversationsRow(db, sessionId);
  if (row == null) return;
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  _directorRuntimeOf(structure)[revealedTruthsRuntimeKey] =
      revealedTruthsRuntimeJson(truths);
  await _writeColumn(db, sessionId, structure);
}

/// 快照用：提取 runtime.director 的 JSON 串（存入 story_lines 快照）。
/// 无运行时（导演未启用/从未运行）返回 null。
Future<String?> currentRuntimeDirectorJson(
    AppDatabase db, String sessionId) async {
  final row = await _conversationsRow(db, sessionId);
  if (row == null) return null;
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  final runtimeDirector =
      structure['runtime']['director'] as Map<String, dynamic>?;
  if (runtimeDirector == null || runtimeDirector.isEmpty) return null;
  return jsonEncode(runtimeDirector);
}

/// 快照恢复：把快照里的 directorJson 写回 runtime.director。
/// 容忍历史快照（旧 director 列格式 / 旧 blob 格式，Bug B 修复后的来源链）。
Future<void> restoreDirectorRuntimeFromJson(
    AppDatabase db, String sessionId, String? directorJson) async {
  final row = await _conversationsRow(db, sessionId);
  if (row == null) return;
  final structure = decodeGameEngineColumn(row.gameEngineConfig);
  (structure['runtime'] as Map<String, dynamic>)['director'] =
      parseDirectorRuntimeJson(directorJson, strict: true);
  await _writeColumn(db, sessionId, structure);
}

// ── 内部 ────────────────────────────────────────────────────────────────────

Future<Conversation?> _conversationsRow(
    AppDatabase db, String sessionId) async {
  return (db.select(db.conversations)..where((t) => t.id.equals(sessionId)))
      .getSingleOrNull();
}

Future<void> _writeColumn(
    AppDatabase db, String sessionId, Map<String, dynamic> structure) async {
  await (db.update(db.conversations)..where((t) => t.id.equals(sessionId)))
      .write(ConversationsCompanion(
          gameEngineConfig: Value(encodeGameEngineColumn(structure))));
}
