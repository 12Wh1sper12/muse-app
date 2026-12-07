/// A session-scoped, disposable database for one coordinator producer.
/// Provider work never holds a transaction or a write port to the live DB.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/isolate.dart';
import 'package:drift/native.dart';

import 'chat/game_engine_structure.dart';
import 'chat/quarantine.dart';
import 'chat/story_line.dart';
import 'chat/worldbook_scope.dart';
import 'chat/worldbook_snapshot.dart';
import 'chat/worldbook_source_policy.dart';
import 'chat/regeneration_impact.dart';
import 'db/app_database.dart';
import 'embed.dart';
import 'effective_history.dart';
import 'memory_vec.dart';
import 'message_deletion.dart';
import 'scoped_summary.dart';
import 'turn_run_protocol.dart';
import 'session_contract.dart';

DatabaseConnection _openWorkingCopyConnection() =>
    DatabaseConnection(NativeDatabase.memory());

Future<void> _closeWorkingCopy(AppDatabase? db, DriftIsolate? isolate) async {
  try {
    await db?.close();
  } finally {
    await isolate?.shutdownAll();
  }
}

class TurnWorkingCopyScopeException implements Exception {
  final String message;
  const TurnWorkingCopyScopeException(this.message);
  @override
  String toString() => 'TurnWorkingCopyScopeException: $message';
}

class TurnWorkingCopyWorldbookScopeException extends TurnWorkingCopyScopeException {
  const TurnWorkingCopyWorldbookScopeException(super.message);
}

/// A legacy API changed a captured input without advancing TurnRun revisions.
/// The caller must capture a fresh attempt; reusing this snapshot is unsafe.
class TurnSnapshotConflictException implements Exception {
  final String message;
  const TurnSnapshotConflictException(this.message);
  @override
  String toString() => 'TurnSnapshotConflictException: $message';
}

class TurnWorkingCopy {
  final AppDatabase db;
  final Map<String, Map<String, dynamic>> cards;
  final _TurnSnapshot _base;
  final DriftIsolate? _isolate;
  GenerationWorldbookScope get worldbookScope => _base.worldbookScope;
  Future<void>? _closeFuture;
  bool get _closed => _closeFuture != null;
  bool _frozen = false;
  Future<StagedDerivedMemory>? _derivedMemory;
  final _refreshedSummaries = <ScopedSummaryKey, ScopedSummaryInput>{};

  TurnWorkingCopy._(this.db, this.cards, this._base, this._isolate);

  Future<void> stageMemory(
      List<Map<String, dynamic>> items, Embedder embedder) async {
    if (_closed || _frozen || _derivedMemory != null) {
      throw StateError('cannot stage derived memory for this working copy');
    }
    _derivedMemory = stageDerivedMemory(
        db, _base.session.id, _base.storyLineId, items, embedder);
    await _derivedMemory;
  }

  Future<ScopedSummaryRefreshResult> refreshSummary(ScopedSummaryKey key,
      {required ScopedSummaryGenerator generate,
      FixedAgentAuthorization? expectedAuthorization,
      bool Function()? isCancelled,
      int messageTrigger = scopedSummaryMessageTrigger,
      int tokenTrigger = scopedSummaryTokenTrigger}) async {
    if (_closed ||
        _frozen ||
        key.sessionId != _base.session.id ||
        key.storyLineId != _base.storyLineId) {
      throw const TurnWorkingCopyScopeException(
          'cannot refresh summary outside the working scope');
    }
    final result = await refreshScopedSummary(db, key,
        generate: generate,
        expectedAuthorization: expectedAuthorization,
        isCancelled: isCancelled,
        messageTrigger: messageTrigger,
        tokenTrigger: tokenTrigger);
    if (result.status == ScopedSummaryRefreshStatus.rebuilt ||
        result.usedIncremental) {
      _refreshedSummaries[key] = result.input!;
    }
    return result;
  }

