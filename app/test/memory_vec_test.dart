// memory_vec.dart 对照测试：重要度 + 摄入/检索/版本链/跨会话去重。
//
// 重要度基准由 Python app.memory_vec._importance 实测生成（2026-08-03）。
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/memory_vec.dart';

void main() {
  late AppDatabase db;
  final embedder = LocalHashEmbedder();

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  group('importance 三维打分', () {
    test('情感词 → emotional', () {
      final r = importance('assistant: 我恨那个敌人');
      expect(r.emotional, closeTo(0.333, 0.001));
      expect(r.plot, 0.0);
      expect(r.factual, 0.0);
    });

    test('事实词 → factual', () {
      final r = importance('user: 我是艾拉，森林的女巫');
      expect(r.factual, closeTo(0.333, 0.001));
      expect(r.emotional, 0.0);
    });

    test('情节词 → plot', () {
      final r = importance('assistant: 我们决定去找城堡');
      expect(r.plot, closeTo(1.0, 0.001));
      expect(r.emotional, 0.0);
      expect(r.factual, 0.0);
    });
  });

  group('ingest + retrieve', () {
    test('摄入后同会话检索命中', () async {
      await ingest(db, 's1', [
        {'role': 'assistant', 'content': '我是艾拉，森林的女巫', 'character_id': 'c1'},
      ], embedder);

      final rows = await retrieve(db, 's1', '艾拉是谁', embedder);
      expect(rows.length, 1);
      expect(rows.first.content, contains('艾拉'));
      expect(rows.first.content, isNot(contains(':')), // T0-3: 摄入不再带 role: 前缀
          reason: 'content should be pure text');
      expect(rows.first.characterId, 'c1');
      expect(rows.first.isSuperseded, isFalse);
    });

    test('T0-3: 摄入/检索向量空间对称', () async {
      await ingest(db, 's1', [
        {'role': 'assistant', 'content': '我是艾拉，森林的女巫', 'character_id': 'c1'},
      ], embedder);
      // 存储与查询同为无前缀文本，命中应更稳
      final hit = await retrieve(db, 's1', '我是艾拉', embedder);
      expect(hit.length, 1);
      expect(hit.first.content, '我是艾拉，森林的女巫');
    });

    test('不相关查询不命中（阈值过滤）', () async {
      await ingest(db, 's1', [
        {'role': 'assistant', 'content': '我恨那个敌人', 'character_id': 'c1'},
      ], embedder);

      final rows = await retrieve(db, 's1', '今天天气怎么样', embedder);
      expect(rows, isEmpty);
    });

    test('formatMemories 格式（T0-3 起记忆为纯内容，不再带说话人前缀）', () async {
      await ingest(db, 's1', [
        {'role': 'assistant', 'content': '我是艾拉，森林的女巫', 'character_id': 'c1'},
      ], embedder);
      final rows = await retrieve(db, 's1', '艾拉是谁', embedder);
      final fmt = formatMemories(rows);
      expect(fmt, startsWith('- 我是艾拉，森林的女巫 (importance '));
      expect(fmt, contains(')'));
    });
  });

  group('版本链 supersede', () {
    test('相似记忆替换旧记忆（标记 superseded + prev_id）', () async {
      await ingest(db, 's1', [
        {'role': 'assistant', 'content': '我的名字叫艾拉', 'character_id': 'c1'},
      ], embedder);
      // 高度相似的新记忆（余弦 > 0.9）
      await ingest(db, 's1', [
        {'role': 'assistant', 'content': '我的名字是艾拉', 'character_id': 'c1'},
      ], embedder);

      final rows = await retrieve(db, 's1', '艾拉', embedder);
      // 只有未废弃的新记忆
      expect(rows.length, 1);
      expect(rows.first.content, contains('名字是艾拉'));
      expect(rows.first.prevId, isNotNull);
      expect(rows.first.prevId, isNot(''));

      // 旧记忆标记为 superseded
      final all = await db.select(db.memories).get();
      final old = all.where((m) => m.content.contains('名字叫艾拉')).toList();
      expect(old.length, 1);
      expect(old.first.isSuperseded, isTrue);
    });
  });

  group('跨会话检索 + 去重', () {
    test('跨会话检索角色记忆', () async {
      for (final id in ['s1', 's2', 's3']) {
        await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: id, memberIds: const Value('["c1"]')));
      }
      await ingest(db, 's1', [
        {'role': 'assistant', 'content': '我是艾拉，住在黑森林', 'character_id': 'c1'},
      ], embedder);
      await ingest(db, 's2', [
        {'role': 'assistant', 'content': '我有只黑猫叫库恩', 'character_id': 'c1'},
      ], embedder);

      // 会话 s3 检索 c1 的跨会话记忆
      final rows = await retrieve(db, null, '艾拉', embedder,
          characterId: 'c1', excludeSessionId: 's3');
      expect(rows.length, 2);
    });

    test('排除当前会话避免重复', () async {
      await ingest(db, 's1', [
        {'role': 'assistant', 'content': '我是艾拉，住在黑森林', 'character_id': 'c1'},
      ], embedder);
      // 从 s1 自身检索（sessionId=s1），应命中自己的记忆
      final own = await retrieve(db, 's1', '艾拉', embedder);
      expect(own.length, 1);
    });
  });
}
