/// Durable adapter for the TurnRun protocol.
///
/// This file is deliberately infrastructure-facing: it knows about Drift's
/// [AppDatabase], while [turn_run_protocol.dart] remains pure Dart.  The
/// journal is small enough to add beside the v13 schema without rewriting the
/// existing message tables.  It provides leases, double-revision CAS,
/// idempotent effects and a strict per-run event sequence.
library turn_repository;

import 'dart:convert';

import 'package:drift/drift.dart';

import 'db/app_database.dart';
import 'db/sqlite_busy_retry.dart';
import 'chat/worldbook_snapshot.dart';
import 'session_contract.dart';
import 'effective_history.dart';
import 'turn_commit_buffer.dart';
import 'turn_model_snapshot.dart';
import 'turn_run_protocol.dart';
import 'turn_snapshot.dart';

enum TurnRepositoryEventStatus { inserted, duplicate }

class TurnRepositoryEventResult {
  final TurnRepositoryEventStatus status;
  final TurnEvent event;

  const TurnRepositoryEventResult({required this.status, required this.event});

  bool get wasDuplicate => status == TurnRepositoryEventStatus.duplicate;
}

class TurnRepositoryException implements Exception {
  final String message;

  const TurnRepositoryException(this.message);

  @override
  String toString() => 'TurnRepositoryException: $message';
}

class TurnLeaseConflictException extends TurnRepositoryException {
  const TurnLeaseConflictException(super.message);
}

class TurnStaleRunException extends TurnRepositoryException {
  const TurnStaleRunException(super.message);
}

class TurnRepositoryScopeException extends TurnRepositoryException {
  const TurnRepositoryScopeException(super.message);
}

class TurnEventSequenceException extends TurnRepositoryException {
  const TurnEventSequenceException(super.message);
}

/// Builds terminal journal events while the repository CAS transaction is
/// still open.  [committedRevision] is null for a revision conflict.
typedef TurnCommitEventBuilder = List<TurnEvent> Function(
  TurnRevision actualRevision,
  TurnRevision? committedRevision,
);

/// Result of the one-shot process-start journal sweep.
///
/// The sweep is deliberately conservative: a run that was not terminal when
/// the process went away is marked failed/abandoned and is never resumed. The
/// counters make a startup log actionable without exposing provisional events
/// to the UI as if they had committed.
class TurnRecoveryReport {
  final int staleRuns;
  final int abandonedRuns;
  final int orphanAttempts;
  final int orphanEffects;
  final int orphanEvents;

  const TurnRecoveryReport({
    this.staleRuns = 0,
    this.abandonedRuns = 0,
    this.orphanAttempts = 0,
    this.orphanEffects = 0,
    this.orphanEvents = 0,
  });

  bool get changed =>
      staleRuns > 0 ||
      abandonedRuns > 0 ||
      orphanAttempts > 0 ||
      orphanEffects > 0 ||
      orphanEvents > 0;

  @override
  String toString() => 'TurnRecoveryReport(staleRuns: $staleRuns, '
      'abandonedRuns: $abandonedRuns, orphanAttempts: $orphanAttempts, '
      'orphanEffects: $orphanEffects, orphanEvents: $orphanEvents)';
}

/// A persisted run, including the immutable scope and acquire-time revisions.
class TurnRunRecord {
  final String runId;
  final String sessionId;
  final String storyLineId;
  final String ownerId;
  final TurnRevision baseRevision;
  final TurnRunPhase phase;
  final String? activeAttemptId;
  final int leaseExpiresAt;
  final TurnRevision? committedRevision;
  final String? errorCode;

  const TurnRunRecord({
    required this.runId,
    required this.sessionId,
    required this.storyLineId,
    required this.ownerId,
    required this.baseRevision,
    required this.phase,
    required this.activeAttemptId,
    required this.leaseExpiresAt,
    required this.committedRevision,
    required this.errorCode,
  });

  bool leaseValid([int? now]) => leaseExpiresAt > (now ?? _now());

  bool get isTerminal => phase.isTerminal;
}

class TurnRepository {
  final AppDatabase db;
  final int Function()? nowMillis;

  const TurnRepository(this.db, {this.nowMillis});

  int _now() => nowMillis?.call() ?? DateTime.now().millisecondsSinceEpoch;

  /// Atomically captures the current `{session, storyLine}` revisions and
  /// obtains the one active lease allowed for a session.
  Future<TurnRunRecord> acquire({
    required String sessionId,
    required String storyLineId,
    required String runId,
    required String ownerId,
    Duration leaseDuration = const Duration(minutes: 2),
  }) async {
    _requireId(sessionId, 'sessionId');
    _requireId(storyLineId, 'storyLineId');
    _requireId(runId, 'runId');
    _requireId(ownerId, 'ownerId');
    if (leaseDuration <= Duration.zero) {
      throw ArgumentError.value(leaseDuration, 'leaseDuration');
    }

    return runSqliteWriteTransaction(db, () async {
      await _ensureRevisionRows(sessionId, storyLineId);
      final now = _now();
      await _markStaleInTransaction(sessionId, now);

      final existing = await _readRun(runId);
      if (existing != null) {
        if (existing.sessionId != sessionId ||
            existing.storyLineId != storyLineId ||
            existing.ownerId != ownerId) {
          throw TurnRepositoryScopeException(
            'run $runId is bound to another owner or scope',
          );
        }
        if (existing.isTerminal) {
          throw TurnLeaseConflictException(
            'run $runId is already terminal (${existing.phase.name})',
          );
        }
        if (_abandonedRunErrors.contains(existing.errorCode)) {
          throw TurnStaleRunException(
              'run $runId was abandoned and requires a new run id');
        }
        if (existing.phase != TurnRunPhase.created &&
            existing.phase != TurnRunPhase.failed) {
          throw TurnLeaseConflictException(
              'run $runId already has active work');
        }
        await db.customStatement(
          'UPDATE turn_runs SET lease_expires_at = ?, updated_at = ? '
          'WHERE run_id = ?',
          _args([
            Variable.withInt(now + leaseDuration.inMilliseconds),
            Variable.withInt(now),
            Variable.withString(runId),
          ]),
        );
        return (await _readRun(runId))!;
      }

      final active = await _readActiveSessionRun(sessionId);
      if (active != null) {
        throw TurnLeaseConflictException(
          'session $sessionId already has active run $active',
        );
      }
      final revision = await _readRevision(sessionId, storyLineId);
      try {
        await db.customStatement(
          '''INSERT INTO turn_runs (
            run_id, session_id, story_line_id, owner_id,
            base_session_revision, base_story_revision, phase,
            active_attempt_id, lease_expires_at, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, 'created', NULL, ?, ?, ?)''',
          _args([
            Variable.withString(runId),
            Variable.withString(sessionId),
            Variable.withString(storyLineId),
            Variable.withString(ownerId),
            Variable.withInt(revision.session),
            Variable.withInt(revision.storyLine),
            Variable.withInt(now + leaseDuration.inMilliseconds),
            Variable.withInt(now),
            Variable.withInt(now),
          ]),
        );
      } on Object catch (error) {
        if (isSqliteBusyException(error)) rethrow;
        // A second caller may win the unique active-session race between the
        // read above and INSERT.  Keep that failure explicit and retryable.
        throw TurnLeaseConflictException(
            'could not acquire session lease: $error');
      }
      return (await _readRun(runId))!;
    });
  }

