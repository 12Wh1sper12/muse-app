import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/ui/characters/character_detail_page.dart';
import 'package:muse_app/ui/characters/character_editor_page.dart';
import 'package:muse_app/ui/characters/character_library_page.dart';
import 'package:muse_app/ui/chat/muse_chat_app.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/library/novel_detail_page.dart';
import 'package:muse_app/ui/muse_theme.dart';

import 'card_foundation_test.dart' show cardPng;

class _TestArtStore extends CardArtStore {
  _TestArtStore(super.rootDir);

  bool failNextPublish = false;

  @override
  Future<void> publish(
      String operationId, String relativePath, Uint8List bytes) {
    if (failNextPublish) {
      failNextPublish = false;
      throw const FileSystemException('测试立绘保存失败');
    }
    return super.publish(operationId, relativePath, bytes);
  }
}

class _LocalApi extends ApiClient {
  _LocalApi(super.db, _TestArtStore art)
      : covers = CardArtStore(art.rootDir, subdir: 'covers'),
        super.forDatabase(cardArtStore: art);

  final CardArtStore covers;

  @override
  Future<CardArtStore?> get coverStore async => covers;
}

Finder _key(String value) => find.byKey(Key(value));

Future<void> _waitFor(WidgetTester t, Finder target, {bool absent = false}) async {
  final timer = Stopwatch()..start();
  do {
    await t.pump(const Duration(milliseconds: 25));
    if (target.evaluate().isEmpty == absent) {
      await t.pump(const Duration(milliseconds: 350));
      return;
    }
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)));
  } while (timer.elapsed < const Duration(seconds: 10));
  fail('Timed out waiting for $target');
}

Future<void> _reveal(WidgetTester t, Finder target) async {
  if (target.evaluate().isEmpty) {
    await t.scrollUntilVisible(target, 200,
        scrollable: find.byType(Scrollable).first);
  }
  await t.ensureVisible(target);
  await t.pump();
}

Future<void> _tap(WidgetTester t, Finder target) async {
  await _reveal(t, target);
  await t.runAsync(() async {
    await t.tap(target);
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });
  await t.pump();
  await t.pump(const Duration(milliseconds: 350));
}

Future<void> _type(WidgetTester t, String key, String text) async {
  final field = _key(key);
  await _reveal(t, field);
  await t.enterText(field, text);
  await t.pump();
}