  static Future<TurnWorkingCopy> capture(
    AppDatabase source, {
    required String sessionId,
    required String storyLineId,
    required Map<String, Map<String, dynamic>> cards,
    String? speakerOverride,
    TurnWorldbookSnapshot? recoveredSnapshot,
    bool? useBackgroundIsolate,
  }) async {
    // Detach caller-owned JSON before the first await. Providers cannot see
    // a caller editing their inputs while the snapshot is being captured.
    final frozenCards = <String, Map<String, dynamic>>{
      for (final entry in cards.entries)
        entry.key: _freezeJson(jsonDecode(jsonEncode(entry.value)))
            as Map<String, dynamic>,
    };
    final base = await source.transaction(() => _TurnSnapshot.capture(
          source,
          sessionId: sessionId,
          storyLineId: storyLineId,
          cards: frozenCards,
          speakerOverride: speakerOverride,
          recoveredSnapshot: recoveredSnapshot,
        ));
    // Opening/seeding the disposable DB happens after the live read
    // transaction has ended. Never use or reset Engine's singleton here.
    final runInBackground =
        useBackgroundIsolate ?? source.usesBackgroundWorkingCopy;
    DriftIsolate? isolate;
    AppDatabase? copy;
    try {
      final QueryExecutor executor;
      if (runInBackground) {
        isolate = await DriftIsolate.spawn(_openWorkingCopyConnection);
        executor = await isolate.connect();
      } else {
        executor = NativeDatabase.memory();
      }
      final db = AppDatabase.forWorkingCopy(executor);
      copy = db;
      await db.transaction(() => db.batch((batch) {
        batch.insert(db.conversations, base.session.toCompanion(false));
        final novel = base.novel;
        if (novel != null) batch.insert(db.scenarios, novel.toCompanion(false));
        batch.insertAll(
            db.characterCards,
            base.cardRows.values
                .whereType<CharacterCard>()
                .map((row) => row.toCompanion(false)));
        batch.insertAll(db.cardRevisions,
            base.cardRevisions.map((row) => row.toCompanion(false)));
        batch.insertAll(db.conversations,
            base.memorySources.values.map((row) => row.toCompanion(false)));
        batch.insertAll(
            db.worldbooks, base.books.map((row) => row.toCompanion(false)));
        // Summary cursors include the acquire-time physical rowid.
        for (final message in base.messages.values) {
          batch.customStatement(
            'INSERT INTO messages (rowid, id, session_id, role, character_id, '
            'content, model_id, provenance, group_id, version, is_selected, '
            'variant, story_line_id, created_at, visibility, quarantine_reason) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
              base.messageRowids[message.id]!,
              message.id,
              message.sessionId,
              message.role,
              message.characterId,
              message.content,
              message.modelId,
              message.provenance,
              message.groupId,
              message.version,
              db.typeMapping.mapToSqlVariable(message.isSelected),
              message.variant,
              message.storyLineId,
              db.typeMapping.mapToSqlVariable(message.createdAt),
              message.visibility,
              message.quarantineReason,
            ],
          );
        }
        batch.insertAll(db.quarantineAudits,
            base.quarantineAudits.values.map((row) => row.toCompanion(false)));
        batch.insertAll(db.memories,
            base.memories.values.map((row) => row.toCompanion(false)));
        batch.insertAll(db.memories,
            base.sharedMemories.values.map((row) => row.toCompanion(false)));
        batch.insertAll(db.conversationPublicSummaries,
            base.publicSummaries.values.map((row) => row.toCompanion(false)));
        batch.insertAll(db.characterPrivateSummaries,
            base.privateSummaries.values.map((row) => row.toCompanion(false)));
        batch.insertAll(db.characterAgentStates,
            base.agentStates.values.map((row) => row.toCompanion(false)));
        batch.insertAll(db.characterAgentBindings,
            base.agentBindings.values.map((row) => row.toCompanion(false)));
        // Agent projections must observe the acquire-time revisions too.
        batch.customStatement(
          'INSERT INTO turn_session_revisions (session_id, revision) VALUES (?, ?)',
          [sessionId, base.revision.session],
        );
        batch.customStatement(
          'INSERT INTO turn_story_revisions '
          '(session_id, story_line_id, revision, non_append_revision) VALUES (?, ?, ?, ?)',
          [
            sessionId,
            storyLineId,
            base.revision.storyLine,
            base.nonAppendRevision
          ],
        );
      }));
      return TurnWorkingCopy._(db, frozenCards, base, isolate);
    } catch (_) {
      await _closeWorkingCopy(copy, isolate);
      rethrow;
    }
  }

  /// Freeze all IDs and values once. This patch survives a later transaction
  /// rollback and can be applied again without generating new IDs.
  Future<TurnBusinessPatch> freeze(
      {bool stageWorldbookSnapshot = false,
      StrictAgentTurn? strictAgent}) async {
    if (_closed || _frozen) {
      throw StateError('working copy is closed or frozen');
    }
    _frozen = true;
    final sessions = await db.select(db.conversations).get();
    if (sessions.length != 1 + _base.memorySources.length ||
        !sessions.any((row) => row.id == _base.session.id) ||
        sessions
            .where((row) => row.id != _base.session.id)
            .any((row) => _base.memorySources[row.id] != row)) {
      throw const TurnWorkingCopyScopeException(
          'producer changed session identity');
    }
    var session = sessions.singleWhere((row) => row.id == _base.session.id);
    final beforeInput = _base.session.toJson();
    final afterInput = session.toJson();
    final ignoredSessionFields = [
      'rotationIndex',
      'worldbookState',
      'actorState',
      'gameEngineConfig',
      'storyLines',
      'memory',
      // W2-1b-R3：仅恢复轮以快照替换会话挂载；新操作仍拒绝 producer
      // 在 capture 后修改 worldbookIds。
      if (_base.recoveredWorldbooks) 'worldbookIds',
    ];
    for (final field in ignoredSessionFields) {
      beforeInput.remove(field);
      afterInput.remove(field);
    }
    if (_canonical(beforeInput) != _canonical(afterInput) ||
        _canonical(decodeGameEngineColumn(
                _base.session.gameEngineConfig)['config_overrides']) !=
            _canonical(decodeGameEngineColumn(
                session.gameEngineConfig)['config_overrides'])) {
      throw const TurnWorkingCopyScopeException(
          'producer changed session configuration');
    }
    final beforeLines = decodeStoryLineState(_base.session.storyLines);
    final afterLines = decodeStoryLineState(session.storyLines);
    if (afterLines.currentId != _base.storyLineId ||
        (session.storyLines != _base.session.storyLines &&
            _canonical(_lineInputs(beforeLines, _base.storyLineId)) !=
                _canonical(_lineInputs(afterLines, _base.storyLineId)))) {
      throw const TurnWorkingCopyScopeException(
          'producer changed story line scope');
    }
    // Legacy typed DirectorConfig writes may discard unrecognized director
    // keys. Preserve these extensions instead of materializing their deletion.
    session = session.copyWith(
      gameEngineConfig: Value(_preserveRuntimeExtensions(
          _base.session.gameEngineConfig, session.gameEngineConfig)),
      storyLines: Value(_preserveStoryExtensions(
          _base.session.storyLines, session.storyLines, _base.storyLineId)),
      actorState: Value(_preserveActorExtensions(
          _base.session.actorState, session.actorState)),
    );
    if (_base.storyLineId != defaultStoryLineId) {
      final runtime =
          decodeGameEngineColumn(session.gameEngineConfig)['runtime'];
      final director = runtime['director'] as Map<String, dynamic>?;
      final finalSnapshot = saveStoryLineSnapshot(
        decodeStoryLineState(session.storyLines),
        _base.storyLineId,
        actorStateJson: session.actorState,
        directorJson:
            director == null || director.isEmpty ? null : jsonEncode(director),
      );
      // Extension preservation is part of freeze, so align the materialized
      // story snapshot with the final preserved runtime too.
      session = session.copyWith(
          storyLines: Value(_preserveStoryExtensions(
        _base.session.storyLines,
        encodeStoryLineState(finalSnapshot),
        _base.storyLineId,
      )));
    }
    await _base.validateReadonlyTables(db);

    final messages = await (db.select(db.messages)
          ..orderBy(
              [(_) => OrderingTerm.asc(const CustomExpression<int>('rowid'))]))
        .get();
    for (final message in messages) {
      if (message.sessionId != _base.session.id ||
          message.storyLineId != _base.storyLineId) {
        throw const TurnWorkingCopyScopeException(
            'message is outside turn scope');
      }
      final previous = _base.messages[message.id];
      if (previous != null && previous.visibility != message.visibility) {
        throw const TurnWorkingCopyScopeException(
            'quarantine publication requires a user resolution');
      }
    }
    final audits = await (db.select(db.quarantineAudits)
          ..orderBy(
              [(_) => OrderingTerm.asc(const CustomExpression<int>('rowid'))]))
        .get();
    final messageById = {for (final row in messages) row.id: row};
    final newAudits = <QuarantineAudit>[];
    final auditedIds = <String>{};
    for (final audit in audits) {
      if (_base.quarantineAudits[audit.id] == audit) continue;
      final message = messageById[audit.messageId];
      if (_base.quarantineAudits.containsKey(audit.id) ||
          audit.sessionId != _base.session.id ||
          audit.storyLineId != _base.storyLineId ||
          audit.action != QuarantineAction.quarantined.code ||
          message?.visibility != 'quarantined' ||
          message?.characterId != audit.characterId ||
          _base.messages.containsKey(audit.messageId) ||
          !isQuarantineHitSummary(audit.reasonSummary) ||
          audit.reasonSummary != message?.quarantineReason ||
          !auditedIds.add(audit.messageId)) {
        throw const TurnWorkingCopyScopeException(
            'invalid quarantine audit in working scope');
      }
      newAudits.add(audit);
    }
    if (audits.length - newAudits.length != _base.quarantineAudits.length ||
        messages.any((row) =>
            row.visibility == 'quarantined' &&
            !_base.messages.containsKey(row.id) &&
            !auditedIds.contains(row.id))) {
      throw const TurnWorkingCopyScopeException('quarantine audit is missing');
    }
    final departedMessages = departedMessageMutations(
      before: _base.messages.values,
      after: messages,
      memberIds: _base.memberIds,
    );
    if (departedMessages.isNotEmpty) {
      throw const TurnWorkingCopyScopeException(
          'departed member history is readonly');
    }
    final own = <Memory>[];
    final accessDeltas = <String, int>{};
    final allMemories = await db.select(db.memories).get();
    final memoryById = {for (final row in allMemories) row.id: row};
    for (final original in _base.memories.values) {
      if (original.characterId != null &&
          !_base.memberIds.contains(original.characterId) &&
          !_departedMemoryCompatible(original, memoryById[original.id])) {
        throw const TurnWorkingCopyScopeException(
            'departed member memory only permits access increments');
      }
    }
    final originalGlobal =
        _base.memories.values.where((r) => r.visibility == 'global');
    if (originalGlobal.any((r) => memoryById[r.id] != r) ||
        allMemories.any((r) =>
            r.visibility == 'global' &&
            (_base.memories[r.id] ?? _base.sharedMemories[r.id]) != r)) {
      throw const TurnWorkingCopyScopeException(
          'global memory requires an explicit authorized write route');
    }
    final finalIds = allMemories.map((row) => row.id).toSet();
    for (final memory in allMemories) {
      if (memory.sessionId == _base.session.id) {
        if (memory.characterId != null &&
            !_base.memberIds.contains(memory.characterId) &&
            !_departedMemoryCompatible(_base.memories[memory.id], memory)) {
          throw const TurnWorkingCopyScopeException(
              'memory character is outside turn scope');
        }
        own.add(memory);
      } else {
        final initial = _base.sharedMemories[memory.id];
        if (initial == null ||
            _withoutAccess(memory) != _withoutAccess(initial)) {
          throw const TurnWorkingCopyScopeException(
              'only shared memory access increments are allowed');
        }
        final delta = _accessCount(memory) - _accessCount(initial);
        if (delta < 0) {
          throw const TurnWorkingCopyScopeException(
              'shared memory access count decreased');
        }
        if (delta > 0) accessDeltas[memory.id] = delta;
      }
    }
    if (!_base.sharedMemories.keys.every(finalIds.contains)) {
      throw const TurnWorkingCopyScopeException(
          'shared memories cannot be deleted');
    }
    final ownIds = own.map((m) => m.id).toSet();
    for (final memory in own) {
      if (_base.memories[memory.id] != memory &&
          memory.prevId != null &&
          !ownIds.contains(memory.prevId)) {
        throw const TurnWorkingCopyScopeException(
            'memory chain is outside turn scope');
      }
    }
    final messageIds = messages.map((row) => row.id).toSet();
    final historyTruncated = _base.messages.values.any(
        (row) => row.visibility == 'public' && !messageIds.contains(row.id));
    final refreshed = <ScopedSummaryKey, ScopedSummaryInput>{};
    final publicSummaries =
        await db.select(db.conversationPublicSummaries).get();
    for (final row in publicSummaries) {
      final before = historyTruncated
          ? null
          : _base.publicSummaries[_publicSummaryKey(row)];
      if (row.sessionId != _base.session.id ||
          row.storyLineId != _base.storyLineId ||
          (before != null && before.createdAt != row.createdAt) ||
          row.revision < (before?.revision ?? 0) ||
          row.summaryRevision < (before?.summaryRevision ?? 0)) {
        throw const TurnWorkingCopyScopeException(
            'public summary is outside the frozen scope');
      }
      if (before != row) {
        final key = ScopedSummaryKey.public(row.sessionId, row.storyLineId);
        final proof = _refreshedSummaries[key];
        if (proof == null || !proof.matchesPublicRow(row)) {
          throw const TurnWorkingCopyScopeException(
              'changed public summary has no frozen calculation');
        }
        refreshed[key] = proof;
      }
    }
    final agentStates = {
      for (final row in await db.select(db.characterAgentStates).get())
        _agentStateKey(row): row,
    };
    for (final key in {..._base.agentStates.keys, ...agentStates.keys}) {
      final original = _base.agentStates[key];
      final row = agentStates[key];
      final owner = (row ?? original!).characterId;
      final active = _base.memberIds.contains(owner);
      if (historyTruncated && active && row == null) continue;
      if (row != original || (historyTruncated && active)) {
        throw TurnWorkingCopyScopeException(active
            ? 'opaque Agent state is readonly during summary production'
            : 'departed Agent state is readonly');
      }
    }
    final statesToAdvance = <CharacterAgentState>[];
    if (strictAgent != null) {
      if (strictAgent.sessionId != _base.session.id ||
          strictAgent.storyLineId != _base.storyLineId) {
        throw const TurnWorkingCopyScopeException(
            'verified Agent state is outside turn scope');
      }
      for (final row in strictAgent.verifiedStates.values) {
        if (!_base.memberIds.contains(row.characterId) ||
            _base.agentStates[_agentStateKey(row)] != row) {
          throw const TurnWorkingCopyScopeException(
              'verified Agent state does not match the frozen baseline');
        }
        // Actual truncation keeps deletion invalidation authoritative.
        if (!historyTruncated) statesToAdvance.add(row);
      }
    }
    final privateSummaries = {
      for (final row in await db.select(db.characterPrivateSummaries).get())
        _privateSummaryKey(row): row,
    };
    for (final key in {
      ..._base.privateSummaries.keys,
      ...privateSummaries.keys
    }) {
      final original = _base.privateSummaries[key];
      final row = privateSummaries[key];
      final owner = (row ?? original!).characterId;
      final active = _base.memberIds.contains(owner);
      if (original == row && (!historyTruncated || !active)) continue;
      if (!active) {
        throw const TurnWorkingCopyScopeException(
            'departed private summary is readonly');
      }
      if (row == null) {
        if (historyTruncated) continue;
        throw const TurnWorkingCopyScopeException(
            'private summary deletion requires history invalidation');
      }
      final before = historyTruncated ? null : original;
      if (row.sessionId != _base.session.id ||
          row.storyLineId != _base.storyLineId ||
          !_base.agentBindings.containsKey(key) ||
          (before != null && before.createdAt != row.createdAt) ||
          row.revision < (before?.revision ?? 0) ||
          row.summaryRevision < (before?.summaryRevision ?? 0)) {
        throw const TurnWorkingCopyScopeException(
            'private summary is outside the frozen scope');
      }
      final scope =
          ScopedSummaryKey.private(row.sessionId, row.storyLineId, owner);
      final proof = _refreshedSummaries[scope];
      if (proof == null || !proof.matchesPrivateRow(row)) {
        throw const TurnWorkingCopyScopeException(
            'changed private summary has no frozen calculation');
      }
      refreshed[scope] = proof;
    }
    for (final input in refreshed.values) {
      try {
        await assertScopedSummaryInputValid(db, input,
            requireFullHistory: true);
      } on StateError {
        throw const TurnWorkingCopyScopeException(
            'summary calculation no longer matches the working copy');
      }
    }
    final worldbookSnapshots =
        await db.select(db.generationWorldbookSnapshots).get();
    if (worldbookSnapshots.isNotEmpty &&
        (!stageWorldbookSnapshot ||
            worldbookSnapshots.length != 1 ||
            worldbookSnapshots.single.sessionId != _base.session.id ||
            worldbookSnapshots.single.storyLineId != _base.storyLineId)) {
      throw const TurnWorkingCopyScopeException(
          'generation worldbook snapshot is outside the frozen scope');
    }
    return TurnBusinessPatch._(
      _base,
      session,
      List.unmodifiable(messages),
      List.unmodifiable(newAudits),
      List.unmodifiable(own),
      List.unmodifiable(publicSummaries),
      List.unmodifiable(privateSummaries.values),
      Map.unmodifiable(refreshed),
      List.unmodifiable(statesToAdvance),
      List.unmodifiable(await db.select(db.usageStats).get()),
      Map.unmodifiable(accessDeltas),
      await _derivedMemory,
      worldbookSnapshots.singleOrNull,
    );
  }

  Future<void> close() => _closeFuture ??= _closeWorkingCopy(db, _isolate);
}

