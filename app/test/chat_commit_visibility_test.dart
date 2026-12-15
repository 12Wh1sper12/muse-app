import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'chat_tail_follow_test.dart' show TailTestGateway;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'support/chat_m27_fixture.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_feedback_notice.dart';
import 'package:muse_app/ui/chat/chat_host.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/chat/chat_reading_view.dart';
import 'support/session_isolation_fixture.dart';

/// P2-1: a reader confirmed at the measured tail must still reach the saved
/// reply and its action row after the turn commits and history is replaced.
/// A reader who scrolled up must keep the reading position.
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
        key: 'chat_p2_commit_test',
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
      bool tiny = false,
      double height = 640}) async {
    gateway.full = full;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(320, height);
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
  ChatHostState page(WidgetTester t) =>
      t.state<ChatHostState>(find.byType(ChatHost));
  Future<void> start(WidgetTester t) async {
    w.updateDraft('chat_p2 合成');
    unawaited(w.send());
    for (var i = 0; i < 20 && gateway.emit == null; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(gateway.emit, isNotNull);
  }

  Future<void> stream(WidgetTester t) async {
    // One ordinary reply, not a stress projection: the contract only promises
    // the end for a reader whose EOF stays measurable during the stream.
    gateway.append('P2 提交后的真实长度回复。叙事正文在这里持续增长，用于验证提交后底部可达性。');
    await t.pump(const Duration(milliseconds: 60));
    await t.pump(const Duration(milliseconds: 16));
    gateway.append('窗外的雨没有停，灯仍然亮着，叙述继续向前。');
    await t.pump(const Duration(milliseconds: 60));
    await t.pump(const Duration(milliseconds: 16));
    await t.pumpAndSettle();
  }

  const reply = 'P2 提交后的真实长度回复。叙事正文在这里持续增长，用于验证提交后底部可达性。'
      '窗外的雨没有停，灯仍然亮着，叙述继续向前。';

  Future<void> complete(WidgetTester t) async {
    await t.runAsync(() => gateway.finish());
    for (var i = 0; i < 12; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.pumpAndSettle();
  }

  testWidgets(
      'P2-1 committed reply keeps the saved end and actions reachable at a measured tail',
      (t) async {
    await mount(t, tiny: true);
    expect(eof(t), isTrue, reason: 'Precondition: a pristine measured tail');
    await start(t);
    await stream(t);
    await complete(t);
    expect(w.chat!.state.messages.last.content, reply);
    expect(eof(t), isTrue,
        reason:
            '${page(t).tailFollow.snapshot}; pixels=${scroll(t).offset}; max=${scroll(t).position.maxScrollExtent}');
    expect(scroll(t).position.extentAfter, lessThanOrEqualTo(1));
    final reader = t.getRect(find.byType(ChatReadingView));
    final actions = t.getRect(find.byTooltip('重写').last);
    expect(actions.top, greaterThanOrEqualTo(reader.top));
    expect(actions.bottom, lessThanOrEqualTo(reader.bottom));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('P2-1 a reader who scrolled up keeps the position through commit',
      (t) async {
    await mount(t, scene: 'normal');
    final before = scroll(t).offset;
    expect(eof(t), isFalse);
    await start(t);
    await stream(t);
    await complete(t);
    expect(scroll(t).offset, before);
    expect(w.chat!.state.messages.last.content, reply);
    expect(getLatest(), findsOneWidget);
    await t.tap(getLatest());
    await t.pumpAndSettle();
    expect(eof(t), isTrue);
    expect(scroll(t).position.extentAfter, lessThanOrEqualTo(1));
    final reader = t.getRect(find.byType(ChatReadingView));
    final actions = t.getRect(find.byTooltip('重写').last);
    expect(actions.bottom, lessThanOrEqualTo(reader.bottom));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'P2-1 reopen keeps the saved reply reachable at the contract anchor',
      (t) async {
    await mount(t, tiny: true);
    await start(t);
    gateway.append('P2短回复。');
    await t.pump(const Duration(milliseconds: 60));
    await t.pumpAndSettle();
    await complete(t);
    expect(eof(t), isTrue);
    final old = w;
    await t.pumpWidget(const SizedBox.shrink());
    old.dispose();
    w = (await t.runAsync(() async => ChatWorkspace.open(
        api,
        scenes['history1200']!,
        await api.getSessionMembers(scenes['history1200']!),
        gateway: gateway,
        versionHistory: MessageVersionHistory(Engine.instance.db))))!;
    await t.runAsync(() => w.switchStoryLine(w.chat!.state.storyLines.last.id));
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: ChatPage(workspace: w, readingPreferences: reading)));
    await t.pumpAndSettle();
    expect(w.chat!.state.messages.last.content, 'P2短回复。');
    // Nothing in the app persists a reading anchor, so a reopen starts at the
    // top of the saved history. The contract then owes a reachable return to
    // the real end, not a silent claim that the page is already there.
    if (scroll(t).position.extentAfter > 1) {
      expect(eof(t), isFalse);
      expect(getLatest(), findsOneWidget);
      expect(page(t).tailFollow.failed, isFalse);
      await t.tap(getLatest());
      await t.pumpAndSettle();
    }
    expect(eof(t), isTrue);
    expect(scroll(t).position.extentAfter, lessThanOrEqualTo(1));
    final reader = t.getRect(find.byType(ChatReadingView));
    final actions = t.getRect(find.byTooltip('重写').last);
    expect(actions.bottom, lessThanOrEqualTo(reader.bottom));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'P2-1 reopen of a long session keeps the contract path to the saved end',
      (t) async {
    await mount(t, scene: 'normal');
    await start(t);
    gateway.append('P2提交回复。');
    await t.pump(const Duration(milliseconds: 60));
    await t.pumpAndSettle();
    await complete(t);
    final committed = w.chat!.state.messages.length;
    final old = w;
    await t.pumpWidget(const SizedBox.shrink());
    old.dispose();
    w = (await t.runAsync(() async => ChatWorkspace.open(
        api, scenes['normal']!, await api.getSessionMembers(scenes['normal']!),
        gateway: gateway,
        versionHistory: MessageVersionHistory(Engine.instance.db))))!;
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: ChatPage(workspace: w, readingPreferences: reading)));
    await t.pumpAndSettle();
    expect(w.chat!.state.messages.length, committed);
    expect(w.chat!.state.messages.last.content, 'P2提交回复。');
    if (scroll(t).position.extentAfter > 1) {
      expect(getLatest(), findsOneWidget);
      await t.tap(getLatest());
      await t.pumpAndSettle();
    }
    expect(eof(t), isTrue);
    expect(scroll(t).position.extentAfter, lessThanOrEqualTo(1));
    final reader = t.getRect(find.byType(ChatReadingView));
    expect(t.getRect(find.textContaining('P2提交回复')).bottom,
        lessThanOrEqualTo(reader.bottom));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'P2-1 an empty reply at the bottom shows its failure and retry in the reader',
      (t) async {
    // Real loopback SSE so the empty-reply path is the production one, with a
    // padded history so the reader has a genuine tail.
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final api2 = legacyChatApi(db);
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    // Bind outside the fake-async zone: the server's idle timer must be real,
    // otherwise the test binding reports a pending timer at teardown.
    final server = (await t
        .runAsync(() => HttpServer.bind(InternetAddress.loopbackIPv4, 0)))!;
    const storage =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() async {
      messenger.setMockMethodCallHandler(storage, null);
      await server.close(force: true);
      HttpOverrides.global = previous;
    });
    messenger.setMockMethodCallHandler(storage, (call) async {
      final key = (call.arguments as Map?)?['key'];
      return switch (key) {
        'default_model' => 'emptyreply:actor',
        'base_url_emptyreply' => 'http://127.0.0.1:${server.port}/v1',
        _ => null,
      };
    });
    await t.runAsync(() async {
      server.listen((request) async {
        await utf8.decoder.bind(request).join();
        final response = request.response;
        response.headers.contentType = ContentType('text', 'event-stream');
        String frame(Object value) => 'data: ${jsonEncode(value)}\n\n';
        response.write(frame({
          'choices': [
            {
              'delta': {'content': ''},
            }
          ],
        }));
        response.write(frame({
          'choices': [
            {
              'delta': <String, Object?>{},
              'finish_reason': 'stop',
            }
          ],
        }));
        response.write('data: [DONE]\n\n');
        await response.close();
      });
    });
    final owners = [
      (await api2.createCard({
        'name': 'actor',
        'default_model_id': 'emptyreply:actor',
      }))['id'] as String,
    ];
    final session = await api2.createSession(
        mode: 'single', memberIds: owners, speakerStrategy: 'manual');
    for (var i = 0; i < 30; i++) {
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'p2-history-$i',
            sessionId: session.id,
            role: i % 2 == 0 ? 'user' : 'assistant',
            content: Value('P2 历史第$i条。${List.filled(6, '正文继续向前。').join()}'),
          ));
    }
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    w = (await t.runAsync(() async => ChatWorkspace.open(
        api2, session.id, owners,
        gateway: ApiChatGateway(api2),
        versionHistory: MessageVersionHistory(db))))!;
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: ChatPage(workspace: w, readingPreferences: reading)));
    await t.pumpAndSettle();
    scroll(t).jumpTo(scroll(t).position.maxScrollExtent);
    await t.pumpAndSettle();
    expect(eof(t), isTrue, reason: 'Precondition: reader at the measured tail');

    w.updateDraft('P2 空回复');
    unawaited(w.send());
    // Wait for the turn to actually start, then for it to leave the busy phase:
    // send() hands off through microtasks, so the first check can still be idle.
    for (var i = 0; i < 40 && !w.chat!.state.busy; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 16));
    }
    for (var i = 0; i < 200 && w.chat!.state.busy; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.pumpAndSettle();
    expect(w.chat!.state.busy, isFalse,
        reason: 'phase=${w.chat!.state.phase}; error=${w.error}; '
            'feedback=${w.chat!.state.feedback?.message}; '
            'starting=${w.starting}; canSend=${w.canSend}');
    expect(w.chat!.state.feedback!.error, isTrue);
    expect(w.chat!.state.feedback!.action, '重试');
    // The notice is in the lazy footer: assert its real rect inside the reader,
    // not merely that some widget exists somewhere.
    final notice = find.byKey(const Key('chat-feedback-notice'));
    final action = find.byKey(const Key('chat-feedback-action'));
    expect(notice, findsOneWidget);
    expect(action, findsOneWidget);
    final reader = t.getRect(find.byType(ChatReadingView));
    final actionRect = t.getRect(action);
    expect(actionRect.top, greaterThanOrEqualTo(reader.top - 1));
    expect(actionRect.bottom, lessThanOrEqualTo(reader.bottom + 1),
        reason: page(t).tailFollow.snapshot.toString());
    expect(scroll(t).position.extentAfter, lessThanOrEqualTo(1));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
