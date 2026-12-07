part of '../api.dart';

typedef ChatIsolation = ({
  bool strict,
  bool shouldAsk,
  bool canUpgrade,
  bool linePending,
  bool localRoutesPending,
  int revision,
});

typedef SessionSummarySnapshot = ({
  String isolationMode,
  String isolationDecision,
  String publicSummary,
  List<AgentSummarySnapshot> agents,
});

typedef AgentSummarySnapshot = ({
  String characterId,
  String name,
  String? modelId,
  String privateSummary,
  bool hasState,
});

class SessionIsolationUpgrade {
  final String sessionId;
  final String storyLineId;
  final Map<String, String> fixedRevisions;
  final Map<String, AgentModelRoute> routes;
  final bool archivesSharedMemory;
  final int legacyMemoryCount;
  final int pendingLineCount;
  final bool repairsWorldbooks;
  final SessionModelOverrideAction? legacyModelDecision;
  final Map<String, String> _selectedModels;
  final String _changeId;
  final String _fingerprint;

  SessionIsolationUpgrade._({
    required this.sessionId,
    required this.storyLineId,
    required Map<String, String> fixedRevisions,
    required Map<String, AgentModelRoute> routes,
    required this.archivesSharedMemory,
    required this.legacyMemoryCount,
    required this.pendingLineCount,
    required this.repairsWorldbooks,
    required this.legacyModelDecision,
    required Map<String, String> selectedModels,
    required String changeId,
    required String fingerprint,
  })  : fixedRevisions = Map.unmodifiable(fixedRevisions),
        routes = Map.unmodifiable(routes),
        _selectedModels = Map.unmodifiable(selectedModels),
        _changeId = changeId,
        _fingerprint = fingerprint;
}

extension ApiSessionIsolation on ApiClient {
  Future<db_rows.Conversation> _isolationSession(String sid) =>
      (_db.select(_db.conversations)..where((t) => t.id.equals(sid)))
          .getSingle();

  Future<SessionSummarySnapshot> inspectSessionSummaries(
    String sid,
    String storyLineId,
  ) =>
      _db.transaction(() async {
        final session = await _isolationSession(sid);
        if (!decodeStoryLineState(session.storyLines)
            .lines.any((line) => line.id == storyLineId)) {
          throw StateError('故事线已变化，请重新打开摘要。');
        }
        final public = await (_db.select(_db.conversationPublicSummaries)
              ..where((t) =>
                  t.sessionId.equals(sid) & t.storyLineId.equals(storyLineId)))
            .getSingleOrNull();
        final agents = <AgentSummarySnapshot>[];
        for (final cid in sessionMemberIds(session)) {
          final card = await (_db.select(_db.characterCards)
                ..where((t) => t.id.equals(cid)))
              .getSingleOrNull();
          final binding = await (_db.select(_db.characterAgentBindings)
                ..where((t) =>
                    t.sessionId.equals(sid) &
                    t.storyLineId.equals(storyLineId) &
                    t.characterId.equals(cid)))
              .getSingleOrNull();
          final summary = await (_db.select(_db.characterPrivateSummaries)
                ..where((t) =>
                    t.sessionId.equals(sid) &
                    t.storyLineId.equals(storyLineId) &
                    t.characterId.equals(cid)))
              .getSingleOrNull();
          final state = await (_db.select(_db.characterAgentStates)
                ..where((t) =>
                    t.sessionId.equals(sid) &
                    t.storyLineId.equals(storyLineId) &
                    t.characterId.equals(cid)))
              .getSingleOrNull();
          agents.add((
            characterId: cid,
            name: card?.name ?? '已有角色',
            modelId: binding?.modelId,
            privateSummary: summary?.privateSummary ?? '',
            hasState: state != null,
          ));
        }
        return (
          isolationMode: session.isolationMode,
          isolationDecision: switch (session.isolationDecision) {
            'new' => 'born_strict',
            'upgraded' => 'migrated',
            final decision => decision,
          },
          publicSummary: public?.summary ??
              // Legacy generation stores its session-wide summary in memory.
              (session.isolationMode == 'strict' ? '' : (session.memory ?? '')),
          agents: List<AgentSummarySnapshot>.unmodifiable(agents),
        );
      });