/// The complete allowed difference of a single disposable working copy.
/// Applying it requires the caller's short repository transaction.
class TurnBusinessPatch {
  final _TurnSnapshot _base;
  final Conversation _session;
  final List<Message> _messages;
  final List<QuarantineAudit> _quarantineAudits;
  final List<Memory> _memories;
  final List<ConversationPublicSummary> _publicSummaries;
  final List<CharacterPrivateSummary> _privateSummaries;
  final Map<ScopedSummaryKey, ScopedSummaryInput> _refreshedSummaries;
  final List<CharacterAgentState> _statesToAdvance;
  final List<UsageStat> _usage;
  final Map<String, int> _accessDeltas;
  final StagedDerivedMemory? _derivedMemory;
  final GenerationWorldbookSnapshot? _worldbookSnapshot;

  TurnBusinessPatch._(
      this._base,
      this._session,
      this._messages,
      this._quarantineAudits,
      this._memories,
      this._publicSummaries,
      this._privateSummaries,
      this._refreshedSummaries,
      this._statesToAdvance,
      this._usage,
      this._accessDeltas,
      this._derivedMemory,
      this._worldbookSnapshot);

  String get sessionId => _base.session.id;
  String get storyLineId => _base.storyLineId;
  TurnRevision get baseRevision => _base.revision;
  String get effectId => 'business:$sessionId:$storyLineId';

  GenerationWorldbookSnapshot? get preparedWorldbookEvidence =>
      _worldbookSnapshot;
  String? get preparedWorldbookScannerState => _base.session.worldbookState;

