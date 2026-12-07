import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_m27_fixture.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/chat/narrative_parser.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_frame_probe.dart';
import 'package:muse_app/ui/chat/chat_reading_view.dart';
import 'package:muse_app/ui/narrative/narrative_text.dart';
import 'support/session_isolation_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ApiClient api;
  late Map<String, String> scenarios;
  final opened = <ChatWorkspace>[];
  setUp(() async {
    final engine = await Engine.initForTesting();
    api = legacyChatApi(engine.db);
    scenarios = await seedM27(api, engine.db);
  });
  tearDown(() {
    ChatFrameProbe.active = false;
    for (final w in opened) {
      w.dispose();
    }
    opened.clear();
    Engine.reset();
  });
  Future<ChatWorkspace> open(WidgetTester tester, String scenario) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final w = (await tester.runAsync(() async => ChatWorkspace.open(api,
        scenarios[scenario]!, await api.getSessionMembers(scenarios[scenario]!),
        versionHistory: MessageVersionHistory(Engine.instance.db),
        gateway: M27HistoryGateway(api))))!;
    opened.add(w);
    return w;
  }

  Widget view(ChatWorkspace w, ScrollController scroll,
          {double scale = 1, bool plain = false}) =>
      MaterialApp(
          home: Scaffold(
              body: MediaQuery(
                  data: const MediaQueryData(
                      size: Size(320, 640), textScaler: TextScaler.linear(1.5)),
                  child: ChatReadingView(
                      key: ObjectKey(w),
                      workspace: w,
                      scroll: scroll,
                      scale: scale,
                      plain: plain,
                      onMessageMenu: (_) {},
                      actions: (_) => const SizedBox.shrink()))));
  List<NarrativeBlock> visible(WidgetTester tester) => tester
      .widgetList<NarrativeText>(find.byType(NarrativeText))
      .map((t) => t.block)
      .whereType<NarrativeBlock>()
      .toList();
  String text(NarrativeBlock b) => b.segments.map((s) => s.text).join();

  testWidgets(
      '1200 projected messages retain all content while visible paragraphs remain lazy',
      (tester) async {
    final w = await open(tester, 'history1200');
    final scroll = ScrollController();
    expect(w.chat!.state.messages.length, 1212);
    final original = w.chat!.state.messages
        .map((m) => (m.messageId, m.content, m.characterId))
        .toList();
    await tester.pumpWidget(view(w, scroll));
    await tester.pumpAndSettle();
    expect(visible(tester).length, lessThan(30));
    await tester.drag(
        find.byKey(const Key('chat-reading')), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(visible(tester).length, lessThan(30));
    expect(
        w.chat!.state.messages
            .map((m) => (m.messageId, m.content, m.characterId))
            .toList(),
        original);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    scroll.dispose();
  });
  testWidgets(
      'font and plain switches keep the original 80 paragraph document and style semantics',
      (tester) async {
    final w = await open(tester, 'eighty');
    final scroll = ScrollController();
    for (final scale in [1.0, 1.25, 1.5, 1.0]) {
      await tester.pumpWidget(view(w, scroll, scale: scale));
      await tester.pumpAndSettle();
      final actual = visible(tester);
      expect(actual, isNotEmpty);
      final expected = [
        ...narrativeParser.parse(m27OriginalEighty).blocks,
        for (final message
            in w.chat!.state.messages.where((message) => message.isUser))
          ...narrativeParser.parse(message.content).blocks,
      ];
      for (final b in actual) {
        expect(expected.any((e) => text(e) == text(b)), isTrue);
      }
      for (final t
          in tester.widgetList<NarrativeText>(find.byType(NarrativeText))) {
        expect(t.style.showDialogueBar, isFalse);
        expect(t.textScaler.scale(16), 16 * scale);
      }
      await tester.pumpWidget(view(w, scroll, scale: scale, plain: true));
      await tester.pumpAndSettle();
      expect(find.byType(NarrativeText), findsNothing);
      expect(w.chat!.state.messages.last.content, m27OriginalEighty);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    scroll.dispose();
  });
  testWidgets(
      'long draft notifications do not rebuild saved reading paragraphs',
      (tester) async {
    final w = await open(tester, 'history300');
    final scroll = ScrollController();
    await tester.pumpWidget(view(w, scroll));
    await tester.pumpAndSettle();
    ChatFrameProbe.counters.clear();
    ChatFrameProbe.active = true;
    final draft = List.filled(300, '中文长草稿。').join();
    w.updateDraft(draft);
    await tester.pump();
    expect(ChatFrameProbe.counters['reading'] ?? 0, 0);
    expect(ChatFrameProbe.counters['paragraph'] ?? 0, 0);
    expect(w.draft, draft);
    await tester.pumpWidget(const SizedBox.shrink());
    scroll.dispose();
  });
  testWidgets(
      'version switching changes the target content without mixing bylines or other messages',
      (tester) async {
    final w = await open(tester, 'history1200');
    final scroll = ScrollController();
    await tester.pumpWidget(view(w, scroll));
    await tester.pumpAndSettle();
    final original =
        w.chat!.state.messages.where((m) => m.variant == null).last;
    final stable = w.chat!.state.messages
        .where((m) => m.groupId != original.groupId)
        .map((m) => (m.messageId, m.content, m.characterId))
        .toList();
    await tester.runAsync(() => w.chat!.swipeLeft(original));
    await tester.pumpAndSettle();
    final old = w.chat!.state.messages
        .where((m) => m.groupId == original.groupId)
        .single;
    expect(old.content, contains('M27 旧版本1199'));
    expect(old.characterId, original.characterId);
    expect(
        w.chat!.state.messages
            .where((m) => m.groupId != original.groupId)
            .map((m) => (m.messageId, m.content, m.characterId))
            .toList(),
        stable);
    // A variable-height sliver refines its estimated extent as rows are laid
    // out. Reach the actual tail rather than assuming the first estimate is it.
    for (var i = 0;
        i < 12 && !visible(tester).any((b) => text(b).contains('M27 旧版本1199'));
        i++) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    expect(visible(tester).any((b) => text(b).contains('M27 旧版本1199')), isTrue,
        reason:
            'Selected historical text must actually be rendered at the tail');
    await tester.runAsync(() => w.chat!.swipeRight(old));
    await tester.pumpAndSettle();
    expect(
        w.chat!.state.messages
            .where((m) => m.groupId == original.groupId)
            .single
            .content,
        original.content);
    await tester.pumpWidget(const SizedBox.shrink());
    scroll.dispose();
  });
  testWidgets('A B A story line rendering restores the corresponding document',
      (tester) async {
    final w = await open(tester, 'eighty');
    final scroll = ScrollController();
    await tester.pumpWidget(view(w, scroll));
    await tester.pumpAndSettle();
    w.updateDraft('M27 A保留');
    await tester.pump();
    final line = w.chat!.state.storyLines.last.id;
    await tester.runAsync(() => w.switchStoryLine(line));
    await tester.pumpAndSettle();
    expect(visible(tester).any((b) => text(b).contains('M27 B独立正文')), isTrue);
    expect(visible(tester).any((b) => text(b).contains('她拂去书页')), isFalse);
    await tester.runAsync(() => w.switchStoryLine('main'));
    await tester.pumpAndSettle();
    expect(w.chat!.state.messages.last.content, m27OriginalEighty);
    expect(visible(tester).any((b) => text(b).contains('她拂去书页')), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    scroll.dispose();
  });
}
