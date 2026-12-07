import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'support/session_isolation_fixture.dart';

// Local real HTTP/SSE transport with deterministic faults. This is not evidence
// that the external provider emitted a late event or failed in the same way.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late HttpServer server;
  late AppDatabase db;
  late String sid;
  HttpOverrides? originalHttpOverrides;
  var mode = 'error';
  var requests = 0;

  setUp(() async {
    originalHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    await Engine.initForTesting();
    db = Engine.instance.db;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    requests = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final key = (call.arguments as Map)['key'];
      if (key == 'base_url_acceptance') {
        return 'http://127.0.0.1:${server.port}/v1';
      }
      return null;
    });
    server.listen((request) async {
      await request.drain<void>();
      final r = request.response;
      if (mode == 'empty') {
        r.statusCode = 503;
        r.write('acceptance unavailable');
        await r.close();
        return;
      }
      r.headers.contentType = ContentType('text', 'event-stream');
      r.bufferOutput = false;
      final continuing = mode == 'continue' && requests++ == 0;
      final text = continuing ? 'FIRST_' : 'PARTIAL';
      if (mode == 'drop') r.contentLength = 100000;
      r.write('data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': text}
              }
            ]
          })}\n\n');
      await r.flush();
      if (mode == 'drop') {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        // Closing an incomplete Content-Length response terminates the socket
        // and makes the client report transport failure after the delta.
        await r.close().catchError((Object _) {});
        return;
      }
      if (continuing || mode == 'ok') {
        r.write('data: ${jsonEncode({
              'choices': [
                {'delta': {}, 'finish_reason': continuing ? 'length' : 'stop'}
              ]
            })}\n\ndata: [DONE]\n\n');
      } else {
        r.write('data: ${jsonEncode({
              'error': {'message': 'acceptance stream fault'}
            })}\n\n');
      }
      await r.close();
    });
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
        id: 'c1',
        name: 'Acceptance',
        data: const Value('{"name":"Acceptance"}')));
    sid = (await legacyChatApi(Engine.instance.db).createSession(
            mode: 'single',
            memberIds: ['c1'],
            modelOverride: 'acceptance:model'))
        .id;
  });
  tearDown(() async {
    await server.close(force: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    Engine.reset();
    HttpOverrides.global = originalHttpOverrides;
  });

  Future<void> generate(_Events events, {String? reply}) async {
    await handleUser(db,
        sessionId: sid,
        content: reply == null ? 'hello' : '',
        cards: {
          'c1': {'name': 'Acceptance'}
        },
        events: events,
        replyToMessageId: reply,
        skipUserSave: reply != null);
  }

  for (final fault in ['error', 'drop', 'continue']) {
    test('SSE $fault preserves emitted text once and reports error after end',
        () async {
      mode = fault;
      final events = _Events();
      await generate(events);
      final rows = await db.select(db.messages).get();
      final expected = fault == 'continue' ? 'FIRST_PARTIAL' : 'PARTIAL';
      expect(rows.where((m) => m.role == 'assistant').single.content, expected);
      expect(events.content, expected);
      expect(
          events.order.indexOf('end'), lessThan(events.order.indexOf('error')));
      expect(events.order.last, 'done');
    });
  }

  test('failed regeneration with no token keeps source selected and successors',
      () async {
    mode = 'empty';
    await seedReply(db, sid);
    await generate(_Events(), reply: 'original');
    final rows = await legacyChatApi(Engine.instance.db).getMessages(sid);
    expect(
        rows.map((m) => m.messageId), containsAll(['original', 'successor']));
    expect(
        (await (db.select(db.messages)..where((t) => t.id.equals('original')))
                .getSingle())
            .isSelected,
        isTrue);
  });

  test('successful regeneration selects replacement and removes successors',
      () async {
    mode = 'ok';
    await seedReply(db, sid);
    await generate(_Events(), reply: 'original');
    final selected = await legacyChatApi(Engine.instance.db).getMessages(sid);
    expect(selected.map((m) => m.content), contains('PARTIAL'));
    expect(selected.map((m) => m.messageId), isNot(contains('original')));
    expect(selected.map((m) => m.messageId), isNot(contains('successor')));
    final versions = await legacyChatApi(Engine.instance.db).getMessageVersions(sid, 'group');
    expect(versions, hasLength(2));
  });

  test('replacement SQL failure rolls selection and successor deletion back',
      () async {
    mode = 'ok';
    await seedReply(db, sid);
    await db.customStatement(
        "CREATE TRIGGER reject_acceptance_reply BEFORE INSERT ON messages WHEN NEW.content = 'PARTIAL' BEGIN SELECT RAISE(ABORT, 'acceptance insert failure'); END");
    await expectLater(
        generate(_Events(), reply: 'original'), throwsA(isA<Exception>()));
    final rows = await legacyChatApi(Engine.instance.db).getMessages(sid);
    expect(
        rows.map((m) => m.messageId), containsAll(['original', 'successor']));
    await db.customStatement('DROP TRIGGER reject_acceptance_reply');
    await generate(_Events(), reply: 'original');
    final retried = await legacyChatApi(Engine.instance.db).getMessages(sid);
    expect(retried.map((m) => m.content).where((x) => x == 'PARTIAL'),
        hasLength(1));
    expect(retried.map((m) => m.messageId), isNot(contains('original')));
    expect(retried.map((m) => m.messageId), isNot(contains('successor')));
    expect(await legacyChatApi(Engine.instance.db).getMessageVersions(sid, 'group'), hasLength(2));
  });
}

Future<void> seedReply(AppDatabase db, String sid) async {
  final time = DateTime.now().subtract(const Duration(seconds: 5));
  await db.into(db.messages).insert(MessagesCompanion.insert(
      id: 'original',
      sessionId: sid,
      role: 'assistant',
      characterId: const Value('c1'),
      content: const Value('ORIGINAL'),
      groupId: const Value('group'),
      createdAt: Value(time)));
  await db.into(db.messages).insert(MessagesCompanion.insert(
      id: 'successor',
      sessionId: sid,
      role: 'user',
      content: const Value('SUCCESSOR'),
      createdAt: Value(time.add(const Duration(seconds: 1)))));
}

class _Events extends GenerationEvents {
  final order = <String>[];
  String content = '';
  @override
  void onSpeakerStart(String characterId, String characterName) {}
  @override
  void onToken(String characterId, String token) {}
  @override
  void onChoices(List<Map<String, String>> choices) {}
  @override
  void onSpeakerEnd(String characterId, String messageId, String content) {
    this.content = content;
    order.add('end');
  }

  @override
  void onError(String content) => order.add('error');
  @override
  void onDone() => order.add('done');
}
