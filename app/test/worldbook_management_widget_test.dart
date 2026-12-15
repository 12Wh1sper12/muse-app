import 'dart:async';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/characters/character_library_page.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/library/bookshelf_page.dart';
import 'package:muse_app/ui/library/novel_detail_page.dart';
import 'package:muse_app/ui/muse_app.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/worldbooks/worldbook_create_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_detail_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_management_page.dart';
import 'support/worldbook_management_access.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late FaultAccess access;
  late MemoryChatDraftStore drafts;
  const global = WorldbookManagementScope.global();
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
    access = FaultAccess(api);
    drafts = MemoryChatDraftStore();
  });
  tearDown(() => db.close());

  Future<void> settle(WidgetTester t) async {
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 90)));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f.last);
    await t.pumpAndSettle();
    await Scrollable.ensureVisible(t.element(f.last), alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(f.last);
    await settle(t);
  }

  Finder key(String name) => find.byKey(Key(name));
  Future<void> scrollTo(WidgetTester t, Finder f) async {
    if (f.evaluate().isEmpty) {
      await t.scrollUntilVisible(f, 350,
          scrollable: find
              .descendant(
                  of: find.byType(ListView).last,
                  matching: find.byType(Scrollable))
              .first);
    }
    await t.ensureVisible(f);
    await t.pumpAndSettle();
  }

  Future<void> mount(WidgetTester t,
      {WorldbookManagementScope scope = global, String? novelName}) async {
    await t.pumpWidget(MaterialApp(
        theme: museTheme(),
        home: WorldbookManagementPage(
            api: api, scope: scope, novelName: novelName, access: access)));
    await settle(t);
  }

  Future<void> mainApp(WidgetTester t) async {
    await t.pumpWidget(MuseApp(legacyHome: true,
        api: api,
        versionHistory: MessageVersionHistory(db),
        draftStore: drafts));
    await settle(t);
  }

  Future<String> book(String name, {String? novel}) =>
      api.createManagedWorldbook(
          scope: novel == null ? global : WorldbookManagementScope.novel(novel),
          name: name);
  Future<void> openBook(WidgetTester t, String id) async {
    await scrollTo(t, key('worldbook-$id'));
    await tap(t, key('worldbook-$id'));
  }

  Future<void> requestDelete(WidgetTester t) async {
    await tap(t, key('worldbook-menu'));
    await tap(t, find.text('删除整本世界书'));
  }

  testWidgets(
      'formal tabs → library characters & worldbooks, return to shelf without worldbook in more menu',
      (t) async {
    await mainApp(t);
    expect(find.text('对话'), findsWidgets);
    expect(find.text('作品'), findsOneWidget);
    expect(find.text('资料库'), findsOneWidget);
    expect(find.byTooltip('设置'), findsOneWidget);
    await tap(t, find.text('资料库'));
    expect(find.byType(CharacterLibraryPage), findsOneWidget);
    expect(key('import-character'), findsOneWidget);
    await tap(t, find.text('世界书'));
    expect(find.byType(WorldbookManagementPage), findsOneWidget);
    expect(find.text('全局资料库原件'), findsOneWidget);
    await tap(t, find.text('作品'));
    expect(find.byType(BookshelfPage), findsNothing);
    await tap(t, find.byTooltip('更多'));
    expect(find.text('世界书'), findsNothing);
    await t.binding.handlePopRoute();
    await settle(t);
  });

  testWidgets(
      'novel detail opens private manager without a game and with malformed entries',
      (t) async {
    final n = await api.createNovel(name: '无会话作品', data: {});
    final id = await book('损坏但可见', novel: n);
    await (db.update(db.worldbooks)..where((w) => w.id.equals(id)))
        .write(const WorldbooksCompanion(entries: Value('{broken')));
    await mainApp(t);
    await tap(t, find.text('作品'));
    await tap(t, key('novel-$n'));
    await scrollTo(t, key('manage-novel-worldbooks'));
    await tap(t, key('manage-novel-worldbooks'));
    expect(find.text('小说私有 · 无会话作品'), findsOneWidget);
    await openBook(t, id);
    expect(find.textContaining('资料格式存在歧义或损坏'), findsOneWidget);
    await t.binding.handlePopRoute();
    await settle(t);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.byType(NovelDetailPage), findsOneWidget);
    expect(await api.listSessions(), isEmpty);
  });

  testWidgets('global/A/B isolation and search clear/no-results use real IDs',
      (t) async {
    final a = await api.createNovel(name: 'A', data: {}),
        b = await api.createNovel(name: 'B', data: {});
    final g = await book('同名'),
        ai = await book('同名', novel: a),
        bi = await book('同名', novel: b);
    await mount(t, scope: WorldbookManagementScope.novel(a), novelName: 'A');
    expect(key('worldbook-$ai'), findsOneWidget);
    expect(key('worldbook-$g'), findsNothing);
    expect(key('worldbook-$bi'), findsNothing);
    await t.enterText(key('worldbooks-search'), '不存在');
    await t.pumpAndSettle();
    expect(find.textContaining('没有匹配'), findsOneWidget);
    await tap(t, find.byTooltip('清除世界书搜索'));
    expect(key('worldbook-$ai'), findsOneWidget);
    await mount(t, scope: WorldbookManagementScope.novel(b), novelName: 'B');
    expect(key('worldbook-$bi'), findsOneWidget);
    expect(key('worldbook-$ai'), findsNothing);
  });

  testWidgets(
      'read failure and retry are not empty; refresh failure preserves rows',
      (t) async {
    final id = await book('保留资料');
    access.readFails = true;
    await mount(t);
    expect(find.textContaining('列表读取失败'), findsOneWidget);
    expect(find.textContaining('暂无世界书'), findsNothing);
    access.readFails = false;
    await tap(t, find.text('重试读取'));
    expect(key('worldbook-$id'), findsOneWidget);
    access.readFails = true;
    await tap(t, key('worldbooks-refresh'));
    expect(key('worldbook-$id'), findsOneWidget);
    expect(find.textContaining('仍显示上次'), findsOneWidget);
  });

  testWidgets(
      'normal and abnormal summaries are both accessible, full details and no edit button',
      (t) async {
    final id = await book('异常书');
    await (db.update(db.worldbooks)..where((w) => w.id.equals(id))).write(
        const WorldbooksCompanion(
            entries: Value('{broken'), loadMode: Value('bad')));
    await mount(t);
    expect(find.textContaining('loadMode 不合法'), findsOneWidget);
    await openBook(t, id);
    await tap(t, key('worldbook-menu'));
    await tap(t, find.text('世界书信息'));
    expect(find.textContaining('内部 ID：$id'), findsOneWidget);
    expect(find.textContaining('条目数：未知'), findsWidgets);
    await tap(t, find.text('关闭'));
    expect(find.text('编辑'), findsNothing);
    await requestDelete(t);
    await tap(t, key('worldbook-delete-confirm'));
    expect(find.textContaining('不能安全核实'), findsOneWidget);
    expect(
        (await api.inspectManagedWorldbooks(global)).single.issues, isNotEmpty);
  });

  testWidgets(
      'create validates whitespace and discard confirmation produces no writes',
      (t) async {
    await mount(t);
    await tap(t, key('worldbooks-create'));
    await tap(t, key('worldbook-save'));
    expect(find.text('请填写世界书名称'), findsOneWidget);
    await t.enterText(key('worldbook-name'), '   ');
    await tap(t, key('worldbook-save'));
    expect(access.creates, 0);
    await t.enterText(key('worldbook-name'), '未提交');
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.text('放弃新建？'), findsOneWidget);
    await tap(t, find.text('取消'));
    expect(find.byType(WorldbookCreatePage), findsOneWidget);
    await t.binding.handlePopRoute();
    await settle(t);
    await tap(t, find.text('放弃新建'));
    expect(await api.inspectManagedWorldbooks(global), isEmpty);
    expect(access.creates, 0);
  });

  testWidgets(
      'create double click and Back during write keep one pending operation, success refresh failure retains ID',
      (t) async {
    await mount(t);
    await tap(t, key('worldbooks-create'));
    await t.enterText(key('worldbook-name'), '已经保存');
    access.hold = Completer<void>();
    access.failRefreshAfterWrite = true;
    await t.ensureVisible(key('worldbook-save'));
    await t.tap(key('worldbook-save'));
    await t.tap(key('worldbook-save'));
    await t.pump();
    await t.binding.handlePopRoute();
    await t.pump();
    expect(find.byType(WorldbookCreatePage), findsOneWidget);
    expect(access.creates, 1);
    access.hold!.complete();
    await settle(t);
    expect(find.byType(WorldbookCreatePage), findsNothing);
    expect(find.textContaining('新建成功'), findsOneWidget);
    expect(find.textContaining('列表刷新失败'), findsOneWidget);
    final saved = (await api.inspectManagedWorldbooks(global)).single;
    expect(find.textContaining(saved.id), findsOneWidget);
    expect(saved.entryCount, 0);
  });

  testWidgets(
      'create lost acknowledgement disables submit and only offers read verification',
      (t) async {
    await mount(t);
    await tap(t, key('worldbooks-create'));
    await t.enterText(key('worldbook-name'), '回执未知');
    access.loseCreate = true;
    await tap(t, key('worldbook-save'));
    expect(find.textContaining('新建结果不明'), findsOneWidget);
    expect(t.widget<FilledButton>(key('worldbook-save')).onPressed, isNull);
    await scrollTo(t, find.text('返回列表核实'));
    await tap(t, find.text('返回列表核实'));
    expect(find.byType(WorldbookCreatePage), findsNothing);
    expect(access.creates, 1);
    expect(await api.inspectManagedWorldbooks(global), hasLength(1));
  });

  testWidgets('private create uses current novel scope and never edits novelId',
      (t) async {
    final n = await api.createNovel(name: '当前小说', data: {});
    await mount(t, scope: WorldbookManagementScope.novel(n), novelName: '当前小说');
    await tap(t, key('worldbooks-create'));
    await t.enterText(key('worldbook-name'), '私有空书');
    expect(
        find.byType(TextFormField),
        findsNWidgets(
            2)); // Only name and description are editable text; no ID input.
    await tap(t, key('worldbook-save'));
    expect(await api.inspectManagedWorldbooks(global), isEmpty);
    expect(
        (await api.inspectManagedWorldbooks(WorldbookManagementScope.novel(n)))
            .single
            .name,
        '私有空书');
  });

  testWidgets(
      'global copies to real novel twice, keeps distinct copies; copy cancel writes nothing',
      (t) async {
    final n = await api.createNovel(name: '真实目标小说', data: {}),
        id = await book('可复用原件');
    await mount(t,
        scope: WorldbookManagementScope.novel(n), novelName: '真实目标小说');
    for (var attempt = 0; attempt < 2; attempt++) {
      await tap(t, key('worldbooks-copy'));
      await tap(t, key('copy-source-$id'));
      await scrollTo(t, key('worldbook-copy-submit'));
      await tap(t, key('worldbook-copy-submit'));
      expect(find.textContaining('不会自动修改游戏会话挂载'), findsWidgets);
      if (attempt == 0) {
        await tap(t, find.text('取消'));
        expect(access.copies, 0);
        await scrollTo(t, key('worldbook-copy-submit'));
        await tap(t, key('worldbook-copy-submit'));
      }
      await tap(t, key('worldbook-copy-confirm'));
      await t.binding.handlePopRoute();
      await settle(t);
    }
    final copies =
        await api.inspectManagedWorldbooks(WorldbookManagementScope.novel(n));
    expect(copies, hasLength(2));
    expect(copies.map((b) => b.id).toSet(), hasLength(2));
    expect(access.copies, 2);
  });

  testWidgets(
      'private copy chooses only global original and fixed current novel',
      (t) async {
    final a = await api.createNovel(name: 'A', data: {}),
        b = await api.createNovel(name: 'B', data: {});
    final original = await book('同名'), foreign = await book('同名', novel: b);
    await mount(t, scope: WorldbookManagementScope.novel(a), novelName: 'A');
    await tap(t, key('worldbooks-copy'));
    expect(key('copy-source-$foreign'), findsNothing);
    await tap(t, key('copy-source-$original'));
    await scrollTo(t, key('worldbook-copy-submit'));
    await tap(t, key('worldbook-copy-submit'));
    await tap(t, key('worldbook-copy-confirm'));
    expect(
        await api.inspectManagedWorldbooks(WorldbookManagementScope.novel(a)),
        hasLength(1));
    expect(
        await api.inspectManagedWorldbooks(WorldbookManagementScope.novel(b)),
        hasLength(1));
  });

  testWidgets(
      'delete cancellation and changed object keep row; old confirmation token cannot be replaced',
      (t) async {
    final id = await book('完整名称');
    await mount(t);
    await openBook(t, id);
    await requestDelete(t);
    expect(find.textContaining('世界书 ID：$id'), findsWidgets);
    await tap(t, find.text('取消'));
    expect(access.deletes, 0);
    await requestDelete(t);
    final old =
        (await api.getManagedWorldbookSummary(scope: global, bookId: id))!;
    await api.saveWorldbook(
        id: id,
        name: '并发修改',
        entries: [],
        expectedBase: await api.inspectManagedWorldbookEntries(
            scope: const WorldbookManagementScope.global(), bookId: id));
    await tap(t, key('worldbook-delete-confirm'));
    expect(access.confirmedToken, old.deletionToken);
    expect(find.textContaining('数据已变化'), findsOneWidget);
    expect(
        (await api.getManagedWorldbookSummary(scope: global, bookId: id))!.name,
        '并发修改');
    await tap(t, key('worldbook-menu'));
    expect(
        t.widget<PopupMenuItem<String>>(key('worldbook-detail-delete')).enabled,
        isFalse);
    await t.binding.handlePopRoute();
    await settle(t);
  });

  testWidgets(
      'referenced delete shows protection and never hides row or cleans mount',
      (t) async {
    final id = await book('受保护');
    final card = (await api.createCard({'name': '角色'}))['id'] as String;
    final s = await api
        .createSession(mode: 'single', memberIds: [card], worldbookIds: [id]);
    await mount(t);
    await openBook(t, id);
    await requestDelete(t);
    await tap(t, key('worldbook-delete-confirm'));
    expect(find.textContaining('仍被引用，不能删除'), findsOneWidget);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(key('worldbook-$id'), findsOneWidget);
    expect(await api.getSessionWorldbookIds(s.id), [id]);
  });

  testWidgets(
      'uncertain delete remains visible, requires explicit reload and never automatically re-deletes',
      (t) async {
    final id = await book('未知删除');
    access.deletionResult = ManagedWorldbookDeleteResult.uncertain;
    await mount(t);
    await openBook(t, id);
    await requestDelete(t);
    await tap(t, key('worldbook-delete-confirm'));
    expect(find.textContaining('删除结果不确定'), findsOneWidget);
    expect(access.deletes, 1);
    await tap(t, key('worldbook-menu'));
    expect(
        t.widget<PopupMenuItem<String>>(key('worldbook-detail-delete')).enabled,
        isFalse);
    await t.binding.handlePopRoute();
    await settle(t);
    await tap(t, key('worldbook-detail-reload'));
    expect(access.deletes, 1);
  });

  testWidgets(
      'novel invalidation blocks writes from existing route with clear message',
      (t) async {
    final n = await api.createNovel(name: '即将失效', data: {});
    await mount(t, scope: WorldbookManagementScope.novel(n), novelName: '即将失效');
    await api.deleteNovel(n);
    await tap(t, key('worldbooks-refresh'));
    expect(find.textContaining('当前小说已失效'), findsOneWidget);
    expect(t.widget<FilledButton>(key('worldbooks-create')).onPressed, isNull);
  });

  testWidgets('detail return retains name search and scroll offset', (t) async {
    final ids = <String>[];
    for (var i = 0; i < 18; i++) {
      ids.add(await book('目录 ${i.toString().padLeft(2, '0')}'));
    }
    await mount(t);
    await t.enterText(key('worldbooks-search'), '目录');
    await t.pumpAndSettle();
    await scrollTo(t, key('worldbook-${ids[12]}'));
    await Scrollable.ensureVisible(t.element(key('worldbook-${ids[12]}')),
        alignment: 0.5);
    await t.pumpAndSettle();
    final list = find.byKey(const PageStorageKey('worldbooks-global'));
    final before = t.widget<ListView>(list).controller!.offset;
    await tap(t, key('worldbook-${ids[12]}'));
    await t.binding.handlePopRoute();
    await settle(t);
    expect(t.widget<ListView>(list).controller!.offset, closeTo(before, 1));
    t.widget<ListView>(list).controller!.jumpTo(0);
    await t.pumpAndSettle();
    expect(
        t.widget<TextField>(key('worldbooks-search')).controller!.text, '目录');
  });

  testWidgets(
      'disposed page during pending write never corrupts the next novel context',
      (t) async {
    final a = await api.createNovel(name: 'A', data: {}),
        b = await api.createNovel(name: 'B', data: {});
    await mount(t, scope: WorldbookManagementScope.novel(a), novelName: 'A');
    await tap(t, key('worldbooks-create'));
    await t.enterText(key('worldbook-name'), 'A 回执');
    access.hold = Completer<void>();
    await t.ensureVisible(key('worldbook-save'));
    await t.tap(key('worldbook-save'));
    await t.pump();
    await t.pumpWidget(const SizedBox());
    await t.pump();
    access.hold!.complete();
    await settle(t);
    await mount(t, scope: WorldbookManagementScope.novel(b), novelName: 'B');
    expect(find.textContaining('暂无世界书'), findsOneWidget);
    expect(find.textContaining('新建成功'), findsNothing);
    expect(
        await api.inspectManagedWorldbooks(WorldbookManagementScope.novel(a)),
        hasLength(1));
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'production Chat → session worldbooks → return preserves same Workspace and draft',
      (t) async {
    final n = await api.createNovel(name: '聊天作品', data: {});
    final card =
        (await api.createCard({'name': '角色'}, novelId: n))['id'] as String;
    final session = await api.createSession(
        mode: 'single', memberIds: [card], novelId: n, name: '保留聊天');
    // Use the production shell and its actual novel/chat route.
    await mainApp(t);
    await tap(t, find.text('作品'));
    await tap(t, key('novel-$n'));
    await scrollTo(t, key('session-${session.id}'));
    await tap(t, key('session-${session.id}'));
    final w = t.widget<ChatPage>(find.byType(ChatPage)).workspace;
    await t.enterText(key('chat-draft'), '尚未发送的草稿');
    await t.pump(const Duration(seconds: 1));
    await tap(t, key('chat-top-config'));
    await tap(t, find.text('会话设置'));
    await scrollTo(t, find.text('世界书'));
    await tap(t, find.text('世界书'));
    await scrollTo(t, key('open-novel-worldbooks'));
    await tap(t, key('open-novel-worldbooks'));
    expect(find.byType(WorldbookManagementPage), findsOneWidget);
    await t.binding.handlePopRoute();
    await settle(t);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(identical(t.widget<ChatPage>(find.byType(ChatPage)).workspace, w),
        isTrue);
    expect(w.draft, '尚未发送的草稿');
    expect(t.widget<TextField>(key('chat-draft')).controller!.text, '尚未发送的草稿');
    expect(w.draftOwnership.retired, isFalse);
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  testWidgets(
      'copy lost acknowledgement blocks another submission and returning only reads',
      (t) async {
    final n = await api.createNovel(name: '目标', data: {});
    final id = await book('原件');
    await mount(t, scope: WorldbookManagementScope.novel(n), novelName: '目标');
    await tap(t, key('worldbooks-copy'));
    await tap(t, key('copy-source-$id'));
    await tap(t, key('worldbook-copy-submit'));
    access.loseCopy = true;
    await tap(t, key('worldbook-copy-confirm'));
    expect(find.textContaining('复制结果不明'), findsOneWidget);
    expect(
        t.widget<FilledButton>(key('worldbook-copy-submit')).onPressed, isNull);
    await scrollTo(t, find.text('返回列表核实'));
    await tap(t, find.text('返回列表核实'));
    expect(access.copies, 1);
    expect(
        await api.inspectManagedWorldbooks(WorldbookManagementScope.novel(n)),
        hasLength(1));
  });

  testWidgets(
      'delete double click and system Back keep the owner until result then report refresh failure',
      (t) async {
    final id = await book('删除后刷新失败');
    await mount(t);
    await openBook(t, id);
    await requestDelete(t);
    access.hold = Completer<void>();
    access.failRefreshAfterWrite = true;
    await t.tap(key('worldbook-delete-confirm'));
    await t.pump();
    await t.binding.handlePopRoute();
    await t.pump();
    expect(find.byType(WorldbookDetailPage), findsOneWidget);
    expect(access.deletes, 1);
    access.hold!.complete();
    await settle(t);
    expect(find.byType(WorldbookDetailPage), findsNothing);
    expect(find.textContaining('删除成功'), findsOneWidget);
    expect(key('worldbook-$id'),
        findsOneWidget); // retained, visibly stale snapshot
    expect(find.textContaining('列表刷新失败'), findsOneWidget);
    expect(await api.getManagedWorldbookSummary(scope: global, bookId: id),
        isNull);
  });

  testWidgets('replacement novel page rejects the former read response',
      (t) async {
    final a = await api.createNovel(name: 'A', data: {}),
        b = await api.createNovel(name: 'B', data: {});
    final ai = await book('A 迟到', novel: a), bi = await book('B 当前', novel: b);
    final held = Completer<List<ManagedWorldbookSummary>>();
    access.read =
        (s) => s.novelId == a ? held.future : api.inspectManagedWorldbooks(s);
    await t.pumpWidget(MaterialApp(
        home: WorldbookManagementPage(
            api: api,
            scope: WorldbookManagementScope.novel(a),
            access: access,
            novelName: 'A')));
    await t.pump();
    await t.pumpWidget(MaterialApp(
        home: WorldbookManagementPage(
            api: api,
            scope: WorldbookManagementScope.novel(b),
            access: access,
            novelName: 'B')));
    await settle(t);
    held.complete(
        await api.inspectManagedWorldbooks(WorldbookManagementScope.novel(a)));
    await settle(t);
    expect(key('worldbook-$bi'), findsOneWidget);
    expect(key('worldbook-$ai'), findsNothing);
    expect(find.text('小说私有 · B'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'creation receipt stays on list and never attaches to an unrelated book detail',
      (t) async {
    final old = await book('原件');
    await mount(t);
    await t.enterText(key('worldbooks-search'), '原件');
    await tap(t, key('worldbooks-create'));
    await t.enterText(key('worldbook-name'), '另一部新书');
    await tap(t, key('worldbook-save'));
    expect(find.textContaining('新建成功'), findsOneWidget);
    expect(t.testTextInput.isVisible, isFalse);
    await openBook(t, old);
    expect(find.textContaining('新建成功'), findsNothing);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(
        t.widget<TextField>(key('worldbooks-search')).controller!.text, '原件');
    expect(t.testTextInput.isVisible, isFalse);
  });

  for (final width in [411.0, 320.0]) {
    testWidgets(
        '$width dp with ${width == 320 ? '150%' : 'normal'} text: long owner/name, keyboard, copy/delete dialogs reachable',
        (t) async {
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final long = List.filled(8, '非常长的名称与归属').join();
      final n = await api.createNovel(name: long, data: {}),
          id = await book(long, novel: null);
      await t.pumpWidget(MaterialApp(
          theme: museTheme(),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(width == 320 ? 1.5 : 1)),
              child: child!),
          home: WorldbookManagementPage(
              api: api,
              scope: WorldbookManagementScope.novel(n),
              access: access)));
      await settle(t);
      await tap(t, key('worldbooks-copy'));
      await tap(t, key('copy-source-$id'));
      await scrollTo(t, key('worldbook-copy-submit'));
      await tap(t, key('worldbook-copy-submit'));
      await tap(t, find.text('取消'));
      await t.binding.handlePopRoute();
      await settle(t);
      final privateId = await book(long, novel: n);
      await tap(t, key('worldbooks-refresh'));
      await openBook(t, privateId);
      await requestDelete(t);
      await tap(t, find.text('取消'));
      await t.binding.handlePopRoute();
      await settle(t);
      await scrollTo(t, key('worldbooks-create'));
      await tap(t, key('worldbooks-create'));
      await t.enterText(key('worldbook-name'), long);
      await t.showKeyboard(key('worldbook-description'));
      await scrollTo(t, key('worldbook-save'));
      expect(key('worldbook-save').hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await settle(t);
    });
  }
}
