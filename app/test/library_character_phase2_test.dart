import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/business.dart';
import 'package:muse_app/core/db/app_database.dart' hide Conversation;
import 'package:muse_app/ui/characters/character_detail_page.dart';
import 'package:muse_app/ui/characters/character_editor_page.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/library/novel_detail_page.dart';

class _SqlLog extends QueryInterceptor {
  final selects = <String>[];
  final events = <String>[];
  bool failActivity = false;

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    events.add('begin');
    return super.beginTransaction(parent);
  }

  @override
  Future<void> commitTransaction(TransactionExecutor inner) {
    events.add('commit');
    return super.commitTransaction(inner);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String sql, List<Object?> args) async {
    selects.add(sql);
    events.add(sql);
    if (failActivity && sql.startsWith('SELECT rowid, id, name, mode')) {
      throw StateError('Activity unavailable');
    }
    return super.runSelect(executor, sql, args);
  }

  @override
  Future<int> runDelete(
      QueryExecutor executor, String sql, List<Object?> args) {
    events.add(sql);
    return super.runDelete(executor, sql, args);
  }
}

Finder _key(String key) => find.byKey(Key(key));

Future<void> _waitFor(WidgetTester tester, Finder target) async {
  for (var attempt = 0; attempt < 150; attempt++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (target.evaluate().isNotEmpty) {
      await tester.pump(const Duration(milliseconds: 350));
      return;
    }
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
  }
  fail('Timed out waiting for $target');
}

