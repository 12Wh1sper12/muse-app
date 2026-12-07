import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_file_store.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/application/chat_configuration.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/chat/chat_configuration_sheet.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'chat_draft_serial_handoff_test.dart' show ObservedDraftStore;
import 'support/session_isolation_fixture.dart';

class OwnerProbeStore extends ObservedDraftStore {
  int clears = 0, loads = 0;
  final saves = <ChatDraftRecord>[];
  OwnerProbeStore(super.inner);
  @override
  Future<ChatDraftLoad> load(ChatDraftScope scope) {
    loads++;
    return super.load(scope);
  }

  @override
  Future<ChatDraftSaveOutcome> save(ChatDraftRecord record) {
    saves.add(record);
    return super.save(record);
  }

  @override
  Future<void> clear(ChatDraftScope scope, {required int serial}) {
    clears++;
    return super.clear(scope, serial: serial);
  }
}

class RecheckGateway extends ApiChatGateway {
  bool failHistory = false;
  Completer<void>? entered, release;
  RecheckGateway(super.api);
  @override
  Future<ChatHistory> loadHistory(String sid, String line) async {
    if (failHistory) throw const SocketException('synthetic history fault');
    final gate = release;
    if (gate != null) {
      entered!.complete();
      await gate.future;
      release = null;
    }
    return super.loadHistory(sid, line);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late ApiClient api;
  late String card, sid, lineB;
  late OwnerProbeStore store;
  final workspaces = <ChatWorkspace>[];
  final writes = <({String session, String line})>[];
  late GlobalKey<NavigatorState> nav;
  FormalDraftScope getScope() =>
      FormalDraftScope(sessionId: sid, storyLineId: 'main');
  Future<ChatWorkspace> open({bool memory = false}) async {
    if (memory) store = OwnerProbeStore(MemoryChatDraftStore());
    final w = await ChatWorkspace.open(api, sid, [card],
        versionHistory: MessageVersionHistory(Engine.instance.db),
        draftStore: store, switchLineCommand: (session, line) async {
      writes.add((session: session, line: line));
      await api.switchStoryLineInSession(session, line);
    });
    workspaces.add(w);
    return w;
  }

  Future<void> persist(ChatWorkspace w, String text) async {
    w.updateDraft(text);
    w.suspend();
    await store.flush();
    await w.resume();
    await Future<void>.delayed(Duration.zero);
    expect(store.receipts.last, ChatDraftSaveOutcome.committed);
  }

  void ledger(String event, ChatWorkspace a, ChatWorkspace b) {
    // Synthetic fixtures only. No real user draft text is logged.
    // ignore: avoid_print
    print('F1_OWNER ${jsonEncode({
          'event': event,
          'a_read_only': a.draftReadOnly,
          'b_read_only': b.draftReadOnly,
          'a_can_switch': a.canSwitchStoryLine,
          'a_can_configure': a.canConfigure,
          'writes': writes.length
        })}');
  }

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secure, (_) async => null);
    dir = await Directory.systemTemp.createTemp('m27r1f1-');
    await Engine.initForTesting(filePath: '${dir.path}/synthetic.db');
    api = legacyChatApi(Engine.instance.db);
    card = (await api.createCard(
        {'name': 'F1 owner fixture', 'first_mes': 'Opening'}))['id'] as String;
    sid = (await api.createSession(mode: 'single', memberIds: [card])).id;
    lineB = await api.createStoryLineInSession(sid, 'B');
    store = OwnerProbeStore(ChatDraftFileStore('${dir.path}/drafts'));
    writes.clear();
    nav = GlobalKey<NavigatorState>();
  });
  tearDown(() async {
    for (final w in workspaces) {
      w.dispose();
    }
    workspaces.clear();
    await store.flush();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await Engine.instance.db.close();
    Engine.reset();
    await dir.delete(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secure, null);
  });
  test('retired A direct switch cannot reclaim from foreground B', () async {
    final a = await open();
    final b = await open();
    expect(a.draftOwnership.owner, same(b));
    expect(a.draftOwnership.retired, isTrue);
    expect(b.draftOwnership.owner, same(b));
    expect(a.draftReadOnly, isTrue);
    expect(b.draftReadOnly, isFalse);
    await persist(b, 'B confirmed');
    final bOwner = b.draftOwnership;
    final operations = (store.loads, store.saves.length, store.clears);
    expect(b.chat!.state.foreground, isTrue);
    final outcome = await a.switchStoryLine(lineB);
    ledger('after_stale_direct_switch', a, b);
    expect(outcome, ChatLineSwitchResult.notAllowed);
    expect(a.draftOwnership.owner, same(b));
    expect(b.draftOwnership, bOwner);
    expect((store.loads, store.saves.length, store.clears), operations);
    expect(writes, isEmpty);
    expect(a.draftReadOnly, isTrue);
    expect(b.draftReadOnly, isFalse);
    expect(b.draftOwnership.owner, same(b));
    expect(a.draftOwnership.retired, isTrue);
    expect((await api.getStoryLineState(sid)).currentId, 'main');
    expect((await store.load(getScope())).record?.text, 'B confirmed');
    await persist(b, 'B remains editable');
    expect((await store.load(getScope())).record?.text, 'B remains editable');
  });
  test('retired configuration entry is denied without disturbing B', () async {
    final a = await open();
    final b = await open();
    await persist(b, 'B config protected');
    final editor = await a.openConfiguration(worldbooksOnly: true);
    if (editor != null) {
      await editor.load();
      await editor.close();
    }
    ledger('after_stale_configuration', a, b);
    expect(editor, isNull);
    expect(a.canConfigure, isFalse);
    expect(b.draftReadOnly, isFalse);
    expect(b.draftOwnership.owner, same(b));
    expect(writes, isEmpty);
    expect((await store.load(getScope())).record?.text, 'B config protected');
  });
  Future<void> settle(WidgetTester t, [bool Function()? done]) async {
    final elapsed = Stopwatch()..start();
    do {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)));
      await t.pump(const Duration(milliseconds: 20));
      if (done?.call() ?? !t.binding.hasScheduledFrame) return;
    } while (elapsed.elapsed < const Duration(seconds: 5));
  }

  Future<void> mountA(WidgetTester t, ChatWorkspace a) async {
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      await settle(t);
    });
    await t.pumpWidget(MaterialApp(
        navigatorKey: nav,
        home: ChatPage(
            workspace: a,
            readingPreferences: ChatReadingPreferences(key: 'f1-test-a'))));
    await settle(t);
    await t.pumpAndSettle();
  }

  Future<ChatWorkspace> pushB(WidgetTester t) async {
    final b = (await t.runAsync(open))!;
    unawaited(nav.currentState!.push(MaterialPageRoute<dynamic>(
        builder: (_) => ChatPage(
            workspace: b,
            readingPreferences: ChatReadingPreferences(key: 'f1-test-b')))));
    await t.pumpAndSettle();
    await t.runAsync(() => persist(b, 'B foreground confirmed'));
    await t.pump();
    expect(b.chat!.state.foreground, isTrue);
    return b;
  }

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t);
  }

  testWidgets('captured A story tile cannot pop or retire visible B',
      (t) async {
    final a = (await t.runAsync(() => open(memory: true)))!;
    await mountA(t, a);
    await t.tap(find.byTooltip('对话工具'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chat-story-lines')));
    await t.pumpAndSettle();
    final callback =
        t.widget<DenovaGroupedRow>(find.byKey(Key('story-line-$lineB'))).onTap!;
    final b = await pushB(t);
    callback();
    await settle(t);
    await t.pump(const Duration(milliseconds: 400));
    ledger('after_stale_story_tile', a, b);
    expect(
        find.byWidgetPredicate(
            (x) => x is ChatPage && identical(x.workspace, b)),
        findsOneWidget);
    expect(writes, isEmpty);
    expect(b.draftReadOnly, isFalse);
    expect(t.widget<TextField>(find.byKey(const Key('chat-draft'))).readOnly,
        isFalse);
    expect(b.draftOwnership.owner, same(b));
    expect((await t.runAsync(() => api.getStoryLineState(sid)))!.currentId,
        'main');
    expect((await t.runAsync(() => store.load(getScope())))!.record?.text,
        'B foreground confirmed');
    await unmount(t);
  });
  testWidgets('captured A configuration tile cannot close visible B',
      (t) async {
    final a = (await t.runAsync(() => open(memory: true)))!;
    await mountA(t, a);
    await t.tap(find.byTooltip('对话工具'));
    await t.pumpAndSettle();
    final callback = t
        .widget<DenovaGroupedRow>(find.byKey(const Key('chat-worldbooks')))
        .onTap!;
    final b = await pushB(t);
    callback();
    await settle(t);
    await t.pump(const Duration(milliseconds: 400));
    ledger('after_stale_config_tile', a, b);
    expect(
        find.byWidgetPredicate(
            (x) => x is ChatPage && identical(x.workspace, b)),
        findsOneWidget);
    expect(find.byType(ChatConfigurationSheet), findsNothing);
    expect(b.draftReadOnly, isFalse);
    expect(writes, isEmpty);
    await unmount(t);
  });
  testWidgets('real Navigator return reclaims A and first new input is durable',
      (t) async {
    final a = (await t.runAsync(() => open(memory: true)))!;
    await mountA(t, a);
    final b = await pushB(t);
    expect(a.draftReadOnly, isTrue);
    nav.currentState!.pop();
    await t.pumpAndSettle();
    await settle(t, () => !a.draftReadOnly);
    await t.pumpAndSettle();
    ledger('after_legitimate_return', a, b);
    expect(a.draftReadOnly, isFalse);
    expect(a.draftOwnership.owner, same(a));
    expect(a.draftOwnership.retired, isFalse);
    final input = find.byKey(const Key('chat-draft'));
    expect(t.widget<TextField>(input).readOnly, isFalse);
    expect(a.draft, 'B foreground confirmed');
    await t.enterText(input, 'A after actual return');
    await t.runAsync(() async {
      a.suspend();
      await store.flush();
      await a.resume();
    });
    expect((await t.runAsync(() => store.load(getScope())))!.record?.text,
        'A after actual return');
    expect(store.receipts.last, ChatDraftSaveOutcome.committed);
    expect(writes, isEmpty);
    await unmount(t);
  });
  testWidgets('return refreshes the actual line without replaying A memory',
      (t) async {
    final a = (await t.runAsync(() => open(memory: true)))!;
    await t.runAsync(() => persist(a, 'A main saved'));
    await mountA(t, a);
    final b = await pushB(t);
    expect(await t.runAsync(() => b.switchStoryLine(lineB)),
        ChatLineSwitchResult.done);
    await t.runAsync(() => persist(b, 'B line saved'));
    final operations = writes.length;
    nav.currentState!.pop();
    await t.pumpAndSettle();
    await settle(t, () => !a.draftReadOnly);
    await t.pumpAndSettle();
    expect(a.draftOwnership.owner, same(a));
    expect(a.chat!.state.storyLineId, lineB);
    expect(a.draft, 'B line saved');
    final input = find.byKey(const Key('chat-draft'));
    expect(t.widget<TextField>(input).readOnly, isFalse);
    await t.enterText(input, 'A first input on current line');
    await t.runAsync(() async {
      a.suspend();
      await store.flush();
      await a.resume();
    });
    expect(
        (await t.runAsync(() => store
                .load(FormalDraftScope(sessionId: sid, storyLineId: lineB))))!
            .record
            ?.text,
        'A first input on current line');
    expect((await t.runAsync(() => store.load(getScope())))!.record?.text,
        'B foreground confirmed');
    expect(
        (await t.runAsync(() => api.getStoryLineState(sid)))!.currentId, lineB);
    expect(writes.length, operations);
    await unmount(t);
  });
  test(
      'configuration opened before retirement cannot save after takeover or reclaim',
      () async {
    final a = await open();
    final editor = (await a.openConfiguration(worldbooksOnly: true))!;
    await editor.load();
    expect(editor.canSave, isTrue);
    final before = await api.getSessionWorldbookIds(sid);
    final b = await open();
    await persist(b, 'B owns configuration scope');
    expect(editor.canSave, isFalse);
    expect(await editor.save(ConfigurationField.worldbooks),
        ConfigurationResult.notAllowed);
    expect(a.draftOwnership.owner, same(b));
    await a.activateDraftOwnership(isPresented: () => true);
    expect(a.draftOwnership.owner, same(a));
    expect(editor.canSave, isFalse,
        reason: 'old editor epoch cannot become valid again');
    expect(await editor.save(ConfigurationField.worldbooks),
        ConfigurationResult.notAllowed);
    expect(await api.getSessionWorldbookIds(sid), before);
    await editor.close();
  });
  test('late save receipt cannot dispatch a switch after retirement', () async {
    final a = await open();
    a.updateDraft('A before switch');
    store.holdReceipts = true;
    final switching = a.switchStoryLine(lineB);
    final elapsed = Stopwatch()..start();
    while (
        store.tickets.isEmpty && elapsed.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(store.tickets, isNotEmpty);
    final b = await open();
    store.holdReceipts = false;
    await persist(b, 'B after retirement');
    for (final ticket in store.tickets) {
      if (!ticket.isCompleted) ticket.complete(ChatDraftSaveOutcome.committed);
    }
    expect(await switching, ChatLineSwitchResult.draftFailed);
    expect(writes, isEmpty);
    expect(b.draftOwnership.owner, same(b));
    expect(a.draftOwnership.retired, isTrue);
    expect((await store.load(getScope())).record?.text, 'B after retirement');
  });
  test('stale presentation callback cannot claim while B is current', () async {
    final a = await open();
    final b = await open();
    await persist(b, 'B real current');
    final owner = b.draftOwnership;
    await Future<void>.value()
        .then((_) => a.activateDraftOwnership(isPresented: () => false));
    expect(b.draftOwnership, owner);
    expect(a.draftOwnership.retired, isTrue);
    expect((await store.load(getScope())).record?.text, 'B real current');
  });
  test('in-flight recheck cannot reclaim after B takes ownership', () async {
    final gateway = RecheckGateway(api);
    final a = await ChatWorkspace.open(api, sid, [card],
        versionHistory: MessageVersionHistory(Engine.instance.db),
        gateway: gateway,
        draftStore: store, switchLineCommand: (s, l) async {
      writes.add((session: s, line: l));
      await api.switchStoryLineInSession(s, l);
    });
    workspaces.add(a);
    gateway.failHistory = true;
    expect(
        await a.switchStoryLine(lineB), ChatLineSwitchResult.refreshUncertain);
    expect(a.canRecheckLine, isTrue);
    gateway.failHistory = false;
    gateway.entered = Completer<void>();
    gateway.release = Completer<void>();
    final rechecking = a.retry();
    await gateway.entered!.future;
    final b = await open();
    await persist(b, 'B while old recheck waits');
    final owner = b.draftOwnership;
    gateway.release!.complete();
    await rechecking;
    ledger('late_recheck_result', a, b);
    expect(b.draftOwnership, owner);
    expect(b.draftOwnership.owner, same(b));
    expect(a.draftOwnership.retired, isTrue);
    expect(b.draftReadOnly, isFalse);
    expect(writes.length, 1);
    expect((await api.getStoryLineState(sid)).currentId, lineB);
    expect(
        (await store.load(FormalDraftScope(sessionId: sid, storyLineId: lineB)))
            .record
            ?.text,
        'B while old recheck waits');
  });
  testWidgets('ordinary popup returns do not repeatedly claim or load',
      (t) async {
    final a = (await t.runAsync(() => open(memory: true)))!;
    await mountA(t, a);
    final owner = a.draftOwnership;
    final loads = store.loads;
    for (var i = 0; i < 3; i++) {
      await t.tap(find.byTooltip('对话工具'));
      await t.pumpAndSettle();
      nav.currentState!.pop();
      await t.pumpAndSettle();
    }
    expect(a.draftOwnership, owner);
    expect(store.loads, loads);
    expect(t.takeException(), isNull);
    await unmount(t);
  });
  test('committed old switch late result cannot reclaim target scope from B',
      () async {
    final committed = Completer<void>(), release = Completer<void>();
    final a = await ChatWorkspace.open(api, sid, [card],
        versionHistory: MessageVersionHistory(Engine.instance.db),
        draftStore: store, switchLineCommand: (s, l) async {
      writes.add((session: s, line: l));
      await api.switchStoryLineInSession(s, l);
      committed.complete();
      await release.future;
    });
    workspaces.add(a);
    await persist(a, 'A main draft');
    final switching = a.switchStoryLine(lineB);
    await committed.future;
    final b = await open();
    await persist(b, 'B target draft');
    release.complete();
    await switching;
    ledger('late_committed_target_result', a, b);
    expect(a.draftOwnership.retired, isTrue);
    expect(b.draftOwnership.owner, same(b));
    expect(b.draftReadOnly, isFalse);
    expect(writes.length, 1,
        reason: 'the one write committed before B opened, never replayed');
    expect(
        (await store.load(FormalDraftScope(sessionId: sid, storyLineId: lineB)))
            .record
            ?.text,
        'B target draft');
  });
}
