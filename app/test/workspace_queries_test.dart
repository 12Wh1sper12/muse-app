import 'dart:async';

import 'package:drift/drift.dart' show TableInfo, Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/application/last_activity_store.dart';
import 'package:muse_app/business.dart';
import 'package:muse_app/core/chat/author_desk.dart' show AuthorEdit;
import 'package:muse_app/core/db/app_database.dart'
    show AppDatabase, ConversationsCompanion, MessagesCompanion;
import 'package:muse_app/ui/library/bookshelf_candidate_page.dart';
import 'package:muse_app/ui/library/global_workspace_navigation.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/library/workspace_tabs.dart';
import 'package:muse_app/ui/muse_app.dart';

const _both = WorkspaceChange(shelf: true, conversations: true);
const _shelfOnly = WorkspaceChange(shelf: true, conversations: false);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ApiWorkspaceQueries', () {
    late _WorkspaceFixture fixture;

    setUp(() async {
      fixture = await _WorkspaceFixture.open();
      addTearDown(fixture.db.close);
    });

    test('shelf projects novels and their sessions', () async {
      final novelId = await fixture.createNovel('North Pier');
      final session = await fixture.createSession('Archive', novelId: novelId);

      final shelf = await fixture.queries.loadShelf();

      expect(shelf.novels.single.id, novelId);
      expect(shelf.novels.single.conversationCount, 1);
      expect(shelf.sessions.single.id, session.id);
      expect(shelf.sessionsUnavailable, isFalse);
    });

    test('shelf degrades while conversations include a repairable session',
        () async {
      final novelId = await fixture.createNovel('North Pier');
      final healthy = await fixture.createSession('Healthy', novelId: novelId);
      final repairable =
          await fixture.createSession('Repairable', novelId: novelId);
      await (fixture.db.update(fixture.db.conversations)
            ..where((row) => row.id.equals(repairable.id)))
          .write(const ConversationsCompanion(memberRevisions: Value('[')));

      final shelf = await fixture.queries.loadShelf();
      final conversations = await fixture.queries.loadConversations();

      expect(shelf.sessionsUnavailable, isTrue);
      expect(shelf.sessions, isEmpty);
      expect(shelf.novels.single.id, novelId);
      expect(conversations.novels.single.id, novelId);
      expect(conversations.sessions.map((session) => session.id),
          unorderedEquals([healthy.id, repairable.id]));
      expect(conversations.novels.clear, throwsUnsupportedError);
      expect(conversations.sessions.clear, throwsUnsupportedError);
    });

    test('game resume uses current member IDs and novel metadata', () async {
      final novelId = await fixture.createNovel('Old title');
      final session = await fixture.createSession('Archive', novelId: novelId);
      final queries = ApiWorkspaceQueries(
        fixture.api,
        loadLastActivity: () async => LastActivity.game(
          sessionId: session.id,
          memberIds: const ['obsolete-member'],
          novelId: 'obsolete-novel',
          novelName: 'Old title',
        ),
      );
      await fixture.api.updateNovel(novelId, name: 'Current title');

      final snapshot = await queries.loadConversations();
      for (final input in [null, snapshot]) {
        final target = await queries.resolveLastActivity(snapshot: input);
        expect(target, isA<GameResumeTarget>());
        final game = target as GameResumeTarget;
        expect(game.sessionId, session.id);
        expect(game.memberIds, session.memberIds);
        expect(game.memberIds.clear, throwsUnsupportedError);
        expect(game.novelId, novelId);
        expect(game.novelName, 'Current title');
      }
    });

    test('deleted game resume clears the persisted activity', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final session = await fixture.createSession('Archive');
      await LastActivityStore.save(
          LastActivity.game(sessionId: session.id, memberIds: session.memberIds));
      expect(await LastActivityStore.load(), isNotNull);
      await fixture.api.deleteSession(session.id);

      expect(await fixture.queries.resolveLastActivity(), isNull);
      expect(await LastActivityStore.load(), isNull);
    });

    test('writing resume follows both titles and tolerates deleted targets',
        () async {
      final novelId = await fixture.createNovel('Old novel');
      final chapterId =
          await fixture.api.createChapter(novelId: novelId, title: 'Old chapter');
      final queries = ApiWorkspaceQueries(
        fixture.api,
        loadLastActivity: () async => LastActivity.writing(
            novelId: novelId, novelName: 'Old novel', chapterId: chapterId),
        clearLastActivity: () async => fail('writing activity was cleared'),
      );
      await fixture.api.updateNovel(novelId, name: 'New novel');
      await fixture.api.saveChapter(
          id: chapterId, expectedRevision: 0, title: 'New chapter');
      final snapshot = await queries.loadConversations();

      final target = await queries.resolveLastActivity(snapshot: snapshot);
      expect(target, isA<WritingResumeTarget>());
      final writing = target as WritingResumeTarget;
      expect(writing.novelId, novelId);
      expect(writing.novelName, 'New novel');
      expect(writing.chapterId, chapterId);
      expect(writing.chapterTitle, 'New chapter');

      await fixture.api.deleteChapter(chapterId);
      expect(await queries.resolveLastActivity(snapshot: snapshot), isNull);
      await fixture.api.deleteNovel(novelId);
      expect(await queries.resolveLastActivity(), isNull);
      expect(await queries.resolveLastActivity(snapshot: snapshot), isNull);
    });

    test('both subscribers see novel and session CRUD and author desk edits',
        () async {
      final cardId = await fixture.createCard();
      final stream = fixture.queries.changes;
      final events = <WorkspaceChange>[];
      final mirror = <WorkspaceChange>[];
      final subscription = stream.listen(events.add);
      final otherSubscription = stream.listen(mirror.add);
      addTearDown(subscription.cancel);
      addTearDown(otherSubscription.cancel);

      Future<T> commit<T>(Future<T> Function() write) async {
        events.clear();
        mirror.clear();
        final result = await write();
        await Future<void>.delayed(Duration.zero);
        expect(events, isNotEmpty);
        expect(events, everyElement(_both));
        expect(mirror, events);
        return result;
      }

      final novelId = await commit(() => fixture.createNovel('Original'));
      await commit(() => fixture.api.updateNovel(novelId, name: 'Renamed'));
      final session = await commit(() =>
          fixture.createSession('Archive', novelId: novelId, cardId: cardId));
      await commit(() => fixture.api.renameSession(session.id, 'New archive'));
      final result = await commit(() => AuthorDeskService(fixture.api, session.id)
          .apply(const AuthorEdit(kind: 'novel', field: 'name', value: 'Desk')));
      expect(result['ok'], isTrue);
      expect((await fixture.queries.loadShelf()).novels.single.name, 'Desk');
      await commit(() => fixture.api.deleteSession(session.id));
      await commit(() => fixture.api.deleteNovel(novelId));
    });

    test('worldbooks affect only the shelf and unrelated tables stay silent',
        () async {
      final events = <WorkspaceChange>[];
      final subscription = fixture.queries.changes.listen(events.add);
      addTearDown(subscription.cancel);

      await fixture.api.createManagedWorldbook(
        scope: const WorldbookManagementScope.global(),
        name: 'Lore',
      );
      await Future<void>.delayed(Duration.zero);
      expect(events, [_shelfOnly]);

      fixture.db.markTablesUpdated([fixture.db.writingDrafts]);
      await Future<void>.delayed(Duration.zero);
      expect(events, [_shelfOnly]);
    });

    test('each remaining projection table invalidates both lists', () async {
      final db = fixture.db;
      final events = <WorkspaceChange>[];
      final subscription = fixture.queries.changes.listen(events.add);
      addTearDown(subscription.cancel);

      for (final table in <TableInfo>[
        db.manuscriptChapters,
        db.writingWorkspaces,
        db.characterCards,
        db.cardRevisions,
        db.messages,
      ]) {
        events.clear();
        db.markTablesUpdated([table]);
        await Future<void>.delayed(Duration.zero);
        expect(events, [_both], reason: table.actualTableName);
      }
    });

    test('single transaction batches commit and rollback hides aborted writes',
        () async {
      final events = <WorkspaceChange>[];
      final subscription = fixture.queries.changes.listen(events.add);
      addTearDown(subscription.cancel);

      await fixture.db.transaction(() async {
        final id = await fixture.createNovel('Committed');
        await fixture.api.updateNovel(id, name: 'Committed v2');
        await Future<void>.delayed(Duration.zero);
        expect(events, isEmpty);
      });
      await Future<void>.delayed(Duration.zero);
      expect(events, [_both]);

      final observedAfterRollback = <List<String>>[];
      final observer = fixture.queries.changes.asyncMap((_) async {
        final shelf = await fixture.queries.loadShelf();
        return shelf.novels.map((n) => n.name).toList();
      }).listen(observedAfterRollback.add);
      addTearDown(observer.cancel);

      await expectLater(
        fixture.db.transaction(() async {
          await fixture.createNovel('Rolled back');
          await Future<void>.delayed(Duration.zero);
          expect(events, [_both]);
          throw StateError('abort');
        }),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      expect((await fixture.queries.loadShelf()).novels.map((n) => n.name),
          ['Committed v2']);
      for (final names in observedAfterRollback) {
        expect(names, ['Committed v2']);
      }
    });

    test('LastActivityStore.save notifies only conversations', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final events = <WorkspaceChange>[];
      final subscription = fixture.queries.changes.listen(events.add);
      addTearDown(subscription.cancel);

      await LastActivityStore.save(const LastActivity.writing(
          novelId: 'n1', novelName: 'Novel', chapterId: 'c1'));
      await Future<void>.delayed(Duration.zero);
      expect(events, [const WorkspaceChange(shelf: false, conversations: true)]);
    });

    test('a full JSON restore publishes the restored projection', () async {
      final id = await fixture.createNovel('Restored');
      final backup = await fixture.api.exportAll();
      await fixture.api.updateNovel(id, name: 'Replaced');
      final updates = StreamIterator(fixture.queries.changes.asyncMap(
          (change) async => (change, await fixture.queries.loadShelf())));
      addTearDown(updates.cancel);
      final notified = updates.moveNext();

      await fixture.api.importAll(backup);

      expect(await notified.timeout(const Duration(seconds: 5)), isTrue);
      final (change, shelf) = updates.current;
      expect(change, _both);
      expect(shelf.novels.single.name, 'Restored');
    });
  });

  testWidgets('conversations and shelf update together from another API client',
      (tester) async {
    await _withWidgetFixture(tester, (fixture) async {
      final (novelId, sessionId) = (await tester.runAsync(() async {
        final novelId = await fixture.createNovel('North Pier');
        final session = await fixture.createSession('Archive', novelId: novelId);
        return (novelId, session.id);
      }))!;
      final writer = ApiClient.forDatabase(fixture.db);

      await tester.pumpWidget(_liveViews(fixture));
      await _waitFor(tester, _shelfText('North Pier'));
      await _waitFor(tester, _sessionText(sessionId, 'North Pier'));

      await tester.runAsync(
          () => writer.updateNovel(novelId, name: 'South Pier'));
      await _waitFor(tester, _shelfText('South Pier'));
      await _waitFor(tester, _sessionText(sessionId, 'South Pier'));
      expect(_shelfText('North Pier'), findsNothing);

      final extraId = (await tester.runAsync(
          () => writer.createNovel(name: 'Extra book', data: {})))!;
      await _waitFor(tester, _shelfText('Extra book'));
      await tester.runAsync(() => writer.deleteNovel(extraId));
      await _waitFor(tester, _shelfText('Extra book'), absent: true);

      await tester.runAsync(
          () => writer.renameSession(sessionId, 'New archive'));
      await _waitFor(tester, _sessionText(sessionId, 'New archive'));
      await tester.runAsync(() => fixture.db.into(fixture.db.messages).insert(
            MessagesCompanion.insert(
              id: 'preview',
              sessionId: sessionId,
              role: 'user',
              content: const Value('Latest message'),
            ),
          ));
      await _waitFor(
          tester, _sessionText(sessionId, 'South Pier · Latest message'));
      await tester.runAsync(() => writer.deleteSession(sessionId));
      await _waitFor(tester, _sessionRow(sessionId), absent: true);
      await _waitFor(tester, _shelfText('暂无手稿'));
      expect(_shelfText('1 个存档'), findsNothing);
    });
  });

  testWidgets('full backup restore refreshes both mounted views', (tester) async {
    await _withWidgetFixture(tester, (fixture) async {
      final (sessionId, backup) = (await tester.runAsync(() async {
        final novelId = await fixture.createNovel('Saved novel');
        final session =
            await fixture.createSession('Saved session', novelId: novelId);
        final backup = await fixture.api.exportAll();
        await fixture.api.updateNovel(novelId, name: 'Live novel');
        await fixture.api.renameSession(session.id, 'Live session');
        return (session.id, backup);
      }))!;

      await tester.pumpWidget(_liveViews(fixture));
      await _waitFor(tester, _shelfText('Live novel'));
      await _waitFor(tester, _sessionText(sessionId, 'Live session'));

      await tester.runAsync(() => fixture.api.importAll(backup));
      await _waitFor(tester, _shelfText('Saved novel'));
      await _waitFor(tester, _sessionText(sessionId, 'Saved session'));
      expect(_shelfText('Live novel'), findsNothing);
      expect(_sessionText(sessionId, 'Live session'), findsNothing);
    });
  });

  testWidgets('MuseApp updates the writing resume banner from committed titles',
      (tester) async {
    await _withWidgetFixture(tester, (fixture) async {
      final (novelId, chapterId) = (await tester.runAsync(() async {
        final novelId = await fixture.createNovel('Manuscript');
        final chapterId = await fixture.api
            .createChapter(novelId: novelId, title: 'Old chapter');
        return (novelId, chapterId);
      }))!;
      await tester.pumpWidget(MuseApp(legacyHome: true,
        api: fixture.api,
        versionHistory: MessageVersionHistory(fixture.db),
        workspaceQueries: ApiWorkspaceQueries(
          fixture.api,
          loadLastActivity: () async =>
              LastActivity.writing(novelId: novelId, chapterId: chapterId),
        ),
      ));
      await _waitFor(tester, find.text('上次写到：《Manuscript · Old chapter》'));

      await tester.runAsync(() => fixture.api.saveChapter(
          id: chapterId, expectedRevision: 0, title: 'New chapter'));
      final latest = find.text('上次写到：《Manuscript · New chapter》');
      await _waitFor(tester, latest);
      await tester.runAsync(() => fixture.api.deleteChapter(chapterId));
      await _waitFor(tester, latest, absent: true);
    });
  });

  testWidgets('hidden shelf defers invalidations until activation',
      (tester) async {
    await _withWidgetFixture(tester, (fixture) async {
      var title = 'Initial shelf';
      final queries = _ControlledQueries()
        ..readShelf = () async => _shelfWith(title);
      addTearDown(queries.close);
      Widget shelf({required bool active}) => MaterialApp(
            home: Offstage(
              offstage: !active,
              child: BookshelfCandidatePage(
                api: fixture.api,
                queries: queries,
                navigation: fixture.navigation,
                active: active,
              ),
            ),
          );

      await tester.pumpWidget(shelf(active: false));
      await tester.pump();
      expect(queries.shelfReads, 1);
      title = 'Updated while hidden';
      queries.invalidate(_shelfOnly);
      queries.invalidate(_both);
      await tester.pump();
      expect(queries.shelfReads, 1);

      await tester.pumpWidget(shelf(active: true));
      await _waitFor(tester, find.text(title));
      expect(queries.shelfReads, 2);
    });
  });

  testWidgets('shelf coalesces a burst and discards its invalidated read',
      (tester) async {
    await _withWidgetFixture(tester, (fixture) async {
      final queries = _ControlledQueries()
        ..readShelf = () async => _shelfWith('Initial shelf');
      addTearDown(queries.close);
      await tester.pumpWidget(MaterialApp(
        home: BookshelfCandidatePage(
          api: fixture.api,
          queries: queries,
          navigation: fixture.navigation,
        ),
      ));
      await _waitFor(tester, find.text('Initial shelf'));

      final stale = Completer<ShelfSnapshot>();
      final trailing = Completer<ShelfSnapshot>();
      queries.readShelf = () => stale.future;
      queries.invalidate(_shelfOnly);
      await tester.pump();
      expect(queries.shelfReads, 2);
      queries.readShelf = () => trailing.future;
      for (var i = 0; i < 4; i++) {
        queries.invalidate(_shelfOnly);
      }
      await tester.pump();
      expect(queries.shelfReads, 2);

      stale.complete(_shelfWith('Obsolete shelf'));
      await tester.pump();
      await tester.pump();
      expect(queries.shelfReads, 3);
      expect(find.text('Obsolete shelf'), findsNothing);
      expect(find.text('Initial shelf'), findsWidgets);
      trailing.complete(_shelfWith('Current shelf'));
      await _waitFor(tester, find.text('Current shelf'));
      expect(queries.shelfReads, 3);
    });
  });

  testWidgets('an earlier conversation read cannot overwrite a new source',
      (tester) async {
    await _withWidgetFixture(tester, (fixture) async {
      final slow = Completer<ConversationListSnapshot>();
      final oldQueries = _ControlledQueries()
        ..readConversations = () => slow.future;
      final queries = _ControlledQueries()
        ..readConversations = () async => _conversationsWith('New source');
      addTearDown(oldQueries.close);
      addTearDown(queries.close);
      Widget tabs(WorkspaceQueries source) => MaterialApp(
            home: WorkspaceTabs(
              api: fixture.api,
              queries: source,
              navigation: fixture.navigation,
              showResume: false,
            ),
          );

      await tester.pumpWidget(tabs(oldQueries));
      expect(oldQueries.conversationReads, 1);
      await tester.pumpWidget(tabs(queries));
      await _waitFor(tester, find.text('New source'));
      queries.readConversations =
          () async => _conversationsWith('Change-triggered result');
      queries.invalidate(_shelfOnly);
      await tester.pump();
      expect(queries.conversationReads, 1);
      queries.invalidate(_both);
      await _waitFor(tester, find.text('Change-triggered result'));

      slow.complete(_conversationsWith('Obsolete conversation'));
      oldQueries.invalidate(_both);
      await tester.pump();
      await tester.pump();
      expect(find.text('Obsolete conversation'), findsNothing);
      expect(find.text('Change-triggered result'), findsOneWidget);
      expect(oldQueries.conversationReads, 1);
      expect(queries.conversationReads, 2);
    });
  });

  testWidgets('reactivating dirty conversations starts one read', (tester) async {
    await _withWidgetFixture(tester, (fixture) async {
      final queries = _ControlledQueries();
      addTearDown(queries.close);
      await tester.pumpWidget(MaterialApp(
        home: WorkspaceTabs(
          api: fixture.api,
          queries: queries,
          navigation: fixture.navigation,
          showResume: false,
        ),
      ));
      await _waitFor(tester, find.text('Session'));

      await tester.tap(find.widgetWithText(NavigationDestination, '作品'));
      await tester.pump();
      queries.readConversations = () async => _conversationsWith('New session');
      queries.invalidate(_both);
      queries.invalidate(_both);
      await tester.pump();
      expect(queries.conversationReads, 1);

      await tester.tap(find.widgetWithText(NavigationDestination, '对话'));
      await _waitFor(tester, find.text('New session'));
      expect(queries.conversationReads, 2);
    });
  });

  testWidgets(
      'reactivating failed dirty shelf and conversations recovers without build setState error',
      (tester) async {
    await _withWidgetFixture(tester, (fixture) async {
      final queries = _ControlledQueries();
      queries.readShelf = () async => throw StateError('shelf down');
      queries.readConversations = () async => throw StateError('chat down');
      addTearDown(queries.close);

      Widget shelf({required bool active}) => MaterialApp(
            home: Offstage(
              offstage: !active,
              child: BookshelfCandidatePage(
                api: fixture.api,
                queries: queries,
                navigation: fixture.navigation,
                active: active,
              ),
            ),
          );

      await tester.pumpWidget(shelf(active: true));
      await _waitFor(tester, find.text('重新读取'));
      await tester.pumpWidget(shelf(active: false));
      queries.readShelf = () async => _shelfWith('Recovered shelf');
      queries.invalidate(_shelfOnly);
      await tester.pump();
      await tester.pumpWidget(shelf(active: true));
      await _waitFor(tester, find.text('Recovered shelf'));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(MaterialApp(
        home: WorkspaceTabs(
          api: fixture.api,
          queries: queries,
          navigation: fixture.navigation,
          showResume: false,
        ),
      ));
      await _waitFor(tester, find.text('对话读取失败，重试'));
      await tester.tap(find.widgetWithText(NavigationDestination, '作品'));
      await tester.pump();
      queries.readConversations =
          () async => _conversationsWith('Recovered session');
      queries.invalidate(_both);
      await tester.pump();
      await tester.tap(find.widgetWithText(NavigationDestination, '对话'));
      await _waitFor(tester, find.text('Recovered session'));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets(
      'saving writing LastActivity while on Bookshelf tab refreshes Conversations banner on return',
      (tester) async {
    await _withWidgetFixture(tester, (fixture) async {
      FlutterSecureStorage.setMockInitialValues({});
      final (novelId, chapterId) = (await tester.runAsync(() async {
        final novelId = await fixture.createNovel('Harbor');
        final chapterId = await fixture.api
            .createChapter(novelId: novelId, title: 'Chapter One');
        return (novelId, chapterId);
      }))!;

      await tester.pumpWidget(MuseApp(legacyHome: true,
        api: fixture.api,
        workspaceQueries: fixture.queries,
        versionHistory: MessageVersionHistory(fixture.db),
      ));
      await _waitFor(tester, find.text('对话'));
      await tester.tap(find.widgetWithText(NavigationDestination, '作品'));
      await tester.pump();
      await tester.runAsync(() => LastActivityStore.save(
          LastActivity.writing(novelId: novelId, chapterId: chapterId)));
      await tester.pump();
      await tester.tap(find.widgetWithText(NavigationDestination, '对话'));
      await _waitFor(tester, find.text('上次写到：《Harbor · Chapter One》'));
    });
  });

  for (final explicit in [false, true]) {
    testWidgets('drawer resolves renamed and deleted works (route ID: $explicit)',
        (tester) async {
      await _withWidgetFixture(tester, (fixture) async {
        final selectedId = (await tester.runAsync(() async {
          await fixture.createNovel('Other work');
          return fixture.createNovel('Selected work');
        }))!;
        final controller = GlobalWorkspaceController()..selectNovel(selectedId);
        addTearDown(controller.dispose);
        await tester.pumpWidget(MaterialApp(
          home: GlobalWorkspaceScope(
            api: fixture.api,
            queries: fixture.queries,
            controller: controller,
            child: Align(
              alignment: Alignment.centerLeft,
              child: GlobalWorkspaceDrawer(
                api: fixture.api,
                activeNovelId: explicit ? selectedId : null,
                activeNovelName: explicit ? 'Stale route name' : null,
              ),
            ),
          ),
        ));
        await _waitFor(tester, find.text('Selected work'));

        await tester.runAsync(
            () => fixture.api.updateNovel(selectedId, name: 'Renamed work'));
        await _waitFor(tester, find.text('Renamed work'));
        expect(controller.activeNovelId, selectedId);

        await tester.runAsync(() => fixture.api.deleteNovel(selectedId));
        await _waitFor(tester, find.text('尚未选择作品'));
        expect(find.text('Renamed work'), findsNothing);
        expect(find.text('Stale route name'), findsNothing);
        expect(find.text('Other work'), findsNothing);
        expect(controller.activeNovelId, selectedId);
        if (!explicit) {
          controller.clearActiveNovel();
          await tester.pump();
          expect(controller.activeNovelId, isNull);
          expect(find.text('Other work'), findsOneWidget);
        }
      });
    });
  }
}

class _WorkspaceFixture {
  final AppDatabase db;
  final ApiClient api;
  final WorkspaceQueries queries;
  final LibraryNavigation navigation;

  _WorkspaceFixture(this.db, this.api)
      : queries = ApiWorkspaceQueries(api),
        navigation = LibraryNavigation(
            api: api, versionHistory: MessageVersionHistory(db));

  static Future<_WorkspaceFixture> open() async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.customSelect('SELECT 1').get();
    return _WorkspaceFixture(db, ApiClient.forDatabase(db));
  }

  Future<String> createNovel(String name) =>
      api.createNovel(name: name, data: {});

  Future<String> createCard() async =>
      (await api.createCard({'name': 'Keeper'}))['id'] as String;

  Future<Conversation> createSession(String name,
          {String? novelId, String? cardId}) async =>
      api.createSession(
        mode: 'single',
        novelId: novelId,
        name: name,
        memberIds: [cardId ?? await createCard()],
      );
}

Future<void> _withWidgetFixture(
  WidgetTester tester,
  Future<void> Function(_WorkspaceFixture) run,
) async {
  final fixture = (await tester.runAsync(_WorkspaceFixture.open))!;
  try {
    await run(fixture);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(fixture.db.close);
  }
}

const _liveShelfKey = Key('live-shelf');

Widget _liveViews(_WorkspaceFixture fixture) => MaterialApp(
      home: Row(
        children: [
          Expanded(
            child: WorkspaceTabs(
              api: fixture.api,
              queries: fixture.queries,
              navigation: fixture.navigation,
              showResume: false,
            ),
          ),
          Expanded(
            child: BookshelfCandidatePage(
              key: _liveShelfKey,
              api: fixture.api,
              queries: fixture.queries,
              navigation: fixture.navigation,
            ),
          ),
        ],
      ),
    );

Finder _shelfText(String text) =>
    find.descendant(of: find.byKey(_liveShelfKey), matching: find.text(text));

Finder _sessionRow(String id) => find.byKey(ValueKey('workspace-session-$id'));

Finder _sessionText(String id, String text) =>
    find.descendant(of: _sessionRow(id), matching: find.text(text));

Future<void> _waitFor(WidgetTester tester, Finder finder,
    {bool absent = false}) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (finder.evaluate().isEmpty == absent) return;
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)));
  }
  fail('Timed out waiting for $finder to be ${absent ? 'absent' : 'visible'}');
}

