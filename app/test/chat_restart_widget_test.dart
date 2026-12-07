import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_file_store.dart';
import 'package:muse_app/application/chat_recovery_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_verified_draft_store.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/chat/chat_recovery_identity.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_feedback_notice.dart';
import 'package:muse_app/ui/chat/muse_chat_app.dart';
import 'support/session_isolation_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late ApiClient api;
  late String card;
  late ChatRecoveryStore recovery;
  late ChatVerifiedDraftStore drafts;
  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secure, (_) async => null);
    dir = await Directory.systemTemp.createTemp('m23-widget-');
    await Engine.initForTesting(filePath: '${dir.path}/persistent.db');
    api = legacyChatApi(Engine.instance.db);
    card = (await api.createCard({'name': '角色', 'first_mes': '开场'}))['id']
        as String;
    recovery = ChatRecoveryStore('${dir.path}/recovery');
    drafts = ChatVerifiedDraftStore(ChatDraftFileStore('${dir.path}/drafts'),
        recovery, ChatRecoveryIdentity(Engine.instance.db));
  });
  tearDown(() async {
    await drafts.flush();
    await Engine.instance.db.close();
    Engine.reset();
    await dir.delete(recursive: true);
  });

  Future<void> waitForFinder(WidgetTester t, Finder target) async {
    for (var i = 0; i < 150; i++) {
      await t.pump(const Duration(milliseconds: 30));
      if (target.evaluate().isNotEmpty &&
          find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty) {
        await t.pumpAndSettle();
        return;
      }
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    await t.pumpAndSettle();
  }

  testWidgets('entry offers explicit resume and never navigates on mount',
      (t) async {
    await t.runAsync(() => api.startGameChat(
        operationId: 'entry',
        cardId: card,
        opening: GameChatOpening.firstMes('保存的开场'),
        initialUserMessage: '保存的首句'));
    await t.runAsync(() async {
      await t.pumpWidget(MuseChatApp(
          api: api,
          versionHistory: MessageVersionHistory(Engine.instance.db),
          draftStore: drafts,
          recoveryStore: recovery));
    });
    await waitForFinder(t, find.byKey(const Key('resume-last-session')));
    expect(find.byKey(const Key('resume-last-session')), findsOneWidget);
    expect(find.text('继续上次会话'), findsOneWidget);
    expect(find.byKey(const Key('chat-draft')), findsNothing);
    final count = await t.runAsync(
        () => Engine.instance.db.select(Engine.instance.db.messages).get());
    expect(count, hasLength(2));
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('resume-last-session')));
      await t.pump();
    });
    await waitForFinder(t, find.byKey(const Key('chat-draft')));
    expect(find.byKey(const Key('chat-draft')), findsOneWidget);
    await t.runAsync(() async {
      Navigator.of(t.element(find.byKey(const Key('chat-draft')))).pop();
      await t.pumpAndSettle();
      await drafts.flush();
    });
    await waitForFinder(t, find.byKey(const Key('resume-last-session')));
    expect(find.byKey(const Key('resume-last-session')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'narrow large-text recovery notice exposes retained input and explicit acknowledgement',
      (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final w = (await t.runAsync(() async {
      final receipt = await api.startGameChat(
          operationId: 'pending',
          cardId: card,
          opening: GameChatOpening.firstMes('开场'),
          initialUserMessage: '首句');
      await recovery.write('turn:${receipt.sessionId}', {
        'line': 'main',
        'kind': 'send',
        'content': '待核对的输入🙂',
        'identity': await ChatRecoveryIdentity(Engine.instance.db)
            .formal(receipt.sessionId, 'main'),
      });
      return ChatWorkspace.open(api, receipt.sessionId, [card],
          versionHistory: MessageVersionHistory(Engine.instance.db),
          draftStore: drafts,
          recoveryStore: recovery);
    }))!;
    await t.pumpWidget(MaterialApp(
        home: MediaQuery(
            data: const MediaQueryData(
                size: Size(320, 640), textScaler: TextScaler.linear(1.5)),
            child: Scaffold(
                body: SingleChildScrollView(
                    child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: ChatFeedbackNotice(workspace: w)))))));
    await t.pumpAndSettle();
    expect(w.canSend, isFalse);
    expect(find.byKey(const Key('recovery-input')), findsOneWidget);
    expect(find.text('待核对输入：待核对的输入🙂'), findsOneWidget);
    expect(find.byKey(const Key('acknowledge-recovery')), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.runAsync(w.acknowledgeRecovery);
    await t.pumpAndSettle();
    expect(w.canSend, isTrue);
    expect(find.byKey(const Key('acknowledge-recovery')), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    await t.runAsync(() async {
      w.dispose();
      await drafts.flush();
    });
  });
}
