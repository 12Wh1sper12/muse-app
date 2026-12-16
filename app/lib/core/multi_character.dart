// 多角色卡（一张卡里有多个角色）的初筛与标记。
//
// 导入时只按规则判断，不调用 AI，也不改卡的正文。判断结果只是建议：用户在
// 导入预览或角色详情里确认后，结论写进卡 JSON 的 `extensions.muse`：
//
//   extensions.muse.multi_character  bool，用户确认的结论
//   extensions.muse.seat             'host' | 'member'；普通卡为 null
//
// 其它软件会忽略这个字段；复制进作品、备份时随卡一起带走。
// 拆分多角色卡由导演在副本里做（阶段 6），不在这里。
library;

/// 多角色卡在副本里的默认席位。
enum CardSeat {
  /// 主持：一个 Agent 扮演卡里的世界和全部角色。
  host,

  /// 普通角色：和其它成员一样，只扮演卡名这一位。
  member;

  static CardSeat? parse(Object? value) => switch (value) {
        'host' => CardSeat.host,
        'member' => CardSeat.member,
        _ => null,
      };
}

/// 存在卡里的多角色结论。
class MultiCharacterMark {
  final bool multiCharacter;

  /// 多角色卡的席位；普通卡恒为 null。
  final CardSeat? seat;

  const MultiCharacterMark.multi({this.seat = CardSeat.host})
      : multiCharacter = true;
  const MultiCharacterMark.single()
      : multiCharacter = false,
        seat = null;

  @override
  bool operator ==(Object other) =>
      other is MultiCharacterMark &&
      other.multiCharacter == multiCharacter &&
      other.seat == seat;

  @override
  int get hashCode => Object.hash(multiCharacter, seat);

  @override
  String toString() =>
      multiCharacter ? 'MultiCharacterMark.multi(${seat?.name})' : 'single';
}

const _museExtension = 'muse';
const _multiKey = 'multi_character';
const _seatKey = 'seat';

/// 卡里存的结论；没有写过时为 null。值不是布尔时也按没写过处理。
MultiCharacterMark? readMultiCharacterMark(Map<String, dynamic> card) {
  final extensions = card['extensions'];
  if (extensions is! Map) return null;
  final muse = extensions[_museExtension];
  if (muse is! Map) return null;
  final multi = muse[_multiKey];
  if (multi is! bool) return null;
  if (!multi) return const MultiCharacterMark.single();
  return MultiCharacterMark.multi(
      seat: CardSeat.parse(muse[_seatKey]) ?? CardSeat.host);
}

/// `extensions.muse` 的补丁，交给 `patchCard` / `updateCard` 合并；
/// `extensions` 和 `muse` 里的其它键保持不变。
Map<String, dynamic> multiCharacterMarkPatch(MultiCharacterMark mark) => {
      'extensions': {
        _museExtension: {
          _multiKey: mark.multiCharacter,
          _seatKey: mark.seat?.name,
        },
      },
    };

/// 返回写好结论的新卡；原卡不变。和 [multiCharacterMarkPatch] 写法一致。
Map<String, dynamic> withMultiCharacterMark(
    Map<String, dynamic> card, MultiCharacterMark mark) {
  final out = Map<String, dynamic>.from(card);
  final extensions = out['extensions'] is Map
      ? Map<String, dynamic>.from(out['extensions'] as Map)
      : <String, dynamic>{};
  final muse = extensions[_museExtension] is Map
      ? Map<String, dynamic>.from(extensions[_museExtension] as Map)
      : <String, dynamic>{};
  muse[_multiKey] = mark.multiCharacter;
  muse[_seatKey] = mark.seat?.name;
  extensions[_museExtension] = muse;
  out['extensions'] = extensions;
  return out;
}

/// 初筛依据的种类，界面据此写说明。
enum MultiCharacterEvidenceKind {
  /// 标签，比如 multi-npc、群像、模拟器。
  tag,

  /// 提示或设定里写明扮演多个角色或担任旁白，比如 "voice every NPC"、"世界执行者"。
  prompt,

