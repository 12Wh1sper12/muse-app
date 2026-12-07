import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/story_line.dart';
import 'package:muse_app/core/state/actor_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late TurnRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TurnRepository(db);
  });
  tearDown(() => db.close());

  test('role two failure discards runtime, snapshot and memory side effects',
      () async {
    await _seed(db);
    final before = await _businessRows(db);
    final result = await handleUser(
      db,
      sessionId: 'session',
      content: 'hello both',
      cards: const {
        'c1': {'name': 'One'},
        'c2': {
          'name': 'Two',
          'regex_scripts': ['malformed']
        },
      },
      turnCoordinator:
          TurnCoordinator(repository: repository, ownerId: 'owner'),
      runId: 'failure-run',
      attemptId: 'failure-attempt',
    );
    expect(result, isEmpty);
    expect(await _businessRows(db), before);
    expect(
        (await repository.getRun('failure-run'))!.phase, TurnRunPhase.failed);
  });

  test('cancelled handler returns no committed results or business writes',
      () async {
    await _seed(db);
    final before = await _businessRows(db);
    final cancel = CancelToken();
    final result = await handleUser(
      db,
      sessionId: 'session',
      content: 'hello both',
      cards: const {
        'c1': {'name': 'One'},
        'c2': {'name': 'Two'}
      },
      cancelToken: cancel,
      events: _CancelOnSecond(cancel),
      turnCoordinator:
          TurnCoordinator(repository: repository, ownerId: 'owner'),
      runId: 'cancel-run',
      attemptId: 'cancel-attempt',
    );
    expect(result, isEmpty);
    expect(await _businessRows(db), before);
    expect(
        (await repository.getRun('cancel-run'))!.phase, TurnRunPhase.cancelled);
  });

  test('capture failure releases the run and distinguishes scope failure',
      () async {
    final result = await handleUser(db,
        sessionId: 'missing',
        content: 'hello',
        cards: const {},
        turnCoordinator:
            TurnCoordinator(repository: repository, ownerId: 'owner'),
        runId: 'missing-run',
        attemptId: 'attempt');
    expect(result, isEmpty);
    final run = (await repository.getRun('missing-run'))!;
    expect(run.phase, TurnRunPhase.failed);
    expect(run.errorCode, 'scope_violation');
    expect(run.activeAttemptId, isNull);
    final next = await repository.acquire(
        sessionId: 'missing',
        storyLineId: 'main',
        runId: 'next-run',
        ownerId: 'other');
    expect(next.phase, TurnRunPhase.created);
  });

  test('handler rejects a coordinator belonging to another database', () async {
    await _seed(db);
    final other = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      await _seed(other);
      final before = await _businessRows(db);
      final otherBefore = await _businessRows(other);
      await expectLater(
          handleUser(db,
              sessionId: 'session',
              content: 'hello',
              cards: const {},
              turnCoordinator: TurnCoordinator(
                  repository: TurnRepository(other), ownerId: 'owner')),
          throwsA(isA<TurnRepositoryScopeException>()));
      expect(await _businessRows(db), before);
      expect(await _businessRows(other), otherBefore);
      expect(await other.customSelect('SELECT run_id FROM turn_runs').get(),
          isEmpty);
    } finally {
      await other.close();
    }
  });

  test(
      'cancel plus late producer exception persists cancellation and drops provisional result',
      () async {
    final cancel = CancelToken();
    final events = _TrackedEvents();
    final result =
        await TurnCoordinator(repository: repository, ownerId: 'owner').execute(
            sessionId: 'session',
            storyLineId: 'main',
            runId: 'late-error-run',
            attemptId: 'attempt',
            events: events,
            cancelToken: cancel,
            produce: (bridge) async {
              bridge.onSpeakerStart('c1', 'One');
              bridge.onToken('c1', 'partial');
              cancel.cancel();
              throw StateError('late failure after cancel');
            });
    expect(result.results, isEmpty);
    expect(result.state.phase, TurnRunPhase.cancelled);
    expect((await repository.getRun('late-error-run'))!.phase,
        TurnRunPhase.cancelled);
    expect(events.ends, [
      ['c1', '', '']
    ]);
    expect(events.errors, isEmpty);
  });

  test('synthesized main line timestamps cannot create a snapshot conflict',
      () async {
    await _seed(db);
    await (db.update(db.conversations)..where((t) => t.id.equals('session')))
        .write(const ConversationsCompanion(
            storyLines: Value(null), memberIds: Value('["c1"]')));
    for (var i = 0; i < 3; i++) {
      final result = await handleUser(db,
          sessionId: 'session',
          content: 'hello',
          cards: const {
            'c1': {'name': 'One'}
          },
          turnCoordinator:
              TurnCoordinator(repository: repository, ownerId: 'owner'),
          runId: 'main-$i',
          attemptId: 'attempt');
      expect(result, hasLength(1));
      expect(
          (await repository.getRun('main-$i'))!.phase, TurnRunPhase.committed);
    }
  });

  group('local HTTP/SSE coordinator transport', () {
    late _Transport transport;
    setUp(() async {
      transport = _Transport();
      await transport.start();
      await _seed(db);
      await (db.update(db.conversations)..where((t) => t.id.equals('session')))
          .write(const ConversationsCompanion(
              modelOverride: Value('atomic_acceptance:model')));
    });
    tearDown(() => transport.close());

    Future<List<SpeakerResult>> generate(_TrackedEvents events,
            {CancelToken? cancel}) =>
        handleUser(db,
            sessionId: 'session',
            content: 'hello both',
            cards: const {
              'c1': {'name': 'One'},
              'c2': {'name': 'Two'}
            },
            events: events,
            cancelToken: cancel,
            turnCoordinator:
                TurnCoordinator(repository: repository, ownerId: 'owner'),
            runId: 'http-run',
            attemptId: 'http-attempt');

    test('second role reads staged actor/cadence while live DB stays unchanged',
        () async {
      final before = await _businessRows(db);
      transport.beforeResponse =
          (_) async => expect(await _businessRows(db), before);
      final events = _TrackedEvents();
      final result = await generate(events);
      expect(result, hasLength(2));
      expect(transport.requests, hasLength(2));
      final secondPrompt = (transport.requests[1]['messages'] as List)
          .where((m) => m['role'] == 'system')
          .map((m) => m['content'])
          .join('\n');
      expect(secondPrompt, contains('hp: 40.0'));
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals('session')))
          .getSingle();
      final actors = jsonDecode(row.actorState!)['actors'];
      expect(actors['c1']['state']['hp'], 40.0);
      expect(actors['c2']['state']['hp'], 30.0);
      final config = decodeGameEngineColumn(row.gameEngineConfig);
      expect(config['runtime']['director']['turns_since_review'], 2);
      expect(await db.select(db.usageStats).get(), hasLength(2));
      expect(decodeStoryLineState(row.storyLines).current.directorSnapshot,
          await currentRuntimeDirectorJson(db, 'session'));
      expect(events.ends.where((end) => end[1].isNotEmpty), hasLength(2));
    });

    test(
        'provider error after first role discards state, usage, memory and provisional text',
        () async {
      transport.mode = 'second_error';
      final before = await _businessRows(db);
      final events = _TrackedEvents();
      final result = await generate(events);
      expect(result, isEmpty);
      expect(await _businessRows(db), before);
      expect((await repository.getRun('http-run'))!.phase, TurnRunPhase.failed);
      expect(events.ends.where((end) => end[1].isNotEmpty), isEmpty);
      expect(events.ends.where((end) => end[1].isEmpty && end[2].isEmpty),
          hasLength(2));
      expect(events.errors, isNotEmpty);
    });

    test(
        'stream cancellation retracts provisional placeholder and all business writes',
        () async {
      final before = await _businessRows(db);
      final cancel = CancelToken();
      final events = _TrackedEvents(onTokenAction: cancel.cancel);
      final result = await generate(events, cancel: cancel);
      expect(result, isEmpty);
      expect(await _businessRows(db), before);
      expect(
          (await repository.getRun('http-run'))!.phase, TurnRunPhase.cancelled);
      expect(events.ends, [
        ['c1', '', '']
      ]);
      expect(events.errors, isEmpty);
    });

    test(
        'empty output fails the run and retracts the transient speaker',
        () async {
      transport.mode = 'empty';
      final before = await _businessRows(db);
      final events = _TrackedEvents();
      final result = await generate(events);
      expect(result, isEmpty);
      expect(await _businessRows(db), before);
      final run = (await repository.getRun('http-run'))!;
      expect(run.phase, TurnRunPhase.failed);
      expect(run.errorCode, 'empty_character_reply');
      final effects = await db
          .customSelect(
              "SELECT kind FROM turn_effects WHERE run_id = 'http-run'")
          .get();
      expect(effects, isEmpty);
      expect(await repository.readCommittedEvents('http-run'), isEmpty);
      expect(events.ends, [
        ['c1', '', '']
      ]);
      expect(events.errors, ['empty_character_reply']);
    });

    test(
        'input edits are reported as snapshot conflict and preserve the competing edit',
        () async {
      String? edited;
      transport.beforeResponse = (index) async {
        if (index == 0) {
          await (db.update(db.conversations)
                ..where((t) => t.id.equals('session')))
              .write(const ConversationsCompanion(
                  name: Value('Edited externally')));
          edited = await _businessRows(db);
        }
      };
      final events = _TrackedEvents();
      final result = await generate(events);
      expect(result, isEmpty);
      expect(await _businessRows(db), edited);
      expect((await repository.getRun('http-run'))!.errorCode,
          'snapshot_conflict');
      expect(events.errors, ['snapshot_conflict']);
    });

    test('successful turn preserves engine/story/actor extension fields',
        () async {
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals('session')))
          .getSingle();
      final config = jsonDecode(row.gameEngineConfig!) as Map<String, dynamic>;
      config['future_root'] = {'v': 4};
      config['runtime']['director'] = {
        'future_director': {'v': 2}
      };
      final lines = jsonDecode(row.storyLines!) as Map<String, dynamic>;
      lines['future_story'] = 3;
      lines['lines'][1]['future_line'] = 5;
      await (db.update(db.conversations)..where((t) => t.id.equals('session')))
          .write(ConversationsCompanion(
        gameEngineConfig: Value(jsonEncode(config)),
        storyLines: Value(jsonEncode(lines)),
        actorState: const Value(
            '{"future_actor_root":7,"actors":{"c1":{"name":"One","template_id":"npc","future_metadata":8,"state":{"hp":50,"future_state":9}},"c2":{"name":"Two","template_id":"npc","state":{"hp":50}}}}'),
      ));
      expect(await generate(_TrackedEvents()), hasLength(2));
      final finalRow = await (db.select(db.conversations)
            ..where((t) => t.id.equals('session')))
          .getSingle();
      final finalConfig = jsonDecode(finalRow.gameEngineConfig!);
      expect(finalConfig['future_root'], {'v': 4});
      expect(finalConfig['runtime']['director']['future_director'], {'v': 2});
      final finalLines = jsonDecode(finalRow.storyLines!);
      expect(finalLines['future_story'], 3);
      expect(finalLines['lines'][1]['future_line'], 5);
      final actor = jsonDecode(finalRow.actorState!);
      expect(actor['future_actor_root'], 7);
      expect(actor['actors']['c1']['future_metadata'], 8);
      expect(actor['actors']['c1']['state']['future_state'], 9);
      expect(
          decodeStoryLineState(finalRow.storyLines).current.actorStateSnapshot,
          finalRow.actorState);
      expect(decodeStoryLineState(finalRow.storyLines).current.directorSnapshot,
          await currentRuntimeDirectorJson(db, 'session'));
    });
  });
}

