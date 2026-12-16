// 宏展开（M2-B7 S4）：SillyTavern 风格 {{...}} 占位符纯函数。
//
// 支持（大小写不敏感）：
// - {{time}} / {{date}} / {{datetime}}：当前时间（clock 可注入，默认 DateTime.now）
// - {{random:a-b}}：闭区间随机整数（含端点），如 {{random:1-100}}
// - {{random:A,B,C}} / {{random::A::B}}：酒馆写法，从列表里随机取一个
// - {{pick::A::B::C}}：从候选项随机取一个（:: 分隔，兼容逗号/竖线/分号分隔）
// - {{roll:XdY}}：X 个 Y 面骰点数之和，如 {{roll:2d6}}（X 缺省为 1，如 {{roll:d20}}）
// - {{// 注释}}、{{trim}}（连同两侧换行删掉）、{{newline}}、{{noop}}
//
// 传入 [MacroContext] 时还展开（与酒馆一致）：
// - {{char}} / {{user}}，以及旧写法 <BOT> / <CHAR> / <USER>
// - {{description}} / {{personality}} / {{scenario}} / {{persona}} /
//   {{mesExamples}}：先插入原文，原文里的 {{char}} 等再一起展开
// - {{lastMessage}} / {{lastUserMessage}} / {{lastCharMessage}}
// - {{original}}：Muse 没有可被覆盖的全局提示，展开为空
// - 变量（[MacroContext.variables] 不为空时）：{{getvar::名}}、{{setvar::名::值}}、
//   {{addvar::名::值}}、{{incvar::名}}、{{decvar::名}}；写宏展开为空（incvar /
//   decvar 展开为新值），读写见 state/story_variables.dart
// 不传 [MacroContext] 时 {{char}} / {{user}} 等原样保留；其他未知宏也原样保留。
//
// 约束：纯 Dart，不 import Flutter；随机源 Random 可注入（测试固定种子）。
library;

import 'dart:math';

/// Where the variable macros read and write (a story line's variables).
abstract class MacroVariables {
  /// `{{getvar::name}}`: the value as text, empty when unset.
  String read(String name);

  /// `{{setvar::name::value}}`; expands to nothing.
  String write(String name, String value);

  /// `{{addvar::name::value}}`: adds numbers, appends text; expands to
  /// nothing.
  String add(String name, String value);

  /// `{{incvar::name}}` / `{{decvar::name}}`: expands to the new value.
  String step(String name, int by);
}

/// What the SillyTavern name and card macros stand for in one prompt.
///
/// [char] is the character who speaks this turn and [user] the player's
/// name. The text fields are inserted as written; macros inside them expand
/// in the same call.
class MacroContext {
  final String char;
  final String user;
  final String persona;
  final String description;
  final String personality;
  final String scenario;
  final String mesExamples;
  final String lastMessage;
  final String lastUserMessage;
  final String lastCharMessage;

  /// The story line's variables; null leaves the variable macros as written.
  final MacroVariables? variables;

  const MacroContext({
    required this.char,
    required this.user,
    this.persona = '',
    this.description = '',
    this.personality = '',
    this.scenario = '',
    this.mesExamples = '',
    this.lastMessage = '',
    this.lastUserMessage = '',
    this.lastCharMessage = '',
    this.variables,
  });

  /// This context reading and writing [vars] instead.
  MacroContext withVariables(MacroVariables? vars) => MacroContext(
        char: char,
        user: user,
        persona: persona,
        description: description,
        personality: personality,
        scenario: scenario,
        mesExamples: mesExamples,
        lastMessage: lastMessage,
        lastUserMessage: lastUserMessage,
        lastCharMessage: lastCharMessage,
        variables: vars,
      );
}

final _macro = RegExp(r'\{\{\s*(.+?)\s*\}\}');
final _comment = RegExp(r'\{\{//[\s\S]*?\}\}');
final _trim =
    RegExp(r'(?:\r?\n)*\{\{\s*trim\s*\}\}(?:\r?\n)*', caseSensitive: false);
final _cardText = RegExp(
    r'\{\{\s*(description|personality|scenario|persona|mesexamples)\s*\}\}',
    caseSensitive: false);
final _legacyTag = RegExp(r'<(USER|BOT|CHAR)>', caseSensitive: false);

