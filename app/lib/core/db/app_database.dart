// drift 数据库：初始化 + 连接 + 迁移链。
//
// 对标 kelivo 的 AppDatabase.open()：WAL 模式 + 独立 isolate（不阻塞 UI）。
// 注意：kelivo 用"版本不符直接重建"，muse 要增量迭代，改用标准 onUpgrade 链。
library;

import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../chat/game_engine_structure.dart';
import 'tables.dart';
import '../session_contract.dart';
import '../scoped_summary.dart';
import 'v26_schema.dart';

part 'app_database.g.dart';

/// muse 离线引擎数据库。
@DriftDatabase(tables: [
  CharacterCards,
  CardArchives,
  CardRevisions,
  CardFileOperations,
  BackupRestoreOperations,
  Conversations,
  Messages,
  QuarantineAudits,
  Memories,
  UsageStats,
  Worldbooks,
  ActorStateTemplates,
  Scenarios,
  ManuscriptChapters,
  DeletedChapterSources,
  WritingDrafts,
  WritingWorkspaces,
  WritingCardSources,
  WritingAgentSessions,
  WritingAgentMessages,
  WritingAgentRequests,
  WritingAgentProposals,
  GenerationWorldbookSnapshots,
  CharacterAgentBindings,
  CharacterAgentStates,
  CharacterPrivateSummaries,
  ConversationPublicSummaries
])
class AppDatabase extends _$AppDatabase {
  final bool _isWorkingCopy;
  final bool usesBackgroundWorkingCopy;

  AppDatabase()
      : _isWorkingCopy = false,
        usesBackgroundWorkingCopy = true,
        super(_openConnection());

  AppDatabase.forTesting(super.executor,
      {this.usesBackgroundWorkingCopy = false})
      : _isWorkingCopy = false;
  AppDatabase.forWorkingCopy(super.executor)
      : _isWorkingCopy = true,
        usesBackgroundWorkingCopy = false;
  AppDatabase.forValidation()
      : _isWorkingCopy = false,
        usesBackgroundWorkingCopy = false,
        super(NativeDatabase.memory());

