import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;
import 'support/pre_v26_memory_schema.dart';

void main() {
  test(
      'complete v14 physical schema with all business tables and journal survives migration and portable restore',
      () async {
    final temp = await Directory.systemTemp.createTemp('full_v14_migration_');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/legacy.db');
    final seed = AppDatabase.forTesting(NativeDatabase(file));
    final time = DateTime(2020, 1, 2, 3, 4, 5);
    await seed.into(seed.scenarios).insert(ScenariosCompanion.insert(
        id: 'novel',
        name: 'novel',
        cover: const Value('covers/old.png'),
        data: const Value('{"version":2,"unknown":{"keep":1}}'),
        createdAt: Value(time)));
    await seed.into(seed.characterCards).insert(CharacterCardsCompanion.insert(
        id: 'card',
        name: 'ensemble',
        data: const Value(
            '{"name":"ensemble","avatar":"avatars/old.png","unknown":{"keep":2}}'),
        novelId: const Value('novel'),
        createdAt: Value(time)));
    await seed.into(seed.worldbooks).insert(WorldbooksCompanion.insert(
        id: 'book',
        name: 'book',
        description: const Value('description'),
        entries: const Value(
            '[{"id":7,"keys":["castle"],"content":"lore","extensions":{"x":3}}]'),
        loadMode: const Value('resident'),
        novelId: const Value('novel'),
        createdAt: Value(time)));
    await seed.into(seed.conversations).insert(ConversationsCompanion.insert(
        id: 'session',
        name: const Value('session'),
        novelId: const Value('novel'),
        mode: const Value('group'),
        memberIds: const Value('["card"]'),
        speakerStrategy: const Value('natural'),
        autoContinue: const Value(true),
        rotationIndex: const Value(2),
        modelOverride: const Value('model'),
        params: const Value('{"temperature":0.3}'),
        memory: const Value('{"x":4}'),
        worldbook: const Value('[{"content":"inline"}]'),
        worldbookState: const Value('{"state":5}'),
        worldbookIds: const Value('["book"]'),
        gameEngineConfig: const Value(
            '{"config_overrides":{"enabled":true},"runtime":{"director":{"plan":"kept"}}}'),
        actorState: const Value('{"actors":{"card":{"hp":6}}}'),
        storyLines: const Value('[{"id":"branch","name":"branch"}]'),
        createdAt: Value(time)));
    await seed.into(seed.messages).insert(MessagesCompanion.insert(
        id: 'message',
        sessionId: 'session',
        role: 'assistant',
        characterId: const Value('card'),
        content: const Value('story'),
        modelId: const Value('model'),
        provenance: const Value('{"source":"test"}'),
        groupId: const Value('group'),
        version: const Value(2),
        isSelected: const Value(true),
        storyLineId: const Value('branch'),
        createdAt: Value(time)));
    await seed.into(seed.memories).insert(MemoriesCompanion.insert(
        id: 'memory',
        sessionId: 'session',
        characterId: const Value('card'),
        content: const Value('memory'),
        embedding: const Value('[0.1,0.2]'),
        importance: const Value(0.7),
        importanceDims: const Value('{"x":8}'),
        prevId: const Value('previous'),
        isSuperseded: const Value(true),
        createdAt: Value(time)));
    await seed.into(seed.usageStats).insert(UsageStatsCompanion.insert(
        id: 'usage',
        model: 'model',
        promptTokens: const Value(10),
        completionTokens: const Value(11),
        cachedTokens: const Value(2),
        createdAt: Value(time)));
    await seed.into(seed.actorStateTemplates).insert(
        ActorStateTemplatesCompanion.insert(
            id: 'template',
            name: 'template',
            description: const Value('description'),
            systemJson: const Value('{"x":9}'),
            createdAt: Value(time)));
    await seed.into(seed.manuscriptChapters).insert(
        ManuscriptChaptersCompanion.insert(
            id: 'chapter',
            novelId: 'novel',
            title: 'chapter',
            volume: const Value('volume'),
            content: const Value('manuscript'),
            summary: const Value('summary'),
            confirmed: const Value(true),
            revision: const Value(3),
            sort: const Value(4),
            createdAt: Value(time),
            updatedAt: Value(time)));
    await seed.customStatement(
        "INSERT INTO turn_session_revisions VALUES ('session', 12)");
    await seed.customStatement(
        "INSERT INTO turn_story_revisions (session_id, story_line_id, revision) VALUES ('session', 'branch', 13)");
    await seed.close();
    final raw = sqlite3.sqlite3.open(file.path);
    raw.execute('ALTER TABLE character_cards DROP COLUMN current_revision_id');
    for (final table in [
      'card_archives',
      'card_revisions',
      'card_file_operations',
      'backup_restore_operations',
      'writing_drafts',
      'writing_workspaces',
      'writing_card_sources',
      'writing_agent_sessions',
      'writing_agent_messages',
      'writing_agent_requests',
      'writing_agent_proposals',
      'deleted_chapter_sources',
      'generation_worldbook_snapshots'
    ]) {
      raw.execute('DROP TABLE $table');
    }
    for (final statement in removeV26MemorySchema) {
      raw.execute(statement);
    }
    raw.execute('PRAGMA user_version = 14');
    final names = raw
        .select(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")
        .map((r) => r['name'] as String)
        .toList();
    expect(names, hasLength(15));
    final before = {
      for (final name in names)
        name: raw
            .select('SELECT * FROM $name')
            .map((r) => Map<String, dynamic>.from(r))
            .toList()
    };
    raw.dispose();
    final db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    // W2-1b（v23）：迁移链补建的新表存在且为空，旧数据不受影响。
    expect(await db.select(db.generationWorldbookSnapshots).get(), isEmpty);
    for (final name in names) {
      final after = (await db.customSelect('SELECT * FROM $name').get())
          .map((r) => Map<String, dynamic>.from(r.data))
          .toList();
      if (name == 'character_cards') {
        for (final row in after) {
          expect(row.remove('current_revision_id'), 'legacy:card');
        }
      }
      if (name == 'conversations') {
        for (final row in after) {
          expect(row.remove('strict_model_overrides'), isNull);
          expect(row.remove('isolation_mode'), 'legacy');
          expect(row.remove('isolation_decision'), 'pending');
          expect(row.remove('isolation_revision'), 0);
          expect(row.remove('isolation_pending_lines'), '[]');
          expect(row.remove('isolation_restore_pending_lines'), '[]');
          expect(row.remove('isolation_bootstrap_lines'), '[]');
          expect(row.remove('archived_legacy_memory'), isNull);
          expect(row.remove('isolation_recovery_bindings'), isNull);
          expect(row['member_revisions'], '{"card":"legacy:card"}');
          row['member_revisions'] = null;
        }
      }
      if (name == 'memories') {
        for (final row in after) {
          expect(row.remove('story_line_id'), 'main');
          expect(row.remove('visibility'), 'legacy_unclassified');
          expect(row.remove('source_message_id'), isNull);
          expect(row.remove('effective_history_revision'), 0);
          expect(row.remove('effective_history_digest'), '');
        }
      }
      if (name == 'messages') {
        for (final row in after) {
          expect(row.remove('visibility'), 'public');
          expect(row.remove('quarantine_reason'), isNull);
        }
      }
      if (name == 'turn_story_revisions') {
        for (final row in after) {
          expect(row.remove('non_append_revision'), 0);
        }
      }
      if (name == 'scenarios') {
        for (final row in after) {
          expect(row.remove('kind'), 'book');
        }
      }
      expect(after, before[name], reason: name);
    }
    final revision = (await db.select(db.cardRevisions).get()).single;
    expect(revision.sourceStatus, 'legacy_no_original');
    expect(revision.archiveId, isNull);
    final store = CardArtStore('${temp.path}/original');
    for (final path in ['avatars/old.png', 'covers/old.png']) {
      await store.fileFor(path).parent.create(recursive: true);
      await store.fileFor(path).writeAsBytes([1, 2, 3]);
    }
    final api = ApiClient.forDatabase(db, cardArtStore: store);
    final package = await api.exportPortableBackup();
    final destination = AppDatabase.forValidation();
    addTearDown(destination.close);
    final restored = ApiClient.forDatabase(destination,
        cardArtStore: CardArtStore('${temp.path}/restored'));
    await restored.importPortableBackup(package, operationId: 'full_migration');
    expect((await restored.listCards()).single.id, 'card');
    expect((await restored.getCard('card'))['unknown'], {'keep': 2});
    expect(
        (await destination.select(destination.messages).get()).single.toJson(),
        (await db.select(db.messages).get()).single.toJson());
    expect(
        (await destination.select(destination.manuscriptChapters).get())
            .single
            .toJson(),
        (await db.select(db.manuscriptChapters).get()).single.toJson());
    expect(
        jsonDecode((await destination.select(destination.worldbooks).get())
            .single
            .entries)[0]['extensions'],
        {'x': 3});
  });
}
