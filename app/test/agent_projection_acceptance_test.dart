import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'support/session_isolation_fixture.dart';
import 'package:muse_app/application/chat_session.dart' show ChatController;
import 'package:muse_app/core/agent/gateway.dart';
import 'package:muse_app/core/agent/director_agent.dart';
import 'package:muse_app/core/agent/loop.dart';
import 'package:muse_app/core/agent/projection.dart';
import 'package:muse_app/core/agent/tool.dart';
import 'package:muse_app/core/agent/tools/builtin_readonly.dart';
import 'package:muse_app/core/chat/reviewer.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/llm/provider_contract.dart';
import 'package:muse_app/core/memory_vec.dart';
import 'package:muse_app/core/memory_scope.dart';
import 'package:muse_app/core/presets.dart';
import 'package:muse_app/core/scoped_summary.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_run_protocol.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/models.dart' show ChatEvent, SpeakerEnd;

enum _RequestKind {
  speaker,
  continued,
  publicSummary,
  privateSummary,
  dynamicMemory
}

_RequestKind _requestKind(Map<String, dynamic> body) {
  final messages = (body['messages'] as List).cast<Map<String, dynamic>>();
  final system = messages.first['content'].toString();
  if (system.contains('private memory compressor')) {
    return _RequestKind.privateSummary;
  }
  if (system.contains('You are a memory compressor')) {
    return _RequestKind.publicSummary;
  }
  if (messages.last['content'] == '[CONTINUED]') return _RequestKind.continued;
  if (system.contains('You are a memory manager')) {
    return _RequestKind.dynamicMemory;
  }
  return _RequestKind.speaker;
}

typedef _WireCounts = Map<(String, _RequestKind), int>;
const _oneSpeaker = {('actor', _RequestKind.speaker): 1};
const _speakerAndPublic = {
  ('actor', _RequestKind.speaker): 1,
  ('actor', _RequestKind.publicSummary): 1,
};

class _ScriptedLlm extends LLMModel {
  final List<StreamResult> script;
  final seen = <List<Map<String, dynamic>>>[];
  var calls = 0;

  _ScriptedLlm(this.script) : super(id: 'acceptance', label: 'acceptance');

