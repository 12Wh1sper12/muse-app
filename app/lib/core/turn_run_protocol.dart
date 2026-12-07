/// Pure Dart contract for a single turn run.
///
/// This file deliberately contains no persistence, Flutter, Drift, or network
/// code.  A coordinator may use [TurnRunMachine] while an LLM is running and
/// hand the staged effects to an infrastructure adapter for a short CAS
/// transaction.  The adapter remains responsible for durable storage.
library turn_run_protocol;

/// The two revisions guarded by a turn commit.
///
/// A repository should compare both values with the values captured when the
/// run was acquired.  The model does not claim that incrementing a revision is
/// a database operation; [next] is only a convenient deterministic fixture
/// helper.
class TurnRevision {
  final int session;
  final int storyLine;

  const TurnRevision({this.session = 0, this.storyLine = 0});

  TurnRevision next({int sessionBy = 1, int storyLineBy = 1}) {
    if (sessionBy < 0 || storyLineBy < 0) {
      throw ArgumentError('revision increments must be non-negative');
    }
    return TurnRevision(
      session: session + sessionBy,
      storyLine: storyLine + storyLineBy,
    );
  }

  bool isAfter(TurnRevision other) =>
      session >= other.session && storyLine >= other.storyLine && this != other;

  @override
  bool operator ==(Object other) =>
      other is TurnRevision &&
      other.session == session &&
      other.storyLine == storyLine;

  @override
  int get hashCode => Object.hash(session, storyLine);

  @override
  String toString() => 'TurnRevision(session: $session, storyLine: $storyLine)';
}

/// Lifecycle of the current attempt and, once terminal, of the run.
enum TurnRunPhase {
  created,
  running,
  cancelling,
  committing,
  committed,
  failed,
  cancelled,
  conflicted,
}

extension TurnRunPhaseSemantics on TurnRunPhase {
  /// A run is durable-terminal only after commit, cancellation, or CAS
  /// conflict.  [failed] means the current attempt failed and may be retried
  /// with a new attempt id.
  bool get isTerminal => switch (this) {
        TurnRunPhase.committed ||
        TurnRunPhase.cancelled ||
        TurnRunPhase.conflicted =>
          true,
        _ => false,
      };

  bool get canRetry => this == TurnRunPhase.failed;
}

/// Attempt-local state.  A retry keeps the same run and creates a new attempt.
enum TurnAttemptPhase {
  running,
  cancelling,
  committing,
  committed,
  failed,
  cancelled,
  conflicted,
}

class TurnAttempt {
  final String attemptId;
  final int number;
  final TurnAttemptPhase phase;
  final String? errorCode;

  const TurnAttempt({
    required this.attemptId,
    required this.number,
    required this.phase,
    this.errorCode,
  });

  TurnAttempt copyWith({
    TurnAttemptPhase? phase,
    String? errorCode,
    bool clearError = false,
  }) {
    return TurnAttempt(
      attemptId: attemptId,
      number: number,
      phase: phase ?? this.phase,
      errorCode: clearError ? null : (errorCode ?? this.errorCode),
    );
  }

  @override
  String toString() =>
      'TurnAttempt(id: $attemptId, number: $number, phase: $phase, '
      'error: $errorCode)';
}

/// A staged side effect produced outside the commit transaction.
///
/// [fingerprint] is computed by the caller from the effect payload.  It is
/// intentionally opaque here: this protocol does not choose a serialization
/// format.  Reusing an effect id with another fingerprint is rejected, while
/// reusing it with the same fingerprint is an idempotent duplicate.
class TurnEffect {
  final String effectId;
  final String runId;
  final String attemptId;
  final String storyLineId;
  final String kind;
  final String fingerprint;

  const TurnEffect({
    required this.effectId,
    required this.runId,
    required this.attemptId,
    required this.storyLineId,
    required this.kind,
    required this.fingerprint,
  });

  @override
  String toString() =>
      'TurnEffect(id: $effectId, kind: $kind, attempt: $attemptId)';
}

enum TurnEffectStageStatus { staged, duplicate }

class TurnEffectStageResult {
  final TurnEffectStageStatus status;
  final TurnEffect effect;

  const TurnEffectStageResult({required this.status, required this.effect});