void main() {
  late AppDatabase db;
  late ApiClient api;
  late _SqlLog sql;

  setUp(() {
    sql = _SqlLog();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(sql));
    api = ApiClient.forDatabase(db, strictSessionAllowed: (_) => false);
  });
  tearDown(() => db.close());

  Future<String> createCard(String name, {String? novelId}) async =>
      (await api.createCard({'name': name}, novelId: novelId))['id'] as String;

  Future<String> brokenBook(String novelId) async {
    final id =
        await api.saveWorldbook(name: '损坏的世界书', novelId: novelId, entries: []);
    await (db.update(db.worldbooks)..where((book) => book.id.equals(id)))
        .write(const WorldbooksCompanion(entries: Value('{broken')));
    return id;
  }

  Future<void> seedState(String cardId, String sessionId) {
    final time = DateTime.utc(2026);
    return db.into(db.characterAgentStates).insert(
          CharacterAgentStatesCompanion.insert(
            sessionId: sessionId,
            storyLineId: defaultStoryLineId,
            characterId: cardId,
            stateJson: const Value('{"kept":true}'),
            createdAt: time,
            updatedAt: time,
          ),
        );
  }

  test(
      'typed novels share the six legacy projections and chapter metadata is narrow',
      () async {
    final novel = await api.createNovel(
      name: '第一部作品',
      description: '作品简介',
      cover: 'cover.png',
      data: {'mode': 'group', 'speakerStrategy': 'round_robin'},
    );
    await api.saveScenario(name: '旧剧本', data: {'version': 1});
    final card = await createCard('私有角色', novelId: novel);
    await api.saveWorldbook(name: '私有设定', novelId: novel, entries: []);
    await api.createSessionFromNovel(novel, memberIds: [card]);
    final lastVolume = await api.createChapter(
        novelId: novel, volume: 'B', title: '续写位置', content: '正文' * 1024);
    final firstVolume =
        await api.createChapter(novelId: novel, volume: 'A', title: '第一章');
    final nextChapter =
        await api.createChapter(novelId: novel, volume: 'A', title: '第二章');
    await api.saveChapter(
        id: lastVolume, expectedRevision: 0, confirmed: true, summary: '摘要');
    await api.rememberWritingChapter(novel, lastVolume);

    sql.selects.clear();
    final legacy = (await api.listNovels()).single;
    final legacyQueries = [...sql.selects];
    sql.selects.clear();
    final typed = (await api.listNovelSummaries()).single;
    expect(legacyQueries, hasLength(6));
    expect(sql.selects, legacyQueries);
    expect({
      'id': typed.id,
      'name': typed.name,
      'description': typed.description,
      'kind': typed.kind.name,
      'cover': typed.cover,
      'mode': typed.mode,
      'speakerStrategy': typed.speakerStrategy,
      'conversation_count': typed.conversationCount,
      'card_count': typed.cardCount,
      'worldbook_count': typed.worldbookCount,
      'recent_chapter': typed.recentChapter,
      'updated_at': typed.updatedAt.toIso8601String(),
    }, legacy);
    expect((typed.conversationCount, typed.cardCount, typed.worldbookCount),
        (1, 1, 1));
    expect(typed.recentChapter, '续写位置');

    final full = await api.listChapters(novel);
    sql.selects.clear();
    final metadata = await api.listChapterMetadata(novel);
    expect(sql.selects, [
      'SELECT id, novel_id, volume, title, confirmed, revision, sort, '
          'created_at, updated_at FROM manuscript_chapters '
          'WHERE novel_id = ? ORDER BY volume, sort',
    ]);
    expect(metadata.map((chapter) => chapter.id),
        [firstVolume, nextChapter, lastVolume]);
    expect(
        metadata.map((chapter) => {
              'id': chapter.id,
              'novel_id': chapter.novelId,
              'volume': chapter.volume,
              'title': chapter.title,
              'confirmed': chapter.confirmed,
              'revision': chapter.revision,
              'sort': chapter.sort,
              'created_at': chapter.createdAt.toIso8601String(),
              'updated_at': chapter.updatedAt.toIso8601String(),
            }),
        full.map((row) => {...row}
          ..remove('content')
          ..remove('summary')));
    expect(full.last['content'], isNotEmpty);
    expect(full.last['summary'], '摘要');
  });

  test('novel workspace keeps private cards and participating shared cards',
      () async {
    final novel = await api.createNovel(name: '作品', data: {});
    final another = await api.createNovel(name: '其他作品', data: {});
    final private = await createCard('本书私有', novelId: novel);
    await createCard('其他书私有', novelId: another);
    final shared = await createCard('已参与的共享角色');
    final unused = await createCard('未参与的共享角色');
    final session =
        await api.createSessionFromNovel(novel, memberIds: [shared]);
    final book = await brokenBook(novel);
    sql.failActivity = true;

    final controller = NovelWorkspaceController(api: api, novelId: novel);
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.loadError, isNull);
    final snapshot = controller.snapshot!;
    expect(snapshot.privateCards.map((card) => card.id), [private]);
    expect(snapshot.visibleCards.map((card) => card.id), [private, shared]);
    expect(snapshot.globalCardIds, {shared, unused});
    expect(snapshot.latestSession?.id, session.sessionId);
    expect(snapshot.sessionSummariesUnavailable, isTrue);
    expect(snapshot.sessionSummaries, isEmpty);
    expect(snapshot.worldbooks.single.id, book);
    expect(snapshot.worldbooks.single.issues,
        contains(ManagedWorldbookIssue.malformedEntries));
    await expectLater(
        controller.createSession(memberIds: [private], mode: 'single'),
        throwsFormatException);
    expect(await api.listNovelSessions(novel), hasLength(1));
    expect(controller.actionError, isNotNull);

    await db.delete(db.worldbooks).go();
    sql.failActivity = false;
    await controller.updateMetadata(name: '已更新作品');
    expect(controller.snapshot!.novel.name, '已更新作品');
    expect(controller.snapshot!.sessionSummariesUnavailable, isFalse);
    await controller.deleteNovel();
    await controller.refresh();
    expect(controller.notFound, isTrue);
    expect(controller.snapshot, isNull);
  });

  test('shelf fallback and sorting preserve activity, name and ID ties',
      () async {
    final base = DateTime.utc(2026, 1, 2);
    await db.batch((batch) {
      batch.insertAll(db.scenarios, [
        for (final (id, name) in [
          ('c', 'BETA'),
          ('b', 'alpha'),
          ('a', 'Alpha')
        ])
          ScenariosCompanion.insert(
            id: id,
            name: name,
            description: Value(id == 'c' ? 'Find Me' : ''),
            data: const Value('{"version":2}'),
            createdAt: Value(base),
          ),
      ]);
    });
    GameSessionSummary session(String? novel, DateTime? lastTime) =>
        GameSessionSummary(
          id: 'session-$novel',
          name: '',
          mode: 'single',
          memberIds: const [],
          memberNames: const [],
          lastMessage: null,
          lastTime: lastTime,
          lastCharacterId: null,
          sourceNovelId: novel,
          sourceNovelName: null,
          createdAt: base,
          sequence: 0,
        );
    final available = await loadShelfSnapshot(api,
        sessionLoader: () async => [
              session('c', base.add(const Duration(days: 1))),
              session('b', base.subtract(const Duration(days: 1))),
              session('a', null),
              session(null, base.add(const Duration(days: 3))),
            ]);
    expect(available.visible().map((book) => book.id), ['c', 'a', 'b']);
    expect(available.visible(order: ShelfSortOrder.name).map((book) => book.id),
        ['a', 'b', 'c']);
    expect(available.visible(query: ' find ME ').single.id, 'c');

    final empty = await loadShelfSnapshot(api, sessionLoader: () async => []);
    final unavailable = await loadShelfSnapshot(api, sessionLoader: () async {
      throw StateError('unavailable');
    });
    expect(empty.sessions, isEmpty);
    expect(empty.sessionsUnavailable, isFalse);
    expect(unavailable.sessions, isEmpty);
    expect(unavailable.sessionsUnavailable, isTrue);
    expect(unavailable.visible().map((book) => book.id), ['a', 'b', 'c']);
  });

  test('session creation keeps private source selection and opening provenance',
      () async {
    final novel = await api.createNovel(name: '作品', data: {'mode': 'group'});
    final entries = [
      {
        'keys': ['夜雨'],
        'content': '世界书设定'
      },
    ];
    final source = await api.saveWorldbook(name: '全局来源', entries: entries);
    final replacement =
        await api.saveWorldbook(name: '私有来源', novelId: novel, entries: entries);
    final created = await api.createCard({
      'name': '有来源角色',
      'character_book': {'entries': entries},
    });
    final card = created['id'] as String;
    await (db.update(db.cardRevisions)..where((row) => row.cardId.equals(card)))
        .write(CardRevisionsCompanion(characterBookWorldbookId: Value(source)));
    final controller = NovelWorkspaceController(api: api, novelId: novel);
    addTearDown(controller.dispose);
    expect(await controller.managedWorldbookSourceId(card), source);
    await expectLater(
        controller.createSession(memberIds: [card], mode: 'single'),
        throwsException);
    await expectLater(
        controller.createSession(
          memberIds: [card],
          mode: 'single',
          managedBookSelections: {card: replacement},
          extraWorldbookIds: [source],
        ),
        throwsException);
    expect(await api.listNovelSessions(novel), isEmpty);

    final result = await controller.createSession(
      memberIds: [card],
      mode: 'single',
      managedBookSelections: {card: replacement},
      extraWorldbookIds: [replacement, replacement],
      selectedOpening: GameChatOpening.alternate(1, '夜雨'),
      openingCardId: card,
    );
    final session = await db.select(db.conversations).getSingle();
    expect((result.sessionId, result.mode, session.mode),
        (session.id, 'single', 'single'));
    expect(session.worldbookIds, '["$replacement"]');
    final message = await db.select(db.messages).getSingle();
    expect(message.content, '夜雨');
    expect(message.provenance, contains('alternate:1'));
  });

  test(
      'guarded deletion checks inside the write transaction and cleans card state',
      () async {
    final card = await createCard('未引用角色');
    await seedState(card, 'orphan-state');
    sql.events.clear();
    expect(
        (await api.deleteCardGuarded(card)).status, CardDeleteStatus.deleted);
    final membership = sql.events.indexWhere((event) =>
        event.startsWith('SELECT') && event.contains('"conversations"'));
    final deletion = sql.events.indexWhere((event) =>
        event.startsWith('DELETE') && event.contains('"character_cards"'));
    expect(sql.events.first, 'begin');
    expect(membership, greaterThan(0));
    expect(deletion, greaterThan(membership));
    expect(sql.events.last, 'commit');
    expect(await api.getCardDetail(card), isNull);
    expect(await db.select(db.characterAgentStates).get(), isEmpty);
    expect(await api.listCardRevisions(card), hasLength(1));
    expect(
        (await api.deleteCardGuarded(card)).status, CardDeleteStatus.notFound);
  });

  test(
      'guarded deletion preserves state when a reference appears after precheck',
      () async {
    final card = await createCard('被引用角色');
    expect(await api.listSessionsReferencingCard(card), isEmpty);
    final session =
        await api.createSession(mode: 'single', memberIds: [card], name: '新会话');
    await seedState(card, session.id);
    final before = await db.select(db.characterAgentStates).get();
    sql.events.clear();
    final result = await api.deleteCardGuarded(card);
    expect(result.status, CardDeleteStatus.referenced);
    expect(result.referencingSessions.map((ref) => (ref.id, ref.name)),
        [(session.id, '新会话')]);
    expect(sql.events.first, 'begin');
    expect(sql.events.where((event) => event.startsWith('DELETE')), isEmpty);
    expect(await api.getCard(card), {'name': '被引用角色'});
    expect(await db.select(db.characterAgentStates).get(), before);
  });

  test(
      'card edits apply only explicit changes and removals to the latest revision',
      () async {
    final created = await api.createCard({
      'name': '原名',
      'description': '打开时的简介',
      'private': '待移除',
      'extensions': {'field': 7},
      'imported_extra': true,
    });
    final id = created['id'] as String;
    final detail = (await api.getCardDetail(id))!;
    expect(detail.sourceStatus, 'created');
    expect(() => detail.data['name'] = '绕过更新', throwsUnsupportedError);
    expect(() => (detail.data['extensions'] as Map)['field'] = 8,
        throwsUnsupportedError);
    await api.updateCard(id, {
      'description': '并发写入的简介',
      'extensions': {'field': 9},
    });
    final editing = CardEditingService(api);
    await editing.save(
      cardId: id,
      original: detail.data,
      changes: {'name': '  新名  ', 'private': '移除优先'},
      removeKeys: ['private', 'private'],
    );
    expect(await api.getCard(id), {
      'name': '新名',
      'description': '并发写入的简介',
      'extensions': {'field': 9},
      'imported_extra': true,
    });
    final invalidName = throwsA(isA<FormatException>()
        .having((error) => error.message, 'message', '请先填写角色名称'));
    await expectLater(
        editing
            .save(cardId: id, original: detail.data, changes: {'name': '   '}),
        invalidName);
    await expectLater(
        editing.save(
            cardId: id,
            original: detail.data,
            changes: {},
            removeKeys: ['name']),
        invalidName);
  });

  test('character controller adds the loaded source revision and guards delete',
      () async {
    final source = await createCard('全局角色');
    final novel = await api.createNovel(name: '作品', data: {});
    final otherNovel = await api.createNovel(name: '另一部作品', data: {});
    final global =
        CharacterDetailController(api: api, cardId: source, novelId: novel);
    addTearDown(global.dispose);
    await global.load();
    expect(global.card?.name, '全局角色');
    final revision = global.sourceRevision;
    expect(revision, isNotNull);
    expect(global.card?.currentRevisionId, revision);
    expect(global.card?.sourceStatus, 'created');
    expect(global.addedToNovel, isFalse);
    await api.updateCard(source, {'name': '之后修改的全局角色'});
    await global.addToNovel(otherNovel);
    expect(global.addedToNovel, isFalse);
    await global.addToNovel(novel);
    expect(global.addedToNovel, isTrue);
    final copy = (await api.writingCharacters(novel)).single;
    expect(copy['source_card_id'], source);
    expect(copy['source_revision_id'], revision);

    final private = CharacterDetailController(
        api: api, cardId: copy['id'] as String, allowAdd: false);
    addTearDown(private.dispose);
    await private.load();
    expect(private.card?.novelId, novel);
    expect(private.card?.name, '全局角色');
    expect(private.sourceRevision, isNull);
    expect(await private.checkReferencingSessions(), isEmpty);
    final session =
        await api.createSessionFromNovel(novel, memberIds: [private.cardId]);
    final deletion = await private.deleteCard();
    expect(deletion.status, CardDeleteStatus.referenced);
    expect(deletion.referencingSessions.single.id, session.sessionId);
    expect(private.changed, isFalse);
  });

  testWidgets(
      'character confirmation sees the reference created after precheck',
      (tester) async {
    final card = (await tester.runAsync(() => createCard('并发删除角色')))!;
    await tester.pumpWidget(
        MaterialApp(home: CharacterDetailPage(api: api, cardId: card)));
    await _waitFor(tester, find.text('并发删除角色'));
    await tester.tap(_key('character-more-menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除角色'));
    final confirm = _key('confirm-delete-character');
    await _waitFor(tester, confirm);

    await tester.runAsync(() => api.createSession(
        mode: 'single', memberIds: [card], name: '确认期间新建的会话'));
    sql.events.clear();
    await tester.tap(confirm);
    await _waitFor(tester, find.text('暂时无法删除角色'));
    expect(find.text('确认期间新建的会话'), findsOneWidget);
    expect(sql.events.first, 'begin');
    expect(await tester.runAsync(() => api.getCardDetail(card)), isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('character editor keeps concurrent edits to untouched fields',
      (tester) async {
    final card = (await tester.runAsync(() => createCard('编辑前')))!;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.push<String>(
                context,
                MaterialPageRoute(
                  builder: (_) => CharacterEditorPage(
                    api: api,
                    cardId: card,
                    loadModels: () async => [],
                  ),
                )),
            child: const Text('打开编辑器'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开编辑器'));
    final name = _key('character-field-name');
    await _waitFor(tester, name);
    await tester.runAsync(() => api.updateCard(card, {'description': '并发简介'}));
    await tester.enterText(name, '编辑后');
    await tester.tap(_key('character-save'));
    await _waitFor(tester, find.text('打开编辑器'));
    expect(await tester.runAsync(() => api.getCard(card)), {
      'name': '编辑后',
      'description': '并发简介',
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('novel detail opens with malformed private worldbook entries',
      (tester) async {
    final novel = (await tester.runAsync(() async {
      final id = await api.createNovel(name: '损坏世界书作品', data: {});
      await brokenBook(id);
      return id;
    }))!;
    await tester.pumpWidget(MaterialApp(
      home: NovelDetailPage(
        api: api,
        novelId: novel,
        navigation: LibraryNavigation(
            api: api, versionHistory: MessageVersionHistory(db)),
      ),
    ));
    await _waitFor(tester, find.text('损坏世界书作品'));
    expect(find.text('作品读取失败'), findsNothing);
    expect(find.text('0 个会话 · 0 位角色 · 1 部世界书'), findsOneWidget);
    expect(_key('novel-open-writing'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('library contracts and core keep their Dart-only import boundaries', () {
    final forbidden = RegExp(
        r'''^\s*import\s+['"](?:package:flutter/|\.\./(?:ui|screens|widgets)/)''',
        multiLine: true);
    for (final path in [
      'lib/api/library_contract.dart',
      'lib/application/novel_workspace.dart',
      'lib/application/character_detail.dart',
    ]) {
      expect(forbidden.hasMatch(File(path).readAsStringSync()), isFalse,
          reason: path);
    }
    final flutterImport =
        RegExp(r'''^\s*import\s+['"]package:flutter/''', multiLine: true);
    final core = Directory('lib/core').listSync(recursive: true);
    for (final file in core.whereType<File>().where((file) =>
        file.path.endsWith('.dart') && !file.path.endsWith('.g.dart'))) {
      expect(flutterImport.hasMatch(file.readAsStringSync()), isFalse,
          reason: file.path);
    }
  });
}
