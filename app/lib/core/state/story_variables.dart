// 酒馆变量和 MVU 状态接到角色状态引擎上（只有一套状态）。
//
// - `{{getvar::名}}` / `{{setvar::名::值}}` / `{{addvar::名::值}}` /
//   `{{incvar::名}}` / `{{decvar::名}}` 读写保留的"故事"演员
//   [storyVariablesActorId] 下的字段，也就是 `actors.story_vars.state[名]`；
// - 写宏先记成 [ActorStateOp]，回合提交时和模型产出的状态更新走同一个落库点
//   （`conversations.actor_state` 列），所以分支、重写、备份不用另做；
// - MVU 的更新命令（`_.set('路径', 旧值, 新值)` 等）在回合提交时解析成同样的
//   操作：路径第一段是角色名时落到那个角色，其余压平成字段名（`a.b.c`）；
// - MVU 的初始值（世界书里注释带 `[initvar]` 的条目，JSON 写法）在故事线第一次
//   用到变量时载入。
// - 全局变量（`getglobalvar` 等）跨对话共享，Muse 不支持，导入时提示。
//
// 纯 Dart，不 import Flutter。
library;

import 'dart:convert';

import '../macro.dart';
import 'actor_state.dart';

/// The reserved actor whose state fields are the story's variables.
const storyVariablesActorId = 'story_vars';

/// Its display name in the actor state.
const storyVariablesActorName = '故事变量';

const _sourceKind = 'story_variable';

/// Global-variable macros (shared across chats in SillyTavern). Muse keeps
/// state per story line only.
final globalVariableMacro = RegExp(
    r'\{\{\s*(getglobalvar|setglobalvar|addglobalvar|incglobalvar|decglobalvar)\s*:',
    caseSensitive: false);

final _storyVariableUse = RegExp(
    r'\{\{\s*(getvar|setvar|addvar|incvar|decvar)\s*:|_\.(set|add)\(|\[initvar\]',
    caseSensitive: false);

/// How a card's text uses variables, for the import page.
({bool story, bool global}) cardVariableUse(Map<String, dynamic> card) {
  final text = jsonEncode(card);
  return (
    story: _storyVariableUse.hasMatch(text),
    global: globalVariableMacro.hasMatch(text),
  );
}

/// One story line's variables while a prompt is built. Writes change the
/// working values at once, so a later `{{getvar}}` in the same prompt sees
/// them, and are kept as [ops] for the turn to commit.
class StoryVariables implements MacroVariables {
  final Map<String, dynamic> _values;
  final List<ActorStateOp> _ops;
  final bool _recording;

  StoryVariables([Map<String, dynamic> values = const {}])
      : _values = Map<String, dynamic>.from(values),
        _ops = [],
        _recording = true;

  StoryVariables._(this._values, this._ops, this._recording);

  /// The variables saved in an `actor_state` value (`{actors: {…}}`).
  factory StoryVariables.fromActorState(Object? actorState) =>
      StoryVariables(storyVariablesIn(actorState));

  /// A view that reads these values and ignores writes: for text that is
  /// expanded again every turn, such as earlier messages.
  StoryVariables get readOnly => StoryVariables._(_values, _ops, false);

  Map<String, dynamic> get values => Map.unmodifiable(_values);
  List<ActorStateOp> get ops => List.unmodifiable(_ops);

  @override
  String read(String name) => formatVariable(_values[name.trim()]);

  @override
  String write(String name, String value) {
    final key = name.trim();
    if (key.isEmpty || !_recording) return '';
    _set(key, parseVariableValue(value));
    return '';
  }

  @override
  String add(String name, String value) {
    final key = name.trim();
    if (key.isEmpty || !_recording) return '';
    final current = _values[key];
    final delta = parseVariableValue(value);
    if (delta is num && (current == null || current is num)) {
      _values[key] = (current as num? ?? 0) + delta;
      _ops.add(_op(ActorStateOpType.add, key, delta, current == null));
    } else {
      // SillyTavern appends text to text.
      _set(key, '${formatVariable(current)}$value');
    }
    return '';
  }

  @override
  String step(String name, int by) {
    final key = name.trim();
    if (key.isEmpty) return '';
    if (!_recording) return read(key);
    final current = _values[key];
    final base = current is num ? current : num.tryParse('$current') ?? 0;
    _set(key, base + by);
    return formatVariable(_values[key]);
  }

  void _set(String key, Object? value) {
    _values[key] = value;
    _ops.add(_op(ActorStateOpType.set, key, value, false));
  }

  ActorStateOp _op(ActorStateOpType type, String key, Object? value,
          bool startsAtZero) =>
      type == ActorStateOpType.add && startsAtZero
          // An add to a missing field would be lost: set it instead.
          ? ActorStateOp(
              op: ActorStateOpType.set,
              actorId: storyVariablesActorId,
              fieldId: key,
              value: value,
              sourceKind: _sourceKind)
          : ActorStateOp(
              op: type,
              actorId: storyVariablesActorId,
              fieldId: key,
              value: value,
              sourceKind: _sourceKind);
}

