// 单角色一轮生成（C4 拆文件时自 generation_handler.dart 的 handleUser 阶段 5 拆出）。
//
// 职责：模型/预设解析 → 角色世界书扫描 → 全局记忆 → PromptRegistry 组装 →
// author note → buildMessages → 用户正则 → LLM 流式（超长自动继续）→ 用量 →
// AI 正则 → provenance + 分支 → 落库。
// 编排（存消息/规划/会话书扫描/记忆检索/摄入+摘要）仍在 generation_handler.dart。
//
// GenerationContext / GenerationEvents / SpeakerResult 随迁至此：runCharacterTurn
// 与 handler 共享它们，避免两文件互相 import 成环。
library;

import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';

import 'package:drift/drift.dart';

import '../db/app_database.dart';
import '../effective_history.dart';
import '../session_contract.dart' show StrictAgentTurn, legacyGenerationWrite;
import '../embed.dart';
import '../llm/chat_params.dart';
import '../llm/llm.dart';
import '../llm/resolve.dart';
import '../message_deletion.dart';
import '../memory_scope.dart';
import '../memory_vec.dart';
import '../presets.dart';
import '../prompt.dart';
import '../scoped_summary.dart';
import '../macro.dart';
import '../multi_character.dart'; // 阶段 5 主持席位
import '../persona.dart';
import '../regex.dart';
import '../services/key_store.dart';
import '../usage_stats.dart';
import '../util.dart';
import '../worldbook.dart';
import '../game_engine.dart';
import '../state/actor_state.dart' as state;
import '../state/story_variables.dart';
import 'game_engine_store.dart';
import '../state/dice_check.dart';
import 'context_truncate.dart';
import 'content_rules.dart';
import 'isolation.dart'; // 剧场模式 A3：发前断言 + 产出后泄漏 warn
import 'quarantine.dart';
import '../agent/projection.dart';
import 'story_line.dart'; // defaultStoryLineId
import '../turn_commit_buffer.dart';
import 'director.dart'; // directorActivateAccepted（T2-11）
import 'relationships.dart'; // M2-B2 T2 关系视角摘要（公开元信息，只读）
import 'regeneration_impact.dart';
import 'strict_turn_models.dart';
import 'suspicion.dart'; // M2-B4 T3 真相揭示：知情者注入 + 隔离豁免
import 'worldbook_scope.dart';
import 'worldbook_snapshot.dart';

/// 生成过程中的事件回调（对应 Python WS 帧）。
abstract class GenerationEvents {
  void onSpeakerStart(String characterId, String characterName);
  void onToken(String characterId, String token);
  void onSpeakerEnd(String characterId, String messageId, String content);
  void onChoices(List<Map<String, String>> choices); // 回合选择
  void onError(String content);
  void onDone();
  // 内容规则检查发现违规（非阻断，仅通知 UI）。
  void onContentRuleViolations(List<Map<String, dynamic>> violations) {}
  // LLM 综合审查完成（非阻断，仅通知 UI）。
  void onReview(String characterId, Map<String, dynamic> review) {}
  // Actor State 更新通知（HP 变化等，非阻断）。
  void onActorStateUpdate(List<Map<String, dynamic>> updates) {}
  // 检定结果旁路行落库通知（B10 双轨：骰子数学只进玩家渲染，
  // 不进模型上下文；行已持久化为 variant='dice_check' 消息）。
  void onDiceResult(String characterId, String messageId, String content) {}
  // 内心独白旁路行落库通知（A4：variant='monologue'，只进玩家渲染）。
  void onMonologue(String characterId, String messageId, String content) {}
  // 导演状态台账旁路行落库通知（B9 1a：variant='director_ledger'，
  // content 为台账 JSON；只进玩家渲染，不进模型上下文）。
  void onDirectorLedger(String messageId, String content) {}
  // 关系台账旁路行落库通知（M2-B2 T2：variant='relationship_ledger'，
  // content 为关系台账 JSON；只进玩家渲染，不进模型上下文）。
  void onRelationshipLedger(String messageId, String content) {}
  // 怀疑台账旁路行落库通知（M2-B4 T3：variant='suspicion_ledger'，
  // content 为怀疑台账 JSON；只进玩家渲染，不进模型上下文）。
  void onSuspicionLedger(String messageId, String content) {}
}

/// Optional director receipt observer; existing GenerationEvents implementers
/// retain their interface unchanged.
abstract interface class DirectorBatchEvents {
  void onDirectorBatchIdentity(String operationId);
}

abstract interface class QuarantineTurnEvents {
  void onQuarantined(String messageId, String reason);
}

abstract interface class GenerationFailureEvents {
  void onFailure(String errorCode, String message);
}

/// 会话上下文（从 Conversations 行 + 卡数据构造）。
class GenerationContext {
  final String id;
  final String mode;
  final List<String> memberIds;
  final String speakerStrategy;
  final bool autoContinue;
  int rotationIndex;
  final String? modelOverride;
  final String memory;
  final String worldbook; // JSON list
  String? worldbookState; // JSON dict
  final ChatParams params; // 会话级 LLM 参数覆盖
  final List<String> worldbookIds; // 挂载的独立世界书库 ID
  final String storyLineId; // 当前活跃故事线 ID

  GenerationContext({
    required this.id,
    required this.mode,
    required this.memberIds,
    required this.speakerStrategy,
    required this.autoContinue,
    required this.rotationIndex,
    this.modelOverride,
    this.memory = '',
    this.worldbook = '[]',
    this.worldbookState,
    this.params = const ChatParams(),
    this.worldbookIds = const [],
    this.storyLineId = defaultStoryLineId,
  });

  factory GenerationContext.fromConversation(Conversation c) =>
      GenerationContext(
        id: c.id,
        mode: c.mode,
        memberIds: decodeStrList(c.memberIds),
        speakerStrategy: c.speakerStrategy,
        autoContinue: c.autoContinue,
        rotationIndex: c.rotationIndex,
        modelOverride: c.modelOverride,
        memory: c.memory ?? '',
        worldbook: c.worldbook,
        worldbookState: c.worldbookState,
        params: ChatParams.fromJson(c.params),
        worldbookIds: decodeStrList(c.worldbookIds),
        storyLineId: defaultStoryLineId, // 由 handleUser 注入实际值
      );
  // v11：删掉了 director（废弃列，已随 schema v11 删除）与 actorStateSystem
  // （游戏引擎配置改由 handleUser 显式 loadGameEngineView 组装视图传入，
  // 见 game_engine_store.dart）。

  /// 复制并替换部分字段（用于 handleUser 注入 storyLineId）。
  GenerationContext copyWith({
    String? storyLineId,
    String? worldbookState,
    int? rotationIndex,
  }) {
    return GenerationContext(
      id: id,
      mode: mode,
      memberIds: memberIds,
      speakerStrategy: speakerStrategy,
      autoContinue: autoContinue,
      rotationIndex: rotationIndex ?? this.rotationIndex,
      modelOverride: modelOverride,
      memory: memory,
      worldbook: worldbook,
      worldbookState: worldbookState ?? this.worldbookState,
      params: params,
      worldbookIds: worldbookIds,
      storyLineId: storyLineId ?? this.storyLineId,
    );
  }
}

enum EmptyReplyReason {
  noContent('empty_character_reply'),
  outputLimit('empty_character_reply_length'),
  possibleOutputLimit('empty_character_reply_possible_limit');

  const EmptyReplyReason(this.code);
  final String code;

