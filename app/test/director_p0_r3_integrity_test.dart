import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/models.dart' show DirectorLedgerEvent;
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/chat/director_batch.dart';
import 'package:muse_app/core/db/app_database.dart';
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
  void Function()? speakerObserver;
  final errors = <String>[];
  final ledgers = <String>[];
  int done = 0, starts = 0;
  @override
  void onSpeakerStart(String id, String name) => starts++;
  @override
  void onToken(String id, String token) {}
  @override
  void onSpeakerEnd(String id, String message, String content) {
    speakerObserver?.call();
  }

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
  bool roleFailure = false;
  bool rolePartialFailure = false;
  String roleOutput = 'ROLE_REPLY';
  late List<Map<String, dynamic>> requests;
  Future<void> Function()? duringDirector;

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

  setUp(() async {
    oldHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-director-p0-r3-');
    await Engine.initForTesting(filePath: '${dir.path}/test.db');
    db = Engine.instance.db;
    api = legacyChatApi(db);
    output = _valid;
    httpFailure = false;
    roleFailure = false;
    rolePartialFailure = false;
    roleOutput = 'ROLE_REPLY';
    duringDirector = null;
    requests = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      requests.add(body);
      final director = body['tools'] != null;
      if (director) await duringDirector?.call();
      if (director && httpFailure || !director && roleFailure) {
        request.response.statusCode = 503;
        request.response.write('R2_SENSITIVE_HTTP_BODY');
      } else {
        request.response.headers.contentType =
            ContentType('text', 'event-stream');
        final text = director ? output : roleOutput;
        request.response.write('data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': text}
                }
              ]
            })}\n\n');
        request.response.write(!director && rolePartialFailure
            ? 'data: {"error":{"message":"R2_SENSITIVE_STREAM_BODY"}}\n\n'
            : 'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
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
    await server.close(force: true);
    await db.close();
    Engine.reset();
    HttpOverrides.global = oldHttp;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    await dir.delete(recursive: true);
  });

  Future<void> single() async {
    sid = (await api.createSession(mode: 'single', memberIds: [a])).id;
    cards = {a: cards[a]!};
    await config();
    await runtime({'agent_brief': _oldBrief});
    output = '<director_update>\nplan: $_private\nbrief: $_public\n'
        'suspicion_updates: [{"target":"A","change":5,"reason":"observable"}]\n'
        '</director_update>';
  }

  Future<ChatController> open(
      {bool coordinator = false, bool group = false}) async {
    final c = ChatController(
        gateway: ApiChatGateway(api),
        sessionId: sid,
        memberIds: group ? [a, b] : [a],
        group: group,
        coordinator: coordinator,
        versionHistory: MessageVersionHistory(db));
    addTearDown(c.dispose);
    await c.initialize();
    return c;
  }

  Future<void> assertBatch(
      {required int suspicion,
      required int ledgers,
      required int users}) async {
    final saved = await messages();
    expect(saved.where((m) => m.role == 'user'), hasLength(users));
    expect(
        saved.where((m) => m.variant == 'director_ledger'), hasLength(ledgers));
    expect(saved.where((m) => m.variant == 'suspicion_ledger'),
        hasLength(ledgers));
    final values = await loadSuspicion(db, sid);
    expect(values.isEmpty ? 0 : values.single.value, suspicion);
  }

  Future<void> lore() async {
    await (db.update(db.conversations)..where((t) => t.id.equals(sid))).write(
        const ConversationsCompanion(
            worldbook: Value(
                '[{"uid":1,"keys":["PLAYER_INPUT"],"content":"R3_REAL_LORE","sticky":2,"cooldown":4}]'),
            worldbookState:
                Value('{"sticky":{"1":2},"cooldown":{},"msg_count":7}'),
            speakerStrategy: Value('manual')));
    output = '<director_update>\nplan: $_private\nbrief: $_public\n'
        'suspicion_updates: [{"target":"A","change":5,"reason":"observable"}]\n</director_update>';
  }

  Future<Map<String, dynamic>> sql() async => {
        for (final table in ['conversations', 'messages'])
          table: [
            for (final r in await db
                .customSelect('SELECT * FROM $table ORDER BY rowid')
                .get())
              r.data
          ],
      };

  Future<void> evidence(String name, Map<String, dynamic> value) async {
    final dest = Platform.environment['P0_R3_EVIDENCE_DIR'];
    if (dest == null) return;
    await File('$dest/$name.json')
        .writeAsString(const JsonEncoder.withIndent('  ').convert(value));
    if (name.contains('original')) {
      await db.customStatement('VACUUM INTO ?', ['$dest/$name-after.sqlite']);
    }
  }

  Future<void> mutate(void Function(Map<String, dynamic>) change) async {
    final ledger =
        (await messages()).lastWhere((m) => m.variant == 'director_ledger');
    final metadata = jsonDecode(ledger.provenance!) as Map<String, dynamic>;
    change(metadata['director_batch'] as Map<String, dynamic>);
    await (db.update(db.messages)..where((t) => t.id.equals(ledger.id)))
        .write(MessagesCompanion(provenance: Value(jsonEncode(metadata))));
  }

  // These are the independent review's exact triggers, using the original
  // controller retry and real file SQLite / localhost HTTP (no mocked gateway).
  final mutations = <String, void Function(Map<String, dynamic>)>{
    'F1-original-public-plan-append': (r) =>
        r['public_prompt'] = '${r['public_prompt']}\n$_private',
    'F2-original-prepared-missing': (r) => r.remove('prepared'),
    'public-missing': (r) => r.remove('public_prompt'),
    'public-type': (r) => r['public_prompt'] = 42,
    'public-digest-mismatch': (r) => r['public_prompt_digest'] = '0' * 64,
    'public-digest-missing': (r) => r.remove('public_prompt_digest'),
    'public-rehashed-from-corruption': (r) {
      r['public_prompt'] = '${r['public_prompt']}\n$_private';
      r['public_prompt_digest'] = directorBatchDigest(r['public_prompt']);
    },
    'prepared-type': (r) => r['prepared'] = 'true',
    'prepared-null': (r) => r['prepared'] = null,
    'prepared-false-after-prepare': (r) => r['prepared'] = false,
    'matches-missing': (r) => r.remove('matches'),
    'matches-type': (r) => r['matches'] = {},
    'matches-index-type': (r) => r['matches'] = ['0'],
    'matches-out-of-range': (r) => r['matches'] = [1],
    'matches-duplicate': (r) => r['matches'] = [0, 0],
    'matches-valid-but-changed': (r) => r['matches'] = [],
    'character-before-missing': (r) => r.remove('character_scan_before'),
    'character-before-type': (r) => r['character_scan_before'] = [],
    'character-before-erased': (r) => r['character_scan_before'] = {},
    'character-before-null': (r) => r['character_scan_before'] = null,
    'character-unknown-id': (r) =>
        (r['character_scan_before'] as Map)['OTHER_SESSION_CHARACTER'] = {},
    'character-counter-type': (r) =>
        (r['character_scan_before'] as Map).values.first['msg_count'] = '7',
    'character-counter-unknown': (r) =>
        (r['character_scan_before'] as Map).values.first['private'] = 'bad',
    'session-before-missing': (r) => r.remove('session_scan_before'),
    'session-after-type': (r) => r['session_scan_after'] = [],
    'session-after-count': (r) => r['session_scan_after'] = {
          'sticky': {'1': 1},
          'cooldown': {},
          'msg_count': 9
        },
    'phase-digest-missing': (r) => r.remove('phase_digest'),
    'phase-digest-type': (r) => r['phase_digest'] = false,
    'integrity-version-missing': (r) => r.remove('integrity_version'),
    'target-type': (r) => r['target_id'] = [],
  };

  for (final group in [false, true]) {
    for (final entry in mutations.entries) {
      test('R3 ${entry.key} group=$group blocks with exact SQLite preservation',
          () async {
        if (!group) await single();
        await lore();
        final c = await open(group: group);
        if (group) c.selectSpeaker(a);
        roleFailure = true;
        c.updateDraft('PLAYER_INPUT');
        await c.send();
        final state = (await row()).worldbookState;
        expect(jsonDecode(state!)['msg_count'], 8);
        expect(jsonDecode(state)['sticky'], {'session:$sid::1': 1});
        expect(requestText(getRoles().first), contains('R3_REAL_LORE'));
        await assertBatch(suspicion: 5, ledgers: 1, users: 1);
        await mutate(entry.value);
        final before = await sql();
        final dest = Platform.environment['P0_R3_EVIDENCE_DIR'];
        if (dest != null && entry.key.contains('original')) {
          await db.customStatement('VACUUM INTO ?',
              ['$dest/${entry.key}-group-$group-before.sqlite']);
        }
        final count = getRoles().length;
        roleFailure = false;
        await c.retry();
        final after = await sql();
        // Record before expectations so a failing red test preserves the actual
        // request and database outcome, including silent credential rewriting.
        await evidence('${entry.key}-group-$group', {
          'before': before,
          'after': after,
          'role_count_before': count,
          'roles': getRoles(),
          'director_calls': requests.where((r) => r['tools'] != null).length,
          'feedback': c.state.feedback?.message,
        });
        expect(after, before);
        expect((await row()).worldbookState, state);
        expect(getRoles(), hasLength(count));
        expect(getRoles().map(requestText).join(), isNot(contains(_private)));
        expect(requests.where((r) => r['tools'] != null), hasLength(1));
        expect(c.state.feedback?.message,
            contains('director_identity_unverified'));
        await assertBatch(suspicion: 5, ledgers: 1, users: 1);
      });
    }
    for (final action in ['reply', 'regenerate', 'continue']) {
      test('R3 valid prepared retry $action group=$group survives file reopen',
          () async {
        if (!group) await single();
        await lore();
        final c = await open(group: group);
        if (group) c.selectSpeaker(a);
        c.updateDraft('PLAYER_INPUT');
        if (action == 'reply') roleFailure = true;
        await c.send();
        if (action != 'reply') {
          rolePartialFailure = true;
          if (action == 'regenerate') {
            await c.regenerate(c.state.messages
                .lastWhere((m) => !m.isUser && m.variant == null));
          } else {
            await c.continueConversation();
          }
        }
        final state = (await row()).worldbookState;
        final directorCount = requests.where((r) => r['tools'] != null).length;
        final original =
            (await messages()).where((m) => m.role == 'user').length;
        final rolesBefore = getRoles().length;
        final events = _Events();
        await db.close();
        Engine.reset();
        await Engine.initForTesting(filePath: '${dir.path}/test.db');
        db = Engine.instance.db;
        api = legacyChatApi(db);
        // The controller's gateway intentionally retains its original database,
        // so reopen via the existing low-level receipt retry as in R2 recovery.
        roleFailure = false;
        rolePartialFailure = false;
        if (action == 'reply') {
          await generate(retry: true, events: events);
        } else {
          // Controller retry itself is exercised for each action below without
          // reopening its owned API connection.
          final ledger = (await messages())
              .lastWhere((m) => m.variant == 'director_ledger');
          final receipt = jsonDecode(ledger.provenance!)['director_batch'];
          final target = (await messages())
              .lastWhere((m) => m.variant == null && m.role == 'assistant');
          await handleUser(db,
              sessionId: sid,
              content:
                  action == 'continue' ? '[Continue the conversation]' : '',
              cards: cards,
              defaultProvider: 'p0wire:director',
              skipUserSave: true,
              directorRetry: true,
              events: events,
              directorOperationId: receipt['operation_id'] as String,
              replyToMessageId: action == 'regenerate' ? target.id : null);
        }
        expect((await row()).worldbookState, state);
        expect(events.errors, isEmpty);
        expect(getRoles().length, greaterThan(rolesBefore));
        expect(requests.where((r) => r['tools'] != null),
            hasLength(directorCount));
        expect((await messages()).where((m) => m.role == 'user'),
            hasLength(original));
        expect(getRoles().last['messages'], isNotEmpty);
        expect(getRoles().map(requestText).join(), isNot(contains(_private)));
      });
      test('R3 valid original controller $action retry group=$group', () async {
        if (!group) await single();
        await lore();
        final c = await open(group: group);
        if (group) c.selectSpeaker(a);
        c.updateDraft('PLAYER_INPUT');
        if (action == 'reply') roleFailure = true;
        await c.send();
        if (action != 'reply') {
          rolePartialFailure = true;
          if (action == 'regenerate') {
            await c.regenerate(c.state.messages
                .lastWhere((m) => !m.isUser && m.variant == null));
          } else {
            await c.continueConversation();
          }
        }
        final state = (await row()).worldbookState;
        final count = requests.where((r) => r['tools'] != null).length;
        final roles = getRoles().length;
        roleFailure = false;
        rolePartialFailure = false;
        await c.retry();
        expect(c.state.feedback?.error, isFalse);
        expect(getRoles().length, greaterThan(roles));
        expect(requests.where((r) => r['tools'] != null), hasLength(count));
        expect((await row()).worldbookState, state);
      });
    }
  }

  for (final group in [false, true]) {
    test('R3 legal prepared false cancellation prepares once group=$group',
        () async {
      if (!group) await single();
      await lore();
      final cancel = ChatCancellation();
      final gateway = ApiChatGateway(api);
      final first = await gateway.generate(
          ChatTurnRequest(
              sessionId: sid,
              storyLineId: 'main',
              content: 'PLAYER_INPUT',
              cards: cards,
              memberRevisions: await api.getSessionBindings(sid),
              coordinator: false),
          cancel, (event) {
        if (event is DirectorLedgerEvent) cancel.cancel();
      });
      expect(first.outcome, ChatTurnOutcome.cancelled);
      expect(jsonDecode((await row()).worldbookState!)['msg_count'], 7);
      final ledger =
          (await messages()).singleWhere((m) => m.variant == 'director_ledger');
      expect(
          jsonDecode(ledger.provenance!)['director_batch']['prepared'], false);
      final result = await gateway.generate(
          ChatTurnRequest(
              sessionId: sid,
              storyLineId: 'main',
              content: 'PLAYER_INPUT',
              cards: cards,
              memberRevisions: await api.getSessionBindings(sid),
              coordinator: false,
              skipUserSave: true,
              directorRetry: true,
              directorOperationId: first.directorOperationId),
          ChatCancellation(),
          (_) {});
      expect(result.outcome, ChatTurnOutcome.committed);
      expect(jsonDecode((await row()).worldbookState!)['msg_count'], 8);
      expect(requests.where((r) => r['tools'] != null), hasLength(1));
      expect(getRoles().map(requestText).join(), contains('R3_REAL_LORE'));
      await evidence('legal-unprepared-$group',
          {'sqlite': await sql(), 'roles': getRoles()});
    });
    test(
        'R3 coordinator failure leaves actual lore and ledgers in live DB untouched group=$group',
        () async {
      if (!group) await single();
      await lore();
      final before = await sql();
      final c = await open(group: group, coordinator: true);
      if (group) c.selectSpeaker(a);
      roleFailure = true;
      c.updateDraft('PLAYER_INPUT');
      await c.send();
      expect(await sql(), before);
      await c.retry();
      expect(await sql(), before);
      roleFailure = false;
      await c.retry();
      expect(c.state.feedback?.error, isFalse);
      expect(jsonDecode((await row()).worldbookState!)['msg_count'], 8);
      await assertBatch(suspicion: 5, ledgers: 1, users: 1);
      await evidence('coordinator-$group',
          {'before': before, 'after': await sql(), 'roles': getRoles()});
    });
  }

  test(
      'R3 actual director HTTP cancellation leaves real lore untouched then retry succeeds',
      () async {
    await single();
    await lore();
    final before = await sql();
    final arrived = Completer<void>(), release = Completer<void>();
    duringDirector = () async {
      arrived.complete();
      await release.future;
    };
    final token = CancelToken();
    final pending = generate(token: token);
    await arrived.future.timeout(const Duration(seconds: 5));
    token.cancel();
    await pending;
    release.complete();
    duringDirector = null;
    expect((await row()).worldbookState,
        (before['conversations'] as List).last['worldbook_state']);
    expect(getRoles(), isEmpty);
    await generate(retry: true);
    expect(jsonDecode((await row()).worldbookState!)['msg_count'], 8);
  });

  test('R3 valid R2 prepared receipt reconstructed without new digests',
      () async {
    await single();
    await lore();
    final c = await open();
    roleFailure = true;
    c.updateDraft('PLAYER_INPUT');
    await c.send();
    await mutate((r) {
      for (final k in [
        'integrity_version',
        'public_prompt_digest',
        'phase_digest',
        'session_scan_before',
        'session_scan_after'
      ]) {
        r.remove(k);
      }
    });
    final state = (await row()).worldbookState;
    roleFailure = false;
    await c.retry();
    expect(c.state.feedback?.error, isFalse);
    expect(getRoles(), hasLength(2));
    expect((await row()).worldbookState, state);
  });
  test('R3 legacy corrupted public prompt still blocks by trusted projection',
      () async {
    await single();
    await lore();
    final c = await open();
    roleFailure = true;
    c.updateDraft('PLAYER_INPUT');
    await c.send();
    await mutate((r) {
      for (final k in [
        'integrity_version',
        'public_prompt_digest',
        'phase_digest',
        'session_scan_before',
        'session_scan_after'
      ]) {
        r.remove(k);
      }
      r['public_prompt'] = '${r['public_prompt']}\n$_private';
    });
    final before = await sql();
    roleFailure = false;
    await c.retry();
    expect(await sql(), before);
    expect(getRoles(), hasLength(1));
    expect(c.state.feedback?.message, contains('director_identity_unverified'));
  });

  test(
      'R3 partial group cadence and memory compaction do not invalidate public snapshot',
      () async {
    await lore();
    final c = await open(group: true);
    c.selectSpeaker(a);
    rolePartialFailure = true;
    c.updateDraft('PLAYER_INPUT');
    await c.send();
    final conv = await row();
    final view = await loadGameEngineView(db, conv);
    final config = DirectorConfig.fromJson(
        Map<String, dynamic>.from(view['director'] as Map));
    await writeDirectorRuntime(
        db,
        sid,
        config.copyWith(
            turnsSinceReview: config.turnsSinceReview + 3,
            directorMemory: 'COMPACTED_MEMORY',
            directorMemoryWatermark: 1));
    final roles = getRoles().length;
    rolePartialFailure = false;
    await c.retry();
    expect(c.state.feedback?.error, isFalse);
    expect(getRoles().length, greaterThan(roles));
    expect(requests.where((r) => r['tools'] != null), hasLength(1));
  });

  for (final corrupt in [false, true]) {
    test('R3 nonempty character counters retry corrupt=$corrupt', () async {
      await api.updateCard(a, {
        'name': 'A',
        'default_model_id': 'p0wire:actorA',
        'character_book': {
          'entries': [
            {
              'uid': 1,
              'keys': ['PLAYER_INPUT'],
              'content': 'R3_CHARACTER_REAL_LORE',
              'sticky': 2,
              'cooldown': 4
            },
            {
              'uid': 2,
              'keys': ['PLAYER_INPUT'],
              'content': 'R3_CHARACTER_COOLED_LORE',
              'sticky': 2,
              'cooldown': 4
            },
          ]
        }
      });
      // Session bindings freeze the character revision, so create the session
      // only after publishing the real character-book revision.
      await single();
      await lore();
      final state =
          jsonDecode((await row()).worldbookState!) as Map<String, dynamic>;
      state['chars'] = {
        a: {
          'sticky': {'1': 2},
          'cooldown': {'2': 3},
          'msg_count': 7
        }
      };
      await (db.update(db.conversations)..where((t) => t.id.equals(sid))).write(
          ConversationsCompanion(worldbookState: Value(jsonEncode(state))));
      final c = await open();
      roleFailure = true;
      c.updateDraft('PLAYER_INPUT');
      await c.send();
      final saved = (await row()).worldbookState;
      final char = jsonDecode(saved!)['chars'][a];
      expect(char['msg_count'], 8);
      expect(char['sticky'], {'$a::1': 1});
      expect(char['cooldown'], {'$a::2': 2});
      expect(
          requestText(getRoles().single), contains('R3_CHARACTER_REAL_LORE'));
      expect(requestText(getRoles().single),
          isNot(contains('R3_CHARACTER_COOLED_LORE')));
      if (corrupt) {
        await mutate(
            (r) => (r['character_scan_before'] as Map)[a]['msg_count'] = 8);
      }
      final before = await sql();
      roleFailure = false;
      await c.retry();
      expect((await row()).worldbookState, saved);
      if (corrupt) {
        expect(await sql(), before);
        expect(getRoles(), hasLength(1));
        expect(c.state.feedback?.message,
            contains('director_identity_unverified'));
      } else {
        expect(getRoles(), hasLength(2));
        expect(c.state.feedback?.error, isFalse);
      }
      await evidence('character-counters-$corrupt',
          {'before': before, 'after': await sql(), 'roles': getRoles()});
    });
  }

  test(
      'R3 group cancellation and new character checkpoint preserve immutable scan origins',
      () async {
    for (final id in [a, b]) {
      final card = {
        'name': id == a ? 'A' : 'B',
        'default_model_id': id == a ? 'p0wire:actorA' : 'p0wire:actorB',
        'character_book': {
          'entries': [
            {
              'uid': 1,
              'keys': ['PLAYER_INPUT'],
              'content': 'R3_GROUP_CHARACTER_LORE',
              'sticky': 2,
              'cooldown': 4
            }
          ]
        }
      };
      await api.updateCard(id, card);
      cards[id] = card;
    }
    sid = (await api.createSession(mode: 'group', memberIds: [a, b])).id;
    await config();
    await runtime({'agent_brief': _oldBrief});
    await lore();
    final initial =
        jsonDecode((await row()).worldbookState!) as Map<String, dynamic>;
    initial['chars'] = {
      for (final id in [a, b])
        id: {
          'sticky': {'1': 2},
          'cooldown': {},
          'msg_count': 7
        }
    };
    await (db.update(db.conversations)..where((t) => t.id.equals(sid))).write(
        ConversationsCompanion(
            speakerStrategy: const Value('all'),
            worldbookState: Value(jsonEncode(initial))));
    final token = CancelToken();
    await generate(
        token: token, events: _Events()..speakerObserver = token.cancel);
    expect(getRoles(), hasLength(1));
    roleFailure = true;
    await generate(retry: true);
    final prepared = (await row()).worldbookState;
    for (final id in [a, b]) {
      expect(jsonDecode(prepared!)['chars'][id]['msg_count'], 8);
      expect(jsonDecode(prepared)['chars'][id]['sticky'], {'$id::1': 1});
    }
    roleFailure = false;
    final events = _Events();
    await generate(retry: true, events: events);
    await evidence('immutable-group-checkpoints',
        {'sqlite': await sql(), 'roles': getRoles()});
    expect(events.errors, isEmpty);
    expect((await row()).worldbookState, prepared);
    expect(requests.where((r) => r['tools'] != null), hasLength(1));
    final ledger =
        (await messages()).singleWhere((m) => m.variant == 'director_ledger');
    final scans = jsonDecode(ledger.provenance!)['director_batch']
        ['character_scan_before'];
    for (final id in [a, b]) {
      expect(scans[id]['sticky'], {'1': 2});
    }
  });

  for (final marker in [null, false, 'true', 'empty-checkpoint']) {
    test('R3 legacy unverifiable stage marker $marker stops unchanged',
        () async {
      await single();
      await lore();
      final c = await open();
      roleFailure = true;
      c.updateDraft('PLAYER_INPUT');
      await c.send();
      await mutate((r) {
        for (final k in [
          'integrity_version',
          'public_prompt_digest',
          'phase_digest',
          'session_scan_before',
          'session_scan_after'
        ]) {
          r.remove(k);
        }
        if (marker == 'empty-checkpoint') {
          r['character_scan_before'] = {};
        } else if (marker == null) {
          r.remove('prepared');
        } else {
          r['prepared'] = marker;
        }
      });
      final before = await sql();
      roleFailure = false;
      await c.retry();
      expect(await sql(), before);
      expect(getRoles(), hasLength(1));
      expect(
          c.state.feedback?.message, contains('director_identity_unverified'));
    });
  }
}
