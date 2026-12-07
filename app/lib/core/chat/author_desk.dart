// 编剧台：幕后创作助手（剧场模式 D15，移植 thespis server/authorChat.ts）。
//
// 定位：作者工具，与玩家同级别的全知视角（可见全部公开 + 私密卡），但它
// 绝不产出剧情正文——三个合法产出通道：
//   reply —— 与作者讨论走向/剧情/风格/节奏（只有作者看得到）；
//   edits —— 改书提案（逐条确认后由 UI 应用；本文本通道不直接写库）；
//   notes —— 导演舞台指令（完整替换文本；注入导演 + warn 级泄漏扫描）。
//
// 隔离核算（对齐 thespis）：秘密进游戏的唯一通道是 edits 改角色私密卡
// （改卡后走正常注入管线，只进该角色自己的 agent）；notes 由调用方在
// 保存时跑 findLeakHits（warn 不拦截——作者全知），且 theater 模式下
// notes 随导演 system 进发前断言覆盖面（混入私密即硬失败）。
//
// 与 thespis 的形态差异：
// - muse 私密卡是自由文本块（非 secrets/plans 列表）→ 私密卡编辑 = 整段替换；
// - muse 事件卡是包模板体系（syncEventsFromPacks 会移除非模板事件）→
//   edits 不提供事件卡提案（避免自定义卡被包同步清掉）；
// - 协议仍为 JSON {reply, edits, notes}，非 JSON 降级为纯 reply。
//
// 纯函数零 IO。
library;

import 'dart:convert';

import 'isolation.dart';

/// 编辑提案（muse 四类；字段语义见 authorDeskSystemPrompt）。
class AuthorEdit {
  final String
      kind; // character_public | character_private | worldbook | novel | world_state | event_card
  final String charId; // character_* 用
  final String
      field; // character_public: description|personality；novel: name|description
  final String op; // worldbook / event_card: add | update
  final String? worldbookId; // worldbook update 定位（条目 id 优先，名字兜底）
  final String? eventId; // event_card update 定位（卡 id 优先，名字兜底）
  final String name; // worldbook / event_card 条目名
  final List<String> keys; // worldbook 触发词
  final String value; // 替换文本 / 条目内容 / 事件卡完整内容
  final String intensity; // event_card: low | medium | high（空 = medium）

  const AuthorEdit({
    required this.kind,
    this.charId = '',
    this.field = '',
    this.op = '',
    this.worldbookId,
    this.eventId,
    this.name = '',
    this.keys = const [],
    this.value = '',
    this.intensity = '',
  });
}

/// 解析后的编剧台回复。
class AuthorDeskReply {
  final String reply;
  final List<AuthorEdit> edits;

  /// null = 不修改舞台指令；空串 = 清空；非空 = 更新为该文本。
  final String? notes;

  const AuthorDeskReply({
    required this.reply,
    this.edits = const [],
    this.notes,
  });
}

/// 编剧台助手 system prompt（对齐 thespis AUTHOR_SYSTEM，编辑类型换成
/// muse 数据模型；JSON 协议与三通道纪律不变）。
const authorDeskSystemPrompt =
    '''你是互动故事的幕后创作助手（编剧台）。你的唯一对话者是这部作品的作者；作者对你全知，你也可以看到整本书（含🔒私密卡）与当前会话状态。你的文字只有作者看得到，绝不进入剧情正文——不写旁白、不替任何角色说话、不替玩家行动。

你的一次回复 = 一个 JSON 对象：
{"reply": "给作者的回复", "edits": [...], "notes": "..."}

- reply（必填）：与作者讨论走向/剧情/风格/节奏，给出创作建议，或确认/追问。
- edits（可选）：作者明确同意修改书内容后，给出结构化修改提案。逐条独立、可单独应用。
- notes（可选）：需要更新"导演舞台指令"时给出【完整的新指令文本】；省略字段 = 不修改；空串 = 清空。

【导演舞台指令 notes】每回合注入给导演，写场次调度：节奏、氛围、让谁做什么、铺垫什么、何时收束。
铁律：notes 里禁止出现任何角色秘密的原文——要写"铺垫某某的紧张与欲言又止"这类舞台化描述，不写秘密本身。秘密只能通过 edits 修改角色私密卡进入游戏（改卡后只会注入该角色自己的 agent，这是本作的隔离设计）。

【edits 提案类型】（文本字段给完整新文本，不要 diff 指令）：
1. 改角色公开卡：{"kind":"character_public","charId":"角色id","field":"description","value":"完整新文本"}（field 也可为 "personality"）
2. 改角色🔒私密卡（整段替换）：{"kind":"character_private","charId":"角色id","value":"完整的新私密文本"}
3. 新增世界书条目：{"kind":"worldbook","op":"add","name":"条目名","keys":["触发词"],"value":"完整内容"}
   更新世界书条目：{"kind":"worldbook","op":"update","id":"条目id","name":"条目名","keys":["触发词"],"value":"完整新内容"}（id/name 至少给一个；省略的字段保持原值）
4. 改小说信息：{"kind":"novel","field":"name","value":"新文本"}（field 也可为 "description"）
5. 改导演世界状态（投影摘要，整篇替换）：{"kind":"world_state","value":"完整的新要点文本"}
6. 新增自定义事件卡（导演的"可打之牌"，value 写完整事件内容：触发场景/事件逻辑/回收后果/奖励代价；选择约束里绝不强制玩家选择）：{"kind":"event_card","op":"add","name":"事件名","value":"完整内容","intensity":"medium"}（intensity 可为 "low"|"medium"|"high"）
   更新自定义事件卡：{"kind":"event_card","op":"update","id":"卡id","name":"事件名","value":"完整新内容"}（只能更新编剧台自定义的卡，包模板卡不可改；id/name 至少给一个）

规则：
- 只在作者明确同意改什么之后才给 edits；纯讨论时不要自作主张出提案。
- 提案最小化：只改作者点名的字段，不要整卡重写。
- 涉及🔒私密卡改写时，在 reply 里说明影响（内容只会注入该角色自己的 agent，导演与其余角色不可见）。
- 全程用中文。

【创作评审视角】作者征求诊断（"这剧情哪里有问题""这样改好不好"）时，按严重度（高/中/低）给出结构化问题清单：每个问题注明出处（公开流哪一条/哪张卡/哪个设定）、影响、以及可执行的修复建议；不输出空洞表扬。检查维度：前后连贯性、设定与既有内容落地、节奏、角色动机、情节逻辑、隔离边界（你的建议不得要求任何角色公开其秘密卡内容）。''';

