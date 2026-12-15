import 'dart:async';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/models.dart';
import 'support/chat_m27_fixture.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_host.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/chat/chat_reading_view.dart';
import 'package:muse_app/ui/chat/chat_feedback_notice.dart';
import 'support/session_isolation_fixture.dart';

class TailTestGateway extends M27HistoryGateway {
  TailTestGateway(super.api);
  bool full = false;
  void Function(ChatEvent)? emit;
  Completer<ChatTurnResult>? completion;
  String body = '', sid = '', actor = '', line = 'main';
  bool finishing = false;
  @override
  Future<ChatHistory> loadHistory(String s, String line) => full
      ? super.loadHistory(s, line)
      : ApiChatGateway(api).loadHistory(s, line);
  @override
  Future<ChatTurnResult> generate(
      ChatTurnRequest r, ChatCancellation c, void Function(ChatEvent) event) {
    sid = r.sessionId;
    line = r.storyLineId;
    actor = r.cards.keys.first;
    body = '';
    finishing = false;
    emit = event;
    completion = Completer<ChatTurnResult>();
    event(SpeakerStart(actor, 'R5'));
    c.addListener(() {
      if (!finishing) unawaited(finish(cancelled: true));
    });
    return completion!.future;
  }

  void append(String text) {
    body += text;
    emit!(Token(actor, text));
  }

