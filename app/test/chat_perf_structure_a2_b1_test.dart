import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'support/chat_m27_fixture.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/ui/chat/chat_draft_editor.dart';
import 'package:muse_app/ui/chat/chat_frame_probe.dart';
import 'package:muse_app/ui/chat/chat_host.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/chat/chat_reading_view.dart';
import 'package:muse_app/ui/chat/chat_tail_follow.dart';
import 'package:muse_app/ui/narrative/narrative_style.dart';
import 'package:muse_app/ui/narrative/narrative_text.dart';

import 'support/session_isolation_fixture.dart';

class _HeldGateway extends M27HistoryGateway {
  _HeldGateway(super.api, this.db);

  final AppDatabase db;
  final started = Completer<void>();
  final _result = Completer<ChatTurnResult>();
  final _body = StringBuffer();
  late ChatTurnRequest _request;
  late String _actor;
  late void Function(ChatEvent) _emit;

  String get replyId => 'a2-reply-${_request.sessionId}';

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) {
    _request = request;
    _actor = request.cards.keys.single;
    _emit = onEvent;
    onEvent(SpeakerStart(_actor, '守灯人'));
    started.complete();
    return _result.future;
  }

  void append(String text) {
    _body.write(text);
    _emit(Token(_actor, text));
  }

  Future<void> finish() async {
    final text = _body.toString();
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: replyId,
          sessionId: _request.sessionId,
          storyLineId: Value(_request.storyLineId),
          role: 'assistant',
          characterId: Value(_actor),
          content: Value(text),
        ));
    _emit(SpeakerEnd(_actor, replyId, text));
    _result.complete(const ChatTurnResult(outcome: ChatTurnOutcome.committed));
  }
}

class _InsetHarness extends StatefulWidget {
  const _InsetHarness({super.key, required this.child});

  final Widget child;

  @override
  State<_InsetHarness> createState() => _InsetHarnessState();
}

class _InsetHarnessState extends State<_InsetHarness> {
  double _bottom = 0;

  void setBottom(double bottom) => setState(() => _bottom = bottom);

  @override
  Widget build(BuildContext context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          viewInsets: EdgeInsets.only(bottom: _bottom),
        ),
        child: widget.child,
      );
}

const _draftKey = Key('chat-draft');
const _composing = TextEditingValue(
  text: 'nihao',
  selection: TextSelection.collapsed(offset: 5),
  composing: TextRange(start: 0, end: 5),
);

Finder _prose(String id) => find.byKey(ValueKey('chat-prose-$id'));

Finder _disabledSelectionAround(Finder row) => find.ancestor(
      of: row,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is SelectionContainer &&
            widget.registrar == null &&
            widget.delegate == null,
      ),
    );

Finder _narrative(String text) => find.byWidgetPredicate(
      (widget) =>
          widget is NarrativeText &&
          widget.block?.segments.map((segment) => segment.text).join() == text,
    );

double _bottomPadding(WidgetTester tester, Finder paragraph) =>
    tester
        .element(paragraph)
        .findAncestorWidgetOfExactType<Padding>()!
        .padding
        .resolve(TextDirection.ltr)
        .bottom;

void _expectNoBuilds(Iterable<String> scopes, [String detail = '']) {
  for (final scope in scopes) {
    expect(ChatFrameProbe.counters[scope] ?? 0, 0,
        reason: '$scope rebuilt${detail.isEmpty ? '' : ' ($detail)'}');
  }
}

