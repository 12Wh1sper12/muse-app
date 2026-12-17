// 状态随楼层走：每条消息的每个版本存一份提交后的状态快照；重新生成从目标之前
// 那一层开始，滑版本和删消息后状态跟着有效历史的最后一条走。
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/core/state/story_variables.dart';
import 'package:muse_app/core/state_snapshot.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';

class _MemoryKeys implements KeyStoreBackend {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

// The mock model repeats the last prompt message: here the card's
// post-history instructions, with their macros expanded.
const _count = {
  'name': 'Aria',
  'post_history_instructions': '第{{incvar::回合}}回合',
};
const _jump = {
  'name': 'Aria',
  'post_history_instructions': '跳{{addvar::回合::5}}{{getvar::回合}}',
};

void main() {
  late AppDatabase db;
  late ApiClient api;
  late String sid;

  setUp(() async {
    // Each coordinated turn opens a working-copy database of its own.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    KeyStore.setBackendsForTesting(
        secret: _MemoryKeys(), preferences: _MemoryKeys());
    db = (await Engine.initForTesting()).db;
    api = ApiClient.forDatabase(db, strictSessionAllowed: (_) => false);
    sid = 's-${DateTime.now().microsecondsSinceEpoch}';
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
        id: sid,
        memberIds: const Value('["c1"]'),
        speakerStrategy: const Value('manual')));
  });
  tearDown(() {
    Engine.reset();
    KeyStore.resetBackendsForTesting();
  });

  Future<Object?> round() async {
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    final state = row.actorState == null ? null : jsonDecode(row.actorState!);
    return storyVariablesIn(state)['回合'];
  }

  Future<String> turn(Map<String, dynamic> card,
      {required bool coordinated, String? version, bool extend = false}) async {
    final results = await handleUser(db,
        sessionId: sid,
        content: version == null ? '你好' : '',
        cards: {'c1': card},
        defaultProvider: 'mock',
        replyToMessageId: version,
        extendMessage: extend,
        skipUserSave: version != null,
        speakerOverride: version == null ? null : 'c1',
        onlySpeakerId: version == null ? null : 'c1',
        turnCoordinator: coordinated
            ? TurnCoordinator(repository: TurnRepository(db), ownerId: 'test')
            : null);
    return results.single.content;
  }

  Future<Message> lastReply() async => (await (db.select(db.messages)
        ..where((t) =>
            t.sessionId.equals(sid) &
            t.role.equals('assistant') &
            t.isSelected.equals(true) &
            t.variant.isNull())
        // Times are stored to the second; two replies of one second are
        // told apart by the order they were saved in.
        ..orderBy([
          (t) => OrderingTerm.desc(t.createdAt),
          (_) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
        ])
        ..limit(1))
      .getSingle());

  test('regenerating starts from the floor before the reply', () async {
    await turn(_count, coordinated: true);
    expect(await turn(_count, coordinated: true), contains('第2回合'));
    expect(await round(), 2);

    final first = await lastReply();
    expect(await turn(_count, coordinated: true, version: first.id),
        contains('第2回合'));
    expect(await round(), 2);
  });

  test('switching versions and deleting follow the last message', () async {
    await turn(_count, coordinated: true);
    await turn(_count, coordinated: true);
    final original = await lastReply();
    expect(await turn(_jump, coordinated: true, version: original.id),
        contains('跳6'));
    expect(await round(), 6);
    final jumped = await lastReply();
    final group = jumped.groupId!;

    await api.selectMessageVersion(sid, group, original.id);
    expect(await round(), 2);
    await api.selectMessageVersion(sid, group, jumped.id);
    expect(await round(), 6);

    // The player's message carries no snapshot of its own: the floor before
    // it, the first reply, decides.
    await api.deleteMessage(sid, jumped.id);
    await api.deleteMessage(sid, original.id);
    expect(await round(), 1);
  });

  test('continuing a reply keeps what the reply already did', () async {
    await turn(_count, coordinated: true);
    final reply = await lastReply();
    await turn(_jump, coordinated: true, version: reply.id, extend: true);
    expect(await round(), 6);
  });

  test('the direct path saves snapshots, too', () async {
    await turn(_count, coordinated: false);
    await turn(_count, coordinated: false);
    expect(await round(), 2);
    await api.deleteMessage(sid, (await lastReply()).id);
    expect(await round(), 1);
  });

  test('history from before snapshots keeps the current state', () async {
    Future<void> insert(String id, String role, int second) =>
        db.into(db.messages).insert(MessagesCompanion.insert(
            id: id,
            sessionId: sid,
            role: role,
            content: Value(id),
            createdAt: Value(DateTime.utc(2026, 1, 1, 0, 0, second))));
    await insert('u1', 'user', 1);
    await insert('a1', 'assistant', 2);
    await db.customStatement(
        'UPDATE conversations SET actor_state = ? '
        'WHERE id = ?',
        ['{"keep":true}', sid]);
    await api.deleteMessage(sid, 'a1');
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    expect(row.actorState, '{"keep":true}');
  });

  test('snapshots stay out of traces and survive a backup', () async {
    await turn(_count, coordinated: true);
    final user = await (db.select(db.messages)
          ..where((t) => t.sessionId.equals(sid) & t.role.equals('user')))
        .getSingle();
    expect(await api.getTrace(sid, user.id), isNull);
    final reply = await lastReply();
    expect(stateSnapshotOf(reply), isNotNull);
    expect((await api.getTrace(sid, reply.id))?.toJson(),
        isNot(contains(stateSnapshotKey)));

    await api.importAll(await api.exportAll());
    final restored = await (db.select(db.messages)
          ..where((t) => t.id.equals(reply.id)))
        .getSingle();
    expect(stateSnapshotOf(restored)?.state, stateSnapshotOf(reply)?.state);
  });
}
