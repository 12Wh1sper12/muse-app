import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/chat/chat_reading_view.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'support/chat_choice_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ChoiceHarness h;
  late ChatReadingPreferences prefs;
  var raw = '', fail = false;
  Completer<void>? hold;
  var writes = 0;
  setUp(() async {
    raw = '';
    fail = false;
    hold = null;
    writes = 0;
    h = ChoiceHarness();
    await h.init();
    h.emitChoices = false;
    await h.seedChoices();
    prefs = ChatReadingPreferences(
        key: 'm26c_widget_reading',
        read: () async => raw,
        write: (v) async {
          writes++;
          if (hold != null) await hold!.future;
          if (fail) throw StateError('widget write');
          raw = v;
        });
  });
  tearDown(() async => h.close());
  Future<void> mount(WidgetTester t,
      {ChatWorkspace? w, ChatReadingPreferences? store}) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!),
        home:
            ChatPage(workspace: w ?? h.w, readingPreferences: store ?? prefs)));
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t) async {
    ScaffoldMessenger.of(t.element(find.byType(ChatPage))).hideCurrentSnackBar();
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('对话工具'));
    await t.pumpAndSettle();
    final sheetScroll = find.descendant(
        of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;
    final target = find.byKey(const Key('chat-reading-settings'));
    await t.scrollUntilVisible(target, 150, scrollable: sheetScroll);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester t, String key) async {
    final target = find.byKey(Key(key));
    if (target.evaluate().isEmpty) {
      await t.scrollUntilVisible(target, 200,
          scrollable: find.byType(Scrollable).last);
    }
    await t.ensureVisible(target);
    await t.pumpAndSettle();
  }

  Future<void> done(WidgetTester t, bool Function() test) async {
    for (var i = 0; i < 250 && !test(); i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 8)));
      await t.pump();
    }
    expect(test(), isTrue);
    await t.pumpAndSettle();
  }

  testWidgets('320dp150%快速选择只保存最终缓冲，恢复字号和纯文本，消息版本及草稿不变', (t) async {
    await mount(t);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final before = (await t.runAsync(
        () => Engine.instance.db.select(Engine.instance.db.messages).get()))!;
    h.w.updateDraft('原草稿');
    await t.pump();
    await t.tap(find.byType(TextField));
    await t.pump();
    await open(t);
    expect(t.testTextInput.isVisible, isFalse,
        reason: '阅读设置移开聊天焦点，不保存或恢复临时IME状态');
    await t.tap(find.text('125%'));
    await t.pump();
    await t.tap(find.text('150%'));
    await t.pump();
    await t.tap(find.byKey(const Key('reading-plain')));
    await t.pump();
    await reveal(t, 'reading-save');
    await t.tap(find.byKey(const Key('reading-save')));
    await done(
        t,
        () =>
            writes == 1 && prefs.pending == 0 && !h.w.chat!.state.interaction);
    expect(prefs.value.factor, 1.5);
    expect(prefs.value.plain, isTrue);
    expect(h.w.draft, '原草稿');
    expect(t.widget<ChatReadingView>(find.byType(ChatReadingView)).scale, 2.25);
    final after = (await t.runAsync(
        () => Engine.instance.db.select(Engine.instance.db.messages).get()))!;
    expect(after.map((m) => (m.id, m.content, m.groupId)),
        before.map((m) => (m.id, m.content, m.groupId)));
    final old = h.w;
    await t.pumpWidget(const SizedBox.shrink());
    await t.runAsync(h.open);
    old.dispose();
    final cold = ChatReadingPreferences(
        key: 'm26c_widget_reading', read: () async => raw, write: (_) async {});
    await mount(t, store: cold);
    expect(cold.value.factor, 1.5);
    expect(cold.value.plain, isTrue);
    expect(
        t.widget<ChatReadingView>(find.byType(ChatReadingView)).plain, isTrue);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('取消不写，写失败显示未核实并使用最后确认值；明确重试成功', (t) async {
    await mount(t);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await open(t);
    await t.tap(find.text('150%'));
    await t.pump();
    await reveal(t, 'reading-cancel');
    await t.tap(find.byKey(const Key('reading-cancel')));
    await t.pumpAndSettle();
    expect(writes, 0);
    expect(prefs.value.factor, 1);
    fail = true;
    await open(t);
    await t.tap(find.text('125%'));
    await t.pump();
    await reveal(t, 'reading-save');
    await t.tap(find.byKey(const Key('reading-save')));
    await done(t, () => prefs.pending == 0 && !h.w.chat!.state.interaction);
    expect(prefs.value.factor, 1);
    expect(find.textContaining('保存尚未核实'), findsWidgets);
    fail = false;
    await open(t);
    await t.tap(find.text('125%'));
    await t.pump();
    await reveal(t, 'reading-save');
    await t.tap(find.byKey(const Key('reading-save')));
    await done(t, () => prefs.pending == 0 && !h.w.chat!.state.interaction);
    expect(prefs.value.factor, 1.25);
    expect(writes, 2);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('自动等待入口禁用且不暂停自动，损坏偏好安全默认', (t) async {
    raw = 'bad-json';
    await mount(t);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    expect(prefs.value.factor, 1);
    expect(prefs.value.plain, isFalse);
    expect(writes, 0);
    h.w.chat!.toggleAutoMode();
    await t.pump();
    await t.tap(find.byTooltip('对话工具'));
    await t.pumpAndSettle();
    final row = find.byKey(const Key('chat-reading-settings'));
    await t.scrollUntilVisible(
        row,
        150,
        scrollable: find
            .descendant(
                of: find.byType(BottomSheet), matching: find.byType(Scrollable))
            .first);
    expect(t.widget<DenovaGroupedRow>(row).enabled, isFalse);
    Navigator.of(t.element(row)).pop();
    await t.pumpAndSettle();
    expect(h.w.chat!.state.autoMode, isTrue);
    h.w.chat!.stop();
    await t.pump();
    ScaffoldMessenger.of(t.element(find.byType(ChatPage))).hideCurrentSnackBar();
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('对话工具'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
        row,
        150,
        scrollable: find
            .descendant(
                of: find.byType(BottomSheet), matching: find.byType(Scrollable))
            .first);
    expect(t.widget<DenovaGroupedRow>(row).enabled, isTrue);
    Navigator.of(t.element(row)).pop();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('旧Workspace写后回调不向新页面反馈，全局确认偏好仍按用户意图生效', (t) async {
    await mount(t);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    hold = Completer<void>();
    await open(t);
    await t.tap(find.text('150%'));
    await t.pump();
    await reveal(t, 'reading-save');
    await t.tap(find.byKey(const Key('reading-save')));
    await t.pump();
    final old = h.w;
    final sid = (await t.runAsync(
            () => h.api.createSession(mode: 'single', memberIds: [h.card])))!
        .id;
    final fresh = (await t.runAsync(() => ChatWorkspace.open(
        h.api, sid, [h.card],
        versionHistory: MessageVersionHistory(Engine.instance.db))))!;
    await mount(t, w: fresh);
    hold!.complete();
    await done(t, () => prefs.pending == 0);
    expect(find.byKey(const Key('reading-result')), findsNothing);
    expect(find.textContaining('已保存并重新读取确认'), findsNothing);
    expect(prefs.value.factor, 1.5);
    expect((await t.runAsync(h.userMessages))!, ['产生真实选项']);
    old.dispose();
    h.w = fresh;
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
