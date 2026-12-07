// 消息分支测试：重新生成创建新版本、旧版本取消选中、getMessages 过滤。
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    await Engine.initForTesting();
    db = Engine.instance.db;
    for (final id in ['c1', 'c2']) {
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: id, name: id, data: Value(jsonEncode({'name': id}))));
    }
  });

  tearDown(() async {
    Engine.reset();
  });

  Future<String> sameSecondConversation() async {
    final api = ApiClient();
    final card = await api.createCard({'name': 'Same second'});
    final conv = await api
        .createSession(mode: 'single', memberIds: [card['id'] as String]);
    final at = DateTime.utc(2026, 10, 16, 1, 2, 3);
    // Reverse lexical IDs ensure that sorting by ID cannot disguise this bug.
    for (final id in ['z-user', 'y-first', 'x-second', 'w-next']) {
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: id,
          sessionId: conv.id,
          role: id == 'z-user' ? 'user' : 'assistant',
          characterId: Value(id == 'z-user' ? null : card['id'] as String),
          content: Value(id),
          createdAt: Value(at)));
    }
    return conv.id;
  }

  test(
      'same-second latest window keeps insertion order and selects newest rows',
      () async {
    final sid = await sameSecondConversation();
    final api = ApiClient();
    Future<List<String?>> ids({int? limit, int offset = 0}) async =>
        (await api.getMessages(sid, limit: limit, offset: offset))
            .map((m) => m.messageId)
            .toList();
    expect(await ids(), ['z-user', 'y-first', 'x-second', 'w-next']);
    expect(await ids(limit: 100), await ids());
    expect(await ids(limit: 2), ['x-second', 'w-next']);
    expect(await ids(limit: 2, offset: 1), ['y-first', 'x-second']);
  });

  test('same-second display order survives backup round trip', () async {
    final sid = await sameSecondConversation();
    final api = ApiClient();
    final before = (await api.getMessages(sid, limit: 100))
        .map((m) => m.messageId)
        .toList();
    await api.importAll(await api.exportAll());
    expect((await api.getMessages(sid, limit: 100)).map((m) => m.messageId),
        before);
    expect(before, ['z-user', 'y-first', 'x-second', 'w-next']);
  });

  test('重新生成：新版本复用 group，旧版本取消选中', () async {
    final api = ApiClient();
    final conv =
        await api.createSession(mode: 'single', memberIds: const ['c1']);
    // 直接插两条带 group 的消息
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'm1',
        sessionId: conv.id,
        role: 'assistant',
        content: const Value('v1 内容'),
        groupId: const Value('g1'),
        version: const Value(0),
        isSelected: const Value(true)));
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'm2',
        sessionId: conv.id,
        role: 'assistant',
        content: const Value('v2 内容'),
        groupId: const Value('g1'),
        version: const Value(1),
        isSelected: const Value(false)));

    // getMessages 只返回选中的 v1
    final msgs = await api.getMessages(conv.id);
    expect(msgs.length, 1);
    expect(msgs.first.content, 'v1 内容');

    // 切换到 v2
    await api.selectMessageVersion(conv.id, 'g1', 'm2');
    final msgs2 = await api.getMessages(conv.id);
    expect(msgs2.length, 1);
    expect(msgs2.first.content, 'v2 内容');

    // getMessageVersions 返回全部版本
    final versions = await api.getMessageVersions(conv.id, 'g1');
    expect(versions.length, 2);
  });

  test('无 group 的独立消息全部保留', () async {
    final api = ApiClient();
    final conv =
        await api.createSession(mode: 'single', memberIds: const ['c1']);
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'u1',
        sessionId: conv.id,
        role: 'user',
        content: const Value('你好')));
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'a1',
        sessionId: conv.id,
        role: 'assistant',
        content: const Value('回复')));

    final msgs = await api.getMessages(conv.id);
    expect(msgs.length, 2);
  });

  test('A10 分页先过滤版本：旧选中版本不因较新的未选版本占满窗口而丢失', () async {
    final api = ApiClient();
    final conv =
        await api.createSession(mode: 'single', memberIds: const ['c1']);
    final base = DateTime.utc(2026, 10, 16, 1, 2, 3);
    for (var version = 0; version < 6; version++) {
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'a10-version-$version',
          sessionId: conv.id,
          role: 'assistant',
          content: Value('VERSION_$version'),
          groupId: const Value('a10-group'),
          version: Value(version),
          isSelected: Value(version == 0),
          createdAt: Value(base.add(Duration(seconds: version)))));
    }

    final messages = await api.getMessages(conv.id, limit: 2);
    expect(messages.map((message) => message.content), ['VERSION_0']);
  });

  test('A10 同时间戳按 rowid 在有效版本集上分页，旁路未选版本不占 offset', () async {
    final api = ApiClient();
    final conv =
        await api.createSession(mode: 'single', memberIds: const ['c1']);
    final at = DateTime.utc(2026, 10, 16, 1, 2, 3);
    Future<void> insert(String id, String content, String? groupId,
        bool selected, int version) async {
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: id,
          sessionId: conv.id,
          role: content.startsWith('USER') ? 'user' : 'assistant',
          content: Value(content),
          groupId: Value(groupId),
          version: Value(version),
          isSelected: Value(selected),
          createdAt: Value(at)));
    }

    await insert('a10-user-before', 'USER_BEFORE', null, true, 0);
    await insert('a10-old', 'OLD_UNSELECTED', 'a10-same-second', false, 0);
    await insert('a10-selected', 'SELECTED', 'a10-same-second', true, 1);
    await insert('a10-user-after', 'USER_AFTER', null, true, 0);

    final messages = await api.getMessages(conv.id, limit: 2, offset: 1);
    expect(
        messages.map((message) => message.content), ['SELECTED', 'USER_AFTER']);
  });

  test('消息操作拒绝跨会话与跨故事线，并保持版本作用域', () async {
    final api = ApiClient();
    final a = await api.createSession(mode: 'single', memberIds: const ['c1']);
    final b = await api.createSession(mode: 'single', memberIds: const ['c2']);
    final lineA = await api.createStoryLineInSession(a.id, 'Line A');
    final lineB = await api.createStoryLineInSession(a.id, 'Line B');
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'scoped-a',
        sessionId: a.id,
        role: 'assistant',
        content: const Value('原内容'),
        provenance: Value(jsonEncode({'model': 'test-model'})),
        groupId: const Value('scoped-group'),
        storyLineId: Value(lineA)));
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'scoped-b',
        sessionId: a.id,
        role: 'assistant',
        content: const Value('另一条线'),
        groupId: const Value('scoped-group-b'),
        storyLineId: Value(lineB)));
    expect(await api.getTrace(b.id, 'scoped-a'), null);
    await api.editMessage(b.id, 'scoped-a', '不应改动');
    await api.deleteMessage(b.id, 'scoped-a');
    final unchanged = await (db.select(db.messages)
          ..where((t) => t.id.equals('scoped-a')))
        .getSingle();
    expect(unchanged.content, '原内容');
    expect(() => api.regenerateMessage(b.id, 'scoped-a'), throwsException);
    // Regeneration must carry an explicit story line scope, otherwise a
    // message from a branch is indistinguishable from a main-line message.
    await api.regenerateMessage(a.id, 'scoped-a', storyLineId: lineA);
    final regenerated = await (db.select(db.messages)
          ..where((t) => t.id.equals('scoped-a')))
        .getSingle();
    expect(regenerated.isSelected, isFalse);
    expect(await api.getMessageVersions(a.id, 'scoped-group-b'), isEmpty);
    expect(
        () => api.selectMessageVersion(a.id, 'scoped-group-b', 'scoped-b',
            storyLineId: 'main'),
        throwsException);
  });

  // ─── C3：getGroupInfos 批量分支信息 ─────────────────────────────────────

  /// 插入一条带分支字段的消息（测试辅助）。
  Future<void> insertMsg(AppDatabase db, String sid,
      {required String id,
      required String groupId,
      required int version,
      required bool selected}) {
    return db.into(db.messages).insert(MessagesCompanion.insert(
        id: id,
        sessionId: sid,
        role: 'assistant',
        content: Value('$id 内容'),
        groupId: Value(groupId),
        version: Value(version),
        isSelected: Value(selected)));
  }

  test('getGroupInfos：批量返回分支信息，单版本/不存在的不出现', () async {
    final api = ApiClient();
    final conv =
        await api.createSession(mode: 'single', memberIds: const ['c1']);
    // g1：2 版本，选中第 0 版
    await insertMsg(db, conv.id,
        id: 'g1v0', groupId: 'g1', version: 0, selected: true);
    await insertMsg(db, conv.id,
        id: 'g1v1', groupId: 'g1', version: 1, selected: false);
    // g2：3 版本，选中中间（version=1 → index 1）
    await insertMsg(db, conv.id,
        id: 'g2v0', groupId: 'g2', version: 0, selected: false);
    await insertMsg(db, conv.id,
        id: 'g2v1', groupId: 'g2', version: 1, selected: true);
    await insertMsg(db, conv.id,
        id: 'g2v2', groupId: 'g2', version: 2, selected: false);
    // g3：单版本，不算分支
    await insertMsg(db, conv.id,
        id: 'g3v0', groupId: 'g3', version: 0, selected: true);

    final infos =
        await api.getGroupInfos(conv.id, ['g1', 'g2', 'g3', 'g-missing']);
    expect(infos.length, 2);
    expect(infos['g1'], (count: 2, index: 0));
    expect(infos['g2'], (count: 3, index: 1));
    expect(infos.containsKey('g3'), false);
    expect(infos.containsKey('g-missing'), false);
  });

  test('getGroupInfos：乱序版本仍按 version 排序定索引', () async {
    final api = ApiClient();
    final conv =
        await api.createSession(mode: 'single', memberIds: const ['c1']);
    // 故意乱序插入（version 2 → 0 → 1）；选中的是 version=2——它最先插入，
    // 但按 version 排序后位于 index 2（验证不按插入顺序定索引）
    await insertMsg(db, conv.id,
        id: 'gv2', groupId: 'g', version: 2, selected: true);
    await insertMsg(db, conv.id,
        id: 'gv0', groupId: 'g', version: 0, selected: false);
    await insertMsg(db, conv.id,
        id: 'gv1', groupId: 'g', version: 1, selected: false);

    final infos = await api.getGroupInfos(conv.id, ['g']);
    expect(infos['g'], (count: 3, index: 2));
  });

  test('getGroupInfos：空列表返回空 Map；与单查 getGroupInfo 一致', () async {
    final api = ApiClient();
    final conv =
        await api.createSession(mode: 'single', memberIds: const ['c1']);
    expect(await api.getGroupInfos(conv.id, []), isEmpty);
    await insertMsg(db, conv.id,
        id: 'h0', groupId: 'h', version: 0, selected: false);
    await insertMsg(db, conv.id,
        id: 'h1', groupId: 'h', version: 1, selected: true);

    final batch = await api.getGroupInfos(conv.id, ['h']);
    final single = await api.getGroupInfo(conv.id, 'h');
    expect(single == null, isFalse); // 不用 isNotNull：与 drift 同名冲突
    expect(batch['h'], single);
  });
}