  static EmptyReplyReason? fromCode(String? code) =>
      values.where((reason) => reason.code == code).firstOrNull;
}

/// 单个发言角色的完整生成结果。
class SpeakerResult {
  final String characterId;
  final String messageId;
  final String content;
  final String modelName;
  final bool completed;
  final String visibility;
  final String? quarantineReason;
  bool get quarantined => visibility == 'quarantined';
  final EmptyReplyReason? emptyReplyReason;
  final LLMModel? llm; // 本次使用的 LLM 实例（供摘要回收/审查注入 complete）
  final List<Map<String, dynamic>>
      contentRuleViolations; // 正则检查违规（供 reviewer 决策）
  SpeakerResult({
    required this.characterId,
    required this.messageId,
    required this.content,
    required this.modelName,
    this.completed = true,
    this.visibility = 'public',
    this.quarantineReason,
    this.emptyReplyReason,
    this.llm,
    this.contentRuleViolations = const [],
  });
}

/// 单角色一轮生成的输入（handleUser 阶段 5 循环内构造）。
class CharacterTurnInput {
  final AppDatabase db;
  final AppDatabase? liveDb;
  final StrictAgentTurn? strictTurn;

  /// Optional coordinator write buffer.  Null preserves the legacy direct
  /// message writes used by the default feature-off path.
  final TurnCommitBuffer? commitBuffer;

  /// The working copy invalidates projections before any post-turn refresh.
  /// Persisted memory references and journal cleanup are applied on live commit.
  final bool isWorkingCopy;
  final GenerationWorldbookScope? worldbookScope;
  final bool requireStreamTerminal;
  final FrozenCharacterModel? frozenModel;
  final String? modelSnapshotDigest;
  final Map<String, dynamic>? modelOrigin;
  final String? resumePartialText;
  final Future<void> Function()? revalidateFrozenSources;
  final String sessionId;
  final String characterId;
  final PromptProjectionMode promptProjection;
  final AgentProjection? projection;
  final Map<String, String> characterNames;

  /// The isolation tripwire runs outside the character agent over the final
  /// request body. The callback is intentionally narrower than a full card map.
  final void Function(List<Map<String, dynamic>> messages) promptLeakGuard;
  final List<String> outputSecretNeedles;
  final OutputPublicationPolicy? outputPublicationPolicy;

  /// W2-1b：本轮逻辑操作 ID（写入消息 provenance，供续写按目标消息反查）。
  final String? operationId;

  /// W2-1b：快照冻结的本角色扫描（命中 + 计数终值）。非空时不重新扫描，
  /// scanner 计数以幂等 SET 应用，绝不重新掷概率。
  final FrozenCharacterScan? frozenCharacterScan;

  /// Existing immutable binding used for this turn, not a new message identity.
  final String? cardRevisionId;
  final String? directorOperationId;
  final String? directorVisiblePrompt;
  final Map<String, dynamic>? card; // 卡 JSON（调用方预加载）
  /// 玩家设定：{{user}} 的名字与发给模型的自我介绍。
  final PlayerPersona player;

  /// 全局附加指令，和 [player] 在同一次偏好读取里拿到。
  final GlobalInstruction instruction;
  final GenerationContext ctx; // 会话级上下文
  final String defaultProvider;
  final String chatText; // turnHistory 内容拼接（世界书/记忆检索用）
  // 注意：保持与调用方（handleUser 由 drift 行推导）一致的类型 List<Map<String, String?>>，
  // 否则运行时 add 字面量会因类型检查失败抛错（List 协变只保证编译期）。
  final List<Map<String, String?>> turnHistory; // 可变引用，生成后追加 assistant 轮
  final String sessionLore; // 会话书扫描结果
  final List<Map<String, dynamic>> matchedSession; // 会话书命中（provenance 用）
  final List<Memory> retrievedRows;
  final ContextTruncate truncator; // 会话级滞回截断器
  final int contextWindow;
  final Map<String, dynamic> charState; // 角色世界书 sticky/cooldown 状态（可变，写回）
  final Map<String, dynamic> directorData; // 导演配置
  final Map<String, dynamic> gameEngineJson; // 游戏引擎配置
  final Embedder emb;
  // W2-1b-R2：世界书 probability 掷骰的可注入随机源（测试用）。默认 null
  // → scanWorldbook 内部 Random()，生产/Release 行为不变。
  final Random? worldbookRandom;
  // M2-B2 T2 关系表快照（本轮开始时读一次，轮内只读不写）+ id→名映射（仅显示用）。
  final List<Relationship> relationships;
  final Map<String, String> relationshipNames;
  // M2-B4 T3 已揭示真相（本轮开始时读一次，轮内只读不写）+ id→名映射。
  // 只按知情者注入（truthsKnownBy/knownTruthsSection）；不知情者整段省略。
  final List<RevealedTruth> revealedTruths;
  final Map<String, String> truthNames;

  CharacterTurnInput({
    required this.db,
    this.liveDb,
    this.strictTurn,
    this.commitBuffer,
    this.isWorkingCopy = false,
    this.worldbookScope,
    this.requireStreamTerminal = false,
    this.frozenModel,
    this.modelSnapshotDigest,
    this.modelOrigin,
    this.resumePartialText,
    this.revalidateFrozenSources,
    required this.sessionId,
    required this.characterId,
    this.promptProjection = PromptProjectionMode.legacy,
    this.projection,
    this.characterNames = const <String, String>{},
    required this.promptLeakGuard,
    this.outputSecretNeedles = const <String>[],
    this.outputPublicationPolicy,
    this.operationId,
    this.frozenCharacterScan,
    this.cardRevisionId,
    this.directorOperationId,
    this.directorVisiblePrompt,
    this.card,
    this.player = const PlayerPersona(),
    this.instruction = const GlobalInstruction(),
    required this.ctx,
    required this.defaultProvider,
    required this.chatText,
    required this.turnHistory,
    required this.sessionLore,
    required this.matchedSession,
    required this.retrievedRows,
    required this.truncator,
    required this.contextWindow,
    required this.charState,
    required this.directorData,
    required this.gameEngineJson,
    required this.emb,
    this.worldbookRandom,
    this.relationships = const <Relationship>[],
    this.relationshipNames = const <String, String>{},
    this.revealedTruths = const <RevealedTruth>[],
    this.truthNames = const <String, String>{},
  });
}

