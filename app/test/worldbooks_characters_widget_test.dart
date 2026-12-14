import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/worldbook_generation_session.dart';
import 'package:muse_app/application/worldbook_management.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/worldbook_generation_protocol.dart';
import 'package:muse_app/ui/characters/card_image.dart';
import 'package:muse_app/ui/characters/character_editor_page.dart';
import 'package:muse_app/ui/characters/character_import_page.dart';
import 'package:muse_app/ui/chat/session_management_menu.dart';
import 'package:muse_app/ui/components/muse_components.dart';
import 'package:muse_app/ui/library/resource_library_page.dart';
import 'package:muse_app/ui/muse_theme.dart' show museTheme;
import 'package:muse_app/ui/worldbooks/managed_source_selection.dart';
import 'package:muse_app/ui/worldbooks/worldbook_copy_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_create_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_detail_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_entry_editor_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_generate_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_import_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_management_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_widgets.dart';

import 'card_foundation_test.dart' show cardPng;

const _globalScope = WorldbookManagementScope.global();

Finder _key(String name) => find.byKey(Key(name));

Future<void> _mount(
  WidgetTester tester,
  Widget page, {
  bool useMuseTheme = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      theme: useMuseTheme ? museTheme() : ThemeData.dark(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: page,
    ),
  );
  await tester.pump();
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 120; attempt++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 8)));
  }
  fail('Timed out waiting for $finder');
}

