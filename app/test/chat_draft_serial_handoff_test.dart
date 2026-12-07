import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_file_store.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_recovery_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_verified_draft_store.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/chat/chat_recovery_identity.dart';
import 'package:muse_app/core/engine.dart';
import 'support/session_isolation_fixture.dart';

class ObservedDraftStore implements ChatDraftStore {
  final ChatDraftStore inner;
  bool reject = false;
  bool fail = false;
  final tickets = <Completer<ChatDraftSaveOutcome>>[];
  bool holdReceipts = false;
  Completer<void>? loadEntered;
  Completer<void>? loading;
  ChatDraftScope? heldScope;
  final receipts = <ChatDraftSaveOutcome>[];
  ObservedDraftStore(this.inner);
  @override
  Future<ChatDraftLoad> load(ChatDraftScope scope) async {
    if (scope == heldScope) {
      if (loadEntered?.isCompleted == false) loadEntered!.complete();
      await loading?.future;
    }
    return inner.load(scope);
  }

  @override
  Future<ChatDraftSaveOutcome> save(ChatDraftRecord record) async {
    if (fail) throw const FileSystemException('injected');
    final result =
        reject ? ChatDraftSaveOutcome.superseded : await inner.save(record);
    if (holdReceipts) {
      final ticket = Completer<ChatDraftSaveOutcome>();
      tickets.add(ticket);
      return ticket.future;
    }
    receipts.add(result);
    return result;
  }

  @override
  Future<void> clear(ChatDraftScope scope, {required int serial}) =>
      inner.clear(scope, serial: serial);
  @override
  Future<void> clearSession(String id, {required int serial}) =>
      inner.clearSession(id, serial: serial);
  @override
  Future<void> clearCard(String id, {required int serial}) =>
      inner.clearCard(id, serial: serial);
  @override
  Future<void> clearAll() => inner.clearAll();
  @override
  Future<void> flush() => inner.flush();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ApiClient api;
  late String card, sid, lineB;
  final workspaces = <ChatWorkspace>[];
  late ObservedDraftStore store;
  FormalDraftScope scope([String line = 'main']) =>
      FormalDraftScope(sessionId: sid, storyLineId: line);
  ChatDraftRecord record(ChatDraftScope s, int serial, String text) =>
      ChatDraftRecord(
          scope: s, text: text, editSerial: serial, updatedAt: DateTime.now());
  Future<ChatWorkspace> open(
      {bool preview = false,
      Future<void> Function(String, String)? command}) async {
    final w = preview
        ? await ChatWorkspace.prepare(api, card,
            versionHistory: MessageVersionHistory(Engine.instance.db),
            draftStore: store)
        : await ChatWorkspace.open(api, sid, [card],
            versionHistory: MessageVersionHistory(Engine.instance.db),
            draftStore: store,
            switchLineCommand: command);
    workspaces.add(w);
    return w;
  }

