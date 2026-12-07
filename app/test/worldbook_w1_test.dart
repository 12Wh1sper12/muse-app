import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/writing_agent.dart';
import 'package:muse_app/core/chat/author_desk.dart';
import 'package:muse_app/application/editing.dart';

void main() {
  late ApiClient api;
  late String a, b, global;
  final entries = <Map<String, dynamic>>[
    {
      'keys': ['龙', '雨'],
      'enabled': false,
      'unknown': {
        'x': [1, null]
      }
    },
    {
      'keys': ['城'],
      'content': '事实',
      'enabled': true
    },
  ];

  setUp(() async {
    await Engine.initForTesting();
    api = ApiClient();
    a = await api.createNovel(name: '甲', data: {});
    b = await api.createNovel(name: '乙', data: {});
    global = await api.saveWorldbook(
        name: '原书', description: '描述', entries: entries, loadMode: 'resident');
  });
  tearDown(() => Engine.reset());

  Future<String> copy(String novel) =>
      api.copyGlobalWorldbookToNovel(novelId: novel, sourceId: global);

  test('完整复制，多次复制及多作品各自独立编辑删除', () async {
    final a1 = await copy(a), a2 = await copy(a), b1 = await copy(b);
    expect({global, a1, a2, b1}, hasLength(4));
    final before = await api.getNovelWorldbook(novelId: a, bookId: a1);
    expect(before['name'], '原书');
    expect(before['description'], '描述');
    expect(before['entries'], entries);
    expect(before['load_mode'], 'resident');
    final db = Engine.instance.db;
    final original = await (db.select(db.worldbooks)
          ..where((t) => t.id.equals(global)))
        .getSingle();
    final copied = await (db.select(db.worldbooks)
          ..where((t) => t.id.equals(a1)))
        .getSingle();
    expect(copied.entries, original.entries);
    await api.updateNovelWorldbook(
        novelId: a,
        bookId: a1,
        expectedBase: await api.inspectManagedWorldbookEntries(
            scope: WorldbookManagementScope.novel(a), bookId: a1),
        name: '副本',
        description: '',
        entries: [],
        loadMode: 'auto');
    expect(await api.getWorldbook(global), entries);
    await api.saveWorldbook(
        id: global,
        name: '原书改',
        entries: [],
        expectedBase: await api.inspectManagedWorldbookEntries(
            scope: const WorldbookManagementScope.global(), bookId: global));
    expect((await api.getNovelWorldbook(novelId: a, bookId: a2))['entries'],
        entries);
    expect((await api.getNovelWorldbook(novelId: b, bookId: b1))['entries'],
        entries);
    await api.deleteNovelWorldbook(novelId: a, bookId: a1);
    expect(await api.getWorldbookMeta(global), isNotNull);
    expect(await api.getNovelWorldbook(novelId: a, bookId: a2), isNotEmpty);
    expect(await api.getNovelWorldbook(novelId: b, bookId: b1), isNotEmpty);
  });

  test('跨作品、无效来源、变更归属被拒且原记录不变', () async {
    final book = await copy(a);
    final before = await api.getNovelWorldbook(novelId: a, bookId: book);
    await expectLater(
        api.getNovelWorldbook(novelId: b, bookId: book), throwsStateError);
    await expectLater(
        api.updateNovelWorldbook(
            novelId: b,
            bookId: book,
            expectedBase: await api.inspectManagedWorldbookEntries(
                scope: WorldbookManagementScope.novel(a), bookId: book),
            name: 'bad',
            description: '',
            entries: [],
            loadMode: 'auto'),
        throwsStateError);
    await expectLater(
        api.deleteNovelWorldbook(novelId: b, bookId: book), throwsStateError);
    await expectLater(
        api.saveWorldbook(
            id: book,
            novelId: b,
            name: 'bad',
            expectedBase: await api.inspectManagedWorldbookEntries(
                scope: WorldbookManagementScope.novel(a), bookId: book)),
        throwsStateError);
    await expectLater(
        api.saveWorldbook(
            id: book,
            name: 'bad',
            expectedBase: await api.inspectManagedWorldbookEntries(
                scope: WorldbookManagementScope.novel(a), bookId: book)),
        throwsStateError);
    await expectLater(
        api.saveWorldbook(
            id: global,
            novelId: a,
            name: 'bad',
            expectedBase: await api.inspectManagedWorldbookEntries(
                scope: const WorldbookManagementScope.global(),
                bookId: global)),
        throwsStateError);
    await expectLater(
        api.copyGlobalWorldbookToNovel(novelId: a, sourceId: book),
        throwsStateError);
    await expectLater(
        api.copyGlobalWorldbookToNovel(novelId: a, sourceId: 'missing'),
        throwsStateError);
    await expectLater(
        api.copyGlobalWorldbookToNovel(novelId: 'missing', sourceId: global),
        throwsA(anything));
    await expectLater(
        api.saveWorldbook(novelId: 'missing', name: 'bad'), throwsA(anything));
    expect(await api.getNovelWorldbook(novelId: a, bookId: book), before);
  });

  test('损坏来源及插入失败不会留下副本', () async {
    final db = Engine.instance.db;
    final original = await db.select(db.worldbooks).get();
    await db.customStatement(
        "CREATE TRIGGER w1_failure BEFORE INSERT ON worldbooks BEGIN SELECT RAISE(ABORT, 'injected'); END");
    await expectLater(copy(a), throwsA(anything));
    expect(await db.select(db.worldbooks).get(), original);
    await db.customStatement('DROP TRIGGER w1_failure');
    await (db.update(db.worldbooks)..where((t) => t.id.equals(global)))
        .write(const WorldbooksCompanion(entries: Value('{bad')));
    await expectLater(copy(a), throwsFormatException);
    expect(await db.select(db.worldbooks).get(), hasLength(1));
    await (db.update(db.worldbooks)..where((t) => t.id.equals(global))).write(
        WorldbooksCompanion(
            entries: Value(jsonEncode(entries)),
            loadMode: const Value('invalid')));
    await expectLater(copy(a), throwsFormatException);
    expect(await db.select(db.worldbooks).get(), hasLength(1));
  });

  test('会话挂载和损坏引用阻止删除且保留原值', () async {
    final book = await copy(a);
    final card = await api.createCard({'name': '角色'});
    final session = await api.createSession(
        mode: 'single',
        memberIds: [card['id'] as String],
        worldbookIds: [book]);
    await expectLater(api.deleteNovelWorldbook(novelId: a, bookId: book),
        throwsA(predicate((e) => e.toString().contains(session.id))));
    expect(await api.getSessionWorldbookIds(session.id), [book]);
    await api.updateSessionWorldbookIds(session.id, []);
    final db = Engine.instance.db;
    await (db.update(db.conversations)..where((t) => t.id.equals(session.id)))
        .write(const ConversationsCompanion(worldbookIds: Value('{bad')));
    await expectLater(
        api.deleteNovelWorldbook(novelId: a, bookId: book), throwsA(anything));
    expect(await api.getWorldbookMeta(book), isNotNull);
  });

  test('角色当前卡及会话绑定旧修订引用阻止删除', () async {
    final book = await copy(a);
    final card = await api.createCard({
      'name': '角色',
      'worldbook_ids': [book]
    });
    final id = card['id'] as String;
    final session = await api.createSession(mode: 'single', memberIds: [id]);
    await expectLater(
        api.deleteNovelWorldbook(novelId: a, bookId: book), throwsStateError);
    await api.updateCard(id, {'worldbook_ids': <String>[]});
    await expectLater(api.deleteNovelWorldbook(novelId: a, bookId: book),
        throwsA(predicate((e) => e.toString().contains(session.id))));
  });

  test('备份恢复保留副本 ID 内容与归属', () async {
    final book = await copy(a);
    final before = await api.getNovelWorldbook(novelId: a, bookId: book);
    final backup = await api.exportAll();
    expect(jsonDecode(backup), isNotNull);
    await api.importAll(backup);
    expect(await api.getNovelWorldbook(novelId: a, bookId: book), before);
    expect(await api.getWorldbook(global), entries);
  });

  test('并发复制保留两个独立副本', () async {
    final copies = await Future.wait([copy(a), copy(a)]);
    expect(copies.toSet(), hasLength(2));
    for (final id in copies) {
      expect((await api.getNovelWorldbook(novelId: a, bookId: id))['entries'],
          entries);
    }
  });

  test('旧会话角色缺失无法核实引用时阻止删除', () async {
    final book = await copy(a);
    final db = Engine.instance.db;
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 'legacy-missing',
          memberIds: const Value('["missing"]'),
        ));
    await expectLater(api.deleteNovelWorldbook(novelId: a, bookId: book),
        throwsA(predicate((e) => e.toString().contains('legacy-missing'))));
    expect(await api.getWorldbookMeta(book), isNotNull);
  });

  test('删除作品不能绕过世界书引用保护，失败回滚作品和会话', () async {
    final book = await copy(a);
    final card = await api.createCard({'name': '角色'});
    final session = await api.createSession(
        mode: 'single',
        memberIds: [card['id'] as String],
        worldbookIds: [book]);
    await expectLater(api.deleteNovel(a),
        throwsA(predicate((e) => e.toString().contains(session.id))));
    expect(await api.getNovel(a), isNotNull);
    expect(await api.getWorldbookMeta(book), isNotNull);
    expect(await api.getSessionWorldbookIds(session.id), [book]);
    await api.updateSessionWorldbookIds(session.id, []);
    await api.deleteNovel(a);
    expect(await api.getNovel(a), isNull);
    expect(await api.getWorldbookMeta(book), isNull);
  });

  test('进行中写作请求阻止删除，完成后的历史快照不阻止', () async {
    final book = await copy(a);
    var agent =
        await api.createWritingAgentSession(novelId: a, operationId: 'agent');
    agent = await api.saveWritingAgentDraft(
        novelId: a,
        sessionId: 'agent',
        expectedVersion: agent.version,
        name: 'agent',
        taskDraft: '任务',
        selection: WritingAgentSelection(worldbookIds: [book]));
    await api.prepareWritingAgentRequest(
        novelId: a,
        sessionId: 'agent',
        requestId: 'request',
        expectedVersion: agent.version,
        model: 'mock');
    agent = await api.getWritingAgentSession(a, 'agent');
    await api.saveWritingAgentDraft(
        novelId: a,
        sessionId: 'agent',
        expectedVersion: agent.version,
        name: 'agent',
        taskDraft: '',
        selection: WritingAgentSelection());
    await expectLater(api.deleteNovelWorldbook(novelId: a, bookId: book),
        throwsA(predicate((e) => e.toString().contains('request'))));
    final db = Engine.instance.db;
    await (db.update(db.writingAgentRequests)
          ..where((t) => t.id.equals('request')))
        .write(const WritingAgentRequestsCompanion(status: Value('completed')));
    await api.deleteNovelWorldbook(novelId: a, bookId: book);
    expect(await api.getWorldbookMeta(book), isNull);
  });

  test('现有编辑器和编剧台可按作品归属编辑并保留元数据', () async {
    final book = await copy(a);
    final editor = WorldbookEditingService(api);
    await editor.load(book, scope: WorldbookManagementScope.novel(a));
    await editor.save(
        id: book,
        name: '作品书',
        description: '保留描述',
        entries: [],
        loadMode: 'resident');
    final card = await api.createCard({'name': '角色'});
    final session = await api.createSession(
        mode: 'single',
        novelId: a,
        memberIds: [card['id'] as String],
        worldbookIds: [book]);
    final result = await api.applyAuthorEdit(session.id,
        const AuthorEdit(kind: 'worldbook', op: 'add', name: '地点', value: '内容'),
        expectedWorldbookBase:
            (await api.getAuthorDeskEditingContext(session.id)).worldbookBase);
    expect(result['ok'], isTrue);
    final after = await api.getNovelWorldbook(novelId: a, bookId: book);
    expect(after['description'], '保留描述');
    expect(after['load_mode'], 'resident');
    expect((after['entries'] as List).single['content'], '内容');
  });
}
