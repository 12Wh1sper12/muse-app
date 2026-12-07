/// Deferred writes for the optional TurnRun commit boundary.
///
/// The real coordinator entry records a frozen, scoped working-copy patch.
/// The message-only adapter remains available to older in-process producers.
/// Both are applied inside the repository's short CAS transaction, with no
/// network request held inside that transaction. Feature-off generation still
/// uses its existing direct writes.
library turn_commit_buffer;

import 'package:drift/drift.dart';

import 'chat/quarantine.dart';
import 'db/app_database.dart';
import 'effective_history.dart';
import 'message_deletion.dart';
import 'session_contract.dart';
import 'turn_working_copy.dart';

enum TurnMessageMutationKind { insert, update, delete }

class TurnMessageMutation {
  final TurnMessageMutationKind kind;
  final String id;
  final String sessionId;
  final String storyLineId;
  final MessagesCompanion? values;

  const TurnMessageMutation({
    required this.kind,
    required this.id,
    required this.sessionId,
    required this.storyLineId,
    this.values,
  });
}

/// Captures deferred writes made while a coordinator producer is running.
///
/// Scope is fixed when the buffer is created.  Every operation repeats the
/// scope explicitly so a producer cannot accidentally stage a message for a
/// different session or story line. A full business patch is frozen once and
/// cannot be mixed with the message-only adapter's ordered mutations.
class TurnCommitBuffer {
  final String sessionId;
  final String storyLineId;
  final List<TurnMessageMutation> _mutations = <TurnMessageMutation>[];
  final Map<String, QuarantineAuditsCompanion> _quarantineAudits = {};
  final StrictAgentTurn? strictAgent;
  TurnBusinessPatch? _businessPatch;
  Map<String, dynamic>? _modelSnapshot;

  TurnCommitBuffer(
      {required this.sessionId, required this.storyLineId, this.strictAgent}) {
    _requireId(sessionId, 'sessionId');
    _requireId(storyLineId, 'storyLineId');
  }

  List<TurnMessageMutation> get mutations => List.unmodifiable(_mutations);

  bool get isEmpty => _mutations.isEmpty && _businessPatch == null;

  TurnBusinessPatch? get businessPatch => _businessPatch;
  Map<String, dynamic>? get modelSnapshot => _modelSnapshot;

  void attachModelSnapshot(Map<String, dynamic> reference) {
    if (strictAgent == null ||
        _modelSnapshot != null ||
        reference['session_id'] != sessionId ||
        reference['story_line_id'] != storyLineId) {
      throw StateError('model snapshot does not match the strict turn buffer');
    }
    _modelSnapshot = Map.unmodifiable(reference);
  }

  /// A frozen working copy is the sole producer for this buffer. Mixing it
  /// with the old message-only adapter would apply each message twice.
  void attachBusinessPatch(TurnBusinessPatch patch) {
    if (_businessPatch != null ||
        _mutations.isNotEmpty ||
        _quarantineAudits.isNotEmpty ||
        patch.sessionId != sessionId ||
        patch.storyLineId != storyLineId) {
      throw StateError('business patch does not match an empty turn buffer');
    }
    _businessPatch = patch;
  }

  void insertMessage({
    required String id,
    required String sessionId,
    required String storyLineId,
    required MessagesCompanion values,
  }) {
    _stage(
      TurnMessageMutation(
        kind: TurnMessageMutationKind.insert,
        id: id,
        sessionId: sessionId,
        storyLineId: storyLineId,
        values: values,
      ),
    );
  }

  void updateMessage({
    required String id,
    required String sessionId,
    required String storyLineId,
    required MessagesCompanion values,
  }) {
    _stage(
      TurnMessageMutation(
        kind: TurnMessageMutationKind.update,
        id: id,
        sessionId: sessionId,
        storyLineId: storyLineId,
        values: values,
      ),
    );
  }

  void deleteMessage({
    required String id,
    required String sessionId,
    required String storyLineId,
  }) {
    _stage(
      TurnMessageMutation(
        kind: TurnMessageMutationKind.delete,
        id: id,
        sessionId: sessionId,
        storyLineId: storyLineId,
      ),
    );
  }

  void stageQuarantineAudit(QuarantineAuditsCompanion audit) {
    if (_businessPatch != null ||
        audit.sessionId.value != sessionId ||
        audit.storyLineId.value != storyLineId ||
        audit.action.value != QuarantineAction.quarantined.code ||
        !audit.reasonSummary.present ||
        !isQuarantineHitSummary(audit.reasonSummary.value) ||
        _quarantineAudits.containsKey(audit.messageId.value)) {
      throw const TurnWorkingCopyScopeException(
          'invalid staged quarantine audit');
    }
    _quarantineAudits[audit.messageId.value] = audit;
  }

