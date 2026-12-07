import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api/chat_contract.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/models.dart';

const _lines = StoryLineState(lines: [
  StoryLine(id: 'main', name: '主线', createdAt: ''),
  StoryLine(id: 'alt', name: '分线', createdAt: ''),
]);
const _metadata = ChatMetadata(name: '会话', memberIds: [
  'c1',
  'c2'
], names: {
  'c1': '甲',
  'c2': '乙'
}, avatars: {}, cards: {
  'c1': {'name': '甲'},
  'c2': {'name': '乙'}
});

class _Gateway extends ChatGateway {
  final requests = <ChatTurnRequest>[];
  final cancellations = <ChatCancellation>[];
  final callbacks = <void Function(ChatEvent)>[];
  final completions = <Completer<ChatTurnResult>>[];
  ChatHistory history = const ChatHistory([], {});
  StoryLineState lines = _lines;
  String? fail;
  int metadataReads = 0, lineReads = 0, historyReads = 0;
  int editCalls = 0, deleteCalls = 0, versionCalls = 0;
  ChatTurnResult reconciliation =
      const ChatTurnResult(outcome: ChatTurnOutcome.unknown);
  Future<ChatMetadata> Function()? metadataLoader;
  Future<ChatHistory> Function(String)? historyLoader;
  bool failAction = false;
  @override
  Future<ChatMetadata> loadMetadata(String sid, List<String> members) async {
    metadataReads++;
    if (fail == 'metadata') throw StateError('metadata failed');
    return metadataLoader == null
        ? ChatMetadata(
            name: _metadata.name,
            memberIds: members,
            names: _metadata.names,
            avatars: _metadata.avatars,
            cards: _metadata.cards)
        : metadataLoader!();
  }

  @override
  Future<StoryLineState> loadStoryLines(String sid) async {
    lineReads++;
    if (fail == 'lines') throw StateError('line failed');
    return lines;
  }

  @override
  Future<ChatHistory> loadHistory(String sid, String line) async {
    historyReads++;
    if (fail == 'history') throw StateError('history failed');
    return historyLoader == null ? history : historyLoader!(line);
  }

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) {
    requests.add(request);
    cancellations.add(cancellation);
    callbacks.add(onEvent);
    final completion = Completer<ChatTurnResult>();
    completions.add(completion);
    return completion.future;
  }

  @override
  Future<ChatTurnResult> reconcile(
          ChatTurnRequest request, ChatTurnResult prior) async =>
      reconciliation;
  @override
  Future<void> edit(String sid, String line, String mid, String content) async {
    editCalls++;
    if (failAction) throw StateError('edit failed');
  }

  @override
  Future<void> delete(String sid, String line, String mid) async {
    deleteCalls++;
    if (failAction) throw StateError('delete failed');
  }

  @override
  Future<void> switchVersion(
      String sid, String line, String group, int index) async {
    versionCalls++;
    if (failAction) throw StateError('version failed');
  }

  @override
  Future<Trace?> trace(String sid, String line, String mid) async => null;
}

Future<ChatController> _controller(_Gateway port,
    {bool gate = true,
    bool group = false,
    int maxTicks = 50,
    int maxIdle = 3}) async {
  final controller = ChatController(
      gateway: port,
      sessionId: 's1',
      memberIds: group ? ['c1', 'c2'] : ['c1'],
      coordinator: gate,
      group: group,
      maxAutoTicks: maxTicks,
      maxAutoIdle: maxIdle);
  addTearDown(controller.dispose);
  await controller.initialize();
  return controller;
}

ChatMessage _row(String id,
        {String content = 'saved',
        String role = 'assistant',
        String speaker = 'c1'}) =>
    ChatMessage(
        role: role, content: content, messageId: id, characterId: speaker);
const _committed = ChatTurnResult(outcome: ChatTurnOutcome.committed);
const _cancelled = ChatTurnResult(outcome: ChatTurnOutcome.cancelled);

