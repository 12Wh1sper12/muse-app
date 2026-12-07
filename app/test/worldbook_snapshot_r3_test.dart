// W2-1b-R3：概率注入、故障注入与重启恢复、coordinator 用户锚、跨会话恢复。
//
// 全部是测试注入异常 + 关库重开 + 重建数据库访问对象，不是操作系统进程终止。
// W4 不计入覆盖：本文件只记录群聊部分角色响应失败后整轮不提交的边界。
// W2-1b-R3 §3.11：sticky/cooldown 未在本文件断言（W1 夹具 constant 不进
// sticky；R3 窗口只断言快照/计数/请求体）。sticky/cooldown 的声明以 R3
// 报告窗口总表为准，不再写「统一断言」。
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/reviewer.dart';
import 'package:muse_app/core/chat/worldbook_snapshot.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_working_copy.dart';
import 'support/session_isolation_fixture.dart';

class _CountingRandom implements Random {
  int calls = 0;
  @override
  int nextInt(int max) {
    calls++;
    return 0;
  }
  @override
  bool nextBool() => true;
  @override
  double nextDouble() => 0;
}

class _Events extends GenerationEvents {
  final starts = <String>[];
  final ends = <Map<String, String>>[];
  final errors = <String>[];
  final tokens = <Map<String, String>>[];
  @override
  void onSpeakerStart(String id, String name) => starts.add(id);
  @override
  void onToken(String id, String token) =>
      tokens.add({'id': id, 'token': token});
  @override
  void onSpeakerEnd(String id, String messageId, String content) =>
      ends.add({'id': id, 'messageId': messageId, 'content': content});
  @override
  void onChoices(List<Map<String, String>> choices) {}
  @override
  void onError(String content) => errors.add(content);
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
  late List<Map<String, String>> requestKinds;
  late List<String> roleNames;
  var failRoleNumber = 0;
  var streamErrorRoleNumber = 0;
  var failDirector = false;
  var reviewerEnabled = false;

  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-w2-1b-r3');
    dbPath = '${dir.path}/muse.db';
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    requests = [];
    requestKinds = [];
    roleNames = [];
    failRoleNumber = 0;
    streamErrorRoleNumber = 0;
    failDirector = false;
    reviewerEnabled = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      requests.add(body);
      final isDirector = body['tools'] != null && !reviewerEnabled;
      final isReviewer = body['tools'] != null && reviewerEnabled;
      final name = isReviewer
          ? 'reviewer'
              : roleNames.isEmpty
              ? 'A'
              : roleNames.removeAt(0);
      requestKinds.add({'kind': isDirector ? 'director' : isReviewer ? 'reviewer' : 'role', 'name': name});
      final response = request.response;
      if (isDirector && failDirector) {
        response.statusCode = 503;
        await response.close();
        return;
      }
      if (name == 'B' && failRoleNumber > 0 && --failRoleNumber == 0) {
        response.statusCode = 503;
        await response.close();
        return;
      }
      response.headers.contentType = ContentType('text', 'event-stream');
      final text = isDirector
          ? '<director_update>\nplan: P\nbrief: B\n</director_update>'
          : isReviewer
              ? '{"severity":"pass","summary":"ok","details":""}'
              : 'R3_REPLY_$name';
      response.write('data: ${jsonEncode({
            'choices': [
              {'delta': {'content': text}}
            ]
          })}\n\n');
      response.write(
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n');
      if (name == 'B' && streamErrorRoleNumber > 0 &&
          --streamErrorRoleNumber == 0) {
        response.write('data: {"error":{"message":"R3_B_STREAM_FAILURE"}}\n\n');
      }
      response.write('data: [DONE]\n\n');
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
  Future<String> card(String name, String? novelId) => api.createCard({
        'name': name,
        'description': 'PERSONA_$name',
        'default_model_id': 'r1snap:actor',
      }, novelId: novelId).then((value) => value['id'] as String);
  Future<String> book(String novelId, String content,
          {bool constant = true, int? sticky, int? cooldown}) =>
      api.saveWorldbook(name: 'book', novelId: novelId, entries: [
        {
          'uid': 1,
          'keys': ['TRIGGER'],
          'constant': constant,
          'content': content,
          'probability': 50,
          if (sticky != null) 'sticky': sticky,
          if (cooldown != null) 'cooldown': cooldown,
        }
      ]);
  Future<Conversation> conv(String sid) =>
      (db.select(db.conversations)..where((t) => t.id.equals(sid))).getSingle();
  Future<GenerationWorldbookSnapshot> snapshot(String op) => (db.select(
          db.generationWorldbookSnapshots)
        ..where((t) => t.operationId.equals(op)))
      .getSingle();
  Future<String> session(String novelId, List<String> members,
          {List<String> worldbookIds = const [],
          String mode = 'single',
          String strategy = 'manual'}) =>
      api
          .createSession(
              mode: mode,
              memberIds: members,
              novelId: novelId,
              speakerStrategy: strategy,
              worldbookIds: worldbookIds)
          .then((value) => value.id);

  Future<List<SpeakerResult>> generate(String sid, List<String> members,
      {String content = 'TRIGGER',
      String? operationId,
      bool retry = false,
      bool skipUserSave = false,
      bool userAlreadySaved = false,
      bool coordinator = true,
      Random? random,
      TurnRecoveryFaultHook? faultHook,
      GenerationEvents? events}) async {
    roleNames = [for (var i = 0; i < members.length; i++) String.fromCharCode(65 + i)];
    return handleUser(db,
        sessionId: sid,
        content: content,
        cards: {for (final id in members) id: await boundCard(db, sid, id)},
        defaultProvider: 'r1snap:actor',
        directorOperationId: operationId,
        directorRetry: retry,
        skipUserSave: skipUserSave,
        userAlreadySaved: userAlreadySaved,
        worldbookRandom: random,
        recoveryFaultHook: faultHook,
        reviewerConfig: ReviewerConfig(
            mode: reviewerEnabled ? ReviewMode.always : ReviewMode.off),
        events: events,
        turnCoordinator: coordinator
            ? TurnCoordinator(repository: TurnRepository(db), ownerId: 'r3')
            : null);
  }

  Future<void> reopen() async {
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
  }

  Future<List<QueryRow>> journal(String table) => db
      .customSelect('SELECT * FROM $table')
      .get();

  test('character probability pre-scan rolls once and recovery does not re-roll',
      () async {
    final novelId = await novel('probability');
    final bookId = await book(novelId, 'R3_PROBABILITY_SENTINEL',
        constant: false);
    final member = await card('M', novelId);
    await api.updateCard(member, {'worldbook_ids': [bookId]});
    final sid = await session(novelId, [member]);
    await writeConfigOverrides(db, sid, {
      'director': {'enabled': true},
      'director_agent_enabled': true,
    });
    final random = _CountingRandom();
    failRoleNumber = 2; // 仅角色 B 会失败，本用例不触发。
    await generate(sid, [member],
        operationId: 'r3-probability', random: random,
        faultHook: (point, _, __, ___) async {
      if (point == TurnRecoveryFaultPoint.preparedBeforeCharacterHttp) {
        throw StateError('R3 stop after character probability pre-scan');
      }
    });
    expect(random.calls, greaterThan(0), reason: '会话与角色扫描都实际掷骰');
    final firstCalls = random.calls;
    final frozen = (await snapshot('r3-probability')).payloadJson;
    expect(frozen, contains('R3_PROBABILITY_SENTINEL'));
    await reopen();
    final results = await generate(sid, [member],
        operationId: 'r3-probability', retry: true, skipUserSave: true,
        random: random);
    expect(results.single.content, 'R3_REPLY_A');
    expect(random.calls, firstCalls, reason: '恢复轮没有会话或角色重掷');
    expect(requests.last['messages'].toString(), contains('R3_PROBABILITY_SENTINEL'));
  });

  for (final window in const [
    (TurnRecoveryFaultPoint.snapshotPersisted, 'W1'),
    (TurnRecoveryFaultPoint.scanBeforePrepare, 'W2'),
    (TurnRecoveryFaultPoint.preparedBeforeCharacterHttp, 'W3'),
  ]) {
    test('${window.$2} fault injection and restart recovery at ${window.$1.name}',
        () async {
      final novelId = await novel(window.$2);
      final bookId = await book(novelId, 'R3_${window.$2}_SENTINEL',
          constant: false, sticky: 2);
      final member = await card('M', novelId);
      final sid = await session(novelId, [member], worldbookIds: [bookId]);
      final random = _CountingRandom();
      final injected = <TurnRecoveryFaultPoint>[];
      var stop = true;
      await generate(sid, [member],
          operationId: 'r3-${window.$2}', random: random,
          faultHook: (point, working, live, buffer) async {
        if (!stop || point != window.$1) return;
        injected.add(point);
        expect((await live.select(live.generationWorldbookSnapshots).get()),
            hasLength(1));
        expect(await live.select(live.messages).get(), isEmpty,
            reason: 'coordinator 用户行仍未提交');
        expect(buffer!.mutations, hasLength(1));
        final workSession =
            await (working.select(working.conversations)).getSingle();
        final state = jsonDecode(workSession.worldbookState ?? '{}') as Map;
        if (point == TurnRecoveryFaultPoint.snapshotPersisted) {
          expect(state, isEmpty);
          expect(workSession.rotationIndex, 0);
        } else {
          expect(state['msg_count'], 1);
          expect((state['sticky'] as Map).values, contains(3));
          if (point == TurnRecoveryFaultPoint.scanBeforePrepare) {
            expect(workSession.rotationIndex, 0,
                reason: 'scanner 已计算，prepare 尚未提交 rotation');
          } else {
            expect(workSession.rotationIndex, 1);
          }
        }
        expect(requests, isEmpty);
        throw StateError('R3 injected ${window.$2}');
      });
      expect(injected.single, window.$1);
      stop = false;
      failDirector = false;
      final before = await snapshot('r3-${window.$2}');
      expect(await db.select(db.messages).get(), isEmpty);
      final liveBefore = jsonDecode((await conv(sid)).worldbookState ?? '{}');
      expect(liveBefore, isEmpty);
      expect((await journal('turn_runs')).single.read<String>('phase'), 'failed');
      final firstCalls = random.calls;
      await reopen();
      final results = await generate(sid, [member],
          operationId: 'r3-${window.$2}', retry: true, skipUserSave: true,
          random: random);
      expect(results.single.content, 'R3_REPLY_A');
      final after = await snapshot('r3-${window.$2}');
      expect(after.toJson(), before.toJson());
      // W2-1b-R3-Fix2 §5：首轮值必须精确等于 1——唯一 probability<100 条目
      // 挂在会话，经 finalizeTurnScan→scanSession 掷 1 次；角色预扫
      // characterEntries 无非会话书、不掷骰。若只保留下面的变量比变量，
      // 夹具退化为 constant:true 时会以 0==0 假通过。
      expect(firstCalls, 1);
      expect(random.calls, firstCalls);
      final state = jsonDecode((await conv(sid)).worldbookState ?? '{}') as Map;
      expect(state['msg_count'], 1);
      expect((state['sticky'] as Map).values, contains(3),
          reason: '恢复轮 SET 冻结终值，不把 sticky 再递减一次');
      expect(state['cooldown'], isEmpty);
      expect(requests, hasLength(1),
          reason: '三个注入点都在首个 HTTP 前，恢复只发一次角色请求');
      expect(jsonEncode(requests.last['messages']),
          contains('R3_${window.$2}_SENTINEL'));
      expect((await journal('turn_runs')).map((row) => row.read<String>('phase')),
          ['failed', 'committed']);
      expect(await db.select(db.messages).get(), hasLength(1),
          reason: '显式 skipUserSave 恢复只提交 assistant，不回填未提交用户行');
    });
  }

  test('coordinator failed user anchor is durable; recover finds it, user-anchor '
      'adoption cannot depend on an uncommitted row', () async {
    final novelId = await novel('anchor');
    final bookId = await book(novelId, 'R3_ANCHOR_SENTINEL');
    final member = await card('M', novelId);
    final sid = await session(novelId, [member], worldbookIds: [bookId]);
    await writeConfigOverrides(db, sid, {
      'director': {'enabled': true},
      'director_agent_enabled': true,
    });
    await generate(sid, [member], operationId: 'r3-anchor',
        faultHook: (point, working, live, buffer) async {
      if (point == TurnRecoveryFaultPoint.snapshotPersisted &&
          (await snapshot('r3-anchor')).operationId == 'r3-anchor' &&
          requests.any((body) => jsonEncode(body['messages'])
              .contains('你是故事导演（独立规划轮）'))) {
        return;
      }
      if (point != TurnRecoveryFaultPoint.snapshotPersisted) return;
      final row = await snapshot('r3-anchor');
      expect(row.anchorType, 'user_message');
      expect(row.anchorMessageId, isNotNull);
      expect(await live.select(live.messages).get(), isEmpty);
      final adoption = await TurnWorldbookSnapshot.adoptByUserMessage(
        live,
        sessionId: sid,
        storyLineId: 'main',
        userMessageId: row.anchorMessageId!,
        expectedNovelId: novelId,
        expectedBindings: activeBindings(await conv(sid)),
      );
      expect(adoption.hadCandidates, isTrue);
      expect(adoption.snapshot!.operationId, 'r3-anchor');
      throw StateError('R3 coordinator anchor stop');
    });
    final before = await snapshot('r3-anchor');
    await reopen();
    final adoption = await TurnWorldbookSnapshot.adoptByUserMessage(db,
        sessionId: sid,
        storyLineId: 'main',
        userMessageId: before.anchorMessageId!,
        expectedNovelId: novelId,
        expectedBindings: activeBindings(await conv(sid)));
    expect(adoption.snapshot!.id, before.id);
    expect(requests, isEmpty);
    final results = await generate(sid, [member],
        operationId: 'r3-anchor', retry: true, skipUserSave: true);
    expect(results.single.content, 'R3_REPLY_A');
    final messages = await db.select(db.messages).get();
      expect(messages.map((row) => row.id), isNot(contains(before.anchorMessageId)),
        reason: '恢复按 skipUserSave 创建新的用户行；未提交的旧锚不回填');
    expect(messages.map((row) => row.content), contains('R3_REPLY_A'));
    expect(messages.any((row) => row.role == 'user'), isFalse,
        reason: '显式 operation_id 的恢复不再写用户行，沿用原批次');
    expect((await snapshot('r3-anchor')).toJson(), before.toJson());
    expect(await db.select(db.generationWorldbookSnapshots).get(), hasLength(1));
  });

  test('legacy user-anchor adoption remains scoped to a real persisted user row',
      () async {
    final novelId = await novel('legacy-anchor');
    final member = await card('M', novelId);
    final sid = await session(novelId, [member]);
    await generate(sid, [member], operationId: 'r3-legacy-anchor',
        coordinator: false,
        faultHook: (point, live, _, __) async {
      if (point == TurnRecoveryFaultPoint.snapshotPersisted &&
          (await db.select(db.generationWorldbookSnapshots).get()).length == 1 &&
          (await db.select(db.messages).get()).length == 1) {
        throw StateError('R3 legacy stop');
      }
    });
    final before = await snapshot('r3-legacy-anchor');
    expect((await db.select(db.messages).get()).map((row) => row.role),
        ['user', 'assistant']);
    final adoption = await TurnWorldbookSnapshot.adoptByUserMessage(db,
        sessionId: sid,
        storyLineId: 'main',
        userMessageId: before.anchorMessageId!,
        expectedNovelId: novelId,
        expectedBindings: activeBindings(await conv(sid)));
    expect(adoption.snapshot!.id, before.id);
  });

  test('cross-session recover is rejected without user-anchor fallback or HTTP',
      () async {
    final novelId = await novel('cross-session');
    final member = await card('M', novelId);
    final sid = await session(novelId, [member]);
    await generate(sid, [member], operationId: 'r3-cross', coordinator: false,
        faultHook: (point, _, __, ___) async {
      if (point == TurnRecoveryFaultPoint.snapshotPersisted) {
        throw StateError('R3 cross-session stop');
      }
    });
    final other = await session(novelId, [member]);
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'cross-user', sessionId: other, role: 'user',
        content: const Value('TRIGGER')));
    final before = await snapshot('r3-cross');
    final requestCount = requests.length;
    await expectLater(generate(other, [member],
        operationId: 'r3-cross', retry: true, skipUserSave: true),
        throwsA(isA<WorldbookSnapshotException>()));
    expect(requests, hasLength(requestCount));
    expect((await snapshot('r3-cross')).toJson(), before.toJson());
    expect(await db.select(db.generationWorldbookSnapshots).get(), hasLength(1));
  });

  test('group A success and B HTTP failure are committed; no partial-reply '
      'recovery window is covered (W4 remains uncovered)', () async {
    final novelId = await novel('W4');
    final memberA = await card('A', novelId);
    final memberB = await card('B', novelId);
    final sid = await session(novelId, [memberA, memberB],
        mode: 'group', strategy: 'all');
    final events = _Events();
    failRoleNumber = 2;
    reviewerEnabled = true;
    await generate(sid, [memberA, memberB], operationId: 'r3-w4', events: events);
    expect(requestKinds.map((kind) => kind['kind']), ['role', 'reviewer', 'role', 'reviewer']);
    expect(events.starts, [memberA, memberB]);
    expect(events.ends.map((end) => end['id']), [memberA, memberB],
        reason: 'B 的 HTTP 503 转为角色失败结果，整轮仍提交');
    final reviewer = requests.singleWhere((body) =>
        jsonEncode(body['messages']).contains('你是内容审查员') &&
        jsonEncode(body['messages']).contains('R3_REPLY_A'));
    expect(jsonEncode(reviewer['messages']), contains('R3_REPLY_A'),
        reason: 'A 的响应已解析、写入工作副本并由 reviewer 读取');
    expect(requests, hasLength(4));
    final before = await snapshot('r3-w4');
    expect((await journal('turn_runs')).single.read<String>('phase'), 'committed');
    expect((await journal('turn_attempts')).single.read<String>('phase'), 'committed');
    final committedMessages = await db.select(db.messages).get();
    expect(committedMessages.map((row) => row.content),
        containsAll(['TRIGGER', 'R3_REPLY_A']));
    expect(committedMessages.where((row) => row.role == 'assistant'), hasLength(2));
    for (final table in const ['turn_runs', 'turn_attempts']) {
      for (final row in await journal(table)) {
        expect(jsonEncode(row.data), isNot(contains('R3_REPLY_A')),
            reason: '$table 不另存 A 的响应');
      }
    }
    final provisional = (await journal('turn_events')).where((row) =>
        row.read<String>('kind') == 'provisionalToken' &&
        row.read<String>('payload_json').contains('R3_REPLY_A'));
    expect(provisional, isNotEmpty,
        reason: 'turn_events 有 provisional token；这是 W4 未覆盖的持久化载体');
    await reopen();
    reviewerEnabled = false;
    await generate(sid, [memberA, memberB],
        operationId: 'r3-w4', retry: true, skipUserSave: true);
    expect(requestKinds.where((kind) => kind['kind'] == 'role'), hasLength(4),
        reason: '重开恢复实测 A、B 各重新请求一次');
    expect((await snapshot('r3-w4')).toJson(), before.toJson());
    expect(await db.select(db.messages).get(), hasLength(3));
  });

  test('new-operation freeze rejects producer worldbookIds changes; recovered '
      'capture permits live mount changes and uses original snapshot', () async {
    final novelId = await novel('freeze');
    final bookA = await book(novelId, 'R3_FREEZE_A');
    final bookB = await book(novelId, 'R3_FREEZE_B');
    final member = await card('M', novelId);
    final sid = await session(novelId, [member], worldbookIds: [bookA]);
    final cards = {member: await boundCard(db, sid, member)};
    final copy = await TurnWorkingCopy.capture(db,
        sessionId: sid, storyLineId: 'main', cards: cards);
    try {
      await (copy.db.update(copy.db.conversations)
            ..where((t) => t.id.equals(sid)))
          .write(ConversationsCompanion(worldbookIds: Value(jsonEncode([bookB]))));
      await expectLater(copy.freeze(),
          throwsA(isA<TurnWorkingCopyScopeException>()));
    } finally {
      await copy.close();
    }
    await generate(sid, [member], operationId: 'r3-freeze',
        faultHook: (point, _, __, ___) async {
      if (point == TurnRecoveryFaultPoint.snapshotPersisted) {
        throw StateError('R3 freeze stop');
      }
    });
    final before = await snapshot('r3-freeze');
    await api.updateSessionWorldbookIds(sid, [bookB]);
    final recovered = await TurnWorkingCopy.capture(db,
        sessionId: sid, storyLineId: 'main', cards: cards,
        recoveredSnapshot: TurnWorldbookSnapshot.validateRow(before));
    try {
      final sessionRow = await recovered.db.select(recovered.db.conversations)
          .getSingle();
      expect(jsonDecode(sessionRow.worldbookIds), [bookA]);
      await recovered.freeze();
    } finally {
      await recovered.close();
    }
  });
}
