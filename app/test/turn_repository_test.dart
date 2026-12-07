import 'package:drift/native.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/scoped_summary.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_commit_buffer.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';
import 'package:muse_app/core/turn_working_copy.dart';

void main() {
  late AppDatabase db;
  late TurnRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TurnRepository(db);
  });

  tearDown(() => db.close());

  test('working copy preserves sparse rowids and summary prefix through commit',
      () async {
    const sessionId = 'sparse-session';
    const line = 'main';
    const key = ScopedSummaryKey.public(sessionId, line);
    const runId = 'sparse-run', attemptId = 'sparse-attempt', ownerId = 'owner';
    await db.into(db.conversations).insert(
        ConversationsCompanion.insert(id: sessionId));
    Future<EffectiveHistoryState> append(String id, int rowid) =>
        withEffectiveHistoryMutation(db, sessionId, line, () async {
          await db.into(db.messages).insert(MessagesCompanion.insert(
                id: id,
                sessionId: sessionId,
                role: 'user',
                content: Value('content $id'),
                modelId: const Value('model'),
                provenance: const Value('fixture'),
                createdAt: Value(DateTime.utc(2026, 1, 1, 0, 0, 5)),
              ));
          await db.customStatement(
              'UPDATE messages SET rowid = ? WHERE id = ?', [rowid, id]);
        });

    await append('m1', 4);
    await append('m2', 19);
    await refreshScopedSummary(db, key,
        messageTrigger: 1, generate: (_, __) async => 'first two messages');
    await append('m3', 32);
    final originalHistory = await readEffectiveHistory(db, sessionId, line);
    final run = await repository.acquire(
        sessionId: sessionId, storyLineId: line, runId: runId, ownerId: ownerId);
    await repository.startAttempt(
        runId: runId, ownerId: ownerId, attemptId: attemptId);
    final copy = await TurnWorkingCopy.capture(db,
        sessionId: sessionId, storyLineId: line, cards: const {});
    addTearDown(copy.close);
    final rowids = await copy.db
        .customSelect('SELECT id, rowid AS physical_id FROM messages ORDER BY rowid')
        .get();
    expect({
      for (final row in rowids)
        row.read<String>('id'): row.read<int>('physical_id'),
    }, {'m1': 4, 'm2': 19, 'm3': 32});
    expect(await readEffectiveHistory(copy.db, sessionId, line), originalHistory);
    final proof = await readScopedSummaryInput(copy.db, key);
    expect(proof?.cursorRowid, 19);
    expect(proof?.sourceDigest, effectiveHistoryDigest(originalHistory.take(2)));
    await assertScopedSummaryInputValid(copy.db, proof!);
    await copy.db.into(copy.db.messages).insert(MessagesCompanion.insert(
          id: 'm4',
          sessionId: sessionId,
          role: 'user',
          content: const Value('new message'),
          createdAt: Value(DateTime.utc(2026, 1, 1, 0, 0, 5)),
        ));
    final patch = await copy.freeze();
    final closed = copy.close();
    expect(copy.close(), same(closed));
    await closed;
    await expectLater(copy.freeze(), throwsStateError);

    final buffer = TurnCommitBuffer(sessionId: sessionId, storyLineId: line)
      ..attachBusinessPatch(patch);
    await repository.stageEffect(patch.effect(runId, attemptId), ownerId: ownerId);
    await repository.beginCommit(
        runId: runId, ownerId: ownerId, attemptId: attemptId);
    final result = await repository.commit(
        runId: runId,
        ownerId: ownerId,
        attemptId: attemptId,
        baseRevision: run.baseRevision,
        messageBuffer: buffer);
    expect(result.didCommit, isTrue);
    expect((await readEffectiveHistory(db, sessionId, line)).map((m) => m.id),
        ['m1', 'm2', 'm3', 'm4']);
    expect((await readScopedSummaryInput(db, key))?.cursorRowid, 19);
  });

  test('acquire, stage, commit and replay are idempotent', () async {
    final run = await repository.acquire(
      sessionId: 'session-1',
      storyLineId: 'line-a',
      runId: 'run-1',
      ownerId: 'owner-1',
    );
    expect(run.baseRevision, const TurnRevision());
    await repository.startAttempt(
      runId: 'run-1',
      ownerId: 'owner-1',
      attemptId: 'attempt-1',
    );
    const effect = TurnEffect(
      effectId: 'effect-1',
      runId: 'run-1',
      attemptId: 'attempt-1',
      storyLineId: 'line-a',
      kind: 'assistant_message',
      fingerprint: 'message:v1',
    );
    expect(
      (await repository.stageEffect(effect, ownerId: 'owner-1')).wasDuplicate,
      isFalse,
    );
    expect(
      (await repository.stageEffect(effect, ownerId: 'owner-1')).wasDuplicate,
      isTrue,
    );
    await repository.beginCommit(
      runId: 'run-1',
      ownerId: 'owner-1',
      attemptId: 'attempt-1',
    );
    final result = await repository.commit(
      runId: 'run-1',
      ownerId: 'owner-1',
      attemptId: 'attempt-1',
      baseRevision: const TurnRevision(),
    );
    expect(result.didCommit, isTrue);
    expect(
        result.committedRevision, const TurnRevision(session: 1, storyLine: 0));
    final replay = await repository.commit(
      runId: 'run-1',
      ownerId: 'owner-1',
      attemptId: 'attempt-1',
      baseRevision: const TurnRevision(),
    );
    expect(replay.committedRevision, result.committedRevision);
  });

  test('commit applies buffered message and terminal events atomically',
      () async {
    final run = await repository.acquire(
      sessionId: 'atomic-session',
      storyLineId: 'line-a',
      runId: 'atomic-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
      runId: 'atomic-run',
      ownerId: 'owner',
      attemptId: 'atomic-attempt',
    );
    const effect = TurnEffect(
      effectId: 'atomic-message',
      runId: 'atomic-run',
      attemptId: 'atomic-attempt',
      storyLineId: 'line-a',
      kind: 'assistant_message',
      fingerprint: 'atomic:v1',
    );
    await repository.stageEffect(effect, ownerId: 'owner');
    await repository.beginCommit(
      runId: 'atomic-run',
      ownerId: 'owner',
      attemptId: 'atomic-attempt',
    );
    final machine = TurnRunMachine.create(
      runId: 'atomic-run',
      sessionId: 'atomic-session',
      storyLineId: 'line-a',
      baseRevision: run.baseRevision,
    )
      ..start('atomic-attempt')
      ..stageEffect(effect)
      ..beginCommit();
    await repository.appendEvents(machine.events);
    final buffer = TurnCommitBuffer(
      sessionId: 'atomic-session',
      storyLineId: 'line-a',
    )..insertMessage(
        id: 'atomic-message',
        sessionId: 'atomic-session',
        storyLineId: 'line-a',
        values: MessagesCompanion.insert(
          id: 'atomic-message',
          sessionId: 'atomic-session',
          role: 'assistant',
          content: const Value('atomic'),
          storyLineId: const Value('line-a'),
        ),
      );

    final result = await repository.commit(
      runId: 'atomic-run',
      ownerId: 'owner',
      attemptId: 'atomic-attempt',
      baseRevision: run.baseRevision,
      messageBuffer: buffer,
      buildTerminalEvents: (actual, committed) => committed == null
          ? const []
          : machine.previewCommittedEvents(committed),
    );
    expect(result.didCommit, isTrue);
    expect(
        result.committedRevision, const TurnRevision(session: 1, storyLine: 1));
    expect(
        await (db.select(db.messages)
              ..where((t) => t.id.equals('atomic-message')))
            .get(),
        hasLength(1));
    final events = await repository.readCommittedEvents('atomic-run');
    expect(events.where((event) => event.kind == TurnEventKind.turnCompleted),
        hasLength(1));
  });

  test('buffered messages are reapplied after a later commit step rolls back',
      () async {
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
        id: 'retry-session', memberIds: const Value('["c1"]')));
    final run = await repository.acquire(
      sessionId: 'retry-session',
      storyLineId: 'main',
      runId: 'retry-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
      runId: 'retry-run',
      ownerId: 'owner',
      attemptId: 'retry-attempt',
    );
    final copy = await TurnWorkingCopy.capture(db,
        sessionId: 'retry-session', storyLineId: 'main', cards: const {});
    addTearDown(copy.close);
    await copy.db.into(copy.db.messages).insert(MessagesCompanion.insert(
          id: 'retry-message',
          sessionId: 'retry-session',
          role: 'assistant',
          characterId: const Value('c1'),
          content: const Value('committed-derived'),
        ));
    await copy.stageMemory(const [
      {
        'source_message_id': 'retry-message',
        'content': 'committed-derived',
        'role': 'assistant',
        'character_id': 'c1',
      }
    ], LocalHashEmbedder());
    const summaryKey = ScopedSummaryKey.public('retry-session', 'main');
    final generated = await copy.refreshSummary(summaryKey,
        messageTrigger: 1,
        generate: (_, history) async => '${history.single['content']} recap');
    expect(generated.sourceRevision, 0);
    final patch = await copy.freeze();
    final buffer =
        TurnCommitBuffer(sessionId: 'retry-session', storyLineId: 'main')
          ..attachBusinessPatch(patch);
    await repository.stageEffect(patch.effect('retry-run', 'retry-attempt'),
        ownerId: 'owner');
    await repository.beginCommit(
      runId: 'retry-run',
      ownerId: 'owner',
      attemptId: 'retry-attempt',
    );

    var injectFailure = true;
    List<TurnEvent> failOnce(
      TurnRevision actual,
      TurnRevision? committed,
    ) {
      if (injectFailure) {
        injectFailure = false;
        throw StateError('injected terminal event failure');
      }
      return const [];
    }

    // The message insert has already run when the terminal-event builder
    // throws. The surrounding transaction must roll it back and leave the
    // same buffer safe to replay.
    await expectLater(
      repository.commit(
        runId: 'retry-run',
        ownerId: 'owner',
        attemptId: 'retry-attempt',
        baseRevision: run.baseRevision,
        messageBuffer: buffer,
        buildTerminalEvents: failOnce,
      ),
      throwsA(isA<StateError>()),
    );
    expect(
        await (db.select(db.messages)
              ..where((t) => t.id.equals('retry-message')))
            .get(),
        isEmpty);
    expect(
        await (db.select(db.memories)
              ..where((t) => t.content.equals('committed-derived')))
            .get(),
        isEmpty);
    expect(
        (await repository.getRun('retry-run'))?.phase, TurnRunPhase.committing);
    expect(await db.select(db.conversationPublicSummaries).get(), isEmpty);

    final retry = await repository.commit(
      runId: 'retry-run',
      ownerId: 'owner',
      attemptId: 'retry-attempt',
      baseRevision: run.baseRevision,
      messageBuffer: buffer,
      buildTerminalEvents: failOnce,
    );
    expect(retry.didCommit, isTrue);
    expect(
        await (db.select(db.messages)
              ..where((t) => t.id.equals('retry-message')))
            .get(),
        hasLength(1));

    final derived = await (db.select(db.memories)
          ..where((t) => t.content.equals('committed-derived')))
        .getSingle();
    expect(derived.sourceMessageId, 'retry-message');
    expect(derived.effectiveHistoryRevision, 1);
    expect(derived.characterId, 'c1');
    expect(derived.visibility, 'private');
    expect(derived.effectiveHistoryDigest, isNotEmpty);
    final summary = (await readScopedSummaryInput(db, summaryKey))!;
    expect(summary.text, generated.summary);
    expect(summary.sourceDigest, generated.sourceDigest);
    expect(summary.sourceRevision, 1);

    // A successful replay is handled by the repository's committed-run fast
    // path, so applying the same buffer again cannot duplicate the row.
    await repository.commit(
      runId: 'retry-run',
      ownerId: 'owner',
      attemptId: 'retry-attempt',
      baseRevision: run.baseRevision,
      messageBuffer: buffer,
      buildTerminalEvents: failOnce,
    );
    expect(
        await (db.select(db.messages)
              ..where((t) => t.id.equals('retry-message')))
            .get(),
        hasLength(1));
    expect(
        await (db.select(db.memories)
              ..where((t) => t.content.equals('committed-derived')))
            .get(),
        hasLength(1));
    expect(await db.select(db.conversationPublicSummaries).get(), hasLength(1));
  });

  test('commit rejects a staged memory whose source no longer matches',
      () async {
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
        id: 's', memberIds: const Value('["c1"]')));
    final run = await repository.acquire(
        sessionId: 's', storyLineId: 'main', runId: 'run', ownerId: 'owner');
    await repository.startAttempt(
        runId: 'run', ownerId: 'owner', attemptId: 'attempt');
    final copy = await TurnWorkingCopy.capture(db,
        sessionId: 's', storyLineId: 'main', cards: const {});
    addTearDown(copy.close);
    await copy.db.into(copy.db.messages).insert(MessagesCompanion.insert(
        id: 'source',
        sessionId: 's',
        role: 'assistant',
        characterId: const Value('c1'),
        content: const Value('first text')));
    await copy.stageMemory(const [
      {
        'source_message_id': 'source',
        'role': 'assistant',
        'character_id': 'c1',
        'content': 'first text'
      },
    ], LocalHashEmbedder());
    await (copy.db.update(copy.db.messages)
          ..where((message) => message.id.equals('source')))
        .write(const MessagesCompanion(content: Value('changed text')));
    final patch = await copy.freeze();
    final otherCopy = await TurnWorkingCopy.capture(db,
        sessionId: 's', storyLineId: 'main', cards: const {});
    addTearDown(otherCopy.close);
    final frozenSource = await copy.db.select(copy.db.messages).getSingle();
    await otherCopy.db
        .into(otherCopy.db.messages)
        .insert(frozenSource.toCompanion(false));
    final withoutMemory = await otherCopy.freeze();
    expect(patch.fingerprint, isNot(withoutMemory.fingerprint));
    await repository.stageEffect(patch.effect('run', 'attempt'),
        ownerId: 'owner');
    await repository.beginCommit(
        runId: 'run', ownerId: 'owner', attemptId: 'attempt');
    final mismatchedPatch =
        TurnCommitBuffer(sessionId: 's', storyLineId: 'main')
          ..attachBusinessPatch(withoutMemory);
    await expectLater(
        repository.commit(
          runId: 'run',
          ownerId: 'owner',
          attemptId: 'attempt',
          baseRevision: run.baseRevision,
          messageBuffer: mismatchedPatch,
        ),
        throwsA(isA<TurnRepositoryScopeException>()));

    final buffer = TurnCommitBuffer(sessionId: 's', storyLineId: 'main')
      ..attachBusinessPatch(patch);
    final committed = await repository.commit(
      runId: 'run',
      ownerId: 'owner',
      attemptId: 'attempt',
      baseRevision: run.baseRevision,
      messageBuffer: buffer,
    );
    expect(committed.didCommit, isTrue);
    expect((await db.select(db.messages).getSingle()).content, 'changed text');
    expect(await db.select(db.memories).get(), isEmpty);
  });

  test('new attempt does not inherit effects retained for a commit retry',
      () async {
    final run = await repository.acquire(
      sessionId: 'attempt-retry-session',
      storyLineId: 'line-a',
      runId: 'attempt-retry-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'attempt-one',
    );
    const oldEffect = TurnEffect(
      effectId: 'old-effect',
      runId: 'attempt-retry-run',
      attemptId: 'attempt-one',
      storyLineId: 'line-a',
      kind: 'assistant_message',
      fingerprint: 'old',
    );
    await repository.stageEffect(oldEffect, ownerId: 'owner');
    await repository.beginCommit(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'attempt-one',
    );
    // Model the coordinator's failed commit path: the key is retained for a
    // same-attempt database retry, but a fresh producer must start clean.
    await repository.markFailed(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'attempt-one',
      errorCode: 'commit_failed',
      retainStagedEffects: true,
    );
    expect(await repository.getEffect(run.runId, oldEffect.effectId),
        isNot(isNull));

    await repository.startAttempt(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'attempt-two',
    );
    expect(await repository.getEffect(run.runId, oldEffect.effectId), isNull);
    expect(
        (await repository.getRun(run.runId))?.activeAttemptId, 'attempt-two');
  });

  test('CAS conflict is terminal and scope mismatch is rejected', () async {
    await repository.acquire(
      sessionId: 'session-1',
      storyLineId: 'line-a',
      runId: 'run-1',
      ownerId: 'owner-1',
    );
    await repository.startAttempt(
      runId: 'run-1',
      ownerId: 'owner-1',
      attemptId: 'attempt-1',
    );
    await repository.beginCommit(
      runId: 'run-1',
      ownerId: 'owner-1',
      attemptId: 'attempt-1',
    );
    // Simulate another writer that is outside this feature gate. The
    // repository must observe the advanced session revision and fail closed.
    await db.customStatement(
      'UPDATE turn_session_revisions SET revision = 1 WHERE session_id = ?',
      ['session-1'],
    );
    expect(
      (await repository.commit(
        runId: 'run-1',
        ownerId: 'owner-1',
        attemptId: 'attempt-1',
        baseRevision: const TurnRevision(),
      ))
          .status,
      TurnCommitStatus.revisionConflict,
    );
    // Same run cannot be used through another story line.
    expect(
      () => repository.stageEffect(
        const TurnEffect(
          effectId: 'bad',
          runId: 'run-1',
          attemptId: 'attempt-1',
          storyLineId: 'line-b',
          kind: 'assistant_message',
          fingerprint: 'x',
        ),
        ownerId: 'owner-1',
      ),
      throwsA(isA<TurnRepositoryScopeException>()),
    );
  });

  test(
      'provider failure releases effects for a retry and stale leases fail closed',
      () async {
    await repository.acquire(
      sessionId: 'session-failure',
      storyLineId: 'line-a',
      runId: 'run-failure',
      ownerId: 'owner-1',
      leaseDuration: const Duration(seconds: 1),
    );
    await repository.startAttempt(
      runId: 'run-failure',
      ownerId: 'owner-1',
      attemptId: 'attempt-1',
    );
    const effect = TurnEffect(
      effectId: 'effect-failure',
      runId: 'run-failure',
      attemptId: 'attempt-1',
      storyLineId: 'line-a',
      kind: 'assistant_message',
      fingerprint: 'v1',
    );
    await repository.stageEffect(effect, ownerId: 'owner-1');
    await repository.markFailed(
      runId: 'run-failure',
      ownerId: 'owner-1',
      attemptId: 'attempt-1',
      errorCode: 'provider_unavailable',
    );
    expect(
        (await repository.getRun('run-failure'))?.phase, TurnRunPhase.failed);
    expect(await repository.getEffect('run-failure', effect.effectId), isNull);
    await repository.startAttempt(
      runId: 'run-failure',
      ownerId: 'owner-1',
      attemptId: 'attempt-2',
    );

    await repository.acquire(
      sessionId: 'session-stale',
      storyLineId: 'line-a',
      runId: 'run-stale',
      ownerId: 'owner-1',
      leaseDuration: const Duration(milliseconds: 1),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(await repository.recoverStaleRuns(), 1);
    expect((await repository.getRun('run-stale'))?.errorCode, 'stale_lease');
  });

  test('event sequence duplicate and gap are fail-closed', () async {
    await repository.acquire(
      sessionId: 'session-1',
      storyLineId: 'line-a',
      runId: 'run-1',
      ownerId: 'owner-1',
    );
    const event = TurnEvent(
      runId: 'run-1',
      attemptId: 'attempt-1',
      sessionId: 'session-1',
      storyLineId: 'line-a',
      sequence: 0,
      baseRevision: TurnRevision(),
      kind: TurnEventKind.attemptStarted,
      semantics: TurnEventSemantics.provisional,
    );
    expect(
        (await repository.appendEvents([event])).single.wasDuplicate, isFalse);
    expect(
        (await repository.appendEvents([event])).single.wasDuplicate, isTrue);
    expect(
      () => repository.appendEvents([
        const TurnEvent(
          runId: 'run-1',
          attemptId: 'attempt-1',
          sessionId: 'session-1',
          storyLineId: 'line-a',
          sequence: 2,
          baseRevision: TurnRevision(),
          kind: TurnEventKind.provisionalToken,
          semantics: TurnEventSemantics.provisional,
        ),
      ]),
      throwsA(isA<TurnEventSequenceException>()),
    );
  });

  test('startup recovery abandons live/stale runs and inert orphan rows',
      () async {
    await repository.acquire(
      sessionId: 'startup-stale',
      storyLineId: 'main',
      runId: 'startup-stale-run',
      ownerId: 'owner',
      leaseDuration: const Duration(minutes: 1),
    );
    await repository.startAttempt(
      runId: 'startup-stale-run',
      ownerId: 'owner',
      attemptId: 'startup-stale-attempt',
    );
    await repository.stageEffect(
      const TurnEffect(
        effectId: 'startup-stale-effect',
        runId: 'startup-stale-run',
        attemptId: 'startup-stale-attempt',
        storyLineId: 'main',
        kind: 'assistant_message',
        fingerprint: 'stale',
      ),
      ownerId: 'owner',
    );
    await db.customStatement(
      "UPDATE turn_runs SET lease_expires_at = 0 WHERE run_id = 'startup-stale-run'",
    );

    await repository.acquire(
      sessionId: 'startup-live',
      storyLineId: 'main',
      runId: 'startup-live-run',
      ownerId: 'owner',
      leaseDuration: const Duration(minutes: 1),
    );
    await repository.startAttempt(
      runId: 'startup-live-run',
      ownerId: 'owner',
      attemptId: 'startup-live-attempt',
    );
    await repository.stageEffect(
      const TurnEffect(
        effectId: 'startup-live-effect',
        runId: 'startup-live-run',
        attemptId: 'startup-live-attempt',
        storyLineId: 'main',
        kind: 'assistant_message',
        fingerprint: 'live',
      ),
      ownerId: 'owner',
    );

    // Deliberately malformed orphan rows model a partial journal write. The
    // recovery sweep makes them inert instead of trying to infer a run.
    await db.customStatement(
      '''INSERT INTO turn_attempts
        (run_id, attempt_id, attempt_number, phase, created_at, updated_at)
        VALUES (?, ?, 1, 'running', 0, 0)''',
      ['missing-run', 'orphan-attempt'],
    );
    await db.customStatement(
      '''INSERT INTO turn_effects
        (run_id, effect_id, attempt_id, story_line_id, kind, fingerprint,
         status, created_at) VALUES (?, ?, ?, ?, ?, ?, 'staged', 0)''',
      [
        'missing-run',
        'orphan-effect',
        'orphan-attempt',
        'main',
        'assistant_message',
        'orphan',
      ],
    );
    await db.customStatement(
      '''INSERT INTO turn_events
        (run_id, sequence, attempt_id, session_id, story_line_id,
         base_session_revision, base_story_revision, kind, semantics,
         created_at) VALUES (?, 0, ?, ?, ?, 0, 0, 'provisionalToken',
         'provisional', 0)''',
      ['missing-run', 'orphan-attempt', 'missing-session', 'main'],
    );

    await Future<void>.delayed(const Duration(milliseconds: 10));
    final report = await repository.recoverOnStartup();
    expect(report.staleRuns, 1);
    expect(report.abandonedRuns, 1);
    expect(report.orphanAttempts, 1);
    expect(report.orphanEffects, 1);
    expect(report.orphanEvents, 1);
    expect((await repository.getRun('startup-stale-run'))?.errorCode,
        'stale_lease');
    expect((await repository.getRun('startup-live-run'))?.errorCode,
        'startup_abandoned');
    expect(
        (await repository.getEffect(
            'startup-stale-run', 'startup-stale-effect'))?['status'],
        'abandoned');
    expect(
        (await repository.getEffect(
            'startup-live-run', 'startup-live-effect'))?['status'],
        'abandoned');
    expect(
      (await db
              .customSelect(
                  "SELECT phase, error_code FROM turn_attempts WHERE run_id = 'missing-run'")
              .getSingle())
          .read<String>('error_code'),
      'orphan_run',
    );
    expect(
      (await db
              .customSelect(
                  "SELECT COUNT(*) AS count FROM turn_events WHERE run_id = 'missing-run'")
              .getSingle())
          .read<int>('count'),
      0,
    );

    // A second process-start sweep is a no-op. In particular it must not
    // keep recounting abandoned rows or turn a diagnostic row into a replay.
    final second = await repository.recoverOnStartup();
    expect(second.changed, isFalse);
    expect(second.staleRuns, 0);
    expect(second.abandonedRuns, 0);
    expect(second.orphanAttempts, 0);
    expect(second.orphanEffects, 0);
    expect(second.orphanEvents, 0);
    expect(await repository.readCommittedEvents('startup-live-run'), isEmpty);
  });

  test('committed event replay filters provisional events and is deduplicated',
      () async {
    final run = await repository.acquire(
      sessionId: 'replay-session',
      storyLineId: 'main',
      runId: 'replay-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
      runId: 'replay-run',
      ownerId: 'owner',
      attemptId: 'replay-attempt',
    );
    await repository.beginCommit(
      runId: 'replay-run',
      ownerId: 'owner',
      attemptId: 'replay-attempt',
    );
    await repository.commit(
      runId: 'replay-run',
      ownerId: 'owner',
      attemptId: 'replay-attempt',
      baseRevision: run.baseRevision,
    );
    const provisional = TurnEvent(
      runId: 'replay-run',
      attemptId: 'replay-attempt',
      sessionId: 'replay-session',
      storyLineId: 'main',
      sequence: 0,
      baseRevision: TurnRevision(),
      kind: TurnEventKind.provisionalToken,
      semantics: TurnEventSemantics.provisional,
    );
    const event = TurnEvent(
      runId: 'replay-run',
      attemptId: 'replay-attempt',
      sessionId: 'replay-session',
      storyLineId: 'main',
      sequence: 1,
      baseRevision: TurnRevision(),
      kind: TurnEventKind.turnCompleted,
      semantics: TurnEventSemantics.committed,
    );
    expect((await repository.appendEvents([provisional])).single.wasDuplicate,
        isFalse);
    expect(
        (await repository.appendEvents([event])).single.wasDuplicate, isFalse);
    expect(
        (await repository.appendEvents([event])).single.wasDuplicate, isTrue);
    final first = await repository.readCommittedEvents('replay-run');
    final second = await repository.readCommittedEvents('replay-run');
    expect(first, hasLength(1));
    expect(second, hasLength(1));
    expect(first.single.sequence, 1);
    expect(first.single.sequence, second.single.sequence);

    // A non-committed run with a committed-looking event is never a replay
    // source, even when the event itself has committed semantics.
    await repository.acquire(
      sessionId: 'replay-abandoned-session',
      storyLineId: 'main',
      runId: 'replay-abandoned-run',
      ownerId: 'owner',
    );
    await repository.appendEvents([
      const TurnEvent(
        runId: 'replay-abandoned-run',
        attemptId: 'missing-attempt',
        sessionId: 'replay-abandoned-session',
        storyLineId: 'main',
        sequence: 0,
        baseRevision: TurnRevision(),
        kind: TurnEventKind.turnCompleted,
        semantics: TurnEventSemantics.committed,
      ),
    ]);
    expect(
        await repository.readCommittedEvents('replay-abandoned-run'), isEmpty);
  });

  test('coordinator wraps legacy generation and emits committed journal events',
      () async {
    const sessionId = 'session-coordinator';
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: sessionId,
          memberIds: const Value('["c1"]'),
        ));
    final coordinator = TurnCoordinator(
      repository: repository,
      ownerId: 'owner-1',
    );
    final results = await handleUser(
      db,
      sessionId: sessionId,
      content: 'hello',
      cards: const {
        'c1': {'name': 'A'}
      },
      defaultProvider: 'mock',
      turnCoordinator: coordinator,
      runId: 'run-coordinator',
      attemptId: 'attempt-coordinator',
    );
    expect(results, hasLength(1));
    final run = await repository.getRun('run-coordinator');
    expect(run?.phase, TurnRunPhase.committed);
    final journal = await repository.readEvents('run-coordinator');
    expect(journal.map((e) => e.kind), contains(TurnEventKind.turnCompleted));
    expect(journal.where((e) => e.kind == TurnEventKind.turnCompleted),
        hasLength(1));
  });

  test('coordinator cancellation closes the run without completion', () async {
    const sessionId = 'session-cancel';
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: sessionId,
          memberIds: const Value('["c1"]'),
        ));
    final cancel = CancelToken()..cancel();
    final result = await TurnCoordinator(
      repository: repository,
      ownerId: 'owner-1',
    ).execute(
      sessionId: sessionId,
      storyLineId: 'main',
      runId: 'run-cancel',
      attemptId: 'attempt-cancel',
      cancelToken: cancel,
      produce: (_) async => const [],
    );
    expect(result.state.phase, TurnRunPhase.cancelled);
    expect(result.events.any((e) => e.kind == TurnEventKind.turnCompleted),
        isFalse);
  });
}
