import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_m1_fixture.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
      '320dp 150 percent IME keeps automatic stop reachable and locks message actions',
      (tester) async {
    const storage =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (_) async => null);
    addTearDown(() {
      Engine.reset();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(storage, null);
    });
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final w = (await tester.runAsync(() async {
      final api = await createChatM1Fixture();
      final session = (await api.listGameSessions()).single;
      return ChatWorkspace.open(api, session.id, session.memberIds,
          versionHistory: MessageVersionHistory(Engine.instance.db));
    }))!;
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
            data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(1.5),
                viewInsets: EdgeInsets.only(bottom: 260)),
            child: ChatPage(workspace: w))));
    await tester.pumpAndSettle();
    w.chat!.toggleAutoMode();
    await tester.pump();
    final stop = find.byKey(const Key('chat-auto-stop'));
    expect(stop, findsOneWidget);
    expect(tester.getRect(stop).bottom, lessThanOrEqualTo(380));
    expect(w.chat!.state.canSend, isFalse);
    expect(
        w.chat!.state.canSwitchVersion(w.chat!.state.lastAiMessage!), isFalse);
    expect(w.chat!.canInspectMessages, isFalse);
    expect(tester.takeException(), isNull);
    await tester.tap(stop);
    await tester.pump();
    expect(w.chat!.state.autoMode, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
