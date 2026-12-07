import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'support/session_isolation_fixture.dart';

/// M2-5 F2 Widget 回归：manual 群聊选择 B 后启动自动轮次，输入区不得
/// 把 B 标为当前自动发言角色；停止后手动选择仍显示 B。真实组件 +
/// 文件 SQLite + 受控 HTTP/SSE；无外部模型服务。
void main() {
  testWidgets(
      'manual selection of B is never presented as the automatic speaker',
      (tester) async {
    const storage =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    late String baseUrl;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
      final key = (call.arguments as Map?)?['key'];
      return key == 'base_url_m25f2w'
          ? baseUrl
          : key == 'default_model'
              ? 'mock:m25f2w'
              : null;
    });
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    late Directory dir;
    late HttpServer server;
    final bodies = <String>[];
    late List<String> members;
    final w = (await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('muse-m25f2w-');
      await Engine.initForTesting(filePath: '${dir.path}/caption.db');
      final api = legacyChatApi(Engine.instance.db);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://127.0.0.1:${server.port}/v1';
      server.listen((request) async {
        bodies.add(await utf8.decoder.bind(request).join());
        request.response.headers.contentType =
            ContentType('text', 'event-stream');
        request.response.write('data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': 'F2W_REPLY_${bodies.length}'}
                }
              ]
            })}\n\n');
        request.response.write(
            'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
        await request.response.close();
      });
      Future<String> card(String name) async => (await api.createCard({
            'name': name,
            'description': 'F2W_${name}_REV0',
            'first_mes': '',
            'default_model_id': 'm25f2w:actor'
          }))['id'] as String;
      final a = await card('A');
      final b = await card('B');
      final sid =
          (await api.createSession(mode: 'group', memberIds: [a, b])).id;
      members = [a, b];
      return ChatWorkspace.open(api, sid, [a, b],
          versionHistory: MessageVersionHistory(Engine.instance.db));
    }))!;
    await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: ChatPage(workspace: w)));
    await tester.pumpAndSettle();
    expect(find.text('下一位发言：A'), findsOneWidget);

    w.chat!.selectSpeaker(members[1]);
    await tester.pump();
    expect(find.text('下一位发言：B'), findsOneWidget);

    w.chat!.toggleAutoMode();
    await tester.pump();
    expect(w.chat!.state.autoMode, isTrue);
    expect(find.text('下一位发言：B'), findsNothing,
        reason: '自动轮次由现有规划器按策略选角，不得把手动选择的 B 标为当前发言角色');
    expect(find.text('自动进行中'), findsOneWidget);

    await tester.runAsync(() => w.chat!.autoTick());
    await tester.pump();
    expect(bodies, hasLength(1));
    expect(bodies.single, contains('F2W_A_REV0'), reason: '真实自动请求由首位成员 A 执行');
    expect(find.text('下一位发言：B'), findsNothing);
    expect(find.text('自动进行中'), findsOneWidget);

    w.chat!.stop();
    await tester.pump();
    expect(w.chat!.state.autoMode, isFalse);
    expect(find.text('下一位发言：B'), findsOneWidget, reason: '停止后手动选择仍为 B');
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await server.close(force: true);
      await Engine.instance.db.close();
      Engine.reset();
      await dir.delete(recursive: true);
    });
    HttpOverrides.global = previous;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
  });
}
