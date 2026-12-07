// 故事线管理（参考 denova internal/interactive/story.go）。
//
// 职责：多故事线创建/切换/快照，每条故事线独立维护 director 和 actor state。
// 复用现有消息分支机制（group_id + version + is_selected）。
//
// 两层 API：
// - 低层 List<StoryLine> 函数（无状态，保留向后兼容）
// - 高层 StoryLineState（含 currentId，用于切换当前活跃线）
library;

import 'dart:convert';

import '../util.dart'; // newId

// ── 常量 ──

const defaultStoryLineId = 'main';

// ── 数据结构 ──

class StoryLine {
  final String id;
  final String name;
  final String createdAt;
  final String? actorStateSnapshot; // JSON snapshot
  final String? directorSnapshot; // JSON snapshot

  const StoryLine({
    required this.id,
    required this.name,
    required this.createdAt,
    this.actorStateSnapshot,
    this.directorSnapshot,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'created_at': createdAt,
        if (actorStateSnapshot != null)
          'actor_state_snapshot': actorStateSnapshot,
        if (directorSnapshot != null) 'director_snapshot': directorSnapshot,
      };

  factory StoryLine.fromJson(Map<String, dynamic> json) {
    return StoryLine(
      id: json['id'] as String? ?? defaultStoryLineId,
      name: json['name'] as String? ?? '',
      createdAt: json['created_at'] as String? ?? '',
      actorStateSnapshot: json['actor_state_snapshot'] as String?,
      directorSnapshot: json['director_snapshot'] as String?,
    );
  }
}

/// 故事线状态：当前活跃线 + 所有线列表。
///
/// 持久化到 `conversations.story_lines` 列（JSON），格式：
/// ```json
/// {"current_id": "main", "lines": [{id, name, ...}]}
/// ```
/// 向后兼容：旧格式（纯数组）会自动迁移为 `current_id='main'` + 数组。
class StoryLineState {
  final String currentId;
  final List<StoryLine> lines;
  final Set<String> retiredLineIds;

  const StoryLineState({
    this.currentId = defaultStoryLineId,
    required this.lines,
    this.retiredLineIds = const {},
  });

  /// 当前活跃故事线（找不到时回退到 main，再找不到回退到第一条）。
  StoryLine get current {
    for (final l in lines) {
      if (l.id == currentId) return l;
    }
    for (final l in lines) {
      if (l.id == defaultStoryLineId) return l;
    }
    if (lines.isNotEmpty) return lines.first;
    // 附录-3：空 lines 防御——脏数据 {"lines":[]} 是合法 JSON，会越过
    // fromJson 直达此处，lines.first 抛 StateError。合成 main 兜底，
    // 语义与 defaultStoryLineState 一致。
    return const StoryLine(id: defaultStoryLineId, name: '主线', createdAt: '');
  }

  Map<String, dynamic> toJson() => {
        'current_id': currentId,
        'lines': lines.map((l) => l.toJson()).toList(),
        if (retiredLineIds.isNotEmpty)
          'retired_line_ids': retiredLineIds.toList()..sort(),
      };

