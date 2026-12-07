import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/chat/chat_recovery_identity.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/chat_params.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/models.dart' show ChatEvent;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../support/pre_v26_memory_schema.dart';
import '../support/session_isolation_fixture.dart';

class _RecordingGateway extends ApiChatGateway {
  final requests = <ChatTurnRequest>[];
  final results = <ChatTurnResult>[];

  _RecordingGateway(super.api);

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) async {
    requests.add(request);
    final result = await super.generate(request, cancellation, onEvent);
    results.add(result);
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Map<String, String> settings;
  late AppDatabase db;
  late ApiClient api;

  void register(String provider, String model, {String? baseUrl}) {
    final id = '$provider:$model';
    settings.addAll({
      'default_model': id,
      'model_entries': jsonEncode([
        {'id': id, 'provider': provider, 'model': model, 'enabled': true},
      ]),
      if (baseUrl != null) 'base_url_$provider': baseUrl,
      if (baseUrl != null) 'api_key_$provider': 'loopback-test',
    });
  }

  setUp(() {
    settings = {};
    messenger.setMockMethodCallHandler(storage, (call) async {
      if (call.method == 'read') {
        return settings[(call.arguments as Map)['key']];
      }
      return null;
    });
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
  });

  tearDown(() async {
    await db.close();
    messenger.setMockMethodCallHandler(storage, null);
  });

  Future<String> card(ApiClient target, String name, {String? novelId}) async =>
      (await target.createCard({'name': name}, novelId: novelId))['id']
          as String;

  Future<ChatTurnResult> generate(ApiClient client, String sid,
      {String line = 'main', String? saved, String? savedId}) async {
    final gateway = ApiChatGateway(client);
    final meta = await gateway.loadMetadata(sid, []);
    return gateway.generate(
      ChatTurnRequest(
        sessionId: sid,
        storyLineId: line,
        content: saved ?? 'Open the stone gate.',
        cards: meta.cards,
        memberRevisions: meta.memberRevisions,
        coordinator: false,
        userAlreadySaved: saved != null,
        savedUserMessageId: savedId,
        outputPublicationPolicy: OutputPublicationPolicy.warnAndPublish,
      ),
      ChatCancellation(),
      (_) {},
    );
  }

  Future<void> expectReady(String sid, List<String> owners,
      {String line = 'main'}) async {
    expect((await api.getChatIsolation(sid, line)).strict, isTrue);
    for (final owner in owners) {
      final auth = (await readFixedAgentAuthorization(db, sid, line, owner))!;
      expect(auth.binding.modelId, 'mock:registered');
      final state = (await readVerifiedOpaqueAgentState(db, auth))!;
      expect(state.stateJson, '{"version":1}');
    }
  }

  test('strict preflight maps a missing session to the existing scope failure',
      () async {
    final gateway = ApiChatGateway(api);
    for (final strict in [false, true]) {
      final result = await gateway.generate(
        ChatTurnRequest(
          sessionId: 'missing-session',
          storyLineId: 'main',
          content: 'Retain this input.',
          cards: const {},
          coordinator: false,
          requireStrict: strict,
        ),
        ChatCancellation(),
        (_) {},
      );
      expect(result.outcome, ChatTurnOutcome.failed);
      expect(result.strict, strict);
      expect(result.error, contains('会话成员已变化'));
    }
    expect(
        await db.customSelect('SELECT run_id FROM turn_runs').get(), isEmpty);
    expect(await db.select(db.messages).get(), isEmpty);
  });

  test('saved first reply retries the same SNAP-01 operation through send',
      () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final calls = <({String path, Object? body})>[];
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      calls.add((path: request.uri.path, body: jsonDecode(body)));
      request.response.headers.contentType =
          ContentType('text', 'event-stream');
      if (calls.length > 1) {
        request.response.write(
            'data: {"choices":[{"delta":{"content":"The gate is open."}}]}\n\n');
      }
      request.response
        ..write('data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n')
        ..write('data: [DONE]\n\n');
      await request.response.close();
    });
    register('wire', 'saved-first',
        baseUrl: 'http://127.0.0.1:${server.port}/v1');
    final owner = await card(api, 'Gatekeeper');
    final receipt = await api.startGameChat(
        operationId: 'snap-saved-first',
        cardId: owner,
        opening: GameChatOpening.firstMes('Opening'),
        initialUserMessage: 'Open the stone gate.');
    final sid = receipt.sessionId;
    final saved = (await api.pendingFirstGameReply(sid, 'main'))!;
    final wrongId = await generate(api, sid,
        saved: saved.content, savedId: '${saved.messageId}-wrong');
    expect(wrongId.outcome, ChatTurnOutcome.failed);
    expect(wrongId.error, contains('已保存的首条消息已变化'));
    expect(calls, isEmpty);

    Future<void> book(String lore) => api.updateSessionWorldbook(sid, [
          {
            'uid': 'gate',
            'keys': ['gate'],
            'constant': true,
            'content': lore
          },
        ]);
    await book('ORIGINAL_GATE_LORE');
    final gateway = _RecordingGateway(api);
    final workspace = await ChatWorkspace.open(api, sid, [owner],
        gateway: gateway, versionHistory: MessageVersionHistory(db));
    addTearDown(workspace.dispose);
    await workspace.send();
    final failed = gateway.results.single;
    expect(failed.outcome, ChatTurnOutcome.failed);
    expect(failed.retrySafe, isTrue);
    expect(gateway.requests.single.savedUserMessageId, saved.messageId);
    expect(jsonEncode(calls.single.body), contains('ORIGINAL_GATE_LORE'));
    final frozen = await db.select(db.generationWorldbookSnapshots).getSingle();
    final operationId = failed.modelOperationId!;
    expect(frozen.operationId, operationId);
    final repo = TurnRepository(db);
    final prepared = (await repo.readModelOperation(sid, 'main', operationId))!;
    expect(prepared.preparedRunId, failed.runId);

    await book('EDITED_GATE_LORE');
    await api.updateChatParams(sid, const ChatParams(temperature: 1.8));
    await workspace.refreshIsolationStatus();
    expect(workspace.setupIssue, isNull);
    expect(workspace.pendingFirstGeneration, isTrue);
    expect(workspace.chat!.state.feedback?.action, '重试');
    await workspace.send();

    final retry = gateway.requests.last;
    expect(gateway.requests, hasLength(2));
    expect(retry.userAlreadySaved, isTrue);
    expect(retry.savedUserMessageId, saved.messageId);
    expect(retry.modelOperationId, operationId);
    expect(retry.modelRetryRunId, failed.runId);
    final committed = gateway.results.last;
    expect(committed.outcome, ChatTurnOutcome.committed,
        reason: committed.error);
    expect(committed.modelOperationId, operationId);
    expect(committed.runId, isNot(failed.runId));
    expect(calls, hasLength(2));
    expect(calls.last.path, calls.first.path);
    expect(calls.last.body, calls.first.body);
    expect(
        await db.select(db.generationWorldbookSnapshots).getSingle(), frozen);
    final journal = (await repo.readModelOperation(sid, 'main', operationId))!;
    expect(journal.snapshot, prepared.snapshot);
    expect(journal.committedRunId, committed.runId);
    expect(workspace.pendingFirstGeneration, isFalse);
    final messages = await api.getMessages(sid);
    expect(messages.map((m) => m.content),
        ['Opening', saved.content, 'The gate is open.']);
    expect(messages.where((m) => m.isUser).single.messageId, saved.messageId);
  });

  for (final configured in [true, false]) {
    test('all creation commands preserve history with configured=$configured',
        () async {
      if (configured) register('mock', 'registered');
      final a = await card(api, 'A');
      final b = await card(api, 'B');
      final novel = await api.createNovel(name: 'Novel', data: {});
      final owner = await card(api, 'Novel owner', novelId: novel);
      final scenario = await api.saveScenario(name: 'Scenario', data: {
        'version': 1,
        'cards': [
          {'name': 'Scenario owner'}
        ],
      });
      final book = await api.saveWorldbook(name: 'Mounted', entries: []);
      final basic = await api
          .createSession(mode: 'single', memberIds: [a], worldbookIds: [book]);
      final group = await api.createGroupSession(memberIds: [a, b]);
      final game = await api.startGameChat(
          operationId: 'saved-first',
          cardId: a,
          opening: GameChatOpening.firstMes('Saved opening'),
          initialUserMessage: 'Saved player message');
      await api.updateSessionWorldbookIds(game.sessionId, [book]);
      final snapshot = await api.groupSourceSnapshot(game.sessionId);
      final invite = (await api.listGroupInviteCards(game.sessionId))
          .singleWhere((entry) => entry.id == b);
      final derived = await api.createGroupFromSingle(
          operationId: 'group-replay',
          sourceSessionId: game.sessionId,
          sourceStoryLineId: snapshot.line,
          sourceRevisions: snapshot.revisions,
          sourceHistoryToken: snapshot.historyToken,
          invitedRevisions: {b: invite.revision},
          historyMode: GroupHistoryMode.continueCurrent);
      final imported = await api.createSessionFromScenario(scenario);
      final novelChat = await api.createSessionFromNovel(novel,
          opening: GameChatOpening.firstMes('Novel opening'),
          openingCardId: owner);
      expect(
          (await GenerationWorldbookScope.resolve(db, derived.sessionId))
              .sessionWorldbookIds,
          {book});
      expect((await api.getMessages(novelChat.sessionId)).single.content,
          'Novel opening');
      expect((await api.getMessages(game.sessionId)).map((m) => m.content),
          ['Saved opening', 'Saved player message']);
      expect((await api.getMessages(derived.sessionId)).map((m) => m.content),
          ['Saved opening', 'Saved player message']);
      final pending =
          (await api.pendingFirstGameReply(game.sessionId, 'main'))!;
      final ids = [
        (basic.id, [a]),
        (group.id, [a, b]),
        (game.sessionId, [a]),
        (derived.sessionId, derived.memberIds),
        (imported.sessionId, imported.memberIds),
        (novelChat.sessionId, [owner]),
      ];
      if (!configured) {
        expect(await db.select(db.characterAgentBindings).get(), isEmpty);
        expect(await db.select(db.characterAgentStates).get(), isEmpty);
        for (final (sid, _) in ids) {
          expect((await api.getChatIsolation(sid, 'main')).strict, isTrue);
          final blocked = await generate(api, sid,
              saved: sid == game.sessionId ? pending.content : null,
              savedId: sid == game.sessionId ? pending.messageId : null);
          expect(blocked.errorCode, 'model_id');
        }
        register('mock', 'registered');
      } else {
        for (final (sid, members) in ids) {
          await expectReady(sid, members);
        }
      }
      for (final (sid, _) in ids) {
        final result = await generate(api, sid,
            saved: sid == game.sessionId ? pending.content : null,
            savedId: sid == game.sessionId ? pending.messageId : null);
        expect(result.outcome, ChatTurnOutcome.committed, reason: result.error);
        expect(result.strict, isTrue);
        final messages = await api.getMessages(sid);
        expect(messages.where((m) => m.isUser),
            hasLength(sid == derived.sessionId ? 2 : 1));
        final stored = await (db.select(db.messages)
              ..where((t) => t.id.equals(messages.last.messageId!)))
            .getSingle();
        expect(jsonDecode(stored.provenance!)['output_publication_policy'],
            'quarantine_on_hit');
      }
      expect(await api.pendingFirstGameReply(game.sessionId, 'main'), isNull);
      final bindings = await db.select(db.characterAgentBindings).get();
      settings.clear();
      expect(
          (await api.startGameChat(
                  operationId: 'saved-first',
                  cardId: a,
                  opening: GameChatOpening.firstMes('Saved opening'),
                  initialUserMessage: 'Saved player message'))
              .reused,
          isTrue);
      expect(await db.select(db.characterAgentBindings).get(), bindings);
    });
  }

  test('fixed-card rebind and story switch preserve valid proofs and backup',
      () async {
    register('mock', 'registered');
    final a = await card(api, 'Original');
    final sid = (await api.createSession(mode: 'single', memberIds: [a])).id;
    final side = await api.createStoryLineInSession(sid, 'Side');
    await expectReady(sid, [a], line: side);
    await api.switchStoryLineInSession(sid, side);
    await api.switchStoryLineInSession(sid, 'main');
    await api.switchStoryLineInSession(sid, side);
    await expectReady(sid, [a], line: side);
    expect(jsonDecode(await api.exportAll())['character_agent_states'],
        hasLength(2));
    final old = (await api.getSessionBindings(sid))[a]!;
    await api.updateCard(a, {'name': 'Revised'});
    final revision =
        (await db.select(db.characterCards).getSingle()).currentRevisionId!;
    await api.upgradeSessionCard(sid, a,
        expectedRevisionId: old, targetRevisionId: revision);
    final scope = (sessionId: sid, storyLineId: side, characterId: a);
    final base = await api.inspectAgentBinding(scope);
    expect(base.stateIssue?.code, 'strict_binding_changed');
    final proposal = await api.previewAgentBindingChange(base,
        action: AgentBindingAction.edit);
    final rebound = await api.confirmAgentBindingChange(proposal,
        authorizePrivateContext: true);
    expect(rebound.binding!.cardRevisionId, revision);
    expect(rebound.stateIssue, isNotNull);
    await api.confirmAgentStateVerification(
        await api.previewAgentStateVerification(scope),
        disposeLegacyMemory: false);
    await expectReady(sid, [a], line: side);
  });

  test('capture of an invalid worldbook reaches the gateway as a repair code',
      () async {
    register('mock', 'registered');
    final a = await card(api, 'Owner');
    final sid = (await api.createSession(mode: 'single', memberIds: [a])).id;
    await api.updateSessionWorldbookIds(sid, ['missing-worldbook']);
    final result = await generate(api, sid);
    expect(result.errorCode, 'worldbook_scope_invalid');
    expect(result.outcome, ChatTurnOutcome.failed);
    expect(await api.getMessages(sid), isEmpty);
  });

  test('legacy retained decision survives a physical close and reopen',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('muse-isolation-retain-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/keep.sqlite');
    final initial = AppDatabase.forTesting(NativeDatabase(file));
    final legacy = legacyChatApi(initial);
    final old = ApiClient.forDatabase(initial);
    final a = await card(legacy, 'Legacy retained owner');
    final sid = (await legacy.createSession(mode: 'single', memberIds: [a])).id;
    final pending = await old.getChatIsolation(sid, 'main');
    expect(pending.shouldAsk, isTrue);
    await old.retainLegacyChat(sid, pending.revision);
    await initial.close();
    final reopened = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(reopened.close);
    final retained =
        await ApiClient.forDatabase(reopened).getChatIsolation(sid, 'main');
    expect((
      retained.strict,
      retained.shouldAsk,
      retained.canUpgrade,
      retained.revision
    ), (
      false,
      false,
      true,
      pending.revision + 1
    ));
  });

  test('legacy decision, atomic upgrade, draft identity and pending story line',
      () async {
    register('mock', 'registered');
    final a = await card(api, 'A');
    const sid = 'old-session';
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
        id: sid,
        memberIds: Value(jsonEncode([a])),
        modelOverride: const Value('mock:registered'),
        memory: const Value('shared notes')));
    final line = await api.createStoryLineInSession(sid, 'Other');
    for (final id in ['main', line]) {
      await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: id,
          sessionId: sid,
          storyLineId: Value(id),
          content: const Value('old recollection')));
    }
    final identity = await ChatRecoveryIdentity(db).formal(sid, 'main');
    final before = (await db.select(db.conversations).getSingle());
    expect((await api.getChatIsolation(sid, 'main')).shouldAsk, isTrue);
    await api.retainLegacyChat(sid, before.isolationRevision);
    final reopenedApi = ApiClient.forDatabase(db);
    final retained = await reopenedApi.getChatIsolation(sid, 'main');
    expect(retained.shouldAsk, isFalse);
    expect(retained.canUpgrade, isTrue);
    final snapshot = await db.select(db.conversations).getSingle();
    final plan = await reopenedApi.previewSessionIsolationUpgrade(sid, 'main',
        legacyModelDecision: SessionModelOverrideAction.adoptLegacy);
    expect(plan.archivesSharedMemory, isTrue);
    expect(plan.legacyMemoryCount, 1);
    expect(plan.pendingLineCount, 1);
    expect(await db.select(db.conversations).getSingle(), snapshot);
    await expectLater(
        reopenedApi.confirmSessionIsolationUpgrade(plan,
            ownsWorkspace: () => false),
        throwsA(isA<AgentBindingException>()));
    expect(await db.select(db.conversations).getSingle(), snapshot);
    await reopenedApi.confirmSessionIsolationUpgrade(plan);
    expect(await ChatRecoveryIdentity(db).formal(sid, 'main'), identity);
    final current = await db.select(db.conversations).getSingle();
    expect((
      current.isolationMode,
      current.memoryScope,
      current.memory,
      current.archivedLegacyMemory
    ), (
      'strict',
      'independent',
      null,
      'shared notes'
    ));
    expect(await readUnarchivedLegacyAgentMemories(db, sid, 'main'), isEmpty);
    expect(
        (await api.inspectSessionModelOverrides(sid, 'main'))
            .byCharacter[a]!
            .modelId,
        'mock:registered');
    await api.switchStoryLineInSession(sid, line);
    expect((await generate(api, sid, line: line)).errorCode,
        'strict_line_pending');
    final side = await api.previewSessionIsolationUpgrade(sid, line,
        legacyModelDecision: SessionModelOverrideAction.dismissLegacy);
    await api.confirmSessionIsolationUpgrade(side);
    expect(await readUnarchivedLegacyAgentMemories(db, sid, line), isEmpty);
    await expectReady(sid, [a], line: line);
    await expectLater(
        db.customStatement(
            "UPDATE conversations SET isolation_mode = 'legacy' WHERE id = ?",
            [sid]),
        throwsA(isA<sqlite.SqliteException>()));
  });

  for (final package in [false, true]) {
    test(
        'backup restores strict readable state and requires local verification package=$package',
        () async {
      register('mock', 'registered');
      final directory =
          await Directory.systemTemp.createTemp('muse-isolation-backup-');
      addTearDown(() => directory.delete(recursive: true));
      final source = ApiClient.forDatabase(db,
          cardArtStore: CardArtStore('${directory.path}/source'));
      final owner = await card(source, 'Backup owner');
      final receipt = await source.startGameChat(
          operationId: 'resume-after-restart',
          cardId: owner,
          opening: GameChatOpening.firstMes('Opening'),
          initialUserMessage: 'Already saved');
      final sid = receipt.sessionId;
      final encoded = package
          ? await source.exportPortableBackup()
          : await source.exportAll();
      final raw = jsonDecode(encoded) as Map;
      expect(package ? raw['packageVersion'] : raw['formatVersion'],
          package ? 1 : 6);
      final file = File('${directory.path}/target.sqlite');
      var target = AppDatabase.forTesting(NativeDatabase(file));
      settings.clear();
      try {
        final client = ApiClient.forDatabase(target,
            cardArtStore: CardArtStore('${directory.path}/target'));
        await client.importBackupFile(encoded,
            operationId: 'local-route-restore');
        expect((await client.getChatIsolation(sid, 'main')).localRoutesPending,
            isTrue);
        expect(
            (await generate(client, sid)).errorCode, 'strict_route_unverified');
        await expectLater(client.verifyRestoredChatRoutes(sid, 'main'),
            throwsA(isA<AgentBindingException>()));
      } finally {
        await target.close();
      }
      register('mock', 'registered');
      target = AppDatabase.forTesting(NativeDatabase(file));
      try {
        final client = ApiClient.forDatabase(target);
        expect(
            (await generate(client, sid)).errorCode, 'strict_route_unverified');
        final workspace = await ChatWorkspace.open(client, sid, [owner],
            versionHistory: MessageVersionHistory(target));
        try {
          expect(workspace.pendingFirstGeneration, isTrue);
          expect(workspace.canConfigure, isTrue);
          workspace.updateDraft('Unrelated draft');
          await client.verifyRestoredChatRoutes(sid, 'main');
          await workspace.refreshIsolationStatus();
          expect(
              await target.customSelect('SELECT run_id FROM turn_runs').get(),
              isEmpty);
          await workspace.send();
          expect(workspace.pendingFirstGeneration, isFalse);
          expect(workspace.draft, 'Unrelated draft');
          expect(
              (await client.getMessages(sid))
                  .where((m) => m.isUser)
                  .single
                  .content,
              'Already saved');
        } finally {
          workspace.dispose();
        }
      } finally {
        await target.close();
      }
    });
  }

  for (final from in [17, 25]) {
    test('physical v$from upgrades to v30 while retaining the old history',
        () async {
      final directory =
          await Directory.systemTemp.createTemp('muse-isolation-physical-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/old.sqlite');
      final seed = AppDatabase.forTesting(NativeDatabase(file));
      final client = legacyChatApi(seed);
      final owner = await card(client, 'Historical card');
      final sid =
          (await client.createSession(mode: 'single', memberIds: [owner])).id;
      await seed.into(seed.messages).insert(MessagesCompanion.insert(
          id: 'known-old-message',
          sessionId: sid,
          role: 'user',
          content: const Value('old text')));
      await seed.close();
      final old = sqlite.sqlite3.open(file.path);
      try {
        for (final statement in removeV26MemorySchema) {
          old.execute(statement);
        }
        if (from == 17) {
          for (final table in [
            'writing_drafts',
            'writing_workspaces',
            'writing_card_sources',
            'writing_agent_sessions',
            'writing_agent_messages',
            'writing_agent_requests',
            'writing_agent_proposals',
            'deleted_chapter_sources',
            'generation_worldbook_snapshots',
          ]) {
            old.execute('DROP TABLE $table');
          }
          old.execute('ALTER TABLE conversations DROP COLUMN member_revisions');
          old.execute('ALTER TABLE conversations DROP COLUMN memory_scope');
          old.execute(
              'ALTER TABLE conversations DROP COLUMN worldbook_source_policy');
          old.execute(
              'ALTER TABLE card_revisions DROP COLUMN character_book_worldbook_id');
          old.execute('ALTER TABLE worldbooks DROP COLUMN recursive_scanning');
        }
        old.userVersion = from;
      } finally {
        old.dispose();
      }
      final current = AppDatabase.forTesting(NativeDatabase(file));
      try {
        expect(
            (await current.customSelect('PRAGMA user_version').getSingle())
                .read<int>('user_version'),
            30);
        final session = await current.select(current.conversations).getSingle();
        expect((
          session.isolationMode,
          session.isolationDecision,
          session.isolationRevision
        ), (
          'legacy',
          'pending',
          0
        ));
        expect(
            (await ApiClient.forDatabase(current).getSessionBindings(sid))
                .keys
                .single,
            owner);
        expect((await current.select(current.messages).getSingle()).content,
            'old text');
      } finally {
        await current.close();
      }
    });
  }

  test('a second SQLite connection cannot publish a legacy reply after upgrade',
      () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final directory =
        await Directory.systemTemp.createTemp('muse-isolation-race-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/race.sqlite');
    AppDatabase open() =>
        AppDatabase.forTesting(NativeDatabase.createInBackground(file,
            setup: (sql) => sql.execute('PRAGMA busy_timeout = 4000')));
    final producer = open(), upgrader = open();
    addTearDown(producer.close);
    addTearDown(upgrader.close);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    register('wire', 'race', baseUrl: 'http://127.0.0.1:${server.port}/v1');
    final started = Completer<HttpRequest>();
    server.listen((request) async {
      await request.drain<void>();
      if (!started.isCompleted) started.complete(request);
    });
    final legacy = legacyChatApi(producer);
    final a = await card(legacy, 'Running legacy');
    final sid = (await legacy.createSession(mode: 'single', memberIds: [a])).id;
    final ongoing = generate(legacy, sid);
    final request = await started.future.timeout(const Duration(seconds: 8));
    final migration = ApiClient.forDatabase(upgrader);
    await migration.confirmSessionIsolationUpgrade(
        await migration.previewSessionIsolationUpgrade(sid, 'main'));
    request.response.headers.contentType = ContentType('text', 'event-stream');
    request.response
      ..write('data: {"choices":[{"delta":{"content":"late reply"}}]}\n\n')
      ..write('data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n')
      ..write('data: [DONE]\n\n');
    await request.response.close();
    final result = await ongoing;
    expect(result.errorCode, 'session_isolation_changed');
    expect((await migration.getMessages(sid)).map((message) => message.content),
        ['Open the stone gate.']);
    await requireStrictAgentReady(upgrader, sid, 'main', a);
  });
}
