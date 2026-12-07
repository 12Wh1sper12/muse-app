// Isolated experiments only; never counted in the production 1910 tests.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_m27_fixture.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/narrative/narrative_text.dart';
import 'jump_control.dart';
import 'page.dart';
import 'reading_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ApiClient api;
  late Map<String, String> scenarios;
  ChatWorkspace? w;
  late R3JumpControl control;
  late ChatReadingPreferences reading;
  var stored = "";
  setUp(() async {
    final e = await Engine.initForTesting();
    api = ApiClient.forDatabase(e.db);
    scenarios = await seedM27(api, e.db);
    control = R3JumpControl();
    stored = "";
    reading = ChatReadingPreferences(
        key: 'R3-test',
        read: () async => stored,
        write: (v) async {
          stored = v;
        });
    await reading.load();
  });
  tearDown(() {
    w?.dispose();
    w = null;
    Engine.reset();
  });
  Future<void> open(WidgetTester t, String scene,
      {R3Mode mode = R3Mode.anchor}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    control.mode = mode;
    w = await t.runAsync(() async => ChatWorkspace.open(
        api, scenarios[scene]!, await api.getSessionMembers(scenarios[scene]!),
        gateway: M27HistoryGateway(api),
        versionHistory: MessageVersionHistory(Engine.instance.db)));
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: R3ChatPage(
            workspace: w!, control: control, readingPreferences: reading)));
    await t.pumpAndSettle();
  }

  Future<Map<String, dynamic>> jump(WidgetTester t,
      {bool animate = false}) async {
    Map<String, dynamic>? result;
    final f = control.latest!(animate: animate).then((r) => result = r);
    for (var i = 0; i < 3000 && result == null; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(result, isNotNull);
    await f;
    return result!;
  }

  for (final scene in ['history300', 'history1200', 'eighty', 'long30k']) {
    testWidgets('anchor $scene reaches actual tail without changing projection',
        (t) async {
      await open(t, scene);
      final original = w!.chat!.state.messages
          .map((m) => (m.messageId, m.content, m.characterId, m.variant))
          .toList();
      final r = await jump(t);
      expect(r['cancelled'], false);
      expect(r['final']['tail_visible'], true);
      expect(r['final']['tail_aligned'], true);
      expect((r['final']['max'] as double) - (r['final']['pixels'] as double),
          lessThan(.5));
      expect(
          w!.chat!.state.messages
              .map((m) => (m.messageId, m.content, m.characterId, m.variant))
              .toList(),
          original);
      expect(find.byType(NarrativeText), findsWidgets);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets(
      'anchor font plain and A B A invalidate scope without stale origin',
      (t) async {
    await open(t, 'history300');
    await jump(t);
    for (final scale in [1.25, 1.5, 1.0]) {
      await reading.save(ChatReadingValue(factor: scale, plain: false));
      await t.pumpAndSettle();
      await jump(t);
      expect(control.status!()['tail_visible'], true);
    }
    await reading.save(const ChatReadingValue(factor: 1, plain: true));
    await t.pumpAndSettle();
    await jump(t);
    expect(find.byType(NarrativeText), findsNothing);
    final line = w!.chat!.state.storyLines.last.id;
    await t.runAsync(() => w!.switchStoryLine(line));
    await t.pumpAndSettle();
    expect(t.state<R3ReadingViewState>(find.byType(R3ReadingView)).originId,
        isNull);
    await t.runAsync(() => w!.switchStoryLine('main'));
    await t.pumpAndSettle();
    await jump(t);
    expect(control.status!()['line'], 'main');
    expect(control.status!()['tail_visible'], true);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'anchored reader can leave tail without queued follow restoring it',
      (t) async {
    await open(t, 'history1200');
    await jump(t);
    await t.pumpAndSettle();
    final page = t.state<R3ChatPageState>(find.byType(R3ChatPage));
    page.scroll.jumpTo(page.scroll.position.maxScrollExtent - 3000);
    await t.pumpAndSettle();
    expect(page.scroll.position.extentAfter, greaterThan(2000));
    expect(control.status!()['follow'], false);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'late cancelled operation keeps its own receipt and cannot replace newer intent',
      (t) async {
    await open(t, 'history1200', mode: R3Mode.staged);
    Map<String, dynamic>? old, newer;
    final one = control.latest!(animate: false).then((r) => old = r);
    control.mode = R3Mode.anchor;
    final two = control.latest!(animate: false).then((r) => newer = r);
    for (var i = 0; i < 100 && (old == null || newer == null); i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    await one;
    await two;
    expect(old!['mode'], 'staged');
    expect(old!['cancelled'], true);
    expect(newer!['mode'], 'anchor');
    expect(newer!['cancelled'], false);
    expect(control.last, newer);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('staged pointer cancellation stops late repositioning',
      (t) async {
    await open(t, 'history1200', mode: R3Mode.staged);
    Map<String, dynamic>? result;
    final f = control.latest!(animate: false).then((r) => result = r);
    await t.pump(const Duration(milliseconds: 16));
    final gesture = await t.startGesture(const Offset(100, 300));
    await gesture.moveBy(const Offset(0, 100));
    await gesture.up();
    await t.pumpAndSettle();
    await f;
    expect(result!['cancelled'], true);
    expect(result!['cancellation_reason'], 'pointer');
    final pixels = control.status!()['pixels'];
    await t.pump(const Duration(seconds: 1));
    expect(control.status!()['pixels'], pixels);
    expect(control.status!()['follow'], false);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
