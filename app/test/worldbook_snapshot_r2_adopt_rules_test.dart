// W2-1b-R2 §3：同一用户锚多候选采纳规则（A–F）补强测试证据。
//
// 在 R1（worldbook_snapshot_r1_test.dart）已覆盖的 A–F 基础上补强：
//  E+：同锚一份身份完全匹配的候选 + 一份损坏候选 → 整体拒绝。
//  A/B+：直接调用 adoptByUserMessage，覆盖其身份拒绝分支
//        （worldbook_snapshot.dart 578-580 的 session/storyLine/novel 不一致）。
//  C+/D+：比对旧快照行的 id/digest/payload，证明采纳/拒绝前后旧行未变、
//        互不覆盖。
//  混合候选：同锚一份完全匹配 + 一份仅成员绑定不同的旧快照 → 唯一采纳
//        完全匹配的那份。
//  显式 op id 不存在：recover 拒绝（不降级为按用户锚采纳或新建操作）。
//  userAlreadySaved Q5：真正的关库重开。
//  anchorMessageId：在真实库中存在（R1 的 coordinator 测试只断言非空）。
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/chat/worldbook_snapshot.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'support/session_isolation_fixture.dart';

class _RowView {
  final String id;
  final String digest;
  final String payloadJson;
  const _RowView(this.id, this.digest, this.payloadJson);
}

/// W2-1b-R3 §3.5：整行身份视图（比 _RowView 多 op/session/storyLine/novel/
/// anchor/sourceManifest），供采纳/拒绝前后完整性比对。
class _FullRowView {
  final String id;
  final String operationId;
  final String sessionId;
  final String storyLineId;
  final String? novelId;
  final String? anchorMessageId;
  final String digest;
  final String payloadJson;
  final String sourceManifest;
  const _FullRowView(
      this.id,
      this.operationId,
      this.sessionId,
      this.storyLineId,
      this.novelId,
      this.anchorMessageId,
      this.digest,
      this.payloadJson,
      this.sourceManifest);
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
  var failRoles = 0;

  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-w2-1b-r2ad');
    dbPath = '${dir.path}/muse.db';
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    failRoles = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      jsonDecode(await utf8.decoder.bind(request).join());
      final director = (jsonDecode('{}') as Map).containsKey('none');
      final response = request.response;
      if (!director && failRoles > 0) {
        failRoles--;
        response.statusCode = 503;
        await response.close();
        return;
      }
      response.headers.contentType = ContentType('text', 'event-stream');
      final text = director ? '<director_update>\nplan: P\nbrief: B\n</director_update>' : 'ROLE_REPLY_R2';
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

  Future<String> book(String content, {String? novelId}) =>
      api.saveWorldbook(name: 'book', novelId: novelId, entries: [
        {'uid': 1, 'keys': ['TRIGGER'], 'constant': true, 'content': content}
      ]);

  Future<String> card(String name, String? novelId) =>
      api.createCard({
        'name': name,
        'description': 'PERSONA_$name',
        'default_model_id': 'r1snap:actor',
      }, novelId: novelId).then((value) => value['id'] as String);

  Future<Conversation> conv(String sid) =>
      (db.select(db.conversations)..where((t) => t.id.equals(sid))).getSingle();

  Future<List<GenerationWorldbookSnapshot>> snapshots() =>
      db.select(db.generationWorldbookSnapshots).get();

  Future<_RowView> rowView(String op) async {
    final row = (await snapshots()).singleWhere((r) => r.operationId == op);
    return _RowView(row.id, row.digest, row.payloadJson);
  }

  Future<_FullRowView> fullRowView(String op) async {
    final row = (await snapshots()).singleWhere((r) => r.operationId == op);
    return _FullRowView(
        row.id,
        row.operationId,
        row.sessionId,
        row.storyLineId,
        row.novelId,
        row.anchorMessageId,
        row.digest,
        row.payloadJson,
        row.sourceManifest);
  }

