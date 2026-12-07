import 'dart:async';
import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/chat/chat_message_editor.dart';
import 'support/session_isolation_fixture.dart';

class _EditPort extends ApiChatGateway {
  _EditPort(super.api);
  bool fail = false;
  int writes = 0;
  @override
  Future<void> edit(String sid, String line, String mid, String content) async {
    writes++;
    if (fail) throw StateError('injected');
    await super.edit(sid, line, mid, content);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ApiClient api;
  late String card, id;
  late _EditPort port;
  String? clipboard;
  const raw = '**原文**\n第二行\n\n尾段';
  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
            (_) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String?;
      }
      if (call.method == 'Clipboard.getData') return {'text': clipboard};
      if (call.method == 'Clipboard.hasStrings') {
        return {'value': clipboard?.isNotEmpty ?? false};
      }
      return null;
    });
    dir = await Directory.systemTemp.createTemp('m24-editor-');
    await Engine.initForTesting(filePath: '${dir.path}/persistent.db');
    api = legacyChatApi(Engine.instance.db);
    card = (await api.createCard({'name': '角色'}))['id'] as String;
    id = (await api.startGameChat(
            operationId: 'editor',
            cardId: card,
            opening: GameChatOpening.firstMes('开场'),
            initialUserMessage: raw))
        .sessionId;
    port = _EditPort(api);
    clipboard = null;
  });
  tearDown(() async {
    await Engine.instance.db.close();
    Engine.reset();
    await dir.delete(recursive: true);
  });
  Future<ChatWorkspace> workspace(WidgetTester t) async =>
      (await t.runAsync(() => ChatWorkspace.open(api, id, [card],
          versionHistory: MessageVersionHistory(Engine.instance.db),
          gateway: port)))!;
  Future<void> mountDialog(WidgetTester t, ChatWorkspace w,
      {bool narrow = false}) async {
    if (narrow) {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      t.view.viewInsets = const FakeViewPadding(bottom: 260);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetViewInsets);
    }
    final edit = (await t.runAsync(() async {
      expect(w.chat!.beginMessageInspection(), isTrue);
      return w.chat!.prepareMessageEdit(w.chat!.state.messages.last, 'main');
    }))!;
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(
        navigatorKey: nav,
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(narrow ? 1.5 : 1)),
            child: child!),
        home: const Scaffold(body: Text('编辑宿主'))));
    unawaited(showDialog<bool>(
        context: nav.currentContext!,
        barrierDismissible: false,
        builder: (_) => ChatMessageEditor(controller: w.chat!, edit: edit)));
    await t.pumpAndSettle();
  }

  Future<void> tapAsync(
      WidgetTester t, Finder finder, bool Function() finished) async {
    await t.runAsync(() => t.tap(finder));
    final deadline = Stopwatch()..start();
    do {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 20));
    } while (!finished() && deadline.elapsed < const Duration(seconds: 5));
    await t.pumpAndSettle();
  }

  Future<String> actual() => api.getMessages(id).then((m) => m.last.content);

  for (final (button, action) in [
    ('编辑后公开', 'edited_and_published'),
    ('仍要公开', 'published_anyway'),
    ('丢弃', 'discarded'),
  ]) {
    testWidgets('quarantine reading flow $action', (t) async {
      const candidate = 'WIDGET_PRIVATE_FIXTURE_CANDIDATE';
      const edited = '编辑后的公开剧情';
      final db = Engine.instance.db;
      await t.runAsync(() async {
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: 'quarantine-original',
              sessionId: id,
              role: 'assistant',
              characterId: Value(card),
              content: const Value('原公开回复'),
              groupId: const Value('quarantine-original'),
            ));
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: 'quarantine-widget',
              sessionId: id,
              role: 'assistant',
              characterId: Value(card),
              content: const Value(candidate),
              groupId: const Value('quarantine-original'),
              version: const Value(1),
              isSelected: const Value(false),
              visibility: const Value('quarantined'),
              quarantineReason: const Value('{"own_private":1}'),
            ));
      });
      final w = await workspace(t);
      expect(w.chat!.state.messages.any((r) => r.quarantined), isTrue);
      await t.pumpWidget(
          MaterialApp(theme: ThemeData.dark(), home: ChatPage(workspace: w)));
      await t.pumpAndSettle();
      final notice = find.text('已隔离 · 仅你可见，未进入其他角色上下文');
      final rawReason = find.textContaining('own_private', findRichText: true);
      final reading = find.byKey(const Key('chat-reading'));
      await t.scrollUntilVisible(notice, 80,
          scrollable:
              find.descendant(of: reading, matching: find.byType(Scrollable)));
      await t.pumpAndSettle();
      expect(notice, findsOneWidget);
      expect(find.text('编辑后公开'), findsOneWidget);
      expect(find.text('仍要公开'), findsOneWidget);
      expect(find.text('丢弃'), findsOneWidget);
      expect(
          find.textContaining(candidate, findRichText: true), findsOneWidget);
      expect(rawReason, findsNothing);
      final editor = find.byKey(const Key('message-edit-dialog'));
      await t.ensureVisible(find.text(button));
      await tapAsync(
          t,
          find.text(button),
          () => action == 'edited_and_published'
              ? editor.evaluate().isNotEmpty
              : notice.evaluate().isEmpty);
      if (action == 'edited_and_published') {
        final input = find.byKey(const Key('message-edit-text'));
        expect(editor, findsOneWidget);
        expect(t.widget<TextField>(input).controller!.text, candidate);
        expect(rawReason, findsNothing);
        await t.enterText(input, edited);
        await t.pump();
        await tapAsync(t, find.byKey(const Key('message-edit-save')),
            () => editor.evaluate().isEmpty);
        expect(editor, findsNothing);
      }
      expect(notice, findsNothing);
      final visible = (await t.runAsync(() => api.getMessages(id)))!;
      final message =
          visible.where((r) => r.messageId == 'quarantine-widget').firstOrNull;
      expect(visible.any((r) => r.messageId == 'quarantine-original'),
          action == 'discarded');
      if (action == 'discarded') {
        expect(message, isNull);
      } else {
        expect(message!.visibility, 'public');
        expect(message.quarantineReason, isNull);
        expect(message.content,
            action == 'edited_and_published' ? edited : candidate);
      }
      final audit =
          await t.runAsync(() => db.select(db.quarantineAudits).getSingle());
      expect(audit!.action, action);
      expect(audit.reasonSummary, '{"own_private":1}');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('cancel keeps original and composer unchanged', (t) async {
    final w = await workspace(t);
    w.updateDraft('新草稿');
    await mountDialog(t, w);
    await t.enterText(find.byKey(const Key('message-edit-text')), '取消缓冲');
    await t.tap(find.byKey(const Key('message-edit-cancel')));
    await t.pumpAndSettle();
    expect(await t.runAsync(actual), raw);
    expect(port.writes, 0);
    expect(w.draft, '新草稿');
    await w.chat!.endMessageInspection();
    w.dispose();
  });
  testWidgets(
      '320dp 150% keyboard composition and failed save retain editing value',
      (t) async {
    final w = await workspace(t);
    w.updateDraft('较新草稿');
    await mountDialog(t, w, narrow: true);
    final field = find.byKey(const Key('message-edit-text'));
    await t.showKeyboard(field);
    t.testTextInput.updateEditingValue(const TextEditingValue(
        text: '你好ni',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 2, end: 4)));
    await t.pump();
    expect(
        t
            .widget<TextButton>(find.byKey(const Key('message-edit-save')))
            .onPressed,
        isNull);
    const value = TextEditingValue(
        text: '**你好**\n第二行🙂\n\n较长编辑\n第三段\n第四段\n尾段',
        selection: TextSelection(baseOffset: 2, extentOffset: 4));
    t.testTextInput.updateEditingValue(value);
    await t.pump();
    port.fail = true;
    await tapAsync(
        t,
        find.byKey(const Key('message-edit-save')),
        () =>
            find.byKey(const Key('message-edit-error')).evaluate().isNotEmpty);
    expect(t.widget<TextField>(field).controller!.value, value);
    expect(find.byKey(const Key('message-edit-error')), findsOneWidget);
    expect(
        t.getBottomRight(find.byKey(const Key('message-edit-error'))).dy,
        lessThanOrEqualTo(
            t.getTopLeft(find.byKey(const Key('message-edit-save'))).dy));
    expect(await t.runAsync(actual), raw);
    expect(t.takeException(), isNull);
    port.fail = false;
    await tapAsync(t, find.byKey(const Key('message-edit-save')),
        () => find.byKey(const Key('message-edit-dialog')).evaluate().isEmpty);
    expect(find.byKey(const Key('message-edit-dialog')), findsNothing);
    expect(await t.runAsync(actual), value.text);
    expect(w.draft, '较新草稿');
    await w.chat!.endMessageInspection();
    w.dispose();
  });
  testWidgets('changed original keeps buffer and disables stale save retry',
      (t) async {
    final w = await workspace(t);
    await mountDialog(t, w, narrow: true);
    final field = find.byKey(const Key('message-edit-text'));
    await t.enterText(field, '保留的编辑缓冲');
    await t.runAsync(() =>
        api.editMessage(id, w.chat!.state.messages.last.messageId!, '外部较新原文'));
    await tapAsync(t, find.byKey(const Key('message-edit-save')),
        () => find.textContaining('原文或会话已变化').evaluate().isNotEmpty);
    expect(t.widget<TextField>(field).controller!.text, '保留的编辑缓冲');
    expect(find.textContaining('原文或会话已变化'), findsOneWidget);
    expect(
        t
            .widget<TextButton>(find.byKey(const Key('message-edit-save')))
            .onPressed,
        isNull);
    expect(port.writes, 0);
    expect(await t.runAsync(actual), '外部较新原文');
    await t.tap(find.byKey(const Key('message-edit-cancel')));
    await t.pumpAndSettle();
    await w.chat!.endMessageInspection();
    w.dispose();
    expect(t.takeException(), isNull);
  });
  testWidgets('message menu copies raw text and native paste reads it back',
      (t) async {
    final w = await workspace(t);
    await t.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: ChatPage(workspace: w)));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('消息操作').last);
    await t.pumpAndSettle();
    expect(find.text('编辑消息'), findsOneWidget);
    await tapAsync(t, find.text('复制'), () => clipboard != null);
    expect(clipboard, raw);
    await t.showKeyboard(find.byKey(const Key('chat-draft')));
    final state = t.state<EditableTextState>(find.byType(EditableText));
    await t.runAsync(() => state.pasteText(SelectionChangedCause.toolbar));
    await t.pump();
    expect(w.draft, raw);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
