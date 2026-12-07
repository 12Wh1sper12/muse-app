// W2-1b-R2 §2：崩溃窗口补测与四窗口断言补强。
//
// 随机源注入：经 handleUser 的 worldbookRandom 参数注入可计数 Random，
// 断言恢复轮不重新掷概率（调用次数不增）。
//
// 故障注入与重启恢复断言：
//  * 快照行的 id/digest/payload 崩溃前后完全相同（逐个比对）；
//  * msg_count / sticky / cooldown 净变化只发生一次（数据库实际值）；
//  * 概率条目不重新掷骰（W1 夹具 constant=false + probability=50，注入随机源
//    首轮真实掷骰、恢复轮 0 次重掷；W23 夹具同）；
//  * HTTP 请求体含原 sentinel。
// W2 与 W3 的独立覆盖在 worldbook_snapshot_r3_test.dart（TurnRecoveryFaultHook
// 独立注入点）；本文件 W2+W3 合并条目实际故障点在 W3 位置（prepare 后首个角色
// HTTP 前），本文件保留 W1（真实故障注入）、W2+W3 合并条目与 W4（提交边界声明，
// 未覆盖）。
//
// W1 真窗口（W2-1b-R3-Fix1 §1 重写）：不再手工 TurnWorldbookSnapshot.create
// 造快照，改走 handleUser 真实 coordinator 流程，在 snapshotPersisted 注入点
// 抛错（快照已落库；prepare/scanner 推进/首次模型 HTTP 均未发生），再关库重开、
// 挂反例书、coordinator 按同一 operation_id 恢复。constant 必须 false——
// constant 条目在掷骰判断之前直通命中，constant=true 会让概率分支不可达、
// 「不重掷」断言空转。
//
// W4（群聊部分角色响应失败；W2-1b-R3-Fix2 §6.3 措辞修正）：本文件不宣称
// 已构造或证伪「A 成功 / B 失败、整轮 attempt 被丢弃」的恢复窗口。按 Fix1
// 报告 §6 三句事实：当前测试没有证明该窗口存在；HTTP 503 的实际处理是角色
// 级失败结果、整轮仍 committed；turn_events 存在 provisional token 的持久化
// 记录。本文件 W4 用例 failRoles=1 使首个角色（A）HTTP 失败，并非「A 成功 /
// B 失败」。W4 标注未覆盖，不改原子事务语义（待 Lydia 决定）。
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/worldbook.dart';
import 'support/session_isolation_fixture.dart';

/// 可计数随机源：记录 nextInt 调用次数与每次调用的 max 实参
/// （probability 掷骰恒为 nextInt(100)，用于区分概率掷骰与其它随机调用）。
class CountingRandom implements Random {
  int nextIntCount = 0;
  final List<int> nextIntArgs = <int>[];
  @override
  int nextInt(int max) {
    nextIntCount++;
    nextIntArgs.add(max);
    return 0; // 恒命中（< probability）
  }

  @override
  bool nextBool() => true;

  @override
  double nextDouble() => 0.0;
}