  factory StoryLineState.fromJson(Map<String, dynamic> json) {
    final linesRaw = json['lines'];
    if (linesRaw is List) {
      final lines = linesRaw
          .whereType<Map<String, dynamic>>()
          .map((e) => StoryLine.fromJson(e))
          .toList();
      return StoryLineState(
        currentId: json['current_id'] as String? ?? defaultStoryLineId,
        lines: lines,
        retiredLineIds: (json['retired_line_ids'] as List? ?? const [])
            .cast<String>()
            .where((id) => id.isNotEmpty && id != defaultStoryLineId)
            .where((id) => !storyLineExists(lines, id))
            .toSet(),
      );
    }
    return defaultStoryLineState();
  }
}

// ── 管理逻辑（低层 List<StoryLine> 函数，保留向后兼容） ──

/// 获取默认故事线列表（至少包含 main）。
List<StoryLine> defaultStoryLines() {
  return [
    StoryLine(
      id: defaultStoryLineId,
      name: '主线',
      createdAt: DateTime.now().toIso8601String(),
    ),
  ];
}

/// 创建新故事线。
List<StoryLine> createStoryLine(
  List<StoryLine> lines,
  String name, {
  String? actorStateJson,
  String? directorJson,
}) {
  final id = 'sl_${newId()}';
  final newLine = StoryLine(
    id: id,
    name: name,
    createdAt: DateTime.now().toIso8601String(),
    actorStateSnapshot: actorStateJson,
    directorSnapshot: directorJson,
  );
  return [...lines, newLine];
}

/// 删除故事线（不能删除 main，且至少保留一条）。
List<StoryLine>? deleteStoryLine(List<StoryLine> lines, String id) {
  if (id == defaultStoryLineId) return null; // 不能删除主线
  if (lines.length <= 1) return null; // 至少保留一条
  return lines.where((l) => l.id != id).toList();
}

/// 重命名故事线。
List<StoryLine> renameStoryLine(
    List<StoryLine> lines, String id, String newName) {
  return lines.map((l) {
    if (l.id == id) {
      return StoryLine(
        id: l.id,
        name: newName,
        createdAt: l.createdAt,
        actorStateSnapshot: l.actorStateSnapshot,
        directorSnapshot: l.directorSnapshot,
      );
    }
    return l;
  }).toList();
}

/// 更新故事线快照。
List<StoryLine> updateStoryLineSnapshot(
  List<StoryLine> lines,
  String id, {
  String? actorStateJson,
  String? directorJson,
}) {
  return lines.map((l) {
    if (l.id == id) {
      return StoryLine(
        id: l.id,
        name: l.name,
        createdAt: l.createdAt,
        actorStateSnapshot: actorStateJson ?? l.actorStateSnapshot,
        directorSnapshot: directorJson ?? l.directorSnapshot,
      );
    }
    return l;
  }).toList();
}

/// 查找故事线。
StoryLine? findStoryLine(List<StoryLine> lines, String id) {
  for (final line in lines) {
    if (line.id == id) return line;
  }
  return null;
}

/// 验证故事线 ID 存在。
bool storyLineExists(List<StoryLine> lines, String id) {
  return findStoryLine(lines, id) != null;
}

// ── 高层 StoryLineState 函数 ──

/// 默认故事线状态：current=main，lines=[main]。
StoryLineState defaultStoryLineState() {
  return StoryLineState(
    currentId: defaultStoryLineId,
    lines: defaultStoryLines(),
  );
}

/// 切换当前活跃故事线。
///
/// 切换前应调用 [saveStoryLineSnapshot] 保存旧线的 actor state/director。
/// 切换后应读取新线的快照写回 conversations.actorState/director。
///
/// 返回更新后的 state。若 [lineId] 不存在则返回原 state。
StoryLineState switchStoryLine(StoryLineState state, String lineId) {
  if (!storyLineExists(state.lines, lineId)) return state;
  return StoryLineState(
      currentId: lineId,
      lines: state.lines,
      retiredLineIds: state.retiredLineIds);
}

/// 在 state 中创建新故事线（不切换当前线）。
StoryLineState addStoryLine(StoryLineState state, String name) {
  return StoryLineState(
    currentId: state.currentId,
    retiredLineIds: state.retiredLineIds,
    lines: createStoryLine(state.lines, name),
  );
}

/// 在 state 中删除故事线。
/// 若删除的是当前线，自动切回 main。
StoryLineState removeStoryLine(StoryLineState state, String lineId) {
  if (!storyLineExists(state.lines, lineId)) return state;
  final updated = deleteStoryLine(state.lines, lineId);
  if (updated == null) return state;
  var newCurrent = state.currentId;
  if (state.currentId == lineId) {
    newCurrent = defaultStoryLineId;
  }
  return StoryLineState(
      currentId: newCurrent,
      lines: updated,
      retiredLineIds: state.retiredLineIds);
}

/// 在 state 中重命名故事线。
StoryLineState renameLineInState(
    StoryLineState state, String lineId, String newName) {
  return StoryLineState(
    currentId: state.currentId,
    retiredLineIds: state.retiredLineIds,
    lines: renameStoryLine(state.lines, lineId, newName),
  );
}

/// 保存某故事线的快照（actor state / director JSON）。
StoryLineState saveStoryLineSnapshot(
  StoryLineState state,
  String lineId, {
  String? actorStateJson,
  String? directorJson,
}) {
  return StoryLineState(
    currentId: state.currentId,
    retiredLineIds: state.retiredLineIds,
    lines: updateStoryLineSnapshot(
      state.lines,
      lineId,
      actorStateJson: actorStateJson,
      directorJson: directorJson,
    ),
  );
}

/// 取某故事线的快照（actor state / director JSON）。
/// 返回 (actorStateJson, directorJson)，无快照时为 (null, null)。
({String? actorStateJson, String? directorJson}) getStoryLineSnapshot(
  StoryLineState state,
  String lineId,
) {
  final line = findStoryLine(state.lines, lineId);
  return (
    actorStateJson: line?.actorStateSnapshot,
    directorJson: line?.directorSnapshot,
  );
}

// ── 序列化 ──

/// 序列化故事线列表为 JSON 字符串（纯数组格式，向后兼容）。
///
/// 注意：此函数只序列化 lines，丢失 currentId。
/// 若需保留 currentId，用 [encodeStoryLineState]。
String encodeStoryLines(List<StoryLine> lines) {
  return json.encode(lines.map((l) => l.toJson()).toList());
}

/// 从 JSON 字符串反序列化故事线列表。
///
/// 支持两种格式：
/// - 旧格式：纯数组 `[{id, name, ...}]`
/// - 新格式：对象 `{"current_id": "...", "lines": [...]}`
List<StoryLine> decodeStoryLines(String? raw) {
  if (raw == null || raw.isEmpty) return defaultStoryLines();
  try {
    final decoded = json.decode(raw);
    if (decoded is List) {
      final lines = decoded
          .whereType<Map<String, dynamic>>()
          .map((e) => StoryLine.fromJson(e))
          .toList();
      return lines.isNotEmpty ? lines : defaultStoryLines();
    }
    if (decoded is Map<String, dynamic>) {
      final linesRaw = decoded['lines'];
      if (linesRaw is List) {
        final lines = linesRaw
            .whereType<Map<String, dynamic>>()
            .map((e) => StoryLine.fromJson(e))
            .toList();
        return lines.isNotEmpty ? lines : defaultStoryLines();
      }
    }
    return defaultStoryLines();
  } catch (_) {
    return defaultStoryLines();
  }
}

/// 序列化 StoryLineState（含 currentId）。
String encodeStoryLineState(StoryLineState state) {
  return json.encode(state.toJson());
}

/// Confirm active ownership without the display decoder's fallback behavior.
bool isActiveStoryLine(String? raw, String lineId) {
  if (raw == null || raw.isEmpty) return lineId == defaultStoryLineId;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return lineId == defaultStoryLineId &&
          (decoded.isEmpty ||
              decoded
                  .whereType<Map<String, dynamic>>()
                  .any((line) => StoryLine.fromJson(line).id == lineId));
    }
    if (decoded is! Map<String, dynamic> || decoded['lines'] is! List) {
      return false;
    }
    final lines = StoryLineState.fromJson(decoded);
    return lines.currentId == lineId &&
        lines.lines.where((line) => line.id == lineId).length == 1;
  } on FormatException {
    return false;
  } on TypeError {
    return false;
  }
}

/// 反序列化 StoryLineState。
///
/// 支持旧格式（纯数组）自动迁移为 `current_id='main'`。
StoryLineState decodeStoryLineState(String? raw) {
  if (raw == null || raw.isEmpty) return defaultStoryLineState();
  try {
    final decoded = json.decode(raw);
    if (decoded is Map<String, dynamic>) {
      return StoryLineState.fromJson(decoded);
    }
    if (decoded is List) {
      // 旧格式迁移：纯数组 → current=main + 数组
      final lines = decoded
          .whereType<Map<String, dynamic>>()
          .map((e) => StoryLine.fromJson(e))
          .toList();
      if (lines.isEmpty) return defaultStoryLineState();
      return StoryLineState(currentId: defaultStoryLineId, lines: lines);
    }
    return defaultStoryLineState();
  } catch (_) {
    return defaultStoryLineState();
  }
}
