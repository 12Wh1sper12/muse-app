// muse 本地数据访问层（离线架构）。
//
// 替代原 REST 客户端：全部操作直接读写本地 drift 数据库。
// 方法签名与旧 ApiClient 一致，UI 调用点无需改动。
//
// 单类 ApiClient 按领域拆分为 part 文件（lib/api/），类与调用方零改动：
//   - api/cards.dart       角色卡 + 内置 GM 模板
//   - api/sessions.dart    会话 CRUD + 会话级配置（世界书挂载/导演/模型覆盖/
//                          ChatParams/游戏引擎配置分层读写）
//   - api/story_lines.dart 故事线（创建/切换/删除/快照）
//   - api/messages.dart    消息读取/编辑/删除/分支版本
//   - api/backup.dart      备份导出/导入（全库 JSON）
//   - api/worldbooks.dart  独立世界书库
//   - api/novels.dart      小说（作品，scenarios 表）
//   - api/manuscript.dart  手稿章节（写作面 W1/W2/W3）+ creatorBrief
//   - api/game.dart        游戏侧：角色直开单聊、幂等创建、会话列表
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:drift/drift.dart';
import 'package:path_provider/path_provider.dart';

import 'core/db/app_database.dart' hide CharacterCard, Conversation;
import 'core/db/app_database.dart' as db_rows show Conversation;
import 'core/db/sqlite_busy_retry.dart';
import 'core/agent_binding.dart';
import 'core/card_art.dart';
import 'core/cards.dart';
import 'core/multi_character.dart';
import 'core/web/web_card.dart';
import 'core/regex.dart';
import 'core/persona.dart';
import 'core/services/persona_store.dart' as persona_store;
import 'core/session_contract.dart';
import 'core/session_model_overrides.dart';
import 'core/backup_package.dart';
import 'core/chat/author_desk.dart';
import 'core/chat/character_turn.dart' show GenerationFailureEvents;
import 'core/chat/director.dart';
import 'core/chat/game_engine_store.dart';
import 'core/state/actor_state.dart' show ActorStateOp, ActorStateOpType;
import 'core/state/story_variables.dart'
    show applyStoryOps, cardVariableUse, storyVariablesActorId;
import 'core/chat/isolation.dart';
import 'core/chat/quarantine.dart';
import 'core/chat/story_line.dart';
import 'core/chat/generation_handler.dart';
import 'core/chat/reviewer.dart';
import 'core/chat/worldbook_scope.dart';
import 'core/chat/worldbook_source_policy.dart';
import 'core/chat/chat_recovery_identity.dart';
import 'core/engine.dart';
import 'core/llm/llm.dart';
import 'core/llm/resolve.dart';
import 'core/llm/chat_params.dart';
import 'core/message_deletion.dart';
import 'core/memory_scope.dart';
import 'core/scoped_summary.dart';
import 'core/turn_coordinator.dart';
import 'core/turn_repository.dart';
import 'core/turn_run_protocol.dart';
import 'core/turn_snapshot.dart';
import 'core/turn_model_snapshot.dart';
import 'core/chat/strict_turn_models.dart';
import 'core/effective_history.dart';
import 'core/state_snapshot.dart';
import 'core/manuscript.dart';
import 'core/writing.dart';
import 'core/writing_agent.dart';
import 'core/writing_agent_protocol.dart';
import 'core/worldbook_generation_protocol.dart';
import 'core/util.dart';
import 'api/backup_validation.dart';
import 'api/chat_contract.dart';
import 'api/library_contract.dart';
import 'api/resource_lock.dart';
import 'api/worldbook_entry_json.dart';
import 'models.dart';

export 'api/chat_contract.dart';
export 'api/library_contract.dart';
export 'core/multi_character.dart';
export 'core/persona.dart';
export 'core/web/web_card.dart'
    show
        WebCardSettings,
        WebCardSignals,
        readWebCardSettings,
        readWebCardSignals,
        cardResourceHosts;
export 'core/regex.dart'
    show CardRegexScript, RegexLayer, describeCardRegexScripts;
export 'api/resource_lock.dart' show ResourceWriteLock, resourceWriteLockPath;
export 'core/agent_binding.dart'
    show
        AgentBindingAction,
        AgentBindingException,
        AgentBindingModelSource,
        AgentBindingProposal,
        AgentBindingScope,
        AgentBindingSettings,
        AgentStateVerification,
        AgentModelRoute,
        StrictAgentBase;
export 'core/session_model_overrides.dart'
    show
        SessionModelSource,
        SessionModelOverride,
        SessionModelOverrideAction,
        SessionModelOverrideProposal,
        SessionModelOverrideSettings;
export 'core/turn_coordinator.dart' show turnCoordinatorDefaultEnabled;

part 'api/cards.dart';
part 'api/sessions.dart';
part 'api/session_isolation.dart';
part 'api/agent_bindings.dart';
part 'api/session_model_overrides.dart';
part 'api/session_worldbooks.dart';
part 'api/story_lines.dart';
part 'api/messages.dart';
part 'api/chat.dart';
part 'api/backup.dart';
part 'api/backup_package.dart';
part 'api/worldbooks.dart';
part 'api/worldbook_management.dart';
part 'api/worldbook_entry_editing.dart';
part 'api/novels.dart';
part 'api/game.dart';
part 'api/group_chat.dart';
part 'api/desk.dart';
part 'api/manuscript.dart';
part 'api/writing.dart';
part 'api/writing_agent.dart';
part 'api/writing_agent_execution.dart';
part 'api/persona.dart';