  Future<ChatIsolation> getChatIsolation(String sid, String line) =>
      _db.transaction(() async {
        final session = await _isolationSession(sid);
        return (
          strict: session.isolationMode == 'strict',
          shouldAsk: session.isolationMode == 'legacy' &&
              session.isolationDecision == 'pending' &&
              _strictSessionAllowed(sid),
          canUpgrade:
              session.isolationMode == 'legacy' && _strictSessionAllowed(sid),
          linePending: decodeIsolationLines(session.isolationPendingLines)
              .contains(line),
          localRoutesPending:
              decodeIsolationLines(session.isolationRestorePendingLines)
                  .contains(line),
          revision: session.isolationRevision,
        );
      });

  Future<({String code, String message})?> inspectChatGeneration(
          String sid, String line) =>
      _db.transaction(() async {
        final session = await _isolationSession(sid);
        if (session.isolationMode != 'strict') return null;
        try {
          requirePersistedStrict(session, line, _strictSessionAllowed);
          final binding = await (_db.select(_db.characterAgentBindings)
                ..where(
                    (t) => t.sessionId.equals(sid) & t.storyLineId.equals(line))
                ..limit(1))
              .getSingleOrNull();
          if (binding == null &&
              decodeIsolationLines(session.isolationBootstrapLines)
                  .contains(line)) {
            await _agentBindings.planInitialBindings(session);
          }
          return null;
        } on StrictAgentGateException catch (issue) {
          return (code: issue.code, message: issue.message);
        } on AgentBindingException catch (issue) {
          return (code: issue.code, message: issue.message);
        }
      });

  Future<void> retainLegacyChat(String sid, int revision) =>
      _db.transaction(() async {
        final updated = await (_db.update(_db.conversations)
              ..where((t) =>
                  t.id.equals(sid) &
                  t.isolationMode.equals('legacy') &
                  t.isolationDecision.equals('pending') &
                  t.isolationRevision.equals(revision)))
            .write(ConversationsCompanion(
          isolationDecision: const Value('retained'),
          isolationRevision: Value(revision + 1),
        ));
        if (updated != 1) throw _migrationConflict;
      });

  Future<SessionIsolationUpgrade> previewSessionIsolationUpgrade(
    String sid,
    String line, {
    SessionModelOverrideAction? legacyModelDecision,
    bool repairWorldbooks = false,
    Map<String, String> baseModels = const {},
  }) =>
      _db.transaction(() async {
        final (plan, _, _, _) = await _planIsolationUpgrade(sid, line,
            legacyModelDecision, repairWorldbooks, baseModels, newId());
        return plan;
      });