  /// 正文列出了多个有名字的角色。
  cast,
}

class MultiCharacterEvidence {
  final MultiCharacterEvidenceKind kind;

  /// 命中的标签、原文片段，或列出的角色名（用顿号连接）。
  final String detail;

  const MultiCharacterEvidence(this.kind, this.detail);

  @override
  bool operator ==(Object other) =>
      other is MultiCharacterEvidence &&
      other.kind == kind &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(kind, detail);

  @override
  String toString() => '${kind.name}: $detail';
}

class MultiCharacterDetection {
  final List<MultiCharacterEvidence> evidence;

  /// 作者在标签里写明了单人卡（single-character、单人等）。
  final String? singleTag;

  const MultiCharacterDetection({required this.evidence, this.singleTag});

  /// 规则认为是多角色卡。作者标了单人时不建议。
  bool get likely => evidence.isNotEmpty && singleTag == null;
}

const _multiTags = {
  'multi-npc',
  'multi-npcs',
  'multiple-npcs',
  'multi-character',
  'multi-characters',
  'multiple-characters',
  'multichar',
  'ensemble',
  'ensemble-cast',
  'world-card',
  'worldcard',
  'scenario',
  'rpg',
  'simulator',
  'narrator',
  '多角色',
  '群像',
  '模拟器',
  '世界卡',
  '旁白',
};

const _singleTags = {
  'single-character',
  'single-char',
  'single',
  'solo-character',
  '单人',
  '单角色',
  '单人卡',
};

final _promptPatterns = <RegExp>[
  RegExp(
      r'\b(?:voice|voices|voicing|play|plays|playing|portray|portrays|control|controls|run|runs)\s+'
      r'(?:every|all|each|all\s+the|all\s+of\s+the|the\s+other|multiple|several)\s+'
      r'(?:npcs?|characters?|souls?|people|residents)\b',
      caseSensitive: false),
  RegExp(r'\b(?:every|all)\s+npcs?\b', caseSensitive: false),
  RegExp(
      r'\b(?:you\s+are|act\s+as|acting\s+as|serve\s+as)\s+(?:the|a)\s+narrator\b',
      caseSensitive: false),
  RegExp(r'\bthe\s+narrator\s+of\b', caseSensitive: false),
  RegExp(
      r'\{\{char\}\}\s+is\s+(?:not\s+a\s+(?:single\s+)?character|the\s+narrator|a\s+narrator)',
      caseSensitive: false),
  RegExp(r'世界执行者'),
  RegExp(r'扮演[^。！？\n]{0,20}(?:所有|全部|每一?个|各个|多个|众多)[^。！？\n]{0,10}'
      r'(?:NPC|npc|角色|人物|居民|摊主|成员)'),
  RegExp(r'(?:所有|全部|每一?个)\s*(?:NPC|npc)'),
  RegExp(r'你(?:是|就是|作为|担任)[^。！？\n]{0,12}(?:旁白|叙述者|叙事者|说书人|主持人|GM|DM)'),
];

/// Field labels that bullet lists use for one character's profile.
const _profileLabels = {
  'name',
  'age',
  'gender',
  'sex',
  'species',
  'race',
  'height',
  'weight',
  'appearance',
  'personality',
  'likes',
  'dislikes',
  'hobbies',
  'background',
  'occupation',
  'job',
  'identity',
  'role',
  'body',
  'hair',
  'eyes',
  'clothing',
  'outfit',
  'voice',
  'speech',
  'traits',
  'skills',
  'abilities',
  'goal',
  'goals',
  'fears',
  'quirks',
  'relationships',
  'relationship',
  'setting',
  'scenario',
  'style',
  'tone',
  'rules',
  'note',
  'notes',
  'example',
  'examples',
  'location',
  'premise',
  'world',
  'history',
  'description',
  'summary',
  'mind',
  'loves',
  'hates',
  'habits',
  'nickname',
  'alias',
  'birthday',
  'family',
  '名字',
  '姓名',
  '年龄',
  '性别',
  '身份',
  '外貌',
  '外表',
  '性格',
  '喜好',
  '喜欢',
  '讨厌',
  '爱好',
  '背景',
  '职业',
  '身高',
  '体重',
  '发型',
  '衣着',
  '穿着',
  '穿衣',
  '穿衣习惯',
  '音色',
  '声音',
  '口癖',
  '说话方式',
  '语言风格',
  '能力',
  '技能',
  '目标',
  '弱点',
  '关系',
  '人际关系',
  '设定',
  '场景',
  '规则',
  '备注',
  '注意',
  '示例',
  '地点',
  '世界观',
  '经历',
  '过去',
  '简介',
  '习惯',
  '生日',
  '家庭',
  '昵称',
  '称呼',
  '布局',
  '货币',
  '核心规则',
  '玩法',
};