  /// 经真实生成路径在同锚下建一份快照（书 sentinel 进卡，绑 member）。
  Future<String> makeSnapshot({
    required String op,
    required String sid,
    required String? novelId,
    required String member,
    required String sentinel,
  }) async {
    final bookId = await book(sentinel, novelId: novelId);
    await api.updateSessionWorldbookIds(sid, [bookId]);
    failRoles = 1;
    await handleUser(db,
        sessionId: sid,
        content: 'TRIGGER',
        cards: {member: await boundCard(db, sid, member)},
        defaultProvider: 'r1snap:actor',
        directorOperationId: op);
    failRoles = 0;
    final row = (await snapshots()).singleWhere((r) => r.operationId == op);
    return row.anchorMessageId!;
  }

  /// 建一条真实用户消息行，返回其 id（作同锚多候选的共享锚）。
  Future<String> seedUserMessage(String sid) async {
    final id = 'user-${DateTime.now().microsecondsSinceEpoch}';
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: id, sessionId: sid, role: 'user', content: const Value('TRIGGER')));
    return id;
  }

  /// 在指定锚下手动建一份快照（控制 session/storyLine/novel/bindings），
  /// 供同锚多候选测试精确构造身份匹配/冲突。
  Future<void> createAtAnchor({
    required String op,
    required String sid,
    required String storyLineId,
    required String? novelId,
    required String anchorMessageId,
    required Map<String, String> bindings,
    required GenerationWorldbookScope scope,
  }) async {
    await TurnWorldbookSnapshot.create(
      db,
      operationId: op,
      sessionId: sid,
      storyLineId: storyLineId,
      novelId: novelId,
      operationKind: 'user_turn',
      anchorType: 'user_message',
      anchorMessageId: anchorMessageId,
      anchorVersion: null,
      scope: scope,
      bindings: bindings,
      sessionMatched: const [],
      sessionStateBefore: const {},
      sessionStateAfter: const {},
      characterScans: const {},
    );
  }

  test(
      'E+: one fully-matching candidate plus one corrupted candidate under the '
      'same anchor rejects the whole adoption', () async {
    final novelId = await novel('E2');
    final member = await card('M', novelId);
    final sid = (await api.createSession(
            mode: 'single', memberIds: [member], novelId: novelId))
        .id;
    final anchor = await seedUserMessage(sid);
    final bindings = activeBindings(await conv(sid));
    final scope1 = await GenerationWorldbookScope.resolve(db, sid);
    await createAtAnchor(
        op: 'e2-op-1', sid: sid, storyLineId: 'main', novelId: novelId,
        anchorMessageId: anchor, bindings: bindings, scope: scope1);
    // 第二份候选换不同 scope（挂一本书），使两行 digest/payload 可区分——
    // W2-1b-R3 §3.5：行级比较必须能识别「未被覆盖」而非同义反复。
    final bookB = await book('E2_SENT_B', novelId: novelId);
    await api.updateSessionWorldbookIds(sid, [bookB]);
    final scope2 = await GenerationWorldbookScope.resolve(db, sid);
    await createAtAnchor(
        op: 'e2-op-2', sid: sid, storyLineId: 'main', novelId: novelId,
        anchorMessageId: anchor, bindings: bindings, scope: scope2);
    expect(await snapshots(), hasLength(2));

    // 篡改其中一份（digest 不符）。
    final corrupt =
        (await snapshots()).singleWhere((r) => r.operationId == 'e2-op-1');
    final payload = jsonDecode(corrupt.payloadJson) as Map<String, dynamic>;
    (payload['session_scan']['matched'] as List).clear();
    await (db.update(db.generationWorldbookSnapshots)
          ..where((t) => t.id.equals(corrupt.id)))
        .write(GenerationWorldbookSnapshotsCompanion(
            payloadJson: Value(jsonEncode(payload))));

    // 整体拒绝：即使另一份完全匹配。
    await expectLater(
        TurnWorldbookSnapshot.adoptByUserMessage(
          db,
          sessionId: sid,
          storyLineId: 'main',
          userMessageId: anchor,
          expectedNovelId: novelId,
          expectedBindings: bindings,
        ),
        throwsA(isA<WorldbookSnapshotException>()));
    // W2-1b-R3 §3.5：两份原快照行逐个比对 id/digest/payload，未被覆盖。
    expect(await snapshots(), hasLength(2));
    final after1 = await rowView('e2-op-1');
    final after2 = await rowView('e2-op-2');
    expect(after1.id, isNot(after2.id));
    expect(after1.digest, isNot(after2.digest));
    expect(after1.payloadJson, isNot(after2.payloadJson));
    // 篡改仍在（损坏行未被修复或删除）。
    final corruptAfter =
        jsonDecode(after1.payloadJson) as Map<String, dynamic>;
    expect((corruptAfter['session_scan']['matched'] as List), isEmpty);
  });

  test(
      'A/B+: adoptByUserMessage identity-rejection branch (storyLine/novel '
      'mismatch) is exercised directly', () async {
    final novelId = await novel('AB2');
    final member = await card('M', novelId);
    final sid = (await api.createSession(
            mode: 'single', memberIds: [member], novelId: novelId))
        .id;
    final anchor = await seedUserMessage(sid);
    final bindings = activeBindings(await conv(sid));
    final scope = await GenerationWorldbookScope.resolve(db, sid);
    await createAtAnchor(
        op: 'ab2-op', sid: sid, storyLineId: 'main', novelId: novelId,
        anchorMessageId: anchor, bindings: bindings, scope: scope);

    // storyLine 不一致 → 身份拒绝分支（577-580）。
    await expectLater(
        TurnWorldbookSnapshot.adoptByUserMessage(
          db,
          sessionId: sid,
          storyLineId: 'other-line',
          userMessageId: anchor,
          expectedNovelId: novelId,
          expectedBindings: bindings,
        ),
        throwsA(isA<WorldbookSnapshotException>()));

    // novel 不一致（期望另一个 novel）→ 身份拒绝分支。
    // W2-1b-R3 §3.5：身份拒绝调用前先取整行快照。
    final before = await fullRowView('ab2-op');
    final novelB = await novel('AB2B');
    await expectLater(
        TurnWorldbookSnapshot.adoptByUserMessage(
          db,
          sessionId: sid,
          storyLineId: 'main',
          userMessageId: anchor,
          expectedNovelId: novelB,
          expectedBindings: bindings,
        ),
        throwsA(isA<WorldbookSnapshotException>()));
    // 原快照行未被覆盖：调用前视图 vs 调用后视图逐项相等。
    final after = await fullRowView('ab2-op');
    expect(after.id, before.id);
    expect(after.operationId, before.operationId);
    expect(after.sessionId, before.sessionId);
    expect(after.storyLineId, before.storyLineId);
    expect(after.novelId, before.novelId);
    expect(after.anchorMessageId, before.anchorMessageId);
    expect(after.digest, before.digest);
    expect(after.payloadJson, before.payloadJson);
    expect(after.sourceManifest, before.sourceManifest);
  });

  test(
      'C+: member replacement under same anchor; old snapshot row id/digest/'
      'payload unchanged after new-op adoption', () async {
    final novelId = await novel('C2');
    final member = await card('M', novelId);
    final sid = (await api.createSession(
            mode: 'single', memberIds: [member], novelId: novelId))
        .id;
    await makeSnapshot(
        op: 'c2-op-1', sid: sid, novelId: novelId, member: member, sentinel: 'C2_SENT');
    final beforeOld = await fullRowView('c2-op-1');

    // 成员替换 → 同锚建新操作。
    final replacement = await card('N', novelId);
    await api.updateSessionMembers(sid, [replacement]);
    failRoles = 1;
    await handleUser(db,
        sessionId: sid,
        content: 'TRIGGER',
        cards: {replacement: await boundCard(db, sid, replacement)},
        defaultProvider: 'r1snap:actor',
        skipUserSave: true);
    failRoles = 0;
    expect(await snapshots(), hasLength(2));

    // W2-1b-R3 §3.5：旧行全部身份列 + sourceManifest + payload 前后未变。
    final afterOld = await fullRowView('c2-op-1');
    expect(afterOld.id, beforeOld.id);
    expect(afterOld.operationId, beforeOld.operationId);
    expect(afterOld.sessionId, beforeOld.sessionId);
    expect(afterOld.storyLineId, beforeOld.storyLineId);
    expect(afterOld.novelId, beforeOld.novelId);
    expect(afterOld.anchorMessageId, beforeOld.anchorMessageId);
    expect(afterOld.digest, beforeOld.digest);
    expect(afterOld.payloadJson, beforeOld.payloadJson);
    expect(afterOld.sourceManifest, beforeOld.sourceManifest);
    // 成员绑定（manifest.bindings）未被新操作覆盖。
    final manifestBefore =
        jsonDecode(beforeOld.sourceManifest) as Map<String, dynamic>;
    final manifestAfter =
        jsonDecode(afterOld.sourceManifest) as Map<String, dynamic>;
    expect(manifestAfter['bindings'], manifestBefore['bindings']);
  });

  test(
      'D+: two fully-matching candidates under the same anchor reject as '
      'ambiguous; both rows id/digest/payload unchanged', () async {
    final novelId = await novel('D2');
    final member = await card('M', novelId);
    final sid = (await api.createSession(
            mode: 'single', memberIds: [member], novelId: novelId))
        .id;
    final anchor = await seedUserMessage(sid);
    final bindings = activeBindings(await conv(sid));
    final scope = await GenerationWorldbookScope.resolve(db, sid);
    await createAtAnchor(
        op: 'd2-op-1', sid: sid, storyLineId: 'main', novelId: novelId,
        anchorMessageId: anchor, bindings: bindings, scope: scope);
    await createAtAnchor(
        op: 'd2-op-2', sid: sid, storyLineId: 'main', novelId: novelId,
        anchorMessageId: anchor, bindings: bindings, scope: scope);
    final before1 = await fullRowView('d2-op-1');
    final before2 = await fullRowView('d2-op-2');

    await expectLater(
        TurnWorldbookSnapshot.adoptByUserMessage(
          db,
          sessionId: sid,
          storyLineId: 'main',
          userMessageId: anchor,
          expectedNovelId: novelId,
          expectedBindings: bindings,
        ),
        throwsA(isA<WorldbookSnapshotException>()));

    // W2-1b-R3 §3.5：两行全部身份列 + sourceManifest 均未变、互不覆盖，
    // 且两行 id/digest 互不相同（不存在同义反复）。
    final after1 = await fullRowView('d2-op-1');
    final after2 = await fullRowView('d2-op-2');
    expect(after1.id, before1.id);
    expect(after1.operationId, before1.operationId);
    expect(after1.sessionId, before1.sessionId);
    expect(after1.storyLineId, before1.storyLineId);
    expect(after1.novelId, before1.novelId);
    expect(after1.anchorMessageId, before1.anchorMessageId);
    expect(after1.digest, before1.digest);
    expect(after1.payloadJson, before1.payloadJson);
    expect(after1.sourceManifest, before1.sourceManifest);
    expect(after2.id, before2.id);
    expect(after2.operationId, before2.operationId);
    expect(after2.sessionId, before2.sessionId);
    expect(after2.storyLineId, before2.storyLineId);
    expect(after2.novelId, before2.novelId);
    expect(after2.anchorMessageId, before2.anchorMessageId);
    expect(after2.digest, before2.digest);
    expect(after2.payloadJson, before2.payloadJson);
    expect(after2.sourceManifest, before2.sourceManifest);
    expect(after1.id, isNot(after2.id));
    expect(after1.digest, isNot(after2.digest));
  });

  test(
      'mixed candidates: one fully-matching plus one member-binding-different '
      'old snapshot adopts only the fully-matching one', () async {
    final novelId = await novel('MIX');
    final member = await card('M', novelId);
    final sid = (await api.createSession(
            mode: 'single', memberIds: [member], novelId: novelId))
        .id;
    final anchor = await seedUserMessage(sid);
    final bindingsBefore = activeBindings(await conv(sid));
    final scope = await GenerationWorldbookScope.resolve(db, sid);
    // 旧快照：成员绑定 = member（替换前）。
    await createAtAnchor(
        op: 'mix-op-old', sid: sid, storyLineId: 'main', novelId: novelId,
        anchorMessageId: anchor, bindings: bindingsBefore, scope: scope);

    // 成员替换 → 新成员绑定。
    final replacement = await card('N', novelId);
    await api.updateSessionMembers(sid, [replacement]);
    final bindingsAfter = activeBindings(await conv(sid));
    expect(bindingsAfter, isNot(bindingsBefore));
    // 新快照：完全匹配新绑定。
    final newScope = await GenerationWorldbookScope.resolve(db, sid);
    await createAtAnchor(
        op: 'mix-op-new', sid: sid, storyLineId: 'main', novelId: novelId,
        anchorMessageId: anchor, bindings: bindingsAfter, scope: newScope);
    expect(await snapshots(), hasLength(2));

    // 请求身份是新绑定 → 唯一采纳新（完全匹配）那份；旧（仅绑定不同）不采纳。
    final adoption = await TurnWorldbookSnapshot.adoptByUserMessage(
      db,
      sessionId: sid,
      storyLineId: 'main',
      userMessageId: anchor,
      expectedNovelId: novelId,
      expectedBindings: bindingsAfter,
    );
    expect(adoption.snapshot, isNotNull);
    expect(adoption.snapshot!.operationId, 'mix-op-new');
    expect(adoption.hadCandidates, isTrue);
  });

  test('explicit non-existent op id is rejected, not downgraded', () async {
    final novelId = await novel('NOOP');
    final member = await card('M', novelId);
    final sid = (await api.createSession(
            mode: 'single', memberIds: [member], novelId: novelId))
        .id;
    await makeSnapshot(
        op: 'noop-op-1', sid: sid, novelId: novelId, member: member, sentinel: 'NOOP_SENT');

    // 显式 op id 不存在 → recover 拒绝，零降级。
    await expectLater(
        TurnWorldbookSnapshot.recover(
          db,
          sessionId: sid,
          storyLineId: 'main',
          expectedNovelId: novelId,
          expectedBindings: activeBindings(await conv(sid)),
          operationId: 'does-not-exist',
        ),
        throwsA(isA<WorldbookSnapshotException>()));
    // 原快照未变、未新建。
    expect(await snapshots(), hasLength(1));
    expect((await snapshots()).single.operationId, 'noop-op-1');
  });

  test('userAlreadySaved Q5 proceeds as new op across real DB reopen',
      () async {
    final novelId = await novel('UAS2');
    final member = await card('M', novelId);
    final sid = (await api.createSession(
            mode: 'single', memberIds: [member], novelId: novelId))
        .id;
    // W2-1b 前保存的用户行（无快照）。
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'uas2-user',
        sessionId: sid,
        role: 'user',
        content: const Value('TRIGGER')));

    // 关库重开，userAlreadySaved 续跑。
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    final results = await handleUser(db,
        sessionId: sid,
        content: 'TRIGGER',
        cards: {member: await boundCard(db, sid, member)},
        defaultProvider: 'r1snap:actor',
        userAlreadySaved: true);
    expect(results.single.content, 'ROLE_REPLY_R2');
    expect(await snapshots(), hasLength(1));
  });

  test('anchorMessageId exists as a real message row in the database',
      () async {
    final novelId = await novel('ANC');
    final member = await card('M', novelId);
    final sid = (await api.createSession(
            mode: 'single', memberIds: [member], novelId: novelId))
        .id;
    final anchor = await makeSnapshot(
        op: 'anc-op', sid: sid, novelId: novelId, member: member, sentinel: 'ANC_SENT');
    // anchorMessageId 非空且对应真实库里的消息行。
    expect(anchor, isNotNull);
    final row = await (db.select(db.messages)
          ..where((t) => t.id.equals(anchor)))
        .getSingleOrNull();
    expect(row, isNotNull);
    expect(row!.role, 'user');
    expect(row.sessionId, sid);
  });
}
