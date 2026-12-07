import 'package:drift/drift.dart';

import 'chat/story_line.dart';
import 'db/app_database.dart';
import 'effective_history.dart';
import 'session_contract.dart';
import 'tokens.dart';

/// Engineering triggers, not protocol invariants. Callers may tune either one.
const scopedSummaryMessageTrigger = 12;
const scopedSummaryTokenTrigger = 3000;

enum ScopedSummaryRefreshStatus {
  unchanged,
  belowThreshold,
  rebuilt,
  extended,
  conflict,
}

class ScopedSummaryKey {
  final String sessionId;
  final String storyLineId;
  final String? characterId;

  const ScopedSummaryKey.public(this.sessionId, this.storyLineId)
      : characterId = null;
  const ScopedSummaryKey.private(
      this.sessionId, this.storyLineId, String ownerCharacterId)
      : characterId = ownerCharacterId;

  bool get isPrivate => characterId != null;

  @override
  bool operator ==(Object other) =>
      other is ScopedSummaryKey &&
      other.sessionId == sessionId &&
      other.storyLineId == storyLineId &&
      other.characterId == characterId;

  @override
  int get hashCode => Object.hash(sessionId, storyLineId, characterId);
}

class ScopedSummaryRefreshResult {
  final ScopedSummaryRefreshStatus status;
  final ScopedSummaryInput? input;
  final ({int revision, String digest})? observedHistory;
  final String? fallbackReason;

  const ScopedSummaryRefreshResult({
    required this.status,
    required this.input,
    required this.observedHistory,
    this.fallbackReason,
  });

  String get summary => input?.text ?? '';
  int? get sourceRevision => input?.sourceRevision;
  String? get sourceDigest => input?.sourceDigest;
  bool get usedIncremental => status == ScopedSummaryRefreshStatus.extended;
}

class ScopedSummaryScopeException implements Exception {
  final String message;
  const ScopedSummaryScopeException(this.message);
  @override
  String toString() => 'ScopedSummaryScopeException: $message';
}

class ScopedSummaryConflictException implements Exception {
  final String message;
  const ScopedSummaryConflictException(this.message);
  @override
  String toString() => 'ScopedSummaryConflictException: $message';
}

typedef ScopedSummaryGenerator = Future<String> Function(
  String previousSummary,
  List<Map<String, dynamic>> messages,
);

class _Source {
  final List<Message> history;
  final int revision;
  final String digest;
  final Map<String, int> rowids;
  final int nonAppendRevision;
  final FixedAgentAuthorization? authorization;

  const _Source(this.history, this.revision, this.digest, this.rowids,
      this.nonAppendRevision, this.authorization);

  ({int revision, String digest}) get identity =>
      (revision: revision, digest: digest);

  int? get tailRowid => history.isEmpty ? null : rowids[history.last.id];
}

class _Row {
  final ConversationPublicSummary? publicRow;
  final CharacterPrivateSummary? privateRow;

  const _Row.public(this.publicRow) : privateRow = null;
  const _Row.private(this.privateRow) : publicRow = null;

  String get summary => publicRow?.summary ?? privateRow!.privateSummary;
  String? get cursorId => publicRow != null
      ? publicRow!.summaryCursorMessageId
      : privateRow!.summaryCursorMessageId;
  int? get cursorRowid => publicRow != null
      ? publicRow!.summaryCursorRowid
      : privateRow!.summaryCursorRowid;
  int get summaryRevision =>
      publicRow?.summaryRevision ?? privateRow!.summaryRevision;
  int get sourceRevision =>
      publicRow?.effectiveHistoryRevision ??
      privateRow!.effectiveHistoryRevision;
  String get sourceDigest =>
      publicRow?.effectiveHistoryDigest ?? privateRow!.effectiveHistoryDigest;
  String? get prefixId => publicRow != null
      ? publicRow!.summaryPrefixMessageId
      : privateRow!.summaryPrefixMessageId;
  int? get prefixRowid => publicRow != null
      ? publicRow!.summaryPrefixRowid
      : privateRow!.summaryPrefixRowid;
  String? get prefixDigest => publicRow != null
      ? publicRow!.summaryPrefixDigest
      : privateRow!.summaryPrefixDigest;
  int get revision => publicRow?.revision ?? privateRow!.revision;
  int? get nonAppendRevision => publicRow != null
      ? publicRow!.nonAppendRevision
      : privateRow!.nonAppendRevision;

