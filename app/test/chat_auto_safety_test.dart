import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api/chat_contract.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/models.dart';

const _metadata = ChatMetadata(name: 'auto', memberIds: [
  'a',
  'b'
], names: {
  'a': 'A',
  'b': 'B'
}, avatars: {}, cards: {
  'a': {'name': 'A'},
  'b': {'name': 'B'}
}, memberRevisions: {
  'a': 'a0',
  'b': 'b0'
});

class _AutoGateway extends ChatGateway {
  ChatMetadata metadata = _metadata;
  String line = 'main';
  final requests = <ChatTurnRequest>[];
  final cancels = <ChatCancellation>[];
  final callbacks = <void Function(ChatEvent)>[];
  final results = <Completer<ChatTurnResult>>[];
  final rows = <ChatMessage>[];
  Completer<void>? metadataHold;
  int edits = 0, versions = 0;
  @override
  Future<ChatMetadata> loadMetadata(String sid, List<String> ids) async {
    await metadataHold?.future;
    return metadata;
  }

  @override
  Future<StoryLineState> loadStoryLines(String sid) async => StoryLineState(
      currentId: line, lines: [StoryLine(id: line, name: line, createdAt: '')]);
  @override
  Future<ChatHistory> loadHistory(String sid, String line) async =>
      ChatHistory(List.of(rows), {});
  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancel, void Function(ChatEvent) event) {
    requests.add(request);
    cancels.add(cancel);
    callbacks.add(event);
    final c = Completer<ChatTurnResult>();
    results.add(c);
    return c.future;
  }

  void finish([ChatTurnOutcome outcome = ChatTurnOutcome.committed]) {
    if (outcome == ChatTurnOutcome.committed) {
      rows.add(ChatMessage(
          role: 'assistant',
          content: 'row ${rows.length}',
          messageId: 'm${rows.length}',
          characterId: 'a'));
    }
    results.last.complete(ChatTurnResult(outcome: outcome));
  }

  @override
  Future<void> edit(String sid, String line, String mid, String text) async {
    edits++;
  }

  @override
  Future<void> switchVersion(
      String sid, String line, String gid, int index) async {
    versions++;
  }

  @override
  Future<void> delete(String sid, String line, String mid) async {}
  @override
  Future<Trace?> trace(String sid, String line, String mid) async => null;
}

