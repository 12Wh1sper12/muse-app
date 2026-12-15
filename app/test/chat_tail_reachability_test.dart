import 'dart:async';
import 'chat_tail_follow_test.dart' show TailTestGateway;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'support/chat_m27_fixture.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_host.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/chat/chat_reading_view.dart';
import 'package:muse_app/ui/chat/chat_feedback_notice.dart';
import 'support/session_isolation_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ApiClient api;
  late Map<String, String> scenes;
  late TailTestGateway gateway;
  late ChatWorkspace w;
  late ChatReadingPreferences reading;
  String storedReading = '';
  setUp(() async {
    storedReading = '';
    final engine = await Engine.initForTesting();
    api = legacyChatApi(engine.db);
    scenes = await seedM27(api, engine.db);
    gateway = TailTestGateway(api);
    reading = ChatReadingPreferences(
        key: 'chat_m27r6_test',
        read: () async => storedReading,
        write: (raw) async {
          storedReading = raw;
        });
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

  Finder getLatest() => find.byKey(const Key('chat-jump-latest'));
  dynamic page(WidgetTester t) => t.state<ChatHostState>(find.byType(ChatHost));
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
    testWidgets('R6 formal100 one click reaches actual footer factor $factor',
        (t) async {
      await mount(t);
      final receipt = await reading.save(ChatReadingValue(factor: factor));
      expect(receipt.verified, isTrue);
      await t.pumpAndSettle();
      expect(t.widget<ChatReadingView>(find.byType(ChatReadingView)).scale,
          1.5 * factor);
      expect(eof(t), isFalse);
      await t.tap(getLatest());
      await t.pumpAndSettle();
      expect(eof(t), isTrue);
      expect(scroll(t).position.extentAfter, lessThanOrEqualTo(1));
      expect(page(t).follow, isTrue);
      expect(page(t).tailFollow.estimatedCorrections, lessThanOrEqualTo(4));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
    testWidgets(
        'R6 formal100 growing reply finishes with actual actions EOF factor $factor',
        (t) async {
      await mount(t);
      expect((await reading.save(ChatReadingValue(factor: factor))).verified,
          isTrue);
      await t.pumpAndSettle();
      await start(t);
      gateway.append(m27OriginalEighty.substring(0, 1328));
      await t.pump(const Duration(milliseconds: 60));
      await t.pumpAndSettle();
      await t.tap(getLatest());
      await t.pumpAndSettle();
      expect(eof(t), isTrue);
      for (var i = 1328; i < m27OriginalEighty.length; i += 1328) {
        gateway.append(m27OriginalEighty.substring(
            i, (i + 1328).clamp(0, m27OriginalEighty.length)));
        await t.pump(const Duration(milliseconds: 60));
        await t.pumpAndSettle();
      }
      await complete(t, choices: true);
      expect(eof(t), isTrue,
          reason:
              '${page(t).tailFollow.snapshot}; pixels=${scroll(t).offset}; max=${scroll(t).position.maxScrollExtent}');
      expect(scroll(t).position.extentAfter, lessThanOrEqualTo(1));
      expect(w.chat!.state.messages.last.content, m27OriginalEighty);
      expect(page(t).tailFollow.corrections, lessThanOrEqualTo(16));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('R6 already at measured EOF never issues an estimated jump',
      (t) async {
    await mount(t, tiny: true);
    expect(eof(t), isTrue);
    final dynamic c = page(t).tailFollow;
    c.request(explicit: true);
    await t.pumpAndSettle();
    expect(eof(t), isTrue);
    expect(c.explicitJumps, 0);
    expect(c.estimatedCorrections, 0);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('R6 pointer defeats queued layout recovery and later content',
      (t) async {
    await mount(t);
    await start(t);
    gateway.append(m27OriginalEighty.substring(0, 1328));
    await t.pump(const Duration(milliseconds: 60));
    await t.pumpAndSettle();
    await t.tap(getLatest());
    final g = await t.startGesture(const Offset(100, 280));
    await g.moveBy(const Offset(0, 100));
    await g.cancel();
    await t.pumpAndSettle();
    final pixels = scroll(t).offset;
    final dynamic c = page(t).tailFollow;
    final moves = c.corrections;
    gateway.append(m27OriginalEighty.substring(1328));
    await t.pump(const Duration(milliseconds: 60));
    await complete(t);
    expect(c.intent, isFalse);
    expect(c.corrections, moves);
    expect(scroll(t).offset, pixels);
    expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('R6 complete1200 never opts into unknown EOF estimate recovery',
      (t) async {
    await mount(t, full: true);
    await t.tap(getLatest());
    await t.pumpAndSettle();
    final dynamic c = page(t).tailFollow;
    expect(c.estimatedCorrections, 0);
    expect(c.explicitJumps, 1);
    expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue);
    expect(c.pending, isFalse);
    await t.pump(const Duration(seconds: 2));
    expect(c.explicitJumps, 1);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('R6 repeated clicks then line replacement discard old recovery',
      (t) async {
    await mount(t);
    final dynamic c = page(t).tailFollow;
    await t.tap(getLatest());
    await t.pumpAndSettle();
    expect(eof(t), isTrue);
    await t.drag(find.byType(ChatReadingView), const Offset(0, 220));
    await t.pumpAndSettle();
    expect(c.intent, isFalse);
    expect(eof(t), isFalse);
    await t.tap(getLatest());
    await t.pumpAndSettle();
    expect(eof(t), isTrue);
    expect(scroll(t).position.extentAfter, lessThanOrEqualTo(1));
    c.request(explicit: true);
    final e = c.epoch;
    c.request(explicit: true);
    expect(c.epoch, greaterThan(e));
    await t.runAsync(() => w.switchStoryLine(w.chat!.state.storyLines.last.id));
    await t.pumpAndSettle();
    expect(c.intent, isFalse);
    expect(c.pending, isFalse);
    expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'R6 keyboard and font invalidate estimate recovery without user intent revival',
      (t) async {
    await mount(t);
    await t.tap(getLatest());
    await t.pumpAndSettle();
    final dynamic c = page(t).tailFollow;
    c.cancel('pointer');
    final jumps = c.estimatedCorrections;
    expect((await reading.save(const ChatReadingValue(factor: 1.5))).verified,
        isTrue);
    await t.pumpAndSettle();
    t.view.viewInsets = const FakeViewPadding(bottom: 160);
    await t.pumpAndSettle();
    t.view.viewInsets = const FakeViewPadding();
    await t.pumpAndSettle();
    addTearDown(t.view.resetViewInsets);
    expect(c.intent, isFalse);
    expect(c.estimatedCorrections, jumps);
    expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('R6 Workspace replacement rejects the old recovery ticket',
      (t) async {
    await mount(t);
    final old = w;
    final dynamic c = page(t).tailFollow;
    c.request(explicit: true);
    w = (await t.runAsync(() async => ChatWorkspace.open(
        api, scenes['normal']!, await api.getSessionMembers(scenes['normal']!),
        gateway: gateway,
        versionHistory: MessageVersionHistory(Engine.instance.db))))!;
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: ChatPage(workspace: w, readingPreferences: reading)));
    await t.pumpAndSettle();
    expect(page(t).tailFollow.intent, isFalse);
    expect(page(t).tailFollow.estimatedCorrections, 0);
    old.updateDraft('old scope');
    await t.pumpAndSettle();
    expect(page(t).tailFollow.intent, isFalse);
    expect(eof(t) || getLatest().evaluate().isNotEmpty, isTrue);
    old.dispose();
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