  /// Starts a new attempt.  The run identity is retained across retries.
  Future<TurnRunRecord> startAttempt({
    required String runId,
    required String ownerId,
    required String attemptId,
    Duration leaseDuration = const Duration(minutes: 2),
    bool reuseStagedEffects = false,
  }) async {
    _requireId(runId, 'runId');
    _requireId(ownerId, 'ownerId');
    _requireId(attemptId, 'attemptId');
    return runSqliteWriteTransaction(db, () async {
      await _reserveRunWriter(runId);
      final now = _now();
      final run = await _readRun(runId);
      _requireOwner(run, runId, ownerId);
      if (run!.phase.isTerminal) {
        throw TurnRepositoryException('run $runId is terminal');
      }
      if (!run.leaseValid(now)) {
        await _markStaleRun(runId, now);
        throw TurnStaleRunException('run $runId lease expired');
      }
      if (run.phase != TurnRunPhase.created &&
          run.phase != TurnRunPhase.failed) {
        throw TurnRepositoryException(
          'run $runId cannot start attempt from ${run.phase.name}',
        );
      }
      if (run.phase == TurnRunPhase.failed && run.errorCode == 'stale_lease') {
        throw TurnStaleRunException('run $runId was recovered as stale');
      }
      if (_abandonedRunErrors.contains(run.errorCode)) {
        throw TurnStaleRunException(
            'run $runId was abandoned and requires a new run id');
      }
      // A failed commit may deliberately retain staged effect keys so the
      // same attempt can retry the short transaction.  Once the caller starts
      // a *new* attempt, however, a fresh producer/buffer must not inherit
      // those keys implicitly: doing so would mark effects from the failed
      // producer committed alongside the new producer's messages.  Retain
      // only when the caller explicitly opts into exact-key replay.
      if (run.phase == TurnRunPhase.failed && !reuseStagedEffects) {
        await db.customStatement(
          'DELETE FROM turn_effects WHERE run_id = ? AND status IN (\'staged\', \'abandoned\')',
          _args([Variable.withString(runId)]),
        );
      }
      final existingAttempt = await _readAttempt(runId, attemptId);
      if (existingAttempt != null) {
        if (existingAttempt.read<String>('phase') == 'running') return run;
        throw TurnRepositoryException('attempt $attemptId is already used');
      }
      final count = await _attemptCount(runId);
      await db.customStatement(
        '''INSERT INTO turn_attempts
          (run_id, attempt_id, attempt_number, phase, created_at, updated_at)
          VALUES (?, ?, ?, 'running', ?, ?)''',
        _args([
          Variable.withString(runId),
          Variable.withString(attemptId),
          Variable.withInt(count + 1),
          Variable.withInt(now),
          Variable.withInt(now),
        ]),
      );
      await db.customStatement(
        'UPDATE turn_runs SET phase = \'running\', active_attempt_id = ?, '
        'lease_expires_at = ?, updated_at = ?, error_code = NULL WHERE run_id = ?',
        _args([
          Variable.withString(attemptId),
          Variable.withInt(now + leaseDuration.inMilliseconds),
          Variable.withInt(now),
          Variable.withString(runId),
        ]),
      );
      if (reuseStagedEffects) {
        // Exact-buffer replay is explicit. Only still-staged keys may be
        // claimed by the new attempt; abandoned effects are never revived.
        await db.customStatement(
          'UPDATE turn_effects SET attempt_id = ? WHERE run_id = ? AND status = \'staged\'',
          _args([Variable.withString(attemptId), Variable.withString(runId)]),
        );
      }
      return (await _readRun(runId))!;
    });
  }

  Future<TurnEffectStageResult> stageEffect(
    TurnEffect effect, {
    required String ownerId,
  }) async {
    _requireId(ownerId, 'ownerId');
    return runSqliteWriteTransaction(db, () async {
      await _reserveRunWriter(effect.runId);
      final now = _now();
      final run = await _readRun(effect.runId);
      _validateRunScope(run, effect.runId, effect.storyLineId);
      _requireOwner(run, effect.runId, ownerId);
      if (!run!.leaseValid(now)) {
        await _markStaleRun(effect.runId, now);
        throw TurnStaleRunException('run ${effect.runId} lease expired');
      }
      if (run.phase != TurnRunPhase.running ||
          run.activeAttemptId != effect.attemptId) {
        throw TurnRepositoryException(
          'effect ${effect.effectId} does not belong to active attempt',
        );
      }
      final existing = await _readEffect(effect.runId, effect.effectId);
      if (existing != null) {
        if (existing['story_line_id'] != effect.storyLineId ||
            existing['kind'] != effect.kind ||
            existing['fingerprint'] != effect.fingerprint) {
          throw TurnDuplicateEffectException(
            'effect ${effect.effectId} was reused with different content',
          );
        }
        if (existing['status'] != 'staged' ||
            existing['attempt_id'] != effect.attemptId) {
          throw TurnRepositoryException(
              'effect ${effect.effectId} is not staged for this attempt');
        }
        return TurnEffectStageResult(
          status: TurnEffectStageStatus.duplicate,
          effect: effect,
        );
      }
      await db.customStatement(
        '''INSERT INTO turn_effects
          (run_id, effect_id, attempt_id, story_line_id, kind, fingerprint,
           status, created_at)
          VALUES (?, ?, ?, ?, ?, ?, 'staged', ?)''',
        _args([
          Variable.withString(effect.runId),
          Variable.withString(effect.effectId),
          Variable.withString(effect.attemptId),
          Variable.withString(effect.storyLineId),
          Variable.withString(effect.kind),
          Variable.withString(effect.fingerprint),
          Variable.withInt(now),
        ]),
      );
      return TurnEffectStageResult(
        status: TurnEffectStageStatus.staged,
        effect: effect,
      );
    });
  }

  Future<void> beginCommit({
    required String runId,
    required String ownerId,
    required String attemptId,
  }) async {
    await runSqliteWriteTransaction(db, () async {
      await _reserveRunWriter(runId);
      final now = _now();
      final run = await _readRun(runId);
      _requireOwner(run, runId, ownerId);
      if (run!.activeAttemptId != attemptId ||
          run.phase != TurnRunPhase.running) {
        throw TurnRepositoryException(
            'run $runId is not running attempt $attemptId');
      }
      if (!run.leaseValid(now)) {
        throw TurnStaleRunException('run $runId lease expired');
      }
      await db.customStatement(
        'UPDATE turn_runs SET phase = \'committing\', updated_at = ? '
        'WHERE run_id = ? AND owner_id = ? AND active_attempt_id = ? '
        'AND phase = \'running\'',
        _args([
          Variable.withInt(now),
          Variable.withString(runId),
          Variable.withString(ownerId),
          Variable.withString(attemptId),
        ]),
      );
      await db.customStatement(
        'UPDATE turn_attempts SET phase = \'committing\', updated_at = ? '
        'WHERE run_id = ? AND attempt_id = ?',
        _args([
          Variable.withInt(now),
          Variable.withString(runId),
          Variable.withString(attemptId),
        ]),
      );
    });
  }

