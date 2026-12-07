import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/chat/character_turn.dart';
import 'package:muse_app/core/chat/context_truncate.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/isolation.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'support/session_isolation_fixture.dart';

const _private = 'P0_PRIVATE_PLAN_7f13';
const _public = 'P0_PUBLIC_BRIEF_81cd';
const _oldBrief = 'P0_PREVIOUS_BRIEF_19ad';
const _valid =
    '<director_update>\nplan: $_private\nbrief: $_public\n</director_update>';

class _Events extends GenerationEvents {
  void Function()? ledgerObserver;
  final errors = <String>[];
  final ledgers = <String>[];
  int done = 0, starts = 0;
  @override
  void onSpeakerStart(String id, String name) => starts++;
  @override
  void onToken(String id, String token) {}
  @override
  void onSpeakerEnd(String id, String message, String content) {}
  @override
  void onChoices(List<Map<String, String>> choices) {}
  @override
  void onError(String text) => errors.add(text);
  @override
  void onDone() => done++;
  @override
  void onDirectorLedger(String id, String content) {
    ledgers.add(id);
    ledgerObserver?.call();
  }

  @override
  void onSuspicionLedger(String id, String content) => ledgers.add(id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late AppDatabase db;
  late ApiClient api;
  late HttpServer server;
  late String sid, a, b;
  late Map<String, Map<String, dynamic>> cards;
  late HttpOverrides? oldHttp;
  late String output;
  late bool httpFailure;
  late List<Map<String, dynamic>> requests;
  Future<void> Function()? duringDirector;
  ChatWorkspace? workspace;

  List<Map<String, dynamic>> getRoles() =>
      requests.where((r) => r['tools'] == null).toList();
  String requestText(Map<String, dynamic> body) => jsonEncode(body['messages']);
  Future<Conversation> row() =>
      (db.select(db.conversations)..where((t) => t.id.equals(sid))).getSingle();
  Future<List<Message>> messages() =>
      (db.select(db.messages)..where((t) => t.sessionId.equals(sid))).get();
  Future<void> runtime(Map<String, dynamic> value) =>
      restoreDirectorRuntimeFromJson(db, sid, jsonEncode(value));
  Future<void> config(
          {bool agent = true, bool enabled = true, bool actor = false}) =>
      writeConfigOverrides(db, sid, {
        'director_agent_enabled': agent,
        'actor_state_enabled': actor,
        'director': {'enabled': enabled, 'events': [], 'review_interval': 4},
      });
  Future<List<SpeakerResult>> generate(
          {_Events? events,
          String model = 'p0wire:director',
          CancelToken? token,
          bool retry = false}) =>
      handleUser(db,
          sessionId: sid,
          content: 'PLAYER_INPUT',
          cards: cards,
          defaultProvider: model,
          events: events,
          cancelToken: token,
          skipUserSave: retry);

  // Exercise the actual character request builder against the restored view,
  // independently of a new director update overwriting the evidence.
  Future<void> character(String id) async {
    final r = await row();
    final view = await loadGameEngineView(db, r);
    await runCharacterTurn(CharacterTurnInput(
      db: db,
      sessionId: sid,
      characterId: id,
      card: cards[id],
      ctx: GenerationContext.fromConversation(r),
      defaultProvider: 'p0wire:actor',
      chatText: 'PLAYER_INPUT',
      turnHistory: [
        {'role': 'user', 'content': 'PLAYER_INPUT'}
      ],
      sessionLore: '',
      matchedSession: [],
      retrievedRows: [],
      truncator: ContextTruncate(maxContextTokens: 8192),
      contextWindow: 8192,
      charState: {},
      directorData: Map<String, dynamic>.from(view['director']),
      gameEngineJson: view,
      emb: LocalHashEmbedder(),
      promptLeakGuard: (messages) => assertNoLeak(
        messages
            .where((message) => message['role'] == 'system')
            .map((message) => message['content']?.toString() ?? '')
            .toList(),
        collectSecretNeedles(cards, excludeId: id),
        label: 'character:$id',
        ownTexts: [cardPrivateText(cards[id])],
      ),
    ));
  }

  setUp(() async {
    oldHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-director-p0-');
    await Engine.initForTesting(filePath: '${dir.path}/test.db');
    db = Engine.instance.db;
    api = legacyChatApi(db);
    output = _valid;
    httpFailure = false;
    duringDirector = null;
    requests = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      requests.add(body);
      final director = body['tools'] != null;
      if (director) await duringDirector?.call();
      if (director && httpFailure) {
        request.response.statusCode = 503;
        request.response.write('injected director failure');
      } else {
        request.response.headers.contentType =
            ContentType('text', 'event-stream');
        final text = director ? output : 'ROLE_REPLY_${requests.length}';
        request.response.write('data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': text}
                }
              ]
            })}\n\n');
        request.response.write(
            'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      }
      await request.response.close();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
      final key = (call.arguments as Map?)?['key'];
      return key == 'base_url_p0wire'
          ? 'http://127.0.0.1:${server.port}/v1'
          : key == 'default_model'
              ? 'p0wire:director'
              : null;
    });
    Future<String> card(String name) async => (await api.createCard({
          'name': name,
          'description': 'public character $name',
          'first_mes': '',
          'default_model_id': 'p0wire:actor$name',
        }))['id'] as String;
    a = await card('A');
    b = await card('B');
    sid = (await api.createSession(mode: 'group', memberIds: [a, b])).id;
    cards = {
      a: {'name': 'A', 'default_model_id': 'p0wire:actorA'},
      b: {'name': 'B', 'default_model_id': 'p0wire:actorB'},
    };
    await (db.update(db.conversations)..where((t) => t.id.equals(sid))).write(
        const ConversationsCompanion(
            speakerStrategy: Value('all'),
            worldbookState: Value('{"p0_keep":7}')));
    await config();
    await runtime({
      'director_plan': _private,
      'plan_summary': _private,
      'agent_brief': _oldBrief,
      'turns_since_review': 2,
      'future_p0': {
        'keep': [1, null, true]
      }
    });
  });

  tearDown(() async {
    workspace?.dispose();
    workspace = null;
    await server.close(force: true);
    await db.close();
    Engine.reset();
    HttpOverrides.global = oldHttp;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    await dir.delete(recursive: true);
  });

  for (final snapshot in <String, Map<String, dynamic>>{
    'plan with empty brief': {'director_plan': _private, 'agent_brief': ''},
    'mirrored private plan and summary': {
      'director_plan': _private,
      'plan_summary': _private,
      'agent_brief': ''
    },
    'legacy summary only': {'plan_summary': _private},
    'explicit public brief': {
      'director_plan': _private,
      'plan_summary': _private,
      'agent_brief': _public
    },
  }.entries) {
    test('actual A/B requests isolate ${snapshot.key}', () async {
      await runtime(snapshot.value);
      await character(a);
      await character(b);
      expect(getRoles(), hasLength(2));
      for (final request in getRoles()) {
        expect(requestText(request), isNot(contains(_private)));
        if (snapshot.value['agent_brief'] == _public) {
          expect(requestText(request), contains(_public));
        }
      }
    });
  }

  test(
      'success: director retains private access; A/B see only new public brief',
      () async {
    final events = _Events();
    expect(await generate(events: events), hasLength(2));
    expect(requests, hasLength(3));
    expect(requestText(requests.first), contains(_private));
    for (final request in getRoles()) {
      expect(requestText(request), contains(_public));
      expect(requestText(request), isNot(contains(_private)));
      expect(requestText(request), isNot(contains(_oldBrief)));
    }
    expect(events.errors, isEmpty);
    expect(events.done, 1);
    final saved = jsonDecode((await currentRuntimeDirectorJson(db, sid))!);
    expect(saved['director_plan'], _private);
    expect(saved['plan_summary'], _private);
    expect(saved['future_p0'], {
      'keep': [1, null, true]
    });
  });

  for (final model in [
    '',
    'mock',
    'mock:director',
    'unqualified',
    'p0wire:',
    ':director',
    'missingConfig:director'
  ]) {
    test('unavailable model "$model" stops without game-state changes',
        () async {
      await config(actor: true);
      await (db.update(db.conversations)..where((t) => t.id.equals(sid))).write(
          const ConversationsCompanion(speakerStrategy: Value('round_robin')));
      final before = await row();
      final events = _Events();
      expect(await generate(model: model, events: events), isEmpty);
      expect(await row(), before);
      expect(requests, isEmpty);
      expect((await messages()).map((m) => m.role), ['user']);
      expect(events.errors.single, startsWith('director_unavailable:'));
      expect(events.starts, 0);
      expect(events.done, 1);
    });
  }

  for (final invalid in [
    '',
    'ordinary prose',
    '<director_update></director_update>',
    '<director_update>\nplan: $_private\n</director_update>',
    '<director_update>\nworld_state: updated\n</director_update>'
  ]) {
    test(
        'invalid director output ${invalid.length}: preserves old state, sends no role request',
        () async {
      output = invalid;
      final before = await row();
      final events = _Events();
      expect(await generate(events: events), isEmpty);
      expect(await row(), before);
      expect(getRoles(), isEmpty);
      expect((await messages()).map((m) => m.role), ['user']);
      expect(events.errors.single, startsWith('director_invalidOutput:'));
      expect(events.ledgers, isEmpty);
    });
  }

  test(
      'explicit empty brief succeeds and clears previous brief without private fallback',
      () async {
    output =
        '<director_update>\nplan: $_private\nbrief:   \n</director_update>';
    expect(await generate(), hasLength(2));
    for (final request in getRoles()) {
      expect(requestText(request), isNot(contains(_private)));
      expect(requestText(request), isNot(contains(_oldBrief)));
    }
    final saved = jsonDecode((await currentRuntimeDirectorJson(db, sid))!);
    expect(saved['agent_brief'], '');
    expect(saved['director_plan'], _private);
  });

  test(
      'HTTP exception never uses previous valid brief or partially updates preparation',
      () async {
    httpFailure = true;
    await config(actor: true);
    final before = await row();
    final events = _Events();
    expect(await generate(events: events), isEmpty);
    expect(await row(), before);
    expect(getRoles(), isEmpty);
    expect(events.errors.single, startsWith('director_failed:'));
    expect(events.errors.single, isNot(contains(_private)));
    expect(events.ledgers, isEmpty);
    // Saving the user message advances effective story history once. The
    // session revision stays at zero and a failed director call adds nothing.
    Future<void> expectRevisions() async {
      for (final entry in <String, int>{
        'turn_session_revisions': 0,
        'turn_story_revisions': 1,
      }.entries) {
        final rows =
            await db.customSelect('SELECT revision FROM ${entry.key}').get();
        expect(rows, hasLength(1));
        expect(rows.single.read<int>('revision'), entry.value);
      }
    }

    await expectRevisions();

    // A retry of the same failed operation writes no new user message, so
    // consecutive director failures do not advance either revision again.
    final retryEvents = _Events();
    expect(await generate(events: retryEvents, retry: true), isEmpty);
    expect(retryEvents.errors.single, startsWith('director_failed:'));
    expect((await messages()).map((m) => m.role), ['user']);
    await expectRevisions();
  });

  test(
      'observer exception after director commit does not replay or fail director',
      () async {
    final events = _Events()
      ..ledgerObserver = () => throw StateError('injected observer failure');
    expect(await generate(events: events), hasLength(2));
    expect(events.errors, isEmpty);
    expect((await messages()).where((m) => m.variant == 'director_ledger'),
        hasLength(1));
  });

  test(
      'cancel after director commit preserves successful batch but sends no role request',
      () async {
    final token = CancelToken();
    final events = _Events()..ledgerObserver = token.cancel;
    expect(await generate(events: events, token: token), isEmpty);
    expect(getRoles(), isEmpty);
    final saved = jsonDecode((await currentRuntimeDirectorJson(db, sid))!);
    expect(saved['agent_brief'], _public);
    expect(saved['turns_since_review'], 2);
    expect((await messages()).where((m) => m.variant == 'director_ledger'),
        hasLength(1));
    expect(events.errors, isEmpty);
    expect(events.done, 1);
  });

  test(
      'cancel during director HTTP waits: no role, runtime, cadence or ledger commit',
      () async {
    final token = CancelToken();
    final arrived = Completer<void>(), release = Completer<void>();
    duringDirector = () async {
      arrived.complete();
      await release.future;
    };
    final before = await row();
    final events = _Events();
    final pending = generate(events: events, token: token);
    await arrived.future.timeout(const Duration(seconds: 5));
    token.cancel();
    expect(await pending.timeout(const Duration(seconds: 5)), isEmpty);
    release.complete();
    expect(await row(), before);
    expect(getRoles(), isEmpty);
    expect(events.errors, isEmpty);
    expect(events.done, 1);
    expect((await messages()).map((m) => m.role), ['user']);
  });

  test('cancel before director makes no request or preparation update',
      () async {
    final before = await row();
    final token = CancelToken()..cancel();
    expect(await generate(token: token), isEmpty);
    expect(await row(), before);
    expect(requests, isEmpty);
  });

  test(
      'late director-ledger SQL failure rolls back suspicion and runtime; retry commits once',
      () async {
    await writeConfigOverrides(db, sid, {
      'director': {
        'events': [
          {
            'id': 'p0event',
            'name': 'public event',
            'public_summary': 'observable'
          }
        ]
      }
    });
    await runtime({
      'director_plan': _private,
      'plan_summary': _private,
      'agent_brief': _oldBrief,
      'turns_since_review': 4
    });
    output = '<director_update>\nplan: $_private\nbrief: $_public\n'
        'suspicion_updates: [{"target":"A","change":5,"reason":"observable"}]\n'
        'event: p0event activate publicly observed\n'
        '</director_update>';
    await db.customStatement("CREATE TRIGGER p0_fail BEFORE INSERT ON messages "
        "WHEN NEW.variant = 'director_ledger' BEGIN SELECT RAISE(ABORT, 'p0 fault'); END");
    final before = await row();
    final events = _Events();
    expect(await generate(events: events), isEmpty);
    expect(await row(), before);
    expect(await loadSuspicion(db, sid), isEmpty);
    expect((await messages()).map((m) => m.role), ['user']);
    expect(events.ledgers, isEmpty);
    expect(getRoles(), isEmpty);
    await db.customStatement('DROP TRIGGER p0_fail');
    expect(await generate(retry: true), hasLength(2));
    final saved = await messages();
    expect(saved.where((m) => m.role == 'user'), hasLength(1));
    expect(saved.where((m) => m.variant == 'director_ledger'), hasLength(1));
    expect(saved.where((m) => m.variant == 'suspicion_ledger'), hasLength(1));
    expect((await loadSuspicion(db, sid)).single.value, 5);
    final state = jsonDecode((await currentRuntimeDirectorJson(db, sid))!);
    expect(state['event_status'], {'p0event': 'active'});
    expect(state['turns_since_review'],
        2); // reset once, then two original role ticks
    final ledger = jsonDecode(
        saved.singleWhere((m) => m.variant == 'director_ledger').content);
    expect(ledger['events'], hasLength(1));
    expect(ledger['events'][0]['action'], 'activate');
    expect(saved.where((m) => m.variant == null && m.role == 'assistant'),
        hasLength(2));
  });

  test(
      'storyline A/B/A plus file reopen preserve old fields without exposing them',
      () async {
    await runtime({
      'plan_summary': _private,
      'future_p0': {'keep': true}
    });
    final lineB = await api.createStoryLineInSession(sid, 'B');
    await api.switchStoryLineInSession(sid, lineB);
    await runtime({'plan_summary': 'B_PRIVATE', 'agent_brief': 'B_PUBLIC'});
    await character(a);
    expect(requestText(getRoles().last), contains('B_PUBLIC'));
    expect(requestText(getRoles().last), isNot(contains('B_PRIVATE')));
    await api.switchStoryLineInSession(sid, 'main');
    await db.close();
    Engine.reset();
    await Engine.initForTesting(filePath: '${dir.path}/test.db');
    db = Engine.instance.db;
    api = legacyChatApi(db);
    requests.clear();
    await character(a);
    await character(b);
    for (final request in getRoles()) {
      expect(requestText(request), isNot(contains(_private)));
      expect(requestText(request), isNot(contains('B_PUBLIC')));
    }
    final saved = jsonDecode((await currentRuntimeDirectorJson(db, sid))!);
    expect(saved['plan_summary'], _private);
    expect(saved['future_p0'], {'keep': true});
  });

  test('director disabled: ordinary group generation proceeds', () async {
    await config(enabled: false);
    expect(await generate(), hasLength(2));
    expect(getRoles(), hasLength(2));
    expect(requests, hasLength(2));
  });

  test(
      'independent mode off: original combined director prompt stays available',
      () async {
    await config(agent: false);
    expect(await generate(), hasLength(2));
    expect(requests, hasLength(2));
    expect(requestText(getRoles().first), contains(_private));
  });

  test('single chat with director off still generates normally', () async {
    await config(enabled: false);
    await (db.update(db.conversations)..where((t) => t.id.equals(sid))).write(
        ConversationsCompanion(
            mode: const Value('single'),
            memberIds: Value(jsonEncode([a])),
            speakerStrategy: const Value('manual')));
    cards.remove(b);
    expect(await generate(), hasLength(1));
    expect(getRoles(), hasLength(1));
  });

  test(
      'real Workspace retry keeps newer draft and never duplicates saved player or roles',
      () async {
    httpFailure = true;
    workspace = await ChatWorkspace.open(api, sid, [a, b],
        versionHistory: MessageVersionHistory(db), coordinator: false);
    final w = workspace!;
    w.updateDraft('PLAYER_INPUT');
    await w.send();
    expect(w.chat!.state.feedback?.action, '重试');
    expect(w.chat!.state.draft, 'PLAYER_INPUT');
    expect((await messages()).map((m) => m.role), ['user']);
    w.updateDraft('UNSENT_NEWER_DRAFT');
    await w.chat!.retry();
    expect(w.chat!.state.draft, 'UNSENT_NEWER_DRAFT');
    expect((await messages()).map((m) => m.role), ['user']);
    httpFailure = false;
    await w.chat!.retry();
    expect(w.chat!.state.draft, 'UNSENT_NEWER_DRAFT');
    final saved = await messages();
    expect(saved.where((m) => m.role == 'user'), hasLength(1));
    expect(saved.where((m) => m.variant == null && m.role == 'assistant'),
        hasLength(2));
    expect(saved.where((m) => m.variant == 'director_ledger'), hasLength(1));
    expect(w.chat!.state.feedback?.error, isFalse);
    await w.chat!.retry();
    expect(await messages(), saved); // completed retry action cannot replay
  });

  for (final group in [false, true]) {
    for (final groupedSource in [false, true]) {
      test(
          'R1 regeneration retry preserves version anchor group=$group existingGroup=$groupedSource',
          () async {
        final speaker = group ? b : a;
        final members = group ? [a, b] : [a];
        if (!group) {
          sid =
              (await api.createSession(mode: 'single', memberIds: members)).id;
          await config();
        }
        final bindings = await api.getSessionBindings(sid);
        final provenance = jsonEncode({
          'generation_status': 'complete',
          'card_revision_id': bindings[speaker],
        });
        final time = DateTime.utc(2026, 10, 1);
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: 'r1-player',
              sessionId: sid,
              role: 'user',
              content: const Value('PLAYER_INPUT'),
              createdAt: Value(time),
            ));
        if (groupedSource) {
          await db.into(db.messages).insert(MessagesCompanion.insert(
                id: 'r1-v0',
                sessionId: sid,
                role: 'assistant',
                characterId: Value(speaker),
                content: const Value('ORIGINAL_V0'),
                groupId: const Value('r1-group'),
                version: const Value(0),
                isSelected: const Value(false),
                provenance: Value(provenance),
                createdAt: Value(time.add(const Duration(seconds: 1))),
              ));
        }
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: 'r1-target',
              sessionId: sid,
              role: 'assistant',
              characterId: Value(speaker),
              content: const Value('ORIGINAL_TARGET'),
              groupId: Value(groupedSource ? 'r1-group' : null),
              version: Value(groupedSource ? 1 : 0),
              provenance: Value(provenance),
              createdAt: Value(time.add(const Duration(seconds: 2))),
            ));
        final before = await messages();
        workspace = await ChatWorkspace.open(api, sid, members,
            versionHistory: MessageVersionHistory(db));
        final w = workspace!;
        w.updateDraft('UNSENT_NEXT');
        httpFailure = true;
        await w.chat!.regenerate(w.chat!.state.messages.last);
        expect(await messages(), before);
        await w.chat!
            .retry(); // another failed director run must keep the same target
        expect(await messages(), before);
        final retryLabel = w.chat!.state.feedback?.action;
        httpFailure = false;
        await w.chat!.retry();
        final saved = await messages();
        final added = saved
            .where((m) =>
                m.role == 'assistant' &&
                m.variant == null &&
                !before.any((old) => old.id == m.id))
            .single;
        expect(added.groupId, groupedSource ? 'r1-group' : 'r1-target');
        expect(added.version, groupedSource ? 2 : 1);
        expect(added.characterId, speaker);
        expect(added.isSelected, isTrue);
        final source = saved.singleWhere((m) => m.id == 'r1-target');
        expect(source.groupId, added.groupId);
        expect(source.isSelected, isFalse);
        expect(source.content, 'ORIGINAL_TARGET');
        final versions = saved.where((m) => m.groupId == added.groupId);
        expect(versions, hasLength(groupedSource ? 3 : 2));
        expect(versions.where((m) => m.isSelected), hasLength(1));
        expect(saved.where((m) => m.role == 'user'), hasLength(1));
        expect(getRoles(), hasLength(1));
        expect(retryLabel, '重新生成');
        expect(w.chat!.state.draft, 'UNSENT_NEXT');
        await w.chat!.retry();
        expect(await messages(), saved);
      });
    }
  }
}