Future<void> _seed(AppDatabase db) async {
  await db.into(db.conversations).insert(ConversationsCompanion.insert(
        id: 'session',
        mode: const Value('group'),
        memberIds: const Value('["c1","c2"]'),
        speakerStrategy: const Value('all'),
        worldbook: const Value('[{"uid":1,"constant":true,"content":"Lore"}]'),
        storyLines: const Value('{"current_id":"line-b","lines":'
            '[{"id":"main","name":"Main"},{"id":"line-b","name":"Branch"}]}'),
        gameEngineConfig: Value(jsonEncode({
          'config_overrides': {
            'actor_state_enabled': true,
            'actor_state_system': defaultActorStateSystem().toJson(),
            'director': {'enabled': true},
          },
          'runtime': {},
        })),
      ));
  await db.into(db.memories).insert(MemoriesCompanion.insert(
        id: 'old-memory',
        sessionId: 'session',
        content: const Value('hello both'),
        embedding: const Value('[0]'),
      ));
}

Future<String> _businessRows(AppDatabase db) async => jsonEncode({
      'conversations': (await db.select(db.conversations).get())
          .map((r) => r.toJson())
          .toList(),
      'messages':
          (await db.select(db.messages).get()).map((r) => r.toJson()).toList(),
      'memories':
          (await db.select(db.memories).get()).map((r) => r.toJson()).toList(),
      'usage': (await db.select(db.usageStats).get())
          .map((r) => r.toJson())
          .toList(),
    });