  /// Extends only a still-running, unexpired attempt of this exact owner.
  /// The transaction is short; provider work never runs inside it.
  Future<void> renewLease({
    required String runId,
    required String ownerId,
    required String attemptId,
    Duration leaseDuration = const Duration(minutes: 2),
  }) async {
    if (leaseDuration <= Duration.zero) {
      throw ArgumentError.value(leaseDuration, 'leaseDuration');
    }
    await runSqliteWriteTransaction(db, () async {
      await _reserveRunWriter(runId);
      final now = _now();
      final changed = await db.customUpdate(
        '''UPDATE turn_runs SET lease_expires_at =
             MAX(lease_expires_at, ?), updated_at = ?
           WHERE run_id = ? AND owner_id = ? AND active_attempt_id = ?
             AND phase = 'running' AND lease_expires_at > ?
             AND error_code IS NULL
             AND EXISTS (SELECT 1 FROM turn_attempts
               WHERE turn_attempts.run_id = turn_runs.run_id
                 AND turn_attempts.attempt_id = ?
                 AND turn_attempts.phase = 'running')''',
        variables: [
          Variable.withInt(now + leaseDuration.inMilliseconds),
          Variable.withInt(now),
          Variable.withString(runId),
          Variable.withString(ownerId),
          Variable.withString(attemptId),
          Variable.withInt(now),
          Variable.withString(attemptId),
        ],
      );
      if (changed != 1) {
        throw TurnStaleRunException(
            'lease ownership lost for $runId/$attemptId');
      }
    });
  }

  /// Applies the short CAS transaction.  Effects are marked committed and
  /// both revisions advance together.  Repeating a successful call is a
  /// no-op that returns the original committed revision.
  Future<TurnCommitResult> commit({
    required String runId,
    required String ownerId,
    required String attemptId,
    required TurnRevision baseRevision,
    TurnCommitBuffer? messageBuffer,
    TurnCommitEventBuilder? buildTerminalEvents,
    void Function()? onTransactionStart,
  }) async {
    _requireId(runId, 'runId');
    var notifiedStart = false;
    return runSqliteWriteTransaction(db, () async {
      // Native SQLite starts deferred transactions. Reserve its writer before
      // reading the CAS/read set so a competing connection cannot turn this
      // snapshot into SQLITE_BUSY_SNAPSHOT at the first business write.
      await _reserveRunWriter(runId);
      if (!notifiedStart) {
        notifiedStart = true;
        onTransactionStart?.call();
      }
      final now = _now();
      final run = await _readRun(runId);
      _requireOwner(run, runId, ownerId);
      // Validate the buffer before the committed fast path and before any
      // journal/revision/message write.  A committed replay with a stale or
      // cross-scope buffer must fail closed rather than returning success and
      // making the caller believe that those mutations belonged to this run.
      if (messageBuffer != null &&
          (messageBuffer.sessionId != run!.sessionId ||
              messageBuffer.storyLineId != run.storyLineId)) {
        throw const TurnRepositoryScopeException(
            'message buffer is outside run scope');
      }
      final businessPatch = messageBuffer?.businessPatch;
      final modelSnapshot = messageBuffer?.modelSnapshot;
      if (run!.phase != TurnRunPhase.committed) {
        final businessEffects = await db.customSelect(
          'SELECT effect_id FROM turn_effects WHERE run_id = ? '
          'AND kind = \'turn_business_state\' AND status = \'staged\'',
          variables: [Variable.withString(runId)],
        ).get();
        if (businessEffects.isNotEmpty &&
            (businessPatch == null ||
                businessEffects.length != 1 ||
                businessEffects.single.read<String>('effect_id') !=
                    businessPatch.effectId)) {
          throw const TurnRepositoryScopeException(
              'staged business effect requires its full frozen patch');
        }
      }
      if (businessPatch != null) {
        if (businessPatch.baseRevision != run.baseRevision) {
          throw const TurnRepositoryScopeException(
              'business snapshot revision does not match acquired run');
        }
        final staged = await _readEffect(runId, businessPatch.effectId);
        if (staged == null ||
            staged['kind'] != 'turn_business_state' ||
            staged['fingerprint'] != businessPatch.fingerprint) {
          throw const TurnRepositoryScopeException(
              'business patch does not match the staged effect');
        }
      }
      if (run.phase == TurnRunPhase.committed &&
          run.committedRevision != null) {
        return TurnCommitResult.committed(
          revision: run.committedRevision!,
          effectIds: await _effectIds(runId),
        );
      }
      if (run.phase == TurnRunPhase.conflicted) {
        final actual = await _readRevision(run.sessionId, run.storyLineId);
        return TurnCommitResult.revisionConflict(TurnRevisionConflict(
          runId: runId,
          expected: baseRevision,
          actual: actual,
        ));
      }
      if (run.phase != TurnRunPhase.committing ||
          run.activeAttemptId != attemptId) {
        throw TurnRepositoryException(
            'run $runId is not committing attempt $attemptId');
      }
      if (run.baseRevision != baseRevision) {
        throw TurnRepositoryScopeException(
            'base revision does not match run $runId');
      }
      if (!run.leaseValid(now)) {
        await _markStaleRun(runId, now);
        throw TurnStaleRunException('run $runId lease expired');
      }
      final strictAgent = messageBuffer?.strictAgent;
      if (strictAgent != null &&
          (strictAgent.sessionId != run.sessionId ||
              strictAgent.storyLineId != run.storyLineId ||
              businessPatch == null)) {
        throw const TurnRepositoryScopeException(
            'strict admission requires a frozen business patch in the run scope');
      }
      await strictAgent?.revalidate(db);
      if (strictAgent == null && businessPatch != null) {
        await requireLegacyGenerationWriter(db, run.sessionId, allowMissing: true);
      }
      if (modelSnapshot != null) {
        final expected = businessPatch?.preparedWorldbookEvidence;
        if (expected == null) {
          throw const StrictAgentGateException(
              'strict_worldbook_evidence_unavailable', '原回合缺少持久世界书证据，无法提交。');
        }
        await requireWorldbookEvidence(
            expected: expected,
            modelDigest: modelSnapshot['snapshot_digest'] as String,
            scannerState: businessPatch!.preparedWorldbookScannerState,
            preparedRunId: runId,
            preparedAttemptId: attemptId);
      }
      if (modelSnapshot != null) {
        final journal = await readModelOperation(run.sessionId, run.storyLineId,
            modelSnapshot['operation_id'] as String);
        if (journal == null ||
            journal.committedRunId != null ||
            journal.preparedRunId != runId ||
            journal.preparedAttemptId != attemptId ||
            !_sameModelReference(
                turnModelSnapshotReference(journal.snapshot), modelSnapshot) ||
            buildTerminalEvents == null) {
          throw const TurnRepositoryScopeException(
              'model operation cannot be committed');
        }
      }
      final actual = await _readRevision(run.sessionId, run.storyLineId);
      if (actual != baseRevision) {
        await _setRunTerminal(
          runId: runId,
          phase: TurnRunPhase.conflicted,
          attemptId: attemptId,
          errorCode: 'revision_conflict',
          now: now,
        );
        if (buildTerminalEvents != null) {
          await _appendEventsInTransaction(
            buildTerminalEvents(actual, null),
          );
        }
        return TurnCommitResult.revisionConflict(TurnRevisionConflict(
          runId: runId,
          expected: baseRevision,
          actual: actual,
        ));
      }
      final historyBefore = await captureEffectiveHistoryState(
          db, run.sessionId, run.storyLineId);
      final invalidEffects = await db.customSelect(
        'SELECT effect_id FROM turn_effects WHERE run_id = ? AND '
        '(status != \'staged\' OR attempt_id != ?)',
        variables: [Variable.withString(runId), Variable.withString(attemptId)],
      ).get();
      if (invalidEffects.isNotEmpty) {
        throw const TurnRepositoryScopeException(
            'abandoned or unclaimed effects cannot be committed');
      }
      // The buffer applies its message-only adapter or its entire business
      // patch after CAS. Snapshot/input guards and all business rows belong
      // to the same transaction as revisions and terminal journal events.
      await messageBuffer?.apply(db);
      final historyAfter = await finalizeEffectiveHistoryMutation(
          db, run.sessionId, run.storyLineId, historyBefore);
      final committed = TurnRevision(
        session: actual.session + 1,
        storyLine: historyAfter.revision,
      );
      await businessPatch?.advanceCommittedAgentStates(
          db, historyAfter, strictAgent);
      await db.customStatement(
        'UPDATE turn_effects SET status = \'committed\' WHERE run_id = ? '
        'AND attempt_id = ? AND status = \'staged\'',
        _args([Variable.withString(runId), Variable.withString(attemptId)]),
      );
      await db.customStatement(
        'UPDATE turn_session_revisions SET revision = ? WHERE session_id = ?',
        _args([
          Variable.withInt(committed.session),
          Variable.withString(run.sessionId),
        ]),
      );
      await businessPatch?.applyCommittedDerivedMemory(db, committed.storyLine);
      await businessPatch?.rebindCommittedSummaries(db, committed.storyLine);
      await db.customStatement(
        '''UPDATE turn_runs SET phase = 'committed', active_attempt_id = NULL,
          committed_session_revision = ?, committed_story_revision = ?,
          lease_expires_at = ?, updated_at = ?, error_code = NULL
          WHERE run_id = ?''',
        _args([
          Variable.withInt(committed.session),
          Variable.withInt(committed.storyLine),
          Variable.withInt(now),
          Variable.withInt(now),
          Variable.withString(runId),
        ]),
      );
      await db.customStatement(
        'UPDATE turn_attempts SET phase = \'committed\', updated_at = ? '
        'WHERE run_id = ? AND attempt_id = ?',
        _args([
          Variable.withInt(now),
          Variable.withString(runId),
          Variable.withString(attemptId),
        ]),
      );
      if (buildTerminalEvents != null) {
        final terminal = buildTerminalEvents(actual, committed).toList();
        if (modelSnapshot != null) {
          final references = terminal
              .where((event) =>
                  event.kind == TurnEventKind.turnModelSnapshotCommitted)
              .toList();
          if (references.length != 1 ||
              references.single.runId != runId ||
              references.single.attemptId != attemptId ||
              canonicalJson(references.single.payload) !=
                  canonicalJson(modelSnapshot)) {
            throw const TurnRepositoryScopeException(
                'missing committed model operation reference');
          }
        }
        await _appendEventsInTransaction(terminal);
      }
      return TurnCommitResult.committed(
        revision: committed,
        effectIds: await _effectIds(runId),
      );
    });
  }

