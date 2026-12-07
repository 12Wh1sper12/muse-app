import 'dart:async';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/worldbook_management.dart';
import 'package:muse_app/core/db/app_database.dart';

import 'support/worldbook_management_access.dart';

void main() {
  late AppDatabase db;
  late ApiClient api;
  late FaultAccess access;
  const global = WorldbookManagementScope.global();
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
    access = FaultAccess(api);
  });
  tearDown(() => db.close());
  Future<WorldbookManagementController> controller(
      [WorldbookManagementScope scope = global]) async {
    final c = WorldbookManagementController(
        scope: scope, access: access, novelName: '当前小说');
    await c.refresh();
    return c;
  }

  Future<ManagedWorldbookSummary> summary(String id,
          [WorldbookManagementScope scope = global]) async =>
      (await api.getManagedWorldbookSummary(scope: scope, bookId: id))!;

  test(
      'global/A/B use strict scopes; no session required; same names retain IDs',
      () async {
    final a = await api.createNovel(name: 'A', data: {});
    final b = await api.createNovel(name: 'B', data: {});
    final ids = <String>[];
    for (final owner in [null, a, b]) {
      ids.add(await api.createManagedWorldbook(
          scope: owner == null ? global : WorldbookManagementScope.novel(owner),
          name: '同名'));
    }
    final g = await controller(),
        ca = await controller(WorldbookManagementScope.novel(a)),
        cb = await controller(WorldbookManagementScope.novel(b));
    expect(g.books!.single.id, ids[0]);
    expect(ca.books!.single.id, ids[1]);
    expect(cb.books!.single.id, ids[2]);
    expect(await api.listSessions(), isEmpty);
  });

  test('search names only, clear and true empty distinguish persisted facts',
      () async {
    final c = await controller();
    expect(c.books, isEmpty);
    await c.create('灯塔', '不以描述搜索海港', 'auto');
    c.search('海港');
    expect(c.visible, isEmpty);
    expect(c.books, hasLength(1));
    c.search(' 灯塔 ');
    expect(c.visible, hasLength(1));
    c.search('');
    expect(c.visible, hasLength(1));
  });

  test('malformed entries and invalid loadMode remain visible without repair',
      () async {
    final id = await api.saveWorldbook(name: '异常书', entries: []);
    await (db.update(db.worldbooks)..where((t) => t.id.equals(id))).write(
        const WorldbooksCompanion(
            entries: Value('{broken'), loadMode: Value('unknown')));
    final c = await controller();
    expect(c.books!.single.issues, containsAll(ManagedWorldbookIssue.values));
    expect(c.books!.single.entryCount, isNull);
    expect((await db.select(db.worldbooks).get()).single.entries, '{broken');
  });

  test('refresh failure preserves last facts and retry recovers', () async {
    await api.saveWorldbook(name: '保留', entries: []);
    final c = await controller();
    access.readFails = true;
    await c.refresh();
    expect(c.books!.single.name, '保留');
    expect(c.readError, contains('上次'));
    access.readFails = false;
    await c.refresh();
    expect(c.readError, isNull);
  });

  test('first read failure is not an empty library and prohibits writing',
      () async {
    access.readFails = true;
    final c = await controller();
    expect(c.books, isNull);
    expect(c.canWrite, isFalse);
    expect((await c.create('不能写', '', 'auto')).status,
        WorldbookWriteStatus.notSubmitted);
    expect(access.creates, 0);
  });

  test('read epochs discard older completion', () async {
    final older = Completer<List<ManagedWorldbookSummary>>(),
        newer = Completer<List<ManagedWorldbookSummary>>();
    var calls = 0;
    access.read = (_) => calls++ == 0 ? older.future : newer.future;
    final c = WorldbookManagementController(scope: global, access: access);
    final first = c.refresh(), second = c.refresh();
    final id = await api.saveWorldbook(name: '新结果', entries: []);
    newer.complete([await summary(id)]);
    await second;
    older.complete([]);
    await first;
    expect(c.books!.single.id, id);
  });

  test('invalid name or mode performs no database submission', () async {
    final c = await controller();
    await c.create('  ', '', 'auto');
    await c.create('名称', '', 'bad');
    expect(access.creates, 0);
    expect(await api.inspectManagedWorldbooks(global), isEmpty);
  });

  test(
      'create single-flight submits once, stores empty book, preserves mode and description',
      () async {
    final c = await controller();
    access.hold = Completer<void>();
    final first = c.create('  名称  ', '描述', 'resident');
    final second = await c.create('重复', '', 'auto');
    expect(second.status, WorldbookWriteStatus.notSubmitted);
    expect(access.creates, 1);
    access.hold!.complete();
    final r = await first;
    expect(r.id, c.lastReturnedId);
    expect(c.books!.single.id, r.id);
    expect(c.books!.single.name, '名称');
    expect(c.books!.single.entryCount, 0);
    expect(c.books!.single.loadMode, 'resident');
    expect(c.books!.single.description, '描述');
  });

  test(
      'create success with failed refresh retains returned ID and never suggests save failure',
      () async {
    final c = await controller();
    access.failRefreshAfterWrite = true;
    final r = await c.create('已保存', '', 'auto');
    expect(r.status, WorldbookWriteStatus.success);
    expect(r.id, isNotNull);
    expect(c.notice, contains('新建成功'));
    expect(c.notice, contains('列表刷新失败'));
    expect(await api.getManagedWorldbookSummary(scope: global, bookId: r.id!),
        isNotNull);
    expect(access.creates, 1);
  });

  test(
      'lost create acknowledgement only reads, does not infer success from same name',
      () async {
    await api.saveWorldbook(name: '同名', entries: []);
    final c = await controller();
    access.loseCreate = true;
    final r = await c.create('同名', '', 'auto');
    expect(r.status, WorldbookWriteStatus.uncertain);
    expect(r.id, isNull);
    expect(c.books, hasLength(2));
    expect(access.creates, 1);
    expect(c.notice, contains('同名不能证明'));
  });

  test(
      'same source can copy twice with separate IDs, original mounts unchanged',
      () async {
    final n = await api.createNovel(name: '目标', data: {});
    final original = await api.saveWorldbook(name: '原件', entries: [
      {'content': '内容'}
    ]);
    final existing =
        await api.copyGlobalWorldbookToNovel(novelId: n, sourceId: original);
    final card =
        (await api.createCard({'name': '角色'}, novelId: n))['id'] as String;
    final session = await api.createSession(
        mode: 'single',
        memberIds: [card],
        novelId: n,
        worldbookIds: [existing]);
    final c = await controller(WorldbookManagementScope.novel(n));
    final a = await c.copy(await summary(original), n),
        b = await c.copy(await summary(original), n);
    expect(a.id, isNot(b.id));
    expect(c.books, hasLength(3));
    expect(await api.getSessionWorldbookIds(session.id), [existing]);
    expect((await summary(original)).entryCount, 1);
  });

  test('copy double-click blocked and lost acknowledgement never recopies',
      () async {
    final n = await api.createNovel(name: '目标', data: {});
    final id = await api.saveWorldbook(name: '原件', entries: []);
    final source = await summary(id);
    final c = await controller();
    access.hold = Completer<void>();
    access.loseCopy = true;
    final first = c.copy(source, n);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect((await c.copy(source, n)).status, WorldbookWriteStatus.notSubmitted);
    access.hold!.complete();
    expect((await first).status, WorldbookWriteStatus.uncertain);
    expect(access.copies, 1);
    expect(
        await api.inspectManagedWorldbooks(WorldbookManagementScope.novel(n)),
        hasLength(1));
  });

  test('private context refuses foreign target and private source', () async {
    final n = await api.createNovel(name: 'A', data: {}),
        other = await api.createNovel(name: 'B', data: {});
    final id = await api.saveWorldbook(name: '原件', entries: []);
    final own = await api.copyGlobalWorldbookToNovel(novelId: n, sourceId: id);
    final c = await controller(WorldbookManagementScope.novel(n));
    expect((await c.copy(await summary(id), other)).status,
        WorldbookWriteStatus.notSubmitted);
    expect((await c.copy(await summary(own, c.scope), n)).status,
        WorldbookWriteStatus.notSubmitted);
    expect(access.copies, 0);
  });

  test(
      'deleted novel invalidates context permanently and blocks subsequent writes',
      () async {
    final n = await api.createNovel(name: 'A', data: {});
    final c = await controller(WorldbookManagementScope.novel(n));
    await api.deleteNovel(n);
    expect((await c.create('旧页面', '', 'auto')).status,
        WorldbookWriteStatus.rejected);
    expect(c.scopeInvalid, isTrue);
    expect(c.canWrite, isFalse);
    await c.create('不能继续', '', 'auto');
    expect(access.creates, 1);
  });

  test(
      'late committed create belongs only to old novel and never notifies disposed controller',
      () async {
    final a = await api.createNovel(name: 'A', data: {}),
        b = await api.createNovel(name: 'B', data: {});
    final ca = await controller(WorldbookManagementScope.novel(a));
    access.hold = Completer<void>();
    final pending = ca.create('A书', '', 'auto');
    ca.dispose();
    var lateNotifications = 0;
    final cb = await controller(WorldbookManagementScope.novel(b));
    cb.addListener(() => lateNotifications++);
    access.hold!.complete();
    await pending;
    expect(
        await api.inspectManagedWorldbooks(WorldbookManagementScope.novel(a)),
        hasLength(1));
    expect(cb.books, isEmpty);
    expect(cb.notice, isNull);
    expect(lateNotifications, 0);
  });

  test('disposed controller ignores read completion and all new commands',
      () async {
    final held = Completer<List<ManagedWorldbookSummary>>();
    access.read = (_) => held.future;
    final c = WorldbookManagementController(scope: global, access: access);
    final pending = c.refresh();
    c.dispose();
    held.complete([]);
    await pending;
    expect(c.books, isNull);
    await c.create('不能写', '', 'auto');
    expect(access.creates, 0);
  });

  test('delete uses the confirmed token; changed object remains in database',
      () async {
    final id = await api.saveWorldbook(name: '原名', entries: []);
    final c = await controller(), old = await summary(id);
    await api.saveWorldbook(
        id: id,
        name: '新名',
        entries: [],
        expectedBase: await api.inspectManagedWorldbookEntries(
            scope: const WorldbookManagementScope.global(), bookId: id));
    final r = await c.delete(old);
    expect(r.deletion, ManagedWorldbookDeleteResult.changed);
    expect(access.confirmedToken, old.deletionToken);
    expect((await summary(id)).name, '新名');
    expect(c.notice, contains('重新读取详情'));
  });

  test(
      'real reference blocks deletion; cancellation is represented by no command',
      () async {
    final id = await api.saveWorldbook(name: '引用书', entries: []);
    await api.createCard({
      'name': '引用卡',
      'worldbook_ids': [id]
    });
    final c = await controller();
    expect(access.deletes, 0);
    expect((await c.delete(await summary(id))).deletion,
        ManagedWorldbookDeleteResult.protected);
    expect(c.books!.single.id, id);
    expect(await summary(id), isNotNull);
  });

  test(
      'delete success then refresh failure does not fake empty list or repeat delete',
      () async {
    final id = await api.saveWorldbook(name: '待删除', entries: []);
    final c = await controller();
    access.failRefreshAfterWrite = true;
    final r = await c.delete(await summary(id));
    expect(r.deletion, ManagedWorldbookDeleteResult.deleted);
    expect(c.books, hasLength(1));
    expect(c.notice, contains('删除成功'));
    expect(c.notice, contains('刷新失败'));
    expect(await api.getManagedWorldbookSummary(scope: global, bookId: id),
        isNull);
    expect(access.deletes, 1);
  });

  for (final result in [
    ManagedWorldbookDeleteResult.alreadyMissing,
    ManagedWorldbookDeleteResult.scopeInvalid,
    ManagedWorldbookDeleteResult.unverified,
    ManagedWorldbookDeleteResult.uncertain
  ]) {
    test('distinct deletion receipt $result and no automatic resubmission',
        () async {
      final id = await api.saveWorldbook(name: '测试书', entries: []);
      final c = await controller();
      access.deletionResult = result;
      final r = await c.delete(await summary(id));
      expect(r.deletion, result);
      expect(access.deletes, 1);
      if (result == ManagedWorldbookDeleteResult.uncertain) {
        expect(r.status, WorldbookWriteStatus.uncertain);
        expect(c.notice, contains('不会自动重删'));
      }
      if (result == ManagedWorldbookDeleteResult.scopeInvalid) {
        expect(c.canWrite, isFalse);
      }
    });
  }
}