class _SnapshotRowView {
  final String id;
  final String digest;
  final String payloadJson;
  final String sourceManifest;
  const _SnapshotRowView(
      this.id, this.digest, this.payloadJson, this.sourceManifest);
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
  var failRoles = 0;

  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-w2-1b-r2cw');
    dbPath = '${dir.path}/muse.db';
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    requests = [];
    failRoles = 0;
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
      final text = director
          ? '<director_update>\nplan: P\nbrief: B\n</director_update>'
          : 'ROLE_REPLY_R2';
      response.write('data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': text}
              }
            ]
          })}\n\n');
      response.write(
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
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

  Future<String> card(String name, String? novelId) => api.createCard({
        'name': name,
        'description': 'PERSONA_$name',
        'default_model_id': 'r1snap:actor',
      }, novelId: novelId).then((value) => value['id'] as String);

  Future<Conversation> conv(String sid) =>
      (db.select(db.conversations)..where((t) => t.id.equals(sid))).getSingle();

  Future<List<GenerationWorldbookSnapshot>> snapshots() =>
      db.select(db.generationWorldbookSnapshots).get();

  Future<_SnapshotRowView> snapshotView(String op) async {
    final row = (await snapshots()).singleWhere((r) => r.operationId == op);
    return _SnapshotRowView(
        row.id, row.digest, row.payloadJson, row.sourceManifest);
  }

  Future<List<SpeakerResult>> generate(
    String sid,
    List<String> members, {
    String content = 'TRIGGER',
    String? operationId,
    bool directorRetry = false,
    bool skipUserSave = false,
    bool coordinator = false,
    Random? worldbookRandom,
    TurnRecoveryFaultHook? recoveryFaultHook,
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
      turnCoordinator: coordinator
          ? TurnCoordinator(repository: TurnRepository(db), ownerId: 'r2')
          : null,
      worldbookRandom: worldbookRandom,
      recoveryFaultHook: recoveryFaultHook,
    );
  }

  test(
      'W1 real window: snapshotPersisted fault in real coordinator flow, '
      'restart recovery reuses identical snapshot, no re-roll, counters '
      'advance once', () async {
    final novelId = await novel('W1');
    // W2-1b-R3-Fix1 §1：不再手工 TurnWorldbookSnapshot.create 造快照，改走
    // handleUser 真实流程，在 snapshotPersisted 注入点抛错。constant 必须
    // false——constant 条目在掷骰判断之前直通命中（worldbook.dart 的
    // constant 分支位于 probability 分支之前），constant=true 会让概率分支
    // 不可达、注入随机源首轮 0 次调用，「不重掷」断言空转。probability=50
    // 让条目真正进入概率掷骰；CountingRandom(0)+1<=50 恒命中，保证首轮快照
    // matched 含 sentinel、恢复轮能证明「没重掷且命中回来了」。
    // 两本概率书、两处挂载（首轮概率掷骰精确 2 次的来源，经 A/B 实测确认）：
    //  * 源书挂卡片 worldbook_ids → 经 characterEntries 进角色预掷（掷 1 次）；
    //  * 第二本挂会话 worldbookIds → 经 sessionEntries 进会话扫描（掷 1 次）。
    // 必须是两本不同的书——会话/卡片挂同一本时，角色预扫的 characterEntries
    // 会用 set 差集掉会话侧已挂的书（worldbook_scope.dart:179），角色预掷退化为
    // 0 次（实测首轮从 2 掉到 1）。两本书 content 都是 TRIGGER sentinel、keys
    // 都含 TRIGGER，故会话与角色两路扫描都命中。除这两本外没有别的 probability
    // 条目，符合「只有一个（处）会走概率掷骰」。
    final bookId = await book('R2_W1_SENTINEL',
        novelId: novelId, extra: {'constant': false, 'probability': 50});
    final sessionBookId = await book('R2_W1_SESSION_SENTINEL',
        novelId: novelId, extra: {'constant': false, 'probability': 50});
    // 快照之后新增的世界书反例：恢复请求体不得包含它。constant 默认 true
    // → 直通命中（不经概率掷骰），不增加首轮掷骰次数。
    final lateBookId = await book('R2_W1_LATE_ANTI_SENTINEL', novelId: novelId);
    final member = await card('M', novelId);
    // 先 updateCard 挂卡片、再 createSession：createSession 用 currentBindings
    // 把卡片 currentRevisionId 冻结进 memberRevisions，boundCard 读的是该修订版；
    // 会话创建后再改卡片挂载不会反映到 boundCard（实测确认）。
    await api.updateCard(member, {
      'worldbook_ids': [bookId]
    });
    final sid = (await api.createSession(
            mode: 'single',
            memberIds: [member],
            novelId: novelId,
            speakerStrategy: 'manual',
            worldbookIds: [sessionBookId]))
        .id;
    final random = CountingRandom();
    final injected = <TurnRecoveryFaultPoint>[];
    final seenNoHttp = <bool>[];

    // 首轮：handleUser 真实 coordinator 流程；finalizeTurnScan 先扫描
    // （会话一次 + 每个计划发言人一次角色预掷，均经 worldbookRandom），
    // 快照落库后在 snapshotPersisted 注入点抛错。注意 coordinator 会把
    // producer 异常记 failed 后以空 results 正常返回（turn_coordinator.dart
    // 的 catch → TurnCoordinatorResult.results），不向上抛——故不期待
    // throwsA，改用注入标记 + 首个 HTTP 缺失来证明故障注入已发生、
    // prepare / 首次 HTTP 均未执行。
    final firstResults = await generate(sid, [member],
        operationId: 'r2-w1', coordinator: true, worldbookRandom: random,
        recoveryFaultHook: (point, working, _, __) async {
      if (point != TurnRecoveryFaultPoint.snapshotPersisted) return;
      injected.add(point);
      seenNoHttp.add(requests.isEmpty);
      throw StateError('R2W1 injected stop after snapshot persisted');
    });
    expect(injected, [TurnRecoveryFaultPoint.snapshotPersisted]);
    expect(seenNoHttp, [true], reason: '注入时首个角色 HTTP 尚未发生');
    expect(firstResults, isEmpty, reason: 'coordinator 丢弃失败 attempt，无结果');

    final before = await snapshotView('r2-w1');
    // 首轮精确掷骰 2 次，来源分解（A/B 实测确定）：args=[100,100]，两次都是
    // 概率掷骰 nextInt(100)（worldbook.dart:334 对 probability<100 的条目调用）。
    //  1) 会话扫描（finalizeTurnScan → scanSession，generation_handler.dart:642）
    //     —— 挂载在会话 worldbookIds 的第二本概率书，命中 TRIGGER 内容掷一次；
    //  2) 角色预掷（finalizeTurnScan → scanWorldbookExplain，:683-688）
    //     —— 挂载在卡片 worldbook_ids 的源书，经 characterEntries（set 差集后
    //     仍含该书，因会话挂的是另一本）进角色预掷再掷一次。
    // 注：工作副本 worldbookState 在注入点仍是 {} —— finalizeTurnScan 的
    // 会话 state 推进只写在内存变量，持久写由 prepare/逐角色写回点承担，
    // 故注入点读到的是初始空状态，msg_count=1 只存在于快照 sessionStateAfter。
    expect(random.nextIntCount, 2,
        reason: '首轮一次会话扫描 + 一次角色预掷，均经 probability<100 掷骰');
    expect(random.nextIntArgs, [100, 100],
        reason: '两次都是概率掷骰 nextInt(100)，不是其它随机调用');
    final firstTurnCount = random.nextIntCount;

    // 重启：关库、重开。快照已冻结源书内容；此刻挂 late 反例书并改挂载，
    // 恢复请求体仍不得包含它（恢复轮不重新解析实时世界书）。
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    // 保留会话原有的概率书，再追加 late book。updateSessionWorldbookIds 是
    // 覆盖式挂载，不是追加；只传 lateBookId 会意外移除原会话书。
    await api.updateSessionWorldbookIds(sid, [sessionBookId, lateBookId]);
    // 此调用只新增卡片修订；boundCard 仍读会话创建时冻结的 memberRevisions。
    // 因而新修订不是本次正向控制的有效输入，只为保留原场景改卡后的状态。
    await api.updateCard(member, {'worldbook_ids': [lateBookId]});

    // 正向控制：不是最新卡片修订，而是恢复请求也使用的同一个 boundCard。
    final liveBoundCard = await boundCard(db, sid, member);
    expect(liveBoundCard['worldbook_ids'], [bookId]);
    final liveScope = await GenerationWorldbookScope.resolve(db, sid);
    expect(liveScope.cards[member], liveBoundCard);
    expect(liveScope.sessionWorldbookIds, containsAll([sessionBookId, lateBookId]));
    // 使用隔离计数终值（首轮 msg_count=1、无 chars），不污染恢复会话状态。
    // late book 是 constant=true，真正走到并包含在 matched 结果中。
    final controlState = ((jsonDecode(before.payloadJson)
        as Map)['session_scan'] as Map)['state_after'] as Map;
    final liveScan = scanWorldbookExplain(
      liveScope.sessionEntries(),
      'TRIGGER',
      state: Map<String, dynamic>.from(controlState),
      maxContextTokens: 8192,
      chatMessages: const [
        {'role': 'user', 'content': 'TRIGGER'}
      ],
      random: CountingRandom(),
    );
    expect(
      liveScan.matched.map((entry) => entry['content']),
      contains('R2_W1_LATE_ANTI_SENTINEL'),
      reason: '相同 boundCard、会话与玩家文本的真实 live scope 扫描确实会产出反例',
    );

    // coordinator 按同一 operation_id 恢复。
    failRoles = 0;
    final results = await generate(sid, [member],
        operationId: 'r2-w1',
        directorRetry: true,
        skipUserSave: true,
        coordinator: true,
        worldbookRandom: random);
    expect(results.single.content, 'ROLE_REPLY_R2');

    // 快照行崩溃前后完全相同（id/digest/payload/manifest）：证明原命中结果随快照回来。
    final after = await snapshotView('r2-w1');
    expect(after.id, before.id);
    expect(after.digest, before.digest);
    expect(after.payloadJson, before.payloadJson);
    expect(after.sourceManifest, before.sourceManifest);
    // 未新建快照。
    expect(await snapshots(), hasLength(1));

    // 请求体忠实反映首轮快照命中：含两本首轮概率书的 sentinel（源书 +
    // 会话侧书），且不含快照之后新增/改挂的世界书反例。
    final roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('R2_W1_SENTINEL'));
    expect(roleBody, contains('R2_W1_SESSION_SENTINEL'));
    expect(roleBody, isNot(contains('R2_W1_LATE_ANTI_SENTINEL')));

    // scanner 计数：恢复轮以冻结终值幂等 SET——首轮失败被丢弃（真实库基线空），
    // 恢复轮提交一次，净推进 0 → 1。
    final state = jsonDecode((await conv(sid)).worldbookState ?? '{}')
        as Map<String, dynamic>;
    expect(state['msg_count'], 1);

    // 不重掷：恢复轮消费首轮冻结命中，随机源累计调用次数与首轮完全相等。
    // 首轮值是上方写死的精确 2，不是「拿首轮的值比恢复后的值」。
    expect(random.nextIntCount, firstTurnCount);
    expect(random.nextIntCount, 2,
        reason: '恢复轮 0 次重掷；累计仍为首轮精确值 2（1 会话 + 1 角色预掷）');
    expect(random.nextIntArgs, [100, 100],
        reason: '恢复轮没有新增任何 nextInt 调用，参数序列与首轮一致');
  });

  test(
      'W2+W3 merged fault at post-prepare role HTTP failure: snapshot row '
      'identical, counters advance once, no re-roll, sentinel in body '
      '(W2/W3 split coverage lives in worldbook_snapshot_r3_test.dart)',
      () async {
    final novelId = await novel('W23');
    // W2-1b-R3 §2.7：本测试的故障点实际是 prepare 完成后的首次角色 HTTP
    //（即 W3 位置）。constant=false + probability=50 让注入随机源首轮真实
    // 掷骰且 CountingRandom(0)+1<=50 必命中，恢复轮调用次数不增才是真断言。
    final bookId = await book('R2_W23_SENTINEL',
        novelId: novelId, extra: {'sticky': 2, 'constant': false, 'probability': 50});
    final member = await card('M', novelId);
    final sid = (await api.createSession(
            mode: 'single',
            memberIds: [member],
            novelId: novelId,
            speakerStrategy: 'manual',
            worldbookIds: [bookId]))
        .id;
    final random = CountingRandom();

    // 首轮：scanner 推进 + prepare 完成，角色 HTTP 失败（崩溃窗口）。
    // coordinator 下 attempt 失败被丢弃——真实库 worldbookState 仍为空
    //（这是首轮未提交的基线）。
    failRoles = 1;
    await generate(sid, [member],
        operationId: 'r2-w23', coordinator: true, worldbookRandom: random);
    final before = await snapshotView('r2-w23');
    final stateAfterFirst = jsonDecode((await conv(sid)).worldbookState ?? '{}')
        as Map<String, dynamic>;
    final randomCallsAfterFirst = random.nextIntCount;

    // 重启 + 恢复。
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    failRoles = 0;
    final results = await generate(sid, [member],
        operationId: 'r2-w23',
        directorRetry: true,
        skipUserSave: true,
        coordinator: true,
        worldbookRandom: random);
    expect(results.single.content, 'ROLE_REPLY_R2');

    // 快照行不变。
    final after = await snapshotView('r2-w23');
    expect(after.id, before.id);
    expect(after.digest, before.digest);
    expect(after.payloadJson, before.payloadJson);
    expect(after.sourceManifest, before.sourceManifest);
    expect(await snapshots(), hasLength(1));

    // 计数净推进一次：首轮失败被丢弃（基线空），恢复轮把冻结终值提交一次
    // ——相对基线 msg_count 恰好 +1，不重复推进。
    final stateAfterRecovery =
        jsonDecode((await conv(sid)).worldbookState ?? '{}')
            as Map<String, dynamic>;
    final baseMsgCount = (stateAfterFirst['msg_count'] as int?) ?? 0;
    expect(stateAfterRecovery['msg_count'], baseMsgCount + 1);

    // 不重掷：恢复轮消费首轮冻结的扫描结果，随机源调用次数不增。
    // W2-1b-R3-Fix2 §5：首轮值必须精确等于 1——唯一 probability<100 条目
    // 挂在会话，经 finalizeTurnScan→scanSession 掷 1 次；本用例卡片未挂书，
    // 角色预掷 characterEntries 为空、不掷骰。若只保留下面的变量比变量，
    // 夹具退化为 constant:true 时会以 0==0 假通过。
    expect(randomCallsAfterFirst, 1);
    expect(random.nextIntCount, randomCallsAfterFirst);

    // 请求体含原 sentinel。
    final roleBody = jsonEncode(requests.last['messages']);
    expect(roleBody, contains('R2_W23_SENTINEL'));
  });

  test(
      'W4 group partial replies: A-success/B-fail recovery window NOT '
      'COVERED; no such scenario constructed',
      () async {
    // W2-1b-R3-Fix2 §6.3：本用例 failRoles=1 使首个角色（A）HTTP 失败，
    // 并未构造「A 成功 / B 失败」，不证明部分回复恢复窗口存在。只观察
    // 快照保留与提交边界，不改原子事务语义。
    final novelId = await novel('W4');
    final bookId = await book('R2_W4_SENTINEL',
        novelId: novelId, extra: {'sticky': 2, 'constant': false});
    final ga = await card('GA', novelId);
    final gb = await card('GB', novelId);
    final sid = (await api.createSession(
            mode: 'group',
            memberIds: [ga, gb],
            novelId: novelId,
            speakerStrategy: 'all',
            worldbookIds: [bookId]))
        .id;

    // all 策略：failRoles=1 让首个角色（A）的 HTTP 503 失败——不是「A 成功 /
    // B 失败」。按 Fix1 §6 三句事实记录观察口径，不宣称 A 回复的落库/丢弃。
    failRoles = 1;
    await generate(sid, [ga, gb], operationId: 'r2-w4', coordinator: true);

    // 此处只断言：快照仍一份、未覆盖标记成立。不断言「A 回复已落库后被
    // 丢弃」——本用例首个角色即失败，没有 A 成功回复可观察。
    final snaps = await snapshots();
    expect(snaps, hasLength(1));
    expect(snaps.single.operationId, 'r2-w4');

    // 如实记录：本用例未构造「A 成功 / B 失败」，也未证明该持久化恢复窗口
    // 存在；按 Fix1 §6 三句事实记为未覆盖。不改原子事务语义，待 Lydia 决定。
  });
}
