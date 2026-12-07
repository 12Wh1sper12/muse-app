// ApiClient 故事线领域：创建/切换/删除/重命名 + 快照保存恢复。
part of '../api.dart';

extension ApiStoryLines on ApiClient {
  /// 获取会话的故事线状态（含 currentId）。
  /// 无记录时返回默认状态（current=main, lines=[main]）。
  Future<StoryLineState> getStoryLineState(String sid) async {
    final row = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
    if (row == null) return defaultStoryLineState();
    return decodeStoryLineState(row.storyLines);
  }

  /// 创建新故事线（不切换当前线）。
  /// 返回新故事线 ID。
  Future<String> createStoryLineInSession(String sid, String name) =>
      _db.transaction(() async {
        final state = await getStoryLineState(sid);
        final updated = addStoryLine(state, name);
        await _saveStoryLineState(sid, updated);
        final line = updated.lines.last.id;
        final session = await _isolationSession(sid);
        if (session.isolationMode == 'strict' && _strictSessionAllowed(sid)) {
          await _initializeNewStrictLine(sid, line);
        }
        return line;
      });

  /// 切换当前活跃故事线。
  ///
  /// 切换流程：
  /// 1. 保存旧线 actor_state + 导演运行时到快照
  /// 2. 读取新线快照写回 actor_state 列 + runtime.director
  /// 3. 更新 currentId
  /// 读取、快照计算与两次写入共用短事务，避免状态混读或只提交一半。
  Future<void> switchStoryLineInSession(String sid, String lineId) =>
      _db.transaction(() async {
        final row = await (_db.select(_db.conversations)
              ..where((t) => t.id.equals(sid)))
            .getSingleOrNull();
        if (row == null) return;
        final state = decodeStoryLineState(row.storyLines);
        if (!storyLineExists(state.lines, lineId)) return;
        if (state.currentId == lineId) return; // 已是当前线
        final history = await readEffectiveHistoryState(_db, sid, lineId);
        final verified =
            <String, (FixedAgentAuthorization, CharacterAgentState)>{};
        for (final owner in sessionMemberIds(row).toSet()) {
          final authorization =
              await readFixedAgentAuthorization(_db, sid, lineId, owner);
          if (authorization == null) continue;
          final proof = await readVerifiedOpaqueAgentState(_db, authorization,
              history: history);
          if (proof != null) verified[owner] = (authorization, proof);
        }

        // 1. 保存旧线快照（v11：导演运行时来源 runtime.director，Bug B 根治）
        final saved = saveStoryLineSnapshot(
          state,
          state.currentId,
          actorStateJson: row.actorState,
          directorJson: await currentRuntimeDirectorJson(_db, sid),
        );

        // 2. 切换 + 读新线快照
        final switched = switchStoryLine(saved, lineId);
        final snapshot = getStoryLineSnapshot(switched, lineId);

        // 3. 写回 DB：story_lines + actor_state 列 + runtime.director
        await (_db.update(_db.conversations)..where((t) => t.id.equals(sid)))
            .write(ConversationsCompanion(
          storyLines: Value(encodeStoryLineState(switched)),
          actorState: Value(snapshot.actorStateJson),
        ));
        await restoreDirectorRuntimeFromJson(_db, sid, snapshot.directorJson);
        await advanceEffectiveHistoryRevision(_db, sid, lineId);
        final after = await readEffectiveHistoryState(_db, sid, lineId);
        for (final entry in verified.entries) {
          final (authorization, proof) = entry.value;
          if (await readFixedAgentAuthorization(_db, sid, lineId, entry.key) !=
                  authorization ||
              !await advanceVerifiedOpaqueAgentState(_db, proof, after)) {
            throw StateError('故事线的角色代理状态已变化，请刷新后重试。');
          }
        }
      });

