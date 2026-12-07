import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/narrative/narrative_text.dart';
import 'support/session_isolation_fixture.dart';

/// M2-6A Widget 回归：故事线入口/列表、本次开场只读回看、IME 组合期
/// 切换安全与 320dp+150% 布局。真实组件 + 文件 SQLite（种子与业务调用经
/// runAsync 真实事件循环；完整切换流程的数据库级断言见
/// chat_story_line_switch_test 的真实文件用例）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late ApiClient api;
  late MemoryChatDraftStore store;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (_) async => null);
    dir = await Directory.systemTemp.createTemp('muse-m26aw-');
  });

  tearDown(() async {
    await Engine.instance.db.close();
    Engine.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    await dir.delete(recursive: true);
  });

  /// 开场回看场景：startGameChat 固定开场（game_opening provenance）。
  Future<ChatWorkspace> seedOpeningWorkspace(WidgetTester tester) async =>
      (await tester.runAsync(() async {
        await Engine.initForTesting(filePath: '${dir.path}/w.db');
        api = legacyChatApi(Engine.instance.db);
        store = MemoryChatDraftStore();
        final card = (await api.createCard({
          'name': '守灯人',
          'description': 'M26AW_A_REV0',
          'first_mes': '「这是已固定的开场原文。」',
          'default_model_id': 'mock:none'
        }))['id'] as String;
        final receipt = await api.startGameChat(
            operationId: 'm26aw-open-1',
            cardId: card,
            opening: GameChatOpening.firstMes('「这是已固定的开场原文。」'));
        await api.createStoryLineInSession(receipt.sessionId, '支线');
        return ChatWorkspace.open(api, receipt.sessionId, [card],
            versionHistory: MessageVersionHistory(Engine.instance.db),
            draftStore: store);
      }))!;

  /// 切换场景：群聊两条故事线（无生成，无 HTTP）。
  Future<ChatWorkspace> seedGroupWorkspace(WidgetTester tester,
          {Future<void> Function(String, String)? switchLineCommand,
          bool emptyAfterSwitch = false}) async =>
      (await tester.runAsync(() async {
        await Engine.initForTesting(filePath: '${dir.path}/w.db');
        api = legacyChatApi(Engine.instance.db);
        store = MemoryChatDraftStore();
        Future<String> card(String name) async => (await api.createCard({
              'name': name,
              'description': 'M26AW_$name',
              'first_mes': '',
              'default_model_id': 'mock:none'
            }))['id'] as String;
        final a = await card('A');
        final b = await card('B');
        final sid =
            (await api.createSession(mode: 'group', memberIds: [a, b])).id;
        await api.createStoryLineInSession(sid, '支线');
        final gateway = _EmptyLineGateway(api);
        return ChatWorkspace.open(api, sid, [a, b],
            versionHistory: MessageVersionHistory(Engine.instance.db),
            gateway: gateway,
            switchLineCommand: emptyAfterSwitch
                ? (sid, line) async {
                    await api.switchStoryLineInSession(sid, line);
                    gateway.empty = true;
                  }
                : switchLineCommand,
            draftStore: store);
      }))!;

  testWidgets('故事线入口列出真实线；切换后顶栏反映新线（320dp＋150%）', (tester) async {
    final w = await seedGroupWorkspace(tester);
    addTearDown(w.dispose);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
            data: const MediaQueryData(
                size: Size(320, 640), textScaler: TextScaler.linear(1.5)),
            child: ChatPage(workspace: w))));
    await tester.pumpAndSettle();
    final lineB = w.chat!.state.storyLines.firstWhere((l) => l.name == '支线').id;
    expect(find.text('主线'), findsWidgets);

    await tester.tap(find.byKey(const Key('chat-story-line-trigger')));
    await tester.pumpAndSettle();
    expect(
        tester.widget<DenovaGroupedRow>(find.byKey(const Key('story-line-main'))).selected,
        isTrue,
        reason: '真实列表标记当前线');
    expect(find.text('支线'), findsOneWidget);
    expect(find.textContaining('切换前会保存当前线的草稿'), findsNothing);

    final result = await tester.runAsync(() => w.switchStoryLine(lineB));
    await tester.pumpAndSettle();
    expect(result, ChatLineSwitchResult.done);
    expect(w.chat!.state.storyLineName, '支线');
    expect(find.text('支线'), findsWidgets, reason: '顶栏反映新线名');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('本次开场只读回看：显示固定原文，不新增消息不触发生成', (tester) async {
    final w = await seedOpeningWorkspace(tester);
    addTearDown(w.dispose);
    final messagesBefore = w.chat!.state.messages.length;
    await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: ChatPage(workspace: w)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('对话工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('本次开场'));
    await tester.pumpAndSettle();
    expect(find.text('本次开场'), findsOneWidget);
    expect(find.byType(NarrativeText), findsAtLeastNWidgets(1),
        reason: '开场原文经既有 NarrativeText 组件呈现（阅读区与弹层均用）');
    final opening = w.savedOpening;
    expect(opening.found, isTrue);
    expect(opening.text, '「这是已固定的开场原文。」');
    await tester.tapAt(const Offset(20, 40)); // scrim 关闭
    await tester.pumpAndSettle();
    expect(w.chat!.state.messages.length, messagesBefore,
        reason: '只读回看不新增任何消息');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('无固定开场记录时显示真实空态', (tester) async {
    final w = await seedGroupWorkspace(tester); // createSession：无 game_opening
    addTearDown(w.dispose);
    await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: ChatPage(workspace: w)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('对话工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('本次开场'));
    await tester.pumpAndSettle();
    expect(find.text('无固定开场记录。'), findsOneWidget);
    expect(find.textContaining('已固定保存'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('IME 组合期切换：未上屏文本保存在旧线，输入框收养新线草稿', (tester) async {
    final w = await seedGroupWorkspace(tester);
    addTearDown(w.dispose);
    await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: ChatPage(workspace: w)));
    await tester.pumpAndSettle();
    final mainLine = w.chat!.state.storyLineId;
    final lineB = w.chat!.state.storyLines.firstWhere((l) => l.name == '支线').id;

    // 模拟中文输入法组合态：文本已在框内但仍属 composing 区。
    await tester.tap(find.byType(TextField));
    await tester.pump();
    tester.testTextInput.updateEditingValue(const TextEditingValue(
        text: '未上屏拼音zh',
        selection: TextSelection.collapsed(offset: 7),
        composing: TextRange(start: 3, end: 7)));
    await tester.pump();
    expect(w.draft, '未上屏拼音zh');

    final forward = await tester.runAsync(() => w.switchStoryLine(lineB));
    await tester.pumpAndSettle();
    expect(forward, ChatLineSwitchResult.done);
    expect(w.draft, '', reason: '新线无草稿：输入框不残留旧线组合文本');
    final saved = await tester.runAsync(() => store.load(
        FormalDraftScope(sessionId: w.chat!.sessionId, storyLineId: mainLine)));
    expect(saved!.record?.text, '未上屏拼音zh',
        reason: '组合文本按已确认文本保存在旧线作用域（组合状态不持久化）');

    final back = await tester.runAsync(() => w.switchStoryLine(mainLine));
    await tester.pumpAndSettle();
    expect(back, ChatLineSwitchResult.done);
    expect(w.draft, '未上屏拼音zh', reason: '切回旧线恢复文本，可继续编辑');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Future<void> showLines(WidgetTester tester) async {
    await tester.tap(find.byTooltip('对话工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-story-lines')));
    await tester.pumpAndSettle();
  }

  Future<void> settleDatabase(WidgetTester tester, bool Function() done) async {
    // File SQLite replies arrive on the real isolate; each reply can enqueue
    // the next query in the widget's fake async zone. Advance both loops.
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(done(), isTrue);
  }

  testWidgets('自动间隔工具入口禁用；停止后恢复；打开中的列表跟随同一守卫', (tester) async {
    final w = await seedGroupWorkspace(tester);
    await tester.pumpWidget(MaterialApp(home: ChatPage(workspace: w)));
    await tester.pumpAndSettle();
    w.chat!.toggleAutoMode();
    await tester.pump();
    await tester.tap(find.byTooltip('对话工具'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<DenovaGroupedRow>(find.byKey(const Key('chat-story-lines')))
            .enabled,
        isFalse);
    expect(w.chat!.state.autoMode, isTrue);
    w.chat!.stop();
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<DenovaGroupedRow>(find.byKey(const Key('chat-story-lines')))
            .enabled,
        isTrue);
    await tester.tap(find.byKey(const Key('chat-story-lines')));
    await tester.pumpAndSettle();
    final target = w.chat!.state.storyLines.last.id;
    w.chat!.toggleAutoMode();
    await tester.pump();
    expect(
        tester
            .widget<DenovaGroupedRow>(find.byKey(Key('story-line-$target')))
            .enabled,
        isFalse);
    expect(w.chat!.state.autoMode, isTrue);
    w.chat!.stop();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('弹层打开后目标线被移除：更新列表且旧确认不抛错、不宣称成功', (tester) async {
    final w = await seedGroupWorkspace(tester);
    await tester.pumpWidget(MaterialApp(home: ChatPage(workspace: w)));
    await tester.pumpAndSettle();
    await showLines(tester);
    final target = w.chat!.state.storyLines.last.id;
    final tile = tester
        .widget<DenovaGroupedRow>(find.byKey(Key('story-line-$target')));
    await tester.runAsync(() async {
      await api.deleteStoryLineInSession(w.chat!.sessionId, target);
      await w.chat!.refresh();
    });
    await tester.pumpAndSettle();
    expect(find.byKey(Key('story-line-$target')), findsNothing);
    tile.onTap!(); // simulate a tap already queued before the refresh
    await tester.pumpAndSettle();
    expect(find.text('当前状态不可切换故事线。'), findsOneWidget);
    expect(find.textContaining('已切换到'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('旧弹层确认前 Workspace 被替换：拒绝旧意图且不修改新 Workspace', (tester) async {
    final old = await seedGroupWorkspace(tester);
    final fresh = (await tester.runAsync(() => ChatWorkspace.open(
        api, old.chat!.sessionId, old.chat!.memberIds,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        draftStore: store)))!;
    await tester.pumpWidget(MaterialApp(home: ChatPage(workspace: old)));
    await tester.pumpAndSettle();
    await showLines(tester);
    final target = old.chat!.state.storyLines.last.id;
    final tile = tester
        .widget<DenovaGroupedRow>(find.byKey(Key('story-line-$target')));
    await tester.pumpWidget(MaterialApp(home: ChatPage(workspace: fresh)));
    await tester.pump();
    tile.onTap!();
    await tester.pumpAndSettle();
    expect(find.text('当前会话已变化，本次未切换故事线。'), findsOneWidget);
    expect(fresh.chat!.state.storyLineId, 'main');
    expect(
        (await tester
                .runAsync(() => api.getStoryLineState(old.chat!.sessionId)))!
            .currentId,
        'main');
    expect(tester.takeException(), isNull);
    old.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('await 返回时故事线列表为空：显示核实失败和安全重试入口', (tester) async {
    final w = await seedGroupWorkspace(tester, emptyAfterSwitch: true);
    await tester.pumpWidget(MaterialApp(home: ChatPage(workspace: w)));
    await tester.pumpAndSettle();
    await showLines(tester);
    final target = w.chat!.state.storyLines.last.id;
    // Real SQLite needs the real event loop while the UI callback awaits.
    await tester.tap(find.byKey(Key('story-line-$target')));
    await tester.pumpAndSettle();
    await settleDatabase(tester, () => w.recoveryBlocked);
    await tester.pumpAndSettle();
    expect(w.chat!.state.storyLines, isEmpty);
    expect(w.recoveryBlocked, isTrue);
    expect(find.byKey(const Key('recheck-story-line')), findsOneWidget);
    expect(find.textContaining('切换可能已保存'), findsOneWidget);
    expect(find.textContaining('已切换到'), findsNothing);
    expect(tester.takeException(), isNull);
    (w.gateway as _EmptyLineGateway).empty = false;
    await tester.runAsync(() async {
      await w.retry();
    });
    await tester.pumpAndSettle();
    expect(w.canSend, isTrue);
    expect(find.byKey(const Key('recheck-story-line')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('切换 await 期间 Workspace 替换：旧结果不在新会话显示成功', (tester) async {
    final gate = Completer<void>();
    final old =
        await seedGroupWorkspace(tester, switchLineCommand: (sid, line) async {
      await gate.future;
      await api.switchStoryLineInSession(sid, line);
    });
    final fresh = (await tester.runAsync(() => ChatWorkspace.open(
        api, old.chat!.sessionId, old.chat!.memberIds,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        draftStore: store)))!;
    await tester.pumpWidget(MaterialApp(home: ChatPage(workspace: old)));
    await tester.pumpAndSettle();
    await showLines(tester);
    final target = old.chat!.state.storyLines.last.id;
    await tester.tap(find.byKey(Key('story-line-$target')));
    await tester.pumpAndSettle();
    expect(old.lineSwitching, isTrue);
    await tester.pumpWidget(MaterialApp(home: ChatPage(workspace: fresh)));
    await tester.pump();
    gate.complete();
    await settleDatabase(tester, () => !old.lineSwitching);
    await tester.pumpAndSettle();
    expect(old.lineSwitching, isFalse);
    expect(fresh.chat!.state.storyLineId, 'main');
    expect(find.textContaining('已切换到'), findsNothing);
    expect(tester.takeException(), isNull);
    old.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _EmptyLineGateway extends ApiChatGateway {
  bool empty = false;
  _EmptyLineGateway(super.api);
  @override
  Future<StoryLineState> loadStoryLines(String sid) async {
    final actual = await super.loadStoryLines(sid);
    return empty
        ? StoryLineState(currentId: actual.currentId, lines: [])
        : actual;
  }
}
