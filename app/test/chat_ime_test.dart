import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/ui/chat/chat_draft_editor.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'support/session_isolation_fixture.dart';

class _HeldGateway extends ApiChatGateway {
  _HeldGateway(super.api);
  final requests = <ChatTurnRequest>[];
  final results = <Completer<ChatTurnResult>>[];
  final entered = StreamController<int>.broadcast();
  Future<void> waitFor(int count) async {
    if (requests.length >= count) return;
    await entered.stream.firstWhere((n) => n >= count);
  }

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) {
    requests.add(request);
    final result = Completer<ChatTurnResult>();
    results.add(result);
    entered.add(requests.length);
    return result.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late ApiClient api;
  late String card;
  late _HeldGateway gateway;
  String? clipboardText;
  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (_) async => null);
    clipboardText = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboardText = (call.arguments as Map)['text'] as String?;
      } else if (call.method == 'Clipboard.getData') {
        return clipboardText == null ? null : {'text': clipboardText};
      } else if (call.method == 'Clipboard.hasStrings') {
        return {'value': clipboardText?.isNotEmpty ?? false};
      }
      return null;
    });
    await Engine.initForTesting();
    api = legacyChatApi(Engine.instance.db);
    card = (await api.createCard({
      'name': '陆知遥',
      'first_mes': '正文。“你好。”',
      'alternate_greetings': ['第二个开场'],
      'default_model_id': 'mock:ime'
    }))['id'] as String;
    gateway = _HeldGateway(api);
  });
  tearDown(() async {
    await gateway.entered.close();
    Engine.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<ChatWorkspace> prepare(WidgetTester tester,
          {bool existing = false,
          Completer<void>? creation,
          Completer<void>? creationEntered}) async =>
      (await tester.runAsync(() async {
        final history = MessageVersionHistory(Engine.instance.db);
        if (existing) {
          final receipt = await api.startGameChat(
              operationId: 'ime-existing',
              cardId: card,
              opening: GameChatOpening.firstMes('开场'),
              initialUserMessage: '已保存首句');
          return ChatWorkspace.open(api, receipt.sessionId, receipt.memberIds,
              versionHistory: history, gateway: gateway);
        }
        return ChatWorkspace.prepare(api, card,
            versionHistory: history,
            gateway: gateway,
            startCommand: creation == null
                ? null
                : (
                    {required operationId,
                    required cardId,
                    required opening,
                    required initialUserMessage}) async {
                    creationEntered!.complete();
                    await creation.future;
                    return api.startGameChat(
                        operationId: operationId,
                        cardId: cardId,
                        opening: opening,
                        initialUserMessage: initialUserMessage);
                  });
      }))!;

  Future<void> mount(WidgetTester tester, ChatWorkspace w,
      {double keyboard = 0, double scale = 1}) async {
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
            data: MediaQueryData(
                size: const Size(320, 640),
                textScaler: TextScaler.linear(scale),
                viewInsets: EdgeInsets.only(bottom: keyboard)),
            child: ChatPage(workspace: w))));
    await tester.pumpAndSettle();
    await tester.showKeyboard(find.byKey(const Key('chat-draft')));
  }

  TextEditingController editor(WidgetTester t) =>
      t.widget<TextField>(find.byKey(const Key('chat-draft'))).controller!;
  void edit(WidgetTester t, TextEditingValue value) =>
      t.testTextInput.updateEditingValue(value);

  testWidgets(
      'composing blocks send, equal text notifications preserve IME and caret',
      (t) async {
    final w = await prepare(t);
    await mount(t, w);
    const value = TextEditingValue(
        text: 'nihao',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 5));
    edit(t, value);
    await t.pump();
    expect(w.draft, 'nihao');
    expect(t.widget<IconButton>(find.byKey(const Key('chat-send'))).onPressed,
        isNull);
    w.selectOpening(1);
    await t.pumpAndSettle();
    expect(editor(t).value, value);
    expect(gateway.requests, isEmpty);
    expect(await t.runAsync(api.listGameSessions), isEmpty);
    // A same-text composition commit must update send without an onChanged.
    edit(t, value.copyWith(composing: TextRange.empty));
    await t.pump();
    expect(t.widget<IconButton>(find.byKey(const Key('chat-send'))).onPressed,
        isNotNull);
    expect(gateway.requests, isEmpty); // commit never implicitly sends.
  });

  testWidgets(
      'candidate commit sends Chinese once and gesture rechecks composing',
      (t) async {
    final w = await prepare(t);
    await mount(t, w);
    edit(
        t,
        const TextEditingValue(
            text: '旧文本', selection: TextSelection.collapsed(offset: 3)));
    await t.pump();
    final priorTap =
        t.widget<IconButton>(find.byKey(const Key('chat-send'))).onPressed!;
    edit(
        t,
        const TextEditingValue(
            text: 'nihao',
            selection: TextSelection.collapsed(offset: 5),
            composing: TextRange(start: 0, end: 5)));
    priorTap();
    await t.pump();
    expect(gateway.requests, isEmpty);
    edit(
        t,
        const TextEditingValue(
            text: '你好', selection: TextSelection.collapsed(offset: 2)));
    await t.pump();
    await t.tap(find.byKey(const Key('chat-send')));
    await t.runAsync(() => gateway.waitFor(1));
    expect(gateway.requests.single.content, '你好');
    expect(gateway.requests.single.userAlreadySaved, isTrue);
    gateway.results.single
        .complete(const ChatTurnResult(outcome: ChatTurnOutcome.committed));
    await t.runAsync(() async {
      while (w.chat!.state.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    });
    await t.pumpAndSettle();
    expect(w.draft, isEmpty);
  });

  testWidgets(
      'selection, replacement, emoji and multiline survive scale and keyboard changes',
      (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final w = await prepare(t);
    await mount(t, w, scale: 1.5);
    const value = TextEditingValue(
        text: '第一行\n你好🙂\n末行',
        selection: TextSelection(baseOffset: 4, extentOffset: 6));
    edit(t, value);
    for (final inset in [260.0, 0.0, 260.0]) {
      await mount(t, w, scale: 1.5, keyboard: inset);
      expect(editor(t).value, value);
      expect(t.getRect(find.byKey(const Key('chat-send'))).bottom,
          lessThanOrEqualTo(640 - inset));
      expect(t.takeException(), isNull);
    }
    const replaced = TextEditingValue(
        text: '第一行\n候选🙂\n末行', selection: TextSelection.collapsed(offset: 6));
    edit(t, replaced);
    await t.pump();
    expect(w.draft, replaced.text);
    expect(editor(t).value, replaced);
  });

  testWidgets(
      'native editing commands copy cut and paste raw multiline selection',
      (t) async {
    final w = await prepare(t);
    await mount(t, w);
    edit(
        t,
        const TextEditingValue(
            text: '前你好\n第二行后',
            selection: TextSelection(baseOffset: 1, extentOffset: 7)));
    await t.pump();
    final field = t.state<EditableTextState>(find.byType(EditableText));
    editor(t).selection = const TextSelection(baseOffset: 1, extentOffset: 7);
    field.copySelection(SelectionChangedCause.toolbar);
    await t.pump();
    expect((await t.runAsync(() => Clipboard.getData('text/plain')))!.text,
        '你好\n第二行');
    editor(t).selection = const TextSelection(baseOffset: 1, extentOffset: 7);
    field.cutSelection(SelectionChangedCause.toolbar);
    await t.pump();
    expect(w.draft, '前后');
    await t.runAsync(() => field.pasteText(SelectionChangedCause.toolbar));
    await t.pump();
    expect(w.draft, '前你好\n第二行后');
  });

  testWidgets(
      'first-save receipt cannot erase retyped identical text or composing',
      (t) async {
    final creation = Completer<void>(), entered = Completer<void>();
    final w = await prepare(t, creation: creation, creationEntered: entered);
    await mount(t, w);
    edit(
        t,
        const TextEditingValue(
            text: '你好', selection: TextSelection.collapsed(offset: 2)));
    late Future<void> pending;
    await t.runAsync(() async {
      pending = w.send();
      await entered.future;
    });
    edit(t, TextEditingValue.empty);
    const newer = TextEditingValue(
        text: '你好',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 2));
    edit(t, newer);
    await t.runAsync(() async {
      creation.complete();
      await gateway.waitFor(1);
    });
    await t.pump();
    expect(gateway.requests.single.content, '你好');
    expect(editor(t).value, newer);
    gateway.results.single
        .complete(const ChatTurnResult(outcome: ChatTurnOutcome.committed));
    await t.runAsync(() => pending);
    await t.pump();
    expect(editor(t).value, newer);
    expect(w.draft, '你好');
  });

  testWidgets('late failed normal send retains newer composing and selection',
      (t) async {
    final w = await prepare(t, existing: true);
    await mount(t, w);
    edit(
        t,
        const TextEditingValue(
            text: '发送旧句', selection: TextSelection.collapsed(offset: 4)));
    late Future<void> pending;
    await t.runAsync(() async {
      pending = w.send();
      await gateway.waitFor(1);
    });
    const newer = TextEditingValue(
        text: '新的nihao',
        selection: TextSelection.collapsed(offset: 7),
        composing: TextRange(start: 2, end: 7));
    edit(t, newer);
    gateway.results.single.complete(const ChatTurnResult(
        outcome: ChatTurnOutcome.failed, error: 'controlled failure'));
    await t.runAsync(() => pending);
    await t.pump();
    expect(editor(t).value, newer);
    expect(w.draft, newer.text);
  });

  testWidgets('retry does not clear a newer selection/composing-only edit',
      (t) async {
    final w = await prepare(t, existing: true);
    await mount(t, w);
    edit(
        t,
        const TextEditingValue(
            text: '原句', selection: TextSelection.collapsed(offset: 2)));
    late Future<void> pending;
    await t.runAsync(() async {
      pending = w.send();
      await gateway.waitFor(1);
    });
    gateway.results.first.complete(const ChatTurnResult(
        outcome: ChatTurnOutcome.failed, error: 'first failure'));
    await t.runAsync(() => pending);
    await t.pump();
    expect(w.draft, '原句');
    const newer = TextEditingValue(
        text: '原句',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 2));
    edit(t, newer);
    await t.runAsync(() async {
      pending = w.retry();
      await gateway.waitFor(2);
    });
    await t.pump();
    expect(editor(t).value, newer);
    gateway.results.last
        .complete(const ChatTurnResult(outcome: ChatTurnOutcome.committed));
    await t.runAsync(() => pending);
    await t.pump();
    expect(editor(t).value, newer);
  });

  testWidgets(
      'binding a different workspace clears old composing without cross-writing',
      (t) async {
    final first = await prepare(t), second = await prepare(t);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    first.updateDraft('甲');
    second.updateDraft('乙');
    final editor = ChatDraftEditor(first);
    addTearDown(editor.dispose);
    editor.value = const TextEditingValue(
        text: '甲',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1));
    editor.bind(second);
    expect(editor.text, '乙');
    expect(editor.isComposing, isFalse);
    expect(first.draft, '甲');
    expect(second.draft, '乙');
    first.updateDraft('旧会话迟到');
    expect(editor.text, '乙');
  });
}
