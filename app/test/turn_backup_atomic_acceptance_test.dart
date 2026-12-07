import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/turn_commit_buffer.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';
import 'support/pre_v29_fixture.dart';

void main() {
  late AppDatabase db;
  late TurnRepository repository;

  setUp(() async {
    await Engine.initForTesting();
    db = Engine.instance.db;
    repository = TurnRepository(db);
  });

  tearDown(Engine.reset);

  test(
      'v2 journal round trip preserves committed rows and replays only durable events',
      () async {
    final api = ApiClient();
    final run = await repository.acquire(
      sessionId: 'roundtrip-session',
      storyLineId: 'main',
      runId: 'roundtrip-committed',
      ownerId: 'owner',
    );
    await repository.startAttempt(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'roundtrip-attempt',
    );
    await repository.stageEffect(
      const TurnEffect(
        effectId: 'roundtrip-effect',
        runId: 'roundtrip-committed',
        attemptId: 'roundtrip-attempt',
        storyLineId: 'main',
        kind: 'assistant_message',
        fingerprint: 'reply:v1',
      ),
      ownerId: 'owner',
    );
    await repository.beginCommit(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'roundtrip-attempt',
    );
    await repository.commit(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'roundtrip-attempt',
      baseRevision: run.baseRevision,
    );
    await repository.appendEvents([
      const TurnEvent(
        runId: 'roundtrip-committed',
        attemptId: 'roundtrip-attempt',
        sessionId: 'roundtrip-session',
        storyLineId: 'main',
        sequence: 0,
        baseRevision: TurnRevision(),
        kind: TurnEventKind.provisionalToken,
        semantics: TurnEventSemantics.provisional,
      ),
      const TurnEvent(
        runId: 'roundtrip-committed',
        attemptId: 'roundtrip-attempt',
        sessionId: 'roundtrip-session',
        storyLineId: 'main',
        sequence: 1,
        baseRevision: TurnRevision(),
        kind: TurnEventKind.effectCommitted,
        semantics: TurnEventSemantics.committed,
      ),
      const TurnEvent(
        runId: 'roundtrip-committed',
        attemptId: 'roundtrip-attempt',
        sessionId: 'roundtrip-session',
        storyLineId: 'main',
        sequence: 2,
        baseRevision: TurnRevision(),
        kind: TurnEventKind.turnCompleted,
        semantics: TurnEventSemantics.committed,
      ),
    ]);

    final backup = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    expect(backup['formatVersion'], 6);
    expect(
      (backup['manifest'] as Map<String, dynamic>)['journalPolicy'],
      'export_all; import_terminal_only; abandon_active',
    );
    for (final table in const [
      'turn_session_revisions',
      'turn_story_revisions',
      'turn_runs',
      'turn_attempts',
      'turn_effects',
      'turn_events',
    ]) {
      expect(backup, contains(table));
    }

    await api.importAll(jsonEncode(backup));
    expect((await repository.getRun('roundtrip-committed'))?.phase,
        TurnRunPhase.committed);
    expect(
      (await repository.getEffect(
          'roundtrip-committed', 'roundtrip-effect'))?['status'],
      'committed',
    );
    final replay = await repository.readCommittedEvents('roundtrip-committed');
    expect(replay.map((event) => event.kind), [
      TurnEventKind.effectCommitted,
      TurnEventKind.turnCompleted,
    ]);
    expect(replay.map((event) => event.sequence), [1, 2]);

    // Re-import is clear-first and therefore must not multiply journal rows.
    await api.importAll(jsonEncode(backup));
    expect(await repository.readEvents('roundtrip-committed'), hasLength(3));
    expect(await repository.readCommittedEvents('roundtrip-committed'),
        hasLength(2));
  });

  test('v1 import clears ghost journal and active/committing runs fail closed',
      () async {
    final api = ApiClient();

    // A v1 payload has no journal keys. The local run is a ghost relative to
    // that backup and must not survive restore.
    await repository.acquire(
      sessionId: 'ghost-session',
      storyLineId: 'main',
      runId: 'ghost-run',
      ownerId: 'owner',
    );
    final oldV1 = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    removeV29SnapshotFields(oldV1);
    oldV1
      ..remove('formatVersion')
      ..remove('physicalSchemaVersion')
      ..remove('effectiveHistoryDigestVersion')
      ..remove('effective_history_scopes')
      ..remove('character_agent_bindings')
      ..remove('character_agent_states')
      ..remove('character_private_summaries')
      ..remove('conversation_public_summaries')
      ..remove('manifest');
    for (final row in (oldV1['conversations'] as List).cast<Map>()) {
      row.remove('strict_model_overrides');
    }
    for (final key in const [
      'turn_session_revisions',
      'turn_story_revisions',
      'turn_runs',
      'turn_attempts',
      'turn_effects',
      'turn_events',
    ]) {
      oldV1.remove(key);
    }

    final active = await repository.acquire(
      sessionId: 'active-session',
      storyLineId: 'branch',
      runId: 'active-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
      runId: active.runId,
      ownerId: 'owner',
      attemptId: 'active-attempt',
    );
    await repository.stageEffect(
      const TurnEffect(
        effectId: 'active-effect',
        runId: 'active-run',
        attemptId: 'active-attempt',
        storyLineId: 'branch',
        kind: 'assistant_message',
        fingerprint: 'active',
      ),
      ownerId: 'owner',
    );
    final committing = await repository.acquire(
      sessionId: 'committing-session',
      storyLineId: 'main',
      runId: 'committing-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
      runId: committing.runId,
      ownerId: 'owner',
      attemptId: 'committing-attempt',
    );
    await repository.stageEffect(
      const TurnEffect(
        effectId: 'committing-effect',
        runId: 'committing-run',
        attemptId: 'committing-attempt',
        storyLineId: 'main',
        kind: 'assistant_message',
        fingerprint: 'committing',
      ),
      ownerId: 'owner',
    );
    await repository.beginCommit(
      runId: committing.runId,
      ownerId: 'owner',
      attemptId: 'committing-attempt',
    );

    // Export the active/committing journal, then restore it. The import policy
    // converts both to failed and abandons staged effects; no run is resumable.
    final journal = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    await api.importAll(jsonEncode(journal));
    for (final runId in const ['active-run', 'committing-run']) {
      final restored = await repository.getRun(runId);
      expect(restored?.phase, TurnRunPhase.failed);
      expect(restored?.errorCode, startsWith('backup_abandoned_'));
      final effect = await repository.getEffect(
        runId,
        runId == 'active-run' ? 'active-effect' : 'committing-effect',
      );
      expect(effect?['status'], 'abandoned');
      expect(await repository.readCommittedEvents(runId), isEmpty);
    }

    await api.importAll(jsonEncode(oldV1));
    expect(await repository.getRun('ghost-run'), isNull);
    expect(
      (await db.customSelect('SELECT COUNT(*) AS n FROM turn_runs').getSingle())
          .read<int>('n'),
      0,
    );
  });

  test('startup recovery is fail-closed and observationally idempotent',
      () async {
    await repository.acquire(
      sessionId: 'stale-session',
      storyLineId: 'main',
      runId: 'stale-run',
      ownerId: 'owner',
      leaseDuration: const Duration(minutes: 1),
    );
    await repository.startAttempt(
      runId: 'stale-run',
      ownerId: 'owner',
      attemptId: 'stale-attempt',
    );
    await repository.stageEffect(
      const TurnEffect(
        effectId: 'stale-effect',
        runId: 'stale-run',
        attemptId: 'stale-attempt',
        storyLineId: 'main',
        kind: 'assistant_message',
        fingerprint: 'stale',
      ),
      ownerId: 'owner',
    );
    await db.customStatement(
      "UPDATE turn_runs SET lease_expires_at = 0 WHERE run_id = 'stale-run'",
    );

    await repository.acquire(
      sessionId: 'live-session',
      storyLineId: 'main',
      runId: 'live-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
      runId: 'live-run',
      ownerId: 'owner',
      attemptId: 'live-attempt',
    );
    await repository.stageEffect(
      const TurnEffect(
        effectId: 'live-effect',
        runId: 'live-run',
        attemptId: 'live-attempt',
        storyLineId: 'main',
        kind: 'assistant_message',
        fingerprint: 'live',
      ),
      ownerId: 'owner',
    );

    // Orphans model a partial journal write; recovery must inert them instead
    // of attempting to infer a run or commit a provider result.
    await db.customStatement(
      '''INSERT INTO turn_attempts
        (run_id, attempt_id, attempt_number, phase, created_at, updated_at)
        VALUES ('missing-run', 'orphan-attempt', 1, 'running', 0, 0)''',
    );
    await db.customStatement(
      '''INSERT INTO turn_effects
        (run_id, effect_id, attempt_id, story_line_id, kind, fingerprint,
         status, created_at) VALUES ('missing-run', 'orphan-effect',
         'orphan-attempt', 'main', 'assistant_message', 'orphan', 'staged', 0)''',
    );
    await db.customStatement(
      '''INSERT INTO turn_events
        (run_id, sequence, attempt_id, session_id, story_line_id,
         base_session_revision, base_story_revision, kind, semantics,
         created_at) VALUES ('missing-run', 0, 'orphan-attempt',
         'missing-session', 'main', 0, 0, 'provisionalToken', 'provisional', 0)''',
    );

    final first = await repository.recoverOnStartup();
    expect(first.changed, isTrue);
    expect(first.staleRuns, 1);
    expect(first.abandonedRuns, 1);
    expect(first.orphanAttempts, 1);
    expect(first.orphanEffects, 1);
    expect(first.orphanEvents, 1);
    expect((await repository.getRun('stale-run'))?.errorCode, 'stale_lease');
    expect(
        (await repository.getRun('live-run'))?.errorCode, 'startup_abandoned');
    expect((await repository.getEffect('stale-run', 'stale-effect'))?['status'],
        'abandoned');
    expect((await repository.getEffect('live-run', 'live-effect'))?['status'],
        'abandoned');

    final second = await repository.recoverOnStartup();
    expect(second.changed, isFalse);
    expect(second.staleRuns, 0);
    expect(second.abandonedRuns, 0);
    expect(second.orphanAttempts, 0);
    expect(second.orphanEffects, 0);
    expect(second.orphanEvents, 0);
    expect(await repository.readCommittedEvents('live-run'), isEmpty);
  });

  test('message buffer and committed journal share one atomic retry boundary',
      () async {
    final run = await repository.acquire(
      sessionId: 'buffer-session',
      storyLineId: 'main',
      runId: 'buffer-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'buffer-attempt',
    );
    await repository.stageEffect(
      const TurnEffect(
        effectId: 'buffer-effect',
        runId: 'buffer-run',
        attemptId: 'buffer-attempt',
        storyLineId: 'main',
        kind: 'assistant_message',
        fingerprint: 'buffer:v1',
      ),
      ownerId: 'owner',
    );
    await repository.beginCommit(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'buffer-attempt',
    );

    final buffer = TurnCommitBuffer(
      sessionId: 'buffer-session',
      storyLineId: 'main',
    )..insertMessage(
        id: 'buffer-message',
        sessionId: 'buffer-session',
        storyLineId: 'main',
        values: MessagesCompanion.insert(
          id: 'buffer-message',
          sessionId: 'buffer-session',
          role: 'assistant',
          content: const Value('buffered reply'),
          storyLineId: const Value('main'),
        ),
      );

    var failOnce = true;
    List<TurnEvent> terminalEvents(
      TurnRevision actual,
      TurnRevision? committed,
    ) {
      if (failOnce) {
        failOnce = false;
        throw StateError('injected terminal event failure');
      }
      expect(committed, isNotNull);
      return const [
        TurnEvent(
          runId: 'buffer-run',
          attemptId: 'buffer-attempt',
          sessionId: 'buffer-session',
          storyLineId: 'main',
          sequence: 0,
          baseRevision: TurnRevision(),
          kind: TurnEventKind.effectCommitted,
          semantics: TurnEventSemantics.committed,
        ),
        TurnEvent(
          runId: 'buffer-run',
          attemptId: 'buffer-attempt',
          sessionId: 'buffer-session',
          storyLineId: 'main',
          sequence: 1,
          baseRevision: TurnRevision(),
          kind: TurnEventKind.turnCompleted,
          semantics: TurnEventSemantics.committed,
        ),
      ];
    }

    await expectLater(
      repository.commit(
        runId: run.runId,
        ownerId: 'owner',
        attemptId: 'buffer-attempt',
        baseRevision: run.baseRevision,
        messageBuffer: buffer,
        buildTerminalEvents: terminalEvents,
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      await (db.select(db.messages)
            ..where((table) => table.id.equals('buffer-message')))
          .get(),
      isEmpty,
    );
    expect((await repository.getRun('buffer-run'))?.phase,
        TurnRunPhase.committing);
    expect(
        (await repository.getEffect('buffer-run', 'buffer-effect'))?['status'],
        'staged');
    expect(await repository.readEvents('buffer-run'), isEmpty);

    final committed = await repository.commit(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'buffer-attempt',
      baseRevision: run.baseRevision,
      messageBuffer: buffer,
      buildTerminalEvents: terminalEvents,
    );
    expect(committed.didCommit, isTrue);
    expect(
        (await repository.getRun('buffer-run'))?.phase, TurnRunPhase.committed);
    expect(
      await (db.select(db.messages)
            ..where((table) => table.id.equals('buffer-message')))
          .get(),
      hasLength(1),
    );
    expect(
        (await repository.getEffect('buffer-run', 'buffer-effect'))?['status'],
        'committed');
    expect(await repository.readCommittedEvents('buffer-run'), hasLength(2));

    // The committed fast path is idempotent and must not duplicate either side.
    await repository.commit(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'buffer-attempt',
      baseRevision: run.baseRevision,
      messageBuffer: buffer,
      buildTerminalEvents: terminalEvents,
    );
    expect(
      await (db.select(db.messages)
            ..where((table) => table.id.equals('buffer-message')))
          .get(),
      hasLength(1),
    );
    expect(await repository.readEvents('buffer-run'), hasLength(2));
  });

  test('scope and terminal state fail closed for a stale committed replay',
      () async {
    final run = await repository.acquire(
      sessionId: 'scope-session',
      storyLineId: 'main',
      runId: 'scope-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'scope-attempt',
    );
    await repository.beginCommit(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'scope-attempt',
    );
    await repository.commit(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'scope-attempt',
      baseRevision: run.baseRevision,
    );
    expect(
      () => repository.appendEvents([
        const TurnEvent(
          runId: 'scope-run',
          attemptId: 'scope-attempt',
          sessionId: 'other-session',
          storyLineId: 'main',
          sequence: 0,
          baseRevision: TurnRevision(),
          kind: TurnEventKind.turnCompleted,
          semantics: TurnEventSemantics.committed,
        ),
      ]),
      throwsA(isA<TurnRepositoryScopeException>()),
    );
    expect(await repository.readCommittedEvents('scope-run'), isEmpty);
  });

  // These tests use SQLite and deterministic repository fixtures. They cannot
  // establish real provider interruption, cross-process write races, or device
  // behavior; those require connected/provider and hardware acceptance tests.
}