/// 执行单个角色的一轮完整生成（阶段 5a–5n）。
///
/// [events] 事件回调（可空，如仅测试不用）。
/// [replyToMessageId] 重新生成：复用目标消息的 group_id 生成新版本。
/// [cancelToken] 取消令牌（停止按钮）：中断 LLM 流，已生成部分照常落库。
Future<SpeakerResult> runCharacterTurn(
  CharacterTurnInput input, {
  GenerationEvents? events,
  String? replyToMessageId,
  CancelToken? cancelToken,
}) async {
  final db = input.db;
  final sessionId = input.sessionId;
  final sp = input.characterId;
  final card = input.card;
  final ctx = input.ctx;
  final turnHistory = input.turnHistory;
  final contextWindow = input.contextWindow;
  // 卡里的正则脚本（酒馆 extensions.regex_scripts 和顶层旧字段）。
  // 坏掉的脚本列表在调用模型之前就让本轮失败。
  final scripts = cardRegexScripts(card, strict: true);
  final regexMacros = promptMacroContext(card ?? const {}, input.player);
  // 提示词层（promptOnly）只改发给模型的历史，按离最新一条的距离过滤深度；
  // 保存的原文和界面不变。在投影之前改，其它角色的发言按 AI 输出处理。
  final regexedHistory = scripts.isEmpty
      ? turnHistory
      : [
          for (var i = 0; i < turnHistory.length; i++)
            _promptRegexed(turnHistory[i], scripts,
                depth: turnHistory.length - 1 - i, macros: regexMacros),
        ];
  // 本角色看到的历史（projected 模式按信息隔离投影）；宏也按它展开，
  // {{lastMessage}} 之类不会带出本角色看不到的消息。
  final promptHistory = input.promptProjection == PromptProjectionMode.projected
      ? AgentPromptBuilder.toModelHistory(AgentPromptBuilder.projectHistory(
          regexedHistory,
          ownerCharacterId: sp,
          displayNames: input.characterNames,
          projection: input.projection,
        ))
      : regexedHistory;
  // 酒馆变量：本故事线的 actors.story_vars。卡片、世界书和注里的写宏在
  // 组提示词时记下，回复存下时一起落库；之前的消息每轮都会重新展开，只读。
  final variables = StoryVariables.fromActorState(
      input.gameEngineJson['actor_state']);
  final macros = promptMacroContext(card ?? const {}, input.player,
      promptHistory.cast<Map<String, Object?>>(), variables.readOnly);

  // 5a 卡/modelName/preset 解析（会话参数 applyTo 覆盖）
  final frozen = input.frozenModel;
  final modelName = frozen?.modelId ??
      resolveCharacterModelName(ctx, card, input.defaultProvider);
  final preset = frozen?.parameters.preset ??
      ctx.params.applyTo(await _resolvePreset(card));
  final reasoning =
      frozen == null ? ctx.params.reasoning : frozen.parameters.reasoning;
  final storyScale = frozen?.parameters.storyScale ?? ctx.params.storyScale;

  // 5b 角色世界书扫描（内嵌 character_book + 挂载的独立库书）
  final worldbookScope = input.worldbookScope ??
      await GenerationWorldbookScope.resolve(db, sessionId);
  final List<Map<String, dynamic>> matched;
  final List<Map<String, dynamic>> wbExplains;
  final frozenScan = input.frozenCharacterScan;
  if (frozenScan != null) {
    // W2-1b：消费快照冻结的本角色扫描。命中与逐条目解释取冻结值，
    // scanner 计数以幂等 SET 应用到 live charState（与 P0 checkpoint
    // 恢复同型），同操作重试不重复推进。
    matched = frozenScan.matched;
    wbExplains = frozenScan.explains;
    input.charState
      ..removeWhere((key, _) =>
          key == 'sticky' || key == 'cooldown' || key == 'msg_count')
      ..addAll(Map<String, dynamic>.from(frozenScan.stateAfter));
  } else {
    final entries = worldbookScope.characterScanEntries(sp);
    // M2-B6 S2：解释包装拿权威命中 + 每条目命中元数据（scanWorldbook 本体不动）。
    final wbExplain = scanWorldbookExplain(entries, input.chatText,
        state: input.charState,
        recursive: false,
        maxContextTokens: contextWindow,
        chatMessages: turnHistory,
        random: input.worldbookRandom);
    matched = wbExplain.matched;
    wbExplains = wbExplain.explains;
  }
  // 世界书内容只进提示词，所以改写层和提示词层的脚本都在这里生效。
  final lore = applyRegexScripts(
      expandMacros(formatLore(matched), context: macros), scripts,
      placement: 'world_info',
      layers: const {RegexLayer.saved, RegexLayer.prompt},
      macros: macros);

  // 5c 跨会话全局记忆
  final strict = input.promptProjection == PromptProjectionMode.projected;
  var globalRows = const <Memory>[];
  if (sp.isNotEmpty) {
    globalRows = await retrieve(db, null, input.chatText, input.emb,
        characterId: sp, excludeSessionId: sessionId, strict: strict);
    await assertMemoryInjectionValid(db, globalRows,
        sessionId: null,
        characterId: sp,
        excludeSessionId: sessionId,
        strict: strict);
  }
  final globalBlock = formatMemories(globalRows);

  // 5d Registry 组装
  final registry = PromptRegistry();
  final summaries = <String, ScopedSummaryInput>{};
  // 创作尺度（独立开关，注入最前）
  final scalePrompt = storyScale?.systemPrompt ?? '';
  if (scalePrompt.isNotEmpty) {
    registry.set('story_scale', scalePrompt, order: 10);
  }
  if (input.sessionLore.isNotEmpty) {
    final sessionLore = applyRegexScripts(
        expandMacros(input.sessionLore, context: macros), scripts,
        placement: 'world_info',
        layers: const {RegexLayer.saved, RegexLayer.prompt},
        macros: macros);
    registry.set('session_worldbook', '[Session World Info]\n$sessionLore',
        order: 75);
  }
  if (lore.isNotEmpty) registry.set('worldbook', lore, order: 80);
  if (input.promptProjection == PromptProjectionMode.legacy) {
    if (ctx.memory.isNotEmpty) {
      registry.set('summary_memory', '[Memory]\n${ctx.memory}', order: 60);
    }
  } else {
    final publicSummary = await readScopedSummaryInput(
        db, ScopedSummaryKey.public(sessionId, ctx.storyLineId));
    if (publicSummary != null) {
      summaries['public_summary'] = publicSummary;
      registry.set('public_summary', '[Public Summary]\n${publicSummary.text}',
          order: 60);
    }
    final privateSummary = await readScopedSummaryInput(
        db, ScopedSummaryKey.private(sessionId, ctx.storyLineId, sp));
    if (privateSummary != null &&
        privateSummary.cardRevisionId == input.cardRevisionId) {
      summaries['private_summary'] = privateSummary;
      registry.set(
          'private_summary', '[Private Summary]\n${privateSummary.text}',
          order: 61);
    }
  }
  final retrievedRows = input.retrievedRows;
  final vecBlock = formatMemories(retrievedRows);
  if (vecBlock.isNotEmpty) {
    registry.set('vector_memories', '[Long-term Memory]\n$vecBlock', order: 70);
  }
  if (globalBlock.isNotEmpty) {
    registry.set('global_memories', '[Global Memory]\n$globalBlock', order: 72);
  }
  // M2-B2 T2 关系视角摘要（公开元信息只读注入：无相关关系时整段省略）。
  final relSummary = relationshipSummaryFor(
    sp,
    input.relationships,
    idToName: input.relationshipNames,
  );
  if (relSummary.isNotEmpty) {
    registry.set('relationships', relSummary, order: 65);
  }
  // M2-B4 T3 知情者真相注入：只有知情者可见（无真相/非知情者整段省略）。
  // 真相文本绝不进公开流——只进本角色自己的 prompt；suspicion 台账绝不进
  // 角色轮（只进导演 prompt，见 director_agent/buildDirectorAgentTurnContext）。
  final knownTruths = truthsKnownBy(
    input.revealedTruths,
    sp,
    idToName: input.truthNames,
  );
  final knownTruthsSectionText = knownTruthsSection(knownTruths);
  if (knownTruthsSectionText.isNotEmpty) {
    registry.set('known_truths', knownTruthsSectionText, order: 66);
  }
  // 阶段 5 主持席位：群聊里的主持知道哪些角色由别的 Agent 扮演。
  if (ctx.memberIds.length > 1 && isHostCard(card)) {
    final hostPrompt = hostSeatPrompt([
      for (final id in ctx.memberIds)
        if (id != sp) input.characterNames[id] ?? id,
    ]);
    if (hostPrompt.isNotEmpty) {
      registry.set('host_seat', expandMacros(hostPrompt, context: macros),
          order: 85);
    }
  }
  final extPrompts = card?['extension_prompts'] as List?;
  final overriddenSegments = <String>{};
  if (extPrompts != null) {
    for (final ext in extPrompts.cast<Map<String, dynamic>>()) {
      if ((ext['content']?.toString() ?? '').isNotEmpty) {
        final id = ext['identifier']?.toString() ?? 'ext';
        overriddenSegments.add(id);
        registry.set(
          id,
          expandMacros(ext['content'].toString(), context: macros),
          role: ext['role']?.toString() ?? 'system',
          position: ext['position']?.toString() ?? 'relative',
          depth: (ext['depth'] as num?)?.toInt() ?? 0,
          order: (ext['order'] as num?)?.toInt() ?? 100,
        );
      }
    }
  }

  // 5e Author's Note（角色级，保留卡片自带 author-note）
  final anData = card?['authors_note'] as Map<String, dynamic>? ?? {};
  final authorsNote = AuthorsNote(
    content: anData['content']?.toString() ?? '',
    interval: (anData['interval'] as num?)?.toInt() ?? 4,
    depth: (anData['depth'] as num?)?.toInt() ?? 2,
    role: anData['role']?.toString() ?? 'system',
    enabled: anData['enabled'] ?? true,
  );

  final persona = card?['persona']?.toString() ?? '';
  var messages = buildMessages(
    card ?? {},
    matched,
    promptHistory,
    registry: registry,
    authorsNote: authorsNote,
    persona: persona,
    player: input.player,
    instruction: input.instruction,
    variables: variables,
    truncate: input.truncator,
    maxContextTokens: contextWindow,
  );
  // M2-B7 S4：用户输入宏展开（history user 轮）——buildMessages 拼出的
  // history 原样透传，宏在此展开，防宏残留进 LLM（story 侧宏由 buildMessages 展开）。
  for (final m in messages) {
    if (m['role'] == 'user') {
      m['content'] = expandMacros(m['content'].toString(), context: macros);
    }
  }

  // 游戏引擎 prompt 注入（Actor State / Director / Choices / Dice Check）
  final gameEnginePrompt = buildGameEnginePromptFromJson(input.gameEngineJson,
      directorVisiblePrompt: input.directorVisiblePrompt);
  if (gameEnginePrompt.isNotEmpty) {
    messages = [
      {'role': 'system', 'content': gameEnginePrompt},
      ...messages,
    ];
  }

  // 5i 隔离断言在 Agent 外部执行：调用方只传最终 messages 检查回调，
  // 角色运行时不持有全场卡表或全场秘密材料。
  if (input.resumePartialText != null) {
    messages = [
      ...messages,
      {'role': 'user', 'content': '[CONTINUED]'}
    ];
  }
  input.promptLeakGuard(messages);

  final name = cardDisplayName(card, sp);
  events?.onSpeakerStart(sp, name);

  // 5j LLM 流式生成（streamWithResult 同时收集 usage 供用量统计）
  final llm = frozen?.instance ?? await resolveLlm(modelName);
  final assistantId = newId();
  var full = '';
  final attemptTokens = StringBuffer();
  String? streamError;
  var generationStatus = 'complete';
  Usage genUsage = Usage.empty;
  StreamResult? lastStream;
  final requestMemories = overriddenSegments.contains('vector_memories')
      ? const <Memory>[]
      : retrievedRows;
  final requestSharedMemories = overriddenSegments.contains('global_memories')
      ? const <Memory>[]
      : globalRows;
  final requestSummaries = [
    for (final entry in summaries.entries)
      if (!overriddenSegments.contains(entry.key)) entry.value,
  ];
  final publication = input.outputPublicationPolicy ??
      (input.strictTurn == null
          ? OutputPublicationPolicy.warnAndPublish
          : OutputPublicationPolicy.quarantineOnHit);
  final quarantineOnHit =
      publication == OutputPublicationPolicy.quarantineOnHit;
  final knowerExempt = truthTextsKnownBy(input.revealedTruths, sp)
      .map((t) => t.toLowerCase())
      .toList();
  final otherNeedles = input.outputSecretNeedles
      .where((n) => !knowerExempt.any((truth) => truth.contains(n)))
      .toList();
  final ownNeedles =
      quarantineOnHit ? secretNeedles(cardPrivateText(card)) : const <String>[];
  final streamGate = quarantineOnHit
      ? QuarantineStreamGate([...ownNeedles, ...otherNeedles],
          initialText: input.resumePartialText ?? '')
      : null;
  var continueRound = 0;
  const maxContinue = 3; // 超长自动继续上限（对应 settings.max_continue_rounds）
  var msgs = messages;
  while (true) {
    attemptTokens.clear();
    // Coordinator prompts keep their provisional history. The derived rows
    // selected before the request come from persisted data, so their proofs
    // and revocable grants are checked against the live DB, without requiring
    // the provisional user or earlier speaker messages to exist there.
    await _admitDerivedPromptInputs(
      input.liveDb ?? db,
      sessionId: sessionId,
      storyLineId: ctx.storyLineId,
      speaker: sp,
      strict: strict,
      memories: requestMemories,
      sharedMemories: requestSharedMemories,
      summaries: requestSummaries,
      strictTurn: input.strictTurn,
      revalidateFrozenSources: input.revalidateFrozenSources,
    );
    try {
      final result = await llm.streamWithResult(msgs,
          params: _toParams(preset,
              reasoning: reasoning,
              requireStreamTerminal: input.requireStreamTerminal,
              bodyMode: storyScale != null && storyScale != StoryScale.off),
          onToken: (token) {
        attemptTokens.write(token);
        if (streamGate != null) {
          final safe = streamGate.push(token);
          if (safe.isNotEmpty) events?.onToken(sp, safe);
        } else {
          events?.onToken(sp, token);
        }
      }, cancelToken: cancelToken);
      lastStream = result;
      full += result.content;
      if (!result.usage.isEmpty) genUsage = result.usage;
      // 取消（停止按钮）：保留已生成部分，不再自动继续
      if (cancelToken != null && cancelToken.isCancelled) {
        generationStatus = 'stopped';
        break;
      }
      // finish_reason==length：追加 [CONTINUED] 继续生成（参考 LLMChat）
      if (result.finishReason == 'length' &&
          continueRound < maxContinue &&
          result.content.trim().isNotEmpty) {
        continueRound++;
        msgs = [
          ...msgs,
          {'role': 'assistant', 'content': result.content}
        ];
        msgs = [
          ...msgs,
          {'role': 'user', 'content': '[CONTINUED]'}
        ];
        continue;
      }
      break;
    } catch (e) {
      // Only the current attempt's raw tokens are still unaccounted for.
      full += attemptTokens.toString();
      streamError = 'stream error: $e';
      generationStatus =
          cancelToken?.isCancelled == true ? 'stopped' : 'failed';
      break;
    }
  }

  Future<T> write<T>(Future<T> Function() operation) => input.isWorkingCopy
      ? operation()
      : legacyGenerationWrite(db, sessionId, operation);
  // 5k 记录用量（缓存命中统计）
  if (!genUsage.isEmpty) {
    await write(() => recordUsage(db, modelName, genUsage));
  }

  final rawOutput = full;
  final gameConfig = GameEngineConfig.fromJson(input.gameEngineJson);
  final parsed = full.trim().isNotEmpty &&
          gameEnginePrompt.isNotEmpty &&
          !gameConfig.isEmpty
      ? parseGameOutput(full, gameConfig)
      : null;
  full = parsed?.cleanedContent ?? full;
  // 改写层：AI 回复保存前改原文（markdownOnly / promptOnly 的脚本不在这里）。
  if (full.isNotEmpty) {
    full = applyRegexScripts(full, scripts,
        placement: 'ai_output',
        layers: const {RegexLayer.saved},
        macros: regexMacros);
  }

  if (full.trim().isEmpty) {
    EmptyReplyReason? emptyReplyReason;
    if (generationStatus == 'complete') {
      emptyReplyReason = switch (lastStream) {
        StreamResult(finishReason: 'length') => EmptyReplyReason.outputLimit,
        StreamResult(
          finishReason: 'stop',
          finishReasonReported: true,
          stopReason: StopReason.stop,
          :final usage,
        )
            when preset.maxTokens > 0 &&
                usage.completionTokens >= preset.maxTokens =>
          EmptyReplyReason.possibleOutputLimit,
        _ => EmptyReplyReason.noContent,
      };
    }
    events?.onSpeakerEnd(sp, '', '');
    final error = streamError ?? emptyReplyReason?.code;
    if (error != null) events?.onError(error);
    return SpeakerResult(
      characterId: sp,
      messageId: '',
      content: '',
      modelName: modelName,
      completed: false,
      emptyReplyReason: emptyReplyReason,
      llm: llm,
    );
  }

  if (frozen != null &&
      generationStatus == 'complete' &&
      lastStream?.finishReason == 'length') {
    generationStatus = 'truncated';
  }

  if (input.resumePartialText case final prefix?) full = '$prefix$full';
  // Structured output can also propose state changes that reach later prompts.
  final checkedOutput =
      quarantineOnHit && parsed != null ? '$full\n$rawOutput' : full;
  final ownHits = findLeakHits(checkedOutput, ownNeedles).length;
  final otherHits = findLeakHits(checkedOutput, otherNeedles).length;
  final leakWarnings = leakWarningIds(ownHits + otherHits);
  if (leakWarnings.isNotEmpty) {
    developer.log(
        'privacy_leak category=character_output count=${leakWarnings.length}',
        name: 'muse.core.isolation',
        level: 900);
  }
  final quarantined = quarantineOnHit && leakWarnings.isNotEmpty;
  final visibility = quarantined ? 'quarantined' : 'public';
  final quarantineReason =
      quarantined ? quarantineHitSummary(ownHits, otherHits) : null;

  // ── 游戏引擎：解析结构化输出 + 写回数据库 ──
  // B10：检定结果文本提升到 turn 末尾落 variant='dice_check' 旁路行。
  var diceCheckResultText = '';
  // A4：内心独白（开启时落 variant='monologue' 旁路行，只进玩家渲染）。
  var monologueText = '';
  // B9 1a：导演台账 JSON（旧流程导演由本角色兼任，落行紧随其发言）。
  var directorLedgerJsonText = '';
  if (parsed != null && !quarantined) {
    if (gameConfig.monologueEnabled) {
      monologueText = parsed.monologue;
    }

    // 应用导演更新（含 cadence 校验，applyDirectorUpdate 内部处理 activate 重置）
    var workingConfig = gameConfig;
    if (parsed.directorUpdate != null) {
      workingConfig = applyGameOutput(gameConfig, parsed);
      // B9 状态台账：本回合导演动作摘要。只在确有更新时生成——
      // cadence 计数块每回合都走，与台账无关。
      final ledger = directorLedgerJson(
        before: gameConfig.directorConfig,
        after: workingConfig.directorConfig,
        update: parsed.directorUpdate!,
      );
      directorLedgerJsonText = jsonEncode(ledger);
    }

    // cadence 计数：导演启用时每回合 +1（activate 已重置为 0 的不再 +1）。
    if (workingConfig.directorConfig.enabled) {
      // T2-11：改依据「activate 是否真正被接受」（复用校验结果）。
      // 旧实现用原始未校验 eventChanges + eventDue：cadence 到期时 LLM 发出
      // 不存在/流转非法的 activate，applyDirectorUpdate 拒绝、未重置计数，
      // 这里却误判清零——到期的 cadence 被白吞。
      final wasJustReset = directorActivateAccepted(
          gameConfig.directorConfig, parsed.directorUpdate);
      final newTurns =
          wasJustReset ? 0 : workingConfig.directorConfig.turnsSinceReview + 1;
      workingConfig = workingConfig.copyWith(
          directorConfig: workingConfig.directorConfig
              .copyWith(turnsSinceReview: newTurns));
      // v11：只写 runtime.director（cadence 计数 + 事件 status + plan/brief）。
      // 原整块 toJson 写列会抹掉 directorAgentEnabled/reviewer（Bug A）。
      await write(() =>
          writeDirectorRuntime(db, sessionId, workingConfig.directorConfig));
    }

    // 执行 dice check（G1 闭环：解析到请求 → 掷骰 → 收集 ops）
    final diceCheckOps = <state.ActorStateOp>[];
    if (parsed.diceCheckRequest != null && workingConfig.diceCheckEnabled) {
      final checkResult = resolveDiceCheck(request: parsed.diceCheckRequest!);
      diceCheckResultText = formatDiceCheckResult(checkResult);
      if (workingConfig.actorStateEnabled &&
          !workingConfig.actorStateSystem.isEmpty) {
        for (final sc in checkResult.stateChanges) {
          state.ActorStateField? field;
          for (final t in workingConfig.actorStateSystem.templates) {
            field = t.fieldByRef(sc.fieldId);
            if (field != null) break;
          }
          if (field == null) continue;
          diceCheckOps.add(state.ActorStateOp(
            op: state.ActorStateOpType.add,
            actorId: sc.actorId,
            fieldId: field.id,
            value: sc.change,
            reason: sc.reason.isNotEmpty ? sc.reason : 'dice check',
          ));
        }
      }
    }

    // 应用 Actor State 更新（含 dice check stateChanges）
    if ((parsed.stateUpdates.isNotEmpty || diceCheckOps.isNotEmpty) &&
        workingConfig.actorStateEnabled &&
        !workingConfig.actorStateSystem.isEmpty) {
      final currentState = workingConfig.actorState != null
          ? Map<String, dynamic>.from(workingConfig.actorState!)
          : <String, dynamic>{};
      // 在所有模板中按 fieldId 查找字段（state_update 与 dice check 共用）
      state.ActorStateField? findField(String fieldId) {
        for (final t in workingConfig.actorStateSystem.templates) {
          final f = t.fieldByRef(fieldId);
          if (f != null) return f;
        }
        return null;
      }

      final ops = <state.ActorStateOp>[...diceCheckOps];
      for (final su in parsed.stateUpdates) {
        final field = findField(su.field);
        if (field == null) continue;

        final opType = su.op == 'add'
            ? state.ActorStateOpType.add
            : su.op == 'remove'
                ? state.ActorStateOpType.remove
                : state.ActorStateOpType.set;
        // T1-9：增量（add）不归一化——负增量此前被 min 钳成 0（min=0 字段
        // 扣血/扣钱完全失效）或钳成 +min（min>0 字段"扣减变增加"）。
        // 增量只做类型强转，min/max 钳制移到 old+delta 之后的结果值。
        final value = opType == state.ActorStateOpType.add
            ? field.normalizeDelta(su.value)
            : field.normalizeValue(su.value);
        ops.add(state.ActorStateOp(
          op: opType,
          actorId: su.actorId,
          fieldId: field.id,
          value: value,
          reason: su.reason,
        ));
      }

      if (ops.isNotEmpty) {
        final newState = state.applyActorStateOps(currentState, ops);
        // add 结果值钳 min/max（dice check 扣血同路径，两路径行为对齐）
        state.clampAddOpResults(newState, ops, findField);
        // v11：actor_state 单源存列，不再双写 blob。原重建 GameEngineConfig
        // 整块写回会抹掉 directorAgentEnabled/reviewer（Bug A 根治点）。
        await write(() => writeActorState(db, sessionId, newState));
        // 通知 UI：状态已更新（HP 变化等）
        events?.onActorStateUpdate(ops
            .map((op) => {
                  'actor_id': op.actorId,
                  'field': op.fieldId,
                  'op': op.op.name,
                  'value': op.value,
                  if (op.reason.isNotEmpty) 'reason': op.reason,
                })
            .toList());
      }
    }

    // 发射 choices 到 UI
    if (parsed.choices.isNotEmpty) {
      events?.onChoices(parsed.choices.choices
          .map((c) => {'id': c.id, 'text': c.text, 'hint': c.hint})
          .toList());
    }

    // B10 检定双轨：结果文本不再 append 进 full（旧行为会把骰子数学写进
    // messages → turnHistory → 下轮 prompt/记忆 ingest）。保留到 turn 末尾
    // 落 variant='dice_check' 旁路行（只进玩家渲染，上下文读取方全过滤）。
  }

  // 酒馆变量的写宏和 MVU 更新命令：和上面的状态更新落到同一列，不看角色状态
  // 开关（卡片自己用变量）。被拦截的回复不改状态。
  if (!quarantined) {
    final mvu = parseMvuCommands(rawOutput);
    final ops = [
      ...variables.ops,
      ...mvuOps(mvu,
          actorIdsByName: actorIdsByName(ctx.memberIds,
              {if (card != null) sp: card}, input.characterNames)),
    ];
    if (ops.isNotEmpty) {
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals(sessionId)))
          .getSingleOrNull();
      final Object? current = row?.actorState == null
          ? null
          : decodeDict(row!.actorState);
      final settled = settleAdds(current, ops);
      await write(() =>
          writeActorState(db, sessionId, applyStoryOps(current, settled)));
      events?.onActorStateUpdate(settled
          .map((op) => {
                'actor_id': op.actorId,
                'field': op.fieldId,
                'op': op.op.name,
                'value': op.value,
                if (op.reason.isNotEmpty) 'reason': op.reason,
              })
          .toList());
    }
  }

  // 5l.5 内容规则检查（对齐 denova reviewer 的 grep 检查层）。
  // 非阻断——仅记录违规到 provenance 并通知 UI。
  List<Map<String, dynamic>> ruleViolations = const [];
  if (!quarantined && full.isNotEmpty) {
    final rulesJson = input.directorData['content_rules'];
    final rules = rulesJson is List
        ? rulesJson
            .map((e) =>
                e is Map<String, dynamic> ? ContentRule.fromJson(e) : null)
            .whereType<ContentRule>()
            .toList()
        : defaultContentRules();
    final violations = checkContentRules(full, rules);
    if (violations.isNotEmpty) {
      ruleViolations = violations.map((v) => v.toJson()).toList();
      events?.onContentRuleViolations(ruleViolations);
    }
  }

  if (full.isNotEmpty) {
    final provenance = <String, dynamic>{
      'model': modelName,
      // Per-version metadata, committed atomically with its text. Existing
      // provenance JSON/backup format remains compatible; older rows are unknown.
      'generation_status': generationStatus,
      if (input.operationId != null)
        'generation_operation_id': input.operationId,
      if (input.modelSnapshotDigest != null)
        'generation_model_snapshot_digest': input.modelSnapshotDigest,
      if (input.modelOrigin case final origin?) ...{
        'generation_model_origin_operation_id': origin['operation_id'],
        'generation_model_origin_snapshot_digest': origin['snapshot_digest'],
      },
      if (input.directorOperationId != null)
        'director_operation_id': input.directorOperationId,
      'preset': preset.asParams(),
      'worldbook': matched.map((e) => e['keys'] ?? e['content']).toList(),
      'session_worldbook':
          input.matchedSession.map((e) => e['keys'] ?? e['content']).toList(),
      'memories': requestMemories.map((row) => row.id).toList(),
      'global_memories': requestSharedMemories.map((row) => row.id).toList(),
      'character_id': sp,
      if (input.cardRevisionId != null)
        'card_revision_id': input.cardRevisionId,
      'prompt_layers': promptLayersSnapshot(registry),
      // M2-B6 S2：世界书命中解释（元数据，不存 content 全文）。
      'worldbook_explain': wbExplains,
      if (ruleViolations.isNotEmpty) 'content_rule_violations': ruleViolations,
      if (leakWarnings.isNotEmpty) 'leak_warnings': leakWarnings,
      'output_publication_policy': publication.code,
    };

    Future<void> commitAssistantMessage() async {
      // 5m 分支：重新生成时，复用目标消息的 group_id、version+1；否则独立 group
      String? groupId;
      var version = 0;
      var deleted = <Message>[];
      if (replyToMessageId != null) {
        final impact = await readRegenerationImpact(
            db, sessionId, ctx.storyLineId, replyToMessageId);
        if (impact == null) {
          throw Exception('reply target not found');
        }
        final target = impact.target;
        if (target.groupId != null) {
          groupId = target.groupId;
          final siblings = await (db.select(db.messages)
                ..where((t) =>
                    t.sessionId.equals(sessionId) &
                    t.storyLineId.equals(ctx.storyLineId) &
                    t.groupId.equals(groupId!)))
              .get();
          version = siblings.fold<int>(
                  target.version,
                  (highest, row) =>
                      row.version > highest ? row.version : highest) +
              1;
          if (!quarantined) {
            deleted = await _deleteTurnMessages(db, input.commitBuffer,
                impact.truncated, sessionId, ctx.storyLineId);
          }
        } else {
          groupId = replyToMessageId; // 目标无 group 则用它自身 id 作组
          // B17：源消息升级为组首版（同 groupId、version 0），新消息为 version 1，
          // 让 <n/m> 能轮换回原版，而不是把源消息留在组外。
          await _updateTurnMessage(
            db,
            input.commitBuffer,
            id: replyToMessageId,
            sessionId: sessionId,
            storyLineId: ctx.storyLineId,
            values: MessagesCompanion(
              groupId: Value(replyToMessageId),
              version: const Value(0),
              isSelected:
                  quarantined ? const Value(true) : const Value.absent(),
            ),
          );
          version = 1;
        }
      }

      if (replyToMessageId != null && !quarantined) {
        await _updateTurnMessage(
          db,
          input.commitBuffer,
          id: replyToMessageId,
          sessionId: sessionId,
          storyLineId: ctx.storyLineId,
          values: const MessagesCompanion(isSelected: Value(false)),
        );
      }

      await _insertTurnMessage(
        db,
        input.commitBuffer,
        id: assistantId,
        sessionId: sessionId,
        storyLineId: ctx.storyLineId,
        values: MessagesCompanion.insert(
          id: assistantId,
          sessionId: sessionId,
          role: 'assistant',
          characterId: Value(sp),
          content: Value(full),
          modelId: Value(modelName),
          provenance: Value(jsonEncode({
            ...provenance,
            if (input.modelSnapshotDigest != null)
              'generation_model_message_digest': strictModelMessageDigest(
                  sessionId, ctx.storyLineId, assistantId, version, sp, full),
          })),
          groupId: Value(groupId),
          version: Value(version),
          isSelected: Value(replyToMessageId == null || !quarantined),
          storyLineId: Value(ctx.storyLineId),
          visibility: Value(visibility),
          quarantineReason: Value(quarantineReason),
        ),
      );
      if (input.isWorkingCopy) {
        await invalidateDeletedMessageProjections(
            db, sessionId, ctx.storyLineId, deleted,
            historyReplaced: true);
      } else {
        await cleanDeletedMessageReferences(db, deleted, historyReplaced: true);
      }
    }

    // Legacy regeneration changes only this message chain in a short SQL
    // transaction. The coordinator stages these same writes in its buffer.
    if (quarantined) {
      final buffer = input.commitBuffer;
      QuarantineAuditsCompanion audit(int before, int after) => quarantineAudit(
            sessionId: sessionId,
            storyLineId: ctx.storyLineId,
            messageId: assistantId,
            characterId: sp,
            action: QuarantineAction.quarantined,
            reason: quarantineReason,
            before: before,
            after: after,
          );
      if (buffer == null) {
        await write(() => db.transaction(() async {
              final before =
                  await readHistoryRevision(db, sessionId, ctx.storyLineId);
              final after = await withEffectiveHistoryMutation(
                  db, sessionId, ctx.storyLineId, commitAssistantMessage);
              await db
                  .into(db.quarantineAudits)
                  .insert(audit(before, after.revision));
            }));
      } else {
        await commitAssistantMessage();
        buffer.stageQuarantineAudit(audit(0, 0));
      }
    } else if (replyToMessageId != null && input.commitBuffer == null) {
      await write(() => withEffectiveHistoryMutation(
          db, sessionId, ctx.storyLineId, commitAssistantMessage));
    } else {
      await write(commitAssistantMessage);
    }
  }

  // B10 检定双轨：结果落 variant='dice_check' 旁路行（持久化、只进玩家
  // 渲染；上下文读取方按 variant 过滤——骰子数学不进任何模型上下文）。
  // 旁路行不带 provenance/分支（溯源属正文消息）。
  if (diceCheckResultText.isNotEmpty) {
    final diceRowId = newId();
    await write(() => _insertTurnMessage(
          db,
          input.commitBuffer,
          id: diceRowId,
          sessionId: sessionId,
          storyLineId: ctx.storyLineId,
          values: MessagesCompanion.insert(
            id: diceRowId,
            sessionId: sessionId,
            role: 'assistant',
            characterId: Value(sp),
            content: Value(diceCheckResultText),
            variant: const Value('dice_check'),
            storyLineId: Value(ctx.storyLineId),
          ),
        ));
    events?.onDiceResult(sp, diceRowId, diceCheckResultText);
  }

  // A4 内心独白：落 variant='monologue' 旁路行（同一不变式——只进玩家
  // 渲染，不进公开流/任何 agent 上下文；独白是角色自己的视角，泄漏
  // warn 不适用——玩家全知）。
  if (monologueText.isNotEmpty) {
    final monoRowId = newId();
    await write(() => _insertTurnMessage(
          db,
          input.commitBuffer,
          id: monoRowId,
          sessionId: sessionId,
          storyLineId: ctx.storyLineId,
          values: MessagesCompanion.insert(
            id: monoRowId,
            sessionId: sessionId,
            role: 'assistant',
            characterId: Value(sp),
            content: Value(monologueText),
            variant: const Value('monologue'),
            storyLineId: Value(ctx.storyLineId),
          ),
        ));
    events?.onMonologue(sp, monoRowId, monologueText);
  }

  // B9 1a：导演台账落 variant='director_ledger' 旁路行（旧流程导演由
  // 本角色兼任，台账行紧随其发言；无导演更新时不落行）。
  if (directorLedgerJsonText.isNotEmpty) {
    final ledgerRowId = newId();
    await write(() => _insertTurnMessage(
          db,
          input.commitBuffer,
          id: ledgerRowId,
          sessionId: sessionId,
          storyLineId: ctx.storyLineId,
          values: MessagesCompanion.insert(
            id: ledgerRowId,
            sessionId: sessionId,
            role: 'assistant',
            content: Value(directorLedgerJsonText),
            variant: const Value('director_ledger'),
            storyLineId: Value(ctx.storyLineId),
          ),
        ));
    events?.onDirectorLedger(ledgerRowId, directorLedgerJsonText);
  }

  if (streamGate != null && !streamGate.tripped && !quarantined) {
    final tail = streamGate.flush();
    if (tail.isNotEmpty) events?.onToken(sp, tail);
  }
  events?.onSpeakerEnd(sp, assistantId, full);
  if (quarantineReason != null && events is QuarantineTurnEvents) {
    (events as QuarantineTurnEvents)
        .onQuarantined(assistantId, quarantineReason);
  }
  // The UI finalizes the persisted partial bubble before displaying the fault.
  if (streamError != null) events?.onError(streamError);
  if (!quarantined) {
    turnHistory.add({'role': 'assistant', 'content': full, 'character_id': sp});
  }
  return SpeakerResult(
      characterId: sp,
      messageId: assistantId,
      content: full,
      modelName: modelName,
      completed: generationStatus == 'complete',
      visibility: visibility,
      quarantineReason: quarantineReason,
      llm: llm,
      contentRuleViolations: ruleViolations);
}