  Future<void> persist(ChatWorkspace w, String text) async {
    w.updateDraft(text);
    w.suspend();
    await store.flush();
    await Future<void>.delayed(Duration.zero);
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('m27r1-test-');
    await Engine.initForTesting();
    api = legacyChatApi(Engine.instance.db);
    card = (await api
            .createCard({'name': 'R1 synthetic', 'first_mes': 'Opening'}))['id']
        as String;
    sid = (await api.createSession(mode: 'single', memberIds: [card])).id;
    lineB = await api.createStoryLineInSession(sid, 'B');
    store = ObservedDraftStore(MemoryChatDraftStore());
  });
  tearDown(() async {
    for (final w in workspaces) {
      w.dispose();
    }
    workspaces.clear();
    await store.flush();
    await Engine.instance.db.close();
    Engine.reset();
    await dir.delete(recursive: true);
  });
  for (final kind in ['memory', 'file', 'verified']) {
    test('$kind clear/reopen first edit is committed and durable', () async {
      ChatDraftStore inner = kind == 'memory'
          ? MemoryChatDraftStore()
          : ChatDraftFileStore('${dir.path}/drafts');
      if (kind == 'verified') {
        inner = ChatVerifiedDraftStore(
            inner,
            ChatRecoveryStore('${dir.path}/recovery'),
            ChatRecoveryIdentity(Engine.instance.db),
            directoryPath: '${dir.path}/drafts');
      }
      store = ObservedDraftStore(inner);
      final a = await open();
      await persist(a, 'first');
      await a.resume();
      await persist(a, '');
      a.dispose();
      await store.flush();
      expect((await store.load(scope())).record, isNull);
      final b = await open();
      await persist(b, 'second');
      expect(store.receipts.last, ChatDraftSaveOutcome.committed);
      expect((await store.load(scope())).record?.text, 'second');
    });
    test('$kind stale clear cannot delete a newer actual record', () async {
      store = ObservedDraftStore(kind == 'memory'
          ? MemoryChatDraftStore()
          : ChatDraftFileStore('${dir.path}/drafts'));
      await store.save(record(scope(), 10, 'new'));
      await store.clear(scope(), serial: 2);
      expect((await store.load(scope())).record?.text, 'new');
      await store.clear(scope(), serial: 11);
      expect((await store.load(scope())).record, isNull);
      expect(await store.save(record(scope(), 10, 'old')),
          ChatDraftSaveOutcome.superseded);
    });
  }
  test('preview cleared high watermark carries into first edit', () async {
    final s = PreviewDraftScope(cardId: card);
    await store.clear(s, serial: 5000);
    final w = await open(preview: true);
    await persist(w, 'preview after clear');
    expect(store.receipts.last, ChatDraftSaveOutcome.committed);
    expect((await store.load(s)).record?.text, w.draft);
  });
  test('old owner dispose after new owner save cannot erase new draft',
      () async {
    final a = await open();
    await persist(a, 'first');
    await a.resume();
    a.updateDraft('');
    await store.flush();
    final b = await open();
    await persist(b, 'new owner');
    a.updateDraft('stale owner');
    a.dispose();
    await store.flush();
    expect((await store.load(scope())).record?.text, 'new owner');
  });
  test('current superseded is visible and retains input', () async {
    final w = await open();
    store.reject = true;
    await persist(w, 'unsaved');
    expect(w.draft, 'unsaved');
    expect(w.draftSaveFailed, isTrue);
  });
  test('superseded blocks explicit switch before database command', () async {
    var calls = 0;
    final w = await open(command: (s, l) async {
      calls++;
      await api.switchStoryLineInSession(s, l);
    });
    w.updateDraft('unconfirmed');
    store.reject = true;
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.draftFailed);
    expect(calls, 0);
    expect((await api.getStoryLineState(sid)).currentId, 'main');
    expect(w.draft, 'unconfirmed');
  });
  test('repeated reopen inherits high session watermark without resetting it',
      () async {
    await store.clearSession(sid, serial: 9000);
    for (var i = 0; i < 5; i++) {
      final w = await open();
      await persist(w, 'iteration $i');
      expect(store.receipts.last, ChatDraftSaveOutcome.committed);
      expect((await store.load(scope())).record?.text, 'iteration $i');
      expect(w.chat!.draftRevision, greaterThan(9000));
      await w.resume();
      await persist(w, '');
      w.dispose();
      await store.flush();
    }
    expect(await store.save(record(scope(), 9000, 'stale')),
        ChatDraftSaveOutcome.superseded);
  });
  test('fresh file store restores saved serial and protects from low clear',
      () async {
    final path = '${dir.path}/cold';
    final before = ChatDraftFileStore(path);
    await before.save(record(scope(), 8000, 'before cold'));
    final fresh = ChatDraftFileStore(path);
    await fresh.clear(scope(), serial: 2);
    store = ObservedDraftStore(fresh);
    final w = await open();
    expect(w.draft, 'before cold');
    await persist(w, 'first edit after cold');
    expect(store.receipts.last, ChatDraftSaveOutcome.committed);
    final raw = await File('$path/formal-$sid-main.json').readAsString();
    expect(raw, contains('first edit after cold'));
    expect((await store.load(scope())).record!.editSerial, greaterThan(8000));
  });
  test('A B A adoption carries empty target floor and keeps scopes isolated',
      () async {
    await store.clear(scope(lineB), serial: 4000);
    final w = await open();
    await persist(w, 'same text');
    await w.resume();
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.done);
    expect(w.draft, '');
    await persist(w, 'same text');
    await w.resume();
    expect(
        (await store.load(scope(lineB))).record!.editSerial, greaterThan(4000));
    for (var i = 0; i < 3; i++) {
      expect(await w.switchStoryLine('main'), ChatLineSwitchResult.done);
      expect(w.draft, 'same text');
      expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.done);
      expect(w.draft, 'same text');
    }
    await store.clear(scope(), serial: 2);
    expect((await store.load(scope(lineB))).record?.text, 'same text');
  });
  test('target load gates editing until serial handoff is complete', () async {
    final w = await open();
    await store.clear(scope(lineB), serial: 10000);
    store.heldScope = scope(lineB);
    store.loading = Completer<void>();
    store.loadEntered = Completer<void>();
    final switching = w.switchStoryLine(lineB);
    await store.loadEntered!.future;
    expect(w.draftLoading, isTrue);
    w.updateDraft('forbidden while loading');
    w.suspend();
    expect(w.draft, isEmpty);
    store.loading!.complete();
    expect(await switching, ChatLineSwitchResult.done);
    await w.resume();
    await persist(w, 'first allowed edit');
    expect((await store.load(scope(lineB))).record?.text, 'first allowed edit');
    expect(store.receipts.last, ChatDraftSaveOutcome.committed);
  });
  test('claim during old dispose drains its last undebounced input', () async {
    final a = await open();
    a.updateDraft('not yet debounced');
    final b = await open();
    expect(b.draft, 'not yet debounced');
    a.updateDraft('must be ignored');
    await persist(b, 'owned by B');
    a.dispose();
    await store.flush();
    expect((await store.load(scope())).record?.text, 'owned by B');
  });
  test('old superseded after newer committed does not mark failure', () async {
    final w = await open();
    store.holdReceipts = true;
    await persist(w, 'version A');
    await w.resume();
    await persist(w, 'version B');
    store.tickets[1].complete(ChatDraftSaveOutcome.committed);
    await Future<void>.delayed(Duration.zero);
    store.tickets[0].complete(ChatDraftSaveOutcome.superseded);
    await Future<void>.delayed(Duration.zero);
    expect(w.draftSaveFailed, isFalse);
    expect((await store.load(scope())).record?.text, 'version B');
    store.holdReceipts = false;
  });
  test('same scope same text after intervening edit has a new text version',
      () async {
    final w = await open();
    store.holdReceipts = true;
    await persist(w, 'A');
    await w.resume();
    w.updateDraft('B');
    w.updateDraft('A');
    store.tickets[0].completeError(const FileSystemException('old receipt'));
    await Future<void>.delayed(Duration.zero);
    expect(w.draftSaveFailed, isFalse);
    await persist(w, 'A');
    store.tickets[1].complete(ChatDraftSaveOutcome.superseded);
    await Future<void>.delayed(Duration.zero);
    expect(w.draftSaveFailed, isTrue);
    store.holdReceipts = false;
  });
  test('same text in different scope ignores old failure', () async {
    final w = await open();
    store.holdReceipts = true;
    await persist(w, 'identical');
    await w.resume();
    store.holdReceipts = false;
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.done);
    await persist(w, 'identical');
    store.tickets[0].completeError(const FileSystemException('old scope'));
    await Future<void>.delayed(Duration.zero);
    expect(w.draftSaveFailed, isFalse);
  });
  test('selection-only revisions do not invalidate a confirmed text receipt',
      () async {
    final w = await open();
    store.holdReceipts = true;
    await persist(w, 'confirmed text');
    w.noteDraftInteraction(selectionBase: 1, selectionExtent: 2);
    store.tickets.single.complete(ChatDraftSaveOutcome.committed);
    await Future<void>.delayed(Duration.zero);
    expect(w.draftSaveFailed, isFalse);
    expect((await store.load(scope())).record?.text, 'confirmed text');
    store.holdReceipts = false;
  });
  test('old failed receipt after ownership transfer never notifies new owner',
      () async {
    final a = await open();
    store.holdReceipts = true;
    await persist(a, 'A');
    // The fake holds acknowledgement only; the actual write is already durable.
    store.holdReceipts = false;
    final b = await open();
    var changes = 0;
    b.addListener(() {
      changes++;
    });
    store.tickets.single.completeError(const FileSystemException('retired'));
    await Future<void>.delayed(Duration.zero);
    expect(changes, 0);
    expect(b.draftSaveFailed, isFalse);
  });
  test('IO failure blocks switch with zero writes', () async {
    var calls = 0;
    final w = await open(command: (s, l) async {
      calls++;
    });
    w.updateDraft('retain');
    store.fail = true;
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.draftFailed);
    expect(calls, 0);
    expect(w.draft, 'retain');
    expect(w.draftSaveFailed, isTrue);
    store.fail = false;
  });
  test('observer migration rejects superseded and retains original input',
      () async {
    final w = await open();
    w.updateDraft('retain observer draft');
    store.reject = true;
    await api.switchStoryLineInSession(sid, lineB);
    await w.chat!.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(w.recoveryBlocked, isTrue);
    expect(w.draft, 'retain observer draft');
    expect(w.draftSaveFailed, isTrue);
  });
  test('valid empty clear is independently verified before switch', () async {
    final w = await open();
    await store.save(record(scope(), 9999, 'newer external record'));
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.draftFailed);
    expect((await api.getStoryLineState(sid)).currentId, 'main');
    expect((await store.load(scope())).record?.text, 'newer external record');
  });
  test('unrelated scopes and management clears preserve existing authority',
      () async {
    final p = PreviewDraftScope(cardId: card);
    const other = FormalDraftScope(sessionId: 'other', storyLineId: 'main');
    await Future.wait([
      store.save(record(scope(), 5, 'formal')),
      store.save(record(p, 5, 'preview')),
      store.save(record(other, 5, 'other'))
    ]);
    await store.clearCard(card, serial: 9);
    expect((await store.load(p)).record, isNull);
    expect((await store.load(scope())).record?.text, 'formal');
    await store.clearSession(sid, serial: 9);
    expect((await store.load(scope())).record, isNull);
    expect((await store.load(other)).record?.text, 'other');
    await store.clearAll();
    expect((await store.load(other)).record, isNull);
    expect(await store.save(record(scope(), 1, 'new generation')),
        ChatDraftSaveOutcome.committed);
  });
  test('same workspace reclaim ignores receipt from its previous ownership',
      () async {
    final a = await open();
    store.holdReceipts = true;
    await persist(a, 'identical');
    store.holdReceipts = false;
    final b = await open();
    expect(b.draft, 'identical');
    await a.activateDraftOwnership();
    expect(a.draft, 'identical');
    store.tickets.single
        .completeError(const FileSystemException('previous ownership'));
    await Future<void>.delayed(Duration.zero);
    expect(a.draftSaveFailed, isFalse);
    expect((await store.load(scope())).record?.text, 'identical');
  });
  test('retired preview cannot change frozen-selection recovery intent',
      () async {
    final id = (await api.createCard({
      'name': 'Preview owner',
      'first_mes': 'A',
      'alternate_greetings': ['B']
    }))['id'] as String;
    final a = await ChatWorkspace.prepare(api, id,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        draftStore: store);
    final b = await ChatWorkspace.prepare(api, id,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        draftStore: store);
    workspaces.addAll([a, b]);
    expect(a.preview!.openings.length, 2);
    a.selectOpening(1);
    expect(a.preview!.index, 0);
    expect(a.canChangeOpening, isFalse);
    b.selectOpening(1);
    expect(b.preview!.index, 1);
  });
}