  bool sameStoredRow(_Row other) =>
      publicRow == other.publicRow && privateRow == other.privateRow;
}

class _SummaryProof {
  final bool accepted;
  final int cursorIndex;
  final String reason;

  const _SummaryProof(this.accepted, this.cursorIndex, this.reason);
}

/// Recompute exactly one public/private scope. The source snapshot is
/// captured before model work and compared again in the short write transaction.
/// A stale source or row is an observable conflict and never produces a write.
Future<ScopedSummaryRefreshResult> refreshScopedSummary(
  AppDatabase db,
  ScopedSummaryKey key, {
  required ScopedSummaryGenerator generate,
  int messageTrigger = scopedSummaryMessageTrigger,
  int tokenTrigger = scopedSummaryTokenTrigger,
  FixedAgentAuthorization? expectedAuthorization,
  bool Function()? isCancelled,
  Future<void> Function()? beforeWrite,
}) async {
  if (messageTrigger <= 0 || tokenTrigger <= 0) {
    throw ArgumentError('summary triggers must be positive');
  }
  final initial = await db.transaction(() async {
    final source = await _readSource(db, key);
    return (source: source, row: await _readRow(db, key));
  });
  final source = initial.source;
  if (expectedAuthorization != null &&
      source.authorization != expectedAuthorization) {
    throw const ScopedSummaryScopeException('summary authorization changed');
  }
  final old = initial.row;
  final proof = _proveStoredSummary(source, old);
  final input = proof.accepted
      ? ScopedSummaryInput._(key, old!, source.authorization)
      : null;
  if (proof.accepted && proof.cursorIndex == source.history.length - 1) {
    return ScopedSummaryRefreshResult(
      status: ScopedSummaryRefreshStatus.unchanged,
      input: input,
      observedHistory: source.identity,
    );
  }
  final pending = proof.accepted
      ? source.history.skip(proof.cursorIndex + 1)
      : source.history;
  final pendingTokens = pending
      .map(_messageProjection)
      .fold<int>(0, (total, message) => total + countMessageTokens(message));
  final incremental =
      proof.accepted && old!.nonAppendRevision == source.nonAppendRevision;
  final fallbackReason = old == null || incremental
      ? null
      : !proof.accepted
          ? proof.reason
          : old.nonAppendRevision == null
              ? 'missing_mutation_evidence'
              : 'non_append_history_change';
  if (pending.isEmpty ||
      (pending.length < messageTrigger && pendingTokens < tokenTrigger)) {
    return ScopedSummaryRefreshResult(
      status: ScopedSummaryRefreshStatus.belowThreshold,
      input: input,
      observedHistory: source.identity,
      fallbackReason: fallbackReason,
    );
  }

  final messages =
      (incremental ? pending : source.history).map(_messageProjection).toList();
  if (isCancelled?.call() == true) {
    return ScopedSummaryRefreshResult(
      status: ScopedSummaryRefreshStatus.unchanged,
      input: input,
      observedHistory: source.identity,
    );
  }
  final summary =
      (await generate(incremental ? old.summary : '', messages)).trim();
  return db.transaction(() async {
    await beforeWrite?.call();
    final _Source current;
    try {
      current = await _readSource(db, key);
    } on ScopedSummaryScopeException {
      return const ScopedSummaryRefreshResult(
        status: ScopedSummaryRefreshStatus.conflict,
        input: null,
        observedHistory: null,
        fallbackReason: 'scope_changed',
      );
    }
    final currentRow = await _readRow(db, key);
    if (current.identity != source.identity ||
        current.tailRowid != source.tailRowid ||
        current.nonAppendRevision != source.nonAppendRevision ||
        current.authorization != source.authorization ||
        !_sameStoredRow(old, currentRow)) {
      return ScopedSummaryRefreshResult(
        status: ScopedSummaryRefreshStatus.conflict,
        input: current.authorization == source.authorization
            ? _provenInput(key, current, currentRow)
            : null,
        observedHistory: current.identity,
        fallbackReason: 'source_or_row_changed',
      );
    }
    if (summary.isEmpty || isCancelled?.call() == true) {
      return ScopedSummaryRefreshResult(
        status: ScopedSummaryRefreshStatus.unchanged,
        input: _provenInput(key, current, currentRow),
        observedHistory: current.identity,
        fallbackReason: fallbackReason,
      );
    }
    final cursor = current.history.last;
    await _writeRow(db, key, currentRow,
        summary: summary,
        cursor: cursor,
        cursorRowid: current.rowids[cursor.id]!,
        sourceRevision: current.revision,
        sourceDigest: current.digest,
        nonAppendRevision: current.nonAppendRevision,
        authorization: current.authorization,
        advanceRevision: true);
    return ScopedSummaryRefreshResult(
      status: incremental
          ? ScopedSummaryRefreshStatus.extended
          : ScopedSummaryRefreshStatus.rebuilt,
      input: ScopedSummaryInput._(
          key, (await _readRow(db, key))!, current.authorization,
          incrementalFrom: incremental ? old.nonAppendRevision : null),
      observedHistory: current.identity,
      fallbackReason: fallbackReason,
    );
  });
}