Future<void> _reveal(
  WidgetTester tester,
  Finder finder, {
  Finder? list,
}) async {
  if (finder.evaluate().isEmpty) {
    expect(list, isNotNull, reason: 'Expected $finder to be built');
    final scrollable = find.descendant(of: list!, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(finder, 140, scrollable: scrollable);
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

void _expectPresent(Iterable<Finder> targets) {
  for (final target in targets) {
    expect(target, findsOneWidget);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
  });
  tearDown(() => db.close());

  testWidgets('worldbook managers preserve search and scope', (tester) async {
    final (novel, publicBook, privateBook) = (await tester.runAsync(() async {
      final novel = await api.createNovel(name: '雾港', data: const {});
      final global = await api.createManagedWorldbook(scope: _globalScope, name: '港口总览');
      final private = await api.createManagedWorldbook(
        scope: WorldbookManagementScope.novel(novel), name: '灯塔私有书',
      );
      return (novel, global, private);
    }))!;

    for (final (scope, book, other) in [
      (_globalScope, publicBook, privateBook),
      (WorldbookManagementScope.novel(novel), privateBook, publicBook),
    ]) {
      await _mount(tester,
        WorldbookManagementPage(api: api, scope: scope, novelName: '雾港'));
      final tile = _key('worldbook-$book');
      await _waitFor(tester, tile);
      expect(_key('worldbook-$other'), findsNothing);
      _expectPresent([
        _key('worldbooks-refresh'),
        _key('worldbooks-create'),
        find.byTooltip('清除世界书搜索'),
      ]);
      final search = _key('worldbooks-search');
      await tester.enterText(search, '没有对应的书');
      await tester.pumpAndSettle();
      expect(tile, findsNothing);
      await tester.tap(find.byTooltip('清除世界书搜索'));
      await tester.pumpAndSettle();
      expect(tile, findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('entry detail opens the editor with status, keywords and history controls',
      (tester) async {
    final bookId = (await tester.runAsync(() => api.saveWorldbook(
      name: '雾港记事',
      entries: [
        {'name': '北门', 'keys': ['北门'], 'content': '潮水退去后开放。', 'enabled': true},
      ],
    )))!;
    final controller = WorldbookManagementController(
      scope: _globalScope,
      access: WorldbookManagementAccess(api),
    );
    addTearDown(controller.dispose);
    await _mount(tester, WorldbookDetailPage(controller: controller, bookId: bookId));
    final row = _key('entry-row-0');
    await _waitFor(tester, row);
    _expectPresent([_key('entry-add'), _key('entry-switch-0'), _key('entries-search')]);

    await tester.tap(find.descendant(of: row, matching: find.text('北门')));
    await tester.pumpAndSettle();
    expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
    expect(_key('entry-field-name'), findsOneWidget);
    expect(find.byType(EntryTextInput), findsWidgets);
    expect(_key('entry-status'), findsOneWidget);
    final keyword = _key('entry-keyword');
    await _reveal(tester, keyword, list: find.byType(ListView).last);
    _expectPresent([_key('entry-undo'), _key('entry-redo'), keyword]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('create form validates its name and copy asks for confirmation',
      (tester) async {
    final (novel, original) = (await tester.runAsync(() async {
      final novel = await api.createNovel(name: '短篇', data: const {});
      await api.createManagedWorldbook(scope: _globalScope, name: '全局设定');
      return (novel, (await api.inspectManagedWorldbooks(_globalScope)).single);
    }))!;
    final controller = WorldbookManagementController(
      scope: _globalScope, access: WorldbookManagementAccess(api),
    );
    addTearDown(controller.dispose);

    await _mount(tester, WorldbookCreatePage(controller: controller));
    _expectPresent([_key('worldbook-name'), _key('worldbook-description')]);
    await tester.tap(_key('worldbook-save'));
    await tester.pumpAndSettle();
    expect(find.text('请填写世界书名称'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _mount(tester, WorldbookCopyPage(controller: controller, source: original));
    final target = _key('copy-target-$novel');
    await _waitFor(tester, target);
    expect(_key('worldbook-copy-search'), findsOneWidget);
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(target).selected, isTrue);
    await tester.tap(_key('worldbook-copy-submit'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(_key('worldbook-copy-confirm'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('worldbook import reports a bad file and managed sources confirm a copy',
      (tester) async {
    var badFile = true;
    await _mount(tester, WorldbookImportPage(
      api: api,
      pickFile: () async => (
        bytes: utf8.encode(badFile
            ? '{"name":"坏文件","entries":[0]}'
            : '{"name":"预览世界书","entries":[]}'),
        name: 'preview.json',
      ),
    ));
    final picker = _key('pick-worldbook-file');
    await tester.tap(picker);
    await _waitFor(tester, find.byType(WorldbookNotice));
    expect(tester.takeException(), isNull);

    badFile = false;
    await tester.tap(picker);
    await _waitFor(tester, _key('worldbook-import-summary'));
    final confirm = _key('confirm-worldbook-import');
    await _reveal(tester, confirm, list: find.byType(ListView));
    expect(confirm, findsOneWidget);
    expect(tester.takeException(), isNull);

    final (novel, local) = (await tester.runAsync(() async {
      final novel = await api.createNovel(name: '灯塔', data: const {});
      final local = await api.createManagedWorldbook(
        scope: WorldbookManagementScope.novel(novel), name: '私有设定',
      );
      return (novel, local);
    }))!;
    await _mount(tester, Scaffold(
      body: ManagedSourceSelection(api: api, novelId: novel, sourceId: 'global',
        cardName: '守夜人'),
    ));
    final source = _key('managed-source-$local');
    await _waitFor(tester, source);
    final copy = _key('copy-managed-source');
    _expectPresent([source, copy]);
    await tester.tap(copy);
    // The first dialog intentionally shows indeterminate progress during confirmation.
    await tester.pump();
    await tester.pump();
    expect(_key('confirm-managed-source-copy'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('AI settings and candidate preview edit a candidate mode', (tester) async {
    await _mount(tester, WorldbookGeneratePage(
      api: api, novelId: 'fixture', novelName: '灯塔',
    ), useMuseTheme: true);
    expect(_key('worldbook-ai-description'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNWidgets(3));
    final generate = _key('worldbook-ai-generate');
    await _reveal(tester, generate, list: find.byType(ListView));
    expect(_key('worldbook-ai-outbound'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Present a deterministic candidate without sending an external request.
    final dynamic state = tester.state(find.byType(WorldbookGeneratePage));
    final controller = state.controller as WorldbookGenerationController;
    controller
      ..candidates = const [
        WorldbookGenerationCandidate(
          title: '盐灯', mode: 'keyword', keywords: ['灯塔'], content: '盐灯始终朝海。',
        ),
      ]
      ..selected = {0}
      ..state = WorldbookGenerationState.preview
      ..notifyListeners();
    await tester.pumpAndSettle();
    _expectPresent([_key('worldbook-ai-save'), _key('worldbook-ai-select-all-checkbox')]);
    await tester.tap(find.text('盐灯'));
    await tester.pumpAndSettle();
    expect(_key('worldbook-ai-title-0'), findsOneWidget);
    final mode = _key('worldbook-ai-mode-0');
    await _reveal(tester, mode, list: find.byType(ListView));
    await tester.tap(find.text('常驻'));
    await tester.pumpAndSettle();
    expect(tester.widget<SegmentedButton<String>>(mode).selected, {'constant'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('character editor pauses hidden tabs and saves a new avatar revision',
      (tester) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('muse-e2-avatar-'),
    ))!;
    addTearDown(() => directory.delete(recursive: true));
    final localApi = ApiClient.forDatabase(db, cardArtStore: CardArtStore(directory.path));
    final id = (await tester.runAsync(() async {
      final result = await localApi.createCard({'name': '小海'});
      return result['id'] as String;
    }))!;
    final image = cardPng(null);
    final editor = CharacterEditorPage(
      api: localApi,
      cardId: id,
      pickImage: () async => (bytes: image, ext: 'png'),
      loadModels: () async => [],
    );
    await _mount(tester, Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push<String>(
            MaterialPageRoute(builder: (_) => editor),
          ),
          child: const Text('打开角色编辑'),
        ),
      ),
    ));
    await tester.tap(find.text('打开角色编辑'));
    await tester.pumpAndSettle();
    await _waitFor(tester, _key('character-field-name'));
    final stack = find
        .descendant(
          of: find.byType(CharacterEditorPage),
          matching: find.byType(IndexedStack),
        )
        .first;
    final tabs = ['character-tab-profile', 'character-tab-openings', 'character-tab-agent'];
    for (var index = 0; index < tabs.length; index++) {
      await tester.tap(_key(tabs[index]));
      await tester.pumpAndSettle();
      final children = tester.widget<IndexedStack>(stack).children.cast<TickerMode>();
      expect(children.map((mode) => mode.enabled),
        List.generate(tabs.length, (i) => i == index));
      if (index == 1) expect(_key('character-add-alternate'), findsOneWidget);
      if (index == 2) expect(_key('character-field-default-model'), findsOneWidget);
    }
    final pickAvatar = _key('character-pick-avatar');
    final save = _key('character-save');
    await tester.tap(pickAvatar);
    await tester.pumpAndSettle();
    expect(find.descendant(of: pickAvatar, matching: find.byType(Image)), findsOneWidget);
    expect(find.widgetWithText(TextButton, '移除待上传图片'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.runAsync(() => tester.tap(save));
    await _waitFor(tester, find.text('打开角色编辑'));
    final file = (await tester.runAsync(() async {
      final data = await localApi.getCard(id);
      return localApi.cardAvatarFile(data['avatar'] as String?);
    }))!;
    expect(MuseMediaRevisions.revisionForPath(file.path), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('character import reports a broken file and previews a PNG card',
      (tester) async {
    final png = cardPng(jsonEncode({
      'spec': 'chara_card_v3',
      'spec_version': '3.0',
      'data': {'name': '小雨', 'description': '守着灯塔。'},
    }));
    var rejectFile = true;
    await _mount(tester, CharacterImportPage(
      api: api,
      pickFile: () async {
        if (rejectFile) throw const FormatException('图像损坏');
        return (bytes: png, name: 'lighthouse.png');
      },
    ));
    expect(_key('character-import-url'), findsOneWidget);
    final pick = _key('pick-character-file');
    await tester.tap(pick);
    await _waitFor(tester, find.byType(MuseInlineStatusBanner));
    expect(tester.takeException(), isNull);
    rejectFile = false;
    await tester.tap(pick);
    await _waitFor(tester, find.byType(DownsampledCardImage));
    final confirm = _key('confirm-character-import');
    await _reveal(tester, confirm, list: find.byType(ListView));
    expect(confirm, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('resources open both libraries and session dialogs validate and confirm',
      (tester) async {
    await _mount(tester, ResourceLibraryPage(api: api));
    _expectPresent([_key('resources-characters'), _key('resources-worldbooks')]);
    expect(tester.takeException(), isNull);

    await _mount(tester, Builder(
      builder: (context) => Scaffold(
        body: sessionManagementMenu(
          key: const Key('test-session-menu'),
          enabled: true,
          onSelected: (action) => manageSession(
            context, api: api, action: action, id: 'fixture', name: '雾港对话',
          ),
        ),
      ),
    ));
    final menu = find.byTooltip('对话操作');
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名对话'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.enterText(_key('session-rename-name'), '');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.text('请填写对话名称。'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除对话'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(_key('confirm-delete-session'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
  });
}