  /// Applies all captured mutations in the caller's existing transaction.
  ///
  /// The buffer deliberately does not remember that an application succeeded.
  /// The caller's transaction may still roll back after this method returns
  /// (for example while appending the terminal event), in which case a retry
  /// must apply the same mutations again.  The repository's committed-run
  /// fast path provides the idempotence for a successful replay.
  Future<void> apply(AppDatabase db) async {
    if (_businessPatch != null) {
      await _businessPatch!
          .apply(db, frozenModelParams: _modelSnapshot != null);
      return;
    }
    final before = _quarantineAudits.isEmpty
        ? null
        : await readEffectiveHistoryState(db, sessionId, storyLineId);
    final deleted = <String, Message>{};
    final auditedIds = <String>{};
    for (final mutation in _mutations) {
      switch (mutation.kind) {
        case TurnMessageMutationKind.insert:
          final values = mutation.values!;
          if (values.visibility.present &&
              values.visibility.value == 'quarantined') {
            final audit = _quarantineAudits[mutation.id];
            if (audit == null ||
                !values.characterId.present ||
                audit.characterId.value != values.characterId.value ||
                !values.quarantineReason.present ||
                audit.reasonSummary.value != values.quarantineReason.value) {
              throw const TurnWorkingCopyScopeException(
                  'quarantine audit is missing');
            }
            auditedIds.add(mutation.id);
          }
          await db.into(db.messages).insert(values);
          deleted.remove(mutation.id);
        case TurnMessageMutationKind.update:
          await (db.update(db.messages)
                ..where((t) =>
                    t.id.equals(mutation.id) &
                    t.sessionId.equals(mutation.sessionId) &
                    t.storyLineId.equals(mutation.storyLineId)))
              .write(mutation.values!);
        case TurnMessageMutationKind.delete:
          auditedIds.remove(mutation.id);
          final removed = await (db.delete(db.messages)
                ..where((t) =>
                    t.id.equals(mutation.id) &
                    t.sessionId.equals(mutation.sessionId) &
                    t.storyLineId.equals(mutation.storyLineId)))
              .goAndReturn();
          for (final row in removed) {
            deleted[row.id] = row;
          }
      }
    }
    await cleanDeletedMessageReferences(db, deleted.values,
        historyReplaced: true);
    if (before != null) {
      if (auditedIds.length != _quarantineAudits.length) {
        throw const TurnWorkingCopyScopeException(
            'quarantine audit has no message');
      }
      final after = await readEffectiveHistoryState(db, sessionId, storyLineId);
      for (final audit in _quarantineAudits.values) {
        await db.into(db.quarantineAudits).insert(audit.copyWith(
              effectiveHistoryRevisionBefore: Value(before.revision),
              effectiveHistoryRevisionAfter: Value(
                  before.revision + (after.digest == before.digest ? 0 : 1)),
            ));
      }
    }
  }

  void _stage(TurnMessageMutation mutation) {
    if (_businessPatch != null) {
      throw StateError('turn business buffer is frozen');
    }
    _requireId(mutation.id, 'messageId');
    if (mutation.sessionId != sessionId ||
        mutation.storyLineId != storyLineId) {
      throw StateError('message mutation is outside turn scope');
    }
    if (mutation.kind != TurnMessageMutationKind.delete &&
        mutation.values == null) {
      throw StateError('message mutation values are required');
    }
    if (mutation.kind == TurnMessageMutationKind.insert) {
      final values = mutation.values!;
      if (!values.id.present ||
          values.id.value != mutation.id ||
          !values.sessionId.present ||
          values.sessionId.value != mutation.sessionId ||
          !values.storyLineId.present ||
          values.storyLineId.value != mutation.storyLineId) {
        throw StateError('inserted message does not match turn scope');
      }
    }
    if (mutation.kind == TurnMessageMutationKind.update) {
      // The target identity is carried by the staged mutation and is also
      // used by [apply] to build a scope-qualified WHERE clause.  Allowing a
      // companion to carry any of these columns would make the update change
      // the row's identity after that predicate had been checked.  Reject
      // the companion instead of silently dropping fields so callers cannot
      // mistake an ignored identity write for a successful mutation.
      final values = mutation.values!;
      if (values.id.present ||
          values.sessionId.present ||
          values.storyLineId.present) {
        throw StateError('message identity columns cannot be updated');
      }
      if (values.visibility.present || values.quarantineReason.present) {
        throw const TurnWorkingCopyScopeException(
            'quarantine visibility requires a user resolution');
      }
    }
    _mutations.add(mutation);
  }
}

void _requireId(String value, String name) {
  if (value.trim().isEmpty) throw ArgumentError('$name must not be empty');
}
