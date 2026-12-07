// 信息隔离纯函数（剧场模式阶段 1，A3）。
//
// 移植自 Thespis 的隔离断言层（构造层结构保证 + 断言层兜底的双保险中
// 的兜底层）。口径与 thespis 对齐并有意识取舍：
// - 秘密材料 = 其他角色卡 data JSON 的 `private` 自由文本（剧场模式 A1）；
// - 发前断言只扫 **system 侧构造产物**（story/registry/游戏引擎段）——
//   muse 的 turnHistory 是内联历史（不像 thespis 有独立公开流）：上一轮的
//   泄漏文本已属公开记录，若扫历史会让之后每轮硬失败（会话死锁）。历史与
//   用户输入视为公开流（用户全知）；
// - 检测是「秘密开头前缀」的子串命中——意译/改写式泄漏检测不到，它是纵深
//   防御的一层，构造层（只把本人卡传进 runCharacterTurn）才是主防线。
//
// 纯 Dart，无 drift / Flutter 依赖，可独立单测。
library;

import 'dart:developer' as developer;

enum OutputPublicationPolicy {
  warnAndPublish('warn_and_publish'),
  quarantineOnHit('quarantine_on_hit');

  const OutputPublicationPolicy(this.code);
  final String code;
}

/// 秘密 needle 取秘密文本开头的前 N 个字符。
const int leakPrefixLen = 12;

/// 短于该长度的行/文本不生成 needle（误报率过高）。
const int leakMinLen = 3;

/// 从卡 JSON 提取私密文本（`private` 键，自由文本；缺省键不产生 → 空串）。
String cardPrivateText(Map<String, dynamic>? card) {
  if (card == null) return '';
  final p = card['private'];
  return p is String ? p : '';
}

/// 从私密文本生成检测 needle 列表。
///
/// 按行拆分（markdown 结构行也算），每行剥行首符号（#、-、*、>、数字.、空白）
/// 后取前 [leakPrefixLen] 字符；整段文本自身也产一个 needle；去重；
/// 剥离后长度 < [leakMinLen] 的丢弃。ASCII 统一小写折叠（CJK 无大小写，不受影响）。
List<String> secretNeedles(String privateText) {
  final needles = <String>{};
  void addCandidate(String raw) {
    var s = raw.trim();
    // 剥行首 markdown 符号 / 列表序号，避免「## 秘密」这类结构前缀当 needle
    s = s.replaceFirst(RegExp(r'^(?:[#>\-*]+|\d+[.、)]|【.*?】)\s*'), '');
    s = s.trim();
    if (s.length < leakMinLen) return;
    if (s.length > leakPrefixLen) s = s.substring(0, leakPrefixLen);
    needles.add(s.toLowerCase());
  }

  final text = privateText.trim();
  if (text.isEmpty) return const [];
  // 整段候选仅对单行私密有意义（多行时按行 needle 才是有效粒度，
  // 跨行 needle 连换行一起匹配，命中不了任何正常输出）
  if (!text.contains('\n')) addCandidate(text);
  for (final line in text.split('\n')) {
    addCandidate(line);
  }
  return needles.toList();
}

/// 汇总会话成员卡的私密 needle（排除 [excludeId] 本人——本人私密进本人
/// prompt 是特性）。
List<String> collectSecretNeedles(
  Map<String, Map<String, dynamic>> allCards, {
  required String excludeId,
}) {
  final needles = <String>[];
  for (final entry in allCards.entries) {
    if (entry.key == excludeId) continue;
    needles.addAll(secretNeedles(cardPrivateText(entry.value)));
  }
  return needles;
}

/// 汇总全场卡的私密 needle（无排除——剧场模式 A5 导演视角：所有角色的
/// 私密对不知情导演都不存在）。
List<String> collectAllSecretNeedles(
    Map<String, Map<String, dynamic>> allCards) {
  final needles = <String>[];
  for (final entry in allCards.entries) {
    needles.addAll(secretNeedles(cardPrivateText(entry.value)));
  }
  return needles;
}

/// 信息隔离断言失败（硬失败 tripwire：构造层被破坏才会触发）。
class LeakException implements Exception {
  final String label;
  final List<String> hits;
  LeakException(this.label, this.hits);

  @override
  String toString() => 'LeakException: privacy_tripwire count=${hits.length}';
}

