// 聊天生成编排（翻译自 Python app/routers/chat.py _handle_user）。
//
// 与 Python 版差异：不再依赖 WebSocket，事件通过 [GenerationEvents] 回调
// 暴露给 UI 订阅；会话/消息/卡从 drift 读。
//
// 流程：
// 1. 存用户消息
// 2. 加载会话 → 规划发言人 → 更新 rotation_index
// 3. 会话书扫描（每轮一次，独立 sticky/cooldown state 持久化）
// 4. 向量记忆检索
// 5. 逐角色：runCharacterTurn（单角色完整一轮，见 character_turn.dart）
// 6. 记忆摄入 + 摘要回收 + 动态记忆
//
// GenerationContext / GenerationEvents / SpeakerResult 定义在 character_turn.dart
// （C4 拆文件时随单角色一轮逻辑迁出），本文件通过 export 保持对外兼容。
library;

import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';

import 'package:drift/drift.dart' hide GenerationContext;

import '../db/app_database.dart';
import '../effective_history.dart';
import '../embed.dart';
import '../llm/llm.dart';
import '../llm/model_registry.dart';
import '../llm/resolve.dart' show parseModel, resolveLlm;
import '../memory_dynamic.dart';
import '../memory_vec.dart';
import '../scoped_summary.dart';
import '../util.dart';
import '../session_contract.dart';
import '../worldbook.dart';
import '../agent/director_agent.dart';
import '../agent/gateway.dart';
import '../agent/tool.dart';
import '../agent/projection.dart';
import '../agent/tools/builtin_readonly.dart';
import 'character_turn.dart';
import 'director.dart';
import '../multi_character.dart'; // 阶段 5 主持席位
import 'director_batch.dart';
import 'director_memory.dart'; // C12 导演梗概检查点
import 'relationships.dart'; // M2-B2 T2 关系系统（规则兜底评估，只读公开流）
import 'context_truncate.dart';
import 'game_engine_store.dart';
import 'isolation.dart'; // 剧场模式 A5：导演侧隔离 needle
import 'regeneration_impact.dart';
import 'reviewer.dart';
import 'speaker_planner.dart';
import 'strict_turn_models.dart';
import 'worldbook_scope.dart';
import 'worldbook_snapshot.dart';
import '../state/actor_state.dart';
import '../state/story_variables.dart';
import 'story_line.dart'; // defaultStoryLineId + decodeStoryLineState
import '../turn_coordinator.dart';
import '../turn_snapshot.dart';
import '../turn_commit_buffer.dart';
import '../turn_repository.dart';
import '../turn_working_copy.dart';
import '../prompt.dart';
import '../persona.dart';
import '../regex.dart';
import '../services/persona_store.dart';

export 'character_turn.dart'
    show
        DirectorBatchEvents,
        EmptyReplyReason,
        GenerationEvents,
        QuarantineTurnEvents,
        SpeakerResult,
        cardDisplayName;

int resolveWorldbookMatchIndex(
    List<Map<String, dynamic>> entries, Map<String, dynamic> entry) {
  final direct = entries.indexOf(entry);
  if (direct >= 0) return direct;
  final source = entry['_worldbook_id'];
  final entryId = entry['_entry_id'];
  final bySource = [
    for (var index = 0; index < entries.length; index++)
      if (source != null &&
          entryId != null &&
          entries[index]['_worldbook_id'] == source &&
          entries[index]['_entry_id'] == entryId)
        index,
  ];
  if (bySource.length == 1) {
    // 两个来源键都在且恰好一条复合键命中时，正文也必须相同；否则拒绝，不回落 uid。
    if (entries[bySource.single]['content'] != entry['content']) {
      developer.log('worldbook matched entry source is ambiguous or missing',
          name: 'muse.worldbook');
      throw const WorldbookScopeException();
    }
    return bySource.single;
  }
  if (source != null || entryId != null) {
    developer.log('worldbook matched entry source is ambiguous or missing',
        name: 'muse.worldbook');
    throw const WorldbookScopeException();
  }
  final uid = entry['uid'] ?? entry['id'];
  final legacy = [
    for (var index = 0; index < entries.length; index++)
      if (uid != null &&
          (entries[index]['uid'] ?? entries[index]['id']) == uid &&
          entries[index]['content'] == entry['content'])
        index,
  ];
  if (legacy.length == 1) return legacy.single;
  developer.log('worldbook matched entry source is ambiguous or missing',
      name: 'muse.worldbook');
  throw const WorldbookScopeException();
}

/// 处理一轮用户消息。
///
/// [cards] characterId → 卡 JSON（避免重复查库，调用方预加载）。
/// [events] 事件回调（可空，如仅测试不用）。
/// [defaultProvider] 默认 provider:model（对应 Python settings.default_provider）。
/// [summaryThreshold] 摘要触发阈值（对应 settings.chat.summary_threshold）。
/// [cancelToken] 中断当前 LLM 流并跳过后续发言人/导演/审查/摘要。
/// legacy 路径保留部分正文；coordinator 在提交前取消会撤回整轮暂存结果。
/// 返回 legacy 发言者结果，或 coordinator 已成功提交的非空发言者结果。
Future<List<SpeakerResult>> handleUser(
  AppDatabase db, {
  required String sessionId,
  required String content,
  String? speakerOverride,
  required Map<String, Map<String, dynamic>> cards,
  Map<String, String> characterNames = const {},
  GenerationEvents? events,
  Embedder? embedder,
  String defaultProvider = 'mock',
  String? replyToMessageId,
  // 继续写：接着 replyToMessageId 这条消息往下写，存成它的新版本。
  bool extendMessage = false,
  String? directorOperationId,
  bool directorRetry = false,
  bool skipUserSave = false,
  bool userAlreadySaved = false,
  String? savedUserMessageId,
  String? onlySpeakerId,
  bool requireActiveStoryLine = false,
  int summaryThreshold = 20,
  int summaryTail = 12,
  int summaryMaxTokens = 1500,
  double summaryTemperature = 0.3,
  String storyLineId = defaultStoryLineId,
  ReviewerConfig reviewerConfig = const ReviewerConfig(),
  PromptProjectionMode promptProjection = PromptProjectionMode.legacy,
  OutputPublicationPolicy? outputPublicationPolicy,
  CancelToken? cancelToken,
  TurnCoordinator? turnCoordinator,
  String? runId,
  String? attemptId,
  Map<String, String>? expectedBindings,
  StrictSessionAllowed? strictSessionAllowed,
  StrictTurnModels? strictModels,
  // W2-1b-R2：世界书 probability 掷骰的可注入随机源（测试用，需可计数）。
  // 默认 null → scanWorldbook 内部 Random()，生产/Release 行为不变。
  Random? worldbookRandom,
  TurnRecoveryFaultHook? recoveryFaultHook,
}) async {
  enterSessionGeneration(db, sessionId);
  try {
    if ((strictSessionAllowed != null && turnCoordinator == null) ||
        (strictModels != null && strictSessionAllowed == null)) {
      throw const TurnRepositoryScopeException(
          'strict generation requires a coordinator');
    }
    final session = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .getSingleOrNull();
    if (session != null) {
      if (strictSessionAllowed == null && session.isolationMode == 'strict') {
        throw strictRolloutRevoked;
      }
    }
    if (expectedBindings != null && session != null) {
      final actual = activeBindings(session);
      if (actual.length != expectedBindings.length ||
          actual.entries.any((e) => expectedBindings[e.key] != e.value)) {
        throw StateError('会话资料版本已变化，请刷新后重试');
      }
    }
    if (session != null && session.memoryScope == 'independent') {
      activeBindings(session);
    }
    if (session?.memberRevisions != null) {
      final resolved = <String, Map<String, dynamic>>{};
      for (final id in decodeStrList(session!.memberIds)) {
        resolved[id] = await boundCard(db, sessionId, id);
      }
      cards = resolved;
    }
    // 改写层：玩家消息保存前按角色卡里的玩家输入脚本改原文。
    if (!skipUserSave && !userAlreadySaved) {
      content = rewriteUserInput(content, cards, await readPlayerPersona());
    }
    if (turnCoordinator == null) {
      return await _handleUserLegacy(
        db,
        sessionId: sessionId,
        content: content,
        speakerOverride: speakerOverride,
        cards: cards,
        characterNames: characterNames,
        events: events,
        embedder: embedder,
        defaultProvider: defaultProvider,
        replyToMessageId: replyToMessageId,
        extendMessage: extendMessage,
        directorOperationId: directorOperationId,
        directorRetry: directorRetry,
        skipUserSave: skipUserSave,
        userAlreadySaved: userAlreadySaved,
        savedUserMessageId: savedUserMessageId,
        onlySpeakerId: onlySpeakerId,
        requireActiveStoryLine: requireActiveStoryLine,
        summaryThreshold: summaryThreshold,
        summaryTail: summaryTail,
        summaryMaxTokens: summaryMaxTokens,
        summaryTemperature: summaryTemperature,
        storyLineId: storyLineId,
        reviewerConfig: reviewerConfig,
        promptProjection: promptProjection,
        outputPublicationPolicy: outputPublicationPolicy,
        cancelToken: cancelToken,
        worldbookRandom: worldbookRandom,
      );
    }

    if (!identical(db, turnCoordinator.repository.db)) {
      throw const TurnRepositoryScopeException(
          'generation and coordinator must use the same database instance');
    }

    // Resolve the active line before capture so the coordinator's immutable
    // scope is the same line that the legacy handler will read.
    var coordinatorStoryLineId = storyLineId;
    Conversation? coordinatorConvRow;
    if (storyLineId == defaultStoryLineId || requireActiveStoryLine) {
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals(sessionId)))
          .getSingleOrNull();
      if (row != null) {
        coordinatorConvRow = row;
        final active = decodeStoryLineState(row.storyLines).currentId;
        if (requireActiveStoryLine && active != storyLineId) {
          throw const TurnRepositoryScopeException('active story line changed');
        }
        if (!requireActiveStoryLine) coordinatorStoryLineId = active;
      }
    }
    coordinatorConvRow ??= await (db.select(db.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .getSingleOrNull();
    // 会话缺失时不提前 return：保持既有 coordinator 生命周期——run 由
    // coordinator 建立、capture 抛 scope 失败、run 记 failed/scope_violation
    //（turn_business_atomic_acceptance_test 锁定该语义）。快照恢复对
    // 缺失会话自然抛 WorldbookScopeException，不改变错误面。
    // W2-1b-R1（E11/Q6）：coordinator 重试在 capture 之前完成快照恢复——
    // 恢复轮的世界书物料以该逻辑操作（operation_id／原始锚）已持久化的
    // 快照为唯一依据，capture 不再实时解析世界书，也不与当前挂载比对；
    // 源书已删除或卸载仍可恢复。runId/attemptId 只是执行身份；无法唯一
    // 确定原操作时在此安全拒绝（零 HTTP），不退回实时解析。新操作（新
    // 回合／重新生成）不恢复，仍按当前授权解析。
    // 会话缺失时 capture 会按既有语义抛 scope 失败；快照恢复前置仅需在
    // 会话存在时执行（缺失会话不可能有可恢复快照）。
    final (preSnapshot, preUserRowId) = coordinatorConvRow == null
        ? (null, null)
        : strictModels != null
            ? (
                strictModels.retryRunId == null
                    ? null
                    : await strictModels.recoverWorldbooks(
                        coordinatorConvRow, coordinatorStoryLineId),
                null
              )
            : await _resolveTurnSnapshotForRequest(
                db,
                db,
                sessionId: sessionId,
                effectiveStoryLineId: coordinatorStoryLineId,
                convRow: coordinatorConvRow,
                directorOperationId: directorOperationId,
                directorRetry: directorRetry,
                skipUserSave: skipUserSave,
                userAlreadySaved: userAlreadySaved,
                replyToMessageId: replyToMessageId,
              );
    final commitBuffer = TurnCommitBuffer(
      sessionId: sessionId,
      storyLineId: coordinatorStoryLineId,
      strictAgent: strictSessionAllowed == null
          ? null
          : StrictAgentTurn(
              sessionId, coordinatorStoryLineId, strictSessionAllowed),
    );
    // Lease loss must close the same provider token even for callers that did
    // not supply UI cancellation. The feature-off producer keeps its contract.
    final coordinatorCancel = cancelToken ?? CancelToken();
    return await turnCoordinator.run(
      sessionId: sessionId,
      storyLineId: coordinatorStoryLineId,
      runId: runId,
      attemptId: attemptId,
      events: events,
      cancelToken: coordinatorCancel,
      commitBuffer: commitBuffer,
      // Provisional text is still delivered to the player. The journal must
      // not retain an unclassified candidate, even if the attempt fails.
      persistProvisionalText: commitBuffer.strictAgent == null &&
          (outputPublicationPolicy == OutputPublicationPolicy.warnAndPublish ||
              outputPublicationPolicy == null),
      produce: (producerEvents) async {
        final workingCopy = await TurnWorkingCopy.capture(
          db,
          sessionId: sessionId,
          storyLineId: coordinatorStoryLineId,
          cards: cards,
          speakerOverride: speakerOverride,
          recoveredSnapshot: preSnapshot,
        );
        try {
          if (preSnapshot != null && strictModels != null) {
            final row = await (db.select(db.generationWorldbookSnapshots)
                  ..where((t) => t.id.equals(preSnapshot.id)))
                .getSingle();
            await workingCopy.db
                .into(workingCopy.db.generationWorldbookSnapshots)
                .insert(row.toCompanion(false));
          }
          final results = await _handleUserLegacy(
            workingCopy.db,
            snapshotDb: db,
            preResolvedSnapshot: preSnapshot,
            preResolvedWorldbookScope: workingCopy.worldbookScope,
            preResolvedUserRowId: preUserRowId,
            snapshotPreResolved: true,
            sessionId: sessionId,
            content: content,
            speakerOverride: speakerOverride,
            cards: workingCopy.cards,
            characterNames: characterNames,
            events: producerEvents,
            embedder: embedder,
            defaultProvider: defaultProvider,
            replyToMessageId: replyToMessageId,
            extendMessage: extendMessage,
            directorOperationId: directorOperationId,
            directorRetry: directorRetry,
            skipUserSave: skipUserSave,
            userAlreadySaved: userAlreadySaved,
            savedUserMessageId: savedUserMessageId,
            onlySpeakerId: onlySpeakerId,
            requireActiveStoryLine: requireActiveStoryLine,
            summaryThreshold: summaryThreshold,
            summaryTail: summaryTail,
            summaryMaxTokens: summaryMaxTokens,
            summaryTemperature: summaryTemperature,
            storyLineId: coordinatorStoryLineId,
            reviewerConfig: reviewerConfig,
            promptProjection: commitBuffer.strictAgent == null
                ? promptProjection
                : PromptProjectionMode.projected,
            strictTurn: commitBuffer.strictAgent,
            outputPublicationPolicy: commitBuffer.strictAgent == null
                ? outputPublicationPolicy
                : OutputPublicationPolicy.quarantineOnHit,
            strictModels: strictModels,
            workingCopy: workingCopy,
            cancelToken: coordinatorCancel,
            isolateTruncator: true,
            requireStreamTerminal: true,
            worldbookRandom: worldbookRandom,
            recoveryFaultHook: recoveryFaultHook,
          );
          // Empty replies stop production before a patch is needed. The
          // coordinator still owns the failure receipt and stream retraction.
          if (!results.any((result) => result.emptyReplyReason != null)) {
            commitBuffer.attachBusinessPatch(await workingCopy.freeze(
                stageWorldbookSnapshot: commitBuffer.strictAgent != null,
                strictAgent: commitBuffer.strictAgent));
          }
          return results;
        } finally {
          await workingCopy.close();
        }
      },
    );
  } finally {
    leaveSessionGeneration(db, sessionId);
  }
}