void main() {
  test(
      'explicit continuation uses the existing skip-user turn and retains the next draft',
      () async {
    final gateway = _Gateway();
    final controller = await _controller(gateway, gate: false);
    controller.updateDraft('keep next player input');
    final pending = controller.continueConversation();
    expect(gateway.requests, hasLength(1));
    expect(gateway.requests.single.content, '[Continue the conversation]');
    expect(gateway.requests.single.skipUserSave, isTrue);
    expect(controller.state.draft, 'keep next player input');
    await controller.continueConversation();
    expect(gateway.requests, hasLength(1));
    gateway.completions.single.complete(_committed);
    await pending;
    expect(controller.state.draft, 'keep next player input');
  });
  for (final fault in ['metadata', 'lines', 'history']) {
    test('$fault load failure blocks generation and reload retains draft',
        () async {
      final port = _Gateway()..fail = fault;
      final c = await _controller(port);
      c.updateDraft('draft');
      await c.send();
      expect(port.requests, isEmpty);
      expect(c.state.canSend, isFalse);
      expect(c.state.feedback!.error, isTrue);
      port.fail = null;
      await c.retry();
      expect(c.state.canSend, isTrue);
      expect(c.state.draft, 'draft');
    });
  }

  test(
      'SpeakerEnd and Done retain whole-turn lock and duplicate intents are ignored',
      () async {
    final port = _Gateway();
    final c = await _controller(port, group: true);
    c.selectSpeaker('c1');
    c.updateDraft('hello');
    final pending = c.send();
    port.callbacks.single(SpeakerStart('c1', '甲'));
    port.callbacks.single(Token('c1', 'preview'));
    port.callbacks.single(SpeakerEnd('c1', 'm1', 'preview'));
    port.callbacks.single(Done());
    expect(c.state.busy, isTrue);
    await c.send();
    await c.regenerate(_row('old'));
    c.toggleAutoMode();
    await c.autoTick();
    expect(port.requests, hasLength(1));
    expect(c.beginInteraction(), isFalse);
    port.history = ChatHistory(
        [_row('u', role: 'user', content: 'hello'), _row('m1')], {});
    port.completions.single.complete(_committed);
    await pending;
    expect(c.state.busy, isFalse);
    expect(c.state.messages.map((m) => m.messageId), ['u', 'm1']);
  });

  test(
      'gated failure retains original input and retry leaves a newer draft intact',
      () async {
    final port = _Gateway();
    final c = await _controller(port);
    c.updateDraft('original');
    final first = c.send();
    port.callbacks[0](SpeakerStart('c1', '甲'));
    port.callbacks[0](Token('c1', 'not durable'));
    port.completions[0].complete(const ChatTurnResult(
        outcome: ChatTurnOutcome.failed, error: 'provider failed'));
    await first;
    expect(c.state.messages, isEmpty);
    expect(c.state.draft, 'original');
    expect(c.state.feedback!.action, '重试');
    c.updateDraft('new draft');
    final retry = c.retry();
    expect(port.requests[1].content, 'original');
    expect(port.requests[1].skipUserSave, isFalse);
    port.history = ChatHistory(
        [_row('u', role: 'user', content: 'original'), _row('a')], {});
    port.completions[1].complete(_committed);
    await retry;
    expect(c.state.draft, 'new draft');
  });

  test(
      'legacy same recovered input sent from composer skips existing user save',
      () async {
    final port = _Gateway();
    final c = await _controller(port, gate: false);
    c.updateDraft('original');
    final first = c.send();
    port.history =
        ChatHistory([_row('u', role: 'user', content: 'original')], {});
    port.completions[0].complete(const ChatTurnResult(
        outcome: ChatTurnOutcome.failed,
        error: 'writer failed',
        userSaved: true,
        failedSpeakerId: 'c1'));
    await first;
    final retry = c.send();
    expect(port.requests[1].content, 'original');
    expect(port.requests[1].skipUserSave, isTrue);
    expect(port.requests[1].speakerOverride, 'c1');
    port.completions[1].complete(_committed);
    await retry;
  });

  test(
      'legacy partial retry targets failed role, never the successful group role',
      () async {
    final port = _Gateway();
    final c = await _controller(port, gate: false, group: true);
    c.selectSpeaker('c1');
    c.updateDraft('original');
    final first = c.send();
    port.history = ChatHistory([
      _row('u', role: 'user'),
      _row('ok'),
      _row('partial', speaker: 'c2', content: 'partial')
    ], {});
    port.completions[0].complete(const ChatTurnResult(
        outcome: ChatTurnOutcome.failed,
        error: 'role two failed',
        userSaved: true,
        failedSpeakerId: 'c2',
        partialMessageId: 'partial'));
    await first;
    expect(c.state.feedback!.action, '重新生成');
    c.updateDraft('new draft');
    c.selectSpeaker('c1');
    final retry = c.retry();
    expect(port.requests[1].speakerOverride, 'c2');
    expect(port.requests[1].replyToMessageId, 'partial');
    expect(port.requests[1].skipUserSave, isTrue);
    port.completions[1].complete(_committed);
    await retry;
    expect(c.state.draft, 'new draft');
  });

  test('stop remains pending until committed outcome, never reports rollback',
      () async {
    final port = _Gateway();
    final c = await _controller(port);
    c.updateDraft('original');
    final pending = c.send();
    port.callbacks[0](SpeakerStart('c1', '甲'));
    c.stop();
    expect(c.state.phase, ChatPhase.stopping);
    expect(c.state.feedback, isNull);
    expect(port.cancellations[0].isCancelled, isTrue);
    c.updateDraft('new input');
    port.history = ChatHistory([_row('u', role: 'user'), _row('a')], {});
    port.completions[0].complete(_committed);
    await pending;
    expect(c.state.feedback!.message, '本轮已保存');
    expect(c.state.feedback!.error, isFalse);
    expect(c.state.draft, 'new input');
  });

  test(
      'confirmed cancellation with failed refresh retracts all provisional rows and is not an error',
      () async {
    final port = _Gateway();
    final c = await _controller(port);
    c.updateDraft('original');
    final pending = c.send();
    port.callbacks[0](SpeakerStart('c1', '甲'));
    port.callbacks[0](Token('c1', 'preview'));
    c.stop();
    port.fail = 'history';
    port.completions[0].complete(_cancelled);
    await pending;
    expect(c.state.messages, isEmpty);
    expect(c.state.draft, 'original');
    expect(c.state.feedback!.message, contains('已撤回'));
    port.fail = null;
    await c.retry();
    expect(port.requests, hasLength(1));
    final retry = c.send();
    expect(port.requests[1].content, 'original');
    port.completions[1].complete(_committed);
    await retry;
  });

  test(
      'legacy cancellation retains partial rows and does not mark it as failure',
      () async {
    final port = _Gateway();
    final c = await _controller(port, gate: false);
    c.updateDraft('original');
    final pending = c.send();
    port.callbacks[0](SpeakerStart('c1', '甲'));
    port.callbacks[0](Token('c1', 'partial'));
    c.stop();
    port.history = ChatHistory(
        [_row('u', role: 'user'), _row('p', content: 'partial')], {});
    port.completions[0].complete(const ChatTurnResult(
        outcome: ChatTurnOutcome.cancelled,
        userSaved: true,
        failedSpeakerId: 'c1',
        partialMessageId: 'p'));
    await pending;
    expect(c.state.messages.last.content, 'partial');
    expect(c.state.feedback!.error, isFalse);
    expect(c.state.feedback!.action, '重新生成');
  });

  test('committed read failure only reloads and never replays generation',
      () async {
    final port = _Gateway();
    final c = await _controller(port);
    c.updateDraft('original');
    final pending = c.send();
    port.fail = 'history';
    port.completions[0].complete(_committed);
    await pending;
    expect(c.state.feedback!.message, contains('已保存'));
    expect(c.state.feedback!.action, '刷新结果');
    port.fail = null;
    await c.retry();
    expect(port.requests, hasLength(1));
  });

  test(
      'unknown outcome blocks resending until journal reconciliation confirms result',
      () async {
    final port = _Gateway();
    final c = await _controller(port);
    c.updateDraft('original');
    final pending = c.send();
    port.completions[0].complete(
        const ChatTurnResult(outcome: ChatTurnOutcome.unknown, runId: 'r1'));
    await pending;
    c.updateDraft('new input');
    await c.send();
    expect(c.state.canSend, isFalse);
    await c.retry();
    expect(c.state.canSend, isFalse);
    expect(port.requests, hasLength(1));
    port.reconciliation = _committed;
    port.history = ChatHistory([_row('u', role: 'user'), _row('a')], {});
    await c.retry();
    expect(c.state.canSend, isTrue);
    expect(c.state.draft, 'new input');
    expect(port.requests, hasLength(1));
  });

  test(
      'late callbacks from old generation cannot alter a new run or its busy state',
      () async {
    final port = _Gateway();
    final c = await _controller(port);
    c.updateDraft('first');
    final first = c.send();
    port.completions[0].complete(_cancelled);
    await first;
    c.updateDraft('second');
    final second = c.send();
    port.callbacks[1](SpeakerStart('c1', '甲'));
    port.callbacks[1](Token('c1', 'fresh'));
    port.callbacks[0](Token('c1', 'late wrong'));
    port.callbacks[0](SpeakerEnd('c1', 'old', 'late wrong'));
    port.callbacks[0](ErrorEvent('late failure'));
    port.callbacks[0](Done());
    expect(c.state.busy, isTrue);
    expect(
        c.state.messages.any((m) => m.content.contains('late wrong')), isFalse);
    port.completions[1].complete(_committed);
    await second;
    expect(c.state.feedback!.error, isFalse);
  });

  test('older line history response cannot replace a newer scoped refresh',
      () async {
    final port = _Gateway();
    final c = await _controller(port);
    final entered = Completer<void>();
    final oldHistory = Completer<ChatHistory>();
    port.historyLoader = (line) {
      if (line == 'main') {
        if (!entered.isCompleted) entered.complete();
        return oldHistory.future;
      }
      return Future.value(ChatHistory([_row('alt', content: 'alternate')], {}));
    };
    final old = c.refresh();
    await entered.future;
    port.lines = StoryLineState(currentId: 'alt', lines: _lines.lines);
    await c.refresh();
    oldHistory.complete(ChatHistory([_row('main', content: 'stale main')], {}));
    await old;
    expect(c.state.storyLineId, 'alt');
    expect(c.state.messages.single.content, 'alternate');
    c.updateDraft('alt input');
    final pending = c.send();
    expect(port.requests.single.storyLineId, 'alt');
    port.completions.single.complete(_committed);
    await pending;
  });

  test(
      'late metadata cannot restore departed members over a newer scoped refresh',
      () async {
    final port = _Gateway();
    final c = await _controller(port, group: true);
    c.selectSpeaker('c2');
    final entered = Completer<void>();
    final oldMetadata = Completer<ChatMetadata>();
    port.metadataLoader = () {
      entered.complete();
      return oldMetadata.future;
    };
    final old = c.refresh();
    await entered.future;
    port.metadataLoader =
        () async => const ChatMetadata(name: 'current', memberIds: [
              'c1'
            ], names: {
              'c1': 'New name'
            }, avatars: {}, cards: {
              'c1': {'name': 'New name'}
            });
    port.lines = StoryLineState(currentId: 'alt', lines: _lines.lines);
    await c.refresh();
    oldMetadata.complete(_metadata);
    await old;
    expect(c.state.memberIds, ['c1']);
    expect(c.state.selectedSpeaker, isNull);
    expect(c.state.names['c1'], 'New name');
    expect(c.state.storyLineId, 'alt');
  });

  test(
      'interaction gate pauses auto, prevents sends and mutation, and reopens after refresh',
      () async {
    final port = _Gateway();
    final c = await _controller(port, group: true);
    c.toggleAutoMode();
    expect(c.state.autoMode, isTrue);
    expect(c.beginInteraction(), isTrue);
    expect(c.state.autoMode, isFalse);
    c.selectSpeaker('c1');
    c.updateDraft('input');
    await c.send();
    await c.autoTick();
    await c.delete(_row('m'), 'main');
    expect(port.requests, isEmpty);
    expect(port.deleteCalls, 0);
    expect(c.beginInteraction(), isFalse);
    port.lines = StoryLineState(currentId: 'alt', lines: _lines.lines);
    await c.endInteraction(refreshHistory: true);
    expect(c.state.storyLineId, 'alt');
    expect(c.state.interaction, isFalse);
    expect(c.state.autoMode, isFalse);
  });

  test('successful delete with failed display refresh only retries the read',
      () async {
    final port = _Gateway();
    final c = await _controller(port);
    port.fail = 'history';
    await c.delete(_row('old'), 'main');
    expect(port.deleteCalls, 1);
    expect(c.state.feedback!.action, '刷新结果');
    port.fail = null;
    await c.retry();
    expect(port.deleteCalls, 1);
  });

  test(
      'failed edit is retried under the same scope and a stale line edit is ignored',
      () async {
    final port = _Gateway()..failAction = true;
    final c = await _controller(port);
    await c.edit(_row('m'), 'edit', 'main');
    expect(c.state.feedback!.error, isTrue);
    port.failAction = false;
    await c.retry();
    expect(port.editCalls, 2);
    port.lines = StoryLineState(currentId: 'alt', lines: _lines.lines);
    await c.refresh();
    await c.edit(_row('m'), 'stale edit', 'main');
    expect(port.editCalls, 2);
  });

  test(
      'choice format remains compatible and group send requires an explicit member',
      () async {
    final port = _Gateway();
    final c = await _controller(port, group: true);
    c.updateDraft('manual draft');
    await c.send();
    expect(port.requests, isEmpty);
    expect(c.state.draft, 'manual draft');
    c.selectSpeaker('c1');
    // M2-6C: choices must come from a committed real event, not an arbitrary
    // caller-created map. Keep the original wire/group assertions below.
    final generating = c.send();
    port.callbacks.single(ChoicesEvent([
      {'text': '推开门', 'hint': '走进房间'}
    ]));
    port.callbacks.single(SpeakerStart('c1', '甲'));
    port.callbacks.single(SpeakerEnd('c1', 'choice-reply', '真实选项回复'));
    port.history = ChatHistory([_row('choice-reply', content: '真实选项回复')], {});
    port.completions.single.complete(_committed);
    await generating;
    final pending = c.choose(c.state.choices.single);
    for (var i = 0; i < 20 && port.requests.length < 2; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(port.requests, hasLength(2));
    expect(port.requests.last.content, '【选择：推开门】');
    port.completions.last.complete(_committed);
    await pending;
  });

  test('dispose cancels transport and ignores old UI events and completion',
      () async {
    final port = _Gateway();
    final c = await _controller(port);
    c.updateDraft('old');
    final pending = c.send();
    final snapshot = c.state;
    c.dispose();
    expect(port.cancellations.single.isCancelled, isTrue);
    port.callbacks.single(SpeakerStart('c1', 'old'));
    port.callbacks.single(Token('c1', 'late'));
    port.completions.single.complete(_cancelled);
    await pending;
    expect(identical(c.state, snapshot), isTrue);
  });

  testWidgets(
      'automatic turns retain lock, stop at idle cap and do not store continue input',
      (tester) async {
    final port = _Gateway();
    final c = await _controller(port, group: true);
    c.toggleAutoMode();
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 8));
      expect(port.requests, hasLength(i + 1));
      expect(port.requests.last.skipUserSave, isTrue);
      await c.autoTick();
      expect(port.requests, hasLength(i + 1));
      port.completions.last.complete(_committed);
      await tester.pump();
    }
    expect(c.state.autoMode, isFalse);
    expect(c.state.notice, contains('连续 3 轮无新内容'));
    expect(c.state.autoTicks, 3);
  });
}