  bool get wasDuplicate => status == TurnEffectStageStatus.duplicate;
}

/// Event type emitted by [TurnRunMachine].
enum TurnEventKind {
  attemptStarted,
  provisionalToken,
  effectStaged,
  cancelRequested,
  commitStarted,
  attemptFailed,
  effectCommitted,
  speakerCommitted,
  turnCompleted,
  turnCancelled,
  turnFailed,
  turnConflicted,
  turnSnapshot,
  turnSnapshotRetired,
  turnSnapshotArchived,
  turnModelSnapshot,
  turnModelSnapshotAttempt,
  turnModelSnapshotCommitted,
}

/// Provisional events may update transient UI only.  Committed events may
/// update durable-looking message lists and busy/terminal state.
enum TurnEventSemantics { provisional, committed }

extension TurnEventKindSemantics on TurnEventKind {
  String get storageName => switch (this) {
        TurnEventKind.turnSnapshot => 'turn_snapshot',
        TurnEventKind.turnModelSnapshot => 'turn_model_snapshot',
        TurnEventKind.turnModelSnapshotAttempt => 'turn_model_snapshot_attempt',
        TurnEventKind.turnModelSnapshotCommitted =>
          'turn_model_snapshot_committed',
        _ => name,
      };

  bool get isTerminal => switch (this) {
        TurnEventKind.turnCompleted ||
        TurnEventKind.turnCancelled ||
        TurnEventKind.turnFailed ||
        TurnEventKind.turnConflicted =>
          true,
        _ => false,
      };

  bool get requiresCommittedSemantics =>
      isTerminal ||
      switch (this) {
        TurnEventKind.effectCommitted ||
        TurnEventKind.speakerCommitted ||
        TurnEventKind.turnSnapshotArchived ||
        TurnEventKind.turnModelSnapshotCommitted =>
          true,
        _ => false,
      };
}

/// Typed event envelope.  [sequence] is strictly increasing per run and is
/// independent of wall-clock time.
class TurnEvent {
  final String runId;
  final String attemptId;
  final String sessionId;
  final String storyLineId;
  final int sequence;
  final TurnRevision baseRevision;
  final TurnEventKind kind;
  final TurnEventSemantics semantics;
  final Object? payload;

  const TurnEvent({
    required this.runId,
    required this.attemptId,
    required this.sessionId,
    required this.storyLineId,
    required this.sequence,
    required this.baseRevision,
    required this.kind,
    required this.semantics,
    this.payload,
  });

  bool get isTerminal => kind.isTerminal;

  @override
  String toString() =>
      'TurnEvent(seq: $sequence, kind: $kind, semantics: $semantics, '
      'run: $runId, attempt: $attemptId)';
}

enum TurnCommitStatus { committed, revisionConflict }

class TurnRevisionConflict {
  final String runId;
  final TurnRevision expected;
  final TurnRevision actual;

  const TurnRevisionConflict({
    required this.runId,
    required this.expected,
    required this.actual,
  });

  @override
  String toString() =>
      'TurnRevisionConflict(run: $runId, expected: $expected, actual: $actual)';
}

class TurnCommitResult {
  final TurnCommitStatus status;
  final TurnRevision? committedRevision;
  final TurnRevisionConflict? conflict;
  final List<String> effectIds;

  const TurnCommitResult._({
    required this.status,
    this.committedRevision,
    this.conflict,
    this.effectIds = const <String>[],
  });

  factory TurnCommitResult.committed({
    required TurnRevision revision,
    required List<String> effectIds,
  }) {
    return TurnCommitResult._(
      status: TurnCommitStatus.committed,
      committedRevision: revision,
      effectIds: List.unmodifiable(effectIds),
    );
  }

  factory TurnCommitResult.revisionConflict(TurnRevisionConflict conflict) {
    return TurnCommitResult._(
      status: TurnCommitStatus.revisionConflict,
      conflict: conflict,
    );
  }

  bool get didCommit => status == TurnCommitStatus.committed;
}

/// Immutable view of the in-memory machine.  It is a protocol snapshot, not a
/// persistence record; callers must explicitly serialize it if they need a
/// journal or crash recovery.
class TurnRunState {
  final String runId;
  final String sessionId;
  final String storyLineId;
  final TurnRevision baseRevision;
  final TurnRunPhase phase;
  final List<TurnAttempt> attempts;
  final Set<String> stagedEffectIds;
  final Set<String> committedEffectIds;
  final TurnRevision? committedRevision;
  final String? errorCode;

