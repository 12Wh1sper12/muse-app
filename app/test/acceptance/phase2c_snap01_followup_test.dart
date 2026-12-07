import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import '../support/session_isolation_fixture.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/backup_transfer.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/chat/worldbook_snapshot.dart';
import 'package:muse_app/core/chat/strict_turn_models.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/agent_binding.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/llm/chat_params.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_model_snapshot.dart';
import 'package:muse_app/core/turn_snapshot.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';

typedef _Wire = ({
  String path,
  String? authorization,
  Map<String, dynamic> body
});
typedef _Reply = ({String content, String finish, bool disconnect});

_Reply _reply(
        [String content = 'A complete synthetic reply.',
        String finish = 'stop']) =>
    (content: content, finish: finish, disconnect: false);

class _Fixture {
  AppDatabase db;
  _Fixture({AppDatabase? database})
      : db = database ?? AppDatabase.forTesting(NativeDatabase.memory());
  String line = 'main';
  final calls = <_Wire>[];
  final settings = <String, String>{};
  final reads = <String, int>{};
  bool allowed = true;
  late final Directory art;
  late final ApiClient api = ApiClient.forDatabase(db,
      cardArtStore: CardArtStore(art.path),
      strictSessionAllowed: (id) => allowed && id == session);
  late final gateway = ApiChatGateway(api);
  late final repository = TurnRepository(db);
  late final HttpServer server;
  late final List<String> owners;
  late final String session;
  FutureOr<_Reply> Function(_Wire)? onCall;
  String? Function(String key, int ordinal)? onRead;

  Future<void> initialize(
      {bool group = false,
      bool probability = false,
      bool nonMain = false}) async {
    art = await Directory.systemTemp.createTemp('snap-art-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await server.close(force: true);
      HttpOverrides.global = previousOverrides;
      await db.close();
      await art.delete(recursive: true);
    });
    server.listen((request) async {
      try {
        final call = (
          path: request.uri.path,
          authorization: request.headers.value(HttpHeaders.authorizationHeader),
          body: jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>,
        );
        calls.add(call);
        final reply = await onCall?.call(call) ?? _reply();
        if (reply.disconnect) {
          final socket =
              await request.response.detachSocket(writeHeaders: false);
          socket.destroy();
          return;
        }
        request.response.headers.contentType =
            ContentType('text', 'event-stream');
        request.response.write(
          'data: {"choices":[{"delta":{"content":${jsonEncode(reply.content)}}}]}\n\n'
          'data: {"choices":[{"delta":{},"finish_reason":"${reply.finish}"}]}\n\n'
          'data: [DONE]\n\n',
        );
        await request.response.close();
      } on SocketException {
        // The cancellation test closes the peer while the handler is active.
      } on HttpException {
        // The cancellation test closes the peer while the handler is active.
      }
    });
    settings.addAll({
      'api_key_deepseek': 'fixture-key-a',
      'api_key_ark': 'fixture-key-b',
      'base_url_deepseek': url('a'),
      'base_url_ark': url('b'),
      'default_model': 'mock:global-choice',
      'global_llm_params': '{"temperature":0.71,"max_tokens":699}',
      'model_entries': jsonEncode([
        {
          'id': 'deepseek:alpha',
          'provider': 'deepseek',
          'model': 'alpha',
          'enabled': true
        },
        {'id': 'ark:beta', 'provider': 'ark', 'model': 'beta', 'enabled': true},
        {
          'id': 'deepseek:gamma',
          'provider': 'deepseek',
          'model': 'gamma',
          'enabled': true,
        },
      ]),
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      final key = (call.arguments as Map)['key'] as String;
      final ordinal =
          reads.update(key, (value) => value + 1, ifAbsent: () => 1);
      return onRead?.call(key, ordinal) ?? settings[key];
    });
    owners = [
      (await api.createCard({
        'name': 'Alpha',
        'description': 'ALPHA_PRIVATE_CARD_MARKER',
        if (probability)
          'character_book': {
            'entries': [
              for (var i = 0; i < 8; i++)
                {
                  'uid': 'chance-$i',
                  'keys': ['harbor'],
                  'probability': 50,
                  'content': 'CHANCE_LORE_$i'
                },
            ]
          },
      }))['id'] as String,
      if (group) (await api.createCard({'name': 'Beta'}))['id'] as String,
    ];
    session = (await legacyChatApi(db).createSession(
            mode: group ? 'group' : 'single',
            memberIds: owners,
            speakerStrategy: 'all'))
        .id;
    if (nonMain) {
      line = await legacyChatApi(db).createStoryLineInSession(session, 'Recovery branch');
      await api.switchStoryLineInSession(session, line);
    }
    await markFixtureStrict(db, session);
    for (final (index, owner) in owners.indexed) {
      final scope = (sessionId: session, storyLineId: line, characterId: owner);
      final proposal = await api.previewAgentBindingChange(
        await api.inspectAgentBinding(scope),
        action: AgentBindingAction.initialize,
        modelId: index == 0 ? 'deepseek:alpha' : 'ark:beta',
        sampling: index == 0
            ? {
                'temperature': 0.25,
                'top_p': 0.67,
                'max_tokens': 900,
                'frequency_penalty': 0.1
              }
            : {
                'temperature': 1.15,
                'top_p': 0.94,
                'max_tokens': 1300,
                'presence_penalty': 0.2
              },
      );
      await api.confirmAgentBindingChange(proposal,
          authorizePrivateContext: true);
    }
    await trustCurrentHistory();
  }

  String url(String route) => 'http://127.0.0.1:${server.port}/$route/v1';

  Future<void> trustCurrentHistory() async {
    final history = await readEffectiveHistoryState(db, session, line);
    for (final owner in owners) {
      final authorization =
          (await readFixedAgentAuthorization(db, session, line, owner))!;
      await db
          .into(db.characterAgentStates)
          .insertOnConflictUpdate(CharacterAgentStatesCompanion.insert(
            sessionId: session,
            storyLineId: line,
            characterId: owner,
            stateJson: const Value('{"trusted":"SYNTHETIC_PRIVATE_STATE"}'),
            authorizationDigest:
                Value(fixedAgentAuthorizationDigest(authorization)),
            effectiveHistoryRevision: Value(history.revision),
            effectiveHistoryDigest: Value(history.digest),
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ));
    }
  }

  Future<ChatController> controller(
      {void Function(ChatTurnResult)? onTerminal}) async {
    final controller = ChatController(
        gateway: gateway,
        sessionId: session,
        memberIds: owners,
        group: owners.length > 1,
        requiresSpeakerSelection: false,
        afterTurn: (result) async => onTerminal?.call(result));
    addTearDown(controller.dispose);
    await controller.initialize();
    return controller;
  }

  Future<ChatTurnRequest> request(String draft,
      {ChatTurnResult? retry, String? onlySpeaker}) async {
    final metadata = await gateway.loadMetadata(session, []);
    return ChatTurnRequest(
        sessionId: session,
        storyLineId: line,
        content: draft,
        cards: metadata.cards,
        memberRevisions: metadata.memberRevisions,
        characterNames: metadata.names,
        coordinator: false,
        speakerOverride: onlySpeaker,
        skipUserSave: onlySpeaker != null,
        modelOperationId: retry?.modelOperationId,
        modelRetryRunId: retry?.runId);
  }

  Future<List<Message>> history() => readEffectiveHistory(db, session, line);

  Future<SessionModelOverrideSettings> overrides() =>
      api.inspectSessionModelOverrides(session, line);

  Future<SessionModelOverrideSettings> changeOverlay(
      SessionModelOverrideAction action,
      {String? owner,
      String? model}) async {
    final proposal = await api.previewSessionModelOverride(await overrides(),
        action: action, characterId: owner, modelId: model);
    await api.confirmSessionModelOverride(proposal);
    return overrides();
  }

  Future<List<QueryRow>> journal() => db
      .customSelect('SELECT * FROM turn_events '
          'WHERE kind IN (\'$turnModelSnapshotKind\',\'$turnModelSnapshotAttemptKind\',\'$turnModelSnapshotCommittedKind\') '
          'ORDER BY rowid')
      .get();
}

