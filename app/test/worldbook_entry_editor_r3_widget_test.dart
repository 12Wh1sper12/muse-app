import 'dart:convert';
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

void main() {
  late AppDatabase db;
  late ApiClient api;
  late R1Access access;
  late EntryBookController book;
  void Function(EntryEditorController)? frozen;
  const scope = WorldbookManagementScope.global();
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
    access = R1Access(api);
    frozen = null;
  });
  tearDown(() async {
    book.dispose();
    await db.close();
  });
  Finder field(String key) => find.descendant(
      of: find.byKey(Key('entry-field-$key')),
      matching: find.byType(TextField));
  EntryEditorController editor(WidgetTester t) => (t
          .widget<ListView>(find.byWidgetPredicate(
              (w) => w is ListView && w.key is ValueKey<EntryEditorController>))
          .key! as ValueKey<EntryEditorController>)
      .value;
  TextEditingController local(WidgetTester t) =>
      t.widget<TextField>(field('order')).controller!;
  Future<void> settle(WidgetTester t) async {
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await t.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester t, Finder f) async {
    final scroll = find
        .descendant(
            of: find.byType(ListView).last, matching: find.byType(Scrollable))
        .first;
    if (f.evaluate().isEmpty) {
      t.state<ScrollableState>(scroll).position.jumpTo(0);
      await t.pump();
    }
    if (f.evaluate().isEmpty) {
      await t.scrollUntilVisible(f, 350, scrollable: scroll);
    }
    await t.ensureVisible(f);
    await t.pumpAndSettle();
  }

  Future<void> mount(WidgetTester t) async {
    // Keep numeric input and comment mounted together for T4.
    t.view.physicalSize = const Size(1000, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final id = await api.createManagedWorldbook(scope: scope, name: '合成R3');
    await (db.update(db.worldbooks)..where((w) => w.id.equals(id))).write(
        const WorldbooksCompanion(
            entries: Value('[{"comment":"A","constant":true,"order":0}]')));
    book = EntryBookController(scope: scope, bookId: id, access: access);
    await book.load();
    await t.pumpWidget(MaterialApp(
        theme: museTheme(),
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => Navigator.push<void>(
                        context,
                        MaterialPageRoute(
                            builder: (_) => WorldbookEntryEditorPage(
                                book: book,
                                index: 0,
                                owner: '合成资料库',
                                afterBeginLeave: (e) => frozen?.call(e)))),
                    child: const Text('打开编辑'))))));
    await t.tap(find.text('打开编辑'));
    await t.pumpAndSettle();
    await reveal(t, find.byKey(const Key('entry-advanced')));
    await t.tap(find.byKey(const Key('entry-advanced')));
    await t.pumpAndSettle();
    await reveal(t, field('order'));
    expect(local(t).text, '0');
  }

  Future<WorldbookEntryDocument> read() =>
      api.inspectManagedWorldbookEntries(scope: scope, bookId: book.bookId);
  Map<String, Object?> snapshot(EntryEditorController e) => {
        'draft': Map.of(e.draft),
        'ack': Map.of(e.acknowledged),
        'invalid': Map.of(e.invalidNumericInputs),
        'errors': Map.of(e.errors),
        'rejected': Map.of(e.rejectedChanges),
        'pending': Map.of(e.pendingTags),
        'draftRevision': e.draftRevision,
        'inputRevision': e.inputRevision,
        'bufferRevision': e.bufferRevision,
        'composing': e.composing,
        'timer': e.debouncePending,
        'attempts': access.attempts.length,
      };
  void invalid(WidgetTester t, EntryEditorController e, String text) {
    expect(local(t).text, text);
    expect(e.invalidNumericInputs.containsKey('order'), true);
    expect(e.invalidNumericInputs['order'], text);
    expect(e.numericInputText('order', defaultValue: 0), text);
    expect(e.errors['order'], '请填写符合说明的整数。');
    expect(e.draft['order'], 0);
    expect(e.acknowledged['order'], 0);
    expect(e.dirty, false);
    expect(e.hasUnstoredInput, true);
    expect(e.debouncePending, false);
    expect(find.text('请填写符合说明的整数。'), findsOneWidget);
  }

  Future<void> acceptInvalid(
      WidgetTester t, EntryEditorController e, String text) async {
    final rev = e.draftRevision, inputRev = e.inputRevision;
    await t.enterText(field('order'), text);
    await t.pump();
    invalid(t, e, text);
    expect(e.draftRevision, rev);
    expect(e.inputRevision, inputRev);
    expect(e.canUndo, false);
    expect(e.canRedo, false);
    expect(access.attempts, isEmpty);
  }

  Future<void> back(WidgetTester t) async {
    t.testTextInput.hide();
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.text('保留草稿还是离开？'), findsOneWidget);
  }

  Future<void> cancel(
      WidgetTester t, EntryEditorController e, State pageState) async {
    final before = snapshot(e);
    await t.tap(find.text('取消'));
    await settle(t);
    expect(identical(editor(t), e), true);
    expect(identical(t.state(find.byType(WorldbookEntryEditorPage)), pageState),
        true);
    expect(e.inputFrozen, false);
    expect(t.widget<TextField>(field('order')).enabled, true);
    final after = snapshot(e);
    expect(
        after.remove('bufferRevision'), (before['bufferRevision'] as int) + 1);
    before.remove('bufferRevision');
    expect(after, before);
    final stable = snapshot(e);
    e.cancelLeave();
    await t.pump();
    expect(snapshot(e), stable);
  }

  Future<void> correctAndSave(WidgetTester t, EntryEditorController e) async {
    await t.enterText(field('order'), '3');
    await t.pump();
    expect(e.invalidNumericInputs, isEmpty);
    expect(e.errors, isEmpty);
    expect(e.draft['order'], isA<int>());
    expect(e.draft['order'], 3);
    expect(e.acknowledged['order'], 0);
    expect(e.draftRevision, 1);
    expect(e.canUndo, true);
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect((await read()).value(0, 'order'), 3);
    expect(e.acknowledged['order'], 3);
    expect(e.dirty, false);
    expect(e.hasUnstoredInput, false);
    expect(access.attempts, hasLength(1));
    final attempt = access.attempts.single;
    final projected =
        (jsonDecode(attempt.expectedRawEntries) as List).single as Map;
    expect(projected, {'comment': 'A', 'constant': true, 'order': 3});
    expect(projected['order'], isA<int>());
    expect(attempt.expectedRawEntries, isNot(contains('invalid')));
    expect(attempt.expectedRawEntries, isNot(contains('"3"')));
    expect(access.receipts.single.succeeded, true);
    expect(local(t).text, '3');
    // Invalid raw input never contributed an undo/redo history entry.
    e.undo();
    await t.pump();
    expect(e.value('order'), 0);
    expect(e.canUndo, false);
    expect(e.invalidNumericInputs, isEmpty);
    e.redo();
    await t.pump();
    expect(e.value('order'), 3);
    expect(e.canRedo, false);
    expect(local(t).text, '3');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(access.attempts, hasLength(1));
  }

  testWidgets(
      'B3-R3-T1 T3 cancel preserves accepted invalid numeric input without any late event',
      (t) async {
    await mount(t);
    final e = editor(t);
    final page = t.state(find.byType(WorldbookEntryEditorPage));
    final route = ModalRoute.of(page.context);
    await acceptInvalid(t, e, 'invalid-number');
    // No injection seam installed for this counterexample.
    expect(frozen, isNull);
    await back(t);
    await cancel(t, e, page);
    invalid(t, e, 'invalid-number');
    expect(ModalRoute.of(page.context), same(route));
    expect((await read()).value(0, 'order'), 0);
    await back(t); // errors prevent clean early return on the same State
    await cancel(t, e, page);
    invalid(t, e, 'invalid-number');
    expect(access.attempts, isEmpty);
    await correctAndSave(t, e);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
      'B3-R3-T2 T3 real late-invalid before disabled rebuild restores accepted invalid-number',
      (t) async {
    await mount(t);
    final e = editor(t);
    final page = t.state(find.byType(WorldbookEntryEditorPage));
    await acceptInvalid(t, e, 'invalid-number');
    final client = t.state<EditableTextState>(find.descendant(
        of: field('order'), matching: find.byType(EditableText)));
    final dynamic state = t.state(find.byKey(const Key('entry-field-order')));
    final controller = local(t);
    final seen = <String>[];
    void observe() => seen.add(controller.text);
    controller.removeListener(state.changed);
    controller.addListener(observe);
    controller.addListener(state.changed);
    var injected = false;
    frozen = (owner) {
      injected = true;
      expect(owner, same(e));
      expect(e.inputFrozen, true);
      expect(t.widget<TextField>(field('order')).enabled, true);
      final before = snapshot(e);
      client.updateEditingValue(const TextEditingValue(
          text: 'late-invalid',
          selection: TextSelection.collapsed(offset: 12),
          composing: TextRange(start: 0, end: 12)));
      expect(seen, contains('late-invalid'),
          reason: 'Mounted EditableText really wrote the late text');
      expect(controller.text, 'invalid-number');
      expect(controller.selection, const TextSelection.collapsed(offset: 14));
      expect(controller.value.composing, TextRange.empty);
      expect(state.lastText, 'invalid-number');
      expect(state.lastComposing, false);
      expect(snapshot(e), before);
      // Controller entry points also reject before changing any state.
      e.setInvalidNumericInput('order', 'other-late', 'other-error',
          composing: true);
      e.invalid('order', null);
      e.change('order', 7);
      expect(snapshot(e), before);
    };
    await back(t);
    expect(injected, true);
    controller.removeListener(observe);
    frozen = null;
    await cancel(t, e, page);
    invalid(t, e, 'invalid-number');
    expect(controller.text, isNot('late-invalid'));
    expect(controller.text, isNot('0'));
    await correctAndSave(t, e);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
      'B3-R3-T4 other field autosave excludes invalid numeric raw from B3-2 projection',
      (t) async {
    await mount(t);
    final e = editor(t);
    await acceptInvalid(t, e, 'invalid-number');
    await reveal(t, field('comment'));
    await t.enterText(field('comment'), 'legal-comment');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(access.attempts, hasLength(1));
    final projected = jsonDecode(access.attempts.single.expectedRawEntries);
    expect(projected, [
      {'comment': 'legal-comment', 'constant': true, 'order': 0}
    ]);
    expect(
        access.attempts.single.expectedRawEntries, isNot(contains('invalid')));
    expect((await read()).value(0, 'order'), 0);
    expect((await read()).value(0, 'comment'), 'legal-comment');
    expect(e.dirty, false);
    expect(e.hasUnstoredInput, true);
    await reveal(t, field('order'));
    invalid(t, e, 'invalid-number');
    await t.enterText(field('order'), '3');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(access.attempts, hasLength(2));
    expect((await read()).value(0, 'order'), 3);
    expect(e.invalidNumericInputs, isEmpty);
    expect(e.errors, isEmpty);
    final corrected =
        (jsonDecode(access.attempts.last.expectedRawEntries) as List).single;
    expect(corrected['order'], isA<int>());
    expect(corrected['order'], 3);
    expect(corrected['comment'], 'legal-comment');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
      'B3-R3-T5 empty raw buffer survives rebuild cancel resync without edit versions',
      (t) async {
    await mount(t);
    final e = editor(t);
    final page = t.state(find.byType(WorldbookEntryEditorPage));
    await acceptInvalid(t, e, '');
    final stable = snapshot(e);
    await t.pump();
    expect(snapshot(e), stable);
    await back(t);
    await cancel(t, e, page);
    invalid(t, e, '');
    expect(local(t).selection.baseOffset, inInclusiveRange(0, 0));
    expect(local(t).selection.extentOffset, inInclusiveRange(0, 0));
    expect(local(t).value.composing, TextRange.empty);
    // Correction to the same valid value still clears buffer/error, no history.
    await t.enterText(field('order'), '0');
    await t.pump();
    expect(e.invalidNumericInputs, isEmpty);
    expect(e.errors, isEmpty);
    expect(e.draftRevision, 0);
    expect(e.inputRevision, 0);
    expect(e.canUndo, false);
    expect(e.canRedo, false);
    expect(e.hasUnstoredInput, false);
    await t.pump(const Duration(seconds: 1));
    expect(access.attempts, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
      'B3-R3-T5 undo and redo clear invalid buffers without recording raw history',
      (t) async {
    await mount(t);
    final e = editor(t);
    await t.enterText(field('order'), '2');
    await t.pump();
    await t.enterText(field('order'), '  bad raw  ');
    await t.pump();
    expect(e.invalidNumericInputs['order'], '  bad raw  ');
    expect(e.draftRevision, 1);
    expect(e.value('order'), 2);
    e.undo();
    await t.pump();
    expect(e.invalidNumericInputs, isEmpty);
    expect(e.errors, isEmpty);
    expect(local(t).text, '0');
    expect(e.canUndo, false);
    expect(e.canRedo, true);
    await t.enterText(field('order'), '');
    await t.pump();
    expect(e.invalidNumericInputs.containsKey('order'), true);
    expect(e.canRedo, true);
    e.redo();
    await t.pump();
    expect(e.invalidNumericInputs, isEmpty);
    expect(e.errors, isEmpty);
    expect(local(t).text, '2');
    expect(e.canRedo, false);
    expect(e.draftRevision, 3);
    expect(e.inputRevision, 2);
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(access.attempts, hasLength(1));
    expect((await read()).value(0, 'order'), 2);
    expect(
        access.attempts.single.expectedRawEntries, isNot(contains('bad raw')));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
      'B3-R3-T5 new controller starts empty and typed change or clear-error removes buffer',
      (t) async {
    await mount(t);
    final e = editor(t);
    await acceptInvalid(t, e, 'invalid-number');
    // A separate session is checked for initialization only; all cancel/fix
    // paths above remain on the original State/controller.
    final fresh = EntryEditorController(book, index: 0);
    expect(fresh.invalidNumericInputs, isEmpty);
    expect(fresh.errors, isEmpty);
    expect(fresh.numericInputText('order', defaultValue: 0), '0');
    fresh.dispose();
    // Existing non-page typed change path must not leave an orphan buffer.
    expect(e.change('order', 0), true);
    await t.pump();
    expect(e.invalidNumericInputs, isEmpty);
    expect(e.errors, isEmpty);
    expect(local(t).text, '0');
    await t.enterText(field('order'), '');
    await t.pump();
    e.invalid('order', null);
    await t.pump();
    expect(e.invalidNumericInputs, isEmpty);
    expect(e.errors, isEmpty);
    expect(local(t).text, '0');
    expect(e.draftRevision, 0);
    expect(access.attempts, isEmpty);
    await t.pumpWidget(const SizedBox());
  });
}