/// `actors.story_vars.state` of an `actor_state` value; empty when absent.
Map<String, dynamic> storyVariablesIn(Object? actorState) {
  if (actorState is! Map) return {};
  final actors = actorState['actors'];
  if (actors is! Map) return {};
  final actor = actors[storyVariablesActorId];
  if (actor is! Map) return {};
  final state = actor['state'];
  return state is Map ? Map<String, dynamic>.from(state) : {};
}

/// Whether the story line's variables were set up (by a write or by MVU's
/// initial values).
bool hasStoryVariables(Object? actorState) =>
    actorState is Map &&
    actorState['actors'] is Map &&
    (actorState['actors'] as Map).containsKey(storyVariablesActorId);

/// How a variable reads in text: numbers without a needless ".0", lists and
/// maps as JSON, nothing as empty.
String formatVariable(Object? value) => switch (value) {
      null => '',
      final double v when v == v.truncateToDouble() && v.abs() < 1e15 =>
        '${v.toInt()}',
      num() || bool() || String() => '$value',
      _ => jsonEncode(value),
    };

/// A written value: numbers and true / false become values, the rest stays
/// text.
Object? parseVariableValue(String raw) {
  final text = raw.trim();
  final number = num.tryParse(text);
  if (number != null) return number;
  if (text == 'true') return true;
  if (text == 'false') return false;
  return raw;
}

/// Applies [ops] to [actorState] (an `actor_state` value, possibly null) and
/// returns the new value. The story actor is always present afterwards.
Map<String, dynamic> applyStoryOps(Object? actorState, List<ActorStateOp> ops) {
  final current = actorState is Map
      ? jsonDecode(jsonEncode(actorState)) as Map<String, dynamic>
      : <String, dynamic>{};
  final actors = current['actors'] is Map
      ? Map<String, dynamic>.from(current['actors'] as Map)
      : <String, dynamic>{};
  current['actors'] = actors;
  actors.putIfAbsent(storyVariablesActorId,
      () => <String, dynamic>{'name': storyVariablesActorName, 'state': {}});
  for (final entry in actors.entries.toList()) {
    if (entry.value is Map && entry.value is! Map<String, dynamic>) {
      actors[entry.key] = Map<String, dynamic>.from(entry.value as Map);
    }
  }
  for (final actor in actors.values) {
    if (actor is Map<String, dynamic> && actor['state'] is Map) {
      actor['state'] = Map<String, dynamic>.from(actor['state'] as Map);
    }
  }
  return applyActorStateOps(current, ops);
}

// ── MVU ──────────────────────────────────────────────────────────────────────

/// One MVU update command from a reply.
class MvuCommand {
  final ActorStateOpType op;
  final String path;
  final Object? value;
  final String reason;

  const MvuCommand(this.op, this.path, this.value, [this.reason = '']);
}

final _mvuCall = RegExp(
    r'''_\.(set|add|remove|delete|unset)\(\s*(['"])((?:\\.|(?!\2).)*)\2\s*((?:,\s*(?:'(?:\\.|[^'])*'|"(?:\\.|[^"])*"|\[[^\]]*\]|\{[^}]*\}|[^,()'"\[\]{}]+)\s*)*)\)\s*;?[ \t]*(?://[ \t]*([^\n]*))?''');
final _mvuArg = RegExp(
    r'''\s*,\s*('(?:\\.|[^'])*'|"(?:\\.|[^"])*"|\[[^\]]*\]|\{[^}]*\}|[^,()'"\[\]{}]+)''');

/// The MVU update commands in [text], in order. `_.set(path, new)` and
/// `_.set(path, old, new)` set, `_.add(path, delta)` adds, `_.remove(path)`
/// (also `delete` / `unset`) removes.
List<MvuCommand> parseMvuCommands(String text) {
  if (!text.contains('_.')) return const [];
  final commands = <MvuCommand>[];
  for (final m in _mvuCall.allMatches(text)) {
    final path = m.group(3)!.replaceAll(RegExp(r'\\(.)'), r'$1').trim();
    if (path.isEmpty) continue;
    final args = [
      for (final a in _mvuArg.allMatches(m.group(4) ?? '')) _mvuValue(a[1]!),
    ];
    final reason = (m.group(5) ?? '').trim();
    switch (m.group(1)) {
      case 'set' when args.isNotEmpty:
        commands.add(MvuCommand(ActorStateOpType.set, path, args.last, reason));
      case 'add' when args.isNotEmpty && args.last is num:
        commands.add(MvuCommand(ActorStateOpType.add, path, args.last, reason));
      case 'remove' || 'delete' || 'unset' when args.isEmpty:
        commands.add(MvuCommand(ActorStateOpType.remove, path, null, reason));
    }
  }
  return commands;
}

Object? _mvuValue(String raw) {
  final text = raw.trim();
  if (text.length >= 2 &&
      (text.startsWith("'") && text.endsWith("'") ||
          text.startsWith('"') && text.endsWith('"'))) {
    return text.substring(1, text.length - 1).replaceAllMapped(
        RegExp(r'\\(.)'),
        (m) => switch (m[1]) {
              'n' => '\n',
              _ => m[1]!,
            });
  }
  if (text.startsWith('[') || text.startsWith('{')) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return text;
    }
  }
  return parseVariableValue(text);
}