/// 本地数据访问层（替代 REST ApiClient）。
class ApiClient {
  ApiClient([this.baseUrl = 'local://offline'])
      : _database = null,
        _useDefaultDocumentsDir = true,
        _strictSessionAllowed = _configuredStrictSession,
        _newStrictAllowed = _configuredNewStrict;

  /// Explicit storage injection for local callers and filesystem fault tests.
  ApiClient.withCardArtStore(CardArtStore store,
      [this.baseUrl = 'local://offline'])
      : _artStore = store,
        _database = null,
        _useDefaultDocumentsDir = false,
        _strictSessionAllowed = _configuredStrictSession,
        _newStrictAllowed = _configuredNewStrict;
  ApiClient.forDatabase(AppDatabase database,
      {CardArtStore? cardArtStore,
      StrictSessionAllowed? strictSessionAllowed,
      bool useDefaultDocumentsDir = false})
      : _database = database,
        _artStore = cardArtStore,
        _useDefaultDocumentsDir = useDefaultDocumentsDir,
        _strictSessionAllowed =
            strictSessionAllowed ?? _configuredStrictSession,
        _newStrictAllowed = strictSessionAllowed ?? _configuredNewStrict,
        baseUrl = 'local://offline';

  final StrictSessionAllowed _strictSessionAllowed;
  final StrictSessionAllowed _newStrictAllowed;
  final bool _useDefaultDocumentsDir;

  static bool _configuredStrictSession(String _) => true;
  static bool _configuredNewStrict(String _) =>
      const bool.fromEnvironment('MUSE_NEW_STRICT_SESSIONS',
          defaultValue: true);

  /// 保留字段兼容旧调用；离线模式恒为 local。
  final String baseUrl;

  final AppDatabase? _database;
  AppDatabase get _db => _database ?? Engine.instance.db;

  /// Process-local identity of the underlying database for coordinating
  /// in-flight controllers across distinct [ApiClient] wrappers.
  Object get databaseIdentity => _db;

  /// Observes Drift table invalidations for the tables used by workspace lists.
  ///
  /// Single transactions batch notifications until completion; even if Drift
  /// emits a conservative invalidation on rollback, subsequent reads observe
  /// only committed SQLite state.
  Stream<WorkspaceDataChange> watchWorkspaceChanges() {
    final db = _db;
    final worldbooks = db.worldbooks;
    return db
        .tableUpdates(TableUpdateQuery.onAllTables([
          db.scenarios,
          db.conversations,
          db.manuscriptChapters,
          db.writingWorkspaces,
          db.characterCards,
          db.cardRevisions,
          worldbooks,
          db.messages,
        ]))
        .map((updates) => WorkspaceDataChange(
              shelf: true,
              conversations: updates
                  .any((update) => update.table != worldbooks.actualTableName),
            ));
  }

  // ─── 立绘文件存储（M1 P0-2） ──────────────────────────────────────────────

  CardArtStore? _artStore;
  CardArtStore? _coverStore;

  /// 立绘存储（惰性初始化：首次使用时取应用文档目录）。
  /// 测试环境无 path_provider 时保持 null，立绘相关方法优雅降级。
  Future<CardArtStore?> get artStore async {
    if (_artStore != null) return _artStore;
    if (!_useDefaultDocumentsDir) return null;
    try {
      final dir = await getApplicationDocumentsDirectory();
      _artStore = CardArtStore(dir.path);
    } catch (_) {
      _artStore = null;
    }
    return _artStore;
  }

  /// 小说封面存储（M1 P0-3）：与立绘同根目录、独立 covers 子目录。
  Future<CardArtStore?> get coverStore async {
    if (_coverStore != null) return _coverStore;
    if (_artStore != null) {
      _coverStore = CardArtStore(_artStore!.rootDir, subdir: novelCoverDir);
      return _coverStore;
    }
    if (!_useDefaultDocumentsDir) return null;
    try {
      final dir = await getApplicationDocumentsDirectory();
      _coverStore = CardArtStore(dir.path, subdir: novelCoverDir);
    } catch (_) {
      _coverStore = null;
    }
    return _coverStore;
  }

  /// 卡 data JSON 的 avatar 相对路径 → 绝对路径文件；null 安全回退。
  Future<File?> cardAvatarFile(String? relativePath) async {
    if (relativePath == null || relativePath.isEmpty) return null;
    final store = await artStore;
    if (store == null) return null;
    return store.fileFor(relativePath);
  }

  /// scenarios.cover 相对路径 → 绝对路径文件；null 安全回退。
  Future<File?> novelCoverFile(String? relativePath) async {
    if (relativePath == null || relativePath.isEmpty) return null;
    final store = await coverStore;
    if (store == null) return null;
    return store.fileFor(relativePath);
  }
}