Future<void> _book(_Fixture f, [String text = 'OLD_HARBOR_LORE']) =>
    f.api.updateSessionWorldbook(f.session, [
      {
        'uid': 'entry',
        'keys': ['harbor'],
        'constant': true,
        'content': text
      }
    ]);

Future<void> _tamper(_Fixture f, String scenario) async {
  final row = await f.db.select(f.db.generationWorldbookSnapshots).getSingle();
  switch (scenario) {
    case 'missing':
      await f.db.delete(f.db.generationWorldbookSnapshots).go();
      break;
    case 'corrupt':
      await f.db.update(f.db.generationWorldbookSnapshots).write(
          const GenerationWorldbookSnapshotsCompanion(
              payloadJson: Value('{broken')));
      break;
    case 'digest':
      await f.db.update(f.db.generationWorldbookSnapshots).write(
          const GenerationWorldbookSnapshotsCompanion(
              digest: Value('invalid')));
      break;
    case 'forged_source':
    case 'forged_scan':
      final manifest = jsonDecode(row.sourceManifest) as Map<String, dynamic>;
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      if (scenario == 'forged_source') {
        payload['scope']['session_embedded_entries'][0]['content'] =
            'FORGED_LORE';
      } else {
        payload['session_scan']['matched'][0]['content'] = 'FORGED_LORE';
      }
      // A valid self-digest alone is not authority: the original journal must bind it.
      final digest = TurnWorldbookSnapshot.envelopeDigest(
          formatVersion: row.formatVersion,
          manifest: manifest,
          payload: payload,
          operationId: row.operationId,
          sessionId: row.sessionId,
          storyLineId: row.storyLineId,
          novelId: row.novelId,
          anchorType: row.anchorType,
          anchorMessageId: row.anchorMessageId,
          anchorVersion: row.anchorVersion);
      await f.db.update(f.db.generationWorldbookSnapshots).write(
          GenerationWorldbookSnapshotsCompanion(
              payloadJson: Value(jsonEncode(payload)), digest: Value(digest)));
      break;
    case 'cross_session':
      await f.db.update(f.db.generationWorldbookSnapshots).write(
          const GenerationWorldbookSnapshotsCompanion(
              sessionId: Value('another-session')));
      break;
    case 'cross_line':
      await f.db.update(f.db.generationWorldbookSnapshots).write(
          const GenerationWorldbookSnapshotsCompanion(
              storyLineId: Value('another-line')));
      break;
    case 'rollout_revoked':
      f.allowed = false;
      break;
    case 'private_authorization_revoked':
      await f.db.update(f.db.characterAgentStates).write(
          const CharacterAgentStatesCompanion(
              authorizationDigest: Value(null)));
      break;
    case 'binding_changed':
      await f.db.customStatement(
          'UPDATE character_agent_bindings SET revision=revision+1');
      break;
    case 'history_changed':
      await f.db.customStatement(
          'UPDATE turn_story_revisions SET revision=revision+1, non_append_revision=non_append_revision+1');
      break;
    case 'route_changed':
      f.settings['base_url_deepseek'] = f.url('changed');
      break;
    case 'entry_disabled':
      await f.api.updateSessionWorldbook(f.session, [
        {
          'uid': 'entry',
          'keys': ['harbor'],
          'constant': true,
          'enabled': false,
          'content': 'OLD_HARBOR_LORE'
        }
      ]);
      break;
  }
}

