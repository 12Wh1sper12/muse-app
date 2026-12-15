import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;
import 'support/pre_v26_memory_schema.dart';
import 'support/pre_v29_fixture.dart';

void main() {
  test(
      'v14 cards retain identity, scope, JSON and timestamp in truthful immutable initial revisions',
      () async {
    final temp = await Directory.systemTemp.createTemp('muse_v15_');
    final file = File('${temp.path}/legacy.db');
    addTearDown(() async => temp.delete(recursive: true));
    final old = sqlite3.sqlite3.open(file.path);
    old.execute(
        'CREATE TABLE character_cards (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL, data TEXT NOT NULL DEFAULT \'{}\', novel_id TEXT, created_at INTEGER NOT NULL)');
    final json = jsonEncode({
      'name': 'ensemble',
      'unknown': {'nested': 9},
      'avatar': 'avatars/legacy.png'
    });
    old.execute('INSERT INTO character_cards VALUES (?, ?, ?, ?, ?)',
        ['private', 'ensemble', json, 'novel', 100]);
    old.execute('INSERT INTO character_cards VALUES (?, ?, ?, ?, ?)',
        ['global', 'ensemble', json, null, 101]);
    old.execute(
        "CREATE TABLE conversations (id TEXT PRIMARY KEY, member_ids TEXT NOT NULL DEFAULT '[]')");
    old.execute(createPreV26Memories);
    old.execute(createPreV29Messages);
    old.execute('PRAGMA user_version = 14');
    old.dispose();
    final db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    final cards = await db.select(db.characterCards).get();
    expect(cards.map((r) => r.id), ['private', 'global']);
    expect(cards.map((r) => r.novelId), ['novel', null]);
    final revisions = await db.select(db.cardRevisions).get();
    expect(revisions, hasLength(2));
    for (final card in cards) {
      final revision =
          revisions.singleWhere((r) => r.id == card.currentRevisionId);
      expect(revision.data, json);
      expect(revision.cardId, card.id);
      expect(revision.archiveId, null);
      expect(revision.sourceStatus, 'legacy_no_original');
      expect(revision.createdAt, card.createdAt);
    }
    expect(await db.select(db.cardArchives).get(), isEmpty);
    expect(await db.select(db.cardFileOperations).get(), isEmpty);
    expect(
        (await db.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        31);
  });

  test(
      'physical v15 upgrades origin_paths and restore journal without replacing card metadata',
      () async {
    final temp = await Directory.systemTemp.createTemp('muse_v16_');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/v15.db');
    final seed = AppDatabase.forTesting(NativeDatabase(file));
    await seed.customStatement(
        "INSERT INTO card_archives (id,fingerprint,source_name,format,original_path,raw_json,parser_version,compatibility) VALUES ('archive','hash','source.json','json','assets/imports/op.json','{}','old','{}')");
    await seed.customStatement(
        "INSERT INTO card_revisions (id,card_id,archive_id,data,source_status) VALUES ('revision','card','archive','{}','imported')");
    await seed.customStatement(
        "INSERT INTO character_cards (id,name,data,current_revision_id) VALUES ('card','name','{}','revision')");
    await seed.customStatement(
        "INSERT INTO card_file_operations (id,fingerprint,request_key,kind,state,card_id,revision_id,archive_id,paths) VALUES ('op','hash','[\"json\",\"source.json\"]','import','committed','card','revision','archive','[\"assets/imports/op.json\"]')");
    await seed.close();
    final raw = sqlite3.sqlite3.open(file.path);
    raw.execute('ALTER TABLE card_file_operations DROP COLUMN origin_paths');
    raw.execute('DROP TABLE backup_restore_operations');
    for (final statement in removeV26MemorySchema) {
      raw.execute(statement);
    }
    raw.execute('PRAGMA user_version = 15');
    final before = {
      for (final table in [
        'character_cards',
        'card_archives',
        'card_revisions',
        'card_file_operations'
      ])
        table: raw
            .select('SELECT * FROM $table')
            .map((r) => Map<String, dynamic>.from(r))
            .toList()
    };
    raw.dispose();
    final db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    for (final entry in before.entries) {
      final after = (await db.customSelect('SELECT * FROM ${entry.key}').get())
          .map((r) => Map<String, dynamic>.from(r.data))
          .toList();
      if (entry.key == 'card_file_operations') {
        expect(after.single.remove('origin_paths'), null);
      }
      expect(after, entry.value);
    }
    expect(await db.select(db.backupRestoreOperations).get(), isEmpty);
    expect(
        (await db.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        31);
  });
}
