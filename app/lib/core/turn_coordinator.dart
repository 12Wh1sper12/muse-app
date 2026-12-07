/// Feature-gated bridge from the existing generation callback path to the
/// TurnRun protocol.
///
/// The legacy generator still owns prompt construction and message writes. It
/// is invoked as a producer through [execute], while this coordinator owns
/// run identity, lease/CAS, effect keys and durable event sequencing. This is
/// intentionally a compatibility boundary: callers can keep using
/// `handleUser` unchanged until they opt into the coordinator.
library turn_coordinator;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'agent/projection.dart';
import 'agent_binding.dart' show AgentBindingException;
import 'chat/character_turn.dart';
import 'chat/worldbook_scope.dart';
import 'chat/worldbook_source_policy.dart';
import 'llm/llm.dart';
import 'session_contract.dart';
import 'turn_commit_buffer.dart';
import 'turn_lease_heartbeat.dart';
import 'turn_model_snapshot.dart';
import 'turn_repository.dart';
import 'turn_run_protocol.dart';
import 'turn_working_copy.dart';
import 'util.dart';

/// Phase 4b made the coordinator the default chat commit boundary.
///
/// Use `--dart-define=MUSE_TURN_COORDINATOR=false` as the compile-time fallback
/// for legacy sessions. Strict sessions always use the coordinator.
const bool turnCoordinatorDefaultEnabled =
    bool.fromEnvironment('MUSE_TURN_COORDINATOR', defaultValue: true);

typedef TurnGenerationProducer = Future<List<SpeakerResult>> Function(
  GenerationEvents events,
);

/// Internal capability provided only by the durable turn producer bridge.
abstract interface class TurnModelPreparation {
  Future<void> prepareModelSnapshot(Map<String, dynamic> snapshot,
      {required String? retryRunId,
      required Future<void> Function() revalidate});
}

class TurnCoordinatorResult {
  final List<SpeakerResult> results;
  final TurnRunState state;
  final TurnCommitResult? commit;
  final List<TurnEvent> events;

  const TurnCoordinatorResult({
    required this.results,
    required this.state,
    required this.commit,
    required this.events,
  });

  bool get committed => commit?.didCommit ?? false;
}

class TurnCoordinator {
  final TurnRepository repository;
  final String ownerId;
  final Duration leaseDuration;
  final TurnLeaseSchedule heartbeatSchedule;

  const TurnCoordinator({
    required this.repository,
    required this.ownerId,
    this.leaseDuration = const Duration(minutes: 2),
    this.heartbeatSchedule = scheduleTurnLease,
  });