/// Return a summary only while its exact source identity or prefix proof
/// remains valid. Stale, cross-line and cross-owner rows never enter a prompt.
Future<String?> readScopedSummaryForInjection(
        AppDatabase db, ScopedSummaryKey key) async =>
    (await readScopedSummaryInput(db, key))?.text;

/// Exact stored material and binding used to format a scoped summary.
class ScopedSummaryInput {
  final ScopedSummaryKey _key;
  final _Row _row;
  final FixedAgentAuthorization? _authorization;

  final int? incrementalFrom;

  const ScopedSummaryInput._(this._key, this._row, this._authorization,
      {this.incrementalFrom});

  String get text => _row.summary;
  int get sourceRevision => _row.sourceRevision;
  String get sourceDigest => _row.sourceDigest;
  String get cursorMessageId => _row.cursorId!;
  int get cursorRowid => _row.cursorRowid!;
  String? get cardRevisionId => _authorization?.cardRevision.id;

  Map<String, Object?> get authorizationPayload => {
        'binding': _authorization?.binding.toJson(),
        'cardRevision': _authorization?.cardRevision.toJson(),
        'sessionNovelId': _authorization?.sessionNovelId,
        'cardNovelId': _authorization?.cardNovelId,
        'incrementalFrom': incrementalFrom,
      };

  bool matchesPublicRow(ConversationPublicSummary row) => _row.publicRow == row;
  bool matchesPrivateRow(CharacterPrivateSummary row) => _row.privateRow == row;
}

Future<ScopedSummaryInput?> readScopedSummaryInput(
        AppDatabase db, ScopedSummaryKey key) =>
    db.transaction(() => _readScopedSummaryInput(db, key));

/// The caller validates all material for one request in a single transaction.
Future<void> assertScopedSummaryInputValid(
    AppDatabase db, ScopedSummaryInput input,
    {bool requireFullHistory = false}) async {
  final current = await _readScopedSummaryInput(db, input._key,
      requireFullHistory: requireFullHistory);
  if (current == null ||
      !input._row.sameStoredRow(current._row) ||
      input._authorization != current._authorization) {
    throw StateError('scoped summary changed before request admission');
  }
}

Future<ScopedSummaryInput?> _readScopedSummaryInput(
    AppDatabase db, ScopedSummaryKey key,
    {bool requireFullHistory = false}) async {
  try {
    final source = await _readSource(db, key);
    final input = _provenInput(key, source, await _readRow(db, key));
    if (requireFullHistory &&
        input?.cursorMessageId != source.history.lastOrNull?.id) {
      return null;
    }
    return input;
  } on ScopedSummaryScopeException {
    // Projected generation also serves old unbound sessions. An unavailable
    // private authorization simply means no private-summary projection.
    return null;
  }
}

