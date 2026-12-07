import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/models.dart' show DirectorLedgerEvent;
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/util.dart';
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
  bool roleFailure = false;
  bool rolePartialFailure = false;
  String roleOutput = 'ROLE_REPLY';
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

  setUp(() async {
    oldHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-director-p0-');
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

  Future<void> single() async {
    sid = (await api.createSession(mode: 'single', memberIds: [a])).id;
    cards = {a: cards[a]!};
    await config();
    await runtime({'agent_brief': _oldBrief});
    output = '<director_update>\nplan: $_private\nbrief: $_public\n'
        'suspicion_updates: [{"target":"A","change":5,"reason":"observable"}]\n'
        '</director_update>';
  }

  Future<ChatController> open({bool coordinator = false}) async {
    final c = ChatController(
        gateway: ApiChatGateway(api),
        sessionId: sid,
        memberIds: [a],
        group: false,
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

  for (final coordinator in [false, true]) {
    test(
        'R2 committed director and repeated role failure retry coordinator=$coordinator',
        () async {
      await single();
      final w = await open(coordinator: coordinator);
      roleFailure = true;
      w.updateDraft('PLAYER_INPUT');
      await w.send();
      await assertBatch(
          suspicion: coordinator ? 0 : 5,
          ledgers: coordinator ? 0 : 1,
          users: coordinator ? 0 : 1);
      await w.retry();
      await w.retry();
      await assertBatch(
          suspicion: coordinator ? 0 : 5,
          ledgers: coordinator ? 0 : 1,
          users: coordinator ? 0 : 1);
      roleFailure = false;
      await w.retry();
      await assertBatch(suspicion: 5, ledgers: 1, users: 1);
      expect(
          (await messages())
              .where((m) => m.variant == null && m.role == 'assistant'),
          hasLength(1));
      expect(requests.where((r) => r['tools'] != null),
          hasLength(coordinator ? 4 : 1));
      expect(requestText(getRoles().last), contains(_public));
      expect(requestText(getRoles().last), isNot(contains(_private)));
    });
  }
  test('R2 cancel after batch commit then retry reuses batch', () async {
    await single();
    final token = CancelToken();
    final events = _Events()..ledgerObserver = token.cancel;
    await generate(events: events, token: token);
    await assertBatch(suspicion: 5, ledgers: 1, users: 1);
    await generate(retry: true);
    await assertBatch(suspicion: 5, ledgers: 1, users: 1);
    expect(requests.where((r) => r['tools'] != null), hasLength(1));
  });
  Future<void> record(String label) async {
    final dest = Platform.environment['P0_R2_EVIDENCE_DIR'];
    if (dest == null) return;
    final saved = await messages();
    await File('$dest/$label.json')
        .writeAsString(const JsonEncoder.withIndent('  ').convert({
      'requests': getRoles(),
      'director_requests': requests.where((r) => r['tools'] != null).length,
      'suspicion':
          (await loadSuspicion(db, sid)).map((e) => e.toJson()).toList(),
      'messages': [
        for (final m in saved)
          {
            'id': m.id,
            'role': m.role,
            'variant': m.variant,
            'version': m.version,
            'group': m.groupId,
            'selected': m.isSelected,
            'character': m.characterId,
            'provenance':
                m.provenance == null ? null : jsonDecode(m.provenance!)
          }
      ],
      'worldbook_state': jsonDecode((await row()).worldbookState ?? '{}'),
    }));
  }

  for (final status in ['active', 'available']) {
    for (final old in [false, true]) {
      test('R2 actual role HTTP event isolation $status old=$old', () async {
        await single();
        await writeConfigOverrides(db, sid, {
          'director': {
            'events': [
              {
                'id': 'r2event',
                'pack_id': 'custom',
                'name': 'PUBLIC_EVENT_NAME',
                'status': status,
                'summary': 'R2_PRIVATE_SUMMARY',
                if (!old) 'public_summary': 'R2_PUBLIC_EVENT_SUMMARY',
                if (!old) 'director_instruction_note': 'R2_PRIVATE_NOTE',
                'hidden_truth': 'R2_PRIVATE_TRUTH',
                'description_markdown': 'R2_UNVERIFIED_DESCRIPTION',
              }
            ]
          }
        });
        await generate();
        final sent = requestText(getRoles().single);
        expect(sent, contains(_public));
        if (!old) expect(sent, contains('R2_PUBLIC_EVENT_SUMMARY'));
        for (final marker in ['R2_PRIVATE_', 'R2_UNVERIFIED', _private]) {
          expect(sent, isNot(contains(marker)));
          expect((await messages()).map((m) => m.provenance).join(),
              isNot(contains(marker)));
        }
        final privateRequest = requestText(requests.first);
        expect(privateRequest, contains('R2_PRIVATE_TRUTH'));
        expect(privateRequest, contains('R2_PRIVATE_SUMMARY'));
        if (!old) expect(privateRequest, contains('R2_PRIVATE_NOTE'));
        await record('http-$status-old-$old');
      });
    }
  }
  test('R2 actual HTTP retains verified built-in description', () async {
    await single();
    final event = allDirectorEventTemplates()
        .first
        .copyWith(status: DirectorEventStatus.active);
    await writeConfigOverrides(db, sid, {
      'director': {
        'events': [event.toJson()]
      }
    });
    await generate();
    expect(requestText(getRoles().single), contains(event.publicSummary));
    expect(requestText(getRoles().single),
        contains(event.descriptionMarkdown.split('\n').first));
    await record('http-shipped-description');
  });
  test('R2 malformed event fields conservatively stop before model calls',
      () async {
    await single();
    await writeConfigOverrides(db, sid, {
      'director': {
        'events': [
          {
            'id': 'bad',
            'public_summary': {'private': 'R2_PRIVATE_MALFORMED'},
            'summary': 'R2_PRIVATE_FALLBACK'
          }
        ]
      }
    });
    final before = await row();
    final e = _Events();
    await generate(events: e);
    expect(e.errors.single, startsWith('director_'));
    expect(await row(), before);
    expect(requests, isEmpty);
  });
  test('R2 actual role provenance stores safe leak identifiers', () async {
    const secret = 'R2_NEEDLE_SECRET_LONG_TEXT';
    // A is the speaking character; B supplies the forbidden needle.
    await api.updateCard(b, {'name': 'B', 'private': secret});
    sid = (await api.createSession(mode: 'group', memberIds: [a, b])).id;
    await config(agent: false, enabled: false);
    cards = {
      a: {'name': 'A', 'default_model_id': 'p0wire:actorA'},
      b: {'name': 'B', 'private': secret}
    };
    roleOutput = secret;
    await handleUser(db,
        sessionId: sid,
        content: 'PLAYER_INPUT',
        cards: cards,
        onlySpeakerId: a,
        defaultProvider: 'p0wire:actorA');
    final role = (await messages()).singleWhere((m) => m.characterId == a);
    final provenance = jsonDecode(role.provenance!);
    expect(provenance['leak_warnings'], ['privacy_hit_1']);
    expect(role.provenance, isNot(contains('r2_needle_se')));
    expect(role.provenance, isNot(contains(secret)));
    await record('safe-role-provenance');
  });
  test('R2 transaction rollback with real sticky cooldown entries retries once',
      () async {
    await single();
    await (db.update(db.conversations)..where((t) => t.id.equals(sid))).write(
        ConversationsCompanion(
            worldbook: Value(jsonEncode([
              {
                'uid': 1,
                'keys': ['PLAYER_INPUT'],
                'content': 'REAL_LORE_1',
                'sticky': 2,
                'cooldown': 4
              },
              {
                'uid': 2,
                'keys': ['PLAYER_INPUT'],
                'content': 'REAL_LORE_2',
                'sticky': 2,
                'cooldown': 4
              },
            ])),
            worldbookState: const Value(
                '{"sticky":{"1":2},"cooldown":{"2":3},"msg_count":7}')));
    final before = await row();
    await db.customStatement("CREATE TRIGGER r2_fail BEFORE INSERT ON messages "
        "WHEN NEW.variant = 'director_ledger' BEGIN SELECT RAISE(ABORT, 'R2_PRIVATE_SQL'); END");
    await generate();
    expect(await row(), before);
    expect(await loadSuspicion(db, sid), isEmpty);
    expect((await messages()).map((m) => m.role), ['user']);
    await record('rollback-before-retry');
    await db.customStatement('DROP TRIGGER r2_fail');
    await generate(retry: true);
    final state = jsonDecode((await row()).worldbookState!);
    expect((state['sticky'] as Map).values.single, 1);
    expect((state['cooldown'] as Map).values.single, 2);
    expect(state['msg_count'], 8);
    await assertBatch(suspicion: 5, ledgers: 1, users: 1);
    expect(requestText(getRoles().single), contains('REAL_LORE_1'));
    expect(requestText(getRoles().single), isNot(contains('REAL_LORE_2')));
    await record('rollback-after-retry');
  });
  test(
      'R2 director HTTP cancellation with actual entries leaves counters unchanged',
      () async {
    await single();
    await (db.update(db.conversations)..where((t) => t.id.equals(sid))).write(
        const ConversationsCompanion(
            worldbook: Value(
                '[{"uid":1,"keys":["PLAYER_INPUT"],"content":"REAL_LORE","sticky":2,"cooldown":4}]'),
            worldbookState:
                Value('{"sticky":{"1":1},"cooldown":{},"msg_count":7}')));
    final before = await row();
    final token = CancelToken();
    final arrived = Completer<void>(), release = Completer<void>();
    duringDirector = () async {
      arrived.complete();
      await release.future;
    };
    final pending = generate(token: token);
    await arrived.future.timeout(const Duration(seconds: 5));
    token.cancel();
    await pending.timeout(const Duration(seconds: 5));
    release.complete();
    expect(await row(), before);
    expect(await loadSuspicion(db, sid), isEmpty);
    expect(getRoles(), isEmpty);
    await record('cancel-during-director-counters');
  });
  test(
      'R2 postcommit cancel and repeated role retries tick worldbook only once',
      () async {
    await single();
    await (db.update(db.conversations)..where((t) => t.id.equals(sid))).write(
        const ConversationsCompanion(
            worldbook: Value(
                '[{"uid":1,"keys":["PLAYER_INPUT"],"content":"REAL_LORE","sticky":2,"cooldown":4}]'),
            worldbookState:
                Value('{"sticky":{"1":1},"cooldown":{},"msg_count":7}')));
    final before = (await row()).worldbookState;
    final token = CancelToken();
    await generate(
        events: _Events()..ledgerObserver = token.cancel, token: token);
    expect((await row()).worldbookState, before);
    roleFailure = true;
    await generate(retry: true);
    final state = (await row()).worldbookState;
    expect((jsonDecode(state!)['cooldown'] as Map).values.single, 3);
    expect(jsonDecode(state)['msg_count'], 8);
    await record('postcommit-role-failure-state');
    await generate(retry: true);
    roleFailure = false;
    await generate(retry: true);
    expect((await row()).worldbookState, state);
    await assertBatch(suspicion: 5, ledgers: 1, users: 1);
    await record('postcommit-retries-same-state');
  });
  for (final group in [false, true]) {
    test(
        'R2 regeneration partial failure retry preserves version and director batch group=$group',
        () async {
      if (!group) await single();
      final c = ChatController(
          gateway: ApiChatGateway(api),
          sessionId: sid,
          memberIds: group ? [a, b] : [a],
          group: group,
          versionHistory: MessageVersionHistory(db));
      addTearDown(c.dispose);
      await c.initialize();
      if (group) c.selectSpeaker(a);
      c.updateDraft('PLAYER_INPUT');
      await c.send();
      final target = c.state.messages.lastWhere(
          (m) => m.characterId == (group ? b : a) && m.variant == null);
      final count = (await messages())
          .where((m) => m.variant == 'director_ledger')
          .length;
      rolePartialFailure = true;
      await c.regenerate(target);
      expect(c.state.feedback?.action, '重新生成');
      await record('regenerate-partial-group-$group');
      await c.retry();
      rolePartialFailure = false;
      await c.retry();
      final saved = await messages();
      expect(saved.where((m) => m.role == 'user'), hasLength(1));
      expect(saved.where((m) => m.variant == 'director_ledger'),
          hasLength(count + 1));
      final original = saved.singleWhere((m) => m.id == target.messageId);
      final siblings =
          saved.where((m) => m.groupId == original.groupId).toList();
      expect(siblings.map((m) => m.version), [0, 1, 2, 3]);
      expect(siblings.where((m) => m.isSelected).single.version, 3);
      expect(siblings.map((m) => m.characterId).toSet(), {target.characterId});
      expect(original.content, target.content);
      expect(c.state.feedback?.error, isFalse);
      await record('regenerate-success-group-$group');
    });
  }
  test('R2 changed player message cannot inherit a committed batch', () async {
    await single();
    final c = await open();
    roleFailure = true;
    c.updateDraft('PLAYER_INPUT');
    await c.send();
    final player = (await messages()).singleWhere((m) => m.role == 'user');
    await (db.update(db.messages)..where((t) => t.id.equals(player.id)))
        .write(const MessagesCompanion(content: Value('EDITED_INPUT')));
    final before = await messages();
    roleFailure = false;
    await c.retry();
    expect(await messages(), before);
    expect(c.state.feedback?.message, contains('director_identity_unverified'));
    await assertBatch(suspicion: 5, ledgers: 1, users: 1);
    expect(requests.where((r) => r['tools'] != null), hasLength(1));
  });
  test('R2 old unscoped ledger is reported without replay or guessed reuse',
      () async {
    await single();
    final token = CancelToken();
    await generate(
        events: _Events()..ledgerObserver = token.cancel, token: token);
    final ledger =
        (await messages()).singleWhere((m) => m.variant == 'director_ledger');
    await (db.update(db.messages)..where((t) => t.id.equals(ledger.id)))
        .write(const MessagesCompanion(provenance: Value(null)));
    final before = await messages();
    final e = _Events();
    await generate(events: e, retry: true);
    expect(e.errors.single, startsWith('director_identity_unverified'));
    expect(await messages(), before);
    await assertBatch(suspicion: 5, ledgers: 1, users: 1);
    expect(getRoles(), isEmpty);
  });
  test('R2 fresh continuation is a new explicit director operation', () async {
    await single();
    final c = await open();
    c.updateDraft('PLAYER_INPUT');
    await c.send();
    await c.continueConversation();
    await assertBatch(suspicion: 10, ledgers: 2, users: 1);
    final ids = (await messages())
        .where((m) => m.variant == 'director_ledger')
        .map((m) => jsonDecode(m.provenance!)['director_batch']['operation_id'])
        .toSet();
    expect(ids, hasLength(2));
  });

  test(
      'R2 real character book counters remain identical across repeated retries',
      () async {
    await api.updateCard(a, {
      'name': 'A',
      'default_model_id': 'p0wire:actorA',
      'character_book': {
        'entries': [
          {
            'uid': 1,
            'keys': ['PLAYER_INPUT'],
            'content': 'CHAR_REAL_LORE',
            'sticky': 2,
            'cooldown': 4
          },
          {
            'uid': 2,
            'keys': ['PLAYER_INPUT'],
            'content': 'CHAR_COOLDOWN_LORE',
            'sticky': 2,
            'cooldown': 4
          },
        ]
      }
    });
    await single();
    await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
        .write(ConversationsCompanion(
            worldbookState: Value(jsonEncode({
      'chars': {
        a: {
          'sticky': {'1': 2},
          'cooldown': {'2': 3},
          'msg_count': 7
        }
      }
    }))));
    final before = (await row()).worldbookState;
    httpFailure = true;
    final c = await open();
    c.updateDraft('PLAYER_INPUT');
    await c.send();
    expect((await row()).worldbookState, before);
    httpFailure = false;
    roleFailure = true;
    await c.retry();
    final state = (await row()).worldbookState;
    final counters = jsonDecode(state!)['chars'][a];
    expect((counters['sticky'] as Map).values.single, 1);
    expect((counters['cooldown'] as Map).values.single, 2);
    expect(counters['msg_count'], 8);
    await c.retry();
    roleFailure = false;
    await c.retry();
    expect((await row()).worldbookState, state);
    expect(requestText(getRoles().last), contains('CHAR_REAL_LORE'));
    expect(requestText(getRoles().last), isNot(contains('CHAR_COOLDOWN_LORE')));
    await record('character-counters-repeated-retry');
  });

  test('R2 activated event private note stays out of retry HTTP and provenance',
      () async {
    await single();
    await writeConfigOverrides(db, sid, {
      'director': {
        'events': [
          {
            'id': 'r2event',
            'name': 'Public event',
            'public_summary': 'PUBLIC_ACTIVATED_EVENT'
          }
        ]
      }
    });
    await runtime({'turns_since_review': 4});
    output = '<director_update>\nplan: $_private\nbrief: $_public\n'
        'event: r2event activate R2_PRIVATE_MUTATED_NOTE\n'
        'suspicion_updates: [{"target":"A","change":5,"reason":"observable"}]\n</director_update>';
    final c = await open();
    roleFailure = true;
    c.updateDraft('PLAYER_INPUT');
    await c.send();
    roleFailure = false;
    await c.retry();
    await assertBatch(suspicion: 5, ledgers: 1, users: 1);
    final sent = requestText(getRoles().last);
    expect(sent, contains('PUBLIC_ACTIVATED_EVENT'));
    expect(sent, contains(_public));
    expect(sent, isNot(contains('R2_PRIVATE_MUTATED_NOTE')));
    expect(
        (await messages())
            .map((m) => '${m.provenance}${m.variant == null ? '' : m.content}')
            .join(),
        isNot(contains('R2_PRIVATE_MUTATED_NOTE')));
    await record('activated-event-retry');
  });
  for (final mutation in [
    'same-text-new-player',
    'runtime',
    'missing-receipt'
  ]) {
    test(
        'R2 retry rejects changed batch identity $mutation without additional writes',
        () async {
      await single();
      final c = await open();
      roleFailure = true;
      c.updateDraft('PLAYER_INPUT');
      await c.send();
      final ledger =
          (await messages()).singleWhere((m) => m.variant == 'director_ledger');
      if (mutation == 'same-text-new-player') {
        await db.into(db.messages).insert(MessagesCompanion.insert(
            id: newId(),
            sessionId: sid,
            role: 'user',
            content: const Value('PLAYER_INPUT')));
      } else if (mutation == 'runtime') {
        await runtime({'agent_brief': 'CHANGED_PUBLIC_BRIEF'});
      } else {
        await (db.update(db.messages)..where((t) => t.id.equals(ledger.id)))
            .write(const MessagesCompanion(provenance: Value(null)));
      }
      final before = await messages();
      final conv = await row();
      roleFailure = false;
      await c.retry();
      expect(await messages(), before);
      expect(await row(), conv);
      expect(
          c.state.feedback?.message, contains('director_identity_unverified'));
      expect(requests.where((r) => r['tools'] != null), hasLength(1));
    });
  }
  test('R2 another session cannot borrow a committed operation identity',
      () async {
    await single();
    roleFailure = true;
    await generate();
    final ledger =
        (await messages()).singleWhere((m) => m.variant == 'director_ledger');
    final id = jsonDecode(ledger.provenance!)['director_batch']['operation_id']
        as String;
    sid = (await api.createSession(mode: 'single', memberIds: [a])).id;
    await config();
    final before = await row();
    final e = _Events();
    // W2-1b-R1：非重试请求携带已提交批次的操作 ID（P0 others 检索路径，
    // 无 directorRetry → 不触发快照恢复），由 P0 原检查本身拒绝。
    await handleUser(db,
        sessionId: sid,
        content: 'PLAYER_INPUT',
        cards: cards,
        defaultProvider: 'p0wire:director',
        skipUserSave: true,
        directorOperationId: id,
        events: e);
    expect(e.errors.single, startsWith('director_identity_unverified'));
    expect(await messages(), isEmpty);
    expect(await row(), before);
  });
  test('R2 file reopen preserves committed cancellation receipt', () async {
    await single();
    final token = CancelToken();
    await generate(
        events: _Events()..ledgerObserver = token.cancel, token: token);
    final ledger =
        (await messages()).singleWhere((m) => m.variant == 'director_ledger');
    await db.close();
    Engine.reset();
    await Engine.initForTesting(filePath: '${dir.path}/test.db');
    db = Engine.instance.db;
    api = legacyChatApi(db);
    await generate(retry: true);
    await assertBatch(suspicion: 5, ledgers: 1, users: 1);
    expect(
        (await messages())
            .singleWhere((m) => m.variant == 'director_ledger')
            .id,
        ledger.id);
    await record('file-reopen-retry');
  });
  test('R2 new player turn with identical text has an independent batch',
      () async {
    await single();
    await generate();
    await generate();
    await assertBatch(suspicion: 10, ledgers: 2, users: 2);
    final saved = await messages();
    expect(saved.where((m) => m.variant == null && m.role == 'assistant'),
        hasLength(2));
  });
  test('R2 actual group gateway postcommit cancel keeps receipt for retry',
      () async {
    final gateway = ApiChatGateway(api);
    final cancel = ChatCancellation();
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
    expect(first.directorStoppedBeforeSpeakers, isTrue);
    expect(first.directorOperationId, isNotNull);
    expect(getRoles(), isEmpty);
    final next = await gateway.generate(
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
    expect(next.outcome, ChatTurnOutcome.committed);
    expect((await messages()).where((m) => m.role == 'user'), hasLength(1));
    expect((await messages()).where((m) => m.variant == 'director_ledger'),
        hasLength(1));
    expect(getRoles(), hasLength(2));
    await record('gateway-group-cancel-retry');
  });
  test('R2 retry rejects a different selected message version', () async {
    await single();
    final c = await open();
    c.updateDraft('PLAYER_INPUT');
    await c.send();
    final target =
        c.state.messages.lastWhere((m) => m.variant == null && !m.isUser);
    rolePartialFailure = true;
    await c.regenerate(target);
    final original =
        (await messages()).singleWhere((m) => m.id == target.messageId);
    await (db.update(db.messages)
          ..where((t) => t.groupId.equals(original.groupId!)))
        .write(const MessagesCompanion(isSelected: Value(false)));
    await (db.update(db.messages)..where((t) => t.id.equals(original.id)))
        .write(const MessagesCompanion(isSelected: Value(true)));
    final before = await messages();
    final conv = await row();
    rolePartialFailure = false;
    await c.retry();
    expect(await messages(), before);
    expect(await row(), conv);
    expect(c.state.feedback?.message, contains('director_identity_unverified'));
  });
  test('R2 retry cannot borrow a batch from another story line', () async {
    await single();
    roleFailure = true;
    await generate();
    final ledger =
        (await messages()).singleWhere((m) => m.variant == 'director_ledger');
    final id = jsonDecode(ledger.provenance!)['director_batch']['operation_id']
        as String;
    final before = await messages();
    final conv = await row();
    final e = _Events();
    // W2-1b-R1：非重试请求（无 directorRetry → 不触发快照恢复）跨故事线
    // 携带已提交批次操作 ID，由 P0 原检查本身拒绝。
    await handleUser(db,
        sessionId: sid,
        storyLineId: 'other-line',
        content: 'PLAYER_INPUT',
        cards: cards,
        defaultProvider: 'p0wire:director',
        skipUserSave: true,
        directorOperationId: id,
        events: e);
    expect(e.errors.single, startsWith('director_identity_unverified'));
    expect(await messages(), before);
    expect(await row(), conv);
  });
  test('R2 newly activated shipped event preserves its full public description',
      () async {
    await single();
    final event = allDirectorEventTemplates().first;
    await writeConfigOverrides(db, sid, {
      'director': {
        'events': [event.toJson()]
      }
    });
    await runtime({'turns_since_review': 4});
    output =
        '<director_update>\nbrief: $_public\nevent: ${event.id} activate PRIVATE_ACTIVATION_NOTE\n</director_update>';
    final c = await open();
    roleFailure = true;
    c.updateDraft('PLAYER_INPUT');
    await c.send();
    roleFailure = false;
    await c.retry();
    final sent = (getRoles().last['messages'] as List)
        .map((m) => m['content'])
        .join('\n');
    expect(sent, contains(event.descriptionMarkdown));
    expect(sent, contains(event.publicSummary));
    expect(sent, isNot(contains('PRIVATE_ACTIVATION_NOTE')));
    expect((await messages()).where((m) => m.variant == 'director_ledger'),
        hasLength(1));
    await record('shipped-activation-retry-description');
  });
}
