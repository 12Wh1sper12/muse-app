// 正则脚本引擎，对齐 SillyTavern 的 regex 扩展。
//
// 一条脚本按 placement（生效位）决定作用于哪类文本：玩家输入、AI 输出、
// 世界书、推理。再按两个开关决定在哪一层生效（[RegexLayer]）：
//
// - 都不勾：改写要保存的原文。玩家消息在保存前、AI 回复在保存前改。
// - promptOnly：只改发给模型的内容，保存的原文和界面都不变。
// - markdownOnly：只改界面上显示的内容，保存的原文和提示词都不变。
//
// 两个都勾时在提示词和显示两层都生效，和酒馆一致。
//
// 卡里的脚本在 `extensions.regex_scripts`（酒馆）或卡的顶层 `regex_scripts`
// （平铺旧卡）。字段兼容酒馆：findRegex、replaceString、trimStrings、
// placement（数字列表）、disabled、markdownOnly、promptOnly、runOnEdit、
// substituteRegex、minDepth、maxDepth；也认旧编辑器的 find / pattern、
// replaceRegex / replace / replacement、apply_to 和字符串 placement。
library;

import 'macro.dart';
import 'util.dart';

/// 生效位枚举（值对齐 SillyTavern）。
const placements = {
  'md_display': 0,
  'user_input': 1,
  'ai_output': 2,
  'slash_command': 3,
  'world_info': 5,
  'reasoning': 6,
};

/// 一条脚本在哪一层生效。
enum RegexLayer {
  /// 改写保存的原文（markdownOnly、promptOnly 都没勾）。
  saved,

  /// 只改发给模型的内容（promptOnly）。
  prompt,

  /// 只改界面显示（markdownOnly）。
  display,
}

/// 脚本生效的层；两个开关都勾时同时属于提示词层和显示层。
Set<RegexLayer> regexLayersOf(Map<String, dynamic> script) {
  final display = script['markdownOnly'] == true;
  final prompt = script['promptOnly'] == true;
  if (!display && !prompt) return const {RegexLayer.saved};
  return {
    if (prompt) RegexLayer.prompt,
    if (display) RegexLayer.display,
  };
}

final _regexLiteral = RegExp(r'^/((?:\\[\s\S]|[^\\])*)/([dgimsu]*)$');
final _matchMacro = RegExp(r'\{\{match\}\}', caseSensitive: false);
final _groupRef = RegExp(r'\$(\d+)|\$<([^>]+)>');

const _maxPattern = 4096;

/// Size limits for one script run. The saved text and the prompt keep the
/// tight limits; text that is only shown may be much larger, because front-end
/// cards replace a tag with a whole web page (tens to a couple of hundred KB).
class _Limits {
  final int replacement;
  final int input;
  final int output;
  const _Limits(this.replacement, this.input, this.output);
}

const _defaultLimits = _Limits(4096, 128 * 1024, 256 * 1024);
const _displayLimits = _Limits(512 * 1024, 512 * 1024, 1024 * 1024);

/// 按层串行应用正则脚本。
///
/// [placement] 是 [placements] 的键。[layers] 里任一层命中脚本的层就运行它。
/// [depth] 是这条消息离最新一条的距离（0 为最新），给 minDepth / maxDepth
/// 用；为 null 时不按深度过滤。[isEdit] 为 true 时只运行勾了 runOnEdit 的脚本。
/// [macros] 用来展开替换文本里的 {{char}}、{{user}} 等宏，以及
/// substituteRegex 开启时查找式里的宏；为 null 时宏原样保留。
String applyRegexScripts(
  String text,
  Iterable<Map<String, dynamic>> scripts, {
  required String placement,
  required Set<RegexLayer> layers,
  int? depth,
  bool isEdit = false,
  MacroContext? macros,
}) {
  final limits = layers.length == 1 && layers.contains(RegexLayer.display)
      ? _displayLimits
      : _defaultLimits;
  var out = text;
  for (final script in scripts) {
    if (!regexLayersOf(script).any(layers.contains)) continue;
    if (isEdit && script['runOnEdit'] != true) continue;
    if (depth != null && !_depthAllows(script, depth)) continue;
    if (!_placementAllows(script, placement)) continue;
    out = _runScript(out, script, macros, limits);
  }
  return out;
}

