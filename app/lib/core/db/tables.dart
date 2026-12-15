// drift 数据库表定义（对应 Python backend/app/db.py 的 SQLModel 模型）。
//
// 四张核心表 + R1-R3 字段全部保留：
// - character_cards / conversations / messages / memories
// - conversations 含 worldbook / worldbook_state / director（会话世界书 + 剧情导演）
// - messages 加 group_id / version / is_selected（分支支持，对标 rikkahub MessageNode）
library;

import 'package:drift/drift.dart';

/// 角色卡（完整卡 JSON 存 data 列，与 Python 版一致）。
/// novelId 为 null 表示全局共享卡，非 null 表示归属某本小说（项目内私有）。
class CharacterCards extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get data => text().withDefault(const Constant('{}'))();
  TextColumn get novelId => text().nullable()();

  /// Current immutable revision; data is its legacy read projection.
  TextColumn get currentRevisionId => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// Read-only source archive. The original file is never edited in place.
class CardArchives extends Table {
  TextColumn get id => text()();
  TextColumn get fingerprint => text()();
  TextColumn get sourceName => text()();
  TextColumn get format => text()();
  TextColumn get originalPath => text()();
  TextColumn get rawJson => text()();
  TextColumn get parserVersion => text()();
  TextColumn get compatibility => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  @override
  Set<Column> get primaryKey => {id};
}

class CardRevisions extends Table {
  TextColumn get id => text()();
  TextColumn get cardId => text()();
  TextColumn get archiveId => text().nullable()();
  TextColumn get characterBookWorldbookId => text().nullable()();
  TextColumn get data => text()();
  TextColumn get sourceStatus =>
      text()(); // imported / created / legacy_no_original
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  @override
  Set<Column> get primaryKey => {id};
}

/// Durable ownership and idempotency record across the filesystem/DB boundary.
class CardFileOperations extends Table {
  TextColumn get id => text()();
  TextColumn get fingerprint => text()();
  TextColumn get requestKey => text()();
  TextColumn get kind => text()();
  TextColumn get state => text()(); // pending / failed / committed
  TextColumn get cardId => text()();
  TextColumn get revisionId => text()();
  TextColumn get archiveId => text().nullable()();
  TextColumn get paths => text()();

  /// Original foreign paths are provenance, never local cleanup authority.
  TextColumn get originPaths => text().nullable()();
  TextColumn get scope => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  @override
  Set<Column> get primaryKey => {id};
}

/// Local restore ownership survives replacement of business data. Imported rows
/// are restored_history and cannot authorize filesystem cleanup.
class BackupRestoreOperations extends Table {
  TextColumn get id => text()();
  TextColumn get fingerprint => text()();
  TextColumn get state => text()();
  TextColumn get resources => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  @override
  Set<Column> get primaryKey => {id};
}