  @override
  int get schemaVersion => 31;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await transaction(() async {
            await m.createAll();
            await _createTurnRunTables(this);
            await _addHistoryMutationRevision(this);
            await _createV27Objects(this);
            await _createV29Objects(this, m, upgrading: false);
            await _publishV30(this, m, upgrading: false);
            await _publishV31(this, m, upgrading: false);
          });
        },
        onUpgrade: (m, from, to) async {
          if (from > to) {
            throw StateError(
                'database schema version $from is newer than app $to; downgrade blocked');
          }
          if (from == 30) {
            await _validateV30PhysicalSchema(this);
            await _validateV31Absent(this);
            await _createPreMigrationCopy(this, from, hasV26: true);
            await transaction(() async {
              await _validateV30PhysicalSchema(this);
              await _validateV31Absent(this);
              await _publishV31(this, m);
            });
            return;
          }
          await _validateV31Absent(this);
          await _validateV30Columns(this, expected: false);
          if (from == 29) {
            await _validateV29PhysicalSchema(this);
            await _createPreMigrationCopy(this, from, hasV26: true);
            await transaction(() async {
              await _validateV29PhysicalSchema(this);
              await _publishV30(this, m);
              await _publishV31(this, m);
            });
            return;
          }
          await _validateV29Absent(this);
          if (from == 28) {
            await _validateV28PhysicalSchema(this);
            await _createPreMigrationCopy(this, from, hasV26: true);
            await transaction(() async {
              await _validateV28PhysicalSchema(this);
              await _validateV29Absent(this);
              await _createV29Objects(this, m);
              await _publishV30(this, m);
              await _publishV31(this, m);
            });
            return;
          }
          if (from == 27) {
            await _validateV27PhysicalSchema(this);
            await _validateOverrideColumn(this, expected: false);
            await _createPreMigrationCopy(this, from, hasV26: true);
            await transaction(() async {
              await _validateV27PhysicalSchema(this);
              await _validateOverrideColumn(this, expected: false);
              await m.addColumn(
                  conversations, conversations.strictModelOverrides);
              await _createV29Objects(this, m);
              await _publishV30(this, m);
              await _publishV31(this, m);
            });
            return;
          }
          final hasV26 = await _hasV26Objects(this);
          if (from == 26 || hasV26) {
            if (!hasV26 || (from != 25 && from != 26)) {
              throw StateError(
                  'unexpected v26 physical schema for version $from');
            }
            // v26 could persist its DDL before publishing user_version.
            await _validateV26PhysicalSchema(this);
            await _createPreMigrationCopy(this, from, hasV26: true);
            await transaction(() async {
              await _validateV26PhysicalSchema(this);
              await _upgradeV26Tables(this, m);
              await m.addColumn(
                  conversations, conversations.strictModelOverrides);
              await _createV29Objects(this, m);
              await _finishV30Migration(this, m, fromV26: true);
              await _publishV31(this, m);
            });
            return;
          }
          await _validateOldMemoryColumns(this, upgraded: false);
          await _createPreMigrationCopy(this, from, hasV26: false);
          await transaction(() async {
            await m.addColumn(
                conversations, conversations.strictModelOverrides);
            // 注（C5 核实）：conversations 的 worldbook / worldbook_state /
            // memory 都是 v1 基础列（见 tables.dart），迁移链只增列/增表，无需补步骤。
            // v1 → v2：新增 usage_stats 表
            if (from < 2) {
              await m.createTable(usageStats);
            }
            // v2 → v3：conversations 加 name（会话自定义名）+ params（LLM 参数覆盖）
            if (from < 3) {
              await m.addColumn(conversations, conversations.name);
              await m.addColumn(conversations, conversations.params);
            }
            // v3 → v4：新增 worldbooks 独立库
            if (from < 4) {
              await m.createTable(worldbooks);
            }
            // v4 → v5：conversations 加 worldbook_ids（挂载独立世界书库引用）
            if (from < 5) {
              await m.addColumn(conversations, conversations.worldbookIds);
            }
            // v5 → v6：新增 actor_state_templates 表 + conversations 加游戏引擎配置列
            // （v11 起列名 game_engine_config；老版本库中的 actor_state_system 由 v11 步骤改名）
            if (from < 6) {
              await m.createTable(actorStateTemplates);
              await m.addColumn(conversations, conversations.gameEngineConfig);
              await m.addColumn(conversations, conversations.actorState);
            }
            // v6 → v7：messages 加 story_line_id + conversations 加 story_lines
            if (from < 7) {
              await m.addColumn(messages, messages.storyLineId);
              await m.addColumn(conversations, conversations.storyLines);
            }
            // v7 → v8：新增 scenarios 表（剧本包，打包卡/世界书/导演配置实现一键开局）
            if (from < 8) {
              await m.createTable(scenarios);
            }
            // v8 → v9：小说化改造
            // - scenarios 加 cover 列（封面图路径）
            // - conversations 加 novel_id 列（外键指向 scenarios.id）
            // - character_cards 加 novel_id 列（项目内私有）
            // - worldbooks 加 novel_id 列（项目内私有）
            if (from < 9) {
              await m.addColumn(scenarios, scenarios.cover);
              await m.addColumn(conversations, conversations.novelId);
              await m.addColumn(characterCards, characterCards.novelId);
              await m.addColumn(worldbooks, worldbooks.novelId);
            }
            // v9 → v10：worldbooks 加 load_mode 列（对齐 denova lore load_mode）
            // - 'auto'（默认）：按需扫描，关键词命中才注入
            // - 'resident'：整本常驻，跳过关键词扫描全量注入（仍受 token 预算约束）
            if (from < 10) {
              await m.addColumn(worldbooks, worldbooks.loadMode);
            }
            // v10 → v11：游戏引擎配置「配置与运行时分离」（见
            // docs/archive/ui4-game-engine-split-plan.md 与 core/chat/game_engine_store.dart）
            // - actor_state_system 改名 game_engine_config（RENAME COLUMN 保数据）
            // - 列内 blob 拆 {config_overrides, runtime}（D4：旧 config 整体保留为覆盖）
            // - 删除废弃 director 列（唯一读取方故事线快照已改读 runtime.director）
            if (from < 11) {
              final cols =
                  await customSelect('PRAGMA table_info(conversations)').get();
              final names = cols.map((r) => r.read<String>('name')).toSet();
              if (names.contains('actor_state_system') &&
                  !names.contains('game_engine_config')) {
                await customStatement(
                    'ALTER TABLE conversations RENAME COLUMN actor_state_system TO game_engine_config');
              }
              // 数据搬迁：旧结构 blob → {config_overrides, runtime}（纯函数与
              // 备份导入共用 game_engine_structure.dart，单一实现点）
              final rows = await customSelect(
                      'SELECT id, game_engine_config, actor_state FROM conversations')
                  .get();
              for (final r in rows) {
                final raw = r.readNullable<String>('game_engine_config');
                if (raw == null || raw.isEmpty) continue;
                try {
                  final parsed = jsonDecode(raw);
                  if (parsed is! Map<String, dynamic>) continue;
                  if (parsed.containsKey('config_overrides') ||
                      parsed.containsKey('runtime')) {
                    continue; // 已是新结构
                  }
                  final structure = splitLegacyGameEngineBlob(parsed);
                  // T2-14（D3）：pre-v11 bootstrap 路径只写 blob 不写 actor_state
                  // 列——split 无条件丢 blob 内 actor_state 子键，对这类会话是
                  // 静默丢状态。blob 有 actor_state 且列为空时先回填到列。
                  final legacyActorState = parsed['actor_state'];
                  final columnActorState =
                      r.readNullable<String>('actor_state');
                  final needBackfill = legacyActorState
                          is Map<String, dynamic> &&
                      legacyActorState.isNotEmpty &&
                      (columnActorState == null || columnActorState.isEmpty);
                  if (needBackfill) {
                    await customUpdate(
                      'UPDATE conversations SET game_engine_config = ?, actor_state = ? WHERE id = ?',
                      variables: [
                        Variable.withString(jsonEncode(structure)),
                        Variable.withString(jsonEncode(legacyActorState)),
                        Variable.withString(r.read<String>('id')),
                      ],
                    );
                  } else {
                    await customUpdate(
                      'UPDATE conversations SET game_engine_config = ? WHERE id = ?',
                      variables: [
                        Variable.withString(jsonEncode(structure)),
                        Variable.withString(r.read<String>('id')),
                      ],
                    );
                  }
                } catch (e) {
                  // T2-14：失败告警替换空 catch。不上抛（单条脏数据不应中断
                  // 整条迁移链），但必须留下可查的痕迹。
                  developer.log(
                    'v10→v11 迁移单条失败（会话 ${r.read<String>('id')}）：$e',
                    name: 'muse.migration',
                    level: 1000, // SEVERE
                  );
                }
              }
              if (names.contains('director')) {
                await customStatement(
                    'ALTER TABLE conversations DROP COLUMN director');
              }
            }
            // v11 → v12：messages 加 variant 列（剧场模式 B10 检定双轨）。
            // null = 公开消息；'dice_check' = 检定结果旁路行（持久化但只进
            // 玩家渲染，被上下文读取方过滤）。纯加列，无数据搬迁。
            // 表存在性护栏（先例同上）：真实链路 v1 起必有 messages，缺失
            // 说明库已损坏，跳过加列避免迁移链中断。
            if (from < 12) {
              final msgCols =
                  await customSelect('PRAGMA table_info(messages)').get();
              if (msgCols.isNotEmpty) {
                await m.addColumn(messages, messages.variant);
              }
            }
            // v12 → v13：新增 manuscript_chapters 表（写作面 W1，见
            // tables.dart ManuscriptChapters）。纯增表，无数据搬迁。
            if (from < 13) {
              await m.createTable(manuscriptChapters);
            }
            // v13 → v14: TurnRun journal metadata.  These tables deliberately
            // stay outside the generated Drift model: the runtime protocol is a
            // small, feature-gated adapter and keeping its journal independent
            // avoids widening every UI/data query in the existing schema.
            if (from < 14) {
              await _createTurnRunTables(this);
            }
            if (from < 15) {
              await m.createTable(cardArchives);
              await m.createTable(cardRevisions);
              await m.createTable(cardFileOperations);
              final cols =
                  await customSelect('PRAGMA table_info(character_cards)')
                      .get();
              if (cols.isNotEmpty) {
                await m.addColumn(
                    characterCards, characterCards.currentRevisionId);
                await customStatement('''
                INSERT INTO card_revisions (id, card_id, data, source_status, created_at)
                SELECT 'legacy:' || id, id, data, 'legacy_no_original', created_at
                FROM character_cards
              ''');
                await customStatement(
                    "UPDATE character_cards SET current_revision_id = 'legacy:' || id");
              }
            }
            if (from < 16) {
              if (from >= 15) {
                await m.addColumn(
                    cardFileOperations, cardFileOperations.originPaths);
              }
              await m.createTable(backupRestoreOperations);
            }
            // v16 → v17：conversations 加 creation_record（批次2修复 F1：
            // 单聊创建请求身份/指纹，重放校验“同身份同请求”；旧行保持 NULL）。
            // 防御：缺表/已加列的库跳过（与 v15 迁移的 PRAGMA 守卫同风格）。
            if (from < 17) {
              final cols =
                  await customSelect('PRAGMA table_info(conversations)').get();
              final names = cols.map((r) => r.read<String>('name')).toSet();
              if (names.isNotEmpty && !names.contains('creation_record')) {
                await m.addColumn(conversations, conversations.creationRecord);
              }
            }
            if (from < 18) {
              final cols =
                  await customSelect('PRAGMA table_info(conversations)').get();
              final names = cols.map((r) => r.read<String>('name')).toSet();
              if (names.isNotEmpty) {
                if (!names.contains('member_revisions')) {
                  await m.addColumn(
                      conversations, conversations.memberRevisions);
                }
                if (!names.contains('memory_scope')) {
                  await m.addColumn(conversations, conversations.memoryScope);
                }
                await initializeLegacyBindings(this);
              }
            }
            if (from < 19) {
              await m.createTable(writingDrafts);
              await m.createTable(writingWorkspaces);
              await m.createTable(writingCardSources);
            }
            if (from < 20) {
              await m.createTable(writingAgentSessions);
              await m.createTable(writingAgentMessages);
            }
            if (from < 21) {
              await m.createTable(writingAgentRequests);
              await m.createTable(writingAgentProposals);
            }
            if (from < 22) {
              await m.createTable(deletedChapterSources);
            }
            // v22 → v23：新增 generation_worldbook_snapshots（W2-1b 世界书回合
            // 快照，见 core/chat/worldbook_snapshot.dart）。纯增表，无数据搬迁；
            // UNIQUE(operation_id) 由列约束在建表时创建。W2-1b-R1：补 DESIGN
            // 承诺的用户锚反查普通索引。drift 2.31 的 createTable 不建索引且
            // createIndex 不带 IF NOT EXISTS——沿用 _createTurnRunTables 的
            // 幂等 customStatement 风格；全新库走 createAll 已含该索引。
            // 不升 schema 版本。
            if (from < 23) {
              await m.createTable(generationWorldbookSnapshots);
              await customStatement('CREATE INDEX IF NOT EXISTS '
                  'generation_worldbook_snapshots_session_anchor_idx '
                  'ON generation_worldbook_snapshots '
                  '(session_id, anchor_message_id)');
            }
            if (from < 24) {
              await transaction(() async {
                final revisionColumns =
                    await customSelect('PRAGMA table_info(card_revisions)')
                        .get();
                if (from >= 15 &&
                    revisionColumns.isNotEmpty &&
                    !revisionColumns.any((row) =>
                        row.read<String>('name') ==
                        'character_book_worldbook_id')) {
                  await m.addColumn(
                      cardRevisions, cardRevisions.characterBookWorldbookId);
                }
                final sessionColumns =
                    await customSelect('PRAGMA table_info(conversations)')
                        .get();
                if (sessionColumns.isNotEmpty &&
                    !sessionColumns.any((row) =>
                        row.read<String>('name') ==
                        'worldbook_source_policy')) {
                  await m.addColumn(
                      conversations, conversations.worldbookSourcePolicy);
                }
              });
            }
            if (from < 25) {
              final columns =
                  await customSelect('PRAGMA table_info(worldbooks)').get();
              if (columns.isNotEmpty &&
                  !columns.any((row) =>
                      row.read<String>('name') == 'recursive_scanning')) {
                await m.addColumn(worldbooks, worldbooks.recursiveScanning);
              }
            }
            await _rebuildMemories(this, m, hasV26: false);
            await m.createTable(characterAgentBindings);
            await m.createTable(characterAgentStates);
            await m.createTable(characterPrivateSummaries);
            await m.createTable(conversationPublicSummaries);
            await _createTurnRunTables(this);
            await _createV29Objects(this, m);
            await _finishV30Migration(this, m);
            await _publishV31(this, m);
          });
        },
        beforeOpen: (details) async {
          if (!details.wasCreated && !details.hadUpgrade) {
            await _validateV31PhysicalSchema(this);
          }
          // WAL 模式：读写分离，避免长对话大量写入时 UI 卡顿
          await customStatement('PRAGMA journal_mode=WAL');
          await customStatement('PRAGMA foreign_keys=ON');
        },
      );
}