  Future<
          ({
            Map<String, dynamic> snapshot,
            String preparedRunId,
            String preparedAttemptId,
            String? committedRunId,
          })?>
      readModelOperation(
          String sessionId, String storyLineId, String operationId) async {
    final rows = await db.customSelect(
      '''SELECT run_id, attempt_id, kind, semantics, payload_json,
                base_session_revision, base_story_revision
         FROM turn_events
         WHERE session_id = ? AND story_line_id = ?
           AND kind IN (?, ?, ?) AND json_extract(payload_json, '\$.operation_id') = ?
         ORDER BY rowid ASC''',
      variables: [
        Variable.withString(sessionId),
        Variable.withString(storyLineId),
        Variable.withString(turnModelSnapshotKind),
        Variable.withString(turnModelSnapshotAttemptKind),
        Variable.withString(turnModelSnapshotCommittedKind),
        Variable.withString(operationId),
      ],
    ).get();
    if (rows.isEmpty) return null;
    final originals = rows
        .where((row) => row.read<String>('kind') == turnModelSnapshotKind)
        .toList();
    if (originals.length != 1) {
      throw const TurnRepositoryScopeException(
          'model operation must have one original snapshot');
    }
    final original = originals.single;
    final snapshot =
        decodeTurnModelSnapshot(original.read<String>('payload_json'));
    final reference = turnModelSnapshotReference(snapshot);
    if (snapshot['session_id'] != sessionId ||
        snapshot['story_line_id'] != storyLineId ||
        snapshot['base_session_revision'] !=
            original.read<int>('base_session_revision') ||
        snapshot['base_story_revision'] !=
            original.read<int>('base_story_revision') ||
        original.read<String>('semantics') != 'provisional') {
      throw const TurnRepositoryScopeException(
          'model operation scope does not match its journal');
    }
    final preparations = <(String, String)>{_journalAttempt(original)};
    (String, String)? committed;
    var latest = _journalAttempt(original);
    for (final row in rows) {
      final kind = row.read<String>('kind');
      if (kind == turnModelSnapshotKind) continue;
      final linked =
          decodeTurnModelSnapshotReference(row.read<String>('payload_json'));
      if (!_sameModelReference(reference, linked)) {
        throw const TurnRepositoryScopeException(
            'conflicting model operation reference');
      }
      final attempt = _journalAttempt(row);
      if (kind == turnModelSnapshotAttemptKind) {
        if (!preparations.add(attempt) ||
            row.read<String>('semantics') != 'provisional') {
          throw const TurnRepositoryScopeException(
              'duplicate model operation preparation');
        }
        latest = attempt;
      } else {
        if (committed != null || row.read<String>('semantics') != 'committed') {
          throw const TurnRepositoryScopeException(
              'duplicate model operation commitment');
        }
        committed = attempt;
      }
    }
    // Every historical preparation remains part of the original proof, not
    // just the latest retry. A forged original attempt must not be hidden by
    // a valid later attempt reference.
    for (final preparation in preparations) {
      final run = await _readRun(preparation.$1);
      final attempt = await _readAttempt(preparation.$1, preparation.$2);
      if (run == null ||
          attempt == null ||
          run.sessionId != sessionId ||
          run.storyLineId != storyLineId ||
          run.baseRevision.session != snapshot['base_session_revision'] ||
          run.baseRevision.storyLine != snapshot['base_story_revision']) {
        throw const TurnRepositoryScopeException(
            'model preparation has no matching run and attempt');
      }
    }
    if (committed != null && !preparations.contains(committed)) {
      throw const TurnRepositoryScopeException(
          'model operation commitment has no preparation');
    }
    if (committed != null) {
      final run = await _readRun(committed.$1);
      final attempt = await _readAttempt(committed.$1, committed.$2);
      if (run?.phase != TurnRunPhase.committed ||
          attempt?.read<String>('phase') != 'committed') {
        throw const TurnRepositoryScopeException(
            'model operation reference has no committed run and attempt');
      }
    }
    return (
      snapshot: snapshot,
      preparedRunId: latest.$1,
      preparedAttemptId: latest.$2,
      committedRunId: committed?.$1
    );
  }