/// Where an MVU path lands: the character named by its first segment, or
/// the story actor. `stat_data.` in front is dropped; the rest of the path
/// becomes one flat field name.
({String actorId, String fieldId}) mvuTarget(
    String path, Map<String, String> actorIdsByName) {
  var segments =
      path.split('.').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  if (segments.length > 1 && segments.first == 'stat_data') {
    segments = segments.sublist(1);
  }
  if (segments.length > 1) {
    final actor = actorIdsByName[segments.first];
    if (actor != null) {
      return (actorId: actor, fieldId: segments.sublist(1).join('.'));
    }
  }
  return (actorId: storyVariablesActorId, fieldId: segments.join('.'));
}

/// Actor ids by the names an MVU path may start with: each member's card
/// name and nickname, and the display name the turn knows.
Map<String, String> actorIdsByName(Iterable<String> memberIds,
    Map<String, Map<String, dynamic>> cards, Map<String, String> names) {
  final result = <String, String>{};
  for (final id in memberIds) {
    final actor = normalizeStatePanelActorID(id);
    for (final name in [
      cards[id]?['name'],
      cards[id]?['nickname'],
      names[id],
    ]) {
      if (name is String && name.trim().isNotEmpty) {
        result.putIfAbsent(name.trim(), () => actor);
      }
    }
  }
  return result;
}

/// MVU values are often `[value, "description"]`; keep the value.
Object? _mvuStateValue(Object? value) =>
    value is List && value.length == 2 && value[1] is String
        ? value.first
        : value;

/// [commands] as state operations. Adds to a missing or non-number field
/// are set to the delta.
List<ActorStateOp> mvuOps(List<MvuCommand> commands,
    {Map<String, String> actorIdsByName = const {}}) {
  return [
    for (final c in commands)
      () {
        final target = mvuTarget(c.path, actorIdsByName);
        return ActorStateOp(
          op: c.op,
          actorId: target.actorId,
          fieldId: target.fieldId,
          value:
              c.op == ActorStateOpType.remove ? null : _mvuStateValue(c.value),
          reason: c.reason,
          sourceKind: 'mvu',
        );
      }(),
  ];
}

/// MVU's initial values: worldbook entries whose comment has `[initvar]`,
/// written as JSON (a `stat_data` object, or its contents). Nested objects
/// flatten into field names the same way update paths do.
List<ActorStateOp> mvuInitialOps(Iterable<Map<String, dynamic>> entries,
    {Map<String, String> actorIdsByName = const {}}) {
  final ops = <ActorStateOp>[];
  for (final entry in entries) {
    final comment = '${entry['comment'] ?? ''} ${entry['name'] ?? ''}';
    if (!comment.toLowerCase().contains('[initvar]')) continue;
    final Object? data;
    try {
      data = jsonDecode(entry['content']?.toString() ?? '');
    } on FormatException {
      continue;
    }
    if (data is! Map) continue;
    final root = data['stat_data'] is Map ? data['stat_data'] as Map : data;
    void walk(String path, Object? value) {
      if (value is Map && value.isNotEmpty) {
        for (final e in value.entries) {
          walk(path.isEmpty ? '${e.key}' : '$path.${e.key}', e.value);
        }
        return;
      }
      final target = mvuTarget(path, actorIdsByName);
      ops.add(ActorStateOp(
        op: ActorStateOpType.set,
        actorId: target.actorId,
        fieldId: target.fieldId,
        value: _mvuStateValue(value),
        sourceKind: 'mvu',
      ));
    }

    walk('', root);
  }
  return ops;
}

/// [ops] with every add to a field that is missing or not a number turned
/// into a set of the delta, so the write is not lost.
List<ActorStateOp> settleAdds(Object? actorState, List<ActorStateOp> ops) {
  final actors = actorState is Map && actorState['actors'] is Map
      ? actorState['actors'] as Map
      : const {};
  final working = <String, Map<String, Object?>>{};
  Object? valueOf(String actor, String field) {
    final local = working[actor];
    if (local != null && local.containsKey(field)) return local[field];
    final a = actors[actor];
    return a is Map && a['state'] is Map ? (a['state'] as Map)[field] : null;
  }

  return [
    for (final op in ops)
      () {
        final current = valueOf(op.actorId, op.fieldId);
        final next = op.op == ActorStateOpType.add && current is! num
            ? ActorStateOp(
                op: ActorStateOpType.set,
                actorId: op.actorId,
                fieldId: op.fieldId,
                value: op.value,
                reason: op.reason,
                sourceKind: op.sourceKind)
            : op;
        final slot = working.putIfAbsent(op.actorId, () => {});
        slot[op.fieldId] = switch (next.op) {
          ActorStateOpType.set => next.value,
          ActorStateOpType.add => (current as num) + (next.value as num),
          ActorStateOpType.remove => null,
        };
        return next;
      }(),
  ];
}