  /// Capture a run, execute the existing producer outside the commit
  /// transaction, then perform a short repository CAS and flush committed
  /// callbacks only after success.
  Future<TurnCoordinatorResult> execute({
    required String sessionId,
    required String storyLineId,
    required TurnGenerationProducer produce,
    GenerationEvents? events,
    String? runId,
    String? attemptId,
    CancelToken? cancelToken,
    TurnCommitBuffer? commitBuffer,
    bool persistProvisionalText = true,
  }) async {
    final actualRunId = runId ?? 'run_${newId()}';
    final actualAttemptId = attemptId ?? 'attempt_${newId()}';
    final messageBuffer = commitBuffer ??
        TurnCommitBuffer(sessionId: sessionId, storyLineId: storyLineId);
    if (messageBuffer.sessionId != sessionId ||
        messageBuffer.storyLineId != storyLineId) {
      throw const TurnRepositoryScopeException(
          'message buffer is outside coordinator scope');
    }
    final acquired = await repository.acquire(
      sessionId: sessionId,
      storyLineId: storyLineId,
      runId: actualRunId,
      ownerId: ownerId,
      leaseDuration: leaseDuration,
    );
    await repository.startAttempt(
      runId: actualRunId,
      ownerId: ownerId,
      attemptId: actualAttemptId,
      leaseDuration: leaseDuration,
    );

    // A retry keeps the run identity and its journal.  The in-memory machine
    // is new for each execute call, so continue after the persisted event
    // sequence instead of restarting at zero (which would be rejected as a
    // sequence/content mismatch and leave the new attempt failed).
    final priorEvents = await repository.readEvents(actualRunId);
    final initialSequence =
        priorEvents.isEmpty ? 0 : priorEvents.last.sequence + 1;

    final machine = TurnRunMachine.create(
      runId: actualRunId,
      sessionId: sessionId,
      storyLineId: storyLineId,
      baseRevision: acquired.baseRevision,
      initialSequence: initialSequence,
    );
    machine.start(actualAttemptId);
    final effectiveCancel = cancelToken ?? CancelToken();
    Map<String, dynamic>? modelSnapshot;
    final bridge = _GenerationBridge(
      delegate: events,
      machine: machine,
      runId: actualRunId,
      attemptId: actualAttemptId,
      storyLineId: storyLineId,
      cancelToken: effectiveCancel,
      persistProvisionalText: persistProvisionalText,
      prepareModelSnapshot: (snapshot, retryRunId, revalidate) async {
        if (modelSnapshot != null || effectiveCancel.isCancelled) {
          throw const TurnRepositoryScopeException(
              'model operation cannot be prepared');
        }
        final reference = turnModelSnapshotReference(snapshot);
        final event = machine.previewModelPreparation(
            retryRunId == null ? snapshot : reference,
            retry: retryRunId != null);
        await repository.prepareModelOperation(
          ownerId: ownerId,
          events: [...machine.events, event],
          retryRunId: retryRunId,
          revalidate: revalidate,
        );
        machine.recordModelPreparation(event);
        messageBuffer.attachModelSnapshot(reference);
        modelSnapshot = reference;
      },
    );
    final heartbeat = TurnLeaseHeartbeat(
      interval: Duration(
          microseconds:
              (leaseDuration.inMicroseconds ~/ 3).clamp(1000, 40000000)),
      schedule: heartbeatSchedule,
      renew: () => repository.renewLease(
        runId: actualRunId,
        ownerId: ownerId,
        attemptId: actualAttemptId,
        leaseDuration: leaseDuration,
      ),
      onLost: (_) {
        // Failure is recorded by the heartbeat before cancellation listeners
        // run, so lease loss is never presented as an ordinary user stop.
        effectiveCancel.cancel();
      },
    );
    void stopForCancel() {
      // stop sets the latch synchronously; finalization awaits any renewal.
      heartbeat.stop();
    }

    effectiveCancel.addListener(stopForCancel);
    heartbeat.start();
    List<SpeakerResult> results = const [];
    TurnCommitResult? commitResult;
    var durableCommitStarted = false;

    try {
      results = await produce(bridge);
      bridge.finishProvisionalSamples();
      await heartbeat.stop();
      if (heartbeat.error != null) throw const TurnLeaseLostException();
      if (effectiveCancel.isCancelled) throw const _TurnCancelledException();
      if (bridge.errorMessage != null) {
        throw TurnCoordinatorProducerException(bridge.errorMessage!);
      }
      if (bridge.stageError != null) {
        throw bridge.stageError!;
      }
      if (effectiveCancel.isCancelled) {
        machine.requestCancel();
        machine.completeCancellation();
        await repository.markCancelled(
          runId: actualRunId,
          ownerId: ownerId,
          attemptId: actualAttemptId,
        );
        await repository.appendEvents(machine.events);
        bridge.flushCancelled();
      } else {
        // Grant the short commit a fresh lease after the serial heartbeat has
        // stopped. No in-flight renewal can run after terminal writes.
        try {
          await repository.renewLease(
            runId: actualRunId,
            ownerId: ownerId,
            attemptId: actualAttemptId,
            leaseDuration: leaseDuration,
          );
        } catch (_) {
          effectiveCancel.cancel();
          throw const TurnLeaseLostException();
        }
        // Stage in the machine and repository before opening the short CAS
        // transaction. A duplicate message id/fingerprint is a no-op.
        final stagedEffects = <TurnEffect>[
          ...bridge.effects,
          if (messageBuffer.businessPatch != null)
            messageBuffer.businessPatch!.effect(actualRunId, actualAttemptId),
        ];
        for (final effect in stagedEffects) {
          machine.stageEffect(effect);
          await repository.stageEffect(effect, ownerId: ownerId);
        }
        if (effectiveCancel.isCancelled) throw const _TurnCancelledException();
        machine.beginCommit();
        await repository.beginCommit(
          runId: actualRunId,
          ownerId: ownerId,
          attemptId: actualAttemptId,
        );
        // Persist provisional events before CAS so a retry can replay the
        // exact sequence. The repository commit remains free of network work.
        await repository.appendEvents(machine.events);
        if (effectiveCancel.isCancelled) throw const _TurnCancelledException();
        commitResult = await repository.commit(
          runId: actualRunId,
          ownerId: ownerId,
          attemptId: actualAttemptId,
          baseRevision: acquired.baseRevision,
          messageBuffer: messageBuffer,
          onTransactionStart: () {
            if (effectiveCancel.isCancelled) {
              throw const _TurnCancelledException();
            }
            durableCommitStarted = true;
          },
          buildTerminalEvents: (actual, committed) => committed == null
              ? [machine.previewConflictEvent(actual)]
              : machine.previewCommittedEvents(committed,
                  modelSnapshot: modelSnapshot),
        );
        if (commitResult.didCommit) {
          machine.commit(
            actualRevision: acquired.baseRevision,
            committedRevision: commitResult.committedRevision!,
            modelSnapshot: modelSnapshot,
          );
          await repository.appendEvents(
            machine.events.skip(bridge.persistedEventCount),
          );
          bridge.persistedEventCount = machine.events.length;
          bridge.flushCommitted();
        } else {
          final conflict = commitResult.conflict!;
          machine.commit(
            actualRevision: conflict.actual,
            committedRevision: conflict.actual.next(),
          );
          await repository.appendEvents(
            machine.events.skip(bridge.persistedEventCount),
          );
          bridge.persistedEventCount = machine.events.length;
          bridge.flushFailed('revision_conflict');
        }
      }
    } catch (error) {
      bridge.finishProvisionalSamples();
      await heartbeat.stop();
      final leaseLost =
          heartbeat.error != null || error is TurnLeaseLostException;
      // A cancelled producer wins a late provider exception. Otherwise leave
      // the run retryable and retain staged keys for a DB/CAS retry.
      final producerWasCancelled =
          !leaseLost && effectiveCancel.isCancelled && !durableCommitStarted;
      if (!machine.state.isTerminal &&
          !producerWasCancelled &&
          machine.state.phase != TurnRunPhase.cancelling) {
        final code = leaseLost ? 'lease_lost' : _errorCode(error);
        // Effects produced before a provider/parse failure are provisional and
        // must be discarded.  Retention is only safe once the short commit
        // phase has started: then a database/terminal-event failure can retry
        // the exact same keys with the same buffer.  A new attempt still
        // clears retained keys by default in [TurnRepository.startAttempt].
        final retainStagedEffects =
            machine.state.phase == TurnRunPhase.committing &&
                error is! StrictAgentGateException;
        try {
          machine.fail(code, retainStagedEffects: retainStagedEffects);
          await repository.markFailed(
            runId: actualRunId,
            ownerId: ownerId,
            attemptId: actualAttemptId,
            errorCode: code,
            retainStagedEffects: retainStagedEffects,
          );
          await repository.appendEvents(
            machine.events.skip(bridge.persistedEventCount),
          );
          bridge.persistedEventCount = machine.events.length;
        } catch (_) {
          // Preserve the original producer/DB error for the UI. The journal
          // is best effort here; stale recovery remains fail-closed.
        }
        bridge.flushFailed(code,
            message: switch (error) {
              StrictAgentGateException() => error.message,
              AgentBindingException() => error.message,
          TurnWorkingCopyWorldbookScopeException() ||
          WorldbookScopeException() ||
              WorldbookSourcePolicyException() =>
                error.toString(),
              CapabilityScopeViolation() when code == 'scope_violation' =>
                '$code: ${error.message}',
              TurnCoordinatorProducerException()
                  when code == _directorScopeViolation =>
                error.message,
              _ => code,
            });
      } else if (!machine.state.isTerminal) {
        try {
          if (machine.state.phase == TurnRunPhase.running ||
              machine.state.phase == TurnRunPhase.committing) {
            machine.requestCancel(beforeDurableCommit: !durableCommitStarted);
          }
          machine.completeCancellation();
          await repository.markCancelled(
            runId: actualRunId,
            ownerId: ownerId,
            attemptId: actualAttemptId,
          );
          await repository.appendEvents(
            machine.events.skip(bridge.persistedEventCount),
          );
          bridge.persistedEventCount = machine.events.length;
        } catch (_) {}
        bridge.flushCancelled();
      } else if (machine.state.phase == TurnRunPhase.cancelled) {
        // A transient SQL failure after the in-memory cancel marker must not
        // leave the run's lease active. Retry the idempotent terminal write.
        try {
          await repository.markCancelled(
              runId: actualRunId, ownerId: ownerId, attemptId: actualAttemptId);
          await repository
              .appendEvents(machine.events.skip(bridge.persistedEventCount));
          bridge.persistedEventCount = machine.events.length;
        } catch (_) {}
        bridge.flushCancelled();
      }
    } finally {
      await heartbeat.stop();
      effectiveCancel.removeListener(stopForCancel);
      bridge.close();
    }

    return TurnCoordinatorResult(
      // A legacy producer's SpeakerResult is provisional. Only the durable
      // commit result grants callers permission to expose it as persisted.
      results: commitResult?.didCommit == true
          ? results
              .where((result) => result.content.isNotEmpty)
              .toList(growable: false)
          : const [],
      state: machine.state,
      commit: commitResult,
      events: machine.events,
    );
  }

