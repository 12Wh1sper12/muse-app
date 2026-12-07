import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/turn_run_protocol.dart';

void main() {
  TurnRunMachine machine() {
    final m = TurnRunMachine.create(
      runId: 'run-contract',
      sessionId: 'session-contract',
      storyLineId: 'main',
      baseRevision: const TurnRevision(session: 3, storyLine: 4),
    );
    m.start('attempt-1');
    return m;
  }

  TurnEffect effect() => const TurnEffect(
        effectId: 'effect-1',
        runId: 'run-contract',
        attemptId: 'attempt-1',
        storyLineId: 'main',
        kind: 'assistant_message',
        fingerprint: 'fp',
      );

  test('cancel before durable commit is terminal and never committed', () {
    final m = machine();
    m.emitProvisionalToken('partial', speakerId: 'c1');
    m.requestCancel(beforeDurableCommit: true);
    m.completeCancellation();

    expect(m.state.phase, TurnRunPhase.cancelled);
    expect(m.state.isTerminal, isTrue);
    expect(m.events.any((e) => e.kind == TurnEventKind.turnCompleted), isFalse);
    expect(
        m.events.any((e) => e.kind == TurnEventKind.speakerCommitted), isFalse);
  });

  test('commit requires the captured revision and advances it', () {
    final m = machine();
    m.stageEffect(effect());
    m.beginCommit();
    final result = m.commit(
      actualRevision: const TurnRevision(session: 3, storyLine: 4),
      committedRevision: const TurnRevision(session: 4, storyLine: 5),
    );

    expect(result.didCommit, isTrue);
    expect(m.state.phase, TurnRunPhase.committed);
    expect(m.state.committedEffectIds, contains('effect-1'));
    expect(m.events.where((e) => e.semantics == TurnEventSemantics.committed),
        isNotEmpty);
  });

  test('revision mismatch is a terminal conflict without turn completion', () {
    final m = machine();
    m.beginCommit();
    final result = m.commit(
      actualRevision: const TurnRevision(session: 4, storyLine: 4),
      committedRevision: const TurnRevision(session: 5, storyLine: 5),
    );

    expect(result.didCommit, isFalse);
    expect(m.state.phase, TurnRunPhase.conflicted);
    expect(m.events.any((e) => e.kind == TurnEventKind.turnCompleted), isFalse);
  });

  test('same effect key is duplicate only for identical fingerprint', () {
    final m = machine();
    expect(m.stageEffect(effect()).status, TurnEffectStageStatus.staged);
    expect(m.stageEffect(effect()).status, TurnEffectStageStatus.duplicate);
    expect(
      () => m.stageEffect(
        const TurnEffect(
          effectId: 'effect-1',
          runId: 'run-contract',
          attemptId: 'attempt-1',
          storyLineId: 'main',
          kind: 'assistant_message',
          fingerprint: 'different',
        ),
      ),
      throwsA(isA<TurnDuplicateEffectException>()),
    );
  });
}