/// W2-1b-R1：请求的快照恢复决策（与 `_handleUserLegacy` 内联逻辑同源）。
/// [anchorDb] 提供消息锚读取（legacy＝业务库；coordinator＝真实库，在
/// capture 之前调用，两者内容一致），[snapshotDb] 为快照表所在库。
/// 返回 (快照, 用户行锚)；任何拒绝在返回前抛 [WorldbookSnapshotException]
/// （零 HTTP）。coordinator 路径在 capture 前调用本函数，使恢复轮的
/// 世界书物料以持久快照为唯一依据（E11/Q6：源书已删除或卸载仍可恢复）。
Future<(TurnWorldbookSnapshot?, String?)> _resolveTurnSnapshotForRequest(
  AppDatabase anchorDb,
  AppDatabase snapshotDb, {
  required String sessionId,
  required String effectiveStoryLineId,
  required Conversation convRow,
  String? directorOperationId,
  bool directorRetry = false,
  bool skipUserSave = false,
  bool userAlreadySaved = false,
  String? replyToMessageId,
}) async {
  if (directorRetry) {
    final snapshot = await TurnWorldbookSnapshot.recover(
      snapshotDb,
      sessionId: sessionId,
      storyLineId: effectiveStoryLineId,
      expectedNovelId: convRow.novelId,
      expectedBindings: activeBindings(convRow),
      operationId: directorOperationId,
      targetMessageId: replyToMessageId,
      reusesUser: skipUserSave || userAlreadySaved,
    );
    return (snapshot, null);
  }
  if (!(userAlreadySaved ||
      (skipUserSave &&
          directorOperationId == null &&
          replyToMessageId == null))) {
    return (null, null);
  }
  final lastUser = await (anchorDb.select(anchorDb.messages)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.storyLineId.equals(effectiveStoryLineId) &
            t.role.equals('user') &
            t.variant.isNull())
        ..orderBy([
          (t) => OrderingTerm.desc(t.createdAt),
          (_) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
        ])
        ..limit(1))
      .get();
  final savedUserRowId = lastUser.isEmpty ? null : lastUser.single.id;
  if (savedUserRowId == null) return (null, null);
  final adoption = await TurnWorldbookSnapshot.adoptByUserMessage(
    snapshotDb,
    sessionId: sessionId,
    storyLineId: effectiveStoryLineId,
    userMessageId: savedUserRowId,
    expectedNovelId: convRow.novelId,
    expectedBindings: activeBindings(convRow),
  );
  if (adoption.snapshot == null &&
      !adoption.hadCandidates &&
      skipUserSave &&
      !userAlreadySaved) {
    // 低层 reusesUser 续作且同锚完全没有候选快照：若最后用户行之后尚无
    // 公开 assistant 回复，这是 W2-1b 之前（或持久化之前）中断的操作，
    // 无法证明内容与授权未变 → 拒绝并提示重新生成，不回填、不冒充恢复。
    // 候选存在但仅成员绑定不同（成员刷新/替换）不在此列——按新操作继续。
    final rows = await (anchorDb.select(anchorDb.messages)
          ..where((t) =>
              t.sessionId.equals(sessionId) &
              t.storyLineId.equals(effectiveStoryLineId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.createdAt),
            (_) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
          ]))
        .get();
    final lastUserIndex = rows.lastIndexWhere((m) => m.id == savedUserRowId);
    final hasReply = rows
        .skip(lastUserIndex + 1)
        .any((m) => m.role == 'assistant' && isEffectiveHistoryMessage(m));
    if (!hasReply) throw const WorldbookSnapshotException();
  }
  return (adoption.snapshot, savedUserRowId);
}

/// Existing generation implementation. Keep this path intact while the
/// coordinator is rolled out behind [handleUser]'s optional boundary.
enum TurnRecoveryFaultPoint {
  snapshotPersisted,
  scanBeforePrepare,
  preparedBeforeCharacterHttp,
}

typedef TurnRecoveryFaultHook = Future<void> Function(
  TurnRecoveryFaultPoint point,
  AppDatabase db,
  AppDatabase snapshotDb,
  TurnCommitBuffer? commitBuffer,
);

Future<void> _recoverTurnFault(
  TurnRecoveryFaultPoint point,
  AppDatabase db,
  AppDatabase snapshotDb,
  TurnCommitBuffer? commitBuffer,
  TurnRecoveryFaultHook? hook,
) async {
  if (hook != null) await hook(point, db, snapshotDb, commitBuffer);
}

