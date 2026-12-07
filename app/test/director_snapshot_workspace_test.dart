import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_m26dr1_fixture.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/engine.dart';
import 'support/chat_choice_harness.dart';
import 'support/chat_integration_harness.dart';

class SnapshotReadFailure extends ChoiceGateway {
  bool unreadable = false;
  SnapshotReadFailure(super.real);
  @override
  Future<StoryLineState> loadStoryLines(String s) {
    if (unreadable) throw StateError('R1 history read unavailable');
    return super.loadStoryLines(s);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late IntegrationHarness h;
  late SnapshotAcceptanceData data;
  late ChatWorkspace w;
  setUp(() async {
    h = IntegrationHarness();
    await h.integrate();
    data = await createSnapshotAcceptanceFixture(h.api, Engine.instance.db);
    w = await h.openIntegrated(session: data.session);
  });
  tearDown(() async => h.close());
  Future<Map<String, dynamic>> runtime() async => decodeGameEngineColumn(
      (await (Engine.instance.db.select(Engine.instance.db.conversations)
                ..where((t) => t.id.equals(data.session)))
              .getSingle())
          .gameEngineConfig)['runtime']['director'];
  test(
      'R1 Workspace repeated A B restores exact runtime drafts and group anchor',
      () async {
    w.updateDraft('R1 A draft');
    final identity = w.groupAnchor;
    for (var i = 0; i < 2; i++) {
      expect(await w.switchStoryLine(data.lineB), ChatLineSwitchResult.done);
      expect(w.draft, i == 0 ? '' : 'R1 B draft');
      w.updateDraft('R1 B draft');
      expect(await runtime(), snapshotRuntimeB());
      expect(await w.switchStoryLine('main'), ChatLineSwitchResult.done);
      expect(w.draft, 'R1 A draft');
      expect(await runtime(), snapshotRuntimeA());
      expect(w.groupAnchor, identity);
    }
    for (final pair in [('main', 'R1 A draft'), (data.lineB, 'R1 B draft')]) {
      expect(
          (await h.files.load(FormalDraftScope(
                  sessionId: data.session, storyLineId: pair.$1)))
              .record!
              .text,
          pair.$2);
    }
    expect(h.bodies, isEmpty);
  });
  test('R1 rejected snapshot reports notApplied and never adopts target draft',
      () async {
    w.updateDraft('R1 A protected');
    final anchor = w.groupAnchor;
    expect(await w.switchStoryLine(data.invalidLine),
        ChatLineSwitchResult.notApplied);
    expect(w.error, contains('当前线未变化'));
    expect(w.chat!.state.storyLineId, 'main');
    expect(w.groupAnchor, anchor);
    expect(w.draft, 'R1 A protected');
    expect(await runtime(), snapshotRuntimeA());
    expect(h.bodies, isEmpty);
  });
  test(
      'R1 automatic waiting rejects switch without stopping, explicit Stop permits it',
      () async {
    w.chat!.toggleAutoMode();
    expect(
        await w.switchStoryLine(data.lineB), ChatLineSwitchResult.notAllowed);
    expect(w.chat!.state.autoMode, isTrue);
    expect(await runtime(), snapshotRuntimeA());
    w.chat!.stop();
    expect(await w.switchStoryLine(data.lineB), ChatLineSwitchResult.done);
    expect(await runtime(), snapshotRuntimeB());
    expect(h.bodies, isEmpty);
  });
  test(
      'R1 author notes after restored snapshot patch only notes and survive another switch',
      () async {
    await w.switchStoryLine(data.lineB);
    await w.switchStoryLine('main');
    final notes = (await w.openAuthorNotes())!;
    await notes.load();
    notes.edit('R1 explicit new notes');
    await notes.save();
    await notes.close();
    final expected = snapshotRuntimeA()
      ..['author_notes'] = 'R1 explicit new notes';
    expect(await runtime(), expected);
    await w.switchStoryLine(data.lineB);
    await w.switchStoryLine('main');
    expect(await runtime(), expected);
    expect(h.bodies, isEmpty);
  });
  test(
      'R1 uncertain refresh after committed switch blocks generation and recheck never replays switch',
      () async {
    w.dispose();
    await w.store!.flush();
    final gateway = SnapshotReadFailure(ApiChatGateway(h.api));
    var writes = 0;
    w = await ChatWorkspace.open(h.api, data.session, data.members,
        gateway: gateway,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        draftStore: w.store,
        recoveryStore: h.recovery, switchLineCommand: (sid, target) async {
      writes++;
      await h.api.switchStoryLineInSession(sid, target);
      gateway.unreadable = true;
    });
    h.workspaces.add(w);
    w.updateDraft('R1 A keep while unknown');
    expect(await w.switchStoryLine(data.lineB),
        ChatLineSwitchResult.refreshUncertain);
    expect((await h.api.getStoryLineState(data.session)).currentId, data.lineB);
    expect(w.recoveryBlocked, isTrue);
    expect(w.canSend, isFalse);
    await w.send();
    await w.chat!.continueConversation();
    expect(h.bodies, isEmpty);
    gateway.unreadable = false;
    await w.retry();
    expect(w.recoveryBlocked, isFalse);
    expect(w.chat!.state.storyLineId, data.lineB);
    expect(await runtime(), snapshotRuntimeB());
    expect(writes, 1);
    expect(h.bodies, isEmpty);
  });
}