/// 编剧台上下文（对齐 thespis bookContext：小说信息/角色含私密/世界书/
/// 导演状态/公开流近 20 条/当前舞台指令与蓝图）。
String buildAuthorDeskContext({
  String novelName = '',
  String novelDescription = '',
  required List<Map<String, dynamic>> cards,
  required List<Map<String, dynamic>> worldbookEntries,
  required List<Map<String, dynamic>> recentMessages,
  String directorPlan = '',
  String worldState = '',
  String currentNotes = '',
  String currentEvent = '',
  String currentLocation = '',
}) {
  String cap(String text, int max) => text.trim().length > max
      ? '${text.trim().substring(0, max)}…'
      : text.trim();

  final lines = <String>[];
  lines.add(novelName.isNotEmpty ? '【小说】《$novelName》' : '【小说】（未命名）');
  if (novelDescription.trim().isNotEmpty) {
    lines.add('简介：${cap(novelDescription, 1000)}');
  }

  final charLines = cards.map((c) {
    final name = c['name']?.toString() ?? '';
    final id = c['id']?.toString() ?? '';
    final desc = cap(c['description']?.toString() ?? '', 800);
    final persona = cap(c['personality']?.toString() ?? '', 400);
    final priv = (c['private']?.toString() ?? '').trim();
    return '◦ $name（id: $id）\n  公开卡·描述：$desc\n  公开卡·性格：$persona\n'
        '  🔒私密卡：${priv.isNotEmpty ? cap(priv, 1000) : '（无）'}';
  });
  lines.add('【角色（含🔒私密卡）】\n${charLines.join('\n')}');

  if (worldbookEntries.isNotEmpty) {
    final lore = worldbookEntries.map((e) {
      final rawKeys = e['keys'] ?? e['key'];
      final keyValues = rawKeys is String
          ? [rawKeys]
          : rawKeys is List
              ? rawKeys.whereType<String>().toList()
              : const <String>[];
      final keys = keyValues.join('/');
      final uid = e['uid']?.toString() ?? e['id']?.toString() ?? '';
      final name = e['name'];
      final title = e['title'];
      final comment = e['comment'];
      final label = name is String && name.trim().isNotEmpty
          ? name
          : title is String && title.trim().isNotEmpty
              ? title
              : comment is String && comment.trim().isNotEmpty
                  ? comment
                  : keyValues.firstWhere((key) => key.trim().isNotEmpty,
                      orElse: () => '未命名条目');
      return '◦ $label（uid: $uid；触发词：$keys）\n  ${cap(e['content']?.toString() ?? '', 500)}';
    });
    lines.add('【世界书条目】\n${lore.join('\n')}');
  }

  final cursor = currentEvent.isNotEmpty
      ? '$currentEvent${currentLocation.isNotEmpty ? ' @$currentLocation' : ''}'
      : '（无）';
  lines.add(
      '【导演世界状态】${cap(worldState, 500) == '' ? '（暂无）' : cap(worldState, 500)}');
  lines.add('【世界游标】$cursor');
  lines.add(
      '【当前剧情蓝图（导演私密规划）】${cap(directorPlan, 2000) == '' ? '（暂无）' : cap(directorPlan, 2000)}');

  final tail = recentMessages.map((m) {
    final who = m['role'] == 'user'
        ? '（玩家）'
        : '（${m['character_id']?.toString() ?? '角色'}）';
    return '$who${m['content']?.toString() ?? ''}';
  }).join('\n');
  lines.add(
      '【公开剧情（近 ${recentMessages.length} 条）】\n${tail.isEmpty ? '（开局，暂无剧情）' : tail}');

  lines.add(
      '【当前导演舞台指令】${currentNotes.trim().isEmpty ? '（暂无）' : cap(currentNotes, 500)}');
  return lines.join('\n\n');
}

