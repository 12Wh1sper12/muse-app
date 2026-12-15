import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import '../support/session_isolation_fixture.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/agent/projection.dart';
import 'package:muse_app/core/agent/tool.dart';
import 'package:muse_app/core/agent/tools/builtin_readonly.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/llm/chat_params.dart';
import 'package:muse_app/core/scoped_summary.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_model_snapshot.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';
import 'package:muse_app/core/turn_working_copy.dart';
import 'package:muse_app/models.dart';

import '../support/pre_v29_fixture.dart';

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
  late AppDatabase db;
  final calls = <_Wire>[];
  final settings = <String, String>{};
  final reads = <String, int>{};
  bool allowed = true;
  late ApiClient api;
  late ApiChatGateway gateway;
  TurnRepository get repository => TurnRepository(db);
  late final HttpServer server;
  late final List<String> owners;
  late final String session;
  FutureOr<_Reply> Function(_Wire)? onCall;
  String? Function(String key, int ordinal)? onRead;

  void open({File? file, CardArtStore? artStore}) {
    db = AppDatabase.forTesting(
        file == null ? NativeDatabase.memory() : NativeDatabase(file));
    api = ApiClient.forDatabase(db,
        cardArtStore: artStore,
        strictSessionAllowed: (id) => allowed && id == session);
    gateway = ApiChatGateway(api);
  }

  Future<void> initialize(
      {bool group = false,
      bool legacy = false,
      bool seedState = true,
      List<String> privateTexts = const [],
      File? file,
      CardArtStore? artStore,
      Future<void> Function()? beforeBindings}) async {
    open(file: file, artStore: artStore);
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
        if (privateTexts.isNotEmpty) 'private': privateTexts.first,
      }))['id'] as String,
      if (group)
        (await api.createCard({
          'name': 'Beta',
          if (privateTexts.length > 1) 'private': privateTexts[1],
        }))['id'] as String,
    ];
    session = (await legacyChatApi(db).createSession(
            mode: group ? 'group' : 'single',
            memberIds: owners,
            speakerStrategy: 'all'))
        .id;
    if (legacy) return;
    await markFixtureStrict(db, session);
    await beforeBindings?.call();
    for (final (index, owner) in owners.indexed) {
      final scope =
          (sessionId: session, storyLineId: 'main', characterId: owner);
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
    if (seedState) await trustCurrentHistory();
  }

  String url(String route) => 'http://127.0.0.1:${server.port}/$route/v1';

  Future<void> trustCurrentHistory() async {
    final history = await readEffectiveHistoryState(db, session, 'main');
    for (final owner in owners) {
      final authorization =
          (await readFixedAgentAuthorization(db, session, 'main', owner))!;
      await db
          .into(db.characterAgentStates)
          .insertOnConflictUpdate(CharacterAgentStatesCompanion.insert(
            sessionId: session,
            storyLineId: 'main',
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
      {ChatTurnResult? retry,
      String? onlySpeaker,
      String? replyToMessageId,
      OutputPublicationPolicy? outputPublicationPolicy}) async {
    final metadata = await gateway.loadMetadata(session, []);
    return ChatTurnRequest(
        sessionId: session,
        storyLineId: 'main',
        content: draft,
        cards: metadata.cards,
        memberRevisions: metadata.memberRevisions,
        characterNames: metadata.names,
        coordinator: false,
        outputPublicationPolicy: outputPublicationPolicy,
        speakerOverride: onlySpeaker,
        replyToMessageId: replyToMessageId,
        skipUserSave: onlySpeaker != null,
        modelOperationId: retry?.modelOperationId,
        modelRetryRunId: retry?.runId);
  }

  Future<List<Message>> history() => readEffectiveHistory(db, session, 'main');

  Future<List<CharacterAgentState>> states() =>
      (db.select(db.characterAgentStates)
            ..orderBy([(row) => OrderingTerm.asc(row.characterId)]))
          .get();

  Future<List<CharacterPrivateSummary>> summaries() =>
      (db.select(db.characterPrivateSummaries)
            ..orderBy([(row) => OrderingTerm.asc(row.characterId)]))
          .get();

  Future<SessionModelOverrideSettings> overrides() =>
      api.inspectSessionModelOverrides(session, 'main');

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'Phase 3b isolates both output sources through tools, backups and user resolutions',
      () async {
    const own = 'CIPHER_ALPHA_42';
    const other = 'VAULT_BRAVO_73';
    const candidates = [
      '$own candidate only for the player',
      '$other unauthorized candidate from A',
      '$own third candidate awaiting discard',
    ];
    final dir =
        await Directory.systemTemp.createTemp('muse-phase3b-roundtrip-');
    addTearDown(() => dir.delete(recursive: true));
    final f = _Fixture();
    await f.initialize(
        group: true,
        privateTexts: [own, other],
        artStore: CardArtStore(dir.uri.resolve('source').toFilePath()));
    await f.api.updateModelOverride(f.session, 'deepseek:gamma');
    await f.api.updateGameEngineConfig(f.session, {
      'director_agent_enabled': true,
      'director': {'enabled': true, 'knowledge_mode': 'theater', 'events': []},
      'reviewer': {'mode': 'always'},
    });
    var alpha = 'Alpha describes the public square';
    f.onCall = (call) {
      final wire = jsonEncode(call.body['messages']);
      if (wire.contains('内容审查员')) {
        return _reply('{"severity":"pass","summary":"ok","details":[]}');
      }
      if (wire.contains('memory compressor')) {
        return _reply('Public scene summary');
      }
      return switch (call.body['model']) {
        'gamma' =>
          _reply('<director_update>\nbrief: Public cue\n</director_update>'),
        'alpha' => _reply(alpha),
        _ => _reply('Beta looks around the public square'),
      };
    };
    final notices = <QuarantinedMessageEvent>[];
    Future<void> send(String text) async {
      final result = await f.gateway
          .generate(await f.request(text), ChatCancellation(), (event) {
        if (event is QuarantinedMessageEvent) notices.add(event);
      });
      expect(result.outcome, ChatTurnOutcome.committed, reason: result.error);
    }

    for (var i = 0; i < 3; i++) {
      await send('First public rounds $i');
    }
    final oldRaw = jsonDecode(await f.api.exportAll()) as Map<String, dynamic>;
    removeV29SnapshotFields(oldRaw);
    oldRaw.addAll({
      'formatVersion': 4,
      'physicalSchemaVersion': 28,
      'v28PhysicalContract': 1
    });
    final oldTarget = AppDatabase.forValidation();
    addTearDown(oldTarget.close);
    final oldApi = ApiClient.forDatabase(oldTarget);
    await oldApi.importAll(jsonEncode(oldRaw));
    expect(await oldTarget.select(oldTarget.quarantineAudits).get(), isEmpty);
    expect(
        (await oldApi.getMessages(f.session)).every(
            (m) => m.visibility == 'public' && m.quarantineReason == null),
        isTrue);
    final oldDigest =
        (await readEffectiveHistoryState(oldTarget, f.session, 'main')).digest;
    expect(oldDigest,
        (await readEffectiveHistoryState(f.db, f.session, 'main')).digest);
    for (final field in [
      'visibility',
      'quarantine_reason',
      'quarantine_audits',
      'v30PhysicalContract'
    ]) {
      final invalid = jsonDecode(jsonEncode(oldRaw)) as Map<String, dynamic>;
      if (field == 'quarantine_audits' || field == 'v30PhysicalContract') {
        invalid[field] = field == 'quarantine_audits' ? [] : 1;
      } else {
        invalid['messages'][0][field] = null;
      }
      await expectLater(
          oldApi.importAll(jsonEncode(invalid)), throwsFormatException);
    }
    for (final (index, candidate) in candidates.indexed) {
      alpha = candidate;
      await send('Quarantine round $index');
    }
    expect(notices, hasLength(3));
    expect(jsonDecode(notices[0].reason), {'own_private': 1});
    expect(jsonDecode(notices[1].reason), {'other_private': 1});
    final wire = f.calls.map((call) => jsonEncode(call.body['messages']));
    expect(f.calls.any((call) => call.body['model'] == 'gamma'), isTrue);
    expect(wire.any((body) => body.contains('内容审查员')), isTrue);
    expect(wire.any((body) => body.contains('You are a memory compressor')),
        isTrue);
    expect(
        wire.any((body) => body.contains('private memory compressor')), isTrue);
    for (final candidate in candidates) {
      expect(wire.any((body) => body.contains(candidate)), isFalse);
    }
    final visible = await f.api.getMessages(f.session);
    expect(visible.where((row) => row.quarantined).map((r) => r.content),
        candidates);
    expect((await f.history()).any((row) => candidates.contains(row.content)),
        isFalse);
    final originalAudits = await f.db.select(f.db.quarantineAudits).get();
    expect(
        originalAudits.map((row) => row.action), everyElement('quarantined'));
    expect(originalAudits.map((row) => row.messageId),
        notices.map((e) => e.messageId));
    final memories = await f.db.select(f.db.memories).get();
    expect(memories.any((r) => r.visibility == 'private'), isTrue);
    expect(memories.any((r) => candidates.any(r.content.contains)), isFalse);
    final summaries = await f.summaries();
    expect(summaries, isNotEmpty);
    final history = await readEffectiveHistoryState(f.db, f.session, 'main');
    final states = await f.states();
    expect(states.map((r) => r.effectiveHistoryRevision),
        everyElement(history.revision));
    expect(states.map((r) => r.effectiveHistoryDigest),
        everyElement(history.digest));

    final toolContext = ToolContext(db: f.db, sessionId: f.session);
    final read = await ReadHistoryTool().execute({'limit': 50}, toolContext);
    final grep =
        await GrepTool().execute({'pattern': 'candidate'}, toolContext);
    expect(read.content, isNot(contains('candidate only for the player')));
    expect(grep.content, '无匹配');
    final forged = ToolContext.scoped(
        db: f.db,
        projection: AgentProjection(
          sessionId: f.session,
          storyLineId: 'main',
          role: AgentProjectionRole.reviewer,
          visibility: AgentVisibility.publicOnly,
          allowedHistoryIds: [notices.first.messageId],
          baseRevision: await f.repository
              .currentRevision(sessionId: f.session, storyLineId: 'main'),
        ));
    for (final tool in [ReadHistoryTool(), GrepTool()]) {
      await expectLater(tool.execute({'pattern': 'candidate'}, forged),
          throwsA(isA<CapabilityScopeViolation>()));
    }

    final snapshot = await f.api.exportAll();
    final raw = jsonDecode(snapshot) as Map<String, dynamic>;
    for (final defect in [
      'visibility',
      'reason',
      'action',
      'scope',
      'owner',
      'revision'
    ]) {
      final invalid = jsonDecode(snapshot) as Map<String, dynamic>;
      final candidate = (invalid['messages'] as List)
          .firstWhere((r) => r['visibility'] == 'quarantined');
      final audit = invalid['quarantine_audits'][0];
      switch (defect) {
        case 'visibility':
          candidate['visibility'] = 'invalid';
        case 'reason':
          candidate['quarantine_reason'] = '';
        case 'action':
          audit['action'] = 'invalid';
        case 'scope':
          audit['story_line_id'] = 'unowned';
        case 'owner':
          audit['character_id'] = f.owners.last;
        case 'revision':
          audit['effective_history_revision_before'] = -1;
      }
      await expectLater(
          oldApi.importAll(jsonEncode(invalid)), throwsFormatException);
      expect(
          (await readEffectiveHistoryState(oldTarget, f.session, 'main'))
              .digest,
          oldDigest);
    }
    final journal = jsonEncode(raw['turn_events']);
    for (final candidate in candidates) {
      expect(journal, isNot(contains(candidate)));
      expect(jsonEncode(raw['quarantine_audits']), isNot(contains(candidate)));
    }
    final package = await f.api.exportPortableBackup();
    expect((
      raw['formatVersion'],
      raw['physicalSchemaVersion'],
      raw['v31PhysicalContract']
    ), (
      7,
      31,
      1
    ));
    expect(jsonDecode(package)['packageVersion'], 1);
    for (final format in ['json', 'portable']) {
      await f.db.close();
      f.open(artStore: CardArtStore(dir.uri.resolve(format).toFilePath()));
      if (format == 'json') {
        await f.api.importAll(snapshot);
      } else {
        await f.api
            .importPortableBackup(package, operationId: 'quarantine-restore');
      }
      await f.api.verifyRestoredChatRoutes(f.session, 'main');
      expect(await f.db.select(f.db.quarantineAudits).get(), originalAudits);
      expect(await f.states(), states);
      expect(
          (await f.summaries()).map((r) => (
                r.characterId,
                r.privateSummary,
                r.summaryCursorMessageId,
                r.effectiveHistoryDigest
              )),
          summaries.map((r) => (
                r.characterId,
                r.privateSummary,
                r.summaryCursorMessageId,
                r.effectiveHistoryDigest
              )));
      expect(
          (await f.db.select(f.db.memories).get()).map((r) =>
              (r.id, r.visibility, r.characterId, r.effectiveHistoryDigest)),
          unorderedEquals(memories.map((r) =>
              (r.id, r.visibility, r.characterId, r.effectiveHistoryDigest))));
      expect((await readEffectiveHistoryState(f.db, f.session, 'main')).digest,
          history.digest);
      final start = f.calls.length;
      alpha = 'Alpha returns to the public square';
      await send('After $format restore');
      expect(f.calls.skip(start).any((call) => call.body['model'] == 'beta'),
          isTrue);
      for (final call in f.calls.skip(start)) {
        for (final candidate in candidates) {
          expect(jsonEncode(call.body['messages']), isNot(contains(candidate)));
        }
      }
    }

    final discarded = notices[2].messageId;
    final statesBeforeDiscard = await f.states();
    final summariesBeforeDiscard = await f.summaries();
    final historyBeforeDiscard =
        await readEffectiveHistoryState(f.db, f.session, 'main');
    final candidateBeforeEdit = (await f.db.select(f.db.messages).get())
        .singleWhere((row) => row.id == discarded);
    final auditsBeforeEdit = await f.db.select(f.db.quarantineAudits).get();
    await expectLater(
        f.api.editMessage(f.session, discarded, 'An unaudited replacement'),
        throwsA(isA<StateError>().having((error) => error.message, 'message',
            '请使用隔离消息的编辑后公开操作')));
    expect((await f.db.select(f.db.messages).get())
        .singleWhere((row) => row.id == discarded), candidateBeforeEdit);
    expect(await f.db.select(f.db.quarantineAudits).get(), auditsBeforeEdit);
    await expectLater(
        f.api.deleteMessage(f.session, discarded), throwsStateError);
    await expectLater(
        f.api.regenerateMessage(f.session, discarded), throwsStateError);
    await expectLater(
        f.api.publishQuarantinedMessage(f.session, discarded,
            storyLineId: 'wrong'),
        throwsStateError);
    await f.api.discardQuarantinedMessage(f.session, discarded);
    expect(
        (await f.api.getMessages(f.session))
            .any((r) => r.messageId == discarded),
        isFalse);
    expect(await f.states(), statesBeforeDiscard);
    expect(await f.summaries(), summariesBeforeDiscard);
    expect((await readEffectiveHistoryState(f.db, f.session, 'main')).digest,
        historyBeforeDiscard.digest);

    await f.api.publishQuarantinedMessage(f.session, notices.first.messageId);
    expect(await f.summaries(), isEmpty);
    expect(await f.db.select(f.db.conversationPublicSummaries).get(), isEmpty);
    await expectLater(
        f.api.editAndPublishQuarantinedMessage(
            f.session, notices[1].messageId, ' '),
        throwsArgumentError);
    const replacement = 'The public replacement concerns a map.';
    await f.api.editAndPublishQuarantinedMessage(
        f.session, notices[1].messageId, replacement);
    expect((await f.history()).map((row) => row.content),
        containsAll([candidates.first, replacement]));
    expect((await f.history()).map((row) => row.content),
        isNot(contains(candidates[1])));
    expect(
        (await f.api.getMessages(f.session))
            .where((row) => notices.any((e) => e.messageId == row.messageId))
            .map((r) => (r.visibility, r.quarantineReason)),
        everyElement(('public', null)));
    final actions =
        (await f.db.select(f.db.quarantineAudits).get()).map((r) => r.action);
    expect(actions,
        containsAll(['discarded', 'published_anyway', 'edited_and_published']));
    final start = f.calls.length;
    await send('After explicitly publishing both replies');
    final beta =
        f.calls.skip(start).firstWhere((call) => call.body['model'] == 'beta');
    expect(jsonEncode(beta.body),
        allOf(contains(candidates.first), contains(replacement)));
  });

  test('Phase 3b preserves legacy warnings and supports explicit quarantine',
      () async {
    final f = _Fixture();
    const secret = 'LEGACY_BRAVO_SECRET';
    await f
        .initialize(group: true, legacy: true, privateTexts: ['LEGACY_ALPHA_SECRET', secret]);
    await f.api.updateModelOverride(f.session, 'deepseek:alpha');
    const raw = '$secret legacy candidate';
    f.onCall =
        (_) => f.calls.length == 1 ? _reply(raw) : _reply('Public reply');
    final explicit = await f.gateway.generate(
        await f.request('Explicit policy',
            outputPublicationPolicy: OutputPublicationPolicy.quarantineOnHit),
        ChatCancellation(),
        (_) {});
    expect(explicit.outcome, ChatTurnOutcome.committed, reason: explicit.error);
    expect((await f.db.select(f.db.quarantineAudits).get()).single.action,
        'quarantined');
    f.calls.clear();
    final legacy = await f.gateway
        .generate(await f.request('Legacy round'), ChatCancellation(), (_) {});
    expect(legacy.outcome, ChatTurnOutcome.committed, reason: legacy.error);
    final public = (await f.history()).singleWhere((r) => r.content == raw);
    expect(public.visibility, 'public');
    expect(jsonDecode(public.provenance!)['leak_warnings'], ['privacy_hit_1']);
  });

  test('Phase 3b rejects an audit write outside the working copy scope',
      () async {
    final f = _Fixture();
    await f.initialize();
    final metadata = await f.gateway.loadMetadata(f.session, []);
    final copy = await TurnWorkingCopy.capture(f.db,
        sessionId: f.session, storyLineId: 'main', cards: metadata.cards);
    try {
      await copy.db.into(copy.db.quarantineAudits).insert(
          QuarantineAuditsCompanion.insert(
              id: 'audit-foreign',
              sessionId: f.session,
              storyLineId: 'foreign',
              messageId: 'candidate',
              characterId: f.owners.single,
              action: 'quarantined',
              effectiveHistoryRevisionBefore: 0,
              effectiveHistoryRevisionAfter: 0));
      await expectLater(
          copy.freeze(), throwsA(isA<TurnWorkingCopyScopeException>()));
      expect(await f.db.select(f.db.quarantineAudits).get(), isEmpty);
    } finally {
      await copy.close();
    }
  });

  test('Phase 3b keeps the player tail and retains audits on regeneration', () async {
    final f = _Fixture();
    const secret = 'PRIVATE_TAIL_CIPHER';
    await f.initialize(privateTexts: [secret]);
    final owner = f.owners.single;
    var candidate = '$secret first candidate';
    f.onCall = (_) => _reply(candidate);
    Future<void> generate(String text, {String? target, bool player = true}) async {
      final result = await f.gateway.generate(
          await f.request(text, onlySpeaker: player ? null : owner, replyToMessageId: target),
          ChatCancellation(), (_) {});
      expect(result.outcome, ChatTurnOutcome.committed, reason: result.error);
    }
    await generate('A player event');
    final initial = (await f.history()).single;
    expect(initial.role, 'user');
    final state = (await f.states()).single;
    expect(state.effectiveHistoryDigest, effectiveHistoryDigest([initial]));
    final quarantine = (await f.api.getMessages(f.session)).last;
    expect(quarantine.quarantined, isTrue);
    await f.api.publishQuarantinedMessage(f.session, quarantine.messageId!);
    final published = await readEffectiveHistoryState(f.db, f.session, 'main');
    expect(published.nonAppendRevision, 0);
    expect((await f.states()).single.revision, state.revision + 1);

    candidate = 'A safe version of the reply';
    await generate('', target: quarantine.messageId, player: false);
    final selected = (await f.history()).last;
    expect(selected.groupId, quarantine.messageId);
    candidate = '$secret detached candidate for the tail';
    await generate('[Continue the conversation]', player: false);
    final tail = (await f.api.getMessages(f.session)).last;
    expect(tail.quarantined, isTrue);
    expect((await f.history()).last.id, selected.id);

    candidate = 'The next safe version';
    await generate('', target: selected.id, player: false);
    expect((await f.api.getMessages(f.session)).any((r) => r.messageId == tail.messageId), isFalse);
    final audits = await f.db.select(f.db.quarantineAudits).get();
    expect(audits.where((r) => r.messageId == tail.messageId).single.action, 'quarantined');
    expect((await f.history()).last.content, candidate);
    await requireStrictAgentReady(f.db, f.session, 'main', owner);
  });

  group('Phase 3b regeneration into quarantine', () {
    test('legacy explicit quarantine retains the selected version and tail',
        () async {
      final f = _Fixture();
      const secret = 'LEGACY_REGEN_CIPHER';
      await f.initialize(legacy: true, privateTexts: [secret]);
      await f.api.updateModelOverride(f.session, 'deepseek:alpha');
      var reply = 'The original public reply';
      f.onCall = (_) => _reply(reply);

      Future<void> generate(String text, {String? target}) async {
        final result = await f.gateway.generate(
            await f.request(text,
                onlySpeaker: target == null ? null : f.owners.single,
                replyToMessageId: target,
                outputPublicationPolicy: OutputPublicationPolicy.quarantineOnHit),
            ChatCancellation(), (_) {});
        expect(result.outcome, ChatTurnOutcome.committed, reason: result.error);
        expect(result.strict, isFalse);
        expect(result.runId, startsWith('legacy_'));
      }

      await generate('Open the scene');
      final original = (await f.history()).last;
      reply = 'The selected public version';
      await generate('', target: original.id);
      final selected = (await f.history()).last;
      reply = 'A later public reply';
      await generate('A later player event');
      final history = await f.history();

      reply = '$secret isolated regeneration';
      await generate('', target: selected.id);
      final visible = await f.api.getMessages(f.session);
      final candidate = visible.singleWhere((row) => row.quarantined);
      expect(candidate.groupId, selected.groupId);
      expect(await f.history(), history);
      await f.api.discardQuarantinedMessage(f.session, candidate.messageId!);
      expect(await f.history(), history);
    });

    for (final grouped in [false, true]) {
      for (final publish in [false, true]) {
        test('${grouped ? 'grouped with later history' : 'standalone'} '
            '${publish ? 'publish' : 'discard'}', () async {
          final f = _Fixture();
          const secret = 'PRIVATE_REGEN_CIPHER';
          const privateReply = '$secret isolated regeneration';
          await f.initialize(privateTexts: [secret], seedState: false);
          final owner = f.owners.single;
          var reply = 'The original public reply';
          f.onCall = (call) =>
              jsonEncode(call.body['messages']).contains('memory compressor')
                  ? _reply('A public scene summary')
                  : _reply(reply);

          Future<void> generate(String text, {String? target}) async {
            final result = await f.gateway.generate(
                await f.request(text,
                    onlySpeaker: target == null ? null : owner,
                    replyToMessageId: target),
                ChatCancellation(), (_) {});
            expect(result.outcome, ChatTurnOutcome.committed,
                reason: result.error);
            expect(result.strict, isTrue);
          }

          await generate('Open the scene');
          final original = (await f.history()).last;
          if (grouped) {
            reply = 'The selected public version';
            await generate('', target: original.id);
          }
          final selected = (await f.history()).last;
          final group = selected.groupId ?? selected.id;
          final highestVersion = grouped ? selected.version + 1 : 0;
          if (grouped) {
            await f.db.into(f.db.messages).insert(MessagesCompanion.insert(
                id: 'unselected-public-version',
                sessionId: f.session,
                role: 'assistant',
                characterId: Value(owner),
                content: const Value('An unselected public version'),
                groupId: Value(group),
                version: Value(highestVersion),
                isSelected: const Value(false)));
            for (var i = 0; i < scopedSummaryMessageTrigger ~/ 2 - 1; i++) {
              reply = 'A later public reply $i';
              await generate('A later player event $i');
            }
          }
          final history = await f.history();
          final initialHistory =
              await readEffectiveHistoryState(f.db, f.session, 'main');
          final initialVersions =
              await f.api.getMessageVersions(f.session, group);
          final selectedInGroup = selected.copyWith(groupId: Value(group));
          final expectedHistory = [
            for (final row in history)
              if (row.id == selected.id) selectedInGroup else row,
          ];
          final publicIds = history.map((row) => row.id);

          reply = privateReply;
          await generate('', target: selected.id);
          final visible = await f.api.getMessages(f.session);
          final candidate = visible.singleWhere((row) => row.quarantined);
          final candidateId = candidate.messageId!;
          final candidateRow = (await f.db.select(f.db.messages).get())
              .singleWhere((row) => row.id == candidateId);
          expect(candidate.content, privateReply);
          expect(candidateRow.groupId, group);
          expect(candidateRow.version, highestVersion + 1);
          expect(candidateRow.isSelected, isFalse);
          expect(visible.where((row) => !row.quarantined).map((r) => r.messageId),
              publicIds);
          expect(await f.history(), expectedHistory);
          final publicVersions =
              await f.api.getMessageVersions(f.session, group);
          expect(publicVersions.map((row) => row.messageId),
              grouped ? initialVersions.map((row) => row.messageId) : [selected.id]);
          await requireStrictAgentReady(f.db, f.session, 'main', owner);

          final before = await readEffectiveHistoryState(f.db, f.session, 'main');
          final states = await f.states();
          final summaries = await f.summaries();
          final publicSummaries =
              await f.db.select(f.db.conversationPublicSummaries).get();
          if (grouped) {
            expect(before.digest, initialHistory.digest);
            expect(before.revision, initialHistory.revision);
            expect(summaries, isNotEmpty);
            expect(publicSummaries, isNotEmpty);
          }
          if (publish) {
            await f.api.publishQuarantinedMessage(f.session, candidateId);
          } else {
            await f.api.discardQuarantinedMessage(f.session, candidateId);
          }
          final rows = await f.db.select(f.db.messages).get();
          final after = await readEffectiveHistoryState(f.db, f.session, 'main');
          final audits = (await f.db.select(f.db.quarantineAudits).get())
              .where((row) => row.messageId == candidateId).toList();
          expect(audits.map((row) => row.action),
              unorderedEquals(['quarantined', publish ? 'published_anyway' : 'discarded']));
          final resolution = audits.singleWhere((row) => row.action != 'quarantined');
          expect(resolution.effectiveHistoryRevisionBefore, before.revision);
          expect(resolution.effectiveHistoryRevisionAfter, after.revision);
          expect(rows.singleWhere((row) => row.id == selected.id).isSelected,
              !publish);
          if (publish) {
            final published = rows.singleWhere((row) => row.id == candidateId);
            expect(published.isSelected, isTrue);
            expect(published.visibility, 'public');
            expect(published.quarantineReason, isNull);
            final survivingIds = [
              ...publicIds.where((id) => id != selected.id),
              candidateId,
            ];
            expect((await f.history()).map((row) => row.id), survivingIds);
            expect((await f.api.getMessages(f.session)).map((r) => r.messageId),
                survivingIds);
            expect(after.revision, before.revision + 1);
            expect(after.nonAppendRevision, before.nonAppendRevision + 1);
            expect((await f.states()).single.revision, states.single.revision + 1);
            expect(await f.summaries(), isEmpty);
            expect(await f.db.select(f.db.conversationPublicSummaries).get(),
                isEmpty);
          } else {
            expect(rows.any((row) => row.id == candidateId), isFalse);
            expect(await f.history(), expectedHistory);
            expect((await f.api.getMessages(f.session)).map((r) => r.messageId),
                publicIds);
            expect((await f.api.getMessageVersions(f.session, group))
                .map((row) => row.messageId), publicVersions.map((row) => row.messageId));
            expect(after.digest, before.digest);
            expect(after.revision, before.revision);
            expect(await f.states(), states);
            expect(await f.summaries(), summaries);
            expect(await f.db.select(f.db.conversationPublicSummaries).get(),
                publicSummaries);
          }
          await requireStrictAgentReady(f.db, f.session, 'main', owner);
        });
      }
    }
  });

  group('Phase 3a production strict state and summaries', () {
    bool privateSummaryCall(_Wire call) => (call.body['messages'] as List).any(
        (message) => (message['content'] as String)
            .contains('private memory compressor'));

    test(
        'binds and continues without a state fixture through reopen and both backups',
        () async {
      final dir = await Directory.systemTemp.createTemp('muse-phase3a-');
      addTearDown(() => dir.delete(recursive: true));
      final database = File.fromUri(dir.uri.resolve('source.db'));
      final art = CardArtStore(dir.uri.resolve('source-art').toFilePath());
      final f = _Fixture();
      await f.initialize(
          group: true, seedState: false, file: database, artStore: art);

      Future<void> checkStates(int revision) async {
        final history =
            await readEffectiveHistoryState(f.db, f.session, 'main');
        final states = await f.states();
        expect(states.map((row) => row.characterId), unorderedEquals(f.owners));
        for (final row in states) {
          expect(jsonDecode(row.stateJson), {'version': 1});
          expect(row.revision, revision);
          expect(row.effectiveHistoryRevision, history.revision);
          expect(row.effectiveHistoryDigest, history.digest);
          await requireStrictAgentReady(
              f.db, f.session, 'main', row.characterId);
        }
      }

      await checkStates(0);
      final outcomes = <ChatTurnResult>[];
      final chat = await f.controller(onTerminal: outcomes.add);
      for (var i = 1; i <= 3; i++) {
        chat.updateDraft('Production round $i');
        await chat.send();
        expect(outcomes.last.outcome, ChatTurnOutcome.committed);
        await checkStates(i);
      }
      expect(await f.summaries(), isEmpty);

      final before = await f.states();
      f.onCall = (_) => (content: '', finish: 'stop', disconnect: true);
      chat.updateDraft('Production round 4');
      await chat.send();
      expect(outcomes.last.outcome, ChatTurnOutcome.failed);
      final failedOperation = outcomes.last.modelOperationId;
      expect(await f.states(), before);
      expect(await f.summaries(), isEmpty);
      f.onCall = (call) => privateSummaryCall(call)
          ? _reply('PRIVATE_SUMMARY_FOR_${call.body['model']}')
          : _reply();
      await chat.retry();
      expect(outcomes.last.outcome, ChatTurnOutcome.committed);
      expect(outcomes.last.modelOperationId, failedOperation);
      await checkStates(4);
      final summaries = await f.summaries();
      final last = (await f.history()).last;
      expect(
          summaries.map((row) => row.privateSummary),
          unorderedEquals(
              ['PRIVATE_SUMMARY_FOR_alpha', 'PRIVATE_SUMMARY_FOR_beta']));
      for (final row in summaries) {
        expect(row.summaryCursorMessageId, last.id);
        expect(row.effectiveHistoryRevision, 4);
        expect(row.effectiveHistoryDigest,
            effectiveHistoryDigest(await f.history()));
        final input = await readScopedSummaryForInjection(
            f.db, ScopedSummaryKey.private(f.session, 'main', row.characterId));
        expect(input, row.privateSummary);
      }

      final json = await f.api.exportAll();
      final portable = await f.api.exportPortableBackup();
      expect(jsonDecode(json)['formatVersion'], 7);
      expect(jsonDecode(json)['physicalSchemaVersion'], 31);
      expect(jsonDecode(portable)['packageVersion'], 1);
      await f.db.close();
      f.open(file: database, artStore: art);
      expect(await f.summaries(), summaries);
      for (final origin in ['reopened', 'json', 'portable']) {
        if (origin != 'reopened') {
          await f.db.close();
          f.open(
              file: File.fromUri(dir.uri.resolve('$origin.db')),
              artStore:
                  CardArtStore(dir.uri.resolve('$origin-art').toFilePath()));
          if (origin == 'json') {
            await f.api.importAll(json);
          } else {
            await f.api.importPortableBackup(portable,
                operationId: 'phase3a-roundtrip');
          }
          await f.api.verifyRestoredChatRoutes(f.session, 'main');
        }
        await checkStates(4);
        final restored = await f.summaries();
        expect(
            restored.map((row) => (
                  row.characterId,
                  row.privateSummary,
                  row.summaryCursorMessageId,
                  row.effectiveHistoryDigest
                )),
            summaries.map((row) => (
                  row.characterId,
                  row.privateSummary,
                  row.summaryCursorMessageId,
                  row.effectiveHistoryDigest
                )));
        final wireStart = f.calls.length;
        final next = await f.gateway.generate(
            await f.request('After $origin'), ChatCancellation(), (_) {});
        expect(next.outcome, ChatTurnOutcome.committed);
        await checkStates(5);
        final wire = f.calls.skip(wireStart).toList();
        expect(wire, hasLength(2));
        for (final call in wire) {
          final prompt = jsonEncode(call.body['messages']);
          final model = call.body['model'];
          expect(prompt, contains('[Private Summary]'));
          expect(prompt, contains('PRIVATE_SUMMARY_FOR_$model'));
          expect(
              prompt,
              isNot(contains(model == 'alpha'
                  ? 'PRIVATE_SUMMARY_FOR_beta'
                  : 'PRIVATE_SUMMARY_FOR_alpha')));
        }
      }

      // The imported package retains the prefix cursor, so only the new
      // suffix is summarized after four more successful turns.
      for (var i = 6; i <= 8; i++) {
        final next = await f.gateway.generate(
            await f.request('Suffix turn $i'), ChatCancellation(), (_) {});
        expect(next.outcome, ChatTurnOutcome.committed);
      }
      await checkStates(8);
      for (final call
          in f.calls.where(privateSummaryCall).toList().reversed.take(2)) {
        final prompt = jsonEncode(call.body['messages']);
        expect(prompt, contains('[Previous summary]'));
        expect(prompt, contains('PRIVATE_SUMMARY_FOR_${call.body['model']}'));
        expect(prompt, contains('Suffix turn 8'));
        expect(prompt, isNot(contains('Production round 1')));
      }
      final refreshed = await f.summaries();
      for (var i = 0; i < refreshed.length; i++) {
        expect(refreshed[i].summaryRevision, summaries[i].summaryRevision + 1);
        expect(
            refreshed[i].summaryCursorMessageId, (await f.history()).last.id);
      }
    });

    test('only verified active states advance on a single-speaker turn',
        () async {
      final f = _Fixture();
      await f.initialize(group: true, seedState: false);
      final [speaker, other] = f.owners;
      final initial = await f.gateway
          .generate(await f.request('Both speak.'), ChatCancellation(), (_) {});
      expect(initial.outcome, ChatTurnOutcome.committed);

      Future<void> oneSpeaker() async {
        final result = await f.gateway.generate(
            await f.request('', onlySpeaker: speaker),
            ChatCancellation(),
            (_) {});
        expect(result.outcome, ChatTurnOutcome.committed);
      }

      await oneSpeaker();
      expect((await f.states()).map((row) => row.revision), [2, 2]);
      await (f.db.update(f.db.characterAgentStates)
            ..where((row) => row.characterId.equals(other)))
          .write(const CharacterAgentStatesCompanion(
              authorizationDigest: Value(null)));
      final unverified =
          (await f.states()).singleWhere((row) => row.characterId == other);
      await oneSpeaker();
      final after = {for (final row in await f.states()) row.characterId: row};
      expect(after[speaker]!.revision, 3);
      expect(after[other], unverified);
    });

    test('a state CAS failure during apply rolls back the entire turn',
        () async {
      final f = _Fixture();
      await f.initialize(seedState: false);
      final states = await f.states();
      final revisions = await readHistoryRevisions(f.db, f.session, 'main');
      await f.db.customStatement('''
        CREATE TRIGGER phase3a_state_conflict AFTER INSERT ON messages
        BEGIN
          UPDATE character_agent_states SET revision = revision + 1
          WHERE session_id = NEW.session_id AND story_line_id = NEW.story_line_id;
        END
      ''');
      final result = await f.gateway.generate(
          await f.request('Turn with conflict.'), ChatCancellation(), (_) {});
      expect(result.outcome, ChatTurnOutcome.failed);
      expect((await f.repository.getRun(result.runId!))?.errorCode,
          'snapshot_conflict');
      expect(await f.states(), states);
      expect(await f.history(), isEmpty);
      expect(await f.summaries(), isEmpty);
      expect(await readHistoryRevisions(f.db, f.session, 'main'), revisions);
      expect(await f.repository.readCommittedEvents(result.runId!), isEmpty);
    });

    for (final interruption in ['cancel', 'rollout', 'binding']) {
      test(
          '$interruption after staged private refresh leaves live proofs unchanged',
          () async {
        final f = _Fixture();
        await f.initialize(group: true, seedState: false);
        for (var i = 1; i <= 7; i++) {
          final turn = await f.gateway.generate(
              await f.request('Baseline $i'), ChatCancellation(), (_) {});
          expect(turn.outcome, ChatTurnOutcome.committed);
        }
        final states = await f.states();
        final summaries = await f.summaries();
        final history = await f.history();
        expect(summaries, hasLength(2));
        final cancel = ChatCancellation();
        var refreshes = 0;
        f.onCall = (call) async {
          if (privateSummaryCall(call) && ++refreshes == 2) {
            switch (interruption) {
              case 'cancel':
                cancel.cancel();
              case 'rollout':
                f.allowed = false;
              case 'binding':
                await (f.db.update(f.db.characterAgentBindings)
                      ..where((row) => row.characterId.equals(f.owners.last)))
                    .write(const CharacterAgentBindingsCompanion(
                        revision: Value(1)));
            }
          }
          return _reply('SECOND_ROUND_SUMMARY');
        };
        final attempted = await f.gateway
            .generate(await f.request('Interrupted refresh'), cancel, (_) {});
        expect(refreshes, 2);
        expect(
            attempted.outcome,
            interruption == 'cancel'
                ? ChatTurnOutcome.cancelled
                : ChatTurnOutcome.failed);
        final run = await f.repository.getRun(attempted.runId!);
        if (interruption == 'rollout') {
          expect(run?.errorCode, 'strict_rollout_revoked');
        }
        if (interruption == 'binding') {
          expect(run?.errorCode, 'strict_binding_changed');
        }
        expect(await f.states(), states);
        expect(await f.summaries(), summaries);
        expect(await f.history(), history);
      });
    }

    test('explicit verification refuses stale history and new legacy material',
        () async {
      final f = _Fixture();
      await f.initialize(seedState: false);
      final scope = (
        sessionId: f.session,
        storyLineId: 'main',
        characterId: f.owners.single
      );
      final initial = await f.api.previewAgentStateVerification(scope);
      final turn = await f.gateway.generate(
          await f.request('Move the baseline.'), ChatCancellation(), (_) {});
      expect(turn.outcome, ChatTurnOutcome.committed);
      final states = await f.states();
      final conflict = throwsA(isA<AgentBindingException>()
          .having((error) => error.code, 'code', 'binding_conflict'));
      await expectLater(
          f.api.confirmAgentStateVerification(initial,
              disposeLegacyMemory: false),
          conflict);
      final next = await f.api.previewAgentStateVerification(scope);
      await f.db
          .update(f.db.conversations)
          .write(const ConversationsCompanion(memory: Value('UNREVIEWED')));
      await expectLater(
          f.api.confirmAgentStateVerification(next, disposeLegacyMemory: true),
          conflict);
      expect(await f.states(), states);
      expect((await f.db.select(f.db.conversations).getSingle()).memory,
          'UNREVIEWED');
    });

    for (final blocker in ['legacy_unclassified', 'conversations.memory']) {
      test('requires explicit disposition for $blocker', () async {
        final f = _Fixture();
        await f.initialize(
            seedState: false,
            beforeBindings: () async {
              if (blocker == 'legacy_unclassified') {
                await f.db.into(f.db.memories).insert(MemoriesCompanion.insert(
                    id: 'legacy',
                    sessionId: f.session,
                    content: const Value('OLD_UNCLASSIFIED'),
                    isSuperseded: const Value(true)));
              } else {
                await f.db.update(f.db.conversations).write(
                    const ConversationsCompanion(
                        memory: Value('OLD_SHARED_MEMORY')));
              }
            });
        final scope = (
          sessionId: f.session,
          storyLineId: 'main',
          characterId: f.owners.single
        );
        final draft = await f.request('Verify legacy disposition.');
        final refused =
            await f.gateway.generate(draft, ChatCancellation(), (_) {});
        expect(refused.outcome, ChatTurnOutcome.failed);
        expect(refused.error,
            contains(blocker == 'legacy_unclassified' ? '未分类记忆' : '旧共享摘要'));
        final proposal = await f.api.previewAgentStateVerification(scope);
        expect(proposal.requiresLegacyDisposition, isTrue);
        await expectLater(
            f.api.confirmAgentStateVerification(proposal,
                disposeLegacyMemory: false),
            throwsA(isA<AgentBindingException>().having(
                (error) => error.code, 'code', 'agent_state_legacy_memory')));
        expect(await f.states(), isEmpty);
        expect(f.calls, isEmpty);
        final verified = await f.api
            .confirmAgentStateVerification(proposal, disposeLegacyMemory: true);
        expect(verified.stateIssue, isNull);
        if (blocker == 'legacy_unclassified') {
          final memory = await f.db.select(f.db.memories).getSingle();
          expect(memory.visibility, 'legacy_unclassified');
          expect(memory.isSuperseded, isTrue);
          expect(memory.content, 'OLD_UNCLASSIFIED');
        } else {
          expect((await f.db.select(f.db.conversations).getSingle()).memory,
              isNull);
        }
        final result = await f.gateway.generate(
            await f.request('Fresh request.'), ChatCancellation(), (_) {});
        expect(result.outcome, ChatTurnOutcome.committed);
        expect(await f.states(), hasLength(1));
        expect(jsonEncode(f.calls.single.body), isNot(contains('OLD_')));
      });
    }
  });

  test(
      'MODEL-02 confirms both targets and retries frozen override after A is cleared and B changes',
      () async {
    final f = _Fixture();
    await f.initialize(group: true);
    final [a, b] = f.owners;
    await f.api.updateModelOverride(f.session, 'ark:beta');
    final pending = await f.overrides();
    expect(pending.pendingLegacyModel, 'ark:beta');
    expect(pending.byCharacter, isEmpty);
    final applied =
        await f.changeOverlay(SessionModelOverrideAction.adoptLegacy);
    final action = applied.byCharacter[a]!.changeId;
    expect(applied.pendingLegacyModel, isNull);
    expect(applied.byCharacter[b], applied.byCharacter[a]);
    final initial = await readEffectiveHistoryState(f.db, f.session, 'main');
    final proofs = await f.db.select(f.db.characterAgentStates).get();
    final bases = await f.db.select(f.db.characterAgentBindings).get();
    f.settings.remove('api_key_deepseek');
    final responses = <ChatTurnResult>[];
    final chat = await f.controller(onTerminal: responses.add);
    f.onCall = (_) {
      return f.calls.length == 2 ? _reply('') : _reply();
    };
    chat.updateDraft('Both Agents check the map.');
    await chat.send();
    expect(responses.single.outcome, ChatTurnOutcome.failed);
    expect(await f.history(), isEmpty);
    final original = decodeTurnModelSnapshot(
        (await f.journal()).single.read<String>('payload_json'));
    expect(original['snapshot_schema'], 2);
    expect(
        (original['agents'] as List).map((row) => (
              row['character_id'],
              row['model_id'],
              row['source'],
              row['change_id']
            )),
        [
          (a, 'ark:beta', 'session_all', action),
          (b, 'ark:beta', 'session_all', action)
        ]);
    expect(
        f.calls.map((call) => (
              call.path,
              call.body['model'],
              call.body['temperature'],
              call.body['max_tokens']
            )),
        [
          ('/b/v1/chat/completions', 'beta', 0.25, 900),
          ('/b/v1/chat/completions', 'beta', 1.15, 1300),
        ]);
    final cleared =
        await f.changeOverlay(SessionModelOverrideAction.clearAgent, owner: a);
    expect(cleared.byCharacter, {b: applied.byCharacter[b]});
    f.settings['api_key_deepseek'] = 'new-local-key';
    final changed = await f.changeOverlay(SessionModelOverrideAction.setAgent,
        owner: b, model: 'deepseek:gamma');
    expect(changed.byCharacter[b]!.source, SessionModelSource.agent);
    expect(changed.byCharacter[b]!.changeId, isNot(action));
    expect(await f.api.getModelOverride(f.session), 'ark:beta');
    final live = await readEffectiveHistoryState(f.db, f.session, 'main');
    expect((live.revision, live.nonAppendRevision, live.digest),
        (initial.revision, initial.nonAppendRevision, initial.digest));
    expect(await f.db.select(f.db.characterAgentStates).get(), proofs);
    expect(await f.db.select(f.db.characterAgentBindings).get(), bases);
    f.onCall = (_) => _reply();
    await chat.retry();
    expect(responses.last.outcome, ChatTurnOutcome.committed);
    expect(responses.last.modelOperationId, responses.first.modelOperationId);
    expect(f.calls.map((call) => call.body['model']),
        ['beta', 'beta', 'beta', 'beta']);
    final retry = (await f.journal())[1];
    expect(decodeTurnModelSnapshotReference(retry.read<String>('payload_json')),
        turnModelSnapshotReference(original));
    expect((await f.history()).map((row) => row.modelId),
        [null, 'ark:beta', 'ark:beta']);
    await f.trustCurrentHistory();

    chat.updateDraft('Both Agents take a fresh look.');
    await chat.send();
    expect(responses.last.outcome, ChatTurnOutcome.committed);
    expect(responses.last.modelOperationId,
        isNot(responses.first.modelOperationId));
    expect(
        f.calls.skip(4).map((call) => call.body['model']), ['alpha', 'gamma']);
    final next = decodeTurnModelSnapshot(
        (await f.journal())[3].read<String>('payload_json'));
    expect(
        (next['agents'] as List)
            .map((row) => (row['source'], row['change_id'])),
        [
          ('binding', null),
          ('session_agent', changed.byCharacter[b]!.changeId)
        ]);
    final none = await f.changeOverlay(SessionModelOverrideAction.clearAll);
    expect(none.byCharacter, isEmpty);
    expect(none.pendingLegacyModel, isNull);
  });

  test(
      'MODEL-02 snapshots only the selected Agent and missing override has no fallback',
      () async {
    final f = _Fixture();
    await f.initialize(group: true);
    final [a, b] = f.owners;
    final applied = await f.changeOverlay(SessionModelOverrideAction.setAll,
        model: 'ark:beta');
    f.settings.remove('api_key_ark');
    final request = await f.request('Only Alpha speaks.', onlySpeaker: a);
    final unavailable =
        await f.gateway.generate(request, ChatCancellation(), (_) {});
    expect(unavailable.outcome, ChatTurnOutcome.failed);
    expect(unavailable.error, contains('有效凭据'));
    expect(f.calls, isEmpty);
    expect(await f.journal(), isEmpty);
    f.settings['api_key_ark'] = 'new-local-key';
    final sent = await f.gateway.generate(request, ChatCancellation(), (_) {});
    expect(sent.outcome, ChatTurnOutcome.committed);
    expect(f.calls.single.body['model'], 'beta');
    final snapshot = decodeTurnModelSnapshot(
        (await f.journal()).first.read<String>('payload_json'));
    final agent = (snapshot['agents'] as List).single as Map;
    expect((agent['character_id'], agent['source'], agent['change_id']),
        (a, 'session_all', applied.byCharacter[b]!.changeId));
  });

  test('a uniform action cannot send to two routes under one model ID',
      () async {
    final f = _Fixture();
    await f.initialize(group: true);
    await f.changeOverlay(SessionModelOverrideAction.setAll, model: 'ark:beta');
    final currentReads = f.reads['base_url_ark']!;
    f.onRead = (key, ordinal) =>
        key == 'base_url_ark' && ordinal > currentReads + 1
            ? f.url('changed')
            : null;
    final result = await f.gateway.generate(
        await f.request('Uniform route should have one recipient.'),
        ChatCancellation(),
        (_) {});
    expect(result.outcome, ChatTurnOutcome.failed);
    expect(f.calls, isEmpty);
    expect(await f.journal(), isEmpty);
    expect(await f.history(), isEmpty);
  });

  test('legacy routing and model hints consume only the original scalar',
      () async {
    final f = _Fixture();
    await f.initialize(group: true);
    await f.api.updateModelOverride(f.session, 'ark:beta');
    await f.changeOverlay(SessionModelOverrideAction.setAll,
        model: 'deepseek:gamma');
    final old = jsonDecode(await f.api.exportAll()) as Map<String, dynamic>;
    removeV30SnapshotFields(old);
    old.addAll({'physicalSchemaVersion': 29, 'formatVersion': 5, 'v29PhysicalContract': 1});
    await f.api.importAll(jsonEncode(old));
    final result = await f.gateway.generate(
        await f.request('Same legacy model.'), ChatCancellation(), (_) {});
    expect(result.outcome, ChatTurnOutcome.committed);
    expect(result.strict, isFalse);
    expect(f.calls.map((call) => call.body['model']), ['beta', 'beta']);
    expect(await f.journal(), isEmpty);
  });

  test(
      'MODEL-02 a member added after uniform confirmation uses its own binding',
      () async {
    final f = _Fixture();
    await f.initialize(group: true);
    final uniform = await f.changeOverlay(SessionModelOverrideAction.setAll,
        model: 'ark:beta');
    final added = (await f.api.createCard({'name': 'Gamma'}))['id'] as String;
    f.owners.add(added);
    await f.api.updateSessionMembers(f.session, f.owners);
    final scope =
        (sessionId: f.session, storyLineId: 'main', characterId: added);
    final base = await f.api.inspectAgentBinding(scope);
    final proposed = await f.api.previewAgentBindingChange(base,
        action: AgentBindingAction.initialize, modelId: 'deepseek:gamma');
    await f.api
        .confirmAgentBindingChange(proposed, authorizePrivateContext: false);
    await f.trustCurrentHistory();
    final call = await f.gateway.generate(
        await f.request('A new member joins.'), ChatCancellation(), (_) {});
    expect(call.outcome, ChatTurnOutcome.committed);
    expect(
        f.calls.map((call) => call.body['model']), ['beta', 'beta', 'gamma']);
    final snapshot = decodeTurnModelSnapshot(
        (await f.journal()).first.read<String>('payload_json'));
    final agents = (snapshot['agents'] as List).cast<Map>();
    expect(agents.map((agent) => agent['character_id']), f.owners);
    expect(agents.map((agent) => agent['change_id']), [
      uniform.byCharacter[f.owners[0]]!.changeId,
      uniform.byCharacter[f.owners[1]]!.changeId,
      null
    ]);
    expect(agents.last['source'], 'binding');
  });

  test('strict director uses the scalar independently of the role override',
      () async {
    final f = _Fixture();
    await f.initialize();
    await f.api.updateModelOverride(f.session, 'ark:beta');
    await f.api.updateGameEngineConfig(f.session, {
      'director_agent_enabled': true,
      'director': {'enabled': true, 'events': [], 'review_interval': 4},
    });
    await f.changeOverlay(SessionModelOverrideAction.setAll,
        model: 'deepseek:gamma');
    f.onCall = (request) => request.body['model'] == 'beta'
        ? _reply(
            '<director_update>\nplan: A private beat\nbrief: Safe cue\n</director_update>')
        : _reply();
    final result = await f.gateway.generate(
        await f.request('With a director.'), ChatCancellation(), (_) {});
    expect(result.outcome, ChatTurnOutcome.committed, reason: result.error);
    expect(f.calls.map((call) => call.body['model']), ['beta', 'gamma']);
    final snapshot = decodeTurnModelSnapshot(
        (await f.journal()).first.read<String>('payload_json'));
    expect((snapshot['agents'] as List).single['model_id'], 'deepseek:gamma');
    expect(jsonEncode(f.calls.last.body), isNot(contains('A private beat')));
  });

  test(
      'MODEL-01 freezes both role instances and wire parameters across a failed attempt',
      () async {
    final f = _Fixture();
    await f.initialize(group: true);
    final outcomes = <ChatTurnResult>[];
    final chat = await f.controller(onTerminal: outcomes.add);
    const draft = 'Player asks for the old map.';
    await f.api.updateSessionWorldbook(f.session, [
      {
        'uid': 'frozen-map-entry',
        'keys': ['map'],
        'constant': true,
        'content': 'FROZEN_MAP_LORE',
      },
    ]);
    await f.api.updateModelOverride(f.session, 'mock:legacy-override');
    await f.api.updateChatParams(
        f.session,
        const ChatParams(
            reasoning: ReasoningLevel.low,
            contextWindow: 4096,
            storyScale: StoryScale.standard));
    f.settings['default_model'] = 'mock:changed-before-first-request';
    f.settings['global_llm_params'] = '{"temperature":1.9,"max_tokens":70}';
    final initialParamsReads = f.reads['global_llm_params'];
    expect(initialParamsReads, greaterThan(0));
    f.onCall = (request) async {
      if (f.calls.length == 1) {
        final prepared = (await f.journal()).single;
        expect(prepared.read<String>('kind'), turnModelSnapshotKind);
        expect(await f.history(), isEmpty);
        f.settings['default_model'] = 'mock:changed-between-roles';
        f.settings['global_llm_params'] =
            '{"temperature":0.01,"max_tokens":25}';
        await f.api.updateChatParams(
            f.session,
            const ChatParams(
                temperature: 1.99,
                reasoning: ReasoningLevel.high,
                contextWindow: 9020));
      }
      return f.calls.length == 2 ? _reply('') : _reply();
    };
    chat.updateDraft(draft);
    await chat.send();
    expect(outcomes.single.outcome, ChatTurnOutcome.failed);
    expect(await f.history(), isEmpty);
    // SNAP-01: preparation evidence survives; no business/committed receipt does.
    expect(await f.db.select(f.db.generationWorldbookSnapshots).get(),
        hasLength(1));
    expect((await f.journal()).map((r) => r.read<String>('kind')),
        [turnModelSnapshotKind]);
    expect(chat.state.draft, draft);
    final original = (await f.journal()).single;
    final raw = original.read<String>('payload_json');
    final snapshot = decodeTurnModelSnapshot(raw);
    final preparation = turnModelSnapshotReference(snapshot);
    expect(raw, isNot(contains('fixture-key')));
    expect(raw, isNot(contains(draft)));
    expect(raw, isNot(contains('ALPHA_PRIVATE_CARD_MARKER')));
    expect(raw, isNot(contains('SYNTHETIC_PRIVATE_STATE')));
    expect(raw, isNot(contains('FROZEN_MAP_LORE')));
    expect(raw, isNot(contains('127.0.0.1')));
    expect(snapshot['operation_id'], outcomes.single.modelOperationId);
    expect((snapshot['agents'] as List).map((row) => row['character_id']),
        f.owners);
    expect(
        (snapshot['agents'] as List)
            .map((row) => row['parameters']['context_window']),
        [4096, 4096]);
    f.settings['default_model'] = 'mock:changed-after-failure';
    f.settings['global_llm_params'] = '{"temperature":0.05,"max_tokens":105}';
    await chat.retry();
    expect(outcomes.last.outcome, ChatTurnOutcome.committed);
    expect(outcomes.map((result) => result.modelOperationId).toSet(),
        {snapshot['operation_id']});
    expect(outcomes.map((result) => result.runId).toSet(), hasLength(2));
    expect(
        f.calls.map((request) => (
              request.path,
              request.body['model'],
              request.body['temperature'],
              request.body['top_p'],
              request.body['max_tokens'],
              request.body['frequency_penalty'],
              request.body['presence_penalty']
            )),
        [
          ('/a/v1/chat/completions', 'alpha', 0.25, 0.67, 900, 0.1, null),
          ('/b/v1/chat/completions', 'beta', 1.15, 0.94, 1300, null, 0.2),
          ('/a/v1/chat/completions', 'alpha', 0.25, 0.67, 900, 0.1, null),
          ('/b/v1/chat/completions', 'beta', 1.15, 0.94, 1300, null, 0.2),
        ]);
    for (final request in f.calls) {
      expect(
          request.body['thinking'], {'type': 'enabled', 'budget_tokens': 1000});
      expect(jsonEncode(request.body['messages']), contains('创作声明'));
      expect(jsonEncode(request.body['messages']), contains('FROZEN_MAP_LORE'));
    }
    final journal = await f.journal();
    expect(journal.map((entry) => entry.read<String>('kind')), [
      turnModelSnapshotKind,
      turnModelSnapshotAttemptKind,
      turnModelSnapshotCommittedKind
    ]);
    for (final ref in journal.skip(1)) {
      expect(decodeTurnModelSnapshotReference(ref.read<String>('payload_json')),
          preparation);
    }
    final messages = await f.history();
    expect(messages.map((row) => row.role), ['user', 'assistant', 'assistant']);
    expect(messages.skip(1).map((row) => row.characterId), f.owners);
    for (final row in messages.skip(1)) {
      final provenance = jsonDecode(row.provenance!) as Map;
      expect(provenance['generation_operation_id'], snapshot['operation_id']);
      expect(provenance['generation_model_snapshot_digest'],
          preparation['snapshot_digest']);
    }
    expect(
        (await f.api.getChatParams(f.session)).reasoning, ReasoningLevel.high);
    expect(f.reads['global_llm_params'], initialParamsReads);
  });

  test(
      'connection failure is attributed, new URL refuses, same URL accepts a rotated key',
      () async {
    final f = _Fixture();
    await f.initialize();
    const draft = 'Retry a dropped local connection.';
    f.onCall = (_) => (content: '', finish: 'stop', disconnect: true);
    final first = await f.gateway
        .generate(await f.request(draft), ChatCancellation(), (_) {});
    expect(first.outcome, ChatTurnOutcome.failed);
    expect(f.calls, hasLength(1));
    expect(
        (await f.repository.getRun(first.runId!))?.phase, TurnRunPhase.failed);
    expect(await f.history(), isEmpty);
    f.settings['base_url_deepseek'] = f.url('changed');
    final rejected = await f.gateway.generate(
        await f.request(draft, retry: first), ChatCancellation(), (_) {});
    expect(rejected.outcome, ChatTurnOutcome.failed);
    expect(rejected.error, contains('地址已变化'));
    expect(f.calls, hasLength(1));
    expect(await f.journal(), hasLength(1));
    f.settings['base_url_deepseek'] = f.url('a');
    f.settings['api_key_deepseek'] = 'rotated-local-key';
    final initialReads = f.reads['base_url_deepseek']!;
    f.onRead = (key, ordinal) =>
        key == 'base_url_deepseek' && ordinal > initialReads + 1
            ? f.url('would-race')
            : null;
    f.onCall = (_) => _reply();
    final committed = await f.gateway.generate(
        await f.request(draft, retry: rejected), ChatCancellation(), (_) {});
    expect(committed.outcome, ChatTurnOutcome.committed);
    expect(committed.modelOperationId, first.modelOperationId);
    expect(f.calls.map((call) => call.path),
        List.filled(2, '/a/v1/chat/completions'));
    expect(f.calls.last.authorization, 'Bearer rotated-local-key');
    expect(f.reads['base_url_deepseek'], initialReads + 1);
    final replay = await f.gateway.generate(
        await f.request(draft, retry: first), ChatCancellation(), (_) {});
    expect(replay.retrySafe, isFalse);
    expect(f.calls, hasLength(2));
    expect((await f.history()).map((row) => row.role), ['user', 'assistant']);
  });

  test(
      'worldbook edit retains OLD for retry and explicit send resolves the new source',
      () async {
    final f = _Fixture();
    await f.initialize();
    Future<void> worldbook(String token) =>
        f.api.updateSessionWorldbook(f.session, [
          {
            'uid': 'entry',
            'keys': ['harbor'],
            'constant': true,
            'content': token
          }
        ]);
    await worldbook('OLD_HARBOR_LORE');
    final outcomes = <ChatTurnResult>[];
    final chat = await f.controller(onTerminal: outcomes.add);
    f.onCall = (_) => _reply('');
    chat.updateDraft('At the harbor');
    await chat.send();
    expect(outcomes.single.outcome, ChatTurnOutcome.failed);
    expect(jsonEncode(f.calls.single.body), contains('OLD_HARBOR_LORE'));
    await worldbook('NEW_HARBOR_LORE');
    await chat.retry();
    expect(outcomes.last.outcome, ChatTurnOutcome.failed);
    expect(outcomes.last.modelOperationId, outcomes.first.modelOperationId);
    expect(f.calls, hasLength(2));
    expect(jsonEncode(f.calls.last.body), contains('OLD_HARBOR_LORE'));
    expect(jsonEncode(f.calls.last.body), isNot(contains('NEW_HARBOR_LORE')));
    expect(chat.state.draft, 'At the harbor');
    f.onCall = (_) => _reply();
    await chat.send();
    expect(outcomes.last.outcome, ChatTurnOutcome.committed);
    expect(
        outcomes.last.modelOperationId, isNot(outcomes.first.modelOperationId));
    expect(jsonEncode(f.calls.last.body), contains('NEW_HARBOR_LORE'));
    expect(jsonEncode(f.calls.last.body), isNot(contains('OLD_HARBOR_LORE')));
    expect(await f.journal(), hasLength(4));
  });

  test(
      'cancelled group records both planned roles and explicit resend freezes current settings',
      () async {
    final f = _Fixture();
    await f.initialize(group: true);
    final outcomes = <ChatTurnResult>[];
    final chat = await f.controller(onTerminal: outcomes.add);
    final uniform = await f.changeOverlay(SessionModelOverrideAction.setAll,
        model: 'ark:beta');
    f.onCall = (_) {
      chat.stop();
      return _reply();
    };
    const draft = 'Send this after stopping.';
    chat.updateDraft(draft);
    await chat.send();
    final stopped = outcomes.single;
    expect(stopped.outcome, ChatTurnOutcome.cancelled);
    expect(f.calls, hasLength(1));
    expect(await f.history(), isEmpty);
    expect(chat.state.draft, draft);
    final cancelled = decodeTurnModelSnapshot(
        (await f.journal()).single.read<String>('payload_json'));
    expect(
        (cancelled['agents'] as List).map((role) =>
            (role['character_id'], role['source'], role['change_id'])),
        [
          for (final owner in f.owners)
            (owner, 'session_all', uniform.byCharacter[owner]!.changeId)
        ]);
    expect(f.calls.single.body['model'], 'beta');
    await f.changeOverlay(SessionModelOverrideAction.clearAll);
    await f.api
        .updateChatParams(f.session, const ChatParams(temperature: 1.65));
    f.onCall = (_) => _reply();
    await chat.send();
    expect(outcomes.last.outcome, ChatTurnOutcome.committed);
    expect(outcomes.last.modelOperationId, isNot(stopped.modelOperationId));
    expect(
        f.calls.skip(1).map((call) => call.body['temperature']), [1.65, 1.65]);
    expect(
        f.calls.skip(1).map((call) => call.body['model']), ['alpha', 'beta']);
    expect(
        (await f.history()).where((row) => row.role == 'user'), hasLength(1));
  });

  test(
      'read-only reconciliation recovers a committed receipt without a local retry grant',
      () async {
    final f = _Fixture();
    await f.initialize();
    final request = await f.request('One write only.');
    final committed =
        await f.gateway.generate(request, ChatCancellation(), (_) {});
    expect(committed.outcome, ChatTurnOutcome.committed);
    final secondGateway = ApiChatGateway(f.api);
    final unknown = ChatTurnResult(
        outcome: ChatTurnOutcome.unknown,
        runId: committed.runId,
        modelOperationId: committed.modelOperationId,
        strict: true);
    final attemptedReplay = await secondGateway.generate(
        await f.request(request.content, retry: unknown),
        ChatCancellation(),
        (_) {});
    expect(attemptedReplay.retrySafe, isFalse);
    final reconciled = await secondGateway.reconcile(request, unknown);
    expect(reconciled.outcome, ChatTurnOutcome.committed);
    expect(reconciled.modelOperationId, committed.modelOperationId);
    expect(f.calls, hasLength(1));
    expect(await f.history(), hasLength(2));
  });

  test(
      'a verified persisted truncation resumes its exact parameters and creates a new version',
      () async {
    final f = _Fixture();
    await f.initialize();
    final outcomes = <ChatTurnResult>[];
    final chat = await f.controller(onTerminal: outcomes.add);
    await f.changeOverlay(SessionModelOverrideAction.setAgent,
        owner: f.owners.single, model: 'deepseek:gamma');
    await f.api.updateChatParams(
        f.session,
        const ChatParams(
            reasoning: ReasoningLevel.low,
            storyScale: StoryScale.standard,
            contextWindow: 5500));
    f.onCall = (_) => _reply('part ', 'length');
    chat.updateDraft('Keep the whole unfinished response.');
    await chat.send();
    expect(outcomes.single.outcome, ChatTurnOutcome.committed);
    expect(f.calls, hasLength(4));
    for (final (index, call) in f.calls.indexed) {
      expect(call.body['model'], 'gamma');
      expect(call.body['temperature'], 0.25);
      final messages = (call.body['messages'] as List).cast<Map>();
      if (index > 0) expect(messages.last['content'], '[CONTINUED]');
    }
    final partial = (await f.history()).last;
    final provenance = jsonDecode(partial.provenance!) as Map;
    expect(provenance['generation_status'], 'truncated');
    expect(partial.content, 'part part part part ');
    await f.trustCurrentHistory();
    await f.changeOverlay(SessionModelOverrideAction.clearAll);
    await f.api.updateChatParams(
        f.session,
        const ChatParams(
            temperature: 1.87,
            reasoning: ReasoningLevel.high,
            contextWindow: 9000));
    f.onCall = (_) => _reply('completed.');
    await chat.resumePartialReply(chat.state.messages.last);
    expect(outcomes.last.outcome, ChatTurnOutcome.committed);
    expect(
        outcomes.last.modelOperationId, isNot(outcomes.first.modelOperationId));
    expect(f.calls, hasLength(5));
    expect(f.calls.last.body['model'], 'gamma');
    expect(f.calls.last.body['temperature'], 0.25);
    expect(f.calls.last.body['thinking'],
        {'type': 'enabled', 'budget_tokens': 1000});
    final wireHistory = (f.calls.last.body['messages'] as List).cast<Map>();
    expect(wireHistory.last['content'], '[CONTINUED]');
    expect(jsonEncode(wireHistory), contains(partial.content.trim()));
    final selected = (await f.history()).last;
    expect((selected.version, selected.content),
        (1, '${partial.content}completed.'));
    final next = jsonDecode(selected.provenance!) as Map;
    expect(next['generation_model_origin_operation_id'],
        outcomes.first.modelOperationId);
    expect(next['generation_model_origin_snapshot_digest'],
        provenance['generation_model_snapshot_digest']);
    final snapshots = (await f.journal())
        .where((entry) => entry.read<String>('kind') == turnModelSnapshotKind)
        .map((entry) =>
            decodeTurnModelSnapshot(entry.read<String>('payload_json')))
        .toList();
    expect(snapshots.last['anchor_message_id'], partial.id);
    expect(snapshots.last['anchor_message_version'], 0);
    expect(snapshots.last['agents'], snapshots.first['agents']);

    await f.api.selectMessageVersion(f.session, selected.groupId!, partial.id);
    await f.api
        .editMessage(f.session, partial.id, 'The saved half was edited.');
    await f.trustCurrentHistory();
    await chat.refresh();
    await chat.resumePartialReply(
        chat.state.messages.lastWhere((row) => row.messageId == partial.id));
    expect(outcomes.last.outcome, ChatTurnOutcome.failed);
    expect(f.calls, hasLength(5));
    expect(chat.state.feedback!.message, contains('缺少可核实'));
  });

  test('continue writing extends a finished reply as its next version',
      () async {
    final f = _Fixture();
    await f.initialize();
    final outcomes = <ChatTurnResult>[];
    final chat = await f.controller(onTerminal: outcomes.add);
    f.onCall = (_) => _reply('The door opens.');
    chat.updateDraft('Open the door.');
    await chat.send();
    expect(outcomes.single.outcome, ChatTurnOutcome.committed);
    final first = (await f.history()).last;
    expect(first.content, 'The door opens.');
    final provenance = jsonDecode(first.provenance!) as Map;
    expect(provenance['generation_status'], 'complete');
    await f.trustCurrentHistory();

    f.onCall = (_) => _reply(' Cold air rushes in.');
    await chat.continueMessage(chat.state.messages.last);
    expect(outcomes.last.outcome, ChatTurnOutcome.committed);
    final wire = (f.calls.last.body['messages'] as List).cast<Map>();
    // The model sees the whole reply so far, then the continue cue.
    expect(wire.last['content'], '[CONTINUED]');
    expect(wire[wire.length - 2]['role'], 'assistant');
    expect(wire[wire.length - 2]['content'], contains('The door opens.'));
    expect(wire.where((m) => m['content'] == 'Open the door.'), hasLength(1));

    final history = await f.history();
    expect(history.where((m) => m.role == 'user'), hasLength(1));
    final extended = history.last;
    expect((extended.version, extended.content),
        (1, 'The door opens. Cold air rushes in.'));
    expect(extended.groupId, first.id);
    await chat.refresh();
    expect(chat.state.versionOf(chat.state.messages.last).count, 2);

  });

  test(
      'missing local credentials and rollout revocation before first send cause zero HTTP',
      () async {
    final f = _Fixture();
    await f.initialize();
    const draft = 'Check local configuration before generating.';
    f.settings.remove('api_key_deepseek');
    final missing = await f.gateway
        .generate(await f.request(draft), ChatCancellation(), (_) {});
    expect(missing.outcome, ChatTurnOutcome.failed);
    expect(missing.error, contains('有效凭据'));
    expect(await f.journal(), isEmpty);
    f.settings['api_key_deepseek'] = 'fresh-local-key';
    f.onRead = (key, _) {
      if (key == 'base_url_deepseek') f.allowed = false;
      return null;
    };
    final revoked = await f.gateway.generate(
        await f.request(draft, retry: missing), ChatCancellation(), (_) {});
    expect(revoked.outcome, ChatTurnOutcome.failed);
    expect(f.calls, isEmpty);
    expect(await f.journal(), isEmpty);
    f.allowed = true;
    f.onRead = null;
    final recovered = await f.gateway.generate(
        await f.request(draft, retry: revoked), ChatCancellation(), (_) {});
    expect(recovered.outcome, ChatTurnOutcome.committed);
    expect(recovered.modelOperationId, missing.modelOperationId);
    expect(f.calls, hasLength(1));
  });

  test(
      'a locally issued failed receipt cannot turn a missing snapshot into a fresh plan',
      () async {
    final f = _Fixture();
    await f.initialize();
    f.onCall = (_) => _reply('');
    final failed = await f.gateway.generate(
        await f.request('Do not replan.'), ChatCancellation(), (_) {});
    expect(failed.outcome, ChatTurnOutcome.failed);
    final original = (await f.journal()).single;
    await f.db.customStatement(
        'DELETE FROM turn_events WHERE run_id = ? AND sequence = ?', [
      original.read<String>('run_id'),
      original.read<int>('sequence'),
    ]);
    final missing = await f.gateway.generate(
        await f.request('Do not replan.', retry: failed),
        ChatCancellation(),
        (_) {});
    expect(missing.outcome, ChatTurnOutcome.failed);
    expect(missing.retrySafe, isFalse);
    expect(f.calls, hasLength(1));
    expect(await f.history(), isEmpty);
  });
}