/// 会话。字段与 Python Conversation 表一一对应。
/// novelId 指向所属小说（Scenarios 表），null 表示旧数据未归属（迁移期默认归到默认小说）。
class Conversations extends Table {
  TextColumn get id => text()();
  TextColumn get name => text().withDefault(const Constant(''))(); // 会话自定义名
  TextColumn get novelId => text().nullable()(); // 归属的小说 ID
  TextColumn get mode => text().withDefault(const Constant('single'))();
  TextColumn get memberIds => text().withDefault(const Constant('[]'))();
  TextColumn get speakerStrategy =>
      text().withDefault(const Constant('manual'))();
  BoolColumn get autoContinue => boolean().withDefault(const Constant(false))();
  IntColumn get rotationIndex => integer().withDefault(const Constant(0))();
  TextColumn get modelOverride => text().nullable()();
  // ── 会话级 LLM 参数覆盖（JSON：{temperature,topP,maxTokens,reasoning}，可空字段）──
  TextColumn get params => text().nullable()();
  TextColumn get memory => text().nullable()();
  // ── R1 会话级世界书 ──
  TextColumn get worldbook => text().withDefault(const Constant('[]'))();
  TextColumn get worldbookState => text().nullable()();
  // ── 挂载的独立世界书库（JSON 数组，引用 worldbooks.id）──
  TextColumn get worldbookIds => text().withDefault(const Constant('[]'))();
  TextColumn get worldbookSourcePolicy => text().nullable()();
  // ── 游戏引擎配置（schema v11，见 core/chat/game_engine_store.dart）──
  // 结构：{config_overrides: 会话级配置覆盖(sparse patch), runtime: 引擎运行时状态}
  // 生效配置 = 小说级 config（scenarios.data.gameEngineConfig）+ config_overrides。
  // 旧列 director（废弃导演配置）已于 v11 删除；旧 actor_state_system 已改名。
  TextColumn get gameEngineConfig => text().nullable()();
  // ── Actor State 当前值（v11 起单源：blob 内副本已收敛到此列）──
  TextColumn get actorState =>
      text().nullable()(); // current actor state values JSON
  // ── 故事线（参考 denova story.go）──
  TextColumn get storyLines =>
      text().nullable()(); // JSON: [{id, name, created_at, ...}]
  // ── 单聊创建请求身份/指纹（schema v17，批次2修复 F1）──
  // 结构：{operation_id, request:{card, name, opening_kind, opening_text,
  // opening_alternate}}；仅由 startGameChat 在创建事务内写入，重放用它
  // 校验“同身份同请求”，不依赖用户可编辑的开场消息。
  TextColumn get creationRecord => text().nullable()();
  TextColumn get memberRevisions => text().nullable()();
  TextColumn get memoryScope => text().withDefault(const Constant('legacy'))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get strictModelOverrides => text().nullable()();
  TextColumn get isolationMode =>
      text().withDefault(const Constant('legacy'))();
  TextColumn get isolationDecision =>
      text().withDefault(const Constant('pending'))();
  IntColumn get isolationRevision => integer().withDefault(const Constant(0))();
  TextColumn get isolationPendingLines =>
      text().withDefault(const Constant('[]'))();
  TextColumn get isolationRestorePendingLines =>
      text().withDefault(const Constant('[]'))();
  TextColumn get isolationBootstrapLines =>
      text().withDefault(const Constant('[]'))();
  TextColumn get archivedLegacyMemory => text().nullable()();
  TextColumn get isolationRecoveryBindings => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 消息。比 Python 版多 group_id/version/is_selected 支持分支版本。
/// variant（schema v12，剧场模式 B10）：null = 公开消息（进模型上下文）；
/// 非空 = 「只进玩家渲染」的旁路行——持久化但被所有上下文读取方过滤
/// （prompt 组装/turnHistory/工具检索/记忆摄入/会话预览）。取值：
/// - 'dice_check'：检定结果（骰子数学不进模型上下文）
/// - 'monologue'：内心独白（A4 预留，阶段 4）
class Messages extends Table {
  TextColumn get id => text()();
  TextColumn get sessionId => text()();
  TextColumn get role => text()();
  TextColumn get characterId => text().nullable()();
  TextColumn get content => text().withDefault(const Constant(''))();
  TextColumn get modelId => text().nullable()();
  TextColumn get provenance => text().nullable()();
  // ── 分支（rikkahub MessageNode / kelivo groupId+version）──
  TextColumn get groupId => text().nullable()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  BoolColumn get isSelected => boolean().withDefault(const Constant(true))();
  // ── 只渲染旁路（B10，见类注释）──
  TextColumn get variant => text().nullable()();
  // ── 故事线（参考 denova story.go）──
  TextColumn get storyLineId => text().withDefault(const Constant('main'))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get visibility => text().withDefault(const Constant('public'))();
  TextColumn get quarantineReason => text().nullable()();