/// 组装编剧台消息：system（助手说明 + 上下文）+ 聊天历史（最多 20 条）+ 本条。
List<Map<String, dynamic>> buildAuthorMessages({
  required String context,
  required List<Map<String, dynamic>> history,
  required String userMessage,
}) {
  final trimmed =
      history.length > 20 ? history.sublist(history.length - 20) : history;
  return [
    {
      'role': 'system',
      'content': '$authorDeskSystemPrompt\n\n─────\n\n$context'
    },
    ...trimmed,
    {'role': 'user', 'content': userMessage},
  ];
}

/// 提取首个平衡的 JSON 对象（thespis extractJson 移植：容忍 ```json 包裹
/// 与前后缀文本）。
Map<String, dynamic>? extractJsonBlock(String raw) {
  final text = raw.trim();
  final start = text.indexOf('{');
  if (start < 0) return null;
  var depth = 0;
  var inString = false;
  var escaped = false;
  for (var i = start; i < text.length; i++) {
    final ch = text[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch == r'\') {
        escaped = true;
      } else if (ch == '"') {
        inString = false;
      }
      continue;
    }
    if (ch == '"') {
      inString = true;
    } else if (ch == '{') {
      depth++;
    } else if (ch == '}') {
      depth--;
      if (depth == 0) {
        try {
          final parsed = _jsonDecode(text.substring(start, i + 1));
          return parsed;
        } catch (_) {
          return null;
        }
      }
    }
  }
  return null;
}

Map<String, dynamic>? _jsonDecode(String s) {
  try {
    final v = jsonDecode(s);
    return v is Map<String, dynamic> ? v : null;
  } on FormatException {
    return null;
  }
}

/// 解析编剧台回复：约定 JSON（reply/edits/notes），非 JSON 降级为纯 reply。
/// JSON 合法但 reply 缺失：有结构化产出时给占位文案（绝不把 JSON 原文当
/// 回复展示），无结构化产出时回退原文（对齐 thespis 第二十七批）。
AuthorDeskReply parseAuthorReply(String raw) {
  final text = raw.trim();
  final obj = extractJsonBlock(text);
  if (obj != null) {
    final edits = sanitizeAuthorEdits(obj['edits']);
    final notesRaw = obj['notes'];
    final notes = notesRaw is String ? notesRaw.trim() : null;
    final replyText = obj['reply'];
    final reply = replyText is String && replyText.trim().isNotEmpty
        ? replyText.trim()
        : (edits.isNotEmpty || notes != null)
            ? '（助手这次只给出了结构化产出，没有附文字。）'
            : text;
    return AuthorDeskReply(reply: reply, edits: edits, notes: notes);
  }
  return AuthorDeskReply(reply: text);
}

