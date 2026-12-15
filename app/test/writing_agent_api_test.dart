import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/writing_agent.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'support/pre_v26_memory_schema.dart';

void main() {
  late AppDatabase db;
  late ApiClient api;
  late String work, other, chapter;
  setUp(() async {
    db = AppDatabase.forValidation();
    api = ApiClient.forDatabase(db);
    work = await api.createNovel(name: '当前作品', data: {});
    other = await api.createNovel(name: '另一作品', data: {});
    chapter =
        await api.createChapter(novelId: work, title: '选中', content: '选中原文');
    await api.createChapter(
        novelId: work, title: '未选', content: 'UNSELECTED_BODY');
    await api.createWritingAgentSession(
        novelId: work, operationId: 'agent', name: '原始名');
  });
  tearDown(() => db.close());

  Future<WritingAgentSessionData> save(
          {String? novelId,
          String sessionId = 'agent',
          int version = 0,
          String draft = '任务',
          WritingAgentSelection? selection}) =>
      api.saveWritingAgentDraft(
          novelId: novelId ?? work,
          sessionId: sessionId,
          expectedVersion: version,
          name: '更名',
          taskDraft: draft,
          selection: selection ?? WritingAgentSelection());
  Future<WritingAgentMessageData> append(
          {String? novelId,
          String sessionId = 'agent',
          String operation = 'message',
          String role = 'user',
          String content = '用户输入'}) =>
      api.appendWritingAgentMessage(
          novelId: novelId ?? work,
          sessionId: sessionId,
          operationId: operation,
          role: role,
          content: content);

  test(
      'independent creation and replay identity survive editable name and task',
      () async {
    expect(await db.select(db.conversations).get(), isEmpty);
    expect(await db.select(db.messages).get(), isEmpty);
    final initial = await api.getWritingAgentSession(work, 'agent');
    expect(initial.version, 0);
    expect(initial.taskDraft, isEmpty);
    expect(initial.selection.chapterIds, isEmpty);
    await save();
    final replay = await api.createWritingAgentSession(
        novelId: work, operationId: 'agent', name: '原始名');
    expect(replay.name, '更名');
    expect(replay.version, 1);
    await expectLater(
        api.createWritingAgentSession(
            novelId: work, operationId: 'agent', name: 'different'),
        throwsA(isA<WritingAgentConflict>()));
    await expectLater(
        api.createWritingAgentSession(
            novelId: other, operationId: 'agent', name: '原始名'),
        throwsA(isA<WritingAgentConflict>()));
    expect(await api.listWritingAgentSessions(other), isEmpty);
  });

  test('every session and message operation checks work ownership', () async {
    await append();
    for (final action in <Future<dynamic> Function()>[
      () => api.getWritingAgentSession(other, 'agent'),
      () => save(novelId: other),
      () => append(novelId: other),
      () => api.listWritingAgentMessages(other, 'agent'),
      () => api.previewWritingAgentContext(other, 'agent'),
      () => api.freezeWritingAgentContext(other, 'agent'),
      () => api.deleteWritingAgentSession(other, 'agent'),
      () => api.listWritingAgentSessions('missing'),
      () =>
          api.createWritingAgentSession(novelId: 'missing', operationId: 'new'),
    ]) {
      await expectLater(action(), throwsA(anything));
    }
    expect((await api.listWritingAgentMessages(work, 'agent')).length, 1);
    expect((await api.listWritingAgentSessions(work)).length, 1);
  });

  test('task CAS rejects delayed saves and concurrent same-version writers',
      () async {
    await save(draft: '较新');
    await expectLater(
        save(draft: '迟到旧输入'), throwsA(isA<WritingAgentConflict>()));
    final results = await Future.wait([
      for (final text in ['并发甲', '并发乙'])
        save(version: 1, draft: text)
            .then<Object>((r) => r)
            .catchError((Object e) => e)
    ]);
    expect(results.whereType<WritingAgentSessionData>(), hasLength(1));
    expect(results.whereType<WritingAgentConflict>(), hasLength(1));
    expect((await api.getWritingAgentSession(work, 'agent')).version, 2);
    await expectLater(
        api.freezeWritingAgentContext(work, 'agent', expectedVersion: 1),
        throwsA(isA<WritingAgentConflict>()));
  });

  test('messages use immutable operation identity and stable append sequence',
      () async {
    final a = await append();
    final same = await append();
    expect(a.sequence, same.sequence);
    await expectLater(
        append(content: 'changed'), throwsA(isA<WritingAgentConflict>()));
    await expectLater(
        append(role: 'assistant'), throwsA(isA<WritingAgentConflict>()));
    await expectLater(append(operation: 'bad', role: 'system'),
        throwsA(isA<FormatException>()));
    await expectLater(append(operation: ''), throwsA(isA<FormatException>()));
    await Future.wait(
        [append(operation: '2'), append(operation: '3', role: 'assistant')]);
    final rows = await api.listWritingAgentMessages(work, 'agent');
    expect(rows.map((m) => m.sequence), [1, 2, 3]);
    await api.createWritingAgentSession(novelId: other, operationId: 'other');
    await expectLater(append(novelId: other, sessionId: 'other'),
        throwsA(isA<WritingAgentConflict>()));
    expect(await db.select(db.messages).get(), isEmpty);
  });

  test('create and draft SQL failures preserve identity and allow exact retry',
      () async {
    await db.customStatement(
        "CREATE TRIGGER fail_create AFTER INSERT ON writing_agent_sessions BEGIN SELECT RAISE(ABORT, 'create fault'); END");
    await expectLater(
        api.createWritingAgentSession(novelId: work, operationId: 'retry'),
        throwsA(anything));
    expect((await api.listWritingAgentSessions(work)).length, 1);
    await db.customStatement('DROP TRIGGER fail_create');
    await api.createWritingAgentSession(novelId: work, operationId: 'retry');
    await db.customStatement(
        "CREATE TRIGGER fail_save BEFORE UPDATE ON writing_agent_sessions BEGIN SELECT RAISE(ABORT, 'draft fault'); END");
    await expectLater(save(), throwsA(anything));
    expect((await api.getWritingAgentSession(work, 'agent')).version, 0);
    await db.customStatement('DROP TRIGGER fail_save');
    expect((await save()).version, 1);
  });

  test(
      'failure after message INSERT rolls back message and sequence, retry once',
      () async {
    await db.customStatement(
        "CREATE TRIGGER fail_touch BEFORE UPDATE ON writing_agent_sessions BEGIN SELECT RAISE(ABORT, 'touch fault'); END");
    await expectLater(append(), throwsA(anything));
    expect(await api.listWritingAgentMessages(work, 'agent'), isEmpty);
    await db.customStatement('DROP TRIGGER fail_touch');
    expect((await append()).sequence, 1);
    expect((await append()).sequence, 1);
    expect((await api.listWritingAgentMessages(work, 'agent')).length, 1);
  });

  test(
      'default empty context excludes body, game state and other agent messages',
      () async {
    await api.createWritingAgentSession(novelId: work, operationId: 'second');
    await append(sessionId: 'second', content: 'OTHER_AGENT');
    final card =
        (await api.createCard({'name': '游戏卡', 'private': 'PRIVATE_CARD'}))['id']
            as String;
    await api.createSession(mode: 'single', memberIds: [card], novelId: work);
    final frozen = await api.previewWritingAgentContext(work, 'agent');
    expect(frozen.items, isEmpty);
    expect(frozen.taskDraft, isEmpty);
  });

  test(
      'explicit current-work sources freeze exact revisions and worldbook bytes',
      () async {
    final card = await api.createWritingCharacter(
        work, {'name': '角色', 'description': 'OLD_CARD'});
    final rev = (await api.listCardRevisions(card)).single.id;
    final book = await api.saveWorldbook(name: '设定', novelId: work, entries: [
      {'content': 'WORLD_OLD'}
    ]);
    final selection = WritingAgentSelection(
        chapterIds: [chapter],
        cards: [WritingAgentCardSelection(card, rev)],
        worldbookIds: [book]);
    await save(selection: selection);
    await api.updateWritingCharacter(
        novelId: work,
        cardId: card,
        expectedRevisionId: rev,
        patch: {'description': 'NEW_CARD'});
    final frozen =
        await api.freezeWritingAgentContext(work, 'agent', expectedVersion: 1);
    expect(frozen.items.map((i) => i.kind), ['chapter', 'card', 'worldbook']);
    expect(frozen.items[0].chapterRevision, 0);
    expect(frozen.items[1].cardRevisionId, rev);
    expect(frozen.items[1].payloadJson, contains('OLD_CARD'));
    expect(frozen.items[1].payloadJson, isNot(contains('NEW_CARD')));
    final wb = frozen.items[2];
    expect(
        wb.fingerprint, sha256.convert(utf8.encode(wb.payloadJson)).toString());
    expect(frozen.items.map((i) => i.payloadJson).join(),
        isNot(contains('UNSELECTED_BODY')));
    await api.saveChapter(id: chapter, expectedRevision: 0, content: '新正文');
    await api.saveWorldbook(
        id: book,
        novelId: work,
        name: '设定',
        expectedBase: await api.inspectManagedWorldbookEntries(
            scope: WorldbookManagementScope.novel(work), bookId: book),
        entries: [
          {'content': 'WORLD_NEW'}
        ]);
    final next = await api.previewWritingAgentContext(work, 'agent');
    expect(next.items[0].chapterRevision, 1);
    expect(next.items[2].fingerprint, isNot(wb.fingerprint));
    expect(frozen.items[0].payloadJson, contains('选中原文'));
    expect(wb.payloadJson, contains('WORLD_OLD'));
    expect(() => frozen.items.clear(), throwsUnsupportedError);
    expect(() => frozen.selection.chapterIds.clear(), throwsUnsupportedError);
  });

  test(
      'cross-work missing global and wrong-revision selections explicitly fail',
      () async {
    final foreignChapter = await api.createChapter(novelId: other, title: '其他');
    final localCard = await api.createWritingCharacter(work, {'name': 'local'});
    final foreignCard =
        await api.createWritingCharacter(other, {'name': 'foreign'});
    final globalCard =
        (await api.createCard({'name': 'global'}))['id'] as String;
    final localRev = (await api.listCardRevisions(localCard)).single.id;
    final foreignRev = (await api.listCardRevisions(foreignCard)).single.id;
    final globalRev = (await api.listCardRevisions(globalCard)).single.id;
    final foreignBook =
        await api.saveWorldbook(name: 'foreign', novelId: other);
    final globalBook = await api.saveWorldbook(name: 'global');
    for (final selection in [
      WritingAgentSelection(chapterIds: [chapter, foreignChapter]),
      WritingAgentSelection(chapterIds: ['missing']),
      WritingAgentSelection(
          cards: [WritingAgentCardSelection(foreignCard, foreignRev)]),
      WritingAgentSelection(
          cards: [WritingAgentCardSelection(globalCard, globalRev)]),
      WritingAgentSelection(
          cards: [WritingAgentCardSelection(localCard, foreignRev)]),
      WritingAgentSelection(
          cards: [WritingAgentCardSelection(localCard, 'missing')]),
      WritingAgentSelection(
          cards: [WritingAgentCardSelection('missing', localRev)]),
      WritingAgentSelection(worldbookIds: [foreignBook]),
      WritingAgentSelection(worldbookIds: [globalBook]),
      WritingAgentSelection(worldbookIds: ['missing']),
    ]) {
      await expectLater(save(selection: selection), throwsA(anything));
      expect((await api.getWritingAgentSession(work, 'agent')).version, 0);
    }
    expect(() => WritingAgentSelection(chapterIds: [chapter, chapter]),
        throwsFormatException);
    expect(
        () => WritingAgentSelection(
            cards: [WritingAgentCardSelection(localCard, '')]),
        throwsFormatException);
  });

  test(
      'global source must be copied before selecting its private immutable revision',
      () async {
    final global = (await api.createCard({'name': 'source'}))['id'] as String;
    final globalRev = (await api.listCardRevisions(global)).single.id;
    final local = await api.referenceWritingCharacter(
        novelId: work, sourceCardId: global, sourceRevisionId: globalRev);
    final localRev = (await api.listCardRevisions(local)).single.id;
    await save(
        selection: WritingAgentSelection(
            cards: [WritingAgentCardSelection(local, localRev)]));
    expect(
        (await api.previewWritingAgentContext(work, 'agent')).items.single.id,
        local);
  });

  test(
      'deleted selected chapter blocks preview while backup preserves selection',
      () async {
    await save(selection: WritingAgentSelection(chapterIds: [chapter]));
    await api.deleteChapter(chapter);
    await expectLater(
        api.previewWritingAgentContext(work, 'agent'), throwsA(anything));
    expect(await api.exportAll(), isNotEmpty);
    expect(
        (await api.getWritingAgentSession(work, 'agent')).selection.chapterIds,
        [chapter]);
    await save(version: 1); // explicit correction is possible
    expect(
        (await api.previewWritingAgentContext(work, 'agent')).items, isEmpty);
  });

  test(
      'session delete rollback and successful cleanup never touch other domains',
      () async {
    await append();
    await api.createWritingAgentSession(novelId: work, operationId: 'sibling');
    await append(sessionId: 'sibling', operation: 'sibling-message');
    final card = await api.createWritingCharacter(work, {'name': 'kept'});
    final game = await api.createSession(
        mode: 'single', memberIds: [card], novelId: work);
    await db.customStatement(
        "CREATE TRIGGER fail_delete BEFORE DELETE ON writing_agent_sessions BEGIN SELECT RAISE(ABORT, 'delete fault'); END");
    await expectLater(
        api.deleteWritingAgentSession(work, 'agent'), throwsA(anything));
    expect((await api.listWritingAgentMessages(work, 'agent')).length, 1);
    await db.customStatement('DROP TRIGGER fail_delete');
    await api.deleteWritingAgentSession(work, 'agent');
    expect((await api.listWritingAgentMessages(work, 'sibling')).length, 1);
    expect((await api.getChapter(chapter))!['content'], '选中原文');
    expect((await api.writingCharacters(work)).single['id'], card);
    expect((await api.listNovelSessions(work)).single.id, game.id);
    expect((await db.select(db.writingAgentMessages).get()).length, 1);
  });

  test(
      'deleted private card or worldbook invalidates the entire explicit selection',
      () async {
    final card = await api.createWritingCharacter(work, {'name': 'private'});
    final revision = (await api.listCardRevisions(card)).single.id;
    final book = await api.saveWorldbook(name: 'private world', novelId: work);
    await save(
        selection: WritingAgentSelection(
            chapterIds: [chapter],
            cards: [WritingAgentCardSelection(card, revision)],
            worldbookIds: [book]));
    await api.deleteCard(card);
    await expectLater(api.freezeWritingAgentContext(work, 'agent'),
        throwsA(isA<WritingAgentScopeError>()));
    // Historical revision still exists, but a deleted card cannot be selected.
    expect(await api.listCardRevisions(card), hasLength(1));
    await save(
        version: 1, selection: WritingAgentSelection(worldbookIds: [book]));
    // The protected API rejects a live selection; simulate damaged external
    // storage to keep exercising the restore/export validation boundary.
    await expectLater(api.deleteNovelWorldbook(novelId: work, bookId: book),
        throwsStateError);
    await (db.delete(db.worldbooks)..where((t) => t.id.equals(book))).go();
    await expectLater(api.previewWritingAgentContext(work, 'agent'),
        throwsA(isA<WritingAgentScopeError>()));
    await expectLater(api.exportAll(), throwsA(anything));
  });

  test(
      'backup refuses missing or cross-card immutable revision binding on both import and export',
      () async {
    final card = await api.createWritingCharacter(work, {'name': 'chosen'});
    final revision = (await api.listCardRevisions(card)).single.id;
    final second =
        await api.createWritingCharacter(work, {'name': 'other card'});
    final otherRevision = (await api.listCardRevisions(second)).single.id;
    await save(
        selection: WritingAgentSelection(
            cards: [WritingAgentCardSelection(card, revision)]));
    final good = await api.exportAll();
    final corrupt = jsonDecode(good) as Map<String, dynamic>;
    (corrupt['writing_agent_sessions'] as List).first['selection'] =
        WritingAgentSelection(
            cards: [WritingAgentCardSelection(card, otherRevision)]).encode();
    await expectLater(api.importAll(jsonEncode(corrupt)), throwsA(anything));
    expect(await api.exportAll(), good);
    await db
        .customStatement('DELETE FROM card_revisions WHERE id=?', [revision]);
    await expectLater(api.exportAll(), throwsA(anything));
    await expectLater(api.previewWritingAgentContext(work, 'agent'),
        throwsA(isA<WritingAgentScopeError>()));
  });

  test(
      'work deletion cleans its agent records and retains other work and global source',
      () async {
    await append();
    final global = (await api.createCard({'name': 'global'}))['id'] as String;
    await api.createWritingAgentSession(novelId: other, operationId: 'other');
    await append(
        novelId: other, sessionId: 'other', operation: 'other-message');
    await api.deleteNovel(work);
    expect(
        (await db.select(db.writingAgentSessions).get()).single.novelId, other);
    expect(
        (await db.select(db.writingAgentMessages).get()).single.novelId, other);
    expect((await db.select(db.characterCards).get()).single.id, global);
  });

  test(
      'JSON and portable backup round-trip task selection messages and idempotency',
      () async {
    final dir = await Directory.systemTemp.createTemp('agent-portable-');
    final target = AppDatabase.forValidation();
    try {
      final source = ApiClient.forDatabase(db,
          cardArtStore: CardArtStore('${dir.path}/source'));
      final restore = ApiClient.forDatabase(target,
          cardArtStore: CardArtStore('${dir.path}/target'));
      await save(selection: WritingAgentSelection(chapterIds: [chapter]));
      await append();
      final json = await source.exportAll();
      final pack = await source.exportPortableBackup();
      await restore.importAll(json);
      expect(
          (await restore.getWritingAgentSession(work, 'agent'))
              .selection
              .chapterIds,
          [chapter]);
      expect(
          (await restore.listWritingAgentMessages(work, 'agent'))
              .single
              .sequence,
          1);
      await restore.importPortableBackup(pack, operationId: 'restore-agent');
      expect((await restore.getWritingAgentSession(work, 'agent')).taskDraft,
          '任务');
      expect(
          (await restore.appendWritingAgentMessage(
                  novelId: work,
                  sessionId: 'agent',
                  operationId: 'message',
                  role: 'user',
                  content: '用户输入'))
              .sequence,
          1);
      await expectLater(
          restore.createWritingAgentSession(
              novelId: work, operationId: 'agent', name: 'changed'),
          throwsA(isA<WritingAgentConflict>()));
    } finally {
      await target.close();
      await dir.delete(recursive: true);
    }
  });

  test(
      'new marker collections identities scopes and selections reject corrupt restore atomically',
      () async {
    await save(selection: WritingAgentSelection(chapterIds: [chapter]));
    await append();
    final good = await api.exportAll();
    final mutations = <void Function(Map<String, dynamic>)>[
      (m) => m.remove('writingAgentContractVersion'),
      (m) => m['writingAgentContractVersion'] = 2,
      (m) => m.remove('writing_agent_sessions'),
      (m) => m['writing_agent_messages'] = {},
      (m) => (m['writing_agent_sessions'] as List)
          .add((m['writing_agent_sessions'] as List).first),
      (m) => (m['writing_agent_messages'] as List)
          .add((m['writing_agent_messages'] as List).first),
      (m) => (m['writing_agent_sessions'] as List).first['novelId'] = other,
      (m) => (m['writing_agent_sessions'] as List).first['version'] = -1,
      (m) => (m['writing_agent_sessions'] as List).first['id'] = '',
      (m) => (m['writing_agent_sessions'] as List).first['creationName'] = null,
      (m) => (m['writing_agent_sessions'] as List).first['selection'] = '{}',
      (m) => (m['writing_agent_sessions'] as List).first['selection'] =
          WritingAgentSelection(chapterIds: ['missing']).encode(),
      (m) => (m['writing_agent_messages'] as List).first['novelId'] = other,
      (m) =>
          (m['writing_agent_messages'] as List).first['sessionId'] = 'missing',
      (m) => (m['writing_agent_messages'] as List).first['role'] = 'system',
      (m) => (m['writing_agent_messages'] as List).first['sequence'] = 2,
    ];
    for (var i = 0; i < mutations.length; i++) {
      final corrupt = jsonDecode(good) as Map<String, dynamic>;
      mutations[i](corrupt);
      await expectLater(api.importAll(jsonEncode(corrupt)), throwsA(anything),
          reason: 'mutation $i');
      expect(jsonDecode(await api.exportAll()), jsonDecode(good),
          reason: 'rollback $i');
    }
  });

  test(
      'restore SQL failure after deletion rolls back old data; identical retry succeeds',
      () async {
    await append();
    final backup = await api.exportAll();
    await save(draft: '备份之后的新输入');
    await db.customStatement(
        "CREATE TRIGGER fail_restore BEFORE INSERT ON writing_agent_messages BEGIN SELECT RAISE(ABORT, 'restore fault'); END");
    await expectLater(api.importAll(backup), throwsA(anything));
    expect((await api.getWritingAgentSession(work, 'agent')).taskDraft,
        '备份之后的新输入');
    expect((await api.listWritingAgentMessages(work, 'agent')).length, 1);
    await db.customStatement('DROP TRIGGER fail_restore');
    await api.importAll(backup);
    expect(
        (await api.getWritingAgentSession(work, 'agent')).taskDraft, isEmpty);
    expect((await append()).sequence, 1);
  });

  test(
      'legacy backup without marker or new collections clears agent state compatibly',
      () async {
    await append();
    final old = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    old.remove('writingAgentContractVersion');
    old.remove('writing_agent_sessions');
    old.remove('writing_agent_messages');
    await api.importAll(jsonEncode(old));
    expect(await api.listWritingAgentSessions(work), isEmpty);
    expect(await db.select(db.writingAgentMessages).get(), isEmpty);
    expect((await api.getChapter(chapter))!['content'], '选中原文');
  });

  test('export validates stored message scope and order at both backup exits',
      () async {
    await append();
    await db.customStatement("UPDATE writing_agent_messages SET sequence=4");
    await expectLater(api.exportAll(), throwsA(anything));
    await expectLater(api.exportPortableBackup(), throwsA(anything));
    await db.customStatement(
        "UPDATE writing_agent_messages SET sequence=1, novel_id=?", [other]);
    await expectLater(api.exportAll(), throwsA(anything));
  });

  test(
      'portable corrupted snapshot with valid package fingerprint is rejected before target mutation',
      () async {
    final dir = await Directory.systemTemp.createTemp('agent-corrupt-');
    try {
      final source =
          ApiClient.forDatabase(db, cardArtStore: CardArtStore(dir.path));
      await append();
      final package = jsonDecode(await source.exportPortableBackup())
          as Map<String, dynamic>;
      final snapshot = package['snapshot'] as Map<String, dynamic>;
      (snapshot['writing_agent_messages'] as List).first['role'] = 'system';
      // The decoder computes the envelope fingerprint from this valid JSON.
      final bad = jsonEncode(package);
      final before = await api.exportAll();
      await expectLater(
          source.importPortableBackup(bad, operationId: 'bad-agent'),
          throwsA(anything));
      expect(await api.exportAll(), before);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test(
      'physical v19 migration only adds empty agent tables and preserves legacy data',
      () async {
    final dir = await Directory.systemTemp.createTemp('agent-v19-');
    final file = File('${dir.path}/v19.sqlite');
    var physical = AppDatabase.forTesting(NativeDatabase(file));
    try {
      final legacy = ApiClient.forDatabase(physical);
      final w = await legacy.createNovel(name: '旧作品', data: {});
      final c =
          await legacy.createChapter(novelId: w, title: '旧章', content: '旧正文');
      final card = await legacy.createWritingCharacter(w, {'name': '旧卡'});
      final game = await legacy.createSession(
          mode: 'single', memberIds: [card], novelId: w);
      await physical.close();
      final raw = sql.sqlite3.open(file.path);
      raw.execute('DROP TABLE writing_agent_sessions');
      raw.execute('DROP TABLE writing_agent_proposals');
      raw.execute('DROP TABLE writing_agent_requests');
      raw.execute('DROP TABLE writing_agent_messages');
      raw.execute('DROP TABLE deleted_chapter_sources');
      for (final statement in removeV26MemorySchema) {
        raw.execute(statement);
      }
      raw.execute('PRAGMA user_version=19');
      final before = <String, List<Map<String, Object?>>>{};
      for (final name in [
        'scenarios',
        'manuscript_chapters',
        'character_cards',
        'conversations',
        'messages'
      ]) {
        before[name] = raw
            .select('SELECT * FROM $name')
            .map((r) => Map<String, Object?>.from(r))
            .toList();
      }
      raw.dispose();
      physical = AppDatabase.forTesting(NativeDatabase(file));
      final migrated = ApiClient.forDatabase(physical);
      expect(await migrated.listWritingAgentSessions(w), isEmpty);
      expect(
          await physical.select(physical.writingAgentMessages).get(), isEmpty);
      expect((await migrated.getChapter(c))!['content'], '旧正文');
      expect((await migrated.listNovelSessions(w)).single.id, game.id);
      for (final entry in before.entries) {
        final rows = (await physical.customSelect('SELECT * FROM ${entry.key}').get())
            .map((row) => Map.of(row.data)).toList();
        if (entry.key == 'conversations') {
          for (final row in rows) {
            expect(row.remove('strict_model_overrides'), isNull);
            expect(row.remove('isolation_mode'), 'legacy');
            expect(row.remove('isolation_decision'), 'pending');
            expect(row.remove('isolation_revision'), 0);
            expect(row.remove('isolation_pending_lines'), '[]');
            expect(row.remove('isolation_restore_pending_lines'), '[]');
            expect(row.remove('isolation_bootstrap_lines'), '[]');
            expect(row.remove('archived_legacy_memory'), isNull);
            expect(row.remove('isolation_recovery_bindings'), isNull);
          }
        }
        if (entry.key == 'scenarios') {
          for (final row in rows) {
            expect(row.remove('kind'), 'book');
          }
        }
        expect(rows, entry.value);
      }
      expect(
          (await physical.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          31);
      await migrated.createWritingAgentSession(
          novelId: w, operationId: 'persist');
      await migrated.appendWritingAgentMessage(
          novelId: w,
          sessionId: 'persist',
          operationId: 'persist-message',
          role: 'assistant',
          content: '仅建议');
      await physical.close();
      physical = AppDatabase.forTesting(NativeDatabase(file));
      expect(
          (await ApiClient.forDatabase(physical)
                  .listWritingAgentMessages(w, 'persist'))
              .single
              .content,
          '仅建议');
    } finally {
      await physical.close();
      await dir.delete(recursive: true);
    }
  });
}
