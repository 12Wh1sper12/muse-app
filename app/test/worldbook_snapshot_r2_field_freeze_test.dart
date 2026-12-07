// W2-1b-R2 §1：恢复轮只冻结世界书三类字段的专项测试。
//
// 覆盖两类会话形态：
//  A. legacy 且无修订绑定（memoryScope=legacy 且 memberRevisions=null）：
//     首轮快照后，两次尝试之间编辑卡 description（写入新 sentinel）、卡的
//     worldbook_ids、卡的 character_book，以及会话挂载的世界书 ID；关库重开
//     后 coordinator 恢复。断言：description 用新内容（实时卡语义不被快照
//     回滚），worldbook_ids / character_book / 会话挂载用原快照（HTTP 请求体
//     含对应 sentinel，不含新挂载书条目）。
//  B. 有修订绑定的会话：恢复轮行为不变（卡字段取绑定修订，会话挂载取快照）。
import 'dart:convert';
import 'dart:io';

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
  var failRoles = 0;

  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-w2-1b-r2ff');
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

  Future<String> book(String content,
          {String? novelId, String name = 'book'}) =>
      api.saveWorldbook(name: name, novelId: novelId, entries: [
        {'uid': 1, 'keys': ['TRIGGER'], 'constant': true, 'content': content}
      ]);

  Future<String> card(String name, String? novelId) =>
      api.createCard({
        'name': name,
        'description': 'PERSONA_$name',
        'default_model_id': 'r1snap:actor',
      }, novelId: novelId).then((value) => value['id'] as String);

  Future<List<SpeakerResult>> generate(
    String sid,
    List<String> members, {
    String content = 'TRIGGER',
    String? operationId,
    bool directorRetry = false,
    bool skipUserSave = false,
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
      turnCoordinator: coordinator
          ? TurnCoordinator(repository: TurnRepository(db), ownerId: 'r2')
          : null,
    );
  }

  test(
      'legacy unbound session: recovery freezes only worldbook fields; card '
      'description uses live (edited) content, worldbook fields use snapshot',
      () async {
    // 独立会话（无 novel）+ 全局书 A（首轮挂载）。
    final bookA = await book('R2_SENTINEL_BOOK_A');
    final bookB = await book('R2_SENTINEL_BOOK_B_NEW');
    final member = await card('M', null);
    final sid = (await api.createSession(
            mode: 'single',
            memberIds: [member],
            novelId: null,
            speakerStrategy: 'manual',
            worldbookIds: [bookA]))
        .id;
    // 转成 legacy 且无修订绑定。
    await db.customStatement(
        "UPDATE conversations SET memory_scope='legacy', member_revisions=NULL WHERE id=?",
        [sid]);

    // 首轮：卡带 character_book（含 sentinel）与 worldbook_ids=[bookA]。
    await api.updateCard(member, {
      'worldbook_ids': [bookA],
      'character_book': {
        'entries': [
          {'uid': 1, 'keys': ['TRIGGER'], 'constant': true, 'content': 'R2_SENTINEL_CHARBOOK'}
        ]
      },
    });
    failRoles = 1;
    await generate(sid, [member], operationId: 'r2-op-1', coordinator: true);
    expect(await db.select(db.generationWorldbookSnapshots).get(), hasLength(1));
    // Preserve this signed R2 assertion as an explicit historical format1 row.
    final row = (await db.select(db.generationWorldbookSnapshots).get()).single;
    final manifest = jsonDecode(row.sourceManifest) as Map<String, dynamic>
      ..remove('formatVersion')..remove('source_policy')..remove('member_ids')..remove('replaced_sources');
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    (payload['scope'] as Map).remove('revision_sources');
    await db.update(db.generationWorldbookSnapshots).replace(row.copyWith(
      formatVersion: 1, sourceManifest: jsonEncode(manifest), payloadJson: jsonEncode(payload),
      digest: TurnWorldbookSnapshot.envelopeDigest(formatVersion: 1, manifest: manifest, payload: payload,
        operationId: row.operationId, sessionId: row.sessionId, storyLineId: row.storyLineId,
        novelId: row.novelId, anchorType: row.anchorType, anchorMessageId: row.anchorMessageId,
        anchorVersion: row.anchorVersion)));

    // 两次尝试之间编辑卡：description（新 sentinel）、worldbook_ids、
    // character_book；并改会话挂载（解挂 bookA、挂载 bookB）。
    await api.updateCard(member, {
      'description': 'R2_NEW_DESC_SENTINEL',
      'worldbook_ids': [bookB],
      'character_book': {
        'entries': [
          {'uid': 1, 'keys': ['TRIGGER'], 'constant': true, 'content': 'R2_NEW_CHARBOOK'}
        ]
      },
    });
    await api.updateSessionWorldbookIds(sid, [bookB]);

    // 关库重开，coordinator 恢复原操作。
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    failRoles = 0;
    final results = await generate(sid, [member],
        operationId: 'r2-op-1', directorRetry: true, skipUserSave: true, coordinator: true);
    expect(results.single.content, 'ROLE_REPLY_R2');

    final roleBody = jsonEncode(requests.last['messages']);
    // 卡的 description 用新内容（实时卡语义不被快照回滚）。
    expect(roleBody, contains('R2_NEW_DESC_SENTINEL'));
    expect(roleBody, isNot(contains('PERSONA_M')));
    // worldbook_ids、character_book、会话挂载用原快照：旧 sentinel 出现，
    // 新的（bookB / 新 character_book）不出现。
    expect(roleBody, contains('R2_SENTINEL_CHARBOOK')); // 旧 character_book
    expect(roleBody, contains('R2_SENTINEL_BOOK_A')); // 旧会话挂载
    expect(roleBody, isNot(contains('R2_NEW_CHARBOOK')));
    expect(roleBody, isNot(contains('R2_SENTINEL_BOOK_B_NEW')));
    // 未新建快照。
    expect(await db.select(db.generationWorldbookSnapshots).get(), hasLength(1));

    // W2-1b-R3 §3.1：直接断言合并后的卡 JSON（数据库最终载体，区分力独立于
    // buildScope 冻结路径——即使 HTTP 请求体由冻结 scope 保证，此处仍检出
    // 「补丁是否在 capture 时写进卡行」）。legacy 无修订：worldbook_ids/
    // character_book 保持编辑后新值，未被恢复轮回滚为快照值。
    final cardRow = await (db.select(db.characterCards)
          ..where((t) => t.id.equals(member)))
        .getSingle();
    final mergedCard = jsonDecode(cardRow.data) as Map<String, dynamic>;
    expect(mergedCard['worldbook_ids'], [bookB]);
    final charBook = mergedCard['character_book'] as Map<String, dynamic>;
    final entries = charBook['entries'] as List;
    expect(jsonEncode(entries), contains('R2_NEW_CHARBOOK'));
    expect(jsonEncode(entries), isNot(contains('R2_SENTINEL_CHARBOOK')));
    // 非世界书字段为编辑后新内容。
    expect(mergedCard['description'], 'R2_NEW_DESC_SENTINEL');
  });

  for (final coordinator in [false, true]) {
    test('R1 format2 whole-card recovery freezes legacy card content coordinator=$coordinator', () async {
      final member = await card('R1_FORMAT2', null);
      final bookId = await book('R1_FROZEN_LORE');
      final sid = (await api.createSession(mode: 'single', memberIds: [member], worldbookIds: [bookId])).id;
      await db.customStatement("UPDATE conversations SET memory_scope='legacy', member_revisions=NULL WHERE id=?", [sid]);
      failRoles = 1;
      await generate(sid, [member], operationId: 'format2', coordinator: coordinator);
      expect((await db.select(db.generationWorldbookSnapshots).get()).single.formatVersion, 2);
      await api.updateCard(member, {'description': 'R1_LIVE_CARD_CHANGE'});
      await db.customStatement("UPDATE worldbooks SET entries='[]' WHERE id=?", [bookId]);
      await db.close();
      db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
      api = legacyChatApi(db);
      failRoles = 0;
      await generate(sid, [member], operationId: 'format2', directorRetry: true,
        skipUserSave: true, coordinator: coordinator);
      final body = jsonEncode(requests.last['messages']);
      expect(body, contains('PERSONA_R1_FORMAT2'));
      expect(body, isNot(contains('R1_LIVE_CARD_CHANGE')));
      expect(body, contains('R1_FROZEN_LORE'));
    });
  }

  test(
      'bound-revision session: recovery behavior unchanged (card fields from '
      'bound revision, session mount from snapshot)', () async {
    final novelId = await novel('R2N');
    final bookA = await book('R2B_SENTINEL_BOOK_A', novelId: novelId);
    final bookB = await book('R2B_SENTINEL_BOOK_B_NEW', novelId: novelId);
    final member = await card('M', novelId);
    final sid = (await api.createSession(
            mode: 'single',
            memberIds: [member],
            novelId: novelId,
            speakerStrategy: 'manual',
            worldbookIds: [bookA]))
        .id;

    // 首轮：卡带 worldbook_ids=[bookA] + character_book sentinel。
    await api.updateCard(member, {
      'worldbook_ids': [bookA],
      'character_book': {
        'entries': [
          {'uid': 1, 'keys': ['TRIGGER'], 'constant': true, 'content': 'R2B_SENTINEL_CHARBOOK'}
        ]
      },
    });
    failRoles = 1;
    await generate(sid, [member], operationId: 'r2b-op-1', coordinator: true);
    expect(await db.select(db.generationWorldbookSnapshots).get(), hasLength(1));

    // 编辑卡（建新的当前修订）+ 改挂载。
    await api.updateCard(member, {
      'description': 'R2B_NEW_DESC',
      'worldbook_ids': [bookB],
      'character_book': {
        'entries': [
          {'uid': 1, 'keys': ['TRIGGER'], 'constant': true, 'content': 'R2B_NEW_CHARBOOK'}
        ]
      },
    });
    await api.updateSessionWorldbookIds(sid, [bookB]);

    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = legacyChatApi(db);
    failRoles = 0;
    final results = await generate(sid, [member],
        operationId: 'r2b-op-1', directorRetry: true, skipUserSave: true, coordinator: true);
    expect(results.single.content, 'ROLE_REPLY_R2');

    final roleBody = jsonEncode(requests.last['messages']);
    // 恢复轮会话挂载用原快照（bookA sentinel 出现，bookB 不出现）。
    expect(roleBody, contains('R2B_SENTINEL_BOOK_A'));
    expect(roleBody, isNot(contains('R2B_SENTINEL_BOOK_B_NEW')));
    // 恢复后仍只有一份快照。
    expect(await db.select(db.generationWorldbookSnapshots).get(), hasLength(1));
  });
}
