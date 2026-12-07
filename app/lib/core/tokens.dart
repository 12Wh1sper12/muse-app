// Token 计数与预算裁剪（翻译自 Python backend/app/tokens.py）。
//
// 轻量估算（CJK 字符≈1 token，其他≈4 字符/token），避免引入 tiktoken 依赖。
// 对中文 RP 场景足够准确（误差 <15%）。
library;

/// 统计一段文本的 token 数。
int countTokens(String text) {
  if (text.isEmpty) return 0;
  var cjk = 0;
  var other = 0;
  for (final ch in text.runes) {
    if (_isCjk(ch)) {
      cjk += 1;
    } else {
      other += 1;
    }
  }
  return cjk + (other + 3) ~/ 4;
}

/// 单条消息的 token 数：内容 + 固定开销（role + separators ≈ 4 tokens）。
int countMessageTokens(Map<String, dynamic> message) {
  final content = message['content'] as String? ?? '';
  return countTokens(content) + 4;
}

/// 从末尾向前填充历史，超出预算则截断最旧消息。
///
/// [systemMessages] 预扣（永不裁），[history] 从最新向前贪心填充。
/// 返回裁剪后的 history（保持原序）。
List<Map<String, dynamic>> trimHistory(
  List<Map<String, dynamic>> systemMessages,
  List<Map<String, dynamic>> history, {
  required int maxContextTokens,
  int maxResponseTokens = 800,
}) {
  var budget = maxContextTokens - maxResponseTokens;
  for (final m in systemMessages) {
    budget -= countMessageTokens(m);
  }
  if (budget <= 0) return [];

  final kept = <Map<String, dynamic>>[];
  var used = 0;
  for (final m in history.reversed) {
    final cost = countMessageTokens(m);
    if (used + cost > budget) break;
    kept.add(m);
    used += cost;
  }
  return kept.reversed.toList();
}

/// CJK 及相似文字范围（与 Python 版一致）。
bool _isCjk(int cp) {
  return (0x4E00 <= cp && cp <= 0x9FFF) || // CJK Unified
      (0x3400 <= cp && cp <= 0x4DBF) || // Extension A
      (0x3040 <= cp && cp <= 0x30FF) || // Hiragana + Katakana
      (0xAC00 <= cp && cp <= 0xD7AF) || // Hangul
      (0xF900 <= cp && cp <= 0xFAFF); // Compatibility
}