// ─── 辅助函数 ────────────────────────────────────────────────────────────────

Future<void> _admitDerivedPromptInputs(
  AppDatabase db, {
  required String sessionId,
  required String storyLineId,
  required String speaker,
  required bool strict,
  required List<Memory> memories,
  required List<Memory> sharedMemories,
  required List<ScopedSummaryInput> summaries,
  StrictAgentTurn? strictTurn,
  Future<void> Function()? revalidateFrozenSources,
}) async {
  if (strictTurn == null &&
      memories.isEmpty &&
      sharedMemories.isEmpty &&
      summaries.isEmpty) {
    return;
  }
  await db.transaction(() async {
    await strictTurn?.revalidate(db);
    await revalidateFrozenSources?.call();
    final session = await (db.select(db.conversations)
          ..where((row) => row.id.equals(sessionId)))
        .getSingleOrNull();
    if (session == null ||
        !memoryStoryLineExists(session, storyLineId) ||
        !memoryMemberIds(session).contains(speaker)) {
      throw StateError('derived prompt input lost its session authorization');
    }
    await assertMemoryInjectionValid(db, memories,
        sessionId: sessionId,
        storyLineId: storyLineId,
        privateOwnerId: speaker,
        strict: strict);
    await assertMemoryInjectionValid(db, sharedMemories,
        sessionId: null,
        characterId: speaker,
        excludeSessionId: sessionId,
        strict: strict);
    for (final summary in summaries) {
      await assertScopedSummaryInputValid(db, summary);
    }
  });
}