  @override
  List<String> get customConstraints => [
        "CHECK (visibility IN ('public', 'quarantined'))",
        "CHECK (visibility <> 'public' OR quarantine_reason IS NULL)",
        "CHECK (visibility <> 'quarantined' OR (quarantine_reason IS NOT NULL "
            "AND trim(quarantine_reason) <> '' AND role = 'assistant' "
            "AND variant IS NULL AND character_id IS NOT NULL "
            "AND trim(character_id) <> ''))",
      ];

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
        {groupId, version},
      ];
}

class QuarantineAudits extends Table {
  TextColumn get id => text()();
  TextColumn get sessionId => text()();
  TextColumn get storyLineId => text()();
  TextColumn get messageId => text()();
  TextColumn get characterId => text()();
  TextColumn get action => text()();
  TextColumn get reasonSummary => text().nullable()();
  IntColumn get effectiveHistoryRevisionBefore => integer()();
  IntColumn get effectiveHistoryRevisionAfter => integer()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
        "CHECK (\"action\" IN ('quarantined', 'edited_and_published', 'published_anyway', 'discarded'))",
        'CHECK (effective_history_revision_before >= 0 AND '
            'effective_history_revision_after >= effective_history_revision_before AND '
            'effective_history_revision_after <= effective_history_revision_before + 1)',
        "CHECK (\"action\" <> 'discarded' OR "
            'effective_history_revision_after = effective_history_revision_before)',
      ];
}

/// 向量记忆：对话片段嵌入后入库，检索时按余弦相似度召回。
/// 含事实版本链（prev_id / is_superseded）。
class Memories extends Table {
  TextColumn get id => text()();
  TextColumn get sessionId => text()();
  TextColumn get characterId => text().nullable()();
  TextColumn get content => text().withDefault(const Constant(''))();
  TextColumn get embedding => text().withDefault(const Constant('[]'))();
  RealColumn get importance => real().withDefault(const Constant(0.0))();
  TextColumn get importanceDims => text().withDefault(const Constant('{}'))();
  TextColumn get prevId => text().nullable()();
  BoolColumn get isSuperseded => boolean().withDefault(const Constant(false))();
  TextColumn get storyLineId => text().withDefault(const Constant('main'))();
  TextColumn get visibility =>
      text().withDefault(const Constant('legacy_unclassified'))();
  TextColumn get sourceMessageId => text().nullable()();
  IntColumn get effectiveHistoryRevision =>
      integer().withDefault(const Constant(0))();
  TextColumn get effectiveHistoryDigest =>
      text().withDefault(const Constant(''))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  List<String> get customConstraints => [
        "CHECK (visibility IN ('public', 'private', 'global', 'legacy_unclassified'))",
        "CHECK (visibility NOT IN ('private', 'global') OR character_id IS NOT NULL)",
        "CHECK (effective_history_revision >= 0)",
        "CHECK (visibility <> 'global' OR (effective_history_digest <> '' AND (source_message_id IS NOT NULL OR is_superseded = 1)))",
        "CHECK (effective_history_digest = '' OR (length(effective_history_digest) = 64 AND effective_history_digest NOT GLOB '*[^0-9a-f]*'))",
      ];

  @override
  Set<Column> get primaryKey => {id};
}

/// Frozen v26 binding identity. Bindings are created only when migration or
/// restore has a verifiable card/model/preset tuple.
class CharacterAgentBindings extends Table {
  TextColumn get sessionId => text()();
  TextColumn get storyLineId => text()();
  TextColumn get characterId => text()();
  TextColumn get cardRevisionId => text()();
  TextColumn get modelId => text()();
  TextColumn get presetJson => text().withDefault(const Constant('{}'))();
  IntColumn get revision => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {sessionId, storyLineId, characterId};

  @override
  List<String> get customConstraints => [
        "CHECK (length(session_id) > 0 AND length(story_line_id) > 0 AND length(character_id) > 0)",
        "CHECK (length(card_revision_id) > 0 AND length(model_id) > 0)",
        "CHECK (json_valid(preset_json) AND json_type(preset_json) = 'object')",
        "CHECK (revision >= 0 AND updated_at >= created_at)",
      ];
}

