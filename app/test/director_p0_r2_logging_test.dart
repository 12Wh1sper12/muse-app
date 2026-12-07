import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/agent/director_agent.dart';
import 'package:muse_app/core/agent/gateway.dart';
import 'package:muse_app/core/agent/tool.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/chat/isolation.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/util.dart';

class _DirectorModel extends LLMModel {
  _DirectorModel() : super(id: 'test', label: 'test');
  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams()}) async* {
    yield '<director_update>\nbrief: R2_SECRET_NEEDLE\n</director_update>';
  }
}

class _Unprintable implements Exception {
  @override
  String toString() => throw StateError('R2_SECRET_EXCEPTION');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('R2 actual VM Logging events contain only safe privacy diagnostics',
      () async {
    final info = await developer.Service.controlWebServer(enable: true);
    final uri = info.serverUri;
    if (uri == null) {
      markTestSkipped(
          'Run with flutter test --enable-vmservice --no-dds to capture Logging events');
      return;
    }
    final socket = await WebSocket.connect(
        uri.replace(scheme: 'ws', path: '${uri.path}ws').toString());
    final logs = <String>[];
    final subscribed = Completer<void>();
    final drained = Completer<void>();
    final listener = socket.listen((data) {
      final json = jsonDecode(data as String) as Map;
      if (json['id'] == 'listen') subscribed.complete();
      final record = json['params']?['event']?['logRecord'];
      if (record != null) {
        final text = record['message']['valueAsString'] as String? ?? '';
        logs.add(text);
        if (text == 'R2_LOG_DRAIN') drained.complete();
      }
    });
    addTearDown(() async {
      await listener.cancel();
      await socket.close();
    });
    socket.add(jsonEncode({
      'jsonrpc': '2.0',
      'id': 'listen',
      'method': 'streamListen',
      'params': {'streamId': 'Logging'}
    }));
    await subscribed.future.timeout(const Duration(seconds: 5));
    expect(
        () => assertNoLeak(['R2_SECRET_NEEDLE'], ['r2_secret_ne'],
            label: 'R2_SECRET_LABEL'),
        throwsA(isA<LeakException>()));
    logSwallowed('director_observer', _Unprintable(), redact: true);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final result = await runDirectorAgent(
        llm: _DirectorModel(),
        config: const DirectorConfig(
            enabled: true, knowledgeMode: DirectorKnowledgeMode.theater),
        gateway: ToolGateway(),
        context: ToolContext(db: db, sessionId: 'r2'),
        history: [],
        secretNeedles: ['r2_secret_ne']);
    expect(result.leakWarnings, ['privacy_hit_1']);
    const storage =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (_) async => null);
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null));
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
        id: 'rolelog', memberIds: const Value('["a","b"]')));
    await handleUser(db,
        sessionId: 'rolelog',
        content: 'R2_SECRET_NEEDLE',
        onlySpeakerId: 'a',
        defaultProvider: 'mock',
        cards: {
          'a': {'name': 'A'},
          'b': {'name': 'B', 'private': 'R2_SECRET_NEEDLE'}
        });
    developer.log('R2_LOG_DRAIN');
    await drained.future.timeout(const Duration(seconds: 5));
    expect(logs, contains('privacy_leak category=prompt_tripwire count=1'));
    expect(logs, contains('privacy_leak category=director_output count=1'));
    expect(logs, contains('privacy_leak category=character_output count=1'));
    expect(
        logs,
        contains(
            '{"location":"director_observer","error_type":"_Unprintable"}'));
    expect(logs.join(), isNot(contains('R2_SECRET')));
    expect(logs.join(), isNot(contains('r2_secret')));
    final dest = Platform.environment['P0_R2_EVIDENCE_DIR'];
    if (dest != null) {
      await File('$dest/vm-logging-events.json')
          .writeAsString(jsonEncode(logs));
    }
  });
}
