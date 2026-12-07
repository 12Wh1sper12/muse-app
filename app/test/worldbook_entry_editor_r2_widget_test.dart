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
  void Function(EntryEditorController)? frozen;
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
    access = R1Access(api);
    observer = _PopObserver();
    frozen = null;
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
                                beforeFinalPop: barrier,
                                afterBeginLeave: (e) => frozen?.call(e)))),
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

  Finder tags(String key) => find.descendant(
      of: find.byKey(ValueKey('tags-$key')), matching: find.byType(TextField));
  EditableTextState editable(WidgetTester t, Finder f) =>
      t.state<EditableTextState>(
          find.descendant(of: f, matching: find.byType(EditableText)));

  // Observe the actual controller value before the production listener rolls it
  // back synchronously. Only listener order changes; the real handler remains
  // installed, and injection uses the mounted EditableText client throughout.
  void inject(WidgetTester t, Finder f, EntryEditorController e,
      {required String authority, bool tag = false, String tagKey = 'keys'}) {
    final dynamic state = t.state(tag
        ? find.byKey(ValueKey('tags-$tagKey'))
        : find.ancestor(of: f, matching: find.byType(EntryTextInput)));
    final TextEditingController local = t.widget<TextField>(f).controller!;
    final VoidCallback handler = tag ? state.remember : state.changed;
    final seen = <String>[];
    void observe() => seen.add(local.text);
    local.removeListener(handler);
    local.addListener(observe);
    local.addListener(handler);
    final draft = Map.of(e.draft),
        ack = Map.of(e.acknowledged),
        pending = Map.of(e.pendingTags),
        errors = Map.of(e.errors),
        rejected = Map.of(e.rejectedChanges);
    final revision = e.draftRevision,
        inputRevision = e.inputRevision,
        bufferRevision = e.bufferRevision;
    final composing = e.composing, attempts = access.attempts.length;
    final late = tag ? 'late-rejected-tag' : 'late-rejected-text';
    try {
      expect(e.inputFrozen, true);
      expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
      expect(t.widget<TextField>(f).enabled, true,
          reason: 'No frame pumped: first disabled rebuild has not happened');
      editable(t, f).updateEditingValue(TextEditingValue(
          text: late,
          selection: TextSelection.collapsed(offset: late.length),
          composing: TextRange(start: 0, end: late.length)));
      expect(seen, contains(late),
          reason: 'Real EditableText wrote the late value into its controller');
      expect(local.text, authority, reason: 'Immediate authoritative rollback');
      expect(local.selection.baseOffset, inInclusiveRange(0, authority.length));
      expect(
          local.selection.extentOffset, inInclusiveRange(0, authority.length));
      expect(local.value.composing, TextRange.empty);
      if (!tag) {
        expect(state.lastText, authority);
        expect(state.lastComposing, false);
      }
      // Repeated real events and selection-only events are idempotent.
      editable(t, f).updateEditingValue(TextEditingValue(
          text: late, selection: TextSelection.collapsed(offset: late.length)));
      local.selection = const TextSelection.collapsed(offset: 0);
      expect(local.text, authority);
      expect(e.draft, draft);
      expect(e.acknowledged, ack);
      expect(e.pendingTags, pending);
      expect(e.errors, errors);
      expect(e.rejectedChanges, rejected);
      expect(e.draftRevision, revision);
      expect(e.inputRevision, inputRevision);
      expect(e.bufferRevision, bufferRevision);
      expect(e.composing, composing);
      expect(e.debouncePending, false);
      expect(access.attempts.length, attempts);
    } finally {
      local.removeListener(observe);
    }
  }

  Future<void> back(WidgetTester t) async {
    t.testTextInput.hide();
    await t.binding.handlePopRoute();
    await settle(t);
  }

  Future<void> cancel(WidgetTester t, EntryEditorController e) async {
    expect(find.text('保留草稿还是离开？'), findsOneWidget);
    final buffer = e.bufferRevision;
    await t.tap(find.text('取消'));
    await settle(t);
    expect(e.inputFrozen, false);
    expect(e.bufferRevision, buffer + 1);
    expect(identical(editor(t), e), true);
    final revision = e.draftRevision, inputRevision = e.inputRevision;
    final pending = Map.of(e.pendingTags), draft = Map.of(e.draft);
    e.cancelLeave();
    e.cancelLeave();
    await t.pump();
    expect(e.bufferRevision, buffer + 1);
    expect(e.draftRevision, revision);
    expect(e.inputRevision, inputRevision);
    expect(e.pendingTags, pending);
    expect(e.draft, draft);
  }

  for (final refresh in ['savedAndRefreshing', 'savedButChangedAgain']) {
    testWidgets('B3-R2-T1 $refresh real late text failure cancel next Back',
        (t) async {
      await mount(t, '[{"comment":"A","constant":true}]');
      final e = editor(t);
      await t.enterText(field('comment'), 'previously-saved');
      await t.pump(const Duration(seconds: 1));
      await settle(t);
      expect(e.dirty, false);
      expect((await read(e)).value(0, 'comment'), 'previously-saved');
      if (refresh == 'savedAndRefreshing') access.refreshFailed = true;
      if (refresh == 'savedButChangedAgain') {
        access.afterCommit = () async {
          await (db.update(db.worldbooks)
                ..where((w) => w.id.equals(e.book.bookId)))
              .write(const WorldbooksCompanion(description: Value('external')));
        };
      }
      await t.enterText(field('comment'), 'accepted-before-freeze');
      final revision = e.draftRevision, inputRevision = e.inputRevision;
      var injected = false;
      frozen = (owner) {
        expect(identical(owner, e), true);
        inject(t, field('comment'), e, authority: 'accepted-before-freeze');
        injected = true;
        frozen = null;
      };
      await back(t);
      expect(injected, true);
      expect(e.book.state.name, refresh);
      expect(e.dirty, false);
      expect(e.hasUnstoredInput, false);
      expect(e.inputFrozen, true);
      expect(e.draftRevision, revision);
      expect(e.inputRevision, inputRevision);
      expect(t.widget<TextField>(field('comment')).enabled, false);
      expect(e.acknowledged['comment'], 'accepted-before-freeze');
      expect((await read(e)).value(0, 'comment'), 'accepted-before-freeze');
      final attempts = access.attempts.length;
      await cancel(t, e);
      expect(t.widget<TextField>(field('comment')).enabled, true);
      expect(t.widget<TextField>(field('comment')).controller!.text,
          'accepted-before-freeze');
      expect(e.text('comment'), 'accepted-before-freeze');
      expect(e.hasUnstoredInput, false);
      expect(access.attempts.length, attempts);
      await back(t); // Original early-return behavior is now buffer-safe.
      expect(find.byType(WorldbookEntryEditorPage), findsNothing);
      expect(access.attempts.length, attempts);
      expect(
          (await api.inspectManagedWorldbookEntries(
                  scope: scope, bookId: books.single.bookId))
              .value(0, 'comment'),
          'accepted-before-freeze');
    });
  }

  for (final failure in ['databaseFailure', 'conflict', 'uncertain']) {
    testWidgets(
        'B3-R2-T1 $failure dirty draft late text cancel next Back no replay',
        (t) async {
      await mount(t, '[{"comment":"committed","constant":true}]');
      final e = editor(t), token = e.base.token;
      if (failure == 'databaseFailure') access.reject = true;
      if (failure == 'uncertain') access.uncertainBeforeWrite = true;
      if (failure == 'conflict') {
        await (db.update(db.worldbooks)
              ..where((w) => w.id.equals(e.book.bookId)))
            .write(const WorldbooksCompanion(description: Value('external')));
      }
      await t.enterText(field('comment'), 'accepted-dirty-draft');
      final revision = e.draftRevision;
      frozen = (_) {
        inject(t, field('comment'), e, authority: 'accepted-dirty-draft');
        frozen = null;
      };
      await back(t);
      expect(e.book.state.name, failure);
      expect(e.dirty, true);
      expect(e.hasUnstoredInput, true);
      expect(e.base.token, token);
      expect(e.acknowledged['comment'], 'committed');
      expect((await read(e)).value(0, 'comment'), 'committed');
      expect(access.attempts, hasLength(1));
      await cancel(t, e);
      expect(e.draftRevision, revision);
      expect(e.text('comment'), 'accepted-dirty-draft');
      expect(t.widget<TextField>(field('comment')).controller!.text,
          'accepted-dirty-draft');
      expect(e.canUndo, true);
      await back(t);
      expect(find.text('保留草稿还是离开？'), findsOneWidget);
      expect(e.text('comment'), 'accepted-dirty-draft');
      expect(e.base.token, token);
      expect(access.attempts, hasLength(1));
      expect(access.reconciles, 0);
      expect((await read(e)).value(0, 'comment'), 'committed');
      await cancel(t, e);
      await t.enterText(field('comment'), 'accepted-after-cancel');
      await t.pump(const Duration(seconds: 1));
      await settle(t);
      expect(e.text('comment'), 'accepted-after-cancel');
      expect(access.attempts, hasLength(1));
      // Two real accepted edits only; rejected events did not add undo entries.
      e.undo();
      expect(e.text('comment'), 'accepted-dirty-draft');
      e.undo();
      expect(e.text('comment'), 'committed');
      expect(e.canUndo, false);
      await t.pumpWidget(const SizedBox());
    });
  }

  for (final key in ['keys', 'secondary_keys']) {
    for (final pending in ['', 'accepted-pending-tag']) {
      testWidgets('B3-R2-T2 $key pending=$pending late tag cancel next Back',
          (t) async {
        await mount(t,
            '[{"comment":"A","constant":false,"keys":["seed"],"secondary_keys":[],"selective":true}]');
        final e = editor(t);
        if (key == 'secondary_keys') {
          await tap(t, find.byKey(const Key('entry-advanced')));
        }
        final input = tags(key);
        await reveal(t, input);
        await t.enterText(input, 'added-before-freeze');
        final add = find.descendant(
            of: find.byKey(ValueKey('tags-$key')),
            matching: find.byType(TextButton));
        await tap(t, add);
        await t.pump(const Duration(seconds: 1));
        await settle(t);
        expect(e.tags(key), contains('added-before-freeze'));
        expect(e.pendingTags[key] ?? '', '');
        expect((await read(e)).value(0, key), contains('added-before-freeze'));
        // A real accepted edit ensures leave attempts a commit whose refresh
        // fails; an empty pending value alone would correctly leave immediately.
        e.change('comment', 'accepted-title');
        access.refreshFailed = true;
        await t.enterText(input, pending);
        final staleAdd = t.widget<TextButton>(add).onPressed!;
        final beforeKeys = List.of(e.tags(key));
        final revision = e.draftRevision;
        frozen = (_) {
          inject(t, input, e, authority: pending, tag: true, tagKey: key);
          staleAdd();
          expect(t.widget<TextField>(input).controller!.text, pending);
          expect(e.tags(key), beforeKeys);
          expect(e.pendingTags[key] ?? '', pending);
          expect(e.draftRevision, revision);
          frozen = null;
        };
        await back(t);
        expect(e.book.state, EntryEditorState.savedAndRefreshing);
        expect(e.dirty, false);
        expect(e.hasUnstoredInput, pending.isNotEmpty);
        expect(e.tags(key), beforeKeys);
        expect(
            find.widgetWithText(InputChip, 'late-rejected-tag'), findsNothing);
        final attempts = access.attempts.length;
        await cancel(t, e);
        await reveal(t, input);
        expect(t.widget<TextField>(input).enabled, true);
        expect(t.widget<TextField>(input).controller!.text, pending);
        expect(e.pendingTags[key] ?? '', pending);
        expect(e.tags(key), beforeKeys);
        expect(access.attempts.length, attempts);
        await back(t);
        if (pending.isNotEmpty) {
          expect(find.text('保留草稿还是离开？'), findsOneWidget);
          expect(e.pendingTags[key], pending);
          expect(e.tags(key), beforeKeys);
          await t.tap(find.byKey(const Key('entry-discard-leave')));
          await t.pumpAndSettle();
        }
        expect(find.byType(WorldbookEntryEditorPage), findsNothing);
        expect(access.attempts.length, attempts);
        final doc = await api.inspectManagedWorldbookEntries(
            scope: scope, bookId: books.single.bookId);
        expect(doc.value(0, key), beforeKeys);
        expect(doc.rawEntries, isNot(contains('late-rejected')));
        expect(doc.rawEntries, isNot(contains('accepted-pending-tag')));
      });
    }
  }

  testWidgets('B3-R2-T3 text rollback versions history and resumed autosave',
      (t) async {
    await mount(t, '[{"comment":"A","constant":true}]');
    final e = editor(t);
    await t.enterText(field('comment'), 'accepted-before-freeze');
    final revision = e.draftRevision, inputRevision = e.inputRevision;
    e.beginLeave();
    inject(t, field('comment'), e, authority: 'accepted-before-freeze');
    e.cancelLeave();
    e.cancelLeave();
    await t.pump();
    expect(e.draftRevision, revision);
    expect(e.inputRevision, inputRevision);
    expect(e.canUndo, true);
    e.undo();
    expect(e.text('comment'), 'A');
    expect(e.canUndo, false);
    e.redo();
    await t.pump();
    expect(t.widget<TextField>(field('comment')).controller!.text,
        'accepted-before-freeze');
    await t.enterText(field('comment'), 'fresh-after-cancel');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect((await read(e)).value(0, 'comment'), 'fresh-after-cancel');
    expect(e.dirty, false);
    expect(access.attempts, hasLength(1));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
      'B3-R2-T3 numeric errors remain accepted display until frozen rollback',
      (t) async {
    await mount(t, '[{"comment":"A","constant":true}]');
    final e = editor(t);
    await tap(t, find.byKey(const Key('entry-advanced')));
    await reveal(t, field('order'));
    await t.enterText(field('order'), 'invalid-number');
    expect(
        t.widget<TextField>(field('order')).controller!.text, 'invalid-number');
    expect(e.errors['order'], isNotNull);
    final errors = Map.of(e.errors), revision = e.draftRevision;
    e.beginLeave();
    expect(e.invalidNumericInputs['order'], 'invalid-number');
    expect(e.value('order') ?? 0, 0);
    inject(t, field('order'), e, authority: 'invalid-number');
    e.cancelLeave();
    await t.pump();
    expect(e.errors, errors);
    expect(e.draftRevision, revision);
    expect(e.invalidNumericInputs['order'], 'invalid-number');
    expect(
        t.widget<TextField>(field('order')).controller!.text, 'invalid-number');
    await t.enterText(field('order'), '3');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(e.errors, isEmpty);
    expect((await read(e)).value(0, 'order'), 3);
    expect(access.attempts, hasLength(1));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
      'B3-R2-T3 resync token repairs unchanged text and pending before enabled build',
      (t) async {
    t.view.physicalSize = const Size(800, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await mount(t, '[{"comment":"A","constant":false,"keys":["seed"]}]');
    final e = editor(t);
    final input = tags('keys');
    await reveal(t, input);
    await t.enterText(input, 'accepted-pending-tag');
    await t.enterText(field('comment'), 'accepted-before-freeze');
    // Keep both fields mounted (the normal viewport contains these controls).
    final dynamic textState =
        t.state(find.byKey(const Key('entry-field-comment')));
    final dynamic tagState = t.state(find.byKey(const Key('tags-keys')));
    final textController = t.widget<TextField>(field('comment')).controller!;
    final tagController = t.widget<TextField>(input).controller!;
    e.beginLeave();
    await t.pump();
    final rev = e.draftRevision, inputRev = e.inputRevision;
    // Deliberately corrupt display buffers with the forwarding listeners
    // temporarily detached. This separately tests the cancel safety net even
    // when no value/version change can trigger ordinary value synchronization.
    textController.removeListener(textState.changed);
    tagController.removeListener(tagState.remember);
    textController.text = 'corrupt-display';
    tagController.text = 'corrupt-pending';
    textController.addListener(textState.changed);
    tagController.addListener(tagState.remember);
    expect(e.text('comment'), 'accepted-before-freeze');
    expect(e.pendingTags['keys'], 'accepted-pending-tag');
    e.cancelLeave();
    await t.pump(); // didUpdateWidget runs before enabled TextFields are built.
    expect(t.widget<TextField>(field('comment')).enabled, true);
    expect(t.widget<TextField>(input).enabled, true);
    expect(textController.text, 'accepted-before-freeze');
    expect(textState.lastText, textController.text);
    expect(textState.lastComposing, false);
    expect(tagController.text, 'accepted-pending-tag');
    expect(e.draftRevision, rev);
    expect(e.inputRevision, inputRev);
    expect(access.attempts, isEmpty);
    await t.enterText(input, 'fresh-pending');
    expect(e.pendingTags['keys'], 'fresh-pending');
    final add = find.descendant(
        of: find.byKey(const Key('tags-keys')),
        matching: find.byType(TextButton));
    await t.ensureVisible(add);
    await t.pump();
    await t.tap(add);
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect((await read(e)).value(0, 'keys'), ['seed', 'fresh-pending']);
    expect((await read(e)).value(0, 'comment'), 'accepted-before-freeze');
    expect(access.attempts, hasLength(1));
    await t.pumpWidget(const SizedBox());
  });
  for (final tag in [false, true]) {
    testWidgets(
        'B3-R2-T3 accepted composing metadata tag=$tag survives rebuild freeze cancel',
        (t) async {
      await mount(t, '[{"comment":"A","constant":false,"keys":["seed"]}]');
      final e = editor(t), f = tag ? tags('keys') : field('comment');
      await reveal(t, f);
      await t.showKeyboard(f);
      final client = editable(t, f);
      const accepted = TextEditingValue(
          text: 'accepted-composing',
          selection: TextSelection.collapsed(offset: 18),
          composing: TextRange(start: 0, end: 18));
      client.updateEditingValue(accepted);
      await t.pump();
      expect(client.widget.controller.value.composing, accepted.composing);
      expect(e.isComposing(tag ? 'tag-keys' : 'comment'), true);
      e.beginLeave();
      final revision = e.draftRevision, inputRevision = e.inputRevision;
      client.updateEditingValue(const TextEditingValue(
          text: 'late',
          selection: TextSelection.collapsed(offset: 4),
          composing: TextRange(start: 0, end: 4)));
      expect(client.widget.controller.text, accepted.text);
      expect(client.widget.controller.value.composing, accepted.composing);
      e.cancelLeave();
      e.cancelLeave();
      await t.pump();
      expect(client.widget.controller.value.composing, accepted.composing);
      expect(e.draftRevision, revision);
      expect(e.inputRevision, inputRevision);
      expect(e.composing, true);
      expect(access.attempts, isEmpty);
      client.updateEditingValue(const TextEditingValue(
          text: 'finished', selection: TextSelection.collapsed(offset: 8)));
      expect(e.composing, false);
      if (tag) {
        expect(e.pendingTags['keys'], 'finished');
        expect(e.tags('keys'), ['seed']);
      } else {
        await t.pump(const Duration(seconds: 1));
        await settle(t);
        expect((await read(e)).value(0, 'comment'), 'finished');
        expect(access.attempts, hasLength(1));
      }
      await t.pumpWidget(const SizedBox());
    });
  }
  testWidgets(
      'B3-R2-T3 editor replacement ignores old flight and stale input callbacks',
      (t) async {
    t.view.physicalSize = const Size(800, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await mount(t, '[{"comment":"old","constant":false,"keys":["seed"]}]');
    final first = books.single;
    final id =
        await api.createManagedWorldbook(scope: scope, name: 'replacement');
    await (db.update(db.worldbooks)..where((w) => w.id.equals(id))).write(
        const WorldbooksCompanion(
            entries: Value('[{"comment":"new","constant":false,"keys":[]}]')));
    final second =
        EntryBookController(scope: scope, bookId: id, access: access);
    books.add(second);
    await second.load();
    await t.pumpWidget(const SizedBox());
    Widget page(EntryBookController b) => MaterialApp(
        home: WorldbookEntryEditorPage(
            key: const Key('replace-owner'),
            book: b,
            index: 0,
            owner: 'synthetic'));
    await t.pumpWidget(page(first));
    await t.pumpAndSettle();
    final old = editor(t);
    await reveal(t, find.byKey(const Key('tags-keys')));
    final oldInput =
        t.widget<EntryTextInput>(find.byKey(const Key('entry-field-comment')));
    final dynamic oldTags = t.widget(find.byKey(const Key('tags-keys')));
    final void Function(String, bool) oldPending = oldTags.onPending;
    final bool Function(List<String>) oldChange = oldTags.onChange;
    final gate = Completer<void>();
    access.gates.add(gate);
    await t.enterText(field('comment'), 'accepted-old-flight');
    t.testTextInput.hide();
    await t.binding.handlePopRoute();
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump();
    expect(first.busy, true);
    expect(old.inputFrozen, true);
    final state = t.state(find.byType(WorldbookEntryEditorPage));
    await t.pumpWidget(page(second));
    final current = editor(t);
    expect(
        identical(t.state(find.byType(WorldbookEntryEditorPage)), state), true);
    expect(identical(current, old), false);
    oldInput.onValue('late-old', false);
    oldPending('late-tag', false);
    expect(oldChange(['late-chip']), false);
    expect(oldInput.isAcceptingInput(), false);
    expect(current.text('comment'), 'new');
    expect(current.pendingTags, isEmpty);
    expect(current.draftRevision, 0);
    gate.complete();
    await t.runAsync(first.waitIdle);
    await settle(t);
    expect(identical(editor(t), current), true);
    expect(current.inputFrozen, false);
    expect(find.text('\u4fdd\u7559\u8349\u7a3f\u8fd8\u662f\u79bb\u5f00\uff1f'),
        findsNothing);
    expect(t.widget<TextField>(field('comment')).controller!.text, 'new');
    expect((await read(current)).value(0, 'comment'), 'new');
    expect(access.attempts, hasLength(1));
    await t.pumpWidget(const SizedBox());
  });
}