const _v27IndexStatements = [
  'CREATE INDEX IF NOT EXISTS memories_scope_visibility_idx ON memories (session_id, story_line_id, visibility, character_id)',
  'CREATE INDEX IF NOT EXISTS memories_scope_source_idx ON memories (session_id, story_line_id, source_message_id)',
  'CREATE INDEX IF NOT EXISTS memories_scope_revision_idx ON memories (session_id, story_line_id, effective_history_revision)',
  'CREATE INDEX IF NOT EXISTS character_agent_bindings_scope_idx ON character_agent_bindings (session_id, story_line_id)',
  'CREATE INDEX IF NOT EXISTS character_agent_bindings_revision_idx ON character_agent_bindings (card_revision_id)',
  'CREATE INDEX IF NOT EXISTS character_agent_states_scope_revision_idx ON character_agent_states (session_id, story_line_id, effective_history_revision)',
  'CREATE INDEX IF NOT EXISTS character_agent_states_revision_idx ON character_agent_states (session_id, story_line_id, character_id, revision)',
  'CREATE INDEX IF NOT EXISTS character_private_summaries_scope_revision_idx ON character_private_summaries (session_id, story_line_id, effective_history_revision)',
  'CREATE INDEX IF NOT EXISTS conversation_public_summaries_scope_revision_idx ON conversation_public_summaries (session_id, effective_history_revision)',
];