/// 展开文本中的已知宏；未知宏原样保留。
///
/// [random] 随机源（默认 `Random()`，测试传固定种子 `Random(seed)`）。
/// [clock] 时间源（默认 `DateTime.now`，测试注入固定时间）。
/// [context] 名字与卡片原文；不传时 {{char}} / {{user}} 等原样保留。
String expandMacros(String text,
    {Random? random, DateTime Function()? clock, MacroContext? context}) {
  var out = text;
  if (context != null) {
    out = out.replaceAllMapped(_cardText, (m) {
      return switch (m.group(1)!.toLowerCase()) {
        'description' => context.description,
        'personality' => context.personality,
        'scenario' => context.scenario,
        'persona' => context.persona,
        _ => context.mesExamples,
      };
    });
    out = out.replaceAllMapped(
        _legacyTag,
        (m) =>
            m.group(1)!.toUpperCase() == 'USER' ? context.user : context.char);
  }
  if (!out.contains('{{')) return out;
  out = out.replaceAll(_comment, '').replaceAll(_trim, '');
  final rng = random ?? Random();
  final now = clock != null ? clock() : DateTime.now();
  return out.replaceAllMapped(
    _macro,
    (m) => _expandOne(m.group(1) ?? '', rng, now, context) ?? m.group(0)!,
  );
}

String? _expandOne(
    String inner, Random rng, DateTime now, MacroContext? context) {
  final colon = inner.indexOf(':');
  final name =
      (colon < 0 ? inner : inner.substring(0, colon)).trim().toLowerCase();
  final arg = colon < 0 ? '' : inner.substring(colon + 1);
  if (colon < 0) {
    switch (name) {
      case 'newline':
        return '\n';
      case 'noop':
        return '';
    }
    if (context != null) {
      switch (name) {
        case 'char':
          return context.char;
        case 'user':
          return context.user;
        case 'lastmessage':
          return context.lastMessage;
        case 'lastusermessage':
          return context.lastUserMessage;
        case 'lastcharmessage':
          return context.lastCharMessage;
        case 'original':
          return '';
      }
    }
  }
  if (context?.variables case final vars?) {
    final parts = arg.replaceFirst(RegExp(r'^:'), '').split('::');
    final key = parts.first;
    final value = parts.skip(1).join('::');
    switch (name) {
      case 'getvar' when colon >= 0:
        return vars.read(key);
      case 'setvar' when parts.length > 1:
        return vars.write(key, value);
      case 'addvar' when parts.length > 1:
        return vars.add(key, value);
      case 'incvar' when colon >= 0:
        return vars.step(key, 1);
      case 'decvar' when colon >= 0:
        return vars.step(key, -1);
    }
  }
  switch (name) {
    case 'time':
      if (arg.trim().isNotEmpty) return null;
      return _fmtTime(now);
    case 'date':
      if (arg.trim().isNotEmpty) return null;
      return _fmtDate(now);
    case 'datetime':
      if (arg.trim().isNotEmpty) return null;
      return '${_fmtDate(now)} ${_fmtTime(now)}';
    case 'random':
      // 酒馆的 {{random}} 是从列表里挑一个；只有写成列表时才按列表处理，
      // {{random:abc}} 这类单项写法照旧原样保留。
      return _expandRandom(arg, rng) ??
          (arg.contains(',') || arg.contains('::')
              ? _expandPick(arg, rng)
              : null);
    case 'pick':
      return _expandPick(arg, rng);
    case 'roll':
      return _expandRoll(arg, rng);
    default:
      return null; // 未知宏原样保留
  }
}

/// {{random:a-b}} → 闭区间随机整数；非法形式返回 null（调用方原样保留）。
String? _expandRandom(String arg, Random rng) {
  final m = RegExp(r'^\s*(-?\d+)\s*-\s*(-?\d+)\s*$').firstMatch(arg);
  if (m == null) return null;
  final a = int.tryParse(m.group(1)!);
  final b = int.tryParse(m.group(2)!);
  if (a == null || b == null || a > b || b - a > 1000000000) return null;
  return '${a + rng.nextInt(b - a + 1)}';
}

/// {{pick::A::B::C}} → 随机取一项；无候选项返回 null（原样保留）。
String? _expandPick(String arg, Random rng) {
  final stripped = arg.replaceFirst(RegExp(r'^:+'), '');
  var opts = stripped
      .split('::')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
  if (opts.length <= 1) {
    // 兼容逗号/竖线/分号分隔：{{pick:红,绿,蓝}}
    opts = stripped
        .split(RegExp(r'[,|;]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }
  if (opts.isEmpty) return null;
  return opts[rng.nextInt(opts.length)];
}

/// {{roll:XdY}} → X 个 Y 面骰之和；非法形式返回 null（原样保留）。
String? _expandRoll(String arg, Random rng) {
  final m = RegExp(r'^\s*(\d*)\s*[dD]\s*(\d+)\s*$').firstMatch(arg);
  if (m == null) return null;
  final x = m.group(1)!.isEmpty ? 1 : int.tryParse(m.group(1)!);
  final y = int.tryParse(m.group(2)!);
  if (x == null || y == null || x < 1 || x > 100 || y < 2 || y > 1000) {
    return null;
  }
  var sum = 0;
  for (var i = 0; i < x; i++) {
    sum += 1 + rng.nextInt(y);
  }
  return '$sum';
}

String _two(int v) => v.toString().padLeft(2, '0');

String _fmtTime(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

String _fmtDate(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${_two(t.month)}-${_two(t.day)}';