  /// Read actual durable recovery evidence at each strict admission gate.
  /// A self-digest is insufficient: the row must still be the prepared row,
  /// and its material/scan must match the original model journal and attempt.
  /// Call inside the admission read transaction or the reserved commit writer.
  Future<(String, String)> requireWorldbookEvidence({
    required GenerationWorldbookSnapshot expected,
    required String modelDigest,
    required String? scannerState,
    String? preparedRunId,
    String? preparedAttemptId,
  }) async {
    try {
      final actual = await (db.select(db.generationWorldbookSnapshots)
            ..where((t) => t.operationId.equals(expected.operationId)))
          .getSingleOrNull();
      if (actual == null || actual != expected) {
        throw const WorldbookSnapshotException();
      }
      final session = await (db.select(db.conversations)
            ..where((t) => t.id.equals(expected.sessionId)))
          .getSingle();
      final snapshot = await TurnWorldbookSnapshot.recover(db,
          sessionId: session.id,
          storyLineId: expected.storyLineId,
          expectedNovelId: session.novelId,
          expectedBindings: activeBindings(session),
          operationId: expected.operationId);
      final journal = await readModelOperation(
          expected.sessionId, expected.storyLineId, expected.operationId);
      if (journal == null ||
          journal.committedRunId != null ||
          turnSnapshotDigest(journal.snapshot) != modelDigest ||
          (preparedRunId != null && journal.preparedRunId != preparedRunId) ||
          (preparedAttemptId != null &&
              journal.preparedAttemptId != preparedAttemptId) ||
          journal.snapshot['worldbook_source_digest'] !=
              strictWorldbookSourceDigest(
                  snapshot.buildScope(), scannerState) ||
          journal.snapshot['worldbook_scan_digest'] !=
              strictWorldbookScanDigest(snapshot)) {
        throw const WorldbookSnapshotException();
      }
      final run = await _readRun(journal.preparedRunId);
      final attempt =
          await _readAttempt(journal.preparedRunId, journal.preparedAttemptId);
      if (run == null ||
          attempt == null ||
          run.sessionId != expected.sessionId ||
          run.storyLineId != expected.storyLineId ||
          run.activeAttemptId != journal.preparedAttemptId ||
          (run.phase != TurnRunPhase.running &&
              run.phase != TurnRunPhase.committing) ||
          !run.leaseValid(_now())) {
        throw const WorldbookSnapshotException();
      }
      return (journal.preparedRunId, journal.preparedAttemptId);
    } catch (_) {
      // Fail with a strict gate error so staged effects are discarded as well
      // as rolling back messages, memory, revisions and committed receipts.
      throw const StrictAgentGateException(
          'strict_worldbook_evidence_unavailable',
          '原回合的持久世界书证据已缺失或变化，请核对后重新发送。');
    }
  }

  Future<void> prepareModelOperation({
    required String ownerId,
    required List<TurnEvent> events,
    required String? retryRunId,
    required Future<void> Function() revalidate,
  }) async {
    final event = events.last;
    await runSqliteWriteTransaction(db, () async {
      await _reserveRunWriter(event.runId);
      final run = await _readRun(event.runId);
      _requireOwner(run, event.runId, ownerId);
      if (run!.phase != TurnRunPhase.running ||
          !run.leaseValid(_now()) ||
          run.activeAttemptId != event.attemptId) {
        throw const TurnStaleRunException(
            'model operation has no active attempt');
      }
      final raw = jsonEncode(event.payload);
      final snapshot = retryRunId == null
          ? decodeTurnModelSnapshot(raw)
          : decodeTurnModelSnapshotReference(raw);
      final operationId = snapshot['operation_id'] as String;
      final journal =
          await readModelOperation(run.sessionId, run.storyLineId, operationId);
      if (retryRunId == null) {
        if (event.kind != TurnEventKind.turnModelSnapshot ||
            journal != null ||
            snapshot['base_session_revision'] != run.baseRevision.session ||
            snapshot['base_story_revision'] != run.baseRevision.storyLine) {
          throw const TurnRepositoryScopeException(
              'conflicting original model operation');
        }
      } else {
        final previous = await _readRun(retryRunId);
        if (event.kind != TurnEventKind.turnModelSnapshotAttempt ||
            journal == null ||
            journal.committedRunId != null ||
            journal.preparedRunId != retryRunId ||
            (previous?.phase != TurnRunPhase.failed &&
                previous?.phase != TurnRunPhase.conflicted) ||
            _abandonedRunErrors.contains(previous?.errorCode) ||
            !_sameModelReference(
                turnModelSnapshotReference(journal.snapshot), snapshot)) {
          throw const TurnRepositoryScopeException(
              'model operation is unavailable for retry');
        }
      }
      if (snapshot['session_id'] != run.sessionId ||
          snapshot['story_line_id'] != run.storyLineId) {
        throw const TurnRepositoryScopeException(
            'model operation is outside its run scope');
      }
      await revalidate();
      await _appendEventsInTransaction(events, allowModelPreparation: true);
    });
  }

  static (String, String) _journalAttempt(QueryRow row) =>
      (row.read<String>('run_id'), row.read<String>('attempt_id'));

  static bool _sameModelReference(
          Map<String, dynamic> a, Map<String, dynamic> b) =>
      canonicalJson(a) == canonicalJson(b);

  Future<void> markFailed({
    required String runId,
    required String ownerId,
    required String attemptId,
    required String errorCode,
    bool retainStagedEffects = false,
  }) async {
    await runSqliteWriteTransaction(db, () async {
      await _reserveRunWriter(runId);
      final run = await _readRun(runId);
      _requireOwner(run, runId, ownerId);
      if (run!.activeAttemptId != attemptId || run.phase.isTerminal) return;
      await _setRunTerminal(
        runId: runId,
        phase: TurnRunPhase.failed,
        attemptId: attemptId,
        errorCode: errorCode,
        now: _now(),
      );
      if (!retainStagedEffects) {
        await db.customStatement(
          'DELETE FROM turn_effects WHERE run_id = ? AND status = \'staged\'',
          _args([Variable.withString(runId)]),
        );
      }
    });
  }

  Future<void> markCancelled({
    required String runId,
    required String ownerId,
    required String attemptId,
  }) async {
    await runSqliteWriteTransaction(db, () async {
      await _reserveRunWriter(runId);
      final run = await _readRun(runId);
      _requireOwner(run, runId, ownerId);
      if (run!.phase.isTerminal) return;
      if (run.activeAttemptId != attemptId) {
        throw TurnRepositoryException(
            'attempt $attemptId is not active for $runId');
      }
      await _setRunTerminal(
        runId: runId,
        phase: TurnRunPhase.cancelled,
        attemptId: attemptId,
        errorCode: null,
        now: _now(),
      );
      await db.customStatement(
        'DELETE FROM turn_effects WHERE run_id = ? AND status = \'staged\'',
        _args([Variable.withString(runId)]),
      );
    });
  }

  /// Marks expired non-terminal runs failed.  It never commits their effects.
  Future<int> recoverStaleRuns({String? sessionId}) async {
    return runSqliteWriteTransaction(db, () async {
      await db.customStatement("UPDATE turn_runs SET updated_at = updated_at "
          "WHERE phase IN ('created','running','cancelling','committing')");
      final now = _now();
      if (sessionId == null) {
        final rows = await db.customSelect(
          "SELECT run_id FROM turn_runs WHERE phase IN ('created','running','cancelling','committing') AND lease_expires_at <= ?",
          variables: [Variable.withInt(now)],
        ).get();
        for (final row in rows) {
          await _markStaleRun(row.read<String>('run_id'), now);
        }
        return rows.length;
      }
      final rows = await db.customSelect(
        "SELECT run_id FROM turn_runs WHERE session_id = ? AND phase IN ('created','running','cancelling','committing') AND lease_expires_at <= ?",
        variables: [Variable.withString(sessionId), Variable.withInt(now)],
      ).get();
      for (final row in rows) {
        await _markStaleRun(row.read<String>('run_id'), now);
      }
      return rows.length;
    });
  }

