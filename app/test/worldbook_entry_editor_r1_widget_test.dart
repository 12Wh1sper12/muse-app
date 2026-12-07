import 'dart:async';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/worldbook_entry_editor.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/worldbooks/worldbook_entry_editor_page.dart';
import 'worldbook_entry_editor_r1_test.dart' show R1Access;

class _PopObserver extends NavigatorObserver {
  int pops = 0;
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pops++;
    super.didPop(route, previousRoute);
  }
}

void main() {
  late AppDatabase db;
  late ApiClient api;
  late R1Access access;
  late _PopObserver observer;
  final books = <EntryBookController>[];
  const scope = WorldbookManagementScope.global();
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
    access = R1Access(api);
    observer = _PopObserver();
  });
  tearDown(() async {
    for (final b in books) {
      b.dispose();
    }
    books.clear();
    await db.close();
  });
  Finder field(String key) => find.descendant(
      of: find.byKey(Key('entry-field-$key')),
      matching: find.byType(TextField));
  Future<void> settle(WidgetTester t) async {
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    if (books.isNotEmpty && books.last.busy || access.gates.isNotEmpty) {
      await t.pump(const Duration(milliseconds: 300));
    } else {
      await t.pumpAndSettle();
    }
  }

  EntryEditorController editor(WidgetTester t) {
    final list = t.widget<ListView>(find.byWidgetPredicate(
        (w) => w is ListView && w.key is ValueKey<EntryEditorController>));
    return (list.key! as ValueKey<EntryEditorController>).value;
  }

  Future<void> mount(WidgetTester t, String raw,
      {int? index = 0,
      String loadMode = 'auto',
      Future<void> Function(EntryEditorController)? barrier}) async {
    final id = await api.createManagedWorldbook(scope: scope, name: '合成书');
    await (db.update(db.worldbooks)..where((w) => w.id.equals(id))).write(
        WorldbooksCompanion(entries: Value(raw), loadMode: Value(loadMode)));
    final b = EntryBookController(scope: scope, bookId: id, access: access);
    books.add(b);
    await b.load();
    await t.pumpWidget(MaterialApp(
        theme: museTheme(),
        navigatorObservers: [observer],
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => Navigator.push<void>(
                        context,
                        MaterialPageRoute(
                            builder: (_) => WorldbookEntryEditorPage(
                                book: b,
                                index: index,
                                owner: '合成资料库',
                                beforeFinalPop: barrier))),
                    child: const Text('打开编辑'))))));
    await t.tap(find.text('打开编辑'));
    await t.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester t, Finder f) async {
    if (f.evaluate().isEmpty) {
      final scroll = t.state<ScrollableState>(find
          .descendant(
              of: find.byType(ListView).last, matching: find.byType(Scrollable))
          .first);
      scroll.position.jumpTo(0);
      await t.pump();
    }
    if (f.evaluate().isEmpty) {
      await t.scrollUntilVisible(f, 400,
          scrollable: find
              .descendant(
                  of: find.byType(ListView).last,
                  matching: find.byType(Scrollable))
              .first);
    }
    await t.ensureVisible(f);
    if (books.last.busy || access.gates.isNotEmpty) {
      await t.pump(const Duration(milliseconds: 300));
      await t.pump();
    } else {
      await t.pumpAndSettle();
    }
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await reveal(t, f);
    await t.tap(f);
    if (books.last.busy || access.gates.isNotEmpty) {
      await t.pump(const Duration(milliseconds: 300));
      await t.pump();
    } else {
      await settle(t);
    }
  }

  Future<WorldbookEntryDocument> read(EntryEditorController e) =>
      api.inspectManagedWorldbookEntries(scope: scope, bookId: e.book.bookId);

  testWidgets(
      'B1-T2 same route and State show recent10 immediately after first autosave',
      (t) async {
    await mount(t, '[]', index: null);
    final state = t.state(find.byType(WorldbookEntryEditorPage));
    final e = editor(t);
    await t.enterText(field('name'), '新条目');
    await tap(t, find.byKey(const Key('entry-keyword')));
    await t.pump(const Duration(milliseconds: 600));
    await settle(t);
    expect(
        identical(t.state(find.byType(WorldbookEntryEditorPage)), state), true);
    expect(identical(editor(t), e), true);
    expect(e.isNew, false);
    await tap(t, find.byKey(const Key('entry-advanced')));
    await reveal(t, field('scan_depth'));
    expect(t.widget<TextField>(field('scan_depth')).controller!.text, '10');
    final recent =
        t.widget<ListTile>(find.widgetWithText(ListTile, '最近 N 条可用聊天消息'));
    final all = t.widget<ListTile>(find.widgetWithText(ListTile, '全部可用扫描文本'));
    expect((recent.leading! as Icon).icon, Icons.radio_button_checked);
    expect((all.leading! as Icon).icon, Icons.radio_button_unchecked);
    expect(e.value('scan_depth'), 10);
    expect(e.acknowledged['scan_depth'], 10);
    expect((await read(e)).value(0, 'scan_depth'), 10);
    expect(access.receipts.single.succeeded, true);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
      'B1-T3 same page preserves scan5 while first create receipt confirms10',
      (t) async {
    await mount(t, '[]', index: null);
    final e = editor(t);
    final a = Completer<void>();
    await t.enterText(field('name'), '新条目');
    await reveal(t, find.byKey(const Key('entry-keyword')));
    access.gates.add(a);
    await t.tap(find.byKey(const Key('entry-keyword')));
    await t.pump();
    expect(e.value('constant'), false);
    final flight = e.flush();
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump();
    expect(access.attempts.length, 1);
    await tap(t, find.byKey(const Key('entry-advanced')));
    await reveal(t, field('scan_depth'));
    await t.enterText(field('scan_depth'), '5');
    a.complete();
    await t.runAsync(() => flight);
    await settle(t);
    expect(e.acknowledged['scan_depth'], 10);
    expect(e.value('scan_depth'), 5);
    expect(t.widget<TextField>(field('scan_depth')).controller!.text, '5');
    await t.pump(const Duration(milliseconds: 600));
    await settle(t);
    expect((await read(e)).value(0, 'scan_depth'), 5);
    expect(e.acknowledged['scan_depth'], 5);
    expect(e.dirty, false);
    expect(access.attempts.length, 2);
    expect(access.attempts[1].intentId, isNot(access.attempts[0].intentId));
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
      'B2-T5 T13 real tag input rejects bad regex and saves unrelated title',
      (t) async {
    const raw =
        '[{"comment":"A","constant":false,"match_mode":"regex","keys":["ok"]}]';
    await mount(t, raw);
    final e = editor(t);
    final input = find.widgetWithText(TextField, '一次添加一个关键词');
    await reveal(t, input);
    await t.enterText(input, '[');
    await tap(t, find.text('添加关键词'));
    expect(e.tags('keys'), ['ok']);
    expect(e.pendingTags['keys'], '[');
    expect(t.widget<TextField>(input).controller!.text, '[');
    expect(e.rejectedChanges['keys'], isNotNull);
    await reveal(t, field('comment'));
    await t.enterText(field('comment'), 'B');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(access.attempts.single.expectedRawEntries,
        raw.replaceFirst('"A"', '"B"'));
    expect(access.receipts.single.succeeded, true);
    expect((await read(e)).rawEntries, raw.replaceFirst('"A"', '"B"'));
    await reveal(t, find.byKey(const Key('entry-status')));
    expect(find.text('有效修改已保存；仍有未应用的输入。'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('B2-T3 book resident UI does not claim keyword conditions active',
      (t) async {
    await mount(t,
        '[{"comment":"A","constant":true,"match_mode":"regex","keys":["["]}]',
        loadMode: 'resident');
    final e = editor(t);
    await tap(t, find.byKey(const Key('entry-keyword')));
    expect(e.keywordMatching, false);
    expect(e.libraryResident, true);
    expect(
        t.widget<ChoiceChip>(find.byKey(const Key('entry-keyword'))).selected,
        false);
    expect(find.byKey(const Key('tags-keys')), findsNothing);
    expect(find.textContaining('另有常驻来源'), findsOneWidget);
    await reveal(t, field('comment'));
    await t.enterText(field('comment'), 'B');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect((await read(e)).value(0, 'comment'), 'B');
    expect((await read(e)).value(0, 'keys'), ['[']);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
      'B3-T1 exact leave-approved pre-pop barrier rejects platform input and stale callbacks',
      (t) async {
    final approved = Completer<EntryEditorController>(),
        release = Completer<void>();
    await mount(t, '[{"comment":"A","constant":false,"keys":["ok"]}]',
        barrier: (e) {
      approved.complete(e);
      return release.future;
    });
    final e = editor(t);
    await t.enterText(field('comment'), 'confirmed');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    await t.showKeyboard(field('comment'));
    t.testTextInput.hide();
    // Retain the actual editable input client and a non-text callback from
    // before the rebuild, just like queued framework/platform events.
    final editable = t.state<EditableTextState>(find.descendant(
        of: field('comment'), matching: find.byType(EditableText)));
    final staleChoice = t
        .widget<ChoiceChip>(find.byKey(const Key('entry-constant')))
        .onSelected!;
    final staleText = t
        .widget<EntryTextInput>(find.byKey(const Key('entry-field-comment')))
        .onValue;
    final snapshot = Map.of(e.draft),
        revision = e.draftRevision,
        inputRevision = e.inputRevision;
    final commits = access.attempts.length;
    await t.binding.handlePopRoute();
    final owner = await approved.future;
    expect(identical(owner, e), true);
    expect(e.inputFrozen, true);
    expect(e.dirty, false);
    expect(e.book.busy, false);
    expect(observer.pops, 0);
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    // Exact window: safe leave returned, final pop is waiting on release.
    t.testTextInput.updateEditingValue(const TextEditingValue(
        text: 'LATE platform', selection: TextSelection.collapsed(offset: 13)));
    // Also address the mounted EditableText client directly: supported autofill
    // input path, even if a rebuild has closed the platform connection.
    final dynamic inputState =
        t.state(find.byKey(const Key('entry-field-comment')));
    final received = <String>[];
    void observe() => received.add(editable.widget.controller.text);
    editable.widget.controller.removeListener(inputState.changed);
    editable.widget.controller.addListener(observe);
    editable.widget.controller.addListener(inputState.changed);
    editable.updateEditingValue(const TextEditingValue(
        text: 'LATE editable', selection: TextSelection.collapsed(offset: 13)));
    expect(received, contains('LATE editable'),
        reason: 'Mounted EditableText still received the actual late event');
    editable.widget.controller.removeListener(observe);
    expect(editable.widget.controller.text, 'confirmed',
        reason: 'R2 immediately restores the authority after real late input');
    staleText('LATE callback', false);
    staleChoice(true);
    e.rememberTag('keys', 'late', true);
    e.setComposing('comment', true);
    e.invalid('order', 'late');
    e.undo();
    e.redo();
    await t.pump();
    expect(e.draft, snapshot);
    expect(e.draftRevision, revision);
    expect(e.inputRevision, inputRevision);
    expect(e.debouncePending, false);
    expect(e.composing, false);
    expect(e.errors, isEmpty);
    expect(t.widget<TextField>(field('comment')).enabled, false);
    expect(
        t
            .widget<ChoiceChip>(find.byKey(const Key('entry-constant')))
            .onSelected,
        isNull);
    expect(t.widget<IconButton>(find.byKey(const Key('entry-undo'))).onPressed,
        isNull);
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(access.attempts.length, commits);
    expect(observer.pops, 0);
    expect((await read(e)).value(0, 'comment'), 'confirmed');
    release.complete();
    await t.pumpAndSettle();
    expect(observer.pops, 1);
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    expect(access.attempts.length, commits);
    expect(
        (await api.inspectManagedWorldbookEntries(
                scope: scope, bookId: books.single.bookId))
            .value(0, 'comment'),
        'confirmed');
  });
  for (final failure in ['databaseFailure', 'conflict', 'uncertain']) {
    testWidgets(
        'B3-T2 $failure Back preserves draft/base and cancel restores local editing',
        (t) async {
      await mount(t, '[{"comment":"A","constant":true}]');
      final e = editor(t);
      final token = e.base.token;
      if (failure == 'databaseFailure') access.reject = true;
      if (failure == 'uncertain') access.uncertainBeforeWrite = true;
      if (failure == 'conflict') {
        await (db.update(db.worldbooks)
              ..where((w) => w.id.equals(e.book.bookId)))
            .write(const WorldbooksCompanion(description: Value('external')));
      }
      await t.enterText(field('comment'), 'draft B');
      t.testTextInput.hide();
      await t.pump();
      await t.binding.handlePopRoute();
      await settle(t);
      expect(find.text('保留草稿还是离开？'), findsOneWidget);
      expect(e.inputFrozen, true);
      expect(e.value('comment'), 'draft B');
      expect(e.base.token, token);
      expect(observer.pops, 0);
      await t.tap(find.text('取消'));
      await settle(t);
      expect(e.inputFrozen, false);
      expect(t.widget<TextField>(field('comment')).enabled, true);
      expect(e.value('comment'), 'draft B');
      expect(e.base.token, token);
      await t.enterText(field('comment'), 'draft C');
      await t.pump(const Duration(seconds: 1));
      await settle(t);
      expect(e.value('comment'), 'draft C');
      expect(e.base.token, token);
      expect(access.attempts.length, 1,
          reason: 'No retry or rebase after blocked receipt');
      expect((await read(e)).value(0, 'comment'), 'A');
      await t.pumpWidget(const SizedBox());
    });
  }
  testWidgets(
      'B3-T3 first IME Back only hides keyboard, second route Back freezes then exits',
      (t) async {
    final approved = Completer<EntryEditorController>(),
        release = Completer<void>();
    await mount(t, '[{"comment":"A"}]', barrier: (e) {
      approved.complete(e);
      return release.future;
    });
    final e = editor(t);
    await t.showKeyboard(field('comment'));
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(t.view.resetViewInsets);
    await t.pump();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(t.testTextInput.isVisible, false);
    expect(e.inputFrozen, false);
    expect(observer.pops, 0);
    expect(approved.isCompleted, false);
    expect(t.widget<TextField>(field('comment')).enabled, true);
    t.view.resetViewInsets();
    await t.pump();
    await t.binding.handlePopRoute();
    expect(identical(await approved.future, e), true);
    expect(e.inputFrozen, true);
    expect(observer.pops, 0);
    release.complete();
    await t.pumpAndSettle();
    expect(observer.pops, 1);
    expect(access.attempts, isEmpty);
  });
}
