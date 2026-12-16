// 世界书（Lorebook）扫描引擎（翻译自 Python backend/app/worldbook.py）。
//
// 支持：selectiveLogic / CJK 感知匹配 / sticky-cooldown-delay / probability /
// 递归扫描 / inclusion groups / token 预算。对齐 SillyTavern world-info.js。
library;

import 'dart:math';

import 'tokens.dart';

// ─── Selective Logic 枚举 ─────────────────────────────────────────────────────

const int andAny = 0; // 主键匹配 AND 至少一个副键匹配
const int notAll = 1; // 主键匹配 AND 至少一个副键不匹配
const int notAny = 2; // 主键匹配 AND 所有副键都不匹配
const int andAll = 3; // 主键匹配 AND 所有副键都匹配

// ─── CJK 感知匹配 ─────────────────────────────────────────────────────────────

const List<List<int>> _cjkRanges = [
  [0x3040, 0x30FF], // Hiragana + Katakana
  [0x3400, 0x4DBF], // CJK Extension A
  [0x4E00, 0x9FFF], // CJK Unified
  [0xAC00, 0xD7AF], // Hangul
  [0xF900, 0xFAFF], // CJK Compatibility
  [0x0E00, 0x0E7F], // Thai
  [0x1000, 0x109F], // Myanmar
  [0x1780, 0x17FF], // Khmer
];

bool _hasUnsegmentedScript(String text) {
  for (final rune in text.runes) {
    for (final range in _cjkRanges) {
      if (rune >= range[0] && rune <= range[1]) return true;
    }
  }
  return false;
}

/// Python re.sub(r'[^\w\s]', ' ', text.lower()).strip()。
/// Dart \w 默认 Unicode 模式，与 Python \w 对 CJK/拉丁字母行为一致。
String _normalize(String text) {
  return text.toLowerCase().replaceAll(RegExp(r'[^\w\s]'), ' ').trim();
}

/// 正则匹配（match_mode=regex 时关键词即正则，不区分大小写）。
bool _regexMatches(String pattern, String text) {
  final p = pattern.trim();
  if (p.isEmpty) return false;
  try {
    return RegExp(p, caseSensitive: false, dotAll: true).hasMatch(text);
  } catch (_) {
    return false;
  }
}

final _flaggedRegexKey = RegExp(r'^/(.+)/([gimsuy]+)$', dotAll: true);

bool _keywordMatches(String keyword, String text) {
  if (keyword.isEmpty) return false;
  final kw = keyword.trim();
  if (kw.isEmpty) return false;

  // 正则模式：/pattern/
  if (kw.length >= 2 && kw.startsWith('/') && kw.endsWith('/')) {
    try {
      return RegExp(kw.substring(1, kw.length - 1),
              caseSensitive: false, dotAll: true)
          .hasMatch(text);
    } catch (_) {
      return false;
    }
  }

  // 酒馆写法：/pattern/flags（如 /dragon/i）。带标志时按标志匹配，
  // 和酒馆一样：没有 i 就区分大小写，没有 s 时 . 不匹配换行。
  final literal = _flaggedRegexKey.firstMatch(kw);
  if (literal != null) {
    final flags = literal.group(2)!;
    try {
      return RegExp(literal.group(1)!,
              caseSensitive: !flags.contains('i'),
              multiLine: flags.contains('m'),
              dotAll: flags.contains('s'),
              unicode: flags.contains('u'))
          .hasMatch(text);
    } catch (_) {
      return false;
    }
  }

  // 前缀通配：東京*
  if (kw.endsWith('*')) {
    final prefix = kw.substring(0, kw.length - 1);
    if (_hasUnsegmentedScript(prefix) || _hasUnsegmentedScript(text)) {
      return text.toLowerCase().contains(prefix.toLowerCase());
    }
    final normText = _normalize(text);
    final normPrefix = _normalize(prefix);
    return normText.split(' ').any((w) => w.startsWith(normPrefix));
  }

  // 多词关键词 → 子串匹配
  if (kw.contains(' ')) {
    return text.toLowerCase().contains(kw.toLowerCase());
  }

  // CJK → 子串匹配
  if (_hasUnsegmentedScript(kw) || _hasUnsegmentedScript(text)) {
    return text.toLowerCase().contains(kw.toLowerCase());
  }

  // 空格语言 → 词边界匹配
  final normText = _normalize(text);
  final normKw = _normalize(kw);
  return normText.split(' ').contains(normKw);
}

