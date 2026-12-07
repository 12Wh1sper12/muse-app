// 检索式旧史回响·一期（剧场模式 C11，移植 thespis server/historySearch.ts）。
//
// 长局下导演只看得到尾窗内的公开流，更早的关键剧情（伏笔/约定/承诺）会漂失。
// 本模块从会话历史倒序检索与当前情境相关的旧条目，注入导演 prompt 的
// 【旧史回响】段（`[来源: 公开流 #N]` 定位符——消息表 append-only，下标即稳定 id）。
//
// 与 thespis 相同的形态适配：查询是「本回合用户输入 + 世界游标」自动拼出的
// 自然语言整句（非模型给关键词），子串匹配必空，故用**字符 2-gram 覆盖度**
// 打分（中文免分词的经典近似：相邻字对重叠率），保留 thespis 的类型加权与
// 「结果按预算裁剪」。纯函数零 IO。
//
// 类型权重对齐 thespis（玩家×5/角色×4；muse 无旁白条目）。
library;

/// 检索结果。
class HistorySearchHit {
  /// 消息列表下标（= 稳定定位符 `公开流 #N`）
  final int index;
  final String role; // user / assistant
  final String? characterId; // assistant 时的发言角色
  /// 摘录（已按 perEntryChars 截断）
  final String content;
  /// 加权得分 = 覆盖度 × 类型权重（排序用，注入不显示）
  final double score;

  const HistorySearchHit({
    required this.index,
    required this.role,
    this.characterId,
    required this.content,
    required this.score,
  });
}

/// 检索参数（全部有默认；导演轮用默认即够）。
class HistorySearchOpts {
  /// 近窗跳过：最后 N 条已在 prompt 尾窗里，不重复检索（默认与导演轮尾窗同源）
  final int tailWindow;
  /// 单条摘录字数上限
  final int perEntryChars;
  /// 注入总字数预算（含来源标注）
  final int budgetChars;
  /// 命中门槛：2-gram 覆盖率下限
  final double minCoverage;
  /// 命中门槛：命中 gram 数下限（防偶然重叠的噪声底）
  final int minHits;

  const HistorySearchOpts({
    this.tailWindow = defaultTailWindow,
    this.perEntryChars = perEntryCharsDefault,
    this.budgetChars = budgetCharsDefault,
    this.minCoverage = minCoverageDefault,
    this.minHits = minHitsDefault,
  });

  static const defaultTailWindow = 6;
  static const perEntryCharsDefault = 160;
  static const budgetCharsDefault = 1200;
  static const minCoverageDefault = 0.25;
  static const minHitsDefault = 2;
}

/// 类型权重（thespis：玩家行为×5/角色×4/旁白×3；muse 无旁白条目）。
double roleWeight(String role) => role == 'user' ? 5 : 4;

/// 覆盖率分母封顶（thespis 第二十九批 F6）：条目能命中的 gram 数有上限，
/// 长查询的覆盖天然被稀释。以 min(G,12) 为分母后，双门槛退化为单门槛。
const coverageCap = 12;

/// 检索用归一化：NFKC 折叠全角/兼容字符 + 小写 + 去空白/标点/符号
/// （保留字母数字汉字假名谚文）。
String normalizeForSearch(String text) {
  // Dart 无内建 NFKC；全角字母数字与常见兼容字符手工折叠（覆盖中英混排
  // 高频形态），其余按码点小写化。与 thespis 的差异仅限未覆盖的罕用
  // 兼容字符——对 2-gram 覆盖度的影响可忽略。
  final folded = _nfkcFold(text);
  final buf = StringBuffer();
  for (final rune in folded.runes) {
    final ch = String.fromCharCode(rune);
    if (_isStripChar(ch)) continue;
    buf.write(ch.toLowerCase());
  }
  return buf.toString();
}

/// 全角 ASCII 区（U+FF01~U+FF5E）折叠回半角 + 引号破折号等高频标点折叠。
String _nfkcFold(String text) {
  final buf = StringBuffer();
  for (final rune in text.runes) {
    var r = rune;
    if (r >= 0xFF01 && r <= 0xFF5E) {
      r -= 0xFEE0; // 全角 ASCII → 半角
    } else if (r == 0x2018 || r == 0x2019) {
      r = 0x27; // ‘ ’ → '
    } else if (r == 0x201C || r == 0x201D) {
      r = 0x22; // “ ” → "
    } else if (r == 0x3001 || r == 0x3002) {
      r = 0x20; // 、。 → 空格（随后被剥）
    }
    buf.writeCharCode(r);
  }
  return buf.toString();
}

