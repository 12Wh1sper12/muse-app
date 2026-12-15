import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/greeting_preview.dart';
import 'package:muse_app/application/novel_characters.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/muse_app.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/characters/character_library_page.dart';
import 'package:muse_app/ui/characters/character_import_page.dart';
import 'package:muse_app/ui/characters/character_detail_page.dart';
import 'package:muse_app/ui/chat/chat_page.dart';

class _OpeningFault extends QueryInterceptor {
  bool fail = false;
  @override
  Future<int> runInsert(
      QueryExecutor executor, String sql, List<Object?> args) {
    if (fail && sql.contains('"messages"')) {
      throw StateError('test opening write');
    }
    return executor.runInsert(sql, args);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late Directory root;
  late _OpeningFault fault;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('muse-fui2-');
    fault = _OpeningFault();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(fault));
    api = ApiClient.forDatabase(db, cardArtStore: CardArtStore(root.path));
  });
  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 100; i++) {
      await t.pump(const Duration(milliseconds: 30));
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty &&
          find.text('正在保存…').evaluate().isEmpty &&
          find.text('正在加入…').evaluate().isEmpty &&
          find.text('正在创建…').evaluate().isEmpty &&
          i > 12) {
        break;
      }
    }
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    if (target.evaluate().isEmpty) {
      await t.scrollUntilVisible(target, 200,
          scrollable: find.byType(Scrollable).last);
    }
    await t.ensureVisible(target);
    await t.runAsync(() async {
      await t.tap(target);
      await Future<void>.delayed(const Duration(milliseconds: 40));
    });
    await settle(t);
  }

  Future<void> mountImport(WidgetTester t, List<int> bytes, String name) async {
    await t.pumpWidget(MaterialApp(
        theme: museTheme(),
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    child: const Text('打开导入'),
                    onPressed: () => Navigator.push<String>(
                        context,
                        MaterialPageRoute(
                            builder: (_) => CharacterImportPage(
                                api: api,
                                pickFile: () async =>
                                    (bytes: bytes, name: name)))))))));
    await tap(t, find.text('打开导入'));
    await tap(t, find.byKey(const Key('pick-character-file')));
  }

  Future<String> global(
          {String name = '林灯',
          String opening = '“欢迎。”',
          List<String> alternates = const []}) async =>
      (await api.createCard({
        'name': name,
        'description': '守书人',
        'first_mes': opening,
        'alternate_greetings': alternates,
        'unknown': {
          'keep': [1, 2]
        },
        'extensions': {
          'vendor': {'value': 42}
        }
      }))['id'] as String;
  Future<String> associate(String novel, String id) async {
    final source =
        (await api.globalWritingSources()).firstWhere((c) => c['id'] == id);
    return NovelCharacters(api).add(novel, id, source['revision_id'] as String);
  }

  test('作品添加复用固定修订；双击/复开不重复，多作品副本独立且原卡不变', () async {
    final id = await global();
    final a = await api.createNovel(name: '甲', data: {}),
        b = await api.createNovel(name: '乙', data: {});
    final source = (await api.globalWritingSources()).single;
    final revision = source['revision_id'] as String;
    await api.updateCard(id, {'description': '更新后的原卡'});
    final added = await Future.wait([
      NovelCharacters(api).add(a, id, revision),
      NovelCharacters(api).add(a, id, revision)
    ]);
    expect(added[0], added[1]);
    expect(await NovelCharacters(api).add(a, id, revision), added[0]);
    final second = await NovelCharacters(api).add(b, id, revision);
    expect(second, isNot(added[0]));
    expect((await api.getCard(added[0]))['description'], '守书人');
    expect((await api.getCard(added[0]))['extensions'],
        source['data']['extensions']);
    expect((await api.getCard(id))['description'], '更新后的原卡');
    expect((await api.writingCharacters(a)), hasLength(1));
    expect(
        (await db.select(db.characterCards).get())
            .where((c) => c.id == id)
            .single
            .novelId,
        isNull);
  });
  test('作品不存在时添加失败，不产生角色副本', () async {
    final id = await global();
    final source = (await api.globalWritingSources()).single;
    await expectLater(
        NovelCharacters(api)
            .add('missing', id, source['revision_id'] as String),
        throwsA(isA<Exception>()));
    expect(await db.select(db.characterCards).get(), hasLength(1));
  });
  test('作品开场与会话在同一事务；失败回滚；群聊原成员和模式保留', () async {
    final a = await global(name: '甲'), b = await global(name: '乙');
    final novel = await api.createNovel(
        name: '群像', data: {'mode': 'group', 'speakerStrategy': 'manual'});
    final ca = await associate(novel, a), cb = await associate(novel, b);
    final preview = await GreetingPreview.load(api, ca);
    fault.fail = true;
    await expectLater(
        api.createSessionFromNovel(novel,
            memberIds: [ca, cb], openingCardId: ca, opening: preview.selected),
        throwsStateError);
    expect(await api.listNovelSessions(novel), isEmpty);
    fault.fail = false;
    final session = await api.createSessionFromNovel(novel,
        memberIds: [ca, cb], openingCardId: ca, opening: preview.selected);
    final saved = (await api.listNovelSessions(novel)).single;
    expect(saved.mode, 'group');
    expect(saved.memberIds, [ca, cb]);
    final messages = await api.getMessages(session.sessionId);
    expect(messages, hasLength(1));
    expect(messages.single.characterId, ca);
    expect(messages.single.content, preview.selected.text);
    await expectLater(
        api.createSessionFromNovel(novel,
            memberIds: [ca], openingCardId: cb, opening: preview.selected),
        throwsStateError);
    expect(await api.listNovelSessions(novel), hasLength(1));
  });
  testWidgets('角色库搜索、详情长文与私有角色隔离', (t) async {
    final id = (await t.runAsync(() async {
      final id = await global();
      final novel = await api.createNovel(name: '私有', data: {});
      await api.createCard({'name': '私有角色'}, novelId: novel);
      await global(name: '沈岸');
      return id;
    }))!;
    await t.pumpWidget(
        MaterialApp(theme: museTheme(), home: CharacterLibraryPage(api: api)));
    await settle(t);
    expect(find.text('私有角色'), findsNothing);
    await tap(t, find.byKey(const Key('character-search-toggle')));
    await t.enterText(find.byKey(const Key('character-search')), '林灯');
    await t.pumpAndSettle();
    expect(find.text('沈岸'), findsNothing);
    await tap(t, find.byKey(Key('character-$id')));
    expect(find.byType(CharacterDetailPage), findsOneWidget);
    expect(find.text('守书人'), findsOneWidget);
    await tap(t, find.text('开场'));
    expect(find.textContaining('开场'), findsWidgets);
  });
  testWidgets('导入预览不落库；确认双击只保存一次并保留完整原件及未知字段', (t) async {
    final bytes = utf8.encode(jsonEncode({
      'spec': 'chara_card_v3',
      'outer_unknown': 7,
      'data': {
        'name': '文件角色',
        'first_mes': '你好',
        'extensions': {
          'vendor': {'keep': 42}
        }
      }
    }));
    await mountImport(t, bytes, 'card.json');
    expect(find.text('文件角色'), findsOneWidget);
    expect(await t.runAsync(() => db.select(db.characterCards).get()), isEmpty);
    final target = find.byKey(const Key('confirm-character-import'));
    await t.scrollUntilVisible(target, 200,
        scrollable: find.byType(Scrollable).last);
    final confirm = t.widget<FilledButton>(target).onPressed!;
    await t.runAsync(() async {
      confirm();
      confirm();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await settle(t);
    expect((await t.runAsync(api.listGameCards))!, hasLength(1));
    final archive =
        (await t.runAsync(() => db.select(db.cardArchives).get()))!.single;
    expect(archive.rawJson, utf8.decode(bytes));
    final saved = (await t.runAsync(api.listGameCards))!.single;
    expect((await t.runAsync(() => api.getCard(saved.id)))!['extensions'], {
      'vendor': {'keep': 42}
    });
  });
  testWidgets('同指纹重复导入需要显式选择副本；默认按钮不可用，既有条目不覆盖', (t) async {
    final bytes = utf8.encode('{"name":"重复角色","description":"原件"}');
    await t.runAsync(() => api.importCardFile(bytes, 'repeat.json'));
    await mountImport(t, bytes, 'repeat.json');
    final target = find.byKey(const Key('confirm-character-import'));
    await t.scrollUntilVisible(target, 200,
        scrollable: find.byType(Scrollable).last);
    expect(t.widget<FilledButton>(target).onPressed, isNull);
    await tap(t, find.byKey(const Key('allow-import-copy')));
    await tap(t, target);
    expect((await t.runAsync(api.listGameCards))!, hasLength(2));
    expect(
        (await t.runAsync(api.listGameCards))!
            .every((c) => c.description == '原件'),
        isTrue);
  });
  for (final data in ['{bad', '{}', '{"name":42}']) {
    testWidgets('损坏/无内容/错误字段拒绝且没有脏记录：$data', (t) async {
      await mountImport(t, utf8.encode(data), 'bad.json');
      expect(find.textContaining('无法导入：'), findsOneWidget);
      expect(
          await t.runAsync(() => db.select(db.characterCards).get()), isEmpty);
      expect(await t.runAsync(() => db.select(db.cardArchives).get()), isEmpty);
    });
  }
  testWidgets('超32MiB导入在解析前拒绝，不写记录', (t) async {
    await mountImport(t, Uint8List(32 * 1024 * 1024 + 1), 'large.png');
    expect(find.textContaining('无法导入：'), findsOneWidget);
    expect(await t.runAsync(() => db.select(db.cardFileOperations).get()),
        isEmpty);
  });
  testWidgets('作品添加角色→所选开场→正式Chat；预览不写消息，双击不重复', (t) async {
    final novel = (await t.runAsync(() async {
      final novel =
          await api.createNovel(name: '开场故事', data: {'mode': 'single'});
      await global(opening: '短开场', alternates: ['长开场\n' * 90, '另一个开始']);
      return novel;
    }))!;
    await t.pumpWidget(
        MuseApp(legacyHome: true, api: api, versionHistory: MessageVersionHistory(db)));
    await settle(t);
    await tap(t, find.widgetWithText(NavigationDestination, '作品'));
    await tap(t, find.byKey(Key('novel-$novel')));
    await tap(t, find.byKey(const Key('manage-novel-characters')));
    final id = (await t.runAsync(api.listGameCards))!.single.id;
    await tap(t, find.byKey(Key('character-$id')));
    await tap(t, find.byKey(const Key('add-character-to-novel')));
    await t.pageBack();
    await settle(t);
    await t.pageBack();
    await settle(t);
    expect(find.text('林灯'), findsWidgets);
    await tap(t, find.byKey(const Key('create-novel-session')));
    await tap(t, find.byKey(const Key('novel-opening-next')));
    expect(find.textContaining('长开场'), findsOneWidget);
    expect(await t.runAsync(() => db.select(db.messages).get()), isEmpty);
    await tap(t, find.byKey(const Key('novel-opening-next')));
    await tap(t, find.text('创建并进入'));
    expect(find.byType(ChatPage), findsOneWidget);
    final session =
        (await t.runAsync(() => api.listNovelSessions(novel)))!.single;
    final own = (await t.runAsync(() => api.writingCharacters(novel)))!.single;
    expect(session.memberIds, [own['id']]);
    expect(
        (await t.runAsync(() => api.getMessages(session.id)))!.single.content,
        '另一个开始');
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.byKey(Key('session-${session.id}')), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });
  testWidgets('320dp/150%长名角色、表单空值、底部作品按钮不遮内容', (t) async {
    t.view.physicalSize = const Size(320, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final id = (await t.runAsync(() => global(name: '很长的角色名称' * 8)))!;
    await t.pumpWidget(MaterialApp(
        theme: museTheme(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!),
        home: CharacterLibraryPage(api: api)));
    await settle(t);
    await tap(t, find.byKey(Key('character-$id')));
    expect(t.takeException(), isNull);
    await t.pumpWidget(
        MuseApp(legacyHome: true, api: api, versionHistory: MessageVersionHistory(db)));
    await settle(t);
    final scaffold = t.widget<Scaffold>(find.byType(Scaffold).first);
    expect(scaffold.floatingActionButton, isNull);
    expect(scaffold.bottomNavigationBar, isA<NavigationBar>());
    await tap(t, find.widgetWithText(NavigationDestination, '作品'));
    await tap(t, find.byKey(const Key('create-novel')));
    expect(
        t
            .widget<TextFormField>(find.byKey(const Key('novel-name')))
            .controller!
            .text,
        isEmpty);
    expect(
        t
            .widget<TextFormField>(find.byKey(const Key('novel-description')))
            .controller!
            .text,
        isEmpty);
  });
  test('真实PNG/V3及JSON/V2导入，文件库重开后角色/来源修订/头像/未知字段保留', () async {
    final file = File('${root.path}/persistent.db');
    var local = AppDatabase.forTesting(NativeDatabase(file));
    var port =
        ApiClient.forDatabase(local, cardArtStore: CardArtStore(root.path));
    try {
      final png = await File('test/fixtures/cards/fui2-lindeng-v3.png')
          .readAsBytes();
      final imported = await port.importCardFile(png, 'v3.png');
      final json = await File('test/fixtures/cards/fui2-shenan-v2.json')
          .readAsBytes();
      await port.importCardFile(json, 'v2.json');
      final novel = await port.createNovel(name: '持久作品', data: {});
      final source = (await port.globalWritingSources())
          .firstWhere((c) => c['id'] == imported.id);
      final own = await NovelCharacters(port)
          .add(novel, imported.id, source['revision_id'] as String);
      await local.close();
      local = AppDatabase.forTesting(NativeDatabase(file));
      port =
          ApiClient.forDatabase(local, cardArtStore: CardArtStore(root.path));
      expect(await port.listGameCards(), hasLength(2));
      final card = await port.getCard(own);
      expect(card['spec'], 'chara_card_v3');
      expect(card['character_version'], '2.7');
      expect(card['unknown_nested'], {
        'value': ['preserve', 7]
      });
      expect(
          (await port.cardAvatarFile(card['avatar'] as String))!.existsSync(),
          isTrue);
      expect((await port.writingCharacters(novel)).single['source_revision_id'],
          source['revision_id']);
      final archives = await local.select(local.cardArchives).get();
      expect(
          archives.any((a) => jsonDecode(a.rawJson)['outer_unknown'] != null),
          isTrue);
    } finally {
      await local.close();
    }
  });
}