class _ControlledQueries implements WorkspaceQueries {
  final _controller = StreamController<WorkspaceChange>.broadcast();
  Future<ShelfSnapshot> Function() readShelf = () async => _shelfWith(null);
  Future<ConversationListSnapshot> Function() readConversations =
      () async => _conversationsWith('Session');
  int shelfReads = 0;
  int conversationReads = 0;

  void invalidate(WorkspaceChange change) => _controller.add(change);
  Future<void> close() async {
    await _controller.close();
  }

  @override
  Stream<WorkspaceChange> get changes => _controller.stream;

  @override
  Future<ShelfSnapshot> loadShelf() {
    shelfReads++;
    return readShelf();
  }

  @override
  Future<ConversationListSnapshot> loadConversations() {
    conversationReads++;
    return readConversations();
  }

  @override
  Future<ResumeTarget?> resolveLastActivity({
    ConversationListSnapshot? snapshot,
  }) async =>
      null;
}

ShelfSnapshot _shelfWith(String? title) => ShelfSnapshot(
      novels: [
        if (title != null)
          NovelSummary(
            id: 'book',
            name: title,
            description: '',
            cover: null,
            mode: 'single',
            speakerStrategy: 'manual',
            conversationCount: 0,
            cardCount: 0,
            worldbookCount: 0,
            recentChapter: null,
            updatedAt: DateTime.utc(2026),
          ),
      ],
      sessions: const [],
      sessionsUnavailable: false,
    );

ConversationListSnapshot _conversationsWith(String name) =>
    ConversationListSnapshot(
      novels: const [],
      sessions: [
        GameSessionSummary(
          id: 'session',
          name: name,
          mode: 'single',
          memberIds: const [],
          memberNames: const [],
          lastMessage: null,
          lastTime: null,
          lastCharacterId: null,
          sourceNovelId: null,
          sourceNovelName: null,
          createdAt: DateTime.utc(2026),
          sequence: 1,
        ),
      ],
    );