  Future<void> confirmSessionIsolationUpgrade(SessionIsolationUpgrade proposal,
      {bool Function()? ownsWorkspace}) async {
    final sid = proposal.sessionId;
    final line = proposal.storyLineId;
    enterSessionGeneration(_db, sid);
    try {
      await runSqliteWriteTransaction(_db, () async {
        await _db.customStatement(
            'UPDATE conversations SET isolation_revision = isolation_revision WHERE 0');
        if (ownsWorkspace?.call() == false) throw _migrationConflict;
        final (current, session, plans, oldMemories) =
            await _planIsolationUpgrade(
                sid,
                line,
                proposal.legacyModelDecision,
                proposal.repairsWorldbooks,
                proposal._selectedModels,
                proposal._changeId);
        if (current._fingerprint != proposal._fingerprint) {
          throw _migrationConflict;
        }
        await archiveLegacyAgentMemories(_db, oldMemories);
        await _agentBindings.applyInitialBindings(sid, line, plans);
        final changed = await (_db.update(_db.conversations)
              ..where((t) =>
                  t.id.equals(sid) &
                  t.isolationRevision.equals(session.isolationRevision - 1)))
            .write(ConversationsCompanion(
          isolationMode: Value(session.isolationMode),
          isolationDecision: Value(session.isolationDecision),
          isolationRevision: Value(session.isolationRevision),
          isolationPendingLines: Value(session.isolationPendingLines),
          isolationRestorePendingLines:
              Value(session.isolationRestorePendingLines),
          isolationRecoveryBindings: Value(session.isolationRecoveryBindings),
          memberRevisions: Value(session.memberRevisions),
          memory: Value(session.memory),
          archivedLegacyMemory: Value(session.archivedLegacyMemory),
          memoryScope: Value(session.memoryScope),
          worldbookSourcePolicy: Value(session.worldbookSourcePolicy),
          worldbookIds: Value(session.worldbookIds),
          strictModelOverrides: Value(session.strictModelOverrides),
        ));
        if (changed != 1 || ownsWorkspace?.call() == false) {
          throw _migrationConflict;
        }
      });
    } finally {
      leaveSessionGeneration(_db, sid);
    }
  }