const _nonAppendColumn = 'non_append_revision INTEGER NOT NULL DEFAULT 0 '
    'CHECK (non_append_revision >= 0 AND non_append_revision <= revision)';

Future<void> _addHistoryMutationRevision(AppDatabase db) => db.customStatement(
    'ALTER TABLE turn_story_revisions ADD COLUMN $_nonAppendColumn');

Future<void> _createV27Objects(AppDatabase db) async {
  for (final statement in [
    ..._v27IndexStatements,
    _v27InsertTrigger,
    _v27UpdateTrigger,
  ]) {
    await db.customStatement(statement);
  }
}

Future<void> _finishV30Migration(AppDatabase db, Migrator m,
    {bool fromV26 = false}) async {
  await _addHistoryMutationRevision(db);
  await _addV30Columns(db, m);
  if (fromV26) await stampMigratedPrivateSummaries(db);
  await _createV27Objects(db);
  await _publishV30(db, m, upgrading: false);
}

const _v30Columns = {
  'isolation_mode': ('TEXT', "'legacy'"),
  'isolation_decision': ('TEXT', "'pending'"),
  'isolation_revision': ('INTEGER', '0'),
  'isolation_pending_lines': ('TEXT', "'[]'"),
  'isolation_restore_pending_lines': ('TEXT', "'[]'"),
  'isolation_bootstrap_lines': ('TEXT', "'[]'"),
  'archived_legacy_memory': ('TEXT', null),
  'isolation_recovery_bindings': ('TEXT', null),
};

const _v30InvalidConversation = '''
  NEW.isolation_mode NOT IN ('legacy', 'strict')
  OR (NEW.isolation_mode = 'legacy' AND (
    NEW.isolation_decision NOT IN ('pending', 'retained')
    OR NEW.isolation_pending_lines <> '[]'
    OR NEW.isolation_restore_pending_lines <> '[]'
    OR NEW.isolation_bootstrap_lines <> '[]'))
  OR (NEW.isolation_mode = 'strict' AND (
    NEW.isolation_decision NOT IN ('new', 'upgraded')
    OR NEW.memory_scope <> 'independent'))
  OR typeof(NEW.isolation_revision) <> 'integer'
  OR NEW.isolation_revision < 0
  OR (CASE WHEN json_valid(NEW.isolation_pending_lines)
    THEN json_type(NEW.isolation_pending_lines) <> 'array'
      OR EXISTS (SELECT 1 FROM json_each(NEW.isolation_pending_lines)
        WHERE type <> 'text' OR trim(value) = '')
    ELSE 1 END)
  OR (CASE WHEN json_valid(NEW.isolation_restore_pending_lines)
    THEN json_type(NEW.isolation_restore_pending_lines) <> 'array'
      OR EXISTS (SELECT 1 FROM json_each(NEW.isolation_restore_pending_lines)
        WHERE type <> 'text' OR trim(value) = '')
    ELSE 1 END)
  OR (CASE WHEN json_valid(NEW.isolation_bootstrap_lines)
    THEN json_type(NEW.isolation_bootstrap_lines) <> 'array'
      OR EXISTS (SELECT 1 FROM json_each(NEW.isolation_bootstrap_lines)
        WHERE type <> 'text' OR trim(value) = '')
    ELSE 1 END)
  ''';

const _v30Statements = {
  'conversations_v30_validate_insert':
      'CREATE TRIGGER conversations_v30_validate_insert '
          'BEFORE INSERT ON conversations WHEN $_v30InvalidConversation '
          "BEGIN SELECT RAISE(ABORT, 'invalid session isolation'); END",
  'conversations_v30_validate_update': 'CREATE TRIGGER conversations_v30_validate_update '
      'BEFORE UPDATE OF isolation_mode, isolation_decision, '
      'isolation_revision, isolation_pending_lines, isolation_restore_pending_lines, '
      'isolation_bootstrap_lines, memory_scope ON conversations WHEN '
      "$_v30InvalidConversation OR NEW.isolation_revision < OLD.isolation_revision "
      "OR (OLD.isolation_mode = 'strict' AND NEW.isolation_mode <> 'strict') "
      'OR (NEW.isolation_mode <> OLD.isolation_mode AND '
      'NEW.isolation_revision <= OLD.isolation_revision) '
      "BEGIN SELECT RAISE(ABORT, 'invalid session isolation'); END",
};

Future<void> _validateV30Columns(AppDatabase db,
    {required bool expected}) async {
  final columns = {
    for (final row
        in await db.customSelect('PRAGMA table_xinfo(conversations)').get())
      row.read<String>('name'): row.data,
  };
  for (final entry in _v30Columns.entries) {
    final column = columns[entry.key];
    final (type, defaultValue) = entry.value;
    if (expected
        ? column == null ||
            column['type'] != type ||
            column['notnull'] != (defaultValue == null ? 0 : 1) ||
            column['pk'] != 0 ||
            column['hidden'] != 0 ||
            column['dflt_value'] != defaultValue
        : column != null) {
      throw StateError('v30 schema definition mismatch: ${entry.key}');
    }
  }
  if (!expected &&
      _v30Statements.keys.any((await _schemaObjects(db)).containsKey)) {
    throw StateError('unexpected v30 isolation triggers before migration');
  }
}

