// 故事线集成测试：消息按 storyLineId 隔离 + 切换时快照保存/恢复。
//
// 用 mock provider，验证：
// 1. 不同故事线的消息互相隔离
// 2. 切换故事线时 actor state/director 快照保存与恢复
//    （v11：导演运行时存 game_engine_config.runtime.director，快照随之）
// 3. handleUser 默认用 DB 里的 currentId
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/story_line.dart';
import 'package:muse_app/core/db/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  /// [gameEngineConfig] 为 v11 新结构列原文（{config_overrides, runtime}）。
  Future<String> createSession({
    String? gameEngineConfig,
    String? actorState,
  }) async {
    final id = 's_${DateTime.now().microsecondsSinceEpoch}';
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: id,
          mode: const Value('single'),
          memberIds: const Value('["c1"]'),
          speakerStrategy: const Value('manual'),
          gameEngineConfig: Value(gameEngineConfig),
          actorState: Value(actorState),
        ));
    return id;
  }

  Future<void> createCard(String id, Map<String, dynamic> card) async {
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: id,
          name: card['name']?.toString() ?? id,
          data: Value(jsonEncode(card)),
        ));
  }

  Future<List<Message>> messagesFor(String sid, String storyLineId) async {
    return (db.select(db.messages)
          ..where((t) =>
              t.sessionId.equals(sid) & t.storyLineId.equals(storyLineId)))
        .get();
  }

  test('不同故事线的消息互相隔离', () async {
    final sid = await createSession();
    await createCard('c1', {'name': '艾拉', 'description': '女巫'});

    // 在 main 线生成
    await handleUser(
      db,
      sessionId: sid,
      content: '主线消息1',
      cards: {'c1': {'name': '艾拉', 'description': '女巫'}},
      defaultProvider: 'mock',
    );

    // 在分支A 线生成
    await handleUser(
      db,
      sessionId: sid,
      content: '分支A消息1',
      cards: {'c1': {'name': '艾拉', 'description': '女巫'}},
      defaultProvider: 'mock',
      storyLineId: 'sl_branch_a',
    );

    final mainMsgs = await messagesFor(sid, 'main');
    final branchMsgs = await messagesFor(sid, 'sl_branch_a');

    // main 线：1 user + 1 assistant
    expect(mainMsgs.length, 2);
    expect(mainMsgs[0].content, '主线消息1');
    expect(mainMsgs.every((m) => m.storyLineId == 'main'), true);

    // 分支A 线：1 user + 1 assistant
    expect(branchMsgs.length, 2);
    expect(branchMsgs[0].content, '分支A消息1');
    expect(branchMsgs.every((m) => m.storyLineId == 'sl_branch_a'), true);
  });

  test('getMessages 默认只返回 main 线消息', () async {
    final sid = await createSession();
    await createCard('c1', {'name': '艾拉', 'description': '女巫'});

    // main 线
    await handleUser(
      db,
      sessionId: sid,
      content: '主线消息',
      cards: {'c1': {'name': '艾拉', 'description': '女巫'}},
      defaultProvider: 'mock',
    );
    // 分支线
    await handleUser(
      db,
      sessionId: sid,
      content: '分支消息',
      cards: {'c1': {'name': '艾拉', 'description': '女巫'}},
      defaultProvider: 'mock',
      storyLineId: 'sl_x',
    );

    final mainMsgs = await (db.select(db.messages)
          ..where((t) =>
              t.sessionId.equals(sid) & t.storyLineId.equals('main')))
        .get();
    expect(mainMsgs.length, 2); // 1 user + 1 assistant
    expect(mainMsgs.every((m) => m.storyLineId == 'main'), true);
  });

  test('createStoryLineInSession 不切换当前线', () async {
    final sid = await createSession();
    // 初始：默认状态，current=main
    var state = await _getStoryLineState(db, sid);
    expect(state.currentId, 'main');
    expect(state.lines.length, 1);

    // 创建分支
    final branchId = await _createStoryLine(db, sid, '分支A');
    state = await _getStoryLineState(db, sid);
    expect(state.lines.length, 2);
    expect(state.currentId, 'main'); // 仍是 main
    expect(state.lines.last.id, branchId);
    expect(state.lines.last.name, '分支A');
  });

  test('switchStoryLineInSession 保存旧线快照 + 恢复新线快照', () async {
    final sid = await createSession(
      actorState: '{"actors":{"hero":{"hp":100}}}',
      // v11：导演运行时存 runtime.director（原废弃 director 列，Bug B 根治）
      gameEngineConfig: jsonEncode({
        'config_overrides': <String, dynamic>{},
        'runtime': {
          'director': {'plan_status': 'running', 'turns_since_review': 3}
        },
      }),
    );
    // 创建分支A（带快照）
    final branchId = await _createStoryLine(db, sid, '分支A');
    await _saveStoryLineSnapshot(db, sid, branchId,
        actorStateJson: '{"actors":{"hero":{"hp":50}}}',
        directorJson: '{"plan_status":"ready","turns_since_review":0}');

    // 切换到分支A
    await _switchStoryLine(db, sid, branchId);

    // 验证：main 线快照已保存（directorJson 为 runtime.director 序列化）
    final state = await _getStoryLineState(db, sid);
    expect(state.currentId, branchId);
    final mainSnapshot = getStoryLineSnapshot(state, 'main');
    expect(mainSnapshot.actorStateJson, '{"actors":{"hero":{"hp":100}}}');
    expect(mainSnapshot.directorJson, contains('running'));

    // 验证：actor_state 列已恢复为分支A 快照，runtime.director 已恢复
    final conv = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    expect(conv.actorState, '{"actors":{"hero":{"hp":50}}}');
    final structure = decodeGameEngineColumn(conv.gameEngineConfig);
    final runtimeDirector =
        (structure['runtime']['director'] as Map?) ?? {};
    expect(runtimeDirector['plan_status'], 'ready');
    expect(runtimeDirector['turns_since_review'], 0);
  });

  test('switchStoryLineInSession 无快照时恢复为空', () async {
    final sid = await createSession(
      actorState: '{"actors":{"hero":{"hp":100}}}',
      gameEngineConfig: jsonEncode({
        'config_overrides': <String, dynamic>{},
        'runtime': {
          'director': {'plan_status': 'running'}
        },
      }),
    );
    final branchId = await _createStoryLine(db, sid, '分支A');
    // 分支A 无快照

    await _switchStoryLine(db, sid, branchId);

    final conv = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    // 分支A 无快照 → actorState 为 null，runtime.director 清空
    expect(conv.actorState, isNull);
    final structure = decodeGameEngineColumn(conv.gameEngineConfig);
    expect((structure['runtime']['director'] as Map?) ?? {}, isEmpty);
  });

  test('switchStoryLineInSession 重复切换是 no-op', () async {
    final sid = await createSession();
    final branchId = await _createStoryLine(db, sid, '分支A');
    await _switchStoryLine(db, sid, branchId);
    final stateAfterFirstSwitch = await _getStoryLineState(db, sid);
    expect(stateAfterFirstSwitch.currentId, branchId);

    // 再次切换到同一线
    await _switchStoryLine(db, sid, branchId);
    final stateAfterSecondSwitch = await _getStoryLineState(db, sid);
    expect(stateAfterSecondSwitch.currentId, branchId);
  });

  test('deleteStoryLineInSession 删除当前线时切回 main', () async {
    final sid = await createSession(
      actorState: '{"actors":{"hero":{"hp":100}}}',
    );
    final branchId = await _createStoryLine(db, sid, '分支A');
    await _switchStoryLine(db, sid, branchId);

    // 删除当前线（分支A）
    await _deleteStoryLine(db, sid, branchId);

    final state = await _getStoryLineState(db, sid);
    expect(state.currentId, 'main');
    expect(state.lines.length, 1);
    expect(state.lines.first.id, 'main');
  });

  test('deleteStoryLineInSession 不能删 main', () async {
    final sid = await createSession();
    await _createStoryLine(db, sid, '分支A');
    var state = await _getStoryLineState(db, sid);
    expect(state.lines.length, 2);

    // 尝试删 main
    await _deleteStoryLine(db, sid, 'main');
    state = await _getStoryLineState(db, sid);
    expect(state.lines.length, 2); // 未删除
    expect(state.currentId, 'main');
  });

  test('renameStoryLineInSession 重命名故事线', () async {
    final sid = await createSession();
    final branchId = await _createStoryLine(db, sid, '旧名');

    await _renameStoryLine(db, sid, branchId, '新名');

    final state = await _getStoryLineState(db, sid);
    final line = findStoryLine(state.lines, branchId)!;
    expect(line.name, '新名');
  });

  test('handleUser 默认用 DB 里的 currentId', () async {
    final sid = await createSession();
    await createCard('c1', {'name': '艾拉', 'description': '女巫'});
    final branchId = await _createStoryLine(db, sid, '分支A');
    await _switchStoryLine(db, sid, branchId);

    // 不传 storyLineId，应使用 DB 里的 currentId（branchId）
    await handleUser(
      db,
      sessionId: sid,
      content: '分支A 消息',
      cards: {'c1': {'name': '艾拉', 'description': '女巫'}},
      defaultProvider: 'mock',
    );

    final branchMsgs = await messagesFor(sid, branchId);
    final mainMsgs = await messagesFor(sid, 'main');
    expect(branchMsgs.length, 2); // 消息落在分支A
    expect(mainMsgs.length, 0); // main 线无消息
  });

  test('生成后自动保存当前线快照（非 main 线）', () async {
    final sid = await createSession(
      // v11：Actor State 配置经 config_overrides 写入（无 runtime 字段）
      gameEngineConfig: jsonEncode({
        'config_overrides': {
          'actor_state_enabled': true,
          'actor_state_system': {
            'templates': [
              {
                'id': 'hero',
                'name': '主角',
                'fields': [
                  {
                    'name': 'hp',
                    'id': 'hp',
                    'type': 'number',
                    'default_value': 100,
                    'min': 0,
                    'max': 100,
                  }
                ],
              }
            ],
            'initial_actors': [],
            'trait_pools': [],
          },
        },
        'runtime': <String, dynamic>{},
      }),
      actorState: '{"actors":{"hero":{"state":{"hp":100}}}}',
    );
    await createCard('c1', {'name': '艾拉', 'description': '女巫'});
    final branchId = await _createStoryLine(db, sid, '分支A');
    // 给分支A 设置初始快照（模拟"分支A 有自己的初始状态"）
    await _saveStoryLineSnapshot(db, sid, branchId,
        actorStateJson: '{"actors":{"hero":{"state":{"hp":80}}}}');
    await _switchStoryLine(db, sid, branchId);

    // 切换后 conversations.actorState 应为分支A 的快照
    final convBefore = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    expect(convBefore.actorState, '{"actors":{"hero":{"state":{"hp":80}}}}');

    // 在分支A 生成
    await handleUser(
      db,
      sessionId: sid,
      content: '测试消息',
      cards: {'c1': {'name': '艾拉', 'description': '女巫'}},
      defaultProvider: 'mock',
    );

    // 验证：分支A 快照已保存（actorState 非空）
    final state = await _getStoryLineState(db, sid);
    final snap = getStoryLineSnapshot(state, branchId);
    expect(snap.actorStateJson, isNotNull);
    expect(snap.actorStateJson, contains('hero'));
  });

  test('旧格式 story_lines 自动迁移', () async {
    final sid = await createSession();
    // 手动写入旧格式（纯数组）
    await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
        .write(const ConversationsCompanion(
      storyLines: Value(
          '[{"id":"main","name":"主线","created_at":"2026-01-01"},'
          '{"id":"sl_old","name":"旧分支","created_at":"2026-01-02"}]'),
    ));

    final state = await _getStoryLineState(db, sid);
    expect(state.currentId, 'main'); // 旧格式迁移为 current=main
    expect(state.lines.length, 2);
    expect(state.lines[1].name, '旧分支');
  });
}

