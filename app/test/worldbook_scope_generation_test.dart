import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/author_desk.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/agent/gateway.dart';
import 'package:muse_app/core/agent/projection.dart';
import 'package:muse_app/core/agent/tool.dart';
import 'package:muse_app/core/agent/tools/builtin_readonly.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/reviewer.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/chat/worldbook_snapshot.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/resolve.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';
import 'package:muse_app/core/turn_working_copy.dart';
import 'package:muse_app/core/util.dart';
import 'support/session_isolation_fixture.dart';

const _directorUpdate =
    '<director_update>\nplan: PRIVATE_PLAN\nbrief: PUBLIC_BRIEF\n</director_update>';

class _Events extends GenerationEvents {
  final errors = <String>[];

  @override
  void onSpeakerStart(String id, String name) {}

  @override
  void onToken(String id, String token) {}

  @override
  void onSpeakerEnd(String id, String message, String content) {}

  @override
  void onChoices(List<Map<String, String>> choices) {}

  @override
  void onError(String text) => errors.add(text);

  @override
  void onDone() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late AppDatabase db;
  late ApiClient api;
  late HttpServer server;
  late HttpOverrides? previousOverrides;
  late List<Map<String, dynamic>> requests;
  ({String name, Map<String, dynamic> arguments})? requestedTool;

  void requestLore(String id) {
    requestedTool = (name: 'read_lore', arguments: {'worldbook_id': id});
  }