/// Opaque Agent state and its independent authorization and history proof.
class CharacterAgentStates extends Table {
  TextColumn get sessionId => text()();
  TextColumn get storyLineId => text()();
  TextColumn get characterId => text()();
  TextColumn get stateJson => text().withDefault(const Constant('{}'))();
  IntColumn get revision => integer().withDefault(const Constant(0))();
  IntColumn get effectiveHistoryRevision =>
      integer().withDefault(const Constant(0))();
  TextColumn get effectiveHistoryDigest =>
      text().withDefault(const Constant(''))();
  TextColumn get authorizationDigest => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {sessionId, storyLineId, characterId};

  @override
  List<String> get customConstraints => [
        "CHECK (length(session_id) > 0 AND length(story_line_id) > 0 AND length(character_id) > 0)",
        "CHECK (json_valid(state_json) AND json_type(state_json) = 'object')",
        "CHECK (revision >= 0 AND effective_history_revision >= 0)",
        "CHECK (effective_history_digest = '' OR (length(effective_history_digest) = 64 AND effective_history_digest NOT GLOB '*[^0-9a-f]*'))",
        "CHECK (authorization_digest IS NULL OR (length(authorization_digest) = 64 AND authorization_digest NOT GLOB '*[^0-9a-f]*' AND effective_history_digest <> ''))",
        "CHECK (updated_at >= created_at)",
      ];
}

/// Private summary scoped to its own owner, authorization and C4 proof.
class CharacterPrivateSummaries extends Table {
  TextColumn get sessionId => text()();
  TextColumn get storyLineId => text()();
  TextColumn get characterId => text()();
  TextColumn get privateSummary => text().withDefault(const Constant(''))();
  TextColumn get summaryCursorMessageId => text().nullable()();
  IntColumn get summaryCursorRowid => integer().nullable()();
  IntColumn get summaryRevision => integer().withDefault(const Constant(0))();
  IntColumn get revision => integer().withDefault(const Constant(0))();
  IntColumn get effectiveHistoryRevision =>
      integer().withDefault(const Constant(0))();
  TextColumn get effectiveHistoryDigest =>
      text().withDefault(const Constant(''))();
  TextColumn get summaryPrefixMessageId => text().nullable()();
  IntColumn get summaryPrefixRowid => integer().nullable()();
  TextColumn get summaryPrefixDigest => text().nullable()();
  TextColumn get authorizationDigest => text().nullable()();
  IntColumn get nonAppendRevision => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {sessionId, storyLineId, characterId};

  @override
  List<String> get customConstraints => [
        "CHECK (length(session_id) > 0 AND length(story_line_id) > 0 AND length(character_id) > 0)",
        "CHECK ((summary_cursor_message_id IS NULL AND summary_cursor_rowid IS NULL) OR (summary_cursor_message_id IS NOT NULL AND summary_cursor_rowid IS NOT NULL AND summary_cursor_rowid >= 0))",
        "CHECK ((summary_prefix_message_id IS NULL AND summary_prefix_rowid IS NULL AND (summary_prefix_digest IS NULL OR summary_prefix_digest = '')) OR (summary_prefix_message_id IS NOT NULL AND summary_prefix_rowid IS NOT NULL AND summary_prefix_rowid >= 0 AND summary_prefix_digest IS NOT NULL AND length(summary_prefix_digest) = 64 AND summary_prefix_digest NOT GLOB '*[^0-9a-f]*'))",
        "CHECK (summary_revision >= 0 AND revision >= 0 AND effective_history_revision >= 0)",
        "CHECK (effective_history_digest = '' OR (length(effective_history_digest) = 64 AND effective_history_digest NOT GLOB '*[^0-9a-f]*'))",
        "CHECK (authorization_digest IS NULL OR (length(authorization_digest) = 64 AND authorization_digest NOT GLOB '*[^0-9a-f]*'))",
        "CHECK (non_append_revision IS NULL OR (non_append_revision >= 0 AND non_append_revision <= effective_history_revision))",
        "CHECK (updated_at >= created_at)",
      ];
}