class _CountedRandom implements Random {
  int calls = 0;
  final bool reject;
  _CountedRandom({this.reject = false});
  @override
  int nextInt(int max) {
    calls++;
    if (reject) throw StateError('retry attempted a fresh probability roll');
    return calls.isOdd ? 0 : max - 1;
  }

  @override
  bool nextBool() => nextInt(2) == 0;
  @override
  double nextDouble() => nextInt(100) / 100;
}

void _evidence(String label, Object? data) =>
    debugPrintSynchronously('$label ${jsonEncode(data)}');

void main() {
  _round2ReviewTests();
  _round2Matrix();
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'SNAP-01 original operation recovers OLD after content edit and new operation uses NEW',
      () async {
    final f = _Fixture();
    await f.initialize(probability: true);
    Future<void> book(String text) => f.api.updateSessionWorldbook(f.session, [
          {
            'uid': 'entry',
            'keys': ['harbor'],
            'constant': true,
            'content': text
          }
        ]);
    await book('OLD_HARBOR_LORE');
    final outcomes = <ChatTurnResult>[];
    final chat = await f.controller(onTerminal: outcomes.add);
    f.onCall = (_) => _reply('');
    chat.updateDraft('At the harbor');
    await chat.send();
    expect(outcomes.single.outcome, ChatTurnOutcome.failed);
    expect(jsonEncode(f.calls.single.body), contains('OLD_HARBOR_LORE'));
    final recoveryBefore =
        await f.db.select(f.db.generationWorldbookSnapshots).getSingle();
    final frozenPayload = jsonDecode(recoveryBefore.payloadJson) as Map;
    final explains =
        frozenPayload['character_scans'][f.owners.single]['explains'] as List;
    expect(explains, hasLength(8));
    expect(explains.every((e) => e['probability'] == 50 && e['hit'] is bool),
        isTrue);
    await book('NEW_HARBOR_LORE');
    await f.api.updateChatParams(
        f.session, const ChatParams(temperature: 1.8, maxTokens: 63));
    f.onCall = (_) => _reply();
    await chat.retry();
    expect(outcomes.last.outcome, ChatTurnOutcome.committed);
    expect(outcomes.last.modelOperationId, outcomes.first.modelOperationId);
    expect(outcomes.last.runId, isNot(outcomes.first.runId));
    expect(f.calls, hasLength(2));
    expect(f.calls.last.path, f.calls.first.path);
    expect(canonicalJson(f.calls.last.body), canonicalJson(f.calls.first.body));
    final recoveryAfter =
        await f.db.select(f.db.generationWorldbookSnapshots).getSingle();
    expect(recoveryAfter, recoveryBefore);
    final journal = await f.journal();
    expect(journal, hasLength(3));
    final original =
        decodeTurnModelSnapshot(journal.first.read<String>('payload_json'));
    final digest = turnSnapshotDigest(original);
    expect(
        jsonDecode(journal[1].read<String>('payload_json'))['snapshot_digest'],
        digest);
    _evidence('SNAP_HTTP_JOURNAL', {
      'operation': outcomes.first.modelOperationId,
      'runs': outcomes.map((x) => x.runId).toList(),
      'path': f.calls.last.path,
      'request': f.calls.last.body,
      'snapshot_digest': recoveryAfter.digest,
      'model_digest': digest,
      'probability_results': explains,
      'attempt_reference': jsonDecode(journal[1].read<String>('payload_json')),
    });
    final messages = await f.history();
    final provenance = jsonDecode(messages.last.provenance!) as Map;
    expect(provenance['generation_model_snapshot_digest'], digest);
    expect(provenance['worldbook_explain'], explains);
    for (final result in explains.cast<Map>()) {
      final marker = 'CHANCE_LORE_${result['uid'].toString().split('-').last}';
      expect(jsonEncode(f.calls.last.body).contains(marker), result['hit']);
    }
    expect(
        provenance['generation_operation_id'], outcomes.first.modelOperationId);
    final session = await (f.db.select(f.db.conversations)
          ..where((t) => t.id.equals(f.session)))
        .getSingle();
    expect(session.worldbook, contains('NEW_HARBOR_LORE'));
    await f.trustCurrentHistory();
    chat.updateDraft('Another harbor question');
    await chat.send();
    expect(outcomes.last.outcome, ChatTurnOutcome.committed);
    expect(
        outcomes.last.modelOperationId, isNot(outcomes.first.modelOperationId));
    expect(jsonEncode(f.calls.last.body), contains('NEW_HARBOR_LORE'));
    expect(jsonEncode(f.calls.last.body), isNot(contains('OLD_HARBOR_LORE')));
  });
  for (final scenario in [
    'missing',
    'corrupt',
    'digest',
    'forged_source',
    'forged_scan',
    'cross_session',
    'cross_line',
    'rollout_revoked',
    'private_authorization_revoked',
    'binding_changed',
    'history_changed',
    'route_changed',
    'entry_disabled'
  ]) {
    test('SNAP-01 zero HTTP on $scenario', () async {
      final f = _Fixture();
      await f.initialize();
      await _book(f);
      final outcomes = <ChatTurnResult>[];
      final chat = await f.controller(onTerminal: outcomes.add);
      f.onCall = (_) => _reply('');
      chat.updateDraft('At the harbor');
      await chat.send();
      expect(outcomes.single.outcome, ChatTurnOutcome.failed);
      await _tamper(f, scenario);
      final before = f.calls.length;
      f.onCall = (_) => _reply();
      await chat.retry();
      expect(outcomes.last.outcome, ChatTurnOutcome.failed);
      expect(f.calls.length, before);
      expect(await f.history(), isEmpty);
      expect(
          (await f.journal()).where(
              (r) => r.read<String>('kind') == turnModelSnapshotCommittedKind),
          isEmpty);
      _evidence('SNAP_REJECT', {
        'scenario': scenario,
        'http_added': f.calls.length - before,
        'terminal': outcomes.last.outcome.name,
        'error': outcomes.last.error
      });
    });
  }

  for (final revoke in ['rollout', 'private']) {
    test('SNAP-01 second gate $revoke revoke has no business commit', () async {
      final f = _Fixture();
      await f.initialize();
      await _book(f);
      final before = await f.db.select(f.db.conversations).getSingle();
      final revisions = await readHistoryRevisions(f.db, f.session, f.line);
      f.onCall = (_) async {
        if (revoke == 'rollout') {
          f.allowed = false;
        } else {
          await f.db.update(f.db.characterAgentStates).write(
              const CharacterAgentStatesCompanion(
                  authorizationDigest: Value(null)));
        }
        return _reply();
      };
      final result = await f.gateway.generate(
          await f.request('At the harbor'), ChatCancellation(), (_) {});
      expect(result.outcome, ChatTurnOutcome.failed);
      expect(f.calls, hasLength(1));
      expect(await f.history(), isEmpty);
      expect(await f.db.select(f.db.conversations).getSingle(), before);
      expect(await readHistoryRevisions(f.db, f.session, f.line), revisions);
      expect(await f.db.select(f.db.memories).get(), isEmpty);
      expect(
          await f.db.customSelect('SELECT * FROM turn_effects').get(), isEmpty);
      expect(await f.db.select(f.db.generationWorldbookSnapshots).get(),
          hasLength(1));
      expect((await f.journal()).map((r) => r.read<String>('kind')),
          [turnModelSnapshotKind]);
    });
  }

  test(
      'SNAP-01 mounted book content edits recover OLD without overwriting NEW; unmount rejects',
      () async {
    final f = _Fixture();
    await f.initialize();
    final id = await f.api.saveWorldbook(name: 'Synthetic harbor', entries: [
      {
        'uid': 'entry',
        'keys': ['harbor'],
        'constant': true,
        'content': 'OLD_HARBOR_LORE'
      }
    ]);
    await f.api.updateSessionWorldbookIds(f.session, [id]);
    final outcomes = <ChatTurnResult>[];
    final chat = await f.controller(onTerminal: outcomes.add);
    f.onCall = (_) => _reply('');
    chat.updateDraft('At the harbor');
    await chat.send();
    await (f.db.update(f.db.worldbooks)..where((t) => t.id.equals(id)))
        .write(WorldbooksCompanion(
            entries: Value(jsonEncode([
      {
        'uid': 'entry',
        'keys': ['harbor'],
        'constant': true,
        'content': 'NEW_HARBOR_LORE'
      }
    ]))));
    await chat.retry();
    expect(f.calls, hasLength(2));
    expect(jsonEncode(f.calls.last.body), contains('OLD_HARBOR_LORE'));
    await f.api.updateSessionWorldbookIds(f.session, []);
    f.onCall = (_) => _reply();
    await chat.retry();
    expect(f.calls, hasLength(2));
    expect(outcomes.last.outcome, ChatTurnOutcome.failed);
    await f.api.updateSessionWorldbookIds(f.session, [id]);
    await chat.retry();
    expect(outcomes.last.outcome, ChatTurnOutcome.committed);
    expect(jsonEncode(f.calls.last.body), contains('OLD_HARBOR_LORE'));
    expect((await f.db.select(f.db.worldbooks).getSingle()).entries,
        contains('NEW_HARBOR_LORE'));
  });

  test(
      'SNAP-01 file reopen verifies evidence but does not mint retry authority',
      () async {
    final temp = await Directory.systemTemp.createTemp('snap-reopen-');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/recovery.sqlite');
    final f = _Fixture(database: AppDatabase.forTesting(NativeDatabase(file)));
    await f.initialize();
    await _book(f);
    f.onCall = (_) => _reply('');
    final request = await f.request('At the harbor');
    final failed =
        await f.gateway.generate(request, ChatCancellation(), (_) {});
    await _book(f, 'NEW_HARBOR_LORE');
    final original =
        await f.db.select(f.db.generationWorldbookSnapshots).getSingle();
    final retryRequest = await f.request('At the harbor', retry: failed);
    await f.db.close();
    f.db = AppDatabase.forTesting(NativeDatabase(file));
    final session = await f.db.select(f.db.conversations).getSingle();
    final recovery = await TurnWorldbookSnapshot.recover(f.db,
        sessionId: f.session,
        storyLineId: f.line,
        expectedNovelId: null,
        expectedBindings: activeBindings(session),
        operationId: failed.modelOperationId);
    final journal = (await TurnRepository(f.db)
        .readModelOperation(f.session, f.line, failed.modelOperationId!))!;
    expect(recovery.digest, original.digest);
    expect(
        strictWorldbookSourceDigest(
            recovery.buildScope(), session.worldbookState),
        journal.snapshot['worldbook_source_digest']);
    expect(strictWorldbookScanDigest(recovery),
        journal.snapshot['worldbook_scan_digest']);
    final fresh = ApiChatGateway(ApiClient.forDatabase(f.db,
        cardArtStore: CardArtStore(f.art.path),
        strictSessionAllowed: (id) => id == f.session));
    final readback = await fresh.reconcile(request, failed);
    expect(readback.outcome, ChatTurnOutcome.failed);
    expect(readback.retrySafe, isFalse);
    final result =
        await fresh.generate(retryRequest, ChatCancellation(), (_) {});
    expect(result.retrySafe, isFalse);
    expect(f.calls, hasLength(1));
    expect(session.worldbook, contains('NEW_HARBOR_LORE'));
  });

  test(
      'SNAP-01 failed-attempt JSON and portable evidence round trips remain historical and clean up',
      () async {
    final temp = await Directory.systemTemp.createTemp('snap-transfer-');
    addTearDown(() => temp.delete(recursive: true));
    final f = _Fixture();
    await f.initialize(nonMain: true);
    await _book(f);
    f.onCall = (_) => _reply('');
    final first = await f.gateway
        .generate(await f.request('At the harbor'), ChatCancellation(), (_) {});
    final last = await f.gateway.generate(
        await f.request('At the harbor', retry: first),
        ChatCancellation(),
        (_) {});
    expect(last.outcome, ChatTurnOutcome.failed);
    expect(await f.journal(), hasLength(2));
    final snapshot =
        await f.db.select(f.db.generationWorldbookSnapshots).getSingle();
    final json = await f.api.exportAll();
    final package = await BackupTransfer(f.api).exportPackage();
    expect((
      jsonDecode(json)['formatVersion'],
      jsonDecode(json)['physicalSchemaVersion']
    ), (
      6,
      30
    ));
    for (final pair in [('json', json), ('portable', package)]) {
      final target = AppDatabase.forTesting(
          NativeDatabase(File('${temp.path}/${pair.$1}.sqlite')));
      try {
        final api = ApiClient.forDatabase(target,
            strictSessionAllowed: (id) => id == f.session,
            cardArtStore: CardArtStore('${temp.path}/${pair.$1}-art'));
        await api.importBackupFile(pair.$2, operationId: 'snap-${pair.$1}');
        expect(
            await target
                .select(target.generationWorldbookSnapshots)
                .getSingle(),
            snapshot);
        final op = (await TurnRepository(target)
            .readModelOperation(f.session, f.line, last.modelOperationId!))!;
        expect(op.committedRunId, isNull);
        expect(
            (await TurnRepository(target).getRun(op.preparedRunId))!.errorCode,
            'backup_model_operation_historical');
        final before = f.calls.length;
        final gateway = ApiChatGateway(api);
        final result = await gateway.generate(
            await f.request('At the harbor', retry: last),
            ChatCancellation(),
            (_) {});
        expect(result.retrySafe, isFalse);
        expect(f.calls.length, before);
        if (pair.$1 == 'json') {
          await api.deleteStoryLineInSession(f.session, f.line);
          expect(await target.select(target.generationWorldbookSnapshots).get(),
              isEmpty);
          expect(
              await TurnRepository(target).readModelOperation(
                  f.session, f.line, last.modelOperationId!),
              isNull);
        }
        await api.deleteSession(f.session);
        expect(await target.select(target.generationWorldbookSnapshots).get(),
            isEmpty);
        expect(
            await target.select(target.characterAgentBindings).get(), isEmpty);
        expect(
            await TurnRepository(target)
                .readModelOperation(f.session, f.line, last.modelOperationId!),
            isNull);
      } finally {
        await target.close();
      }
    }
  });
  for (final table in ['turn_events', 'generation_worldbook_snapshots']) {
    test('SNAP-01 pre-send $table failure rolls back both evidence and journal',
        () async {
      final f = _Fixture();
      await f.initialize();
      await _book(f);
      final predicate =
          table == 'turn_events' ? "WHEN NEW.kind='turn_model_snapshot' " : '';
      await f.db.customStatement(
          "CREATE TRIGGER synthetic_prepare_failure BEFORE INSERT ON $table "
          "$predicate BEGIN SELECT RAISE(ABORT,'synthetic evidence failure'); END");
      final result = await f.gateway.generate(
          await f.request('At the harbor'), ChatCancellation(), (_) {});
      expect(result.outcome, ChatTurnOutcome.failed);
      expect(f.calls, isEmpty);
      expect(await f.journal(), isEmpty);
      expect(
          await f.db.select(f.db.generationWorldbookSnapshots).get(), isEmpty);
      expect(await f.history(), isEmpty);
    });
  }

  test(
      'SNAP-01 confirmed cancellation followed by active send reads NEW operation',
      () async {
    final f = _Fixture();
    await f.initialize();
    await _book(f);
    final outcomes = <ChatTurnResult>[];
    final chat = await f.controller(onTerminal: outcomes.add);
    f.onCall = (_) {
      chat.stop();
      return _reply();
    };
    chat.updateDraft('At the harbor');
    await chat.send();
    expect(outcomes.single.outcome, ChatTurnOutcome.cancelled);
    expect(await f.history(), isEmpty);
    expect(jsonEncode(f.calls.single.body), contains('OLD_HARBOR_LORE'));
    await _book(f, 'NEW_HARBOR_LORE');
    f.onCall = (_) => _reply();
    await chat.send();
    expect(outcomes.last.outcome, ChatTurnOutcome.committed);
    expect(
        outcomes.last.modelOperationId, isNot(outcomes.first.modelOperationId));
    expect(f.calls, hasLength(2));
    expect(jsonEncode(f.calls.last.body), contains('NEW_HARBOR_LORE'));
    expect(jsonEncode(f.calls.last.body), isNot(contains('OLD_HARBOR_LORE')));
    final journal = await f.journal();
    final requests = f.calls.length;
    final result = await f.gateway.reconcile(
        await f.request('At the harbor'),
        ChatTurnResult(
            outcome: ChatTurnOutcome.unknown,
            strict: true,
            runId: outcomes.last.runId,
            modelOperationId: outcomes.last.modelOperationId));
    expect(result.outcome, ChatTurnOutcome.committed);
    expect(f.calls.length, requests);
    expect((await f.journal()).map((r) => r.data), journal.map((r) => r.data));
  });

  test(
      'SNAP-01 explicit core retry after file reopen consumes zero new dice rolls',
      () async {
    final temp = await Directory.systemTemp.createTemp('snap-dice-');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/recovery.sqlite');
    final f = _Fixture(database: AppDatabase.forTesting(NativeDatabase(file)));
    await f.initialize(probability: true);
    await _book(f);
    final metadata = await f.gateway.loadMetadata(f.session, []);
    final firstRandom = _CountedRandom();
    f.onCall = (_) => _reply('');
    await handleUser(f.db,
        sessionId: f.session,
        content: 'At the harbor',
        cards: metadata.cards,
        characterNames: metadata.names,
        runId: 'dice-first',
        attemptId: 'dice-first-attempt',
        turnCoordinator: TurnCoordinator(
            repository: TurnRepository(f.db), ownerId: 'synthetic-owner'),
        strictSessionAllowed: (_) => true,
        strictModels: StrictTurnModels(
            'dice-operation', AgentBindingService(f.db, (_) => true)),
        worldbookRandom: firstRandom);
    expect((await TurnRepository(f.db).getRun('dice-first'))!.phase,
        TurnRunPhase.failed);
    _evidence('DICE_FIRST', {
      'calls': f.calls.length,
      'run': (await TurnRepository(f.db).getRun('dice-first'))!.errorCode
    });
    expect(firstRandom.calls, 8);
    final snapshot =
        await f.db.select(f.db.generationWorldbookSnapshots).getSingle();
    await _book(f, 'NEW_HARBOR_LORE');
    await f.db.close();
    f.db = AppDatabase.forTesting(NativeDatabase(file));
    final retryRandom = _CountedRandom(reject: true);
    f.onCall = (_) => _reply();
    await handleUser(f.db,
        sessionId: f.session,
        content: 'At the harbor',
        cards: metadata.cards,
        characterNames: metadata.names,
        runId: 'dice-retry',
        attemptId: 'dice-retry-attempt',
        turnCoordinator: TurnCoordinator(
            repository: TurnRepository(f.db), ownerId: 'synthetic-owner'),
        strictSessionAllowed: (_) => true,
        strictModels: StrictTurnModels(
            'dice-operation', AgentBindingService(f.db, (_) => true),
            retryRunId: 'dice-first'),
        worldbookRandom: retryRandom);
    expect((await TurnRepository(f.db).getRun('dice-retry'))!.phase,
        TurnRunPhase.committed);
    expect(retryRandom.calls, 0);
    expect(f.calls, hasLength(2));
    expect(canonicalJson(f.calls.first.body), canonicalJson(f.calls.last.body));
    expect(await f.db.select(f.db.generationWorldbookSnapshots).getSingle(),
        snapshot);
    expect((await f.db.select(f.db.conversations).getSingle()).worldbook,
        contains('NEW_HARBOR_LORE'));
    _evidence('SNAP_DICE_REOPEN', {
      'first_rolls': firstRandom.calls,
      'retry_rolls': retryRandom.calls,
      'snapshot_digest': snapshot.digest,
      'first_attempt': 'dice-first-attempt',
      'retry_attempt': 'dice-retry-attempt',
      'http': f.calls.length
    });
  });
  for (final revoke in ['unmount', 'owner']) {
    test(
        'SNAP-01 restored worldbook $revoke revoke during retry HTTP rejects commit',
        () async {
      final f = _Fixture();
      await f.initialize();
      final id = await f.api.saveWorldbook(name: 'Harbor', entries: [
        {
          'uid': 'entry',
          'keys': ['harbor'],
          'constant': true,
          'content': 'OLD_HARBOR_LORE'
        }
      ]);
      await f.api.updateSessionWorldbookIds(f.session, [id]);
      final outcomes = <ChatTurnResult>[];
      final chat = await f.controller(onTerminal: outcomes.add);
      f.onCall = (_) => _reply('');
      chat.updateDraft('At the harbor');
      await chat.send();
      expect(outcomes.single.outcome, ChatTurnOutcome.failed);
      final revisions = await readHistoryRevisions(f.db, f.session, f.line);
      f.onCall = (_) async {
        if (revoke == 'unmount') {
          await f.api.updateSessionWorldbookIds(f.session, []);
        } else {
          await (f.db.update(f.db.worldbooks)..where((t) => t.id.equals(id)))
              .write(
                  const WorldbooksCompanion(novelId: Value('another-novel')));
        }
        return _reply();
      };
      await chat.retry();
      expect(f.calls, hasLength(2));
      expect(outcomes.last.outcome, ChatTurnOutcome.failed);
      expect(await f.history(), isEmpty);
      expect(await readHistoryRevisions(f.db, f.session, f.line), revisions);
      expect(await f.db.select(f.db.memories).get(), isEmpty);
      expect(
          await f.db.customSelect('SELECT * FROM turn_effects').get(), isEmpty);
      expect((await f.journal()).map((r) => r.read<String>('kind')),
          [turnModelSnapshotKind, turnModelSnapshotAttemptKind]);
      _evidence('SNAP_COMMIT_WORLD_AUTH', {
        'revocation': revoke,
        'http': f.calls.length,
        'terminal': outcomes.last.outcome.name,
        'business_rows': 0
      });
    });
  }
}