// ─── 条目匹配（含 selectiveLogic） ────────────────────────────────────────────

List<String> _keysOf(dynamic keys) {
  if (keys is String) {
    return keys
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }
  if (keys is List) return keys.cast<String>();
  return [];
}

bool _checkPrimary(Map<String, dynamic> entry, String text) {
  final keys = _keysOf(entry['keys'] ?? entry['key'] ?? []);
  if (keys.isEmpty) return false;
  final isRegex = entry['match_mode'] == 'regex';
  return keys
      .any((k) => isRegex ? _regexMatches(k, text) : _keywordMatches(k, text));
}

bool _checkSecondary(Map<String, dynamic> entry, String text) {
  final skeys = _keysOf(entry['secondary_keys'] ?? entry['keysecondary'] ?? []);
  if (skeys.isEmpty) return true; // 无副键视为通过

  final isRegex = entry['match_mode'] == 'regex';
  final logic =
      (entry['selectiveLogic'] ?? entry['selective_logic'] ?? andAny) as int;
  final matches = skeys
      .map((k) => isRegex ? _regexMatches(k, text) : _keywordMatches(k, text))
      .toList();

  switch (logic) {
    case andAny:
      return matches.any((m) => m);
    case notAll:
      return !matches.every((m) => m);
    case notAny:
      return !matches.any((m) => m);
    case andAll:
      return matches.every((m) => m);
    default:
      return matches.any((m) => m);
  }
}

bool _entryHits(Map<String, dynamic> entry, String text,
    {List<Map<String, dynamic>>? chatMessages}) {
  // 用户手动 constant: true 或库级 library_resident: true 都跳过关键词扫描。
  // 两者差异在 token 预算裁剪逻辑：constant 跳过预算，library_resident 不跳过。
  if (entry['constant'] == true) return true;
  if (entry['library_resident'] == true) return true;
  final scanText = _scanTextFor(entry, text, chatMessages);
  final selective = entry['selective'] == true;
  if (!_checkPrimary(entry, scanText)) return false;
  if (selective) return _checkSecondary(entry, scanText);
  return true;
}

/// 按条目 scan_depth 限制扫描范围：只扫最近 N 条消息。
String _scanTextFor(Map<String, dynamic> entry, String fullText,
    List<Map<String, dynamic>>? chatMessages) {
  final depth = (entry['scan_depth'] as num?)?.toInt() ?? 0;
  if (depth <= 0 || chatMessages == null || chatMessages.isEmpty)
    return fullText;
  final start = chatMessages.length - depth;
  return chatMessages
      .sublist(start < 0 ? 0 : start)
      .map((m) => m['content']?.toString() ?? '')
      .where((c) => c.isNotEmpty)
      .join('\n');
}

/// 值为 null 与键不存在相同，都跟随本次扫描的 [recursive]。
/// 显式 1 始终纳入递归正文；其它已写入的值（含 0）不跟随。
bool _entryPushesRecursion(Map<String, dynamic> entry, bool recursive) {
  if (entry['_book_recursive_scanning'] == 1) {
    return true;
  }
  final inherits = !entry.containsKey('_book_recursive_scanning') ||
      entry['_book_recursive_scanning'] == null;
  return recursive && inherits;
}

/// 独立世界书文件把递归开关写在条目顶层（preventRecursion / excludeRecursion）；
/// 酒馆角色卡内嵌世界书则写在条目 extensions 里（prevent_recursion /
/// exclude_recursion）。顶层是布尔值时以顶层为准，否则读 extensions。
bool _recursionFlag(
    Map<String, dynamic> entry, String topLevelKey, String extensionKey) {
  final topLevel = entry[topLevelKey];
  if (topLevel is bool) return topLevel;
  final extensions = entry['extensions'];
  return extensions is Map && extensions[extensionKey] == true;
}