  /// 删除故事线（不能删 main，不能删最后一条）。
  /// 若删除当前线，自动切回 main 并恢复其快照。
  Future<void> deleteStoryLineInSession(String sid, String lineId) =>
      _db.transaction(() async {
        final row = await (_db.select(_db.conversations)
              ..where((t) => t.id.equals(sid)))
            .getSingleOrNull();
        if (row == null) return;
        final state = decodeStoryLineState(row.storyLines);
        var updated = removeStoryLine(state, lineId);
        if (updated == state) return; // 未删除（main 或最后一条）

        final retainedPublic = await (_db.select(_db.memories)
              ..where((t) =>
                  t.sessionId.equals(sid) &
                  t.storyLineId.equals(lineId) &
                  t.visibility.equals('public'))
              ..limit(1))
            .getSingleOrNull();
        final retainedAudit = await (_db.select(_db.quarantineAudits)
              ..where(
                  (t) => t.sessionId.equals(sid) & t.storyLineId.equals(lineId))
              ..limit(1))
            .getSingleOrNull();
        final retainedCandidate = retainedAudit == null &&
            await (_db.select(_db.messages)
                      ..where((t) =>
                          t.sessionId.equals(sid) &
                          t.storyLineId.equals(lineId) &
                          t.visibility.equals('quarantined'))
                      ..limit(1))
                    .getSingleOrNull() !=
                null;
        if (retainedPublic != null ||
            retainedAudit != null ||
            retainedCandidate) {
          updated = StoryLineState(
            currentId: updated.currentId,
            lines: updated.lines,
            retiredLineIds: {...updated.retiredLineIds, lineId},
          );
        }
        await _deleteV26SnapshotsForSessions([sid], storyLineId: lineId);
        // SNAP-01 includes failed-attempt material without message anchors.
        // Retire it with its line rather than leaving private recovery orphans.
        await (_db.delete(_db.generationWorldbookSnapshots)
              ..where((t) =>
                  t.sessionId.equals(sid) & t.storyLineId.equals(lineId)))
            .go();
        // v26 rows have no physical foreign keys: remove every per-line Agent
        // object and its private memories in the same transaction as the line.
        await (_db.delete(_db.characterAgentStates)
              ..where((t) =>
                  t.sessionId.equals(sid) & t.storyLineId.equals(lineId)))
            .go();
        await (_db.delete(_db.characterPrivateSummaries)
              ..where((t) =>
                  t.sessionId.equals(sid) & t.storyLineId.equals(lineId)))
            .go();
        await (_db.delete(_db.characterAgentBindings)
              ..where((t) =>
                  t.sessionId.equals(sid) & t.storyLineId.equals(lineId)))
            .go();
        await (_db.delete(_db.conversationPublicSummaries)
              ..where((t) =>
                  t.sessionId.equals(sid) & t.storyLineId.equals(lineId)))
            .go();
        await (_db.delete(_db.memories)
              ..where((t) =>
                  t.sessionId.equals(sid) &
                  t.storyLineId.equals(lineId) &
                  t.visibility.isIn(['private', 'global'])))
            .go();

        final overrides = removeStoryModelOverrides(row, lineId);
        final snapshot = state.currentId == lineId
            ? getStoryLineSnapshot(updated, defaultStoryLineId)
            : null;
        await (_db.update(_db.conversations)..where((t) => t.id.equals(sid)))
            .write(ConversationsCompanion(
          storyLines: Value(encodeStoryLineState(updated)),
          strictModelOverrides: overrides,
          isolationPendingLines: Value(encodeIsolationLines(
              decodeIsolationLines(row.isolationPendingLines)..remove(lineId))),
          isolationRestorePendingLines: Value(encodeIsolationLines(
              decodeIsolationLines(row.isolationRestorePendingLines)
                ..remove(lineId))),
          isolationBootstrapLines: Value(encodeIsolationLines(
              decodeIsolationLines(row.isolationBootstrapLines)..remove(lineId))),
          actorState: snapshot == null
              ? const Value.absent()
              : Value(snapshot.actorStateJson),
        ));
        // 若删除的是当前线，恢复 main 快照（v11：actor_state 列 + runtime.director）
        if (snapshot != null) {
          await restoreDirectorRuntimeFromJson(_db, sid, snapshot.directorJson);
        }
      });

  /// 重命名故事线。
  Future<void> renameStoryLineInSession(
      String sid, String lineId, String newName) async {
    final state = await getStoryLineState(sid);
    final updated = renameLineInState(state, lineId, newName);
    await _saveStoryLineState(sid, updated);
  }

  /// 更新当前故事线的快照（保存当前 actor_state + 导演运行时到快照）。
  ///
  /// 用于生成后把最新状态存到当前线快照，切换走再切回来时可恢复。
  Future<void> saveCurrentStoryLineSnapshot(String sid) async {
    final row = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
    if (row == null) return;
    final state = decodeStoryLineState(row.storyLines);
    final updated = saveStoryLineSnapshot(
      state,
      state.currentId,
      actorStateJson: row.actorState,
      // v11：导演运行时来源 runtime.director（Bug B 根治）
      directorJson: await currentRuntimeDirectorJson(_db, sid),
    );
    await _saveStoryLineState(sid, updated);
  }

  Future<void> _saveStoryLineState(String sid, StoryLineState state) async {
    await (_db.update(_db.conversations)..where((t) => t.id.equals(sid))).write(
        ConversationsCompanion(storyLines: Value(encodeStoryLineState(state))));
  }
}