Future<Map<String, Object?>> _round2State(_Fixture f) async {
  final tables = await f.db
      .customSelect("SELECT name FROM sqlite_master WHERE type='table'")
      .get();
  final names = tables.map((r) => r.read<String>('name')).toSet();
  return {
    'http': f.calls.length,
    'history': (await f.history()).map((r) => r.toJson()).toList(),
    'snapshots': (await f.db.select(f.db.generationWorldbookSnapshots).get())
        .map((r) => r.toJson())
        .toList(),
    'journal': (await f.journal()).map((r) => r.data).toList(),
    for (final name in [
      'messages',
      'memories',
      'scoped_summaries',
      'character_agent_states',
      'turn_effects'
    ])
      if (names.contains(name))
        name: (await f.db.customSelect('SELECT * FROM $name').get())
            .map((r) => r.data)
            .toList(),
  };
}

void _round2ReviewTests() {
  test('ROUND2 loss before first HTTP requires durable evidence', () async {
    final f = _Fixture();
    await f.initialize();
    await _book(f);
    final outcomes = <ChatTurnResult>[];
    final controller = await f.controller(onTerminal: outcomes.add);
    final before = await _round2State(f);
    await f.db.customStatement("""
      CREATE TEMP TRIGGER round2_drop_before_http AFTER INSERT ON turn_events
      WHEN NEW.kind = '$turnModelSnapshotKind'
      BEGIN DELETE FROM generation_worldbook_snapshots
        WHERE operation_id=json_extract(NEW.payload_json, '\$.operation_id'); END
    """);
    controller.updateDraft('harbor');
    await controller.send();
    _evidence('ROUND2_PRE_HTTP', {
      'before': before,
      'after': await _round2State(f),
      'terminal': outcomes.last.outcome.name
    });
    expect(f.calls, isEmpty);
    expect(await f.history(), isEmpty);
    expect(await f.db.select(f.db.generationWorldbookSnapshots).get(), isEmpty);
  });
  test('ROUND2 loss during retry HTTP must not commit or resurrect evidence',
      () async {
    final f = _Fixture();
    await f.initialize();
    await _book(f);
    final outcomes = <ChatTurnResult>[];
    final controller = await f.controller(onTerminal: outcomes.add);
    f.onCall = (_) => _reply('');
    controller.updateDraft('harbor');
    await controller.send();
    final before = await _round2State(f);
    f.onCall = (_) async {
      await _tamper(f, 'missing');
      return _reply();
    };
    await controller.retry();
    _evidence('ROUND2_INFLIGHT', {
      'before': before,
      'after': await _round2State(f),
      'terminal': outcomes.last.outcome.name
    });
    expect(f.calls, hasLength(2));
    expect(await f.history(), isEmpty);
    expect(await f.db.select(f.db.generationWorldbookSnapshots).get(), isEmpty);
    expect(outcomes.last.outcome, ChatTurnOutcome.failed);
  });
}