/// 命中后正文不再拿去触发其它条目。
bool _preventsRecursion(Map<String, dynamic> entry) =>
    _recursionFlag(entry, 'preventRecursion', 'prevent_recursion');

/// 不会被递归扫描（其它条目的正文）触发，只能由聊天正文直接命中。
bool _excludedFromRecursion(Map<String, dynamic> entry) =>
    _recursionFlag(entry, 'excludeRecursion', 'exclude_recursion');

// ─── Inclusion Groups ─────────────────────────────────────────────────────────

List<Map<String, dynamic>> _filterInclusionGroups(
  List<Map<String, dynamic>> matched,
  Random random,
) {
  final groups = <String, List<Map<String, dynamic>>>{};
  final ungrouped = <Map<String, dynamic>>[];

  for (final e in matched) {
    final group = e['group'];
    if (group is String && group.isNotEmpty) {
      for (final g in group.split(',')) {
        final trimmed = g.trim();
        if (trimmed.isNotEmpty) {
          groups.putIfAbsent(trimmed, () => []).add(e);
        }
      }
    } else {
      ungrouped.add(e);
    }
  }

  final result = List<Map<String, dynamic>>.from(ungrouped);
  groups.forEach((g, entries) {
    if (entries.length <= 1) {
      result.addAll(entries);
      return;
    }
    // groupOverride: 最高 order 胜出
    final overrides = entries.where((e) => e['groupOverride'] == true).toList();
    if (overrides.isNotEmpty) {
      final winner =
          overrides.reduce((a, b) => _entryOrder(b) > _entryOrder(a) ? b : a);
      result.add(winner);
    } else {
      // 加权随机
      final weights = entries
          .map((e) => ((e['groupWeight'] ?? 100) as num).toDouble())
          .toList();
      result.add(_weightedChoice(entries, weights, random));
    }
  });
  // glm53 T0-6：一条目可属多个 group（逗号分隔），多组独立挑选会让同一
  // 条目对象被多次加入（如独占组 `addAll(entries)` 与另一组 winner 重合）。
  // 按对象身份去重（不能用 _entryUid：无 uid/id 的条目全会落成 '0' 互斥）。
  final seen = Set<Map<String, dynamic>>.identity();
  return [
    for (final e in result)
      if (seen.add(e)) e,
  ];
}

int _entryOrder(Map<String, dynamic> e) =>
    ((e['order'] ?? e['insertion_order'] ?? 0) as num).toInt();

T _weightedChoice<T>(List<T> items, List<double> weights, Random random) {
  final total = weights.fold(0.0, (a, b) => a + b);
  var r = random.nextDouble() * total;
  for (var i = 0; i < items.length; i++) {
    r -= weights[i];
    if (r < 0) return items[i];
  }
  return items.last;
}

// ─── 主扫描 ───────────────────────────────────────────────────────────────────

String _entryUid(Map<String, dynamic> e) {
  final source = e['_worldbook_id'];
  final uid = e['uid'] ?? e['id'];
  final local = uid?.toString() ??
      (e['_entry_id'] ?? e['insertion_order'] ?? 0).toString();
  return source == null ? local : '${source.toString()}::$local';
}

