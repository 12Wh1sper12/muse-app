import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api/chat_contract.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/ui/chat/message_version_bar.dart';

class _Port extends ChatGateway {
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
        ChatMessage(
            role: 'assistant',
            content: 'VERSION_$index',
            messageId: 'm$index',
            groupId: 'g',
            characterId: 'c')
      ], {
        'g': (count: 2, index: index)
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
  Future<ChatController> mount(WidgetTester tester, _Port port,
      {bool large = false}) async {
    final c = ChatController(gateway: port, sessionId: 's', memberIds: ['c']);
    addTearDown(c.dispose);
    await c.initialize();
    late StateSetter redraw;
    c.addListener(() => redraw(() {}));
    await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(large ? 1.5 : 1)),
      child: Scaffold(body: StatefulBuilder(builder: (context, setState) {
        redraw = setState;
        final message = c.state.lastAiMessage!;
        return Column(children: [
          Expanded(
              child: MessageVersionRegion(
                  controller: c,
                  message: message,
                  child: ListView(children: [
                    Text(message.content),
                    const SizedBox(height: 1800)
                  ]))),
          MessageVersionBar(controller: c, message: message),
        ]);
      })),
    )));
    return c;
  }

  testWidgets(
      'arrows update actual controller body and disabled boundary cannot generate',
      (tester) async {
    final port = _Port();
    final c = await mount(tester, port);
    expect(find.text('2/2'), findsOneWidget);
    expect(tester.widget<IconButton>(find.byType(IconButton).at(1)).onPressed,
        isNull);
    await tester.tap(find.byTooltip('上一个版本'));
    await tester.pumpAndSettle();
    expect(find.text('VERSION_0'), findsOneWidget);
    expect(find.text('1/2'), findsOneWidget);
    expect(tester.widget<IconButton>(find.byType(IconButton).first).onPressed,
        isNull);
    expect(port.switches, 1);
    expect(port.generations, 0);
    expect(c.state.canSend, isTrue);
  });

  testWidgets(
      'horizontal drag navigates; vertical scrolling and short drag do not',
      (tester) async {
    final port = _Port();
    final c = await mount(tester, port);
    final reader = find.byType(MessageVersionRegion);
    await tester.drag(reader, const Offset(0, -220));
    await tester.pumpAndSettle();
    expect(port.switches, 0);
    await tester.drag(reader, const Offset(35, 0));
    await tester.pumpAndSettle();
    expect(port.switches, 0);
    await tester.drag(reader, const Offset(150, 0));
    await tester.pumpAndSettle();
    expect(port.switches, 1);
    await tester.drag(reader, const Offset(150, 0));
    await tester.pumpAndSettle();
    expect(port.switches, 1);
    expect(c.state.feedback!.message, contains('第一个'));
    await tester.drag(reader, const Offset(-150, 0));
    await tester.pumpAndSettle();
    await tester.drag(reader, const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(port.generations, 0);
    expect(c.state.feedback!.message, contains('明确点击重写'));
  });

  testWidgets(
      '320dp and 150 percent text retains visible controls without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester, _Port(), large: true);
    expect(find.byIcon(Icons.chevron_left), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    expect(find.text('重写'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