AppDatabase _round2Database() =>
    AppDatabase.forTesting(NativeDatabase.memory(setup: (raw) {
      raw.createFunction(
          functionName: 'round2_digest',
          directOnly: false,
          function: (args) {
            final row = jsonDecode(args.single as String) as Map;
            return TurnWorldbookSnapshot.envelopeDigest(
                formatVersion: row['format_version'] as int,
                manifest: jsonDecode(row['source_manifest'] as String)
                    as Map<String, dynamic>,
                payload: jsonDecode(row['payload_json'] as String)
                    as Map<String, dynamic>,
                operationId: row['operation_id'] as String,
                sessionId: row['session_id'] as String,
                storyLineId: row['story_line_id'] as String,
                novelId: row['novel_id'] as String?,
                anchorType: row['anchor_type'] as String,
                anchorMessageId: row['anchor_message_id'] as String?,
                anchorVersion: row['anchor_version'] as int?);
          });
    }));

Future<void> _round2Trigger(_Fixture f, String scenario) async {
  String mutation;
  if (scenario == 'missing') {
    mutation = 'DELETE FROM generation_worldbook_snapshots';
  } else if (scenario == 'journal_missing') {
    mutation =
        "DELETE FROM turn_events WHERE kind IN ('$turnModelSnapshotKind','$turnModelSnapshotAttemptKind')";
  } else if (scenario == 'journal_identity') {
    mutation =
        "UPDATE turn_events SET payload_json=json_set(payload_json, '\$.session_id', 'another-session') WHERE kind='$turnModelSnapshotKind'";
  } else if (scenario == 'journal_attempt') {
    mutation =
        "UPDATE turn_events SET attempt_id='another-attempt' WHERE kind='$turnModelSnapshotKind'";
  } else if (scenario == 'journal') {
    mutation =
        "UPDATE turn_events SET payload_json=json_set(payload_json, '\$.worldbook_scan_digest', '${'a' * 64}') WHERE kind='$turnModelSnapshotKind'";
  } else if (scenario == 'forged_source' || scenario == 'forged_scan') {
    final path = scenario == 'forged_source'
        ? r'$.scope.session_embedded_entries[0].content'
        : r'$.session_scan.matched[0].content';
    final payload = "json_set(payload_json, '$path', 'FORGED_LORE')";
    final fields = [
      'format_version',
      'source_manifest',
      'operation_id',
      'session_id',
      'story_line_id',
      'novel_id',
      'anchor_type',
      'anchor_message_id',
      'anchor_version'
    ];
    final envelope = [
      for (final field in fields) "'$field', $field",
      "'payload_json', $payload"
    ].join(',');
    mutation =
        'UPDATE generation_worldbook_snapshots SET payload_json=$payload, digest=round2_digest(json_object($envelope))';
  } else {
    final column = switch (scenario) {
      'corrupt' => 'payload_json',
      'digest' => 'digest',
      'cross_session' => 'session_id',
      _ => 'story_line_id'
    };
    mutation =
        "UPDATE generation_worldbook_snapshots SET $column='${scenario == 'corrupt' ? '{broken' : 'invalid'}'";
  }
  await f.db.customStatement("""
    CREATE TEMP TRIGGER round2_mutate_pre_http AFTER INSERT ON turn_events
    WHEN NEW.kind IN ('$turnModelSnapshotKind','$turnModelSnapshotAttemptKind')
    BEGIN $mutation; END
  """);
}