Future<List<SpeakerResult>> _handleUserLegacy(
  AppDatabase db, {
  AppDatabase? snapshotDb,
  TurnWorldbookSnapshot? preResolvedSnapshot,
  GenerationWorldbookScope? preResolvedWorldbookScope,
  String? preResolvedUserRowId,
  bool snapshotPreResolved = false,
  required String sessionId,
  required String content,
  String? speakerOverride,
  required Map<String, Map<String, dynamic>> cards,
  Map<String, String> characterNames = const {},
  GenerationEvents? events,
  Embedder? embedder,
  String defaultProvider = 'mock',
  String? directorOperationId,
  bool directorRetry = false,
  String? replyToMessageId, // 重新生成：复用该消息的 group_id 生成新版本
  bool extendMessage = false, // 继续写：接着目标消息往下写，存成它的新版本
  bool skipUserSave = false, // 重新生成时不重复存用户消息
  bool userAlreadySaved = false, // 开场事务已存首句，仍按普通玩家回合处理
  String? savedUserMessageId,
  String? onlySpeakerId,
  bool requireActiveStoryLine = false,
  int summaryThreshold = 20,
  int summaryTail = 12,
  int summaryMaxTokens = 1500,
  double summaryTemperature = 0.3,
  String storyLineId = defaultStoryLineId, // 当前活跃故事线
  ReviewerConfig reviewerConfig = const ReviewerConfig(),
  PromptProjectionMode promptProjection = PromptProjectionMode.legacy,
  CancelToken? cancelToken,
  TurnCommitBuffer? commitBuffer,
  TurnWorkingCopy? workingCopy,
  StrictAgentTurn? strictTurn,
  OutputPublicationPolicy? outputPublicationPolicy,
  StrictTurnModels? strictModels,
  bool isolateTruncator = false,
  bool requireStreamTerminal = false,
  // W2-1b-R2：世界书 probability 掷骰的可注入随机源（测试用）。默认 null
  // → scanWorldbook 内部 Random()，生产/Release 行为不变。
  Random? worldbookRandom,
  TurnRecoveryFaultHook? recoveryFaultHook,
}) async {
  final emb = embedder ?? LocalHashEmbedder();
  Future<T> write<T>(Future<T> Function() operation) => workingCopy == null
      ? legacyGenerationWrite(db, sessionId, operation)
      : operation();
  // W2-1b：coordinator 生产者运行在一次性工作副本库上，快照必须落（并读）
  // 真实库，attempt 被丢弃后同操作重试仍可恢复。
  final turnSnapshotDb = snapshotDb ?? db;

  // 状态随楼层：重新生成从目标之前那一层的快照开始，继续写从目标自己的快照
  // 开始。只改工作副本：回合失败时随副本丢弃，提交时和新版本一起落库。
  // 旧的直写路径没有这一步（TURN_COMMIT_CONTRACT §4）。
  if (workingCopy != null && replyToMessageId != null) {
    await rewindStateForVersion(db, sessionId, storyLineId, replyToMessageId,
        inclusive: extendMessage);
  }

  // 2) 加载会话 + 规划发言人（先读 convRow 以确定 effectiveStoryLineId）
  final convRow = await (db.select(db.conversations)
        ..where((t) => t.id.equals(sessionId)))
      .getSingleOrNull();
  if (convRow == null) {
    events?.onError('session not found');
    // 附录-2：提前 return 也触发 onDone，与「最终仍触发 onDone」语义一致
    // （UI 依赖 onDone 复位生成中状态，否则错误路径后 spinner 卡住）。
    events?.onDone();
    return [];
  }
  // 从 story_lines 列读当前活跃故事线（若未传则用 DB 里的 currentId）
  final slState = decodeStoryLineState(convRow.storyLines);
  if (requireActiveStoryLine && slState.currentId != storyLineId) {
    throw const TurnRepositoryScopeException('active story line changed');
  }
  final effectiveStoryLineId =
      !requireActiveStoryLine && storyLineId == defaultStoryLineId
          ? slState.currentId
          : storyLineId;

  // W2-1b：续作既有操作（directorRetry）时按持久快照恢复本轮世界书物料；
  // userAlreadySaved（重启续跑已保存的用户行）与「未携带操作身份的低层
  // reusesUser 续作」（skipUserSave 且无操作 ID／目标，对应
  // DirectorBatch.resolve 的 reusesUser 路径）先尝试采纳最后用户行的既有
  // 快照；其余情形 live resolve 并在扫描点创建新快照。控制器「继续故事」
  // 与重新生成始终携带新操作 ID，不进采纳分支（新一轮）。恢复失败在用户
  // 消息写入与任何模型 HTTP 之前拒绝（零 HTTP）。
  TurnWorldbookSnapshot? turnSnapshot;
  GenerationWorldbookScope worldbookScope;
  String? savedUserRowId;
  if (snapshotPreResolved) {
    turnSnapshot = preResolvedSnapshot;
    savedUserRowId = preResolvedUserRowId;
    worldbookScope = turnSnapshot?.buildScope() ??
        preResolvedWorldbookScope ??
        await GenerationWorldbookScope.resolve(db, sessionId);
  } else {
    final resolved = await _resolveTurnSnapshotForRequest(
      db,
      turnSnapshotDb,
      sessionId: sessionId,
      effectiveStoryLineId: effectiveStoryLineId,
      convRow: convRow,
      directorOperationId: directorOperationId,
      directorRetry: directorRetry,
      skipUserSave: skipUserSave,
      userAlreadySaved: userAlreadySaved,
      replyToMessageId: replyToMessageId,
    );
    turnSnapshot = resolved.$1;
    savedUserRowId = resolved.$2;
    worldbookScope = turnSnapshot?.buildScope() ??
        await GenerationWorldbookScope.resolve(db, sessionId);
  }
  if (turnSnapshot?.formatVersion == 2) {
    cards = {
      for (final entry in cards.entries)
        entry.key: turnSnapshot!.cardForGeneration(entry.key, entry.value)
    };
  }
  var logicalOperationId = strictModels?.operationId ??
      turnSnapshot?.operationId ??
      directorOperationId ??
      newId();
  final ctx = GenerationContext.fromConversation(convRow).copyWith(
    storyLineId: effectiveStoryLineId,
  );
  if (onlySpeakerId != null && !ctx.memberIds.contains(onlySpeakerId)) {
    throw const TurnRepositoryScopeException(
        'retry speaker is not a session member');
  }
  if (onlySpeakerId != null && replyToMessageId != null) {
    final target = await (db.select(db.messages)
          ..where((t) =>
              t.id.equals(replyToMessageId) &
              t.sessionId.equals(sessionId) &
              t.storyLineId.equals(effectiveStoryLineId) &
              t.visibility.equals('public')))
        .getSingleOrNull();
    if (target == null || target.characterId != onlySpeakerId) {
      throw const TurnRepositoryScopeException(
          'regeneration target speaker mismatch');
    }
  }

  // 会话级滞回截断器（跨轮复用，保持前缀稳定 → 缓存命中率）。
  // 上下文窗口：会话显式设置优先，否则按会话模型从注册表自动推断（缺省 8192）。
  final sessionModel = ctx.modelOverride ?? defaultProvider;
  var contextWindow =
      ctx.params.contextWindow ?? resolveContextWindow(sessionModel);
  if (!isolateTruncator) {
    final existingTruncator = _truncators[sessionId];
    if (existingTruncator == null ||
        existingTruncator.maxContextTokens != contextWindow) {
      _rememberTruncator(sessionId, contextWindow);
    }
  }
  final truncator = isolateTruncator
      ? ContextTruncate(maxContextTokens: contextWindow)
      : _truncators[sessionId]!;

  // 找上一个发言者
  // 有效版本：与正文历史投影（见下方 turnHistory）同口径——无 group 的独立消息
  // 全部保留（含 isSelected=false），有 group 的只保留选中版本；未选旧版不参与
  // 发言者推断。同秒并列按 rowid 降序（与消息插入/展示顺序契约一致），不只靠时间。
  final lastMsgs = await (db.select(db.messages)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.role.equals('assistant') &
            t.storyLineId.equals(effectiveStoryLineId) &
            t.visibility.equals('public') &
            t.variant.isNull() & // B10：只渲染旁路行不参与发言者推断
            (t.groupId.isNull() |
                t.groupId.equals('') |
                t.isSelected.equals(true)))
        ..orderBy([
          (t) => OrderingTerm.desc(t.createdAt),
          (_) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
        ])
        ..limit(1))
      .get();
  final lastSpeaker = lastMsgs.isNotEmpty ? lastMsgs.first.characterId : null;

  // 最近用户消息后的发言者（pooled 策略）
  final spokenSinceUser =
      await _spokenSinceUserSet(db, sessionId, effectiveStoryLineId);

  // The speaker plan uses only the original history and frozen turn inputs.
  final plan = onlySpeakerId != null
      ? (speakers: [onlySpeakerId], newRotationIndex: ctx.rotationIndex)
      : planSpeakers(
          strategy: ctx.speakerStrategy,
          members: ctx.memberIds,
          speakerOverride: speakerOverride,
          userContent: content,
          lastSpeaker: lastSpeaker,
          cards: cards,
          rotationIndex: ctx.rotationIndex,
          autoContinue: ctx.autoContinue,
          spokenSinceUser: spokenSinceUser,
          hostId: hostMemberId(ctx.memberIds, cards),
        );
  final bindings = activeBindings(convRow);
  if (strictModels != null && plan.speakers.isEmpty) {
    events?.onError('no speakers in session');
    events?.onDone();
    return [];
  }
  PreparedTurnModels? preparedModels;
  Message? modelAnchor;
  if (strictModels != null) {
    final effective =
        await readEffectiveHistory(db, sessionId, effectiveStoryLineId);
    if (replyToMessageId != null) {
      modelAnchor =
          effective.where((row) => row.id == replyToMessageId).singleOrNull;
      if (modelAnchor == null) throw strictModelSnapshotConflict;
      if ((strictModels.resumePartial || extendMessage) &&
          effective.last.id != modelAnchor.id) {
        throw strictModelPartialUnverified;
      }
    } else if (userAlreadySaved) {
      modelAnchor = effective.lastOrNull;
      if (modelAnchor == null ||
          modelAnchor.role != 'user' ||
          modelAnchor.content != content ||
          (savedUserMessageId != null &&
              modelAnchor.id != savedUserMessageId)) {
        throw strictModelSnapshotConflict;
      }
      savedUserRowId = modelAnchor.id;
    }
    preparedModels = await strictModels.prepare(
      copy: db,
      session: convRow,
      storyLineId: effectiveStoryLineId,
      speakers: plan.speakers,
      params: ctx.params,
      anchor: modelAnchor,
      worldbooks: worldbookScope,
      intent: {
        'content': content,
        'speaker_override': speakerOverride,
        'skip_user_save': skipUserSave,
        'user_already_saved': userAlreadySaved,
        'reply_to_message_id': replyToMessageId,
        'resume_partial': strictModels.resumePartial,
        if (extendMessage) 'extend_message': true,
        'speaker_strategy': ctx.speakerStrategy,
        'auto_continue': ctx.autoContinue,
        'rotation_index': ctx.rotationIndex,
        'next_rotation_index': plan.newRotationIndex,
      },
    );
    contextWindow = preparedModels.speakers.values
        .map((model) => model.parameters.contextWindow)
        .reduce(min);
    // New strict operations have a deterministic seed unless a test injects
    // one. Recovery uses persisted scans and must consume no new dice rolls.
    worldbookRandom ??= Random(int.parse(
        turnSnapshotDigest({'operation': logicalOperationId}).substring(0, 8),
        radix: 16));
  }
  // 玩家设定和全局附加指令一轮读一次（同一条偏好），本轮每个发言角色用同一份。
  final promptPrefs = await readPromptPreferences();
  final player = promptPrefs.player;
  final selectedSpeakers = {
    for (final owner in plan.speakers)
      owner: (
        cardRevisionId: bindings[owner],
        modelId: preparedModels?.speakers[owner]?.bindingModelId ??
            resolveCharacterModelName(ctx, cards[owner], defaultProvider),
        card: cards[owner],
      ),
  };
  await strictTurn?.capture(db, turnSnapshotDb, selectedSpeakers);

  Future<void> admitStrictRequest() async {
    if (strictTurn != null) {
      await turnSnapshotDb.transaction(() async {
        await strictTurn.revalidate(turnSnapshotDb);
        await preparedModels?.revalidateSources(turnSnapshotDb);
      });
    }
  }

  final privateSummaryOwners = <String, FixedAgentAuthorization>{};
  if (promptProjection == PromptProjectionMode.projected) {
    await db.transaction(() async {
      for (final entry in selectedSpeakers.entries) {
        final authorization = await readFixedAgentAuthorization(
            db, sessionId, effectiveStoryLineId, entry.key);
        if (authorization != null &&
            matchesFixedAgentGeneration(authorization, entry.value)) {
          privateSummaryOwners[entry.key] = authorization;
        }
      }
    });
  }

  // 1) 存用户消息（重新生成时不重复存）。glm53 T0-4：必须在
  // _spokenSinceUserSet 之后插入——旧顺序把本轮 user 消息插在消息流最顶端，
  // 使"最近用户消息后已发言者"查询一上来就撞见它而提前 break，spoken 恒空、
  // pooled 的未发言者优先/防连续失效。
  if (!skipUserSave && !userAlreadySaved) {
    final userId = newId();
    savedUserRowId = userId;
    final userMessage = MessagesCompanion.insert(
      id: userId,
      sessionId: sessionId,
      role: 'user',
      content: Value(content),
      storyLineId: Value(effectiveStoryLineId),
    );
    await write(() => _insertTurnMessage(
          db,
          commitBuffer,
          id: userId,
          sessionId: sessionId,
          storyLineId: effectiveStoryLineId,
          values: userMessage,
        ));
  }
  if (snapshotDb != null && replyToMessageId != null) {
    final impact = await readRegenerationImpact(
        db, sessionId, effectiveStoryLineId, replyToMessageId);
    if (impact != null) {
      final departed = departedMessageMutations(
        before: impact.mutationRows,
        after: const <Message>[],
        memberIds: ctx.memberIds.toSet(),
      );
      if (departed.isNotEmpty) {
        throw const TurnWorkingCopyScopeException(
            'regeneration crosses departed member history');
      }
    }
  }
  if (plan.speakers.isEmpty) {
    events?.onError('no speakers in session');
    events?.onDone();
    return [];
  }

  // 3) 历史加载 + 会话书扫描
  // B10：variant 非空行（检定结果等只渲染旁路）不进 turnHistory——
  // 即不进下轮 prompt / 摘要 / 记忆 ingest 的模型上下文。
  // 有效版本：与 api/messages.dart 的展示口径一致——无 group 的独立消息全部
  // 保留（含 isSelected=false 的独立消息），有 group 的只保留选中版本。这样
  // 未选中的旧版本不会进 turnHistory / chatText / agentHistoryIds，也不会进
  // 下轮 prompt、世界书扫描或记忆 ingest 的模型上下文；旧版本仍在库中可回切。
  final hist = await readEffectiveHistory(db, sessionId, effectiveStoryLineId);
  final turnHistory = hist
      .map((m) => {
            'role': m.role,
            'content': m.content,
            if (m.characterId != null) 'character_id': m.characterId,
          })
      .toList();
  // Freeze the message IDs that agent tools may read.  The text projection
  // above intentionally drops IDs, so retain this separate capability set.
  final agentHistoryIds = hist.map((m) => m.id).toSet();
  // 继续写：目标必须是当前最后一条 AI 消息，续写接在它的原文后面。
  String? extendPrefix;
  if (extendMessage) {
    final target = hist.lastOrNull;
    if (replyToMessageId == null ||
        target == null ||
        target.id != replyToMessageId ||
        target.role != 'assistant') {
      throw const TurnRepositoryScopeException(
          'continue target is not the latest reply');
    }
    extendPrefix = target.content;
  }
  // The coordinator defers the user row until commit, so mirror it in the
  // in-memory prompt history while generation is running.  The legacy path
  // already queried the just-inserted row and must not append it twice.
  if (commitBuffer != null && !skipUserSave && !userAlreadySaved) {
    turnHistory.add(<String, String?>{
      'role': 'user',
      'content': content,
    });
  }

  // 会话书扫描（每轮一次）：内嵌条目 + 挂载的独立库书条目合并
  final sessionEntries = worldbookScope.sessionScanEntries();
  var sessionWbState = decodeDict(ctx.worldbookState);
  // content 已写入 messages（见上方 insert），已在 turnHistory 中，无需重复拼接（B8）
  final chatText = turnHistory.map((h) => h['content']).join('\n');
  final sessionScanBefore = directorScanCounters(sessionWbState);
  var matchedSession = <Map<String, dynamic>>[];
  var sessionLore = '';
  void scanSession() {
    matchedSession = scanWorldbook(sessionEntries, chatText,
        state: sessionWbState,
        recursive: false,
        maxContextTokens: contextWindow,
        chatMessages: turnHistory,
        random: worldbookRandom);
    sessionLore = formatLore(matchedSession);
  }

  // W2-1b：恢复轮以冻结命中与计数终值幂等 SET 应用（绝不重新掷概率）；
  // 新操作在既有扫描点之后、首次模型 HTTP 之前持久化快照。scanner 状态的
  // 持久写仍由既有 prepare／逐角色写回点承担，创建失败不留下已推进状态。
  final frozenCharacterScans = <String, FrozenCharacterScan>{};
  String? modelSnapshotDigest;
  void applyFrozenSessionScan() {
    final snapshot = turnSnapshot!;
    matchedSession = snapshot.sessionMatched;
    sessionLore = formatLore(matchedSession);
    sessionWbState
      ..removeWhere((key, _) =>
          key == 'sticky' || key == 'cooldown' || key == 'msg_count')
      ..addAll(Map<String, dynamic>.from(snapshot.sessionStateAfter));
  }

  Future<void> captureTurnScan() async {
    if (turnSnapshot != null) {
      applyFrozenSessionScan();
      return;
    }
    scanSession();
    // 对本轮计划发言人各自 charState 的副本预掷角色扫描：首尝试与重试
    // 消费同一份冻结结果，重试不重复掷骰、不重复推进计数。
    for (final sp in plan.speakers) {
      final charStates = sessionWbState.putIfAbsent(
          'chars', () => <String, dynamic>{}) as Map<String, dynamic>;
      final live = charStates.putIfAbsent(sp, () => <String, dynamic>{})
          as Map<String, dynamic>;
      final probe = <String, dynamic>{
        for (final key in ['sticky', 'cooldown'])
          if (live[key] is Map)
            key: Map<String, dynamic>.from(live[key] as Map),
        if (live['msg_count'] is int) 'msg_count': live['msg_count'],
      };
      final explain = scanWorldbookExplain(
          worldbookScope.characterScanEntries(sp), chatText,
          state: probe,
          recursive: false,
          maxContextTokens:
              preparedModels?.speakers[sp]?.parameters.contextWindow ??
                  contextWindow,
          chatMessages: turnHistory,
          random: worldbookRandom);
      frozenCharacterScans[sp] = FrozenCharacterScan(
        matched: explain.matched,
        explains: explain.explains,
        stateAfter: directorScanCounters(probe),
      );
    }
    var anchorType = 'none';
    String? anchorMessageId;
    int? anchorVersion;
    if (replyToMessageId != null) {
      anchorType = 'target_message';
      anchorMessageId = replyToMessageId;
      final target = await (db.select(db.messages)
            ..where((t) =>
                t.id.equals(replyToMessageId) &
                t.sessionId.equals(sessionId) &
                t.storyLineId.equals(effectiveStoryLineId) &
                t.visibility.equals('public')))
          .getSingleOrNull();
      if (target == null) {
        throw const TurnRepositoryScopeException(
            'regeneration target not found');
      }
      anchorVersion = target.version;
    } else if (savedUserRowId != null && strictTurn == null) {
      anchorType = 'user_message';
      anchorMessageId = savedUserRowId;
    }
    final operationKind = !skipUserSave && !userAlreadySaved
        ? 'user_turn'
        : userAlreadySaved
            ? 'saved_user_turn'
            : replyToMessageId != null
                ? 'regenerate'
                : 'continue';
    final record = await TurnWorldbookSnapshot.create(
      strictTurn == null ? turnSnapshotDb : db,
      operationId: logicalOperationId,
      sessionId: sessionId,
      storyLineId: effectiveStoryLineId,
      novelId: convRow.novelId,
      operationKind: operationKind,
      anchorType: anchorType,
      anchorMessageId: anchorMessageId,
      anchorVersion: anchorVersion,
      scope: worldbookScope,
      bindings: activeBindings(convRow),
      sessionMatched: matchedSession,
      sessionStateBefore: sessionScanBefore,
      sessionStateAfter: directorScanCounters(sessionWbState),
      characterScans: frozenCharacterScans,
    );
    turnSnapshot = record;
    if (strictModels == null) {
      await _recoverTurnFault(TurnRecoveryFaultPoint.snapshotPersisted, db,
          turnSnapshotDb, commitBuffer, recoveryFaultHook);
    }
    if (record.existing) {
      // 同操作并发/重复创建：幂等复用既有快照，丢弃本次掷骰。
      applyFrozenSessionScan();
      frozenCharacterScans
        ..clear()
        ..addAll(record.characterScans);
    }
  }

  Future<void> finalizeTurnScan() async {
    await captureTurnScan();
    final record = turnSnapshot!;
    if (preparedModels != null) {
      if (events is! TurnModelPreparation) {
        throw const TurnRepositoryScopeException(
            'strict model operation has no durable producer');
      }
      final payload = preparedModels.seal(strictWorldbookScanDigest(record));
      await (events as TurnModelPreparation).prepareModelSnapshot(
        payload,
        retryRunId: strictModels!.retryRunId,
        revalidate: () async {
          await strictTurn!.revalidate(turnSnapshotDb);
          await preparedModels!
              .revalidateSources(turnSnapshotDb, preparing: true);
          // Same live transaction as the preparation journal event. Neither
          // recovery material nor model evidence can be partially published.
          final evidence = await (db.select(db.generationWorldbookSnapshots)
                ..where((t) => t.id.equals(record.id)))
              .getSingle();
          final existing = await (turnSnapshotDb
                  .select(turnSnapshotDb.generationWorldbookSnapshots)
                ..where((t) => t.operationId.equals(logicalOperationId)))
              .getSingleOrNull();
          if (existing == null) {
            // Only a genuinely new operation may publish recovery material.
            // Retry must not repair evidence deleted after its initial read.
            if (strictModels.retryRunId != null) {
              throw strictModelSnapshotConflict;
            }
            await turnSnapshotDb
                .into(turnSnapshotDb.generationWorldbookSnapshots)
                .insert(evidence.toCompanion(false));
          } else if (existing != evidence) {
            throw strictModelSnapshotConflict;
          }
        },
      );
      final digest = turnSnapshotDigest(payload);
      modelSnapshotDigest = digest;
      strictModels.onPrepared?.call(digest);
      final expected = await (db.select(db.generationWorldbookSnapshots)
            ..where((t) => t.id.equals(record.id)))
          .getSingle();
      await turnSnapshotDb.transaction(() => preparedModels!
          .bindWorldbookEvidence(turnSnapshotDb, expected, digest));
      await _recoverTurnFault(TurnRecoveryFaultPoint.snapshotPersisted, db,
          turnSnapshotDb, commitBuffer, recoveryFaultHook);
    }
  }

  FrozenCharacterScan? frozenScanFor(String sp) =>
      frozenCharacterScans[sp] ?? turnSnapshot?.characterScan(sp);

  DirectorBatch? directorBatch;

  // 游戏引擎配置（Actor State / Director / Choices / Dice Check）
  // v11：loadGameEngineView 组装展开视图（小说级 config + 会话 overrides +
  // runtime + actor_state 列），形状与旧 blob 一致，下游无感。
  // 附录-9：novel 底座一轮只查一次（T2-13 起每角色 turn 重读视图，
  // override 避免每 turn 重查 scenarios）。
  final novelConfig = (await loadGameEngineConfigLayers(db, convRow))['novel']
      as Map<String, dynamic>;
  var gameEngineJson =
      await loadGameEngineView(db, convRow, novelConfigOverride: novelConfig);

  // 导演配置从 gameEngineJson.director 子键读取（合并后统一存储）。
  final directorData =
      (gameEngineJson['director'] as Map<String, dynamic>?) ?? {};

  // M2-B2 T2 关系表快照 + M2-B4 T3 怀疑/真相快照（轮内只读；导演轮在
  // 角色轮之前，需先快照。回合末评估/结算后写回，轮内 turn 不重读）。
  final relationshipsSnapshot = await loadRelationships(db, sessionId);
  final relationshipNames = <String, String>{
    for (final id in ctx.memberIds) id: cardDisplayName(cards[id], id),
    playerSentinel: relationshipPlayerName,
  };
  final suspicionSnapshot = await loadSuspicion(db, sessionId);
  final revealedTruthsSnapshot = await loadRevealedTruths(db, sessionId);
  final truthNames = <String, String>{
    for (final id in ctx.memberIds) id: cardDisplayName(cards[id], id),
  };

  // 阶段 3：独立导演 Agent 模式——在角色轮之前运行独立的导演 LLM 调用。
  // 实现 denova 的物理信息隔离：导演 LLM 看完整 directorPlan，角色 LLM 只见 agentBrief。
  // 独立导演启用时，失败或取消均在角色请求前安全停止。
  if (gameEngineJson['director_agent_enabled'] == true &&
      directorData['enabled'] == true) {
    // 解析导演 LLM（用会话的 modelOverride 或默认 provider）
    final directorModelName =
        (ctx.modelOverride != null && ctx.modelOverride!.isNotEmpty)
            ? ctx.modelOverride!
            : defaultProvider;
    var directorStage = DirectorFailureStage.configuration;
    Object? directorCause;
    try {
      final directorConfig = DirectorConfig.fromJson(directorData);
      directorBatch = await DirectorBatch.resolve(db,
          sessionId: sessionId,
          storyLineId: effectiveStoryLineId,
          content: content,
          reusesUser: skipUserSave || userAlreadySaved,
          // 请求未携带操作 ID 时保持 null，让 resolve 走既有 reusesUser
          // 凭据检视路径（旧/损坏 ledger 的 director_identity_unverified
          // 语义不变）；携带时用逻辑操作 ID（恢复轮与批次凭据同 ID）。
          operationId: directorOperationId == null && strictModels == null
              ? null
              : logicalOperationId,
          isRetry: directorRetry,
          replyToMessageId: replyToMessageId,
          configuration: {
            'layers': await loadGameEngineConfigLayers(db, convRow),
            'worldbook': sessionEntries,
            'bindings': activeBindings(convRow),
          },
          cards: cards,
          directorConfig: directorConfig,
          sessionEntryCount: sessionEntries.length,
          sessionState: sessionWbState,
          characterIds: ctx.memberIds.toSet());
      if (directorOperationId == null && strictModels == null) {
        // 请求无操作 ID 的新导演回合：快照/溯源与批次凭据统一使用批次 ID。
        logicalOperationId = directorBatch.operationId;
      }
      if (events is DirectorBatchEvents) {
        (events as DirectorBatchEvents)
            .onDirectorBatchIdentity(directorBatch.operationId);
      }
      if (directorBatch.committed) {
        // Receipt is the durable evidence of this exact batch, not a callback.
        // Reuse its public projection while preserving the current private runtime.
        // W2-1b：批次凭据绑定的快照必须与恢复到的快照一致（只收紧不放宽）。
        final boundSnapshotId = directorBatch.receipt['snapshot_id'];
        final boundSnapshotDigest = directorBatch.receipt['snapshot_digest'];
        if ((boundSnapshotId != null &&
                (boundSnapshotId is! String ||
                    boundSnapshotId != turnSnapshot?.id)) ||
            (boundSnapshotDigest != null &&
                (boundSnapshotDigest is! String ||
                    boundSnapshotDigest != turnSnapshot?.digest))) {
          throw const DirectorBatchIdentityException();
        }
        matchedSession = [
          for (final i in directorBatch.receipt['matches'] as List)
            sessionEntries[i as int]
        ];
        sessionLore = formatLore(matchedSession);
        if (!directorBatch.prepared) {
          sessionWbState.removeWhere((key, _) =>
              key == 'sticky' || key == 'cooldown' || key == 'msg_count');
          sessionWbState.addAll(Map<String, dynamic>.from(
              directorBatch.receipt['session_scan_after'] as Map));
        }
      } else {
        await finalizeTurnScan();
        if (cancelToken?.isCancelled ?? false) {
          throw const DirectorTurnException(DirectorRunStatus.cancelled);
        }
        final parsed = parseModel(directorModelName.trim());
        if (directorModelName.trim().isEmpty ||
            parsed.provider == 'mock' ||
            parsed.provider.isEmpty ||
            parsed.model.trim().isEmpty) {
          throw const DirectorTurnException(DirectorRunStatus.unavailable);
        }
        final LLMModel llmForDirector;
        directorStage = DirectorFailureStage.modelResolution;
        try {
          llmForDirector = await resolveLlm(directorModelName.trim());
        } catch (error) {
          directorCause = error;
          throw const DirectorTurnException(DirectorRunStatus.unavailable);
        }
        directorStage = DirectorFailureStage.modelEndpoint;
        final uri = Uri.tryParse(llmForDirector.baseUrl);
        if (uri == null ||
            !uri.hasAuthority ||
            !(uri.scheme == 'http' || uri.scheme == 'https')) {
          throw const DirectorTurnException(DirectorRunStatus.unavailable);
        }
        directorStage = DirectorFailureStage.planning;
        // 构造工具网关（只读工具）
        final gw = ToolGateway()..registerAll(builtinReadonlyTools());
        // Freeze the director's resource projection before provider work.  In
        // theater mode the scope is public-only; omniscient mode still only
        // sees the explicitly enumerated session cards/lore/history.
        final directorRevision = await TurnRepository(db).currentRevision(
          sessionId: sessionId,
          storyLineId: effectiveStoryLineId,
        );
        final directorProjection = AgentProjection(
          sessionId: sessionId,
          storyLineId: effectiveStoryLineId,
          role: AgentProjectionRole.director,
          visibility: directorConfig.isTheaterMode
              ? AgentVisibility.publicOnly
              : AgentVisibility.omniscient,
          allowedCardIds: ctx.memberIds,
          allowedWorldbookIds: worldbookScope.allowedWorldbookIds,
          allowedHistoryIds: agentHistoryIds,
          historySnapshotIsEmpty: hist.isEmpty,
          includePrivate: !directorConfig.isTheaterMode,
          baseRevision: directorRevision,
        );
        final toolCtx = ToolContext.scoped(
          db: db,
          projection: directorProjection,
          worldbookScope: worldbookScope,
        );

        // 构造完整历史（供导演评估剧情 + C11 旧史回响检索——后者需要
        // character_id 生成 `[来源: 公开流 #N · 角色]` 定位符）
        final recentHistory = turnHistory
            .map((h) => {
                  'role': h['role'] ?? 'user',
                  'content': h['content'] ?? '',
                  if (h['character_id'] != null)
                    'character_id': h['character_id'],
                })
            .toList();

        final directorResult = await runDirectorAgent(
          llm: llmForDirector,
          cancelToken: cancelToken,
          beforeProvider: strictTurn == null ? null : admitStrictRequest,
          config: directorConfig,
          gateway: gw,
          context: toolCtx,
          history: recentHistory,
          // M2-B4 T3：怀疑台账只进导演轮（角色轮绝不注入）。
          suspicionEntries: suspicionSnapshot,
          idToName: truthNames,
          castBlock: directorCastBlockFor(ctx.memberIds, cards, truthNames),
          // 剧场模式 A5：全场卡私密 needle——不知情模式下导演 prompt 发前
          // 断言 + 产出 warn（全知模式 runDirectorAgent 内忽略）。
          secretNeedles: collectAllSecretNeedles(cards),
        );

        directorStage = DirectorFailureStage.outputValidation;
        if (cancelToken?.isCancelled ?? false) {
          throw const DirectorTurnException(DirectorRunStatus.cancelled);
        }
        if (!directorResult.hasUpdate) {
          throw DirectorTurnException(directorResult.status);
        }
        final update = directorResult.update!;
        // No provider await inside this short transaction. Runtime and both
        // ledger rows either commit together or are discarded together.
        directorStage = DirectorFailureStage.commit;
        final committed = await write(() => db.transaction(() async {
              final suspicionLedger = await settleSuspicionFromDirector(
                db,
                sessionId: sessionId,
                storyLineId: effectiveStoryLineId,
                update: update,
                memberIds: ctx.memberIds,
                cards: cards,
                suspicionSnapshot: suspicionSnapshot,
              );
              var updated = applyDirectorUpdate(directorConfig, update,
                  replaceAgentBrief: true);
              updated =
                  await _carrySuspicionTruthIntoConfig(updated, db, sessionId);
              await writeDirectorRuntime(db, sessionId, updated);
              final ledgerJson = jsonEncode(directorLedgerJson(
                  before: directorConfig,
                  after: updated,
                  update: update,
                  publicOnly: true));
              final ledgerId = newId();
              // applyDirectorUpdate returns runtime changes. Rehydrate event template
              // fields from storage before freezing the public projection for retries.
              final persistedRow = await (db.select(db.conversations)
                    ..where((t) => t.id.equals(sessionId)))
                  .getSingle();
              final persistedView = await loadGameEngineView(db, persistedRow,
                  novelConfigOverride: novelConfig);
              final persistedDirector = DirectorConfig.fromJson(
                  Map<String, dynamic>.from(persistedView['director'] as Map));
              final matchedIndexes = matchedSession
                  .map((entry) =>
                      resolveWorldbookMatchIndex(sessionEntries, entry))
                  .toList();
              directorBatch!.receipt = directorBatch.committedReceipt(
                  buildDirectorVisiblePrompt(persistedDirector),
                  matchedIndexes,
                  sessionScanBefore,
                  directorScanCounters(sessionWbState))
                ..['runtime_digest'] = DirectorBatch.runtimeDigest(updated)
                // W2-1b：批次凭据增量绑定本轮快照；既有检查全部保留。
                ..['snapshot_id'] = turnSnapshot?.id
                ..['snapshot_digest'] = turnSnapshot?.digest;
              directorBatch.sealPhase();
              await db.into(db.messages).insert(MessagesCompanion.insert(
                    id: ledgerId,
                    sessionId: sessionId,
                    role: 'assistant',
                    content: Value(ledgerJson),
                    provenance: Value(
                        jsonEncode({'director_batch': directorBatch.receipt})),
                    variant: const Value('director_ledger'),
                    storyLineId: Value(effectiveStoryLineId),
                  ));
              if (cancelToken?.isCancelled ?? false) {
                throw const DirectorTurnException(DirectorRunStatus.cancelled);
              }
              return (
                config: updated,
                ledgerId: ledgerId,
                ledgerJson: ledgerJson,
                suspicionLedger: suspicionLedger
              );
            }));
        directorBatch.ledgerId = committed.ledgerId;
        gameEngineJson = Map<String, dynamic>.from(gameEngineJson)
          ..['director'] = committed.config.toJson();
        // Observer failures after commit cannot turn a committed director run
        // into a retryable failure (which would replay its state changes).
        try {
          final suspicionLedger = committed.suspicionLedger;
          if (suspicionLedger != null) {
            events?.onSuspicionLedger(
                suspicionLedger.id, suspicionLedger.content);
          }
          events?.onDirectorLedger(committed.ledgerId, committed.ledgerJson);
        } catch (e) {
          logSwallowed('handleUser(director observer)', e, redact: true);
        }
      } // New batch; committed retries skip planning and settlement above.
    } catch (e) {
      if (e is StrictAgentGateException) rethrow;
      final status = (cancelToken?.isCancelled ?? false)
          ? DirectorRunStatus.cancelled
          : e is DirectorTurnException
              ? e.status
              : DirectorRunStatus.failed;
      if (status != DirectorRunStatus.cancelled) {
        developer.log(
          jsonEncode(directorFailureDiagnostic(
              status: status, stage: directorStage, error: directorCause ?? e)),
          name: 'muse.core.director',
          level: 900,
        );
        events?.onError(switch (e) {
          CapabilityScopeViolation() =>
            'director_scope_violation: 导演尝试读取授权范围外的资料，本轮已停止。',
          DirectorBatchIdentityException() ||
          WorldbookScopeException() ||
          WorldbookSnapshotException() ||
          WorldbookSnapshotTooLargeException() =>
            e.toString(),
          _ => DirectorTurnException(status).toString(),
        });
      }
      events?.onDone();
      return [];
    }
  }

  if (directorBatch == null) await finalizeTurnScan();
  await _recoverTurnFault(TurnRecoveryFaultPoint.scanBeforePrepare, db,
      turnSnapshotDb, commitBuffer, recoveryFaultHook);

  // Preparation has no persistent game-state effects until the director gate
  // succeeds. The player row above intentionally remains available for retry.
  if (cancelToken?.isCancelled ?? false) {
    events?.onDone();
    return [];
  }
  if (directorBatch?.prepared == true) {
    // Do not tick session sticky/cooldown a second time on a role retry.
    sessionWbState = decodeDict(ctx.worldbookState);
  } else {
    Future<void> prepare() async {
      if (plan.newRotationIndex != ctx.rotationIndex) {
        await (db.update(db.conversations)
              ..where((t) => t.id.equals(sessionId)))
            .write(ConversationsCompanion(
                rotationIndex: Value(plan.newRotationIndex)));
      }
      await (db.update(db.conversations)..where((t) => t.id.equals(sessionId)))
          .write(ConversationsCompanion(
              worldbookState: Value(jsonEncode(sessionWbState))));
      if (directorBatch != null) {
        directorBatch.receipt['prepared'] = true;
        directorBatch.sealPhase();
        await directorBatch.save(db, sessionId, effectiveStoryLineId);
      }
    }

    await write(
        directorBatch == null ? prepare : () => db.transaction(prepare));
  }
  // F4-init：Actor State 开启但未初始化时，自动 bootstrap 初始角色状态。
  // 自定义系统走 initial_actors 路径；默认系统（无 initial_actors，F1）从
  // 会话成员卡派生（每成员 npc actor + story_context 锚点），并持久化到 DB。
  if (gameEngineJson['actor_state_enabled'] == true) {
    final actorState = gameEngineJson['actor_state'] as Map<String, dynamic>?;
    final actors = (actorState?['actors'] as Map<String, dynamic>?) ?? {};
    // 故事变量（酒馆变量 / MVU）不算角色：只有它时照样初始化角色。
    if (actors.keys.every((id) => id == storyVariablesActorId)) {
      // 用户未自定义模板时，用默认 5 套模板（与 buildGameEnginePrompt 一致）。
      var system = (gameEngineJson['actor_state_system'] != null &&
              gameEngineJson['actor_state_system'] is Map<String, dynamic>)
          ? StoryDirectorActorStateSystem.fromJson(
              gameEngineJson['actor_state_system'] as Map<String, dynamic>)
          : const StoryDirectorActorStateSystem();
      if (system.isEmpty) system = defaultActorStateSystem();
      final bootstrapped = system.initialActors.isNotEmpty
          ? bootstrapInitialActors(system)
          : bootstrapActorsFromMembers(system, cards);
      final bootActors =
          (bootstrapped['actors'] as Map<String, dynamic>?) ?? const {};
      if (actors[storyVariablesActorId] case final vars?
          when bootActors.isNotEmpty) {
        bootActors[storyVariablesActorId] = vars;
      }
      if (bootActors.isNotEmpty) {
        // v11：当前值单源存 actor_state 列。不再整块写 blob——
        // directorAgentEnabled/reviewer 不可能被抹（Bug A 根治）。
        await write(() => writeActorState(db, sessionId, bootstrapped));
        gameEngineJson = Map<String, dynamic>.from(gameEngineJson)
          ..['actor_state'] = bootstrapped;
      }
    }
  }

  // MVU 的初始值（世界书里注释带 [initvar] 的条目）：故事线第一次用到变量时
  // 载入一次，之后由写宏和更新命令改。
  if (!hasStoryVariables(gameEngineJson['actor_state'])) {
    final initial = mvuInitialOps([
      ...worldbookScope.sessionScanEntries(),
      for (final id in ctx.memberIds) ...worldbookScope.characterScanEntries(id),
    ], actorIdsByName: actorIdsByName(ctx.memberIds, cards, characterNames));
    if (initial.isNotEmpty) {
      final current = gameEngineJson['actor_state'];
      final initialized = applyStoryOps(current, settleAdds(current, initial));
      await write(() => writeActorState(db, sessionId, initialized));
      gameEngineJson = Map<String, dynamic>.from(gameEngineJson)
        ..['actor_state'] = initialized;
    }
  }

  // 4) 向量记忆检索
  await _recoverTurnFault(TurnRecoveryFaultPoint.preparedBeforeCharacterHttp,
      db, turnSnapshotDb, commitBuffer, recoveryFaultHook);
  final vecQuery = turnHistory.map((h) => h['content']).join('\n');

  // M2-B2 T2 关系表快照已在导演轮前读取（轮内只读：prompt 视角摘要用；
  // 回合末评估后写回，轮内 turn 不重读——与 actor 快照竞写无关，单写点）。

  // M2-B4 T3 怀疑台账 + 真相快照已在导演轮前读取（轮内只读：怀疑只进导演轮
  // prompt，真相按知情者进角色轮；回合末导演产出 suspicion_updates 结算后写回）。

  // 5) 逐角色生成（单角色完整一轮见 runCharacterTurn）
  final results = <SpeakerResult>[];
  String? lastModelProvider;
  LLMModel? lastLlm;

  for (final sp in plan.speakers) {
    // 取消（停止按钮）：当前角色的部分输出已在 runCharacterTurn 内落库，跳过后续发言人
    if (cancelToken?.isCancelled ?? false) break;
    final card = cards[sp];
    final speakerSession = worldbookEntriesFor(matchedSession, card);

    // T2-13（P1-2）：每角色 turn 前从 DB 重读游戏引擎视图（actor_state +
    // runtime.director）。旧实现循环外一次性读快照、循环内共享——角色 B 基于
    // 旧底子 apply 后 writeActorState/writeDirectorRuntime 整列覆盖写回，
    // 角色 A 刚写入的 HP 变化/导演更新直接丢失。bootstrap 与导演轮的写入
    // 此前已持久化，重读视图自然包含。
    final freshRow = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .getSingleOrNull();
    final turnGameEngineJson = freshRow != null
        ? await loadGameEngineView(db, freshRow,
            novelConfigOverride: novelConfig)
        : gameEngineJson;
    final turnDirectorData =
        (turnGameEngineJson['director'] as Map<String, dynamic>?) ?? {};

    // 每个角色独立 sticky/cooldown 状态（存会话 worldbook_state.chars，跨轮次持久化，B6）
    final charStates = sessionWbState.putIfAbsent(
        'chars', () => <String, dynamic>{}) as Map<String, dynamic>;
    final charState = charStates.putIfAbsent(sp, () => <String, dynamic>{})
        as Map<String, dynamic>;

    final writerProjection = promptProjection == PromptProjectionMode.projected
        ? AgentProjection(
            sessionId: sessionId,
            storyLineId: effectiveStoryLineId,
            role: AgentProjectionRole.writer,
            visibility: AgentVisibility.privateScoped,
            ownerCharacterId: sp,
            allowedCardIds: [sp],
            allowedWorldbookIds: worldbookScope.reviewerWorldbookIds(sp),
            allowedHistoryIds: agentHistoryIds,
            includePrivate: true,
            baseRevision: await TurnRepository(db).currentRevision(
                sessionId: sessionId, storyLineId: effectiveStoryLineId),
          )
        : null;
    writerProjection?.requireWellFormed();
    final secretNeedles = collectSecretNeedles(cards, excludeId: sp);
    final ownTexts = [
      cardPrivateText(card),
      ...truthTextsKnownBy(revealedTruthsSnapshot, sp)
    ];

    if (directorBatch != null) {
      final scans = Map<String, dynamic>.from(
          directorBatch.receipt['character_scan_before'] as Map);
      final before = scans[sp];
      if (before is Map) {
        charState.removeWhere((key, _) =>
            key == 'sticky' || key == 'cooldown' || key == 'msg_count');
        // Scanning mutates nested counter maps. Keep the receipt's origin
        // immutable when a later character checkpoint seals the same batch.
        charState
            .addAll(directorScanCounters(Map<String, dynamic>.from(before)));
      } else {
        scans[sp] = directorScanCounters(charState);
        directorBatch.receipt['character_scan_before'] = scans;
        directorBatch.sealPhase();
        await write(
            () => directorBatch!.save(db, sessionId, effectiveStoryLineId));
      }
    }

    final retrievedRows = await retrieve(db, sessionId, vecQuery, emb,
        storyLineId: effectiveStoryLineId,
        privateOwnerId: sp,
        strict: promptProjection == PromptProjectionMode.projected);
    await assertMemoryInjectionValid(db, retrievedRows,
        sessionId: sessionId,
        storyLineId: effectiveStoryLineId,
        privateOwnerId: sp,
        strict: promptProjection == PromptProjectionMode.projected);
    final result = await runCharacterTurn(
      CharacterTurnInput(
        db: db,
        liveDb: snapshotDb,
        strictTurn: strictTurn,
        frozenModel: preparedModels?.speakers[sp],
        modelSnapshotDigest: modelSnapshotDigest,
        modelOrigin: preparedModels?.origin,
        resumePartialText: strictModels?.resumePartial == true
            ? modelAnchor?.content
            : extendPrefix,
        revalidateFrozenSources: preparedModels == null
            ? null
            : () => preparedModels!.revalidateSources(turnSnapshotDb),
        commitBuffer: commitBuffer,
        isWorkingCopy: snapshotDb != null,
        worldbookScope: worldbookScope,
        requireStreamTerminal: requireStreamTerminal,
        sessionId: sessionId,
        characterId: sp,
        promptProjection: promptProjection,
        projection: writerProjection,
        characterNames: {
          ...characterNames,
          for (final entry in cards.entries)
            entry.key: characterNames[entry.key] ??
                cardDisplayName(entry.value, entry.key),
        },
        promptLeakGuard: (messages) {
          if (secretNeedles.isEmpty) return;
          assertNoLeak(
            messages
                .where((message) => message['role'] == 'system')
                .map((message) => message['content']?.toString() ?? '')
                .toList(),
            secretNeedles,
            label: 'character:$sp',
            ownTexts: ownTexts,
          );
        },
        outputSecretNeedles: secretNeedles,
        outputPublicationPolicy: outputPublicationPolicy,
        operationId: logicalOperationId,
        frozenCharacterScan: frozenScanFor(sp),
        directorOperationId: directorBatch?.operationId,
        directorVisiblePrompt: directorBatch?.publicPrompt,
        cardRevisionId: bindings[sp],
        card: card,
        player: player,
        instruction: promptPrefs.instruction,
        ctx: ctx,
        defaultProvider: defaultProvider,
        chatText: chatText,
        turnHistory: turnHistory,
        // 酒馆的"只对指定角色生效"：会话书命中按发言角色再筛一次。
        sessionLore: identical(speakerSession, matchedSession)
            ? sessionLore
            : formatLore(speakerSession),
        matchedSession: speakerSession,
        retrievedRows: retrievedRows,
        truncator: preparedModels == null
            ? truncator
            : ContextTruncate(
                maxContextTokens:
                    preparedModels.speakers[sp]!.parameters.contextWindow),
        contextWindow: preparedModels?.speakers[sp]?.parameters.contextWindow ??
            contextWindow,
        charState: charState,
        directorData: turnDirectorData,
        gameEngineJson: turnGameEngineJson,
        emb: emb,
        worldbookRandom: worldbookRandom,
        relationships: relationshipsSnapshot, // M2-B2 T2 关系视角摘要
        relationshipNames: relationshipNames,
        revealedTruths: revealedTruthsSnapshot, // M2-B4 T3 知情者注入
        truthNames: truthNames,
      ),
      events: events,
      replyToMessageId: replyToMessageId,
      cancelToken: cancelToken,
    );
    results.add(result);
    if (result.emptyReplyReason != null) {
      if (workingCopy != null) return results;
      continue;
    }
    lastModelProvider = parseModel(result.modelName).provider;
    lastLlm = result.llm;

    // 附录-1（P2 候选）：角色世界书状态随每个角色 turn 落库。
    // 旧实现整轮结束后才写回含 chars 的 worldbookState——若后续角色 turn
    // 中途抛错（如 resolveLlm 失败），会话级状态已在扫描后落库、已完成
    // 角色的 sticky/cooldown 却丢失，形成半更新。逐 turn 写回消灭该窗口。
    await write(() => (db.update(db.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .write(ConversationsCompanion(
            worldbookState: Value(jsonEncode(sessionWbState)))));

    // LLM 综合审查（对齐 denova reviewer 子 Agent 的 LLM 审查层）。
    // 普通审查结论只通知 UI，作用域异常终止回合。取消时跳过审查。
    if (reviewerConfig.enabled &&
        !result.quarantined &&
        result.llm != null &&
        result.content.isNotEmpty &&
        lastModelProvider != 'mock' &&
        !(cancelToken?.isCancelled ?? false)) {
      final shouldReview = reviewerConfig.mode == ReviewMode.always ||
          (reviewerConfig.mode == ReviewMode.onViolation &&
              result.contentRuleViolations.isNotEmpty);
      if (shouldReview) {
        final card = cards[result.characterId];
        final charName = cardDisplayName(card);
        final directorContent =
            directorData['director_content']?.toString() ?? '';
        // 阶段 4：用 runReviewerAgent 支持工具循环（provider 不支持 tools 时自动降级）
        final gw = ToolGateway()..registerAll(builtinReadonlyTools());
        final reviewerRevision = await TurnRepository(db).currentRevision(
          sessionId: sessionId,
          storyLineId: effectiveStoryLineId,
        );
        final reviewerProjection = AgentProjection(
          sessionId: sessionId,
          storyLineId: effectiveStoryLineId,
          role: AgentProjectionRole.reviewer,
          visibility: AgentVisibility.publicOnly,
          // Reviewer is bound to the character currently being reviewed.
          allowedCardIds: [result.characterId],
          allowedWorldbookIds:
              worldbookScope.reviewerWorldbookIds(result.characterId),
          allowedHistoryIds: agentHistoryIds,
          // hist contains the full effective history captured before any reply.
          historySnapshotIsEmpty: hist.isEmpty,
          baseRevision: reviewerRevision,
        );
        final toolCtx = ToolContext.scoped(
          db: db,
          projection: reviewerProjection,
          worldbookScope: worldbookScope,
        );
        final review = await runReviewerAgent(
          llm: result.llm!,
          cancelToken: cancelToken,
          beforeProvider: strictTurn == null ? null : admitStrictRequest,
          content: result.content,
          gateway: gw,
          context: toolCtx,
          directorContent: directorContent,
          characterName: charName,
          maxTokens: reviewerConfig.maxTokens,
          temperature: reviewerConfig.temperature,
        );
        if (review.hasIssues) {
          events?.onReview(result.characterId, review.toJson());
        }
      }
    }
  }

  // 角色世界书 sticky/cooldown 状态写回（B6）。逐 turn 已写（附录-1），
  // 此处兜底覆盖取消等中途退出路径。
  await write(() => (db.update(db.conversations)
        ..where((t) => t.id.equals(sessionId)))
      .write(ConversationsCompanion(
          worldbookState: Value(jsonEncode(sessionWbState)))));

  // M2-B2 T2 关系回合末评估：只基于本轮公开消息 + 只用规则兜底
  // （不调 LLM，不读私密卡）；有 delta 才持久化 + 落台账行，无变化静默。
  // 取消（停止按钮）时跳过——本轮公开流不完整，评估留到下轮。
  if (!(cancelToken?.isCancelled ?? false)) {
    try {
      await write(() => evaluateRelationshipsEndOfRound(
            db,
            sessionId: sessionId,
            storyLineId: effectiveStoryLineId,
            memberIds: ctx.memberIds,
            cards: cards,
            playerText: skipUserSave ? null : content,
            results: results,
            events: events,
            commitBuffer: commitBuffer,
          ));
    } catch (e) {
      if (e is StrictAgentGateException) rethrow;
      logSwallowed('handleUser(关系回合末评估)', e, redact: true); // T2-15
    }
  }

  // 6) 记忆摄入 + 摘要回收
  final turnItems = [
    {
      'role': 'user',
      'content': content,
      'character_id': null,
      'source_message_id': savedUserRowId,
    },
    for (final result in results)
      if (!result.quarantined && result.content.isNotEmpty)
        {
          'role': 'assistant',
          'content': result.content,
          'character_id': result.characterId,
          'source_message_id': result.messageId,
        },
  ];
  if (promptProjection == PromptProjectionMode.projected) {
    if (workingCopy != null) {
      await workingCopy.stageMemory(turnItems, emb);
    } else {
      await write(() => ingestDerived(db, sessionId, turnItems, emb,
          storyLineId: effectiveStoryLineId));
    }
  } else {
    await write(() => ingest(db, sessionId, turnItems, emb,
        storyLineId: effectiveStoryLineId));
  }

  final total = turnHistory.length;
  final canRefresh = lastLlm != null ||
      results.every((result) => result.emptyReplyReason == null);
  // 取消时跳过摘要/动态记忆（均为 LLM 调用）；本地摄入 ingest 已在上方完成
  if (promptProjection == PromptProjectionMode.projected &&
      canRefresh &&
      !(cancelToken?.isCancelled ?? false)) {
    final key = ScopedSummaryKey.public(sessionId, effectiveStoryLineId);
    bool isCancelled() => cancelToken?.isCancelled ?? false;
    ScopedSummaryGenerator generateSummary(LLMModel? llm,
        {required bool isMock, FixedAgentAuthorization? owner}) {
      final ownerPrivate = owner != null;
      final completer = llm == null
          ? null
          : (List<Map<String, dynamic>> request,
              {int maxTokens = 0, double temperature = 0}) async {
              await admitStrictRequest();
              if (owner != null && workingCopy != null && strictTurn == null) {
                await turnSnapshotDb.transaction(() async {
                  if (await readFixedAgentAuthorization(
                          turnSnapshotDb,
                          sessionId,
                          effectiveStoryLineId,
                          owner.binding.characterId) !=
                      owner) {
                    throw const ScopedSummaryScopeException(
                        'summary authorization changed');
                  }
                });
              }
              if (isCancelled()) return '';
              final params = LLMParams(
                  maxTokens: maxTokens,
                  temperature: temperature,
                  reasoningBudgetTokens: 0,
                  requireStreamTerminal: ownerPrivate);
              if (!ownerPrivate) {
                return llm.complete(request, params: params, cancelToken: cancelToken);
              }
              final result = await llm.streamWithResult(request,
                  params: params, cancelToken: cancelToken);
              return result.content;
            };
      return (previousSummary, messages) => summarize(
            db,
            messages,
            isMock: isMock,
            ownerPrivate: ownerPrivate,
            previousSummary: previousSummary,
            // The refresh supplies every required event. A shorter tail would
            // make the new cursor certify content that was never presented.
            tailN: messages.length,
            maxTokens: summaryMaxTokens,
            temperature: summaryTemperature,
            complete: completer,
          );
    }

    final generatePublic =
        generateSummary(lastLlm, isMock: lastModelProvider == 'mock');
    if (workingCopy == null) {
      await refreshScopedSummary(db, key,
          generate: generatePublic,
          beforeWrite: () => requireLegacyGenerationWriter(db, sessionId));
    } else {
      await workingCopy.refreshSummary(key,
          generate: generatePublic, isCancelled: isCancelled);
    }
    for (final result in results) {
      if (isCancelled()) break;
      final owner = result.characterId;
      final authorization = privateSummaryOwners.remove(owner);
      final actualModel = preparedModels?.speakers[owner]?.modelId ??
          authorization?.binding.modelId;
      if (authorization == null ||
          result.quarantined ||
          !result.completed ||
          result.content.trim().isEmpty ||
          result.llm == null ||
          result.modelName != actualModel) {
        continue;
      }
      final privateKey =
          ScopedSummaryKey.private(sessionId, effectiveStoryLineId, owner);
      final generate = generateSummary(result.llm,
          isMock: parseModel(result.modelName).provider == 'mock',
          owner: authorization);
      try {
        if (workingCopy == null) {
          await refreshScopedSummary(db, privateKey,
              expectedAuthorization: authorization,
              isCancelled: isCancelled,
              beforeWrite: () => requireLegacyGenerationWriter(db, sessionId),
              generate: generate);
        } else {
          await workingCopy.refreshSummary(privateKey,
              expectedAuthorization: authorization,
              isCancelled: isCancelled,
              generate: generate);
        }
      } on StrictAgentGateException {
        rethrow;
      } on ScopedSummaryScopeException {
        // A revoked grant ends the optional refresh.
      } catch (error) {
        if (!isCancelled()) {
          logSwallowed('handleUser(private summary)', error, redact: true);
        }
      }
    }
  }
  if (promptProjection == PromptProjectionMode.legacy &&
      canRefresh &&
      total >= summaryThreshold &&
      !(cancelToken?.isCancelled ?? false)) {
    final isMock = lastModelProvider == 'mock';
    // 用本次对话的 LLM 做摘要/动态记忆（非 mock 时注入 complete）
    final completer = lastLlm == null
        ? null
        : (List<Map<String, dynamic>> messages,
            {int maxTokens = 0, double temperature = 0}) async {
            final result = await lastLlm!.complete(messages,
                cancelToken: cancelToken,
                params: LLMParams(
                    maxTokens: maxTokens,
                    temperature: temperature,
                    reasoningBudgetTokens: 0));
            return result;
          };
    final summary = await summarize(
      db,
      turnHistory,
      isMock: isMock,
      previousSummary:
          promptProjection == PromptProjectionMode.legacy ? ctx.memory : '',
      tailN: summaryTail,
      maxTokens: summaryMaxTokens,
      temperature: summaryTemperature,
      complete: completer,
    );
    if (promptProjection == PromptProjectionMode.legacy && summary.isNotEmpty) {
      await write(() => (db.update(db.conversations)
            ..where((t) => t.id.equals(sessionId)))
          .write(ConversationsCompanion(memory: Value(summary))));
    }
    if (promptProjection == PromptProjectionMode.legacy) {
      await runDynamicMemory(db, sessionId, turnHistory, emb,
          isMock: isMock,
          complete: completer,
          fenceLegacyGeneration: workingCopy == null,
          storyLineId: effectiveStoryLineId);
    }
  }

  // C12 导演梗概检查点：尾窗之外旧史的全貌压缩（旧史覆盖 = 检查点 ∪ 尾窗
  // 无死角）。仅独立导演 Agent 模式触发（梗概只进导演轮回合槽，C13）；
  // 取消时跳过（LLM 调用），失败降级规则兜底绝不打断回合。
  if (gameEngineJson['director_agent_enabled'] == true &&
      canRefresh &&
      !(cancelToken?.isCancelled ?? false)) {
    try {
      await compactDirectorMemory(
        db,
        sessionId,
        isMock: lastModelProvider == 'mock',
        fenceLegacyGeneration: workingCopy == null,
        complete: lastLlm == null
            ? null
            : (List<Map<String, dynamic>> messages,
                {int maxTokens = 0, double temperature = 0}) async {
                await admitStrictRequest();
                final result = await lastLlm!.complete(messages,
                    cancelToken: cancelToken,
                    params: LLMParams(
                        maxTokens: maxTokens,
                        temperature: temperature,
                        reasoningBudgetTokens: 0));
                return result;
              },
      );
    } catch (e) {
      if (e is StrictAgentGateException) rethrow;
      logSwallowed('handleUser(导演梗概检查点)', e, redact: true); // T2-15
    }
  }

  // Snapshot the final runtime, including the director checkpoint produced
  // above. In coordinator mode this is still only the disposable working DB.
  await write(() => _saveCurrentStoryLineSnapshot(db, sessionId));
  events?.onDone();
  return results;
}

/// Writes a message immediately for the legacy producer, or records it for
/// the coordinator's short atomic commit.  Keeping this adapter at the
/// generation boundary means the default feature-off path remains byte-for-
/// byte compatible with its existing persistence timing.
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

/// C12 导演梗概压缩（触发 → LLM 增量压缩/规则兜底 → 水位推进 → 落
/// runtime.director）。只依据活跃故事线的公开流（variant 行已滤），
/// 梗概绝不依据私密卡/私密蓝图——对齐 thespis 隔离不变式。
/// 未达阈值/导演未开/会话不存在时静默 no-op。
Future<void> compactDirectorMemory(
  AppDatabase db,
  String sessionId, {
  bool isMock = false,
  LlmComplete? complete,
  bool fenceLegacyGeneration = false,
}) async {
  final row = await (db.select(db.conversations)
        ..where((t) => t.id.equals(sessionId)))
      .getSingleOrNull();
  if (row == null) return;
  final view = await loadGameEngineView(db, row);
  if (view['director_agent_enabled'] != true) return;
  final directorData = (view['director'] as Map<String, dynamic>?) ?? {};
  if (directorData['enabled'] != true) return;
  final config = DirectorConfig.fromJson(directorData);

  // 活跃故事线的公开流（与导演轮 turnHistory 同口径）
  final storyLineId = decodeStoryLineState(row.storyLines).currentId;
  final hist = await readEffectiveHistory(db, sessionId, storyLineId);
  final messages = hist
      .map((m) => {
            'role': m.role,
            'content': m.content,
            if (m.characterId != null) 'character_id': m.characterId,
          })
      .toList();
  if (!shouldCompactDirectorMemory(
      config: config, messageCount: messages.length)) {
    return;
  }

  final watermark =
      clampWatermark(config.directorMemoryWatermark, messages.length);
  final segment = messages.sublist(watermark);
  final streamText = directorCheckpointStreamText(segment);
  var newMemory = '';
  if (isMock || complete == null) {
    newMemory = buildDirectorCheckpointRuleBased(
        oldCheckpoint: config.directorMemory, streamText: streamText);
  } else {
    try {
      final raw = await complete(
        [
          {
            'role': 'system',
            'content': directorCheckpointSystemPrompt,
          },
          {
            'role': 'user',
            'content': buildDirectorCheckpointPrompt(
              oldCheckpoint: config.directorMemory,
              streamText: streamText,
            ),
          },
        ],
        maxTokens: 600,
        temperature: 0.3,
      );
      newMemory = raw.trim();
    } on StrictAgentGateException {
      rethrow;
    } catch (e) {
      logSwallowed('_compactDirectorMemory(LLM)', e, redact: true); // T2-15
    }
    if (newMemory.isEmpty) {
      newMemory = buildDirectorCheckpointRuleBased(
          oldCheckpoint: config.directorMemory, streamText: streamText);
    }
  }

  // 水位推进到当前末尾（thespis 同口径：压缩段含仍在尾窗内的近条目无害，
  // 等其滑出尾窗时已在检查点内——覆盖无死角）。
  Future<void> save() => writeDirectorRuntime(
        db,
        sessionId,
        config.copyWith(
          directorMemory: newMemory,
          directorMemoryWatermark: messages.length,
        ),
      );
  if (fenceLegacyGeneration) {
    await legacyGenerationWrite(db, sessionId, save);
  } else {
    await save();
  }
}

// M2-B4 T3：把直写 runtime 的怀疑/真相快照带回 DirectorConfig（write 前）。
Future<DirectorConfig> _carrySuspicionTruthIntoConfig(
  DirectorConfig config,
  AppDatabase db,
  String sessionId,
) async {
  final suspicion = await loadSuspicion(db, sessionId);
  final truths = await loadRevealedTruths(db, sessionId);
  return config.copyWith(
    suspicion: [
      for (final e in suspicion)
        SuspicionEntryLite(
          targetId: e.targetId,
          value: e.value,
          reason: e.reason,
          updatedAt: e.updatedAt,
        ),
    ],
    revealedTruths: [
      for (final t in truths)
        RevealedTruthLite(
          charId: t.charId,
          text: t.text,
          how: t.how,
          knowers: [...t.knowers],
          at: t.at,
        ),
    ],
  );
}

// ─── M2-B4 T3 怀疑台账结算（导演轮 → runtime.director） ─────────────────────
// 导演 LLM 产出 suspicion_updates → applySuspicionUpdates 结算（名字→id 经
// 成员卡显示名 + 玩家别名归一，错名单条跳过）→ 有变化才写回 + 落
// variant='suspicion_ledger' 旁路行（只进玩家渲染）；否则静默。
// 真相揭示不走自动结算——编剧台手动 reveal API（desk.dart revealTruth）。
Future<({String id, String content})?> settleSuspicionFromDirector(
  AppDatabase db, {
  required String sessionId,
  required String storyLineId,
  required DirectorUpdate update,
  required List<String> memberIds,
  required Map<String, Map<String, dynamic>> cards,
  required List<SuspicionEntry> suspicionSnapshot,
  GenerationEvents? events,
  TurnCommitBuffer? commitBuffer,
}) async {
  if (update.suspicionUpdates.isEmpty) return null;
  // 名字→id：成员卡显示名 + id 自指。
  final nameToId = <String, String>{};
  final idToName = <String, String>{};
  for (final id in memberIds) {
    final name = cardDisplayName(cards[id], id);
    if (name.isNotEmpty && name != id) nameToId[name] = id;
    nameToId[id] = id;
    idToName[id] = name.isNotEmpty ? name : id;
  }
  final updates = [
    for (final u in update.suspicionUpdates)
      SuspicionUpdate(target: u.target, change: u.change, reason: u.reason),
  ];
  final after = applySuspicionUpdates(
    suspicionSnapshot.isEmpty ? null : suspicionSnapshot,
    updates,
    nameToId: nameToId,
    now: DateTime.now().millisecondsSinceEpoch,
  );
  final beforeJson = jsonEncode(suspicionRuntimeJson(suspicionSnapshot));
  final afterList = after ?? const <SuspicionEntry>[];
  if (jsonEncode(suspicionRuntimeJson(afterList)) == beforeJson) {
    return null; // 全被跳过（错名/零增量），不写回、不落行
  }
  await writeSuspicion(db, sessionId, afterList.isEmpty ? null : afterList);

  final ledgerJson =
      jsonEncode(suspicionLedgerJson(afterList, idToName: idToName));
  final ledgerRowId = newId();
  await _insertTurnMessage(
    db,
    commitBuffer,
    id: ledgerRowId,
    sessionId: sessionId,
    storyLineId: storyLineId,
    values: MessagesCompanion.insert(
      id: ledgerRowId,
      sessionId: sessionId,
      role: 'assistant',
      content: Value(ledgerJson),
      variant: const Value('suspicion_ledger'),
      storyLineId: Value(storyLineId),
    ),
  );
  events?.onSuspicionLedger(ledgerRowId, ledgerJson);
  return (id: ledgerRowId, content: ledgerJson);
}

// ─── M2-B2 T2 关系回合末评估 ─────────────────────────────────────────────────
// 只基于本轮公开消息（玩家本轮输入 + 本轮各角色正文；variant 旁路行——
// 检定/独白/导演台账——天然不在 results 里），只用规则兜底
// ruleBasedEvaluateDeltas（不调 LLM），不读角色私密卡。
// 本轮作用域保证幂等：每轮文本只评估一次，不随历史窗口重复计数。
// 有 delta 且关系表确有变化才写回 runtime.relationships + 落
// variant='relationship_ledger' 旁路行（只进玩家渲染）；否则静默。
Future<void> evaluateRelationshipsEndOfRound(
  AppDatabase db, {
  required String sessionId,
  required String storyLineId,
  required List<String> memberIds,
  required Map<String, Map<String, dynamic>> cards,
  String? playerText,
  required List<SpeakerResult> results,
  GenerationEvents? events,
  TurnCommitBuffer? commitBuffer,
}) async {
  // 名字→id：成员卡显示名 + 玩家别名；idToName 供台账显示。
  final nameToId = <String, String>{};
  final idToName = <String, String>{};
  for (final id in memberIds) {
    final name = cardDisplayName(cards[id], id);
    if (name.isNotEmpty && name != id) nameToId[name] = id;
    nameToId[id] = id;
    idToName[id] = name.isNotEmpty ? name : id;
  }
  nameToId[relationshipPlayerName] = playerSentinel;
  nameToId['你'] = playerSentinel;
  idToName[playerSentinel] = relationshipPlayerName;

  final stream = <Map<String, dynamic>>[
    if (playerText != null && playerText.trim().isNotEmpty)
      {
        'kind': 'player',
        'speaker': relationshipPlayerName,
        'content': playerText,
      },
    for (final r in results)
      if (!r.quarantined && r.content.isNotEmpty)
        {
          'kind': 'character',
          'speaker': idToName[r.characterId] ?? r.characterId,
          'content': r.content,
        },
  ];
  final deltas = ruleBasedEvaluateDeltas(stream, nameToId: nameToId);
  if (deltas.isEmpty) return;

  final relationships = await loadRelationships(db, sessionId);
  final beforeJson = jsonEncode(relationshipsRuntimeJson(relationships));
  applyRelationshipDeltas(relationships, deltas, nameToId: nameToId);
  if (jsonEncode(relationshipsRuntimeJson(relationships)) == beforeJson) {
    return; // delta 全被跳过（自环/空 id），不写回、不落行
  }
  await writeRelationships(db, sessionId, relationships);

  final ledgerJson = jsonEncode(
      relationshipLedgerJson(relationships, deltas, idToName: idToName));
  final ledgerRowId = newId();
  await _insertTurnMessage(
    db,
    commitBuffer,
    id: ledgerRowId,
    sessionId: sessionId,
    storyLineId: storyLineId,
    values: MessagesCompanion.insert(
      id: ledgerRowId,
      sessionId: sessionId,
      role: 'assistant',
      content: Value(ledgerJson),
      variant: const Value('relationship_ledger'),
      storyLineId: Value(storyLineId),
    ),
  );
  events?.onRelationshipLedger(ledgerRowId, ledgerJson);
}

// ─── 辅助函数 ────────────────────────────────────────────────────────────────

/// 保存当前故事线快照（actor_state + director 写入当前线的 snapshot）。
/// 切换故事线时可恢复，参考 denova story.go。
Future<void> _saveCurrentStoryLineSnapshot(
    AppDatabase db, String sessionId) async {
  final row = await (db.select(db.conversations)
        ..where((t) => t.id.equals(sessionId)))
      .getSingleOrNull();
  if (row == null) return;
  final state = decodeStoryLineState(row.storyLines);
  // 只有当前线不是 main 时才需要保存快照（main 的状态就是 conversations 上的状态）
  if (state.currentId == defaultStoryLineId) return;
  final updated = saveStoryLineSnapshot(
    state,
    state.currentId,
    actorStateJson: row.actorState,
    // v11：快照来源改 runtime.director（Bug B 根治——原读废弃 director 列，
    // 保存的导演运行时实际是空/陈旧数据）
    directorJson: await currentRuntimeDirectorJson(db, sessionId),
  );
  await (db.update(db.conversations)..where((t) => t.id.equals(sessionId)))
      .write(ConversationsCompanion(
          storyLines: Value(encodeStoryLineState(updated))));
}

/// 最近用户消息后已发言的成员（pooled 策略）。
Future<Set<String>> _spokenSinceUserSet(
    AppDatabase db, String sessionId, String storyLineId) async {
  // 从最新往前数，遇到第一条用户消息即停（其后的 assistant 才是「上一轮已发言」）。
  // 原实现只查 assistant 消息，永远看不到 user 边界，导致 pooled 饱和（B7）。
  // 有效版本：与正文历史投影同口径——无 group 独立消息全保留（含 isSelected=false），
  // 有 group 只留选中版；未选旧版不算「已发言」。同秒并列按 rowid 降序定先后，
  // 避免仅靠 createdAt 无法区分同秒的用户/助手边界。
  final recent = await (db.select(db.messages)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.storyLineId.equals(storyLineId) &
            t.visibility.equals('public') &
            t.variant.isNull() & // B10：只渲染旁路行不算「已发言」
            (t.groupId.isNull() |
                t.groupId.equals('') |
                t.isSelected.equals(true)))
        ..orderBy([
          (t) => OrderingTerm.desc(t.createdAt),
          (_) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
        ]))
      .get();
  final spoken = <String>{};
  for (final m in recent) {
    if (m.role == 'user') break;
    if (m.role == 'assistant' && m.characterId != null) {
      spoken.add(m.characterId!);
    }
  }
  return spoken;
}