class _CancelOnSecond extends GenerationEvents {
  final CancelToken token;
  _CancelOnSecond(this.token);

  @override
  void onSpeakerStart(String characterId, String characterName) {
    if (characterId == 'c2') token.cancel();
  }

  @override
  void onToken(String characterId, String token) {}
  @override
  void onSpeakerEnd(String characterId, String messageId, String content) {}
  @override
  void onChoices(List<Map<String, String>> choices) {}
  @override
  void onError(String content) {}
  @override
  void onDone() {}
}

class _TrackedEvents extends GenerationEvents {
  final void Function()? onTokenAction;
  final List<List<String>> ends = [];
  final List<String> errors = [];
  _TrackedEvents({this.onTokenAction});
  @override
  void onSpeakerStart(String characterId, String characterName) {}
  @override
  void onToken(String characterId, String token) => onTokenAction?.call();
  @override
  void onSpeakerEnd(String characterId, String messageId, String content) =>
      ends.add([characterId, messageId, content]);
  @override
  void onChoices(List<Map<String, String>> choices) {}
  @override
  void onError(String content) => errors.add(content);
  @override
  void onDone() {}
}

class _Transport {
  static const channel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late HttpServer server;
  HttpOverrides? originalOverrides;
  String mode = 'ok';
  final List<Map<String, dynamic>> requests = [];
  Future<void> Function(int index)? beforeResponse;