/// 扫描世界书，返回命中条目（按 insertion_order 排序）。
///
/// [state] 可选的持久状态 Map（跨轮次保存 sticky/cooldown 计数），
/// 格式：{"sticky": {uid: remaining}, "cooldown": {uid: remaining}}。
/// [random] 可注入（测试固定种子用），默认 Random()。
List<Map<String, dynamic>> scanWorldbook(
  List<Map<String, dynamic>>? entries,
  String chatText, {
  Map<String, dynamic>? state,
  double? budgetPercent,
  int? maxContextTokens,
  bool recursive = false,
  bool recursiveEnabled = true,
  int maxRecursion = 3,
  Random? random,
  List<Map<String, dynamic>>? chatMessages, // 提供时支持条目级 scan_depth
}) {
  if (entries == null || entries.isEmpty) return [];
  final budgetPercent2 =
      budgetPercent ?? 0.20; // settings.chat.worldbook_budget_percent
  final maxContextTokens2 =
      maxContextTokens ?? 8192; // settings.chat.max_context_tokens
  final state2 = state ?? <String, dynamic>{};
  final rng = random ?? Random();

  final stickyRaw = state2.putIfAbsent('sticky', () => <String, int>{});
  final stickyMap = stickyRaw is Map<String, dynamic>
      ? stickyRaw
      : Map<String, dynamic>.from(stickyRaw as Map);
  state2['sticky'] = stickyMap;
  final cooldownRaw = state2.putIfAbsent('cooldown', () => <String, int>{});
  final cooldownMap = cooldownRaw is Map<String, dynamic>
      ? cooldownRaw
      : Map<String, dynamic>.from(cooldownRaw as Map);
  state2['cooldown'] = cooldownMap;
  final msgCount = (state2['msg_count'] as int?) ?? 0;

  final budget = (budgetPercent2 * maxContextTokens2).toInt();
  var usedTokens = 0;

  // Migrate pre-R3 bare counter keys before any decrement. A legacy uid may
  // belong to several books, so copy its value to every composite key.
  void migrateLegacyKeys(Map<String, dynamic> counters) {
    final legacy =
        counters.keys.where((key) => !key.toString().contains('::')).toList();
    for (final oldKey in legacy) {
      final matches = entries.where((entry) {
        final raw =
            entry['uid'] ?? entry['id'] ?? entry['insertion_order'] ?? 0;
        return raw.toString() == oldKey.toString();
      }).toList();
      if (matches.isEmpty) continue;
      final value = counters[oldKey];
      counters.remove(oldKey);
      for (final entry in matches) {
        counters[_entryUid(entry)] = value;
      }
    }
  }

  migrateLegacyKeys(stickyMap);
  migrateLegacyKeys(cooldownMap);

  // 递减 sticky/cooldown 计数
  for (final uid in stickyMap.keys.toList()) {
    stickyMap[uid] = (stickyMap[uid] as int) - 1;
    if (stickyMap[uid] <= 0) {
      stickyMap.remove(uid);
      // Python: next((e.get("cooldown", 0) for e in entries if _entry_uid(e) == uid), 0)
      var cooldownVal = 0;
      for (final e in entries) {
        if (_entryUid(e) == uid) {
          cooldownVal = ((e['cooldown'] ?? 0) as num).toInt();
          break;
        }
      }
      if (cooldownVal > 0) {
        cooldownMap[uid] = cooldownVal;
      }
    }
  }
  for (final uid in cooldownMap.keys.toList()) {
    cooldownMap[uid] = (cooldownMap[uid] as int) - 1;
    if (cooldownMap[uid] <= 0) {
      cooldownMap.remove(uid);
    }
  }

  // 记录哪些 uid 是 sticky 保持的（不再重复 arm）
  final stickyUidsBefore = stickyMap.keys.toSet();

  List<Map<String, dynamic>> scanOnce(
      String scanText, Set<String> excludeUids) {
    final hits = <Map<String, dynamic>>[];
    for (final e in entries) {
      // Python: if not e.get("enabled", True): continue
      final enabled = e['enabled'];
      if (enabled == false || enabled == 0) continue;
      final uid = _entryUid(e);
      if (excludeUids.contains(uid)) continue;
      // delay: 对话不足 N 条时不激活
      final delay = (e['delay'] ?? 0) as num;
      if (delay > 0 && msgCount < delay) continue;
      // cooldown 中不激活
      if (cooldownMap.containsKey(uid)) continue;
      // sticky 中强制激活
      if (stickyMap.containsKey(uid)) {
        hits.add(e);
        continue;
      }
      // glm53 T0-5：constant/resident 语义"始终包含"，不得被 probability
      // 掷骰丢弃（旧顺序先掷骰后 _entryHits 内的 constant 直通，会被误丢）。
      if (e['constant'] == true) {
        hits.add(e);
        continue;
      }
      if (e['library_resident'] == true) {
        hits.add(e);
        continue;
      }
      // probability 掷骰
      final prob = (e['probability'] ?? 100) as num;
      if (prob < 100 && rng.nextInt(100) + 1 > prob) continue;
      if (_entryHits(e, scanText, chatMessages: chatMessages)) hits.add(e);
    }
    return hits;
  }

  var matched = scanOnce(chatText, {});

  // 递归扫描
  final canRecurse = recursiveEnabled &&
      state2['_disable_recursive'] != true &&
      (recursive ||
          matched.any((entry) => entry['_book_recursive_scanning'] == 1));
  if (canRecurse && maxRecursion > 1) {
    for (var i = 1; i < maxRecursion; i++) {
      final budgetForRound = <Map<String, dynamic>>[];
      var roundUsed = 0;
      for (final candidate in matched) {
        if (candidate['ignoreBudget'] == true ||
            candidate['constant'] == true) {
          budgetForRound.add(candidate);
          continue;
        }
        final cost = countTokens(candidate['content']?.toString() ?? '');
        if (roundUsed + cost <= budget) {
          roundUsed += cost;
          budgetForRound.add(candidate);
        }
      }
      final newContent = budgetForRound
          .where((e) => _entryPushesRecursion(e, recursive))
          .where((e) => !_preventsRecursion(e))
          .map((e) => e['content']?.toString() ?? '')
          .where((c) => c.isNotEmpty)
          .join('\n');
      if (newContent.isEmpty) break;
      final existingUids = matched.map(_entryUid).toSet();
      final recurseText = '$chatText\n$newContent';
      var newHits = scanOnce(recurseText, existingUids);
      newHits = newHits.where((e) => !_excludedFromRecursion(e)).toList();
      if (newHits.isEmpty) break;
      matched.addAll(newHits);
    }
  }

  // Inclusion groups 过滤
  matched = _filterInclusionGroups(matched, rng);

  // 排序
  matched.sort((a, b) => _entryOrder(a).compareTo(_entryOrder(b)));

  // Token 预算裁剪
  final finalList = <Map<String, dynamic>>[];
  for (final e in matched) {
    // constant 条目始终包含，不受 token 预算裁剪（B9）。
    // library_resident 不跳过预算（resident 模式整本注入但仍受预算约束，避免爆上下文）。
    if (e['ignoreBudget'] == true || e['constant'] == true) {
      finalList.add(e);
      continue;
    }
    final cost = countTokens(e['content']?.toString() ?? '');
    if (usedTokens + cost > budget) continue;
    usedTokens += cost;
    finalList.add(e);
  }

  // 激活 sticky（仅新命中的，不重复 arm 已 sticky 的）
  for (final e in finalList) {
    final uid = _entryUid(e);
    if (stickyUidsBefore.contains(uid)) continue;
    final stickyVal = (e['sticky'] ?? 0) as num;
    if (stickyVal > 0 && e['constant'] != true) {
      stickyMap[uid] = stickyVal.toInt() + 1;
    }
  }

  state2['msg_count'] = msgCount + 1;
  return finalList;
}