Future<String> summarize(
  AppDatabase db,
  List<Map<String, dynamic>> messages, {
  required bool isMock,
  bool ownerPrivate = false,
  String previousSummary = '',
  int tailN = 12,
  int maxTokens = 1500,
  double temperature = 0.3,
  LlmComplete? complete,
}) async {
  if (isMock) {
    return '[memory] (mock) 长期记忆占位：对话已进行多轮，要点待真实模型摘要。';
  }
  final tail = messages.length > tailN
      ? messages.sublist(messages.length - tailN)
      : messages;
  final convText = tail
      .where((m) => (m['content']?.toString() ?? '').isNotEmpty)
      .map((m) => '${m['role']}: ${m['content']}')
      .join('\n');
  final oldSummary = previousSummary.trim();
  final summaryInput = [
    if (oldSummary.isNotEmpty) '[Previous summary]\n$oldSummary',
    if (convText.trim().isNotEmpty) '[Recent conversation]\n$convText',
  ].join('\n\n');
  if (summaryInput.trim().isEmpty) return '';
  if (complete == null) return ''; // 无 LLM 注入时不摘要
  final summary = await complete(
    [
      {
        'role': 'system',
        'content':
            ownerPrivate ? _privateSummarySystemPrompt : _summarySystemPrompt,
      },
      {'role': 'user', 'content': summaryInput},
    ],
    maxTokens: maxTokens,
    temperature: temperature,
  );
  return summary.trim();
}

