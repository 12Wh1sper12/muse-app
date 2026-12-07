import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_m1_fixture.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/chat/narrative_parser.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/ui/chat/chat_frame_probe.dart';
import 'package:muse_app/ui/chat/chat_design.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/narrative/narrative_style.dart';
import 'package:muse_app/ui/narrative/narrative_text.dart';
import 'support/session_isolation_fixture.dart';

class _CancelledGateway extends ApiChatGateway {
  _CancelledGateway(super.api);
  @override
  Future<ChatTurnResult> generate(
          ChatTurnRequest request,
          ChatCancellation cancellation,
          void Function(ChatEvent) onEvent) async =>
      ChatTurnResult(
          outcome: ChatTurnOutcome.cancelled,
          failedSpeakerId: request.speakerOverride,
          partialMessageId: request.replyToMessageId,
          userSaved: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (_) async => null);
    await Engine.initForTesting();
  });
  tearDown(() {
    ChatFrameProbe.active = false;
    Engine.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
  });

  Future<ChatWorkspace> prepare(WidgetTester tester,
          {String? opening, bool many = false}) async =>
      (await tester.runAsync(() async {
        final api = legacyChatApi(Engine.instance.db);
        final id = (await api.createCard({
          'name': '陆知遥',
          'first_mes': opening ?? m1ShortOpening,
          'alternate_greetings': many ? [m1LongOpening, m1ThirdOpening] : [],
          'default_model_id': 'mock:m1'
        }))['id'] as String;
        return ChatWorkspace.prepare(api, id,
            versionHistory: MessageVersionHistory(Engine.instance.db));
      }))!;
  Future<void> mount(WidgetTester tester, ChatWorkspace w,
      {double scale = 1, double keyboard = 0}) async {
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
            data: MediaQueryData(
                size: const Size(320, 640),
                textScaler: TextScaler.linear(scale),
                viewInsets: EdgeInsets.only(bottom: keyboard)),
            child: ChatPage(workspace: w))));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'opening navigation is outside reader, keeps draft, and performs no persistence',
      (tester) async {
    final w = await prepare(tester, many: true);
    await mount(tester, w);
    await tester.enterText(
        find.byKey(const Key('chat-draft')), 'keep this draft');
    await tester.tap(find.byKey(const Key('opening-next')));
    await tester.pumpAndSettle();
    expect(w.preview!.index, 1);
    expect(w.draft, 'keep this draft');
    final reader = tester.getRect(find.byKey(const Key('chat-reading')));
    final nav = tester.getRect(find.byKey(const Key('opening-next')));
    final input = tester.getRect(find.byKey(const Key('chat-draft')));
    expect(reader.bottom, lessThanOrEqualTo(nav.top));
    expect(nav.bottom, lessThanOrEqualTo(input.top));
    final sessions =
        await tester.runAsync(() => legacyChatApi(Engine.instance.db).listGameSessions());
    expect(sessions, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'typing does not rebuild page or saved prose; long document builds only visible blocks',
      (tester) async {
    final text =
        List.generate(80, (i) => '*第$i段。* 普通正文。“第$i次对白。”').join('\n\n');
    final w = await prepare(tester, opening: text);
    await mount(tester, w);
    expect(find.byType(NarrativeText).evaluate().length, lessThan(25));
    ChatFrameProbe.counters.clear();
    ChatFrameProbe.active = true;
    await tester.enterText(find.byKey(const Key('chat-draft')), '输入更新');
    await tester.pump();
    expect(ChatFrameProbe.counters['page'] ?? 0, 0);
    expect(ChatFrameProbe.counters['reading'] ?? 0, 0);
    expect(ChatFrameProbe.counters['composer'], greaterThan(0));
    await tester.scrollUntilVisible(find.textContaining('第79段'), 500,
        scrollable: find
            .descendant(
                of: find.byKey(const Key('chat-reading')),
                matching: find.byType(Scrollable))
            .first);
    expect(find.textContaining('第79段'), findsOneWidget);
    expect(find.byType(NarrativeText).evaluate().length, lessThan(25));
    expect(w.preview!.selected.text, text);
  });

  testWidgets(
      'opening horizontal navigation preserves long-scroll position and never wraps',
      (tester) async {
    final w = await prepare(tester, many: true);
    await mount(tester, w);
    final reader = find.byKey(const Key('chat-reading'));
    await tester.drag(reader, const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(w.preview!.index, 1);
    await tester.drag(reader, const Offset(0, -380));
    await tester.pumpAndSettle();
    final position = tester.widget<CustomScrollView>(reader).controller!.offset;
    expect(position, greaterThan(100));
    await tester.drag(reader, const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(w.preview!.index, 2);
    await tester.drag(reader, const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(w.preview!.index, 2);
    await tester.drag(reader, const Offset(180, 0));
    await tester.pumpAndSettle();
    expect(w.preview!.index, 1);
    expect(tester.widget<CustomScrollView>(reader).controller!.offset,
        closeTo(position, 1));
  });

  testWidgets(
      '320dp, 150 percent system text and keyboard inset retain send and scroll area',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final w = await prepare(tester, many: true);
    await mount(tester, w, scale: 1.5, keyboard: 260);
    await tester.enterText(
        find.byKey(const Key('chat-draft')), '第一行\n第二行\n第三行');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat-send')), findsOneWidget);
    final input = tester.getRect(find.byKey(const Key('chat-send')));
    expect(input.bottom, lessThanOrEqualTo(640 - 260));
    expect(tester.getSize(find.byKey(const Key('chat-reading'))).height,
        greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'lazy block API produces the same semantic spans as full NarrativeText',
      (tester) async {
    const raw =
        '*动作* 普通正文。“对白。”\n\n> 引用 **强调**\n\n```dart\nfinal value = 1;\n```';
    final style = NarrativeStyle.immersiveDefault();
    Future<List<InlineSpan>> spans(Widget child) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
      return tester
          .widgetList<RichText>(find.descendant(
              of: find.byType(Scaffold), matching: find.byType(RichText)))
          .map((w) => w.text)
          .toList();
    }

    final full = await spans(NarrativeText(data: raw, style: style));
    final blocks = narrativeParser.parse(raw).blocks;
    final lazy = await spans(Column(children: [
      for (final block in blocks)
        NarrativeText.block(block: block, style: style)
    ]));
    expect(lazy, full);
  });

  testWidgets(
      'formal page presents controller boundary feedback without generating',
      (tester) async {
    final w = (await tester.runAsync(() async {
      Engine.reset();
      final api = await createChatM1Fixture();
      final session = (await api.listGameSessions()).single;
      return ChatWorkspace.open(api, session.id, session.memberIds,
          versionHistory: MessageVersionHistory(Engine.instance.db));
    }))!;
    await mount(tester, w);
    final controller = w.chat!;
    final before = controller.state.messages.map((m) => m.content).toList();
    await tester
        .runAsync(() => controller.swipeRight(controller.state.lastAiMessage!));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(controller.state.feedback!.message), findsOneWidget);
    expect(controller.state.messages.map((m) => m.content).toList(), before);
    expect(controller.state.busy, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long imported character name preserves the message menu target',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
                child: SizedBox(
                    width: 276,
                    child: ChatByline(
                        name: 'ACCEPT_DEVICE card edited 1792641872257 超长角色名',
                        caption: '故事中的同行者',
                        trailing: IconButton(
                            key: const Key('message-menu'),
                            onPressed: () {},
                            icon: const Icon(Icons.more_horiz))))))));
    expect(tester.getSize(find.byKey(const Key('message-menu'))).width,
        greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });

  testWidgets('single opening describes current opening and has no chooser',
      (tester) async {
    final w = await prepare(tester);
    await mount(tester, w);
    expect(find.text('01 / 01'), findsOneWidget);
    expect(find.textContaining('换个开始'), findsNothing);
    final nav = tester
        .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '01 / 01'));
    expect(nav.onPressed, isNull);
    await tester.enterText(find.byKey(const Key('chat-draft')), '单开场草稿');
    await tester.tap(find.byKey(const Key('opening-next')));
    await tester.pump();
    expect(w.draft, '单开场草稿');
    expect(w.preview!.index, 0);
  });

  testWidgets('stopped recovery scrolls above composer at 320dp with 150% IME',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final w = (await tester.runAsync(() async {
      Engine.reset();
      final api = await createChatM1Fixture();
      final session = (await api.listGameSessions()).single;
      final w = await ChatWorkspace.open(api, session.id, session.memberIds,
          gateway: _CancelledGateway(api),
          versionHistory: MessageVersionHistory(Engine.instance.db));
      await w.chat!.regenerate(w.chat!.state.lastAiMessage!);
      return w;
    }))!;
    expect(w.chat!.state.feedback!.action, '重新生成');
    var previouslyAtEnd = false;
    for (final keyboard in [260.0, 0.0, 260.0]) {
      await mount(tester, w, scale: 1.5, keyboard: keyboard);
      final reader = find.byKey(const Key('chat-reading'));
      if (previouslyAtEnd) {
        expect(
            tester
                .widget<CustomScrollView>(reader)
                .controller!
                .position
                .extentAfter,
            lessThanOrEqualTo(1));
      }
      await tester.scrollUntilVisible(
          find.byKey(const Key('chat-feedback-action')), 250,
          scrollable: find
              .descendant(of: reader, matching: find.byType(Scrollable))
              .first);
      await tester.pumpAndSettle();
      final controller = tester.widget<CustomScrollView>(reader).controller!;
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final message = find.byKey(const Key('chat-feedback-message'));
      final action = find.byKey(const Key('chat-feedback-action'));
      final textRect = tester.getRect(message),
          actionRect = tester.getRect(action);
      final bounds = tester.getRect(reader);
      expect(
          tester.widget<Text>(message).data, w.chat!.state.feedback!.message);
      expect(tester.widget<Text>(message).maxLines, isNull);
      expect(textRect.bottom, lessThanOrEqualTo(actionRect.top));
      expect(textRect.top, greaterThanOrEqualTo(bounds.top));
      expect(actionRect.bottom, lessThanOrEqualTo(bounds.bottom));
      expect(
          actionRect.bottom,
          lessThanOrEqualTo(
              tester.getRect(find.byKey(const Key('chat-draft'))).top));
      expect(tester.takeException(), isNull);
      previouslyAtEnd = true;
    }
  });
}