  Future<
          (
            SessionIsolationUpgrade,
            db_rows.Conversation,
            Map<String,
                ({FixedAgentCard fixed, AgentModelRoute route, String preset})>,
            List<Memory>
          )>
      _planIsolationUpgrade(
          String sid,
          String line,
          SessionModelOverrideAction? legacyModelDecision,
          bool repairWorldbooks,
          Map<String, String> models,
          String changeId) async {
    final session = await _isolationSession(sid);
    final firstUpgrade = session.isolationMode == 'legacy';
    final lines = decodeStoryLineState(session.storyLines);
    final pending = decodeIsolationLines(session.isolationPendingLines);
    final restorePending =
        decodeIsolationLines(session.isolationRestorePendingLines);
    if (!_strictSessionAllowed(sid) ||
        !isActiveStoryLine(session.storyLines, line) ||
        (!firstUpgrade && !pending.contains(line))) {
      throw _migrationConflict;
    }
    final members = sessionMemberIds(session);
    if (members.isEmpty ||
        members.toSet().length != members.length ||
        !members.toSet().containsAll(models.keys)) {
      throw const AgentBindingException('binding_card', '请先核对会话成员和固定资料。');
    }
    final revisions = decodeBindings(session.memberRevisions);
    var completedRevisions = session.memberRevisions;
    for (final owner in members) {
      if (revisions.containsKey(owner)) continue;
      final card = await (_db.select(_db.characterCards)
            ..where((t) => t.id.equals(owner)))
          .getSingleOrNull();
      final revision = card?.currentRevisionId;
      if (revision == null ||
          (card!.novelId != null && card.novelId != session.novelId)) {
        throw const AgentBindingException(
            'binding_card', '找不到可核实的角色修订。请修复角色资料或恢复备份。');
      }
      revisions[owner] = revision;
      completedRevisions = canonicalJson(revisions);
    }
    if (firstUpgrade) pending.addAll(lines.lines.map((line) => line.id));
    pending.remove(line);
    restorePending.remove(line);
    var plannedSession = session.copyWith(
      isolationMode: 'strict',
      isolationDecision: 'upgraded',
      isolationRevision: session.isolationRevision + 1,
      isolationPendingLines: encodeIsolationLines(pending),
      isolationRestorePendingLines: encodeIsolationLines(restorePending),
      isolationRecoveryBindings: completedRevisions == session.memberRevisions
          ? Value(session.isolationRecoveryBindings)
          : Value(canonicalJson({
              'before': session.memberRevisions,
              'after': completedRevisions
            })),
      memberRevisions: Value(completedRevisions),
      memoryScope: 'independent',
      memory: const Value(null),
      archivedLegacyMemory:
          Value(session.archivedLegacyMemory ?? session.memory),
      strictModelOverrides: Value(await planLegacyModelDisposition(
          session, line, legacyModelDecision,
          adoptChangeId: changeId)),
    );
    if (repairWorldbooks) {
      final mounts = <String>[];
      for (final id in decodeStrList(session.worldbookIds)) {
        final book = await (_db.select(_db.worldbooks)
              ..where((t) => t.id.equals(id)))
            .getSingleOrNull();
        if (book != null && book.novelId == session.novelId) mounts.add(id);
      }
      plannedSession = plannedSession.copyWith(
        worldbookIds: jsonEncode(mounts.toSet().toList()),
        worldbookSourcePolicy: Value(
            jsonEncode(const WorldbookSourcePolicy.includeAll().toJson())),
      );
    }
    final scope =
        await GenerationWorldbookScope.resolveForSession(_db, plannedSession);
    final plans = await _agentBindings.planInitialBindings(plannedSession,
        models: models);
    final overrideRoutes = <String, String?>{};
    for (final override in readSessionModelOverrideLines(plannedSession)[line]
            ?.byCharacter
            .values ??
        const <SessionModelOverride>[]) {
      final route = await resolveStrictAgentRoute(override.modelId);
      overrideRoutes[route.modelId] = route.endpoint?.toString();
    }
    final memory = await readUnarchivedLegacyAgentMemories(_db, sid, line);
    final history = await readEffectiveHistoryState(_db, sid, line);
    final oldBindings = await (_db.select(_db.characterAgentBindings)
          ..where((t) => t.sessionId.equals(sid) & t.storyLineId.equals(line))
          ..orderBy([(t) => OrderingTerm.asc(t.characterId)]))
        .get();
    final oldStates = await (_db.select(_db.characterAgentStates)
          ..where((t) => t.sessionId.equals(sid) & t.storyLineId.equals(line))
          ..orderBy([(t) => OrderingTerm.asc(t.characterId)]))
        .get();
    final fingerprint = turnSnapshotDigest({
      'base': session.toJson(),
      'planned': plannedSession.toJson(),
      'history': [history.revision, history.nonAppendRevision, history.digest],
      'memory': [for (final row in memory) row.toJson()],
      'oldBindings': [for (final row in oldBindings) row.toJson()],
      'oldStates': [for (final row in oldStates) row.toJson()],
      'books': [for (final row in scope.books) row.toJson()],
      'overrides': overrideRoutes,
      'bindings': {
        for (final entry in plans.entries)
          entry.key: [
            entry.value.fixed.cardRevision.toJson(),
            entry.value.route.modelId,
            entry.value.route.endpoint?.toString(),
            entry.value.preset
          ],
      },
    });
    return (
      SessionIsolationUpgrade._(
        sessionId: sid,
        storyLineId: line,
        fixedRevisions: {for (final owner in members) owner: revisions[owner]!},
        routes: {
          for (final entry in plans.entries) entry.key: entry.value.route
        },
        archivesSharedMemory: session.memory?.isNotEmpty == true,
        legacyMemoryCount: memory.length,
        pendingLineCount: pending.length,
        repairsWorldbooks: repairWorldbooks,
        legacyModelDecision: legacyModelDecision,
        selectedModels: models,
        changeId: changeId,
        fingerprint: fingerprint,
      ),
      plannedSession,
      plans,
      memory
    );
  }

