// 提示构建引擎：三元组分段 + Registry + 模板 + Author's Note + token 裁剪
// （翻译自 Python app/prompt.py）。
//
// - PromptSegment：identifier/content/role/position/depth/order
// - position: relative（进 system 块按 order 排序）/ in_chat（插入历史 depth N 处）
// - PromptRegistry：各子系统注册输出，组装时统一收集
// - Story String：Jinja2 风格条件块渲染角色描述
// - Author's Note：每 N 条用户消息注入，可配深度/角色
library;

import 'llm/llm.dart' show chatAnchoredKey;
import 'tokens.dart';
import 'chat/context_truncate.dart';
import 'macro.dart';
import 'persona.dart';
import 'agent/projection.dart';

/// Phase 1 prompt construction mode. Legacy remains the production default;
/// projected is an explicit comparison path and changes no persisted data.
enum PromptProjectionMode { legacy, projected }

/// Prompt history item kept with its speaker identity until the final model
/// message mapping.
class AgentPromptMessage {
  final String role;
  final String content;
  final String? characterId;
  final String? displayName;

  const AgentPromptMessage({
    required this.role,
    required this.content,
    this.characterId,
    this.displayName,
  });

  Map<String, dynamic> toModelMessage() => {
        'role': role,
        'content': content,
      };
}

/// Builds an identity-aware public history view for one character.
class AgentPromptBuilder {
  static List<AgentPromptMessage> projectHistory(
    Iterable<Map<String, dynamic>> history, {
    required String ownerCharacterId,
    Map<String, String> displayNames = const {},
    AgentProjection? projection,
  }) {
    if (projection != null) {
      projection.requireWellFormed();
      if (projection.role != AgentProjectionRole.writer ||
          projection.ownerCharacterId != ownerCharacterId ||
          !projection.permitsCard(ownerCharacterId)) {
        throw const CapabilityScopeViolation(
            'writer projection does not match the prompt owner');
      }
    }
    return history.map((raw) {
      final role = raw['role']?.toString() ?? 'user';
      final content = raw['content']?.toString() ?? '';
      final id =
          raw['character_id']?.toString() ?? raw['characterId']?.toString();
      if (role == 'user' || id == null || id.isEmpty || role != 'assistant') {
        return AgentPromptMessage(
            role: role, content: content, characterId: id);
      }
      if (id == ownerCharacterId) {
        return AgentPromptMessage(
            role: 'assistant',
            content: content,
            characterId: id,
            displayName: displayNames[id]);
      }
      final name = (displayNames[id] ?? '').trim();
      final publicName = name.isEmpty ? '离开的角色' : name;
      return AgentPromptMessage(
        role: 'user',
        content: '[公开剧情事件｜发言人：$publicName]\n$content',
        characterId: id,
        displayName: publicName,
      );
    }).toList(growable: false);
  }

  static List<Map<String, dynamic>> toModelHistory(
          Iterable<AgentPromptMessage> messages) =>
      messages
          .map((message) => message.toModelMessage())
          .toList(growable: false);

  /// Convenience entry point for pure tests and non-legacy callers.
  static List<Map<String, dynamic>> build({
    required Map<String, dynamic> card,
    required List<Map<String, dynamic>> worldbookEntries,
    required List<Map<String, dynamic>> history,
    required String ownerCharacterId,
    Map<String, String> displayNames = const {},
    AgentProjection? projection,
    String loreLabel = '[World Info]',
    String memory = '',
    String memoryLabel = '[Memory]',
    String memories = '',
    String memoriesLabel = '[Long-term Memory]',
    int? maxContextTokens,
    int maxResponseTokens = 800,
    PromptRegistry? registry,
    AuthorsNote? authorsNote,
    List<AuthorsNote>? authorsNotes,
    String persona = '',
    PlayerPersona player = const PlayerPersona(),
    ContextTruncate? truncate,
  }) {
    final projected = projectHistory(history,
        ownerCharacterId: ownerCharacterId,
        displayNames: displayNames,
        projection: projection);
    return buildMessages(
      card,
      worldbookEntries,
      toModelHistory(projected),
      loreLabel: loreLabel,
      memory: memory,
      memoryLabel: memoryLabel,
      memories: memories,
      memoriesLabel: memoriesLabel,
      maxContextTokens: maxContextTokens,
      maxResponseTokens: maxResponseTokens,
      registry: registry,
      authorsNote: authorsNote,
      authorsNotes: authorsNotes,
      persona: persona,
      player: player,
      truncate: truncate,
    );
  }
}

