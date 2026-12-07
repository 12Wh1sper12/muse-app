import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/chat/muse_chat_app.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'support/chat_integration_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late IntegrationHarness h;
  late ChatReadingPreferences prefs;
  var preferenceRaw = '';
  setUp(() async {
    h = IntegrationHarness()..persistDrafts = false;
    await h.integrate();
    preferenceRaw = '';
    prefs = ChatReadingPreferences(
        key: 'm26d_widget',
        read: () async => preferenceRaw,
        write: (v) async {
          preferenceRaw = v;
        });
  });
  tearDown(() async => h.close());
  Future<void> mount(WidgetTester t, ChatWorkspace w,
      {bool large = false}) async {
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(large ? 1.5 : 1)),
            child: child!),
        home: ChatPage(
            key: const Key('same-page'),
            workspace: w,
            readingPreferences: prefs)));
    await t.pumpAndSettle();
  }

  Future<void> appeared(WidgetTester t, Finder target) async {
    for (var i = 0; i < 200 && target.evaluate().isEmpty; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    if (target.evaluate().isEmpty) {
      await t.scrollUntilVisible(target, 150,
          scrollable: find.byType(Scrollable).last);
    }
    expect(target, findsOneWidget);
    await t.pumpAndSettle();
  }

  testWidgets('D2 旧工具弹层在Workspace替换后不得继续原会话生成', (t) async {
    final old = h.w;
    final next =
        (await t.runAsync(() => h.openIntegrated(session: h.otherSession)))!;
    await mount(t, old);
    await t.tap(find.byTooltip('对话工具'));
    await t.pumpAndSettle();
    final stale = t
        .widget<DenovaGroupedRow>(find.byKey(const Key('chat-continue-tool')))
        .onTap!;
    await mount(t, next);
    await t.runAsync(() async {
      stale();
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await t.pumpAndSettle();
    expect(h.bodies, isEmpty, reason: '旧弹层的动作已失去Workspace所有权');
    expect(old.chat!.state.busy, isFalse);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('D4 旧同行弹层在Workspace替换后不得启动原会话自动轮次', (t) async {
    final old = h.w;
    final next =
        (await t.runAsync(() => h.openIntegrated(session: h.otherSession)))!;
    await mount(t, old);
    await t.tap(find.textContaining('发言').first);
    await appeared(t, find.byKey(const Key('chat-auto-start')));
    final stale = t
        .widget<DenovaGroupedRow>(find.byKey(const Key('chat-auto-start')))
        .onTap!;
    await mount(t, next);
    await t.runAsync(() async {
      stale();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
    expect(old.chat!.state.autoMode, isFalse);
    expect(h.bodies, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('D2 当前工具继续仍真实生成，修复不会禁用合法会话入口', (t) async {
    await mount(t, h.w);
    await t.tap(find.byTooltip('对话工具'));
    await t.pumpAndSettle();
    final action = t
        .widget<DenovaGroupedRow>(find.byKey(const Key('chat-continue-tool')))
        .onTap!;
    await t.runAsync(() async {
      action();
      for (var i = 0;
          i < 200 && (h.bodies.isEmpty || h.w.chat!.state.busy);
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await t.pumpAndSettle();
    expect(h.bodies.length, 1);
    expect((await t.runAsync(h.userMessages))!, isEmpty);
    expect(h.w.chat!.state.choices, isNotEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('D4 自动等待时正式UI阅读及工具入口禁用，拒绝不暂停自动', (t) async {
    await mount(t, h.w);
    h.w.chat!.toggleAutoMode();
    await t.pump();
    await t.tap(find.byTooltip('对话工具'));
    await t.pumpAndSettle();
    for (final key in [
      'chat-continue-tool',
      'chat-story-lines',
      'chat-worldbooks',
      'chat-reading-settings',
      'chat-model-configuration',
      'chat-author-notes',
    ]) {
      final f = find.byKey(Key(key));
      if (f.evaluate().isEmpty) {
        await t.scrollUntilVisible(f, 100,
            scrollable: find.byType(Scrollable).last);
      }
      expect(t.widget<DenovaGroupedRow>(f).enabled, isFalse, reason: key);
    }
    expect(h.w.chat!.state.autoMode, isTrue);
    expect(h.bodies, isEmpty);
    h.w.chat!.stop();
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('D5 320dp150%中文长草稿选区在阅读配置往返及Workspace替换后保留全局值', (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final other =
        (await t.runAsync(() => h.openIntegrated(session: h.otherSession)))!;
    final text = List.filled(12, 'M26D 中文长草稿\n').join();
    h.w.updateDraft(text);
    await mount(t, h.w, large: true);
    final input = find.byType(TextField);
    await t.tap(input);
    await t.pump();
    t.testTextInput.updateEditingValue(TextEditingValue(
        text: text,
        selection: const TextSelection(baseOffset: 6, extentOffset: 10),
        composing: const TextRange(start: 6, end: 10)));
    await t.pump();
    final selection = t.widget<TextField>(input).controller!.selection;
    await t.tap(find.byTooltip('对话工具'));
    await t.pumpAndSettle();
    final readItem = find.byKey(const Key('chat-reading-settings'));
    await t.scrollUntilVisible(
        readItem,
        150,
        scrollable: find
            .descendant(
                of: find.byType(BottomSheet), matching: find.byType(Scrollable))
            .first);
    await t.pumpAndSettle();
    await t.tap(readItem);
    await t.pumpAndSettle();
    await t.tap(find.text('125%'));
    await t.pump();
    await t.tap(find.text('150%'));
    await t.pump();
    await t.tap(find.byKey(const Key('reading-plain')));
    await t.pump();
    final saveBtn = find.byKey(const Key('reading-save'));
    if (saveBtn.evaluate().isEmpty) {
      await t.scrollUntilVisible(saveBtn, 150,
          scrollable: find.byType(Scrollable).last);
    }
    await t.tap(saveBtn);
    await t.pumpAndSettle();
    expect(h.w.draft, text);
    expect(t.widget<TextField>(input).controller!.selection, selection);
    expect(preferenceRaw, contains('1.5'));
    await mount(t, other, large: true);
    ScaffoldMessenger.of(t.element(find.byType(ChatPage))).hideCurrentSnackBar();
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('对话工具'));
    await t.pumpAndSettle();
    final otherSheetScroll = find.descendant(
        of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;
    await t.scrollUntilVisible(readItem, 150, scrollable: otherSheetScroll);
    await t.pumpAndSettle();
    await t.tap(readItem);
    await t.pumpAndSettle();
    expect(
        t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '150%')).selected,
        isTrue);
    expect(
        t.widget<SwitchListTile>(find.byKey(const Key('reading-plain'))).value,
        isTrue);
    expect(h.bodies, isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('D-entry 默认MuseChatApp真实导航注入可达ABC入口，无fixture页面工厂或自动HTTP',
      (t) async {
    await t.runAsync(() => h.api.renameSession(h.sid, 'M26D formal group'));
    await t.pumpWidget(MuseChatApp(
        api: h.api,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        recoveryStore: h.recovery));
    await appeared(t, find.text('M26D formal group'));
    expect(find.textContaining('验收资料 ·'), findsNothing);
    await t.tap(find.text('M26D formal group'));
    await appeared(t, find.byType(ChatPage));
    final formal = t.widget<ChatPage>(find.byType(ChatPage)).workspace;
    expect(formal.gateway, isA<ApiChatGateway>());
    expect(formal.recoveryStore, same(h.recovery));
    await t.tap(find.byTooltip('对话工具'));
    await t.pumpAndSettle();
    for (final key in [
      'chat-story-lines',
      'chat-opening-review',
      'chat-worldbooks',
      'chat-model-configuration',
      'chat-author-notes'
    ]) {
      final target = find.byKey(Key(key));
      if (target.evaluate().isEmpty) {
        await t.scrollUntilVisible(target, 100,
            scrollable: find.byType(Scrollable).last);
      }
      expect(t.widget<DenovaGroupedRow>(target).enabled, isTrue);
    }
    expect(h.bodies, isEmpty);
    expect((await t.runAsync(h.userMessages))!, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
