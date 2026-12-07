import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/llm/chat_params.dart';
import 'support/session_isolation_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('真实HTTP生成已知参数保持，extras不注入请求；生成中配置入口拒绝', () async {
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    final dir = await Directory.systemTemp.createTemp('m26b-wire-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final bodies = <Map<String, dynamic>>[];
    Completer<void>? gate;
    final arrived = Completer<void>();
    server.listen((request) async {
      bodies.add(jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>);
      if (gate != null) {
        arrived.complete();
        await gate.future;
      }
      request.response.headers.contentType =
          ContentType('text', 'event-stream');
      request.response
          .write('data: {"choices":[{"delta":{"content":"M26B_REPLY"}}]}\n\n');
      request.response.write(
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      await request.response.close();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final key = (call.arguments as Map)['key'];
      return key == 'base_url_m26bwire'
          ? 'http://127.0.0.1:${server.port}/v1'
          : null;
    });
    ChatWorkspace? w;
    try {
      await Engine.initForTesting(filePath: '${dir.path}/wire.db');
      final api = legacyChatApi(Engine.instance.db);
      final card = (await api.createCard({
        'name': '参数角色',
        'description': '测试',
        'default_model_id': 'm26bwire:actor'
      }))['id'] as String;
      final sid =
          (await api.createSession(mode: 'single', memberIds: [card])).id;
      const p = ChatParams(temperature: 0.45, topP: 0.85, maxTokens: 321);
      await api.updateChatParams(sid, p);
      w = await ChatWorkspace.open(api, sid, [card],
          versionHistory: MessageVersionHistory(Engine.instance.db));
      w.updateDraft('第一次');
      await w.send();
      final withExtras = jsonDecode(p.toJson()) as Map<String, dynamic>;
      withExtras['future'] = {
        'nested': [1, null, true]
      };
      await api.updateChatParams(
          sid, ChatParams.fromJson(jsonEncode(withExtras)).copyWith());
      gate = Completer<void>();
      w.updateDraft('第二次');
      final sending = w.send();
      await arrived.future;
      expect(await w.openConfiguration(), isNull);
      expect(w.chat!.state.busy, isTrue);
      gate.complete();
      await sending;
      expect(bodies.length, 2);
      for (final b in bodies) {
        expect(b['temperature'], 0.45);
        expect(b['top_p'], 0.85);
        expect(b['max_tokens'], 321);
        expect(b.containsKey('future'), isFalse);
      }
    } finally {
      if (gate != null && !gate.isCompleted) gate.complete();
      w?.dispose();
      await server.close(force: true);
      await Engine.instance.db.close();
      Engine.reset();
      HttpOverrides.global = old;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await dir.delete(recursive: true);
    }
  });
}