  /// Performs the fail-closed process-start sweep.
  ///
  /// Explicit restore abandons all active work by default. Ordinary Engine
  /// startup passes false: another process may still own a healthy lease.
  /// A killed owner's unexpired lease then blocks until expiry, without replay.
  Future<TurnRecoveryReport> recoverOnStartup({
    bool abandonUnexpired = true,
  }) async {
    return runSqliteWriteTransaction(db, () async {
      await db.customStatement("UPDATE turn_runs SET updated_at = updated_at "
          "WHERE phase IN ('created','running','cancelling','committing')");
      final now = _now();
      final runRows = await db
          .customSelect(
            'SELECT run_id, phase, lease_expires_at FROM turn_runs',
          )
          .get();
      var staleRuns = 0;
      var abandonedRuns = 0;
      for (final row in runRows) {
        final runId = row.read<String>('run_id');
        final phase = row.read<String>('phase');
        if (!_knownRunPhases.contains(phase)) {
          throw TurnRepositoryException('unknown persisted run phase $phase');
        }
        if (!_activeRunPhases.contains(phase)) continue;
        final leaseExpiresAt = row.read<int>('lease_expires_at');
        if (leaseExpiresAt <= now) {
          await _markStaleRun(runId, now);
          staleRuns++;
        } else if (abandonUnexpired) {
          await _markAbandonedRun(runId, now);
          abandonedRuns++;
        }
      }

      final orphanAttemptRows = await db
          .customSelect(
            'SELECT run_id, attempt_id FROM turn_attempts '
            'WHERE NOT EXISTS (SELECT 1 FROM turn_runs '
            'WHERE turn_runs.run_id = turn_attempts.run_id) '
            // Terminal orphan attempts are already inert. Restrict the sweep
            // to phases that could otherwise be mistaken for live work so a
            // repeated startup recovery is observationally idempotent.
            "AND phase IN ('running', 'cancelling', 'committing')",
          )
          .get();
      for (final row in orphanAttemptRows) {
        await db.customStatement(
          '''UPDATE turn_attempts SET phase = 'failed',
            error_code = 'orphan_run', updated_at = ?
            WHERE run_id = ? AND attempt_id = ?''',
          [
            now,
            row.read<String>('run_id'),
            row.read<String>('attempt_id'),
          ],
        );
      }

      final orphanEffectRows = await db.customSelect(
        '''SELECT turn_effects.run_id, turn_effects.effect_id
           FROM turn_effects
           LEFT JOIN turn_runs ON turn_runs.run_id = turn_effects.run_id
           WHERE (turn_runs.run_id IS NULL AND turn_effects.status <> 'abandoned')
              OR (turn_effects.status = 'staged'
                  AND turn_runs.phase NOT IN
                    ('created','running','cancelling','committing','committed'))''',
      ).get();
      for (final row in orphanEffectRows) {
        await db.customStatement(
          '''UPDATE turn_effects SET status = 'abandoned'
             WHERE run_id = ? AND effect_id = ?''',
          [row.read<String>('run_id'), row.read<String>('effect_id')],
        );
      }

      final orphanEventRows = await db
          .customSelect(
            'SELECT run_id, sequence FROM turn_events WHERE NOT EXISTS '
            '(SELECT 1 FROM turn_runs WHERE turn_runs.run_id = turn_events.run_id)',
          )
          .get();
      for (final row in orphanEventRows) {
        // Events have no mutable status column. Removing an event whose run
        // no longer exists is safer than allowing a replay query to resurrect
        // a ghost run; the recovery report retains the diagnostic count.
        await db.customStatement(
          'DELETE FROM turn_events WHERE run_id = ? AND sequence = ?',
          [row.read<String>('run_id'), row.read<int>('sequence')],
        );
      }

      return TurnRecoveryReport(
        staleRuns: staleRuns,
        abandonedRuns: abandonedRuns,
        orphanAttempts: orphanAttemptRows.length,
        orphanEffects: orphanEffectRows.length,
        orphanEvents: orphanEventRows.length,
      );
    });
  }

  /// Appends journal events with strict sequence and envelope scope checks.
  /// Replaying an identical sequence is an idempotent duplicate.
  Future<List<TurnRepositoryEventResult>> appendEvents(
    Iterable<TurnEvent> events,
  ) async {
    final list = events.toList(growable: false);
    if (list.isEmpty) return const [];
    return runSqliteWriteTransaction(db, () async {
      await _reserveRunWriter(list.first.runId);
      return _appendEventsInTransaction(list);
    });
  }