final _nameLine = RegExp(
    r'^\s*(?:[-*•]\s*)?(?:\*\*)?(?:name|名字|姓名|角色名)(?:\*\*)?\s*[:：]\s*(.+?)\s*$',
    caseSensitive: false,
    multiLine: true);
final _wppCharacter =
    RegExp(r'character\s*\(\s*"([^"]{1,40})"\s*\)', caseSensitive: false);
final _bracketCharacter = RegExp(
    r'\[\s*(?:character|char|角色)\s*\d*\s*[:：]\s*([^\]\n]{1,40})\]',
    caseSensitive: false);
final _circledCast =
    RegExp(r'[①②③④⑤⑥⑦⑧⑨⑩]\s*([^\s—：:，,、（(；;。]{1,12})\s*(?:——|—|：|:)');
final _bulletCast = RegExp(
    r'^\s*[-*•]\s*(?:\*\*)?([^\s:：*（(]{1,12})(?:\*\*)?\s*(?:[（(][^）)\n]{0,20}[）)])?\s*[:：]',
    multiLine: true);

String _normalizeTag(Object? tag) =>
    tag.toString().trim().toLowerCase().replaceAll(RegExp(r'[\s_]+'), '-');

String _snippet(String text, Match match) {
  const pad = 12;
  final start = (match.start - pad).clamp(0, text.length);
  final end = (match.end + pad).clamp(0, text.length);
  final body =
      text.substring(start, end).replaceAll(RegExp(r'\s+'), ' ').trim();
  return '${start > 0 ? '…' : ''}$body${end < text.length ? '…' : ''}';
}

String _text(Map<String, dynamic> card, String key) {
  final value = card[key];
  return value is String ? value : '';
}

/// 按规则初筛多角色卡；不调用 AI，不改卡。传入规范化后的卡（`normalizeCard`）。
MultiCharacterDetection detectMultiCharacter(Map<String, dynamic> card) {
  final evidence = <MultiCharacterEvidence>[];
  String? singleTag;

  final tags = card['tags'] is List ? card['tags'] as List : const [];
  for (final tag in tags) {
    final normalized = _normalizeTag(tag);
    if (_singleTags.contains(normalized)) {
      singleTag ??= tag.toString().trim();
    } else if (_multiTags.contains(normalized)) {
      evidence.add(MultiCharacterEvidence(
          MultiCharacterEvidenceKind.tag, tag.toString().trim()));
    }
  }

  // Prompt phrases: the first hit per field is enough to explain the result.
  for (final key in const [
    'system_prompt',
    'scenario',
    'description',
    'personality',
  ]) {
    final text = _text(card, key);
    if (text.isEmpty) continue;
    for (final pattern in _promptPatterns) {
      final match = pattern.firstMatch(text);
      if (match != null) {
        evidence.add(MultiCharacterEvidence(
            MultiCharacterEvidenceKind.prompt, _snippet(text, match)));
        break;
      }
    }
  }

  final body = [
    for (final key in const [
      'description',
      'personality',
      'scenario',
      'system_prompt'
    ])
      _text(card, key),
  ].join('\n');
  final cast = _castNames(body);
  if (cast.isNotEmpty) {
    evidence.add(MultiCharacterEvidence(
        MultiCharacterEvidenceKind.cast, cast.join('、')));
  }
  return MultiCharacterDetection(evidence: evidence, singleTag: singleTag);
}

