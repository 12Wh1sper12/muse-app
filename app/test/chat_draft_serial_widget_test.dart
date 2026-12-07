import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/chat/muse_chat_app.dart';
import 'chat_draft_serial_handoff_test.dart' show ObservedDraftStore;
import 'support/session_isolation_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late ApiClient api;
  late String card, sid, b;
  late ObservedDraftStore store;
  Future<ChatWorkspace> open() => ChatWorkspace.open(api, sid, [card],
      versionHistory: MessageVersionHistory(Engine.instance.db),
      draftStore: store);
  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
    await Engine.initForTesting();
    api = legacyChatApi(Engine.instance.db);
    card = (await api
            .createCard({'name': 'R1 widget', 'first_mes': 'Opening'}))['id']
        as String;
    sid = (await api.createSession(mode: 'single', memberIds: [card])).id;
    b = await api.createStoryLineInSession(sid, 'B');
    store = ObservedDraftStore(MemoryChatDraftStore());
  });
  tearDown(() async {
    await store.flush();
    await Engine.instance.db.close();
    Engine.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  Future<void> mount(WidgetTester t, ChatWorkspace w) async {
    await t.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: ChatPage(workspace: w)));
    await t.pumpAndSettle();
  }

  final input = find.byKey(const Key('chat-draft'));
  testWidgets(
      'current superseded renders existing inline warning and retains composing',
      (t) async {
    final w = (await t.runAsync(open))!;
    await mount(t, w);
    store.reject = true;
    await t.showKeyboard(input);
    const value = TextEditingValue(
        text: '中文ni',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 2, end: 4));
    t.testTextInput.updateEditingValue(value);
    await t.pump(ChatWorkspace.draftSaveDebounce);
    await t.pump();
    await t.pump();
    expect(find.textContaining('草稿未保存'), findsOneWidget);
    expect(t.widget<TextField>(input).controller!.value, value);
    expect(w.draftSaveFailed, isTrue);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('target load makes actual input read only until handoff',
      (t) async {
    final w = (await t.runAsync(open))!;
    await mount(t, w);
    store.heldScope = FormalDraftScope(sessionId: sid, storyLineId: b);
    late Future<ChatLineSwitchResult> pending;
    await t.runAsync(() async {
      store.loading = Completer<void>();
      store.loadEntered = Completer<void>();
      pending = w.switchStoryLine(b);
      await store.loadEntered!.future;
    });
    await t.pump();
    expect(t.widget<TextField>(input).readOnly, isTrue);
    w.updateDraft('blocked low serial');
    expect(w.draft, isEmpty);
    await t.runAsync(() async {
      store.loading!.complete();
      await pending;
    });
    await t.pumpAndSettle();
    expect(t.widget<TextField>(input).readOnly, isFalse);
    await t.enterText(input, 'first allowed input');
    w.suspend();
    await t.pump();
    await t.runAsync(() => store.flush());
    await t.pump();
    expect((await t.runAsync(() => store.load(store.heldScope!)))!.record?.text,
        'first allowed input');
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('closed page ignores late receipt without UI exceptions',
      (t) async {
    final w = (await t.runAsync(open))!;
    await mount(t, w);
    store.holdReceipts = true;
    await t.enterText(input, 'before close');
    w.suspend();
    await t.pump();
    await t.runAsync(() => store.flush());
    await t.pump();
    store.holdReceipts = false;
    await t.pumpWidget(const SizedBox());
    store.tickets.single.complete(ChatDraftSaveOutcome.superseded);
    await t.pump();
    expect(t.takeException(), isNull);
  });
  testWidgets(
      'production entry waits for pop disposal and reopens first new edit',
      (t) async {
    final receipt = await t.runAsync(() => api.startGameChat(
        operationId: 'r1-production-entry',
        cardId: card,
        opening: GameChatOpening.firstMes('Opening'),
        initialUserMessage: 'Existing synthetic row'));
    sid = receipt!.sessionId;
    final opened = <ChatWorkspace>[];
    await t.pumpWidget(MuseChatApp(
        api: api,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        draftStore: store,
        onWorkspaceOpened: (w) async {
          opened.add(w);
        }));
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('resume-last-session')));
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
    await t.enterText(input, 'first');
    opened.single.suspend();
    await t.pump();
    await t.runAsync(() => store.flush());
    await t.runAsync(() => opened.single.resume());
    await t.enterText(input, '');
    await t.pump();
    Navigator.of(t.element(find.byType(ChatPage))).pop();
    await t.pump();
    expect(opened.length, 1);
    await t.pumpAndSettle();
    await t.runAsync(() => store.flush());
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('resume-last-session')));
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
    expect(opened.length, 2);
    await t.enterText(input, 'second');
    opened.last.suspend();
    await t.pump();
    await t.runAsync(() => store.flush());
    await t.pump();
    final load = await t.runAsync(() =>
        store.load(FormalDraftScope(sessionId: sid, storyLineId: 'main')));
    expect(load!.record?.text, 'second');
    expect(store.receipts.last, ChatDraftSaveOutcome.committed);
    await t.pumpWidget(const SizedBox());
  });
}
