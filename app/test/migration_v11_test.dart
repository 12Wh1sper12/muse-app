// schema v10 → v11 迁移测试：手工建 v10 旧库 → AppDatabase 打开触发迁移 → 断言。
//
// v11 迁移内容（app_database.dart）：
// 1. conversations.actor_state_system RENAME → game_engine_config
// 2. 列内旧 blob 拆 {config_overrides, runtime}（D4：旧 config 整体保留为覆盖）
// 3. DROP 废弃 director 列
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'support/pre_v26_memory_schema.dart';
import 'support/pre_v29_fixture.dart';

void main() {
  late Directory tmpDir;
  late String dbPath;

  setUp(() {
    tmpDir = Directory.systemTemp.createTempSync('muse_v11_migration');
    dbPath = '${tmpDir.path}/muse.db';
  });

  tearDown(() {
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  /// 手工建 v10 形状的 conversations 表（含旧列 actor_state_system / director），
  /// user_version=10，插入一行旧结构数据。
  /// [actorStateColumn] 控制 actor_state 列内容；缺省为已有值，
  /// 显式传 null 模拟「pre-v11 bootstrap 只写 blob 不写列」的会话。
  void createV10Database(String legacyBlob,
      {String? legacyDirector,
      String? actorStateColumn =
          '{"actors":{"hero":{"state":{"hp":100}}}}'}) {
    final db = sqlite3.sqlite3.open(dbPath);
    db.execute('''
      CREATE TABLE conversations (
        id TEXT NOT NULL PRIMARY KEY,
        name TEXT NOT NULL DEFAULT '',
        novel_id TEXT NULL,
        mode TEXT NOT NULL DEFAULT 'single',
        member_ids TEXT NOT NULL DEFAULT '[]',
        speaker_strategy TEXT NOT NULL DEFAULT 'manual',
        auto_continue INTEGER NOT NULL DEFAULT 0,
        rotation_index INTEGER NOT NULL DEFAULT 0,
        model_override TEXT NULL,
        params TEXT NULL,
        memory TEXT NULL,
        worldbook TEXT NOT NULL DEFAULT '[]',
        worldbook_state TEXT NULL,
        worldbook_ids TEXT NOT NULL DEFAULT '[]',
        director TEXT NULL,
        actor_state_system TEXT NULL,
        actor_state TEXT NULL,
        story_lines TEXT NULL,
        created_at INTEGER NOT NULL
      );
    ''');
    final stmt = db.prepare(
        'INSERT INTO conversations (id, member_ids, director, actor_state_system, actor_state, created_at) '
        'VALUES (?, ?, ?, ?, ?, ?)');
    stmt.execute([
      's_legacy',
      '["c1"]',
      legacyDirector, // 旧废弃 director 列数据
      legacyBlob,
      actorStateColumn,
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
    ]);
    stmt.dispose();
    db.execute(createPreV26Memories);
    db.execute(createPreV29Messages.replaceFirst('  variant TEXT,\n', ''));
    db.execute('PRAGMA user_version = 10');
    db.dispose();
  }

  test('v10 → v11：列改名 + blob 拆分 + 旧 director 列删除', () async {
    createV10Database(jsonEncode({
      'actor_state_enabled': true,
      'director_agent_enabled': true,
      'reviewer': {'mode': 'llm'},
      'choices_enabled': true,
      'director': {
        'enabled': true,
        'director_content': '导演指令',
        'plan_status': 'running',
        'turns_since_review': 3,
        'events': [
          {'id': 'e1', 'name': '事件', 'enabled': true, 'status': 'active'}
        ],
      },
    }), legacyDirector: jsonEncode({'enabled': true, 'content': '旧列数据'}));

    // 打开触发迁移
    final db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    addTearDown(() => db.close());

    // 列结构：新列在、两个旧列没了
    final cols = await db.customSelect('PRAGMA table_info(conversations)').get();
    final names = cols.map((r) => r.read<String>('name')).toSet();
    expect(names.contains('game_engine_config'), true);
    expect(names.contains('actor_state_system'), false);
    expect(names.contains('director'), false);

    // 数据搬迁：旧 blob → {config_overrides, runtime}（D4 语义）
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals('s_legacy')))
        .getSingle();
    final structure = decodeGameEngineColumn(row.gameEngineConfig);
    final overrides = structure['config_overrides'] as Map<String, dynamic>;
    expect(overrides['actor_state_enabled'], true);
    expect(overrides['director_agent_enabled'], true);
    expect(overrides['reviewer'], {'mode': 'llm'});
    final d = overrides['director'] as Map<String, dynamic>;
    expect(d['director_content'], '导演指令');
    expect(d.containsKey('plan_status'), false); // 运行时字段剥离
    expect((d['events'] as List).first['status'], isNull); // 事件 status 剥离
    final runtime = structure['runtime']['director'] as Map<String, dynamic>;
    expect(runtime['plan_status'], 'running');
    expect(runtime['turns_since_review'], 3);
    expect(runtime['event_status'], {'e1': 'active'});

    // actor_state 列原样保留
    expect(row.actorState, contains('hero'));

    // schemaVersion 落盘（v12 起迁移链继续走 messages.variant，见
    // theater_stage2_test.dart——此处只断言 ≥ 11，v11 数据语义上面已验）。
    final version =
        await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), greaterThanOrEqualTo(11));
  });

  test('v10 → v11（T2-14）：blob 有 actor_state 且列为空时回填到列', () async {
    // pre-v11 bootstrap 只写 blob 不写列（列为 NULL）——旧迁移无条件丢
    // blob 内 actor_state 子键，这类会话静默丢全部角色状态。
    createV10Database(
      jsonEncode({
        'actor_state_enabled': true,
        'actor_state': {
          'actors': {
            'hero': {
              'state': {'hp': 85, 'gold': 120}
            }
          }
        },
      }),
      actorStateColumn: null, // 列无值：状态只存在于 blob
    );

    final db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    addTearDown(() => db.close());

    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals('s_legacy')))
        .getSingle();
    // 列已回填 blob 内的 actor_state
    final columnState = jsonDecode(row.actorState!) as Map<String, dynamic>;
    final hero = (columnState['actors'] as Map)['hero'] as Map;
    expect((hero['state'] as Map)['hp'], 85);
    expect((hero['state'] as Map)['gold'], 120);
    // blob 正常拆分（actor_state 子键不进 overrides）
    final structure = decodeGameEngineColumn(row.gameEngineConfig);
    expect(structure['config_overrides']['actor_state_enabled'], true);
    expect(structure['config_overrides'].containsKey('actor_state'), false);
  });

  test('v10 → v11（T2-14）：列已有 actor_state 时不回填（列优先）', () async {
    createV10Database(
      jsonEncode({
        'actor_state_enabled': true,
        'actor_state': {
          'actors': {
            'hero': {
              'state': {'hp': 85}
            }
          }
        },
      }),
      // 列已有值（默认参数）：hp=100，blob 内 hp=85 不应覆盖
    );

    final db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    addTearDown(() => db.close());

    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals('s_legacy')))
        .getSingle();
    final columnState = jsonDecode(row.actorState!) as Map<String, dynamic>;
    final hero = (columnState['actors'] as Map)['hero'] as Map;
    expect((hero['state'] as Map)['hp'], 100); // 列原值保留
  });

  test('v10 → v11：空/NULL blob 的会话不炸，迁移后为空结构', () async {
    createV10Database(''); // 空 blob
    final db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    addTearDown(() => db.close());
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals('s_legacy')))
        .getSingle();
    final structure = decodeGameEngineColumn(row.gameEngineConfig);
    expect(structure['config_overrides'], isEmpty);
    expect(structure['runtime'], isEmpty);
  });
}