  Future<void> verifyRestoredChatRoutes(String sid, String line,
          {bool Function()? ownsWorkspace}) =>
      runSqliteWriteTransaction(_db, () async {
        await _db.customStatement(
            'UPDATE conversations SET isolation_revision = isolation_revision WHERE 0');
        final session = await _isolationSession(sid);
        requirePersistedStrict(session, line, _strictSessionAllowed,
            requireReadyLine: false);
        if (!isActiveStoryLine(session.storyLines, line) ||
            ownsWorkspace?.call() == false) {
          throw _migrationConflict;
        }
        final pending =
            decodeIsolationLines(session.isolationRestorePendingLines);
        if (!pending.remove(line)) return;
        final bootstrap = decodeIsolationLines(session.isolationBootstrapLines);
        if (bootstrap.contains(line)) {
          final binding = await (_db.select(_db.characterAgentBindings)
                ..where(
                    (t) => t.sessionId.equals(sid) & t.storyLineId.equals(line))
                ..limit(1))
              .getSingleOrNull();
          if (binding == null) {
            final plans = await _agentBindings.planInitialBindings(session);
            await _agentBindings.applyInitialBindings(sid, line, plans);
          }
          bootstrap.remove(line);
        }
        final models = <String>{};
        for (final owner in sessionMemberIds(session)) {
          final authorization =
              await readFixedAgentAuthorization(_db, sid, line, owner);
          if (authorization == null) {
            throw const AgentBindingException(
                'binding_pending', '请先确认每位角色的基础模型绑定。');
          }
          models.add(authorization.binding.modelId);
        }
        models.addAll(readSessionModelOverrideLines(session)[line]
                ?.byCharacter
                .values
                .map((entry) => entry.modelId) ??
            const []);
        for (final model in models) {
          await resolveStrictAgentRoute(model);
        }
        if (ownsWorkspace?.call() == false) throw _migrationConflict;
        await (_db.update(_db.conversations)..where((t) => t.id.equals(sid)))
            .write(ConversationsCompanion(
          isolationRestorePendingLines: Value(encodeIsolationLines(pending)),
          isolationBootstrapLines: Value(encodeIsolationLines(bootstrap)),
          isolationRevision: Value(session.isolationRevision + 1),
        ));
      });

  ConversationsCompanion _newSessionIsolation(String sid) =>
      _newStrictAllowed(sid)
          ? const ConversationsCompanion(
              isolationMode: Value('strict'), isolationDecision: Value('new'))
          : const ConversationsCompanion();

  Future<void> _initializeNewStrictLine(String sid, String line,
      {bool requireConfigured = false}) async {
    final session = await _isolationSession(sid);
    if (session.isolationMode != 'strict') return;
    requirePersistedStrict(session, line, _strictSessionAllowed);
    final bootstrap = decodeIsolationLines(session.isolationBootstrapLines);
    if (requireConfigured && !bootstrap.contains(line)) return;
    final rows = await (_db.select(_db.characterAgentBindings)
          ..where((t) => t.sessionId.equals(sid) & t.storyLineId.equals(line))
          ..limit(1))
        .get();
    if (rows.isNotEmpty) return;
    final service = _agentBindings;
    try {
      final plans = await service.planInitialBindings(session);
      await service.applyInitialBindings(sid, line, plans);
      if (bootstrap.remove(line)) {
        await _writeBootstrapLines(session, bootstrap);
      }
    } on AgentBindingException catch (issue) {
      if (requireConfigured ||
          !const {
            'model_id',
            'model_unavailable',
            'provider_settings',
            'provider_route',
            'binding_preset',
          }.contains(issue.code)) {
        rethrow;
      }
      if (bootstrap.add(line)) await _writeBootstrapLines(session, bootstrap);
    }
  }

  Future<void> _writeBootstrapLines(
          db_rows.Conversation session, Set<String> lines) =>
      (_db.update(_db.conversations)..where((t) => t.id.equals(session.id)))
          .write(ConversationsCompanion(
        isolationBootstrapLines: Value(encodeIsolationLines(lines)),
        isolationRevision: Value(session.isolationRevision + 1),
      ));
}

const _migrationConflict =
    AgentBindingException('isolation_conflict', '会话、历史或配置已变化，请刷新后重新预览。');
