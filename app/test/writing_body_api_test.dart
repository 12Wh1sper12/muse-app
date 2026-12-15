import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/manuscript.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/writing.dart';
import 'package:muse_app/application/writing_session.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'support/pre_v26_memory_schema.dart';

void main() {
  late AppDatabase db;
  late ApiClient api;
  late String novel, chapter;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
    novel = await api.createNovel(name: '独立作品', data: {});
    chapter =
        await api.createChapter(novelId: novel, title: '一', content: '原文');
  });
  tearDown(() => db.close());
  Future<WritingBuffer> draft(String id,
          {String? work,
          String? target,
          int version = 0,
          int base = 0,
          String text = '本地稿'}) =>
      api.persistWritingDraft(
          id: id,
          novelId: work ?? novel,
          chapterId: target ?? chapter,
          expectedVersion: version,
          baseRevision: base,
          title: '一',
          content: text);

  test(
      'opening metadata failure retries the failed operation after storage recovery',
      () async {
    await db.customStatement(
        "CREATE TRIGGER fail_recent BEFORE INSERT ON writing_workspaces BEGIN SELECT RAISE(ABORT, 'recent fault'); END");
    final c = WritingController(api: api, novelId: novel, chapterId: chapter);
    await c.load();
    expect(c.hasLoadedBody, isTrue);
    expect(c.error, contains('章节打开失败'));
    expect(await api.recentWritingChapter(novel), isNull);
    await db.customStatement('DROP TRIGGER fail_recent');
    await c.retry();
    expect(c.error, isNull);
    expect(await api.recentWritingChapter(novel), chapter);
    expect(c.content, '原文');
    expect((await api.getChapter(chapter))!['revision'], 0);
    c.dispose();
  });

  test(
      'opening retry preserves later input and durable draft while save errors remain separate',
      () async {
    await db.customStatement(
        "CREATE TRIGGER fail_recent BEFORE INSERT ON writing_workspaces BEGIN SELECT RAISE(ABORT, 'recent fault'); END");
    final c = WritingController(api: api, novelId: novel, chapterId: chapter);
    await c.load();
    c.edit('新标题', '打开失败后新输入');
    await db.customStatement(
        "CREATE TRIGGER fail_body BEFORE UPDATE ON manuscript_chapters BEGIN SELECT RAISE(ABORT, 'body fault'); END");
    await c.flush();
    expect(c.error, contains('正文保存失败'));
    expect(c.openingError, contains('章节打开失败'));
    await db.customStatement('DROP TRIGGER fail_body');
    await c.retry();
    expect((await api.getChapter(chapter))!['content'], '打开失败后新输入');
    expect(c.error, contains('章节打开失败'));
    await db.customStatement('DROP TRIGGER fail_recent');
    final inputReceipt = c.persisted;
    await c.retry();
    expect(c.content, '打开失败后新输入');
    expect(c.title, '新标题');
    expect(identical(c.persisted, inputReceipt), isTrue);
    expect(c.error, isNull);
    expect(await api.recentWritingChapter(novel), chapter);
    expect((await api.getChapter(chapter))!['revision'], 1);
    c.dispose();
  });

  test('new work has no game session; durable draft does not change body',
      () async {
    final saved = await draft('editor');
    expect(saved.version, 1);
    expect((await api.getChapter(chapter))!['content'], '原文');
    expect(await db.select(db.conversations).get(), isEmpty);
    expect((await api.writingDrafts(novel, chapter)).single.content, '本地稿');
  });

  test(
      'existing draft SQL update failure preserves old version and same-version retry succeeds',
      () async {
    await draft('update-retry', text: '已落盘旧稿');
    await db.customStatement(
        "CREATE TRIGGER fail_draft_update BEFORE UPDATE ON writing_drafts BEGIN SELECT RAISE(ABORT, 'draft update fault'); END");
    await expectLater(
        draft('update-retry', version: 1, text: '保留的新输入'), throwsA(anything));
    expect((await api.writingDrafts(novel, chapter)).single.content, '已落盘旧稿');
    await db.customStatement('DROP TRIGGER fail_draft_update');
    final next = await draft('update-retry', version: 1, text: '保留的新输入');
    expect(next.version, 2);
    expect(await api.commitWritingDraft(next), 1);
    expect((await api.getChapter(chapter))!['content'], '保留的新输入');
  });

  test(
      'strict new writing backup records reject corruption atomically across every scope',
      () async {
    final source = (await api.createCard({'name': '来源'}))['id'] as String;
    final sourceRevision = (await api.listCardRevisions(source)).last.id;
    final private = await api.referenceWritingCharacter(
        novelId: novel, sourceCardId: source, sourceRevisionId: sourceRevision);
    final privateRevision = (await api.listCardRevisions(private)).last.id;
    final other = await api.createNovel(name: '另一本', data: {});
    final otherChapter = await api.createChapter(novelId: other, title: '异域');
    await api.rememberWritingChapter(novel, chapter);
    final buffer = await draft('strict');
    await api.commitWritingDraft(buffer);
    final original = await api.exportAll();
    final mutations = <void Function(Map<String, dynamic>)>[
      (m) => m.remove('writingContractVersion'),
      (m) => m['writingContractVersion'] = 2,
      (m) => m.remove('writing_card_sources'),
      (m) => (m['writing_drafts'] as List).first['version'] = 0,
      (m) => (m['writing_drafts'] as List).first['baseRevision'] = -1,
      (m) => (m['writing_drafts'] as List).first['committedRevision'] = 100,
      (m) => (m['writing_drafts'] as List).first['content'] = '伪造提交收据',
      (m) => (m['writing_drafts'] as List).first['novelId'] = other,
      (m) =>
          (m['writing_workspaces'] as List).first['chapterId'] = otherChapter,
      (m) => (m['writing_card_sources'] as List).first['novelId'] = other,
      (m) => (m['writing_card_sources'] as List).first['sourceRevisionId'] =
          privateRevision,
      (m) {
        final r = (m['writing_card_sources'] as List).first;
        r['sourceCardId'] = private;
        r['sourceRevisionId'] = privateRevision;
      },
    ];
    for (final mutate in mutations) {
      final bad = jsonDecode(original) as Map<String, dynamic>;
      mutate(bad);
      await expectLater(api.importAll(jsonEncode(bad)), throwsA(anything));
      expect(await api.exportAll(), original);
    }
  });

  test(
      'draft identity and version reject old callback and forged cross-work update',
      () async {
    final first = await draft('editor');
    await draft('editor', version: 1, text: '新输入');
    await expectLater(draft('editor', version: 1, text: '迟到旧输入'),
        throwsA(isA<WritingDraftConflict>()));
    await expectLater(
        api.commitWritingDraft(first), throwsA(isA<WritingDraftConflict>()));
    final other = await api.createNovel(name: '另一本', data: {});
    final otherChapter = await api.createChapter(novelId: other, title: '二');
    await expectLater(
        draft('editor', work: other, target: otherChapter, version: 2),
        throwsA(isA<WritingDraftConflict>()));
    expect((await api.writingDrafts(novel, chapter)).single.content, '新输入');
  });

  test(
      'two editor CAS preserves both drafts and latest body; comparison explicitly rebases',
      () async {
    final a = await draft('a', text: '甲');
    final b = await draft('b', text: '乙');
    expect(await api.commitWritingDraft(a), 1);
    await expectLater(
        api.commitWritingDraft(b), throwsA(isA<ChapterConflictException>()));
    expect((await api.getWritingChapter(novel, chapter))['content'], '甲');
    expect((await api.writingDrafts(novel, chapter)).single.content, '乙');
    final rebased = await draft('b', version: 1, base: 1, text: '乙（比较后确认）');
    expect(await api.commitWritingDraft(rebased), 2);
    expect((await api.getChapter(chapter))!['content'], '乙（比较后确认）');
  });

  test(
      'body SQL failure keeps durable draft; same-buffer retry and receipt are idempotent',
      () async {
    final buffer = await draft('retry');
    await db.customStatement(
        "CREATE TRIGGER fail_body BEFORE UPDATE ON manuscript_chapters BEGIN SELECT RAISE(ABORT, 'body fault'); END");
    await expectLater(api.commitWritingDraft(buffer), throwsA(anything));
    expect((await api.writingDrafts(novel, chapter)).single.content, '本地稿');
    expect((await api.getChapter(chapter))!['revision'], 0);
    await db.customStatement('DROP TRIGGER fail_body');
    expect(await api.commitWritingDraft(buffer), 1);
    expect(await api.commitWritingDraft(buffer), 1);
    expect((await api.getChapter(chapter))!['revision'], 1);
    expect(await api.writingDrafts(novel, chapter), isEmpty);
  });

  test('receipt SQL failure rolls back body and leaves exact buffer retryable',
      () async {
    final buffer = await draft('receipt');
    await db.customStatement(
        "CREATE TRIGGER fail_receipt BEFORE UPDATE ON writing_drafts BEGIN SELECT RAISE(ABORT, 'receipt fault'); END");
    await expectLater(api.commitWritingDraft(buffer), throwsA(anything));
    expect((await api.getChapter(chapter))!['content'], '原文');
    expect((await api.writingDrafts(novel, chapter)).single.version, 1);
    await db.customStatement('DROP TRIGGER fail_receipt');
    expect(await api.commitWritingDraft(buffer), 1);
  });

  test(
      'old successful receipt cannot clear or overwrite a newer persisted buffer',
      () async {
    final old = await draft('same');
    await api.commitWritingDraft(old);
    final newer = await draft('same', version: 1, base: 1, text: '后续输入');
    await expectLater(
        api.commitWritingDraft(old), throwsA(isA<WritingDraftConflict>()));
    expect((await api.writingDrafts(novel, chapter)).single.version, 2);
    expect((await api.writingDrafts(novel, chapter)).single.content,
        newer.content);
    expect((await api.getChapter(chapter))!['content'], old.content);
  });

  test(
      'conflict can save a new chapter without replacing latest body or original draft',
      () async {
    final buffer = await draft('copy');
    await api.saveChapter(id: chapter, expectedRevision: 0, content: '远端');
    final copied = await api.copyWritingDraftToChapter(buffer);
    expect((await api.getChapter(copied))!['content'], buffer.content);
    expect((await api.getChapter(chapter))!['content'], '远端');
    expect((await api.writingDrafts(novel, chapter)).single.id, 'copy');
  });

  test(
      'cross-work lookup, recent and write fail; deleted target cannot resurrect',
      () async {
    final other = await api.createNovel(name: '其他', data: {});
    await expectLater(api.getWritingChapter(other, chapter),
        throwsA(isA<WritingTargetMissing>()));
    await expectLater(api.rememberWritingChapter(other, chapter),
        throwsA(isA<WritingTargetMissing>()));
    await expectLater(
        draft('bad', work: other), throwsA(isA<WritingTargetMissing>()));
    final buffer = await draft('deleted');
    await api.rememberWritingChapter(novel, chapter);
    await api.deleteChapter(chapter);
    await expectLater(
        api.commitWritingDraft(buffer), throwsA(isA<WritingTargetMissing>()));
    await expectLater(draft('late'), throwsA(isA<WritingTargetMissing>()));
    expect(await api.listChapters(novel), isEmpty);
    expect(await api.recentWritingChapter(novel), isNull);
    expect(await db.select(db.writingDrafts).get(), isEmpty);
  });

  test(
      'delete work clears only its chapters/drafts/recent/private source bindings',
      () async {
    final other = await api.createNovel(name: '保留', data: {});
    final otherChapter = await api.createChapter(novelId: other, title: '留');
    await draft('other', work: other, target: otherChapter);
    await api.rememberWritingChapter(other, otherChapter);
    final global = (await api.createCard({'name': '全局'}))['id'] as String;
    final sourceRevision = (await api.listCardRevisions(global)).last.id;
    await api.referenceWritingCharacter(
        novelId: novel, sourceCardId: global, sourceRevisionId: sourceRevision);
    final buffer = await draft('gone');
    await api.deleteNovel(novel);
    await expectLater(
        api.commitWritingDraft(buffer), throwsA(isA<WritingTargetMissing>()));
    expect(await api.getChapter(chapter), isNull);
    expect((await api.writingDrafts(other, otherChapter)).single.id, 'other');
    expect(await api.recentWritingChapter(other), otherChapter);
    expect(await api.getCard(global), isNotEmpty);
    expect(await db.select(db.writingCardSources).get(), isEmpty);
    expect(await api.listCardRevisions(global), isNotEmpty);
  });

  test(
      'fixed global revision creates private immutable truth; edits do not change source/session',
      () async {
    final source = (await api.createCard({
      'name': '源',
      'description': '旧源',
      'extra': {'keep': 1}
    }))['id'] as String;
    final oldRevision = (await api.listCardRevisions(source)).last.id;
    final session = await api.startGameChat(
        operationId: 'source-chat',
        cardId: source,
        opening: GameChatOpening.none);
    await api.updateCard(source, {'description': '全局新源'});
    final copy = await api.referenceWritingCharacter(
        novelId: novel, sourceCardId: source, sourceRevisionId: oldRevision);
    final card = (await api.writingCharacters(novel)).single;
    expect((card['data'] as Map)['description'], '旧源');
    await api.updateWritingCharacter(
        novelId: novel,
        cardId: copy,
        expectedRevisionId: card['revision_id'] as String,
        patch: {'description': '作品内设定'});
    expect((await api.getCard(source))['description'], '全局新源');
    expect((await api.getCard(copy))['extra'], {'keep': 1});
    final conversation = await (db.select(db.conversations)).getSingle();
    expect(conversation.id, session.sessionId);
    expect((jsonDecode(conversation.memberRevisions!) as Map)[source],
        oldRevision);
    await expectLater(
        api.updateWritingCharacter(
            novelId: novel,
            cardId: source,
            expectedRevisionId: oldRevision,
            patch: {'name': '禁止'}),
        throwsA(anything));
    await expectLater(
        api.updateWritingCharacter(
            novelId: novel,
            cardId: copy,
            expectedRevisionId: card['revision_id'] as String,
            patch: {'name': '旧编辑器'}),
        throwsA(anything));
  });

  test(
      'JSON and portable restore drafts, receipts, recent and source; malformed scope rolls back',
      () async {
    final source = (await api.createCard({'name': '源'}))['id'] as String;
    final revision = (await api.listCardRevisions(source)).last.id;
    await api.referenceWritingCharacter(
        novelId: novel, sourceCardId: source, sourceRevisionId: revision);
    await api.rememberWritingChapter(novel, chapter);
    final receipt = await draft('receipt');
    await api.commitWritingDraft(receipt);
    await draft('pending', base: 1, text: '待恢复');
    final snapshot = await api.exportAll();
    final portable = await api.exportPortableBackup();
    final target = AppDatabase.forTesting(NativeDatabase.memory());
    final restoreDir =
        await Directory.systemTemp.createTemp('muse-writing-backup-');
    final restore = ApiClient.forDatabase(target,
        cardArtStore: CardArtStore(restoreDir.path));
    try {
      await restore.importAll(snapshot);
      expect(
          (await restore.writingDrafts(novel, chapter)).single.content, '待恢复');
      expect(await restore.recentWritingChapter(novel), chapter);
      expect(
          (await restore.writingCharacters(novel)).single['source_revision_id'],
          revision);
      expect(await restore.commitWritingDraft(receipt), 1);
      await restore.importPortableBackup(portable,
          operationId: 'writing-restore');
      expect(
          (await restore.writingDrafts(novel, chapter)).single.content, '待恢复');
      final invalid = jsonDecode(snapshot) as Map<String, dynamic>;
      (invalid['writing_drafts'] as List).first['novelId'] = 'other-work';
      await expectLater(
          restore.importAll(jsonEncode(invalid)), throwsA(anything));
      expect(
          (await restore.writingDrafts(novel, chapter)).single.content, '待恢复');
      final missing = jsonDecode(snapshot) as Map<String, dynamic>;
      missing.remove('writing_workspaces');
      await expectLater(restore.importAll(jsonEncode(missing)),
          throwsA(isA<FormatException>()));
      final old = jsonDecode(snapshot) as Map<String, dynamic>;
      for (final key in [
        'writingContractVersion',
        'writing_drafts',
        'writing_workspaces',
        'writing_card_sources'
      ]) {
        old.remove(key);
      }
      await restore.importAll(jsonEncode(old));
      expect(await restore.writingDrafts(novel, chapter), isEmpty);
      expect((await restore.getChapter(chapter))!['content'], '本地稿');
    } finally {
      await target.close();
      await restoreDir.delete(recursive: true);
    }
  });

  test(
      'physical reopen recovers durable draft and recent chapter after body failure',
      () async {
    final dir = await Directory.systemTemp.createTemp('muse-writing-');
    final file = File('${dir.path}/physical.sqlite');
    var physical = AppDatabase.forTesting(NativeDatabase(file));
    var client = ApiClient.forDatabase(physical);
    try {
      final work = await client.createNovel(name: '物理库', data: {});
      final ch =
          await client.createChapter(novelId: work, title: '章', content: '原正文');
      await client.rememberWritingChapter(work, ch);
      final persisted = await client.persistWritingDraft(
          id: 'physical',
          novelId: work,
          chapterId: ch,
          expectedVersion: 0,
          baseRevision: 0,
          title: '章',
          content: '落盘的输入');
      await physical.customStatement(
          "CREATE TRIGGER fail_body BEFORE UPDATE ON manuscript_chapters BEGIN SELECT RAISE(ABORT, 'physical body fault'); END");
      await expectLater(
          client.commitWritingDraft(persisted), throwsA(anything));
      await physical.close();
      physical = AppDatabase.forTesting(NativeDatabase(file));
      client = ApiClient.forDatabase(physical);
      expect((await client.writingDrafts(work, ch)).single.content, '落盘的输入');
      expect((await client.getChapter(ch))!['content'], '原正文');
      expect(await client.recentWritingChapter(work), ch);
      await physical.customStatement('DROP TRIGGER fail_body');
      expect(await client.commitWritingDraft(persisted), 1);
    } finally {
      await physical.close();
      await dir.delete(recursive: true);
    }
  });

  test(
      'v18 physical migration preserves legacy chapter IDs and adds three empty tables',
      () async {
    final dir = await Directory.systemTemp.createTemp('muse-writing-v18-');
    final file = File('${dir.path}/v18.sqlite');
    var physical = AppDatabase.forTesting(NativeDatabase(file));
    final legacy = ApiClient.forDatabase(physical);
    final work = await legacy.createNovel(name: '旧作品', data: {});
    final ch = await legacy.createChapter(
        novelId: work, title: '旧章节', content: '完整旧正文');
    await physical.close();
    final raw = sql.sqlite3.open(file.path);
    raw.execute('DROP TABLE writing_drafts');
    raw.execute('DROP TABLE writing_workspaces');
    raw.execute('DROP TABLE writing_card_sources');
    raw.execute('DROP TABLE writing_agent_sessions');
    raw.execute('DROP TABLE writing_agent_proposals');
    raw.execute('DROP TABLE writing_agent_requests');
    raw.execute('DROP TABLE writing_agent_messages');
    raw.execute('DROP TABLE deleted_chapter_sources');
    for (final statement in removeV26MemorySchema) {
      raw.execute(statement);
    }
    raw.execute('PRAGMA user_version=18');
    raw.dispose();
    physical = AppDatabase.forTesting(NativeDatabase(file));
    try {
      final migrated = ApiClient.forDatabase(physical);
      expect((await migrated.getChapter(ch))!['content'], '完整旧正文');
      expect(await migrated.writingDrafts(work, ch), isEmpty);
      expect(await migrated.recentWritingChapter(work), isNull);
      expect(await migrated.writingCharacters(work), isEmpty);
      expect(
          (await physical.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          31);
    } finally {
      await physical.close();
      await dir.delete(recursive: true);
    }
  });

  test(
      'controller SQL draft failure preserves input and retry uses same editor identity',
      () async {
    final c = WritingController(api: api, novelId: novel, chapterId: chapter);
    await c.load();
    await db.customStatement(
        "CREATE TRIGGER fail_draft BEFORE INSERT ON writing_drafts BEGIN SELECT RAISE(ABORT, 'draft fault'); END");
    c.edit('一', '未落盘输入');
    expect(await c.flush(), isFalse);
    expect(c.content, '未落盘输入');
    expect(c.bodySaved, isFalse);
    expect(c.error, contains('草稿尚未保存'));
    await db.customStatement('DROP TRIGGER fail_draft');
    expect(await c.flush(), isTrue);
    expect(c.bodySaved, isTrue);
    expect((await api.getChapter(chapter))!['content'], '未落盘输入');
    expect((await db.select(db.writingDrafts).get()).single.id, c.draftId);
    c.dispose();
  });

  test(
      'input during real SQL save is durable but never acknowledged as old body; reentrant flush',
      () async {
    final c = WritingController(api: api, novelId: novel, chapterId: chapter);
    await c.load();
    var injected = false;
    Future<bool>? reentrant;
    c.addListener(() {
      if (c.saving && !injected) {
        injected = true;
        c.edit('一', '保存期间的新输入');
        reentrant = c.flush();
        expect(c.bodySaved, isFalse);
      }
    });
    c.edit('一', '第一缓冲');
    await c.flush();
    await reentrant;
    expect(c.content, '保存期间的新输入');
    expect(c.durable, isTrue);
    // A later flush submits the new exact version, regardless of whether the
    // reentrant request already did so.
    await c.flush();
    expect((await api.getChapter(chapter))!['content'], '保存期间的新输入');
    expect(c.bodySaved, isTrue);
    c.dispose();
  });

  test(
      'controller failed body has durable status, conflict survives reopen and explicit compare CAS',
      () async {
    final a = WritingController(api: api, novelId: novel, chapterId: chapter);
    final b = WritingController(api: api, novelId: novel, chapterId: chapter);
    await a.load();
    await b.load();
    a.edit('一', '甲正文');
    b.edit('一', '乙草稿');
    await a.flush();
    await b.flush();
    expect(b.conflict, isTrue);
    expect(b.durable, isTrue);
    expect(b.remote!['content'], '甲正文');
    expect(b.content, '乙草稿');
    final reopened =
        WritingController(api: api, novelId: novel, chapterId: chapter);
    await reopened.load();
    expect(reopened.content, '甲正文');
    expect(reopened.recoverable.any((d) => d.content == '乙草稿'), isTrue);
    await reopened
        .restore(reopened.recoverable.firstWhere((d) => d.content == '乙草稿'));
    expect(reopened.conflict, isTrue);
    await api.saveChapter(id: chapter, expectedRevision: 1, content: '再次变化');
    await reopened.saveAfterComparison(1);
    expect(reopened.conflict, isTrue);
    expect((await api.getChapter(chapter))!['content'], '再次变化');
    await reopened.saveAfterComparison(2);
    expect((await api.getChapter(chapter))!['content'], '乙草稿');
    a.dispose();
    b.dispose();
    reopened.dispose();
  });

  test(
      'controller debounce submits real SQLite body and does not require manual save',
      () async {
    final c = WritingController(
        api: api,
        novelId: novel,
        chapterId: chapter,
        debounce: const Duration(milliseconds: 25));
    await c.load();
    c.edit('自动', '自动保存正文');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await c.flush();
    expect((await api.getChapter(chapter))!['title'], '自动');
    expect(c.bodySaved, isTrue);
    c.dispose();
  });
}
