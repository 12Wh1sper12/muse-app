// ChatHost 是新旧聊天页共用的宿主：不经过 ChatPage，也能直接搭出一个界面，
// 拿到工作区、阅读滚动、返回和生命周期处理。
import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/chat/message_version_history.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/ui/chat/chat_host.dart';

import 'support/chat_m27_fixture.dart';
import 'support/session_isolation_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late AppDatabase db;
  late ApiClient api;
  late String actor;
  late ChatReadingPreferences reading;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (_) async => null);
    db = (await Engine.initForTesting()).db;
    api = legacyChatApi(db);
    actor = (await api.createCard({'name': '守灯人', 'first_mes': '灯亮了。'}))[
        'id'] as String;
    reading = ChatReadingPreferences(
        key: 'chat_host_test', read: () async => '', write: (_) async {});
    await reading.load();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    Engine.reset();
  });

  Future<ChatWorkspace> open(WidgetTester tester) async =>
      (await tester.runAsync(() async {
        final session = await api.createSession(
            mode: 'single', memberIds: [actor], name: '宿主测试');
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: 'host-history-${session.id}',
              sessionId: session.id,
              role: 'assistant',
              characterId: Value(actor),
              content: const Value('第一段历史。'),
            ));
        return ChatWorkspace.open(api, session.id, [actor],
            versionHistory: MessageVersionHistory(db),
            gateway: M27HistoryGateway(api),
            coordinator: false);
      }))!;

  /// A surface that is not ChatPage: a bare list, a back button and the
  /// host's state, as a new mode shell would use it.
  Widget surface(BuildContext context, ChatHostState host) {
    final messages = host.workspace.chat?.state.messages ?? const [];
    return Scaffold(
      body: Column(children: [
        Text('scene:${host.scene}'),
        Expanded(
          child: host.instrumentReader(ListView(
            key: host.readerKey,
            controller: host.scroll,
            children: [
              for (final ChatMessage m in messages) Text(m.content),
              SizedBox(key: host.tailEndKey, height: 1),
            ],
          )),
        ),
        TextButton(onPressed: host.leave, child: const Text('返回')),
      ]),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('a new surface runs on the host and leaving disposes the workspace',
      (tester) async {
    final workspace = await open(tester);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: const Scaffold(body: Text('上一页')),
    ));
    unawaited(navigator.currentState!.push<void>(MaterialPageRoute(
      builder: (_) => ChatHost(
        workspace: workspace,
        readingPreferences: reading,
        builder: surface,
      ),
    )));
    await settle(tester);
    expect(find.text('第一段历史。'), findsOneWidget);
    final host = tester.state<ChatHostState>(find.byType(ChatHost));
    expect(identical(host.workspace, workspace), isTrue);
    expect(host.scroll.hasClients, isTrue);

    await tester.tap(find.text('返回'));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.text('上一页'), findsOneWidget);
    expect(find.byType(ChatHost), findsNothing);
    expect(() => workspace.addListener(() {}), throwsStateError,
        reason: 'the host owns and disposes its workspace');
  });

  testWidgets('system back runs the same leave path', (tester) async {
    final workspace = await open(tester);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: const Scaffold(body: Text('上一页')),
    ));
    unawaited(navigator.currentState!.push<void>(MaterialPageRoute(
      builder: (_) => ChatHost(
        workspace: workspace,
        readingPreferences: reading,
        builder: surface,
      ),
    )));
    await settle(tester);
    expect(await navigator.currentState!.maybePop(), isTrue);
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.text('上一页'), findsOneWidget);
  });
}