/// Public summary scope. Legacy conversations.memory remains independent.
class ConversationPublicSummaries extends Table {
  TextColumn get sessionId => text()();
  TextColumn get storyLineId => text()();
  TextColumn get summary => text().withDefault(const Constant(''))();
  TextColumn get summaryCursorMessageId => text().nullable()();
  IntColumn get summaryCursorRowid => integer().nullable()();
  IntColumn get summaryRevision => integer().withDefault(const Constant(0))();
  IntColumn get effectiveHistoryRevision =>
      integer().withDefault(const Constant(0))();
  TextColumn get effectiveHistoryDigest =>
      text().withDefault(const Constant(''))();
  TextColumn get summaryPrefixMessageId => text().nullable()();
  IntColumn get summaryPrefixRowid => integer().nullable()();
  TextColumn get summaryPrefixDigest => text().nullable()();
  IntColumn get revision => integer().withDefault(const Constant(0))();
  IntColumn get nonAppendRevision => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {sessionId, storyLineId};

  @override
  List<String> get customConstraints => [
        "CHECK (length(session_id) > 0 AND length(story_line_id) > 0)",
        "CHECK ((summary_cursor_message_id IS NULL AND summary_cursor_rowid IS NULL) OR (summary_cursor_message_id IS NOT NULL AND summary_cursor_rowid IS NOT NULL AND summary_cursor_rowid >= 0))",
        "CHECK ((summary_prefix_message_id IS NULL AND summary_prefix_rowid IS NULL AND (summary_prefix_digest IS NULL OR summary_prefix_digest = '')) OR (summary_prefix_message_id IS NOT NULL AND summary_prefix_rowid IS NOT NULL AND summary_prefix_rowid >= 0 AND summary_prefix_digest IS NOT NULL AND length(summary_prefix_digest) = 64 AND summary_prefix_digest NOT GLOB '*[^0-9a-f]*'))",
        "CHECK (summary_revision >= 0 AND revision >= 0 AND effective_history_revision >= 0)",
        "CHECK (effective_history_digest = '' OR (length(effective_history_digest) = 64 AND effective_history_digest NOT GLOB '*[^0-9a-f]*'))",
        "CHECK (non_append_revision IS NULL OR (non_append_revision >= 0 AND non_append_revision <= effective_history_revision))",
        "CHECK (updated_at >= created_at)",
      ];
}