/// 在 [needles] 中查找 [text] 的命中项（不做拦截，供产出后 warn）。
List<String> findLeakHits(String text, List<String> needles) {
  if (text.isEmpty || needles.isEmpty) return const [];
  final lower = text.toLowerCase();
  return needles.where(lower.contains).toList();
}

/// Holds enough of the live reply to catch a private needle split across chunks.
class QuarantineStreamGate {
  QuarantineStreamGate(Iterable<String> needles, {String initialText = ''})
      : _needles = {
          for (final needle in needles)
            if (needle.isNotEmpty) needle.toLowerCase(),
        }.toList() {
    for (final needle in _needles) {
      if (needle.length - 1 > _holdback) {
        _holdback = needle.length - 1;
      }
    }
    if (initialText.isNotEmpty) {
      _tripped = findLeakHits(initialText, _needles).isNotEmpty;
      if (!_tripped) _remember(initialText);
    }
  }

  final List<String> _needles;
  int _holdback = 0;
  String _tailLower = '';
  String _pending = '';
  bool _tripped = false;

  bool get tripped => _tripped;

  String push(String chunk) {
    if (_tripped || chunk.isEmpty) return '';
    if (_needles.isEmpty) return chunk;

    _pending = '$_pending$chunk';
    final lower = '$_tailLower${_pending.toLowerCase()}';
    if (_needles.any(lower.contains)) {
      _tripped = true;
      _pending = '';
      return '';
    }
    if (_pending.length <= _holdback) return '';

    var emitLen = _pending.length - _holdback;
    final last = _pending.codeUnitAt(emitLen - 1);
    if (last >= 0xD800 && last <= 0xDBFF) {
      // A one-unit needle has no holdback. Its next chunk may start with
      // the low surrogate, so keep the trailing high surrogate too.
      if (emitLen == _pending.length) {
        emitLen--;
      } else {
        final next = _pending.codeUnitAt(emitLen);
        if (next >= 0xDC00 && next <= 0xDFFF) emitLen--;
      }
    }
    if (emitLen == 0) return '';

    final emitted = _pending.substring(0, emitLen);
    _pending = _pending.substring(emitLen);
    _remember(emitted);
    return emitted;
  }

  String flush() {
    final tail = _pending;
    _pending = '';
    if (_tripped || tail.isEmpty) return '';
    _remember(tail);
    return tail;
  }

  void _remember(String text) {
    if (_holdback == 0) return;
    final lower = '$_tailLower${text.toLowerCase()}';
    _tailLower = lower.length <= _holdback
        ? lower
        : lower.substring(lower.length - _holdback);
  }
}

/// 发前断言：扫 [systemTexts]（system 侧构造产物拼接前的逐段原文），
/// 命中他人私密 needle 即抛 [LeakException]。
/// [ownTexts] 自家豁免（对齐 thespis-55批撞词豁免）：needle 若同时出现在本角色
/// 自己的私密文本里，视为自家内容合法持有（如两卡互引对方名），跳过该条——
/// 真泄漏仍有产出后 findLeakHits warn 防线兜底。不传时保持旧口径。
void assertNoLeak(
  List<String> systemTexts,
  List<String> needles, {
  String label = '',
  List<String> ownTexts = const [],
}) {
  if (needles.isEmpty || systemTexts.isEmpty) return;
  final own =
      ownTexts.where((t) => t.isNotEmpty).map((t) => t.toLowerCase()).toList();
  final hits = <String>[];
  for (final t in systemTexts) {
    if (t.isEmpty) continue;
    for (final hit in findLeakHits(t, needles)) {
      // 自家私密卡合法持有同前缀文本 → 撞词豁免（needle 与 ownTexts 比大小写折叠后比较）
      if (own.any((o) => o.contains(hit))) continue;
      hits.add(hit);
    }
  }
  if (hits.isNotEmpty) {
    developer.log('privacy_leak category=prompt_tripwire count=${hits.length}',
        name: 'muse.core.isolation', level: 1000); // SEVERE
    throw LeakException(label, hits);
  }
}

/// Positional identifiers carry no secret bytes or secret-derived hashes.
List<String> leakWarningIds(int count) =>
    List.generate(count, (index) => 'privacy_hit_${index + 1}');
