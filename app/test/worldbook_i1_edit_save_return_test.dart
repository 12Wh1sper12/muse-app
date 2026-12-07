import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/worldbook_entry_editor.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/library/resource_library_page.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/worldbooks/worldbook_detail_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_entry_editor_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_management_page.dart';

class I1Access extends EntryEditingAccess {
  I1Access(super.api);
  final commits = <WorldbookEntryAttempt>[];
  final receipts = <WorldbookEntryReceipt>[];
  final inspects = <String>[];
  final intents = <String>[];
  final reconciles = <WorldbookEntryAttempt>[];
  Completer<void>? gate;
  bool throwBeforeWrite = false;
  bool returnUncertainAfterWrite = false;

  @override
  Future<WorldbookEntryDocument> inspect(
      WorldbookManagementScope scope, String id) async {
    inspects.add(id);
    return super.inspect(scope, id);
  }

  @override
  WorldbookEntryAttempt prepare(WorldbookEntryDocument base, String intent,
      WorldbookEntryMutation mutation) {
    intents.add(intent);
    return super.prepare(base, intent, mutation);
  }

  @override
  Future<WorldbookEntryReceipt> commit(WorldbookEntryAttempt attempt) async {
    commits.add(attempt);
    await gate?.future;
    if (throwBeforeWrite) throw StateError('synthetic commit failure');
    final receipt = await super.commit(attempt);
    final result = returnUncertainAfterWrite
        ? const WorldbookEntryReceipt(WorldbookEntryStatus.uncertain)
        : receipt;
    receipts.add(result);
    return result;
  }

  @override
  Future<WorldbookEntryReconciliation> reconcile(
      WorldbookEntryAttempt attempt) async {
    reconciles.add(attempt);
    return super.reconcile(attempt);
  }
}

Map<String, Object?> entryMap(String raw, int index) =>
    (jsonDecode(raw) as List<dynamic>)[index] as Map<String, Object?>;