const _summarySystemPrompt =
    'You are a memory compressor. Summarize the conversation '
    'below into a concise third-person summary of durable facts, events, character '
    'states and user preferences that should be remembered long-term. Output only '
    'the summary, no preamble, no markdown.';

const _privateSummarySystemPrompt =
    'You are a private memory compressor for one character agent. Summarize '
    'the supplied public conversation and any previous summary into concise '
    'third-person notes on durable facts, events and character states. '
    'Output only the summary, no preamble, no markdown.';

/// 会话级滞回截断器缓存（跨轮保持指针，前缀稳定）。
///
/// 上限 [_maxTruncators] 个会话，超出按插入序淘汰最旧——会话删除后缓存不会
/// 无限累积（C5 技术债）。Dart 默认 Map 为 LinkedHashMap，keys.first 即最旧。
const _maxTruncators = 64;
final _truncators = <String, ContextTruncate>{};

void _rememberTruncator(String sessionId, int contextWindow) {
  if (_truncators.length >= _maxTruncators) {
    _truncators.remove(_truncators.keys.first);
  }
  _truncators[sessionId] = ContextTruncate(maxContextTokens: contextWindow);
}

/// 改写层的玩家输入脚本：按成员顺序运行每张卡的脚本，宏按脚本所在的卡展开；
/// 几张卡带了同一条脚本时只运行一次。markdownOnly / promptOnly 的脚本不在这里。
String rewriteUserInput(String content,
    Map<String, Map<String, dynamic>> cards, PlayerPersona player) {
  var out = content;
  final seen = <String>{};
  for (final card in cards.values) {
    final scripts = [
      for (final script in cardRegexScripts(card))
        if (seen.add(jsonEncode(script))) script,
    ];
    if (scripts.isEmpty) continue;
    out = applyRegexScripts(out, scripts,
        placement: 'user_input',
        layers: const {RegexLayer.saved},
        macros: promptMacroContext(card, player));
  }
  return out;
}