  const TurnRunState({
    required this.runId,
    required this.sessionId,
    required this.storyLineId,
    required this.baseRevision,
    required this.phase,
    required this.attempts,
    required this.stagedEffectIds,
    required this.committedEffectIds,
    this.committedRevision,
    this.errorCode,
  });

  TurnAttempt? get activeAttempt {
    for (final attempt in attempts.reversed) {
      if (attempt.phase == TurnAttemptPhase.running ||
          attempt.phase == TurnAttemptPhase.cancelling ||
          attempt.phase == TurnAttemptPhase.committing) {
        return attempt;
      }
    }
    return null;
  }

  String? get attemptId =>
      activeAttempt?.attemptId ??
      (attempts.isEmpty ? null : attempts.last.attemptId);

  bool get isTerminal => phase.isTerminal;
  bool get canRetry => phase.canRetry;
}

/// The small executable state machine used by a coordinator before it has a
/// repository implementation.
class TurnRunMachine {
  final String runId;
  final String sessionId;
  final String storyLineId;
  final TurnRevision baseRevision;

  TurnRunPhase _phase = TurnRunPhase.created;
  final List<TurnAttempt> _attempts = <TurnAttempt>[];
  final Map<String, TurnEffect> _effects = <String, TurnEffect>{};
  final Set<String> _committedEffectIds = <String>{};
  final List<TurnEvent> _events = <TurnEvent>[];
  int _nextSequence = 0;
  TurnRevision? _committedRevision;
  String? _errorCode;
  bool _retainEffectsOnRetry = false;

  TurnRunMachine._({
    required this.runId,
    required this.sessionId,
    required this.storyLineId,
    required this.baseRevision,
  }) {
    _requireId(runId, 'runId');
    _requireId(sessionId, 'sessionId');
    _requireId(storyLineId, 'storyLineId');
  }

  factory TurnRunMachine.create({
    required String runId,
    required String sessionId,
    required String storyLineId,
    required TurnRevision baseRevision,
    int initialSequence = 0,
  }) {
    if (initialSequence < 0) {
      throw ArgumentError.value(initialSequence, 'initialSequence');
    }
    final machine = TurnRunMachine._(
      runId: runId,
      sessionId: sessionId,
      storyLineId: storyLineId,
      baseRevision: baseRevision,
    );
    machine._nextSequence = initialSequence;
    return machine;
  }

  TurnRunState get state => TurnRunState(
        runId: runId,
        sessionId: sessionId,
        storyLineId: storyLineId,
        baseRevision: baseRevision,
        phase: _phase,
        attempts: List.unmodifiable(_attempts),
        stagedEffectIds: Set.unmodifiable(_effects.keys),
        committedEffectIds: Set.unmodifiable(_committedEffectIds),
        committedRevision: _committedRevision,
        errorCode: _errorCode,
      );

  List<TurnEvent> get events => List.unmodifiable(_events);

  /// Starts the first attempt.  A retry uses [retry] instead.
  TurnAttempt start(String attemptId) {
    if (_phase != TurnRunPhase.created) {
      throw TurnProtocolException('run $runId cannot start from $_phase');
    }
    _requireNewAttemptId(attemptId);
    final attempt = TurnAttempt(
      attemptId: attemptId,
      number: 1,
      phase: TurnAttemptPhase.running,
    );
    _attempts.add(attempt);
    _phase = TurnRunPhase.running;
    _emit(
      attemptId: attemptId,
      kind: TurnEventKind.attemptStarted,
      semantics: TurnEventSemantics.provisional,
    );
    return attempt;
  }

