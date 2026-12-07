// 正则后处理引擎（翻译自 Python app/regex.py，对齐 SillyTavern regex_placement）。
//
// placement 区分「用户输入 / AI 输出 / 世界书 / 推理」等阶段应用不同脚本。
library;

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

final _regexLiteral = RegExp(r'^/((?:\\[\s\S]|[^\\])*)/([gimsu]*)$');

/// 串行应用正则脚本替换文本。
///
/// [text] 待处理文本，[scripts] 脚本列表，[placement] 生效位过滤（可空）。
/// 脚本字段兼容 SillyTavern：findRegex/find → 查找，replaceRegex/replace → 替换，
/// disabled → 跳过，placement → 生效位。
String runRegexScripts(String text, List<Map<String, dynamic>>? scripts,
    {String? placement}) {
  if (scripts == null || scripts.isEmpty) return text;
  var out = text;
  for (final s in scripts) {
    if (s['disabled'] == true) continue;
    if (placement != null) {
      // C3：兼容旧编辑器键 apply_to
      final p = s['placement'] ?? s['apply_to'];
      final placementCode = placements[placement];
      if (p != null &&
          p != placement &&
          !(p is List &&
              (p.contains(placement) ||
                  (placementCode != null && p.contains(placementCode))))) {
        continue;
      }
    }
    // C3：兼容旧编辑器键 pattern/replacement
    final frRaw = s['findRegex'] ?? s['find'] ?? s['pattern'];
    if (frRaw == null || frRaw is! String || frRaw.isEmpty) continue;
    final fr = frRaw;
    try {
      final replacement = s['replaceRegex'] ?? s['replace'] ?? s['replacement'] ?? '';
      if (replacement is! String ||
          fr.length > 4096 ||
          replacement.length > 4096 ||
          out.length > 128 * 1024) {
        continue;
      }
      final literal = _regexLiteral.firstMatch(fr);
      final flags = literal?.group(2) ?? '';
      final pattern = RegExp(
        literal?.group(1) ?? fr,
        caseSensitive: !flags.contains('i'),
        multiLine: flags.contains('m'),
        dotAll: literal == null || flags.contains('s'),
        unicode: flags.contains('u'),
      );
      final replaceAll = literal == null || flags.contains('g');
      final result = StringBuffer();
      const maxOutput = 256 * 1024;
      var end = 0;
      var projectedLength = out.length;
      for (final match in pattern.allMatches(out)) {
        projectedLength += replacement.length - (match.end - match.start);
        if (projectedLength > maxOutput) break;
        result
          ..write(out.substring(end, match.start))
          ..write(replacement);
        end = match.end;
        if (!replaceAll) break;
      }
      if (projectedLength <= maxOutput) {
        result.write(out.substring(end));
        out = result.toString();
      }
    } catch (e) {
      // RegExp 编译失败（非法模式）时跳过该脚本，与 Python 版一致（T2-15 留痕）
      logSwallowed('runRegexScripts(模式 "$fr")', e);
      continue;
    }
  }
  return out;
}
