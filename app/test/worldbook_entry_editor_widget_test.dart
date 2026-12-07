import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/worldbook_entry_editor.dart';
import 'package:muse_app/application/worldbook_management.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/worldbooks/worldbook_detail_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_entry_editor_page.dart';
import 'worldbook_entry_editor_controller_test.dart' show EntryFaultAccess;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late EntryFaultAccess access;
  final controllers = <EntryBookController>[];
  final management = <WorldbookManagementController>[];
  const global = WorldbookManagementScope.global();
  const capture = bool.fromEnvironment('B33_CAPTURE');
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
    access = EntryFaultAccess(api);
  });
  tearDown(() async {
    for (final c in controllers) {
      c.dispose();
    }
    controllers.clear();
    for (final c in management) {
      c.dispose();
    }
    management.clear();
    await db.close();
  });
  Future<String> fixture(String raw) async {
    final id =
        await api.createManagedWorldbook(scope: global, name: '港口与远方的世界书');
    await (db.update(db.worldbooks)..where((t) => t.id.equals(id)))
        .write(WorldbooksCompanion(entries: Value(raw)));
    return id;
  }

  Future<void> settle(WidgetTester t) async {
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester t, Finder f) async {
    if (f.evaluate().isEmpty) {
      await t.scrollUntilVisible(f, 400,
          scrollable: find
              .descendant(
                  of: find.byType(ListView).last,
                  matching: find.byType(Scrollable))
              .first);
    }
    await t.ensureVisible(f);
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await reveal(t, f);
    await t.pumpAndSettle();
    await t.tap(f.last);
    await settle(t);
  }

  Finder field(String key) => find.descendant(
      of: find.byKey(Key('entry-field-$key')),
      matching: find.byType(TextField));
  Finder key(String key) => find.byKey(Key(key));
  Future<void> mountEditor(WidgetTester t, String id,
      {int? index = 0, double width = 411, double scale = 1}) async {
    final b = EntryBookController(scope: global, bookId: id, access: access);
    controllers.add(b);
    await b.load();
    await t.pumpWidget(MaterialApp(
        theme: museTheme(),
        builder: (context, child) => RepaintBoundary(
            key: const Key('entry-capture'),
            child: MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!)),
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    key: const Key('open-editor'),
                    onPressed: () => Navigator.push<void>(
                        context,
                        MaterialPageRoute(
                            builder: (_) => WorldbookEntryEditorPage(
                                book: b, index: index, owner: '全局资料库原件'))),
                    child: const Text('打开'))))));
    await tap(t, key('open-editor'));
  }

  Future<void> mountList(WidgetTester t, String id, {double scale = 1}) async {
    final c = WorldbookManagementController(
        scope: global, access: WorldbookManagementAccess(api));
    management.add(c);
    await c.refresh();
    await t.pumpWidget(MaterialApp(
        theme: museTheme(),
        builder: (context, child) => RepaintBoundary(
            key: const Key('entry-capture'),
            child: MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!)),
        home: WorldbookDetailPage(controller: c, bookId: id)));
    await settle(t);
  }

  Future<void> screenshot(WidgetTester t, String name) async {
    if (!capture) return;
    await t.runAsync(() async {
      final boundary =
          t.renderObject<RenderRepaintBoundary>(key('entry-capture'));
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      const directory = String.fromEnvironment('B33_CAPTURE_DIR',
          defaultValue: 'build/layout_probe');
      final f = File('$directory/$name.png');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  setUpAll(() async {
    if (capture) {
      final loader = FontLoader('NotoSansSC')
        ..addFont(rootBundle.load('assets/fonts/NotoSansSC-Regular.otf'));
      await loader.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    }
  });
  testWidgets(
      'opening book shows entries directly; menu only info and whole deletion; search title body keys',
      (t) async {
    final id = await fixture(
        '[{"comment":"阿坝","content":"河流正文","keys":["码头"],"constant":true},{"comment":"Beta","content":"其他"}]');
    await mountList(t, id);
    expect(key('entry-row-0'), findsOneWidget);
    expect(key('entry-add'), findsOneWidget);
    expect(find.text('条目管理'), findsNothing);
    for (final q in ['阿坝', '河流正文', '码头']) {
      await t.enterText(key('entries-search'), q);
      await t.pump();
      expect(key('entry-row-0'), findsOneWidget);
      expect(key('entry-row-1'), findsNothing);
    }
    await tap(t, key('worldbook-menu'));
    expect(find.text('世界书信息'), findsOneWidget);
    expect(find.text('删除整本世界书'), findsOneWidget);
    expect(find.text('复制到小说'), findsNothing);
    await tap(t, find.text('世界书信息'));
    expect(find.textContaining('内部 ID：$id'), findsOneWidget);
    await tap(t, find.text('关闭'));
  });
  testWidgets(
      'new editor no insert until explicit mode; debounce; empty keyword notice; default enabled scan10',
      (t) async {
    final id = await fixture('[]');
    await mountEditor(t, id, index: null);
    expect(find.text('一次添加一个关键词'), findsNothing);
    await t.enterText(field('name'), '新设定');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(access.commits, 0);
    await reveal(t, key('entry-keyword'));
    await t.tap(key('entry-keyword'));
    await t.pump();
    expect(find.text('尚未添加关键词，这条设定暂时不会因关键词触发。'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 300));
    expect(access.commits, 0);
    await t.pump(const Duration(milliseconds: 350));
    await settle(t);
    final doc =
        await api.inspectManagedWorldbookEntries(scope: global, bookId: id);
    expect(doc.entryCount, 1);
    expect(doc.value(0, 'enabled'), true);
    expect(doc.value(0, 'scan_depth'), 10);
    await t.enterText(field('content'), '后续正文\n第二行');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(
        (await api.inspectManagedWorldbookEntries(scope: global, bookId: id))
            .entryCount,
        1);
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });
  testWidgets(
      'Chinese IME intermediate not saved; committed composition autosaves; undo redo controls',
      (t) async {
    final id = await fixture('[{"comment":"原名","content":""}]');
    await mountEditor(t, id);
    await t.showKeyboard(field('comment'));
    t.testTextInput.updateEditingValue(const TextEditingValue(
        text: 'ni',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2)));
    await t.pump(const Duration(seconds: 1));
    expect(access.commits, 0);
    t.testTextInput.updateEditingValue(const TextEditingValue(
        text: '你', selection: TextSelection.collapsed(offset: 1)));
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(access.commits, 1);
    await tap(t, key('entry-undo'));
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(
        (await api.inspectManagedWorldbookEntries(scope: global, bookId: id))
            .value(0, 'comment'),
        '原名');
    await tap(t, key('entry-redo'));
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(
        (await api.inspectManagedWorldbookEntries(scope: global, bookId: id))
            .value(0, 'comment'),
        '你');
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });
  testWidgets(
      'keyword chips add and remove exact comma token; switching mode restores tags',
      (t) async {
    final id =
        await fixture('[{"comment":"词","constant":false,"keys":["海港"]}]');
    await mountEditor(t, id);
    final tagInput = find.widgetWithText(TextField, '一次添加一个关键词');
    await reveal(t, tagInput);
    await t.enterText(tagInput, '[a,b]');
    await tap(t, find.text('添加关键词'));
    expect(find.text('[a,b]'), findsOneWidget);
    await tap(t, key('entry-constant'));
    expect(find.text('[a,b]'), findsNothing);
    await tap(t, key('entry-keyword'));
    expect(find.text('[a,b]'), findsOneWidget);
    final chip = find.widgetWithText(InputChip, '海港');
    await tap(t, find.descendant(of: chip, matching: find.byType(Icon)).last);
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(
        (await api.inspectManagedWorldbookEntries(scope: global, bookId: id))
            .value(0, 'keys'),
        ['[a,b]']);
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });
  testWidgets(
      'list absolute switch saves safely; disabled entry keeps location',
      (t) async {
    final id = await fixture(
        '[{"comment":"张三","constant":true,"enabled":0},{"comment":"中文","constant":false}]');
    await mountList(t, id);
    expect(t.widget<Switch>(key('entry-switch-0')).value, false);
    await tap(t, key('entry-switch-0'));
    expect(t.widget<Switch>(key('entry-switch-0')).value, true);
    expect(
        (await api.inspectManagedWorldbookEntries(scope: global, bookId: id))
            .value(0, 'enabled'),
        true);
  });
  testWidgets(
      'ordinary back flushes and pops without save dialog; unchanged back writes nothing',
      (t) async {
    final id = await fixture('[{"comment":"A"}]');
    await mountEditor(t, id);
    await t.enterText(field('comment'), 'B');
    t.testTextInput.hide();
    await t.pump();
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    expect(access.commits, 1);
    expect(find.text('保留草稿还是离开？'), findsNothing);
    await tap(t, key('open-editor'));
    await t.binding.handlePopRoute();
    await settle(t);
    expect(access.commits, 1);
  });
  testWidgets(
      'back on failure retains draft; explicit discard works; no replay',
      (t) async {
    final id = await fixture('[{"comment":"A"}]');
    await mountEditor(t, id);
    access.reject = true;
    await t.enterText(field('comment'), 'B');
    t.testTextInput.hide();
    await t.pump();
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.text('保留草稿还是离开？'), findsOneWidget);
    await tap(t, find.text('取消'));
    expect(t.widget<TextField>(field('comment')).controller!.text, 'B');
    await t.binding.handlePopRoute();
    await settle(t);
    await tap(t, key('entry-discard-leave'));
    expect(find.byType(WorldbookEntryEditorPage), findsNothing);
    expect(access.commits, 1);
  });
  testWidgets(
      'read only malformed and ambiguous books have no add switch or editor write bypass',
      (t) async {
    for (final raw in ['{bad', '[{"keys":[1],"comment":"A"}]']) {
      final id = await fixture(raw);
      await mountList(t, id);
      expect(t.widget<FilledButton>(key('entry-add')).onPressed, isNull);
      if (raw.startsWith('[')) {
        await tap(t, key('entry-row-0'));
        expect(t.widget<TextField>(field('comment')).enabled, false);
        await reveal(t, key('entry-delete'));
        expect(t.widget<OutlinedButton>(key('entry-delete')).onPressed, isNull);
      }
      await t.pumpWidget(const SizedBox());
      await settle(t);
    }
    expect(access.commits, 0);
  });
  testWidgets(
      'route disposal while save pending cannot affect a newly mounted book',
      (t) async {
    final id = await fixture('[{"comment":"A"}]');
    await mountEditor(t, id);
    access.hold = Completer<void>();
    await t.enterText(field('comment'), 'B');
    await t.pump(const Duration(seconds: 1));
    expect(access.commits, 1);
    await t.pumpWidget(const SizedBox());
    await t.pump();
    final other = await fixture('[{"comment":"作品B"}]');
    await mountEditor(t, other);
    access.hold!.complete();
    await settle(t);
    expect(t.widget<TextField>(field('comment')).controller!.text, '作品B');
    expect(t.takeException(), isNull);
  });
  testWidgets(
      'unfinished tag text survives mode changes and Back requires explicit discard',
      (t) async {
    final id = await fixture('[{"comment":"A","constant":false,"keys":[]}]');
    await mountEditor(t, id);
    final input = find.widgetWithText(TextField, '一次添加一个关键词');
    await reveal(t, input);
    await t.enterText(input, '未添加的词');
    await tap(t, key('entry-constant'));
    await tap(t, key('entry-keyword'));
    expect(t.widget<TextField>(input).controller!.text, '未添加的词');
    t.testTextInput.hide();
    await t.pump();
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.text('保留草稿还是离开？'), findsOneWidget);
    await tap(t, find.text('取消'));
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });
  testWidgets(
      'advanced numeric invalid state blocks Back; undo resets invalid control safely',
      (t) async {
    final id = await fixture('[{"comment":"A","constant":false,"order":-10}]');
    await mountEditor(t, id);
    await t.enterText(field('comment'), 'B');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    await tap(t, key('entry-advanced'));
    await reveal(t, field('order'));
    await t.enterText(field('order'), 'invalid');
    await t.pump(const Duration(seconds: 1));
    expect(access.commits, 1);
    t.testTextInput.hide();
    await t.pump();
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.text('保留草稿还是离开？'), findsOneWidget);
    await tap(t, find.text('取消'));
    await tap(t, key('entry-undo'));
    await reveal(t, field('order'));
    expect(t.widget<TextField>(field('order')).controller!.text, '-10');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(
        (await api.inspectManagedWorldbookEntries(scope: global, bookId: id))
            .value(0, 'comment'),
        'A');
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });
  testWidgets(
      'focus and selection-only changes never materialize missing defaults or null body',
      (t) async {
    const raw = '[{"comment":"A","content":null,"constant":false}]';
    final id = await fixture(raw);
    await mountEditor(t, id);
    await t.showKeyboard(field('content'));
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(access.commits, 0);
    await tap(t, key('entry-advanced'));
    await reveal(t, field('probability'));
    await t.showKeyboard(field('probability'));
    t.testTextInput.updateEditingValue(const TextEditingValue(
        text: '100', selection: TextSelection.collapsed(offset: 1)));
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    await reveal(t, field('group'));
    await t.showKeyboard(field('group'));
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(access.commits, 0);
    expect(
        (await api.inspectManagedWorldbookEntries(scope: global, bookId: id))
            .rawEntries,
        raw);
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });
  for (final width in [411.0, 320.0]) {
    testWidgets(
        'layout $width dp ${width == 320 ? '150%' : '100%'} with long text, advanced, keyboard, rotate and delete confirmation',
        (t) async {
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final long = List.filled(7, '长标题与设定').join();
      final content = List.filled(16, '沿着海港前行，\n保留正文换行。').join('\n');
      final id = await fixture(
          '[{"comment":"$long","content":"正文摘要仅两行","constant":false,"keys":["海港"],"selective":true,"selectiveLogic":3}]');
      await mountList(t, id, scale: width == 320 ? 1.5 : 1);
      await screenshot(t, 'list-${width.toInt()}');
      await tap(t, key('entry-row-0'));
      await screenshot(t, 'editor-${width.toInt()}');
      expect(t.widget<TextField>(field('comment')).enabled, true);
      await t.enterText(field('content'), content);
      await t.pump(const Duration(seconds: 1));
      await settle(t);
      await reveal(t, key('entry-advanced'));
      await t.pumpAndSettle();
      await t.tap(key('entry-advanced'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('高级设置'));
      await t.pumpAndSettle();
      await screenshot(t, 'advanced-${width.toInt()}');
      await reveal(t, field('group'));
      await t.pumpAndSettle();
      await t.showKeyboard(field('group'));
      t.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(t.view.resetViewInsets);
      await t.pumpAndSettle();
      await reveal(t, field('group'));
      expect(t.getRect(field('group')).bottom, lessThanOrEqualTo(600));
      await screenshot(t, 'keyboard-${width.toInt()}');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
      expect(t.testTextInput.isVisible, false);
      t.view.resetViewInsets();
      await t.pumpAndSettle();
      t.view.physicalSize = Size(900, width);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      t.view.physicalSize = Size(width, 900);
      await t.pumpAndSettle();
      t.testTextInput.hide();
      await t.pump();
      await reveal(t, key('entry-delete'));
      await t.pumpAndSettle();
      await t.tap(key('entry-delete'));
      await settle(t);
      expect(find.text('删除这条设定？'), findsOneWidget);
      await screenshot(t, 'delete-${width.toInt()}');
      await tap(t, find.text('取消'));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await settle(t);
    });
  }
}
