// 独立世界书库测试：保存/读取/删除 + load_mode 传递。
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/util.dart';

void main() {
  setUp(() async {
    await Engine.initForTesting();
  });

  tearDown(() async {
    Engine.reset();
  });

  test('保存/读取/删除世界书', () async {
    final api = ApiClient();
    final id = await api.saveWorldbook(
      name: '黑森林世界',
      description: '奇幻世界观',
      entries: [
        {
          'keys': ['城堡'],
          'content': '城堡设定',
          'enabled': true,
          'order': 10
        },
      ],
    );

    final books = await api.listWorldbooks();
    expect(books.length, 1);
    expect(books.first['name'], '黑森林世界');
    expect(books.first['entry_count'], 1);

    final entries = await api.getWorldbook(id);
    expect(entries.length, 1);
    expect(entries.first['keys'], ['城堡']);

    await api.deleteWorldbook(id);
    expect(await api.listWorldbooks(), isEmpty);
  });

  test('空库返回空列表', () async {
    final api = ApiClient();
    expect(await api.listWorldbooks(), isEmpty);
  });

  test('T2-15：坏条目 JSON 的书被跳过且留痕，其余书正常返回', () async {
    final api = ApiClient();
    final goodId = await api.saveWorldbook(
      name: '好书',
      entries: [
        {
          'keys': ['a'],
          'content': 'A',
          'enabled': true
        },
      ],
    );
    final badId = await api.saveWorldbook(
      name: '坏书',
      entries: [
        {
          'keys': ['b'],
          'content': 'B',
          'enabled': true
        },
      ],
    );
    // 直接把坏 JSON 写进库（绕过 API 层校验）
    final db = Engine.instance.db;
    await db.customUpdate(
      'UPDATE worldbooks SET entries = ? WHERE id = ?',
      variables: [
        Variable.withString('{not valid json'),
        Variable.withString(badId),
      ],
    );

    // logSwallowed 本身不抛（告警出口可用）
    logSwallowed('test', StateError('x'));

    final entries = await fetchMountedEntries(db, [badId, goodId]);
    expect(entries.length, 1); // 坏书跳过、好书保留（容错语义不变）
    expect(entries.first['content'], 'A');
  });

  test('load_mode 默认 auto，可保存为 resident', () async {
    final api = ApiClient();
    final id = await api.saveWorldbook(
      name: '世界观必读',
      entries: [
        {
          'keys': ['x'],
          'content': 'X',
          'enabled': true
        },
      ],
      // 默认 auto
    );
    final meta1 = await api.getWorldbookMeta(id);
    expect(meta1?['load_mode'], 'auto');

    // 保存为 resident
    await api.saveWorldbook(
      id: id,
      expectedBase: await api.inspectManagedWorldbookEntries(
          scope: const WorldbookManagementScope.global(), bookId: id),
      name: '世界观必读',
      entries: [
        {
          'keys': ['x'],
          'content': 'X',
          'enabled': true
        },
      ],
      loadMode: 'resident',
    );
    final meta2 = await api.getWorldbookMeta(id);
    expect(meta2?['load_mode'], 'resident');

    // listWorldbooks 也应返回 load_mode
    final books = await api.listWorldbooks();
    expect(books.first['load_mode'], 'resident');
  });

  test('编辑私有世界书保留小说归属、创建时间和内容', () async {
    final api = ApiClient();
    final novelId = await api.createNovel(name: '私有书小说', data: {});
    final id = await api.saveWorldbook(novelId: novelId, name: '私有书', entries: [
      {
        'keys': ['旧'],
        'content': '旧内容'
      },
    ]);
    final before =
        await (Engine.instance.db.select(Engine.instance.db.worldbooks)
              ..where((t) => t.id.equals(id)))
            .getSingle();
    await api.saveWorldbook(
        id: id,
        expectedBase: await api.inspectManagedWorldbookEntries(
            scope: WorldbookManagementScope.novel(novelId), bookId: id),
        novelId: novelId,
        name: '私有书（已编辑）',
        loadMode: 'resident',
        entries: [
          {
            'keys': ['新'],
            'content': '新内容'
          },
        ]);
    final after =
        await (Engine.instance.db.select(Engine.instance.db.worldbooks)
              ..where((t) => t.id.equals(id)))
            .getSingle();
    expect(after.novelId, novelId);
    expect(after.createdAt, before.createdAt);
    expect((await api.getWorldbook(id)).single['content'], '新内容');
    expect((await api.getWorldbookMeta(id))?['load_mode'], 'resident');
  });

  test('fetchMountedEntries: resident 模式给条目打 library_resident 标记', () async {
    final api = ApiClient();
    final id = await api.saveWorldbook(
      name: '常驻库',
      entries: [
        {
          'keys': ['a'],
          'content': 'A',
          'enabled': true
        },
        {
          'keys': ['b'],
          'content': 'B',
          'enabled': true
        },
      ],
      loadMode: 'resident',
    );
    final entries = await fetchMountedEntries(Engine.instance.db, [id]);
    expect(entries.length, 2);
    expect(entries.every((e) => e['library_resident'] == true), isTrue);
  });

  test('fetchMountedEntries: auto 模式不打标记', () async {
    final api = ApiClient();
    final id = await api.saveWorldbook(
      name: '按需库',
      entries: [
        {
          'keys': ['a'],
          'content': 'A',
          'enabled': true
        },
      ],
      loadMode: 'auto',
    );
    final entries = await fetchMountedEntries(Engine.instance.db, [id]);
    expect(entries.length, 1);
    expect(entries.first['library_resident'], isNull);
  });
}
