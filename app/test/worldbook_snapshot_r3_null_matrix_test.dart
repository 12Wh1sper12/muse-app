// W2-1b-R3 §2.5：快照空值语义矩阵（三字段 × 五状态 × 三层）。
//
// 三字段：session_worldbook_ids（会话挂载）、character_worldbook_ids 里的
// 成员条目（卡 worldbook_ids）、character_embedded_entries 里的成员条目
// （卡 character_book）。
// 五状态：字段缺失 / 显式 null / 空列表 [] / 空对象或空 entries / 有实际内容。
// 三层：① payloadJson 原始保存状态；② getter 返回值与字段存在性；
// ③ 恢复后最终 effectiveSession + 合并卡 JSON + HTTP 请求体。
//
// 关键背景（本文件以测试固定下来，防止回归）：
//  * writer（resolve + create）把卡级「字段缺失 / 显式 null / 空对象」全部
//    规范化为空集合（resolve 的 _idList/_characterBookEntries 与 create 的
//    scope 序列化）——writer 产物里这三个字段永远以 List 形状出现；
//  * 「字段缺失」与「显式 null」在原始 payloadJson 里仍可区分（缺键 vs
//    "key": null），两者都不会被静默折叠成 null 语义保留实时值：getter 对
//    两者都拒绝（抛 WorldbookSnapshotException），不下游回退；
//  * 空列表 [] / 空 entries 是显式「无世界书」冻结值，恢复轮恢复空挂载，
//    绝不带恢复前新增的实时世界书进请求（四条反向变化测试）。
//
// 本文件的恢复链路测试都走真实 handleUser（coordinator）+ 关库重开 +
// 同 operation_id 恢复（directorRetry），不是直接调 getter 的合成断言。
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/worldbook_snapshot.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_working_copy.dart';
import 'support/session_isolation_fixture.dart';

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

  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-w2-1b-r3null');
    dbPath = '${dir.path}/muse.db';
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    requests = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body =
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
      requests.add(body);
      final response = request.response;
      response.headers.contentType = ContentType('text', 'event-stream');
      const text = 'R3NULL_REPLY';
      response.write('data: ${jsonEncode({
            'choices': [
              {'delta': {'content': text}}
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
  Future<String> card(String name, String? novelId) =>
      api.createCard({
        'name': name,
        'description': 'PERSONA_$name',
        'default_model_id': 'r1snap:actor',
      }, novelId: novelId).then((value) => value['id'] as String);
  Future<String> book(String novelId, String content) =>
      api.saveWorldbook(name: 'book', novelId: novelId, entries: [
        {
          'uid': 1,
          'keys': ['TRIGGER'],
          'constant': true,
          'content': content,
        }
      ]);
  Future<Conversation> conv(String sid) =>
      (db.select(db.conversations)..where((t) => t.id.equals(sid))).getSingle();
  Future<GenerationWorldbookSnapshot> snapshotRow(String op) => (db.select(
          db.generationWorldbookSnapshots)
        ..where((t) => t.operationId.equals(op)))
      .getSingle();  Future<List<SpeakerResult>> generate(
    String sid,
    List<String> member, {
    String? operationId,
    bool retry = false,
    bool coordinator = true,
  }) async {
    final members = <String, Map<String, dynamic>>{
      for (final id in member) id: await boundCard(db, sid, id),
    };
    return handleUser(db,
        sessionId: sid,
        content: 'TRIGGER',
        cards: members,
        defaultProvider: 'r1snap:actor',
        directorOperationId: operationId,
        directorRetry: retry,
        skipUserSave: retry,
        turnCoordinator: coordinator
            ? TurnCoordinator(repository: TurnRepository(db), ownerId: 'r3n')
            : null);
  }

  Future<void> reopen() async {
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
  }

  test(
      'writer normalization: card-level missing/null/empty fields all persist '
      'as explicit empty collections in payloadJson (layer 1)', () async {
    final novelId = await novel('nullmat-writer');
    final member = await card('M', novelId);
    // 卡不带 worldbook_ids / character_book（字段缺失）。
    final sid = (await api.createSession(
            mode: 'single',
            memberIds: [member],
            novelId: novelId,
            speakerStrategy: 'manual'))
        .id;
    // 会话不挂载世界书（createSession 未传 worldbookIds）。
    await generate(sid, [member], operationId: 'nullmat-writer');
    final row = await snapshotRow('nullmat-writer');
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    final scope = payload['scope'] as Map<String, dynamic>;
    // ① 会话挂载：显式 []（不是缺失、不是 null）。
    expect(scope.containsKey('session_worldbook_ids'), isTrue);
    expect(scope['session_worldbook_ids'], []);
    // ② 卡 worldbook_ids：成员键存在且值为 []。
    final cardIds = scope['character_worldbook_ids'] as Map<String, dynamic>;
    expect(cardIds.containsKey(member), isTrue);
    expect(cardIds[member], []);
    // ③ 卡 character_book：成员键存在且 entries 为空列表。
    final cardBooks =
        scope['character_embedded_entries'] as Map<String, dynamic>;
    expect(cardBooks.containsKey(member), isTrue);
    final entries = cardBooks[member] as List;
    expect(entries, isEmpty);
  });

  test(
      'writer with explicit null card fields: resolve normalizes to empty '
      'collections, payloadJson still explicit (layer 1)', () async {
    final novelId = await novel('nullmat-explicit');
    final member = await card('M', novelId);
    // 显式 null：写入卡 JSON 的字段值为 JSON null。
    await api.updateCard(member, {
      'worldbook_ids': null,
      'character_book': null,
    });
    final sid = (await api.createSession(
            mode: 'single',
            memberIds: [member],
            novelId: novelId,
            speakerStrategy: 'manual'))
        .id;
    await generate(sid, [member], operationId: 'nullmat-explicit');
    final row = await snapshotRow('nullmat-explicit');
    final scope =
        (jsonDecode(row.payloadJson) as Map<String, dynamic>)['scope']
            as Map<String, dynamic>;
    // 与字段缺失完全相同的规范化结果（writer 语义：缺失≡null≡空集合）。
    expect(scope['session_worldbook_ids'], []);
    expect((scope['character_worldbook_ids'] as Map)[member], []);
    expect(
        ((scope['character_embedded_entries'] as Map)[member] as List), isEmpty);
  });

  test(
      'getter matrix: five states x three fields (layer 2) — missing/null/bad '
      'shape reject; empty list and empty entries round-trip; has-content '
      'round-trips; payload distinguishes missing vs null', () async {
    // 逐一构造真实 DB 行（生产解析路径 validateRow），核对 getter 语义。
    // sessionIds/cardIds/cardBook 用 sentinel 区分「键缺失」与「显式 null」。
    const member = 'm1';

    // ── 字段缺失（原始 payloadJson 里键不存在）──
    {
      final snap = await snapshotWith(
          db, _payload(_missing, _missing, _missing));
      // scope 存在但三个字段键缺失：getter 拒绝，不解释为保留实时值。
      expect(() => snap.sessionWorldbookIds,
          throwsA(isA<WorldbookSnapshotException>()));
      expect(() => snap.cardWorldbookIds(member),
          throwsA(isA<WorldbookSnapshotException>()));
      expect(() => snap.cardCharacterBook(member),
          throwsA(isA<WorldbookSnapshotException>()));
      // 原始 payloadJson 与显式 null 可区分：键不存在。
      final raw = jsonDecode((await _getterRow(db)).payloadJson)
          as Map<String, dynamic>;
      final scope = raw['scope'] as Map<String, dynamic>;
      expect(scope.containsKey('session_worldbook_ids'), isFalse);
      expect(scope.containsKey('character_worldbook_ids'), isFalse);
      expect(scope.containsKey('character_embedded_entries'), isFalse);
    }

    // ── 显式 null（payloadJson 保留 null 字面量，与缺失可区分）──
    {
      final snap = await snapshotWith(db, _payload(null, null, null));
      // 三字段显式 null → getter 抛（不折叠成 null 语义保留实时值）。
      expect(() => snap.sessionWorldbookIds,
          throwsA(isA<WorldbookSnapshotException>()));
      expect(() => snap.cardWorldbookIds(member),
          throwsA(isA<WorldbookSnapshotException>()));
      expect(() => snap.cardCharacterBook(member),
          throwsA(isA<WorldbookSnapshotException>()));
      final raw = jsonDecode((await _getterRow(db)).payloadJson)
          as Map<String, dynamic>;
      final scope = raw['scope'] as Map<String, dynamic>;
      expect(scope['session_worldbook_ids'], isNull);
      expect(scope['character_worldbook_ids'], isNull);
      expect(scope['character_embedded_entries'], isNull);
    }

    // ── 空列表 [] / 空 entries（writer 对卡级缺失/null 的规范化产物）──
    {
      final snap = await snapshotWith(db, _payload([], {}, {}));
      expect(snap.sessionWorldbookIds, []);
      // 成员键缺失 → 抛（不是回退实时卡）。
      expect(() => snap.cardWorldbookIds(member),
          throwsA(isA<WorldbookSnapshotException>()));
      expect(() => snap.cardCharacterBook(member),
          throwsA(isA<WorldbookSnapshotException>()));
      final snapMember = await snapshotWith(db, _payload(
          [],
          {member: []},
          {
            member: <dynamic>[],
          }));
      expect(snapMember.sessionWorldbookIds, []);
      expect(snapMember.cardWorldbookIds(member), []);
      expect(snapMember.cardCharacterBook(member), {'entries': []});
    }

    // ── 有实际内容 ──
    {
      final snapMember = await snapshotWith(db, _payload(
          ['b1'],
          {member: ['b2']},
          {
            member: [
              {'uid': 1, 'content': 'X'}
            ]
          }));
      expect(snapMember.sessionWorldbookIds, ['b1']);
      expect(snapMember.cardWorldbookIds(member), ['b2']);
      expect(snapMember.cardCharacterBook(member), {
        'entries': [
          {'uid': 1, 'content': 'X'}
        ]
      });
    }

    // ── 成员值坏形状：null / 非字符串元素 / 非列表 / 非对象元素 ──
    {
      final badNull = await snapshotWith(
          db, _payload([], {member: null}, {member: <dynamic>[]}));
      expect(() => badNull.cardWorldbookIds(member),
          throwsA(isA<WorldbookSnapshotException>()));
      final badElem = await snapshotWith(
          db, _payload([], {member: [1]}, {member: <dynamic>[]}));
      expect(() => badElem.cardWorldbookIds(member),
          throwsA(isA<WorldbookSnapshotException>()));
      final badShape = await snapshotWith(
          db, _payload([], {member: 'b2'}, {member: <dynamic>[]}));
      expect(() => badShape.cardWorldbookIds(member),
          throwsA(isA<WorldbookSnapshotException>()));
      final badBook = await snapshotWith(
          db, _payload([], {member: []}, {member: 'not-a-list'}));
      expect(() => badBook.cardCharacterBook(member),
          throwsA(isA<WorldbookSnapshotException>()));
      final badBookElem = await snapshotWith(db, _payload([], {member: []}, {
        member: ['not-a-map'],
      }));
      expect(() => badBookElem.cardCharacterBook(member),
          throwsA(isA<WorldbookSnapshotException>()));
    }
  });

  // ── 反向变化四条（layer 3）：恢复请求忠实反映原快照，不带新增实时世界书 ──

  test(
      'reverse change 1: snapshot has NO worldbooks; mount added between '
      'attempts does NOT leak into recovery request (layer 3)', () async {
    final novelId = await novel('rev1');
    final member = await card('M', novelId);
    final bookId = await book(novelId, 'R3NULL_REV1_NEW_BOOK');
    final sid = (await api.createSession(
            mode: 'single',
            memberIds: [member],
            novelId: novelId,
            speakerStrategy: 'manual'))
        .id;
    // 首轮：无任何世界书（会话不挂载、卡不带）。
    await generate(sid, [member], operationId: 'rev1');
    final before = await snapshotRow('rev1');
    final scopeBefore = (jsonDecode(before.payloadJson)
        as Map<String, dynamic>)['scope'] as Map<String, dynamic>;
    expect(scopeBefore['session_worldbook_ids'], []);
    // 反向变化：恢复前新增挂载。
    await api.updateSessionWorldbookIds(sid, [bookId]);
    await reopen();
    final result = await generate(sid, [member], operationId: 'rev1', retry: true);
    expect(result.single.content, 'R3NULL_REPLY');
    final body = jsonEncode(requests.last['messages']);
    expect(body, isNot(contains('R3NULL_REV1_NEW_BOOK')),
        reason: '空挂载快照恢复，新增挂载不得带进请求');
    // 冻结挂载只作用于本轮生成：TurnBusinessPatch.apply 的会话更新列不含
    // worldbookIds（turn_working_copy.dart），live 挂载列不被恢复轮回写，
    // 两次尝试之间用户的合法修改保留在库里。
    final convRow = await conv(sid);
    expect(jsonDecode(convRow.worldbookIds), [bookId],
        reason: '恢复轮不把冻结挂载回写真实库；live 列保留用户修改');
    // 快照行不变。
    expect((await snapshotRow('rev1')).payloadJson, before.payloadJson);
  });

  test(
      'reverse change 2: snapshot with worldbook_ids = []; card worldbook id '
      'added between attempts does NOT leak into recovery request (layer 3)',
      () async {
    final novelId = await novel('rev2');
    final member = await card('M', novelId);
    final bookId = await book(novelId, 'R3NULL_REV2_NEW_BOOK');
    // 首轮：卡显式 worldbook_ids = []（空挂载）。必须在建会话前写入，
    // independent 会话会把卡钉在当时的修订上。
    await api.updateCard(member, {'worldbook_ids': []});
    final sid = (await api.createSession(
            mode: 'single',
            memberIds: [member],
            novelId: novelId,
            speakerStrategy: 'manual'))
        .id;
    // legacy 且无修订绑定：boundCard 回落实时卡，两次尝试之间的卡编辑可见
    // （与 R2 field-freeze 测试同一手法）。
    await db.customStatement(
        "UPDATE conversations SET memory_scope='legacy', member_revisions=NULL WHERE id=?",
        [sid]);
    await generate(sid, [member], operationId: 'rev2');
    final before = await snapshotRow('rev2');
    final scopeBefore = (jsonDecode(before.payloadJson)
        as Map<String, dynamic>)['scope'] as Map<String, dynamic>;
    expect((scopeBefore['character_worldbook_ids'] as Map)[member], []);
    // 反向变化：恢复前给卡加世界书 ID。
    await api.updateCard(member, {'worldbook_ids': [bookId]});
    await reopen();
    final result = await generate(sid, [member], operationId: 'rev2', retry: true);
    expect(result.single.content, 'R3NULL_REPLY');
    expect(jsonEncode(requests.last['messages']),
        isNot(contains('R3NULL_REV2_NEW_BOOK')),
        reason: '卡的空 worldbook_ids 快照恢复，恢复前新增 ID 不得带进请求');
    expect((await snapshotRow('rev2')).payloadJson, before.payloadJson);
  });

  test(
      'reverse change 3: snapshot has NO character_book; one added between '
      'attempts does NOT leak into recovery request (layer 3)', () async {
    final novelId = await novel('rev3');
    final member = await card('M', novelId);
    final sid = (await api.createSession(
            mode: 'single',
            memberIds: [member],
            novelId: novelId,
            speakerStrategy: 'manual'))
        .id;
    // legacy 且无修订绑定：两次尝试之间的卡编辑（新增 character_book）可见。
    await db.customStatement(
        "UPDATE conversations SET memory_scope='legacy', member_revisions=NULL WHERE id=?",
        [sid]);
    // 首轮：卡不带 character_book（缺失 → writer 规范化为空 entries）。
    await generate(sid, [member], operationId: 'rev3');
    final before = await snapshotRow('rev3');
    final scopeBefore = (jsonDecode(before.payloadJson)
        as Map<String, dynamic>)['scope'] as Map<String, dynamic>;
    expect((scopeBefore['character_embedded_entries'] as Map)[member], isEmpty);
    // 反向变化：恢复前加 character_book。
    await api.updateCard(member, {
      'character_book': {
        'entries': [
          {'uid': 1, 'keys': ['TRIGGER'], 'constant': true, 'content': 'R3NULL_REV3_NEW_CHARBOOK'}
        ]
      }
    });
    await reopen();
    final result = await generate(sid, [member], operationId: 'rev3', retry: true);
    expect(result.single.content, 'R3NULL_REPLY');
    expect(jsonEncode(requests.last['messages']),
        isNot(contains('R3NULL_REV3_NEW_CHARBOOK')),
        reason: '空 character_book 快照恢复，恢复前新增内嵌书不得带进请求');
    expect((await snapshotRow('rev3')).payloadJson, before.payloadJson);
  });

  test(
      'reverse change 4: snapshot HAS character_book; clearing/replacing it '
      'between attempts does NOT change the recovery request (layer 3)',
      () async {
    final novelId = await novel('rev4');
    final member = await card('M', novelId);
    // 首轮：卡带 character_book（sentinel A）。必须在建会话前写入，
    // independent 会话会把卡钉在当时的修订上。
    await api.updateCard(member, {
      'character_book': {
        'entries': [
          {'uid': 1, 'keys': ['TRIGGER'], 'constant': true, 'content': 'R3NULL_REV4_ORIG_CHARBOOK'}
        ]
      }
    });
    final sid = (await api.createSession(
            mode: 'single',
            memberIds: [member],
            novelId: novelId,
            speakerStrategy: 'manual'))
        .id;
    // legacy 且无修订绑定：两次尝试之间的卡编辑（清空 character_book）可见。
    await db.customStatement(
        "UPDATE conversations SET memory_scope='legacy', member_revisions=NULL WHERE id=?",
        [sid]);
    await generate(sid, [member], operationId: 'rev4');
    final before = await snapshotRow('rev4');
    final scopeBefore = (jsonDecode(before.payloadJson)
        as Map<String, dynamic>)['scope'] as Map<String, dynamic>;
    final frozenBefore =
        (scopeBefore['character_embedded_entries'] as Map)[member] as List;
    expect(frozenBefore, isNotEmpty);
    // 反向变化：恢复前清空 character_book。
    await api.updateCard(member, {
      'character_book': {'entries': []}
    });
    await reopen();
    final result = await generate(sid, [member], operationId: 'rev4', retry: true);
    expect(result.single.content, 'R3NULL_REPLY');
    final body = jsonEncode(requests.last['messages']);
    expect(body, contains('R3NULL_REV4_ORIG_CHARBOOK'),
        reason: '冻结的 character_book 原样恢复');
    expect((await snapshotRow('rev4')).payloadJson, before.payloadJson);
  });

  test(
      'corrupted member keys in character maps (payload missing vs explicit '
      'null member entry) surface WorldbookSnapshotException at capture, '
      'not silent live fallback (layer 3)', () async {
    final novelId = await novel('corrupt-member');
    final member = await card('M', novelId);
    final sid = (await api.createSession(
            mode: 'single',
            memberIds: [member],
            novelId: novelId,
            speakerStrategy: 'manual'))
        .id;
    await generate(sid, [member], operationId: 'corrupt-member');
    final row = await snapshotRow('corrupt-member');
    // 篡改：character_worldbook_ids 里成员键值改为显式 null。
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    (payload['scope']['character_worldbook_ids'] as Map)[member] = null;
    await (db.update(db.generationWorldbookSnapshots)
          ..where((t) => t.id.equals(row.id)))
        .write(GenerationWorldbookSnapshotsCompanion(
            payloadJson: Value(jsonEncode(payload))));
    final requestCount = requests.length;
    await reopen();
    // 恢复在用户行写入与任何模型 HTTP 之前拒绝（零 HTTP）。
    await expectLater(generate(sid, [member], operationId: 'corrupt-member', retry: true),
        throwsA(anyOf(isA<WorldbookSnapshotException>(),
            isA<TurnWorkingCopyScopeException>())));
    expect(requests, hasLength(requestCount));
    // 恢复失败不覆盖原快照行（篡改行保留原样）。
    final rowAfter = await snapshotRow('corrupt-member');
    expect(jsonDecode(rowAfter.payloadJson)['scope']['character_worldbook_ids'][member],
        isNull);
  });

  test(
      'old-format snapshots missing scope fields entirely (scope null) are '
      'rejected, not silently re-resolved from live worldbooks (formatVersion '
      'compat)', () async {
    final novelId = await novel('oldfmt');
    final member = await card('M', novelId);
    final sid = (await api.createSession(
            mode: 'single',
            memberIds: [member],
            novelId: novelId,
            speakerStrategy: 'manual'))
        .id;
    await generate(sid, [member], operationId: 'oldfmt');
    final row = await snapshotRow('oldfmt');
    // 篡改：整个 scope 换成显式 null（模拟旧格式/损坏快照缺 scope）。
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    payload['scope'] = null;
    await (db.update(db.generationWorldbookSnapshots)
          ..where((t) => t.id.equals(row.id)))
        .write(GenerationWorldbookSnapshotsCompanion(
            payloadJson: Value(jsonEncode(payload))));
    final requestCount = requests.length;
    await reopen();
    await expectLater(generate(sid, [member], operationId: 'oldfmt', retry: true),
        throwsA(anyOf(isA<WorldbookSnapshotException>(),
            isA<TurnWorkingCopyScopeException>())));
    expect(requests, hasLength(requestCount));
  });
}

const _missing = Object();

/// 经真实 DB 行 + validateRow 构造 TurnWorldbookSnapshot（生产 getter 的
/// 同一解析路径）。digest 用与生产一致的 envelopeDigest 计算，使
/// validateRow 的形状/digest 校验通过；只承载 layer-2 矩阵所需的 payload。
Future<TurnWorldbookSnapshot> snapshotWith(
    AppDatabase db, Map<String, dynamic> payload) async {
  const op = 'null-matrix-getter';
  const sid = 'null-matrix-getter';
  const storyLine = 'main';
  const novelId = null;
  const anchorType = 'none';
  const anchorMessageId = null;
  const anchorVersion = null;
  final manifest = <String, dynamic>{'bindings': <String, String>{}};
  final digest = TurnWorldbookSnapshot.envelopeDigest(
    formatVersion: 1,
    manifest: manifest,
    payload: payload,
    operationId: op,
    sessionId: sid,
    storyLineId: storyLine,
    novelId: novelId,
    anchorType: anchorType,
    anchorMessageId: anchorMessageId,
    anchorVersion: anchorVersion,
  );
  // 先删旧行（同 op 幂等重建，测试内多次构造互不影响）。
  await (db.delete(db.generationWorldbookSnapshots)
        ..where((t) => t.operationId.equals(op)))
      .go();
  await db.into(db.generationWorldbookSnapshots).insert(
        GenerationWorldbookSnapshotsCompanion.insert(
          id: 'null-matrix-getter',
          operationId: op,
          sessionId: sid,
          storyLineId: storyLine,
          novelId: const Value(novelId),
          operationKind: 'user_turn',
          anchorType: anchorType,
          anchorMessageId: const Value(anchorMessageId),
          anchorVersion: const Value(anchorVersion),
          sourceManifest: jsonEncode(manifest),
          payloadJson: jsonEncode(payload),
          digest: digest,
          formatVersion: 1,
        ),
      );
  final row = await (db.select(db.generationWorldbookSnapshots)
        ..where((t) => t.operationId.equals(op)))
      .getSingle();
  return TurnWorldbookSnapshot.validateRow(row);
}

Future<GenerationWorldbookSnapshot> _getterRow(AppDatabase db) =>
    (db.select(db.generationWorldbookSnapshots)
          ..where((t) => t.operationId.equals('null-matrix-getter')))
        .getSingle();

/// getter 矩阵的 payload 构造：sentinel [_missing] 表示「键不写入」，
/// 显式传 null 表示「键存在且值为 JSON null」——两者在 payloadJson 里
/// 可区分（缺键 vs "key": null），对应五状态矩阵的前两行。
Map<String, dynamic> _payload(Object? sessionIds, Object? cardIds,
    Object? cardBook) {
  final scope = <String, dynamic>{
    'cards': <String, dynamic>{},
    'session_embedded_entries': <dynamic>[],
    'books': <dynamic>[],
  };
  if (!identical(sessionIds, _missing)) {
    scope['session_worldbook_ids'] = sessionIds;
  }
  if (!identical(cardIds, _missing)) {
    scope['character_worldbook_ids'] = cardIds;
  }
  if (!identical(cardBook, _missing)) {
    scope['character_embedded_entries'] = cardBook;
  }
  return {
    'scope': scope,
    'session_scan': {
      'matched': <dynamic>[],
      'state_before': <String, dynamic>{},
      'state_after': <String, dynamic>{},
    },
    'character_scans': <String, dynamic>{},
  };
}