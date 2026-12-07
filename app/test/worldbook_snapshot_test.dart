// W2-1b：世界书回合快照（schema v23）专项测试。
//
// 覆盖：失败重试恢复冻结内容（含尚无 AI 消息）、未完成消息续写锚、最新轮
// 重新生成新操作、跨重启恢复、操作 ID 幂等／身份冲突拒绝、旧操作（无快照
// 含旧 P0 批次）零 HTTP 拒绝、源书删除（Q6）、群聊同轮同源＋投影独立、
// 导演 read_lore／reviewer 从快照读、损坏快照阻断、概率不重掷／scanner 不
// 重复推进、普通继续＝新操作、E06 不新建快照、超体积安全拒绝、创建失败
// 无孤立 scanner 推进、并发创建单快照、E10 不建快照。
//
// 全部跨请求断言使用真实本地 HTTP 捕获体；全部拒绝类断言零 HTTP 且快照
// 未被修复或覆盖。
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/chat/worldbook_snapshot.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'support/session_isolation_fixture.dart';

const _directorUpdate =
    '<director_update>\nplan: W2_PRIVATE_PLAN\nbrief: W2_PUBLIC_BRIEF\n</director_update>';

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
  late Directory dir;
  late String dbPath;
  late AppDatabase db;
  late ApiClient api;
  late HttpServer server;
  late HttpOverrides? previousOverrides;
  late List<Map<String, dynamic>> requests;
  // 服务器行为开关（测试间调整）。
  var failRoles = 0; // 剩余需要失败的角色 HTTP 次数（503）。
  var partialRoles = 0; // 流中途 error 事件的角色 HTTP 次数。
  var finishLength = 0; // 以 finish_reason=length 返回的角色 HTTP 次数。
  String? directorToolBook; // 首个导演请求触发 read_lore 工具调用。

  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-w2-1b-snapshot');
    dbPath = '${dir.path}/muse.db';
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    requests = [];
    failRoles = 0;
    partialRoles = 0;
    finishLength = 0;
    directorToolBook = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      requests.add(body);
      final director = body['tools'] != null;
      final messages = body['messages'] as List? ?? [];
      final hasToolResult =
          messages.any((message) => message['role'] == 'tool');
      final response = request.response;
      if (!director && failRoles > 0) {
        failRoles--;
        response.statusCode = 503;
        await response.close();
        return;
      }
      response.headers.contentType = ContentType('text', 'event-stream');
      if (director && directorToolBook != null && !hasToolResult) {
        response.write('data: ${jsonEncode({
              'choices': [
                {
                  'delta': {
                    'tool_calls': [
                      {
                        'index': 0,
                        'id': 'w2-tool-call',
                        'type': 'function',
                        'function': {
                          'name': 'read_lore',
                          'arguments':
                              jsonEncode({'worldbook_id': directorToolBook}),
                        }
                      }
                    ]
                  }
                }
              ]
            })}\n\n');
        response.write(
            'data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}\n\ndata: [DONE]\n\n');
        await response.close();
        return;
      }
      final text = director ? _directorUpdate : 'ROLE_REPLY';
      response.write('data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': text}
              }
            ]
          })}\n\n');
      if (!director && partialRoles > 0) {
        partialRoles--;
        response.write('data: {"error":{"message":"W2_STREAM_FAILURE"}}\n\n');
      } else if (!director && finishLength > 0) {
        finishLength--;
        response.write(
            'data: {"choices":[{"delta":{},"finish_reason":"length"}]}\n\ndata: [DONE]\n\n');
      } else {
        response.write(
            'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      }
      await response.close();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
      if (call.method != 'read') return null;
      final key = (call.arguments as Map)['key'];
      if (key == 'base_url_w2snap') {
        return 'http://127.0.0.1:${server.port}/v1';
      }
      return key == 'default_model' ? 'w2snap:actor' : null;
    });
  });

  tearDown(() async {
    await server.close(force: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    await db.close();
    HttpOverrides.global = previousOverrides;
    await dir.delete(recursive: true);
  });

  Future<String> novel(String name) => api.createNovel(name: name, data: {});

  Future<String> book(String content,
          {String? novelId,
          String name = 'book',
          Map<String, dynamic>? extra}) =>
      api.saveWorldbook(name: name, novelId: novelId, entries: [
        {
          'uid': 1,
          'keys': ['TRIGGER'],
          'constant': true,
          'content': content,
          if (extra != null) ...extra,
        }
      ]);

  Future<String> card(String name, String? novelId,
          {List<String>? bookIds, Map<String, dynamic>? characterBook}) =>
      api.createCard({
        'name': name,
        'description': 'PERSONA_$name',
        'default_model_id': 'w2snap:actor',
        if (bookIds != null) 'worldbook_ids': bookIds,
        if (characterBook != null) 'character_book': characterBook,
      }, novelId: novelId).then((value) => value['id'] as String);

  Future<String> session({
    String? novelId,
    required List<String> members,
    List<String> worldbookIds = const [],
    String mode = 'single',
    String strategy = 'manual',
  }) =>
      api
          .createSession(
            mode: mode,
            memberIds: members,
            novelId: novelId,
            speakerStrategy: strategy,
            worldbookIds: worldbookIds,
          )
          .then((value) => value.id);

  Future<List<SpeakerResult>> generate(
    String sid,
    List<String> members, {
    String content = 'TRIGGER',
    String? operationId,
    bool directorRetry = false,
    bool skipUserSave = false,
    String? onlySpeakerId,
    String? replyToMessageId,
    bool r1Coordinator = false,
  }) async {
    final cards = <String, Map<String, dynamic>>{
      for (final id in members) id: await boundCard(db, sid, id),
    };
    return handleUser(
      db,
      sessionId: sid,
      content: content,
      cards: cards,
      defaultProvider: 'w2snap:actor',
      skipUserSave: skipUserSave,
      directorRetry: directorRetry,
      directorOperationId: operationId,
      onlySpeakerId: onlySpeakerId,
      replyToMessageId: replyToMessageId,
      speakerOverride: onlySpeakerId,
      turnCoordinator: r1Coordinator ? TurnCoordinator(repository: TurnRepository(db), ownerId: 'r1-synthetic') : null,
    );
  }

  Future<List<GenerationWorldbookSnapshot>> snapshots() =>
      db.select(db.generationWorldbookSnapshots).get();

  for (final inNovel in [false, true]) {
    for (final coordinator in [false, true]) {
    test('R1 actual generation uses managed replacement only novel=$inNovel coordinator=$coordinator', () async {
      final importer = ApiClient.forDatabase(db, strictSessionAllowed: (_) => false, cardArtStore: CardArtStore(dir.path));
      final preview = await importer.previewCardImport(utf8.encode(jsonEncode({
        'name': 'R1 synthetic', 'default_model_id': 'w2snap:actor',
        'character_book': {'entries': [{'uid': 1, 'constant': true, 'content': 'R1_EMBEDDED_FORBIDDEN'}]},
      })), 'synthetic.json');
      final imported = await importer.confirmCardImport(preview, operationId: 'r1-import');
      final sourceId = (await importer.cardManagedWorldbookId(imported.id))!;
      await (db.update(db.worldbooks)..where((t) => t.id.equals(sourceId))).write(
        const WorldbooksCompanion(entries: Value('[{"uid":1,"constant":true,"content":"R1_MANAGED_INCLUDED"}]')));
      String sid;
      if (inNovel) {
        final owner = await novel('R1 synthetic');
        final privateId = await api.copyGlobalWorldbookToNovel(novelId: owner, sourceId: sourceId);
        sid = (await api.createSessionFromNovel(owner, memberIds: [imported.id],
          managedBookSelections: {imported.id: privateId})).sessionId;
      } else {
        sid = (await api.startGameChat(operationId: 'r1-session', cardId: imported.id,
          opening: GameChatOpening.none)).sessionId;
      }
      await generate(sid, [imported.id], operationId: 'r1-generation', r1Coordinator: coordinator);
      expect(requests, isNotEmpty);
      final prompts = jsonEncode(requests.map((r) => r['messages']).toList());
      expect(prompts, contains('R1_MANAGED_INCLUDED'));
      expect(prompts, isNot(contains('R1_EMBEDDED_FORBIDDEN')));
      expect((await snapshots()).single.formatVersion, 2);
      final evidence = Platform.environment['R1_PROMPT_EXPORT'];
      if (evidence != null) {
        await Directory(evidence).create(recursive: true);
        final frozen = (await snapshots()).single;
        await File('$evidence/prompt-novel-$inNovel-coordinator-$coordinator.json').writeAsString(
          const JsonEncoder.withIndent('  ').convert({'synthetic': true, 'requests': requests,
            'snapshot': frozen.toJson(), 'embedded_contribution': 0}));
      }
      final calls = requests.length;
      await (db.update(db.conversations)..where((t) => t.id.equals(sid))).write(
        const ConversationsCompanion(worldbookSourcePolicy: Value('{')));
      if (coordinator) {
        expect(await generate(sid, [imported.id], operationId: 'r1-invalid-policy', r1Coordinator: true), isEmpty);
        final failures = await db.customSelect("SELECT phase FROM turn_runs WHERE session_id=? AND phase='failed'", variables: [Variable.withString(sid)]).get();
        expect(failures, isNotEmpty);
      } else {
        await expectLater(generate(sid, [imported.id], operationId: 'r1-invalid-policy'), throwsA(anything));
      }
      expect(requests.length, calls);
    });
    }
  }

  test('R1 original plus managed oversize stops before any model HTTP', () async {
    final importer = ApiClient.forDatabase(db, strictSessionAllowed: (_) => false, cardArtStore: CardArtStore(dir.path));
    final preview = await importer.previewCardImport(utf8.encode(jsonEncode({
      'name': 'R1 synthetic large', 'default_model_id': 'w2snap:actor',
      'character_book': {'entries': [{'constant': true, 'content': 'x' * (2 * 1024 * 1024)}]},
    })), 'synthetic-large.json');
    final imported = await importer.confirmCardImport(preview, operationId: 'r1-large');
    final sid = (await api.startGameChat(operationId: 'r1-large-session', cardId: imported.id,
      opening: GameChatOpening.none)).sessionId;
    await expectLater(generate(sid, [imported.id], operationId: 'r1-large-generation'),
      throwsA(isA<WorldbookSnapshotTooLargeException>()));
    expect(requests, isEmpty);
    expect(await snapshots(), isEmpty);
  });

  Future<Conversation> conv(String sid) =>
      (db.select(db.conversations)..where((t) => t.id.equals(sid))).getSingle();

  Future<void> expectSnapshotRejected(Future<dynamic> Function() action) async {
    final before = requests.length;
    final rowsBefore = await snapshots();
    await expectLater(action(), throwsA(isA<WorldbookSnapshotException>()));
    expect(requests, hasLength(before));
    // 拒绝不得修复或覆盖快照。
    expect(await snapshots(), rowsBefore);
  }

  test(
      'B3 CAS edit affects future operations and never rewrites frozen W2 or embedded data',
      () async {
    final novelId = await novel('B3 synthetic');
    final bookId = await book('B3_OLD_LORE', novelId: novelId);
    final member = await card('B3 member', novelId, characterBook: {
      'entries': [
        {'content': 'EMBEDDED_UNTOUCHED', 'constant': true}
      ]
    });
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);
    final boundBefore = await db.select(db.cardRevisions).get();
    final embeddedBefore = (await (db.select(db.conversations)
              ..where((t) => t.id.equals(sid)))
            .getSingle())
        .worldbook;
    failRoles = 1;
    await generate(sid, [member], operationId: 'b3-frozen');
    final frozen = (await snapshots()).single;
    final base = await api.inspectManagedWorldbookEntries(
        scope: WorldbookManagementScope.novel(novelId), bookId: bookId);
    final attempt = api.prepareWorldbookEntryEdit(
        base: base,
        intentId: 'edit-lore',
        mutation: WorldbookEntryMutation.patch(
            base.entry(0), {'content': 'B3_NEW_LORE'}));
    expect((await api.commitWorldbookEntryEdit(attempt)).status,
        WorldbookEntryStatus.saved);
    expect(await snapshots(), [frozen]);
    expect(frozen.formatVersion, 2);
    await generate(sid, [member],
        operationId: 'b3-frozen', directorRetry: true, skipUserSave: true);
    expect(jsonEncode(requests.last['messages']), contains('B3_OLD_LORE'));
    expect(
        jsonEncode(requests.last['messages']), isNot(contains('B3_NEW_LORE')));
    expect(await snapshots(), [frozen]);
    await generate(sid, [member], operationId: 'b3-future');
    expect(jsonEncode(requests.last['messages']), contains('B3_NEW_LORE'));
    expect(
        jsonEncode(requests.last['messages']), isNot(contains('B3_OLD_LORE')));
    expect((await snapshots()).firstWhere((s) => s.operationId == 'b3-frozen'),
        frozen);
    expect(await db.select(db.cardRevisions).get(), boundBefore);
    expect(
        (await (db.select(db.conversations)..where((t) => t.id.equals(sid)))
                .getSingle())
            .worldbook,
        embeddedBefore);
    // ignore: avoid_print
    print('B3_GENERATION:${jsonEncode({
          'snapshot_id': frozen.id,
          'format': frozen.formatVersion,
          'digest': frozen.digest,
          'old_retry_and_new_operation_verified': true
        })}');
  });

  test('failed turn retry reuses the frozen snapshot (no AI message case)',
      () async {
    final novelId = await novel('A');
    final bookId = await book('W2_SENTINEL_A', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);

    failRoles = 1;
    await generate(sid, [member], operationId: 'op-1');
    expect(requests, hasLength(1));
    expect((await snapshots()).single.operationId, 'op-1');
    expect((await snapshots()).single.anchorType, 'user_message');
    // 尚无 AI 消息：失败发生在任何 assistant 行之前。
    expect(
        (await db.select(db.messages).get())
            .where((m) => m.role == 'assistant'),
        isEmpty);

    // 修改书内容与概率状态后重试：HTTP 仍是旧 sentinel。
    await (db.update(db.worldbooks)..where((t) => t.id.equals(bookId)))
        .write(WorldbooksCompanion(
            entries: Value(jsonEncode([
      {
        'uid': 1,
        'keys': ['TRIGGER'],
        'constant': true,
        'content': 'W2_SENTINEL_MODIFIED',
        'probability': 0,
      }
    ]))));
    final results = await generate(sid, [member],
        operationId: 'op-1', directorRetry: true, skipUserSave: true);
    expect(results.single.content, 'ROLE_REPLY');
    final roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('W2_SENTINEL_A'));
    expect(roleBody, isNot(contains('W2_SENTINEL_MODIFIED')));
    expect(await snapshots(), hasLength(1));
  });

  test('low-level retry after restart adopts the snapshot via the user row',
      () async {
    final novelId = await novel('A');
    final bookId = await book('W2_SENTINEL_A', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);

    failRoles = 1;
    await generate(sid, [member], operationId: 'op-1');
    await (db.update(db.worldbooks)..where((t) => t.id.equals(bookId))).write(
        const WorldbooksCompanion(
            entries: Value(
                '[{"uid":1,"keys":["TRIGGER"],"constant":true,"content":"W2_SENTINEL_MODIFIED"}]')));

    // 重启：关闭并重开同一数据库文件，重建应用对象。
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);

    // 低层 reusesUser 重试（skipUserSave、无操作 ID）：经用户消息锚采纳快照。
    final results = await generate(sid, [member], skipUserSave: true);
    expect(results.single.content, 'ROLE_REPLY');
    final roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('W2_SENTINEL_A'));
    expect(roleBody, isNot(contains('W2_SENTINEL_MODIFIED')));
    expect(await snapshots(), hasLength(1));
    expect((await snapshots()).single.operationId, 'op-1');
  });

  test('unfinished assistant message continuation recovers the original op',
      () async {
    final novelId = await novel('A');
    final bookId = await book('W2_SENTINEL_A', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);

    partialRoles = 1;
    await generate(sid, [member], operationId: 'op-1');
    final partial = (await db.select(db.messages).get())
        .lastWhere((m) => m.role == 'assistant');
    expect(partial.content, isNotEmpty);
    final provenance = jsonDecode(partial.provenance!);
    expect(provenance['generation_operation_id'], 'op-1');
    expect(provenance['generation_status'], 'failed');
    await (db.update(db.worldbooks)..where((t) => t.id.equals(bookId))).write(
        const WorldbooksCompanion(
            entries: Value(
                '[{"uid":1,"keys":["TRIGGER"],"constant":true,"content":"W2_SENTINEL_MODIFIED"}]')));

    // 续写未完成消息：带操作 ID + 目标消息（沿用原操作）。
    await generate(sid, [member],
        operationId: 'op-1',
        directorRetry: true,
        skipUserSave: true,
        onlySpeakerId: member,
        replyToMessageId: partial.id);
    var roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('W2_SENTINEL_A'));
    expect(roleBody, isNot(contains('W2_SENTINEL_MODIFIED')));

    // 重启后仅凭目标消息（无操作 ID）经 provenance 反查到原操作（14e）。
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    await generate(sid, [member],
        directorRetry: true,
        skipUserSave: true,
        onlySpeakerId: member,
        replyToMessageId: partial.id);
    roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('W2_SENTINEL_A'));

    expect(await snapshots(), hasLength(1));
  });

  test('anchored continuation rejects missing or unbound targets', () async {
    final novelId = await novel('A');
    final bookId = await book('W2_SENTINEL_A', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);
    await generate(sid, [member], operationId: 'op-1');

    // 目标不存在。
    await expectSnapshotRejected(() => generate(sid, [member],
        directorRetry: true,
        skipUserSave: true,
        onlySpeakerId: member,
        replyToMessageId: 'missing-message'));

    // 目标存在但无操作绑定（非本操作产出的消息）。
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'foreign-assistant',
        sessionId: sid,
        role: 'assistant',
        characterId: Value(member),
        content: const Value('FOREIGN')));
    await expectSnapshotRejected(() => generate(sid, [member],
        directorRetry: true,
        skipUserSave: true,
        onlySpeakerId: member,
        replyToMessageId: 'foreign-assistant'));
  });

  test('regenerate starts a new operation with fresh authorization', () async {
    final novelId = await novel('A');
    final bookId = await book('W2_SENTINEL_A', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);

    await generate(sid, [member], operationId: 'op-1');
    final target = (await db.select(db.messages).get())
        .lastWhere((m) => m.role == 'assistant');

    await (db.update(db.worldbooks)..where((t) => t.id.equals(bookId))).write(
        const WorldbooksCompanion(
            entries: Value(
                '[{"uid":1,"keys":["TRIGGER"],"constant":true,"content":"W2_SENTINEL_NEW"}]')));

    await generate(sid, [member],
        operationId: 'op-2',
        skipUserSave: true,
        onlySpeakerId: member,
        replyToMessageId: target.id);
    final roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('W2_SENTINEL_NEW'));
    expect(roleBody, isNot(contains('W2_SENTINEL_A')));

    final rows = await snapshots();
    expect(rows, hasLength(2));
    final regenerated = rows.lastWhere((r) => r.operationId == 'op-2');
    expect(regenerated.anchorType, 'target_message');
    expect(regenerated.anchorMessageId, target.id);
    expect(regenerated.anchorVersion, target.version);
  });

  test('old operations without snapshots are rejected with zero HTTP',
      () async {
    final novelId = await novel('A');
    final bookId = await book('W2_SENTINEL_A', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);

    // W2-1b 之前的旧操作：用户行 + 旧 P0 批次凭据，没有快照。
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'old-user',
        sessionId: sid,
        role: 'user',
        content: const Value('TRIGGER')));
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'old-ledger',
        sessionId: sid,
        role: 'assistant',
        content: const Value('{}'),
        provenance: Value(jsonEncode({
          'director_batch': {
            'version': 1,
            'operation_id': 'old-op',
            'fingerprint': 'x',
            'target_id': null,
            'public_prompt': 'p',
            'integrity_version': 1,
            'public_prompt_digest': 'd',
            'matches': <int>[],
            'prepared': true,
            'character_scan_before': <String, dynamic>{},
            'session_scan_before': <String, dynamic>{},
            'session_scan_after': <String, dynamic>{},
          }
        })),
        variant: const Value('director_ledger')));

    await expectSnapshotRejected(() => generate(sid, [member],
        operationId: 'old-op', directorRetry: true, skipUserSave: true));

    // 无快照的低层 reusesUser 重试（中断回合无法证明）同样拒绝，不回填。
    await expectSnapshotRejected(
        () => generate(sid, [member], skipUserSave: true));
    expect(await snapshots(), isEmpty);
  });

  test('deleted source book keeps original-round retry and blocks new rounds',
      () async {
    final novelId = await novel('A');
    final bookId = await book('W2_SENTINEL_A', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);

    await generate(sid, [member], operationId: 'op-1');

    // W1 删除保护不变：仍被会话挂载的书不可删（快照不参与活引用检查）。
    await expectLater(api.deleteWorldbook(bookId), throwsA(isA<StateError>()));

    // 绕过保护直接删除书行（模拟残留/旧数据），快照不被级联删除。
    await (db.delete(db.worldbooks)..where((t) => t.id.equals(bookId))).go();
    expect(await snapshots(), hasLength(1));

    // 原轮重试：仍可用快照（Q6）。
    await generate(sid, [member],
        operationId: 'op-1', directorRetry: true, skipUserSave: true);
    final roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('W2_SENTINEL_A'));

    // 新回合：残留引用在首次 HTTP 前拒绝且零 HTTP。
    final before = requests.length;
    await expectLater(
        generate(sid, [member], operationId: 'op-3', content: 'AGAIN'),
        throwsA(isA<WorldbookScopeException>()));
    expect(requests, hasLength(before));
    expect(await snapshots(), hasLength(1));
  });

  test('group turn shares one snapshot with isolated per-role projections',
      () async {
    final novelId = await novel('A');
    final bookId = await book('W2_SHARED_SENTINEL', novelId: novelId);
    final a = await card('GA', novelId, characterBook: {
      'entries': [
        {
          'uid': 1,
          'keys': ['TRIGGER'],
          'constant': true,
          'content': 'W2_CHAR_BOOK_GA',
        }
      ]
    });
    final b = await card('GB', novelId, characterBook: {
      'entries': [
        {
          'uid': 1,
          'keys': ['TRIGGER'],
          'constant': true,
          'content': 'W2_CHAR_BOOK_GB',
        }
      ]
    });
    final sid = await session(
        novelId: novelId,
        members: [a, b],
        worldbookIds: [bookId],
        mode: 'group',
        strategy: 'all');
    // 开启独立导演：角色只见公开投影。
    await writeConfigOverrides(db, sid, {
      'director': {'enabled': true},
      'director_agent_enabled': true,
    });

    failRoles = 1; // 角色 A 失败，B 也失败（failRoles 对所有角色生效）。
    await generate(sid, [a, b], operationId: 'op-1', content: 'TRIGGER');
    expect(await snapshots(), hasLength(1));
    expect((await snapshots()).single.operationId, 'op-1');

    // 修改共享书与两张卡的 character_book。
    await (db.update(db.worldbooks)..where((t) => t.id.equals(bookId))).write(
        const WorldbooksCompanion(
            entries: Value(
                '[{"uid":1,"keys":["TRIGGER"],"constant":true,"content":"W2_SHARED_MODIFIED"}]')));

    failRoles = 0;
    await generate(sid, [a, b],
        operationId: 'op-1',
        directorRetry: true,
        skipUserSave: true,
        content: 'TRIGGER');
    // 所有角色的请求共享同一来源版本（旧 sentinel），且各自只见自己的
    // character_book，不见导演私密 plan。
    final roleBodies = requests
        .where((r) => r['tools'] == null)
        .map((r) => jsonEncode(r['messages']))
        .toList();
    expect(roleBodies, isNotEmpty);
    for (final body in roleBodies.skip(roleBodies.length - 2)) {
      expect(body, contains('W2_SHARED_SENTINEL'));
      expect(body, isNot(contains('W2_SHARED_MODIFIED')));
      expect(body, isNot(contains('W2_PRIVATE_PLAN')));
    }
    final lastTwo = roleBodies.sublist(roleBodies.length - 2);
    expect(lastTwo.first, contains('W2_CHAR_BOOK_GA'));
    expect(lastTwo.first, isNot(contains('W2_CHAR_BOOK_GB')));
    expect(lastTwo.last, contains('W2_CHAR_BOOK_GB'));
    expect(lastTwo.last, isNot(contains('W2_CHAR_BOOK_GA')));
    expect(await snapshots(), hasLength(1));
  });

  test('director read_lore and reviewer read the recovered snapshot', () async {
    final novelId = await novel('A');
    final bookId = await book('W2_SENTINEL_A', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);
    await writeConfigOverrides(db, sid, {
      'director': {'enabled': true},
      'director_agent_enabled': true,
    });

    directorToolBook = bookId;
    failRoles = 1;
    await generate(sid, [member], operationId: 'op-1');
    // 首轮：导演 read_lore 读到原内容。
    final toolBodies = requests
        .where((r) => r['tools'] != null)
        .map((r) => jsonEncode(r['messages']))
        .toList();
    expect(toolBodies.any((b) => b.contains('W2_SENTINEL_A')), isTrue);

    await (db.update(db.worldbooks)..where((t) => t.id.equals(bookId))).write(
        const WorldbooksCompanion(
            entries: Value(
                '[{"uid":1,"keys":["TRIGGER"],"constant":true,"content":"W2_SENTINEL_MODIFIED"}]')));

    directorToolBook = null;
    // 恢复轮：导演不再发工具请求（批次复用）；角色读冻结内容。另测
    // 工具链直接从恢复 scope 读取：损坏快照 → 回合在 HTTP 前终止。
    final results = await generate(sid, [member],
        operationId: 'op-1', directorRetry: true, skipUserSave: true);
    expect(results.single.content, 'ROLE_REPLY');
    final roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('W2_SENTINEL_A'));

    // 快照损坏（digest 不符）：恢复轮在首次 HTTP 前终止，reviewer/工具
    // 均不产生请求。
    final row = (await snapshots()).single;
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    (payload['session_scan']['matched'] as List).clear();
    await (db.update(db.generationWorldbookSnapshots)
          ..where((t) => t.id.equals(row.id)))
        .write(GenerationWorldbookSnapshotsCompanion(
            payloadJson: Value(jsonEncode(payload))));
    final before = requests.length;
    final events = _Events();
    await expectLater(
        generate(
          sid,
          [member],
          operationId: 'op-1',
          directorRetry: true,
          skipUserSave: true,
        ),
        throwsA(isA<WorldbookSnapshotException>()));
    expect(requests, hasLength(before));
    expect(events.errors, isEmpty);
  });

  test('corrupted snapshots are rejected before HTTP and never repaired',
      () async {
    final novelId = await novel('A');
    final bookId = await book('W2_SENTINEL_A', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);
    await generate(sid, [member], operationId: 'op-1');
    final snapshotId = (await snapshots()).single.id;

    // 坏 JSON。
    await (db.update(db.generationWorldbookSnapshots)
          ..where((t) => t.id.equals(snapshotId)))
        .write(const GenerationWorldbookSnapshotsCompanion(
            payloadJson: Value('not-json')));
    await expectSnapshotRejected(() => generate(sid, [member],
        operationId: 'op-1', directorRetry: true, skipUserSave: true));

    // 恢复为合法 JSON 但内容被替换（digest 不符）。
    await (db.update(db.generationWorldbookSnapshots)
          ..where((t) => t.id.equals(snapshotId)))
        .write(GenerationWorldbookSnapshotsCompanion(
            payloadJson: Value(jsonEncode({
      'scope': {
        'cards': <String, dynamic>{},
        'session_worldbook_ids': <String>[],
        'character_worldbook_ids': <String, dynamic>{},
        'session_embedded_entries': <Map<String, dynamic>>[],
        'character_embedded_entries': <String, dynamic>{},
        'books': <Map<String, dynamic>>[],
      },
      'session_scan': {
        'matched': <Map<String, dynamic>>[],
        'state_before': <String, dynamic>{},
        'state_after': <String, dynamic>{},
      },
      'character_scans': <String, dynamic>{},
    }))));
    await expectSnapshotRejected(() => generate(sid, [member],
        operationId: 'op-1', directorRetry: true, skipUserSave: true));

    // 身份字段缺失。
    await (db.update(db.generationWorldbookSnapshots)
          ..where((t) => t.id.equals(snapshotId)))
        .write(const GenerationWorldbookSnapshotsCompanion(
            sourceManifest: Value('{}')));
    await expectSnapshotRejected(() => generate(sid, [member],
        operationId: 'op-1', directorRetry: true, skipUserSave: true));

    // 删除快照（缺失）。
    await (db.delete(db.generationWorldbookSnapshots)
          ..where((t) => t.id.equals(snapshotId)))
        .go();
    await expectSnapshotRejected(() => generate(sid, [member],
        operationId: 'op-1', directorRetry: true, skipUserSave: true));
  });

  test('cross session, story line and novel identities are rejected', () async {
    final novelA = await novel('A');
    final bookId = await book('W2_SENTINEL_A', novelId: novelA);
    final member = await card('M', novelA);
    final sid = await session(
        novelId: novelA, members: [member], worldbookIds: [bookId]);
    await generate(sid, [member], operationId: 'op-1');

    // 跨 session。
    final member2 = await card('M2', novelA);
    final sid2 = await session(novelId: novelA, members: [member2]);
    await expectSnapshotRejected(() => generate(sid2, [member2],
        operationId: 'op-1', directorRetry: true, skipUserSave: true));

    // 跨 story line。
    await expectSnapshotRejected(() async => handleUser(db,
        sessionId: sid,
        storyLineId: 'other-line',
        content: 'TRIGGER',
        cards: {member: await boundCard(db, sid, member)},
        defaultProvider: 'w2snap:actor',
        skipUserSave: true,
        directorOperationId: 'op-1',
        directorRetry: true));

    // 跨 novel：会话 novel_id 与快照身份不符时，恢复层直接拒绝（handleUser
    // 的上游卡归属检查会先拦住常规入口，此处直达快照身份核对）。
    final novelB = await novel('B');
    await expectLater(
        TurnWorldbookSnapshot.recover(db,
            sessionId: sid,
            storyLineId: 'main',
            expectedNovelId: novelB,
            expectedBindings: activeBindings(await conv(sid)),
            operationId: 'op-1'),
        throwsA(isA<WorldbookSnapshotException>()));
  });

  test('operation id is idempotent and conflicting identities are rejected',
      () async {
    final novelA = await novel('A');
    final member = await card('M', novelA);
    final sid = await session(novelId: novelA, members: [member]);
    final sid2 = await session(novelId: novelA, members: [member]);
    final scope = await GenerationWorldbookScope.resolve(db, sid);

    Future<TurnWorldbookSnapshot> create(String op, String session) async =>
        TurnWorldbookSnapshot.create(
          db,
          operationId: op,
          sessionId: session,
          storyLineId: 'main',
          novelId: novelA,
          operationKind: 'user_turn',
          anchorType: 'none',
          anchorMessageId: null,
          anchorVersion: null,
          scope: scope,
          bindings: activeBindings(await conv(session)),
          sessionMatched: const [],
          sessionStateBefore: const {},
          sessionStateAfter: const {},
          characterScans: const {},
        );

    final first = await create('op-idem', sid);
    expect(first.existing, isFalse);
    // 并发/重复创建：同 ID 同身份 → 幂等复用，只产生一个快照。
    final raced = await Future.wait([
      create('op-idem', sid),
      create('op-idem', sid),
    ]);
    expect(raced.every((r) => r.existing), isTrue);
    expect((await snapshots()).where((r) => r.operationId == 'op-idem'),
        hasLength(1));
    // 同 ID 不同 session → 拒绝，原快照未被覆盖。
    await expectLater(() => create('op-idem', sid2),
        throwsA(isA<WorldbookSnapshotException>()));
    final row =
        (await snapshots()).singleWhere((r) => r.operationId == 'op-idem');
    expect(row.sessionId, sid);
  });

  test('retry does not re-roll probability or advance scanner state twice',
      () async {
    final novelId = await novel('A');
    final bookId = await book('W2_STICKY_SENTINEL',
        novelId: novelId,
        extra: {'sticky': 3, 'cooldown': 5, 'constant': false});
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);

    final baseline = jsonDecode((await conv(sid)).worldbookState ?? '{}')
        as Map<String, dynamic>;
    expect(baseline['msg_count'], isNull);

    failRoles = 1;
    await generate(sid, [member], operationId: 'op-1');
    final afterFirst = jsonDecode((await conv(sid)).worldbookState ?? '{}')
        as Map<String, dynamic>;
    expect(afterFirst['msg_count'], 1);
    expect(afterFirst['sticky'], {'$bookId::1': 4});

    await generate(sid, [member],
        operationId: 'op-1', directorRetry: true, skipUserSave: true);
    final afterRetry = jsonDecode((await conv(sid)).worldbookState ?? '{}')
        as Map<String, dynamic>;
    // 冻结恢复：计数幂等 SET，不再次推进。
    expect(afterRetry['msg_count'], 1);
    expect(afterRetry['sticky'], {'$bookId::1': 4});
    expect(afterRetry, equals(afterFirst));

    // 再来一轮真正的新回合才推进。
    await generate(sid, [member], operationId: 'op-2', content: 'AGAIN');
    final afterNew = jsonDecode((await conv(sid)).worldbookState ?? '{}')
        as Map<String, dynamic>;
    expect(afterNew['msg_count'], 2);
  });

  test(
      'ordinary continue starts a new operation; length continuation does '
      'not add snapshots', () async {
    final novelId = await novel('A');
    final bookId = await book('W2_SENTINEL_A', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);

    finishLength = 1; // 首次角色回复 finish_reason=length，进程内自动续写。
    await generate(sid, [member], operationId: 'op-1');
    expect(await snapshots(), hasLength(1));
    expect(requests.where((r) => r['tools'] == null).length,
        greaterThanOrEqualTo(2));

    // 普通「继续对话」：新操作、新快照。
    await generate(sid, [member],
        operationId: 'op-2',
        content: '[Continue the conversation]',
        skipUserSave: true);
    final rows = await snapshots();
    expect(rows, hasLength(2));
    expect(rows.map((r) => r.operationId).toSet(), {'op-1', 'op-2'});
    expect(rows.lastWhere((r) => r.operationId == 'op-2').anchorType, 'none');
  });

  test('oversized snapshot is rejected safely without truncation', () async {
    final novelId = await novel('A');
    final huge = 'X' * (worldbookSnapshotMaxBytes + 1024);
    final bookId = await book(huge, novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);
    final stateBefore = (await conv(sid)).worldbookState;

    final before = requests.length;
    await expectLater(generate(sid, [member], operationId: 'op-1'),
        throwsA(isA<WorldbookSnapshotTooLargeException>()));
    // 首次 HTTP 前阻断、不截断、无孤立 scanner 推进；玩家输入保留。
    expect(requests, hasLength(before));
    expect(await snapshots(), isEmpty);
    expect((await conv(sid)).worldbookState, stateBefore);
    final userRows =
        (await db.select(db.messages).get()).where((m) => m.role == 'user');
    expect(userRows, isNotEmpty);
  });

  test('E10 author desk context does not create snapshots', () async {
    final novelId = await novel('A');
    final bookId = await book('W2_SENTINEL_A', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);

    final context = await api.getAuthorDeskContext(sid);
    expect(jsonEncode(context), contains('W2_SENTINEL_A'));
    expect(await snapshots(), isEmpty);
  });

  test('turn snapshot rows expose the recovery material', () async {
    final novelId = await novel('A');
    final bookId = await book('W2_SENTINEL_A', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);
    await generate(sid, [member], operationId: 'op-1');

    final snapshot =
        TurnWorldbookSnapshot.validateRow((await snapshots()).single);
    expect(snapshot.operationId, 'op-1');
    expect(snapshot.sessionMatched, isNotEmpty);
    expect(snapshot.characterScans.keys, contains(member));
    final scope = snapshot.buildScope();
    expect(scope.sessionEntries().length, 1);
    expect(scope.characterEntries(member), isEmpty);
    expect(scope.allowedWorldbookIds, {bookId});
  });
}