  Future<void> finish({bool choices = false, bool cancelled = false}) async {
    if (finishing) return;
    finishing = true;
    final id = 'chat_m27r5_test_${DateTime.now().microsecondsSinceEpoch}';
    await Engine.instance.db.into(Engine.instance.db.messages).insert(
        MessagesCompanion.insert(
            id: id,
            sessionId: sid,
            storyLineId: Value(line),
            role: 'assistant',
            content: Value(body),
            characterId: Value(actor)));
    emit!(SpeakerEnd(actor, id, body));
    if (choices) {
      emit!(ChoicesEvent([
        {'id': 'r5', 'text': 'R5下一步'}
      ]));
    }
    completion!.complete(ChatTurnResult(
        outcome:
            cancelled ? ChatTurnOutcome.cancelled : ChatTurnOutcome.committed));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ApiClient api;
  late Map<String, String> scenes;
  late TailTestGateway gateway;
  late ChatWorkspace w;
  late ChatReadingPreferences reading;
  setUp(() async {
    final engine = await Engine.initForTesting();
    api = legacyChatApi(engine.db);
    scenes = await seedM27(api, engine.db);
    gateway = TailTestGateway(api);
    reading = ChatReadingPreferences(
        key: 'chat_m27r5_test', read: () async => '', write: (_) async {});
    await reading.load();
  });
  tearDown(() {
    Engine.reset();
  });
  Future<void> mount(WidgetTester t,
      {bool full = false,
      String scene = 'history1200',
      bool tiny = false}) async {
    gateway.full = full;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    w = (await t.runAsync(() async => ChatWorkspace.open(
        api, scenes[scene]!, await api.getSessionMembers(scenes[scene]!),
        gateway: gateway,
        versionHistory: MessageVersionHistory(Engine.instance.db))))!;
    if (tiny) {
      await t
          .runAsync(() => w.switchStoryLine(w.chat!.state.storyLines.last.id));
    }
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: ChatPage(workspace: w, readingPreferences: reading)));
    await t.pumpAndSettle();
  }

  ScrollController scroll(WidgetTester t) =>
      t.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
  bool eof(WidgetTester t) {
    final nodes = find.byType(ChatFeedbackNotice).evaluate();
    if (nodes.isEmpty) return false;
    final box = nodes.first.findRenderObject();
    final viewport = t.renderObject<RenderBox>(find.byType(ChatReadingView));
    if (box is! RenderBox || !box.hasSize || !box.attached) return false;
    final y = box.localToGlobal(Offset.zero).dy + box.size.height;
    final top = viewport.localToGlobal(Offset.zero).dy;
    return y >= top - 1 && y <= top + viewport.size.height + 1;
  }

  Finder getLatest() => find.byKey(const Key('chat-jump-latest'));
  dynamic page(WidgetTester t) => t.state<ChatHostState>(find.byType(ChatHost));
  Future<void> start(WidgetTester t) async {
    w.updateDraft('chat_m27r5 合成');
    unawaited(w.send());
    for (var i = 0; i < 20 && gateway.emit == null; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(gateway.emit, isNotNull);
  }

  Future<void> complete(WidgetTester t, {bool choices = false}) async {
    await t.runAsync(() => gateway.finish(choices: choices));
    for (var i = 0; i < 12; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.pumpAndSettle();
  }

  testWidgets(
      'R5 regression: streaming cannot hide latest while true EOF is absent',
      (t) async {
    await mount(t);
    await start(t);
    gateway.append(m27OriginalEighty.substring(0, 256));
    await t.pump(const Duration(milliseconds: 60));
    scroll(t).jumpTo(1);
    await t.pump();
    scroll(t).jumpTo(0);
    await t.pumpAndSettle();
    expect(getLatest(), findsOneWidget);
    await t.tap(getLatest());
    await t.pumpAndSettle();
    for (var i = 256; i < m27OriginalEighty.length; i += 256) {
      gateway.append(m27OriginalEighty.substring(
          i, (i + 256).clamp(0, m27OriginalEighty.length)));
      await t.pump(const Duration(milliseconds: 60));
      await t.pump();
    }
    await complete(t, choices: true);
    expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue,
        reason:
            'An unmounted EOF must keep a reachable return-to-latest fallback');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'R5 regression: choices-only extent growth must not hide unconfirmed EOF',
      (t) async {
    await mount(t);
    await start(t);
    gateway.append('R5短回复。');
    await t.pump(const Duration(milliseconds: 60));
    await t.pumpAndSettle();
    for (var i = 0; i < 5 && !eof(t); i++) {
      scroll(t).jumpTo(scroll(t).position.maxScrollExtent);
      await t.pumpAndSettle();
    }
    expect(eof(t), isTrue, reason: 'Precondition: actual EOF was visible');
    final before = scroll(t).position.maxScrollExtent;
    gateway.emit!(ChoicesEvent(List.generate(
        8,
        (i) => {
              'id': 'r5-$i',
              'text': 'R5长选项$i ${List.filled(10, '等待布局改变，保留阅读位置。').join()}'
            })));
    await t.pumpAndSettle();
    expect(scroll(t).position.maxScrollExtent, greaterThan(before));
    expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue,
        reason:
            'Extent-only updates cannot hide latest while actual EOF is absent');
    await complete(t);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  for (final full in [false, true]) {
    testWidgets(
        'R5 ${full ? 1200 : 100} streaming growth has confirmed EOF or visible safe failure',
        (t) async {
      await mount(t, full: full);
      await start(t);
      gateway.append(m27OriginalEighty.substring(0, 1328));
      await t.pump(const Duration(milliseconds: 60));
      await t.pumpAndSettle();
      if (getLatest().evaluate().isNotEmpty) {
        await t.tap(getLatest());
        await t.pumpAndSettle();
      }
      gateway.append(m27OriginalEighty.substring(1328));
      await t.pump(const Duration(milliseconds: 60));
      await t.pumpAndSettle();
      await complete(t);
      final dynamic state = page(t);
      expect(state.follow, eof(t) && scroll(t).position.extentAfter <= 1);
      expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue);
      expect(state.tailFollow.corrections, lessThanOrEqualTo(16));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets(
      'R5 ordinary short reply at a measured tail is visible after actions',
      (t) async {
    await mount(t, tiny: true);
    await start(t);
    gateway.append('R5短回复。');
    await t.pump(const Duration(milliseconds: 60));
    await t.pumpAndSettle();
    await complete(t);
    expect(eof(t), isTrue);
    expect(w.chat!.state.messages.last.content, 'R5短回复。');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'R5 pointer cancellation defeats already queued placement and later tokens',
      (t) async {
    await mount(t);
    await start(t);
    gateway.append('R5流式。');
    await t.pump(const Duration(milliseconds: 60));
    await t.pumpAndSettle();
    if (getLatest().evaluate().isNotEmpty) await t.tap(getLatest());
    final gesture = await t.startGesture(const Offset(120, 300));
    await gesture.moveBy(const Offset(0, 100));
    await gesture.cancel();
    await t.pumpAndSettle();
    final dynamic state = page(t);
    expect(state.tailFollow.intent, false);
    final pixels = scroll(t).offset;
    final moves = state.tailFollow.corrections;
    gateway.append(m27OriginalEighty.substring(0, 512));
    await t.pump(const Duration(milliseconds: 60));
    await t.pumpAndSettle();
    expect(scroll(t).offset, pixels);
    expect(state.tailFollow.corrections, moves);
    expect(state.tailFollow.intent, false);
    await complete(t);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('R5 wheel and non-pointer scrolling cannot revive following',
      (t) async {
    await mount(t);
    final dynamic state = page(t);
    state.tailFollow.request(explicit: true);
    await t.pumpAndSettle();
    await t.sendEventToBinding(const PointerScrollEvent(
        position: Offset(120, 300), scrollDelta: Offset(0, -150)));
    await t.pumpAndSettle();
    expect(state.tailFollow.intent, false);
    state.tailFollow.request(explicit: true);
    await t.pumpAndSettle();
    unawaited(scroll(t).animateTo(
        (scroll(t).offset - 200).clamp(0, scroll(t).position.maxScrollExtent),
        duration: const Duration(milliseconds: 100),
        curve: Curves.linear));
    await t.pumpAndSettle();
    expect(state.tailFollow.intent, false);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'R5 consecutive clicks invalidate old placement and dispose leaves no callbacks',
      (t) async {
    await mount(t);
    final dynamic state = page(t);
    state.tailFollow.request(explicit: true);
    final first = state.tailFollow.epoch;
    state.tailFollow.request(explicit: true);
    expect(state.tailFollow.epoch, greaterThan(first));
    await t.pumpAndSettle();
    expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue);
    state.tailFollow.request();
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });
  testWidgets('R5 line A B A and selected version revoke old tasks', (t) async {
    await mount(t, full: true);
    final dynamic state = page(t);
    state.tailFollow.request();
    final target = w.chat!.state.messages.lastWhere((m) => m.groupId != null);
    await t.runAsync(() => w.chat!.switchVersion(target, -1));
    await t.pumpAndSettle();
    expect(state.tailFollow.intent, false);
    final line = w.chat!.state.storyLines.last.id;
    await t.runAsync(() => w.switchStoryLine(line));
    await t.pumpAndSettle();
    expect(state.tailFollow.intent, false);
    await t.runAsync(() => w.switchStoryLine('main'));
    await t.pumpAndSettle();
    expect(state.tailFollow.intent, false);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'R5 same page Workspace replacement detaches old reader and callbacks',
      (t) async {
    await mount(t);
    final old = w;
    final dynamic state = page(t);
    state.tailFollow.request();
    w = (await t.runAsync(() async => ChatWorkspace.open(
        api,
        scenes['history300']!,
        await api.getSessionMembers(scenes['history300']!),
        gateway: M27HistoryGateway(api),
        versionHistory: MessageVersionHistory(Engine.instance.db))))!;
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: ChatPage(workspace: w, readingPreferences: reading)));
    await t.pumpAndSettle();
    expect(page(t).tailFollow.intent, false);
    old.updateDraft('old');
    await t.pumpAndSettle();
    expect(page(t).tailFollow.intent, false);
    old.dispose();
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'R5 font plain width IME viewport invalidate callbacks without another far jump',
      (t) async {
    await mount(t);
    final dynamic state = page(t);
    state.tailFollow.request(explicit: true);
    await t.pumpAndSettle();
    final jumps = state.tailFollow.explicitJumps;
    for (final factor in [1.25, 1.5, 1.0]) {
      await reading.save(ChatReadingValue(factor: factor, plain: false));
      await t.pumpAndSettle();
    }
    await reading.save(const ChatReadingValue(factor: 1, plain: true));
    await t.pumpAndSettle();
    t.view.viewInsets = const FakeViewPadding(bottom: 180);
    await t.pumpAndSettle();
    t.view.viewInsets = const FakeViewPadding();
    t.view.physicalSize = const Size(360, 640);
    await t.pumpAndSettle();
    addTearDown(t.view.resetViewInsets);
    expect(state.tailFollow.explicitJumps, jumps);
    expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('R5 background resume cannot reactivate an old task', (t) async {
    await mount(t);
    final dynamic state = page(t);
    state.tailFollow.request();
    for (final life in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused
    ]) {
      t.binding.handleAppLifecycleStateChanged(life);
    }
    await t.pumpAndSettle();
    expect(state.tailFollow.intent, false);
    for (final life in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed
    ]) {
      t.binding.handleAppLifecycleStateChanged(life);
    }
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pumpAndSettle();
    expect(state.tailFollow.intent, false);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('R5 32k single paragraph uses an available bounded fallback',
      (t) async {
    await mount(t, full: true, scene: 'long30k');
    final dynamic state = page(t);
    state.tailFollow.request(explicit: true);
    await t.pumpAndSettle();
    expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue);
    expect(state.tailFollow.corrections, lessThanOrEqualTo(16));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('R5 stop retains the generated prefix and exposes EOF or retry',
      (t) async {
    await mount(t);
    await start(t);
    gateway.append(m27OriginalEighty.substring(0, 512));
    await t.pump(const Duration(milliseconds: 60));
    w.chat!.stop();
    for (var i = 0; i < 15; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.pumpAndSettle();
    expect(w.chat!.state.busy, false);
    expect(w.chat!.state.messages.last.content,
        m27OriginalEighty.substring(0, 512));
    expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