  /// Appends events while the caller's transaction is already open.  Keeping
  /// this separate from [appendEvents] avoids a nested transaction when
  /// terminal events are written together with messages and revisions.
  Future<List<TurnRepositoryEventResult>> _appendEventsInTransaction(
    Iterable<TurnEvent> events, {
    bool allowModelPreparation = false,
  }) async {
    final results = <TurnRepositoryEventResult>[];
    for (final event in events) {
      final run = await _readRun(event.runId);
      if (run == null ||
          run.sessionId != event.sessionId ||
          run.storyLineId != event.storyLineId ||
          run.baseRevision != event.baseRevision) {
        throw TurnRepositoryScopeException(
          'event ${event.sequence} is outside run ${event.runId} scope',
        );
      }
      if (event.sequence < 0) {
        throw const TurnEventSequenceException(
            'event sequence must be non-negative');
      }
      final encoded = _encodePayload(event.payload);
      final existing = await db.customSelect(
        'SELECT * FROM turn_events WHERE run_id = ? AND sequence = ?',
        variables: [
          Variable.withString(event.runId),
          Variable.withInt(event.sequence),
        ],
      ).getSingleOrNull();
      if (existing != null) {
        final same = existing.read<String>('attempt_id') == event.attemptId &&
            existing.read<String>('session_id') == event.sessionId &&
            existing.read<String>('story_line_id') == event.storyLineId &&
            existing.read<int>('base_session_revision') ==
                event.baseRevision.session &&
            existing.read<int>('base_story_revision') ==
                event.baseRevision.storyLine &&
            existing.read<String>('kind') == event.kind.storageName &&
            existing.read<String>('semantics') == event.semantics.name &&
            existing.readNullable<String>('payload_json') == encoded;
        if (!same) {
          if (event.kind == TurnEventKind.turnModelSnapshot ||
              event.kind == TurnEventKind.turnModelSnapshotAttempt) {
            throw const StrictAgentGateException(
                'strict_worldbook_evidence_unavailable', '原回合准备证据已变化，无法提交。');
          }
          throw TurnEventSequenceException(
            'event sequence ${event.sequence} was reused with different content',
          );
        }
        results.add(TurnRepositoryEventResult(
          status: TurnRepositoryEventStatus.duplicate,
          event: event,
        ));
        continue;
      }
      // Preparation is the only authority that may first publish these events.
      // Generic replay must not resurrect a deleted original or attempt journal.
      if (!allowModelPreparation &&
          (event.kind == TurnEventKind.turnModelSnapshot ||
              event.kind == TurnEventKind.turnModelSnapshotAttempt)) {
        throw const StrictAgentGateException(
            'strict_worldbook_evidence_unavailable', '原回合准备证据已缺失，无法重建后提交。');
      }
      final latestAttempt = await db.customSelect(
        'SELECT attempt_id FROM turn_attempts WHERE run_id = ? '
        'ORDER BY attempt_number DESC LIMIT 1',
        variables: [Variable.withString(event.runId)],
      ).getSingleOrNull();
      if (latestAttempt != null &&
          latestAttempt.read<String>('attempt_id') != event.attemptId) {
        throw const TurnRepositoryScopeException(
            'late event belongs to an obsolete attempt');
      }
      final terminal = await db.customSelect(
        '''SELECT sequence FROM turn_events WHERE run_id = ? AND attempt_id = ? AND kind IN
          ('turnCompleted','turnCancelled','turnFailed','turnConflicted') LIMIT 1''',
        variables: [
          Variable.withString(event.runId),
          Variable.withString(event.attemptId)
        ],
      ).getSingleOrNull();
      if (terminal != null) {
        throw const TurnEventSequenceException(
            'new events cannot follow a terminal event');
      }
      final previous = await db.customSelect(
        'SELECT MAX(sequence) AS max_sequence FROM turn_events WHERE run_id = ?',
        variables: [Variable.withString(event.runId)],
      ).getSingle();
      final max = previous.readNullable<int>('max_sequence');
      final expected = max == null ? 0 : max + 1;
      if (event.sequence != expected) {
        throw TurnEventSequenceException(
          'event sequence ${event.sequence} is not next after $max',
        );
      }
      await db.customStatement(
        '''INSERT INTO turn_events (
            run_id, sequence, attempt_id, session_id, story_line_id,
            base_session_revision, base_story_revision, kind, semantics,
            payload_json, created_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
        _args([
          Variable.withString(event.runId),
          Variable.withInt(event.sequence),
          Variable.withString(event.attemptId),
          Variable.withString(event.sessionId),
          Variable.withString(event.storyLineId),
          Variable.withInt(event.baseRevision.session),
          Variable.withInt(event.baseRevision.storyLine),
          Variable.withString(event.kind.storageName),
          Variable.withString(event.semantics.name),
          encoded,
          Variable.withInt(_now()),
        ]),
      );
      results.add(TurnRepositoryEventResult(
        status: TurnRepositoryEventStatus.inserted,
        event: event,
      ));
    }
    return results;
  }

  Future<List<TurnEvent>> readEvents(String runId) async {
    final rows = await db.customSelect(
      'SELECT * FROM turn_events WHERE run_id = ? ORDER BY sequence ASC',
      variables: [Variable.withString(runId)],
    ).get();
    return rows
        .map((row) => TurnEvent(
              runId: row.read<String>('run_id'),
              attemptId: row.read<String>('attempt_id'),
              sessionId: row.read<String>('session_id'),
              storyLineId: row.read<String>('story_line_id'),
              sequence: row.read<int>('sequence'),
              baseRevision: TurnRevision(
                session: row.read<int>('base_session_revision'),
                storyLine: row.read<int>('base_story_revision'),
              ),
              kind: _eventKind(row.read<String>('kind')),
              semantics: _eventSemantics(row.read<String>('semantics')),
              payload: _decodePayload(row.readNullable<String>('payload_json')),
            ))
        .toList(growable: false);
  }

  /// Returns only committed-semantic events for a committed run. This is a
  /// read-only replay primitive for a future UI consumer; it cannot replay
  /// provisional tokens or failed/stale runs as durable messages.
  Future<List<TurnEvent>> readCommittedEvents(String runId) async {
    final run = await _readRun(runId);
    if (run == null || run.phase != TurnRunPhase.committed) {
      return const [];
    }
    final events = await readEvents(runId);
    return events
        .where((event) => event.semantics == TurnEventSemantics.committed)
        .toList(growable: false);
  }

  Future<TurnRunRecord?> getRun(String runId) => _readRun(runId);

  Future<TurnRevision> currentRevision({
    required String sessionId,
    required String storyLineId,
  }) async {
    _requireId(sessionId, 'sessionId');
    _requireId(storyLineId, 'storyLineId');
    await _ensureRevisionRows(sessionId, storyLineId);
    return _readRevision(sessionId, storyLineId);
  }

  /// The coordinator has already initialized the revision rows for this run.
  Future<TurnRevision> readAcquiredRevision(
          String sessionId, String storyLineId) =>
      _readRevision(sessionId, storyLineId);

  Future<Map<String, dynamic>?> getEffect(String runId, String effectId) async {
    final row = await _readEffect(runId, effectId);
    return row == null ? null : Map<String, dynamic>.unmodifiable(row);
  }

  Future<TurnRunRecord?> _readRun(String runId) async {
    final row = await db.customSelect(
      'SELECT * FROM turn_runs WHERE run_id = ?',
      variables: [Variable.withString(runId)],
    ).getSingleOrNull();
    if (row == null) return null;
    final phase = _phase(row.read<String>('phase'));
    final committedSession =
        row.readNullable<int>('committed_session_revision');
    final committedStory = row.readNullable<int>('committed_story_revision');
    return TurnRunRecord(
      runId: row.read<String>('run_id'),
      sessionId: row.read<String>('session_id'),
      storyLineId: row.read<String>('story_line_id'),
      ownerId: row.read<String>('owner_id'),
      baseRevision: TurnRevision(
        session: row.read<int>('base_session_revision'),
        storyLine: row.read<int>('base_story_revision'),
      ),
      phase: phase,
      activeAttemptId: row.readNullable<String>('active_attempt_id'),
      leaseExpiresAt: row.read<int>('lease_expires_at'),
      committedRevision: committedSession == null || committedStory == null
          ? null
          : TurnRevision(session: committedSession, storyLine: committedStory),
      errorCode: row.readNullable<String>('error_code'),
    );
  }

  Future<void> _reserveRunWriter(String runId) => db.customStatement(
        "UPDATE turn_runs SET updated_at = updated_at WHERE run_id = ? "
        "AND phase IN ('running','committing')",
        [runId],
      );

  Future<String?> _readActiveSessionRun(String sessionId) async {
    final row = await db.customSelect(
      "SELECT run_id FROM turn_runs WHERE session_id = ? AND phase IN ('created','running','cancelling','committing') LIMIT 1",
      variables: [Variable.withString(sessionId)],
    ).getSingleOrNull();
    return row?.read<String>('run_id');
  }

  Future<Map<String, dynamic>?> _readEffect(
      String runId, String effectId) async {
    final row = await db.customSelect(
      'SELECT * FROM turn_effects WHERE run_id = ? AND effect_id = ?',
      variables: [Variable.withString(runId), Variable.withString(effectId)],
    ).getSingleOrNull();
    return row?.data;
  }

  Future<QueryRow?> _readAttempt(String runId, String attemptId) {
    return db.customSelect(
      'SELECT * FROM turn_attempts WHERE run_id = ? AND attempt_id = ?',
      variables: [Variable.withString(runId), Variable.withString(attemptId)],
    ).getSingleOrNull();
  }

  Future<int> _attemptCount(String runId) async {
    final row = await db.customSelect(
      'SELECT COUNT(*) AS count FROM turn_attempts WHERE run_id = ?',
      variables: [Variable.withString(runId)],
    ).getSingle();
    return row.read<int>('count');
  }

  Future<List<String>> _effectIds(String runId) async {
    final rows = await db.customSelect(
      'SELECT effect_id FROM turn_effects WHERE run_id = ? AND status = \'committed\' ORDER BY rowid ASC',
      variables: [Variable.withString(runId)],
    ).get();
    return rows.map((r) => r.read<String>('effect_id')).toList(growable: false);
  }

  Future<TurnRevision> _readRevision(
      String sessionId, String storyLineId) async {
    final session = await db.customSelect(
      'SELECT revision FROM turn_session_revisions WHERE session_id = ?',
      variables: [Variable.withString(sessionId)],
    ).getSingle();
    final story = await db.customSelect(
      'SELECT revision FROM turn_story_revisions WHERE session_id = ? AND story_line_id = ?',
      variables: [
        Variable.withString(sessionId),
        Variable.withString(storyLineId)
      ],
    ).getSingle();
    return TurnRevision(
      session: session.read<int>('revision'),
      storyLine: story.read<int>('revision'),
    );
  }

  Future<void> _ensureRevisionRows(String sessionId, String storyLineId) async {
    await db.customStatement(
      'INSERT OR IGNORE INTO turn_session_revisions (session_id, revision) VALUES (?, 0)',
      _args([Variable.withString(sessionId)]),
    );
    await db.customStatement(
      'INSERT OR IGNORE INTO turn_story_revisions (session_id, story_line_id, revision) VALUES (?, ?, 0)',
      _args([Variable.withString(sessionId), Variable.withString(storyLineId)]),
    );
  }

  Future<void> _markStaleInTransaction(String sessionId, int now) async {
    final rows = await db.customSelect(
      "SELECT run_id FROM turn_runs WHERE session_id = ? AND phase IN ('created','running','cancelling','committing') AND lease_expires_at <= ?",
      variables: [Variable.withString(sessionId), Variable.withInt(now)],
    ).get();
    for (final row in rows) {
      await _markStaleRun(row.read<String>('run_id'), now);
    }
  }

  Future<void> _markStaleRun(String runId, int now) async {
    await db.customStatement(
      "UPDATE turn_runs SET phase = 'failed', error_code = 'stale_lease', active_attempt_id = NULL, updated_at = ? WHERE run_id = ? AND phase IN ('created','running','cancelling','committing')",
      _args([Variable.withInt(now), Variable.withString(runId)]),
    );
    await db.customStatement(
      "UPDATE turn_attempts SET phase = 'failed', error_code = 'stale_lease', updated_at = ? WHERE run_id = ? AND phase IN ('running','cancelling','committing')",
      _args([Variable.withInt(now), Variable.withString(runId)]),
    );
    await db.customStatement(
      "UPDATE turn_effects SET status = 'abandoned' WHERE run_id = ? AND status = 'staged'",
      _args([Variable.withString(runId)]),
    );
  }

  Future<void> _markAbandonedRun(String runId, int now) async {
    await db.customStatement(
      "UPDATE turn_runs SET phase = 'failed', error_code = 'startup_abandoned', active_attempt_id = NULL, updated_at = ? WHERE run_id = ? AND phase IN ('created','running','cancelling','committing')",
      _args([Variable.withInt(now), Variable.withString(runId)]),
    );
    await db.customStatement(
      "UPDATE turn_attempts SET phase = 'failed', error_code = 'startup_abandoned', updated_at = ? WHERE run_id = ? AND phase IN ('running','cancelling','committing')",
      _args([Variable.withInt(now), Variable.withString(runId)]),
    );
    await db.customStatement(
      "UPDATE turn_effects SET status = 'abandoned' WHERE run_id = ? AND status = 'staged'",
      _args([Variable.withString(runId)]),
    );
  }

  Future<void> _setRunTerminal({
    required String runId,
    required TurnRunPhase phase,
    required String attemptId,
    required String? errorCode,
    required int now,
  }) async {
    await db.transaction(() async {
      await db.customStatement(
        'UPDATE turn_runs SET phase = ?, active_attempt_id = NULL, '
        'error_code = ?, updated_at = ? WHERE run_id = ?',
        _args([
          Variable.withString(phase.name),
          errorCode,
          Variable.withInt(now),
          Variable.withString(runId),
        ]),
      );
      await db.customStatement(
        'UPDATE turn_attempts SET phase = ?, error_code = ?, updated_at = ? '
        'WHERE run_id = ? AND attempt_id = ?',
        _args([
          Variable.withString(_attemptPhaseForRunPhase(phase)),
          errorCode,
          Variable.withInt(now),
          Variable.withString(runId),
          Variable.withString(attemptId),
        ]),
      );
    });
  }

  void _validateRunScope(TurnRunRecord? run, String runId, String storyLineId) {
    if (run == null) throw TurnRepositoryException('run $runId not found');
    if (run.storyLineId != storyLineId) {
      throw TurnRepositoryScopeException('story line mismatch for run $runId');
    }
  }

  void _requireOwner(TurnRunRecord? run, String runId, String ownerId) {
    if (run == null) throw TurnRepositoryException('run $runId not found');
    if (run.ownerId != ownerId) {
      throw TurnRepositoryScopeException('owner mismatch for run $runId');
    }
  }
}

const _abandonedRunErrors = {
  'backup_model_operation_historical',
  'lease_lost',
  'stale_lease',
  'startup_abandoned',
  'backup_abandoned_active',
  'backup_abandoned_stale_lease',
};

String _attemptPhaseForRunPhase(TurnRunPhase phase) => switch (phase) {
      TurnRunPhase.committed => 'committed',
      TurnRunPhase.cancelled => 'cancelled',
      TurnRunPhase.conflicted => 'conflicted',
      TurnRunPhase.failed => 'failed',
      _ => phase.name,
    };

TurnRunPhase _phase(String value) => TurnRunPhase.values.firstWhere(
      (phase) => phase.name == value,
      orElse: () =>
          throw TurnRepositoryException('unknown persisted run phase $value'),
    );

TurnEventKind _eventKind(String value) => TurnEventKind.values.firstWhere(
      (kind) => kind.storageName == value,
      orElse: () => throw TurnRepositoryException('unknown event kind $value'),
    );

TurnEventSemantics _eventSemantics(String value) =>
    TurnEventSemantics.values.firstWhere(
      (semantics) => semantics.name == value,
      orElse: () =>
          throw TurnRepositoryException('unknown event semantics $value'),
    );

String? _encodePayload(Object? payload) {
  if (payload == null) return null;
  final value = switch (payload) {
    TurnRevision(:final session, :final storyLine) => <String, dynamic>{
        '_type': 'revision',
        'session': session,
        'storyLine': storyLine,
      },
    TurnRevisionConflict(:final runId, :final expected, :final actual) =>
      <String, dynamic>{
        '_type': 'revision_conflict',
        'runId': runId,
        'expected': _encodePayload(expected),
        'actual': _encodePayload(actual),
      },
    _ => payload,
  };
  try {
    return jsonEncode(value);
  } on Object {
    return jsonEncode(payload.toString());
  }
}

Object? _decodePayload(String? raw) {
  if (raw == null) return null;
  try {
    final value = jsonDecode(raw);
    if (value is Map && value['_type'] == 'revision') {
      return TurnRevision(
        session: (value['session'] as num).toInt(),
        storyLine: (value['storyLine'] as num).toInt(),
      );
    }
    if (value is Map && value['_type'] == 'revision_conflict') {
      final expected = _decodePayload(value['expected']?.toString());
      final actual = _decodePayload(value['actual']?.toString());
      if (expected is TurnRevision && actual is TurnRevision) {
        return TurnRevisionConflict(
          runId: value['runId']?.toString() ?? '',
          expected: expected,
          actual: actual,
        );
      }
    }
    return value;
  } on Object {
    return raw;
  }
}

int _now() => DateTime.now().millisecondsSinceEpoch;

const _knownRunPhases = <String>{
  'created',
  'running',
  'cancelling',
  'committing',
  'committed',
  'failed',
  'cancelled',
  'conflicted',
};

const _activeRunPhases = <String>{
  'created',
  'running',
  'cancelling',
  'committing',
};

/// Convert Drift [Variable] wrappers used by customSelect into the raw
/// values expected by DatabaseConnectionUser.customStatement.
List<Object?> _args(Iterable<dynamic> values) => [
      for (final value in values) value is Variable ? value.value : value,
    ];

void _requireId(String value, String name) {
  if (value.trim().isEmpty) throw ArgumentError('$name must not be empty');
}