ScopedSummaryInput? _provenInput(
        ScopedSummaryKey key, _Source source, _Row? row) =>
    _proveStoredSummary(source, row).accepted
        ? ScopedSummaryInput._(key, row!, source.authorization)
        : null;

/// Rebind a working-copy summary to the real committed source. The content is
/// accepted only when the committed full-history digest is byte-identical to
/// the producer's digest. Cursor rowids and revision come only from the live DB.
Future<void> rebindCommittedScopedSummary(
  AppDatabase db,
  ScopedSummaryKey key, {
  required int committedHistoryRevision,
  required ScopedSummaryInput producer,
}) async {
  final source = await _readSource(db, key);
  final row = await _readRow(db, key);
  if (row == null ||
      key != producer._key ||
      !producer._row.sameStoredRow(row) ||
      source.authorization != producer._authorization ||
      source.revision != committedHistoryRevision ||
      (producer.incrementalFrom != null &&
          producer.incrementalFrom != source.nonAppendRevision) ||
      source.history.isEmpty ||
      row.sourceDigest != source.digest ||
      row.prefixDigest != source.digest) {
    throw const ScopedSummaryConflictException(
        'committed summary source identity mismatch');
  }
  final cursor = source.history.last;
  if (row.cursorId != cursor.id || row.prefixId != cursor.id) {
    throw const ScopedSummaryConflictException(
        'committed summary cursor is not the source tail');
  }
  await _writeRow(db, key, row,
      summary: row.summary,
      cursor: cursor,
      cursorRowid: source.rowids[cursor.id]!,
      sourceRevision: source.revision,
      sourceDigest: source.digest,
      nonAppendRevision: source.nonAppendRevision,
      authorization: source.authorization,
      advanceRevision: false);
}

Future<_Source> _readSource(AppDatabase db, ScopedSummaryKey key,
    {bool allowDeparted = false}) async {
  final authorization =
      await _authorizeScope(db, key, allowDeparted: allowDeparted);
  final history =
      await readEffectiveHistory(db, key.sessionId, key.storyLineId);
  final revisions =
      await readHistoryRevisions(db, key.sessionId, key.storyLineId);
  final rowids = {
    for (final row in await db.customSelect(
      'SELECT id, rowid AS rowid FROM messages '
      'WHERE session_id = ? AND story_line_id = ?',
      variables: [
        Variable.withString(key.sessionId),
        Variable.withString(key.storyLineId),
      ],
    ).get())
      row.read<String>('id'): row.read<int>('rowid'),
  };
  if (history.any((row) => !rowids.containsKey(row.id))) {
    throw const ScopedSummaryScopeException(
        'effective history message has no physical cursor');
  }
  return _Source(history, revisions.revision, effectiveHistoryDigest(history),
      rowids, revisions.nonAppendRevision, authorization);
}

Future<FixedAgentAuthorization?> _authorizeScope(
    AppDatabase db, ScopedSummaryKey key,
    {required bool allowDeparted}) async {
  if (key.sessionId.trim().isEmpty || key.storyLineId.trim().isEmpty) {
    throw const ScopedSummaryScopeException('summary scope is incomplete');
  }
  final owner = key.characterId;
  if (owner != null) {
    final authorization = await readFixedAgentAuthorization(
        db, key.sessionId, key.storyLineId, owner,
        allowDeparted: allowDeparted);
    if (authorization == null) {
      throw const ScopedSummaryScopeException(
          'private summary owner has no fixed authorized binding');
    }
    return authorization;
  }
  final session = await (db.select(db.conversations)
        ..where((t) => t.id.equals(key.sessionId)))
      .getSingleOrNull();
  if (session == null ||
      !storyLineExists(
          decodeStoryLineState(session.storyLines).lines, key.storyLineId)) {
    throw const ScopedSummaryScopeException(
        'summary session or story line is unavailable');
  }
  return null;
}