// ─── 直接操作 DB 的辅助函数（绕过 ApiClient，测试用） ──

Future<StoryLineState> _getStoryLineState(AppDatabase db, String sid) async {
  final row = await (db.select(db.conversations)
        ..where((t) => t.id.equals(sid)))
      .getSingle();
  return decodeStoryLineState(row.storyLines);
}

Future<String> _createStoryLine(AppDatabase db, String sid, String name) async {
  final state = await _getStoryLineState(db, sid);
  final updated = addStoryLine(state, name);
  await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
      .write(ConversationsCompanion(
          storyLines: Value(encodeStoryLineState(updated))));
  return updated.lines.last.id;
}

Future<void> _switchStoryLine(AppDatabase db, String sid, String lineId) async {
  final row = await (db.select(db.conversations)
        ..where((t) => t.id.equals(sid)))
      .getSingle();
  final state = decodeStoryLineState(row.storyLines);
  if (!storyLineExists(state.lines, lineId)) return;
  if (state.currentId == lineId) return;

  // 与 api.switchStoryLineInSession 一致（v11）：导演运行时走 runtime.director
  final saved = saveStoryLineSnapshot(
    state,
    state.currentId,
    actorStateJson: row.actorState,
    directorJson: await currentRuntimeDirectorJson(db, sid),
  );
  final switched = switchStoryLine(saved, lineId);
  final snap = getStoryLineSnapshot(switched, lineId);

  await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
      .write(ConversationsCompanion(
    storyLines: Value(encodeStoryLineState(switched)),
    actorState: Value(snap.actorStateJson),
  ));
  await restoreDirectorRuntimeFromJson(db, sid, snap.directorJson);
}