/// 串行应用正则脚本，不分层（旧接口）。
///
/// [text] 待处理文本，[scripts] 脚本列表，[placement] 生效位过滤（可空）。
/// 脚本字段兼容 SillyTavern：findRegex/find → 查找，replaceString/
/// replaceRegex/replace → 替换，disabled → 跳过，placement → 生效位。
String runRegexScripts(String text, List<Map<String, dynamic>>? scripts,
    {String? placement}) {
  if (scripts == null || scripts.isEmpty) return text;
  var out = text;
  for (final s in scripts) {
    if (placement != null && !_placementAllows(s, placement)) continue;
    out = _runScript(out, s, null, _defaultLimits);
  }
  return out;
}

bool _placementAllows(Map<String, dynamic> script, String placement) {
  // C3：兼容旧编辑器键 apply_to
  final p = script['placement'] ?? script['apply_to'];
  if (p == null || p == placement) return true;
  final code = placements[placement];
  return p is List && (p.contains(placement) || (code != null && p.contains(code)));
}

int? _intOf(Object? value) => switch (value) {
      int v => v,
      num v when v.isFinite => v.toInt(),
      String v => int.tryParse(v.trim()),
      _ => null,
    };

bool _depthAllows(Map<String, dynamic> script, int depth) {
  final min = _intOf(script['minDepth']);
  if (min != null && min >= -1 && depth < min) return false;
  final max = _intOf(script['maxDepth']);
  if (max != null && max >= 0 && depth > max) return false;
  return true;
}

String _escapeRegex(String text) => RegExp.escape(text);

MacroContext _escapedMacros(MacroContext m) => MacroContext(
      char: _escapeRegex(m.char),
      user: _escapeRegex(m.user),
      persona: _escapeRegex(m.persona),
      description: _escapeRegex(m.description),
      personality: _escapeRegex(m.personality),
      scenario: _escapeRegex(m.scenario),
      mesExamples: _escapeRegex(m.mesExamples),
      lastMessage: _escapeRegex(m.lastMessage),
      lastUserMessage: _escapeRegex(m.lastUserMessage),
      lastCharMessage: _escapeRegex(m.lastCharMessage),
    );

String _runScript(String out, Map<String, dynamic> script,
    MacroContext? macros, _Limits limits) {
  if (script['disabled'] == true) return out;
  // C3：兼容旧编辑器键 pattern/replacement
  final findRaw = script['findRegex'] ?? script['find'] ?? script['pattern'];
  if (findRaw is! String || findRaw.isEmpty) return out;
  final replacement = script['replaceString'] ??
      script['replaceRegex'] ??
      script['replace'] ??
      script['replacement'] ??
      '';
  if (replacement is! String ||
      findRaw.length > _maxPattern ||
      replacement.length > limits.replacement ||
      out.length > limits.input) {
    return out;
  }
  var find = findRaw;
  if (macros != null) {
    // 旧版酒馆存 true / false，新版存 0 / 1 / 2（2 为转义后展开）。
    final substitute = switch (script['substituteRegex']) {
      true => 1,
      false => 0,
      final value => _intOf(value),
    };
    switch (substitute) {
      case 1:
        find = expandMacros(find, context: macros);
      case 2:
        find = expandMacros(find, context: _escapedMacros(macros));
    }
  }
  final literal = _regexLiteral.firstMatch(find);
  final source = literal?.group(1) ?? find;
  if (regexMayHang(source)) {
    logSwallowed('runRegexScripts(模式 "$findRaw")',
        const FormatException('嵌套的无上限重复，可能卡死，已跳过'));
    return out;
  }
  try {
    final flags = literal?.group(2) ?? '';
    final pattern = RegExp(
      source,
      caseSensitive: !flags.contains('i'),
      multiLine: flags.contains('m'),
      dotAll: literal == null || flags.contains('s'),
      unicode: flags.contains('u'),
    );
    final replaceAll = literal == null || flags.contains('g');
    final trims = _trimStrings(script, macros);
    final template = replacement.replaceAll(_matchMacro, r'$0');
    final plain = !template.contains(r'$') && !template.contains('{{');
    final result = StringBuffer();
    var end = 0;
    var projectedLength = out.length;
    for (final match in pattern.allMatches(out)) {
      final value = plain ? template : _expand(template, match, trims, macros);
      projectedLength += value.length - (match.end - match.start);
      if (projectedLength > limits.output) return out;
      result
        ..write(out.substring(end, match.start))
        ..write(value);
      end = match.end;
      if (!replaceAll) break;
    }
    result.write(out.substring(end));
    return result.toString();
  } catch (e) {
    // RegExp 编译失败（非法模式）时跳过该脚本，与 Python 版一致（T2-15 留痕）
    logSwallowed('runRegexScripts(模式 "$findRaw")', e);
    return out;
  }
}

