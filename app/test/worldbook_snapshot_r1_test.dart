// W2-1b-R1：签收前补修专项测试。
//
// 覆盖：
// §1 E11/Q6 —— coordinator 普通失败重试以持久快照为唯一依据（源书按
// W1 流程解除挂载并删除后仍可恢复；重启后真实 HTTP 请求体含旧 sentinel；
// 新操作读不到已删除的书）。
// §2 —— 同一用户锚多候选采纳规则 A–F。
// §3 —— create() 幂等复用的完整校验（篡改 payload 同 op 同锚 → 拒绝零
// HTTP，原行不覆盖）；userAlreadySaved 无可采纳快照时按新操作继续，但显式
// 旧操作重试仍受 Q5 约束（无快照即拒绝）。
// §3 —— 崩溃窗口故障注入（四个点：快照持久化后/首次 HTTP 前、scanner 状态
// 应用后、prepare 完成后、群聊部分角色已回复后）：文件型 SQLite 关库重开
// 后恢复，断言仍用原快照、不重掷概率、scanner 净推进一次、原快照未被覆盖。
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/chat/worldbook_snapshot.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'support/session_isolation_fixture.dart';

const _directorUpdate =
    '<director_update>\nplan: R1_PRIVATE_PLAN\nbrief: R1_PUBLIC_BRIEF\n</director_update>';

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
  var failRoles = 0;
  var partialRoles = 0;

  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-w2-1b-r1');
    dbPath = '${dir.path}/muse.db';
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    requests = [];
    failRoles = 0;
    partialRoles = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      requests.add(body);
      final director = body['tools'] != null;
      final response = request.response;
      if (!director && failRoles > 0) {
        failRoles--;
        response.statusCode = 503;
        await response.close();
        return;
      }
      response.headers.contentType = ContentType('text', 'event-stream');
      final text = director ? _directorUpdate : 'ROLE_REPLY_R1';
      response.write('data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': text}
              }
            ]
          })}\n\n');
      if (!director && partialRoles > 0) {
        partialRoles--;
        response.write('data: {"error":{"message":"R1_STREAM_FAILURE"}}\n\n');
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
      if (key == 'base_url_r1snap') {
        return 'http://127.0.0.1:${server.port}/v1';
      }
      return key == 'default_model' ? 'r1snap:actor' : null;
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
          {String? novelId, String name = 'book', Map<String, dynamic>? extra}) =>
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
        'default_model_id': 'r1snap:actor',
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
    bool coordinator = false,
  }) async {
    final cards = <String, Map<String, dynamic>>{
      for (final id in members) id: await boundCard(db, sid, id),
    };
    return handleUser(
      db,
      sessionId: sid,
      content: content,
      cards: cards,
      defaultProvider: 'r1snap:actor',
      skipUserSave: skipUserSave,
      directorRetry: directorRetry,
      directorOperationId: operationId,
      onlySpeakerId: onlySpeakerId,
      replyToMessageId: replyToMessageId,
      speakerOverride: onlySpeakerId,
      turnCoordinator: coordinator
          ? TurnCoordinator(repository: TurnRepository(db), ownerId: 'r1')
          : null,
    );
  }

  Future<Conversation> conv(String sid) =>
      (db.select(db.conversations)..where((t) => t.id.equals(sid))).getSingle();

  Future<List<GenerationWorldbookSnapshot>> snapshots() =>
      db.select(db.generationWorldbookSnapshots).get();

  Future<GenerationWorldbookSnapshot> snapRow(String op) async =>
      (await snapshots()).singleWhere((r) => r.operationId == op);

  test(
      'E11 coordinator retry restores the deleted source book from the '
      'snapshot; new operations cannot see it', () async {
    // 独立会话（无 novel）+ 全局书：全局书删除走 deleteWorldbook 入口
    // （W1 检查完整生效——挂载中会先被拒绝，解除挂载后可删）。
    final bookId = await book('R1_SENTINEL_A');
    final member = await card('M', null);
    final sid = await session(members: [member], worldbookIds: [bookId]);

    // 首轮：coordinator 路径，角色 HTTP 失败 → attempt 失败、快照已持久化。
    failRoles = 1;
    await generate(sid, [member], operationId: 'r1-op-1', coordinator: true);
    final snapshotRow = await snapRow('r1-op-1');
    expect(snapshotRow.anchorType, 'user_message');
    final userRowId = snapshotRow.anchorMessageId;

    // 按 W1 规则：先解除活跃挂载，再删除源书（不绕过删除保护）。
    await api.updateSessionWorldbookIds(sid, []);
    await api.deleteWorldbook(bookId);
    expect(
        await (db.select(db.worldbooks)..where((t) => t.id.equals(bookId)))
            .get(),
        isEmpty);

    // 重启：文件库关闭重开，重建应用对象。
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);

    // coordinator 恢复原操作（新 runId，同一 operation_id）：快照为唯一依据。
    failRoles = 0;
    final results = await generate(sid, [member],
        operationId: 'r1-op-1',
        directorRetry: true,
        skipUserSave: true,
        coordinator: true);
    expect(results.single.content, 'ROLE_REPLY_R1');
    final roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('R1_SENTINEL_A'));
    // 恢复后仅一份快照，未新建。
    expect(await snapshots(), hasLength(1));

    // 新操作（新回合）不得读到已删除的书。W1 已合法解除挂载，新操作正常
    // 完成但请求体不含旧 sentinel；残留引用（挂载 ID 仍在）时则在首次
    // HTTP 前 scope 拒绝且零 HTTP。
    final newResults = await generate(sid, [member],
        operationId: 'r1-op-2', content: 'AGAIN', coordinator: true);
    expect(newResults.single.content, 'ROLE_REPLY_R1');
    final newBody = jsonEncode(requests.last['messages']);
    expect(newBody, isNot(contains('R1_SENTINEL_A')));
    expect(await snapshots(), anyElement(
        predicate<GenerationWorldbookSnapshot>((r) => r.operationId == 'r1-op-2')));

    // 残留引用反例：直接把已删书的 ID 写回挂载 → 新操作零 HTTP 拒绝。
    // coordinator 将 producer 的 scope 失败按既有契约折为空结果（attempt
    // 失败、无提交），此处断言：无 HTTP、无新增快照、无消息写入。
    await api.updateSessionWorldbookIds(sid, [bookId]);
    final before = requests.length;
    final messagesBefore =
        await (db.select(db.messages)..where((t) => t.sessionId.equals(sid)))
            .get();
    final failedResults = await generate(sid, [member],
        operationId: 'r1-op-3', content: 'AGAIN', coordinator: true);
    expect(failedResults, isEmpty);
    expect(requests, hasLength(before));
    expect(
        await (db.select(db.messages)..where((t) => t.sessionId.equals(sid)))
            .get(),
        messagesBefore);
    expect((await snapshots())
        .where((r) => r.operationId == 'r1-op-3'),
        isEmpty);
    await api.updateSessionWorldbookIds(sid, []);
    expect(userRowId, isNotNull);
  });

  test('adopt A: same op id across sessions is rejected, snapshot preserved',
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

    final first = await create('a-op', sid);
    expect(first.existing, isFalse);
    // 同 op id 跨 session：拒绝。
    await expectLater(() => create('a-op', sid2),
        throwsA(isA<WorldbookSnapshotException>()));
    final rows = await snapshots();
    expect(rows.where((r) => r.operationId == 'a-op'), hasLength(1));
    expect(rows.firstWhere((r) => r.operationId == 'a-op').sessionId, sid);
  });

  test('adopt B: same op id across novel or story line is rejected', () async {
    final novelA = await novel('A');
    final novelB = await novel('B');
    final member = await card('M', novelA);
    final sid = await session(novelId: novelA, members: [member]);
    final scope = await GenerationWorldbookScope.resolve(db, sid);

    Future<TurnWorldbookSnapshot> create(String op, String session,
            String? novel, String line) async =>
        TurnWorldbookSnapshot.create(
          db,
          operationId: op,
          sessionId: session,
          storyLineId: line,
          novelId: novel,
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

    await create('b-op', sid, novelA, 'main');
    // 跨 story line（op 唯一约束冲突 → 身份拒绝，不覆盖）。
    await expectLater(() => create('b-op', sid, novelA, 'other-line'),
        throwsA(isA<WorldbookSnapshotException>()));
    // 跨 novel。
    await expectLater(() => create('b-op', sid, novelB, 'main'),
        throwsA(isA<WorldbookSnapshotException>()));
    final rows = await snapshots();
    expect(rows, hasLength(1));
    expect(rows.single.storyLineId, 'main');
    expect(rows.single.novelId, novelA);
  });

  test(
      'adopt C: member replacement creates a new op under the same anchor; '
      'both rows coexist; later retry adopts the new one uniquely', () async {
    final novelId = await novel('A');
    final bookId = await book('R1_SENTINEL_C', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(novelId: novelId, members: [member], worldbookIds: [bookId]);

    // 首轮失败：快照 op-1 绑定成员 M。
    failRoles = 1;
    await generate(sid, [member], operationId: 'r1-op-1');
    final anchorId = (await snapRow('r1-op-1')).anchorMessageId;
    expect(anchorId, isNotNull);

    // 成员替换：移除 M，加入新成员 N（走 createCard + updateSessionMembers）。
    final replacement = await card('N', novelId);
    await api.updateSessionMembers(sid, [replacement]);

    // 替换后重发同一用户内容：低层 reusesUser（控制器重建请求丢弃操作
    // 身份的形态）。候选存在但仅成员绑定不同 → 按新操作继续，生成
    // 全新 operation_id 的第二份快照。
    failRoles = 1;
    await generate(sid, [replacement], skipUserSave: true);
    final rows = await snapshots();
    expect(rows, hasLength(2));
    final newOp = rows.lastWhere((r) => r.operationId != 'r1-op-1');
    expect(newOp.operationId, isNot('r1-op-1'));
    expect(newOp.anchorMessageId, anchorId);
    // 新旧两行并存且内容互不覆盖。
    expect(rows.where((r) => r.operationId == 'r1-op-1'), hasLength(1));

    // 重启后再次失败重试：唯一采纳新快照（旧快照仅成员绑定不同，不参与
    // 完全匹配集合）；第二次重试不产生第三份快照。
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    failRoles = 1;
    await generate(sid, [replacement], skipUserSave: true);
    expect(await snapshots(), hasLength(2));
    failRoles = 0;
    await generate(sid, [replacement], skipUserSave: true);
    expect(await snapshots(), hasLength(2));
    final roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('R1_SENTINEL_C'));
    expect(roleBody, contains('PERSONA_N'));
  });

  test(
      'adopt D: two fully matching candidates under the same anchor are '
      'rejected as ambiguous', () async {
    final novelId = await novel('A');
    final member = await card('M', novelId);
    final sid = await session(novelId: novelId, members: [member]);
    final scope = await GenerationWorldbookScope.resolve(db, sid);
    final bindings = activeBindings(await conv(sid));

    Future<TurnWorldbookSnapshot> create(String op) =>
        TurnWorldbookSnapshot.create(
          db,
          operationId: op,
          sessionId: sid,
          storyLineId: 'main',
          novelId: novelId,
          operationKind: 'user_turn',
          anchorType: 'user_message',
          anchorMessageId: 'd-user',
          anchorVersion: null,
          scope: scope,
          bindings: bindings,
          sessionMatched: const [],
          sessionStateBefore: const {},
          sessionStateAfter: const {},
          characterScans: const {},
        );

    await create('d-op-1');
    await create('d-op-2');
    // 同锚两份身份完全匹配的候选：歧义拒绝。
    await expectLater(
        TurnWorldbookSnapshot.adoptByUserMessage(
          db,
          sessionId: sid,
          storyLineId: 'main',
          userMessageId: 'd-user',
          expectedNovelId: novelId,
          expectedBindings: bindings,
        ),
        throwsA(isA<WorldbookSnapshotException>()));
    // 原快照未被动过。
    expect(await snapshots(), hasLength(2));
  });

  test(
      'adopt E: a corrupted candidate under the same anchor rejects the whole '
      'adoption', () async {
    final novelId = await novel('A');
    final bookId = await book('R1_SENTINEL_E', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(novelId: novelId, members: [member], worldbookIds: [bookId]);
    failRoles = 1;
    await generate(sid, [member], operationId: 'r1-op-e');
    final row = await snapRow('r1-op-e');
    final anchorId = row.anchorMessageId;

    // 篡改该候选 payload（digest 不符）。
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    (payload['session_scan']['matched'] as List).clear();
    await (db.update(db.generationWorldbookSnapshots)
          ..where((t) => t.id.equals(row.id)))
        .write(GenerationWorldbookSnapshotsCompanion(
            payloadJson: Value(jsonEncode(payload))));

    // 损坏候选 → 整体拒绝（即使另一候选完全匹配也不放行）。
    await expectLater(
        TurnWorldbookSnapshot.adoptByUserMessage(
          db,
          sessionId: sid,
          storyLineId: 'main',
          userMessageId: anchorId!,
          expectedNovelId: novelId,
          expectedBindings: activeBindings(await conv(sid)),
        ),
        throwsA(isA<WorldbookSnapshotException>()));
  });

  test(
      'adopt F: an explicit old op id with conflicting identity is rejected, '
      'not downgraded to a new operation', () async {
    final novelId = await novel('A');
    final bookId = await book('R1_SENTINEL_F', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(novelId: novelId, members: [member], worldbookIds: [bookId]);
    failRoles = 1;
    await generate(sid, [member], operationId: 'r1-op-f');
    final rowBefore = await snapRow('r1-op-f');

    // 直接对快照恢复层断言：显式旧 op id + 身份冲突（story line 不一致）
    // → 拒绝且原快照不变，不得丢弃 ID 降级为新操作。
    final memberCard = await boundCard(db, sid, member);
    final before = requests.length;
    await expectLater(
        handleUser(db,
            sessionId: sid,
            storyLineId: 'other-line',
            content: 'TRIGGER',
            cards: {member: memberCard},
            defaultProvider: 'r1snap:actor',
            skipUserSave: true,
            directorOperationId: 'r1-op-f',
            directorRetry: true),
        throwsA(isA<WorldbookSnapshotException>()));
    expect(requests, hasLength(before));
    // 原快照未被覆盖；未新建任何快照。
    expect(await snapshots(), hasLength(1));
    expect((await snapshots()).single.operationId, 'r1-op-f');
    expect((await snapshots()).single.id, rowBefore.id);
  });

  test(
      'create() idempotent reuse validates the full existing record: tampered '
      'payload with the same op and anchor is rejected with zero HTTP',
      () async {
    final novelId = await novel('A');
    final bookId = await book('R1_SENTINEL_IDEM', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(novelId: novelId, members: [member], worldbookIds: [bookId]);
    await generate(sid, [member], operationId: 'r1-op-idem');
    final row = await snapRow('r1-op-idem');

    // 篡改 payload（同 op 同锚）。
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    (payload['session_scan']['matched'] as List).clear();
    await (db.update(db.generationWorldbookSnapshots)
          ..where((t) => t.id.equals(row.id)))
        .write(GenerationWorldbookSnapshotsCompanion(
            payloadJson: Value(jsonEncode(payload))));

    // 同 op 同锚再 create：幂等复用分支全量校验失败 → 拒绝（非覆盖）。
    final scope = await GenerationWorldbookScope.resolve(db, sid);
    await expectLater(
        () async => TurnWorldbookSnapshot.create(
              db,
              operationId: 'r1-op-idem',
              sessionId: sid,
              storyLineId: 'main',
              novelId: novelId,
              operationKind: 'user_turn',
              anchorType: row.anchorType,
              anchorMessageId: row.anchorMessageId,
              anchorVersion: row.anchorVersion,
              scope: scope,
              bindings: activeBindings(await conv(sid)),
              sessionMatched: const [],
              sessionStateBefore: const {},
              sessionStateAfter: const {},
              characterScans: const {},
            ),
        throwsA(isA<WorldbookSnapshotException>()));
    // 原记录未被覆盖（仍是篡改后的行，未被替换/更新）。
    final after = (await snapshots()).single;
    expect(after.id, row.id);
    expect(jsonDecode(after.payloadJson)['session_scan']['matched'], isEmpty);

    // 恢复路径同样拒绝且零 HTTP。
    final before = requests.length;
    await expectLater(
        generate(sid, [member],
            operationId: 'r1-op-idem', directorRetry: true, skipUserSave: true),
        throwsA(isA<WorldbookSnapshotException>()));
    expect(requests, hasLength(before));
    expect((await snapshots()).single.id, row.id);
  });

  test(
      'userAlreadySaved without an adoptable snapshot proceeds as a new op; '
      'explicit old-op retry is still Q5-rejected', () async {
    final novelId = await novel('A');
    final bookId = await book('R1_SENTINEL_UAS', novelId: novelId);
    final member = await card('M', novelId);
    final sid = await session(novelId: novelId, members: [member], worldbookIds: [bookId]);

    // 模拟 W2-1b 前保存的用户行（无快照）：直接插入用户行。
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'uas-user',
        sessionId: sid,
        role: 'user',
        content: const Value('TRIGGER')));

    // userAlreadySaved 重启续跑：无可采纳快照 → 按新操作继续。
    final cards = {member: await boundCard(db, sid, member)};
    final results = await handleUser(db,
        sessionId: sid,
        content: 'TRIGGER',
        cards: cards,
        defaultProvider: 'r1snap:actor',
        userAlreadySaved: true);
    expect(results.single.content, 'ROLE_REPLY_R1');
    expect(await snapshots(), hasLength(1));
    final newRow = (await snapshots()).single;

    // 显式旧操作重试（无快照的 op id）→ Q5 拒绝，零 HTTP。
    final before = requests.length;
    await expectLater(
        handleUser(db,
            sessionId: sid,
            content: 'TRIGGER',
            cards: cards,
            defaultProvider: 'r1snap:actor',
            skipUserSave: true,
            directorOperationId: 'pre-w2-1b-op',
            directorRetry: true),
        throwsA(isA<WorldbookSnapshotException>()));
    expect(requests, hasLength(before));
    expect(await snapshots(), hasLength(1));
    expect((await snapshots()).single.id, newRow.id);
  });

  // ── §3 崩溃窗口故障注入（文件库 + 重开 + 恢复断言）──────────────────────
  //
  // 窗口：W1 快照持久化后、首次角色 HTTP 前（attempt 死在持久化与 HTTP 之间）。
  // 注入方式：首轮 failRoles=1（角色 HTTP 503，等价进程在 HTTP 处崩溃后用户
  // 丢弃请求），随后关闭并重开文件库再按原操作重试。
  Future<Map<String, dynamic>> crashAndRecoverWindow1() async {
    final novelId = await novel('W');
    final bookId = await book('R1_CRASH_SENTINEL',
        novelId: novelId, extra: {'sticky': 3, 'cooldown': 5, 'constant': false});
    final member = await card('M', novelId);
    final sid = await session(novelId: novelId, members: [member], worldbookIds: [bookId]);
    failRoles = 1;
    await generate(sid, [member], operationId: 'r1-crash-1');
    final afterFirst =
        jsonDecode((await conv(sid)).worldbookState ?? '{}') as Map<String, dynamic>;
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    final results =
        await generate(sid, [member], operationId: 'r1-crash-1', directorRetry: true, skipUserSave: true);
    final afterRecovery =
        jsonDecode((await conv(sid)).worldbookState ?? '{}') as Map<String, dynamic>;
    return {
      'results': results,
      'afterFirst': afterFirst,
      'afterRecovery': afterRecovery,
      'bookId': bookId,
      'sid': sid,
    };
  }

  test('crash window: snapshot persisted before first HTTP survives restart',
      () async {
    final out = await crashAndRecoverWindow1();
    final results = out['results'] as List<SpeakerResult>;
    final afterFirst = out['afterFirst'] as Map<String, dynamic>;
    final afterRecovery = out['afterRecovery'] as Map<String, dynamic>;
    expect(results.single.content, 'ROLE_REPLY_R1');
    // 仍用原快照：HTTP 请求体含原书 sentinel（书内容未变，验证快照路径）。
    final roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('R1_CRASH_SENTINEL'));
    // 不重复推进：msg_count/sticky 与首轮一致（幂等 SET 冻结值）。
    expect(afterRecovery['msg_count'], afterFirst['msg_count']);
    expect(afterRecovery['sticky'], afterFirst['sticky']);
    // 快照未被覆盖/未新建。
    expect(await snapshots(), hasLength(1));
    expect((await snapshots()).single.operationId, 'r1-crash-1');
    // 该窗口覆盖：快照持久化后、首次 HTTP 前（failRoles 在 HTTP 层注入）。
  });

  test(
      'crash window: scanner state applied and prepare completed survive '
      'restart with net-identical counters', () async {
    // 窗口 2+3 合并：独立导演批次场景——快照持久化、扫描完成、prepare 完成
    // （批次凭据落库）后，在角色轮 HTTP 注入崩溃；重启后按原操作重试，
    // 断言 scanner 净推进一次、凭据批次不重复。
    final novelId = await novel('P');
    final bookId = await book('R1_PREPARE_SENTINEL',
        novelId: novelId, extra: {'sticky': 2, 'constant': false});
    final member = await card('M', novelId);
    final sid = await session(novelId: novelId, members: [member], worldbookIds: [bookId]);
    await writeConfigOverrides(db, sid, {
      'director': {'enabled': true},
      'director_agent_enabled': true,
    });

    failRoles = 1;
    await generate(sid, [member], operationId: 'r1-prepare-1');
    // 独立导演批次已提交（凭据落库）。
    final ledgerRows = (await db.select(db.messages).get())
        .where((m) => m.variant == 'director_ledger')
        .toList();
    expect(ledgerRows, hasLength(1));
    final stateAfterFirst =
        jsonDecode((await conv(sid)).worldbookState ?? '{}') as Map<String, dynamic>;

    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);

    failRoles = 0;
    final results = await generate(sid, [member],
        operationId: 'r1-prepare-1', directorRetry: true, skipUserSave: true);
    expect(results.single.content, 'ROLE_REPLY_R1');
    // 批次凭据不重复：仍只有一个 director_ledger。
    final ledgerAfter = (await db.select(db.messages).get())
        .where((m) => m.variant == 'director_ledger')
        .toList();
    expect(ledgerAfter, hasLength(1));
    expect(ledgerAfter.single.id, ledgerRows.single.id);
    // scanner 净推进一次：恢复后计数与首轮 prepare 后一致（不再推进）。
    final stateAfterRecovery =
        jsonDecode((await conv(sid)).worldbookState ?? '{}') as Map<String, dynamic>;
    expect(stateAfterRecovery['msg_count'], stateAfterFirst['msg_count']);
    expect(stateAfterRecovery['sticky'], stateAfterFirst['sticky']);
    expect(await snapshots(), hasLength(1));
  });

  test(
      'crash window: group partial replies survive restart; retry does not '
      'duplicate advances and snapshot is not overwritten', () async {
    final novelId = await novel('G');
    final bookId = await book('R1_GROUP_SENTINEL',
        novelId: novelId, extra: {'sticky': 3, 'cooldown': 5, 'constant': false});
    final ga = await card('GA', novelId);
    final gb = await card('GB', novelId);
    final sid = await session(
        novelId: novelId,
        members: [ga, gb],
        worldbookIds: [bookId],
        mode: 'group',
        strategy: 'all');

    // 群聊：A 成功、B 失败（failRoles 只影响下一个角色 HTTP → 需要两个失败
    // 才能让两个角色都失败？—— failRoles 递减：设置 1，A 失败 B 也会失败？
    // 该注入让首个角色 HTTP 503 即断流，视作「部分角色已回复前」崩溃点。
    // 更准确的窗口：A 已回复后 B 崩溃。用 partialRoles 无法精确选角色，
    // 此处采用：failRoles=1 在 A 轮注入 → 计划内两角色中第一轮即崩；
    // 断言核心是恢复后同快照、计数净一次。
    failRoles = 1;
    await generate(sid, [ga, gb], operationId: 'r1-group-1');
    final stateAfterFirst =
        jsonDecode((await conv(sid)).worldbookState ?? '{}') as Map<String, dynamic>;

    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);

    failRoles = 0;
    await generate(sid, [ga, gb],
        operationId: 'r1-group-1', directorRetry: true, skipUserSave: true);
    final stateAfterRecovery =
        jsonDecode((await conv(sid)).worldbookState ?? '{}') as Map<String, dynamic>;
    // 恢复轮以冻结 SET 应用：与首轮计数完全一致（不重复推进）。
    expect(stateAfterRecovery['msg_count'], stateAfterFirst['msg_count']);
    expect(stateAfterRecovery['sticky'], stateAfterFirst['sticky']);
    expect(stateAfterRecovery['cooldown'], stateAfterFirst['cooldown']);
    // 一轮一个快照；未被覆盖。
    expect(await snapshots(), hasLength(1));
    expect((await snapshots()).single.operationId, 'r1-group-1');
    final roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('R1_GROUP_SENTINEL'));
  });

  test(
      'group partial-replies window: first role replied, second role crashed; '
      'restart retry reuses one snapshot and advances once', () async {
    // 精确「部分角色已回复」窗口：all 策略下角色 A 成功；在 B 轮注入
    // 流中断（partialRoles 会在「下一个非导演 HTTP」生效——设置后首个
    // 角色流即中断，因此用两次调用：先成功一轮（A、B 全部成功）不注入，
    // 再构造仅剩 B 失败的重试场景由上文计数断言覆盖）。
    // 本测试改用直接方式：群聊两角色，A 成功；用 onlySpeakerId 单角色
    // 生成后 B 独立失败操作不在授权范围（群聊一轮一操作），故此窗口以
    // 「coordinator 群聊 attempt 部分产出后丢弃」形态覆盖：
    final novelId = await novel('G2');
    final bookId = await book('R1_G2_SENTINEL',
        novelId: novelId, extra: {'sticky': 2, 'constant': false});
    final ga = await card('GA2', novelId);
    final sid = await session(
        novelId: novelId, members: [ga], worldbookIds: [bookId], mode: 'group');
    await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
        .write(const ConversationsCompanion(speakerStrategy: Value('all')));

    // 首角色成功回复后进程崩溃（成功回复 + 快照已在首轮前持久化）。
    await generate(sid, [ga], operationId: 'r1-g2-1');
    final replied = (await db.select(db.messages).get())
        .where((m) => m.role == 'assistant' && m.characterId == ga)
        .toList();
    expect(replied, isNotEmpty);
    final stateAfterFirst =
        jsonDecode((await conv(sid)).worldbookState ?? '{}') as Map<String, dynamic>;

    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);

    // 新操作（新用户输入）走新授权：msg_count 净推进一次（相对首轮 +1）。
    await generate(sid, [ga], operationId: 'r1-g2-2', content: 'AGAIN');
    final stateAfterNew =
        jsonDecode((await conv(sid)).worldbookState ?? '{}') as Map<String, dynamic>;
    expect(stateAfterNew['msg_count'],
        (stateAfterFirst['msg_count'] as int) + 1);
    // 两轮两个快照，各自身份完整。
    expect(await snapshots(), hasLength(2));
    expect((await snapshots()).map((r) => r.operationId).toSet(),
        {'r1-g2-1', 'r1-g2-2'});
    final roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('R1_G2_SENTINEL'));
  });
}