// ─── 三元组 ───────────────────────────────────────────────────────────────────

class PromptSegment {
  final String identifier;
  final String content;
  final String role; // system / user / assistant
  final String position; // relative / in_chat
  final int depth; // in_chat 时从末尾数第 N 条处插入
  final int order; // relative 时排序权重（高 = 更靠后）
  final bool enabled;

  const PromptSegment({
    required this.identifier,
    required this.content,
    this.role = 'system',
    this.position = 'relative',
    this.depth = 0,
    this.order = 100,
    this.enabled = true,
  });
}

// ─── Extension Prompt Registry ────────────────────────────────────────────────

class PromptRegistry {
  final Map<String, PromptSegment> _entries = {};

  void set(
    String key,
    String content, {
    String role = 'system',
    String position = 'relative',
    int depth = 0,
    int order = 100,
  }) {
    _entries[key] = PromptSegment(
      identifier: key,
      content: content,
      role: role,
      position: position,
      depth: depth,
      order: order,
    );
  }

  void remove(String key) => _entries.remove(key);

  void clear() => _entries.clear();

  List<PromptSegment> collectRelative() {
    final segs = _entries.values
        .where((s) => s.enabled && s.position == 'relative' && s.content.isNotEmpty)
        .toList();
    segs.sort((a, b) => a.order.compareTo(b.order));
    return segs;
  }

  List<PromptSegment> collectInChat() {
    final segs = _entries.values
        .where((s) => s.enabled && s.position == 'in_chat' && s.content.isNotEmpty)
        .toList();
    segs.sort((a, b) {
      final byDepth = b.depth.compareTo(a.depth); // -depth
      return byDepth != 0 ? byDepth : a.order.compareTo(b.order);
    });
    return segs;
  }
}

// ─── Story String 模板渲染 ────────────────────────────────────────────────────

/// The card's own system prompt comes first, then its description,
/// personality and scenario. As in SillyTavern, a card system prompt takes
/// the place of a main prompt; it does not replace the character's
/// definition.
String renderStoryString(Map<String, dynamic> card,
    {String persona = '', String charName = ''}) {
  final parts = <String>[];
  final sp = card['system_prompt'];
  if (sp != null && (sp as String).isNotEmpty) {
    parts.add(sp);
  }
  final description = card['description'];
  if (description != null && (description as String).isNotEmpty) {
    parts.add(description);
  }
  final personality = card['personality'];
  if (personality != null && (personality as String).isNotEmpty) {
    final name = charName.isNotEmpty ? charName : (card['name'] ?? 'Character');
    parts.add("$name's personality: $personality");
  }
  final scenario = card['scenario'];
  if (scenario != null && (scenario as String).isNotEmpty) {
    parts.add('Scenario: $scenario');
  }
  // 🔒 私密卡（剧场模式 A1）：仅进本角色的 system 侧（稳定前缀，吃 prompt 缓存）；
  // 其他角色的私密由隔离断言兜底（chat/isolation.dart）。缺省键不产生。
  final privateText = card['private'];
  if (privateText is String && privateText.trim().isNotEmpty) {
    final name = charName.isNotEmpty ? charName : (card['name'] ?? 'Character');
    parts.add('[Private Card · 仅 $name 本人可见]\n'
        '以下内容只有你自己知道：其他角色、旁白与用户都不知道。绝不在言行中直接复述或承认；'
        '让秘密只通过行为破绽逐步流露。\n$privateText');
  }
  if (persona.isNotEmpty) {
    parts.add(persona);
  }
  return parts.join('\n\n');
}

// ─── 宏、示例对话与卡片附加提示 ──────────────────────────────────────────────

