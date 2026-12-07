import 'dart:async';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/application/chat_m27_fixture.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'anchor_identity.dart';
import 'jump_control.dart';
import 'page.dart';
import 'reading_view.dart';

class StreamGateway extends M27HistoryGateway {
  StreamGateway(super.api);
  bool full = true;
  @override
  Future<ChatHistory> loadHistory(String s, String line) => full
      ? super.loadHistory(s, line)
      : ApiChatGateway(api).loadHistory(s, line);
  void Function(ChatEvent)? emit;
  Completer<ChatTurnResult>? completion;
  String body = '', sid = '', actor = '';
  @override
  Future<ChatTurnResult> generate(
      ChatTurnRequest r, ChatCancellation c, void Function(ChatEvent) onEvent) {
    sid = r.sessionId;
    actor = r.cards.keys.first;
    body = '';
    emit = onEvent;
    completion = Completer<ChatTurnResult>();
    onEvent(SpeakerStart(actor, 'R4'));
    return completion!.future;
  }

  void append(String text) {
    body += text;
    emit!(Token(actor, text));
  }

  Future<void> finish({bool choices = false}) async {
    final id = 'chat_m27r4_saved_${DateTime.now().microsecondsSinceEpoch}';
    await Engine.instance.db.into(Engine.instance.db.messages).insert(
        MessagesCompanion.insert(
            id: id,
            sessionId: sid,
            role: 'assistant',
            content: Value(body),
            characterId: Value(actor)));
    emit!(SpeakerEnd(actor, id, body));
    if (choices) {
      emit!(ChoicesEvent([
        {'text': 'R4 下一步', 'id': 'r4'}
      ]));
    }
    completion!
        .complete(const ChatTurnResult(outcome: ChatTurnOutcome.committed));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ApiClient api;
  late Map<String, String> scenes;
  late StreamGateway gateway;
  late ChatWorkspace w;
  late R4JumpControl c;
  late ChatReadingPreferences reading;
  setUp(() async {
    final engine = await Engine.initForTesting();
    api = ApiClient.forDatabase(engine.db);
    scenes = await seedM27(api, engine.db);
    gateway = StreamGateway(api);
    c = R4JumpControl()..mode = R4Mode.candidate;
    reading = ChatReadingPreferences(
        key: 'chat_m27r4_test', read: () async => '', write: (_) async {});
    await reading.load();
  });
  tearDown(() {
    Engine.reset();
  });
  Future<void> open(WidgetTester t,
      {String scene = 'history1200', bool full = true}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    gateway.full = full;
    w = (await t.runAsync(() async => ChatWorkspace.open(
        api, scenes[scene]!, await api.getSessionMembers(scenes[scene]!),
        gateway: gateway,
        versionHistory: MessageVersionHistory(Engine.instance.db))))!;
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home:
            R4ChatPage(workspace: w, control: c, readingPreferences: reading)));
    await t.pumpAndSettle();
  }

  Future<Map<String, dynamic>> latest(WidgetTester t) async {
    Map<String, dynamic>? result;
    final done = c.latest!(animate: false).then((r) => result = r);
    for (var i = 0; i < 130 && result == null; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(result, isNotNull);
    await done;
    return result!;
  }

  Future<void> start(WidgetTester t) async {
    w.updateDraft('chat_m27r4 合成');
    unawaited(w.send());
    for (var i = 0; i < 20 && gateway.emit == null; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(gateway.emit, isNotNull);
  }

  Future<void> finish(WidgetTester t, {bool choices = false}) async {
    await t.runAsync(() => gateway.finish(choices: choices));
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.pumpAndSettle();
  }

  for (final scene in ['history1200', 'history300', 'production100']) {
    testWidgets(
        '$scene real EOF across 5278 chars, temporary persistence, actions and choices',
        (t) async {
      await open(t,
          scene: scene == 'production100' ? 'history1200' : scene,
          full: scene != 'production100');
      await start(t);
      gateway.append(m27OriginalEighty.substring(0, 256));
      await t.pump(const Duration(milliseconds: 60));
      final reader = t.state<R4ReadingViewState>(find.byType(R4ReadingView));
      await latest(t);
      expect(c.status!()['tail_visible'], true);
      final old = reader.rowAnchors.values
          .firstWhere((a) => a.kind == AnchorKind.temporary);
      for (var i = 256; i < m27OriginalEighty.length; i += 256) {
        gateway.append(m27OriginalEighty.substring(
            i, (i + 256).clamp(0, m27OriginalEighty.length)));
        await t.pump(const Duration(milliseconds: 60));
        await t.pump();
        expect(c.status!()['tail_aligned'], true);
      }
      await finish(t, choices: true);
      expect(reader.registry.resolve(old), isNull);
      expect(c.status!()['tail_aligned'], true);
      expect(c.status!()['tail_operation']['operation'], 'aligned');
      expect(w.chat!.state.choices, isNotEmpty);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      expect(c.latest, isNull);
    });
  }
  testWidgets('saved reading anchor prevents token pull after an actual drag',
      (t) async {
    await open(t);
    await start(t);
    gateway.append('短回复。');
    await t.pump(const Duration(milliseconds: 60));
    await latest(t);
    await t.drag(find.byType(CustomScrollView), const Offset(0, 280));
    await t.pumpAndSettle();
    expect(c.status!()['follow'], false);
    final reader = t.state<R4ReadingViewState>(find.byType(R4ReadingView));
    final before = c.status!()['pixels'];
    gateway.append(m27OriginalEighty.substring(0, 512));
    await t.pump(const Duration(milliseconds: 60));
    await t.pumpAndSettle();
    expect(c.status!()['follow'], false);
    expect(c.status!()['pixels'], before);
    expect(reader.readingOrigin, isNotNull);
    await finish(t);
    expect(c.status!()['follow'], false);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  for (final scene in ['eighty', 'long30k']) {
    testWidgets('$scene uses safe fallback and verifies real EOF', (t) async {
      await open(t, scene: scene);
      final r = await latest(t);
      expect(r['rebase']['rebased'], false);
      expect(c.status!()['tail_aligned'], true);
      expect(
          c.status!()['tail_operation']['corrections'], lessThanOrEqualTo(96));
      await latest(t);
      expect(c.status!()['tail_aligned'], true);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets(
      'font plain keyboard and width invalidate old work without false success',
      (t) async {
    await open(t);
    await latest(t);
    for (final factor in [1.25, 1.5, 1.0]) {
      await reading.save(ChatReadingValue(factor: factor, plain: false));
      await t.pumpAndSettle();
      expect(c.status!()['tail_aligned'], true);
    }
    await reading.save(const ChatReadingValue(factor: 1, plain: true));
    await t.pumpAndSettle();
    expect(c.status!()['tail_aligned'], true);
    t.view.viewInsets = const FakeViewPadding(bottom: 180);
    await t.pumpAndSettle();
    expect(c.status!()['tail_aligned'], true);
    t.view.viewInsets = const FakeViewPadding();
    t.view.physicalSize = const Size(360, 640);
    await t.pumpAndSettle();
    expect(c.status!()['tail_aligned'], true);
    addTearDown(t.view.resetViewInsets);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('version and A B A cancel follow and reject old row identity',
      (t) async {
    await open(t);
    await latest(t);
    final reader = t.state<R4ReadingViewState>(find.byType(R4ReadingView));
    final old = reader.rowAnchors.values.first;
    final m = w.chat!.state.messages.lastWhere((m) => m.groupId != null);
    await t.runAsync(() => w.chat!.switchVersion(m, -1));
    await t.pumpAndSettle();
    expect(c.status!()['follow'], false);
    expect(reader.registry.resolve(old), isNull);
    final line = w.chat!.state.storyLines.last.id;
    await t.runAsync(() => w.switchStoryLine(line));
    await t.pumpAndSettle();
    expect(c.status!()['follow'], false);
    await t.runAsync(() => w.switchStoryLine('main'));
    await t.pumpAndSettle();
    await latest(t);
    expect(c.status!()['tail_visible'], true);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'semantics source indices and sort keys are ordered across reverse prefix',
      (t) async {
    final handle = t.ensureSemantics();
    await open(t);
    await latest(t);
    final widgets = t
        .widgetList<Semantics>(find.byType(Semantics))
        .where((s) => s.key is ValueKey<LogicalAnchor>)
        .toList();
    expect(widgets, isNotEmpty);
    final sourceIndices = <int>[];
    for (final s in widgets) {
      expect(s.properties.sortKey, isA<OrdinalSortKey>());
      final i = (s.child as IndexedSemantics).index;
      sourceIndices.add(i);
      expect((s.properties.sortKey as OrdinalSortKey).order, i.toDouble());
    }
    expect(sourceIndices.toSet().length, sourceIndices.length);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    handle.dispose();
  });
  testWidgets(
      'two live clicks supersede old receipt and dispose drains callbacks',
      (t) async {
    await open(t);
    final old = c.latest!(animate: false);
    final next = c.latest!(animate: false);
    await t.pumpAndSettle();
    expect((await old)['result']['operation'], 'cancelled');
    expect((await next)['final']['tail_aligned'], true);
    final pending = c.latest!(animate: false);
    await t.pumpWidget(const SizedBox.shrink());
    expect((await pending)['result']['reason'], 'dispose');
    await t.pump(const Duration(seconds: 1));
    expect(c.latest, isNull);
    expect(c.status, isNull);
    expect(t.takeException(), isNull);
  });
  testWidgets(
      'Workspace replacement with same page key invalidates old work and listener',
      (t) async {
    await open(t);
    final old = w;
    final pending = c.latest!(animate: false);
    final replacement = (await t.runAsync(() async => ChatWorkspace.open(
        api,
        scenes['history300']!,
        await api.getSessionMembers(scenes['history300']!),
        gateway: M27HistoryGateway(api),
        versionHistory: MessageVersionHistory(Engine.instance.db))))!;
    w = replacement;
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home:
            R4ChatPage(workspace: w, control: c, readingPreferences: reading)));
    await t.pumpAndSettle();
    expect((await pending)['result']['reason'], 'workspace-replaced');
    expect(c.status!()['follow'], false);
    old.updateDraft('old workspace notification');
    await t.pumpAndSettle();
    expect(c.status!()['follow'], false);
    await latest(t);
    expect(c.status!()['tail_aligned'], true);
    old.dispose();
    await t.pumpWidget(const SizedBox.shrink());
    expect(t.takeException(), isNull);
  });
  testWidgets('background and resume cannot revive an old operation',
      (t) async {
    await open(t);
    final pending = c.latest!(animate: false);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pumpAndSettle();
    expect((await pending)['result']['reason'], 'lifecycle');
    expect(c.status!()['follow'], false);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pumpAndSettle();
    expect(c.status!()['follow'], false);
    await t.pumpWidget(const SizedBox.shrink());
    expect(t.takeException(), isNull);
  });
  testWidgets('near target preserves the existing sliver and verifies EOF',
      (t) async {
    await open(t);
    await latest(t);
    final page = t.state<R4ChatPageState>(find.byType(R4ChatPage));
    page.cancelTail('explicit-reading');
    page.scroll.jumpTo(page.scroll.position.maxScrollExtent - 300);
    await t.pumpAndSettle();
    final r = await latest(t);
    expect(r['rebase']['rebased'], false);
    expect(r['final']['tail_aligned'], true);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('pointer cancel defeats an in flight positioning operation',
      (t) async {
    await open(t);
    final pending = c.latest!(animate: false);
    final gesture = await t.startGesture(const Offset(100, 300));
    await gesture.cancel();
    await t.pumpAndSettle();
    expect((await pending)['result']['operation'], 'cancelled');
    expect(c.status!()['follow'], false);
    final pixels = c.status!()['pixels'];
    await t.pump(const Duration(seconds: 1));
    expect(c.status!()['pixels'], pixels);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