/// 合并命中条目内容（Python format_lore）。
String formatLore(List<Map<String, dynamic>> matched) {
  return matched
      .map((e) => e['content']?.toString() ?? '')
      .where((c) => c.isNotEmpty)
      .join('\n\n');
}

// ─── 命中解释（M2-B6 S2 世界书命中解释） ─────────────────────────────────────
//
// scanWorldbook 的只读诊断包装：本体零改动。先调一次 scanWorldbook 拿权威
// 命中集（sticky/cooldown 状态推进与 probability 掷骰只发生这一次），再逐
// 条目归因 hitReason / noHitReason。explains 只存元数据（无 content 全文），
// 可直接进 provenance（worldbook_explain 段）。
//
// hitReason：constant | library_resident | sticky | keyword | regex |
//   keyword+secondary | regex+secondary | recursive
// noHitReason：disabled | delay | cooldown | probability | no_keyword |
//   secondary | group | budget

/// scanWorldbookExplain 的返回：权威命中 + 逐条目解释（与 entries 同序）。
class WorldbookExplainResult {
  final List<Map<String, dynamic>> matched;
  final List<Map<String, dynamic>> explains;
  const WorldbookExplainResult({
    required this.matched,
    required this.explains,
  });
}

/// 首个命中的主键（正则模式按正则判），都没中返回 ''。
String _firstMatchedKey(Map<String, dynamic> entry, String text) {
  final keys = _keysOf(entry['keys'] ?? entry['key'] ?? []);
  final isRegex = entry['match_mode'] == 'regex';
  for (final k in keys) {
    if (isRegex ? _regexMatches(k, text) : _keywordMatches(k, text)) {
      return k;
    }
  }
  return '';
}

