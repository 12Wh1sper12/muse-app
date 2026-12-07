import 'dart:async';
import 'dart:convert';
import '../../test/chat_tail_follow_test.dart' show TailTestGateway;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_m27_fixture.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/chat/chat_reading_view.dart';
import 'package:muse_app/ui/chat/chat_feedback_notice.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ApiClient api;
  late Map<String, String> scenes;
  late TailTestGateway gateway;
  late ChatWorkspace w;
  late ChatReadingPreferences reading;
  setUp(() async {
    final engine = await Engine.initForTesting();
    api = ApiClient.forDatabase(engine.db);
    scenes = await seedM27(api, engine.db);
    gateway = TailTestGateway(api);
    reading = ChatReadingPreferences(
        key: 'chat_m27r6_test', read: () async => '', write: (_) async {});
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
        builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!),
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

  Finder getLatest() => find.text('回到最新 ↓');
  dynamic page(WidgetTester t) => t.state(find.byType(ChatPage));
  Future<void> start(WidgetTester t) async {
    w.updateDraft('chat_m27r6 合成');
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

  for (final factor in [1.0, 1.5]) {
    testWidgets('R6 diagnostic static formal100 factor $factor', (t) async {
      await mount(t);
      await reading.save(ChatReadingValue(factor: factor));
      await t.pumpAndSettle();
      final snapshots = <Map<String, dynamic>>[];
      Map<String, dynamic> snap(int n) => {
            'step': n,
            'eof': eof(t),
            'pixels': scroll(t).offset,
            'max': scroll(t).position.maxScrollExtent,
            'control': page(t).tailFollow.snapshot
          };
      snapshots.add(snap(0));
      await t.tap(getLatest());
      await t.pumpAndSettle();
      snapshots.add(snap(1));
      for (var i = 2; i <= 4 && !eof(t); i++) {
        scroll(t).jumpTo(scroll(t).position.maxScrollExtent);
        await t.pumpAndSettle();
        snapshots.add(snap(i));
      }
      // Counterfactual manual geometry probe only; not a product auto-loop.
      debugPrint(jsonEncode({'factor': factor, 'snapshots': snapshots}));
      expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('R6 diagnostic growing stream and actions formal100', (t) async {
    await mount(t);
    await start(t);
    gateway.append(m27OriginalEighty.substring(0, 1328));
    await t.pump(const Duration(milliseconds: 60));
    await t.pumpAndSettle();
    await t.tap(getLatest());
    await t.pumpAndSettle();
    debugPrint(jsonEncode({
      'phase': 'first-click',
      'eof': eof(t),
      'control': page(t).tailFollow.snapshot,
      'pixels': scroll(t).offset,
      'max': scroll(t).position.maxScrollExtent
    }));
    gateway.append(m27OriginalEighty.substring(1328));
    await t.pump(const Duration(milliseconds: 60));
    await complete(t, choices: true);
    expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