Set<String> changedKeys(
        Map<String, Object?> before, Map<String, Object?> after) =>
    {
      for (final key in {...before.keys, ...after.keys})
        if (!before.containsKey(key) ||
            !after.containsKey(key) ||
            jsonEncode(before[key]) != jsonEncode(after[key]))
          key
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late String bookId;
  late I1Access access;
  late EntryBookController heldBook;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
    access = I1Access(api);
    bookId = await api.createManagedWorldbook(
        scope: const WorldbookManagementScope.global(), name: 'I1 组合书');
    await (db.update(db.worldbooks)..where((w) => w.id.equals(bookId))).write(
        const WorldbooksCompanion(
            entries: Value(
                '[{"comment":"旧标题","content":"旧正文","constant":true,"enabled":true}]')));
    heldBook = EntryBookController.acquire(
        api, const WorldbookManagementScope.global(), bookId,
        access: access);
    await heldBook.load();
  });

  tearDown(() async {
    heldBook.release();
    await db.close();
  });

  // Bounded frame settling: a few unconditional frames, then stop as soon as
  // no frame is scheduled. Settling stays explicitly bounded.
  Future<void> settleFrames(WidgetTester t, {int maxFrames = 40}) async {
    for (var i = 0; i < maxFrames; i++) {
      await t.pump(const Duration(milliseconds: 16));
      if (i >= 2 && !t.binding.hasScheduledFrame) break;
    }
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    if (finder.evaluate().isEmpty &&
        find.byType(ListView).evaluate().isNotEmpty) {
      await t.scrollUntilVisible(finder, 200,
          scrollable: find.byType(Scrollable).last);
    }
    await t.ensureVisible(finder.last);
    await t.tap(finder.last);
    await settleFrames(t);
  }

  Future<void> openFormalEditor(WidgetTester t) async {
    await t.pumpWidget(
        MaterialApp(theme: museTheme(), home: ResourceLibraryPage(api: api)));
    await settleFrames(t);
    await tap(t, find.byKey(const Key('resources-worldbooks')));
    await tap(t, find.byKey(Key('worldbook-$bookId')));
    await tap(t, find.byKey(const Key('entry-row-0')));
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
  }

  Finder field(String name) => find.descendant(
      of: find.byKey(Key('entry-field-$name')),
      matching: find.byType(TextField));

  Future<void> leaveEditor(WidgetTester t) async {
    await t.tap(find.byType(BackButton));
    await settleFrames(t);
  }

  testWidgets(
      'I1 formal library to editor autosaves one patch, returns safely, and reopens DB value',
      (t) async {
    await openFormalEditor(t);
    final tokenBefore = heldBook.document!.token;
    final baseName = heldBook.document!.name;
    // Nothing is committed before the 550ms debounce fires.
    await t.enterText(field('comment'), '新标题');
    await t.pump();
    expect(access.commits, isEmpty);
    await t.pump(const Duration(milliseconds: 549));
    expect(access.commits, isEmpty);
    await t.pump(const Duration(milliseconds: 1));
    await settleFrames(t);
    // Exactly one commit, carrying a single-field patch on the expected base.
    expect(access.commits, hasLength(1));
    expect(access.intents, hasLength(1));
    final attempt = access.commits.single;
    expect(attempt.intentId, isNotEmpty);
    expect(attempt.base.token, tokenBefore);
    expect(attempt.expectedToken, isNot(tokenBefore));
    final before = entryMap(attempt.base.rawEntries, 0);
    final after = entryMap(attempt.expectedRawEntries, 0);
    expect(changedKeys(before, after), {'comment'});
    expect(after['comment'], '新标题');
    expect(after['content'], before['content']);
    expect(after['constant'], before['constant']);
    expect(after['enabled'], before['enabled']);
    final receipt = access.receipts.single;
    expect(receipt.status, WorldbookEntryStatus.saved);
    expect(receipt.committed, isNotNull);
    expect(receipt.committed!.name, baseName);
    expect(receipt.latest, isNotNull);
    expect(heldBook.state, EntryEditorState.clean);
    expect(heldBook.document!.value(0, 'comment'), '新标题');
    await leaveEditor(t);
    expect(find.byType(WorldbookDetailPage), findsOneWidget);
    await t.binding.handlePopRoute();
    await settleFrames(t);
    expect(find.byType(WorldbookManagementPage), findsOneWidget);
    await tap(t, find.byKey(Key('worldbook-$bookId')));
    await tap(t, find.byKey(const Key('entry-row-0')));
    expect(find.text('新标题'), findsOneWidget);
    expect(access.inspects, contains(bookId));
    final persisted = await api.inspectManagedWorldbookEntries(
        scope: const WorldbookManagementScope.global(), bookId: bookId);
    expect(persisted.value(0, 'comment'), '新标题');
  });

  testWidgets(
      'I1 return during a pending commit stays frozen without leaving, then completes after the receipt',
      (t) async {
    await openFormalEditor(t);
    access.gate = Completer<void>();
    await t.enterText(field('comment'), '待定草稿');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    expect(access.commits, hasLength(1));
    expect(heldBook.state, EntryEditorState.saving);
    expect(heldBook.busy, isTrue);
    // Real Back while the commit is still pending: the page must not leave
    // silently, must not offer discard yet, and must keep the draft visible.
    await t.tap(find.byType(BackButton));
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    expect(find.text('保留草稿还是离开？'), findsNothing);
    expect(find.text('正在安全离开，编辑已暂停…'), findsOneWidget);
    expect(find.text('待定草稿'), findsOneWidget);
    final pending = await api.inspectManagedWorldbookEntries(
        scope: const WorldbookManagementScope.global(), bookId: bookId);
    expect(pending.value(0, 'comment'), '旧标题');
    // The receipt lands late (after the leave attempt began) and succeeds.
    access.gate!.complete();
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    expect(find.byType(WorldbookDetailPage), findsOneWidget);
    expect(find.text('保留草稿还是离开？'), findsNothing);
    expect(heldBook.state, EntryEditorState.clean);
    expect(access.receipts.single.status, WorldbookEntryStatus.saved);
    final done = await api.inspectManagedWorldbookEntries(
        scope: const WorldbookManagementScope.global(), bookId: bookId);
    expect(done.value(0, 'comment'), '待定草稿');
  });

  testWidgets(
      'I1 failed save keeps draft and state on cancel and leaves only on explicit discard',
      (t) async {
    access.throwBeforeWrite = true;
    await openFormalEditor(t);
    await t.enterText(field('comment'), '失败草稿');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    expect(heldBook.state, EntryEditorState.uncertain);
    expect(access.commits, hasLength(1));
    await leaveEditor(t);
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    expect(find.text('保留草稿还是离开？'), findsOneWidget);
    expect(find.byKey(const Key('entry-discard-leave')), findsOneWidget);
    // Retain path: cancelling keeps the editor, the draft, and the state.
    await t.tap(find.text('取消'));
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    expect(find.text('失败草稿'), findsOneWidget);
    expect(heldBook.state, EntryEditorState.uncertain);
    // Discard path: a second Back only leaves after the explicit choice.
    await leaveEditor(t);
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    expect(find.text('保留草稿还是离开？'), findsOneWidget);
    await t.tap(find.byKey(const Key('entry-discard-leave')));
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    final persisted = await api.inspectManagedWorldbookEntries(
        scope: const WorldbookManagementScope.global(), bookId: bookId);
    expect(persisted.value(0, 'comment'), '旧标题');
  });

  testWidgets(
      'I1 CAS conflict keeps old draft and base and blocks silent latest adoption',
      (t) async {
    await openFormalEditor(t);
    final tokenBefore = heldBook.document!.token;
    await t.enterText(field('comment'), '本地草稿');
    // The formal API observes an external token change before the autosave.
    await (db.update(db.worldbooks)..where((w) => w.id.equals(bookId))).write(
        const WorldbooksCompanion(
            entries: Value(
                '[{"comment":"外部新值","content":"旧正文","constant":true,"enabled":true}]')));
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    // The late receipt is a real conflict, not just "not clean".
    expect(access.commits, hasLength(1));
    expect(access.receipts.single.status, WorldbookEntryStatus.conflict);
    expect(heldBook.state, EntryEditorState.conflict);
    // The base was not swapped and never silently adopted the latest value.
    expect(heldBook.document!.token, tokenBefore);
    expect(heldBook.document!.value(0, 'comment'), '旧标题');
    expect(find.text('外部新值'), findsNothing);
    expect(find.text('本地草稿'), findsOneWidget);
    // The external database value was not overwritten by the rejected commit.
    final external = await api.inspectManagedWorldbookEntries(
        scope: const WorldbookManagementScope.global(), bookId: bookId);
    expect(external.value(0, 'comment'), '外部新值');
    // Leaving is blocked: the dialog offers retain/discard and cancelling
    // keeps both the page and the draft.
    await leaveEditor(t);
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    expect(find.text('保留草稿还是离开？'), findsOneWidget);
    await t.tap(find.text('取消'));
    await settleFrames(t);
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    expect(find.text('本地草稿'), findsOneWidget);
    expect(heldBook.state, EntryEditorState.conflict);
  });

  testWidgets(
      'I1 write-after-commit uncertain exposes read-only verification and no replay',
      (t) async {
    access.returnUncertainAfterWrite = true;
    await openFormalEditor(t);
    await t.enterText(field('comment'), '已写入但回执未知');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    expect(access.commits, hasLength(1));
    expect(access.receipts.single.status, WorldbookEntryStatus.uncertain);
    expect(heldBook.state, EntryEditorState.uncertain);
    // The uncertain branch still shows the actual database result: the write
    // did land even though the receipt claims an unknown outcome.
    final landed = await api.inspectManagedWorldbookEntries(
        scope: const WorldbookManagementScope.global(), bookId: bookId);
    expect(landed.value(0, 'comment'), '已写入但回执未知');
    // Read-only verification runs through the formal page control.
    await tap(t, find.text('只读核实结果'));
    await settleFrames(t);
    expect(find.textContaining('当前与本次预期一致'), findsOneWidget);
    expect(heldBook.reconciliation, WorldbookEntryReconcileState.expectedPresent);
    expect(heldBook.latestPreview!.value(0, 'comment'), '已写入但回执未知');
    expect(access.reconciles, hasLength(1));
    // Verification never replays: the commit count stays at one, even though
    // the draft is still dirty and further debounce windows elapse.
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    expect(access.commits, hasLength(1));
    expect(heldBook.state, EntryEditorState.uncertain);
  });

  testWidgets(
      'I1 reentry rebuilds a fresh base so the next commit uses the new token',
      (t) async {
    await openFormalEditor(t);
    await t.enterText(field('comment'), '第一版');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    expect(heldBook.state, EntryEditorState.clean);
    final firstToken = access.receipts.single.committed!.token;
    await leaveEditor(t);
    await t.binding.handlePopRoute();
    await settleFrames(t);
    await tap(t, find.byKey(Key('worldbook-$bookId')));
    await tap(t, find.byKey(const Key('entry-row-0')));
    expect(find.text('第一版'), findsOneWidget);
    // The reentered editor drafts against a fresh base: the second commit
    // carries the post-save token, not the token from before the first save.
    await t.enterText(field('comment'), '第二版');
    await t.pump(const Duration(milliseconds: 550));
    await settleFrames(t);
    expect(access.commits, hasLength(2));
    expect(access.commits[0].intentId, isNot(access.commits[1].intentId));
    expect(access.commits[1].base.token, firstToken);
    expect(access.commits[1].base.token, isNot(access.commits[0].base.token));
    expect(access.receipts.last.status, WorldbookEntryStatus.saved);
    expect(heldBook.state, EntryEditorState.clean);
    final persisted = await api.inspectManagedWorldbookEntries(
        scope: const WorldbookManagementScope.global(), bookId: bookId);
    expect(persisted.value(0, 'comment'), '第二版');
  });
}
