import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_m26dr1_fixture.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/ui/chat/chat_frame_probe.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'support/chat_integration_harness.dart';

class _Drafts extends MemoryChatDraftStore {
  int saves = 0;
  @override
  Future<ChatDraftSaveOutcome> save(ChatDraftRecord record) {
    saves++;
    return super.save(record);
  }
}

class _Gateway extends ApiChatGateway {
  int metadata = 0, lines = 0, history = 0, generates = 0;
  Completer<void>? hold;
  bool waiting = false;
  _Gateway(super.api);
  (int, int, int, int) get counts => (metadata, lines, history, generates);
  @override
  Future<ChatMetadata> loadMetadata(String sid, List<String> members) async {
    metadata++;
    final result = await super.loadMetadata(sid, members);
    if (hold != null) {
      waiting = true;
      await hold!.future;
    }
    return result;
  }

  @override
  Future<StoryLineState> loadStoryLines(String sid) {
    lines++;
    return super.loadStoryLines(sid);
  }

  @override
  Future<ChatHistory> loadHistory(String sid, String line) {
    history++;
    return super.loadHistory(sid, line);
  }

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) emit) async {
    generates++;
    throw StateError('R2 rendering must not request generation');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late IntegrationHarness h;
  late SnapshotAcceptanceData data;
  late ChatWorkspace w;
  late _Drafts drafts;
  late _Gateway gateway;
  final gates = <Completer<void>>[];
  setUp(() async {
    h = IntegrationHarness()..persistDrafts = false;
    await h.integrate();
    data = await createSnapshotAcceptanceFixture(h.api, Engine.instance.db);
    drafts = _Drafts();
    gateway = _Gateway(h.api);
    w = await ChatWorkspace.open(h.api, data.session, data.members,
        gateway: gateway,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        draftStore: drafts,
        recoveryStore: h.recovery);
    h.workspaces.add(w);
  });
  tearDown(() async {
    for (final gate in gates) {
      if (!gate.isCompleted) gate.complete();
    }
    gates.clear();
    ChatFrameProbe.active = false;
    await h.close();
  });

  Finder label(String text) => find.descendant(
      of: find.byKey(const Key('chat-story-line-trigger')),
      matching: find.text(text));
  Finder editor(String text) => find.byWidgetPredicate(
      (widget) => widget is EditableText && widget.controller.text == text);
  Future<void> mount(WidgetTester t, ChatWorkspace target,
      {bool narrow = false}) async {
    if (narrow) {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
    }
    await t.pumpWidget(MaterialApp(
        home: MediaQuery(
            data: MediaQueryData(
                size: narrow ? const Size(320, 640) : const Size(800, 600),
                textScaler: TextScaler.linear(narrow ? 1.5 : 1)),
            child: ChatPage(workspace: target))));
    await t.pumpAndSettle();
  }

  Future<void> change(WidgetTester t, ChatWorkspace target, String line) async {
    expect(await t.runAsync(() => target.switchStoryLine(line)),
        ChatLineSwitchResult.done);
    await t.pumpAndSettle();
  }

  Future<void> settle(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    expect(done(), isTrue);
  }

  Future<List<Map<String, dynamic>>> messages() async =>
      (await Engine.instance.db.select(Engine.instance.db.messages).get())
          .map((m) => m.toJson())
          .toList();
  Future<int> writes() async => (await Engine.instance.db
          .customSelect('select total_changes() as n')
          .getSingle())
      .read<int>('n');

  testWidgets(
      'R2 group unchanged members render A B A with isolated history and drafts',
      (t) async {
    final before = await t.runAsync(messages);
    final names = w.chat!.state.names;
    final members = w.chat!.memberIds;
    final avatars = w.chat!.state.avatars;
    w.updateDraft('R2 A draft');
    await mount(t, w);
    expect(label('主线'), findsOneWidget);
    await change(t, w, data.lineB);
    expect(label('M26DR1 B庭院'), findsOneWidget);
    expect(label('主线'), findsNothing);
    expect(editor(''), findsOneWidget);
    expect(find.textContaining('M26DR1 B原始用户消息', findRichText: true),
        findsOneWidget);
    expect(find.textContaining('M26DR1 A原始用户消息', findRichText: true),
        findsNothing);
    w.updateDraft('R2 B draft');
    await t.pumpAndSettle();
    await change(t, w, 'main');
    expect(label('主线'), findsOneWidget);
    expect(label('M26DR1 B庭院'), findsNothing);
    expect(editor('R2 A draft'), findsOneWidget);
    expect(w.chat!.state.names, names);
    expect(w.chat!.state.avatars, avatars);
    expect(w.chat!.memberIds, members);
    expect(await t.runAsync(messages), before);
    for (final pair in [('main', 'R2 A draft'), (data.lineB, 'R2 B draft')]) {
      final saved = await t.runAsync(() => drafts.load(
          FormalDraftScope(sessionId: data.session, storyLineId: pair.$1)));
      expect(saved!.record?.text, pair.$2);
    }
    expect(gateway.generates, 0);
    expect(h.bodies, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('R2 formal single member renders both line names', (t) async {
    final single = (await t.runAsync(() async {
      final sid = (await h.api
              .createSession(mode: 'single', memberIds: [data.members.first]))
          .id;
      final b = await h.api.createStoryLineInSession(sid, '单人支线');
      final next = await ChatWorkspace.open(h.api, sid, [data.members.first],
          gateway: gateway,
          versionHistory: MessageVersionHistory(Engine.instance.db));
      h.workspaces.add(next);
      return (next, b);
    }))!;
    await mount(t, single.$1);
    expect(label('主线'), findsOneWidget);
    await change(t, single.$1, single.$2);
    expect(label('单人支线'), findsOneWidget);
    await change(t, single.$1, 'main');
    expect(label('主线'), findsOneWidget);
    expect(gateway.generates, 0);
    expect(h.bodies, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'R2 same identity rename follows refresh locally without rendering IO',
      (t) async {
    await mount(t, w);
    ChatFrameProbe.active = true;
    ChatFrameProbe.counters.clear();
    await t.runAsync(() async {
      await h.api.renameStoryLineInSession(data.session, 'main', '改名后的主线');
      await w.chat!.refresh();
    });
    final calls = gateway.counts, saves = drafts.saves;
    final changes = await t.runAsync(writes);
    await t.pumpAndSettle();
    expect(label('改名后的主线'), findsOneWidget);
    expect(label('主线'), findsNothing);
    expect(w.chat!.state.storyLineId, 'main');
    expect(ChatFrameProbe.counters['page'] ?? 0, 0,
        reason: 'line notification must not force a full ChatPage rebuild');
    w.notifyListeners();
    await t.pumpAndSettle();
    expect(gateway.counts, calls);
    expect(drafts.saves, saves);
    expect(await t.runAsync(writes), changes);
    expect(h.bodies, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('R2 preview never renders formal line label or writes messages',
      (t) async {
    final preview = (await t.runAsync(() => ChatWorkspace.prepare(
        h.api, data.members.first,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        gateway: gateway)))!;
    h.workspaces.add(preview);
    final before = await t.runAsync(messages);
    await mount(t, preview);
    expect(find.text('M26DR1 守灯人'), findsWidgets);
    expect(label('主线'), findsNothing);
    expect(label('M26DR1 B庭院'), findsNothing);
    expect(find.textContaining('01 / 01'), findsWidgets);
    expect(await t.runAsync(messages), before);
    expect(gateway.generates, 0);
    expect(h.bodies, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'R2 Workspace replacement detaches late old refresh notifications',
      (t) async {
    final fresh = (await t.runAsync(() async {
      final sid = (await h.api
              .createSession(mode: 'single', memberIds: [data.members.last]))
          .id;
      await h.api.renameStoryLineInSession(sid, 'main', '新会话线');
      final next = await ChatWorkspace.open(h.api, sid, [data.members.last],
          versionHistory: MessageVersionHistory(Engine.instance.db));
      h.workspaces.add(next);
      await h.api.renameStoryLineInSession(data.session, 'main', '旧异步线');
      return next;
    }))!;
    await mount(t, w);
    gateway.hold = Completer<void>();
    gates.add(gateway.hold!);
    var completed = false;
    unawaited(w.chat!.refresh().then((_) => completed = true));
    await settle(t, () => gateway.waiting);
    await mount(t, fresh);
    expect(label('新会话线'), findsOneWidget);
    gateway.hold!.complete();
    await settle(t, () => completed);
    await t.pumpAndSettle();
    expect(w.chat!.state.storyLineName, '旧异步线');
    expect(label('新会话线'), findsOneWidget);
    expect(label('旧异步线'), findsNothing);
    expect(t.takeException(), isNull);
    expect(h.bodies, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('R2 disposed page ignores an old in-flight refresh', (t) async {
    await mount(t, w);
    gateway.hold = Completer<void>();
    gates.add(gateway.hold!);
    var completed = false;
    unawaited(w.chat!.refresh().then((_) => completed = true));
    await settle(t, () => gateway.waiting);
    await t.pumpWidget(const SizedBox.shrink());
    gateway.hold!.complete();
    await settle(t, () => completed);
    await t.pumpAndSettle();
    expect(label('主线'), findsNothing);
    expect(t.takeException(), isNull);
    expect(gateway.generates, 0);
    expect(h.bodies, isEmpty);
  });

  testWidgets(
      'R2 failed real snapshot switch retains the rendered original name',
      (t) async {
    w.updateDraft('R2 preserved');
    final before = await t.runAsync(messages);
    await mount(t, w);
    expect(await t.runAsync(() => w.switchStoryLine(data.invalidLine)),
        ChatLineSwitchResult.notApplied);
    await t.pumpAndSettle();
    expect(label('主线'), findsOneWidget);
    expect(label('M26DR1 无法核实'), findsNothing);
    expect(editor('R2 preserved'), findsOneWidget);
    expect(find.textContaining('故事线切换未能保存'), findsOneWidget);
    expect(find.textContaining('已切换到'), findsNothing);
    expect(await t.runAsync(messages), before);
    expect(gateway.generates, 0);
    expect(h.bodies, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'R2 320dp 150pct B label and story-line explanation remain readable',
      (t) async {
    await mount(t, w, narrow: true);
    await change(t, w, data.lineB);
    final name = label('M26DR1 B庭院');
    expect(name, findsOneWidget);
    final box = t.getRect(name);
    expect(box.left, greaterThanOrEqualTo(0));
    expect(box.right, lessThanOrEqualTo(320));
    expect(box.height, greaterThan(11));
    expect(name.hitTestable(), findsOneWidget);
    await t.tap(find.byKey(const Key('chat-story-line-trigger')));
    await t.pumpAndSettle();
    expect(
        t.widget<DenovaGroupedRow>(find.byKey(Key('story-line-${data.lineB}'))).selected,
        isTrue);
    expect(
        t.widget<DenovaGroupedRow>(find.byKey(Key('story-line-${data.lineB}'))).enabled,
        isFalse);
    expect(t.takeException(), isNull);
    expect(gateway.generates, 0);
    expect(h.bodies, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
