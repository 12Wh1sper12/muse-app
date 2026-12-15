import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import '../support/session_isolation_fixture.dart';
import 'package:muse_app/application/backup_transfer.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/presets.dart';
import 'package:muse_app/core/scoped_summary.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';

enum _RequestKind { speaker, continuation, publicSummary, privateSummary }

typedef _Request = Map<String, dynamic>;

_RequestKind _kind(_Request body) {
  final messages = (body['messages'] as List).cast<_Request>();
  final system = messages.first['content'].toString();
  if (system.contains('private memory compressor')) {
    return _RequestKind.privateSummary;
  }
  if (system.contains('You are a memory compressor')) {
    return _RequestKind.publicSummary;
  }
  if (messages.last['content'] == '[CONTINUED]') {
    return _RequestKind.continuation;
  }
  return _RequestKind.speaker;
}

Future<List<_Request>> _captureRequests(
  Future<void> Function() action, {
  required List<(String, _RequestKind)> expected,
  required String Function(_Request) reply,
  bool continueFirst = false,
  void Function(_Request)? onRequest,
  bool reasoningOnlySecond = false,
  ({HttpServer server, Stream<HttpRequest> requests})? transport,
}) async {
  final server = transport?.server ??
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final requests = <_Request>[];
  final subscription = (transport?.requests ?? server).listen((request) async {
    final body =
        jsonDecode(await utf8.decoder.bind(request).join()) as _Request;
    requests.add(body);
    onRequest?.call(body);
    final finish = continueFirst && requests.length == 1 ? 'length' : 'stop';
    final reasoningOnly = reasoningOnlySecond && requests.length == 2;
    final content = jsonEncode(reasoningOnly ? '' : reply(body));
    final reasoning =
        reasoningOnly ? ',"reasoning_content":"WIRE_REASONING_ONLY"' : '';
    final usage = reasoningOnly
        ? 'data: {"choices":[],"usage":{"prompt_tokens":42,"completion_tokens":800}}\n\n'
        : '';
    request.response.headers.contentType = ContentType('text', 'event-stream');
    request.response.write(
      'data: {"choices":[{"delta":{"content":$content$reasoning}}]}\n\n'
      'data: {"choices":[{"delta":{},"finish_reason":"$finish"}]}\n\n'
      '$usage'
      'data: [DONE]\n\n',
    );
    await request.response.close();
  });
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final previousOverrides = HttpOverrides.current;
  messenger.setMockMethodCallHandler(storage, (call) async {
    final key = (call.arguments as Map?)?['key'];
    return switch (key) {
      'default_model' => 'wire:actor',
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
    await action();
    expect(requests.map((body) => (body['model'], _kind(body))), expected);
    return requests;
  } finally {
    await subscription.cancel();
    if (transport == null) await server.close(force: true);
    messenger.setMockMethodCallHandler(storage, null);
    HttpOverrides.global = previousOverrides;
  }
}

final _fixtureTime = DateTime.utc(2026);

Future<String> _createOwner(ApiClient api, String name, String model) async =>
    (await api.createCard({
      'name': name,
      'default_model_id': 'wire:$model',
      'description': 'Synthetic role $name',
    }))['id'] as String;

Future<void> _bindOwner(
  AppDatabase db,
  ApiClient api,
  String session,
  String owner,
  String model,
) async {
  final revisions = await api.getSessionBindings(session);
  await db.into(db.characterAgentBindings).insert(
        CharacterAgentBindingsCompanion.insert(
          sessionId: session,
          storyLineId: 'main',
          characterId: owner,
          cardRevisionId: revisions[owner]!,
          modelId: 'wire:$model',
          presetJson: Value(jsonEncode(defaultPreset.asParams())),
          createdAt: _fixtureTime,
          updatedAt: _fixtureTime,
        ),
      );
}

Future<void> _seedHistory(
  AppDatabase db,
  String session,
  String line,
  Iterable<String> contents,
) =>
    withEffectiveHistoryMutation(db, session, line, () async {
      final history = await readEffectiveHistory(db, session, line);
      // The new rows follow the existing tail, with rowid breaking time ties.
      final createdAt = history.lastOrNull?.createdAt ?? _fixtureTime;
      for (final content in contents) {
        await db.into(db.messages).insert(
              MessagesCompanion.insert(
                id: content,
                sessionId: session,
                storyLineId: Value(line),
                role: 'user',
                content: Value(content),
                createdAt: Value(createdAt),
              ),
            );
      }
    });

// This is trusted test input, independently stamped against the persisted
// history and fixed binding. Neither a role reply nor C4 writes this state.
Future<CharacterAgentState> _supplyVerifiedState(
  AppDatabase db,
  String session,
  String owner,
) async {
  final authorization =
      (await readFixedAgentAuthorization(db, session, 'main', owner))!;
  final history = await readEffectiveHistoryState(db, session, 'main');
  await db.into(db.characterAgentStates).insertOnConflictUpdate(
        CharacterAgentStatesCompanion.insert(
          sessionId: session,
          storyLineId: 'main',
          characterId: owner,
          stateJson: const Value('{"fixture":"independently verified"}'),
          authorizationDigest:
              Value(fixedAgentAuthorizationDigest(authorization)),
          effectiveHistoryRevision: Value(history.revision),
          effectiveHistoryDigest: Value(history.digest),
          createdAt: _fixtureTime,
          updatedAt: _fixtureTime,
        ),
      );
  await requireStrictAgentReady(db, session, 'main', owner);
  return (db.select(db.characterAgentStates)
        ..where((row) =>
            row.sessionId.equals(session) & row.characterId.equals(owner)))
      .getSingle();
}

Future<ChatTurnRequest> _request(
  ApiChatGateway gateway,
  String session,
  String content, {
  PromptProjectionMode mode = PromptProjectionMode.legacy,
  String line = 'main',
}) async {
  final meta = await gateway.loadMetadata(session, []);
  return ChatTurnRequest(
    sessionId: session,
    storyLineId: line,
    content: content,
    cards: meta.cards,
    memberRevisions: meta.memberRevisions,
    characterNames: meta.names,
    coordinator: false,
    promptProjection: mode,
  );
}

Future<List<Map<String, dynamic>>> _rows(AppDatabase db, String table) async =>
    (await db.customSelect('SELECT * FROM $table ORDER BY rowid').get())
        .map((row) => row.data)
        .toList();

Future<int> _rowid(AppDatabase db, String id) async => (await db.customSelect(
      'SELECT rowid FROM messages WHERE id = ?',
      variables: [Variable.withString(id)],
    ).getSingle())
        .read<int>('rowid');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const speaker = ('actor', _RequestKind.speaker);
  const continuation = ('actor', _RequestKind.continuation);
  const publicSummary = ('actor', _RequestKind.publicSummary);

  for (final strict in [false, true]) {
    test(
        'empty second speaker rolls back the whole coordinated turn strict=$strict',
        () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final transport = (server: server, requests: server.asBroadcastStream());
      final allowed = <String>{};
      final api =
          ApiClient.forDatabase(db, strictSessionAllowed: allowed.contains);
      final a = await _createOwner(api, 'Owner A', 'actor');
      final b = await _createOwner(api, 'Owner B', 'second');
      final session = (await api.createSession(
              mode: 'group', memberIds: [a, b], speakerStrategy: 'all'))
          .id;
      await _seedHistory(db, session, 'main', ['PREVIOUS_HISTORY']);
      await refreshScopedSummary(db, ScopedSummaryKey.public(session, 'main'),
          messageTrigger: 1,
          generate: (_, __) async => 'PUBLIC_SUMMARY_BEFORE');
      if (strict) {
        allowed.add(session);
        await markFixtureStrict(db, session);
        for (final (owner, model) in [(a, 'actor'), (b, 'second')]) {
          await _bindOwner(db, api, session, owner, model);
          await _supplyVerifiedState(db, session, owner);
        }
        await refreshScopedSummary(
            db, ScopedSummaryKey.private(session, 'main', a),
            messageTrigger: 1,
            generate: (_, __) async => 'PRIVATE_SUMMARY_BEFORE');
      }
      final before = await readEffectiveHistory(db, session, 'main');
      final identity = await readHistoryRevisions(db, session, 'main');
      const businessTables = [
        'messages',
        'conversations',
        'conversation_public_summaries',
        'character_private_summaries',
        'character_agent_states',
        'memories',
        'usage_stats',
      ];
      final businessBefore = {
        for (final table in businessTables) table: await _rows(db, table)
      };
      final gateway = ApiChatGateway(api);
      final chat = ChatController(
          gateway: gateway,
          sessionId: session,
          memberIds: [a, b],
          group: true,
          requiresSpeakerSelection: false,
          coordinator: !strict,
          promptProjection: PromptProjectionMode.projected);
      addTearDown(chat.dispose);
      await chat.initialize();

      const draft = 'A new turn for both guides.';
      chat.updateDraft(draft);
      const provisional =
          'The guide studies the stone arch and finds a way forward.';
      const second = ('second', _RequestKind.speaker);
      final wire = await _captureRequests(chat.send,
          expected: [speaker, second],
          reply: (_) => provisional,
          reasoningOnlySecond: true,
          transport: transport);

      expect(jsonEncode(wire.first), contains('PUBLIC_SUMMARY_BEFORE'));
      if (strict) {
        expect(jsonEncode(wire.first), contains('PRIVATE_SUMMARY_BEFORE'));
      }
      expect(jsonEncode(wire.last), contains(provisional));
      expect(chat.state.feedback!.message, contains('回合未保存。模型未返回正文，可能达到输出上限'));
      expect(chat.state.feedback!.error, isTrue);
      expect(chat.state.draft, draft);
      expect(
          chat.state.messages.map((row) => row.content), ['PREVIOUS_HISTORY']);
      expect(chat.state.canRetry, isTrue);
      expect(await readEffectiveHistory(db, session, 'main'), before);
      expect(await readHistoryRevisions(db, session, 'main'), identity);
      for (final table in businessTables) {
        expect(await _rows(db, table), businessBefore[table], reason: table);
      }
      final snapshots = await db.select(db.generationWorldbookSnapshots).get();
      // SNAP-01: both paths keep pre-send recovery evidence, not business success.
      expect(snapshots, hasLength(1));
      final runId = (await _rows(db, 'turn_runs')).single['run_id'] as String;
      final repository = TurnRepository(db);
      final run = (await repository.getRun(runId))!;
      expect(run.phase, TurnRunPhase.failed);
      expect(run.errorCode, 'empty_character_reply_possible_limit');
      expect(await _rows(db, 'turn_effects'), isEmpty);
      expect(await repository.readCommittedEvents(runId), isEmpty);

      if (strict) {
        allowed.clear();
        await _captureRequests(chat.retry,
            expected: [], reply: (_) => provisional, transport: transport);
        expect(chat.state.feedback!.message, contains('回合未保存'));
        expect(chat.state.draft, draft);
        expect((await _rows(db, 'turn_runs')).map((row) => row['error_code']),
            contains('strict_rollout_revoked'));
        allowed.add(session);
      }
      final retried = await _captureRequests(chat.retry,
          expected: [speaker, second],
          reply: (_) => provisional,
          transport: transport);
      expect(jsonEncode(retried), isNot(contains('WIRE_REASONING_ONLY')));
      expect(chat.state.feedback!.message, '本轮已保存');
      expect(chat.state.draft, isEmpty);
      final after = await readEffectiveHistory(db, session, 'main');
      expect(after.map((row) => row.content),
          ['PREVIOUS_HISTORY', draft, provisional, provisional]);
      expect((await readHistoryRevisions(db, session, 'main')).revision,
          identity.revision + 1);
    });
  }

  test(
      'strict player turn cancels, rejects, retries and survives file reopen '
      'and both backup restores', () async {
    final temp = await Directory.systemTemp.createTemp('muse-phase2b-4b-');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/source.sqlite');
    var db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(() => db.close());
    final sourceArt = CardArtStore('${temp.path}/source-art');
    var allowlist = <String>{};
    ApiClient sourceApi() => ApiClient.forDatabase(
          db,
          strictSessionAllowed: allowlist.contains,
          cardArtStore: sourceArt,
        );
    final api = sourceApi();
    final owner = await _createOwner(api, 'Actor', 'actor');
    final session =
        (await api.createSession(mode: 'single', memberIds: [owner])).id;
    allowlist.add(session);
    await markFixtureStrict(db, session);
    await _bindOwner(db, api, session, owner, 'actor');
    final otherLine = await legacyChatApi(db).createStoryLineInSession(session, 'Other');
    await _seedHistory(db, session, otherLine, ['OTHER_LINE_ONLY']);
    await _seedHistory(db, session, 'main', ['COVERED_HISTORY']);
    await db.customStatement('UPDATE messages SET rowid = rowid + 1000');
    final privateKey = ScopedSummaryKey.private(session, 'main', owner);
    final publicKey = ScopedSummaryKey.public(session, 'main');
    await refreshScopedSummary(db, privateKey,
        messageTrigger: 1, generate: (_, __) async => 'OWNER_PRIVATE_SUMMARY');
    final privateBefore =
        await db.select(db.characterPrivateSummaries).getSingle();
    await _seedHistory(db, session, 'main', [
      for (var i = 1; i < 9; i++) 'VISIBLE_HISTORY_$i',
      'OLD_RETRY_MATERIAL',
    ]);
    var trustedState = await _supplyVerifiedState(db, session, owner);
    final historyBefore = await readEffectiveHistory(db, session, 'main');
    final identityBefore = await readHistoryRevisions(db, session, 'main');
    final otherBefore = await readHistoryRevisions(db, session, otherLine);
    final gateway = ApiChatGateway(api);
    const draft = 'PLAYER_TURN_MARKER';
    final request = await _request(gateway, session, draft);
    Future<void> expectNoBusinessWrite() async {
      expect(await readEffectiveHistory(db, session, 'main'), historyBefore);
      expect(await readHistoryRevisions(db, session, 'main'), identityBefore);
      expect(await db.select(db.characterPrivateSummaries).getSingle(),
          privateBefore);
      expect(
          await db.select(db.characterAgentStates).getSingle(), trustedState);
      expect(await db.select(db.conversationPublicSummaries).get(), isEmpty);
      expect(await db.select(db.memories).get(), isEmpty);
      for (final row
          in await db.select(db.generationWorldbookSnapshots).get()) {
        final evidence = await TurnRepository(db).readModelOperation(
            row.sessionId, row.storyLineId, row.operationId);
        expect(evidence, isNotNull);
        expect(evidence!.committedRunId, isNull);
      }
    }

    final stop = ChatCancellation();
    late ChatTurnResult cancelled;
    await _captureRequests(
      () async => cancelled = await gateway.generate(request, stop, (_) {}),
      expected: [speaker],
      reply: (_) => 'CANCELLED_REPLY',
      onRequest: (_) => stop.cancel(),
    );
    expect(cancelled.outcome, ChatTurnOutcome.cancelled);
    expect(cancelled.strict, isTrue);
    var repository = TurnRepository(db);
    expect((await repository.getRun(cancelled.runId!))!.phase,
        TurnRunPhase.cancelled);
    expect(await repository.readCommittedEvents(cancelled.runId!), isEmpty);
    await expectNoBusinessWrite();

    final controller = ChatController(
        gateway: gateway, sessionId: session, memberIds: [owner]);
    addTearDown(controller.dispose);
    await controller.initialize();
    controller.updateDraft(draft);
    final rejected = await _captureRequests(
      controller.send,
      expected: [speaker, publicSummary],
      reply: (body) => _kind(body) == _RequestKind.publicSummary
          ? 'REJECTED_SUMMARY'
          : 'REJECTED_REPLY',
      onRequest: (body) {
        if (_kind(body) == _RequestKind.publicSummary) allowlist.clear();
      },
    );
    expect(controller.state.draft, draft);
    expect(controller.state.feedback!.message, contains('回合未保存'));
    expect(jsonEncode(rejected.first), contains('OLD_RETRY_MATERIAL'));
    final failed = (await _rows(db, 'turn_runs'))
        .singleWhere((row) => row['phase'] == 'failed');
    expect(failed['error_code'], 'strict_rollout_revoked');
    expect(await repository.readCommittedEvents(failed['run_id'] as String),
        isEmpty);
    await expectNoBusinessWrite();

    await api.editMessage(session, 'OLD_RETRY_MATERIAL', 'NEW_RETRY_MATERIAL');
    final edited = await readHistoryRevisions(db, session, 'main');
    expect(edited, (
      revision: identityBefore.revision + 1,
      nonAppendRevision: identityBefore.nonAppendRevision + 1,
    ));
    trustedState = await _supplyVerifiedState(db, session, owner);
    allowlist.add(session);
    await _captureRequests(controller.retry,
        expected: [], reply: (_) => 'UNEXPECTED');
    expect(controller.state.draft, draft);
    expect(controller.state.feedback!.message, contains('原回合'));
    const firstReply = 'COMMITTED_FIRST ';
    const continuedReply = 'COMMITTED_CONTINUATION';
    const savedSummary = 'COMMITTED_PUBLIC_SUMMARY';
    final sent = await _captureRequests(
      controller.send,
      expected: [speaker, continuation, publicSummary],
      continueFirst: true,
      reply: (body) => switch (_kind(body)) {
        _RequestKind.speaker => firstReply,
        _RequestKind.continuation => continuedReply,
        _RequestKind.publicSummary => savedSummary,
        _ => throw StateError('Unexpected private summary request'),
      },
    );
    expect(controller.state.draft, isEmpty);
    for (final body in sent) {
      final wire = jsonEncode(body);
      expect(wire, contains(draft));
      expect(wire, contains('NEW_RETRY_MATERIAL'));
      expect(wire, isNot(contains('OLD_RETRY_MATERIAL')));
      expect(wire, isNot(contains('OTHER_LINE_ONLY')));
      if (_kind(body) != _RequestKind.publicSummary) {
        expect(wire, contains('OWNER_PRIVATE_SUMMARY'));
      } else {
        expect(wire, isNot(contains('OWNER_PRIVATE_SUMMARY')));
        expect(wire, contains('COVERED_HISTORY'));
        expect(wire, contains(continuedReply));
      }
    }
    expect(jsonEncode(sent[1]), contains(firstReply.trim()));
    final history = await readEffectiveHistory(db, session, 'main');
    final identity = await readHistoryRevisions(db, session, 'main');
    final digest = effectiveHistoryDigest(history);
    expect(history, hasLength(12));
    expect(history.skip(10).map((row) => row.content),
        [draft, '$firstReply$continuedReply']);
    final reply = history.last;
    expect((reply.role, reply.characterId, reply.modelId, reply.storyLineId),
        ('assistant', owner, 'wire:actor', 'main'));
    expect(identity, (
      revision: edited.revision + 1,
      nonAppendRevision: edited.nonAppendRevision,
    ));
    expect(await readHistoryRevisions(db, session, otherLine), otherBefore);
    final memory = await db.select(db.memories).getSingle();
    expect((
      memory.sessionId,
      memory.storyLineId,
      memory.characterId,
      memory.visibility,
      memory.sourceMessageId,
      memory.content
    ), (
      session,
      'main',
      owner,
      'private',
      reply.id,
      reply.content
    ));
    expect((memory.effectiveHistoryRevision, memory.effectiveHistoryDigest),
        (identity.revision, digest));
    final summary = await db.select(db.conversationPublicSummaries).getSingle();
    expect((
      summary.summary,
      summary.summaryCursorMessageId,
      summary.summaryCursorRowid,
      summary.effectiveHistoryRevision,
      summary.effectiveHistoryDigest,
      summary.nonAppendRevision
    ), (
      savedSummary,
      reply.id,
      await _rowid(db, reply.id),
      identity.revision,
      digest,
      identity.nonAppendRevision
    ));
    expect(await db.select(db.characterPrivateSummaries).getSingle(),
        privateBefore);
    final advancedState = await db.select(db.characterAgentStates).getSingle();
    expect(advancedState.revision, trustedState.revision + 1);
    expect(advancedState.stateJson, trustedState.stateJson);
    expect(advancedState.authorizationDigest, trustedState.authorizationDigest);
    expect(advancedState.effectiveHistoryRevision, identity.revision);
    expect(advancedState.effectiveHistoryDigest, digest);
    expect(
        await db.select(db.generationWorldbookSnapshots).get(), hasLength(3));

    final runId = (await _rows(db, 'turn_runs'))
        .singleWhere((row) => row['phase'] == 'committed')['run_id'] as String;
    final run = (await repository.getRun(runId))!;
    expect(run.committedRevision!.storyLine, identity.revision);
    final events = await repository.readCommittedEvents(runId);
    expect(events.last.kind, TurnEventKind.turnCompleted);
    final attempt = (await _rows(db, 'turn_attempts'))
        .singleWhere((row) => row['run_id'] == runId);
    final attemptId = attempt['attempt_id'] as String;
    expect(attempt['phase'], 'committed');
    expect(events.map((event) => event.attemptId).toSet(), {attemptId});
    final journal = await _rows(db, 'turn_events');
    final effects = await _rows(db, 'turn_effects');
    final replay = await repository.commit(
      runId: runId,
      ownerId: run.ownerId,
      attemptId: attemptId,
      baseRevision: run.baseRevision,
      buildTerminalEvents: (_, __) => throw StateError('Replay tried to write'),
    );
    expect(replay.committedRevision, run.committedRevision);
    expect(await _rows(db, 'turn_events'), journal);
    expect(await _rows(db, 'turn_effects'), effects);
    expect(await readEffectiveHistory(db, session, 'main'), history);
    expect(await readHistoryRevisions(db, session, 'main'), identity);
    expect(await db.select(db.memories).getSingle(), memory);
    expect(
        await db.select(db.conversationPublicSummaries).getSingle(), summary);

    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(file));
    allowlist = {session};
    final reopenedApi = sourceApi();
    final reopened = ApiChatGateway(reopenedApi);
    repository = TurnRepository(db);
    final receipt = await reopened.reconcile(
        request,
        ChatTurnResult(
            outcome: ChatTurnOutcome.unknown, runId: runId, strict: true));
    expect(receipt.outcome, ChatTurnOutcome.committed);
    expect(await _rows(db, 'turn_events'), journal);
    expect(await _rows(db, 'turn_effects'), effects);
    expect(await readEffectiveHistory(db, session, 'main'), history);
    expect(await readHistoryRevisions(db, session, 'main'), identity);
    expect(await readHistoryRevisions(db, session, otherLine), otherBefore);
    expect(
        await db.select(db.conversationPublicSummaries).getSingle(), summary);
    expect(await db.select(db.characterPrivateSummaries).getSingle(),
        privateBefore);
    expect(await db.select(db.memories).getSingle(), memory);
    expect(await db.select(db.characterAgentStates).getSingle(), advancedState);
    // Deliberately restore the pre-commit fixture's stale source to exercise
    // the older negative preflight and export contract.
    await db.update(db.characterAgentStates).write(
        CharacterAgentStatesCompanion(
            effectiveHistoryRevision: Value(trustedState.effectiveHistoryRevision),
            effectiveHistoryDigest: Value(trustedState.effectiveHistoryDigest)));
    await _captureRequests(() async {
      final stale =
          await reopened.generate(request, ChatCancellation(), (_) {});
      expect(stale.strict, isTrue);
      expect(stale.outcome, ChatTurnOutcome.failed);
      expect((await repository.getRun(stale.runId!))!.errorCode,
          'strict_agent_unready');
    },
        expected: [],
        reply: (_) => throw StateError('Preflight made a request'));
    expect(jsonDecode(await reopenedApi.exportAll())['character_agent_states'],
        isEmpty);

    await db.update(db.characterAgentStates).write(
        CharacterAgentStatesCompanion(
            effectiveHistoryRevision: Value(advancedState.effectiveHistoryRevision),
            effectiveHistoryDigest: Value(advancedState.effectiveHistoryDigest)));
    trustedState = advancedState;
    final json = await reopenedApi.exportAll();
    final snapshot = jsonDecode(json) as _Request;
    expect((snapshot['formatVersion'], snapshot['physicalSchemaVersion']),
        (7, 31));
    final package = await BackupTransfer(reopenedApi).exportPackage();
    final terminalJournal = await _rows(db, 'turn_events');
    for (final (label, backup) in [('json', json), ('portable', package)]) {
      final target = AppDatabase.forTesting(
          NativeDatabase(File('${temp.path}/$label.sqlite')));
      try {
        final targetApi = ApiClient.forDatabase(target,
            cardArtStore: CardArtStore('${temp.path}/$label-art'));
        if (label == 'portable') {
          final preview = await BackupTransfer(targetApi).preview(backup);
          expect((preview.formatVersion, preview.packageVersion), (7, 1));
          expect(preview.includesTurnJournal, isTrue);
          expect(preview.targetLibraryNonEmpty, isFalse);
        }
        await targetApi.importBackupFile(backup, operationId: '4b-$label');
        expect(await readEffectiveHistory(target, session, 'main'), history);
        expect(await readHistoryRevisions(target, session, 'main'), identity);
        expect(await readHistoryRevisions(target, session, otherLine),
            otherBefore);
        expect((await targetApi.getStoryLineState(session)).currentId, 'main');
        expect(
            (await readEffectiveHistory(target, session, otherLine))
                .single
                .content,
            'OTHER_LINE_ONLY');
        expect(await target.select(target.characterAgentStates).getSingle(),
            trustedState);
        await requireStrictAgentReady(target, session, 'main', owner);
        expect(await target.select(target.memories).getSingle(), memory);
        final restoredPublic =
            await target.select(target.conversationPublicSummaries).getSingle();
        final restoredPrivate =
            await target.select(target.characterPrivateSummaries).getSingle();
        final publicRowid = await _rowid(target, reply.id);
        final privateId = privateBefore.summaryCursorMessageId!;
        final privateRowid = await _rowid(target, privateId);
        expect(publicRowid, isNot(summary.summaryCursorRowid));
        expect(privateRowid, isNot(privateBefore.summaryCursorRowid));
        expect(
            restoredPublic,
            summary.copyWith(
                summaryCursorRowid: Value(publicRowid),
                summaryPrefixRowid: Value(publicRowid)));
        expect(
            restoredPrivate,
            privateBefore.copyWith(
                summaryCursorRowid: Value(privateRowid),
                summaryPrefixRowid: Value(privateRowid)));
        expect(await readScopedSummaryForInjection(target, publicKey),
            savedSummary);
        expect(await readScopedSummaryForInjection(target, privateKey),
            'OWNER_PRIVATE_SUMMARY');
        expect(await _rows(target, 'turn_events'), terminalJournal);
        expect((await TurnRepository(target).getRun(runId))!.phase,
            TurnRunPhase.committed);

        final restoredGateway = ApiChatGateway(targetApi);
        final ordinary = await _request(
            restoredGateway, session, 'RESTORED_INPUT',
            mode: PromptProjectionMode.projected);
        final restoredWire = await _captureRequests(() async {
          await targetApi.verifyRestoredChatRoutes(session, 'main');
          final result = await restoredGateway.generate(
              ordinary, ChatCancellation(), (_) {});
          expect(result.strict, isTrue);
          expect(result.outcome, ChatTurnOutcome.committed);
        },
            expected: [speaker, ('actor', _RequestKind.privateSummary)],
            reply: (_) => 'RESTORED_REPLY');
        expect(jsonEncode(restoredWire.first), contains(savedSummary));
        expect(
            jsonEncode(restoredWire.first), contains('OWNER_PRIVATE_SUMMARY'));
        expect(jsonEncode(restoredWire.last), contains('COVERED_HISTORY'));
        expect(jsonEncode(restoredWire.last),
            isNot(contains('OWNER_PRIVATE_SUMMARY')));
        expect(await readHistoryRevisions(target, session, 'main'), (
          revision: identity.revision + 1,
          nonAppendRevision: identity.nonAppendRevision,
        ));
        expect((await _rows(target, 'turn_events')).where((row) => row['run_id'] == runId),
            terminalJournal.where((row) => row['run_id'] == runId));
        final advanced = await target.select(target.characterAgentStates).getSingle();
        expect(advanced.stateJson, trustedState.stateJson);
        expect(advanced.revision, trustedState.revision + 1);
        await requireStrictAgentReady(target, session, 'main', owner);
      } finally {
        await target.close();
      }
    }
  });

  test(
      'two projected owners refresh independently across appends, an edit '
      'and a story-line switch', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final api = legacyChatApi(db);
    final a = await _createOwner(api, 'Owner A', 'actor');
    final b = await _createOwner(api, 'Owner B', 'second');
    final session = (await api.createSession(
      mode: 'group',
      memberIds: [a, b],
      speakerStrategy: 'all',
    ))
        .id;
    await _bindOwner(db, api, session, a, 'actor');
    await _bindOwner(db, api, session, b, 'second');
    const main = 'main';
    final other = await api.createStoryLineInSession(session, 'Side');
    await _seedHistory(db, session, other, ['SIDE_HISTORY']);
    await _seedHistory(db, session, main, ['ORIGINAL_PREFIX']);
    final privateA = ScopedSummaryKey.private(session, main, a);
    final privateB = ScopedSummaryKey.private(session, main, b);
    final public = ScopedSummaryKey.public(session, main);
    await refreshScopedSummary(db, privateA,
        messageTrigger: 1, generate: (_, __) async => 'PRIVATE_actor_SEED');

    final gateway = ApiChatGateway(api);
    const secondSpeaker = ('second', _RequestKind.speaker);
    const publicRefresh = ('second', _RequestKind.publicSummary);
    const privateRefreshA = ('actor', _RequestKind.privateSummary);
    const privateRefreshB = ('second', _RequestKind.privateSummary);
    Future<List<_Request>> submit(
      String turn,
      List<(String, _RequestKind)> refreshes, {
      String line = main,
    }) async {
      final request = await _request(gateway, session, 'USER_$turn',
          mode: PromptProjectionMode.projected, line: line);
      final bodies = await _captureRequests(() async {
        final result =
            await gateway.generate(request, ChatCancellation(), (_) {});
        expect(result.strict, isFalse);
        expect(result.outcome, ChatTurnOutcome.committed);
      },
          expected: [speaker, secondSpeaker, ...refreshes],
          reply: (body) => switch (_kind(body)) {
                _RequestKind.privateSummary => 'PRIVATE_${body['model']}_$turn',
                _RequestKind.publicSummary => 'PUBLIC_SUMMARY_$turn',
                _ => 'REPLY_${body['model']}_$turn',
              });
      for (final body in bodies) {
        final wire = jsonEncode(body);
        expect(wire, contains('USER_$turn'));
        expect(
            wire,
            line == main
                ? isNot(contains('SIDE_HISTORY'))
                : contains('SIDE_HISTORY'));
        if (body['model'] == 'actor') {
          expect(wire, isNot(contains('PRIVATE_second_')));
        }
        if (body['model'] == 'second') {
          expect(wire, isNot(contains('PRIVATE_actor_')));
        }
        if (_kind(body) == _RequestKind.publicSummary || line != main) {
          expect(wire, isNot(contains('PRIVATE_')));
        }
      }
      return bodies;
    }

    await _seedHistory(
        db, session, main, [for (var i = 0; i < 8; i++) 'BEFORE_FIRST_$i']);
    final first = await submit('FIRST', [publicRefresh, privateRefreshB]);
    expect(jsonEncode(first.first), contains('PRIVATE_actor_SEED'));
    expect(jsonEncode(first.last), contains('ORIGINAL_PREFIX'));
    expect(await readScopedSummaryForInjection(db, privateA),
        'PRIVATE_actor_SEED');
    expect(await readScopedSummaryForInjection(db, privateB),
        'PRIVATE_second_FIRST');
    final second = await submit('SECOND', [privateRefreshA]);
    expect(jsonEncode(second[1]), contains('PRIVATE_second_FIRST'));
    expect(jsonEncode(second.last), contains('PRIVATE_actor_SEED'));
    expect(jsonEncode(second.last), isNot(contains('ORIGINAL_PREFIX')));
    expect(jsonEncode(second.last), contains('BEFORE_FIRST_0'));
    expect(jsonEncode(second.last), contains('REPLY_second_SECOND'));
    expect(await readHistoryRevisions(db, session, main),
        (revision: 8, nonAppendRevision: 0));

    await _seedHistory(
        db, session, main, [for (var i = 0; i < 9; i++) 'APPENDED_$i']);
    final append = await submit(
        'APPEND', [publicRefresh, privateRefreshA, privateRefreshB]);
    expect(jsonEncode(append[2]), contains('PUBLIC_SUMMARY_FIRST'));
    expect(jsonEncode(append[3]), contains('PRIVATE_actor_SECOND'));
    expect(jsonEncode(append[4]), contains('PRIVATE_second_FIRST'));
    for (final body in append.skip(2)) {
      expect(jsonEncode(body), contains('APPENDED_0'));
      expect(jsonEncode(body), isNot(contains('ORIGINAL_PREFIX')));
    }
    expect(await readHistoryRevisions(db, session, main),
        (revision: 12, nonAppendRevision: 0));

    await api.editMessage(session, 'ORIGINAL_PREFIX', 'CHANGED_PREFIX');
    await api.editMessage(session, 'ORIGINAL_PREFIX', 'ORIGINAL_PREFIX');
    expect(await readHistoryRevisions(db, session, main),
        (revision: 14, nonAppendRevision: 2));
    await _seedHistory(
        db, session, main, [for (var i = 0; i < 9; i++) 'AFTER_EDIT_$i']);
    final rebuild = await submit(
        'REBUILD', [publicRefresh, privateRefreshA, privateRefreshB]);
    for (final body in rebuild.skip(2)) {
      final wire = jsonEncode(body);
      expect(wire, contains('ORIGINAL_PREFIX'));
      expect(wire, contains('REPLY_second_REBUILD'));
      expect(wire, isNot(contains('PRIVATE_')));
      expect(wire, isNot(contains('PUBLIC_SUMMARY_APPEND')));
    }
    final history = await readEffectiveHistory(db, session, main);
    final digest = effectiveHistoryDigest(history);
    expect(history, hasLength(39));
    expect(await readHistoryRevisions(db, session, main),
        (revision: 18, nonAppendRevision: 2));
    final publicRow =
        await db.select(db.conversationPublicSummaries).getSingle();
    expect((
      publicRow.summary,
      publicRow.effectiveHistoryRevision,
      publicRow.nonAppendRevision,
      publicRow.effectiveHistoryDigest,
      publicRow.summaryCursorMessageId
    ), (
      'PUBLIC_SUMMARY_REBUILD',
      18,
      2,
      digest,
      history.last.id
    ));
    final privateRows = await db.select(db.characterPrivateSummaries).get();
    expect(privateRows.map((row) => row.characterId), unorderedEquals([a, b]));
    for (final row in privateRows) {
      expect(
          row.privateSummary,
          row.characterId == a
              ? 'PRIVATE_actor_REBUILD'
              : 'PRIVATE_second_REBUILD');
      expect((
        row.effectiveHistoryRevision,
        row.nonAppendRevision,
        row.effectiveHistoryDigest,
        row.summaryCursorMessageId
      ), (
        18,
        2,
        digest,
        history.last.id
      ));
    }
    final replyIds = history.skip(history.length - 2).map((row) => row.id);
    final memories = await db.select(db.memories).get();
    final latest =
        memories.where((row) => replyIds.contains(row.sourceMessageId));
    expect(latest.map((row) => row.characterId), unorderedEquals([a, b]));
    for (final row in latest) {
      final index =
          history.indexWhere((message) => message.id == row.sourceMessageId);
      expect((row.sessionId, row.storyLineId, row.visibility, row.content),
          (session, main, 'private', history[index].content));
      expect(row.effectiveHistoryDigest,
          effectiveHistoryDigest(history.take(index + 1)));
    }
    expect(await db.select(db.characterAgentStates).get(), isEmpty);

    await api.switchStoryLineInSession(session, other);
    final side = await submit('SIDE', [], line: other);
    for (final body in side) {
      expect(jsonEncode(body), isNot(contains('ORIGINAL_PREFIX')));
      expect(jsonEncode(body), isNot(contains('PUBLIC_SUMMARY_REBUILD')));
    }
    expect(await readHistoryRevisions(db, session, other),
        (revision: 5, nonAppendRevision: 0));
    expect(await readHistoryRevisions(db, session, main),
        (revision: 18, nonAppendRevision: 2));
    await api.switchStoryLineInSession(session, main);
    expect(await readHistoryRevisions(db, session, main),
        (revision: 19, nonAppendRevision: 2));
    expect(await readScopedSummaryForInjection(db, public), isNull);
    expect(await readEffectiveHistory(db, session, main), history);
  });
}