/// 条目的 group 名集合（逗号分隔，B5 体例）。
Set<String> _explainGroups(Map<String, dynamic> e) {
  final g = e['group'];
  if (g is! String || g.isEmpty) return <String>{};
  return g.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toSet();
}

/// 预算视角：候选条目按 order 插入实际 survivors 序列时是否会被裁掉。
/// survivors 中 order 更小的条目是调用前真实消耗预算的部分（被裁条目不占
/// 预算），故 usedBefore 精确等于 scanWorldbook 预算游走到候选时的已用值。
bool _isBudgetCut(
  Map<String, dynamic> candidate,
  List<Map<String, dynamic>> matched,
  int budget,
) {
  if (candidate['ignoreBudget'] == true || candidate['constant'] == true) {
    return false;
  }
  final cost = countTokens(candidate['content']?.toString() ?? '');
  final candOrder = _entryOrder(candidate);
  var used = 0;
  for (final m in matched) {
    if (m['ignoreBudget'] == true || m['constant'] == true) continue;
    if (_entryOrder(m) <= candOrder) {
      used += countTokens(m['content']?.toString() ?? '');
    }
  }
  return used + cost > budget;
}

/// 世界书扫描 + 逐条目命中解释（scanWorldbook 本体不动，只包一层）。
WorldbookExplainResult scanWorldbookExplain(
  List<Map<String, dynamic>>? entries,
  String chatText, {
  Map<String, dynamic>? state,
  double? budgetPercent,
  int? maxContextTokens,
  bool recursive = false,
  bool recursiveEnabled = true,
  int maxRecursion = 3,
  Random? random,
  List<Map<String, dynamic>>? chatMessages,
}) {
  final list = entries ?? const <Map<String, dynamic>>[];
  // 归因状态口径（与 scanWorldbook 门控顺序对齐）：
  // - delay 看调用前 msg_count（调用后 +1）；
  // - sticky 看调用前残留（强制激活路径不推进前查表）；
  // - cooldown 看调用后残留（推进后仍在表 ⟹ 本轮被冷却压制；scanOnce
  //   中 cooldown 门在 sticky/概率/关键词之前）。
  var msgCountBefore = 0;
  final stickyBefore = <String>{};
  if (state != null) {
    msgCountBefore = (state['msg_count'] as num?)?.toInt() ?? 0;
    final s = state['sticky'];
    if (s is Map) stickyBefore.addAll(s.keys.map((k) => k.toString()));
  }
  // 注意：state 为空时 scanWorldbook 内部自建状态（一次性扫描），
  // stickyBefore 为空 → 首轮命中按 keyword/constant 等归因（不记 sticky）。
  // 权威命中（本函数内唯一一次扫描）。
  final matched = scanWorldbook(
    entries,
    chatText,
    state: state,
    budgetPercent: budgetPercent,
    maxContextTokens: maxContextTokens,
    recursive: recursive,
    recursiveEnabled: recursiveEnabled,
    maxRecursion: maxRecursion,
    random: random,
    chatMessages: chatMessages,
  );
  final cooldownAfter = <String>{};
  if (state != null) {
    final c = state['cooldown'];
    if (c is Map) cooldownAfter.addAll(c.keys.map((k) => k.toString()));
  }
  final matchedIds = Set<Map<String, dynamic>>.identity()..addAll(matched);
  final matchedGroups = <String>{};
  for (final m in matched) {
    matchedGroups.addAll(_explainGroups(m));
  }
  final budget = ((budgetPercent ?? 0.20) * (maxContextTokens ?? 8192)).toInt();
  var recurseText = chatText;
  final explainCanRecurse = recursiveEnabled &&
      state?['_disable_recursive'] != true &&
      (recursive || matched.any((e) => e['_book_recursive_scanning'] == 1));
  if (explainCanRecurse) {
    final newContent = matched
        .where((e) => _entryPushesRecursion(e, recursive))
        .where((e) => !_preventsRecursion(e))
        .map((e) => e['content']?.toString() ?? '')
        .where((c) => c.isNotEmpty)
        .join('\n');
    if (newContent.isNotEmpty) recurseText = '$chatText\n$newContent';
  }

  final explains = <Map<String, dynamic>>[];
  for (final e in list) {
    final uid = _entryUid(e);
    final keys = _keysOf(e['keys'] ?? e['key'] ?? []);
    final scanDepth = (e['scan_depth'] as num?)?.toInt() ?? 0;
    final position = e['position']?.toString() ?? 'after_char';
    final prob = (e['probability'] as num?) ?? 100;
    final stickyVal = (e['sticky'] as num?) ?? 0;
    final cooldownVal = (e['cooldown'] as num?) ?? 0;
    final hit = matchedIds.contains(e);
    var hitReason = '';
    var noHitReason = '';
    var matchedKeyword = '';
    final enabled = e['enabled'];
    if (enabled == false || enabled == 0) {
      noHitReason = 'disabled';
    } else {
      final delay = (e['delay'] as num?) ?? 0;
      if (delay > 0 && msgCountBefore < delay) {
        noHitReason = 'delay';
      } else if (!hit && cooldownAfter.contains(uid)) {
        // 调用后仍残留 cooldown ⟹ 本轮 cooldown 门压制（含 sticky 到期
        // 转入冷却）。delay 已在前判；disabled 已在外判。
        noHitReason = 'cooldown';
      } else if (hit) {
        // 本轮调用前已在 sticky 表 ⟹ 强制激活路径（sticky 保持），无论
        // 关键词是否也命中。constant/resident 不 arm（跳过sticky 表），故
        // stickyBefore 命中 ⟹ 必是普通条目的 sticky 延续。
        if (stickyBefore.contains(uid)) {
          hitReason = 'sticky';
          matchedKeyword =
              _firstMatchedKey(e, _scanTextFor(e, chatText, chatMessages));
        } else if (e['constant'] == true) {
          hitReason = 'constant';
        } else if (e['library_resident'] == true) {
          hitReason = 'library_resident';
        } else {
          final scanText = _scanTextFor(e, chatText, chatMessages);
          final isRegex = e['match_mode'] == 'regex';
          final selective = e['selective'] == true;
          if (!_checkPrimary(e, scanText) && explainCanRecurse) {
            final rText = _scanTextFor(e, recurseText, chatMessages);
            if (_checkPrimary(e, rText) &&
                (!selective || _checkSecondary(e, rText))) {
              hitReason = 'recursive';
              matchedKeyword = _firstMatchedKey(e, rText);
            }
          }
          if (hitReason.isEmpty) {
            matchedKeyword = _firstMatchedKey(e, scanText);
            if (selective) {
              hitReason = isRegex ? 'regex+secondary' : 'keyword+secondary';
            } else {
              hitReason = isRegex ? 'regex' : 'keyword';
            }
          }
        }
      } else {
        // 未命中归因：constant/resident 跳过关键词与概率门，落选只可能
        // 是组内落选或预算截断。
        if (e['constant'] == true || e['library_resident'] == true) {
          noHitReason = _explainGroups(e).any(matchedGroups.contains)
              ? 'group'
              : 'budget';
        } else {
          final scanText = _scanTextFor(e, chatText, chatMessages);
          if (!_checkPrimary(e, scanText)) {
            noHitReason = 'no_keyword';
          } else if (e['selective'] == true && !_checkSecondary(e, scanText)) {
            matchedKeyword = _firstMatchedKey(e, scanText);
            noHitReason = 'secondary';
          } else {
            matchedKeyword = _firstMatchedKey(e, scanText);
            if (_explainGroups(e).any(matchedGroups.contains)) {
              noHitReason = 'group';
            } else if (_isBudgetCut(e, matched, budget)) {
              noHitReason = 'budget';
            } else if (prob < 100) {
              noHitReason = 'probability';
            } else {
              // 兜底：门控全过却不在命中集（组权重随机落选且 winner 同组
              // 无痕等极端情形），按组落选计。
              noHitReason = 'group';
            }
          }
        }
      }
    }
    explains.add({
      'uid': uid,
      'keys': keys,
      'matchedKeyword': matchedKeyword,
      'scanDepth': scanDepth,
      'position': position,
      'probability': prob,
      'sticky': stickyVal.toInt(),
      'cooldown': cooldownVal.toInt(),
      'hit': hit,
      'hitReason': hitReason,
      'noHitReason': noHitReason,
    });
  }
  return WorldbookExplainResult(matched: matched, explains: explains);
}

