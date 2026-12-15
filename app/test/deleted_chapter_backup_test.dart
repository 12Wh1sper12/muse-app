import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/writing_agent.dart';
import 'package:muse_app/application/writing_session.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'support/pre_v26_memory_schema.dart';

void main() {
  late AppDatabase db;
  late ApiClient api;
  late Directory temp;
  late String work, other, chapter;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('muse-deleted-source-');
    db = AppDatabase.forValidation();
    api = ApiClient.forDatabase(db, cardArtStore: CardArtStore(temp.path));
    work = await api.createNovel(name: 'Source work', data: {});
    other = await api.createNovel(name: 'Other work', data: {});
    chapter = await api.createChapter(
        novelId: work,
        title: 'Deleted chapter',
        content: 'Original excerpt body');
    await api.createWritingAgentSession(novelId: work, operationId: 's');
  });
  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });

  Future<void> draft({String session = 's', bool select = true}) async {
    final s = await api.getWritingAgentSession(work, session);
    await api.saveWritingAgentDraft(
        novelId: work,
        sessionId: session,
        expectedVersion: s.version,
        name: s.name,
        taskDraft: 'Keep task',
        selection: WritingAgentSelection(chapterIds: select ? [chapter] : []));
  }

  String response({bool card = false}) => jsonEncode({
        'suggestion': 'Keep suggestion',
        'proposals': [
          {
            'kind': 'chapter_replace',
            'targetId': chapter,
            'expectedRevision': 0,
            'summary': 'Edit',
            'content': 'Applied result'
          },
          if (card)
            {
              'kind': 'character_create',
              'summary': 'Create',
              'name': 'Created card',
              'description': 'Description',
              'personality': 'Personality'
            }
        ]
      });

  Future<void> request(
      {String session = 's',
      String id = 'r',
      String status = 'completed',
      bool select = true,
      bool excerpt = false,
      bool card = false}) async {
    await draft(session: session, select: select);
    final s = await api.getWritingAgentSession(work, session);
    await api.prepareWritingAgentRequest(
        novelId: work,
        sessionId: session,
        requestId: id,
        expectedVersion: s.version,
        model: 'fixture',
        excerpt: excerpt
            ? {'chapterId': chapter, 'revision': 0, 'text': 'excerpt'}
            : null);
    if (status == 'prepared') return;
    await api.startWritingAgentRequest(work, session, id);
    if (status == 'running') return;
    await api.finishWritingAgentRequest(work, session, id,
        response: status == 'completed'
            ? response(card: card)
            : 'incomplete reference',
        outcome: status == 'invalid' ? 'completed' : status);
  }

  Future<void> checkRestored(ApiClient target,
      {String? status,
      bool accepted = false,
      Map<String, dynamic>? receipt}) async {
    expect(await target.getChapter(chapter), isNull);
    expect(await target.listChapters(work), isEmpty);
    expect(await target.recentWritingChapter(work), isNull);
    expect(await target.listWritingAgentSessions(work), hasLength(1));
    final s = await target.getWritingAgentSession(work, 's');
    expect(
        s.selection.chapterIds, status == 'excerpt-only' ? isEmpty : [chapter]);
    await expectLater(
        target.getWritingChapter(work, chapter), throwsA(anything));
    if (status != null) {
      final expected =
          ['prepared', 'running'].contains(status) ? 'interrupted' : status;
      expect(
          (await target.listWritingAgentRequests(work, 's')).single['status'],
          status == 'excerpt-only' ? 'completed' : expected);
      expect(await target.listWritingAgentMessages(work, 's'), isNotEmpty);
    }
    if (accepted) {
      expect(await target.acceptWritingAgentProposal(work, 's', 'r:proposal:0'),
          receipt);
      expect(await target.getChapter(chapter), isNull);
    } else if (status == 'completed') {
      await expectLater(
          target.acceptWritingAgentProposal(work, 's', 'r:proposal:0'),
          throwsA(anything));
    }
    expect(await target.exportAll(), isNotEmpty);
  }

  Future<void> roundTrips(
      {String? status,
      bool accepted = false,
      Map<String, dynamic>? receipt}) async {
    final json = await api.exportAll();
    final pack = await api.exportPortableBackup();
    for (final portable in [false, true]) {
      final file = File('${temp.path}/restore-$portable.sqlite');
      var restored = AppDatabase.forTesting(NativeDatabase(file));
      var target = ApiClient.forDatabase(restored,
          cardArtStore: CardArtStore('${temp.path}/resources-$portable'));
      try {
        if (portable) {
          await target.importPortableBackup(pack, operationId: 'restore');
        } else {
          await target.importAll(json);
        }
        await checkRestored(target,
            status: status, accepted: accepted, receipt: receipt);
        await restored.close();
        restored = AppDatabase.forTesting(NativeDatabase(file));
        target = ApiClient.forDatabase(restored,
            cardArtStore: CardArtStore('${temp.path}/resources-$portable'));
        await checkRestored(target,
            status: status, accepted: accepted, receipt: receipt);
        expect(await restored.select(restored.deletedChapterSources).get(),
            hasLength(1));
      } finally {
        await restored.close();
      }
    }
  }

  test(
      'only current selection preserves task and CAS after deletion and both restores',
      () async {
    await draft();
    final before = await api.getWritingAgentSession(work, 's');
    await api.deleteChapter(chapter);
    final after = await api.getWritingAgentSession(work, 's');
    expect(after.version, before.version);
    expect(after.taskDraft, before.taskDraft);
    await expectLater(
        api.previewWritingAgentContext(work, 's'), throwsA(anything));
    await expectLater(
        api.prepareWritingAgentRequest(
            novelId: work,
            sessionId: 's',
            requestId: 'blocked',
            expectedVersion: after.version,
            model: 'fixture'),
        throwsA(anything));
    // Editing newer task text may retain the old selection without reactivating it.
    await draft();
    await expectLater(
        api.saveWritingAgentDraft(
            novelId: work,
            sessionId: 's',
            expectedVersion: before.version,
            name: '',
            taskDraft: 'stale input',
            selection: WritingAgentSelection()),
        throwsA(anything));
    expect(
        (await api.getWritingAgentSession(work, 's')).taskDraft, 'Keep task');
    await roundTrips();
    await draft(select: false);
    expect((await api.previewWritingAgentContext(work, 's')).items, isEmpty);
    await expectLater(
        draft(), throwsA(anything)); // Cannot newly select the deleted chapter.
  });

  for (final status in [
    'completed',
    'prepared',
    'running',
    'stopped',
    'failed',
    'invalid'
  ]) {
    test(
        '$status full frozen source remains historical through JSON/package/reopen',
        () async {
      await request(status: status, excerpt: true);
      await api.deleteChapter(chapter);
      await roundTrips(status: status);
      expect((await api.listWritingAgentRequests(work, 's')).single['status'],
          status);
    });
  }

  test('read-only excerpt without whole chapter selection survives deletion',
      () async {
    await draft(select: false);
    final s = await api.getWritingAgentSession(work, 's');
    await api.prepareWritingAgentRequest(
        novelId: work,
        sessionId: 's',
        requestId: 'r',
        expectedVersion: s.version,
        model: 'fixture',
        excerpt: {'chapterId': chapter, 'revision': 0, 'text': 'excerpt'});
    await api.startWritingAgentRequest(work, 's', 'r');
    await api.finishWritingAgentRequest(work, 's', 'r',
        response:
            jsonEncode({'suggestion': 'Read-only suggestion', 'proposals': []}),
        outcome: 'completed');
    await api.deleteChapter(chapter);
    await roundTrips(status: 'excerpt-only');
  });

  for (final later in [false, true]) {
    test(
        'accepted receipt replays read-only after delete and restores (later=$later)',
        () async {
      await request();
      final receipt =
          await api.acceptWritingAgentProposal(work, 's', 'r:proposal:0');
      if (later) {
        await api.saveChapter(
            id: chapter, expectedRevision: 1, content: 'Later edit');
      }
      await api.deleteChapter(chapter);
      expect(await api.acceptWritingAgentProposal(work, 's', 'r:proposal:0'),
          receipt);
      await roundTrips(status: 'completed', accepted: true, receipt: receipt);
    });
  }

  test(
      'shared sources outlive one session and deleting one work preserves other and global data',
      () async {
    await request();
    await api.createWritingAgentSession(novelId: work, operationId: 's2');
    await request(session: 's2', id: 'r2');
    final otherChapter = await api.createChapter(
        novelId: other, title: 'Other', content: 'Other');
    await api.createWritingAgentSession(
        novelId: other, operationId: 'other-session');
    final global = (await api.createCard({'name': 'Global'}))['id'] as String;
    await api.deleteChapter(otherChapter);
    await api.deleteChapter(chapter);
    await api.deleteWritingAgentSession(work, 's');
    expect(await db.select(db.deletedChapterSources).get(), hasLength(2));
    expect(await api.listWritingAgentRequests(work, 's2'), hasLength(1));
    final json = await api.exportAll();
    await api.importAll(json);
    expect(await api.listWritingAgentProposals(work, 's2'), hasLength(1));
    await api.deleteNovel(work);
    expect((await db.select(db.deletedChapterSources).get()).single.id,
        otherChapter);
    expect(await api.listWritingAgentSessions(other), hasLength(1));
    expect((await db.select(db.characterCards).get()).single.id, global);
    expect(await api.exportAll(), isNotEmpty);
  });

  test(
      'accepted body and character receipts survive deletion without duplicate writes or cards',
      () async {
    await request(card: true);
    final body =
        await api.acceptWritingAgentProposal(work, 's', 'r:proposal:0');
    final card =
        await api.acceptWritingAgentProposal(work, 's', 'r:proposal:1');
    await api.deleteChapter(chapter);
    final json = await api.exportAll();
    final pack = await api.exportPortableBackup();
    for (final portable in [false, true]) {
      final targetDb = AppDatabase.forValidation();
      final target = ApiClient.forDatabase(targetDb,
          cardArtStore: CardArtStore('${temp.path}/accepted-$portable'));
      try {
        if (portable) {
          await target.importPortableBackup(pack, operationId: 'accepted');
        } else {
          await target.importAll(json);
        }
        expect(
            await target.acceptWritingAgentProposal(work, 's', 'r:proposal:0'),
            body);
        expect(
            await target.acceptWritingAgentProposal(work, 's', 'r:proposal:1'),
            card);
        expect(await target.writingCharacters(work), hasLength(1));
        expect(await target.getChapter(chapter), isNull);
        expect(await target.exportAll(), isNotEmpty);
      } finally {
        await targetDb.close();
      }
    }
  });

  test(
      'old controller and persisted buffers cannot save, copy or revive deleted chapter',
      () async {
    final c = WritingController(api: api, novelId: work, chapterId: chapter);
    await c.load();
    final buffer = await api.persistWritingDraft(
        id: 'old',
        novelId: work,
        chapterId: chapter,
        expectedVersion: 0,
        baseRevision: 0,
        title: 'Draft',
        content: 'Old buffer');
    await api.deleteChapter(chapter);
    c.edit('Late title', 'Late content');
    expect(await c.flush(), isFalse);
    await expectLater(api.commitWritingDraft(buffer), throwsA(anything));
    await expectLater(api.copyWritingDraftToChapter(buffer), throwsA(anything));
    await expectLater(
        api.saveChapter(id: chapter, expectedRevision: 0, content: 'Revive'),
        throwsA(anything));
    expect(await api.listChapters(work), isEmpty);
    expect(await db.select(db.writingDrafts).get(), isEmpty);
    expect(await db.select(db.writingWorkspaces).get(), isEmpty);
    expect(await api.exportAll(), isNotEmpty);
    c.dispose();
  });

  for (final fault in ['archive', 'draft', 'workspace', 'chapter']) {
    test(
        'delete transaction $fault SQL failure rolls back then same deletion retries',
        () async {
      await draft();
      await api.rememberWritingChapter(work, chapter);
      await api.persistWritingDraft(
          id: 'buffer',
          novelId: work,
          chapterId: chapter,
          expectedVersion: 0,
          baseRevision: 0,
          title: 'Draft',
          content: 'Draft');
      final before = await api.exportAll();
      final action = fault == 'archive' ? 'INSERT' : 'DELETE';
      final table = {
        'archive': 'deleted_chapter_sources',
        'draft': 'writing_drafts',
        'workspace': 'writing_workspaces',
        'chapter': 'manuscript_chapters'
      }[fault];
      await db.customStatement(
          "CREATE TRIGGER fail BEFORE $action ON $table BEGIN SELECT RAISE(ABORT, 'delete fault'); END");
      await expectLater(api.deleteChapter(chapter), throwsA(anything));
      expect(await api.exportAll(), before);
      await db.customStatement('DROP TRIGGER fail');
      await api.deleteChapter(chapter);
      final deleted = await api.exportAll();
      await api.deleteChapter(chapter);
      expect(await api.exportAll(), deleted);
      expect(await db.select(db.deletedChapterSources).get(), hasLength(1));
      expect(await db.select(db.writingDrafts).get(), isEmpty);
      expect(await db.select(db.writingWorkspaces).get(), isEmpty);
    });
  }

  final badCases = <String, void Function(Map<String, dynamic>)>{
    'unsupported marker': (b) => b['deletedChapterSourcesVersion'] = 99,
    'missing marker': (b) => b.remove('deletedChapterSourcesVersion'),
    'missing collection': (b) => b.remove('deleted_chapter_sources'),
    'missing source': (b) => (b['deleted_chapter_sources'] as List).clear(),
    'changed source ID': (b) => b['deleted_chapter_sources'][0]['id'] = 'fake',
    'cross work': (b) =>
        b['deleted_chapter_sources'][0]['novelId'] = 'fake-work',
    'changed revision': (b) => b['deleted_chapter_sources'][0]['revision'] = 99,
    'changed body': (b) =>
        b['deleted_chapter_sources'][0]['content'] = 'forged',
    'changed title': (b) => b['deleted_chapter_sources'][0]['title'] = 'forged',
    'changed summary': (b) =>
        b['deleted_chapter_sources'][0]['summary'] = 'forged',
    'changed fingerprint': (b) =>
        b['deleted_chapter_sources'][0]['fingerprint'] = 'bad',
    'changed deletion time': (b) =>
        b['deleted_chapter_sources'][0]['deletedAt'] = 0,
    'future frozen revision': (b) {
      final r = b['writing_agent_requests'][0];
      final s = jsonDecode(r['snapshot'] as String);
      s['items'][0]['chapterRevision'] = 88;
      r['snapshot'] = jsonEncode(s);
    },
    'same revision changed frozen body': (b) {
      final r = b['writing_agent_requests'][0];
      final s = jsonDecode(r['snapshot'] as String);
      final p = jsonDecode(s['items'][0]['payloadJson'] as String);
      p['content'] = 'forged';
      s['items'][0]['payloadJson'] = jsonEncode(p);
      r['snapshot'] = jsonEncode(s);
    },
    'same revision changed excerpt': (b) {
      final r = b['writing_agent_requests'][0];
      final s = jsonDecode(r['snapshot'] as String);
      s['excerpt']['text'] = 'does not exist';
      r['snapshot'] = jsonEncode(s);
    },
    'forged accepted future receipt': (b) {
      final p = b['writing_agent_proposals'][0];
      p['state'] = 'accepted';
      p['receipt'] = jsonEncode({
        'proposalId': p['id'],
        'kind': 'chapter_replace',
        'targetId': jsonDecode(p['payload'] as String)['targetId'],
        'revision': 1
      });
    },
  };
  for (final e in badCases.entries) {
    test('bad ${e.key} rejects JSON and package and restores original database',
        () async {
      await request(excerpt: true);
      await api.deleteChapter(chapter);
      final before = await api.exportAll();
      final bad = jsonDecode(before) as Map<String, dynamic>;
      e.value(bad);
      await expectLater(api.importAll(jsonEncode(bad)), throwsA(anything));
      expect(await api.exportAll(), before);
      final pack =
          jsonDecode(await api.exportPortableBackup()) as Map<String, dynamic>;
      e.value(pack['snapshot'] as Map<String, dynamic>);
      await expectLater(
          api.importPortableBackup(jsonEncode(pack), operationId: 'bad'),
          throwsA(anything));
      expect(await api.exportAll(), before);
    });
  }

  test(
      'tampered persisted archive rejects both exports and accepted receipt replay',
      () async {
    await request();
    await api.acceptWritingAgentProposal(work, 's', 'r:proposal:0');
    await api.deleteChapter(chapter);
    await db
        .customStatement("UPDATE deleted_chapter_sources SET content='forged'");
    await expectLater(api.exportAll(), throwsA(anything));
    await expectLater(api.exportPortableBackup(), throwsA(anything));
    await expectLater(api.acceptWritingAgentProposal(work, 's', 'r:proposal:0'),
        throwsA(anything));
    expect(await api.getChapter(chapter), isNull);
  });

  test(
      'same archived revision with unrelated body cannot substantiate a forged receipt',
      () async {
    await request();
    await api.saveChapter(
        id: chapter, expectedRevision: 0, content: 'Unrelated revision one');
    await api.deleteChapter(chapter);
    final before = await api.exportAll();
    final bad = jsonDecode(before) as Map<String, dynamic>;
    badCases['forged accepted future receipt']!(bad);
    await expectLater(api.importAll(jsonEncode(bad)), throwsA(anything));
    expect(await api.exportAll(), before);
    final p = bad['writing_agent_proposals'][0];
    await db.customStatement(
        "UPDATE writing_agent_proposals SET state='accepted', receipt=?",
        [p['receipt']]);
    await expectLater(api.exportAll(), throwsA(anything));
    await expectLater(api.exportPortableBackup(), throwsA(anything));
    await expectLater(api.acceptWritingAgentProposal(work, 's', 'r:proposal:0'),
        throwsA(anything));
  });

  test(
      'coherent other-work deletion evidence cannot authorize a missing source in this work',
      () async {
    final otherChapter = await api.createChapter(
        novelId: other, title: 'Other', content: 'Other');
    await api.deleteChapter(otherChapter);
    await draft();
    // A different valid deletion record cannot resolve an arbitrary missing ID.
    await db.customStatement(
        'DELETE FROM manuscript_chapters WHERE id=?', [chapter]);
    await expectLater(api.exportAll(), throwsA(anything));
    await expectLater(api.exportPortableBackup(), throwsA(anything));
    await expectLater(
        api.saveWritingAgentDraft(
            novelId: work,
            sessionId: 's',
            expectedVersion: 1,
            name: '',
            taskDraft: 'Cross work',
            selection: WritingAgentSelection(chapterIds: [otherChapter])),
        throwsA(anything));
    expect(
        (await api.getWritingAgentSession(work, 's')).taskDraft, 'Keep task');
  });

  test(
      'old legal JSON and package remain compatible without new marker and collection',
      () async {
    await request();
    final old = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    old.remove('deletedChapterSourcesVersion');
    old.remove('deleted_chapter_sources');
    await api.importAll(jsonEncode(old));
    expect(
        (await api.getChapter(chapter))!['content'], 'Original excerpt body');
    final pack = jsonDecode(await api.exportPortableBackup());
    pack['snapshot'].remove('deletedChapterSourcesVersion');
    pack['snapshot'].remove('deleted_chapter_sources');
    await api.importPortableBackup(jsonEncode(pack), operationId: 'legacy');
    expect(await api.listWritingAgentRequests(work, 's'), hasLength(1));
  });

  test(
      'v21 physical upgrade only creates empty evidence; cannot invent a hard-deleted source',
      () async {
    final file = File('${temp.path}/v21.sqlite');
    var physical = AppDatabase.forTesting(NativeDatabase(file));
    var local = ApiClient.forDatabase(physical);
    final w = await local.createNovel(name: 'Old work', data: {});
    final ch = await local.createChapter(
        novelId: w, title: 'Old chapter', content: 'Original');
    await local.createWritingAgentSession(novelId: w, operationId: 'old');
    await local.saveWritingAgentDraft(
        novelId: w,
        sessionId: 'old',
        expectedVersion: 0,
        name: '',
        taskDraft: 'Old task',
        selection: WritingAgentSelection(chapterIds: [ch]));
    await physical.close();
    final raw = sql.sqlite3.open(file.path);
    raw.execute('DELETE FROM manuscript_chapters');
    raw.execute('DROP TABLE deleted_chapter_sources');
    for (final statement in removeV26MemorySchema) {
      raw.execute(statement);
    }
    raw.execute('PRAGMA user_version=21');
    raw.dispose();
    physical = AppDatabase.forTesting(NativeDatabase(file));
    local = ApiClient.forDatabase(physical);
    try {
      expect(
          (await physical.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          31);
      expect(
          await physical.select(physical.deletedChapterSources).get(), isEmpty);
      expect(
          (await local.getWritingAgentSession(w, 'old')).taskDraft, 'Old task');
      await expectLater(local.exportAll(), throwsA(anything));
      // Retrying a deletion with no live source cannot fabricate historical evidence.
      await local.deleteChapter(ch);
      expect(
          await physical.select(physical.deletedChapterSources).get(), isEmpty);
      await expectLater(local.exportAll(), throwsA(anything));
    } finally {
      await physical.close();
    }
  });
}
