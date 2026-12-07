// 剧场模式阶段 3 集成测试：C12 导演梗概检查点全链路（DB → 触发 → 压缩 →
// runtime.director 落库）。C11/C13 纯函数与端到端见 history_search_test /
// director_agent_test。
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/chat/director_memory.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'test_ids.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    await Engine.initForTesting();
    db = Engine.instance.db;
  });

  tearDown(() async {
    Engine.reset();
  });

  Future<String> createSession() async {
    final id = testId('s');
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: id,
          memberIds: const Value('["c1"]'),
          speakerStrategy: const Value('manual'),
          gameEngineConfig:
              const Value('{"director": {"enabled": true}, "director_agent_enabled": true}'),
        ));
    return id;
  }

  var msgSeq = 0;
  Future<void> seedMessages(String sid, int n) async {
    for (var i = 0; i < n; i++) {
      final seq = msgSeq++;
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'm_${sid}_$seq',
            sessionId: sid,
            role: i.isEven ? 'user' : 'assistant',
            content: Value('历史消息$seq'),
            characterId: Value(i.isEven ? null : 'c1'),
          ));
    }
  }

  test('C12：达到阈值触发压缩（mock → 规则兜底），水位落库', () async {
    final sid = await createSession();
    await seedMessages(sid, 12); // 12 - 0 ≥ 10 → 触发

    await compactDirectorMemory(db, sid, isMock: true);

    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    final runtime = decodeGameEngineColumn(row.gameEngineConfig)['runtime']
        as Map<String, dynamic>;
    final director = runtime['director'] as Map<String, dynamic>;
    expect(director['director_memory'], contains('（新增段落）'));
    expect(director['director_memory'], contains('历史消息')); // 公开流进入梗概
    expect(director['director_memory_watermark'], 12);
  });

  test('C12：未达阈值不写库', () async {
    final sid = await createSession();
    await seedMessages(sid, 9); // 9 < 10 → no-op

    await compactDirectorMemory(db, sid, isMock: true);

    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    final runtime = decodeGameEngineColumn(row.gameEngineConfig)['runtime']
        as Map<String, dynamic>;
    expect((runtime['director'] as Map?)?.containsKey('director_memory'),
        isFalse); // 缺省键不产生——水位也未推进
  });

  test('C12：二次压缩只吃水位之后的新增段（增量合并）', () async {
    final sid = await createSession();
    final startSeq = msgSeq;
    await seedMessages(sid, 10);
    await compactDirectorMemory(db, sid, isMock: true); // 水位 → 10

    // 再补 10 条 → 触发第二次压缩（旧梗概 + 新增段）
    await seedMessages(sid, 10);
    await compactDirectorMemory(db, sid, isMock: true);

    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    final director =
        (decodeGameEngineColumn(row.gameEngineConfig)['runtime']
            as Map<String, dynamic>)['director'] as Map<String, dynamic>;
    expect(director['director_memory_watermark'], 20);
    // 规则兜底：新增段（第二批）在前，旧梗概（第一批的压缩产物）随后
    expect(director['director_memory'],
        contains('历史消息${startSeq + 19}'));
    expect(director['director_memory'], contains('（此前梗概）'));
    expect(director['director_memory'], contains('历史消息$startSeq'));
  });

  test('C12：注入 complete 时走 LLM 路径（返回值直用），失败降级规则', () async {
    final sid = await createSession();
    await seedMessages(sid, 10);

    await compactDirectorMemory(db, sid, complete: (messages,
            {int maxTokens = 0, double temperature = 0}) async {
      expect(messages.first['content'], directorCheckpointSystemPrompt);
      return 'LLM 压缩后的梗概要点';
    });

    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    final director =
        (decodeGameEngineColumn(row.gameEngineConfig)['runtime']
            as Map<String, dynamic>)['director'] as Map<String, dynamic>;
    expect(director['director_memory'], 'LLM 压缩后的梗概要点');

    // 失败降级：complete 抛错 → 规则兜底，绝不抛出
    await seedMessages(sid, 10); // 水位 10 → 20 触发
    await compactDirectorMemory(db, sid, complete: (messages,
        {int maxTokens = 0, double temperature = 0}) async {
      throw Exception('LLM 挂了');
    });
    final row2 = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    final director2 =
        (decodeGameEngineColumn(row2.gameEngineConfig)['runtime']
            as Map<String, dynamic>)['director'] as Map<String, dynamic>;
    expect(director2['director_memory'], contains('（新增段落）'));
  });

  test('C12：导演未启用（director_agent_enabled 缺失）静默 no-op', () async {
    final id = testId('s');
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: id,
          memberIds: const Value('["c1"]'),
          speakerStrategy: const Value('manual'),
        ));
    await seedMessages(id, 12);
    await compactDirectorMemory(db, id, isMock: true);
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(id)))
        .getSingle();
    expect(row.gameEngineConfig, isNull);
  });
}
