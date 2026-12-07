// schema v12 → v14 migration coverage: manually mark an empty v12 database
// (user_version=12), open with AppDatabase, and assert the v13 manuscript
// table plus the v14 TurnRun journal are present.
//
// v13 adds manuscript_chapters; v14 adds the idempotent TurnRun journal.
import 'dart:io';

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
    tmpDir = Directory.systemTemp.createTempSync('muse_v13_migration');
    dbPath = '${tmpDir.path}/muse.db';
  });

  tearDown(() {
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  List<Map<String, dynamic>> tableInfo(sqlite3.Database db, String table) {
    final res = db.select('PRAGMA table_info($table)');
    return res
        .map((r) => {
              'name': r['name'] as String,
              'type': r['type'] as String,
              'notnull': r['notnull'] as int,
              'dflt_value': r['dflt_value'],
            })
        .toList();
  }

  test('v12 → v14：manuscript 与 TurnRun 表创建，列与默认值齐全', () async {
    // 手工建 v12 空库（只声明版本，无 manuscript_chapters）
    final raw = sqlite3.sqlite3.open(dbPath);
    raw.execute('CREATE TABLE conversations (id TEXT PRIMARY KEY)');
    raw.execute(createPreV26Memories);
    raw.execute(createPreV29Messages);
    raw.execute('PRAGMA user_version = 12');
    raw.dispose();

    final db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    addTearDown(() => db.close());

    // 列结构：11 列全在
    final cols =
        await db.customSelect('PRAGMA table_info(manuscript_chapters)').get();
    final names = cols.map((r) => r.read<String>('name')).toSet();
    expect(names, {
      'id',
      'novel_id',
      'volume',
      'title',
      'content',
      'summary',
      'confirmed',
      'revision',
      'sort',
      'created_at',
      'updated_at',
    });

    // 乐观锁/确认态默认值：直接插一行裸 id+novel_id+title，其余走默认
    await db.into(db.manuscriptChapters).insert(
          ManuscriptChaptersCompanion.insert(
            id: 'ch1',
            novelId: 'novel1',
            title: '序章',
          ),
        );
    final row = await (db.select(db.manuscriptChapters)
          ..where((t) => t.id.equals('ch1')))
        .getSingle();
    expect(row.volume, '');
    expect(row.content, '');
    expect(row.summary, '');
    expect(row.confirmed, false);
    expect(row.revision, 0);
    expect(row.sort, 0);

    // v12→v17 migration chain leaves schemaVersion at the current version
    // （v17 追加 conversations.creation_record；见 migration_v17_test）。
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 30);
    final journalTables = await db
        .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name LIKE 'turn_%'")
        .get();
    expect(
        journalTables.map((r) => r.read<String>('name')),
        containsAll([
          'turn_session_revisions',
          'turn_story_revisions',
          'turn_runs',
          'turn_attempts',
          'turn_effects',
          'turn_events',
        ]));
  });

  test('往返一致：onCreate 全新库与 v12→v14 迁移库的表结构完全相同', () async {
    // 迁移库：手工 v12 → AppDatabase 打开触发迁移 → 关闭后用裸连接读结构
    final raw = sqlite3.sqlite3.open(dbPath);
    raw.execute('CREATE TABLE conversations (id TEXT PRIMARY KEY)');
    raw.execute(createPreV26Memories);
    raw.execute(createPreV29Messages);
    raw.execute('PRAGMA user_version = 12');
    raw.dispose();
    final migDb = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    await migDb.customSelect('SELECT 1').getSingle(); // 触发迁移
    await migDb.close();
    final migRaw = sqlite3.sqlite3.open(dbPath);
    final migratedCols = tableInfo(migRaw, 'manuscript_chapters');
    migRaw.dispose();
    expect(migratedCols, isNotEmpty);

    // 全新库：onCreate 走 createAll
    final freshPath = '${tmpDir.path}/fresh.db';
    final freshDb = AppDatabase.forTesting(NativeDatabase(File(freshPath)));
    await freshDb.customSelect('SELECT 1').getSingle(); // 触发 onCreate
    await freshDb.close();
    final freshRaw = sqlite3.sqlite3.open(freshPath);
    final freshCols = tableInfo(freshRaw, 'manuscript_chapters');
    freshRaw.dispose();

    expect(migratedCols.length, freshCols.length);
    for (var i = 0; i < migratedCols.length; i++) {
      expect(migratedCols[i], freshCols[i],
          reason: '列 ${migratedCols[i]['name']} 定义不一致');
    }
  });
}