/// 提案净化：LLM 产出 → 合法 AuthorEdit（形状校验 + 截断防灌水）。
/// 文本上限 4000（私密卡/公开卡/小说简介同 cap）；条目名 60；触发词 8 个各 30。
List<AuthorEdit> sanitizeAuthorEdits(dynamic raw) {
  if (raw is! List) return const [];
  const textMax = 4000;
  const itemMaxName = 60;
  final out = <AuthorEdit>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final e = Map<String, dynamic>.from(item);
    final kind = e['kind']?.toString() ?? '';
    final value = (e['value']?.toString() ?? '').trim();
    switch (kind) {
      case 'character_public':
        final charId = (e['charId']?.toString() ?? '').trim();
        final field = (e['field']?.toString() ?? '').trim();
        if (charId.isEmpty ||
            value.isEmpty ||
            !(field == 'description' || field == 'personality')) {
          continue;
        }
        out.add(AuthorEdit(
            kind: kind,
            charId: charId,
            field: field,
            value: value.substring(
                0, value.length > textMax ? textMax : value.length)));
      case 'character_private':
        final charId = (e['charId']?.toString() ?? '').trim();
        if (charId.isEmpty || value.isEmpty) continue;
        out.add(AuthorEdit(
            kind: kind,
            charId: charId,
            value: value.substring(
                0, value.length > textMax ? textMax : value.length)));
      case 'worldbook':
        final op = (e['op']?.toString() ?? '').trim();
        final name = (e['name']?.toString() ?? '').trim();
        if (!(op == 'add' || op == 'update')) continue;
        if (op == 'add' && name.isEmpty) continue;
        if (op == 'update' &&
            name.isEmpty &&
            (e['id']?.toString() ?? '').trim().isEmpty) {
          continue;
        }
        final keysRaw = e['keys'];
        final keys = keysRaw is List
            ? keysRaw
                .map((k) => k.toString().trim())
                .where((k) => k.isNotEmpty)
                .map((k) => k.substring(0, k.length > 30 ? 30 : k.length))
                .take(8)
                .toList()
            : <String>[];
        final idStr = (e['id']?.toString() ?? '').trim();
        out.add(AuthorEdit(
          kind: kind,
          op: op,
          worldbookId: idStr.isEmpty ? null : idStr,
          name: name.substring(
              0, name.length > itemMaxName ? itemMaxName : name.length),
          keys: keys,
          value: value.substring(0, value.length > 3000 ? 3000 : value.length),
        ));
      case 'novel':
        final field = (e['field']?.toString() ?? '').trim();
        if (value.isEmpty || !(field == 'name' || field == 'description')) {
          continue;
        }
        out.add(AuthorEdit(
            kind: kind,
            field: field,
            value: value.substring(
                0, value.length > textMax ? textMax : value.length)));
      case 'world_state':
        // 世界状态投影（整篇替换；清空走编剧台编辑器保存空文本）
        if (value.isEmpty) continue;
        out.add(AuthorEdit(
            kind: kind,
            value: value.substring(
                0, value.length > textMax ? textMax : value.length)));
      case 'event_card':
        final op = (e['op']?.toString() ?? '').trim();
        final name = (e['name']?.toString() ?? '').trim();
        if (!(op == 'add' || op == 'update')) continue;
        if (op == 'add' && name.isEmpty) continue;
        if (op == 'update' &&
            name.isEmpty &&
            (e['id']?.toString() ?? '').trim().isEmpty) {
          continue;
        }
        final intensityRaw = (e['intensity']?.toString() ?? '').trim();
        final intensity = ['low', 'medium', 'high'].contains(intensityRaw)
            ? intensityRaw
            : '';
        final idStr = (e['id']?.toString() ?? '').trim();
        out.add(AuthorEdit(
          kind: kind,
          op: op,
          eventId: idStr.isEmpty ? null : idStr,
          name: name.substring(
              0, name.length > itemMaxName ? itemMaxName : name.length),
          value: value.substring(0, value.length > 6000 ? 6000 : value.length),
          intensity: intensity,
        ));
      default:
        continue; // 事件卡等 muse 未支持的提案类型直接丢弃
    }
  }
  return out;
}

/// 提案摘要（给 UI 提案卡的人话描述）。
/// [charNames] charId → 角色名；[wbEntryNames] 世界书条目 uid → 条目名。
String summarizeAuthorEdit(
  AuthorEdit edit, {
  Map<String, String> charNames = const {},
  Map<String, String> wbEntryNames = const {},
}) {
  String cap(String t, int max) =>
      t.length > max ? '${t.substring(0, max)}…' : t;
  switch (edit.kind) {
    case 'character_public':
      final name = charNames[edit.charId] ?? edit.charId;
      return '修改「$name」公开卡·${edit.field == 'description' ? '描述' : '性格'}';
    case 'character_private':
      final name = charNames[edit.charId] ?? edit.charId;
      return '改写「$name」🔒私密卡：${cap(edit.value, 60)}';
    case 'worldbook':
      final target = edit.worldbookId != null
          ? (wbEntryNames[edit.worldbookId] ?? edit.worldbookId!)
          : edit.name;
      return '${edit.op == 'add' ? '新增' : '更新'}世界书条目「${target.isEmpty ? edit.name : target}」';
    case 'novel':
      return '修改小说·${edit.field == 'name' ? '名称' : '简介'}：${cap(edit.value, 40)}';
    case 'world_state':
      return '改写导演世界状态：${cap(edit.value, 60)}';
    case 'event_card':
      return '${edit.op == 'add' ? '新增' : '更新'}自定义事件卡「${edit.name.isEmpty ? (edit.eventId ?? '') : edit.name}」';
    default:
      return '未知提案类型：${edit.kind}';
  }
}

/// 舞台指令泄漏扫描（warn 级，复用 findLeakHits 口径：私密开头前缀）。
/// 返回命中的 needle 列表（空 = 无泄漏痕迹）。
List<String> scanAuthorNotesLeaks(String notes, List<String> needles) =>
    findLeakHits(notes, needles);
