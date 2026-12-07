// drift 数据库冒烟测试：建表、增删改查、迁移链。
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/db/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('建会话（含 R1 世界书/game_engine_config 字段）', () async {
    const id = 'conv1';
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: id,
          worldbook: const Value('[{"keys":["城堡"],"content":"城堡设定"}]'),
          // v11：导演配置存 game_engine_config（config_overrides + runtime）
          gameEngineConfig: const Value(
              '{"config_overrides":{"director":{"enabled":true,"director_content":"让冲突升级"}},"runtime":{}}'),
        ));

    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(id)))
        .getSingle();

    expect(row.id, 'conv1');
    expect(row.mode, 'single');
    expect(row.worldbook, contains('城堡设定'));
    expect(row.gameEngineConfig, contains('让冲突升级'));
    expect(row.worldbookState, isNull);
  });

  test('消息分支：同一 groupId 多个版本，is_selected 标记', () async {
    await db.into(db.conversations).insert(
        ConversationsCompanion.insert(id: 'c1'));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm1',
          sessionId: 'c1',
          role: 'assistant',
          characterId: const Value('char1'),
          content: const Value('v1 内容'),
          groupId: const Value('g1'),
          version: const Value(0),
          isSelected: const Value(true),
        ));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm2',
          sessionId: 'c1',
          role: 'assistant',
          characterId: const Value('char1'),
          content: const Value('v2 内容'),
          groupId: const Value('g1'),
          version: const Value(1),
          isSelected: const Value(false),
        ));

    final versions = await (db.select(db.messages)
          ..where((t) => t.groupId.equals('g1'))
          ..orderBy([
            (t) => OrderingTerm.asc(t.version),
          ]))
        .get();

    expect(versions.length, 2);
    expect(versions[0].content, 'v1 内容');
    expect(versions[1].version, 1);
  });

  test('记忆：会话/角色作用域 + 版本链字段', () async {
    await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: 'mem1',
          sessionId: 's1',
          characterId: const Value('char1'),
          content: const Value('assistant: 我是艾拉'),
          embedding: const Value('[0.1,0.2]'),
        ));

    final row = await (db.select(db.memories)
          ..where((t) => t.id.equals('mem1')))
        .getSingle();

    expect(row.characterId, 'char1');
    expect(row.isSuperseded, isFalse);
    expect(row.importance, 0.0);
  });

  test('角色卡：JSON 全文存取', () async {
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: 'card1',
          name: '艾拉',
          data: const Value('{"name":"艾拉","description":"女巫"}'),
        ));

    final row = await (db.select(db.characterCards)
          ..where((t) => t.id.equals('card1')))
        .getSingle();

    expect(row.name, '艾拉');
    expect(row.data, contains('女巫'));
  });
}
