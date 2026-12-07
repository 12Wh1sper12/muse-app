import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'support/chat_choice_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ChoiceHarness h;
  setUp(() async {
    h = ChoiceHarness();
    await h.init();
  });
  tearDown(() async => h.close());
  Future<void> mount(WidgetTester t, {ChatWorkspace? w}) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!),
        home: ChatPage(workspace: w ?? h.w)));
    await t.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester t, Finder f) async {
    if (f.evaluate().isEmpty) {
      await t.scrollUntilVisible(f, 200,
          scrollable: find
              .descendant(
                  of: find.byKey(const Key('chat-reading')),
                  matching: find.byType(Scrollable))
              .first);
    }
    await t.ensureVisible(f);
    await t.pumpAndSettle();
  }

  Future<void> wait(WidgetTester t, bool Function() predicate) async {
    await t.runAsync(() async {
      for (var i = 0; i < 500 && !predicate(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(predicate(), isTrue);
    await t.pumpAndSettle();
  }

  testWidgets('真实ChoicesEvent进入UI，320dp150%显式双击仅一次选择且保留草稿', (t) async {
    await mount(t);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    expect(find.byKey(const Key('chat-choices')), findsNothing);
    await t.runAsync(h.seedChoices);
    await t.pumpAndSettle();
    await reveal(t, find.byKey(const Key('chat-choice-0')));
    expect(find.text('发送选择 · 推开门'), findsOneWidget);
    h.w.updateDraft('新草稿保留');
    await t.pump();
    final action = t
        .widget<OutlinedButton>(find.byKey(const Key('chat-choice-0')))
        .onPressed!;
    await t.runAsync(() async {
      action();
      action();
    });
    await wait(
        t,
        () =>
            h.bodies.length == 2 &&
            !h.w.chat!.state.busy &&
            !h.w.chat!.state.interaction);
    expect(h.w.draft, '新草稿保留');
    expect((await t.runAsync(h.userMessages))!, ['产生真实选项', '【选择：推开门】']);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('无真实choices不留占位；真实选择HTTP失败在UI反馈且不重复消息', (t) async {
    h.emitChoices = false;
    await t.runAsync(h.seedChoices);
    await mount(t);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    expect(find.byKey(const Key('chat-choices')), findsNothing);
    h.emitChoices = true;
    await t.runAsync(h.seedChoices);
    await t.pumpAndSettle();
    await reveal(t, find.byKey(const Key('chat-choice-0')));
    h.failHttp = true;
    final choose=t.widget<OutlinedButton>(find.byKey(const Key('chat-choice-0'))).onPressed!;
    await t.runAsync(()async{choose();});
    await wait(
        t,
        () =>
            h.gateway.calls == 3 && h.bodies.length >= 3 &&
            !h.w.chat!.state.busy &&
            !h.w.chat!.state.interaction);
    expect(h.w.chat!.state.feedback!.error, isTrue);
    await reveal(t, find.textContaining('[错误]').first);
    expect(find.textContaining('[错误]'), findsWidgets);
    expect(h.w.chat!.state.choices, isEmpty);
    expect(
        (await t.runAsync(h.userMessages))!
            .where((s) => s == '【选择：推开门】'),
        isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('旧Workspace卸载后捕获的按钮回调不能发往任何会话', (t) async {
    await t.runAsync(h.seedChoices);
    await mount(t);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await reveal(t, find.byKey(const Key('chat-choice-0')));
    final stale = t
        .widget<OutlinedButton>(find.byKey(const Key('chat-choice-0')))
        .onPressed!;
    final old = h.w;
    final sid = (await t.runAsync(
            () => h.api.createSession(mode: 'single', memberIds: [h.card])))!
        .id;
    final fresh = (await t.runAsync(() => ChatWorkspace.open(
        h.api, sid, [h.card],
        versionHistory: MessageVersionHistory(Engine.instance.db))))!;
    await mount(t, w: fresh);
    stale();
    await t.pumpAndSettle();
    expect(h.bodies.length, 1);
    expect((await t.runAsync(h.userMessages))!, ['产生真实选项']);
    old.dispose();
    h.w = fresh;
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