/// The name {{char}} stands for: a V3 card's `nickname` when it has one,
/// as in SillyTavern, else its name. Lists and labels keep the name.
String macroCharName(Map<String, dynamic> card) {
  final nickname = card['nickname'];
  if (nickname is String && nickname.trim().isNotEmpty) return nickname.trim();
  return card['name']?.toString() ?? '';
}

/// What the macros stand for in a prompt built for [card]'s character:
/// {{char}} is that character, {{user}} the player, and the last-message
/// macros read [history] as this character's prompt sees it.
///
/// [variables]: the story line's variables for `{{getvar}}` / `{{setvar}}`.
MacroContext promptMacroContext(
  Map<String, dynamic> card,
  PlayerPersona player, [
  Iterable<Map<String, Object?>> history = const [],
  MacroVariables? variables,
]) {
  String text(String key) => card[key]?.toString() ?? '';
  String last(bool Function(Object? role) wanted) {
    for (final m in history.toList().reversed) {
      if (wanted(m['role'])) return m['content']?.toString() ?? '';
    }
    return '';
  }

  return MacroContext(
    char: macroCharName(card),
    user: player.promptName,
    persona: player.description.trim(),
    description: text('description'),
    personality: text('personality'),
    scenario: text('scenario'),
    mesExamples: text('mes_example'),
    lastMessage: last((_) => true),
    lastUserMessage: last((role) => role == 'user'),
    lastCharMessage: last((role) => role == 'assistant'),
    variables: variables,
  );
}

final _exampleStart =
    RegExp(r'^[ \t]*<START>[ \t]*$', caseSensitive: false, multiLine: true);

/// SillyTavern example dialogue: blocks separated by `<START>` lines.
/// Returns the non-empty blocks joined by a blank line, without the markers.
String formatExampleDialogue(String raw) => raw
    .split(_exampleStart)
    .map((block) => block.trim())
    .where((block) => block.isNotEmpty)
    .join('\n\n');

/// A card's Character's Note (`extensions.depth_prompt`): text inserted into
/// the chat at a depth, with a role. Null when the card has none.
PromptSegment? characterNoteSegment(Map<String, dynamic> card) {
  final extensions = card['extensions'];
  if (extensions is! Map) return null;
  final note = extensions['depth_prompt'];
  if (note is! Map) return null;
  final prompt = note['prompt'];
  if (prompt is! String || prompt.trim().isEmpty) return null;
  final depth = note['depth'];
  final role = note['role'];
  return PromptSegment(
    identifier: 'character_note',
    content: prompt,
    role: const {'system', 'user', 'assistant'}.contains(role)
        ? role as String
        : 'system',
    position: 'in_chat',
    depth: depth is num && depth >= 0 ? depth.toInt() : 4,
    order: 190,
  );
}

bool _anchoredSegment(String identifier) =>
    identifier == 'character_note' ||
    identifier == globalInstructionSegmentId ||
    identifier.startsWith('authors_note_') ||
    identifier.startsWith('worldbook_in_chat_');

/// 全局附加指令在 in_chat 片段里的标识。
const globalInstructionSegmentId = 'global_instruction';

// ─── Author's Note ────────────────────────────────────────────────────────────

class AuthorsNote {
  final String content;
  final int interval; // 每 N 条用户消息注入
  final int depth; // 插入深度（从末尾数）
  final String role;
  final bool enabled;

  const AuthorsNote({
    this.content = '',
    this.interval = 4,
    this.depth = 2,
    this.role = 'system',
    this.enabled = true,
  });

  bool shouldInject(int userMessageCount) {
    if (!enabled || content.isEmpty) return false;
    if (interval <= 0) return false;
    return userMessageCount > 0 && userMessageCount % interval == 0;
  }
}

// ─── 主组装 ───────────────────────────────────────────────────────────────────