Future<void> _until(bool Function() predicate) async {
  for (var i = 0; i < 100 && !predicate(); i++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(predicate(), isTrue);
}

void main() {
  test(
      'legacy automatic controller refuses manual sends before clearing any draft',
      () async {
    final g = _AutoGateway();
    final c = ChatController(
        gateway: g,
        sessionId: 'legacy',
        memberIds: ['a', 'b'],
        autoInterval: const Duration(hours: 1));
    addTearDown(c.dispose);
    await c.initialize();
    c.toggleAutoMode();
    c.updateDraft('keep confirmed input');
    await c.send();
    await c.sendSavedUser('keep confirmed input');
    expect(c.state.draft, 'keep confirmed input');
    expect(g.requests, isEmpty);
    c.stop();
    expect(c.state.draft, 'keep confirmed input');
  });

  Future<ChatController> controller(_AutoGateway gateway,
      {Future<void> Function(ChatTurnRequest)? before}) async {
    final c = ChatController(
        gateway: gateway,
        sessionId: 'sid',
        memberIds: ['a', 'b'],
        group: true,
        lockAutomaticInteractions: true,
        maxAutoTicks: 3,
        beforeTurn: before,
        autoInterval: const Duration(hours: 1));
    addTearDown(c.dispose);
    await c.initialize();
    return c;
  }

  test(
      'three finite ticks, one request each, no user save or automatic manual override',
      () async {
    final g = _AutoGateway(), c = await controller(g);
    c.updateDraft('keep newer input');
    c.toggleAutoMode();
    for (var i = 0; i < 3; i++) {
      final turn = c.autoTick();
      await _until(() => g.requests.length == i + 1);
      await c.autoTick();
      await c.send();
      await c.continueConversation();
      expect(g.requests, hasLength(i + 1));
      expect(g.requests.last.skipUserSave, isTrue);
      expect(g.requests.last.speakerOverride, isNull);
      expect(g.requests.last.memberRevisions, {'a': 'a0', 'b': 'b0'});
      g.finish();
      await turn;
    }
    expect(c.state.autoTicks, 3);
    expect(c.state.autoMode, isFalse);
    expect(c.state.notice, contains('上限'));
    expect(c.state.draft, 'keep newer input');
    await c.autoTick();
    expect(g.requests, hasLength(3));
  });

  test(
      'tick preparation cannot reenter and explicit stop before journal completes sends nothing',
      () async {
    final g = _AutoGateway(),
        entered = Completer<void>(),
        release = Completer<void>();
    final c = await controller(g, before: (_) async {
      entered.complete();
      await release.future;
    });
    c.toggleAutoMode();
    final turn = c.autoTick();
    await entered.future;
    await c.autoTick();
    c.stop();
    c.toggleAutoMode();
    release.complete();
    await turn;
    expect(c.state.autoMode, isFalse);
    expect(g.requests, isEmpty);
  });

  test(
      'manual stop cancels in-flight work and late completion never launches next tick',
      () async {
    final g = _AutoGateway(), c = await controller(g);
    c.toggleAutoMode();
    final turn = c.autoTick();
    await _until(() => g.requests.isNotEmpty);
    c.stop();
    expect(c.state.autoMode, isFalse);
    expect(g.cancels.single.isCancelled, isTrue);
    c.updateDraft('typed after stop');
    g.finish(ChatTurnOutcome.cancelled);
    await turn;
    await c.autoTick();
    expect(g.requests, hasLength(1));
    expect(c.state.draft, 'typed after stop');
  });

  test(
      'background/resume and disposal stop timers and ignore late token callbacks',
      () async {
    final g = _AutoGateway(), c = await controller(g);
    c.toggleAutoMode();
    final turn = c.autoTick();
    await _until(() => g.requests.isNotEmpty);
    c.suspend();
    expect(g.cancels.single.isCancelled, isTrue);
    g.finish(ChatTurnOutcome.cancelled);
    await turn;
    await c.resume();
    expect(c.state.autoMode, isFalse);
    c.toggleAutoMode();
    final late = c.autoTick();
    await _until(() => g.requests.length == 2);
    c.dispose();
    g.callbacks.last(Token('a', 'late'));
    g.finish();
    await late;
    expect(g.requests, hasLength(2));
    final reopened = await controller(g);
    expect(reopened.state.autoMode, isFalse);
  });

  for (final changed in ['member', 'revision', 'line']) {
    test('fresh $changed invalidation stops before a provider request',
        () async {
      final g = _AutoGateway(), c = await controller(g);
      c.toggleAutoMode();
      if (changed == 'line') {
        g.line = 'other';
      } else {
        g.metadata = ChatMetadata(
            name: 'changed',
            memberIds: changed == 'member' ? ['a'] : ['a', 'b'],
            names: _metadata.names,
            avatars: {},
            cards: _metadata.cards,
            memberRevisions:
                changed == 'revision' ? {'a': 'a1', 'b': 'b0'} : {'a': 'a0'});
      }
      await c.autoTick();
      expect(g.requests, isEmpty);
      expect(c.state.autoMode, isFalse);
      expect(c.state.notice, contains('变化'));
    });
  }

  test(
      'auto blocks inspection edit versions rewrite role change and manual continue between ticks',
      () async {
    final g = _AutoGateway();
    final row = ChatMessage(
        role: 'assistant',
        content: 'saved',
        messageId: 'old',
        characterId: 'a');
    g.rows.add(row);
    final c = await controller(g);
    c.selectSpeaker('a');
    c.toggleAutoMode();
    expect(c.beginMessageInspection(), isFalse);
    await c.edit(row, 'unsafe', 'main');
    await c.switchVersion(row, 1);
    await c.regenerate(row);
    await c.continueConversation();
    c.selectSpeaker('b');
    expect(c.state.selectedSpeaker, 'a');
    expect(g.edits, 0);
    expect(g.versions, 0);
    expect(g.requests, isEmpty);
    expect(c.state.autoMode, isTrue);
  });

  test(
      'unknown turn and restart confirmation cannot be bypassed by automatic start',
      () async {
    final g = _AutoGateway(), c = await controller(g);
    c.toggleAutoMode();
    final turn = c.autoTick();
    await _until(() => g.requests.isNotEmpty);
    g.finish(ChatTurnOutcome.unknown);
    await turn;
    expect(c.state.autoMode, isFalse);
    expect(c.state.awaitingConfirmation, isTrue);
    c.toggleAutoMode();
    await c.autoTick();
    expect(g.requests, hasLength(1));
    final next = await controller(_AutoGateway());
    next.requireRestartConfirmation();
    next.toggleAutoMode();
    expect(next.state.autoMode, isFalse);
  });
}