  /// Starts a new attempt after a failed attempt.  Effects from a provider
  /// failure are discarded by default; a commit/transaction failure may pass
  /// [reuseStagedEffects] to retry the exact same idempotency keys.
  TurnAttempt retry(
    String attemptId, {
    bool reuseStagedEffects = false,
  }) {
    if (!_phase.canRetry) {
      throw TurnProtocolException('run $runId cannot retry from $_phase');
    }
    _requireNewAttemptId(attemptId);
    if (!reuseStagedEffects && !_retainEffectsOnRetry) {
      _effects.clear();
    }
    _retainEffectsOnRetry = false;
    final attempt = TurnAttempt(
      attemptId: attemptId,
      number: _attempts.length + 1,
      phase: TurnAttemptPhase.running,
    );
    _attempts.add(attempt);
    _phase = TurnRunPhase.running;
    _errorCode = null;
    _emit(
      attemptId: attemptId,
      kind: TurnEventKind.attemptStarted,
      semantics: TurnEventSemantics.provisional,
    );
    return attempt;
  }

  /// Emits a token for transient display.  It never implies durable message
  /// state; callers must wait for [TurnEventKind.speakerCommitted].
  TurnEvent emitProvisionalToken(
    String token, {
    String? speakerId,
  }) {
    _requireActiveAttempt();
    if (_phase != TurnRunPhase.running && _phase != TurnRunPhase.cancelling) {
      throw TurnProtocolException('tokens are not allowed in $_phase');
    }
    return _emit(
      attemptId: _attempts.last.attemptId,
      kind: TurnEventKind.provisionalToken,
      semantics: TurnEventSemantics.provisional,
      payload: <String, Object?>{
        'text': token,
        if (speakerId != null) 'speakerId': speakerId,
      },
    );
  }

  TurnEffectStageResult stageEffect(TurnEffect effect) {
    _requireActiveAttempt();
    if (_phase != TurnRunPhase.running) {
      throw TurnProtocolException('effects are not allowed in $_phase');
    }
    if (effect.runId != runId || effect.storyLineId != storyLineId) {
      throw TurnScopeException(
        'effect ${effect.effectId} is outside run/story scope',
      );
    }
    final existing = _effects[effect.effectId];
    if (existing != null) {
      if (existing.runId != effect.runId ||
          existing.storyLineId != effect.storyLineId ||
          existing.kind != effect.kind ||
          existing.fingerprint != effect.fingerprint) {
        throw TurnDuplicateEffectException(
          'effect id ${effect.effectId} was reused with different content',
        );
      }
      return TurnEffectStageResult(
        status: TurnEffectStageStatus.duplicate,
        effect: existing,
      );
    }
    if (effect.attemptId != _attempts.last.attemptId) {
      throw TurnProtocolException(
        'effect ${effect.effectId} belongs to inactive attempt '
        '${effect.attemptId}',
      );
    }
    _effects[effect.effectId] = effect;
    _emit(
      attemptId: effect.attemptId,
      kind: TurnEventKind.effectStaged,
      semantics: TurnEventSemantics.provisional,
      payload: effect.effectId,
    );
    return TurnEffectStageResult(
      status: TurnEffectStageStatus.staged,
      effect: effect,
    );
  }

  /// Moves the active attempt to the short commit phase.  No database or
  /// network operation occurs here.
  void beginCommit() {
    _requireActiveAttempt();
    if (_phase != TurnRunPhase.running) {
      throw TurnProtocolException('cannot commit from $_phase');
    }
    _phase = TurnRunPhase.committing;
    _replaceLastAttempt(TurnAttemptPhase.committing);
    _emit(
      attemptId: _attempts.last.attemptId,
      kind: TurnEventKind.commitStarted,
      semantics: TurnEventSemantics.provisional,
    );
  }

  TurnEvent previewModelPreparation(Map<String, dynamic> payload,
      {required bool retry}) {
    _requireActiveAttempt();
    if (_phase != TurnRunPhase.running) {
      throw TurnProtocolException('cannot prepare model snapshot from $_phase');
    }
    return TurnEvent(
      runId: runId,
      attemptId: _attempts.last.attemptId,
      sessionId: sessionId,
      storyLineId: storyLineId,
      sequence: _nextSequence,
      baseRevision: baseRevision,
      kind: retry
          ? TurnEventKind.turnModelSnapshotAttempt
          : TurnEventKind.turnModelSnapshot,
      semantics: TurnEventSemantics.provisional,
      payload: payload,
    );
  }

  void recordModelPreparation(TurnEvent event) {
    _emit(
        attemptId: event.attemptId,
        kind: event.kind,
        semantics: event.semantics,
        payload: event.payload);
  }