Future<void> _validateV30PhysicalSchema(AppDatabase db) async {
  await _validateV29PhysicalSchema(db);
  await _validateV30Columns(db, expected: true);
  await _validateDefinitions(db, 30, _v30Statements);
}

Future<void> _publishV30(AppDatabase db, Migrator m,
    {bool upgrading = true}) async {
  if (upgrading) await _addV30Columns(db, m);
  for (final statement in _v30Statements.values) {
    await db.customStatement(statement);
  }
  if (upgrading || !db._isWorkingCopy) await _validateV30PhysicalSchema(db);
  // Publish the schema and its version in the same SQLite commit.
  await db.customStatement('PRAGMA user_version = 30');
}

Future<void> _addV30Columns(AppDatabase db, Migrator m) async {
  await _validateV30Columns(db, expected: false);
  for (final column in db.conversations.$columns
      .where((column) => _v30Columns.containsKey(column.name))) {
    await m.addColumn(db.conversations, column);
  }
}

const _v31InvalidNovel = "NEW.kind IS NULL OR NEW.kind NOT IN ('game', 'book')";

const _v31Statements = {
  'scenarios_v31_validate_insert': 'CREATE TRIGGER scenarios_v31_validate_insert '
      'BEFORE INSERT ON scenarios WHEN $_v31InvalidNovel '
      "BEGIN SELECT RAISE(ABORT, 'invalid novel kind'); END",
  'scenarios_v31_validate_update': 'CREATE TRIGGER scenarios_v31_validate_update '
      'BEFORE UPDATE OF kind ON scenarios WHEN $_v31InvalidNovel '
      "BEGIN SELECT RAISE(ABORT, 'invalid novel kind'); END",
};

Future<void> _validateV31Absent(AppDatabase db) async {
  final columns = await db.customSelect('PRAGMA table_xinfo(scenarios)').get();
  final objects = await _schemaObjects(db);
  if (columns.any((row) => row.read<String>('name') == 'kind') ||
      _v31Statements.keys.any(objects.containsKey)) {
    throw StateError('unexpected v31 physical objects before migration');
  }
}

Future<void> _validateV31PhysicalSchema(AppDatabase db) async {
  await _validateV30PhysicalSchema(db);
  final column = [
    for (final row
        in await db.customSelect('PRAGMA table_xinfo(scenarios)').get())
      if (row.read<String>('name') == 'kind') row.data,
  ].firstOrNull;
  if (column == null ||
      column['type'] != 'TEXT' ||
      column['notnull'] != 1 ||
      column['pk'] != 0 ||
      column['hidden'] != 0 ||
      column['dflt_value'] != "'book'") {
    throw StateError('v31 schema definition mismatch: scenarios.kind');
  }
  await _validateDefinitions(db, 31, _v31Statements);
}

/// v31 adds the novel kind (game = 副本, book = 书). Rows that predate it are
/// books; the triggers keep the stored value inside the two known kinds.
Future<void> _publishV31(AppDatabase db, Migrator m,
    {bool upgrading = true}) async {
  if (upgrading) {
    final columns =
        await db.customSelect('PRAGMA table_xinfo(scenarios)').get();
    // A chain that created scenarios in this migration already has the column.
    if (columns.isEmpty) {
      await m.createTable(db.scenarios);
    } else if (!columns.any((row) => row.read<String>('name') == 'kind')) {
      await m.addColumn(db.scenarios, db.scenarios.kind);
    }
  }
  for (final statement in _v31Statements.values) {
    await db.customStatement(statement);
  }
  if (upgrading || !db._isWorkingCopy) await _validateV31PhysicalSchema(db);
  // Publish the schema and its version in the same SQLite commit.
  await db.customStatement('PRAGMA user_version = 31');
}

const _v29InvalidMessage = '''
  NEW.visibility IS NULL OR NEW.visibility NOT IN ('public', 'quarantined')
  OR (NEW.visibility = 'public' AND NEW.quarantine_reason IS NOT NULL)
  OR (NEW.visibility = 'quarantined' AND (
    NEW.quarantine_reason IS NULL OR trim(NEW.quarantine_reason) = ''
    OR NEW.role <> 'assistant' OR NEW.variant IS NOT NULL
    OR NEW.character_id IS NULL OR trim(NEW.character_id) = ''))
  ''';

const _v29Statements = {
  'messages_scope_visibility_idx': 'CREATE INDEX messages_scope_visibility_idx '
      'ON messages (session_id, story_line_id, visibility, created_at)',
  'quarantine_audits_scope_created_idx':
      'CREATE INDEX quarantine_audits_scope_created_idx '
          'ON quarantine_audits (session_id, story_line_id, created_at)',
  'quarantine_audits_scope_message_idx':
      'CREATE INDEX quarantine_audits_scope_message_idx '
          'ON quarantine_audits (session_id, story_line_id, message_id)',
  'messages_v29_validate_insert': 'CREATE TRIGGER messages_v29_validate_insert '
      'BEFORE INSERT ON messages WHEN $_v29InvalidMessage '
      "BEGIN SELECT RAISE(ABORT, 'invalid message visibility'); END",
  'messages_v29_validate_update': 'CREATE TRIGGER messages_v29_validate_update '
      'BEFORE UPDATE ON messages WHEN $_v29InvalidMessage '
      "BEGIN SELECT RAISE(ABORT, 'invalid message visibility'); END",
  'quarantine_audits_v29_immutable':
      'CREATE TRIGGER quarantine_audits_v29_immutable '
          'BEFORE UPDATE ON quarantine_audits '
          "BEGIN SELECT RAISE(ABORT, 'quarantine audit is immutable'); END",
  'quarantine_audits_v29_no_replace':
      'CREATE TRIGGER quarantine_audits_v29_no_replace '
          'BEFORE INSERT ON quarantine_audits '
          'WHEN EXISTS (SELECT 1 FROM quarantine_audits WHERE id = NEW.id) '
          "BEGIN SELECT RAISE(ABORT, 'quarantine audit is immutable'); END",
};