/// Named characters listed in the body, or empty when fewer than the
/// threshold of the strongest list style.
List<String> _castNames(String body) {
  List<String> distinct(Iterable<String> names) {
    final seen = <String>{};
    final out = <String>[];
    for (final raw in names) {
      final name = raw.trim();
      if (name.isEmpty || !seen.add(name.toLowerCase())) continue;
      out.add(name);
    }
    return out;
  }

  for (final (pattern, minimum) in [
    (_wppCharacter, 2),
    (_bracketCharacter, 2),
    (_nameLine, 2),
  ]) {
    final names = distinct(pattern.allMatches(body).map((m) => m[1]!));
    if (names.length >= minimum) return names;
  }
  final circled = distinct(_circledCast
      .allMatches(body)
      .map((m) => m[1]!)
      .where((name) => !_profileLabels.contains(name.toLowerCase())));
  if (circled.length >= 3) return circled;
  final bullets = distinct(_bulletCast
      .allMatches(body)
      .map((m) => m[1]!)
      .where((name) => !_profileLabels.contains(name.toLowerCase())));
  if (bullets.length >= 3) return bullets;
  return const [];
}

// ── 副本里的主持席位（阶段 5） ────────────────────────────────────────────
//
// 一个副本最多一个主持（副本页保证）。群聊里主持负责旁白、环境和卡里写到的
// 其他人物；其余成员各由一个 Agent 扮演，主持不替他们说话。没人被点名时，
// 主持是默认发言人；导演安排配角出声或环境变化时，也交给主持。

/// 这张卡在副本里坐主持席位。
bool isHostCard(Map<String, dynamic>? card) {
  if (card == null) return false;
  final mark = readMultiCharacterMark(card);
  return mark != null && mark.multiCharacter && mark.seat == CardSeat.host;
}

/// 群聊里坐主持席位的成员；单人对话或没有主持时为 null。多于一个时取
/// 成员顺序里的第一个。
String? hostMemberId(
    List<String> memberIds, Map<String, Map<String, dynamic>> cards) {
  if (memberIds.length < 2) return null;
  for (final id in memberIds) {
    if (isHostCard(cards[id])) return id;
  }
  return null;
}

/// 主持自己的提示：哪些角色由别的 Agent 扮演。[otherNames] 为空时不写。
String hostSeatPrompt(List<String> otherNames) {
  if (otherNames.isEmpty) return '';
  return '[主持席位]\n'
      '你是这场戏的主持：负责旁白、环境，以及设定里写到、但不在下面名单里的其他人物。\n'
      '以下角色由其他 Agent 扮演，不要替他们说话、行动或描写他们的内心：'
      '${otherNames.join('、')}。\n'
      '需要他们出场时，只写到他们出现或被问到为止，把回应留给他们。'
      '也不要替{{user}}说话或做决定。';
}

/// 导演回合上下文里的出场与席位说明。没有主持时为空。
String directorCastBlock(
    {required String hostName, required List<String> otherNames}) {
  final buf = StringBuffer()
    ..writeln('### 出场与席位')
    ..writeln('主持：$hostName。负责旁白、环境和卡里的其他人物（NPC）；'
        '需要配角出声或环境变化时，安排给主持。');
  if (otherNames.isNotEmpty) {
    buf.writeln('其他角色各由一个 Agent 扮演：${otherNames.join('、')}。'
        '他们的言行由他们自己决定，主持不代演。');
  }
  return buf.toString();
}

/// [directorCastBlock] for a session: empty without a host. [names] maps
/// member ids to display names.
String directorCastBlockFor(List<String> memberIds,
    Map<String, Map<String, dynamic>> cards, Map<String, String> names) {
  final host = hostMemberId(memberIds, cards);
  if (host == null) return '';
  return directorCastBlock(hostName: names[host] ?? host, otherNames: [
    for (final id in memberIds)
      if (id != host) names[id] ?? id,
  ]);
}