final _hangCache = <String, bool>{};

/// Whether [pattern] repeats, without an upper bound, a group that itself
/// repeats without an upper bound, such as `(a+)+` or `(?:x*y)*`.
///
/// Dart's RegExp cannot be interrupted, and such patterns can backtrack for
/// an exponential time on a near-miss input, freezing whatever runs them.
/// Scripts with these patterns are skipped. The check is syntactic: it does
/// not catch every slow pattern (overlapping alternatives such as `(a|a)*`
/// pass), only the common nested-repetition shape.
bool regexMayHang(String pattern) {
  final cached = _hangCache[pattern];
  if (cached != null) return cached;
  if (_hangCache.length > 256) _hangCache.clear();
  return _hangCache[pattern] = _nestedUnboundedRepeat(pattern);
}

bool _nestedUnboundedRepeat(String p) {
  // One frame per open group: whether something inside repeats unboundedly.
  final frames = <bool>[false];
  var i = 0;
  // Length of an unbounded quantifier starting at [at], or 0.
  int unbounded(int at) {
    if (at >= p.length) return 0;
    final c = p[at];
    if (c == '+' || c == '*') return 1;
    if (c == '{') {
      final m = RegExp(r'\{\d*,\}').matchAsPrefix(p, at);
      if (m != null) return m.end - at;
    }
    return 0;
  }

  while (i < p.length) {
    final c = p[i];
    if (c == '\\') {
      i += 2;
      if (unbounded(i) > 0) frames[frames.length - 1] = true;
      continue;
    }
    if (c == '[') {
      i++;
      if (i < p.length && p[i] == '^') i++;
      if (i < p.length && p[i] == ']') i++;
      while (i < p.length && p[i] != ']') {
        i += p[i] == '\\' ? 2 : 1;
      }
      i++;
      if (unbounded(i) > 0) frames[frames.length - 1] = true;
      continue;
    }
    if (c == '(') {
      frames.add(false);
      i++;
      continue;
    }
    if (c == ')') {
      final inner = frames.length > 1 ? frames.removeLast() : false;
      i++;
      final repeated = unbounded(i) > 0;
      if (repeated && inner) return true;
      if (repeated || inner) frames[frames.length - 1] = true;
      continue;
    }
    i++;
    if (unbounded(i) > 0) frames[frames.length - 1] = true;
  }
  return false;
}

List<String> _trimStrings(Map<String, dynamic> script, MacroContext? macros) {
  final raw = script['trimStrings'];
  if (raw is! List) return const [];
  return [
    for (final item in raw)
      if (item is String && item.isNotEmpty)
        macros == null ? item : expandMacros(item, context: macros),
  ];
}

String _expand(String template, RegExpMatch match, List<String> trims,
    MacroContext? macros) {
  final withGroups = template.replaceAllMapped(_groupRef, (ref) {
    String? value;
    final number = ref.group(1);
    if (number != null) {
      final index = int.parse(number);
      value = index <= match.groupCount ? match.group(index) : null;
    } else {
      final name = ref.group(2)!;
      value = match.groupNames.contains(name) ? match.namedGroup(name) : null;
    }
    if (value == null || value.isEmpty) return '';
    var trimmed = value;
    for (final trim in trims) {
      trimmed = trimmed.replaceAll(trim, '');
    }
    return trimmed;
  });
  return macros == null ? withGroups : expandMacros(withGroups, context: macros);
}

/// 卡里带的正则脚本：先顶层 `regex_scripts`（平铺旧卡），再
/// `extensions.regex_scripts`（酒馆）。
///
/// 不是对象的项默认跳过；[strict] 为 true 时，顶层旧列表里的坏项抛
/// [FormatException]（生成回合用它，和以前一样在调用模型之前就失败）。
/// 酒馆 `extensions.regex_scripts` 里的坏项一律跳过，和导入、显示一致。
List<Map<String, dynamic>> cardRegexScripts(Map<String, dynamic>? card,
    {bool strict = false}) {
  if (card == null) return const [];
  final out = <Map<String, dynamic>>[];
  void addAll(Object? list, {required bool strict}) {
    if (list is! List) return;
    for (final item in list) {
      if (item is Map) {
        out.add(Map<String, dynamic>.from(item));
      } else if (strict) {
        throw const FormatException('regex_scripts 里有不是对象的项');
      }
    }
  }

  addAll(card['regex_scripts'], strict: strict);
  final extensions = card['extensions'];
  if (extensions is Map) addAll(extensions['regex_scripts'], strict: false);
  return out;
}

