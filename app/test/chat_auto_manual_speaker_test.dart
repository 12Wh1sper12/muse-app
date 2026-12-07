import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'support/session_isolation_fixture.dart';

/// M2-5 F2：manual 群聊手动选择 B 后启动自动轮次，真实请求由规划器
/// 选出的角色执行；停止后手动选择仍是 B，显式发送归 B。文件 SQLite、
/// 现有 API 与受控 HTTP/SSE；无外部模型服务。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late HttpServer server;
  late ApiClient api;
  late String a, b, sid;
  late Map<String, String> bindings;
  HttpOverrides? previous;
  final bodies = <String>[];
  final workspaces = <ChatWorkspace>[];

  Future<ChatWorkspace> open() async {
    final w = await ChatWorkspace.open(api, sid, [a, b],
        versionHistory: MessageVersionHistory(Engine.instance.db));
    workspaces.add(w);
    return w;
  }

  setUp(() async {
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-m25f2-');
    await Engine.initForTesting(filePath: '${dir.path}/manual-auto.db');
    api = legacyChatApi(Engine.instance.db);
    bodies.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      bodies.add(await utf8.decoder.bind(request).join());
      request.response.headers.contentType =
          ContentType('text', 'event-stream');
      request.response.write('data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': 'F2_REPLY_${bodies.length}'}
              }
            ]
          })}\n\n');
      request.response.write(
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      await request.response.close();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
      final key = (call.arguments as Map?)?['key'];
      return key == 'base_url_m25f2local'
          ? 'http://127.0.0.1:${server.port}/v1'
          : key == 'default_model'
              ? 'mock:m25f2'
              : null;
    });
    Future<String> card(String name) async => (await api.createCard({
          'name': name,
          'description': 'F2_${name}_REV0',
          'first_mes': '',
          'default_model_id': 'm25f2local:actor'
        }))['id'] as String;
    a = await card('A');
    b = await card('B');
    sid = (await api.createSession(mode: 'group', memberIds: [a, b])).id;
    bindings = await api.getSessionBindings(sid);
  });

  tearDown(() async {
    for (final w in workspaces) {
      w.dispose();
    }
    workspaces.clear();
    await server.close(force: true);
    await Engine.instance.db.close();
    Engine.reset();
    HttpOverrides.global = previous;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    await dir.delete(recursive: true);
  });

  test(
      'manual choice of B stays selected while automatic ticks speak by strategy',
      () async {
    final w = await open();
    expect(w.chat!.state.selectedSpeaker, a,
        reason: 'manual 群聊打开时默认选择首位成员');
    w.chat!.selectSpeaker(b);
    expect(w.chat!.state.selectedSpeaker, b);

    w.chat!.toggleAutoMode();
    expect(w.chat!.state.autoMode, isTrue);
    await w.chat!.autoTick();
    expect(bodies, hasLength(1));
    expect(bodies.single, contains('F2_A_REV0'),
        reason: '自动轮次沿用现有规划器：manual 无 override 时选首位成员 A');
    expect(bodies.single, isNot(contains('F2_B_REV0')));
    expect(w.chat!.state.selectedSpeaker, b,
        reason: '自动运行不得清空或改写手动选择');
    final autoRow = (await Engine.instance.db
            .select(Engine.instance.db.messages)
            .get())
        .where((r) => r.role == 'assistant')
        .single;
    expect(autoRow.characterId, a);
    expect(jsonDecode(autoRow.provenance!)['card_revision_id'], bindings[a]);

    w.chat!.stop();
    expect(w.chat!.state.autoMode, isFalse);
    expect(w.chat!.state.selectedSpeaker, b,
        reason: '停止后保留 B 的手动选择，不偷偷切换');

    w.updateDraft('after stop');
    await w.send();
    expect(bodies, hasLength(2));
    expect(bodies.last, contains('F2_B_REV0'),
        reason: '停止后的显式发送按手动选择由 B 执行');
    final rows = (await Engine.instance.db
            .select(Engine.instance.db.messages)
            .get())
        .where((r) => r.role == 'assistant')
        .toList();
    expect(rows.last.characterId, b);
    expect(jsonDecode(rows.last.provenance!)['card_revision_id'], bindings[b]);
  });
}