  /// Applies a repository's CAS result to the state machine.  The repository
  /// must have checked [actualRevision] and return [committedRevision] from its
  /// short transaction.  A conflict is terminal and never emits
  /// [TurnEventKind.turnCompleted].
  TurnCommitResult commit({
    required TurnRevision actualRevision,
    required TurnRevision committedRevision,
    Map<String, dynamic>? modelSnapshot,
  }) {
    if (_phase != TurnRunPhase.committing) {
      throw TurnProtocolException('commit result received in $_phase');
    }
    if (actualRevision != baseRevision) {
      final conflict = TurnRevisionConflict(
        runId: runId,
        expected: baseRevision,
        actual: actualRevision,
      );
      _phase = TurnRunPhase.conflicted;
      _replaceLastAttempt(TurnAttemptPhase.conflicted);
      _errorCode = 'revision_conflict';
      _emit(
        attemptId: _attempts.last.attemptId,
        kind: TurnEventKind.turnConflicted,
        semantics: TurnEventSemantics.committed,
        payload: conflict,
      );
      return TurnCommitResult.revisionConflict(conflict);
    }
    if (!committedRevision.isAfter(baseRevision)) {
      throw TurnProtocolException(
        'committed revision must advance beyond $baseRevision',
      );
    }
    _committedRevision = committedRevision;
    _committedEffectIds.addAll(_effects.keys);
    _phase = TurnRunPhase.committed;
    _replaceLastAttempt(TurnAttemptPhase.committed);
    for (final effect in _effects.values) {
      _emit(
        attemptId: effect.attemptId,
        kind: TurnEventKind.effectCommitted,
        semantics: TurnEventSemantics.committed,
        payload: effect.effectId,
      );
    }
    if (_effects.values.any((effect) => effect.kind == 'assistant_message')) {
      _emit(
        attemptId: _attempts.last.attemptId,
        kind: TurnEventKind.speakerCommitted,
        semantics: TurnEventSemantics.committed,
      );
    }
    if (modelSnapshot != null) {
      _emit(
          attemptId: _attempts.last.attemptId,
          kind: TurnEventKind.turnModelSnapshotCommitted,
          semantics: TurnEventSemantics.committed,
          payload: modelSnapshot);
    }
    _emit(
      attemptId: _attempts.last.attemptId,
      kind: TurnEventKind.turnCompleted,
      semantics: TurnEventSemantics.committed,
      payload: committedRevision,
    );
    return TurnCommitResult.committed(
      revision: committedRevision,
      effectIds: _effects.keys.toList(growable: false),
    );
  }

  /// Builds the committed envelopes that [commit] will emit without mutating
  /// this in-memory machine.  The repository uses this preview while its
  /// short CAS transaction is still open, so messages, revisions and durable
  /// events either all commit or all roll back together.
  List<TurnEvent> previewCommittedEvents(TurnRevision committedRevision,
      {Map<String, dynamic>? modelSnapshot}) {
    if (_phase != TurnRunPhase.committing || _attempts.isEmpty) {
      throw TurnProtocolException(
          'cannot preview committed events from $_phase');
    }
    if (!committedRevision.isAfter(baseRevision)) {
      throw TurnProtocolException(
          'committed revision must advance beyond $baseRevision');
    }
    var sequence = _nextSequence;
    TurnEvent make({
      required String attemptId,
      required TurnEventKind kind,
      Object? payload,
    }) {
      return TurnEvent(
        runId: runId,
        attemptId: attemptId,
        sessionId: sessionId,
        storyLineId: storyLineId,
        sequence: sequence++,
        baseRevision: baseRevision,
        kind: kind,
        semantics: TurnEventSemantics.committed,
        payload: payload,
      );
    }

    final events = <TurnEvent>[];
    for (final effect in _effects.values) {
      events.add(make(
        attemptId: effect.attemptId,
        kind: TurnEventKind.effectCommitted,
        payload: effect.effectId,
      ));
    }
    final attemptId = _attempts.last.attemptId;
    if (_effects.values.any((effect) => effect.kind == 'assistant_message')) {
      events.add(make(
        attemptId: attemptId,
        kind: TurnEventKind.speakerCommitted,
      ));
    }
    if (modelSnapshot != null) {
      events.add(make(
          attemptId: attemptId,
          kind: TurnEventKind.turnModelSnapshotCommitted,
          payload: modelSnapshot));
    }
    events.add(make(
      attemptId: attemptId,
      kind: TurnEventKind.turnCompleted,
      payload: committedRevision,
    ));
    return List.unmodifiable(events);
  }