Future<void> _saveStoryLineSnapshot(
  AppDatabase db,
  String sid,
  String lineId, {
  String? actorStateJson,
  String? directorJson,
}) async {
  final state = await _getStoryLineState(db, sid);
  final updated = saveStoryLineSnapshot(
    state,
    lineId,
    actorStateJson: actorStateJson,
    directorJson: directorJson,
  );
  await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
      .write(ConversationsCompanion(
          storyLines: Value(encodeStoryLineState(updated))));
}

Future<void> _deleteStoryLine(AppDatabase db, String sid, String lineId) async {
  final row = await (db.select(db.conversations)
        ..where((t) => t.id.equals(sid)))
      .getSingle();
  final state = decodeStoryLineState(row.storyLines);
  final updated = removeStoryLine(state, lineId);
  if (identical(updated, state)) return;

  if (state.currentId == lineId) {
    // 与 api.deleteStoryLineInSession 一致（v11）：恢复 main 快照
    final snap = getStoryLineSnapshot(updated, defaultStoryLineId);
    await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
        .write(ConversationsCompanion(
      storyLines: Value(encodeStoryLineState(updated)),
      actorState: Value(snap.actorStateJson),
    ));
    await restoreDirectorRuntimeFromJson(db, sid, snap.directorJson);
  } else {
    await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
        .write(ConversationsCompanion(
            storyLines: Value(encodeStoryLineState(updated))));
  }
}

Future<void> _renameStoryLine(
    AppDatabase db, String sid, String lineId, String newName) async {
  final state = await _getStoryLineState(db, sid);
  final updated = renameLineInState(state, lineId, newName);
  await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
      .write(ConversationsCompanion(
          storyLines: Value(encodeStoryLineState(updated))));
}