/// LLM 用量统计（缓存命中率计算）。
class UsageStats extends Table {
  TextColumn get id => text()();
  TextColumn get model => text()(); // provider:model
  IntColumn get promptTokens => integer().withDefault(const Constant(0))();
  IntColumn get cachedTokens => integer().withDefault(const Constant(0))();
  IntColumn get completionTokens => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// 独立世界书库（跨会话/角色复用，参考 SillyTavern lorebook）。
/// novelId 为 null 表示全局共享世界书，非 null 表示归属某本小说（项目内私有）。
///
/// loadMode（对齐 denova lore load_mode）：
/// - 'auto'（默认）：按需扫描，关键词命中才注入（条目可单独 constant: true 强制常驻）。
/// - 'resident'：整本常驻，跳过关键词扫描全量注入（仍受 token 预算约束，避免爆上下文）。
///   适合"世界观必读"这类每轮都要 LLM 知道的设定。
class Worldbooks extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get entries =>
      text().withDefault(const Constant('[]'))(); // JSON list
  TextColumn get loadMode =>
      text().withDefault(const Constant('auto'))(); // auto | resident
  IntColumn get recursiveScanning => integer().nullable()(); // 1/0/NULL
  TextColumn get novelId => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// Actor State 模板库（跨会话复用，参考 denova actor_state.go）。
class ActorStateTemplates extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get systemJson => text().withDefault(
      const Constant('{}'))(); // StoryDirectorActorStateSystem JSON
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// 小说（Novel，表名仍为 scenarios）：顶层容器，把项目内私有角色卡 + 世界书 + 导演配置 +
/// Actor State + 写作模式整体组织，实现多会话共享同一套设定。
/// 会话（conversations）通过 novelId 外键归属到某本小说。
/// data JSON 结构（小说级配置，会话级运行时状态仍存 conversations）：
/// {
///   "version": 2,
///   "mode": "single" | "group",
///   "speakerStrategy": "manual" | "natural" | ...,
///   "autoContinue": bool,
///   "gameEngineConfig": { 导演/事件包/Actor State 等配置 },
///   "defaultChatParams": { 默认 LLM 参数 }
/// }
class Scenarios extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get cover => text().nullable()(); // 封面图路径
  TextColumn get data => text().withDefault(const Constant('{}'))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  // ── 作品类型（schema v31）：'game' = 副本（角色扮演），'book' = 书（写作）。
  // 两类共用同一套结构（私有卡/世界书/对话），只决定外壳与可用功能；
  // 由 v31 触发器约束取值，迁移前的行默认归为 'book'。
  TextColumn get kind => text().withDefault(const Constant('book'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// 手稿章节（写作面 W1，schema v13）：一本小说（novelId → scenarios.id）下
/// 按卷（volume 分组名，''=未分卷）组织的线性章节流。
///
/// 机制对齐 denova-src 的三件套：
/// - confirmed：章节「确认完成」状态（仿 denova chapter_statuses.json），
///   确认后 W2 聚合/W3 改稿可把它当作定稿参与引用。
/// - revision：乐观锁版本号（仿 denova revision_conflict），保存时客户端
///   带上读到的旧 revision，UPDATE 时 +1 且 WHERE revision=旧值，影响行数
///   为 0 抛冲突错误，防止多端/多入口互相覆盖。
/// - summary：章节摘要（W2 用，存章节行上，避免另建摘要表）。
///
/// content 为章节正文（Markdown）。updatedAt 由 api 层每次写入刷新。
class ManuscriptChapters extends Table {
  TextColumn get id => text()();
  TextColumn get novelId => text()();
  TextColumn get volume => text().withDefault(const Constant(''))();
  TextColumn get title => text()();
  TextColumn get content => text().withDefault(const Constant(''))();
  TextColumn get summary => text().withDefault(const Constant(''))();
  BoolColumn get confirmed => boolean().withDefault(const Constant(false))();
  IntColumn get revision => integer().withDefault(const Constant(0))();
  IntColumn get sort => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// Last live source at chapter deletion. Never queried as editable manuscript.
class DeletedChapterSources extends Table {
  TextColumn get id => text()();
  TextColumn get novelId => text()();
  IntColumn get revision => integer()();
  TextColumn get title => text()();
  TextColumn get content => text()();
  TextColumn get summary => text()();
  TextColumn get fingerprint => text()();
  DateTimeColumn get deletedAt => dateTime()();
  @override
  Set<Column> get primaryKey => {id};
}

/// One versioned durable buffer per editor, including a commit receipt.
class WritingDrafts extends Table {
  TextColumn get id => text()();
  TextColumn get novelId => text()();
  TextColumn get chapterId => text()();
  IntColumn get version => integer()();
  IntColumn get baseRevision => integer()();
  TextColumn get title => text()();
  TextColumn get content => text()();
  IntColumn get committedRevision => integer().nullable()();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  @override
  Set<Column> get primaryKey => {id};
}

class WritingWorkspaces extends Table {
  TextColumn get novelId => text()();
  TextColumn get chapterId => text()();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  @override
  Set<Column> get primaryKey => {novelId};
}

/// Provenance only. The private card's immutable revisions remain its truth.
class WritingCardSources extends Table {
  TextColumn get cardId => text()();
  TextColumn get novelId => text()();
  TextColumn get sourceCardId => text()();
  TextColumn get sourceRevisionId => text()();
  @override
  Set<Column> get primaryKey => {cardId};
}

/// Independent local writing assistant data. No game runtime or model state.
class WritingAgentSessions extends Table {
  TextColumn get id => text()(); // stable creation operationId
  TextColumn get novelId => text()();
  TextColumn get creationName => text()(); // immutable retry identity
  TextColumn get name => text()();
  TextColumn get taskDraft => text()();
  TextColumn get selection => text()();
  IntColumn get version => integer()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  @override
  Set<Column> get primaryKey => {id};
}

class WritingAgentMessages extends Table {
  TextColumn get id => text()(); // stable append operationId
  TextColumn get novelId => text()();
  TextColumn get sessionId => text()();
  IntColumn get sequence => integer()();
  TextColumn get role => text()(); // user / assistant (suggestion only)
  TextColumn get content => text()();
  DateTimeColumn get createdAt => dateTime()();
  @override
  Set<Column> get primaryKey => {id};
  @override
  List<Set<Column>> get uniqueKeys => [
        {sessionId, sequence}
      ];
}

/// Durable network intent. SQLite commits do not include the provider call.
class WritingAgentRequests extends Table {
  TextColumn get id => text()();
  TextColumn get novelId => text()();
  TextColumn get sessionId => text()();
  TextColumn get snapshot => text()();
  TextColumn get status => text()();
  TextColumn get response => text()();
  DateTimeColumn get createdAt => dateTime()();
  @override
  Set<Column> get primaryKey => {id};
}

/// W2-1b（schema v23）：生成回合世界书快照。按逻辑操作 ID 绑定一轮生成的
/// 授权范围 + 内容版本 + 扫描/命中状态，跨进程可恢复；随会话删除，不随源
/// 世界书级联（W1 删除保护不读本表）。见 core/chat/worldbook_snapshot.dart。
///
/// W2-1b-R1：补 DESIGN 承诺的用户锚反查普通索引（非唯一；UNIQUE
/// operation_id 由列约束另行提供）——不升 schema 版本，v22→v23 的
/// createTable 与全新库 createAll 均会创建。
@TableIndex(
  name: 'generation_worldbook_snapshots_session_anchor_idx',
  columns: {#sessionId, #anchorMessageId},
)
class GenerationWorldbookSnapshots extends Table {
  TextColumn get id => text()();
  TextColumn get operationId => text()();
  TextColumn get sessionId => text()();
  // messages.story_line_id 本身 NOT NULL DEFAULT 'main'，旧会话解码回落
  // 'main'（story_line.dart），不存在 null 线，可安全 NOT NULL。
  TextColumn get storyLineId => text()();
  TextColumn get novelId => text().nullable()();
  // user_turn / saved_user_turn / continue / regenerate
  TextColumn get operationKind => text()();
  // user_message / target_message / none
  TextColumn get anchorType => text()();
  TextColumn get anchorMessageId => text().nullable()();
  IntColumn get anchorVersion => integer().nullable()();
  TextColumn get sourceManifest => text()();
  TextColumn get payloadJson => text()();
  TextColumn get digest => text()();
  IntColumn get formatVersion => integer()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
        {operationId},
      ];
}

/// Reviewed immutable payload and an atomic application receipt.
class WritingAgentProposals extends Table {
  TextColumn get id => text()();
  TextColumn get novelId => text()();
  TextColumn get sessionId => text()();
  TextColumn get requestId => text()();
  TextColumn get payload => text()();
  TextColumn get state => text()();
  TextColumn get receipt => text().nullable()();
  @override
  Set<Column> get primaryKey => {id};
}