  /// Builds the conflict envelope without changing machine state.  It is used
  /// by the repository before the conflict transaction is released.
  TurnEvent previewConflictEvent(TurnRevision actualRevision) {
    if (_phase != TurnRunPhase.committing || _attempts.isEmpty) {
      throw TurnProtocolException('cannot preview conflict from $_phase');
    }
    final conflict = TurnRevisionConflict(
      runId: runId,
      expected: baseRevision,
      actual: actualRevision,
    );
    return TurnEvent(
      runId: runId,
      attemptId: _attempts.last.attemptId,
      sessionId: sessionId,
      storyLineId: storyLineId,
      sequence: _nextSequence,
      baseRevision: baseRevision,
      kind: TurnEventKind.turnConflicted,
      semantics: TurnEventSemantics.committed,
      payload: conflict,
    );
  }

  /// Requests cancellation.  Provider cancellation is outside this model;
  /// after the provider stops, call [completeCancellation].
  void requestCancel({bool beforeDurableCommit = false}) {
    if (_phase == TurnRunPhase.created) {
      _phase = TurnRunPhase.cancelled;
      _emit(
        attemptId: '',
        kind: TurnEventKind.turnCancelled,
        semantics: TurnEventSemantics.committed,
      );
      return;
    }
    if (_phase != TurnRunPhase.running &&
        !(_phase == TurnRunPhase.committing && beforeDurableCommit)) {
      throw TurnProtocolException('cannot request cancellation from $_phase');
    }
    _phase = TurnRunPhase.cancelling;
    _replaceLastAttempt(TurnAttemptPhase.cancelling);
    _emit(
      attemptId: _attempts.last.attemptId,
      kind: TurnEventKind.cancelRequested,
      semantics: TurnEventSemantics.provisional,
    );
  }

  void completeCancellation() {
    if (_phase != TurnRunPhase.cancelling && _phase != TurnRunPhase.cancelled) {
      throw TurnProtocolException('cannot complete cancellation from $_phase');
    }
    if (_phase == TurnRunPhase.cancelled) return;
    _phase = TurnRunPhase.cancelled;
    _replaceLastAttempt(TurnAttemptPhase.cancelled);
    _emit(
      attemptId: _attempts.last.attemptId,
      kind: TurnEventKind.turnCancelled,
      semantics: TurnEventSemantics.committed,
    );
  }

  /// Marks the current attempt as failed.  [retainStagedEffects] is used for a
  /// commit/DB failure where retrying the same keys is safe and desirable.
  void fail(String errorCode, {bool retainStagedEffects = false}) {
    _requireActiveAttempt();
    if (_phase != TurnRunPhase.running && _phase != TurnRunPhase.committing) {
      throw TurnProtocolException('cannot fail from $_phase');
    }
    _phase = TurnRunPhase.failed;
    _replaceLastAttempt(TurnAttemptPhase.failed, errorCode: errorCode);
    _errorCode = errorCode;
    _retainEffectsOnRetry = retainStagedEffects;
    _emit(
      attemptId: _attempts.last.attemptId,
      kind: TurnEventKind.attemptFailed,
      semantics: TurnEventSemantics.provisional,
      payload: errorCode,
    );
    _emit(
      attemptId: _attempts.last.attemptId,
      kind: TurnEventKind.turnFailed,
      semantics: TurnEventSemantics.committed,
      payload: errorCode,
    );
  }

  TurnEvent _emit({
    required String attemptId,
    required TurnEventKind kind,
    required TurnEventSemantics semantics,
    Object? payload,
  }) {
    if (kind.requiresCommittedSemantics &&
        semantics != TurnEventSemantics.committed) {
      throw TurnProtocolException('$kind must be committed');
    }
    final event = TurnEvent(
      runId: runId,
      attemptId: attemptId,
      sessionId: sessionId,
      storyLineId: storyLineId,
      sequence: _nextSequence++,
      baseRevision: baseRevision,
      kind: kind,
      semantics: semantics,
      payload: payload,
    );
    _events.add(event);
    return event;
  }