/// 卡显示名：归一化卡顶层 `name` 优先；兼容未归一化的 V3 包裹形 `data.name`；
/// 都没有回 [fallback]。调用方不得再直读 `card['data']['name']`
/// （入库卡已压平，嵌套路径恒空——P3-1：reviewer 曾因此永远拿到空名）。
String cardDisplayName(Map<String, dynamic>? card, [String fallback = '']) {
  final top = card?['name']?.toString() ?? '';
  if (top.isNotEmpty) return top;
  final data = card?['data'];
  final nested = data is Map ? data['name']?.toString() ?? '' : '';
  return nested.isNotEmpty ? nested : fallback;
}

String resolveCharacterModelName(
    GenerationContext ctx, Map<String, dynamic>? card, String defaultProvider) {
  if (ctx.modelOverride != null && ctx.modelOverride!.isNotEmpty) {
    return ctx.modelOverride!;
  }
  final modelId = card?['default_model_id']?.toString();
  if (modelId != null && modelId.isNotEmpty) return modelId;
  return defaultProvider;
}

/// 预设回落链：全局参数 → 角色卡 preset → 会话覆盖（会话在调用方 applyTo）。
/// 全局参数从 KeyStore 读取（用户在「模型配置」页设置的 temperature/top_p/max_tokens）。
Future<Preset> _resolvePreset(Map<String, dynamic>? card) async {
  // 1. 全局参数作为基础
  Preset base = defaultPreset;
  try {
    final globalJson = await KeyStore.readGlobalParams();
    if (globalJson.isNotEmpty) {
      final m = jsonDecode(globalJson) as Map<String, dynamic>;
      base = Preset(
        temperature:
            (m['temperature'] as num?)?.toDouble() ?? defaultPreset.temperature,
        topP: (m['top_p'] as num?)?.toDouble() ?? defaultPreset.topP,
        maxTokens:
            (m['max_tokens'] as num?)?.toInt() ?? defaultPreset.maxTokens,
      );
    }
  } catch (e) {
    logSwallowed('_resolvePreset(全局参数)', e, redact: true); // T2-15
  }

  // 2. 角色卡 preset 覆盖全局
  if (card != null && card['preset'] is Map) {
    try {
      final cardPreset =
          Preset.fromJson(card['preset'] as Map<String, dynamic>);
      // 只有卡里显式设置的字段才覆盖
      final cardMap = card['preset'] as Map<String, dynamic>;
      return base.copyWith(
        temperature: cardMap.containsKey('temperature')
            ? cardPreset.temperature
            : base.temperature,
        topP: cardMap.containsKey('top_p') ? cardPreset.topP : base.topP,
        maxTokens: cardMap.containsKey('max_tokens')
            ? cardPreset.maxTokens
            : base.maxTokens,
        frequencyPenalty: cardMap.containsKey('frequency_penalty')
            ? cardPreset.frequencyPenalty
            : base.frequencyPenalty,
        presencePenalty: cardMap.containsKey('presence_penalty')
            ? cardPreset.presencePenalty
            : base.presencePenalty,
      );
    } catch (e) {
      logSwallowed('_resolvePreset(角色卡 preset)', e, redact: true); // T2-15
    }
  }
  return base;
}

