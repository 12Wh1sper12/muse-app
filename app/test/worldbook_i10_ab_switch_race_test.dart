import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/worldbook_entry_editor.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/library/bookshelf_candidate_page.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/library/novel_detail_page.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/worldbooks/worldbook_detail_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_entry_editor_page.dart';

class I10Access extends EntryEditingAccess {
  I10Access(super.api);
  final commits = <WorldbookEntryAttempt>[];
  final receipts = <WorldbookEntryReceipt>[];
  final inspects = <String>[];
  // Hold the next inspect issued for this book (a formal page load).
  String? heldReadBook;
  Completer<void>? readGate;
  // Hold the first commit of a book until the gate is completed.
  final Map<String, Completer<void>> commitGates = {};
  final Set<String> failCommitBooks = {};
  final Set<String> uncertainCommitBooks = {};

  @override
  Future<WorldbookEntryDocument> inspect(
      WorldbookManagementScope scope, String id) async {
    inspects.add(id);
    if (id == heldReadBook && readGate != null) {
      final gate = readGate!;
      heldReadBook = null;
      readGate = null;
      await gate.future;
    }
    return super.inspect(scope, id);
  }

  @override
  Future<WorldbookEntryReceipt> commit(WorldbookEntryAttempt attempt) async {
    final book = attempt.base.bookId;
    commits.add(attempt);
    final gate = commitGates.remove(book);
    if (gate != null) await gate.future;
    if (failCommitBooks.remove(book)) throw StateError('synthetic late error');
    final receipt = await super.commit(attempt);
    final result = uncertainCommitBooks.remove(book)
        ? const WorldbookEntryReceipt(WorldbookEntryStatus.uncertain)
        : receipt;
    receipts.add(result);
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late String novelA, novelB, bookA, bookB;
  late I10Access access;
  late EntryBookController heldA, heldB;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
    access = I10Access(api);
    novelA = await api.createNovel(name: '同名作品 A', data: {});
    novelB = await api.createNovel(name: '同名作品 B', data: {});
    bookA = await api.createManagedWorldbook(
        scope: WorldbookManagementScope.novel(novelA), name: '同名私有书');
    bookB = await api.createManagedWorldbook(
        scope: WorldbookManagementScope.novel(novelB), name: '同名私有书');
    const rawA =
        '[{"comment":"A 原标题","content":"A 正文","constant":true,"enabled":true}]';
    const rawB =
        '[{"comment":"B 原标题","content":"B 正文","constant":true,"enabled":true}]';
    await (db.update(db.worldbooks)..where((w) => w.id.equals(bookA)))
        .write(const WorldbooksCompanion(entries: Value(rawA)));
    await (db.update(db.worldbooks)..where((w) => w.id.equals(bookB)))
        .write(const WorldbooksCompanion(entries: Value(rawB)));
    heldA = EntryBookController.acquire(
        api, WorldbookManagementScope.novel(novelA), bookA,
        access: access);
    heldB = EntryBookController.acquire(
        api, WorldbookManagementScope.novel(novelB), bookB,
        access: access);
  });

  tearDown(() async {
    heldA.release();
    heldB.release();
    await db.close();
  });

  // Bounded frame settling: a few unconditional frames, then stop as soon as
  // no frame is scheduled. No wall-clock waits; settling stays bounded.
  Future<void> settleFrames(WidgetTester t, {int maxFrames = 40}) async {
    for (var i = 0; i < maxFrames; i++) {
      await t.pump(const Duration(milliseconds: 16));
      if (i >= 2 && !t.binding.hasScheduledFrame) break;
    }
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    if (finder.evaluate().isEmpty &&
        find.byType(Viewport).evaluate().isNotEmpty) {
      await t.scrollUntilVisible(finder, 450,
          scrollable: find.byType(Scrollable).last);
    }
    await t.ensureVisible(finder.last);
    await t.tap(finder.last);
    await settleFrames(t);
  }

  Finder field(String name) => find.descendant(
      of: find.byKey(Key('entry-field-$name')),
      matching: find.byType(TextField));

  Future<void> mountShelf(WidgetTester t) async {
    await t.pumpWidget(MaterialApp(
        theme: museTheme(),
        home: BookshelfCandidatePage(
            api: api,
            navigation: LibraryNavigation(
                api: api, versionHistory: MessageVersionHistory(db)))));
    await settleFrames(t);
  }

  // System back: honors every PopScope on the popped route.
  Future<void> realBack(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await settleFrames(t);
  }

  Future<void> openNovelEditor(
      WidgetTester t, String novelId, String bookId) async {
    await tap(t, find.byKey(Key('candidate-book-$novelId')));
    expect(find.byType(NovelDetailPage), findsOneWidget);
    await tap(t, find.byKey(const Key('manage-novel-worldbooks')));
    await tap(t, find.byKey(Key('worldbook-$bookId')));
    await tap(t, find.byKey(const Key('entry-row-0')));
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
  }

  // A clean editor pops through its own guard; then three real backs return
  // to the shelf: detail -> management -> novel detail -> shelf.
  Future<void> backToShelf(WidgetTester t) async {
    await t.tap(find.byType(BackButton));
    await settleFrames(t);
    await realBack(t);
    await realBack(t);
    await realBack(t);
    expect(find.byType(BookshelfCandidatePage), findsOneWidget);
  }

  testWidgets(
      'I10 late A read from the formal detail load cannot leak into B, and A rereads its own data',
      (t) async {
    // Hold the read that A's own detail page issues, before it is opened.
    final readGate = Completer<void>();
    access.heldReadBook = bookA;
    access.readGate = readGate;
    await mountShelf(t);
    await tap(t, find.byKey(Key('candidate-book-$novelA')));
    await tap(t, find.byKey(const Key('manage-novel-worldbooks')));
    await tap(t, find.byKey(Key('worldbook-$bookA')));
    expect(find.byType(WorldbookDetailPage), findsOneWidget);
    expect(find.byKey(const Key('entry-row-0')), findsNothing);
    // Real backs leave A while its read is still pending.
    await realBack(t);
    await realBack(t);
    await realBack(t);
    // B is entered through the real shelf navigation and completes a save
    // while A's read receipt is still outstanding: completion order B then A.
    await openNovelEditor(t, novelB, bookB);
    await settleFrames(t);
    expect(find.text('B 原标题'), findsOneWidget);
    await t.enterText(field('comment'), 'B 已保存值');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    expect(heldB.state, EntryEditorState.clean);
    // A's late read lands on top of B's finished save.
    readGate.complete();
    await settleFrames(t);
    expect(heldA.document!.value(0, 'comment'), 'A 原标题');
    expect(find.text('A 原标题'), findsNothing);
    expect(find.text('B 已保存值'), findsOneWidget);
    expect(heldB.state, EntryEditorState.clean);
    expect(heldB.document!.value(0, 'comment'), 'B 已保存值');
    final dbA = await api.inspectManagedWorldbookEntries(
        scope: WorldbookManagementScope.novel(novelA), bookId: bookA);
    final dbB = await api.inspectManagedWorldbookEntries(
        scope: WorldbookManagementScope.novel(novelB), bookId: bookB);
    expect(dbA.value(0, 'comment'), 'A 原标题');
    expect(dbB.value(0, 'comment'), 'B 已保存值');
    // Switch back to A through the real navigation and reread: only A's
    // actual result is visible, and B stays isolated.
    await t.tap(find.byType(BackButton));
    await settleFrames(t);
    await realBack(t);
    await realBack(t);
    await realBack(t);
    await openNovelEditor(t, novelA, bookA);
    await settleFrames(t);
    expect(find.text('A 原标题'), findsOneWidget);
    expect(find.text('B 已保存值'), findsNothing);
    expect(heldA.document!.value(0, 'comment'), 'A 原标题');
  });

  testWidgets(
      'I10 a stale A read is dropped by epoch once a newer formal reload landed',
      (t) async {
    final staleGate = Completer<void>();
    access.heldReadBook = bookA;
    access.readGate = staleGate;
    await mountShelf(t);
    await tap(t, find.byKey(Key('candidate-book-$novelA')));
    await tap(t, find.byKey(const Key('manage-novel-worldbooks')));
    await tap(t, find.byKey(Key('worldbook-$bookA')));
    expect(find.byKey(const Key('entry-row-0')), findsNothing);
    await realBack(t);
    await realBack(t);
    await realBack(t);
    // The database changes while A's first read is suspended.
    await (db.update(db.worldbooks)..where((w) => w.id.equals(bookA))).write(
        const WorldbooksCompanion(
            entries: Value(
                '[{"comment":"A 外部新值","content":"A 正文","constant":true,"enabled":true}]')));
    // Returning re-issues the formal detail load with a newer epoch; that
    // read is not held and renders the current database value.
    await tap(t, find.byKey(Key('candidate-book-$novelA')));
    await tap(t, find.byKey(const Key('manage-novel-worldbooks')));
    await tap(t, find.byKey(Key('worldbook-$bookA')));
    await settleFrames(t);
    expect(find.text('A 外部新值'), findsOneWidget);
    // Only now does the stale read land: its epoch is outdated, so the
    // controller drops it and the page keeps the newer result.
    staleGate.complete();
    await settleFrames(t);
    expect(heldA.document!.value(0, 'comment'), 'A 外部新值');
    expect(find.text('A 外部新值'), findsOneWidget);
    expect(find.text('A 原标题'), findsNothing);
  });

  testWidgets(
      'I10 A commit success lands during the leave wait, then B saves independently',
      (t) async {
    await mountShelf(t);
    await openNovelEditor(t, novelA, bookA);
    await settleFrames(t);
    final gate = Completer<void>();
    access.commitGates[bookA] = gate;
    await t.enterText(field('comment'), 'A 成功回执');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    expect(access.commits, hasLength(1));
    expect(heldA.state, EntryEditorState.saving);
    // Real Back while A's commit is pending: the leave flow waits on the
    // receipt; the page stays frozen, no discard dialog, nothing written yet.
    await t.tap(find.byType(BackButton));
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    expect(find.text('保留草稿还是离开？'), findsNothing);
    expect(find.text('正在安全离开，编辑已暂停…'), findsOneWidget);
    final before = await api.inspectManagedWorldbookEntries(
        scope: WorldbookManagementScope.novel(novelA), bookId: bookA);
    expect(before.value(0, 'comment'), 'A 原标题');
    // A's success receipt lands late (after the Back attempt) and the safe
    // leave completes on its own: a true success receipt, not an uncertain.
    gate.complete();
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    expect(find.byType(WorldbookDetailPage), findsOneWidget);
    expect(find.text('保留草稿还是离开？'), findsNothing);
    expect(access.receipts.single.status, WorldbookEntryStatus.saved);
    expect(heldA.state, EntryEditorState.clean);
    final landed = await api.inspectManagedWorldbookEntries(
        scope: WorldbookManagementScope.novel(novelA), bookId: bookA);
    expect(landed.value(0, 'comment'), 'A 成功回执');
    // A's legal commit is real data in A's database, never written into B.
    await backToShelf(t);
    await openNovelEditor(t, novelB, bookB);
    await settleFrames(t);
    expect(find.text('B 原标题'), findsOneWidget);
    expect(find.text('A 成功回执'), findsNothing);
    await t.enterText(field('comment'), 'B 独立保存');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    expect(access.commits, hasLength(2));
    expect(heldB.state, EntryEditorState.clean);
    expect(heldB.document!.value(0, 'comment'), 'B 独立保存');
    expect(find.text('A 成功回执'), findsNothing);
    final dbA = await api.inspectManagedWorldbookEntries(
        scope: WorldbookManagementScope.novel(novelA), bookId: bookA);
    final dbB = await api.inspectManagedWorldbookEntries(
        scope: WorldbookManagementScope.novel(novelB), bookId: bookB);
    expect(dbA.value(0, 'comment'), 'A 成功回执');
    expect(dbB.value(0, 'comment'), 'B 独立保存');
    // Return to A once more: rereading shows A's own landed commit only.
    await t.tap(find.byType(BackButton));
    await settleFrames(t);
    await realBack(t);
    await realBack(t);
    await realBack(t);
    await openNovelEditor(t, novelA, bookA);
    await settleFrames(t);
    expect(find.text('A 成功回执'), findsOneWidget);
    expect(find.text('B 独立保存'), findsNothing);
  });

  testWidgets(
      'I10 A landed success does not mask or complete an uncertain B save',
      (t) async {
    await mountShelf(t);
    await openNovelEditor(t, novelA, bookA);
    await settleFrames(t);
    final gate = Completer<void>();
    access.commitGates[bookA] = gate;
    await t.enterText(field('comment'), 'A 成功回执');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    await t.tap(find.byType(BackButton));
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    gate.complete();
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    expect(access.receipts.single.status, WorldbookEntryStatus.saved);
    expect(heldA.state, EntryEditorState.clean);
    await backToShelf(t);
    // B's save is written but its receipt is replaced by an unknown result.
    access.uncertainCommitBooks.add(bookB);
    await openNovelEditor(t, novelB, bookB);
    await settleFrames(t);
    await t.enterText(field('comment'), 'B 待核实值');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    expect(access.commits, hasLength(2));
    expect(access.receipts.last.status, WorldbookEntryStatus.uncertain);
    expect(heldB.state, EntryEditorState.uncertain);
    expect(find.text('B 待核实值'), findsOneWidget);
    // A's earlier success neither rewrote B nor reported success for B.
    expect(find.text('A 成功回执'), findsNothing);
    expect(heldA.state, EntryEditorState.clean);
    final dbA = await api.inspectManagedWorldbookEntries(
        scope: WorldbookManagementScope.novel(novelA), bookId: bookA);
    final dbB = await api.inspectManagedWorldbookEntries(
        scope: WorldbookManagementScope.novel(novelB), bookId: bookB);
    expect(dbA.value(0, 'comment'), 'A 成功回执');
    expect(dbB.value(0, 'comment'), 'B 待核实值');
  });

  testWidgets(
      'I10 A commit error lands during the leave wait, then explicit discard and B succeeds',
      (t) async {
    await mountShelf(t);
    await openNovelEditor(t, novelA, bookA);
    await settleFrames(t);
    access.failCommitBooks.add(bookA);
    final gate = Completer<void>();
    access.commitGates[bookA] = gate;
    await t.enterText(field('comment'), 'A 错误回执');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    await t.tap(find.byType(BackButton));
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    expect(find.text('保留草稿还是离开？'), findsNothing);
    // The late error receipt surfaces the retain/discard dialog of the
    // already-running leave flow.
    gate.complete();
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    expect(find.text('保留草稿还是离开？'), findsOneWidget);
    expect(find.byKey(const Key('entry-discard-leave')), findsOneWidget);
    await t.tap(find.byKey(const Key('entry-discard-leave')));
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    expect(heldA.state, EntryEditorState.uncertain);
    final dbA = await api.inspectManagedWorldbookEntries(
        scope: WorldbookManagementScope.novel(novelA), bookId: bookA);
    expect(dbA.value(0, 'comment'), 'A 原标题');
    // B then saves successfully; A's failure stays A's.
    await backToShelf(t);
    await openNovelEditor(t, novelB, bookB);
    await settleFrames(t);
    await t.enterText(field('comment'), 'B 成功回执');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    expect(heldB.state, EntryEditorState.clean);
    expect(heldB.document!.value(0, 'comment'), 'B 成功回执');
    expect(find.text('A 错误回执'), findsNothing);
    expect(heldA.state, EntryEditorState.uncertain);
    final dbB = await api.inspectManagedWorldbookEntries(
        scope: WorldbookManagementScope.novel(novelB), bookId: bookB);
    expect(dbB.value(0, 'comment'), 'B 成功回执');
  });

  testWidgets(
      'I10 pending unfinished save Back is intercepted until explicit discard',
      (t) async {
    await mountShelf(t);
    await openNovelEditor(t, novelA, bookA);
    await settleFrames(t);
    access.failCommitBooks.add(bookA);
    final gate = Completer<void>();
    access.commitGates[bookA] = gate;
    await t.enterText(field('comment'), 'A 未完成草稿');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    await t.tap(find.byType(BackButton));
    await t.pump();
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    gate.complete();
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    expect(find.byKey(const Key('entry-discard-leave')), findsOneWidget);
    await t.tap(find.byKey(const Key('entry-discard-leave')));
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
  });

  testWidgets(
      'I10 legal navigation also covers B commit before a later A commit',
      (t) async {
    // A clean editor can leave through its real PopScope route. B then owns
    // the first pending commit; only after B's receipt lands may navigation
    // return to A and start the second commit. This is the legal reverse
    // completion order; a dual pending gate across routes is unreachable
    // because the pending editor intercepts Back.
    await mountShelf(t);
    await openNovelEditor(t, novelA, bookA);
    await settleFrames(t);
    await backToShelf(t);

    await openNovelEditor(t, novelB, bookB);
    await settleFrames(t);
    final bGate = Completer<void>();
    access.commitGates[bookB] = bGate;
    await t.enterText(field('comment'), 'B 先完成');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    expect(heldB.state, EntryEditorState.saving);
    expect(access.commits.where((c) => c.base.bookId == bookB), hasLength(1));
    bGate.complete();
    await settleFrames(t);
    expect(heldB.state, EntryEditorState.clean);
    await t.tap(find.byType(BackButton));
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);

    await backToShelf(t);
    await openNovelEditor(t, novelA, bookA);
    await settleFrames(t);
    final aGate = Completer<void>();
    access.commitGates[bookA] = aGate;
    await t.enterText(field('comment'), 'A 后完成');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    expect(heldA.state, EntryEditorState.saving);
    expect(access.commits.where((c) => c.base.bookId == bookA), hasLength(1));
    aGate.complete();
    await settleFrames(t);
    expect(heldA.state, EntryEditorState.clean);
    await t.tap(find.byType(BackButton));
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);

    final dbA = await api.inspectManagedWorldbookEntries(
        scope: WorldbookManagementScope.novel(novelA), bookId: bookA);
    final dbB = await api.inspectManagedWorldbookEntries(
        scope: WorldbookManagementScope.novel(novelB), bookId: bookB);
    expect(dbA.value(0, 'comment'), 'A 后完成');
    expect(dbB.value(0, 'comment'), 'B 先完成');
  });

  testWidgets(
      'I10 composing unfinished Back is intercepted and preserves draft',
      (t) async {
    await mountShelf(t);
    await openNovelEditor(t, novelA, bookA);
    await settleFrames(t);
    final editable = t.state<EditableTextState>(find.descendant(
        of: field('comment'), matching: find.byType(EditableText)));
    editable.updateEditingValue(const TextEditingValue(
        text: '正在输入',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 0, end: 4)));
    await t.pump();
    await t.tap(find.byType(BackButton));
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    expect(find.byKey(const Key('entry-discard-leave')), findsOneWidget);
    await t.tap(find.text('取消'));
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    expect(find.text('正在输入'), findsOneWidget);
  });
}