  String get fingerprint => sha256
      .convert(utf8.encode(_canonical({
        'base': _base.fingerprint,
        'session': _session.toJson(),
        'messages': _messages.map((r) => r.toJson()).toList(),
        'quarantineAudits': _quarantineAudits.map((r) => r.toJson()).toList(),
        'memories': _memories.map((r) => r.toJson()).toList(),
        'publicSummaries': _publicSummaries.map((r) => r.toJson()).toList(),
        'privateSummaries': _privateSummaries.map((r) => r.toJson()).toList(),
        if (_statesToAdvance.isNotEmpty)
          'advanceAgentStates':
              _statesToAdvance.map((r) => r.characterId).toList(),
        if (_refreshedSummaries.isNotEmpty)
          'summaryAuthorizations': [
            for (final entry in _refreshedSummaries.entries)
              [entry.key.characterId, entry.value.authorizationPayload],
          ],
        'usage': _usage.map((r) => r.toJson()).toList(),
        'accessDeltas': _accessDeltas,
        if (_derivedMemory case final staged?)
          'derivedMemory': staged.fingerprintPayload,
        if (_worldbookSnapshot case final snapshot?)
          'worldbookSnapshot': snapshot.toJson(),
      })))
      .toString();

  TurnEffect effect(String runId, String attemptId) => TurnEffect(
        effectId: effectId,
        runId: runId,
        attemptId: attemptId,
        storyLineId: storyLineId,
        kind: 'turn_business_state',
        fingerprint: fingerprint,
      );

  Future<void> applyCommittedDerivedMemory(
      AppDatabase target, int committedHistoryRevision) async {
    final staged = _derivedMemory;
    if (staged == null) return;
    await ingestCommittedDerived(target, sessionId, staged,
        storyLineId: storyLineId,
        committedHistoryRevision: committedHistoryRevision);
  }

  Future<void> rebindCommittedSummaries(
      AppDatabase target, int committedHistoryRevision) async {
    for (final entry in _refreshedSummaries.entries) {
      await rebindCommittedScopedSummary(target, entry.key,
          committedHistoryRevision: committedHistoryRevision,
          producer: entry.value);
    }
  }

  Future<void> advanceCommittedAgentStates(AppDatabase target,
      EffectiveHistoryState historyAfter, StrictAgentTurn? strictAgent) async {
    for (final row in _statesToAdvance) {
      if (strictAgent?.verifiedStates[row.characterId] != row) {
        throw const TurnWorkingCopyScopeException(
            'Agent state advancement requires strict admission');
      }
      if (!await advanceVerifiedOpaqueAgentState(target, row, historyAfter)) {
        throw const TurnSnapshotConflictException(
            'verified Agent state changed');
      }
    }
  }