  @override
  bool get supportsTools => true;

  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams()}) async* {}

  @override
  Future<StreamResult> streamWithResult(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
    void Function(String token)? onToken,
    List<ToolDefinition>? tools,
    ToolChoiceConfig? toolChoice,
    CancelToken? cancelToken,
  }) async {
    seen.add(messages.map(Map<String, dynamic>.from).toList());
    final result = calls < script.length
        ? script[calls++]
        : const StreamResult(content: '{"severity":"pass"}');
    if (result.content.isNotEmpty) onToken?.call(result.content);
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's1',
          novelId: const Value('n1'),
          memberIds: const Value('["c1"]'),
          worldbookIds: const Value('["w1"]'),
        ));
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's2',
          novelId: const Value('n2'),
          memberIds: const Value('["c2"]'),
          worldbookIds: const Value('["w2"]'),
        ));
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: 'c1',
          name: 'A',
          novelId: const Value('n1'),
          data: const Value('{"name":"A","private":"A SECRET"}'),
        ));
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: 'c2',
          name: 'B',
          novelId: const Value('n2'),
          data: const Value('{"name":"B","private":"B SECRET"}'),
        ));
    await db.into(db.worldbooks).insert(WorldbooksCompanion.insert(
          id: 'w1',
          name: 'one',
          novelId: const Value('n1'),
          entries: const Value('[{"keys":"one","content":"lore one"}]'),
        ));
    await db.into(db.worldbooks).insert(WorldbooksCompanion.insert(
          id: 'w2',
          name: 'two',
          novelId: const Value('n2'),
          entries: const Value('[{"keys":"two","content":"lore two"}]'),
        ));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm1',
          sessionId: 's1',
          storyLineId: const Value('main'),
          role: 'user',
          content: const Value('line one'),
        ));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'mBranch',
          sessionId: 's1',
          storyLineId: const Value('branch'),
          role: 'user',
          content: const Value('branch only'),
        ));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm2',
          sessionId: 's2',
          storyLineId: const Value('main'),
          role: 'user',
          content: const Value('line two'),
        ));
  });

  tearDown(() async => db.close());

  Future<({int revision, String digest})> memoryProof(
      String line, String sourceId) async {
    final history = await readEffectiveHistory(db, 's1', line);
    final cursor = history.indexWhere((row) => row.id == sourceId);
    if (cursor < 0) throw StateError('missing test source $sourceId');
    return (
      revision: await readHistoryRevision(db, 's1', line),
      digest: effectiveHistoryDigest(history.take(cursor + 1)),
    );
  }

  AgentProjection scope({
    AgentProjectionRole role = AgentProjectionRole.reviewer,
    AgentVisibility visibility = AgentVisibility.publicOnly,
    Iterable<String> cards = const ['c1'],
    Iterable<String> books = const ['w1'],
    Iterable<String> history = const ['m1'],
    bool includePrivate = false,
    String line = 'main',
  }) =>
      AgentProjection(
        sessionId: 's1',
        storyLineId: line,
        role: role,
        visibility: visibility,
        allowedCardIds: cards,
        allowedWorldbookIds: books,
        allowedHistoryIds: history,
        includePrivate: includePrivate,
        baseRevision: const TurnRevision(session: 1, storyLine: 2),
      );

  Future<List<Map<String, dynamic>>> captureWireRequests(
    Future<void> Function() generate, {
    required _WireCounts expected,
    Future<void> Function()? beforeProvider,
    Future<void> Function()? beforeContinuation,
    Future<void> Function(Map<String, dynamic>)? onRequest,
    String Function(Map<String, dynamic>)? reply,
    String? defaultModel,
  }) async {
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final oldOverrides = HttpOverrides.current;
    final requests = <Map<String, dynamic>>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      requests.add(body);
      final continuation = requests.length == 1 && beforeContinuation != null;
      if (continuation) await beforeContinuation();
      await onRequest?.call(body);
      request.response.headers.contentType =
          ContentType('text', 'event-stream');
      final content = jsonEncode(reply?.call(body) ?? 'PROJECTED_REPLY');
      request.response
          .write('data: {"choices":[{"delta":{"content":$content}}]}\n\n');
      final finish = continuation ? 'length' : 'stop';
      request.response.write(
          'data: {"choices":[{"delta":{},"finish_reason":"$finish"}]}\n\n'
          'data: [DONE]\n\n');
      await request.response.close();
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      final key = (call.arguments as Map?)?['key'];
      if (key == 'base_url_wire' && beforeProvider != null) {
        await beforeProvider();
      }
      return switch (key) {
        'default_model' => defaultModel,
        'base_url_wire' => 'http://127.0.0.1:${server.port}/v1',
        'api_key_wire' => 'fixture-wire-key',
        'model_entries' => jsonEncode([
            for (final model in ['actor', 'second'])
              {
                'id': 'wire:$model',
                'provider': 'wire',
                'model': model,
                'enabled': true
              },
          ]),
        _ => null,
      };
    });
    HttpOverrides.global = null;
    try {
      await generate();
      final counts = <(String, _RequestKind), int>{};
      for (final request in requests) {
        final key = (request['model'] as String, _requestKind(request));
        counts.update(key, (count) => count + 1, ifAbsent: () => 1);
      }
      expect(counts, expected);
      return requests;
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      messenger.setMockMethodCallHandler(channel, null);
      HttpOverrides.global = oldOverrides;
    }
  }

  Future<List<Map<String, dynamic>>> captureCharacterRequests(
          PromptProjectionMode mode,
          {int summaryThreshold = 1000,
          bool coordinator = false,
          _WireCounts? expected,
          String? regenerateFrom,
          Future<void> Function()? beforeProvider,
          Future<void> Function()? beforeContinuation,
          bool reject = false}) =>
      captureWireRequests(() async {
        Future<List<SpeakerResult>> generate() => handleUser(
              db,
              sessionId: 's1',
              content: 'projection query',
              cards: const {
                'c1': {'name': 'A', 'description': 'public character'}
              },
              defaultProvider: 'wire:actor',
              onlySpeakerId: 'c1',
              replyToMessageId: regenerateFrom,
              skipUserSave: regenerateFrom != null,
              embedder: LocalHashEmbedder(),
              promptProjection: mode,
              summaryThreshold: summaryThreshold,
              turnCoordinator: coordinator
                  ? TurnCoordinator(
                      repository: TurnRepository(db),
                      ownerId: 'memory-proof-test')
                  : null,
            );
        if (reject) {
          if (coordinator) {
            expect(await generate(), isEmpty);
            final runs =
                await db.customSelect('SELECT phase FROM turn_runs').get();
            expect(runs.single.read<String>('phase'), 'failed');
          } else {
            await expectLater(generate(), throwsA(isA<StateError>()));
          }
          return;
        }
        final results = await generate();
        if (coordinator && results.isEmpty) {
          final runs = await db
              .customSelect('SELECT phase, error_code FROM turn_runs')
              .get();
          throw StateError(
              'coordinator request failed: ${runs.map((row) => row.data).toList()}');
        }
      },
          expected: expected ??
              (reject && beforeContinuation == null ? const {} : _oneSpeaker),
          beforeProvider: beforeProvider,
          beforeContinuation: beforeContinuation);

  Future<void> seedRequestMemory() async {
    final proof = await memoryProof('main', 'm1');
    await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: 'request-memory',
          sessionId: 's1',
          content: const Value('ADMITTED_VECTOR_MEMORY'),
          visibility: const Value('public'),
          embedding: Value(jsonEncode(
              LocalHashEmbedder().embed('line one\nprojection query'))),
          sourceMessageId: const Value('m1'),
          effectiveHistoryRevision: Value(proof.revision),
          effectiveHistoryDigest: Value(proof.digest),
        ));
  }

  Future<void> seedPublicSummary() async {
    await refreshScopedSummary(db, const ScopedSummaryKey.public('s1', 'main'),
        messageTrigger: 1,
        generate: (_, __) async => 'ADMITTED_PUBLIC_SUMMARY');
  }

  Future<void> bindPrivateSummaryOwner() async {
    await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
          id: 'rev1',
          cardId: 'c1',
          data: '{"name":"A"}',
          sourceStatus: 'created',
        ));
    await (db.update(db.conversations)..where((t) => t.id.equals('s1'))).write(
        const ConversationsCompanion(memberRevisions: Value('{"c1":"rev1"}')));
    final now = DateTime.utc(2026);
    await db.into(db.characterAgentBindings).insert(
        CharacterAgentBindingsCompanion.insert(
            sessionId: 's1',
            storyLineId: 'main',
            characterId: 'c1',
            cardRevisionId: 'rev1',
            modelId: 'wire:actor',
            presetJson: Value(jsonEncode(defaultPreset.asParams())),
            createdAt: now,
            updatedAt: now));
  }

  Future<void> seedHistory(int count, String tag) =>
      withEffectiveHistoryMutation(db, 's1', 'main', () async {
        for (var i = 0; i < count; i++) {
          await db.into(db.messages).insert(MessagesCompanion.insert(
                id: '$tag-$i',
                sessionId: 's1',
                role: 'user',
                content: Value('PUBLIC_$tag-$i'),
              ));
        }
      });

  Future<void> setupStrictSession({bool strict = false}) async {
    await db.into(db.scenarios).insert(ScenariosCompanion.insert(
        id: 'n1', name: 'Strict fixture', data: const Value('{"version":2}')));
    await bindPrivateSummaryOwner();
    if (strict) await markFixtureStrict(db, 's1');
  }

  Future<void> verifySyntheticAgentState({String line = 'main'}) async {
    final authorization =
        (await readFixedAgentAuthorization(db, 's1', line, 'c1'))!;
    final history = await readEffectiveHistory(db, 's1', line);
    await db
        .into(db.characterAgentStates)
        .insert(CharacterAgentStatesCompanion.insert(
          sessionId: 's1',
          storyLineId: line,
          characterId: 'c1',
          stateJson: const Value('{"fixture":"independently sourced"}'),
          effectiveHistoryRevision:
              Value(await readHistoryRevision(db, 's1', line)),
          effectiveHistoryDigest: Value(effectiveHistoryDigest(history)),
          authorizationDigest:
              Value(fixedAgentAuthorizationDigest(authorization)),
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ));
    await requireStrictAgentReady(db, 's1', line, 'c1');
  }

  Future<ChatTurnResult> sendThroughGateway(
    ApiClient api, {
    String session = 's1',
    String line = 'main',
    PromptProjectionMode mode = PromptProjectionMode.legacy,
    ChatCancellation? cancellation,
    void Function(ChatEvent)? onEvent,
  }) async {
    final gateway = ApiChatGateway(api);
    final metadata = await gateway.loadMetadata(session, []);
    return gateway.generate(
        ChatTurnRequest(
          sessionId: session,
          storyLineId: line,
          content: 'gateway user input',
          cards: metadata.cards,
          memberRevisions: metadata.memberRevisions,
          characterNames: metadata.names,
          coordinator: false,
          promptProjection: mode,
        ),
        cancellation ?? ChatCancellation(),
        (event) => onEvent?.call(event));
  }

  Future<void> assertStrictFailure(ChatTurnResult result, String code) async {
    final repository = TurnRepository(db);
    expect(result.strict, isTrue);
    expect(result.outcome, ChatTurnOutcome.failed);
    expect(result.error, contains('回合未保存'));
    final run = (await repository.getRun(result.runId!))!;
    expect(run.phase, TurnRunPhase.failed);
    expect(run.errorCode, code);
    expect(await repository.readCommittedEvents(run.runId), isEmpty);
    final effects = await db.customSelect(
        'SELECT status FROM turn_effects WHERE run_id = ?',
        variables: [Variable.withString(run.runId)]).get();
    expect(effects.where((row) => row.read<String>('status') == 'committed'),
        isEmpty);
  }

  test('strict default and unmatched projected session use direct generation',
      () async {
    await setupStrictSession();
    final baseline = await readHistoryRevision(db, 's1', 'main');
    final defaultApi = ApiClient.forDatabase(db);
    final otherOnly =
        ApiClient.forDatabase(db, strictSessionAllowed: (id) => id == 'other');
    await captureWireRequests(() async {
      final legacy = await sendThroughGateway(defaultApi);
      final projected = await sendThroughGateway(otherOnly,
          mode: PromptProjectionMode.projected);
      for (final result in [legacy, projected]) {
        expect(result.outcome, ChatTurnOutcome.committed);
        expect(result.strict, isFalse);
      }
    },
        expected: {('actor', _RequestKind.speaker): 2},
        defaultModel: 'wire:actor');
    expect(await db.customSelect('SELECT * FROM turn_runs').get(), isEmpty);
    expect(await readHistoryRevision(db, 's1', 'main'), baseline + 4);
    expect(await db.select(db.characterAgentStates).get(), isEmpty);
  });

  test('allowlisted Gateway turn commits from verified persisted history once',
      () async {
    await setupStrictSession(strict: true);
    await seedHistory(9, 'strict');
    await verifySyntheticAgentState();
    final original = await db.select(db.characterAgentStates).getSingle();
    final before = await readHistoryRevisions(db, 's1', 'main');
    final api =
        ApiClient.forDatabase(db, strictSessionAllowed: (id) => id == 's1');
    late ChatTurnResult result;
    await captureWireRequests(() async {
      result = await sendThroughGateway(api);
    }, expected: {
      ..._speakerAndPublic,
      ('actor', _RequestKind.privateSummary): 1,
    }, defaultModel: 'wire:actor');
    expect(result.strict, isTrue);
    expect(result.outcome, ChatTurnOutcome.committed);
    final repository = TurnRepository(db);
    final run = (await repository.getRun(result.runId!))!;
    expect(run.phase, TurnRunPhase.committed);
    expect(run.committedRevision!.storyLine, before.revision + 1);
    expect(await repository.readCommittedEvents(run.runId), isNotEmpty);
    final history = await readEffectiveHistory(db, 's1', 'main');
    expect(history, hasLength(12));
    expect(history.skip(10).map((row) => row.content),
        ['gateway user input', 'PROJECTED_REPLY']);
    expect(history.last.modelId, 'wire:actor');
    final memory = await db.select(db.memories).getSingle();
    expect(memory.sourceMessageId, history.last.id);
    expect(memory.effectiveHistoryRevision, before.revision + 1);
    final summary = await db.select(db.conversationPublicSummaries).getSingle();
    expect(summary.effectiveHistoryRevision, before.revision + 1);
    expect(summary.effectiveHistoryDigest, effectiveHistoryDigest(history));
    final privateSummary =
        await db.select(db.characterPrivateSummaries).getSingle();
    expect(privateSummary.effectiveHistoryRevision, before.revision + 1);
    expect(privateSummary.summaryCursorMessageId, history.last.id);
    final advanced = await db.select(db.characterAgentStates).getSingle();
    expect(advanced.revision, original.revision + 1);
    expect(advanced.stateJson, original.stateJson);
    expect(advanced.authorizationDigest, original.authorizationDigest);
    expect(advanced.effectiveHistoryDigest, effectiveHistoryDigest(history));
    expect(
        await db.select(db.generationWorldbookSnapshots).get(), hasLength(1));
  });

  for (final invalid in [
    'missing',
    'stale',
    'legacy memory',
    'card',
    'model'
  ]) {
    test('strict $invalid refuses before provider and business writes',
        () async {
      await setupStrictSession(strict: true);
      if (invalid != 'missing') await verifySyntheticAgentState();
      final api =
          ApiClient.forDatabase(db, strictSessionAllowed: (id) => id == 's1');
      var expectedCode = 'strict_agent_unready';
      switch (invalid) {
        case 'stale':
          await api.editMessage('s1', 'm1', 'changed persisted history');
        case 'legacy memory':
          await db.into(db.memories).insert(MemoriesCompanion.insert(
              id: 'old-memory',
              sessionId: 's1',
              visibility: const Value('legacy_unclassified')));
        case 'card':
          expectedCode = 'strict_binding_mismatch';
          await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
              id: 'other-revision',
              cardId: 'c1',
              data: '{"name":"other"}',
              sourceStatus: 'created'));
          await db.update(db.characterAgentBindings).write(
              const CharacterAgentBindingsCompanion(
                  cardRevisionId: Value('other-revision')));
        case 'model':
          // Changing the persisted recipient without reauthorizing opaque
          // state invalidates its proof before the new recipient can be used.
          expectedCode = 'strict_agent_unready';
          await db.update(db.characterAgentBindings).write(
              const CharacterAgentBindingsCompanion(
                  modelId: Value('wire:other')));
      }
      final messages = await db.select(db.messages).get();
      final memories = await db.select(db.memories).get();
      final states = await db.select(db.characterAgentStates).get();
      final revision = await readHistoryRevisions(db, 's1', 'main');
      await captureWireRequests(() async {
        await assertStrictFailure(await sendThroughGateway(api), expectedCode);
      }, expected: {}, defaultModel: 'wire:actor');
      expect(await db.select(db.messages).get(), messages);
      expect(await db.select(db.memories).get(), memories);
      expect(await db.select(db.characterAgentStates).get(), states);
      expect(await db.select(db.conversationPublicSummaries).get(), isEmpty);
      expect(await db.select(db.characterPrivateSummaries).get(), isEmpty);
      expect(await db.select(db.generationWorldbookSnapshots).get(), isEmpty);
      expect(await readHistoryRevisions(db, 's1', 'main'), revision);
    });
  }

  for (final revoke in [
    'binding during generation',
    'rollout during generation',
    'rollout before continuation'
  ]) {
    test('strict rejects $revoke', () async {
      await setupStrictSession(strict: true);
      await verifySyntheticAgentState();
      var allowed = true;
      final api = ApiClient.forDatabase(db,
          strictSessionAllowed: (id) => allowed && id == 's1');
      final original = await db.select(db.characterAgentStates).getSingle();
      final before = await readHistoryRevisions(db, 's1', 'main');
      final commits = <String>[];
      await captureWireRequests(
          () async {
            final result = await sendThroughGateway(api, onEvent: (event) {
              if (event is SpeakerEnd && event.messageId.isNotEmpty) {
                commits.add(event.messageId);
              }
            });
            await assertStrictFailure(
                result,
                revoke.startsWith('binding')
                    ? 'strict_binding_changed'
                    : 'strict_rollout_revoked');
          },
          expected: _oneSpeaker,
          defaultModel: 'wire:actor',
          beforeContinuation: revoke.endsWith('continuation')
              ? () async {
                  allowed = false;
                }
              : null,
          onRequest: (_) async {
            if (revoke.startsWith('binding')) {
              await db.update(db.characterAgentBindings).write(
                  const CharacterAgentBindingsCompanion(
                      modelId: Value('wire:revoked')));
            } else if (revoke.endsWith('generation')) {
              allowed = false;
            }
          });
      expect(commits, isEmpty);
      expect(await readEffectiveHistory(db, 's1', 'main'), hasLength(1));
      expect(await readHistoryRevisions(db, 's1', 'main'), before);
      expect(await db.select(db.memories).get(), isEmpty);
      expect(await db.select(db.conversationPublicSummaries).get(), isEmpty);
      expect(await db.select(db.characterPrivateSummaries).get(), isEmpty);
      expect(await db.select(db.characterAgentStates).getSingle(), original);
      final recovery =
          await db.select(db.generationWorldbookSnapshots).getSingle();
      final operation = await TurnRepository(db).readModelOperation(
          recovery.sessionId, recovery.storyLineId, recovery.operationId);
      expect(operation, isNotNull);
      expect(operation!.committedRunId, isNull);
    });
  }

  test('strict readiness is isolated by session and story line', () async {
    await setupStrictSession(strict: true);
    await verifySyntheticAgentState();
    final api =
        ApiClient.forDatabase(db, strictSessionAllowed: (id) => id == 's1');
    final alt = await legacyChatApi(db).createStoryLineInSession('s1', 'Alternate');
    await api.switchStoryLineInSession('s1', alt);
    await captureWireRequests(() async {
      await assertStrictFailure(
          await sendThroughGateway(api, line: alt), 'binding_pending');
      final other = await sendThroughGateway(api,
          session: 's2', mode: PromptProjectionMode.projected);
      expect(other.outcome, ChatTurnOutcome.committed);
      expect(other.strict, isFalse);
    }, expected: _oneSpeaker, defaultModel: 'wire:actor');
    expect(await readEffectiveHistory(db, 's1', alt), isEmpty);
    expect(await readEffectiveHistory(db, 's1', 'main'), hasLength(1));
    await requireStrictAgentReady(db, 's1', 'main', 'c1');
    expect(await readEffectiveHistory(db, 's2', 'main'), hasLength(3));
  });

  test('strict continuation uses the same durable readiness baseline',
      () async {
    await setupStrictSession(strict: true);
    await verifySyntheticAgentState();
    final api =
        ApiClient.forDatabase(db, strictSessionAllowed: (id) => id == 's1');
    final requests = await captureWireRequests(() async {
      final result = await sendThroughGateway(api);
      expect(result.outcome, ChatTurnOutcome.committed);
    },
        expected: {..._oneSpeaker, ('actor', _RequestKind.continued): 1},
        defaultModel: 'wire:actor',
        beforeContinuation: () async {});
    expect(
        jsonEncode(requests.last['messages']), contains('gateway user input'));
    expect((await readEffectiveHistory(db, 's1', 'main')).last.content,
        'PROJECTED_REPLYPROJECTED_REPLY');
    expect(await readHistoryRevision(db, 's1', 'main'), 1);
  });

  test('controller keeps the strict draft and prepares after zero HTTP',
      () async {
    await setupStrictSession(strict: true);
    var allowed = true;
    final api = ApiClient.forDatabase(db,
        strictSessionAllowed: (id) => allowed && id == 's1');
    final controller = ChatController(
        gateway: ApiChatGateway(api), sessionId: 's1', memberIds: ['c1']);
    addTearDown(controller.dispose);
    await controller.initialize();
    controller.updateDraft('retryable player draft');
    await captureWireRequests(controller.send,
        expected: {}, defaultModel: 'wire:actor');
    expect(controller.state.feedback!.message, contains('回合未保存'));
    expect(controller.state.draft, 'retryable player draft');
    await verifySyntheticAgentState();
    allowed = false;
    await captureWireRequests(controller.retry,
        expected: {}, defaultModel: 'wire:actor');
    expect(controller.state.feedback!.message, contains('灰度许可已撤销'));
    expect(controller.state.draft, 'retryable player draft');
    allowed = true;
    await captureWireRequests(controller.retry,
        expected: _oneSpeaker, defaultModel: 'wire:actor');
    expect(controller.state.draft, isEmpty);
    final history = await readEffectiveHistory(db, 's1', 'main');
    expect(history.map((row) => row.content),
        ['line one', 'retryable player draft', 'PROJECTED_REPLY']);
  });

  test('direct projected produces an authorized owner summary', () async {
    await bindPrivateSummaryOwner();
    await seedHistory(9, 'private');
    await captureCharacterRequests(PromptProjectionMode.projected, expected: {
      ..._speakerAndPublic,
      ('actor', _RequestKind.privateSummary): 1
    });
    expect(await db.select(db.characterPrivateSummaries).get(), hasLength(1));
  });

  test('direct projected refreshes each owner using its own cursor and model',
      () async {
    await setupStrictSession();
    final stamp = DateTime.utc(2026);
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
        id: 'co-owner', name: 'Second', novelId: const Value('n1')));
    await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
        id: 'co-revision',
        cardId: 'co-owner',
        sourceStatus: 'created',
        data: '{"name":"Second","default_model_id":"wire:second",'
            '"private":"SECOND_CARD_SECRET",'
            '"extension_prompts":[{"identifier":"public_summary",'
            '"content":"SECOND_PUBLIC_OVERRIDE","order":57}]}'));
    await (db.update(db.conversations)..where((row) => row.id.equals('s1')))
        .write(const ConversationsCompanion(
      memberIds: Value('["c1","co-owner"]'),
      memberRevisions: Value('{"c1":"rev1","co-owner":"co-revision"}'),
      speakerStrategy: Value('all'),
    ));
    await db.into(db.characterAgentBindings).insert(
        CharacterAgentBindingsCompanion.insert(
            sessionId: 's1',
            storyLineId: 'main',
            characterId: 'co-owner',
            cardRevisionId: 'co-revision',
            modelId: 'wire:second',
            createdAt: stamp,
            updatedAt: stamp));
    const firstKey = ScopedSummaryKey.private('s1', 'main', 'c1');
    const secondKey = ScopedSummaryKey.private('s1', 'main', 'co-owner');
    const publicKey = ScopedSummaryKey.public('s1', 'main');
    await refreshScopedSummary(db, firstKey,
        messageTrigger: 1, generate: (_, __) async => 'FIRST_OWNER_SEED');
    final api = ApiClient.forDatabase(db);
    const twoSpeakers = {
      ('actor', _RequestKind.speaker): 1,
      ('second', _RequestKind.speaker): 1,
    };
    Future<List<Map<String, dynamic>>> generate(
            _WireCounts counts, String turn) =>
        captureWireRequests(
            () async {
              final result = await sendThroughGateway(api,
                  mode: PromptProjectionMode.projected);
              expect(result.outcome, ChatTurnOutcome.committed);
            },
            expected: counts,
            defaultModel: 'wire:actor',
            reply: (request) {
              final model = request['model'];
              return switch (_requestKind(request)) {
                _RequestKind.privateSummary => 'PRIVATE_${model}_$turn',
                _RequestKind.publicSummary => 'PUBLIC_SUMMARY_$turn',
                _ => 'PUBLIC_REPLY_$model',
              };
            });
    Map<String, dynamic> request(List<Map<String, dynamic>> requests,
            String model, _RequestKind kind) =>
        requests.singleWhere(
            (row) => row['model'] == model && _requestKind(row) == kind);
    String body(List<Map<String, dynamic>> requests, String model,
            _RequestKind kind) =>
        jsonEncode(request(requests, model, kind)['messages']);

    await seedHistory(8, 'group-first');
    final first = await generate({
      ...twoSpeakers,
      ('second', _RequestKind.privateSummary): 1,
      ('second', _RequestKind.publicSummary): 1,
    }, 'ONE');
    expect(body(first, 'actor', _RequestKind.speaker),
        contains('FIRST_OWNER_SEED'));
    expect(body(first, 'second', _RequestKind.speaker),
        isNot(contains('FIRST_OWNER_SEED')));
    expect(body(first, 'second', _RequestKind.speaker),
        contains('SECOND_PUBLIC_OVERRIDE'));
    for (final kind in [
      _RequestKind.publicSummary,
      _RequestKind.privateSummary
    ]) {
      final wire = body(first, 'second', kind);
      expect(wire, contains('PUBLIC_group-first-0'));
      expect(wire, isNot(contains('FIRST_OWNER_SEED')));
      expect(wire, isNot(contains('SECOND_CARD_SECRET')));
      expect(wire, isNot(contains('SECOND_PUBLIC_OVERRIDE')));
    }
    expect(
        await readScopedSummaryForInjection(db, firstKey), 'FIRST_OWNER_SEED');
    expect(await readScopedSummaryForInjection(db, secondKey),
        'PRIVATE_second_ONE');
    expect(await readScopedSummaryForInjection(db, publicKey),
        'PUBLIC_SUMMARY_ONE');

    final second = await generate({
      ...twoSpeakers,
      ('actor', _RequestKind.privateSummary): 1,
    }, 'TWO');
    expect(body(second, 'actor', _RequestKind.speaker),
        isNot(contains('PRIVATE_second_ONE')));
    expect(body(second, 'second', _RequestKind.speaker),
        contains('PRIVATE_second_ONE'));
    final firstExtension = body(second, 'actor', _RequestKind.privateSummary);
    expect(firstExtension, contains('FIRST_OWNER_SEED'));
    expect(firstExtension, isNot(contains('PRIVATE_second_ONE')));
    expect(firstExtension, isNot(contains('line one')));
    expect(
        await readScopedSummaryForInjection(db, firstKey), 'PRIVATE_actor_TWO');

    await seedHistory(9, 'group-final');
    final third = await generate({
      ...twoSpeakers,
      ('second', _RequestKind.publicSummary): 1,
      ('actor', _RequestKind.privateSummary): 1,
      ('second', _RequestKind.privateSummary): 1,
    }, 'THREE');
    final firstWire = body(third, 'actor', _RequestKind.privateSummary);
    final secondWire = body(third, 'second', _RequestKind.privateSummary);
    final publicWire = body(third, 'second', _RequestKind.publicSummary);
    expect(firstWire, contains('PRIVATE_actor_TWO'));
    expect(firstWire, isNot(contains('PRIVATE_second_ONE')));
    expect(secondWire, contains('PRIVATE_second_ONE'));
    expect(secondWire, isNot(contains('PRIVATE_actor_TWO')));
    expect(publicWire, contains('PUBLIC_SUMMARY_ONE'));
    expect(publicWire, isNot(contains('PRIVATE_')));
    expect(third.map(_requestKind).skip(2), [
      _RequestKind.publicSummary,
      _RequestKind.privateSummary,
      _RequestKind.privateSummary,
    ]);
    final privateRows = await db.select(db.characterPrivateSummaries).get();
    final public = await db.select(db.conversationPublicSummaries).getSingle();
    final history = await readEffectiveHistory(db, 's1', 'main');
    final revision = await readHistoryRevision(db, 's1', 'main');
    expect(privateRows.map((row) => row.privateSummary),
        unorderedEquals(['PRIVATE_actor_THREE', 'PRIVATE_second_THREE']));
    expect(privateRows.map((row) => row.authorizationDigest).toSet(),
        hasLength(2));
    expect(public.summary, 'PUBLIC_SUMMARY_THREE');
    expect(public.effectiveHistoryRevision, revision);
    for (final row in privateRows) {
      expect(row.effectiveHistoryRevision, revision);
      expect(row.effectiveHistoryDigest, effectiveHistoryDigest(history));
      expect(row.summaryCursorMessageId, history.last.id);
    }
    expect(await db.select(db.characterAgentStates).get(), isEmpty);
  });

  for (final change in ['authorization', 'history', 'cancel']) {
    test('direct private summary rejects writeback after $change changes',
        () async {
      await setupStrictSession();
      await seedHistory(9, 'private-cas');
      final cancellation = ChatCancellation();
      final api = ApiClient.forDatabase(db);
      late ChatTurnResult result;
      await captureWireRequests(
          () async {
            result = await sendThroughGateway(api,
                mode: PromptProjectionMode.projected,
                cancellation: cancellation);
          },
          expected: {
            ..._speakerAndPublic,
            ('actor', _RequestKind.privateSummary): 1
          },
          defaultModel: 'wire:actor',
          onRequest: (body) async {
            if (_requestKind(body) != _RequestKind.privateSummary) return;
            switch (change) {
              case 'authorization':
                await db.update(db.characterAgentBindings).write(
                    const CharacterAgentBindingsCompanion(
                        modelId: Value('wire:other')));
              case 'history':
                await api.editMessage('s1', 'm1', 'new source');
              case 'cancel':
                cancellation.cancel();
            }
          });
      expect(
          result.outcome,
          change == 'cancel'
              ? ChatTurnOutcome.cancelled
              : ChatTurnOutcome.committed);
      expect(await db.select(db.characterPrivateSummaries).get(), isEmpty);
      expect(await readEffectiveHistory(db, 's1', 'main'), hasLength(12));
      expect(await db.select(db.characterAgentStates).get(), isEmpty);
    });
  }

  test('direct first regeneration advances history once', () async {
    await captureCharacterRequests(PromptProjectionMode.projected);
    final history = await readEffectiveHistory(db, 's1', 'main');
    final before = await readHistoryRevisions(db, 's1', 'main');
    await captureCharacterRequests(PromptProjectionMode.projected,
        regenerateFrom: history.last.id);
    expect(await readHistoryRevisions(db, 's1', 'main'), (
      revision: before.revision + 1,
      nonAppendRevision: before.nonAppendRevision + 1
    ));
  });

  for (final coordinated in [false, true]) {
    test(
        '${coordinated ? 'coordinated' : 'direct'} grouped regeneration advances one durable step',
        () async {
      await setupStrictSession();
      await withEffectiveHistoryMutation(db, 's1', 'main', () async {
        for (final (id, role, group, offset) in [
          ('target', 'assistant', 'original-group', 1),
          ('tail', 'user', null, 2),
        ]) {
          await db.into(db.messages).insert(MessagesCompanion.insert(
                id: id,
                sessionId: 's1',
                role: role,
                characterId: Value(role == 'assistant' ? 'c1' : null),
                content: Value(id),
                groupId: Value(group),
                createdAt: Value(
                    DateTime.now().subtract(Duration(seconds: 10 - offset))),
              ));
        }
      });
      final before = await readHistoryRevisions(db, 's1', 'main');
      await captureCharacterRequests(PromptProjectionMode.projected,
          coordinator: coordinated, regenerateFrom: 'target');
      expect(await readHistoryRevisions(db, 's1', 'main'), (
        revision: before.revision + 1,
        nonAppendRevision: before.nonAppendRevision + 1
      ));
      final rows = await db.select(db.messages).get();
      expect(rows.any((row) => row.id == 'tail'), isFalse);
      expect(rows.singleWhere((row) => row.id == 'target').isSelected, isFalse);
      final history = await readEffectiveHistory(db, 's1', 'main');
      final reply =
          history.singleWhere((row) => row.groupId == 'original-group');
      expect(reply.version, 1);
      final memory = await db.select(db.memories).getSingle();
      expect(memory.sourceMessageId, reply.id);
      expect(memory.effectiveHistoryRevision, before.revision + 1);
      expect(memory.effectiveHistoryDigest,
          effectiveHistoryDigest(history.take(history.indexOf(reply) + 1)));
    });
  }

  test(
      'old v27 step size survives file reopen and backup, then advances naturally',
      () async {
    final directory = await Directory.systemTemp.createTemp('muse-old-v27-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/history.sqlite');
    var source = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(() => source.close());
    final sourceApi = legacyChatApi(source);
    final card = (await sourceApi
        .createCard({'name': 'Old step fixture'}))['id'] as String;
    final session =
        (await sourceApi.createSession(mode: 'single', memberIds: [card])).id;
    final when = DateTime.utc(2026);
    Future<void> insert(String id, String role,
            {String? group, int version = 0}) =>
        source.into(source.messages).insert(MessagesCompanion.insert(
              id: id,
              sessionId: session,
              role: role,
              content: Value(id),
              characterId: Value(role == 'assistant' ? card : null),
              groupId: Value(group),
              version: Value(version),
              createdAt: Value(when),
            ));
    Future<void> mutate(Future<void> Function() action) =>
        withEffectiveHistoryMutation(source, session, 'main', action);
    await mutate(() => insert('old-user', 'user'));
    await mutate(() => insert('old-first', 'assistant'));
    // Before 4a each nested primitive published a revision in this one
    // regeneration transaction. Use the real v27 schema with that sequence.
    await source.transaction(() async {
      await mutate(() async {
        await (source.update(source.messages)
              ..where((row) => row.id.equals('old-first')))
            .write(const MessagesCompanion(groupId: Value('old-first')));
      });
      await mutate(() async {
        await (source.update(source.messages)
              ..where((row) => row.id.equals('old-first')))
            .write(const MessagesCompanion(isSelected: Value(false)));
      });
      await mutate(() =>
          insert('old-selected', 'assistant', group: 'old-first', version: 1));
    });
    const oldIdentity = (revision: 5, nonAppendRevision: 2);
    expect(await readHistoryRevisions(source, session, 'main'), oldIdentity);
    expect(
        (await source.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        30);
    final initial = await readEffectiveHistory(source, session, 'main');
    final publicKey = ScopedSummaryKey.public(session, 'main');
    await refreshScopedSummary(source, publicKey,
        messageTrigger: 1, generate: (_, __) async => 'PREVIOUS_V27_SUMMARY');
    final embedder = LocalHashEmbedder();
    for (final (id, cursor, digest) in [
      ('full-v27', null, effectiveHistoryDigest(initial)),
      ('prefix-v27', 'old-user', effectiveHistoryDigest(initial.take(1))),
    ]) {
      await source.into(source.memories).insert(MemoriesCompanion.insert(
            id: id,
            sessionId: session,
            visibility: const Value('public'),
            content: Value(cursor ?? id),
            sourceMessageId: Value(cursor),
            embedding: Value(jsonEncode(embedder.embed(id))),
            effectiveHistoryRevision: const Value(5),
            effectiveHistoryDigest: Value(digest),
          ));
    }
    final backup = await sourceApi.exportAll();
    expect((jsonDecode(backup) as Map)['formatVersion'], 6);
    await source.close();
    source = AppDatabase.forTesting(NativeDatabase(file));
    final restored = AppDatabase.forValidation();
    addTearDown(restored.close);
    await ApiClient.forDatabase(restored).importAll(backup);

    for (final target in [source, restored]) {
      Future<List<String>> recall() async =>
          (await retrieve(target, session, 'proof', embedder,
                  strict: true, retrieveThreshold: -1))
              .map((row) => row.id)
              .where((id) => id.endsWith('-v27'))
              .toList();
      expect(await readHistoryRevisions(target, session, 'main'), oldIdentity);
      expect(await recall(), unorderedEquals(['full-v27', 'prefix-v27']));
      expect(await readScopedSummaryForInjection(target, publicKey),
          'PREVIOUS_V27_SUMMARY');
      await captureWireRequests(() async {
        final result = await sendThroughGateway(ApiClient.forDatabase(target),
            session: session, mode: PromptProjectionMode.projected);
        expect(result.outcome, ChatTurnOutcome.committed);
      }, expected: _oneSpeaker, defaultModel: 'wire:actor');
      expect(await readHistoryRevisions(target, session, 'main'),
          (revision: 7, nonAppendRevision: 2));
      expect(await recall(), ['prefix-v27']);
      final refresh = await refreshScopedSummary(target, publicKey,
          messageTrigger: 1, generate: (old, events) async {
        expect(old, 'PREVIOUS_V27_SUMMARY');
        expect(events.map((event) => event['content']),
            ['gateway user input', 'PROJECTED_REPLY']);
        return 'CURRENT_V27_SUMMARY';
      });
      expect(refresh.status, ScopedSummaryRefreshStatus.extended);
      expect(refresh.input!.sourceRevision, 7);
      await ApiClient.forDatabase(target)
          .editMessage(session, 'old-user', 'changed old prefix');
      expect(await recall(), isEmpty);
      final rebuilt = await refreshScopedSummary(target, publicKey,
          messageTrigger: 1, generate: (old, events) async {
        expect(old, isEmpty);
        expect(events.first['content'], 'changed old prefix');
        expect(events, hasLength(4));
        return 'REBUILT_V27_SUMMARY';
      });
      expect(rebuilt.status, ScopedSummaryRefreshStatus.rebuilt);
      expect(rebuilt.input!.sourceRevision, 8);
    }
  });

  for (final coordinator in [false, true]) {
    final path = coordinator ? 'coordinator' : 'direct';

    test('$path rechecks the actual private grant before continuation',
        () async {
      if (coordinator) {
        await db.into(db.scenarios).insert(ScenariosCompanion.insert(
            id: 'n1', name: 'n1', data: const Value('{"version":2}')));
      }
      await bindPrivateSummaryOwner();
      const key = ScopedSummaryKey.private('s1', 'main', 'c1');
      await refreshScopedSummary(db, key,
          messageTrigger: 1,
          generate: (_, __) async => 'AUTHORIZED_PRIVATE_SUMMARY');
      final original =
          await db.select(db.characterPrivateSummaries).getSingle();
      final requests = await captureCharacterRequests(
          PromptProjectionMode.projected,
          coordinator: coordinator,
          reject: true, beforeContinuation: () async {
        // Keep the Agent binding and state bytes while changing the actual
        // fixed card used by the next generation.
        await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
            id: 'rev2',
            cardId: 'c1',
            data: '{"name":"A2"}',
            sourceStatus: 'created'));
        await (db.update(db.conversations)..where((t) => t.id.equals('s1')))
            .write(const ConversationsCompanion(
                memberRevisions: Value('{"c1":"rev2"}')));
      });
      expect(jsonEncode(requests.single['messages']),
          contains('AUTHORIZED_PRIVATE_SUMMARY'));
      expect(
          await db.select(db.characterPrivateSummaries).getSingle(), original);
      final next = await captureCharacterRequests(
          PromptProjectionMode.projected,
          coordinator: coordinator);
      expect(jsonEncode(next.single['messages']),
          isNot(contains('AUTHORIZED_PRIVATE_SUMMARY')));
    });

    test('$path rejects a message edit after prompt formatting', () async {
      if (coordinator) {
        await db.into(db.scenarios).insert(ScenariosCompanion.insert(
            id: 'n1', name: 'n1', data: const Value('{"version":2}')));
      }
      await seedRequestMemory();
      final gateway = ApiChatGateway(ApiClient.forDatabase(db));
      await captureCharacterRequests(PromptProjectionMode.projected,
          coordinator: coordinator, reject: true, beforeProvider: () async {
        await gateway.edit('s1', 'main', 'm1', 'source changed');
      });
      final history = await readEffectiveHistory(db, 's1', 'main');
      expect(history.map((row) => row.content),
          ['source changed', if (!coordinator) 'projection query']);
      expect((await db.select(db.memories).get()).single.id, 'request-memory');
    });

    test('$path rejects changed memory text under the same stored proof',
        () async {
      if (coordinator) {
        await db.into(db.scenarios).insert(ScenariosCompanion.insert(
            id: 'n1', name: 'n1', data: const Value('{"version":2}')));
      }
      await seedRequestMemory();
      await captureCharacterRequests(PromptProjectionMode.projected,
          coordinator: coordinator, reject: true, beforeProvider: () async {
        await (db.update(db.memories)
              ..where((row) => row.id.equals('request-memory')))
            .write(const MemoriesCompanion(content: Value('replacement')));
      });
      expect((await db.select(db.memories).getSingle()).content, 'replacement');
    });

    test('$path rejects changed summary text under the same stored proof',
        () async {
      if (coordinator) {
        await db.into(db.scenarios).insert(ScenariosCompanion.insert(
            id: 'n1', name: 'n1', data: const Value('{"version":2}')));
      }
      await seedPublicSummary();
      await captureCharacterRequests(PromptProjectionMode.projected,
          coordinator: coordinator, reject: true, beforeProvider: () async {
        await db.update(db.conversationPublicSummaries).write(
            const ConversationPublicSummariesCompanion(
                summary: Value('replacement')));
      });
      final summary =
          await db.select(db.conversationPublicSummaries).getSingle();
      expect(summary.summary, 'replacement');
    });

    test(
        '$path sends same-novel shared memory until the source line is deleted',
        () async {
      if (coordinator) {
        await db.into(db.scenarios).insert(ScenariosCompanion.insert(
            id: 'n1', name: 'n1', data: const Value('{"version":2}')));
      }
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 'same-novel',
          novelId: const Value('n1'),
          memberIds: const Value('["c1","c2"]')));
      final api = ApiClient.forDatabase(db);
      final line = await api.createStoryLineInSession('same-novel', 'Shared');
      for (final owner in ['c1', 'c2']) {
        await db.into(db.memories).insert(MemoriesCompanion.insert(
            id: 'shared-$owner',
            sessionId: 'same-novel',
            storyLineId: Value(line),
            characterId: Value(owner),
            content: Value('SHARED_FOR_$owner'),
            embedding: Value(jsonEncode(
                LocalHashEmbedder().embed('line one\nprojection query')))));
      }

      final requests = await captureCharacterRequests(
          PromptProjectionMode.legacy,
          coordinator: coordinator,
          reject: true,
          beforeContinuation: () =>
              api.deleteStoryLineInSession('same-novel', line));
      final actualPrompt = jsonEncode(requests.single['messages']);
      expect(actualPrompt, contains('SHARED_FOR_c1'));
      expect(actualPrompt, isNot(contains('SHARED_FOR_c2')));
      final subsequent = await captureCharacterRequests(
          PromptProjectionMode.legacy,
          coordinator: coordinator);
      expect(jsonEncode(subsequent.single['messages']),
          isNot(contains('SHARED_FOR')));
      final persisted = await (db.select(db.memories)
            ..where((row) => row.sessionId.equals('same-novel')))
          .get();
      expect(persisted.map((row) => row.id),
          unorderedEquals(['shared-c1', 'shared-c2']));
    });

    test(
        '$path rejects a continuation after the persisted summary source is deleted',
        () async {
      if (coordinator) {
        await db.into(db.scenarios).insert(ScenariosCompanion.insert(
            id: 'n1', name: 'n1', data: const Value('{"version":2}')));
      }
      await seedPublicSummary();
      final api = ApiClient.forDatabase(db);
      final requests = await captureCharacterRequests(
          PromptProjectionMode.projected,
          coordinator: coordinator,
          reject: true,
          beforeContinuation: () => api.deleteMessage('s1', 'm1'));
      final actualPrompt = jsonEncode(requests.single['messages']);
      expect(actualPrompt, contains('ADMITTED_PUBLIC_SUMMARY'));
      expect(actualPrompt, contains('projection query'));
      expect(
          (await readEffectiveHistory(db, 's1', 'main')).map((r) => r.content),
          [if (!coordinator) 'projection query']);
    });
  }

  test('all scoped readers reject the other session, line, card and lore',
      () async {
    final p = scope();
    final ctx = ToolContext.scoped(db: db, projection: p);
    final history = ReadHistoryTool();
    final violation = throwsA(isA<CapabilityScopeViolation>());
    await expectLater(
        history.execute({'story_line_id': 'branch'}, ctx), violation);
    await expectLater(
        history
            .execute({}, ToolContext(db: db, sessionId: 's2', projection: p)),
        violation);
    await expectLater(
        ReadCardTool().execute({'card_id': 'c2'}, ctx), violation);
    await expectLater(
        ReadLoreTool().execute({'worldbook_id': 'w2'}, ctx), violation);
    await expectLater(
        GrepTool().execute({'pattern': 'line', 'story_line_id': 'branch'}, ctx),
        violation);
    final grep = await GrepTool().execute({'pattern': 'line'}, ctx);
    expect(grep.content, contains('line one'));
    expect(grep.content, isNot(contains('line two')));
  });

  test('阶段0工具读取现状：当前授权的公共历史、公开卡和挂载世界书可读', () async {
    final ctx = ToolContext.scoped(db: db, projection: scope());
    final history = await ReadHistoryTool().execute({}, ctx);
    final card = await ReadCardTool().execute({'card_id': 'c1'}, ctx);
    final lore = await ReadLoreTool().execute({'worldbook_id': 'w1'}, ctx);

    expect(history.isError, isFalse);
    expect(history.content, contains('line one'));
    expect(card.isError, isFalse);
    expect(card.content, contains('名称：A'));
    expect(card.content, isNot(contains('A SECRET')));
    expect(lore.isError, isFalse);
    expect(lore.content, contains('lore one'));
  });

  test('history allowlist and mounted lore boundaries fail closed', () async {
    final mixedHistory = scope(history: ['m1', 'mBranch']);
    await expectLater(
        ReadHistoryTool().execute(
          {},
          ToolContext.scoped(db: db, projection: mixedHistory),
        ),
        throwsA(isA<CapabilityScopeViolation>()));

    // Even if an ID is in the projection, a lore read must be mounted on the
    // current session before it can be read.
    final mixedLore = scope(books: ['w1', 'w2']);
    await expectLater(
        ReadLoreTool().execute(
          {'worldbook_id': 'w2'},
          ToolContext.scoped(db: db, projection: mixedLore),
        ),
        throwsA(isA<CapabilityScopeViolation>()));
  });

  test('scoped tool violation stops the loop and fails the reviewer', () async {
    final context = ToolContext.scoped(db: db, projection: scope());
    final gateway = ToolGateway()..registerAll(builtinReadonlyTools());
    const call =
        ToolCall(id: 'scope', name: 'read_card', arguments: {'card_id': 'c2'});
    final violation = throwsA(isA<CapabilityScopeViolation>());
    await expectLater(
        gateway.execute(call, AgentRole.reviewer, context), violation);
    _ScriptedLlm model() => _ScriptedLlm([
          const StreamResult(
              content: '', toolCalls: [call], stopReason: StopReason.toolUse),
          const StreamResult(content: '{"severity":"pass"}'),
        ]);
    final loopModel = model();
    await expectLater(
        runAgentLoop(
            llm: loopModel,
            messages: [
              {'role': 'user', 'content': 'Review this.'}
            ],
            gateway: gateway,
            role: AgentRole.reviewer,
            context: context),
        violation);
    expect(loopModel.seen, hasLength(1));
    final reviewerModel = model();
    await expectLater(
        runReviewerAgent(
            llm: reviewerModel,
            content: 'Review this.',
            gateway: gateway,
            context: context),
        violation);
    expect(reviewerModel.seen, hasLength(1));
  });

  test(
      'immutable IDs cannot be widened and a bare private bool cannot widen scope',
      () async {
    final p = scope();
    expect(() => p.allowedCardIds.add('c2'), throwsUnsupportedError);
    final forged = ToolContext(
      db: db,
      sessionId: 's1',
      storyLineId: 'main',
      projection: p,
      exposePrivateCard: true,
    );
    final result = await ReadCardTool().execute({'card_id': 'c1'}, forged);
    expect(result.isError, isFalse);
    expect(result.content, isNot(contains('A SECRET')));
  });

  test('theater and reviewer projections never return private card text',
      () async {
    for (final p in [
      scope(role: AgentProjectionRole.reviewer),
      scope(
          role: AgentProjectionRole.director,
          visibility: AgentVisibility.publicOnly),
    ]) {
      final result = await ReadCardTool().execute(
          {'card_id': 'c1'}, ToolContext.scoped(db: db, projection: p));
      expect(result.isError, isFalse);
      expect(result.content, isNot(contains('A SECRET')));
    }
  });

  test('card output allowlists private at the top level only', () async {
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: 'nested',
          name: 'nested',
          novelId: const Value('n1'),
          data: const Value(
              '{"name":"nested","data":{"private":"NESTED SECRET"}}'),
        ));
    await (db.update(db.conversations)..where((t) => t.id.equals('s1')))
        .write(const ConversationsCompanion(memberIds: Value('["nested"]')));
    final result = await ReadCardTool().execute(
      {'card_id': 'nested'},
      ToolContext.scoped(db: db, projection: scope(cards: ['nested'])),
    );
    expect(result.isError, isFalse);
    expect(result.content, isNot(contains('NESTED SECRET')));
  });

  test('malformed and non-map cards fail closed without echoing input',
      () async {
    await (db.update(db.conversations)..where((t) => t.id.equals('s1')))
        .write(const ConversationsCompanion(memberIds: Value('["bad"]')));
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: 'bad',
          name: 'bad',
          novelId: const Value('n1'),
          data: const Value('["LEAK"]'),
        ));
    final p = scope(cards: ['bad']);
    final result = await ReadCardTool()
        .execute({'card_id': 'bad'}, ToolContext.scoped(db: db, projection: p));
    expect(result.isError, isTrue);
    expect(result.content, isNot(contains('LEAK')));

    await (db.update(db.conversations)..where((t) => t.id.equals('s1')))
        .write(const ConversationsCompanion(memberIds: Value('["broken"]')));
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: 'broken',
          name: 'broken',
          novelId: const Value('n1'),
          data: const Value('{"private":"MALFORMED SECRET"'),
        ));
    final malformed = await ReadCardTool().execute(
      {'card_id': 'broken'},
      ToolContext.scoped(db: db, projection: scope(cards: ['broken'])),
    );
    expect(malformed.isError, isTrue);
    expect(malformed.content, isNot(contains('MALFORMED SECRET')));
  });

  test('reviewer agent uses the active projected story line', () async {
    final llm = _ScriptedLlm([
      const StreamResult(
        content: '',
        toolCalls: [
          ToolCall(id: 'r1', name: 'read_history', arguments: {}),
        ],
        stopReason: StopReason.toolUse,
      ),
      const StreamResult(content: '{"severity":"pass","summary":"ok"}'),
    ]);
    final result = await runReviewerAgent(
      llm: llm,
      content: 'branch reply',
      gateway: ToolGateway()..registerAll(builtinReadonlyTools()),
      context: ToolContext.scoped(
        db: db,
        projection: scope(line: 'branch', history: ['mBranch']),
      ),
    );
    expect(result.severity, ReviewSeverity.pass);
    expect(result.toolTrace.single['tool'], 'read_history');
  });

  test('director agent tools use the active projected story line', () async {
    final llm = _ScriptedLlm([
      const StreamResult(
        content: '',
        toolCalls: [
          ToolCall(id: 'd1', name: 'read_history', arguments: {}),
        ],
        stopReason: StopReason.toolUse,
      ),
      const StreamResult(
          content: '<director_update>\nbrief: ok\n</director_update>'),
    ]);
    await runDirectorAgent(
      llm: llm,
      config: const DirectorConfig(enabled: true),
      gateway: ToolGateway()..registerAll(builtinReadonlyTools()),
      context: ToolContext.scoped(
        db: db,
        projection: scope(
          role: AgentProjectionRole.director,
          line: 'branch',
          history: ['mBranch'],
        ),
      ),
      history: const [
        {'role': 'user', 'content': 'branch only'},
      ],
    );
    final transcript = llm.seen
        .expand((batch) => batch)
        .expand((message) => message.values)
        .join(' ');
    expect(transcript, contains('branch only'));
    expect(transcript, isNot(contains('line one')));
  });

  test('provider envelopes reject scope mismatch and committed masquerade', () {
    final p = scope();
    final binding = ProviderBinding(
      runId: 'run',
      attemptId: 'attempt',
      projection: p,
      baseRevision: p.baseRevision,
    );
    final request = ProviderRequest(binding: binding, messages: const []);
    expect(() => ProviderResponse(binding: binding, provisional: false),
        throwsA(isA<ProviderContractViolation>()));
    final other = ProviderBinding(
      runId: 'other',
      attemptId: 'attempt',
      projection: scope(line: 'branch', history: ['mBranch']),
      baseRevision: p.baseRevision,
    );
    expect(() => ProviderResponse(binding: other).validateFor(request),
        throwsA(isA<ProviderContractViolation>()));
  });

  test('projected session retrieval excludes legacy_unclassified from request',
      () async {
    final embedding =
        jsonEncode(LocalHashEmbedder().embed('line one\nprojection query'));
    await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: 'legacy-session-memory',
          sessionId: 's1',
          characterId: const Value('c1'),
          content: const Value('LEGACY_SESSION_MEMORY_MUST_NOT_LEAK'),
          embedding: Value(embedding),
          visibility: const Value('legacy_unclassified'),
        ));
    final publicProof = await memoryProof('main', 'm1');
    await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: 'public-session-memory',
          sessionId: 's1',
          characterId: const Value('c1'),
          content: const Value('PUBLIC_SESSION_MEMORY_IS_VISIBLE'),
          embedding: Value(embedding),
          visibility: const Value('public'),
          sourceMessageId: const Value('m1'),
          effectiveHistoryRevision: Value(publicProof.revision),
          effectiveHistoryDigest: Value(publicProof.digest),
        ));

    final projected =
        await captureCharacterRequests(PromptProjectionMode.projected);
    final projectedPrompt = jsonEncode(projected.single['messages']);
    expect(projectedPrompt, isNot(contains('LEGACY_SESSION_MEMORY')));
    expect(projectedPrompt, contains('PUBLIC_SESSION_MEMORY_IS_VISIBLE'));

    // Positive control: the same physical rows remain visible to legacy mode.
    final legacy = await captureCharacterRequests(PromptProjectionMode.legacy);
    final legacyPrompt = jsonEncode(legacy.single['messages']);
    expect(legacyPrompt, contains('LEGACY_SESSION_MEMORY_MUST_NOT_LEAK'));
    expect(legacyPrompt, contains('PUBLIC_SESSION_MEMORY_IS_VISIBLE'));
  });

  test('projected direct derivation persists owner-private source proof',
      () async {
    await captureCharacterRequests(PromptProjectionMode.projected);
    final rows = await (db.select(db.memories)
          ..where((t) => t.content.equals('PROJECTED_REPLY')))
        .get();
    expect(rows, hasLength(1));
    final row = rows.single;
    expect(row.visibility, 'private');
    expect(row.characterId, 'c1');
    expect(row.storyLineId, 'main');
    expect(row.sourceMessageId, isNotNull);
    expect(row.effectiveHistoryDigest, isNotEmpty);
    final source = await (db.select(db.messages)
          ..where((t) => t.id.equals(row.sourceMessageId!)))
        .getSingle();
    expect(source.content, 'PROJECTED_REPLY');
    expect(source.sessionId, 's1');
    expect(source.storyLineId, 'main');
  });

  test('coordinator derived memory has committed identity and source proof',
      () async {
    await db.into(db.scenarios).insert(ScenariosCompanion.insert(
        id: 'n1', name: 'n1', data: const Value('{"version":2}')));
    await captureCharacterRequests(PromptProjectionMode.projected,
        coordinator: true);
    expect(
        (await db.select(db.messages).get())
            .where((row) => row.content == 'PROJECTED_REPLY'),
        hasLength(1));
    final rows = (await db.select(db.memories).get())
        .where((row) => row.content == 'PROJECTED_REPLY')
        .toList();
    expect(rows, hasLength(1));
    final row = rows.single;
    expect(row.visibility, 'private');
    expect(row.characterId, 'c1');
    expect(row.storyLineId, 'main');
    final source = await (db.select(db.messages)
          ..where((t) => t.id.equals(row.sourceMessageId!)))
        .getSingle();
    expect(source.content, 'PROJECTED_REPLY');
    final history = await readEffectiveHistory(db, 's1', 'main');
    final sourceIndex = history.indexWhere((item) => item.id == source.id);
    expect(sourceIndex, greaterThanOrEqualTo(0));
    expect(row.effectiveHistoryRevision,
        await readHistoryRevision(db, 's1', 'main'));
    expect(row.effectiveHistoryDigest,
        effectiveHistoryDigest(history.take(sourceIndex + 1)));
    final verified = await retrieve(
        db, 's1', 'PROJECTED_REPLY', LocalHashEmbedder(),
        storyLineId: 'main',
        privateOwnerId: 'c1',
        strict: true,
        retrieveThreshold: -1);
    expect(verified.map((item) => item.id), contains(row.id));
    await assertMemoryInjectionValid(db, verified,
        sessionId: 's1',
        storyLineId: 'main',
        privateOwnerId: 'c1',
        strict: true);
  });

  test('unknown classified provenance has zero prompt injection', () async {
    final embedding =
        jsonEncode(LocalHashEmbedder().embed('line one\nprojection query'));
    for (final row in [
      ('unknown-public', 'public', 'UNKNOWN_PUBLIC_NO_PROOF'),
      ('unknown-private', 'private', 'UNKNOWN_PRIVATE_NO_PROOF'),
    ]) {
      await db.into(db.memories).insert(MemoriesCompanion.insert(
            id: row.$1,
            sessionId: 's1',
            characterId: const Value('c1'),
            visibility: Value(row.$2),
            content: Value(row.$3),
            embedding: Value(embedding),
          ));
    }
    for (final mode in PromptProjectionMode.values) {
      final body =
          jsonEncode((await captureCharacterRequests(mode)).single['messages']);
      expect(body, isNot(contains('UNKNOWN_PUBLIC_NO_PROOF')),
          reason: mode.name);
      expect(body, isNot(contains('UNKNOWN_PRIVATE_NO_PROOF')),
          reason: mode.name);
    }
  });

  test('projected request hides old summary and legacy rollback restores it',
      () async {
    await (db.update(db.conversations)..where((t) => t.id.equals('s1'))).write(
        const ConversationsCompanion(
            memory: Value('LEGACY_OLD_SUMMARY_MUST_NOT_LEAK')));

    final projected =
        await captureCharacterRequests(PromptProjectionMode.projected);
    expect(jsonEncode(projected.single['messages']),
        isNot(contains('LEGACY_OLD_SUMMARY')));

    final legacy = await captureCharacterRequests(PromptProjectionMode.legacy);
    expect(jsonEncode(legacy.single['messages']),
        contains('LEGACY_OLD_SUMMARY_MUST_NOT_LEAK'));
  });

  test('projected prompt injects only proven same-scope summaries', () async {
    await bindPrivateSummaryOwner();
    final proof = await memoryProof('main', 'm1');
    final branchProof = await memoryProof('branch', 'mBranch');
    Future<int> rowid(String id) async => (await db.customSelect(
            'SELECT rowid AS rowid FROM messages WHERE id = ?',
            variables: [Variable.withString(id)]).getSingle())
        .read<int>('rowid');
    final now = DateTime.fromMillisecondsSinceEpoch(1000);
    for (final row in [
      (
        line: 'main',
        source: 'm1',
        text: 'PUBLIC_MAIN_SUMMARY',
        proof: proof,
        cursor: await rowid('m1')
      ),
      (
        line: 'branch',
        source: 'mBranch',
        text: 'PUBLIC_OTHER_LINE_SUMMARY',
        proof: branchProof,
        cursor: await rowid('mBranch')
      ),
    ]) {
      await db.into(db.conversationPublicSummaries).insert(
          ConversationPublicSummariesCompanion.insert(
              sessionId: 's1',
              storyLineId: row.line,
              summary: Value(row.text),
              summaryCursorMessageId: Value(row.source),
              summaryCursorRowid: Value(row.cursor),
              summaryRevision: const Value(1),
              effectiveHistoryRevision: Value(row.proof.revision),
              effectiveHistoryDigest: Value(row.proof.digest),
              summaryPrefixMessageId: Value(row.source),
              summaryPrefixRowid: Value(row.cursor),
              summaryPrefixDigest: Value(row.proof.digest),
              revision: const Value(1),
              createdAt: now,
              updatedAt: now));
      final authorization =
          await readFixedAgentAuthorization(db, 's1', row.line, 'c1');
      await db.into(db.characterPrivateSummaries).insert(
          CharacterPrivateSummariesCompanion.insert(
              authorizationDigest: Value(authorization == null
                  ? null
                  : fixedAgentAuthorizationDigest(authorization)),
              sessionId: 's1',
              storyLineId: row.line,
              characterId: 'c1',
              privateSummary: Value(row.line == 'main'
                  ? 'PRIVATE_OWNER_SUMMARY'
                  : 'PRIVATE_OTHER_LINE_SUMMARY'),
              summaryCursorMessageId: Value(row.source),
              summaryCursorRowid: Value(row.cursor),
              summaryRevision: const Value(1),
              effectiveHistoryRevision: Value(row.proof.revision),
              effectiveHistoryDigest: Value(row.proof.digest),
              summaryPrefixMessageId: Value(row.source),
              summaryPrefixRowid: Value(row.cursor),
              summaryPrefixDigest: Value(row.proof.digest),
              revision: const Value(1),
              createdAt: now,
              updatedAt: now));
    }
    final projected =
        await captureCharacterRequests(PromptProjectionMode.projected);
    final body = jsonEncode(projected.single['messages']);
    expect(body, contains('PUBLIC_MAIN_SUMMARY'));
    expect(body, contains('PRIVATE_OWNER_SUMMARY'));
    expect(body, isNot(contains('PUBLIC_OTHER_LINE_SUMMARY')));
    expect(body, isNot(contains('PRIVATE_OTHER_LINE_SUMMARY')));

    final legacy = await captureCharacterRequests(PromptProjectionMode.legacy);
    final legacyBody = jsonEncode(legacy.single['messages']);
    expect(legacyBody, isNot(contains('PUBLIC_MAIN_SUMMARY')));
    expect(legacyBody, isNot(contains('PRIVATE_OWNER_SUMMARY')));
  });

  test('coordinated truncation sends only the new complete history to C4',
      () async {
    await db.into(db.scenarios).insert(ScenariosCompanion.insert(
        id: 'n1', name: 'n1', data: const Value('{"version":2}')));
    final branchId = await ApiClient.forDatabase(db)
        .createStoryLineInSession('s1', 'Unrelated branch');
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'unrelated',
          sessionId: 's1',
          storyLineId: Value(branchId),
          role: 'user',
          content: const Value('Unrelated event'),
        ));
    final publicBranch = ScopedSummaryKey.public('s1', branchId);
    await refreshScopedSummary(db, publicBranch,
        messageTrigger: 1,
        generate: (_, __) async => 'UNAFFECTED_BRANCH_SUMMARY');
    final branch = (db.select(db.conversationPublicSummaries)
      ..where((row) => row.storyLineId.equals(branchId)));
    final untouched = await branch.getSingle();
    final stamp = (await (db.select(db.messages)
              ..where((row) => row.id.equals('m1')))
            .getSingle())
        .createdAt;
    await withEffectiveHistoryMutation(db, 's1', 'main', () async {
      for (var i = 0; i < 10; i++) {
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: 'surviving-$i',
              sessionId: 's1',
              role: 'user',
              content: Value('Surviving event $i'),
              createdAt: Value(stamp),
            ));
      }
    });
    await seedPublicSummary();
    await withEffectiveHistoryMutation(db, 's1', 'main', () async {
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'anchor',
            sessionId: 's1',
            role: 'assistant',
            characterId: const Value('c1'),
            groupId: const Value('group'),
            content: const Value('SUPERSEDED_ANCHOR'),
            createdAt: Value(stamp),
          ));
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'tail',
            sessionId: 's1',
            role: 'user',
            content: const Value('DELETED_TAIL'),
            createdAt: Value(stamp),
          ));
    });
    final requests = await captureCharacterRequests(
        PromptProjectionMode.projected,
        coordinator: true,
        expected: _speakerAndPublic,
        regenerateFrom: 'anchor');
    expect(requests, hasLength(2));
    final history = await readEffectiveHistory(db, 's1', 'main');
    expect(history, hasLength(12));
    expect(history.map((row) => row.id), isNot(contains('tail')));
    final prompt = requests.last['messages'] as List<dynamic>;
    expect(prompt, hasLength(2));
    expect(
        prompt.last['content'],
        '[Recent conversation]\n'
        '${history.map((row) => '${row.role}: ${row.content}').join('\n')}');
    final input = (await readScopedSummaryInput(
        db, const ScopedSummaryKey.public('s1', 'main')))!;
    expect(input.text, 'PROJECTED_REPLY');
    expect(input.sourceDigest, effectiveHistoryDigest(history));
    expect(input.sourceRevision, await readHistoryRevision(db, 's1', 'main'));
    expect(input.cursorMessageId, history.last.id);
    expect(await branch.getSingle(), untouched);
  });

  for (final (coordinator, edited) in [
    (false, false),
    (false, true),
    (true, false),
    (true, true),
  ]) {
    final path = coordinator ? 'coordinator' : 'direct';
    final input = edited
        ? 'full history after edit and revert'
        : 'old summary and the append-only suffix';
    test('C4 $path sends $input', () async {
      const key = ScopedSummaryKey.public('s1', 'main');
      await db.into(db.scenarios).insert(ScenariosCompanion.insert(
          id: 'n1', name: 'n1', data: const Value('{"version":2}')));
      await seedPublicSummary();
      final old = await db.select(db.conversationPublicSummaries).getSingle();

      final below = await captureCharacterRequests(
          PromptProjectionMode.projected,
          coordinator: coordinator);
      expect(
          jsonEncode(below.single['messages']), contains('[Public Summary]'));
      expect(jsonEncode(below.single['messages']), contains(old.summary));
      expect(await db.select(db.conversationPublicSummaries).getSingle(), old);
      expect(await readScopedSummaryForInjection(db, key), old.summary);

      // Each real turn contributes two events. After the first turn and these
      // eight fixtures the suffix is ten; the next turn reaches twelve.
      await withEffectiveHistoryMutation(db, 's1', 'main', () async {
        for (var i = 0; i < 8; i++) {
          await db.into(db.messages).insert(MessagesCompanion.insert(
                id: 'seed$i',
                sessionId: 's1',
                role: 'user',
                content: Value('seed-$i'),
                createdAt: Value(DateTime.now()),
              ));
        }
      });
      if (edited) {
        final api = ApiClient.forDatabase(db);
        await api.editMessage('s1', 'm1', 'different prefix');
        await api.editMessage('s1', 'm1', 'line one');
      }
      final requests = await captureCharacterRequests(
          PromptProjectionMode.projected,
          coordinator: coordinator,
          expected: _speakerAndPublic);
      expect(requests, hasLength(2));
      expect(jsonEncode(requests.first['messages']), contains(old.summary));
      final history = await readEffectiveHistory(db, 's1', 'main');
      expect(history, hasLength(13));
      final summaryMessages = requests.last['messages'] as List<dynamic>;
      expect(summaryMessages, hasLength(2));
      expect(summaryMessages.first['content'], contains('memory compressor'));
      final summaryHistory = edited ? history : history.skip(1);
      final previous = edited ? '' : '[Previous summary]\n${old.summary}\n\n';
      expect(
        summaryMessages.last['content'],
        '$previous[Recent conversation]\n'
        '${summaryHistory.map((row) => '${row.role}: ${row.content}').join('\n')}',
      );

      final row = await db.select(db.conversationPublicSummaries).getSingle();
      final revision = await readHistoryRevision(db, 's1', 'main');
      expect(row.summaryRevision, old.summaryRevision + 1);
      expect(row.nonAppendRevision, edited ? 2 : 0);
      expect(row.summary, 'PROJECTED_REPLY');
      expect(row.effectiveHistoryRevision, revision);
      expect(row.effectiveHistoryDigest, effectiveHistoryDigest(history));
      expect(row.summaryPrefixDigest, effectiveHistoryDigest(history));
      expect(row.summaryCursorMessageId, history.last.id);
      expect(row.summaryPrefixMessageId, history.last.id);
      final cursor = await db.customSelect(
          'SELECT rowid AS rowid FROM messages '
          'WHERE id = ? AND session_id = ? AND story_line_id = ?',
          variables: [
            Variable.withString(history.last.id),
            Variable.withString('s1'),
            Variable.withString('main'),
          ]).getSingle();
      expect(row.summaryCursorRowid, cursor.read<int>('rowid'));
      expect(row.summaryPrefixRowid, cursor.read<int>('rowid'));
      expect(await readScopedSummaryForInjection(db, key), row.summary);
    });
  }

  test('actual requests exclude authorized global rows and keep legacy recall',
      () async {
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 'same-work-source',
          novelId: const Value('n1'),
          memberIds: const Value('["c1"]'),
        ));
    const globalText = 'EXPLICIT_GLOBAL projection query';
    const legacyText = 'COMPATIBLE_LEGACY projection query';
    await withEffectiveHistoryMutation(db, 'same-work-source', 'main',
        () async {
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'global-source',
            sessionId: 'same-work-source',
            role: 'assistant',
            characterId: const Value('c1'),
            content: const Value(globalText),
          ));
    });
    final embedder = LocalHashEmbedder();
    await ingestDerived(
        db,
        'same-work-source',
        [
          {
            'source_message_id': 'global-source',
            'role': 'assistant',
            'character_id': 'c1',
            'content': globalText
          },
        ],
        embedder,
        route: MemoryWriteRoute.globalMemory(
            authority: MemoryWriteAuthority.authorizedSource));
    await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: 'legacy-shared',
          sessionId: 'same-work-source',
          characterId: const Value('c1'),
          content: const Value(legacyText),
          embedding:
              Value(jsonEncode(embedder.embed('line one\nprojection query'))),
        ));
    expect((await db.select(db.memories).get()).map((r) => r.visibility),
        unorderedEquals(['global', 'legacy_unclassified']));
    for (final mode in PromptProjectionMode.values) {
      final provider = await captureCharacterRequests(mode);
      final prompt = jsonEncode(provider.single['messages']);
      expect(prompt, isNot(contains(globalText)));
      expect(
          prompt,
          mode == PromptProjectionMode.legacy
              ? contains(legacyText)
              : isNot(contains(legacyText)));
    }
  });

  test('FIX2 P1-01 character requests authorize memory owner and line',
      () async {
    final embedding =
        jsonEncode(LocalHashEmbedder().embed('line one\nprojection query'));
    for (final row in [
      ('main', 'c1', 'private', 'OWN_PRIVATE'),
      ('main', 'c2', 'private', 'OTHER_PRIVATE'),
      ('main', 'c2', 'public', 'CURRENT_PUBLIC'),
      ('branch', 'c1', 'public', 'OTHER_LINE_PUBLIC'),
    ]) {
      final proof =
          await memoryProof(row.$1, row.$1 == 'main' ? 'm1' : 'mBranch');
      await db.into(db.memories).insert(MemoriesCompanion.insert(
            id: row.$4,
            sessionId: 's1',
            storyLineId: Value(row.$1),
            characterId: Value(row.$2),
            visibility: Value(row.$3),
            content: Value(row.$4),
            embedding: Value(embedding),
            sourceMessageId: Value(row.$1 == 'main' ? 'm1' : 'mBranch'),
            effectiveHistoryRevision: Value(proof.revision),
            effectiveHistoryDigest: Value(proof.digest),
          ));
    }
    for (final mode in PromptProjectionMode.values) {
      final body =
          jsonEncode((await captureCharacterRequests(mode)).single['messages']);
      expect(body, isNot(contains('OTHER_PRIVATE')), reason: mode.name);
      expect(body, isNot(contains('OTHER_LINE_PUBLIC')), reason: mode.name);
      expect(body, contains('OWN_PRIVATE'), reason: mode.name);
      expect(body, contains('CURRENT_PUBLIC'), reason: mode.name);
    }
  });

  test('FIX2 P1-02 projected follow-up does not send legacy summary', () async {
    const old = 'FIX2_OLD_SUMMARY';
    await (db.update(db.conversations)..where((t) => t.id.equals('s1')))
        .write(const ConversationsCompanion(memory: Value(old)));
    final projected = await captureCharacterRequests(
        PromptProjectionMode.projected,
        summaryThreshold: 0);
    for (final request in projected) {
      expect(jsonEncode(request['messages']), isNot(contains(old)));
    }
    await (db.update(db.conversations)..where((t) => t.id.equals('s1')))
        .write(const ConversationsCompanion(memory: Value(old)));
    final legacy = await captureCharacterRequests(PromptProjectionMode.legacy,
        summaryThreshold: 0,
        expected: {
          ..._speakerAndPublic,
          ('actor', _RequestKind.dynamicMemory): 1,
        });
    expect(jsonEncode(legacy.first['messages']), contains(old));
    expect(jsonEncode(legacy[1]['messages']), contains(old));
  });
}
