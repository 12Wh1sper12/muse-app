// 宏展开（M2-B7 S4）：SillyTavern 风格 {{...}} 占位符纯函数。
//
// 支持（大小写不敏感）：
// - {{time}} / {{date}} / {{datetime}}：当前时间（clock 可注入，默认 DateTime.now）
// - {{random:a-b}}：闭区间随机整数（含端点），如 {{random:1-100}}
// - {{pick::A::B::C}}：从候选项随机取一个（:: 分隔，兼容逗号/竖线/分号分隔）
// - {{roll:XdY}}：X 个 Y 面骰点数之和，如 {{roll:2d6}}（X 缺省为 1，如 {{roll:d20}}）
// 未知宏（含 {{user}} / {{char}}）原样保留。
//
// 约束：纯 Dart，不 import Flutter；随机源 Random 可注入（测试固定种子）。
library;

import 'dart:math';

/// 展开文本中的已知宏；未知宏原样保留。
///
/// [random] 随机源（默认 `Random()`，测试传固定种子 `Random(seed)`）。
/// [clock] 时间源（默认 `DateTime.now`，测试注入固定时间）。
String expandMacros(String text, {Random? random, DateTime Function()? clock}) {
  if (!text.contains('{{')) return text;
  final rng = random ?? Random();
  final now = clock != null ? clock() : DateTime.now();
  return text.replaceAllMapped(
    RegExp(r'\{\{\s*(.+?)\s*\}\}'),
    (m) => _expandOne(m.group(1) ?? '', rng, now) ?? m.group(0)!,
  );
}

String? _expandOne(String inner, Random rng, DateTime now) {
  final colon = inner.indexOf(':');
  final name =
      (colon < 0 ? inner : inner.substring(0, colon)).trim().toLowerCase();
  final arg = colon < 0 ? '' : inner.substring(colon + 1);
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
      return _expandRandom(arg, rng);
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