/// Whether [card] has a switched-on script that only changes what the chat
/// shows. Only those need the player persona when a chat loads.
bool cardHasDisplayRegex(Map<String, dynamic>? card) =>
    cardRegexScripts(card).any((script) =>
        script['disabled'] != true &&
        regexLayersOf(script).contains(RegexLayer.display));

/// 卡里一条正则脚本的摘要，给导入页和详情页显示、开关用。
class CardRegexScript {
  /// 脚本在卡里的位置：`extensions`（酒馆）或 `top`（顶层旧字段）。
  final String source;

  /// 在所在列表里的下标。
  final int index;

  final String name;
  final bool enabled;
  final Set<RegexLayer> layers;

  /// 生效位，[placements] 的键；没写生效位时为空，表示全部生效。
  final Set<String> placementNames;

  /// 查找式可能卡死（[regexMayHang]），运行时会跳过。
  final bool mayHang;

  const CardRegexScript({
    required this.source,
    required this.index,
    required this.name,
    required this.enabled,
    required this.layers,
    required this.placementNames,
    this.mayHang = false,
  });
}

/// 列出卡里的正则脚本，顺序和运行顺序一致。
List<CardRegexScript> describeCardRegexScripts(Map<String, dynamic> card) {
  final out = <CardRegexScript>[];
  void collect(String source, Object? list) {
    if (list is! List) return;
    for (var i = 0; i < list.length; i++) {
      final item = list[i];
      if (item is! Map) continue;
      final script = Map<String, dynamic>.from(item);
      final rawName = script['scriptName'] ?? script['name'];
      final name = rawName is String && rawName.trim().isNotEmpty
          ? rawName.trim()
          : '正则脚本 ${out.length + 1}';
      final raw = script['placement'] ?? script['apply_to'];
      final names = <String>{};
      for (final value in raw is List ? raw : [if (raw != null) raw]) {
        for (final entry in placements.entries) {
          if (value == entry.key || value == entry.value) names.add(entry.key);
        }
      }
      out.add(CardRegexScript(
        source: source,
        index: i,
        name: name,
        enabled: script['disabled'] != true,
        layers: regexLayersOf(script),
        placementNames: names,
        mayHang: _findMayHang(script),
      ));
    }
  }

  collect('top', card['regex_scripts']);
  final extensions = card['extensions'];
  if (extensions is Map) collect('extensions', extensions['regex_scripts']);
  return out;
}

bool _findMayHang(Map<String, dynamic> script) {
  final find = script['findRegex'] ?? script['find'] ?? script['pattern'];
  if (find is! String || find.isEmpty) return false;
  return regexMayHang(_regexLiteral.firstMatch(find)?.group(1) ?? find);
}

/// 打开或关掉一条脚本的补丁，交给 `patchCard` / `updateCard`。
///
/// 写法和酒馆一致：改脚本自己的 `disabled`。列表整体替换，其它脚本原样保留。
/// 找不到这条脚本时抛 [StateError]。
Map<String, dynamic> cardRegexTogglePatch(Map<String, dynamic> card,
    {required String source, required int index, required bool enabled}) {
  final Object? list = switch (source) {
    'top' => card['regex_scripts'],
    'extensions' =>
      card['extensions'] is Map ? (card['extensions'] as Map)['regex_scripts'] : null,
    _ => null,
  };
  if (list is! List || index < 0 || index >= list.length || list[index] is! Map) {
    throw StateError('这条正则脚本已经不在卡里了');
  }
  final next = [
    for (var i = 0; i < list.length; i++)
      if (i == index)
        {...Map<String, dynamic>.from(list[i] as Map), 'disabled': !enabled}
      else
        list[i],
  ];
  return source == 'top'
      ? {'regex_scripts': next}
      : {
          'extensions': {'regex_scripts': next},
        };
}