Future<void> _open<T extends Object?>(WidgetTester t, Widget page,
    {double width = 411, double scale = 1, ValueChanged<T?>? onResult}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 920);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPhysicalSize);
  await t.pumpWidget(MaterialApp(
    key: UniqueKey(),
    theme: museTheme(),
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async {
              final result = await Navigator.push<T>(
                  context, MaterialPageRoute<T>(builder: (_) => page));
              onResult?.call(result);
            },
            child: const Text('打开测试页面'),
          ),
        ),
      ),
    ),
  ));
  await _tap(t, find.text('打开测试页面'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late Directory root;
  late _TestArtStore art;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('muse-milestone-a-');
    art = _TestArtStore(root.path);
    db = AppDatabase.forValidation();
    api = _LocalApi(db, art);
  });

  tearDown(() async {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await db.close();
    for (var attempt = 0; attempt < 10; attempt++) {
      try {
        if (await root.exists()) {
          await root.delete(recursive: true);
        }
        break;
      } on FileSystemException catch (e) {
        if (e.osError?.errorCode != 32 || attempt == 9) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    }
  });

  Future<({Uint8List bytes, String ext})> image() async =>
      (bytes: cardPng(null), ext: 'png');

  Future<List<Map<String, dynamic>>> models() async => [
        {'id': 'enabled-model', 'enabled': true},
        {'id': 'disabled-model', 'enabled': false},
      ];

  LibraryNavigation navigation() =>
      LibraryNavigation(api: api, versionHistory: MessageVersionHistory(db));

  Future<String> createCard(String name, {String? novelId}) async =>
      (await api.createCard({'name': name}, novelId: novelId))['id'] as String;

  testWidgets('global character saves staged art, retries in place and edits a revision',
      (t) async {
    String? result;
    art.failNextPublish = true;
    await _open<String>(t, CharacterEditorPage(
        api: api, pickImage: image, loadModels: models),
        onResult: (id) => result = id);
    await _waitFor(t, _key('character-field-name'));
    await _tap(t, _key('character-pick-avatar'));
    await _type(t, 'character-field-name', ' 林灯 ');
    await _tap(t, _key('character-tab-openings'));
    await _tap(t, _key('character-add-alternate'));
    await _type(t, 'character-alternate-0', ' 另一句开场 ');
    await _tap(t, _key('character-tab-agent'));
    await _type(t, 'character-field-private', ' 仅角色知晓 ');
    await _tap(t, _key('character-field-default-model'));
    expect(find.text('disabled-model'), findsNothing);
    await _tap(t, find.text('enabled-model').last);
    await _tap(t, _key('character-save'));
    await _waitFor(t, find.textContaining('角色文字已保存，图片上传失败'));
    final id = (await t.runAsync(api.listGameCards))!.single.id;
    expect(result, isNull);
    expect(await t.runAsync(() => api.listCardRevisions(id)), hasLength(1));
    await _tap(t, _key('character-save'));
    await _waitFor(t, find.text('打开测试页面'));
    expect(result, id);
    expect(await t.runAsync(api.listGameCards), hasLength(1));

    final saved = (await t.runAsync(() => api.getCard(id)))!;
    expect(saved['name'], '林灯');
    expect(saved['private'], '仅角色知晓');
    expect(saved['default_model_id'], 'enabled-model');
    expect(saved['alternate_greetings'], ['另一句开场']);
    final avatarPath = saved['avatar'] as String;
    expect(await t.runAsync(() => art.fileFor(avatarPath).readAsBytes()),
        (await image()).bytes);
    const book = {'name': '背景资料', 'entries': <Object>[]};
    final (revisionIds, bindings) = (await t.runAsync(() async {
      await api.updateCard(id, {'custom_ext': 'keep_me', 'character_book': book});
      await api.createSession(mode: 'single', memberIds: [id], name: '固定修订对话');
      final revisions = await api.listCardRevisions(id);
      final session = await db.select(db.conversations).getSingle();
      return (revisions.map((row) => row.id).toList(),
          decodeBindings(session.memberRevisions));
    }))!;
    expect(bindings[id], revisionIds.last);

    await _open<String>(t, CharacterEditorPage(api: api, cardId: id,
        loadModels: () async => throw StateError('模型列表不可用')));
    await _waitFor(t, _key('character-field-name'));
    await _waitFor(t, find.byType(RawImage));
    await _type(t, 'character-field-description', ' 新的角色简介 ');
    await _tap(t, _key('character-tab-openings'));
    await _tap(t, find.byTooltip('移除此备选开场'));
    await _tap(t, _key('character-tab-agent'));
    await _type(t, 'character-field-private', '   ');
    await _reveal(t, _key('character-field-default-model'));
    expect(find.text('enabled-model（未启用）'), findsOneWidget);
    await _tap(t, _key('character-save'));
    await _waitFor(t, find.text('打开测试页面'));
    final edited = (await t.runAsync(() => api.getCard(id)))!;
    expect(edited['custom_ext'], 'keep_me');
    expect(edited['character_book'], book);
    expect(edited['description'], '新的角色简介');
    expect(edited['default_model_id'], 'enabled-model');
    expect(edited['avatar'], avatarPath);
    expect(edited.containsKey('private'), isFalse);
    expect(edited.containsKey('alternate_greetings'), isFalse);
    final revisions = (await t.runAsync(() => api.listCardRevisions(id)))!;
    expect(revisions, hasLength(revisionIds.length + 1));
    expect(revisions.take(revisionIds.length).map((row) => row.id), revisionIds);
    final session = (await t.runAsync(
        () => db.select(db.conversations).getSingle()))!;
    expect(decodeBindings(session.memberRevisions), bindings);
    await t.pumpWidget(const SizedBox.shrink());
    for (var i = 0; i < 8; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('library creation opens details and editing reloads the card',
      (t) async {
    await _open<void>(t, CharacterLibraryPage(api: api));
    await _waitFor(t, find.text('导入角色卡'));
    expect(_key('import-character'), findsOneWidget);
    await _tap(t, _key('create-character'));
    await _type(t, 'character-field-name', '新角色');
    await _tap(t, _key('character-save'));
    await _waitFor(t, find.byType(CharacterDetailPage));
    await _waitFor(t, find.text('新角色'));
    await _tap(t, _key('edit-character'));
    await _waitFor(t, _key('character-field-name'));
    await _type(t, 'character-field-name', '修订角色');
    await _tap(t, _key('character-save'));
    await _waitFor(t, find.text('修订角色'));
    await t.pageBack();
    await _waitFor(t, find.text('修订角色'));
    expect(find.byType(CharacterLibraryPage), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('dirty editor supports continuing and discarding without writes',
      (t) async {
    final id = (await t.runAsync(() => createCard('原名')))!;
    await _open<String>(
        t, CharacterEditorPage(api: api, cardId: id, loadModels: models));
    await _waitFor(t, _key('character-field-name'));
    await _type(t, 'character-field-name', '未保存姓名');
    await t.pageBack();
    await _waitFor(t, find.text('放弃未保存的修改？'));
    await _tap(t, find.text('继续编辑'));
    expect(t.widget<TextField>(_key('character-field-name')).controller!.text,
        '未保存姓名');
    await t.binding.handlePopRoute();
    await _waitFor(t, find.text('放弃未保存的修改？'));
    await _tap(t, find.text('放弃'));
    await _waitFor(t, find.text('打开测试页面'));
    expect((await t.runAsync(() => api.getCard(id)))!['name'], '原名');
    expect(await t.runAsync(() => api.listCardRevisions(id)), hasLength(1));
    expect(t.takeException(), isNull);
  });

  testWidgets('character deletion blocks session members and archives revisions',
      (t) async {
    final (id, sessionId) = (await t.runAsync(() async {
      final id = await createCard('被引用角色');
      final session =
          await api.createSession(mode: 'single', memberIds: [id], name: '正在使用');
      return (id, session.id);
    }))!;
    bool? result;
    await _open<bool>(t, CharacterDetailPage(api: api, cardId: id),
        onResult: (value) => result = value);
    await _waitFor(t, find.text('被引用角色'));
    await _tap(t, _key('character-more-menu'));
    await _tap(t, find.text('删除角色'));
    await _waitFor(t, find.text('暂时无法删除角色'));
    expect(find.textContaining('仍有 1 段会话'), findsOneWidget);
    expect(find.text('正在使用'), findsOneWidget);
    expect(await t.runAsync(() => api.getCard(id)), isNotEmpty);
    await _tap(t, find.text('知道了'));

    await t.runAsync(() => api.deleteSession(sessionId));
    await _tap(t, _key('character-more-menu'));
    await _tap(t, find.text('删除角色'));
    await _waitFor(t, _key('confirm-delete-character'));
    await _tap(t, _key('confirm-delete-character'));
    await _waitFor(t, find.text('打开测试页面'));
    expect(result, isTrue);
    expect(await t.runAsync(() => api.getCard(id)), isEmpty);
    expect(await t.runAsync(() => api.listCardRevisions(id)), hasLength(1));
    expect(t.takeException(), isNull);
  });

  testWidgets('novel metadata, cover, private character and W1-R1 deletion guard',
      (t) async {
    final (novel, book, external) = (await t.runAsync(() async {
      final novel = await api.createNovel(
          name: '旧作品', description: '旧简介', data: {'mode': 'single'});
      final book = await api.saveWorldbook(novelId: novel, name: '私有世界书');
      final global = await createCard('全局角色');
      final external = await api.createSession(
          mode: 'single', memberIds: [global], worldbookIds: [book]);
      return (novel, book, external.id);
    }))!;
    bool? result;
    await _open<bool>(t, NovelDetailPage(
        api: api, novelId: novel, navigation: navigation(), pickCover: image),
        onResult: (value) => result = value);
    await _waitFor(t, find.text('旧作品'));
    await _tap(t, _key('novel-more-menu'));
    await _tap(t, find.text('编辑作品信息'));
    expect(t.widget<TextFormField>(_key('novel-edit-name')).controller!.text,
        '旧作品');
    await _type(t, 'novel-edit-name', ' ');
    await _tap(t, find.text('保存'));
    expect(find.text('请填写作品名称'), findsOneWidget);
    await _type(t, 'novel-edit-name', ' 新作品 ');
    await _type(t, 'novel-edit-description', ' 新简介 ');
    await _tap(t, _key('novel-edit-speaker-strategy'));
    await _tap(t, find.text('轮流发言').last);
    await _tap(t, find.text('保存'));
    await _waitFor(t, find.text('新作品'));
    expect(find.text('新简介'), findsOneWidget);
    expect((await t.runAsync(api.listNovels))!.single['mode'], 'group');

    await _tap(t, _key('novel-more-menu'));
    await _tap(t, find.text('更换封面'));
    await _waitFor(t, find.byType(Image));
    final cover = (await t.runAsync(api.listNovels))!.single['cover'] as String;
    final coverFile = (await t.runAsync(() => api.novelCoverFile(cover)))!;
    expect(await t.runAsync(coverFile.readAsBytes), (await image()).bytes);

    await _tap(t, _key('create-novel-character'));
    await _waitFor(t, _key('character-field-name'));
    await _type(t, 'character-field-name', '作品私有角色');
    await _tap(t, _key('character-save'));
    await _waitFor(t, _key('create-novel-character'));
    await _waitFor(t, find.text('作品私有角色'));
    final cards = (await t.runAsync(() => api.listCards(novelId: novel)))!;
    final own = cards.singleWhere((card) => card.name == '作品私有角色');
    expect((await t.runAsync(api.listGameCards))!.map((card) => card.id),
        isNot(contains(own.id)));
    await _tap(t, find.text('作品私有角色'));
    await _waitFor(t, _key('edit-character'));
    await _tap(t, _key('edit-character'));
    await _waitFor(t, _key('character-field-name'));
    await _type(t, 'character-field-name', '已修改的私有角色');
    await _tap(t, _key('character-save'));
    await _waitFor(t, _key('edit-character'));
    await _waitFor(t, find.text('已修改的私有角色'));
    await t.pageBack();
    await _waitFor(t, _key('create-novel-character'));
    await _waitFor(t, find.text('已修改的私有角色'));
    expect(find.byType(NovelDetailPage), findsOneWidget);

    await _tap(t, _key('novel-more-menu'));
    await _tap(t, find.text('删除作品'));
    await _waitFor(t, _key('confirm-delete-novel'));
    await _tap(t, _key('confirm-delete-novel'));
    await _waitFor(t, find.textContaining('世界书仍被引用'));
    expect(find.textContaining(external), findsOneWidget);
    expect(await t.runAsync(() => api.getNovel(novel)), isNotNull);
    expect(await t.runAsync(() => api.getWorldbookMeta(book)), isNotNull);
    final ownSession = (await t.runAsync(() async {
      await api.deleteSession(external);
      return api.createSessionFromNovel(
          novel, memberIds: [own.id], name: '作品内对话');
    }))!;

    await _tap(t, _key('novel-more-menu'));
    await _tap(t, find.text('删除作品'));
    await _waitFor(t, _key('confirm-delete-novel'));
    await _tap(t, _key('confirm-delete-novel'));
    await _waitFor(t, find.text('打开测试页面'));
    expect(result, isTrue);
    expect(await t.runAsync(() => api.getNovel(novel)), isNull);
    expect(await t.runAsync(() => api.getCard(own.id)), isEmpty);
    expect(await t.runAsync(() => api.getWorldbookMeta(book)), isNull);
    expect(await t.runAsync(() => api.listNovelSessions(novel)), isEmpty);
    expect(await t.runAsync(() => api.getSessionName(ownSession.sessionId)), '');
    expect(t.takeException(), isNull);
  });

  for (final inNovel in [true, false]) {
    testWidgets('rename and delete session from ${inNovel ? 'novel' : 'chat entry'}',
        (t) async {
      final (novel, session) = (await t.runAsync(() async {
        final novel = await api.createNovel(name: '作品', data: {'mode': 'single'});
        final card = await createCard('对话角色', novelId: inNovel ? novel : null);
        if (inNovel) {
          final session = await api.createSessionFromNovel(
              novel, memberIds: [card], name: '原对话');
          return (novel, session.sessionId);
        }
        final session = await api.createSession(
            mode: 'single', memberIds: [card], name: '原对话');
        return (novel, session.id);
      }))!;
      if (inNovel) {
        await _open<bool>(t, NovelDetailPage(
            api: api, novelId: novel, navigation: navigation()));
        await _waitFor(t, _key('create-novel-character'));
      } else {
        await _open<void>(t, ChatEntryPage(
            api: api, versionHistory: MessageVersionHistory(db), acceptance: false));
        await _waitFor(t, find.text('原对话'));
      }
      final menu = _key('${inNovel ? '' : 'entry-'}session-menu-$session');
      await _tap(t, menu);
      await _tap(t, find.text('重命名对话'));
      expect(t.widget<TextFormField>(_key('session-rename-name')).controller!.text,
          '原对话');
      await _type(t, 'session-rename-name', '   ');
      await _tap(t, find.text('保存'));
      expect(find.text('请填写对话名称。'), findsOneWidget);
      await _type(t, 'session-rename-name', ' 新对话名称 ');
      await _tap(t, find.text('保存'));
      await _waitFor(t, find.text('新对话名称'));
      expect(await t.runAsync(() => api.getSessionName(session)), '新对话名称');
      if (inNovel) {
        expect(_key('session-$session'), findsOneWidget);
      }

      enterSessionGeneration(db, session);
      try {
        await _tap(t, menu);
        await _tap(t, find.text('删除对话'));
        await _waitFor(t, _key('confirm-delete-session'));
        await _tap(t, _key('confirm-delete-session'));
        await _waitFor(t, find.textContaining('生成中，请等待回合结束'));
        expect(await t.runAsync(() => api.getSessionName(session)), '新对话名称');
      } finally {
        leaveSessionGeneration(db, session);
      }

      await _tap(t, menu);
      await _tap(t, find.text('删除对话'));
      await _waitFor(t, _key('confirm-delete-session'));
      await _tap(t, _key('confirm-delete-session'));
      if (inNovel) {
        await _waitFor(t, find.textContaining('暂无会话'));
      }
      await _waitFor(t, menu, absent: true);
      expect((await t.runAsync(api.listGameSessions)), isEmpty);
      expect(menu, findsNothing);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('320dp at 150% lays out editor, detail and novel actions',
      (t) async {
    final (novel, id) = (await t.runAsync(() async {
      final novel = await api.createNovel(name: '长作品标题' * 8, data: {});
      final card = (await api.createCard({
        'name': '很长的角色名称' * 6,
        'private': '私密设定',
        'default_model_id': 'unavailable-model-with-a-very-long-identifier',
      }, novelId: novel))['id'] as String;
      await api.createSessionFromNovel(novel, memberIds: [card], name: '长对话名称' * 9);
      return (novel, card);
    }))!;
    await _open<String>(t, CharacterEditorPage(
        api: api, cardId: id, loadModels: models), width: 320, scale: 1.5);
    await _waitFor(t, _key('character-field-name'));
    await _tap(t, find.text('高级设定'));
    await _reveal(t, _key('character-field-creator-notes'));
    await _tap(t, _key('character-tab-agent'));
    await _reveal(t, _key('character-field-default-model'));
    await _reveal(t, _key('character-save'));
    expect(t.takeException(), isNull);

    await _open<bool>(t, CharacterDetailPage(
        api: api, cardId: id, allowAdd: false), width: 320, scale: 1.5);
    await _waitFor(t, find.text('很长的角色名称' * 6));
    await _tap(t, find.text('设定'));
    expect(find.text('私密设定'), findsWidgets);
    expect(t.takeException(), isNull);

    await _open<bool>(t, NovelDetailPage(
        api: api, novelId: novel, navigation: navigation()), width: 320, scale: 1.5);
    await _waitFor(t, find.text('长作品标题' * 8));
    await _reveal(t, _key('manage-novel-characters'));
    await _reveal(t, _key('create-novel-character'));
    await _reveal(t, find.byTooltip('对话操作'));
    await _tap(t, _key('novel-more-menu'));
    await _tap(t, find.text('编辑作品信息'));
    expect(_key('novel-edit-speaker-strategy'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
