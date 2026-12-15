// schema v16 → v17 migration 覆盖：conversations 新增 creation_record
// （批次2修复 F1：单聊创建请求身份/指纹）。
//
// 手工建 v16 conversations 表（user_version=16），用 AppDatabase 打开后：
// - 迁移链只加列，既有行与数据保留；
// - 迁移后的列集合与全新库完全一致；
// - 新列可写入并读回。
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import 'package:muse_app/core/db/app_database.dart';
import 'support/pre_v26_memory_schema.dart';
import 'support/pre_v29_fixture.dart';

void main() {
  late Directory tmpDir;
  late String dbPath;

  setUp(() {
    tmpDir = Directory.systemTemp.createTempSync('muse_v17_migration');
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

  int userVersion(String path) {
    final raw = sqlite3.sqlite3.open(path);
    try {
      return raw.select('PRAGMA user_version').single['user_version'] as int;
    } finally {
      raw.dispose();
    }
  }

  // v16 的 conversations 列（不含 creation_record）。
  const v16Ddl = '''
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
  created_at INTEGER NOT NULL DEFAULT (unixepoch())
);
''';

  test('v16 → v17：加列保留旧行，列集合与全新库一致', () async {
    final raw = sqlite3.sqlite3.open(dbPath);
    raw.execute(v16Ddl);
    raw.execute("INSERT INTO conversations (id, name, mode, member_ids) "
        "VALUES ('old-conv', '旧会话', 'single', '[\"card-1\"]')");
    raw.execute(createPreV26Memories);
    raw.execute(createPreV29Messages);
    raw.execute('PRAGMA user_version = 16');
    raw.dispose();

    final db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    // 旧行与数据保留；迁移出的新列保持 NULL。
    final old = await (db.select(db.conversations)
          ..where((t) => t.id.equals('old-conv')))
        .getSingle();
    expect(old.name, '旧会话');
    expect(old.memberIds, '["card-1"]');
    expect(old.creationRecord, isNull);

    // 新列可写入并读回。
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 'new-conv',
          memberIds: const Value('["card-2"]'),
          creationRecord: const Value('{"operation_id":"op","request":{}}'),
        ));
    final fresh = await (db.select(db.conversations)
          ..where((t) => t.id.equals('new-conv')))
        .getSingle();
    expect(fresh.creationRecord, '{"operation_id":"op","request":{}}');
    await db.close();

    // 迁移链落到当前 schema 版本（v23 起新增 generation_worldbook_snapshots）。
    expect(userVersion(dbPath), 31);
    final migratedCols = columnNames(dbPath, 'conversations');
    expect(migratedCols, contains('creation_record'));

    // 全新库列集合应与迁移后一致（防止迁移漏列/多列）。
    final freshPath = '${tmpDir.path}/fresh.db';
    final freshDb = AppDatabase.forTesting(NativeDatabase(File(freshPath)));
    await freshDb.customSelect('SELECT 1').get(); // 触发建库
    await freshDb.close();
    expect(columnNames(freshPath, 'conversations').toSet(),
        migratedCols.toSet());
  });
}
