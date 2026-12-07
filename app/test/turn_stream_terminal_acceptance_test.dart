import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/llm/providers.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';
import 'support/turn_live_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;
  late AppDatabase db;
  late HttpOverrides? previous;
  var ending = 'eof';
  final bodies = <Map<String, dynamic>>[];
  setUp(() async {
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
    bodies.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      bodies.add(jsonDecode(await utf8.decoder.bind(req).join())
          as Map<String, dynamic>);
      req.response.headers.contentType = ContentType('text', 'event-stream');
      req.response.write(
          'data: {"choices":[{"delta":{"content":"Partial visible text"}}]}\n\n');
      if (ending == 'done') req.response.write('data: [DONE]\n\n');
      if (ending == 'finish') {
        req.response.write(
            'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n');
      }
      if (ending == 'length') {
        req.response.write(
            'data: {"choices":[{"delta":{},"finish_reason":"length"}]}\n\n');
      }
      if (ending == 'tools') {
        req.response.write(
            'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call-1","type":"function","function":{"name":"read_history","arguments":"{}"}}]},"finish_reason":"tool_calls"}]}\n\n');
      }
      await req.response.close().catchError((Object _) {});
    });
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            channel,
            (call) async =>
                (call.arguments as Map)['key'] == 'base_url_task5_terminal'
                    ? 'http://127.0.0.1:${server.port}/v1'
                    : null);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await seedTurnLiveFixture(db);
    await (db.update(db.conversations)..where((t) => t.id.equals('s1'))).write(
        const ConversationsCompanion(
            modelOverride: Value('task5_terminal:model')));
  });
  tearDown(() async {
    await db.close();
    await server.close(force: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
            null);
    HttpOverrides.global = previous;
  });
  Future<List<SpeakerResult>> generate(
          {bool gated = true, CancelToken? token, GenerationEvents? events}) =>
      handleUser(db,
          sessionId: 's1',
          content: 'hello',
          cards: const {},
          cancelToken: token,
          events: events,
          turnCoordinator: gated
              ? TurnCoordinator(repository: TurnRepository(db), ownerId: 'o')
              : null,
          runId: 'r',
          attemptId: 'a');
  test(
      'gated writer clean EOF without terminal marker cannot commit partial turn',
      () async {
    ending = 'eof';
    final before = await liveBusinessRows(db);
    expect(await generate(), isEmpty);
    expect(await liveBusinessRows(db), before);
    expect((await TurnRepository(db).getRun('r'))!.phase, TurnRunPhase.failed);
  });
  for (final mode in ['done', 'finish', 'length']) {
    test(
        'gated writer accepts $mode terminal without sending policy as payload',
        () async {
      ending = mode;
      expect(await generate(), hasLength(2));
      expect(
          bodies.every((b) =>
              !b.containsKey('require_stream_terminal') &&
              !b.containsKey('requireStreamTerminal')),
          true);
    });
  }
  test(
      'gated cancellation without terminal remains cancelled with no business writes',
      () async {
    ending = 'eof';
    final before = await liveBusinessRows(db);
    final token = CancelToken();
    expect(await generate(token: token, events: _Cancel(token)), isEmpty);
    expect(await liveBusinessRows(db), before);
    expect(
        (await TurnRepository(db).getRun('r'))!.phase, TurnRunPhase.cancelled);
  });
  test('default legacy clean EOF compatibility is unchanged', () async {
    ending = 'eof';
    expect(await generate(gated: false), hasLength(2));
    expect(
        (await db.select(db.messages).get())
            .where((r) => r.role == 'assistant'),
        hasLength(2));
  });
  test(
      'strict local stream policy accepts tool_calls terminal and accumulates tools',
      () async {
    ending = 'tools';
    final model = OpenAICompatProvider(
        id: 'test',
        label: 'Test',
        model: 'model',
        baseUrl: 'http://127.0.0.1:${server.port}/v1');
    final result = await model.streamWithResult(
        const [
          {'role': 'user', 'content': 'hello'}
        ],
        params: const LLMParams(requireStreamTerminal: true),
        tools: const []);
    expect(result.finishReason, 'tool_calls');
    expect(result.toolCalls.single.id, 'call-1');
  });
}

class _Cancel extends GenerationEvents {
  final CancelToken cancel;
  _Cancel(this.cancel);
  @override
  void onSpeakerStart(String c, String name) {}
  @override
  void onToken(String c, String text) => cancel.cancel();
  @override
  void onSpeakerEnd(String c, String id, String content) {}
  @override
  void onChoices(List<Map<String, String>> choices) {}
  @override
  void onError(String content) {}
  @override
  void onDone() {}
}