  Future<void> start() async {
    originalOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final key = (call.arguments as Map)['key'];
      return key == 'base_url_atomic_acceptance'
          ? 'http://127.0.0.1:${server.port}/v1'
          : null;
    });
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      final index = requests.length;
      requests.add(body);
      await beforeResponse?.call(index);
      final response = request.response;
      response.headers.contentType = ContentType('text', 'event-stream');
      response.bufferOutput = false;
      if (mode != 'empty') {
        final actor = index == 0 ? 'c1' : 'c2';
        final hp = index == 0 ? 40 : 30;
        final content =
            'Reply $index. <state_update actor_id="$actor" field="hp" op="set" value="$hp"/>';
        response.write('data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': content}
                }
              ]
            })}\n\n');
        await response.flush();
      }
      if (mode == 'second_error' && index == 1) {
        response.write('data: ${jsonEncode({
              'error': {'message': 'injected provider failure'}
            })}\n\n');
      } else {
        response.write('data: ${jsonEncode({
              'choices': [
                {'delta': {}, 'finish_reason': 'stop'}
              ],
              if (mode != 'empty')
                'usage': {'prompt_tokens': 10, 'completion_tokens': 2}
            })}\n\ndata: [DONE]\n\n');
      }
      await response.close().catchError((Object _) {});
    });
  }

  Future<void> close() async {
    await server.close(force: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    HttpOverrides.global = originalOverrides;
  }
}
