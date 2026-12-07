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
import 'package:muse_app/ui/muse_theme.dart' show DenovaGroupedRow, museTheme;
import 'package:muse_app/ui/theme/muse_tokens.dart';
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

void _narrow(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 740);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _mount(
  WidgetTester tester,
  Brightness brightness,
  Widget page, {
  bool useMuseTheme = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      theme: useMuseTheme
          ? museTheme(brightness: brightness)
          : brightness == Brightness.dark
              ? ThemeData.dark()
              : ThemeData.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(1.5),
          disableAnimations: true,
        ),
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

void _expectTargets(WidgetTester tester, Iterable<Finder> targets) {
  for (final target in targets) {
    expect(target, findsOneWidget);
    final size = tester.getSize(target);
    expect(size.width, greaterThanOrEqualTo(44), reason: '$target width');
    expect(size.height, greaterThanOrEqualTo(44), reason: '$target height');
  }
}

void _expectFrame(WidgetTester tester, Brightness brightness) {
  expect(tester.takeException(), isNull);
  expect(find.byType(BackdropFilter), findsNothing);
  const dark = MusePaletteTheme.dark;
  final forbidden = {
    const Color.fromARGB(255, 234, 230, 222),
    if (brightness == Brightness.light) ...{
      dark.canvas, dark.surface, dark.surface2, dark.surfaceHover,
      dark.ink, dark.ink2, dark.ink3, dark.danger.fg,
    },
  };
  for (final element in find.byType(Text).evaluate()) {
    final text = element.widget as Text;
    final inherited = DefaultTextStyle.of(element).style;
    expect(text.style?.fontSize ?? inherited.fontSize, greaterThanOrEqualTo(12),
      reason: text.data);
    expect(forbidden, isNot(contains(text.style?.color ?? inherited.color)),
      reason: text.data);
  }
  for (final element in find.byType(SelectableText).evaluate()) {
    final text = element.widget as SelectableText;
    final inherited = DefaultTextStyle.of(element).style;
    expect(text.style?.fontSize ?? inherited.fontSize, greaterThanOrEqualTo(12));
    expect(forbidden, isNot(contains(text.style?.color ?? inherited.color)));
  }
  for (final icon in tester.widgetList<Icon>(find.byType(Icon))) {
    expect(forbidden, isNot(contains(icon.color)));
  }
  for (final box in tester.widgetList<DecoratedBox>(find.byType(DecoratedBox))) {
    if (box.decoration case BoxDecoration(:final color)) {
      expect(forbidden, isNot(contains(color)));
    }
  }
}

void _expectCanvas(WidgetTester tester, MusePaletteTheme palette) {
  expect(tester.widget<Scaffold>(find.byType(Scaffold).last).backgroundColor,
    palette.canvas);
  expect(tester.widget<AppBar>(find.byType(AppBar).last).backgroundColor,
    palette.canvas);
}

void _expectField(
  WidgetTester tester,
  Finder finder,
  MusePaletteTheme palette,
) {
  final textField = finder.evaluate().single.widget is TextField
      ? finder
      : find.descendant(of: finder, matching: find.byType(TextField));
  final field = textField.evaluate().isEmpty
      ? null
      : tester.widget<TextField>(textField);
  final decoration = field?.decoration ??
      tester.widget<InputDecorator>(
        find.descendant(of: finder, matching: find.byType(InputDecorator)),
      ).decoration;
  expect(decoration.labelText, isNull);
  expect(decoration.filled, isTrue);
  expect(decoration.fillColor, palette.surface2);
  expect(decoration.constraints!.minHeight, 52);
  final border = decoration.enabledBorder! as OutlineInputBorder;
  expect(border.borderRadius, MuseRadii.fieldBorder);
  expect(border.borderSide, BorderSide.none);
  expect(decoration.focusedBorder!.borderSide.width, 1.5);
  expect(decoration.errorBorder!.borderSide.width, 1.5);
  expect(decoration.errorBorder!.borderSide.color, palette.danger.mark);
  if (field != null) expect(field.style!.fontSize, MuseTypography.body.fontSize);
}

BoxDecoration _surface(WidgetTester tester, Finder ancestor) =>
    tester.widget<DecoratedBox>(
      find.descendant(of: ancestor, matching: find.byType(DecoratedBox)).first,
    ).decoration as BoxDecoration;

void _expectStatus(
  WidgetTester tester,
  Finder notice,
  MusePaletteTheme palette,
  MuseSemanticColor colors,
  IconData marker,
) {
  final box = _surface(tester, notice);
  final background = Color.alphaBlend(colors.tint, palette.surface);
  expect(box.color, background);
  expect(box.border, isNull);
  expect(box.borderRadius, MuseRadii.fieldBorder);
  final icon = tester.widget<Icon>(find.descendant(of: notice, matching: find.byIcon(marker)));
  expect(icon.color, colors.mark);
  final text = tester.widget<Text>(find.descendant(of: notice, matching: find.byType(Text)).first);
  expect(text.style!.color, colors.fg);
  final a = colors.fg.computeLuminance();
  final b = background.computeLuminance();
  final ratio = a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);
  expect(ratio, greaterThanOrEqualTo(4.5));
}

