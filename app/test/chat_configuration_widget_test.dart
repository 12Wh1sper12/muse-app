import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_configuration.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/chat/chat_configuration_sheet.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'support/session_isolation_fixture.dart';

class _WidgetAccess extends ChatConfigurationAccess {
  bool failParams = false, failRead = false;
  Completer<void>? hold;
  _WidgetAccess(super.api);
  @override
  Future<ChatParams> params(String sid) async {
    await hold?.future;
    if (failRead) throw const FileSystemException('widget read unavailable');
    return super.params(sid);
  }

  @override
  Future<void> writeParams(String sid, ChatParams p) async {
    if (failParams) throw const FileSystemException('widget write unavailable');
    return super.writeParams(sid, p);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late ApiClient api;
  late Map<String, String> secure;
  late ChatWorkspace w;
  late _WidgetAccess access;
  final books = <String>[];
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('m26b-widget-');
    secure = {
      'default_model': 'mock:global',
      'model_entries': jsonEncode([
        for (var i = 0; i < 20; i++)
          {
            'id': 'mock:模型$i',
            'provider': 'mock',
            'model': '模型$i',
            'enabled': i == 0
          }
      ])
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            channel, (call) async => secure[(call.arguments as Map)['key']]);
  });
  tearDown(() async {
    w.dispose();
    await Engine.instance.db.close();
    Engine.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await dir.delete(recursive: true);
  });
  Future<void> seed(WidgetTester tester, {int bookCount = 12}) async {
    await tester.runAsync(() async {
      await Engine.initForTesting(filePath: '${dir.path}/widget.db');
      api = legacyChatApi(Engine.instance.db);
      final card = (await api.createCard({
        'name': '配置角色',
        'description': 'M26B',
        'default_model_id': 'mock:模型0'
      }))['id'] as String;
      final sid = (await api.createSession(
              mode: 'group', memberIds: [card], name: '配置验收'))
          .id;
      books.clear();
      for (var i = 0; i < bookCount; i++) {
        books.add(await api.saveWorldbook(name: '世界书 $i', entries: []));
      }
      w = await ChatWorkspace.open(api, sid, [card],
          versionHistory: MessageVersionHistory(Engine.instance.db));
      access = _WidgetAccess(api);
    });
  }

  Future<void> mount(WidgetTester tester, {ChatWorkspace? workspace}) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!),
        home:
            ChatPage(workspace: workspace ?? w, configurationAccess: access)));
    await tester.pumpAndSettle();
  }

  Future<void> showScaled(WidgetTester tester, double scale) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!),
        home: ChatPage(workspace: w, configurationAccess: access)));
    await tester.pumpAndSettle();
  }

  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 250 && !done(); i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 8)));
      await tester.pump();
    }
    expect(done(), isTrue);
    await tester.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester tester, Finder target,
      {double delta = 230}) async {
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(target, delta,
          scrollable: find
              .descendant(
                  of: find.byKey(const Key('chat-configuration-scroll')),
                  matching: find.byType(Scrollable))
              .first);
    }
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }

  Future<ChatConfiguration> open(WidgetTester tester, bool worldbooks) async {
    await tester.tap(find.byTooltip('对话工具'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(
        Key(worldbooks ? 'chat-worldbooks' : 'chat-model-configuration')));
    await tester.tap(find.byKey(
        Key(worldbooks ? 'chat-worldbooks' : 'chat-model-configuration')));
    await tester.pump(const Duration(milliseconds: 350));
    final e = tester
        .widget<ChatConfigurationSheet>(find.byType(ChatConfigurationSheet))
        .editor;
    await waitFor(tester, () => !e.loading);
    return e;
  }

  tearDown(() {});

  testWidgets('真实工具世界书入口、320dp150%长列表滚动、取消不保存且释放单锁', (tester) async {
    await seed(tester);
    await mount(tester);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final e = await open(tester, true);
    expect(e.books.length, 12);
    expect(w.chat!.state.interaction, isTrue);
    await reveal(tester, find.byKey(Key('worldbook-${books.first}')));
    await tester.tap(find.byKey(Key('worldbook-${books.first}')));
    await tester.pump();
    expect(e.booksDirty, isTrue);
    await tester.scrollUntilVisible(
        find.byKey(Key('worldbook-${books.last}')), 280,
        scrollable: find
            .descendant(
                of: find.byKey(const Key('chat-configuration-scroll')),
                matching: find.byType(Scrollable))
            .first);
    expect(find.text('世界书 11'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('config-cancel')), 300,
        scrollable: find
            .descendant(
                of: find.byKey(const Key('chat-configuration-scroll')),
                matching: find.byType(Scrollable))
            .first);
    await tester.tap(find.byKey(const Key('config-cancel')));
    await tester.pumpAndSettle();
    expect(
        (await tester
            .runAsync(() => api.getSessionWorldbookIds(w.chat!.sessionId)))!,
        isEmpty);
    expect(w.chat!.state.interaction, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('B1 异常手动引用必须确认移除并另行保存；搜索不写数据库', (tester) async {
    await seed(tester, bookCount: 2);
    await tester.runAsync(
        () => api.updateSessionWorldbookIds(w.chat!.sessionId, ['b1-missing']));
    await mount(tester);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final e = await open(tester, true);
    await reveal(tester, find.byKey(const Key('worldbook-search')));
    await tester.enterText(find.byKey(const Key('worldbook-search')), '世界书 1');
    await tester.pumpAndSettle();
    expect(
        await tester
            .runAsync(() => api.getSessionWorldbookIds(w.chat!.sessionId)),
        ['b1-missing']);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final remove = find.byKey(const Key('worldbook-remove-b1-missing'));
    await reveal(tester, remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.textContaining('不会删除世界书，也不会修改角色绑定'), findsOneWidget);
    await tester.tap(find.text('确认移除'));
    await tester.pumpAndSettle();
    expect(e.removedBooks, ['b1-missing']);
    expect(
        await tester
            .runAsync(() => api.getSessionWorldbookIds(w.chat!.sessionId)),
        ['b1-missing']);
    await reveal(tester, find.byKey(const Key('config-save-worldbooks')),
        delta: -230);
    await tester.tap(find.byKey(const Key('config-save-worldbooks')));
    await waitFor(
        tester,
        () =>
            e.results[ConfigurationField.worldbooks] ==
                ConfigurationResult.saved &&
            !e.saving);
    expect(
        await tester
            .runAsync(() => api.getSessionWorldbookIds(w.chat!.sessionId)),
        isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('模型入口长列表可滚动，空模型和加载失败明确反馈', (tester) async {
    await seed(tester, bookCount: 0);
    secure['model_entries'] = '[]';
    await mount(tester);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final e = await open(tester, false);
    expect(e.models, isEmpty);
    expect(find.byKey(const Key('models-empty')), findsOneWidget);
    expect(find.textContaining('注册表'), findsWidgets);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    access.failRead = true;
    await open(tester, false);
    expect(find.byKey(const Key('config-error')), findsOneWidget);
    expect(find.text('重新读取'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('模型注册长列表可选，模型与参数分别保存，参数失败保留文本缓冲', (tester) async {
    await seed(tester);
    await mount(tester);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final e = await open(tester, false);
    await tester.ensureVisible(find.byWidgetPredicate((widget) =>
        widget is DropdownButtonFormField<String> &&
        widget.key is ValueKey<String> &&
        (widget.key as ValueKey<String>).value.startsWith('config-model-')));
    await tester.tap(find.byWidgetPredicate((widget) =>
        widget is DropdownButtonFormField<String> &&
        widget.key is ValueKey<String> &&
        (widget.key as ValueKey<String>).value.startsWith('config-model-')));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(find.text('mock:模型19'),
        find.byType(Scrollable).last, const Offset(0, -180));
    await tester.tap(find.text('mock:模型19').last);
    await tester.pumpAndSettle();
    expect(e.modelDraft, 'mock:模型19');
    await reveal(tester, find.byKey(const Key('config-save-model')));
    await tester.tap(find.byKey(const Key('config-save-model')));
    await waitFor(tester, () => !e.saving);
    expect(e.results[ConfigurationField.model], ConfigurationResult.saved);
    await reveal(tester, find.byKey(const Key('config-temperature')));
    await tester.enterText(find.byKey(const Key('config-temperature')), '0.65');
    await tester.pump();
    access.failParams = true;
    await reveal(tester, find.byKey(const Key('config-save-params')));
    await tester.tap(find.byKey(const Key('config-save-params')));
    await waitFor(tester, () => !e.saving);
    expect(e.results[ConfigurationField.params], ConfigurationResult.failed);
    expect(tester.testTextInput.isVisible, isFalse,
        reason: '保存后收起键盘，让真实回执反馈可见');
    expect(e.paramEdits['temperature'], 0.65);
    expect(find.byKey(const Key('config-notice-params')), findsOneWidget);
    await reveal(tester, find.byKey(const Key('config-temperature')),
        delta: -230);
    expect(
        tester
            .widget<TextField>(find.byKey(const Key('config-temperature')))
            .controller!
            .text,
        '0.65');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('自动间隔两个配置入口均禁用，不会隐式停止自动', (tester) async {
    await seed(tester);
    await mount(tester);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    w.chat!.toggleAutoMode();
    await tester.pump();
    await tester.tap(find.byTooltip('对话工具'));
    await tester.pumpAndSettle();
    for (final key in ['chat-worldbooks', 'chat-model-configuration']) {
      expect(tester.widget<DenovaGroupedRow>(find.byKey(Key(key))).enabled,
          isFalse);
    }
    expect(w.chat!.state.autoMode, isTrue);
    w.chat!.stop();
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('配置弹层打开后Workspace被替换，旧保存不得写入新会话', (tester) async {
    await seed(tester, bookCount: 1);
    await mount(tester);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final e = await open(tester, true);
    e.selectBook(books.first, true);
    await tester.pump();
    final old = w;
    final fresh = (await tester.runAsync(() => ChatWorkspace.open(
        api, w.chat!.sessionId, w.chat!.memberIds,
        versionHistory: MessageVersionHistory(Engine.instance.db))))!;
    await mount(tester, workspace: fresh);
    expect(e.canSave, isFalse);
    expect(await tester.runAsync(() => e.save(ConfigurationField.worldbooks)),
        ConfigurationResult.notAllowed);
    expect(
        (await tester
            .runAsync(() => api.getSessionWorldbookIds(old.chat!.sessionId)))!,
        isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    old.dispose();
    w = fresh;
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('真实加载态与键盘视口下弹层滚动无溢出', (tester) async {
    await seed(tester);
    await tester.runAsync(() => api.updateChatParams(
        w.chat!.sessionId, const ChatParams(reasoning: ReasoningLevel.high)));
    await mount(tester);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    access.hold = Completer<void>();
    await tester.tap(find.byTooltip('对话工具'));
    await tester.pumpAndSettle();
    await tester
        .ensureVisible(find.byKey(const Key('chat-model-configuration')));
    await tester.tap(find.byKey(const Key('chat-model-configuration')));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    access.hold!.complete();
    final e = tester
        .widget<ChatConfigurationSheet>(find.byType(ChatConfigurationSheet))
        .editor;
    await waitFor(tester, () => !e.loading);
    await reveal(tester, find.byKey(const Key('config-reasoning')));
    final reasoning = tester.widget<DropdownButton<String>>(find.descendant(
        of: find.byKey(const Key('config-reasoning')),
        matching: find.byType(DropdownButton<String>)));
    expect(reasoning.items!.map((item) => item.value), contains('off'));
    expect(reasoning.items!.map((item) => item.value), isNot(contains('')),
        reason: '已覆盖枚举仅提供可兑现的选项，不承诺旧API无法表达的继承');
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await tester.pumpAndSettle();
    await reveal(tester, find.byKey(const Key('config-temperature')),
        delta: -230);
    await tester.tap(find.byKey(const Key('config-temperature')));
    await tester.pump();
    await reveal(tester, find.byKey(const Key('config-cancel')));
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Finder configurationScroll() => find.descendant(
      of: find.byKey(const Key('chat-configuration-scroll')),
      matching: find.byType(Scrollable));

  bool overlapsY(Rect a, Rect b) => a.top < b.bottom && b.top < a.bottom;

  testWidgets('E1 世界书段搜索列表保存同屏，行高与保存 id 在默认和150%', (tester) async {
    await seed(tester);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final scale in [1.0, 1.5]) {
      await showScaled(tester, scale);
      final e = await open(tester, true);
      final scroll = configurationScroll();
      expect(tester.state<ScrollableState>(scroll.first).position.pixels, 0);
      final search = find.byKey(const Key('worldbook-search'));
      final save = find.byKey(const Key('config-save-worldbooks'));
      final first = e.books.first;
      final firstRow = find.byKey(Key('worldbook-${first['id']}'));
      expect(search.hitTestable(), findsOneWidget);
      expect(save, findsOneWidget);
      expect(firstRow.hitTestable(), findsOneWidget);
      expect(find.descendant(of: scroll, matching: search), findsNothing);
      expect(find.descendant(of: scroll, matching: save), findsNothing);
      expect(find.descendant(of: scroll, matching: firstRow), findsOneWidget);
      expect(tester.getSize(firstRow).height, greaterThanOrEqualTo(48));
      final name = find.descendant(
          of: firstRow, matching: find.text('${first['name']}'));
      final count = find.descendant(
          of: firstRow, matching: find.text('${first['entry_count']} 条'));
      final box = find.descendant(of: firstRow, matching: find.byType(Checkbox));
      expect(name, findsOneWidget);
      expect(count, findsOneWidget);
      expect(box, findsOneWidget);
      final nameRect = tester.getRect(name);
      final countRect = tester.getRect(count);
      final boxRect = tester.getRect(box);
      expect((nameRect.center.dy - countRect.center.dy).abs(), lessThan(4));
      expect(boxRect.center.dx, lessThan(nameRect.center.dx));
      expect(nameRect.center.dx, lessThan(countRect.center.dx));
      expect(overlapsY(boxRect, nameRect), isTrue);
      expect(overlapsY(boxRect, countRect), isTrue);
      final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
      final buttonRect = tester.getRect(save);
      expect(buttonRect.width, lessThan(screen.width / 2));
      expect(buttonRect.width, lessThan(tester.getSize(firstRow).width));
      expect(buttonRect.height, inInclusiveRange(40, 96));
      expect(buttonRect.top, greaterThanOrEqualTo(0));
      expect(buttonRect.bottom, lessThanOrEqualTo(screen.height));
      expect(overlapsY(buttonRect, tester.getRect(firstRow)), isFalse);
      final query = '${e.books[3]['name']}';
      await tester.enterText(search, query);
      await tester.pumpAndSettle();
      expect(find.byKey(Key('worldbook-${e.books[3]['id']}')).hitTestable(),
          findsOneWidget);
      expect(find.byKey(Key('worldbook-${first['id']}')), findsNothing);
      expect(find.descendant(of: configurationScroll(), matching: search),
          findsNothing);
      await tester.enterText(search, '');
      await tester.pumpAndSettle();
      final third = e.books[2];
      bool checked(Object id) => tester
          .widget<Checkbox>(find.descendant(
              of: find.byKey(Key('worldbook-$id')),
              matching: find.byType(Checkbox)))
          .value!;
      if (scale == 1.0) {
        await tester.tap(find.byKey(Key('worldbook-${first['id']}')));
        await tester.pump();
        await tester.tap(find.byKey(Key('worldbook-${third['id']}')));
        await tester.pump();
      } else {
        await tester.tap(find.byKey(Key('worldbook-${e.books[1]['id']}')));
        await tester.pump();
        expect(checked(e.books[1]['id']), isTrue);
      }
      expect(checked(first['id']), isTrue);
      expect(checked(third['id']), isTrue);
      final saveButton =
          tester.widget<FilledButton>(find.byKey(const Key('config-save-worldbooks')));
      expect(saveButton.onPressed, isNotNull);
      expect(save.hitTestable(), findsOneWidget);
      final searchOrigin = tester.getTopLeft(search);
      final saveOrigin = tester.getTopLeft(save);
      final last = e.books.last;
      final lastRow = find.byKey(Key('worldbook-${last['id']}'));
      await tester.scrollUntilVisible(lastRow, 200, scrollable: scroll.first);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(search), searchOrigin);
      expect(tester.getTopLeft(save), saveOrigin);
      expect(lastRow.hitTestable(), findsOneWidget);
      expect(overlapsY(tester.getRect(save), tester.getRect(lastRow)), isFalse);
      expect(tester.getSize(lastRow).height, greaterThanOrEqualTo(48));
      if (scale == 1.0) {
        await tester.tap(save);
        await waitFor(
            tester,
            () =>
                e.results[ConfigurationField.worldbooks] ==
                    ConfigurationResult.saved &&
                !e.saving);
        expect(
            await tester.runAsync(
                () => api.getSessionWorldbookIds(w.chat!.sessionId)),
            [first['id'], third['id']]);
      }
      expect(tester.takeException(), isNull);
      await reveal(tester, find.byKey(const Key('config-cancel')));
      await tester.tap(find.byKey(const Key('config-cancel')));
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('E1 世界书段空态有说明且不留空白列', (tester) async {
    await seed(tester, bookCount: 0);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final scale in [1.0, 1.5]) {
      await showScaled(tester, scale);
      await open(tester, true);
      final scroll = find.byKey(const Key('chat-configuration-scroll'));
      final empty = find.text('此会话作用域暂无可用世界书。');
      final search = find.byKey(const Key('worldbook-search'));
      final save = find.byKey(const Key('config-save-worldbooks'));
      expect(empty.hitTestable(), findsOneWidget);
      expect(search.hitTestable(), findsOneWidget);
      expect(tester.getSize(empty).width, greaterThan(160));
      expect(
          find.descendant(of: scroll, matching: find.byType(Checkbox)),
          findsNothing);
      expect(find.descendant(of: scroll, matching: search), findsNothing);
      expect(find.descendant(of: scroll, matching: save), findsNothing);
      expect(find.descendant(of: scroll, matching: empty), findsOneWidget);
      final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
      final buttonRect = tester.getRect(save);
      expect(buttonRect.width, lessThan(screen.width / 2));
      expect(buttonRect.width, greaterThan(48));
      expect(buttonRect.top, greaterThanOrEqualTo(0));
      expect(buttonRect.bottom, lessThanOrEqualTo(screen.height));
      expect(tester.state<ScrollableState>(configurationScroll().first)
          .position
          .pixels, 0);
      expect(tester.takeException(), isNull);
      await reveal(tester, find.byKey(const Key('config-cancel')));
      await tester.tap(find.byKey(const Key('config-cancel')));
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