Future<void> _round2Damage(_Fixture f, String scenario) async {
  if (scenario == 'journal_missing') {
    await f.db.customStatement(
        "DELETE FROM turn_events WHERE kind IN ('$turnModelSnapshotKind','$turnModelSnapshotAttemptKind')");
  } else if (scenario == 'journal_identity') {
    await f.db.customStatement(
        "UPDATE turn_events SET payload_json=json_set(payload_json, '\$.session_id', 'another-session') WHERE kind='$turnModelSnapshotKind'");
  } else if (scenario == 'journal_attempt') {
    await f.db.customStatement(
        "UPDATE turn_events SET attempt_id='another-attempt' WHERE kind='$turnModelSnapshotKind'");
  } else if (scenario == 'journal') {
    await f.db.customStatement(
        "UPDATE turn_events SET payload_json=json_set(payload_json, '\$.worldbook_scan_digest', '${'a' * 64}') WHERE kind='$turnModelSnapshotKind'");
  } else {
    await _tamper(f, scenario);
  }
}

void _round2Matrix() {
  for (final retry in [false, true]) {
    for (final preHttp in [true, false]) {
      for (final scenario in [
        'missing',
        'corrupt',
        'digest',
        'forged_source',
        'forged_scan',
        'cross_session',
        'cross_line',
        'journal',
        'journal_missing',
        'journal_identity',
        'journal_attempt'
      ]) {
        test(
            'ROUND2 ${retry ? 'retry' : 'first'} ${preHttp ? 'preHTTP' : 'inflight'} $scenario live proof rejects',
            () async {
          final f = _Fixture(database: _round2Database());
          await f.initialize();
          await _book(f);
          final outcomes = <ChatTurnResult>[];
          final chat = await f.controller(onTerminal: outcomes.add);
          if (retry) {
            f.onCall = (_) => _reply('');
            chat.updateDraft('harbor');
            await chat.send();
            expect(outcomes.last.outcome, ChatTurnOutcome.failed);
            await _book(f, 'NEW_HARBOR_LORE');
          }
          final before = await _round2State(f);
          if (preHttp) {
            await _round2Trigger(f, scenario);
            f.onCall = (_) => _reply();
          } else {
            f.onCall = (_) async {
              await _round2Damage(f, scenario);
              return _reply();
            };
          }
          if (retry) {
            await chat.retry();
          } else {
            chat.updateDraft('harbor');
            await chat.send();
          }
          final after = await _round2State(f);
          _evidence('ROUND2_MATRIX', {
            'retry': retry,
            'pre_http': preHttp,
            'scenario': scenario,
            'before': before,
            'after': after,
            'terminal': outcomes.last.outcome.name
          });
          expect(f.calls.length - (before['http'] as int), preHttp ? 0 : 1);
          expect(
              outcomes.last.outcome,
              scenario.startsWith('journal')
                  ? ChatTurnOutcome.unknown
                  : ChatTurnOutcome.failed);
          final runs = await f.db
              .customSelect('SELECT phase,error_code FROM turn_runs')
              .get();
          expect(
              runs.every((r) => r.read<String>('phase') == 'failed'), isTrue);
          expect(after['history'], isEmpty);
          for (final table in [
            'messages',
            'memories',
            'scoped_summaries',
            'character_agent_states'
          ]) {
            expect(canonicalJson(after[table]), canonicalJson(before[table]),
                reason: 'business diff $table');
          }
          expect(after['turn_effects'], isEmpty);
          final committed = await f.db
              .customSelect(
                  "SELECT * FROM turn_events WHERE kind='$turnModelSnapshotCommittedKind'")
              .get();
          expect(committed, isEmpty);
          if (scenario == 'missing') {
            expect(after['snapshots'], isEmpty,
                reason: 'no evidence resurrection');
          }
          if (!preHttp && scenario.startsWith('forged_')) {
            final row = await f.db
                .select(f.db.generationWorldbookSnapshots)
                .getSingle();
            final frozen = await TurnWorldbookSnapshot.recover(f.db,
                sessionId: f.session,
                storyLineId: f.line,
                expectedNovelId: null,
                expectedBindings: activeBindings(
                    await (f.db.select(f.db.conversations)
                          ..where((t) => t.id.equals(f.session)))
                        .getSingle()),
                operationId: row.operationId);
            expect(frozen.operationId, row.operationId,
                reason:
                    'even valid self-digest is insufficient without original journal association');
          }
        });
      }
    }
  }
}
