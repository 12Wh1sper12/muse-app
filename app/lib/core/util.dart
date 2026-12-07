// 核心层共用小工具（C2 去重时自 chat_helpers / api / memory_* 抽出）。
//
// 纯 Dart，不依赖 Flutter：ID 生成、JSON 解码、世界书库条目拉取。
library;

import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';

import 'db/app_database.dart';

final _rand = Random();

/// 吞异常处的统一告警出口（glm53 T2-15）。
///
/// 空 catch 的容错语义保留（不上抛、走默认值/跳过），但必须留痕——
/// 此前 17 处静默吞异常，配置写失败/数据坏损完全无法排查。
/// [where] 出错位置（文件/函数语义名），[error] 捕获到的异常。
void logSwallowed(String where, Object error, {bool redact = false}) {
  developer.log(
      redact
          ? jsonEncode(
              {'location': where, 'error_type': error.runtimeType.toString()})
          : '$where：$error',
      name: 'muse.core',
      level: 900); // WARNING
}

/// 时间戳+随机数 ID 生成（消息/会话/记忆/用量主键）。
String newId() {
  final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
  final rnd = _rand.nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
  return '$ts$rnd';
}

/// JSON 字符串 → String 列表（member_ids / worldbook_ids 等）。
List<String> decodeStrList(String json) {
  try {
    final l = jsonDecode(json);
    return l is List ? l.cast<String>() : [];
  } catch (_) {
    return [];
  }
}

/// JSON 字符串 → Map 列表（世界书 entries 等）。
List<Map<String, dynamic>> decodeList(String json) {
  try {
    final l = jsonDecode(json);
    return l is List ? l.cast<Map<String, dynamic>>() : [];
  } catch (_) {
    return [];
  }
}

/// JSON 字符串 → Map（worldbook_state / director 等，可空输入）。
Map<String, dynamic> decodeDict(String? json) {
  if (json == null || json.isEmpty) return {};
  try {
    final d = jsonDecode(json);
    return d is Map<String, dynamic> ? d : {};
  } catch (_) {
    return {};
  }
}

/// 按 ID 拉取独立世界书库条目（挂载合并用，保持传入 ID 顺序）。
///
/// load_mode 处理（对齐 denova lore load_mode）：
/// - 'auto'（默认）：原样返回，由 scanWorldbook 按关键词扫描。
/// - 'resident'：整本常驻，给每条 entry 注入 `library_resident: true` 标记。
///   scanWorldbook 见到此标记会跳过关键词扫描直接命中，但仍受 token 预算约束
///   （区别于用户手动 constant: true，后者完全跳过预算）。
Future<List<Map<String, dynamic>>> fetchMountedEntries(
    AppDatabase db, List<String> ids) async {
  if (ids.isEmpty) return [];
  final rows =
      await (db.select(db.worldbooks)..where((t) => t.id.isIn(ids))).get();
  final byId = {for (final r in rows) r.id: r};
  final result = <Map<String, dynamic>>[];
  for (final id in ids) {
    try {
      final row = byId[id];
      if (row == null) continue;
      final l = jsonDecode(row.entries);
      if (l is! List) continue;
      final isResident = row.loadMode == 'resident';
      for (final raw in l) {
        if (raw is! Map) continue;
        final entry = Map<String, dynamic>.from(raw);
        if (isResident) {
          // resident 模式：标记为库级常驻，跳过关键词扫描但受预算约束。
          entry['library_resident'] = true;
        }
        result.add(entry);
      }
    } catch (e) {
      logSwallowed('fetchMountedEntries(书 $id)', e);
    }
  }
  return result;
}