Future<void> _createV29Objects(AppDatabase db, Migrator m,
    {bool upgrading = true}) async {
  if (upgrading) {
    await m.addColumn(db.messages, db.messages.visibility);
    await m.addColumn(db.messages, db.messages.quarantineReason);
    await m.createTable(db.quarantineAudits);
  }
  for (final statement in _v29Statements.values) {
    await db.customStatement(statement);
  }
}

Future<void> _validateV29Absent(AppDatabase db) async {
  final objects = await _schemaObjects(db);
  final columns = await db.customSelect('PRAGMA table_xinfo(messages)').get();
  if (objects.containsKey('quarantine_audits') ||
      _v29Statements.keys.any(objects.containsKey) ||
      columns.any((row) => const {'visibility', 'quarantine_reason'}
          .contains(row.read<String>('name')))) {
    throw StateError('unexpected v29 physical objects before migration');
  }
}

Future<void> _validateV29PhysicalSchema(AppDatabase db) async {
  await _validateV28PhysicalSchema(db);
  await _validateDefinitions(db, 29, {
    'quarantine_audits': _tableDefinition(db, db.quarantineAudits),
    ..._v29Statements,
  });
  final columns = {
    for (final row
        in await db.customSelect('PRAGMA table_xinfo(messages)').get())
      row.read<String>('name'): row.data,
  };
  for (final name in ['visibility', 'quarantine_reason']) {
    final column = columns[name];
    final visibility = name == 'visibility';
    if (column == null ||
        column['type'] != 'TEXT' ||
        column['notnull'] != (visibility ? 1 : 0) ||
        column['pk'] != 0 ||
        column['hidden'] != 0 ||
        column['dflt_value'] != (visibility ? "'public'" : null)) {
      throw StateError('v29 schema definition mismatch: messages.$name');
    }
  }
}

Future<void> _validateV28PhysicalSchema(AppDatabase db) async {
  await _validateV27PhysicalSchema(db);
  await _validateOverrideColumn(db, expected: true);
}

Future<void> _validateOverrideColumn(AppDatabase db,
    {required bool expected}) async {
  final columns =
      await db.customSelect('PRAGMA table_xinfo(conversations)').get();
  final column = columns
      .where((row) => row.read<String>('name') == 'strict_model_overrides')
      .singleOrNull;
  if (columns.isEmpty ||
      (expected
          ? column == null ||
              column.read<String>('type').toUpperCase() != 'TEXT' ||
              column.read<int>('notnull') != 0 ||
              column.read<int>('pk') != 0 ||
              column.read<int>('hidden') != 0 ||
              column.data['dflt_value'] != null
          : column != null)) {
    throw StateError('unexpected strict_model_overrides column');
  }
}

Future<void> _rebuildMemories(AppDatabase db, Migrator m,
    {required bool hasV26}) async {
  final columns = db.memories.$columns
      .map((column) => column.name)
      .where((name) => hasV26 || !_v26MemoryColumns.contains(name))
      .join(', ');
  await db
      .customStatement('ALTER TABLE memories RENAME TO memories_before_v27');
  await m.createTable(db.memories);
  await db.customStatement('INSERT INTO memories (rowid, $columns) '
      'SELECT rowid, $columns FROM memories_before_v27');
  await db.customStatement('DROP TABLE memories_before_v27');
}

Future<void> _upgradeV26Tables(AppDatabase db, Migrator m) async {
  await _rebuildMemories(db, m, hasV26: true);
  await db.customStatement(
      'ALTER TABLE character_agent_states RENAME TO character_agent_states_v26');
  await m.createTable(db.characterAgentStates);
  await m.createTable(db.characterPrivateSummaries);
  const stateColumns = 'session_id, story_line_id, character_id, state_json, '
      'revision, effective_history_revision, effective_history_digest, created_at, updated_at';
  // The old shared stamps remain historical metadata. A null authorization
  // digest leaves the opaque payload unavailable to strict reads.
  await db.customStatement('INSERT INTO character_agent_states ($stateColumns) '
      'SELECT $stateColumns FROM character_agent_states_v26');
  const privateColumns =
      'session_id, story_line_id, character_id, private_summary, '
      'summary_cursor_message_id, summary_cursor_rowid, summary_revision, '
      'effective_history_revision, effective_history_digest, summary_prefix_message_id, '
      'summary_prefix_rowid, summary_prefix_digest, revision, created_at, updated_at';
  await db.customStatement(
      'INSERT INTO character_private_summaries ($privateColumns) '
      "SELECT $privateColumns FROM character_agent_states_v26 WHERE trim(private_summary) <> ''");
  await db.customStatement('DROP TABLE character_agent_states_v26');
  await db.customStatement(
      'ALTER TABLE conversation_public_summaries RENAME TO conversation_public_summaries_v26');
  await m.createTable(db.conversationPublicSummaries);
  final publicColumns = db.conversationPublicSummaries.$columns
      .map((column) => column.name)
      .where((name) => name != 'non_append_revision')
      .join(', ');
  await db.customStatement(
      'INSERT INTO conversation_public_summaries ($publicColumns) '
      'SELECT $publicColumns FROM conversation_public_summaries_v26');
  await db.customStatement('DROP TABLE conversation_public_summaries_v26');
}

const _v26MemoryColumns = {
  'story_line_id',
  'visibility',
  'source_message_id',
  'effective_history_revision',
  'effective_history_digest',
};

String _tableDefinition(AppDatabase db, TableInfo table) {
  final context = GenerationContext.fromDb(db, supportsVariables: false);
  context.buffer.write('CREATE TABLE "${table.actualTableName}" (');
  for (final column in table.$columns) {
    column.writeColumnDefinition(context);
    context.buffer.write(', ');
  }
  final key =
      table.$primaryKey.map((column) => column.escapedNameFor(context.dialect));
  context.buffer.write('PRIMARY KEY (${key.join(', ')})');
  for (final constraint in table.asDslTable.customConstraints) {
    context.buffer.write(', $constraint');
  }
  context.buffer.write(')');
  return context.sql;
}