  Future<List<SpeakerResult>> run({
    required String sessionId,
    required String storyLineId,
    required TurnGenerationProducer produce,
    GenerationEvents? events,
    String? runId,
    String? attemptId,
    CancelToken? cancelToken,
    TurnCommitBuffer? commitBuffer,
    bool persistProvisionalText = true,
  }) async {
    final result = await execute(
      sessionId: sessionId,
      storyLineId: storyLineId,
      produce: produce,
      events: events,
      runId: runId,
      attemptId: attemptId,
      cancelToken: cancelToken,
      commitBuffer: commitBuffer,
      persistProvisionalText: persistProvisionalText,
    );
    return result.results;
  }
}

class _GenerationBridge
    implements
        GenerationEvents,
        DirectorBatchEvents,
        QuarantineTurnEvents,
        TurnModelPreparation {
  final GenerationEvents? delegate;
  final TurnRunMachine machine;
  final String runId;
  final String attemptId;
  final String storyLineId;
  final CancelToken cancelToken;
  final bool persistProvisionalText;
  final Future<void> Function(
          Map<String, dynamic>, String?, Future<void> Function())
      _prepareModelSnapshot;
  final List<TurnEffect> effects = <TurnEffect>[];
  final List<void Function()> _committedCallbacks = <void Function()>[];
  static const _maxProvisionalSample = 512;
  final Set<String> _provisionalSpeakers = <String>{};
  final Set<String> _emittedProvisionalTokens = <String>{};
  final Map<String, StringBuffer> _provisionalSamples = {};
  String? stageError;
  String? errorMessage;
  int persistedEventCount = 0;
  bool _doneRequested = false;
  bool _closed = false;
  bool get _accepting => !_closed && !cancelToken.isCancelled;
  void close() => _closed = true;

  _GenerationBridge({
    required this.delegate,
    required this.machine,
    required this.runId,
    required this.attemptId,
    required this.storyLineId,
    required this.cancelToken,
    required this.persistProvisionalText,
    required Future<void> Function(
            Map<String, dynamic>, String?, Future<void> Function())
        prepareModelSnapshot,
  }) : _prepareModelSnapshot = prepareModelSnapshot;

  @override
  Future<void> prepareModelSnapshot(Map<String, dynamic> snapshot,
          {required String? retryRunId,
          required Future<void> Function() revalidate}) =>
      _prepareModelSnapshot(snapshot, retryRunId, revalidate);

  @override
  void onSpeakerStart(String characterId, String characterName) {
    if (!_accepting) return;
    _provisionalSpeakers.add(characterId);
    delegate?.onSpeakerStart(characterId, characterName);
  }

  @override
  void onToken(String characterId, String token) {
    if (!_accepting) return;
    _provisionalSpeakers.add(characterId);
    if (!persistProvisionalText) {
      _emitProvisionalSample(characterId, '');
    } else if (!_emittedProvisionalTokens.contains(characterId)) {
      final sample = _provisionalSamples.putIfAbsent(characterId, StringBuffer.new);
      final available = _maxProvisionalSample - sample.length;
      if (available > 0) {
        sample.write(token.length <= available ? token : token.substring(0, available));
      }
    }
    delegate?.onToken(characterId, token);
  }

  void _emitProvisionalSample(String characterId, String sample) {
    if (!_emittedProvisionalTokens.add(characterId)) return;
    try {
      machine.emitProvisionalToken(sample, speakerId: characterId);
    } catch (error) {
      stageError ??= error.toString();
    }
  }

  void _finishProvisionalSample(String characterId) {
    final buffer = _provisionalSamples.remove(characterId);
    if (buffer == null) return;
    var sample = buffer.toString();
    if (sample.isNotEmpty) {
      final last = sample.codeUnitAt(sample.length - 1);
      if (last >= 0xD800 && last <= 0xDBFF) {
        sample = sample.substring(0, sample.length - 1);
      }
    }
    _emitProvisionalSample(characterId, sample);
  }

  void finishProvisionalSamples() {
    for (final characterId in _provisionalSamples.keys.toList()) {
      _finishProvisionalSample(characterId);
    }
  }

  @override
  void onSpeakerEnd(String characterId, String messageId, String content) {
    if (!_accepting) return;
    _finishProvisionalSample(characterId);
    // No row is inserted for empty output. Its empty callback is a transient
    // placeholder cleanup, never an assistant-message effect.
    if (content.isEmpty) {
      _committedCallbacks
          .add(() => delegate?.onSpeakerEnd(characterId, '', ''));
      return;
    }
    final fingerprint = sha256
        .convert(utf8.encode('$storyLineId|$characterId|$content'))
        .toString();
    effects.add(TurnEffect(
      effectId: messageId,
      runId: runId,
      attemptId: attemptId,
      storyLineId: storyLineId,
      kind: 'assistant_message',
      fingerprint: fingerprint,
    ));
    _committedCallbacks
        .add(() => delegate?.onSpeakerEnd(characterId, messageId, content));
  }

  @override
  void onChoices(List<Map<String, String>> choices) {
    if (_accepting) _committedCallbacks.add(() => delegate?.onChoices(choices));
  }

  @override
  void onQuarantined(String messageId, String reason) {
    final observer = delegate;
    if (_accepting && observer is QuarantineTurnEvents) {
      _committedCallbacks.add(() =>
          (observer as QuarantineTurnEvents).onQuarantined(messageId, reason));
    }
  }

  @override
  void onError(String content) {
    if (!_accepting) return;
    errorMessage ??= content;
    _committedCallbacks.add(() => delegate?.onError(content));
  }

  @override
  void onDone() {
    if (_accepting) _doneRequested = true;
  }

  @override
  void onContentRuleViolations(List<Map<String, dynamic>> violations) {
    if (_accepting) delegate?.onContentRuleViolations(violations);
  }

  @override
  void onReview(String characterId, Map<String, dynamic> review) {
    if (_accepting) delegate?.onReview(characterId, review);
  }

  @override
  void onActorStateUpdate(List<Map<String, dynamic>> updates) {
    if (_accepting) {
      _committedCallbacks.add(() => delegate?.onActorStateUpdate(updates));
    }
  }

  @override
  void onDiceResult(String characterId, String messageId, String content) {
    if (_accepting) {
      _committedCallbacks
          .add(() => delegate?.onDiceResult(characterId, messageId, content));
    }
  }

  @override
  void onMonologue(String characterId, String messageId, String content) {
    if (_accepting) {
      _committedCallbacks
          .add(() => delegate?.onMonologue(characterId, messageId, content));
    }
  }

  @override
  void onDirectorBatchIdentity(String id) {
    if (_accepting && delegate is DirectorBatchEvents) {
      (delegate as DirectorBatchEvents).onDirectorBatchIdentity(id);
    }
  }

  @override
  void onDirectorLedger(String messageId, String content) {
    if (_accepting) {
      _committedCallbacks
          .add(() => delegate?.onDirectorLedger(messageId, content));
    }
  }

  @override
  void onRelationshipLedger(String messageId, String content) {
    if (_accepting) {
      _committedCallbacks
          .add(() => delegate?.onRelationshipLedger(messageId, content));
    }
  }

  @override
  void onSuspicionLedger(String messageId, String content) {
    if (_accepting) {
      _committedCallbacks
          .add(() => delegate?.onSuspicionLedger(messageId, content));
    }
  }

  void flushCommitted() {
    _closed = true;
    for (final callback in _committedCallbacks) {
      callback();
    }
    if (_doneRequested) delegate?.onDone();
    _committedCallbacks.clear();
    _provisionalSpeakers.clear();
  }

  void flushFailed(String errorCode, {String? message}) {
    _closed = true;
    _discardProvisional();
    final target = delegate;
    if (target is GenerationFailureEvents) {
      (target as GenerationFailureEvents)
          .onFailure(errorCode, message ?? errorCode);
    } else {
      target?.onError(message ?? errorCode);
    }
    delegate?.onDone();
    _committedCallbacks.clear();
  }

  void flushCancelled() {
    _closed = true;
    _discardProvisional();
    delegate?.onDone();
    _committedCallbacks.clear();
  }

  void _discardProvisional() {
    for (final characterId in _provisionalSpeakers) {
      // Empty identity/content explicitly retracts provisional UI output;
      // it cannot be mistaken for a committed database row.
      delegate?.onSpeakerEnd(characterId, '', '');
    }
    _provisionalSpeakers.clear();
  }
}