  String bodyText(Map<String, dynamic> body) => jsonEncode(body['messages']);

  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = legacyChatApi(db);
    requests = [];
    requestedTool = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      requests.add(body);
      final messages = body['messages'] as List? ?? [];
      final hasToolResult =
          messages.any((message) => message['role'] == 'tool');
      final reviewer = messages.any((message) =>
          message['role'] == 'system' &&
          message['content'].toString().contains('内容审查员'));
      final response = request.response;
      response.headers.contentType = ContentType('text', 'event-stream');
      final tool = requestedTool;
      if (body['tools'] != null && tool != null && !hasToolResult) {
        response.write('data: ${jsonEncode({
              'choices': [
                {
                  'delta': {
                    'tool_calls': [
                      {
                        'index': 0,
                        'id': 'scope-tool-call',
                        'type': 'function',
                        'function': {
                          'name': tool.name,
                          'arguments': jsonEncode(tool.arguments),
                        }
                      }
                    ]
                  }
                }
              ]
            })}\n\n');
        response.write(
            'data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}\n\ndata: [DONE]\n\n');
      } else {
        final text = body['tools'] != null
            ? reviewer
                ? '{"severity":"pass","summary":"ok","details":[]}'
                : _directorUpdate
            : 'ROLE_OK';
        response.write('data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': text}
                }
              ]
            })}\n\n');
        response.write(
            'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      }
      await response.close();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
      if (call.method != 'read') return null;
      final key = (call.arguments as Map)['key'];
      if (key == 'base_url_w2scope') {
        return 'http://127.0.0.1:${server.port}/v1';
      }
      return key == 'default_model' ? 'w2scope:actor' : null;
    });
  });

  tearDown(() async {
    await server.close(force: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    await db.close();
    HttpOverrides.global = previousOverrides;
  });

  Map<String, dynamic> callerCardSeed() => {
        'name': 'Legacy Caller',
        'default_model_id': 'w2scope:actor',
      };

  Future<String> novel(String name) => api.createNovel(name: name, data: {});

  Future<String> book(String content,
          {String? novelId, String name = 'book'}) =>
      api.saveWorldbook(name: name, novelId: novelId, entries: [
        {
          'uid': 1,
          'keys': ['TRIGGER'],
          'constant': true,
          'content': content
        }
      ]);

  Future<String> card(String name, String? novelId,
          {List<String>? bookIds, Map<String, dynamic>? characterBook}) =>
      api.createCard({
        'name': name,
        'description': 'CARD_$name',
        'default_model_id': 'w2scope:actor',
        if (bookIds != null) 'worldbook_ids': bookIds,
        if (characterBook != null) 'character_book': characterBook,
      }, novelId: novelId).then((value) => value['id'] as String);

  Future<String> session({
    String? novelId,
    required List<String> members,
    List<String> worldbookIds = const [],
    String mode = 'single',
    String strategy = 'manual',
    List<Map<String, dynamic>> embedded = const [],
  }) =>
      api
          .createSession(
            mode: mode,
            memberIds: members,
            novelId: novelId,
            speakerStrategy: strategy,
            worldbookIds: worldbookIds,
            worldbook: embedded,
          )
          .then((value) => value.id);

  Future<List<SpeakerResult>> generate(
    String sid,
    List<String> members, {
    bool skipUserSave = false,
    bool directorRetry = false,
    String? onlySpeakerId,
    String? replyToMessageId,
    ReviewerConfig reviewerConfig = const ReviewerConfig(),
    GenerationEvents? events,
    TurnCoordinator? coordinator,
    String? runId,
  }) async {
    final cards = <String, Map<String, dynamic>>{
      for (final id in members) id: await boundCard(db, sid, id),
    };
    return handleUser(
      db,
      sessionId: sid,
      content: 'TRIGGER',
      cards: cards,
      defaultProvider: 'w2scope:actor',
      skipUserSave: skipUserSave,
      directorRetry: directorRetry,
      onlySpeakerId: onlySpeakerId,
      replyToMessageId: replyToMessageId,
      speakerOverride: onlySpeakerId,
      reviewerConfig: reviewerConfig,
      events: events,
      turnCoordinator: coordinator,
      runId: runId,
    );
  }

  Future<void> expectScopeRejected(Future<dynamic> Function() action) async {
    final before = requests.length;
    await expectLater(action(), throwsA(isA<WorldbookScopeException>()));
    expect(requests, hasLength(before));
  }

  /// W2-1b：directorRetry 是「续作既有操作」声明——无快照的操作（含
  /// W2-1b 前旧操作）在快照恢复点即被拒，先于任何 live 作用域解析与 HTTP。
  Future<void> expectSnapshotRejected(Future<dynamic> Function() action) async {
    final before = requests.length;
    await expectLater(
        action(), throwsA(isA<WorldbookSnapshotException>()));
    expect(requests, hasLength(before));
  }

  test(
      'createSession rejects missing database card rows before any model HTTP or writes',
      () async {
    const memberId = 'missing-card-member';
    final novelId = await novel('A');
    await book('UNREFERENCED_PRIVATE_BOOK_A', novelId: novelId);

    await expectLater(
      api.createSession(
        mode: 'single',
        memberIds: [memberId],
        novelId: novelId,
      ),
      throwsA(predicate<Object>((error) => '$error'.contains('角色不存在'))),
    );
    expect(requests, isEmpty);
    expect(await db.select(db.conversations).get(), isEmpty);
    expect(await db.select(db.messages).get(), isEmpty);
    expect(await db.select(db.memories).get(), isEmpty);
  });

  test(
      'legacy unbound session ignores caller foreign worldbook fields and omits their sentinels from HTTP',
      () async {
    const memberId = 'legacy-unbound-member';
    final novelA = await novel('A');
    final novelB = await novel('B');
    await book('LEGACY_ALLOWED_BOOK_A', novelId: novelA, name: 'legacy-a');
    final foreignBook = await book('LEGACY_FOREIGN_BOOK_B',
        novelId: novelB, name: 'legacy-foreign');
    await expectLater(
      api.createSession(mode: 'single', memberIds: [memberId], novelId: novelA),
      throwsA(predicate<Object>((error) => '$error'.contains('角色不存在'))),
    );
    final sid = newId();
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: sid,
          name: const Value('legacy unbound'),
          memberRevisions: const Value(null),
          memoryScope: const Value('legacy'),
          mode: const Value('single'),
          memberIds: Value(jsonEncode([memberId])),
          speakerStrategy: const Value('manual'),
        ));
    await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
          id: 'legacy-revision:$memberId',
          cardId: memberId,
          data: jsonEncode(callerCardSeed()),
          sourceStatus: 'legacy_in_memory',
        ));
    final callerCard = <String, dynamic>{
      ...callerCardSeed(),
      'worldbook_ids': [foreignBook],
      'character_book': {
        'entries': [
          {
            'uid': 1,
            'keys': ['TRIGGER'],
            'constant': true,
            'content': 'LEGACY_CALLER_CHARACTER_BOOK_SENTINEL',
          }
        ]
      },
    };

    final results = await handleUser(
      db,
      sessionId: sid,
      content: 'TRIGGER',
      cards: {memberId: callerCard},
      defaultProvider: 'w2scope:actor',
      skipUserSave: true,
    );
    expect(results, hasLength(1));
    expect(requests, hasLength(1));
    final body = bodyText(requests.single);
    expect(body, isNot(contains('LEGACY_FOREIGN_BOOK_B')));
    expect(body, isNot(contains('LEGACY_CALLER_CHARACTER_BOOK_SENTINEL')));
  });

  test(
      'authorization isolation rejects cross-novel references for E01-E05 E07 E08 E10 E11 before HTTP',
      () async {
    final novelA = await novel('A');
    final novelB = await novel('B');
    final bookA = await book('SENTINEL_PRIVATE_A', novelId: novelA);
    await book('SENTINEL_PRIVATE_B', novelId: novelB);
    final memberB = await card('B1', novelB);
    final sid = await session(novelId: novelB, members: [memberB]);
    await api.updateSessionWorldbookIds(sid, [bookA]);

    await expectScopeRejected(() => generate(sid, [memberB]));
    await expectScopeRejected(
        () => generate(sid, [memberB], skipUserSave: true));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'regeneration-target',
          sessionId: sid,
          role: 'assistant',
          characterId: Value(memberB),
          content: const Value('OLD_REPLY'),
        ));
    await expectScopeRejected(() => generate(sid, [memberB],
        skipUserSave: true,
        onlySpeakerId: memberB,
        replyToMessageId: 'regeneration-target'));
    // W2-1b：E08 重试按操作 ID 先恢复快照；该操作无快照（未在本库生成过）
    // → snapshot_unavailable，零 HTTP。
    await expectSnapshotRejected(() =>
        generate(sid, [memberB], skipUserSave: true, directorRetry: true));

    await writeConfigOverrides(db, sid, {
      'director_agent_enabled': true,
      'director': {'enabled': true, 'events': <dynamic>[]},
    });
    await expectScopeRejected(() => generate(sid, [memberB]));
    await expectScopeRejected(() => generate(sid, [memberB],
        reviewerConfig: const ReviewerConfig(mode: ReviewMode.always)));
    await expectScopeRejected(() =>
        AuthorDeskService(api, sid).send('TRIGGER', model: 'w2scope:actor'));
    final beforeCapture = requests.length;
    await expectLater(
        TurnWorkingCopy.capture(db,
            sessionId: sid,
            storyLineId: 'main',
            cards: {memberB: await boundCard(db, sid, memberB)}),
        throwsA(isA<TurnWorkingCopyScopeException>()));
    expect(requests, hasLength(beforeCapture));

    final memberB2 = await card('B2', novelB, bookIds: [bookA]);
    final group = await session(
        novelId: novelB,
        members: [memberB, memberB2],
        mode: 'group',
        strategy: 'all');
    await expectScopeRejected(() => generate(group, [memberB, memberB2]));
    expect(requests, isEmpty);
    expect(
        requests.map(bodyText).join(), isNot(contains('SENTINEL_PRIVATE_A')));
    expect(await api.getSessionWorldbookIds(sid), [bookA]);
    expect((await boundCard(db, group, memberB2))['worldbook_ids'], [bookA]);
  });

  test(
      'bound card and caller card disagree uses only bound worldbook data in HTTP requests',
      () async {
    final novelA = await novel('A');
    final novelB = await novel('B');
    final allowedBook = await book('BOUND_CARD_ALLOWED_BOOK_A',
        novelId: novelA, name: 'bound-allowed');
    final foreignBook = await book('CALLER_CARD_FOREIGN_BOOK_B',
        novelId: novelB, name: 'caller-foreign');
    final boundCardId = await card('BOUND', novelA,
        bookIds: [allowedBook],
        characterBook: {
          'entries': [
            {
              'uid': 1,
              'keys': ['TRIGGER'],
              'constant': true,
              'content': 'BOUND_CARD_CHARACTER_BOOK_SENTINEL',
            }
          ]
        });
    final sid = await session(novelId: novelA, members: [boundCardId]);
    final callerCard = <String, dynamic>{
      'name': 'Caller Shadow',
      'default_model_id': 'w2scope:actor',
      'worldbook_ids': [foreignBook],
      'character_book': {
        'entries': [
          {
            'uid': 1,
            'keys': ['TRIGGER'],
            'constant': true,
            'content': 'CALLER_CARD_CHARACTER_BOOK_SENTINEL',
          }
        ]
      },
    };

    final results = await handleUser(
      db,
      sessionId: sid,
      content: 'TRIGGER',
      cards: {boundCardId: callerCard},
      defaultProvider: 'w2scope:actor',
    );
    expect(results, hasLength(1));
    expect(requests, hasLength(1));
    final body = bodyText(requests.single);
    expect(body, contains('BOUND_CARD_ALLOWED_BOOK_A'));
    expect(body, contains('BOUND_CARD_CHARACTER_BOOK_SENTINEL'));
    expect(body, isNot(contains('CALLER_CARD_FOREIGN_BOOK_B')));
    expect(body, isNot(contains('CALLER_CARD_CHARACTER_BOOK_SENTINEL')));
  });

  test(
      'coordinator path uses only bound worldbook data when caller and bound cards disagree',
      () async {
    final repository = TurnRepository(db);
    final novelA = await novel('A');
    final novelB = await novel('B');
    final allowedBook = await book('COORDINATOR_BOUND_BOOK_A',
        novelId: novelA, name: 'coordinator-bound');
    final foreignBook = await book('COORDINATOR_CALLER_FOREIGN_BOOK_B',
        novelId: novelB, name: 'coordinator-foreign');
    final boundCardId = await card('COORDINATOR_BOUND', novelA,
        bookIds: [allowedBook],
        characterBook: {
          'entries': [
            {
              'uid': 1,
              'keys': ['TRIGGER'],
              'constant': true,
              'content': 'COORDINATOR_BOUND_CHARACTER_SENTINEL',
            }
          ]
        });
    final sid = await session(novelId: novelA, members: [boundCardId]);
    final callerCard = <String, dynamic>{
      'name': 'Coordinator Caller',
      'default_model_id': 'w2scope:actor',
      'worldbook_ids': [foreignBook],
      'character_book': {
        'entries': [
          {
            'uid': 1,
            'keys': ['TRIGGER'],
            'constant': true,
            'content': 'COORDINATOR_CALLER_CHARACTER_SENTINEL',
          }
        ]
      },
    };

    final results = await handleUser(
      db,
      sessionId: sid,
      content: 'TRIGGER',
      cards: {boundCardId: callerCard},
      defaultProvider: 'w2scope:actor',
      turnCoordinator: TurnCoordinator(repository: repository, ownerId: 'w2'),
      runId: 'w2scope-coordinator-run',
      attemptId: 'w2scope-coordinator-attempt',
    );
    expect(results, hasLength(1));
    expect(requests, hasLength(1));
    final body = bodyText(requests.single);
    expect(body, contains('COORDINATOR_BOUND_BOOK_A'));
    expect(body, contains('COORDINATOR_BOUND_CHARACTER_SENTINEL'));
    expect(body, isNot(contains('COORDINATOR_CALLER_FOREIGN_BOOK_B')));
    expect(body, isNot(contains('COORDINATOR_CALLER_CHARACTER_SENTINEL')));
    expect((await repository.getRun('w2scope-coordinator-run'))!.phase,
        TurnRunPhase.committed);
  });

  test(
      'bound and caller card worldbook data agree sends only the authorized sentinel',
      () async {
    final novelA = await novel('A');
    final novelB = await novel('B');
    final allowedBook = await book('AGREED_PRIVATE_BOOK_A',
        novelId: novelA, name: 'agreed-book');
    await book('OTHER_PRIVATE_BOOK_B', novelId: novelB, name: 'other-book');
    final memberId = await card('AGREED', novelA,
        bookIds: [allowedBook],
        characterBook: {
          'entries': [
            {
              'uid': 1,
              'keys': ['TRIGGER'],
              'constant': true,
              'content': 'AGREED_CHARACTER_BOOK_SENTINEL',
            }
          ]
        });
    final sid = await session(novelId: novelA, members: [memberId]);
    final callerCard = await boundCard(db, sid, memberId);

    final results = await handleUser(
      db,
      sessionId: sid,
      content: 'TRIGGER',
      cards: {memberId: callerCard},
      defaultProvider: 'w2scope:actor',
    );
    expect(results, hasLength(1));
    expect(requests, hasLength(1));
    final body = bodyText(requests.single);
    expect(body, contains('AGREED_PRIVATE_BOOK_A'));
    expect(body, contains('AGREED_CHARACTER_BOOK_SENTINEL'));
    expect(body, isNot(contains('OTHER_PRIVATE_BOOK_B')));
  });

  test(
      'novel global original rejects with stable feedback and preserves draft and mount',
      () async {
    final novelId = await novel('B');
    final global = await book('GLOBAL_ORIGINAL');
    final member = await card('B1', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [global]);
    final controller = ChatController(
      gateway: ApiChatGateway(api),
      sessionId: sid,
      memberIds: [member],
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    controller.updateDraft('PLAYER_INPUT');
    await controller.send();
    expect(requests, isEmpty);
    expect(controller.state.feedback?.message,
        contains('worldbook_scope_invalid'));
    expect(
        controller.state.feedback?.message, contains('世界书授权已失效，请检查本会话挂载后重试。'));
    expect(controller.state.draft, 'PLAYER_INPUT');
    expect(await api.getSessionWorldbookIds(sid), [global]);
    expect(await db.select(db.messages).get(), isEmpty);
  });

  test(
      'independent game deduplicates manual and two-card global authorization and rejects private books',
      () async {
    final shared = await book('SHARED_GLOBAL_SENTINEL');
    await book('UNMOUNTED_GLOBAL_SENTINEL');
    final novelId = await novel('private');
    final privateBook = await book('PRIVATE_NOT_ALLOWED', novelId: novelId);
    final first = await card('C1', null, bookIds: [shared]);
    final second = await card('C2', null, bookIds: [shared]);
    final sid = await session(
        members: [first, second],
        worldbookIds: [shared, shared],
        mode: 'group',
        strategy: 'all');
    await generate(sid, [first, second]);
    expect(requests, hasLength(2));
    for (final body in requests.map(bodyText)) {
      expect(RegExp('SHARED_GLOBAL_SENTINEL').allMatches(body), hasLength(1));
      expect(body, isNot(contains('UNMOUNTED_GLOBAL_SENTINEL')));
    }

    await api.updateSessionWorldbookIds(sid, [privateBook]);
    await expectScopeRejected(() => generate(sid, [first, second]));
    final privateCard =
        await card('PRIVATE_CARD', null, bookIds: [privateBook]);
    final privateSession = await session(members: [privateCard]);
    await expectScopeRejected(() => generate(privateSession, [privateCard]));
    expect(requests, hasLength(2));
  });

  test('same-name books use only the authorized ID', () async {
    final novelId = await novel('B');
    final allowed =
        await book('ALLOWED_ID_CONTENT', novelId: novelId, name: 'same-name');
    await book('OTHER_ID_CONTENT', novelId: novelId, name: 'same-name');
    final member = await card('B1', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [allowed]);
    await generate(sid, [member]);
    expect(requests, hasLength(1));
    expect(bodyText(requests.single), contains('ALLOWED_ID_CONTENT'));
    expect(bodyText(requests.single), isNot(contains('OTHER_ID_CONTENT')));
  });

  test(
      'sequential novel A and B requests contain only their own authorized books',
      () async {
    final novelA = await novel('A');
    final novelB = await novel('B');
    final bookA = await book('ONLY_A_CONTENT', novelId: novelA);
    final bookB = await book('ONLY_B_CONTENT', novelId: novelB);
    final memberA = await card('A1', novelA);
    final memberB = await card('B1', novelB);
    final sidA = await session(
        novelId: novelA, members: [memberA], worldbookIds: [bookA]);
    final sidB = await session(
        novelId: novelB, members: [memberB], worldbookIds: [bookB]);
    await generate(sidA, [memberA]);
    await generate(sidB, [memberB]);
    expect(requests, hasLength(2));
    expect(bodyText(requests[0]), contains('ONLY_A_CONTENT'));
    expect(bodyText(requests[0]), isNot(contains('ONLY_B_CONTENT')));
    expect(bodyText(requests[1]), contains('ONLY_B_CONTENT'));
    expect(bodyText(requests[1]), isNot(contains('ONLY_A_CONTENT')));
  });

  test(
      'missing malformed and corrupt references reject without cleanup or HTTP',
      () async {
    final novelId = await novel('B');
    final member = await card('B1', novelId);
    final sid = await session(novelId: novelId, members: [member]);
    await api.updateSessionWorldbookIds(sid, ['missing-book']);
    await expectScopeRejected(() => generate(sid, [member]));
    expect(await api.getSessionWorldbookIds(sid), ['missing-book']);

    await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
        .write(const ConversationsCompanion(worldbookIds: Value('{bad')));
    await expectScopeRejected(() => generate(sid, [member]));
    expect(
        (await (db.select(db.conversations)..where((t) => t.id.equals(sid)))
                .getSingle())
            .worldbookIds,
        '{bad');

    final valid = await book('VALID_BUT_CORRUPT_LATER', novelId: novelId);
    await (db.update(db.conversations)..where((t) => t.id.equals(sid))).write(
        ConversationsCompanion(worldbookIds: Value(jsonEncode([valid]))));
    await (db.update(db.worldbooks)..where((t) => t.id.equals(valid)))
        .write(const WorldbooksCompanion(entries: Value('{bad')));
    await expectScopeRejected(() => generate(sid, [member]));

    final malformedCard = await card('MALFORMED', null);
    final malformedData = await api.getCard(malformedCard);
    malformedData['worldbook_ids'] = 'not-a-list';
    await api.updateCard(malformedCard, malformedData);
    final malformedSession = await session(members: [malformedCard]);
    await expectScopeRejected(
        () => generate(malformedSession, [malformedCard]));
    expect(requests, isEmpty);
  });

  test('embedded session and character external IDs are revalidated', () async {
    final novelA = await novel('A');
    final novelB = await novel('B');
    final bookA = await book('FOREIGN_EMBEDDED_A', novelId: novelA);
    final bookB = await book('AUTHORIZED_EMBEDDED_B', novelId: novelB);
    final member = await card('B1', novelB, characterBook: {
      'entries': [
        {
          'keys': ['TRIGGER'],
          'constant': true,
          'content': 'CHARACTER_EMBEDDED',
          'worldbook_ids': [bookB],
        }
      ]
    });
    final sid = await session(novelId: novelB, members: [
      member
    ], embedded: [
      {
        'keys': ['TRIGGER'],
        'constant': true,
        'content': 'SESSION_EMBEDDED',
        'worldbook_id': bookB,
      }
    ]);
    await generate(sid, [member]);
    expect(requests, hasLength(1));
    final body = bodyText(requests.single);
    expect(body, contains('AUTHORIZED_EMBEDDED_B'));
    expect(body, contains('CHARACTER_EMBEDDED'));
    expect(body, contains('SESSION_EMBEDDED'));
    expect(RegExp('AUTHORIZED_EMBEDDED_B').allMatches(body), hasLength(1));

    await api.updateSessionWorldbook(sid, [
      {
        'keys': ['TRIGGER'],
        'constant': true,
        'content': 'SESSION_EMBEDDED',
        'worldbook_id': bookA,
      }
    ]);
    await expectScopeRejected(() => generate(sid, [member]));
    expect(requests, hasLength(1));
    expect((await api.getSessionWorldbook(sid)).single['worldbook_id'], bookA);
  });

  test(
      'director read_lore uses authorized content and dynamic越过 terminates the turn',
      () async {
    final novelA = await novel('A');
    final novelB = await novel('B');
    final foreign = await book('FOREIGN_DIRECTOR_A', novelId: novelA);
    final allowed = await book('AUTHORIZED_DIRECTOR_B', novelId: novelB);
    final member = await card('B1', novelB);
    final sid = await session(
        novelId: novelB, members: [member], worldbookIds: [allowed]);
    await writeConfigOverrides(db, sid, {
      'director_agent_enabled': true,
      'director': {'enabled': true, 'events': <dynamic>[]},
    });
    requestLore(allowed);
    final result = await generate(sid, [member]);
    expect(result, hasLength(1));
    expect(requests, hasLength(3));
    expect(bodyText(requests[1]), contains('AUTHORIZED_DIRECTOR_B'));

    final invalidSid = await session(
        novelId: novelB, members: [member], worldbookIds: [allowed]);
    await writeConfigOverrides(db, invalidSid, {
      'director_agent_enabled': true,
      'director': {'enabled': true, 'events': <dynamic>[]},
    });
    requestLore(foreign);
    final events = _Events();
    final invalid = await generate(invalidSid, [member], events: events);
    expect(invalid, isEmpty);
    expect(events.errors.join(), contains('director_scope_violation'));
    expect(requests, hasLength(4));
    expect(
        requests.map(bodyText).join(), isNot(contains('FOREIGN_DIRECTOR_A')));
  });

  test(
      'reviewer dynamic scope violation is rethrown instead of downgraded to pass',
      () async {
    final allowed = await book('REVIEWER_ALLOWED');
    final denied = await book('REVIEWER_DENIED');
    final member = await card('C1', null, bookIds: [allowed]);
    final sid = await session(members: [member]);
    final scope = await GenerationWorldbookScope.resolve(db, sid);
    final projection = AgentProjection(
      sessionId: sid,
      storyLineId: 'main',
      role: AgentProjectionRole.reviewer,
      visibility: AgentVisibility.publicOnly,
      allowedCardIds: [member],
      allowedWorldbookIds: scope.reviewerWorldbookIds(member),
      baseRevision: const TurnRevision(),
    );
    final gateway = ToolGateway()..registerAll(builtinReadonlyTools());
    requestLore(denied);
    await expectLater(
      runReviewerAgent(
        llm: await resolveLlm('w2scope:actor'),
        content: 'ROLE_OK',
        gateway: gateway,
        context: ToolContext.scoped(
          db: db,
          projection: projection,
          worldbookScope: scope,
        ),
      ),
      throwsA(isA<CapabilityScopeViolation>()),
    );
    expect(requests, hasLength(1));
    expect(requests.map(bodyText).join(), isNot(contains('REVIEWER_DENIED')));
  });

  for (final director in [false, true]) {
    test(
        'coordinator journals ${director ? 'director' : 'reviewer'} scope failure',
        () async {
      final member = await card('Scoped', null);
      final sid = await session(members: [member]);
      final denied = await book('FORBIDDEN_SCOPE_CONTENT');
      if (director) {
        await writeConfigOverrides(db, sid, {
          'director_agent_enabled': true,
          'director': {'enabled': true, 'events': <dynamic>[]},
        });
      }
      requestLore(denied);
      final repository = TurnRepository(db);
      final coordinator =
          TurnCoordinator(repository: repository, ownerId: 'w2');
      final events = _Events();
      const runId = 'scoped-failure';
      await generate(sid, [member],
          coordinator: coordinator,
          runId: runId,
          events: events,
          reviewerConfig: const ReviewerConfig(mode: ReviewMode.always));

      final expected =
          director ? 'director_scope_violation' : 'scope_violation';
      final run = (await repository.getRun(runId))!;
      expect(run.phase, TurnRunPhase.failed);
      expect(run.errorCode, expected);
      expect(events.errors.single, startsWith('$expected:'));
      expect(events.errors.single, isNot(contains('provider_or_commit_error')));
      expect(await repository.readCommittedEvents(runId), isEmpty);
      expect(await db.select(db.messages).get(), isEmpty);
      expect(requests, hasLength(director ? 1 : 2));
      expect(requests.map(bodyText).join(),
          isNot(contains('FORBIDDEN_SCOPE_CONTENT')));
    });
  }

  for (final (tool, args, expected) in [
    ('read_history', <String, dynamic>{}, '无历史消息'),
    ('grep', <String, dynamic>{'pattern': r'^$'}, '无匹配'),
  ]) {
    test('coordinator reviewer can call $tool with an empty history snapshot',
        () async {
      final member = await card('First reply', null);
      final sid = await session(members: [member]);
      requestedTool = (name: tool, arguments: args);
      final repository = TurnRepository(db);
      final coordinator =
          TurnCoordinator(repository: repository, ownerId: 'w2');
      final events = _Events();
      const runId = 'empty-history-review';
      await generate(sid, [member],
          skipUserSave: true,
          coordinator: coordinator,
          runId: runId,
          events: events,
          reviewerConfig: const ReviewerConfig(mode: ReviewMode.always));

      final run = (await repository.getRun(runId))!;
      expect(run.phase, TurnRunPhase.committed);
      expect(run.errorCode, isNull);
      expect(events.errors, isEmpty);
      expect(
          (await db.select(db.messages).get())
              .map((row) => (row.role, row.content)),
          [('assistant', 'ROLE_OK')]);
      expect(requests, hasLength(3));
      final messages = requests.last['messages'] as List;
      final toolResult =
          messages.singleWhere((message) => message['role'] == 'tool');
      expect(toolResult['content'], expected);
    });
  }
}