// ── 只对指定角色生效（酒馆的 characterFilter，阶段 5） ─────────────────────

/// 酒馆世界书条目的"只对指定角色生效"：`characterFilter`（世界书文件）或
/// `extensions.character_filter`（卡内世界书），形如
/// `{isExclude: bool, names: [...], tags: [...]}`。名字按卡名或昵称比较，
/// 标签按卡的 tags 比较，都不分大小写。没有过滤或过滤为空时对所有角色生效；
/// `isExclude` 为真时反过来，列出的角色看不到。
bool worldbookEntryAppliesTo(Map<String, dynamic> entry,
    {required Iterable<String> names, Iterable<String> tags = const []}) {
  final raw = entry['characterFilter'] ??
      switch (entry['extensions']) {
        final Map extensions => extensions['character_filter'],
        _ => null,
      };
  if (raw is! Map) return true;
  Set<String> lower(Object? list) => {
        if (list is List)
          for (final item in list)
            if (item is String && item.trim().isNotEmpty)
              item.trim().toLowerCase(),
      };
  final wantedNames = lower(raw['names']);
  final wantedTags = lower(raw['tags']);
  if (wantedNames.isEmpty && wantedTags.isEmpty) return true;
  final listed =
      names.any((n) => wantedNames.contains(n.trim().toLowerCase())) ||
          tags.any((t) => wantedTags.contains(t.trim().toLowerCase()));
  return raw['isExclude'] == true ? !listed : listed;
}

/// [entries] the character on [card] may see (see [worldbookEntryAppliesTo]).
/// Returns [entries] itself when nothing is filtered out.
List<Map<String, dynamic>> worldbookEntriesFor(
    List<Map<String, dynamic>> entries, Map<String, dynamic>? card) {
  if (entries.isEmpty) return entries;
  final names = [
    for (final key in const ['name', 'nickname'])
      if (card?[key] case final String value when value.trim().isNotEmpty)
        value,
  ];
  final tags = [
    if (card?['tags'] case final List list)
      for (final tag in list)
        if (tag is String) tag,
  ];
  final kept = [
    for (final entry in entries)
      if (worldbookEntryAppliesTo(entry, names: names, tags: tags)) entry,
  ];
  return kept.length == entries.length ? entries : kept;
}
