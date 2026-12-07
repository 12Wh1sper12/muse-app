import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/application/chat_m26dr1_fixture.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'support/chat_integration_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late IntegrationHarness h;
  late SnapshotAcceptanceData data;
  late ChatWorkspace w;
  setUp(() async {
    h = IntegrationHarness()..persistDrafts = false;
    await h.integrate();
    data = await createSnapshotAcceptanceFixture(h.api, Engine.instance.db);
    w = await h.openIntegrated(session: data.session);
  });
  tearDown(() async => h.close());
  testWidgets(
      'R1 actual snapshot parse rejection is visible and never announces switch success',
      (t) async {
    w.updateDraft('R1 visible protected draft');
    await t.pumpWidget(MaterialApp(home: ChatPage(workspace: w)));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('对话工具'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chat-story-lines')));
    await t.pumpAndSettle();
    final target = find.byKey(Key('story-line-${data.invalidLine}'));
    await t.ensureVisible(target);
    final tap = t.widget<DenovaGroupedRow>(target).onTap!;
    tap();
    for (var i = 0; i < 100 && w.error == null; i++) {
      await t.pump(const Duration(milliseconds: 20));
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    await t.pumpAndSettle();
    expect(find.text('切换未能保存，当前线未变化；输入与草稿已保留。'), findsOneWidget);
    expect(find.textContaining('已切换到'), findsNothing);
    expect(w.chat!.state.storyLineId, 'main');
    expect(w.draft, 'R1 visible protected draft');
    expect(h.bodies, isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