/// 组装完整 LLM messages[]。
///
/// 流程：
/// 1. 渲染 story string（角色描述）
/// 2. 收集 registry relative 片段 → 合并为 system 块
/// 3. 附加 memory / worldbook / vector memories
/// 4. 裁剪历史（token 预算）
/// 5. 插入 in_chat 片段（Author's Note、全局附加指令、角色注释、世界书）到历史指定深度
/// 6. 追加卡片的后置指令
///
/// 卡片、世界书、作者注里的宏按 [player] 与本角色展开；[variables] 给变量宏
/// 读写（写入记下来，回合提交时落库）。
List<Map<String, dynamic>> buildMessages(
  Map<String, dynamic> card,
  List<Map<String, dynamic>> worldbookEntries,
  List<Map<String, dynamic>> history, {
  String loreLabel = '[World Info]',
  String memory = '',
  String memoryLabel = '[Memory]',
  String memories = '',
  String memoriesLabel = '[Long-term Memory]',
  int? maxContextTokens,
  int maxResponseTokens = 800,
  PromptRegistry? registry,
  AuthorsNote? authorsNote,
  List<AuthorsNote>? authorsNotes,
  String persona = '',
  PlayerPersona player = const PlayerPersona(),
  GlobalInstruction instruction = const GlobalInstruction(),
  MacroVariables? variables,
  ContextTruncate? truncate,
}) {
  maxContextTokens ??= 8192; // settings.chat.max_context_tokens

  // 1) Story string（M2-B7 S4：角色 prompt 宏先展开，防宏残留进 LLM）
  // {{char}} / {{user}} 等按本角色与玩家设定展开。
  final macros = promptMacroContext(card, player, history, variables);
  String expand(String text) => expandMacros(text, context: macros);
  final charName = (card['name'] ?? '') as String;
  final story =
      expand(renderStoryString(card, persona: persona, charName: charName));

  // 2) Registry relative 片段
  final relativeParts = <String>[];
  if (story.isNotEmpty) relativeParts.add(story);
  // 玩家设定（酒馆的 persona 描述），紧跟角色设定
  final playerText = expand(player.description.trim());
  if (playerText.isNotEmpty) {
    relativeParts.add('[User Persona · ${player.promptName}]\n$playerText');
  }
  // mes_example：角色卡对话样例（few-shot），作为 system 的独立段落
  final mesExample =
      formatExampleDialogue(card['mes_example']?.toString() ?? '');
  if (mesExample.isNotEmpty) {
    relativeParts.add('[Conversation Example]\n${expand(mesExample)}');
  }
  final reg = registry;
  if (reg != null) {
    for (final seg in reg.collectRelative()) {
      relativeParts.add(seg.content);
    }
  }

  // 3) 附加 memory / worldbook / vector（worldbook 按注入位置分组）
  final beforeCharEntries = worldbookEntries
      .where((e) => (e['position'] ?? 'after_char') == 'before_char')
      .toList();
  final inChatEntries = worldbookEntries
      .where((e) => (e['position'] ?? 'after_char') == 'in_chat')
      .toList();
  final afterCharEntries = worldbookEntries
      .where((e) => (e['position'] ?? 'after_char') == 'after_char')
      .toList();

  String joinEntries(List<Map<String, dynamic>> entries) => entries
      .map((e) => expand(e['content']?.toString() ?? ''))
      .where((c) => c.isNotEmpty)
      .join('\n\n');

  final beforeLore = joinEntries(beforeCharEntries);
  final lore = joinEntries(afterCharEntries);
  final beforeParts = <String>[];
  if (reg == null) {
    // registry 已通过 'worldbook'（order80，formatLore 全部匹配条目）注入世界书，
    // 以及 'summary_memory'/'vector_memories'/'global_memories' 注入各项记忆；
    // 因此这里只在【无 registry 的兜底路径】直接拼接，避免 after_char 世界书
    // 与 memory 在 system 块重复出现。in_chat 条目仍走下方第 5 步插入历史。
    if (beforeLore.isNotEmpty) beforeParts.add('$loreLabel\n$beforeLore');
    if (memory.isNotEmpty) relativeParts.add('$memoryLabel\n$memory');
    if (lore.isNotEmpty) relativeParts.add('$loreLabel\n$lore');
    if (memories.isNotEmpty) relativeParts.add('$memoriesLabel\n$memories');
  }

  final systemContent = [...beforeParts, ...relativeParts]
      .where((p) => p.isNotEmpty)
      .join('\n\n');
  final systemMessages = <Map<String, dynamic>>[];
  if (systemContent.isNotEmpty) {
    systemMessages.add({'role': 'system', 'content': systemContent});
  }

  // 4) 裁剪历史（传入 truncate 用滞回截断，否则普通精确裁剪）
  final List<Map<String, dynamic>> trimmed;
  if (truncate != null) {
    trimmed = truncate.truncate(systemMessages, history);
  } else {
    trimmed = trimHistory(
      systemMessages,
      history,
      maxContextTokens: maxContextTokens,
      maxResponseTokens: maxResponseTokens,
    );
  }
  final chatMessages =
      trimmed.map((m) => {'role': m['role'], 'content': m['content']}).toList();

  // 5) 插入 in_chat 片段
  final inChatSegments = <PromptSegment>[];
  if (reg != null) {
    inChatSegments.addAll(reg.collectInChat());
  }

  // 世界书 in_chat 位置条目（按 depth 插进对话历史）
  for (var i = 0; i < inChatEntries.length; i++) {
    final e = inChatEntries[i];
    inChatSegments.add(PromptSegment(
      identifier: 'worldbook_in_chat_$i',
      content: expand(e['content']?.toString() ?? ''),
      role: 'system',
      position: 'in_chat',
      depth: (e['depth'] as num?)?.toInt() ?? 0,
      order: 180,
    ));
  }

  // Author's Note（角色级 + 会话级导演指令等多条）
  final notes = <AuthorsNote>[];
  if (authorsNote != null) notes.add(authorsNote);
  if (authorsNotes != null) notes.addAll(authorsNotes);
  if (notes.isNotEmpty) {
    final userCount = history.where((m) => m['role'] == 'user').length;
    for (var i = 0; i < notes.length; i++) {
      if (notes[i].shouldInject(userCount)) {
        inChatSegments.add(PromptSegment(
          identifier: 'authors_note_$i',
          content: expand(notes[i].content),
          role: notes[i].role,
          position: 'in_chat',
          depth: notes[i].depth,
          order: 200,
        ));
      }
    }
  }

  // 全局附加指令：每一轮都按深度插入，和作者注一样贴着最近的对话。
  if (!instruction.isEmpty) {
    final content = expand(instruction.content.trim());
    if (content.trim().isNotEmpty) {
      inChatSegments.add(PromptSegment(
        identifier: globalInstructionSegmentId,
        content: content,
        role: 'system',
        position: 'in_chat',
        depth: instruction.depth,
        order: 190,
      ));
    }
  }

  // 角色注释（卡片 extensions.depth_prompt）
  final characterNote = characterNoteSegment(card);
  if (characterNote != null) {
    final content = expand(characterNote.content);
    if (content.trim().isNotEmpty) {
      inChatSegments.add(PromptSegment(
        identifier: characterNote.identifier,
        content: content,
        role: characterNote.role,
        position: 'in_chat',
        depth: characterNote.depth,
        order: characterNote.order,
      ));
    }
  }

  // 按 depth 从大到小插入（避免索引偏移）
  inChatSegments.sort((a, b) => b.depth.compareTo(a.depth));
  for (final seg in inChatSegments) {
    final insertPos = chatMessages.length - seg.depth < 0
        ? 0
        : chatMessages.length - seg.depth;
    chatMessages.insert(insertPos, {
      'role': seg.role,
      'content': seg.content,
      // 作者注、角色注释和按深度插入的世界书条目要贴着最近的对话；只有一个
      // system 字段的服务商（Anthropic）按用户身份就地发送。
      if (seg.role == 'system' && _anchoredSegment(seg.identifier))
        chatAnchoredKey: true,
    });
  }

  // 6) 后置指令（post_history_instructions）：放在聊天记录之后，离回复最近
  final postHistory =
      expand(card['post_history_instructions']?.toString() ?? '').trim();
  if (postHistory.isNotEmpty) {
    chatMessages.add(
        {'role': 'system', 'content': postHistory, chatAnchoredKey: true});
  }

  return [...systemMessages, ...chatMessages];
}