Map<String, String> _v27Definitions(AppDatabase db) {
  final statements = [
    ..._v27IndexStatements,
    _v27InsertTrigger,
    _v27UpdateTrigger,
  ];
  final objectName = RegExp(r'CREATE (?:INDEX|TRIGGER) IF NOT EXISTS (\w+)');
  return {
    for (final table in <TableInfo>[
      db.memories,
      db.characterAgentBindings,
      db.characterAgentStates,
      db.characterPrivateSummaries,
      db.conversationPublicSummaries,
    ])
      table.actualTableName: _tableDefinition(db, table),
    'turn_story_revisions': v26SchemaDefinitions['turn_story_revisions']!
        .replaceFirst('PRIMARY KEY', '$_nonAppendColumn, PRIMARY KEY'),
    for (final statement in statements)
      objectName.firstMatch(statement)!.group(1)!: statement,
  };
}

Future<Map<String, String?>> _schemaObjects(AppDatabase db) async {
  final rows =
      await db.customSelect('SELECT name, sql FROM sqlite_master').get();
  return {
    for (final row in rows)
      row.read<String>('name'): row.readNullable<String>('sql')
  };
}

bool _isV26Object(String name) =>
    name != 'memories' &&
    name != 'turn_story_revisions' &&
    v26SchemaDefinitions.containsKey(name);

Future<bool> _hasV26Objects(AppDatabase db) async {
  final schema = await _schemaObjects(db);
  final columns = await db.customSelect('PRAGMA table_xinfo(memories)').get();
  return schema.keys.any(_isV26Object) ||
      columns
          .any((row) => _v26MemoryColumns.contains(row.read<String>('name')));
}

String _schemaSql(String sql) {
  final tokens =
      RegExp(r"""'(?:[^']|'')*'|"[^"]*"|[a-zA-Z_][a-zA-Z_0-9]*|[^\s;]""");
  return tokens.allMatches(sql.replaceFirst('IF NOT EXISTS ', '')).map((match) {
    final token = match.group(0)!;
    return token.startsWith("'")
        ? token
        : token.replaceAll('"', '').toLowerCase();
  }).join(' ');
}

Future<void> _validateOldMemoryColumns(AppDatabase db,
    {required bool upgraded}) async {
  final rows = await db.customSelect('PRAGMA table_xinfo(memories)').get();
  final actual = {for (final row in rows) row.read<String>('name'): row.data};
  final reference = sqlite.sqlite3.openInMemory();
  try {
    reference.execute(v26SchemaDefinitions['memories']!);
    final expected = reference.select('PRAGMA table_xinfo(memories)').where(
        (column) => upgraded || !_v26MemoryColumns.contains(column['name']));
    if (actual.length != expected.length) {
      throw StateError('memories columns do not match the expected schema');
    }
    for (final column in expected) {
      final name = column['name'] as String;
      final persisted = actual[name];
      if (persisted == null ||
          ['type', 'notnull', 'pk', 'hidden']
              .any((field) => persisted[field] != column[field]) ||
          (_v26MemoryColumns.contains(name) &&
              persisted['dflt_value'] != column['dflt_value'])) {
        throw StateError('memories.$name does not match the expected schema');
      }
    }
  } finally {
    reference.dispose();
  }
}

Future<void> _validateV26PhysicalSchema(AppDatabase db) async {
  await _validateOldMemoryColumns(db, upgraded: true);
  // Upgraded v25 memories had column declarations plus native triggers, while
  // freshly created v26 also had table CHECKs. Both converge on the same v27 DDL.
  await _validateDefinitions(db, 26, {
    for (final entry in v26SchemaDefinitions.entries)
      if (entry.key != 'memories') entry.key: entry.value,
  });
}

Future<void> _validateV27PhysicalSchema(AppDatabase db) =>
    _validateDefinitions(db, 27, _v27Definitions(db));

Future<void> _validateDefinitions(
    AppDatabase db, int version, Map<String, String> expected) async {
  final actual = await _schemaObjects(db);
  for (final MapEntry(:key, :value) in expected.entries) {
    final sql = actual[key];
    if (sql == null || _schemaSql(sql) != _schemaSql(value)) {
      throw StateError('v$version schema definition mismatch: $key');
    }
  }
  if (version == 27 &&
      (actual.containsKey('memories_v26_validate_insert') ||
          actual.containsKey('memories_v26_validate_update'))) {
    throw StateError('v27 contains retired memory triggers');
  }
}

const _v27InvalidMemory = '''
    NEW.visibility NOT IN ('public', 'private', 'global', 'legacy_unclassified')
      OR (NEW.visibility IN ('private', 'global') AND NEW.character_id IS NULL)
      OR (NEW.visibility = 'global' AND
          (NEW.effective_history_digest = '' OR
           (NEW.source_message_id IS NULL AND NEW.is_superseded = 0)))
      OR NEW.effective_history_revision < 0
      OR (NEW.effective_history_digest <> '' AND
          (length(NEW.effective_history_digest) <> 64 OR
           NEW.effective_history_digest GLOB '*[^0-9a-f]*'))
  ''';
const _v27InsertTrigger = '''
    CREATE TRIGGER IF NOT EXISTS memories_v27_validate_insert
    BEFORE INSERT ON memories WHEN $_v27InvalidMemory
    BEGIN SELECT RAISE(ABORT, 'invalid v27 memory scope'); END
  ''';
const _v27UpdateTrigger = '''
    CREATE TRIGGER IF NOT EXISTS memories_v27_validate_update
    BEFORE UPDATE OF visibility, character_id, effective_history_revision,
      effective_history_digest, source_message_id, is_superseded ON memories
    WHEN $_v27InvalidMemory
    BEGIN SELECT RAISE(ABORT, 'invalid v27 memory scope'); END
  ''';