/// M2-B5 X光片：registry 各段快照（元数据，不存全文防 provenance 膨胀）。
/// 空段已由 collectRelative/collectInChat 省略；按 order 排序；全文调试时重算。
/// 一条历史消息过一遍提示词层（promptOnly）的正则：玩家的话按玩家输入，
/// 角色的话按 AI 输出。返回新的消息，原消息不改。
Map<String, dynamic> _promptRegexed(
    Map<String, dynamic> message, List<Map<String, dynamic>> scripts,
    {required int depth, required MacroContext macros}) {
  final role = message['role'];
  final placement = switch (role) {
    'user' => 'user_input',
    'assistant' => 'ai_output',
    _ => null,
  };
  final content = message['content'];
  if (placement == null || content is! String || content.isEmpty) {
    return message;
  }
  final next = applyRegexScripts(content, scripts,
      placement: placement,
      layers: const {RegexLayer.prompt},
      depth: depth,
      macros: macros);
  return identical(next, content) || next == content
      ? message
      : {...message, 'content': next};
}

List<Map<String, dynamic>> promptLayersSnapshot(PromptRegistry registry) {
  final segs = [...registry.collectRelative(), ...registry.collectInChat()];
  segs.sort((a, b) => a.order.compareTo(b.order));
  return [
    for (final s in segs)
      {
        'identifier': s.identifier,
        'order': s.order,
        'position': s.position,
        'depth': s.depth,
        'chars': s.content.runes.length,
      },
  ];
}