  Future<void> apply(AppDatabase target,
      {bool frozenModelParams = false}) async {
    await _base.validateLive(target, frozenModelParams: frozenModelParams);
    final auditBefore = _quarantineAudits.isEmpty
        ? null
        : await readEffectiveHistoryState(target, sessionId, storyLineId);
    final nextMessages = {for (final row in _messages) row.id: row};
    final deleted = <Message>[];
    // Deletes precede inserts for regeneration's unique (group, version) key.
    for (final initial in _base.messages.values) {
      if (!nextMessages.containsKey(initial.id)) {
        final removed = await (target.delete(target.messages)
              ..where((t) =>
                  t.id.equals(initial.id) &
                  t.sessionId.equals(sessionId) &
                  t.storyLineId.equals(storyLineId)))
            .goAndReturn();
        deleted.addAll(removed);
      }
    }
    for (final row in _messages) {
      final initial = _base.messages[row.id];
      if (initial == null) {
        await target.into(target.messages).insert(row.toCompanion(false));
      } else if (initial != row) {
        await (target.update(target.messages)
              ..where((t) =>
                  t.id.equals(row.id) &
                  t.sessionId.equals(sessionId) &
                  t.storyLineId.equals(storyLineId)))
            .write(row.toCompanion(false).copyWith(
                  id: const Value.absent(),
                  sessionId: const Value.absent(),
                  storyLineId: const Value.absent(),
                ));
      }
    }
    if (auditBefore != null) {
      final after =
          await readEffectiveHistoryState(target, sessionId, storyLineId);
      for (final audit in _quarantineAudits) {
        await target
            .into(target.quarantineAudits)
            .insert(audit.toCompanion(false).copyWith(
                  effectiveHistoryRevisionBefore: Value(auditBefore.revision),
                  effectiveHistoryRevisionAfter: Value(auditBefore.revision +
                      (after.digest == auditBefore.digest ? 0 : 1)),
                ));
      }
    }
    final initial = _base.session;
    await (target.update(target.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .write(ConversationsCompanion(
      rotationIndex: initial.rotationIndex == _session.rotationIndex
          ? const Value.absent()
          : Value(_session.rotationIndex),
      worldbookState: initial.worldbookState == _session.worldbookState
          ? const Value.absent()
          : Value(_session.worldbookState),
      actorState: initial.actorState == _session.actorState
          ? const Value.absent()
          : Value(_session.actorState),
      gameEngineConfig: initial.gameEngineConfig == _session.gameEngineConfig
          ? const Value.absent()
          : Value(_session.gameEngineConfig),
      storyLines: initial.storyLines == _session.storyLines
          ? const Value.absent()
          : Value(_session.storyLines),
      memory: initial.memory == _session.memory
          ? const Value.absent()
          : Value(_session.memory),
    ));
    final nextMemories = {for (final row in _memories) row.id: row};
    for (final row in _base.memories.values) {
      if (!nextMemories.containsKey(row.id)) {
        await (target.delete(target.memories)
              ..where(
                  (t) => t.id.equals(row.id) & t.sessionId.equals(sessionId)))
            .go();
      }
    }
    for (final row in _memories) {
      if (!_base.memories.containsKey(row.id)) {
        await target.into(target.memories).insert(row.toCompanion(false));
      } else if (_base.memories[row.id] != row) {
        await (target.update(target.memories)
              ..where(
                  (t) => t.id.equals(row.id) & t.sessionId.equals(sessionId)))
            .write(row.toCompanion(false).copyWith(
                  id: const Value.absent(),
                  sessionId: const Value.absent(),
                ));
      }
    }
    for (final entry in _accessDeltas.entries) {
      final base = _base.sharedMemories[entry.key]!;
      final current = await (target.select(target.memories)
            ..where((t) =>
                t.id.equals(entry.key) & t.sessionId.equals(base.sessionId)))
          .getSingleOrNull();
      if (current == null || !_sharedCompatible(base, current)) {
        throw const TurnSnapshotConflictException('shared memory changed');
      }
      await _base.validateMemorySource(target, base);
      final dims = _dims(current);
      dims['access_count'] = _accessCount(current) + entry.value;
      await (target.update(target.memories)
            ..where((t) =>
                t.id.equals(entry.key) & t.sessionId.equals(base.sessionId)))
          .write(MemoriesCompanion(importanceDims: Value(jsonEncode(dims))));
    }
    await cleanDeletedMessageReferences(target, deleted, historyReplaced: true);
    if (_worldbookSnapshot case final snapshot?) {
      final existing = await (target.select(target.generationWorldbookSnapshots)
            ..where((t) => t.operationId.equals(snapshot.operationId)))
          .getSingleOrNull();
      if (existing == null) {
        // Strict preparation already published this row. Never resurrect lost
        // durable evidence from a disposable working copy at business commit.
        if (frozenModelParams) {
          throw const StrictAgentGateException(
              'strict_worldbook_evidence_unavailable', '原回合的持久世界书证据已缺失，无法提交。');
        }
        await target
            .into(target.generationWorldbookSnapshots)
            .insert(snapshot.toCompanion(false));
      } else if (existing != snapshot) {
        throw const TurnWorkingCopyScopeException(
            'worldbook recovery evidence changed');
      }
    }
    // The live CAS above checked the frozen rows. Compare each write against
    // what should still exist after applying the same invalidation as the copy.
    final historyTruncated = deleted.any((row) => row.visibility == 'public');
    await _applyPublicSummaryRows(target,
        historyTruncated ? const {} : _base.publicSummaries, _publicSummaries);
    await _applyPrivateSummaryRows(
        target,
        {
          for (final entry in _base.privateSummaries.entries)
            if (!historyTruncated ||
                !_base.memberIds.contains(entry.value.characterId))
              entry.key: entry.value,
        },
        _privateSummaries);
    // The working copy starts with no usage rows. Append only its fixed new
    // IDs; unrelated requests' global usage never participates in the diff.
    for (final row in _usage) {
      await target.into(target.usageStats).insert(row.toCompanion(false));
    }
  }
}

Future<void> _applyPublicSummaryRows(
  AppDatabase target,
  Map<String, ConversationPublicSummary> before,
  List<ConversationPublicSummary> afterRows,
) async {
  final after = {for (final row in afterRows) _publicSummaryKey(row): row};
  for (final key in {...before.keys, ...after.keys}) {
    final base = before[key];
    final next = after[key];
    if (next == base) continue;
    final current = await (target.select(target.conversationPublicSummaries)
          ..where((t) =>
              t.sessionId.equals(next?.sessionId ?? base!.sessionId) &
              t.storyLineId.equals(next?.storyLineId ?? base!.storyLineId)))
        .getSingleOrNull();
    if (current != base) {
      throw const TurnSnapshotConflictException('public summary input changed');
    }
    if (next == null) {
      if (current != null) {
        await (target.delete(target.conversationPublicSummaries)
              ..where((t) =>
                  t.sessionId.equals(current.sessionId) &
                  t.storyLineId.equals(current.storyLineId) &
                  t.revision.equals(current.revision)))
            .go();
      }
      continue;
    }
    if (current == null) {
      await target
          .into(target.conversationPublicSummaries)
          .insert(next.toCompanion(false));
    } else {
      final changed = await (target.update(target.conversationPublicSummaries)
            ..where((t) =>
                t.sessionId.equals(current.sessionId) &
                t.storyLineId.equals(current.storyLineId) &
                t.revision.equals(current.revision)))
          .write(next.toCompanion(false).copyWith(
                sessionId: const Value.absent(),
                storyLineId: const Value.absent(),
              ));
      if (changed != 1) {
        throw const TurnSnapshotConflictException('public summary CAS failed');
      }
    }
  }
}

Future<void> _applyPrivateSummaryRows(
  AppDatabase target,
  Map<String, CharacterPrivateSummary> before,
  List<CharacterPrivateSummary> afterRows,
) async {
  final after = {for (final row in afterRows) _privateSummaryKey(row): row};
  for (final key in {...before.keys, ...after.keys}) {
    final base = before[key];
    final next = after[key];
    if (next == base) continue;
    final sessionId = next?.sessionId ?? base!.sessionId;
    final storyLineId = next?.storyLineId ?? base!.storyLineId;
    final characterId = next?.characterId ?? base!.characterId;
    final current = await (target.select(target.characterPrivateSummaries)
          ..where((t) =>
              t.sessionId.equals(sessionId) &
              t.storyLineId.equals(storyLineId) &
              t.characterId.equals(characterId)))
        .getSingleOrNull();
    if (current != base) {
      throw const TurnSnapshotConflictException(
          'private summary input changed');
    }
    if (next == null) {
      if (current != null) {
        await (target.delete(target.characterPrivateSummaries)
              ..where((t) =>
                  t.sessionId.equals(sessionId) &
                  t.storyLineId.equals(storyLineId) &
                  t.characterId.equals(characterId) &
                  t.revision.equals(current.revision)))
            .go();
      }
      continue;
    }
    if (current == null) {
      await target
          .into(target.characterPrivateSummaries)
          .insert(next.toCompanion(false));
    } else {
      final changed = await (target.update(target.characterPrivateSummaries)
            ..where((t) =>
                t.sessionId.equals(sessionId) &
                t.storyLineId.equals(storyLineId) &
                t.characterId.equals(characterId) &
                t.revision.equals(current.revision)))
          .write(next.toCompanion(false).copyWith(
                sessionId: const Value.absent(),
                storyLineId: const Value.absent(),
                characterId: const Value.absent(),
              ));
      if (changed != 1) {
        throw const TurnSnapshotConflictException('private summary CAS failed');
      }
    }
  }
}

class _TurnSnapshot {
  final GenerationWorldbookScope worldbookScope;
  final Conversation session;
  final String storyLineId;
  final Set<String> memberIds;
  final Map<String, CharacterCard?> cardRows;
  final List<Worldbook> books;
  final List<CardRevision> cardRevisions;
  final Scenario? novel;
  final Map<String, Message> messages;
  final Map<String, QuarantineAudit> quarantineAudits;
  final Map<String, int> messageRowids;
  final Map<String, Memory> memories;
  final Map<String, ConversationPublicSummary> publicSummaries;
  final Map<String, CharacterAgentState> agentStates;
  final Map<String, CharacterPrivateSummary> privateSummaries;
  final Map<String, CharacterAgentBinding> agentBindings;
  final Map<String, Memory> sharedMemories;
  final Map<String, Conversation> memorySources;
  final TurnRevision revision;
  final int nonAppendRevision;

  /// W2-1b-R1（E11/Q6）：书行来自持久快照而非实时解析——恢复轮的
  /// 世界书以快照为唯一依据，validateLive 不与实时书行比对（源书已删除
  /// 或修改不构成冲突）。世界书以外的 live 校验全部保留。
  final bool recoveredWorldbooks;

  _TurnSnapshot(
      {required this.session,
      required this.worldbookScope,
      required this.storyLineId,
      required Set<String> memberIds,
      required Map<String, CharacterCard?> cardRows,
      required List<Worldbook> books,
      required List<CardRevision> cardRevisions,
      required this.novel,
      required List<Message> messages,
      required List<QuarantineAudit> quarantineAudits,
      required this.messageRowids,
      required List<Memory> memories,
      required List<ConversationPublicSummary> publicSummaries,
      required List<CharacterAgentState> agentStates,
      required List<CharacterPrivateSummary> privateSummaries,
      required List<CharacterAgentBinding> agentBindings,
      required List<Memory> sharedMemories,
      required Map<String, Conversation> memorySources,
      required this.revision,
      required this.nonAppendRevision,
      this.recoveredWorldbooks = false})
      : memberIds = Set.unmodifiable(memberIds),
        cardRows = Map.unmodifiable(cardRows),
        books = List.unmodifiable(books),
        cardRevisions = List.unmodifiable(cardRevisions),
        messages = Map.unmodifiable({for (final row in messages) row.id: row}),
        quarantineAudits =
            Map.unmodifiable({for (final row in quarantineAudits) row.id: row}),
        memories = Map.unmodifiable({for (final row in memories) row.id: row}),
        publicSummaries = Map.unmodifiable(
            {for (final row in publicSummaries) _publicSummaryKey(row): row}),
        agentStates = Map.unmodifiable(
            {for (final row in agentStates) _agentStateKey(row): row}),
        privateSummaries = Map.unmodifiable(
            {for (final row in privateSummaries) _privateSummaryKey(row): row}),
        agentBindings = Map.unmodifiable({
          for (final row in agentBindings)
            _scope3(row.sessionId, row.storyLineId, row.characterId): row
        }),
        sharedMemories =
            Map.unmodifiable({for (final row in sharedMemories) row.id: row}),
        memorySources = Map.unmodifiable(memorySources);

  static Future<_TurnSnapshot> capture(
    AppDatabase db, {
    required String sessionId,
    required String storyLineId,
    required Map<String, Map<String, dynamic>> cards,
    String? speakerOverride,
    TurnWorldbookSnapshot? recoveredSnapshot,
  }) async {
    final session = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .getSingleOrNull();
    if (session == null) {
      throw const TurnWorkingCopyScopeException('session not found');
    }
    final lines = decodeStoryLineState(session.storyLines);
    if (lines.currentId != storyLineId ||
        (storyLineId != defaultStoryLineId &&
            !storyLineExists(lines.lines, storyLineId))) {
      throw const TurnWorkingCopyScopeException('story line is not active');
    }
    activeBindings(session);
    final members = _ids(session.memberIds).toSet();
    if (cards.keys.any((id) => !members.contains(id)) ||
        (speakerOverride != null && !members.contains(speakerOverride))) {
      throw const TurnWorkingCopyScopeException(
          'card or speaker is outside session members');
    }
    final cardRows = <String, CharacterCard?>{};
    final revisions = <CardRevision>[];
    for (final revisionId
        in decodeBindings(session.memberRevisions).values.toSet()) {
      revisions.add(await (db.select(db.cardRevisions)
            ..where((t) => t.id.equals(revisionId)))
          .getSingle());
    }
    for (final id in members) {
      final card = await (db.select(db.characterCards)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (card != null &&
          card.novelId != null &&
          card.novelId != session.novelId) {
        throw const TurnWorkingCopyScopeException(
            'card is outside novel scope');
      }
      cardRows[id] = card;
    }
    late final GenerationWorldbookScope worldbookScope;
    try {
      // W2-1b-R1（E11/Q6）：恢复轮以持久快照为世界书唯一依据（挂载、
      // worldbook_ids、character_book 均取冻结值；卡的其他字段因修订不可
      // 变且恢复已核对绑定，与实时一致），不实时解析、不与当前挂载比对；
      // 新操作仍按当前授权实时解析，已删除的书不得进入。
      worldbookScope = recoveredSnapshot?.buildScope() ??
          await GenerationWorldbookScope.resolve(db, sessionId);
    } on WorldbookScopeException catch (error) {
      throw TurnWorkingCopyWorldbookScopeException(error.toString());
    } on WorldbookSourcePolicyException catch (error) {
      throw TurnWorkingCopyWorldbookScopeException(error.toString());
    } on WorldbookSnapshotException catch (error) {
      throw TurnWorkingCopyScopeException(error.toString());
    }
    // Format1 keeps the signed R2 three-field freeze and live remaining fields.
    // Format2 freezes the full original card and projects its effective lore.
    var effectiveSession = session;
    if (recoveredSnapshot != null) {
      final frozenSessionIds = recoveredSnapshot.sessionWorldbookIds;
      if (frozenSessionIds != null) {
        effectiveSession =
            session.copyWith(worldbookIds: jsonEncode(frozenSessionIds));
      }
      for (final id in cardRows.keys) {
        if (!cards.containsKey(id)) continue;
        cards[id] =
            _freezeJson(recoveredSnapshot.cardForGeneration(id, cards[id]!))
                as Map<String, dynamic>;
      }
    } else {
      for (final entry in worldbookScope.cards.entries) {
        if (cardRows[entry.key] != null) {
          cards[entry.key] = _freezeJson(entry.value) as Map<String, dynamic>;
        }
      }
    }
    final books = worldbookScope.books;
    Scenario? novel;
    if (session.novelId != null) {
      novel = await (db.select(db.scenarios)
            ..where((t) => t.id.equals(session.novelId!)))
          .getSingleOrNull();
      if (novel == null) {
        throw const TurnWorkingCopyScopeException('novel not found');
      }
      final data = jsonDecode(novel.data);
      if (data is! Map || data['version'] != 2) {
        throw const TurnWorkingCopyScopeException(
            'session novel is a scenario package');
      }
    }
    final possibleSources = await (db.select(db.conversations)
          ..where((t) =>
              t.id.isNotValue(sessionId) &
              (session.novelId == null
                  ? t.novelId.isNull()
                  : t.novelId.equals(session.novelId!))))
        .get();
    final sources = <String, Conversation>{
      for (final row in possibleSources)
        if (session.memoryScope == 'legacy' &&
            row.memoryScope == 'legacy' &&
            _ids(row.memberIds).any(members.contains))
          row.id: row,
    };
    final shared = sources.isEmpty || members.isEmpty
        ? <Memory>[]
        : await (db.select(db.memories)
              ..where((t) =>
                  t.sessionId.isIn(sources.keys) &
                  t.characterId.isIn(members) &
                  t.isSuperseded.equals(false)))
            .get();
    shared.removeWhere((row) =>
        row.visibility == 'global' ||
        !_ids(sources[row.sessionId]!.memberIds).contains(row.characterId));
    final sessionRevision = await db.customSelect(
      'SELECT revision FROM turn_session_revisions WHERE session_id = ?',
      variables: [Variable.withString(sessionId)],
    ).getSingleOrNull();
    final storyRevisions =
        await readHistoryRevisions(db, sessionId, storyLineId);
    return _TurnSnapshot(
      session: effectiveSession,
      worldbookScope: worldbookScope,
      storyLineId: storyLineId,
      memberIds: members,
      cardRows: cardRows,
      books: books,
      novel: novel,
      messages: await (db.select(db.messages)
            ..where((t) =>
                t.sessionId.equals(sessionId) &
                t.storyLineId.equals(storyLineId))
            // Keep both this order and the physical rowids below so display
            // ties and summary cursor proofs observe the same frozen history.
            ..orderBy([
              (_) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
            ]))
          .get(),
      messageRowids: Map.unmodifiable({
        for (final row in await db.customSelect(
          'SELECT id, rowid AS rowid FROM messages '
          'WHERE session_id = ? AND story_line_id = ? ORDER BY rowid',
          variables: [
            Variable.withString(sessionId),
            Variable.withString(storyLineId),
          ],
        ).get())
          row.read<String>('id'): row.read<int>('rowid'),
      }),
      quarantineAudits:
          await _readScopedQuarantineAudits(db, sessionId, storyLineId),
      memories: await (db.select(db.memories)
            ..where((t) => t.sessionId.equals(sessionId)))
          .get(),
      publicSummaries: await (db.select(db.conversationPublicSummaries)
            ..where((t) =>
                t.sessionId.equals(sessionId) &
                t.storyLineId.equals(storyLineId)))
          .get(),
      privateSummaries: await (db.select(db.characterPrivateSummaries)
            ..where((t) =>
                t.sessionId.equals(sessionId) &
                t.storyLineId.equals(storyLineId)))
          .get(),
      agentStates: await (db.select(db.characterAgentStates)
            ..where((t) =>
                t.sessionId.equals(sessionId) &
                t.storyLineId.equals(storyLineId)))
          .get(),
      agentBindings: await (db.select(db.characterAgentBindings)
            ..where((t) =>
                t.sessionId.equals(sessionId) &
                t.storyLineId.equals(storyLineId)))
          .get(),
      cardRevisions: revisions,
      sharedMemories: shared,
      memorySources: sources,
      revision: TurnRevision(
          session: sessionRevision?.read<int>('revision') ?? 0,
          storyLine: storyRevisions.revision),
      nonAppendRevision: storyRevisions.nonAppendRevision,
      recoveredWorldbooks: recoveredSnapshot != null,
    );
  }

  String get fingerprint => _canonical({
        'session': session.toJson(),
        'line': storyLineId,
        'cards': {for (final e in cardRows.entries) e.key: e.value?.toJson()},
        'books': books.map((r) => r.toJson()).toList(),
        'cardRevisions': cardRevisions.map((r) => r.toJson()).toList(),
        'novel': novel?.toJson(),
        'messages': messages.values.map((r) => r.toJson()).toList(),
        'quarantineAudits':
            quarantineAudits.values.map((r) => r.toJson()).toList(),
        'messageRowids': messageRowids,
        'memories': memories.values.map((r) => r.toJson()).toList(),
        'publicSummaries':
            publicSummaries.values.map((r) => r.toJson()).toList(),
        'agentStates': agentStates.values.map((r) => r.toJson()).toList(),
        'privateSummaries':
            privateSummaries.values.map((r) => r.toJson()).toList(),
        'nonAppendRevision': nonAppendRevision,
        'agentBindings': agentBindings.values.map((r) => r.toJson()).toList(),
        'shared': sharedMemories.values.map((r) => r.toJson()).toList(),
        'revision': {
          'session': revision.session,
          'storyLine': revision.storyLine
        },
      });

  Future<void> validateReadonlyTables(AppDatabase db) async {
    final actualCards = await db.select(db.characterCards).get();
    final expectedCards = cardRows.values.whereType<CharacterCard>().toList();
    final actualRevisions = await db.select(db.cardRevisions).get();
    final actualBooks = await db.select(db.worldbooks).get();
    final actualNovels = await db.select(db.scenarios).get();
    final actualBindings = await db.select(db.characterAgentBindings).get();
    if (actualCards.length != expectedCards.length ||
        !actualCards.every(expectedCards.contains) ||
        actualRevisions.length != cardRevisions.length ||
        !actualRevisions.every(cardRevisions.contains) ||
        actualBooks.length != books.length ||
        !actualBooks.every(books.contains) ||
        actualNovels.length != (novel == null ? 0 : 1) ||
        (novel != null && actualNovels.single != novel) ||
        actualBindings.length != agentBindings.length ||
        !actualBindings.every(agentBindings.containsValue) ||
        (await db.select(db.actorStateTemplates).get()).isNotEmpty ||
        (await db.select(db.manuscriptChapters).get()).isNotEmpty) {
      throw const TurnWorkingCopyScopeException(
          'producer changed readonly resources');
    }
  }

  Future<void> validateLive(AppDatabase db,
      {bool frozenModelParams = false}) async {
    final current = await (db.select(db.conversations)
          ..where((t) => t.id.equals(session.id)))
        .getSingleOrNull();
    // The strict snapshot captured all session generation parameters before
    // provider work. Preserve edits made while it was running for the next turn.
    final live = current?.copyWith(
      strictModelOverrides: Value(session.strictModelOverrides),
      params: Value(frozenModelParams ? session.params : current.params),
    );
    // W2-1b-R2：恢复轮的会话挂载世界书 ID 以持久快照冻结（capture 侧已替换），
    // 实时挂载在两次尝试之间被合法修改（W1 解除挂载/删除源书）是预期状态，
    // 与下方世界书行一样不参与恢复轮的会话 live 比对（Q6 不被破坏）；其余
    // 会话字段、卡、修订、小说、消息、记忆等 worldbook 以外校验全部保留。
    // 注意：drift 行 == 为逐值比较，直接以 live 为准对齐 worldbookIds 后比对。
    if (recoveredWorldbooks) {
      // Legacy W2 may use removed/unmounted material. Strict retries may not:
      // repeat the same live authorization check inside the commit transaction,
      // after provider work and before applying any business row.
      if (frozenModelParams) {
        const revoked = StrictAgentGateException(
            'strict_worldbook_authorization_changed',
            '世界书授权已变化，本轮未保存，请核对授权后重新发送。');
        try {
          if (strictWorldbookAuthorizationDigest(worldbookScope) !=
              strictWorldbookAuthorizationDigest(
                  await GenerationWorldbookScope.resolve(db, session.id))) {
            throw const WorldbookScopeException();
          }
        } on WorldbookScopeException {
          throw revoked;
        } on WorldbookSourcePolicyException {
          throw revoked;
        }
      }
      if (live == null ||
          _canonical(
                  live.copyWith(worldbookIds: session.worldbookIds).toJson()) !=
              _canonical(session.toJson())) {
        throw const TurnSnapshotConflictException('session input changed');
      }
    } else if (live != session) {
      throw const TurnSnapshotConflictException('session input changed');
    }
    for (final entry in cardRows.entries) {
      final live = await (db.select(db.characterCards)
            ..where((t) => t.id.equals(entry.key)))
          .getSingleOrNull();
      if (live != entry.value) {
        throw const TurnSnapshotConflictException('member card changed');
      }
    }
    for (final revision in cardRevisions) {
      final live = await (db.select(db.cardRevisions)
            ..where((t) => t.id.equals(revision.id)))
          .getSingleOrNull();
      if (live != revision) {
        throw const TurnSnapshotConflictException(
            'bound card revision changed');
      }
    }
    if (!recoveredWorldbooks) {
      for (final book in books) {
        final live = await (db.select(db.worldbooks)
              ..where((t) => t.id.equals(book.id)))
            .getSingleOrNull();
        if (live != book) {
          throw const TurnSnapshotConflictException(
              'mounted worldbook changed');
        }
      }
    }
    // W2-1b-R1（E11/Q6）：恢复轮的书行来自持久快照，实时删除/修改是
    // 预期状态而非提交冲突——不与实时书行比对。会话、卡、修订、小说、
    // 消息、记忆等世界书以外的 live 校验全部保留。
    if (novel != null) {
      final live = await (db.select(db.scenarios)
            ..where((t) => t.id.equals(novel!.id)))
          .getSingleOrNull();
      if (live != novel) {
        throw const TurnSnapshotConflictException(
            'novel configuration changed');
      }
    }
    final liveMessages = await (db.select(db.messages)
          ..where((t) =>
              t.sessionId.equals(session.id) &
              t.storyLineId.equals(storyLineId)))
        .get();
    final liveMessageRowids = {
      for (final row in await db.customSelect(
        'SELECT id, rowid AS rowid FROM messages '
        'WHERE session_id = ? AND story_line_id = ?',
        variables: [
          Variable.withString(session.id),
          Variable.withString(storyLineId),
        ],
      ).get())
        row.read<String>('id'): row.read<int>('rowid'),
    };
    final liveAudits =
        await _readScopedQuarantineAudits(db, session.id, storyLineId);
    final liveMemories = await (db.select(db.memories)
          ..where((t) => t.sessionId.equals(session.id)))
        .get();
    final livePublicSummaries = await (db.select(db.conversationPublicSummaries)
          ..where((t) =>
              t.sessionId.equals(session.id) &
              t.storyLineId.equals(storyLineId)))
        .get();
    final livePrivateSummaries = await (db.select(db.characterPrivateSummaries)
          ..where((t) =>
              t.sessionId.equals(session.id) &
              t.storyLineId.equals(storyLineId)))
        .get();
    final liveRevisions =
        await readHistoryRevisions(db, session.id, storyLineId);
    final liveAgentStates = await (db.select(db.characterAgentStates)
          ..where((t) =>
              t.sessionId.equals(session.id) &
              t.storyLineId.equals(storyLineId)))
        .get();
    final liveAgentBindings = await (db.select(db.characterAgentBindings)
          ..where((t) =>
              t.sessionId.equals(session.id) &
              t.storyLineId.equals(storyLineId)))
        .get();
    if (liveRevisions.nonAppendRevision != nonAppendRevision ||
        liveMessages.length != messages.length ||
        !liveMessages.every((r) => messages[r.id] == r) ||
        liveAudits.length != quarantineAudits.length ||
        !liveAudits.every((r) => quarantineAudits[r.id] == r) ||
        liveMessageRowids.length != messageRowids.length ||
        !liveMessageRowids.entries
            .every((entry) => messageRowids[entry.key] == entry.value) ||
        liveMemories.length != memories.length ||
        !liveMemories.every((r) => memories[r.id] == r) ||
        livePublicSummaries.length != publicSummaries.length ||
        !livePublicSummaries.every(publicSummaries.containsValue) ||
        livePrivateSummaries.length != privateSummaries.length ||
        !livePrivateSummaries.every(privateSummaries.containsValue) ||
        liveAgentStates.length != agentStates.length ||
        !liveAgentStates.every(agentStates.containsValue) ||
        liveAgentBindings.length != agentBindings.length ||
        !liveAgentBindings.every(agentBindings.containsValue)) {
      throw const TurnSnapshotConflictException(
          'message, memory or summary input changed');
    }
  }

  Future<void> validateMemorySource(AppDatabase db, Memory memory) async {
    final source = await (db.select(db.conversations)
          ..where((t) => t.id.equals(memory.sessionId)))
        .getSingleOrNull();
    if (source == null ||
        source.novelId != session.novelId ||
        !_ids(source.memberIds).contains(memory.characterId)) {
      throw const TurnSnapshotConflictException(
          'shared memory source scope changed');
    }
  }
}

String _scope2(String sessionId, String storyLineId) =>
    '$sessionId\u0000$storyLineId';

String _scope3(String sessionId, String storyLineId, String characterId) =>
    '$sessionId\u0000$storyLineId\u0000$characterId';

Future<List<QuarantineAudit>> _readScopedQuarantineAudits(
        AppDatabase db, String sessionId, String storyLineId) =>
    (db.select(db.quarantineAudits)
          ..where((t) =>
              t.sessionId.equals(sessionId) & t.storyLineId.equals(storyLineId))
          ..orderBy(
              [(_) => OrderingTerm.asc(const CustomExpression<int>('rowid'))]))
        .get();

String _publicSummaryKey(ConversationPublicSummary row) =>
    _scope2(row.sessionId, row.storyLineId);

String _privateSummaryKey(CharacterPrivateSummary row) =>
    _scope3(row.sessionId, row.storyLineId, row.characterId);

String _agentStateKey(CharacterAgentState row) =>
    _scope3(row.sessionId, row.storyLineId, row.characterId);

List<String> _ids(String text) {
  final value = jsonDecode(text);
  if (value is! List || value.any((id) => id is! String || id.trim().isEmpty)) {
    throw const TurnWorkingCopyScopeException('invalid ID list');
  }
  return value.whereType<String>().toList();
}

Map<String, dynamic> _dims(Memory memory) {
  try {
    final value = jsonDecode(memory.importanceDims);
    if (value is Map<String, dynamic>) return value;
  } catch (_) {}
  return <String, dynamic>{};
}

int _accessCount(Memory memory) =>
    (_dims(memory)['access_count'] as num?)?.toInt() ?? 0;

String _withoutAccess(Memory memory) {
  final value = memory.toJson();
  value['importanceDims'] = _dims(memory)..remove('access_count');
  return _canonical(value);
}

// Session history retrieval still accounts for reads after a member leaves.
// No other memory content, identity, or importance dimension becomes writable.
bool _departedMemoryCompatible(Memory? before, Memory? after) =>
    before != null &&
    after != null &&
    _withoutAccess(before) == _withoutAccess(after) &&
    _accessCount(after) >= _accessCount(before);

bool _sharedCompatible(Memory base, Memory current) {
  final before = base.toJson()..remove('importanceDims');
  final after = current.toJson()..remove('importanceDims');
  if (_canonical(before) != _canonical(after) ||
      _accessCount(current) < _accessCount(base)) {
    return false;
  }
  final beforeDims = _dims(base)..remove('access_count');
  final currentDims = _dims(current)..remove('access_count');
  return beforeDims.entries.every((e) =>
      currentDims.containsKey(e.key) &&
      _canonical(currentDims[e.key]) == _canonical(e.value));
}

Object _lineInputs(StoryLineState state, String activeId) => {
      'current': state.currentId,
      'lines': state.lines.map((line) {
        final value = line.toJson();
        if (line.id == activeId) {
          value.remove('actor_state_snapshot');
          value.remove('director_snapshot');
        }
        return value;
      }).toList(),
    };

String? _preserveRuntimeExtensions(String? initial, String? changed) {
  if (initial == changed) return changed;
  final before = decodeGameEngineColumn(initial);
  final after = decodeGameEngineColumn(changed);
  final oldDir = before['runtime']['director'];
  final newDir = after['runtime']['director'];
  if (oldDir is Map && newDir is Map<String, dynamic>) {
    for (final entry in oldDir.entries) {
      if (!directorRuntimeKeys.contains(entry.key) &&
          entry.key != 'event_status') {
        if (newDir.containsKey(entry.key) &&
            _canonical(newDir[entry.key]) != _canonical(entry.value)) {
          throw const TurnWorkingCopyScopeException(
              'director extension is readonly');
        }
        newDir[entry.key as String] = entry.value;
      }
    }
  }
  final original = initial == null ? null : jsonDecode(initial);
  final produced = changed == null ? null : jsonDecode(changed);
  if (original is Map<String, dynamic> &&
      (original.containsKey('config_overrides') ||
          original.containsKey('runtime'))) {
    for (final entry in original.entries) {
      if (entry.key == 'config_overrides' || entry.key == 'runtime') continue;
      if (produced is Map &&
          produced.containsKey(entry.key) &&
          _canonical(produced[entry.key]) != _canonical(entry.value)) {
        throw const TurnWorkingCopyScopeException(
            'engine extension is readonly');
      }
      after[entry.key] = entry.value;
    }
  }
  return jsonEncode(after);
}

String? _preserveStoryExtensions(
    String? initial, String? changed, String active) {
  if (initial == changed || initial == null || changed == null) return changed;
  final original = jsonDecode(initial);
  final produced = jsonDecode(changed);
  final oldLines = original is Map ? original['lines'] : original;
  final newLines = produced is Map ? produced['lines'] : produced;
  if (oldLines is! List || newLines is! List) return changed;
  final restored = <dynamic>[];
  for (var i = 0; i < oldLines.length; i++) {
    final old = oldLines[i];
    final next = newLines[i];
    if (old is! Map || next is! Map) {
      restored.add(old);
      continue;
    }
    final line = Map<String, dynamic>.from(old);
    if (old['id'] == active) {
      for (final key in const ['actor_state_snapshot', 'director_snapshot']) {
        if (next.containsKey(key)) line[key] = next[key];
      }
    }
    restored.add(line);
  }
  final root = original is Map
      ? Map<String, dynamic>.from(original)
      : <String, dynamic>{'current_id': active};
  root['lines'] = restored;
  return jsonEncode(root);
}

String? _preserveActorExtensions(String? initial, String? changed) {
  if (initial == changed || initial == null || changed == null) return changed;
  final original = jsonDecode(initial);
  final produced = jsonDecode(changed);
  if (original is! Map || produced is! Map<String, dynamic>) return changed;
  void retainUnknown(
      Map before, Map<String, dynamic> after, Set<String> owned) {
    for (final e in before.entries) {
      if (owned.contains(e.key)) continue;
      if (after.containsKey(e.key) &&
          _canonical(after[e.key]) != _canonical(e.value)) {
        throw const TurnWorkingCopyScopeException(
            'actor metadata extension is readonly');
      }
      after[e.key as String] = e.value;
    }
  }

  retainUnknown(original, produced, const {'actors'});
  final beforeActors = original['actors'];
  final afterActors = produced['actors'];
  if (beforeActors is Map && afterActors is Map) {
    for (final e in beforeActors.entries) {
      final next = afterActors[e.key];
      if (e.value is Map && next is Map<String, dynamic>) {
        retainUnknown(e.value as Map, next,
            const {'name', 'template_id', 'role', 'description', 'state'});
      }
    }
  }
  return jsonEncode(produced);
}

dynamic _freezeJson(dynamic value) {
  if (value is Map) {
    return Map<String, dynamic>.unmodifiable({
      for (final e in value.entries) e.key as String: _freezeJson(e.value),
    });
  }
  if (value is List) return List<dynamic>.unmodifiable(value.map(_freezeJson));
  return value;
}

String _canonical(dynamic value) {
  dynamic ordered(dynamic v) {
    if (v is Map) {
      final keys = v.keys.cast<String>().toList()..sort();
      return {for (final key in keys) key: ordered(v[key])};
    }
    if (v is List) return v.map(ordered).toList();
    return v;
  }

  return jsonEncode(ordered(value));
}