void _expectDialog(WidgetTester tester, MusePaletteTheme palette) {
  final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog).last);
  expect(dialog.backgroundColor, palette.surface);
  expect(dialog.surfaceTintColor, Colors.transparent);
  expect((dialog.shape! as RoundedRectangleBorder).borderRadius, MuseRadii.cardBorder);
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

  for (final brightness in Brightness.values) {
    final palette = brightness == Brightness.dark
        ? MusePaletteTheme.dark
        : MusePaletteTheme.light;

    testWidgets('$brightness worldbook managers preserve search and scope', (tester) async {
      _narrow(tester);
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
        await _mount(tester, brightness,
          WorldbookManagementPage(api: api, scope: scope, novelName: '雾港'));
        final tile = _key('worldbook-$book');
        await _waitFor(tester, tile);
        expect(_key('worldbook-$other'), findsNothing);
        _expectCanvas(tester, palette);
        _expectTargets(tester, [
          _key('worldbooks-refresh'),
          _key('worldbooks-create'),
          find.byTooltip('清除世界书搜索'),
        ]);
        final search = _key('worldbooks-search');
        _expectField(tester, search, palette);
        expect(find.ancestor(of: search, matching: find.byType(ListView)), findsNothing);
        expect(tester.widget<ListView>(find.byType(ListView).last).controller, isNotNull);
        expect(_surface(tester, tile).border, isNull);
        _expectFrame(tester, brightness);

        await tester.enterText(search, '没有对应的书');
        await tester.pumpAndSettle();
        expect(tile, findsNothing);
        expect(_surface(tester, find.byType(MuseSurfaceBox)).border, isNull);
        await tester.tap(find.byTooltip('清除世界书搜索'));
        await tester.pumpAndSettle();
        expect(tile, findsOneWidget);
        _expectFrame(tester, brightness);
      }
    });

    testWidgets('$brightness entry detail and editor use flat cards and fields', (tester) async {
      _narrow(tester);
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
      await _mount(tester, brightness,
        WorldbookDetailPage(controller: controller, bookId: bookId));
      final row = _key('entry-row-0');
      await _waitFor(tester, row);
      _expectCanvas(tester, palette);
      _expectTargets(tester, [_key('entry-add'), _key('entry-switch-0')]);
      expect(_surface(tester, row).border, isNull);
      _expectField(tester, _key('entries-search'), palette);
      _expectFrame(tester, brightness);

      await tester.tap(find.descendant(of: row, matching: find.text('北门')));
      await tester.pumpAndSettle();
      expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
      _expectCanvas(tester, palette);
      _expectField(tester, _key('entry-field-name'), palette);
      expect(find.byType(EntryTextInput), findsWidgets);
      _expectStatus(tester, _key('entry-status'), palette,
        MuseSemanticColor(
          fg: palette.ink2, mark: palette.ink2, tint: palette.ink.withValues(alpha: 0.06),
        ), Icons.info_outline);
      final keyword = _key('entry-keyword');
      await _reveal(tester, keyword, list: find.byType(ListView).last);
      final chip = tester.widget<ChoiceChip>(keyword);
      expect(ChipTheme.of(tester.element(keyword)).side, BorderSide.none);
      expect(chip.chipAnimationStyle!.selectAnimation!.duration, Duration.zero);
      _expectTargets(tester, [_key('entry-undo'), _key('entry-redo'), keyword]);
      _expectFrame(tester, brightness);
    });

    testWidgets('$brightness create and copy forms keep their fixed actions', (tester) async {
      _narrow(tester);
      final (novel, original) = (await tester.runAsync(() async {
        final novel = await api.createNovel(name: '短篇', data: const {});
        await api.createManagedWorldbook(scope: _globalScope, name: '全局设定');
        return (novel, (await api.inspectManagedWorldbooks(_globalScope)).single);
      }))!;
      final controller = WorldbookManagementController(
        scope: _globalScope, access: WorldbookManagementAccess(api),
      );
      addTearDown(controller.dispose);

      await _mount(tester, brightness, WorldbookCreatePage(controller: controller));
      final save = _key('worldbook-save');
      _expectCanvas(tester, palette);
      _expectField(tester, _key('worldbook-name'), palette);
      _expectField(tester, _key('worldbook-description'), palette);
      expect(find.ancestor(of: save, matching: find.byType(ListView)), findsNothing);
      _expectTargets(tester, [save, find.byTooltip('返回')]);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      _expectFrame(tester, brightness);

      await _mount(tester, brightness, WorldbookCopyPage(controller: controller, source: original));
      final target = _key('copy-target-$novel');
      await _waitFor(tester, target);
      _expectCanvas(tester, palette);
      _expectField(tester, _key('worldbook-copy-search'), palette);
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(target).selected, isTrue);
      final copy = _key('worldbook-copy-submit');
      _expectTargets(tester, [target, copy]);
      expect(find.ancestor(of: copy, matching: find.byType(ListView)), findsNothing);
      await tester.tap(copy);
      await tester.pumpAndSettle();
      _expectDialog(tester, palette);
      _expectTargets(tester, [_key('worldbook-copy-confirm')]);
      _expectFrame(tester, brightness);
    });

    testWidgets('$brightness worldbook import and managed sources use semantic surfaces', (tester) async {
      _narrow(tester);
      var badFile = true;
      await _mount(tester, brightness, WorldbookImportPage(
        api: api,
        pickFile: () async => (
          bytes: utf8.encode(badFile
              ? '{"name":"坏文件","entries":[0]}'
              : '{"name":"预览世界书","entries":[]}'),
          name: 'preview.json',
        ),
      ));
      final picker = _key('pick-worldbook-file');
      _expectCanvas(tester, palette);
      _expectTargets(tester, [picker]);
      await tester.tap(picker);
      final notice = find.byType(WorldbookNotice);
      await _waitFor(tester, notice);
      _expectStatus(tester, notice, palette, palette.danger, Icons.error_outline);
      _expectFrame(tester, brightness);

      badFile = false;
      await tester.tap(picker);
      await _waitFor(tester, _key('worldbook-import-summary'));
      final confirm = _key('confirm-worldbook-import');
      await _reveal(tester, confirm, list: find.byType(ListView));
      _expectTargets(tester, [confirm]);
      expect(_surface(tester, find.byType(MuseSurfaceBox)).border, isNull);
      _expectFrame(tester, brightness);

      final (novel, local) = (await tester.runAsync(() async {
        final novel = await api.createNovel(name: '灯塔', data: const {});
        final local = await api.createManagedWorldbook(
          scope: WorldbookManagementScope.novel(novel), name: '私有设定',
        );
        return (novel, local);
      }))!;
      await _mount(tester, brightness, Scaffold(
        backgroundColor: palette.canvas,
        body: ManagedSourceSelection(api: api, novelId: novel, sourceId: 'global',
          cardName: '守夜人'),
      ));
      final source = _key('managed-source-$local');
      await _waitFor(tester, source);
      _expectDialog(tester, palette);
      final copy = _key('copy-managed-source');
      _expectTargets(tester, [source, copy]);
      await tester.tap(copy);
      // The first dialog intentionally shows indeterminate progress during confirmation.
      await tester.pump();
      await tester.pump();
      _expectDialog(tester, palette);
      _expectTargets(tester, [_key('confirm-managed-source-copy')]);
      _expectFrame(tester, brightness);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
    });

    testWidgets('$brightness AI settings and candidate preview respect reduced motion', (tester) async {
      _narrow(tester);
      await _mount(tester, brightness, WorldbookGeneratePage(
        api: api, novelId: 'fixture', novelName: '灯塔',
      ), useMuseTheme: true);
      _expectCanvas(tester, palette);
      _expectField(tester, _key('worldbook-ai-description'), palette);
      expect(find.byType(CheckboxListTile), findsNWidgets(3));
      final generate = _key('worldbook-ai-generate');
      await _reveal(tester, generate, list: find.byType(ListView));
      _expectTargets(tester, [generate]);
      expect(_surface(tester, _key('worldbook-ai-outbound')).border, isNull);
      _expectFrame(tester, brightness);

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
      final save = _key('worldbook-ai-save');
      _expectTargets(tester, [save, _key('worldbook-ai-select-all-checkbox')]);
      expect(find.ancestor(of: save, matching: find.byType(ListView)), findsNothing);
      expect(_surface(tester, _key('candidate-0')).border, isNull);
      await tester.tap(find.text('盐灯'));
      await tester.pumpAndSettle();
      final expansion = tester.widget<ExpansionTile>(find.byType(ExpansionTile));
      expect(expansion.shape, const Border());
      expect(expansion.expansionAnimationStyle!.duration, Duration.zero);
      expect(tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).duration,
        Duration.zero);
      _expectField(tester, _key('worldbook-ai-title-0'), palette);
      final mode = _key('worldbook-ai-mode-0');
      await _reveal(tester, mode, list: find.byType(ListView));
      final segmented = tester.widget<SegmentedButton<String>>(mode);
      expect(segmented.style!.side!.resolve({}), BorderSide.none);
      await tester.tap(find.text('常驻'));
      await tester.pumpAndSettle();
      expect(tester.widget<SegmentedButton<String>>(mode).selected, {'constant'});
      _expectFrame(tester, brightness);
    });

    testWidgets('$brightness character editor tabs and avatar revisions', (tester) async {
      _narrow(tester);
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
      await _mount(tester, brightness, Builder(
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
      final name = _key('character-field-name');
      await _waitFor(tester, name);
      _expectCanvas(tester, palette);
      _expectField(tester, name, palette);
      expect(find.byType(MuseSegmentedPill<int>), findsOneWidget);
      final stack = find
          .descendant(
            of: find.byType(CharacterEditorPage),
            matching: find.byType(IndexedStack),
          )
          .first;
      final tabs = ['character-tab-profile', 'character-tab-openings', 'character-tab-agent'];
      for (var index = 0; index < tabs.length; index++) {
        final tab = _key(tabs[index]);
        _expectTargets(tester, [tab]);
        await tester.tap(tab);
        await tester.pumpAndSettle();
        final children = tester.widget<IndexedStack>(stack).children.cast<TickerMode>();
        expect(children.map((mode) => mode.enabled),
          List.generate(tabs.length, (i) => i == index));
        if (index == 1) _expectTargets(tester, [_key('character-add-alternate')]);
        if (index == 2) _expectField(tester, _key('character-field-default-model'), palette);
      }
      final pickAvatar = _key('character-pick-avatar');
      final save = _key('character-save');
      _expectTargets(tester, [pickAvatar, save]);
      await tester.tap(pickAvatar);
      await tester.pumpAndSettle();
      final clip = find.descendant(of: pickAvatar, matching: find.byType(ClipOval));
      expect(tester.getSize(clip), const Size.square(64));
      expect(find.descendant(of: clip, matching: find.byType(Image)), findsOneWidget);
      _expectTargets(tester, [find.widgetWithText(TextButton, '移除待上传图片')]);
      _expectFrame(tester, brightness);

      await tester.runAsync(() => tester.tap(save));
      await _waitFor(tester, find.text('打开角色编辑'));
      final file = (await tester.runAsync(() async {
        final data = await localApi.getCard(id);
        return localApi.cardAvatarFile(data['avatar'] as String?);
      }))!;
      expect(MuseMediaRevisions.revisionForPath(file.path), 1);
      _expectFrame(tester, brightness);
    });

    testWidgets('$brightness character import previews PNGs inside circular surfaces', (tester) async {
      _narrow(tester);
      final png = cardPng(jsonEncode({
        'spec': 'chara_card_v3',
        'spec_version': '3.0',
        'data': {'name': '小雨', 'description': '守着灯塔。'},
      }));
      var rejectFile = true;
      await _mount(tester, brightness, CharacterImportPage(
        api: api,
        pickFile: () async {
          if (rejectFile) throw const FormatException('图像损坏');
          return (bytes: png, name: 'lighthouse.png');
        },
      ));
      _expectCanvas(tester, palette);
      _expectField(tester, _key('character-import-url'), palette);
      final pick = _key('pick-character-file');
      _expectTargets(tester, [pick]);
      await tester.tap(pick);
      final notice = find.byType(MuseInlineStatusBanner);
      await _waitFor(tester, notice);
      _expectStatus(tester, notice, palette, palette.danger, Icons.error_outline);
      _expectFrame(tester, brightness);
      rejectFile = false;
      await tester.tap(pick);
      final preview = find.byType(DownsampledCardImage);
      await _waitFor(tester, preview);
      final clip = find.ancestor(of: preview, matching: find.byType(ClipOval));
      expect(tester.getSize(clip), const Size.square(96));
      final confirm = _key('confirm-character-import');
      await _reveal(tester, confirm, list: find.byType(ListView));
      _expectTargets(tester, [confirm]);
      _expectFrame(tester, brightness);
    });

    testWidgets('$brightness resources and session dialogs use palette chrome', (tester) async {
      _narrow(tester);
      await _mount(tester, brightness, ResourceLibraryPage(api: api));
      _expectCanvas(tester, palette);
      expect(find.byType(MuseSectionGroup), findsOneWidget);
      expect(find.byType(DenovaGroupedRow), findsNWidgets(2));
      _expectTargets(tester, [_key('resources-characters'), _key('resources-worldbooks')]);
      _expectFrame(tester, brightness);

      await _mount(tester, brightness, Builder(
        builder: (context) => Scaffold(
          backgroundColor: palette.canvas,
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
      _expectTargets(tester, [menu]);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.text('删除对话')).style!.color, palette.danger.fg);
      await tester.tap(find.text('重命名对话'));
      await tester.pumpAndSettle();
      _expectDialog(tester, palette);
      final rename = _key('session-rename-name');
      _expectField(tester, rename, palette);
      final save = find.widgetWithText(FilledButton, '保存');
      _expectTargets(tester, [save, find.widgetWithText(TextButton, '取消')]);
      await tester.enterText(rename, '');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      _expectFrame(tester, brightness);

      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除对话'));
      await tester.pumpAndSettle();
      _expectDialog(tester, palette);
      final delete = _key('confirm-delete-session');
      _expectTargets(tester, [delete]);
      final style = tester.widget<FilledButton>(delete).style!;
      expect(style.backgroundColor!.resolve({}), palette.danger.mark);
      expect(style.foregroundColor!.resolve({}),
        brightness == Brightness.dark ? palette.canvas : palette.surface);
      _expectFrame(tester, brightness);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
    });
  }
}