Future<_Row?> _readRow(AppDatabase db, ScopedSummaryKey key) async {
  final owner = key.characterId;
  if (owner == null) {
    final row = await (db.select(db.conversationPublicSummaries)
          ..where((t) =>
              t.sessionId.equals(key.sessionId) &
              t.storyLineId.equals(key.storyLineId)))
        .getSingleOrNull();
    return row == null ? null : _Row.public(row);
  }
  final row = await (db.select(db.characterPrivateSummaries)
        ..where((t) =>
            t.sessionId.equals(key.sessionId) &
            t.storyLineId.equals(key.storyLineId) &
            t.characterId.equals(owner)))
      .getSingleOrNull();
  return row == null ? null : _Row.private(row);
}

_SummaryProof _proveStoredSummary(_Source source, _Row? row,
    {bool migrating = false}) {
  if (row == null) return const _SummaryProof(false, -1, 'missing_summary');
  if (!migrating &&
      row.privateRow != null &&
      row.privateRow!.authorizationDigest !=
          fixedAgentAuthorizationDigest(source.authorization!)) {
    return const _SummaryProof(false, -1, 'private_authorization_changed');
  }
  if (row.summary.trim().isEmpty) {
    return const _SummaryProof(false, -1, 'empty_summary');
  }
  if (row.cursorId == null ||
      row.cursorRowid == null ||
      row.prefixId == null ||
      row.prefixRowid == null ||
      row.prefixDigest == null ||
      row.prefixDigest!.isEmpty ||
      row.sourceDigest.isEmpty) {
    return const _SummaryProof(false, -1, 'incomplete_prefix_proof');
  }
  if (row.cursorId != row.prefixId ||
      row.cursorRowid != row.prefixRowid ||
      row.sourceDigest != row.prefixDigest) {
    // The old full source contained unsummarized suffix messages. Equality of
    // a prefix digest alone cannot distinguish their edits from true appends.
    return const _SummaryProof(
        false, -1, 'old_source_was_not_fully_summarized');
  }
  return _proveSummaryHistory(source.history, source.revision, source.digest,
      row.cursorId!, row.sourceRevision, row.sourceDigest,
      cursorMatches: source.rowids[row.cursorId] == row.cursorRowid);
}

/// Validate the logical C4 coverage after the caller checks cursor/prefix
/// pairing. Restore resolves physical rowids separately in the target.
bool provesScopedSummaryHistory(
        List<Message> history,
        int revision,
        String digest,
        String cursorId,
        int sourceRevision,
        String sourceDigest) =>
    _proveSummaryHistory(
            history, revision, digest, cursorId, sourceRevision, sourceDigest,
            cursorMatches: true)
        .accepted;

_SummaryProof _proveSummaryHistory(List<Message> history, int revision,
    String digest, String cursorId, int sourceRevision, String sourceDigest,
    {required bool cursorMatches}) {
  final index = history.indexWhere((message) => message.id == cursorId);
  if (index < 0) return const _SummaryProof(false, -1, 'cursor_missing');
  if (!cursorMatches) {
    return _SummaryProof(false, index, 'cursor_rowid_changed');
  }
  final prefixDigest = effectiveHistoryDigest(history.take(index + 1));
  if (prefixDigest != sourceDigest) {
    return _SummaryProof(false, index, 'prefix_changed');
  }
  if (index == history.length - 1) {
    if (sourceRevision == revision && sourceDigest == digest) {
      return _SummaryProof(true, index, 'exact');
    }
    return _SummaryProof(false, index, 'same_cursor_changed_identity');
  }
  if (revision <= sourceRevision) {
    return _SummaryProof(false, index, 'revision_did_not_advance');
  }
  return _SummaryProof(true, index, 'prefix');
}

Map<String, dynamic> _messageProjection(Message message) => <String, dynamic>{
      'role': message.role,
      'content': message.content,
      if (message.characterId != null) 'character_id': message.characterId,
    };

bool _sameStoredRow(_Row? before, _Row? after) {
  if (before == null || after == null) return before == null && after == null;
  return before.sameStoredRow(after);
}

