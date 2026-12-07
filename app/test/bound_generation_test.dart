import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/agent/tool.dart';
import 'package:muse_app/core/agent/tools/builtin_readonly.dart';
import 'package:muse_app/core/embed.dart';
import 'support/session_isolation_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late AppDatabase db;
  late ApiClient api;
  late HttpServer server;
  HttpOverrides? previous;
  late String a, b, sid;
  final bodies = <String>[];
  Completer<void>? enteredStream, releaseStream, enteredModel, releaseModel;
  setUp(() async {
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
    bodies.clear();
    enteredStream = null;
    releaseStream = null;
    enteredModel = null;
    releaseModel = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      bodies.add(await utf8.decoder.bind(request).join());
      if (enteredStream != null && !enteredStream!.isCompleted) {
        enteredStream!.complete();
      }
      await releaseStream?.future;
      request.response.headers.contentType =
          ContentType('text', 'event-stream');
      request.response.write(
          'data: {"choices":[{"delta":{"content":"BOUND_REPLY"}}]}\n\ndata: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      await request.response.close();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
      if (call.method != 'read') return null;
      final key = (call.arguments as Map)['key'];
      if (key == 'base_url_batch3local') {
        return 'http://127.0.0.1:${server.port}/v1';
      }
      if (key == 'default_model') {
        if (enteredModel != null && !enteredModel!.isCompleted) {
          enteredModel!.complete();
        }
        await releaseModel?.future;
        return 'mock';
      }
      return null;
    });
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = legacyChatApi(db);
    a = (await api.createCard({
      'name': 'A',
      'description': 'BOUND_ORIGINAL_CARD',
      'default_model_id': 'batch3local:writer'
    }))['id'] as String;
    b = (await api.createCard({'name': 'B', 'description': 'B_CARD'}))['id']
        as String;
    sid = (await api.startGameChat(
            operationId: 'new',
            cardId: a,
            opening: GameChatOpening.firstMes('BOUND_PUBLIC_HISTORY')))
        .sessionId;
  });
  tearDown(() async {
    if (releaseStream != null && !releaseStream!.isCompleted) {
      releaseStream!.complete();
    }
    if (releaseModel != null && !releaseModel!.isCompleted) {
      releaseModel!.complete();
    }
    await server.close(force: true);
    await db.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    HttpOverrides.global = previous;
  });

  for (final gate in [false, true]) {
    test(
        'actual provider and ReadCard use bound revision; private cross-session memory absent gate=$gate',
        () async {
      final old = await api.createSession(mode: 'single', memberIds: [a]);
      await db.customStatement(
          "UPDATE conversations SET memory_scope='legacy' WHERE id=?",
          [old.id]);
      final emb = LocalHashEmbedder();
      await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: 'old-secret',
          sessionId: old.id,
          characterId: Value(a),
          content: const Value('CROSS_SESSION_PRIVATE_NEEDLE'),
          embedding: Value(jsonEncode(emb.embed('query private')))));
      await api.updateCard(a, {'description': 'GLOBAL_UNACCEPTED_CARD'});
      final metadata = await ApiChatGateway(api).loadMetadata(sid, []);
      final tool = await ReadCardTool()
          .execute({'card_id': a}, ToolContext(db: db, sessionId: sid));
      expect(tool.isError, isFalse);
      expect(tool.content, contains('BOUND_ORIGINAL_CARD'));
      expect(tool.content, isNot(contains('GLOBAL_UNACCEPTED_CARD')));
      final results = await handleUser(db,
          sessionId: sid,
          content: 'query private',
          cards: {a: await api.getCard(a)},
          embedder: emb,
          turnCoordinator: gate
              ? TurnCoordinator(
                  repository: TurnRepository(db), ownerId: 'batch3-test')
              : null);
      expect(results, hasLength(1));
      expect(bodies, hasLength(1));
      expect(bodies.single, contains('BOUND_ORIGINAL_CARD'));
      expect(bodies.single, contains('BOUND_PUBLIC_HISTORY'));
      expect(bodies.single, isNot(contains('GLOBAL_UNACCEPTED_CARD')));
      expect(bodies.single, isNot(contains('CROSS_SESSION_PRIVATE_NEEDLE')));
      expect(
          (await db.select(db.messages).get())
              .where((r) => r.content == 'BOUND_REPLY'),
          hasLength(1));
      expect(metadata.memberRevisions[a],
          isNot((await api.listCardRevisions(a)).last.id));
    });

    test(
        'member and explicit revision changes rejected throughout provider await gate=$gate',
        () async {
      final gateway = ApiChatGateway(api);
      final frozen = await gateway.loadMetadata(sid, []);
      await api.updateCard(a, {'description': 'NEXT_CARD'});
      final next = (await api.listCardRevisions(a)).last.id;
      enteredStream = Completer<void>();
      releaseStream = Completer<void>();
      final pending = gateway.generate(
          ChatTurnRequest(
              sessionId: sid,
              storyLineId: 'main',
              content: 'query',
              cards: frozen.cards,
              memberRevisions: frozen.memberRevisions,
              coordinator: gate),
          ChatCancellation(),
          (_) {});
      await enteredStream!.future.timeout(const Duration(seconds: 10));
      await expectLater(
          api.updateSessionMembers(sid, [a, b]), throwsStateError);
      await expectLater(
          api.upgradeSessionCard(sid, a,
              expectedRevisionId: frozen.memberRevisions[a]!,
              targetRevisionId: next),
          throwsStateError);
      releaseStream!.complete();
      expect((await pending).outcome, ChatTurnOutcome.committed);
      expect(await api.getSessionBindings(sid), frozen.memberRevisions);
      await api.upgradeSessionCard(sid, a,
          expectedRevisionId: frozen.memberRevisions[a]!,
          targetRevisionId: next);
      expect((await api.getSessionBindings(sid))[a], next);
    });

    test(
        'version changed during model resolution rejects frozen request before provider or message save gate=$gate',
        () async {
      final gateway = ApiChatGateway(api);
      final frozen = await gateway.loadMetadata(sid, []);
      await api.updateCard(a, {'description': 'NEWER'});
      final next = (await api.listCardRevisions(a)).last.id;
      enteredModel = Completer<void>();
      releaseModel = Completer<void>();
      final pending = gateway.generate(
          ChatTurnRequest(
              sessionId: sid,
              storyLineId: 'main',
              content: 'STALE_QUERY',
              cards: frozen.cards,
              memberRevisions: frozen.memberRevisions,
              coordinator: gate),
          ChatCancellation(),
          (_) {});
      await enteredModel!.future.timeout(const Duration(seconds: 10));
      await api.upgradeSessionCard(sid, a,
          expectedRevisionId: frozen.memberRevisions[a]!,
          targetRevisionId: next);
      releaseModel!.complete();
      final result = await pending;
      expect(result.outcome, ChatTurnOutcome.failed);
      expect(result.error, contains('资料版本已变化'));
      expect(bodies, isEmpty);
      expect(
          (await db.select(db.messages).get())
              .where((r) => r.content == 'STALE_QUERY'),
          isEmpty);
    });
  }

  test('legacy provider await keeps leaveSessionGeneration from running early',
      () async {
    final gateway = ApiChatGateway(api);
    final frozen = await gateway.loadMetadata(sid, []);
    enteredStream = Completer<void>();
    releaseStream = Completer<void>();
    final pending = gateway.generate(
        ChatTurnRequest(
            sessionId: sid,
            storyLineId: 'main',
            content: 'AWAIT_REGRESSION_LOCK',
            cards: frozen.cards,
            memberRevisions: frozen.memberRevisions,
            coordinator: false),
        ChatCancellation(),
        (_) {});

    await enteredStream!.future.timeout(const Duration(seconds: 10));
    // Directly locks the process-local flag cleared by leaveSessionGeneration.
    // If handleUser drops its legacy await, this returns normally before the
    // provider finishes and the regression test goes red.
    expect(() => requireSessionIdle(db, sid), throwsStateError);

    releaseStream!.complete();
    expect((await pending).outcome, ChatTurnOutcome.committed);
    expect(() => requireSessionIdle(db, sid), returnsNormally);
  });
}
