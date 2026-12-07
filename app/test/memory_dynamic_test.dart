// memory_dynamic.dart 对照测试：fallback 解析 / apply 操作 / 衰减 / 格式化。
//
// 基准由 Python app/memory_dynamic.py 实测生成（2026-08-03）：
// 普通记忆 importance 0.8 衰减 0.02 → 0.78；pinned(1.0) 不变；
// format 含 [PINNED] 标记。
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/memory_dynamic.dart';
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

  Future<void> seed({double importance = 0.8, String id = 'abc123def456'}) async {
    await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: id,
          sessionId: 's1',
          content: const Value('普通记忆'),
          embedding: const Value('[]'),
          importance: Value(importance),
          importanceDims: const Value('{}'),
        ));
  }

  group('applyDecay 衰减', () {
    test('普通记忆衰减 0.02，pinned 不变（与 Python 一致）', () async {
      await seed();
      await db.into(db.memories).insert(MemoriesCompanion.insert(
            id: 'pin123456789',
            sessionId: 's1',
            content: const Value('重要记忆'),
            embedding: const Value('[]'),
            importance: const Value(1.0),
            importanceDims: const Value('{}'),
          ));

      await applyDecay(db, 's1');

      final rows = await db.select(db.memories).get();
      final normal = rows.firstWhere((r) => r.id.startsWith('abc'));
      final pinned = rows.firstWhere((r) => r.id.startsWith('pin'));
      expect(normal.importance, closeTo(0.78, 0.001)); // 0.8 - 0.02
      expect(pinned.importance, 1.0);
    });

    test('衰减到 cold_threshold 以下标记 cold', () async {
      await seed(importance: 0.31);
      await applyDecay(db, 's1', coldThreshold: 0.3);
      final row = await (db.select(db.memories)
            ..where((t) => t.id.equals('abc123def456')))
          .getSingle();
      expect(row.importance, closeTo(0.29, 0.001)); // 0.31 - 0.02
      final dims = (row.importanceDims as dynamic);
      expect(dims, contains('cold')); // JSON 字符串含 "cold"
    });
  });

  group('formatExistingMemories', () {
    test('格式化含 importance 与 [PINNED] 标记', () async {
      await seed();
      await db.into(db.memories).insert(MemoriesCompanion.insert(
            id: 'pin123456789',
            sessionId: 's1',
            content: const Value('重要记忆'),
            embedding: const Value('[]'),
            importance: const Value(1.0),
            importanceDims: const Value('{}'),
          ));
      final fmt = await formatExistingMemories(db, 's1');
      expect(fmt, contains('[abc123] 普通记忆 (importance:'));
      expect(fmt, contains('[pin123] 重要记忆'));
      expect(fmt, contains('[PINNED]'));
    });

    test('空记忆返回占位', () async {
      expect(await formatExistingMemories(db, 's1'), '(no existing memories)');
    });
  });

  group('applyCreate / applyDelete', () {
    test('创建记忆（去重跳过重复）', () async {
      await applyCreate(db, 's1', '艾拉是森林女巫', 'character_trait', true, embedder);
      await applyCreate(db, 's1', '艾拉是森林女巫', 'character_trait', true, embedder);

      final rows = await db.select(db.memories).get();
      expect(rows.length, 1); // 第二条重复被跳过
      expect(rows.first.importance, 0.8); // important=true
    });

    test('删除记忆（内容精确匹配）', () async {
      await applyCreate(db, 's1', '过时的信息', 'other', false, embedder);
      await applyDelete(db, 's1', '过时的信息');

      final rows = await db.select(db.memories).get();
      expect(rows.first.isSuperseded, isTrue);
    });

    test('低 confidence 不删除', () async {
      await applyCreate(db, 's1', '不确定的信息', 'other', false, embedder);
      await applyDelete(db, 's1', '不确定的信息', confidence: 0.5);

      final rows = await db.select(db.memories).get();
      expect(rows.first.isSuperseded, isFalse);
    });

  });

  group('applyPin（F2）', () {
    test('内容精确匹配 → importance 1.0，衰减豁免', () async {
      await applyCreate(db, 's1', '关键伏笔', 'plot_event', true, embedder);
      await applyPin(db, 's1', '关键伏笔');
      final row = await (db.select(db.memories)
            ..where((t) => t.content.equals('关键伏笔')))
          .getSingle();
      expect(row.importance, 1.0);

      await applyDecay(db, 's1');
      final after = await (db.select(db.memories)
            ..where((t) => t.content.equals('关键伏笔')))
          .getSingle();
      expect(after.importance, 1.0); // pinned 豁免衰减
    });

    test('id 前缀匹配', () async {
      await seed(importance: 0.5);
      await applyPin(db, 's1', 'abc123');
      final row = await (db.select(db.memories)
            ..where((t) => t.id.equals('abc123def456')))
          .getSingle();
      expect(row.importance, 1.0);
    });

    test('低 confidence / 未命中不动', () async {
      await seed(importance: 0.5);
      await applyPin(db, 's1', '不存在的内容');
      await applyPin(db, 's1', '普通记忆', confidence: 0.5);
      final row = await (db.select(db.memories)
            ..where((t) => t.id.equals('abc123def456')))
          .getSingle();
      expect(row.importance, 0.5);
    });
  });

  group('parseStructuredFallback', () {
    test('XML 操作解析', () async {
      const text = '<create_memory>艾拉喜欢蓝莓</create_memory>\n'
          '<delete_memory>过时设定</delete_memory>';
      await applyCreate(db, 's1', '过时设定', 'other', false, embedder);
      await parseStructuredFallback(db, text, 's1', embedder);

      final rows = await db.select(db.memories).get();
      final created = rows.firstWhere((r) => r.content == '艾拉喜欢蓝莓');
      final deleted = rows.firstWhere((r) => r.content == '过时设定');
      expect(created.isSuperseded, isFalse);
      expect(deleted.isSuperseded, isTrue);
    });

    test('JSON operations 解析', () async {
      final text = jsonEncode({
        'operations': [
          {'action': 'create', 'text': 'JSON记忆', 'category': 'plot_event', 'important': true},
        ]
      });
      await parseStructuredFallback(db, text, 's1', embedder);
      final rows = await db.select(db.memories).get();
      expect(rows.length, 1);
      expect(rows.first.content, 'JSON记忆');
      expect(rows.first.importance, 0.8);
    });

    test('```json 围栏包裹也能解析（C5）', () async {
      final text = '```json\n${jsonEncode({
            'operations': [
              {'action': 'create', 'text': '围栏记忆', 'category': 'other', 'important': false},
            ]
          })}\n```';
      await parseStructuredFallback(db, text, 's1', embedder);
      final rows = await db.select(db.memories).get();
      expect(rows.length, 1);
      expect(rows.first.content, '围栏记忆');
    });

    test('XML 标签大小写不敏感（C5）', () async {
      const text = '<CREATE_MEMORY>大写标签记忆</CREATE_MEMORY>\n'
          '<DELETE_MEMORY>过时设定</DELETE_MEMORY>';
      await applyCreate(db, 's1', '过时设定', 'other', false, embedder);
      await parseStructuredFallback(db, text, 's1', embedder);
      final rows = await db.select(db.memories).get();
      final created = rows.firstWhere((r) => r.content == '大写标签记忆');
      final deleted = rows.firstWhere((r) => r.content == '过时设定');
      expect(created.isSuperseded, isFalse);
      expect(deleted.isSuperseded, isTrue);
    });

    test('无效 JSON 忽略不抛异常', () async {
      await parseStructuredFallback(db, 'not json at all', 's1', embedder);
      expect(await db.select(db.memories).get(), isEmpty);
    });

    test('XML pin 操作解析（F2）', () async {
      await seed(importance: 0.5);
      await parseStructuredFallback(db, '<pin_memory>普通记忆</pin_memory>', 's1', embedder);
      final row = await (db.select(db.memories)
            ..where((t) => t.id.equals('abc123def456')))
          .getSingle();
      expect(row.importance, 1.0);
    });

    test('JSON operations pin 解析（F2）', () async {
      await seed(importance: 0.5);
      final text = jsonEncode({
        'operations': [
          {'action': 'pin', 'text': '普通记忆'},
        ]
      });
      await parseStructuredFallback(db, text, 's1', embedder);
      final row = await (db.select(db.memories)
            ..where((t) => t.id.equals('abc123def456')))
          .getSingle();
      expect(row.importance, 1.0);
    });
  });

  group('runDynamicMemory', () {
    test('isMock=true 跳过 LLM 调用且不衰减', () async {
      await seed();
      var called = false;
      await runDynamicMemory(db, 's1', [{'role': 'user', 'content': 'hi'}],
          embedder,
          isMock: true,
          complete: (m, {maxTokens = 0, temperature = 0}) async {
        called = true;
        return '';
      });
      expect(called, isFalse); // mock 跳过
      final row = await (db.select(db.memories)
            ..where((t) => t.id.equals('abc123def456')))
          .getSingle();
      expect(row.importance, 0.8); // 未衰减
    });

    test('T0-1: 超 10 条时取最近 10 条（不含最旧消息）', () async {
      String? capturedUser;
      await runDynamicMemory(
        db,
        's1',
        [
          for (var i = 1; i <= 12; i++)
            {'role': i.isOdd ? 'user' : 'assistant', 'content': '消息$i'},
        ],
        embedder,
        isMock: false,
        complete: (m, {maxTokens = 0, temperature = 0}) async {
          capturedUser = m.last['content']?.toString();
          return '';
        },
      );
      final recent = capturedUser!.split('## Recent Conversation\n').last;
      expect(recent, contains('消息12\n')); // 最新在
      expect(recent, contains('消息3\n')); // 第 3 条（10 条窗口的最旧边界）在
      expect(recent, isNot(contains('消息1\n'))); // 最旧两条被截掉
      expect(recent, isNot(contains('消息2\n')));
    });

    test('非 mock 调用 LLM 并应用 XML 操作 + 衰减', () async {
      await seed(importance: 0.8);
      await runDynamicMemory(
        db,
        's1',
        [{'role': 'user', 'content': '新信息'}],
        embedder,
        isMock: false,
        complete: (m, {maxTokens = 0, temperature = 0}) async =>
            '<create_memory>新记忆内容</create_memory>',
      );
      final rows = await db.select(db.memories).get();
      expect(rows.length, 2); // 原记忆 + 新建
      final created = rows.firstWhere((r) => r.content == '新记忆内容');
      expect(created.isSuperseded, isFalse);
      // 原记忆被衰减
      final old = rows.firstWhere((r) => r.id.startsWith('abc'));
      expect(old.importance, closeTo(0.78, 0.001));
    });
  });

  test('C5 retrieve 递增 access_count（自适应衰减依赖）', () async {
    const text = '艾拉是森林女巫';
    await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: 'mem1abcdef',
          sessionId: 's1',
          content: const Value(text),
          embedding: Value(jsonEncode(LocalHashEmbedder().embed(text))),
          importance: const Value(0.8),
          importanceDims: const Value('{}'),
        ));
    final got = await retrieve(db, 's1', text, LocalHashEmbedder());
    expect(got.length, 1);
    final row = await (db.select(db.memories)..where((t) => t.id.equals('mem1abcdef')))
        .getSingle();
    final dims = jsonDecode(row.importanceDims) as Map<String, dynamic>;
    expect(dims['access_count'], 1);
  });
}
