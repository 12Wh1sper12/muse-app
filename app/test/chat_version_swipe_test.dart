// 滑动换版本接到真实 ChatController：正文只在控制器重读保存的历史后变化；
// 越界不会生成新版本，只给出控制器的说明；历史消息不可切换。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api/chat_contract.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/ui/chat/chat_version_swipe.dart';
import 'package:muse_app/ui/components/muse_components.dart';
import 'package:muse_app/ui/theme/muse_shell_tokens.dart';

class _Port extends ChatGateway {
  _Port({this.withHistory = false});
  final bool withHistory;
  int index = 1, switches = 0, generations = 0;
  @override
  Future<ChatMetadata> loadMetadata(String sid, List<String> members) async =>
      const ChatMetadata(name: 'test', memberIds: [
        'c'
      ], names: {}, avatars: {}, cards: {
        'c': {'name': 'c'}
      });
  @override
  Future<StoryLineState> loadStoryLines(String sid) async =>
      const StoryLineState(
          lines: [StoryLine(id: 'main', name: '主线', createdAt: '')]);
  @override
  Future<ChatHistory> loadHistory(String sid, String line) async =>
      ChatHistory([
        if (withHistory) ...[
          ChatMessage(
              role: 'assistant',
              content: 'OLD_1',
              messageId: 'old1',
              groupId: 'old',
              characterId: 'c'),
          ChatMessage(role: 'user', content: 'next', messageId: 'u1'),
        ],
        ChatMessage(
            role: 'assistant',
            content: 'VERSION_$index',
            messageId: 'm$index',
            groupId: 'g',
            characterId: 'c')
      ], {
        'g': (count: 2, index: index),
        if (withHistory) 'old': (count: 2, index: 1),
      });
  @override
  Future<void> switchVersion(
      String sid, String line, String group, int next) async {
    switches++;
    index = next;
  }

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) async {
    generations++;
    return const ChatTurnResult(outcome: ChatTurnOutcome.committed);
  }

  @override
  Future<void> edit(String sid, String line, String id, String content) async {}
  @override
  Future<void> delete(String sid, String line, String id) async {}
  @override
  Future<Trace?> trace(String sid, String line, String id) async => null;
}

void main() {
  late MuseSwipeController swipe;

  Future<ChatController> mount(WidgetTester tester, _Port port,
      {String Function(ChatController c)? pick}) async {
    final c = ChatController(gateway: port, sessionId: 's', memberIds: ['c']);
    addTearDown(c.dispose);
    await c.initialize();
    swipe = MuseSwipeController();
    addTearDown(swipe.dispose);
    late StateSetter redraw;
    c.addListener(() => redraw(() {}));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: StatefulBuilder(builder: (context, setState) {
      redraw = setState;
      final id = pick?.call(c);
      final message = id == null
          ? c.state.lastAiMessage!
          : c.state.messages.firstWhere((m) => m.messageId == id);
      final version = c.state.versionOf(message);
      return Column(children: [
        Expanded(
          child: ChatVersionSwipe(
            key: ValueKey(message.groupId),
            controller: c,
            message: message,
            swipe: swipe,
            child: ListView(children: [
              Text(message.content),
              const SizedBox(height: 1800),
            ]),
          ),
        ),
        MuseVersionCounter(
            controller: swipe, index: version.index, count: version.count),
      ]);
    }))));
    return c;
  }

  testWidgets('a swipe shows the body the controller re-read, never optimistic',
      (tester) async {
    final port = _Port();
    final c = await mount(tester, port);
    expect(find.text('2 / 2'), findsOneWidget);
    await tester.drag(find.byType(ChatVersionSwipe), const Offset(150, 0));
    await tester.pumpAndSettle();
    expect(find.text('VERSION_0'), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
    expect(port.switches, 1);

    unawaited(swipe.next());
    await tester.pumpAndSettle();
    expect(find.text('VERSION_1'), findsOneWidget);
    expect(port.switches, 2);
    expect(port.generations, 0);
    expect(c.state.canSend, isTrue);
  });

  testWidgets('vertical scrolling and short drags do not switch',
      (tester) async {
    final port = _Port();
    await mount(tester, port);
    final reader = find.byType(ChatVersionSwipe);
    await tester.drag(reader, const Offset(0, -220));
    await tester.pumpAndSettle();
    await tester.drag(reader, const Offset(35, 0));
    await tester.pumpAndSettle();
    expect(port.switches, 0);
    expect(find.text('VERSION_1', skipOffstage: false), findsOneWidget);
  });

  testWidgets('past either end: no switch, no generation, controller explains',
      (tester) async {
    final port = _Port();
    final c = await mount(tester, port);
    final reader = find.byType(ChatVersionSwipe);
    await tester.drag(reader, const Offset(-150, 0));
    await tester.pump();
    expect(swipe.warning, isTrue);
    await tester.pumpAndSettle();
    await tester.pump(MuseShellMotion.flash);
    expect(swipe.warning, isFalse);
    expect(port.switches, 0);
    expect(port.generations, 0);
    expect(c.state.feedback!.message, contains('明确点击重写'));

    await tester.drag(reader, const Offset(150, 0));
    await tester.pumpAndSettle();
    await tester.drag(reader, const Offset(150, 0));
    await tester.pumpAndSettle();
    expect(port.switches, 1);
    expect(c.state.feedback!.message, contains('第一个'));
    expect(swipe.rejections, 2);
  });

  testWidgets('an older reply is history: it cannot switch', (tester) async {
    final port = _Port(withHistory: true);
    final c = await mount(tester, port, pick: (_) => 'old1');
    await tester.drag(find.byType(ChatVersionSwipe), const Offset(150, 0));
    unawaited(swipe.previous());
    await tester.pumpAndSettle();
    expect(port.switches, 0);
    expect(swipe.rejections, 0);
    expect(find.text('OLD_1'), findsOneWidget);
    expect(c.state.canSend, isTrue);
  });
}