Future<void> _writeRow(
  AppDatabase db,
  ScopedSummaryKey key,
  _Row? old, {
  required String summary,
  required Message cursor,
  required int cursorRowid,
  required int sourceRevision,
  required String sourceDigest,
  required int nonAppendRevision,
  required FixedAgentAuthorization? authorization,
  required bool advanceRevision,
}) async {
  final now = DateTime.now();
  final nextRevision = (old?.revision ?? 0) + (advanceRevision ? 1 : 0);
  final nextSummaryRevision =
      (old?.summaryRevision ?? 0) + (advanceRevision ? 1 : 0);
  final owner = key.characterId;
  if (owner == null) {
    final values = ConversationPublicSummariesCompanion(
      summary: Value(summary),
      summaryCursorMessageId: Value(cursor.id),
      summaryCursorRowid: Value(cursorRowid),
      summaryRevision: Value(nextSummaryRevision),
      effectiveHistoryRevision: Value(sourceRevision),
      effectiveHistoryDigest: Value(sourceDigest),
      summaryPrefixMessageId: Value(cursor.id),
      summaryPrefixRowid: Value(cursorRowid),
      summaryPrefixDigest: Value(sourceDigest),
      nonAppendRevision: Value(nonAppendRevision),
      revision: Value(nextRevision),
      updatedAt: Value(now),
    );
    if (old == null) {
      await db.into(db.conversationPublicSummaries).insert(values.copyWith(
            sessionId: Value(key.sessionId),
            storyLineId: Value(key.storyLineId),
            createdAt: Value(now),
          ));
      return;
    }
    final changed = await (db.update(db.conversationPublicSummaries)
          ..where((t) =>
              t.sessionId.equals(key.sessionId) &
              t.storyLineId.equals(key.storyLineId) &
              t.revision.equals(old.revision)))
        .write(values);
    if (changed != 1) {
      throw const ScopedSummaryConflictException('public summary CAS failed');
    }
    return;
  }

  final values = CharacterPrivateSummariesCompanion(
    privateSummary: Value(summary),
    summaryCursorMessageId: Value(cursor.id),
    summaryCursorRowid: Value(cursorRowid),
    summaryRevision: Value(nextSummaryRevision),
    effectiveHistoryRevision: Value(sourceRevision),
    effectiveHistoryDigest: Value(sourceDigest),
    summaryPrefixMessageId: Value(cursor.id),
    summaryPrefixRowid: Value(cursorRowid),
    summaryPrefixDigest: Value(sourceDigest),
    nonAppendRevision: Value(nonAppendRevision),
    authorizationDigest: Value(fixedAgentAuthorizationDigest(authorization!)),
    revision: Value(nextRevision),
    updatedAt: Value(now),
  );
  if (old == null) {
    await db.into(db.characterPrivateSummaries).insert(values.copyWith(
          sessionId: Value(key.sessionId),
          storyLineId: Value(key.storyLineId),
          characterId: Value(owner),
          createdAt: Value(now),
        ));
    return;
  }
  final changed = await (db.update(db.characterPrivateSummaries)
        ..where((t) =>
            t.sessionId.equals(key.sessionId) &
            t.storyLineId.equals(key.storyLineId) &
            t.characterId.equals(owner) &
            t.revision.equals(old.revision)))
      .write(values);
  if (changed != 1) {
    throw const ScopedSummaryConflictException('private summary CAS failed');
  }
}

// v26 stored a single source stamp for both private projections. Only a
// summary with independently verifiable coverage can retain live authorization.
Future<void> stampMigratedPrivateSummaries(AppDatabase db) async {
  for (final row in await db.select(db.characterPrivateSummaries).get()) {
    final key = ScopedSummaryKey.private(
        row.sessionId, row.storyLineId, row.characterId);
    final _Source source;
    try {
      source = await _readSource(db, key, allowDeparted: true);
    } on ScopedSummaryScopeException {
      continue;
    }
    if (!_proveStoredSummary(source, _Row.private(row), migrating: true)
        .accepted) {
      continue;
    }
    await (db.update(db.characterPrivateSummaries)
          ..where((t) =>
              t.sessionId.equals(row.sessionId) &
              t.storyLineId.equals(row.storyLineId) &
              t.characterId.equals(row.characterId)))
        .write(CharacterPrivateSummariesCompanion(
            authorizationDigest:
                Value(fixedAgentAuthorizationDigest(source.authorization!))));
  }
}