  void _requireActiveAttempt() {
    if (_attempts.isEmpty) {
      throw TurnProtocolException('run $runId has no active attempt');
    }
  }

  void _requireNewAttemptId(String attemptId) {
    _requireId(attemptId, 'attemptId');
    if (_attempts.any((attempt) => attempt.attemptId == attemptId)) {
      throw TurnProtocolException('attempt id $attemptId is already used');
    }
  }

  void _replaceLastAttempt(TurnAttemptPhase phase, {String? errorCode}) {
    final current = _attempts.removeLast();
    _attempts.add(
      current.copyWith(phase: phase, errorCode: errorCode),
    );
  }
}

enum TurnEventDropReason {
  staleRun,
  scopeMismatch,
  duplicate,
  outOfOrder,
  afterTerminal,
  invalidSemantics,
}

class TurnEventDelivery {
  final TurnEvent? event;
  final TurnEventDropReason? dropReason;

  const TurnEventDelivery.accepted(this.event) : dropReason = null;
  const TurnEventDelivery.dropped(this.dropReason) : event = null;

  bool get accepted => event != null;
}

/// Minimal replay/dedup gate for a UI controller or event consumer.
///
/// It fails closed on gaps: if sequence 8 arrives after sequence 10, it is
/// dropped rather than allowing an old token or terminal event to rewind the
/// consumer.  A repository can replay from a durable event journal if it needs
/// gap filling; this class intentionally does not pretend to be that journal.
class TurnEventInbox {
  final String runId;
  final String sessionId;
  final String storyLineId;
  final List<TurnEvent> _accepted = <TurnEvent>[];
  int? _lastSequence;
  bool _terminal = false;

  TurnEventInbox({
    required this.runId,
    required this.sessionId,
    required this.storyLineId,
  }) {
    _requireId(runId, 'runId');
    _requireId(sessionId, 'sessionId');
    _requireId(storyLineId, 'storyLineId');
  }

  int? get lastSequence => _lastSequence;
  bool get isTerminal => _terminal;
  List<TurnEvent> get acceptedEvents => List.unmodifiable(_accepted);

  TurnEventDelivery ingest(TurnEvent event) {
    if (event.runId != runId) {
      return const TurnEventDelivery.dropped(TurnEventDropReason.staleRun);
    }
    if (event.sessionId != sessionId || event.storyLineId != storyLineId) {
      return const TurnEventDelivery.dropped(
        TurnEventDropReason.scopeMismatch,
      );
    }
    if (_terminal) {
      // A failed attempt is represented by a terminal turnFailed event, but
      // the same run may explicitly retry with a new attempt.  Let that one
      // attemptStarted event reopen the consumer; all other events remain
      // fail-closed until then.
      if (event.kind == TurnEventKind.attemptStarted &&
          _accepted.isNotEmpty &&
          _accepted.last.kind == TurnEventKind.turnFailed) {
        _terminal = false;
      } else {
        return const TurnEventDelivery.dropped(
          TurnEventDropReason.afterTerminal,
        );
      }
    }
    if (event.kind.requiresCommittedSemantics &&
        event.semantics != TurnEventSemantics.committed) {
      return const TurnEventDelivery.dropped(
        TurnEventDropReason.invalidSemantics,
      );
    }
    final previous = _lastSequence;
    if (previous != null && event.sequence <= previous) {
      return TurnEventDelivery.dropped(
        event.sequence == previous
            ? TurnEventDropReason.duplicate
            : TurnEventDropReason.outOfOrder,
      );
    }
    _lastSequence = event.sequence;
    _accepted.add(event);
    if (event.isTerminal) _terminal = true;
    return TurnEventDelivery.accepted(event);
  }
}

class TurnProtocolException implements Exception {
  final String message;

  const TurnProtocolException(this.message);

  @override
  String toString() => 'TurnProtocolException: $message';
}

class TurnScopeException extends TurnProtocolException {
  const TurnScopeException(super.message);
}

class TurnDuplicateEffectException extends TurnProtocolException {
  const TurnDuplicateEffectException(super.message);
}

void _requireId(String value, String name) {
  if (value.trim().isEmpty) {
    throw ArgumentError('$name must not be empty');
  }
}
