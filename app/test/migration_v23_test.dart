// schema v22 → v23 迁移覆盖：新增 generation_worldbook_snapshots
// （W2-1b 世界书回合快照）。
//
// 手工建 v22 库（user_version=22，含 v22 全部既有表的关键列），用
// AppDatabase 打开后：
// - 迁移链只建新表，既有行与数据保留；
// - 迁移后的列集合与全新库完全一致；
// - user_version = 23；
// - 新表可写入并读回（含 UNIQUE(operation_id) 约束）。
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import 'package:muse_app/core/db/app_database.dart';
import 'support/pre_v26_memory_schema.dart';

void main() {
  late Directory tmpDir;
  late String dbPath;

  setUp(() {
    tmpDir = Directory.systemTemp.createTempSync('muse_v23_migration');
    dbPath = '${tmpDir.path}/muse.db';
  });

  tearDown(() {
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  List<String> columnNames(String path, String table) {
    final raw = sqlite3.sqlite3.open(path);
    try {
      return raw
          .select('PRAGMA table_info($table)')
          .map((r) => r['name'] as String)
          .toList();
    } finally {
      raw.dispose();
    }
  }

  /// W2-1b-R1：普通索引（非唯一）的完整断言——索引名、列序（session_id、
  /// anchor_message_id）、unique = 0。不得把 UNIQUE 自动索引当成它。
  void expectSessionAnchorIndex(String path) {
    final raw = sqlite3.sqlite3.open(path);
    try {
      final indexes = raw.select(
          'PRAGMA index_list(generation_worldbook_snapshots)');
      final entry = indexes
          .where((r) => r['name'] == 'generation_worldbook_snapshots_session_anchor_idx')
          .toList();
      expect(entry, hasLength(1));
      expect(entry.single['unique'] as int, 0);
      final columns = raw.select(
          "PRAGMA index_info('generation_worldbook_snapshots_session_anchor_idx')");
      expect(columns.map((r) => r['name'] as String).toList(),
          ['session_id', 'anchor_message_id']);
      // UNIQUE(operation_id) 的自动索引独立存在（unique = 1）。
      final uniqueOps = indexes
          .where((r) => (r['unique'] as int) == 1)
          .map((r) => r['name'] as String)
          .toList();
      expect(uniqueOps, isNotEmpty);
      expect(uniqueOps,
          isNot(contains('generation_worldbook_snapshots_session_anchor_idx')));
    } finally {
      raw.dispose();
    }
  }

  int userVersion(String path) {
    final raw = sqlite3.sqlite3.open(path);
    try {
      return raw.select('PRAGMA user_version').single['user_version'] as int;
    } finally {
      raw.dispose();
    }
  }

  // v22 的核心业务表 DDL（迁移链在 v23 只新增快照表，不改既有表；
  // 这里建迁移实际会触碰的最小集合 + 关键数据表以验证保留）。
  const v22Ddl = '''
CREATE TABLE conversations (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL DEFAULT '',
  novel_id TEXT,
  mode TEXT NOT NULL DEFAULT 'single',
  member_ids TEXT NOT NULL DEFAULT '[]',
  speaker_strategy TEXT NOT NULL DEFAULT 'manual',
  auto_continue INTEGER NOT NULL DEFAULT 0,
  rotation_index INTEGER NOT NULL DEFAULT 0,
  model_override TEXT,
  params TEXT,
  memory TEXT,
  worldbook TEXT NOT NULL DEFAULT '[]',
  worldbook_state TEXT,
  worldbook_ids TEXT NOT NULL DEFAULT '[]',
  game_engine_config TEXT,
  actor_state TEXT,
  story_lines TEXT,
  creation_record TEXT,
  member_revisions TEXT,
  memory_scope TEXT NOT NULL DEFAULT 'legacy',
  created_at INTEGER NOT NULL DEFAULT (unixepoch())
);
CREATE TABLE messages (
  id TEXT NOT NULL PRIMARY KEY,
  session_id TEXT NOT NULL,
  role TEXT NOT NULL,
  character_id TEXT,
  content TEXT NOT NULL DEFAULT '',
  model_id TEXT,
  provenance TEXT,
  group_id TEXT,
  version INTEGER NOT NULL DEFAULT 0,
  is_selected INTEGER NOT NULL DEFAULT 1,
  variant TEXT,
  story_line_id TEXT NOT NULL DEFAULT 'main',
  created_at INTEGER NOT NULL DEFAULT (unixepoch())
);
CREATE TABLE worldbooks (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  entries TEXT NOT NULL DEFAULT '[]',
  load_mode TEXT NOT NULL DEFAULT 'auto',
  novel_id TEXT,
  created_at INTEGER NOT NULL DEFAULT (unixepoch())
);
CREATE TABLE turn_runs (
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
);
''';

  test('v22 → v23：建新表保留旧行，列集合与全新库一致，新表可用', () async {
    final raw = sqlite3.sqlite3.open(dbPath);
    raw.execute(v22Ddl);
    raw.execute("INSERT INTO conversations (id, name, mode, member_ids, "
        "memory_scope) VALUES ('old-conv', '旧会话', 'single', '[\"card-1\"]', "
        "'legacy')");
    raw.execute("INSERT INTO messages (id, session_id, role, content) VALUES "
        "('old-msg', 'old-conv', 'user', '旧消息')");
    raw.execute("INSERT INTO worldbooks (id, name, entries) VALUES "
        "('old-book', '旧书', '[{\"uid\":1}]')");
    raw.execute(createPreV26Memories);
    raw.execute('PRAGMA user_version = 22');
    raw.dispose();
    expect(userVersion(dbPath), 22);
    expect(columnNames(dbPath, 'generation_worldbook_snapshots'), isEmpty);

    final db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    try {
      // 既有数据完好。
      final conv = await (db.select(db.conversations)
            ..where((t) => t.id.equals('old-conv')))
          .getSingle();
      expect(conv.name, '旧会话');
      expect(conv.memoryScope, 'legacy');
      final msg = await (db.select(db.messages)
            ..where((t) => t.id.equals('old-msg')))
          .getSingle();
      expect(msg.content, '旧消息');
      final book = await (db.select(db.worldbooks)
            ..where((t) => t.id.equals('old-book')))
          .getSingle();
      expect(book.entries, '[{"uid":1}]');

      // 新表可写入并读回。
      await db.into(db.generationWorldbookSnapshots).insert(
          GenerationWorldbookSnapshotsCompanion.insert(
              id: 'snap-1',
              operationId: 'op-1',
              sessionId: 'old-conv',
              storyLineId: 'main',
              operationKind: 'user_turn',
              anchorType: 'user_message',
              anchorMessageId: const Value('old-msg'),
              anchorVersion: const Value(0),
              sourceManifest: '{}',
              payloadJson: '{}',
              digest: 'd',
              formatVersion: 1));
      final rows = await db.select(db.generationWorldbookSnapshots).get();
      expect(rows, hasLength(1));
      expect(rows.single.operationId, 'op-1');

      // UNIQUE(operation_id) 生效。
      await expectLater(
          () => db.into(db.generationWorldbookSnapshots).insert(
              GenerationWorldbookSnapshotsCompanion.insert(
                  id: 'snap-2',
                  operationId: 'op-1',
                  sessionId: 'old-conv',
                  storyLineId: 'main',
                  operationKind: 'user_turn',
                  anchorType: 'none',
                  sourceManifest: '{}',
                  payloadJson: '{}',
                  digest: 'd',
                  formatVersion: 1)),
          throwsA(anything));

      // 迁移后的列集合与全新库一致。
      final fresh = AppDatabase.forTesting(NativeDatabase.memory());
      try {
        final freshCols =
            await fresh.customSelect('PRAGMA table_info(generation_worldbook_snapshots)').get();
        final migratedCols =
            await db.customSelect('PRAGMA table_info(generation_worldbook_snapshots)').get();
        expect(migratedCols.map((r) => r.read<String>('name')).toList(),
            freshCols.map((r) => r.read<String>('name')).toList());
      } finally {
        await fresh.close();
      }
    } finally {
      await db.close();
    }
    expect(userVersion(dbPath), 31);
    // W2-1b-R1：v22→v23 迁移库带用户锚普通索引。
    expectSessionAnchorIndex(dbPath);
  });

  test('全新库直接建 v23：新表存在且带唯一索引', () async {
    final db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    await db.customSelect('SELECT 1').get();
    await db.close();
    expect(userVersion(dbPath), 31);
    expect(columnNames(dbPath, 'generation_worldbook_snapshots'), isNotEmpty);
    final raw = sqlite3.sqlite3.open(dbPath);
    try {
      final indexes = raw
          .select("SELECT name FROM sqlite_master WHERE type='index' AND "
              "tbl_name='generation_worldbook_snapshots'")
          .map((r) => r['name'] as String)
          .toList();
      expect(indexes, isNotEmpty);
    } finally {
      raw.dispose();
    }
    // W2-1b-R1：全新库同样带用户锚普通索引。
    expectSessionAnchorIndex(dbPath);
  });
}