const _directorScopeViolation = 'director_scope_violation';

String _errorCode(Object error) {
  if (error is StrictAgentGateException) return error.code;
  if (error is AgentBindingException) return error.code;
  if (error is TurnWorkingCopyWorldbookScopeException ||
      error is WorldbookScopeException ||
      error is WorldbookSourcePolicyException) {
    return 'worldbook_scope_invalid';
  }
  if (error is CapabilityScopeViolation) return 'scope_violation';
  if (error is TurnCoordinatorProducerException) {
    if (error.message.startsWith(_directorScopeViolation)) {
      return _directorScopeViolation;
    }
    if (EmptyReplyReason.fromCode(error.message) != null) return error.message;
  }
  if (error is TurnSnapshotConflictException) return 'snapshot_conflict';
  if (error is TurnWorkingCopyScopeException) return 'scope_violation';
  if (error is TurnStaleRunException) return 'stale_run';
  if (error is TurnRepositoryScopeException) return 'scope_violation';
  if (error is TurnEventSequenceException) return 'event_sequence';
  if (error is TurnProtocolException) return 'turn_protocol';
  return 'provider_or_commit_error';
}

class TurnCoordinatorProducerException implements Exception {
  final String message;

  const TurnCoordinatorProducerException(this.message);

  @override
  String toString() => 'TurnCoordinatorProducerException: $message';
}

class TurnLeaseLostException implements Exception {
  const TurnLeaseLostException();
}

class _TurnCancelledException implements Exception {
  const _TurnCancelledException();
}