Future<void> _createPreMigrationCopy(AppDatabase db, int sourceVersion,
    {required bool hasV26}) async {
  final main = (await db.customSelect('PRAGMA database_list').get())
      .firstWhere((row) => row.read<int>('seq') == 0);
  final path = main.read<String>('file');
  if (path.isEmpty) return;
  final checkpoint =
      await db.customSelect('PRAGMA wal_checkpoint(TRUNCATE)').getSingle();
  if (checkpoint.read<int>('busy') != 0 ||
      checkpoint.read<int>('checkpointed') < checkpoint.read<int>('log')) {
    throw StateError('database checkpoint incomplete; migration deferred');
  }

  final source = File(path);
  final staging = await source.parent.createTemp('.muse-migration-');
  final now = DateTime.now().toUtc();
  final stamp = now.toIso8601String().replaceAll(RegExp(r'[^0-9]'), '');
  final nonce = p.basename(staging.path).substring('.muse-migration-'.length);
  final backup = File('$path.v$sourceVersion-pre-migration-$stamp-$nonce.db');
  try {
    final staged = File(p.join(staging.path, 'backup.db'));
    // SQLite's backup API also includes writes committed after checkpoint,
    // preserves rowids, and gives the copy one consistent database snapshot.
    final original = sqlite.sqlite3.open(path, mode: sqlite.OpenMode.readOnly);
    try {
      final destination = sqlite.sqlite3.open(staged.path);
      try {
        await original.backup(destination, nPage: -1).drain<void>();
        final copyHasV26 = destination
            .select('SELECT name FROM sqlite_master')
            .any((row) => _isV26Object(row['name'] as String));
        if (destination.userVersion != sourceVersion || copyHasV26 != hasV26) {
          throw StateError('migration source changed while copying');
        }
      } finally {
        destination.dispose();
      }
    } finally {
      original.dispose();
    }
    final metadata = File(p.join(staging.path, 'backup.json'));
    await metadata.writeAsString(
        jsonEncode({
          'source': p.basename(path),
          'schemaVersion': sourceVersion,
          'createdAt': now.toIso8601String(),
          'retention': 'keep latest 3 pre-migration copies for this database',
        }),
        flush: true);
    await metadata.rename('${backup.path}.json');
    await staged.rename(backup.path);
  } finally {
    await staging.delete(recursive: true);
  }

  final prefix = RegExp.escape(p.basename(path));
  final pattern = RegExp(
      '^$prefix' r'\.v[0-9]+-pre-migration-([0-9]+)(?:-[a-zA-Z0-9_-]+)?\.db$');
  final copies = [
    for (final file in await source.parent.list(followLinks: false).toList())
      if (file is File)
        if (pattern.firstMatch(p.basename(file.path)) case final match?)
          (file: file, stamp: match.group(1)!),
  ]..sort((a, b) => b.stamp.compareTo(a.stamp));
  for (final copy in copies.skip(3)) {
    await copy.file.delete();
    final metadata = File('${copy.file.path}.json');
    if (await metadata.exists()) await metadata.delete();
  }
}

/// Creates the durable boundary used by the optional turn coordinator.
///
/// The regular application tables remain generated Drift tables.  TurnRun is
/// intentionally represented as a narrow SQL journal so old v13 backups and
/// queries remain readable while the coordinator is rolled out behind its
/// feature boundary.  All statements are idempotent for interrupted creates.
Future<void> _createTurnRunTables(AppDatabase db) async {
  await db.customStatement('''
    CREATE TABLE IF NOT EXISTS turn_session_revisions (
      session_id TEXT NOT NULL PRIMARY KEY,
      revision INTEGER NOT NULL DEFAULT 0
    )
  ''');
  await db.customStatement('''
    CREATE TABLE IF NOT EXISTS turn_story_revisions (
      session_id TEXT NOT NULL,
      story_line_id TEXT NOT NULL,
      revision INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY (session_id, story_line_id)
    )
  ''');
  await db.customStatement('''
    CREATE TABLE IF NOT EXISTS turn_runs (
      run_id TEXT NOT NULL PRIMARY KEY,
      session_id TEXT NOT NULL,
      story_line_id TEXT NOT NULL,
      owner_id TEXT NOT NULL,
      base_session_revision INTEGER NOT NULL,
      base_story_revision INTEGER NOT NULL,
      phase TEXT NOT NULL,
      active_attempt_id TEXT,
      lease_expires_at INTEGER NOT NULL,
      committed_session_revision INTEGER,
      committed_story_revision INTEGER,
      error_code TEXT,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )
  ''');
  await db.customStatement('''
    CREATE INDEX IF NOT EXISTS turn_runs_session_phase_idx
      ON turn_runs (session_id, phase)
  ''');
  await db.customStatement('''
    CREATE TABLE IF NOT EXISTS turn_attempts (
      run_id TEXT NOT NULL,
      attempt_id TEXT NOT NULL,
      attempt_number INTEGER NOT NULL,
      phase TEXT NOT NULL,
      error_code TEXT,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      PRIMARY KEY (run_id, attempt_id)
    )
  ''');
  await db.customStatement('''
    CREATE TABLE IF NOT EXISTS turn_effects (
      run_id TEXT NOT NULL,
      effect_id TEXT NOT NULL,
      attempt_id TEXT NOT NULL,
      story_line_id TEXT NOT NULL,
      kind TEXT NOT NULL,
      fingerprint TEXT NOT NULL,
      status TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (run_id, effect_id)
    )
  ''');
  await db.customStatement('''
    CREATE TABLE IF NOT EXISTS turn_events (
      run_id TEXT NOT NULL,
      sequence INTEGER NOT NULL,
      attempt_id TEXT NOT NULL,
      session_id TEXT NOT NULL,
      story_line_id TEXT NOT NULL,
      base_session_revision INTEGER NOT NULL,
      base_story_revision INTEGER NOT NULL,
      kind TEXT NOT NULL,
      semantics TEXT NOT NULL,
      payload_json TEXT,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (run_id, sequence)
    )
  ''');
}

/// 打开数据库连接：
/// - 移动端/桌面用 NativeDatabase.createInBackground()（独立 isolate）
/// - 测试环境走内存库（由 AppDatabase.forTesting 传入）
LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'muse.db'));
    return NativeDatabase.createInBackground(file, setup: (database) {
      // Short TurnRun writers may contend with another process/connection.
      // A bounded wait permits the first writer to finish without retrying a
      // provider request or holding a transaction across network work.
      database.execute('PRAGMA busy_timeout=3000');
    });
  });
}