void _size(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(400, 800);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _readingHost(
  ChatWorkspace workspace,
  ScrollController scroll,
  ThemeData theme, {
  Widget Function(ChatMessage)? userActions,
}) =>
    MaterialApp(
      theme: theme,
      home: Scaffold(
        body: ChatReadingView(
          workspace: workspace,
          scroll: scroll,
          scale: 1,
          plain: false,
          userActions: userActions,
          actions: (_) => const SizedBox.shrink(),
        ),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late AppDatabase db;
  late ApiClient api;
  late String actor;
  late _HeldGateway gateway;
  late ChatReadingPreferences reading;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (_) async => null);
    db = (await Engine.initForTesting()).db;
    api = legacyChatApi(db);
    actor = (await api.createCard({
      'name': '守灯人',
      'first_mes': '灯亮了。',
      'default_model_id': 'mock:a2',
    }))['id'] as String;
    gateway = _HeldGateway(api, db);
    reading = ChatReadingPreferences(
      key: 'chat_perf_structure_a2_b1',
      read: () async => '',
      write: (_) async {},
    );
    await reading.load();
  });

  tearDown(() {
    ChatFrameProbe.active = false;
    ChatFrameProbe.counters.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    Engine.reset();
  });

  Future<ChatWorkspace> open(WidgetTester tester, {int count = 2}) async =>
      (await tester.runAsync(() async {
        final session = await api.createSession(
          mode: 'single',
          memberIds: [actor],
          name: '性能测试对话',
        );
        await db.batch((batch) => batch.insertAll(db.messages, [
              for (var i = 0; i < count; i++)
                MessagesCompanion.insert(
                  id: 'a2-history-${session.id}-$i',
                  sessionId: session.id,
                  role: 'assistant',
                  characterId: Value(actor),
                  content: Value('第$i条历史消息。'),
                  createdAt: Value(
                    DateTime.utc(2026, 1, 1).add(Duration(seconds: i)),
                  ),
                ),
            ]));
        return ChatWorkspace.open(
          api,
          session.id,
          [actor],
          versionHistory: MessageVersionHistory(db),
          gateway: gateway,
          coordinator: false,
        );
      }))!;

  Future<ChatWorkspace> prepare(WidgetTester tester) async =>
      (await tester.runAsync(() => ChatWorkspace.prepare(
            api,
            actor,
            versionHistory: MessageVersionHistory(db),
            gateway: gateway,
          )))!;

  Future<void> mountPage(WidgetTester tester, ChatWorkspace workspace) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: ChatPage(workspace: workspace, readingPreferences: reading),
    ));
    await tester.pumpAndSettle();
  }

  late Future<void> turn;
  Future<void> startTurn(WidgetTester tester, ChatWorkspace workspace) async {
    await tester.runAsync(() async {
      workspace.updateDraft('继续讲故事。');
      expect(workspace.canSend, isTrue);
      turn = workspace.send();
      await gateway.started.future.timeout(const Duration(seconds: 5));
    });
    await tester.pump();
    expect(workspace.chat!.state.streamingIndex, isNotNull);
  }

  Future<void> append(WidgetTester tester, String text) async {
    gateway.append(text);
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> finishTurn(WidgetTester tester) async {
    await tester.runAsync(() async {
      await gateway.finish();
      await turn;
    });
    await tester.pumpAndSettle();
  }

  testWidgets('only active streaming prose is excluded from selection',
      (tester) async {
    final workspace = await open(tester);
    addTearDown(workspace.dispose);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final earlier = _prose(workspace.chat!.state.messages.first.messageId!);
    await tester.pumpWidget(_readingHost(workspace, scroll, ThemeData.dark()));

    await startTurn(tester, workspace);
    await append(tester, '正在生成。');
    final active = _prose('stream-${workspace.chat!.state.streamingIndex}');
    expect(active, findsOneWidget);
    expect(_disabledSelectionAround(active), findsOneWidget);
    expect(earlier, findsOneWidget);
    expect(_disabledSelectionAround(earlier), findsNothing);

    await finishTurn(tester);
    final completed = _prose(gateway.replyId);
    expect(active, findsNothing);
    expect(completed, findsOneWidget);
    expect(_disabledSelectionAround(completed), findsNothing);
    expect(_disabledSelectionAround(earlier), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('prose cache refreshes brightness and former last paragraph gap',
      (tester) async {
    final workspace = await open(tester);
    addTearDown(workspace.dispose);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final saved = _narrative('第0条历史消息。');

    await tester.pumpWidget(_readingHost(workspace, scroll, ThemeData.dark()));
    final original = tester.widget<NarrativeText>(saved);
    expect(original.style.bodyColor,
        NarrativeStyle.reading(Brightness.dark).bodyColor);

    await tester.pumpWidget(_readingHost(workspace, scroll, ThemeData.light()));
    await tester.pumpAndSettle();
    final style = NarrativeStyle.reading(Brightness.light);
    expect(tester.widget<NarrativeText>(saved).style.bodyColor, style.bodyColor);
    expect(tester.widget<NarrativeText>(saved).block, same(original.block));

    await startTurn(tester, workspace);
    await append(tester, '第一段');
    final first = _narrative('第一段');
    expect(first, findsOneWidget);
    expect(_bottomPadding(tester, first), 0);

    await append(tester, '\n\n第二段');
    final second = _narrative('第二段');
    expect(second, findsOneWidget);
    expect(_bottomPadding(tester, first), style.paragraphSpacing);
    expect(_bottomPadding(tester, second), 0);
    await finishTurn(tester);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('formal message widgets are constructed only near the viewport',
      (tester) async {
    _size(tester);
    final workspace = await open(tester, count: 112);
    addTearDown(workspace.dispose);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final builtIds = <String?>{};

    await tester.pumpWidget(_readingHost(
      workspace,
      scroll,
      ThemeData.dark(),
      userActions: (message) {
        builtIds.add(message.messageId);
        return const SizedBox.shrink();
      },
    ));
    await tester.pumpAndSettle();
    expect(workspace.chat!.state.messages, hasLength(112));
    expect(builtIds, isNotEmpty);
    expect(builtIds.length, lessThan(30));
    expect(
      builtIds,
      isNot(contains(workspace.chat!.state.messages.last.messageId)),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('keyboard inset frames relayout the tail without chat builds',
      (tester) async {
    _size(tester);
    final workspace = await open(tester);
    final navigator = GlobalKey<NavigatorState>();
    final insets = GlobalKey<_InsetHarnessState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: const Scaffold(body: Text('Previous route')),
    ));
    unawaited(navigator.currentState!.push<void>(
      MaterialPageRoute(
        builder: (_) => _InsetHarness(
          key: insets,
          child: ChatPage(workspace: workspace, readingPreferences: reading),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final page = find.byType(ChatPage);
    final tail =
        tester.state<ChatHostState>(find.byType(ChatHost)).tailFollow;
    final scope = find.descendant(
      of: page,
      matching: find.byWidgetPredicate((widget) => widget is PopScope<Object?>),
    ).first;
    final draft = find.byKey(_draftKey);
    await tester.showKeyboard(draft);
    await tester.pumpAndSettle();
    final focus =
        tester.widget<EditableText>(find.byType(EditableText)).focusNode;
    expect(focus.hasFocus, isTrue);
    final reader = find.byType(ChatReadingView);
    final initialHeight = tester.getSize(reader).height;

    ChatFrameProbe.active = true;
    ChatFrameProbe.counters.clear();
    var previous = 0.0;
    for (final bottom in [0.0, 60.0, 140.0, 220.0, 280.0, 120.0, 0.0]) {
      final epoch = tail.epoch;
      insets.currentState!.setBottom(bottom);
      await tester.pump();
      expect(tester.widget<PopScope<Object?>>(scope).canPop, bottom == 0);
      if (bottom != previous) expect(tail.epoch, greaterThan(epoch));
      expect(tester.getSize(reader).height, closeTo(initialHeight - bottom, 1));
      if (bottom == 140) {
        expect(await navigator.currentState!.maybePop(), isTrue);
        await tester.pump();
        expect(focus.hasFocus, isFalse);
        expect(page, findsOneWidget);
      }
      previous = bottom;
      _expectNoBuilds(['page', 'reading', 'composer'], 'bottom=$bottom');
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('long history stays lazy across ten token flushes and draft edits',
      (tester) async {
    _size(tester);
    final workspace = await open(tester, count: 112);
    await mountPage(tester, workspace);
    expect(workspace.chat!.state.messages, hasLength(112));
    final dynamic state = tester.state<ChatHostState>(find.byType(ChatHost));
    final tail = state.tailFollow as ChatTailFollow;
    final scroll = state.scroll as ScrollController;

    // Variable-height slivers can refine the estimated extent after a jump.
    for (var i = 0; i < 12 && !tail.aligned; i++) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    expect(tail.aligned, isTrue);
    await startTurn(tester, workspace);

    ChatFrameProbe.active = true;
    ChatFrameProbe.counters.clear();
    final expected = StringBuffer();
    for (var i = 0; i < 10; i++) {
      final token = '字$i';
      expected.write(token);
      await append(tester, token);
      expect(
        workspace.chat!.state.streamingMessage!.content,
        expected.toString(),
      );
      expect(find.byType(NarrativeText).evaluate().length, lessThan(30));
      _expectNoBuilds(['page']);
    }
    expect(ChatFrameProbe.counters['reading'], greaterThan(0));

    await finishTurn(tester);
    ChatFrameProbe.counters.clear();
    await tester.enterText(find.byKey(_draftKey), '继续输入草稿');
    await tester.pump();
    expect(workspace.draft, '继续输入草稿');
    _expectNoBuilds(['page', 'reading']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an unchanged IME commit applies only the latest external draft',
      (tester) async {
    final workspace = await prepare(tester);
    addTearDown(workspace.dispose);
    final editor = ChatDraftEditor(workspace);
    addTearDown(editor.dispose);
    editor.value = _composing;
    workspace.updateDraft('较早草稿');
    workspace.updateDraft('外部草稿');
    expect(editor.value, _composing);

    editor.value = _composing.copyWith(composing: TextRange.empty);
    expect(
      editor.value,
      const TextEditingValue(
        text: '外部草稿',
        selection: TextSelection.collapsed(offset: 4),
      ),
    );
    expect(workspace.draft, '外部草稿');
  });

  testWidgets('a newer IME text commit wins over the deferred external draft',
      (tester) async {
    final workspace = await prepare(tester);
    addTearDown(workspace.dispose);
    final editor = ChatDraftEditor(workspace);
    addTearDown(editor.dispose);
    editor.value = _composing;
    workspace.updateDraft('外部草稿');
    expect(editor.value, _composing);

    const committed = TextEditingValue(
      text: '你好',
      selection: TextSelection.collapsed(offset: 2),
    );
    editor.value = committed;
    expect(editor.value, committed);
    expect(workspace.draft, '你好');
  });

  testWidgets('binding a new workspace replaces composing and its pending draft',
      (tester) async {
    final first = await prepare(tester);
    addTearDown(first.dispose);
    final second = await prepare(tester);
    addTearDown(second.dispose);
    second.updateDraft('另一个会话');
    final editor = ChatDraftEditor(first);
    addTearDown(editor.dispose);
    editor.value = _composing;
    first.updateDraft('外部草稿');
    expect(editor.value, _composing);

    editor.bind(second);
    expect(editor.text, '另一个会话');
    expect(editor.isComposing, isFalse);
    first.updateDraft('旧会话迟到');
    expect(editor.text, '另一个会话');
    expect(second.draft, '另一个会话');
  });

  testWidgets('extracted chat entry points still open their sheets and menus',
      (tester) async {
    _size(tester);
    final workspace = await open(tester);
    await mountPage(tester, workspace);

    await tester.tap(find.byKey(const Key('chat-top-config')));
    await tester.pumpAndSettle();
    expect(find.text('作者后台'), findsOneWidget);
    expect(find.text('会话设置'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('chat-story-line-trigger')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('story-line-create')), findsOneWidget);
    expect(find.byKey(const Key('story-line-list-viewport')), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('对话工具'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat-worldbooks')), findsOneWidget);
    final settings = find.byKey(const Key('chat-reading-settings'));
    await tester.ensureVisible(settings);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reading-plain')), findsOneWidget);
    expect(find.byKey(const Key('reading-save')), findsOneWidget);
    await tester.tap(find.byKey(const Key('reading-cancel')));
    await tester.pumpAndSettle();

    final id = workspace.chat!.state.messages.first.messageId!;
    await tester.tap(find.byKey(Key('message-menu-$id')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('msg-copy-$id')), findsOneWidget);
    expect(find.byKey(Key('msg-edit-$id')), findsOneWidget);
    await tester.tap(find.byKey(Key('msg-delete-$id')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirm-delete-message')), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(_prose(id), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