LLMParams _toParams(Preset p,
        {ReasoningLevel? reasoning,
        bool bodyMode = false,
        bool requireStreamTerminal = false}) =>
    LLMParams(
      temperature: p.temperature,
      topP: p.topP,
      maxTokens: p.maxTokens,
      frequencyPenalty: p.frequencyPenalty,
      presencePenalty: p.presencePenalty,
      stop: p.stop,
      reasoningBudgetTokens: reasoning?.budgetTokens,
      bodyMode: bodyMode,
      requireStreamTerminal: requireStreamTerminal,
    );

/// 从 JSON 构建游戏引擎 prompt（轻量 wrapper，避免依赖 game_engine.dart 的 GameEngineConfig 类）。
String buildGameEnginePromptFromJson(Map<String, dynamic> json,
    {String? directorVisiblePrompt}) {
  if (json.isEmpty) return '';
  final config = GameEngineConfig.fromJson(json);
  return buildGameEnginePrompt(config,
      directorVisiblePrompt: directorVisiblePrompt);
}

Future<void> _insertTurnMessage(
  AppDatabase db,
  TurnCommitBuffer? buffer, {
  required String id,
  required String sessionId,
  required String storyLineId,
  required MessagesCompanion values,
}) async {
  if (buffer != null) {
    buffer.insertMessage(
      id: id,
      sessionId: sessionId,
      storyLineId: storyLineId,
      values: values,
    );
    return;
  }
  await withEffectiveHistoryMutation(db, sessionId, storyLineId, () async {
    await db.into(db.messages).insert(values);
  });
}

