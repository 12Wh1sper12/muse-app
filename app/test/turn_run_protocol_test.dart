import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/turn_run_protocol.dart';

void main() {
  group('TurnRunMachine', () {
    test('normal staged commit emits committed effects and completion once',
        () {
      final machine = _machine();
      expect(machine.state.phase, TurnRunPhase.created);

      machine.start('attempt-1');
      machine.emitProvisionalToken('hello', speakerId: 'writer');
      final staged = machine.stageEffect(_effect());
      expect(staged.status, TurnEffectStageStatus.staged);
      machine.beginCommit();

      final next = _revision.next();
      final result = machine.commit(
        actualRevision: _revision,
        committedRevision: next,
      );

      expect(result.didCommit, isTrue);
      expect(result.effectIds, ['effect-1']);
      expect(machine.state.phase, TurnRunPhase.committed);
      expect(machine.state.committedRevision, next);
      expect(machine.state.committedEffectIds, {'effect-1'});
      expect(
        machine.events
            .where((event) => event.kind == TurnEventKind.turnCompleted),
        hasLength(1),
      );
      expect(
        machine.events
            .where((event) => event.kind == TurnEventKind.provisionalToken)
            .single
            .semantics,
        TurnEventSemantics.provisional,
      );
      expect(
        machine.events
            .where((event) => event.kind == TurnEventKind.effectCommitted)
            .single
            .semantics,
        TurnEventSemantics.committed,
      );
      expect(machine.events.last.kind, TurnEventKind.turnCompleted);
      expect(machine.events.last.semantics, TurnEventSemantics.committed);
    });

    test(
        'same effect id and fingerprint is idempotent, changed content is rejected',
        () {
      final machine = _machine();
      machine.start('attempt-1');

      final first = machine.stageEffect(_effect());
      final duplicate = machine.stageEffect(_effect());

      expect(first.status, TurnEffectStageStatus.staged);
      expect(duplicate.status, TurnEffectStageStatus.duplicate);
      expect(machine.state.stagedEffectIds, {'effect-1'});
      expect(
        () => machine.stageEffect(_effect(fingerprint: 'different')),
        throwsA(isA<TurnDuplicateEffectException>()),
      );
    });

    test(
        'retry creates a new attempt and can reuse a staged effect after commit failure',
        () {
      final machine = _machine();
      machine.start('attempt-1');
      machine.stageEffect(_effect());
      machine.beginCommit();
      machine.fail('database_busy', retainStagedEffects: true);

      expect(machine.state.phase, TurnRunPhase.failed);
      expect(machine.state.canRetry, isTrue);
      machine.retry('attempt-2');
      final duplicate = machine.stageEffect(_effect(attemptId: 'attempt-1'));

      expect(duplicate.wasDuplicate, isTrue);
      expect(machine.state.attempts, hasLength(2));
      expect(machine.state.attempts.first.phase, TurnAttemptPhase.failed);
      expect(machine.state.attempts.last.phase, TurnAttemptPhase.running);
    });

    test('revision conflict is terminal and cannot emit completion', () {
      final machine = _machine();
      machine.start('attempt-1');
      machine.stageEffect(_effect());
      machine.beginCommit();

      const actual = TurnRevision(session: 2, storyLine: 0);
      final result = machine.commit(
        actualRevision: actual,
        committedRevision: actual.next(),
      );

      expect(result.status, TurnCommitStatus.revisionConflict);
      expect(result.conflict?.expected, _revision);
      expect(result.conflict?.actual, actual);
      expect(machine.state.phase, TurnRunPhase.conflicted);
      expect(machine.state.isTerminal, isTrue);
      expect(
        machine.events
            .any((event) => event.kind == TurnEventKind.turnCompleted),
        isFalse,
      );
      expect(
        () => machine.commit(
          actualRevision: actual,
          committedRevision: actual.next(),
        ),
        throwsA(isA<TurnProtocolException>()),
      );
    });

    test('cancellation preserves only provisional output and has no completion',
        () {
      final machine = _machine();
      machine.start('attempt-1');
      machine.emitProvisionalToken('partial');
      machine.requestCancel();
      expect(
        () => machine.fail('late_provider_error'),
        throwsA(isA<TurnProtocolException>()),
      );
      machine.completeCancellation();

      expect(machine.state.phase, TurnRunPhase.cancelled);
      expect(machine.state.isTerminal, isTrue);
      expect(
        machine.events
            .where((event) => event.kind == TurnEventKind.turnCancelled),
        hasLength(1),
      );
      expect(
        machine.events
            .any((event) => event.kind == TurnEventKind.turnCompleted),
        isFalse,
      );
      expect(
        () => machine.stageEffect(_effect()),
        throwsA(isA<TurnProtocolException>()),
      );
    });

    test(
        'failure is retryable at run scope but each attempt has a terminal failure',
        () {
      final machine = _machine();
      machine.start('attempt-1');
      machine.fail('provider_unavailable');

      expect(machine.state.phase, TurnRunPhase.failed);
      expect(machine.state.attempts.single.phase, TurnAttemptPhase.failed);
      expect(machine.state.isTerminal, isFalse);
      expect(machine.events.last.kind, TurnEventKind.turnFailed);
      expect(machine.events.last.semantics, TurnEventSemantics.committed);

      machine.retry('attempt-2');
      expect(machine.state.phase, TurnRunPhase.running);
      expect(machine.state.attempts.last.attemptId, 'attempt-2');
      expect(machine.state.stagedEffectIds, isEmpty);
    });
  });

  group('TurnEventInbox', () {
    test('drops stale, duplicate, and out-of-order events', () {
      final machine = _machine();
      machine.start('attempt-1');
      machine.emitProvisionalToken('a');
      final events = machine.events;
      final inbox = _inbox();

      expect(inbox.ingest(events[0]).accepted, isTrue);
      expect(
        inbox.ingest(events[0]).dropReason,
        TurnEventDropReason.duplicate,
      );
      expect(
        inbox
            .ingest(
              const TurnEvent(
                runId: 'other-run',
                attemptId: 'attempt-1',
                sessionId: 'session-1',
                storyLineId: 'line-a',
                sequence: 99,
                baseRevision: _revision,
                kind: TurnEventKind.provisionalToken,
                semantics: TurnEventSemantics.provisional,
              ),
            )
            .dropReason,
        TurnEventDropReason.staleRun,
      );
      expect(inbox.ingest(events[1]).accepted, isTrue);
      expect(
        inbox
            .ingest(
              const TurnEvent(
                runId: 'run-1',
                attemptId: 'attempt-1',
                sessionId: 'session-1',
                storyLineId: 'line-a',
                sequence: 0,
                baseRevision: _revision,
                kind: TurnEventKind.provisionalToken,
                semantics: TurnEventSemantics.provisional,
              ),
            )
            .dropReason,
        TurnEventDropReason.outOfOrder,
      );
      expect(inbox.lastSequence, 1);
    });

    test(
        'committed terminal event closes the inbox and provisional terminal is rejected',
        () {
      final machine = _machine();
      machine.start('attempt-1');
      machine.emitProvisionalToken('a');
      const terminal = TurnEvent(
        runId: 'run-1',
        attemptId: 'attempt-1',
        sessionId: 'session-1',
        storyLineId: 'line-a',
        sequence: 2,
        baseRevision: _revision,
        kind: TurnEventKind.turnCompleted,
        semantics: TurnEventSemantics.provisional,
      );
      final inbox = _inbox();
      expect(
        inbox.ingest(terminal).dropReason,
        TurnEventDropReason.invalidSemantics,
      );

      const completed = TurnEvent(
        runId: 'run-1',
        attemptId: 'attempt-1',
        sessionId: 'session-1',
        storyLineId: 'line-a',
        sequence: 2,
        baseRevision: _revision,
        kind: TurnEventKind.turnCompleted,
        semantics: TurnEventSemantics.committed,
      );
      expect(inbox.ingest(completed).accepted, isTrue);
      expect(inbox.isTerminal, isTrue);
      expect(inbox.ingest(completed).dropReason,
          TurnEventDropReason.afterTerminal);
    });

    test('a retryable turnFailed event may reopen only on a new attemptStarted',
        () {
      final machine = _machine();
      machine.start('attempt-1');
      machine.fail('provider_unavailable');
      machine.retry('attempt-2');
      final inbox = _inbox();

      for (final event in machine.events) {
        expect(inbox.ingest(event).accepted, isTrue, reason: '$event');
      }
      expect(inbox.isTerminal, isFalse);
      expect(inbox.acceptedEvents.last.kind, TurnEventKind.attemptStarted);
    });

    test('session and story line scope are checked independently', () {
      final machine = _machine();
      machine.start('attempt-1');
      final event = machine.events.single;
      final inbox = _inbox();

      expect(
        inbox
            .ingest(
              TurnEvent(
                runId: event.runId,
                attemptId: event.attemptId,
                sessionId: 'other-session',
                storyLineId: event.storyLineId,
                sequence: event.sequence,
                baseRevision: event.baseRevision,
                kind: event.kind,
                semantics: event.semantics,
              ),
            )
            .dropReason,
        TurnEventDropReason.scopeMismatch,
      );
      expect(
        () => machine.stageEffect(_effect(storyLineId: 'line-b')),
        throwsA(isA<TurnScopeException>()),
      );
    });
  });
}

const _revision = TurnRevision(session: 1, storyLine: 4);

TurnRunMachine _machine() => TurnRunMachine.create(
      runId: 'run-1',
      sessionId: 'session-1',
      storyLineId: 'line-a',
      baseRevision: _revision,
    );

TurnEventInbox _inbox() => TurnEventInbox(
      runId: 'run-1',
      sessionId: 'session-1',
      storyLineId: 'line-a',
    );

TurnEffect _effect({
  String effectId = 'effect-1',
  String attemptId = 'attempt-1',
  String storyLineId = 'line-a',
  String fingerprint = 'message:v1',
}) =>
    TurnEffect(
      effectId: effectId,
      runId: 'run-1',
      attemptId: attemptId,
      storyLineId: storyLineId,
      kind: 'assistant_message',
      fingerprint: fingerprint,
    );
