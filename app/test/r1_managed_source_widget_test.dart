import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/models.dart' show ChatEvent;
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/characters/character_import_page.dart';
import 'package:muse_app/ui/chat/muse_chat_app.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/library/novel_detail_page.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/worldbooks/managed_source_selection.dart';
import 'package:muse_app/ui/worldbooks/worldbook_detail_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_entry_editor_page.dart';

class _Navigation extends LibraryNavigation {
  _Navigation(ApiClient api, AppDatabase db)
      : super(api: api, versionHistory: MessageVersionHistory(db));
  @override
  Future<void> openChat(
      BuildContext context, String sessionId, List<String> members,
      {String? novelId, String? novelName, ChatPageBuilder? page}) async {}
}

class _NoModel extends ApiChatGateway {
  _NoModel(super.api);
  @override
  Future<ChatTurnResult> generate(
          ChatTurnRequest request,
          ChatCancellation cancellation,
          void Function(ChatEvent) onEvent) async =>
      const ChatTurnResult(outcome: ChatTurnOutcome.committed, userSaved: true);
}

class _DelayedStore extends CardArtStore {
  final Future<void> gate;
  final publishing = Completer<void>();
  _DelayedStore(super.rootDir, this.gate);
  @override
  Future<void> publish(
      String operationId, String relativePath, Uint8List bytes) async {
    if (!publishing.isCompleted) publishing.complete();
    await gate;
    await super.publish(operationId, relativePath, bytes);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late Directory temp;
  const name = '合成角色与很长的世界书名称用于窄屏布局验证';
  final source = utf8.encode(jsonEncode({
    'name': name,
    'first_mes': '合成开场',
    'character_book': {
      'entries': [
        {'content': 'SYNTHETIC_LORE', 'constant': true}
      ]
    }
  }));
  setUpAll(() async {
    final font = FontLoader('NotoSansSC')
      ..addFont(rootBundle.load('assets/fonts/NotoSansSC-Regular.otf'))
      ..addFont(rootBundle.load('assets/fonts/NotoSansSC-Bold.otf'));
    await font.load();
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
  });
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forValidation();
    temp = await Directory.systemTemp.createTemp('muse_r1_widget_');
    api = ApiClient.forDatabase(db, cardArtStore: CardArtStore(temp.path));
  });
  tearDown(() async {
    await db.close();
    for (var attempt = 0;; attempt++) {
      try {
        await temp.delete(recursive: true);
        break;
      } on FileSystemException catch (error) {
        if (!Platform.isWindows ||
            error.osError?.errorCode != 32 ||
            attempt == 9) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });
  Future<void> waitUntil(WidgetTester t, FutureOr<bool> Function() ready,
      String description) async {
    final elapsed = Stopwatch()..start();
    do {
      await t.pump(const Duration(milliseconds: 20));
      if (await ready()) return;
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)));
    } while (elapsed.elapsed < const Duration(seconds: 10));
    fail('Timed out waiting for $description');
  }

  Future<void> waitForFinder(WidgetTester t, Finder finder) => waitUntil(t,
      () => finder.evaluate().isNotEmpty, finder.describeMatch(Plurality.one));

  Future<void> waitForImportPreview(WidgetTester t) {
    final pick = find.byKey(const Key('pick-character-file'));
    return waitUntil(
        t,
        () =>
            pick.evaluate().isNotEmpty &&
            t.widget<ButtonStyleButton>(pick).onPressed != null &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty,
        'character import preview to finish loading');
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 25; i++) {
      await t.pump(const Duration(milliseconds: 30));
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      if (i > 5 &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty &&
          find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        break;
      }
    }
    // Confirmation dialogs can cover a deliberately busy parent page.
    await t.pump(const Duration(milliseconds: 500));
  }

  Future<void> waitForSessions(WidgetTester t) => waitUntil(t, () async {
        final rows = await t.runAsync(() => db.select(db.conversations).get());
        return rows!.isNotEmpty;
      }, 'session creation');

  Future<void> tap(WidgetTester t, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await t.scrollUntilVisible(finder, 300,
          scrollable: find.byType(Scrollable).first);
    }
    await t.ensureVisible(finder);
    await t.pump();
    expect(finder.hitTestable(), findsOneWidget);
    final buttons = find.ancestor(
        of: finder,
        matching:
            find.byWidgetPredicate((widget) => widget is ButtonStyleButton));
    final icons = find.ancestor(of: finder, matching: find.byType(IconButton));
    VoidCallback? callback;
    if (buttons.evaluate().isNotEmpty) {
      callback = t.widget<ButtonStyleButton>(buttons.first).onPressed;
    }
    if (icons.evaluate().isNotEmpty) {
      callback = t.widget<IconButton>(icons.first).onPressed;
    }
    if (t.widget(finder) case final ButtonStyleButton button) {
      callback = button.onPressed;
    }
    if (t.widget(finder) case final IconButton button) {
      callback = button.onPressed;
    }
    await t.runAsync(() async {
      if (callback == null) {
        await t.tap(finder);
      } else {
        callback();
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
    });
    await settle(t);
  }

  Future<String> imported() async => (await api.confirmCardImport(
          await api.previewCardImport(source, 'synthetic.json'),
          operationId: 'synthetic'))
      .id;
  Future<void> image(WidgetTester t, String label) async {
    final directory = Platform.environment['R1_LAYOUT_EXPORT'];
    if (directory == null) return;
    final boundary =
        t.renderObject<RenderRepaintBoundary>(find.byKey(const Key('r1-png')));
    await t.runAsync(() async {
      final bitmap = await boundary.toImage();
      final bytes = await bitmap.toByteData(format: ui.ImageByteFormat.png);
      await Directory(directory).create(recursive: true);
      await File('$directory/$label.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      bitmap.dispose();
    });
  }

  Widget app(Widget page, double scale) => RepaintBoundary(
      key: const Key('r1-png'),
      child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: museTheme(),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!),
          home: page));

  for (final layout in [(411.0, 1.0), (320.0, 1.5)]) {
    testWidgets(
        'real import preview confirmation management and entry page ${layout.$1}/${layout.$2}',
        (t) async {
      t.view.physicalSize = Size(layout.$1, 920);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(app(
          Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () => Navigator.push<String>(
                          context,
                          MaterialPageRoute(
                              builder: (_) => CharacterImportPage(
                                  api: api,
                                  pickFile: () async => (
                                        bytes: source,
                                        name: 'synthetic.json'
                                      )))),
                      child: const Text('打开导入')))),
          layout.$2));
      await tap(t, find.text('打开导入'));
      await tap(t, find.byKey(const Key('pick-character-file')));
      await waitForImportPreview(t);
      final preview = find.byKey(const Key('embedded-book-preview'));
      if (preview.evaluate().isEmpty) {
        await t.scrollUntilVisible(preview, 300,
            scrollable: find.byType(Scrollable).first);
      }
      await t.ensureVisible(preview);
      expect(preview, findsOneWidget);
      expect(await t.runAsync(() => db.select(db.worldbooks).get()), isEmpty);
      await image(t, 'import-${layout.$1.toInt()}-${layout.$2}');
      final confirm = find.byKey(const Key('confirm-character-import'));
      if (confirm.evaluate().isEmpty) {
        await t.scrollUntilVisible(confirm, 300,
            scrollable: find.byType(Scrollable).first);
      }
      await t.ensureVisible(confirm);
      final confirmAction = t.widget<FilledButton>(confirm).onPressed!;
      await t.runAsync(() async {
        confirmAction();
        confirmAction();
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await settle(t);
      await waitForFinder(t, find.text('角色卡与管理书已保存'));
      expect(find.text('角色卡与管理书已保存'), findsOneWidget);
      expect(
          await t.runAsync(() => db.select(db.worldbooks).get()), hasLength(1));
      await tap(t, find.text('管理世界书'));
      await waitForFinder(t, find.text('$name · 内嵌世界书'));
      await tap(t, find.text('$name · 内嵌世界书'));
      await waitForFinder(t, find.byType(WorldbookDetailPage));
      expect(find.byType(WorldbookDetailPage), findsOneWidget);
      await image(t, 'managed-detail-${layout.$1.toInt()}-${layout.$2}');
      await tap(t, find.byKey(const Key('entry-row-0')));
      await waitForFinder(t, find.byType(WorldbookEntryEditorPage));
      expect(find.byType(WorldbookEntryEditorPage), findsOneWidget);
      final content = find.byKey(const Key('entry-field-content'));
      await t.ensureVisible(content);
      await t.enterText(content, 'INDEPENDENT_MANAGED_EDIT');
      await t.pump(const Duration(seconds: 1));
      await settle(t);
      await waitUntil(t, () async {
        final rows = await t.runAsync(() => db.select(db.worldbooks).get());
        return rows!.single.entries.contains('INDEPENDENT_MANAGED_EDIT');
      }, 'worldbook autosave');
      final edited =
          (await t.runAsync(() => db.select(db.worldbooks).get()))!.single;
      expect(edited.entries, contains('INDEPENDENT_MANAGED_EDIT'));
      final original =
          (await t.runAsync(() => db.select(db.cardRevisions).get()))!.single;
      expect(original.data, contains('SYNTHETIC_LORE'));
      expect(original.data, isNot(contains('INDEPENDENT_MANAGED_EDIT')));
      await image(t, 'managed-editor-${layout.$1.toInt()}-${layout.$2}');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });
    testWidgets(
        'real novel page copies private replacement ${layout.$1}/${layout.$2}',
        (t) async {
      t.view.physicalSize = Size(layout.$1, 920);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final card = await t.runAsync(imported);
      final novel = await t.runAsync(
          () => api.createNovel(name: '合成小说', data: {'mode': 'single'}));
      final revision =
          (await t.runAsync(() => api.listCardRevisions(card!)))!.single;
      final privateCard = await t.runAsync(() => api.referenceWritingCharacter(
          novelId: novel!, sourceCardId: card!, sourceRevisionId: revision.id));
      await t.pumpWidget(app(
          NovelDetailPage(
              api: api, novelId: novel!, navigation: _Navigation(api, db)),
          layout.$2));
      await settle(t);
      await waitForFinder(t, find.byKey(const Key('create-novel-session')));
      await tap(t, find.byKey(const Key('create-novel-session')));
      await tap(t, find.text('创建并进入'));
      await waitForFinder(t, find.byType(ManagedSourceSelection));
      expect(find.byType(ManagedSourceSelection), findsOneWidget);
      await tap(t, find.byKey(const Key('copy-managed-source')));
      await tap(t, find.byKey(const Key('confirm-managed-source-copy')));
      await waitForSessions(t);
      final sessions =
          await t.runAsync(() => db.select(db.conversations).get());
      expect(sessions, hasLength(1));
      final scope = await t.runAsync(
          () => GenerationWorldbookScope.resolve(db, sessions!.single.id));
      expect(scope!.novelId, novel);
      expect(scope.characterEntries(privateCard!), isEmpty);
      expect(scope.books.single.novelId, novel);
      await image(t, 'novel-${layout.$1.toInt()}-${layout.$2}');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });
  }
  testWidgets(
      'real independent chat first send creates managed policy with synthetic gateway',
      (t) async {
    final card = await t.runAsync(imported);
    await t.pumpWidget(MuseChatApp(
        api: api,
        versionHistory: MessageVersionHistory(db),
        draftStore: MemoryChatDraftStore(),
        gateway: _NoModel(api)));
    await settle(t);
    await waitForFinder(t, find.text(name));
    await tap(t, find.text(name));
    await waitForFinder(t, find.byKey(const Key('chat-draft')));
    await t.enterText(find.byKey(const Key('chat-draft')), '合成首句');
    await tap(t, find.byKey(const Key('chat-send')));
    await waitForSessions(t);
    final sessions = await t.runAsync(() => db.select(db.conversations).get());
    expect(sessions, hasLength(1));
    final scope = await t.runAsync(
        () => GenerationWorldbookScope.resolve(db, sessions!.single.id));
    expect(scope!.characterEntries(card!), isEmpty);
    expect(scope.sessionEntries().single['content'], 'SYNTHETIC_LORE');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await settle(t);
  });
  testWidgets(
      'copy confirmation cancellation and source selection cancellation leave no session or private book',
      (t) async {
    final card = await t.runAsync(imported);
    final sourceId = await t.runAsync(() => api.cardManagedWorldbookId(card!));
    final novel =
        await t.runAsync(() => api.createNovel(name: '合成小说', data: {}));
    await t.pumpWidget(app(
        Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => showDialog<({String id, bool copied})>(
                        context: context,
                        builder: (_) => ManagedSourceSelection(
                            api: api,
                            novelId: novel!,
                            sourceId: sourceId!,
                            cardName: name)),
                    child: const Text('选择')))),
        1));
    await tap(t, find.text('选择'));
    await tap(t, find.byKey(const Key('copy-managed-source')));
    await tap(t, find.text('取消'));
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.byType(ManagedSourceSelection), findsNothing);
    expect(await t.runAsync(() => db.select(db.conversations).get()), isEmpty);
    expect(
        await t.runAsync(() => api
            .inspectManagedWorldbooks(WorldbookManagementScope.novel(novel!))),
        isEmpty);
  });
  for (final failure in ['none', 'copy', 'session']) {
    testWidgets(
        'real novel selection existing private book and failure feedback $failure',
        (t) async {
      if (failure == 'none') {
        t.view.physicalSize = const Size(320, 920);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
      }
      final global = await t.runAsync(imported);
      final sourceId =
          await t.runAsync(() => api.cardManagedWorldbookId(global!));
      final novel =
          await t.runAsync(() => api.createNovel(name: '合成失败场景', data: {}));
      final revision =
          (await t.runAsync(() => api.listCardRevisions(global!)))!.single;
      await t.runAsync(() => api.referenceWritingCharacter(
          novelId: novel!,
          sourceCardId: global!,
          sourceRevisionId: revision.id));
      String? private;
      if (failure == 'none') {
        private = await t.runAsync(() => api.copyGlobalWorldbookToNovel(
            novelId: novel!, sourceId: sourceId!));
      } else {
        final table = failure == 'copy' ? 'worldbooks' : 'conversations';
        await t.runAsync(() => db.customStatement(
            "CREATE TRIGGER r1_fail BEFORE INSERT ON $table BEGIN SELECT RAISE(ABORT, 'synthetic widget failure'); END"));
      }
      await t.pumpWidget(app(
          NovelDetailPage(
              api: api, novelId: novel!, navigation: _Navigation(api, db)),
          failure == 'none' ? 1.5 : 1));
      await settle(t);
      await waitForFinder(t, find.byKey(const Key('create-novel-session')));
      await tap(t, find.byKey(const Key('create-novel-session')));
      await tap(t, find.text('创建并进入'));
      await waitForFinder(t, find.byType(ManagedSourceSelection));
      if (private != null) {
        await tap(t, find.byKey(Key('managed-source-$private')));
      } else {
        await tap(t, find.byKey(const Key('copy-managed-source')));
        await tap(t, find.byKey(const Key('confirm-managed-source-copy')));
      }
      switch (failure) {
        case 'none':
          await waitForSessions(t);
        case 'copy':
          await waitForFinder(t, find.textContaining('复制结果暂时无法核实'));
        case 'session':
          await waitForFinder(t, find.textContaining('副本已创建，但会话尚未创建/关联'));
      }
      final sessions =
          await t.runAsync(() => db.select(db.conversations).get());
      final books = await t.runAsync(() =>
          api.inspectManagedWorldbooks(WorldbookManagementScope.novel(novel)));
      if (failure == 'none') {
        expect(sessions, hasLength(1));
        expect(books, hasLength(1));
      } else if (failure == 'copy') {
        expect(sessions, isEmpty);
        expect(books, isEmpty);
        expect(find.textContaining('复制结果暂时无法核实'), findsOneWidget);
        expect(
            t
                .widget<OutlinedButton>(
                    find.byKey(const Key('copy-managed-source')))
                .onPressed,
            isNull);
      } else {
        expect(sessions, isEmpty);
        expect(books, hasLength(1));
        expect(find.textContaining('副本已创建，但会话尚未创建/关联'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });
  }
  testWidgets(
      'malformed entry position is shown without any persistent import effects',
      (t) async {
    await t.pumpWidget(app(
        CharacterImportPage(
            api: api,
            pickFile: () async => (
                  bytes: utf8.encode(
                      '{"name":"invalid","character_book":{"entries":[{},1]}}'),
                  name: 'invalid.json'
                )),
        1));
    await tap(t, find.byKey(const Key('pick-character-file')));
    await waitForFinder(t, find.textContaining('character_book.entries[1]'));
    expect(find.textContaining('character_book.entries[1]'), findsOneWidget);
    expect(await t.runAsync(() => db.select(db.cardFileOperations).get()),
        isEmpty);
    expect(await t.runAsync(() => db.select(db.worldbooks).get()), isEmpty);
    expect(await t.runAsync(() => temp.list().toList()), isEmpty);
  });
  testWidgets(
      'multi-role copy then cancellation reports completed private book without session',
      (t) async {
    t.view.physicalSize = const Size(320, 920);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final first = await t.runAsync(imported);
    final secondSource = utf8.encode(jsonEncode({
      'name': '第二位合成角色',
      'character_book': {
        'entries': [
          {'content': 'SECOND', 'constant': true}
        ]
      }
    }));
    final second = await t.runAsync(() async => (await api.confirmCardImport(
            await api.previewCardImport(secondSource, 'second.json'),
            operationId: 'second'))
        .id);
    final novel = await t.runAsync(
        () => api.createNovel(name: '合成多人小说', data: {'mode': 'group'}));
    for (final card in [first!, second!]) {
      final revision =
          (await t.runAsync(() => api.listCardRevisions(card)))!.single;
      await t.runAsync(() => api.referenceWritingCharacter(
          novelId: novel!, sourceCardId: card, sourceRevisionId: revision.id));
    }
    await t.pumpWidget(app(
        NovelDetailPage(
            api: api, novelId: novel!, navigation: _Navigation(api, db)),
        1.5));
    await settle(t);
    await waitForFinder(t, find.byKey(const Key('create-novel-session')));
    await tap(t, find.byKey(const Key('create-novel-session')));
    final checkbox =
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile).last);
    checkbox.onChanged!(true);
    await settle(t);
    await tap(t, find.text('创建并进入'));
    await waitForFinder(t, find.byType(ManagedSourceSelection));
    await tap(t, find.byKey(const Key('copy-managed-source')));
    await tap(t, find.byKey(const Key('confirm-managed-source-copy')));
    await waitForFinder(t, find.byType(ManagedSourceSelection));
    expect(find.byType(ManagedSourceSelection), findsOneWidget);
    await waitForFinder(t, find.text('取消来源选择'));
    await tap(t, find.text('取消来源选择'));
    await waitForFinder(t, find.textContaining('副本已创建，但会话尚未创建/关联'));
    expect(find.textContaining('副本已创建，但会话尚未创建/关联'), findsOneWidget);
    expect(await t.runAsync(() => db.select(db.conversations).get()), isEmpty);
    expect(
        await t.runAsync(() => api
            .inspectManagedWorldbooks(WorldbookManagementScope.novel(novel))),
        hasLength(1));
    await image(t, 'multi-role-cancel-320-1.5');
    expect(t.takeException(), isNull);
  });
  testWidgets('late picker completion is isolated from the replacement page',
      (t) async {
    final pending = Completer<({List<int> bytes, String name})?>();
    await t.pumpWidget(
        app(CharacterImportPage(api: api, pickFile: () => pending.future), 1));
    await tap(t, find.byKey(const Key('pick-character-file')));
    await waitForFinder(t, find.byType(LinearProgressIndicator));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await t.pumpWidget(app(const Scaffold(body: Text('新的页面')), 1));
    await t.runAsync(() async {
      pending.complete((bytes: source, name: 'synthetic.json'));
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await settle(t);
    expect(find.text('新的页面'), findsOneWidget);
    expect(await t.runAsync(() => db.select(db.cardFileOperations).get()),
        isEmpty);
    expect(t.takeException(), isNull);
  });
  testWidgets(
      'approved delayed import finishes once without navigating the replacement page',
      (t) async {
    final (gate, store) = (await t.runAsync(() async {
      final gate = Completer<void>();
      return (gate, _DelayedStore(temp.path, gate.future));
    }))!;
    api = ApiClient.forDatabase(db, cardArtStore: store);
    await t.pumpWidget(app(
        CharacterImportPage(
            api: api,
            pickFile: () async => (bytes: source, name: 'synthetic.json')),
        1));
    await tap(t, find.byKey(const Key('pick-character-file')));
    final confirm = find.byKey(const Key('confirm-character-import'));
    await waitForImportPreview(t);
    await t.scrollUntilVisible(confirm, 300,
        scrollable: find.byType(Scrollable).first);
    final action = t.widget<FilledButton>(confirm).onPressed!;
    await t.runAsync(() async {
      action();
      action();
      await store.publishing.future.timeout(const Duration(seconds: 5));
    });
    await t.pump();
    expect(t.widget<FilledButton>(confirm).onPressed, isNull);
    expect(await t.runAsync(() => db.select(db.worldbooks).get()), isEmpty);
    await t.pumpWidget(app(const Scaffold(body: Text('新的页面')), 1));
    await t.runAsync(() async {
      gate.complete();
      final elapsed = Stopwatch()..start();
      do {
        final operations = await db.select(db.cardFileOperations).get();
        if (operations.any((row) => row.state == 'committed')) return;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      } while (elapsed.elapsed < const Duration(seconds: 5));
    });
    await settle(t);
    expect(find.text('新的页面'), findsOneWidget);
    expect(
        await t.runAsync(() => db.select(db.worldbooks).get()), hasLength(1));
    expect(
        (await t.runAsync(() => db.select(db.cardFileOperations).get()))!
            .single
            .state,
        'committed');
    expect(t.takeException(), isNull);
  });
}