Future<void> _updateTurnMessage(
  AppDatabase db,
  TurnCommitBuffer? buffer, {
  required String id,
  required String sessionId,
  required String storyLineId,
  required MessagesCompanion values,
}) async {
  if (buffer != null) {
    buffer.updateMessage(
      id: id,
      sessionId: sessionId,
      storyLineId: storyLineId,
      values: values,
    );
    return;
  }
  await withEffectiveHistoryMutation(db, sessionId, storyLineId, () async {
    await (db.update(db.messages)
          ..where((t) =>
              t.id.equals(id) &
              t.sessionId.equals(sessionId) &
              t.storyLineId.equals(storyLineId)))
        .write(values);
  });
}

Future<List<Message>> _deleteTurnMessages(
  AppDatabase db,
  TurnCommitBuffer? buffer,
  List<Message> messages,
  String sessionId,
  String storyLineId,
) async {
  if (messages.isEmpty) return [];
  if (buffer != null) {
    for (final row in messages) {
      buffer.deleteMessage(
        id: row.id,
        sessionId: sessionId,
        storyLineId: storyLineId,
      );
    }
    return [];
  }
  var deleted = <QueryRow>[];
  await withEffectiveHistoryMutation(db, sessionId, storyLineId, () async {
    deleted = await db.customWriteReturning(
      'DELETE FROM messages WHERE session_id = ? AND story_line_id = ? '
      'AND id IN (SELECT value FROM json_each(?)) RETURNING *',
      variables: [
        Variable.withString(sessionId),
        Variable.withString(storyLineId),
        Variable.withString(jsonEncode(messages.map((row) => row.id).toList())),
      ],
      updates: {db.messages},
      updateKind: UpdateKind.delete,
    );
  });
  return deleted.map((row) => db.messages.map(row.data)).toList();
}