/// 要剥除的字符：空白 + Unicode 标点/符号（用有限集合近似 \p{P}\p{S}——
/// 常见中英文标点全覆盖；冷门符号保留只会多算 gram，不影响正确性上限）。
bool _isStripChar(String ch) {
  if (ch.trim().isEmpty) return true;
  const punct = '!"#\$%&\'()*+,-./:;<=>?@[\\]^_`{|}~'
      '、·。「」『』【】（）《》〈〉…—～｜＼　！？；：，'
      '─＋＝＊＆％＄＃＠！？';
  return punct.contains(ch);
}

/// 归一化文本的全部相邻字对（去重）——中文免分词的匹配单元。
Set<String> bigrams(String normalized) {
  final grams = <String>{};
  for (var i = 0; i < normalized.length - 1; i++) {
    grams.add(normalized.substring(i, i + 2));
  }
  return grams;
}

/// 单条消息的定位符标注（回响注入用）。
String hitSourceLabel(HistorySearchHit hit) {
  final who = hit.role == 'user'
      ? '用户'
      : (hit.characterId?.isNotEmpty ?? false ? hit.characterId! : '角色');
  return '[来源: 公开流 #${hit.index} · $who]';
}

/// 检索历史：返回与 query 相关的旧条目（尾窗之外），按加权得分降序、
/// 同分新的优先，逐条试装直到字数预算用尽。query 归一化后不足 2 字
/// 返回空（退化查询免噪）。
///
/// [messages] 会话历史（role/content/character_id，append-only——下标即
/// 定位符；调用方须已过滤只渲染旁路行）。
List<HistorySearchHit> searchHistory(
  List<Map<String, dynamic>> messages,
  String query, {
  HistorySearchOpts opts = const HistorySearchOpts(),
}) {
  final nq = normalizeForSearch(query);
  if (nq.length < 2) return const [];
  final grams = bigrams(nq);

  final candidates = <HistorySearchHit>[];
  final searchEnd = messages.length - opts.tailWindow <= 0
      ? 0
      : messages.length - opts.tailWindow;
  for (var i = 0; i < searchEnd; i++) {
    final m = messages[i];
    final content = m['content']?.toString() ?? '';
    final nm = normalizeForSearch(content);
    if (nm.isEmpty) continue;
    var hits = 0;
    for (final g in grams) {
      if (nm.contains(g)) hits++;
    }
    final coverage = hits / (grams.length > coverageCap ? coverageCap : grams.length);
    if (hits < opts.minHits || coverage < opts.minCoverage) continue;
    final clipped = content.length > opts.perEntryChars
        ? '${content.substring(0, opts.perEntryChars)}…'
        : content;
    candidates.add(HistorySearchHit(
      index: i,
      role: m['role']?.toString() ?? 'assistant',
      characterId: m['character_id']?.toString(),
      content: clipped,
      score: coverage * roleWeight(m['role']?.toString() ?? 'assistant'),
    ));
  }

  candidates.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    return b.index.compareTo(a.index); // 同分新的优先
  });

  // 按预算逐条试装（含来源标注的总长度）
  final out = <HistorySearchHit>[];
  var used = 0;
  for (final h in candidates) {
    final cost = h.content.length + 16; // 16 ≈ `[来源: 公开流 #NNN · XX] ` 标注余量
    if (used + cost > opts.budgetChars) break;
    out.add(h);
    used += cost;
  }
  return out;
}

/// 渲染【旧史回响】注入段（空命中返回空串——调用方整段省略）。
/// 文案对齐 thespis：摘录是已发生的历史，可被自然记得，但不是当前场面。
String formatHistoryEcho(List<HistorySearchHit> hits) {
  if (hits.isEmpty) return '';
  final buf = StringBuffer();
  buf.writeln('【旧史回响（与当前情境相关的更早剧情摘录）】');
  for (final h in hits) {
    buf.writeln('${hitSourceLabel(h)} ${h.content}');
  }
  buf.write('（以上是已发生的历史：可让角色自然记得或提及，'
      '但那是过去的事，不是当前场面正在发生的。）');
  return buf.toString();
}
