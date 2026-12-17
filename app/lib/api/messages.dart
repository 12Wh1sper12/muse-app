// ApiClient 消息领域：读取/编辑/删除/重新生成 + 分支版本切换与批量查询。
part of '../api.dart';

extension ApiMessages on ApiClient {
  Future<List<ChatMessage>> getMessages(String sid,
      {int? limit,
      int offset = 0,
      String storyLineId = defaultStoryLineId}) async {
    final rows = await _db.transaction(() async {
      if (!await _isLiveMessageLine(sid, storyLineId)) return <Message>[];
      return _selectMessagesWithSelected(sid, limit, offset, storyLineId);
    });
    return rows
        .map((m) => ChatMessage(
              role: m.role,
              content: m.content,
              characterId: m.characterId,
              modelId: m.modelId,
              messageId: m.id,
              groupId: m.groupId,
              createdAt: m.createdAt,
              variant: m.variant, // B10：旁路行带 variant 供 UI 区分渲染
              visibility: m.visibility,
              quarantineReason: m.quarantineReason,
            ))
        .toList();
  }

  /// 取消息，分支处理：有 group_id 的消息只保留 is_selected=true 版本，
  /// 无 group_id 的独立消息全部保留。
  Future<List<Message>> _selectMessagesWithSelected(
      String sid, int? limit, int offset, String storyLineId) async {
    List<Message> raw;
    if (limit != null && offset == 0) {
      final desc = _db.select(_db.messages)
        ..where((t) =>
            t.sessionId.equals(sid) &
            t.storyLineId.equals(storyLineId) &
            (t.groupId.isNull() |
                t.groupId.equals('') |
                t.visibility.equals('quarantined') |
                t.isSelected.equals(true)))
        // SQLite stores these timestamps at second precision. Preserve the
        // insertion order of ties, including imported/non-chronological IDs.
        ..orderBy([
          (t) => OrderingTerm.desc(t.createdAt),
          (_) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
        ])
        ..limit(limit);
      raw = await desc.get();
      raw = raw.reversed.toList();
    } else {
      final query = _db.select(_db.messages)
        ..where((t) =>
            t.sessionId.equals(sid) &
            t.storyLineId.equals(storyLineId) &
            (t.groupId.isNull() |
                t.groupId.equals('') |
                t.visibility.equals('quarantined') |
                t.isSelected.equals(true)))
        ..orderBy([
          (t) => OrderingTerm.asc(t.createdAt),
          (_) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
        ])
        ..limit(limit ?? 100000, offset: offset);
      raw = await query.get();
    }
    return raw;
  }

  Future<bool> _isLiveMessageLine(String sid, String line) async {
    final session = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
    return session != null &&
        storyLineExists(decodeStoryLineState(session.storyLines).lines, line);
  }

  // Callers keep scope validation and the message operation in one snapshot.
  Future<Message?> _selectLiveMessage(String sid, String mid,
      {String? storyLineId}) async {
    final messages = _db.messages;
    final target = messages.id.equals(mid) & messages.sessionId.equals(sid);
    final row = await (_db.select(messages)
          ..where((t) => storyLineId == null
              ? target
              : target & t.storyLineId.equals(storyLineId)))
        .getSingleOrNull();
    if (row == null || !await _isLiveMessageLine(sid, row.storyLineId)) {
      return null;
    }
    return row;
  }

  Future<Trace?> getTrace(String sid, String mid) => _getTraceInScope(sid, mid);

  Future<Trace?> _getTraceInScope(String sid, String mid,
          {String? storyLineId}) =>
      _db.transaction(() async {
        final row =
            await _selectLiveMessage(sid, mid, storyLineId: storyLineId);
        if (row == null && storyLineId != null) {
          throw StateError('消息已变化，请刷新对话');
        }
        final provenance = row?.provenance;
        if (provenance == null) return null;
        final data = provenanceWithoutSnapshot(provenance);
        return data == null ? null : Trace.fromJson(data);
      });

  Future<void> editMessage(String sid, String mid, String content) =>
      _editMessageInScope(sid, mid, content);

  Future<void> publishQuarantinedMessage(String sid, String mid,
          {String storyLineId = defaultStoryLineId}) =>
      _resolveQuarantinedMessage(
          sid, mid, storyLineId, QuarantineAction.publishedAnyway);

  Future<void> editAndPublishQuarantinedMessage(
      String sid, String mid, String content,
      {String storyLineId = defaultStoryLineId}) async {
    if (content.trim().isEmpty) throw ArgumentError('请输入公开正文');
    await _resolveQuarantinedMessage(
        sid, mid, storyLineId, QuarantineAction.editedAndPublished,
        content: content);
  }

  Future<void> discardQuarantinedMessage(String sid, String mid,
          {String storyLineId = defaultStoryLineId}) =>
      _resolveQuarantinedMessage(
          sid, mid, storyLineId, QuarantineAction.discarded);

  Future<void> _resolveQuarantinedMessage(
      String sid, String mid, String line, QuarantineAction action,
      {String? content}) async {
    enterSessionGeneration(_db, sid);
    try {
      await _db.transaction(() async {
        final row = await _selectLiveMessage(sid, mid, storyLineId: line);
        if (row == null || row.visibility != 'quarantined') {
          throw StateError('隔离消息已变化，请刷新对话');
        }
        final target = _db.messages;
        final scope =
            target.sessionId.equals(sid) & target.storyLineId.equals(line);
        final quarantined = scope &
            target.id.equals(mid) &
            target.visibility.equals('quarantined');
        final before = await captureEffectiveHistoryState(_db, sid, line);
        Future<void> audit(int after) => _db.into(_db.quarantineAudits).insert(
              quarantineAudit(
                  sessionId: sid,
                  storyLineId: line,
                  messageId: mid,
                  characterId: row.characterId!,
                  action: action,
                  reason: row.quarantineReason,
                  before: before.revision,
                  after: after),
            );
        if (action == QuarantineAction.discarded) {
          await audit(before.revision);
          final deleted = await (_db.delete(target)..where((_) => quarantined))
              .goAndReturn();
          if (deleted.length != 1) throw StateError('隔离消息已变化，请刷新对话');
          await cleanDeletedMessageReferences(_db, deleted);
          return;
        }

        final session = await (_db.select(_db.conversations)
              ..where((t) => t.id.equals(sid)))
            .getSingle();
        final members = sessionMemberIds(session).toSet();
        final verified = <CharacterAgentState>[];
        for (final member in members) {
          final auth =
              await readFixedAgentAuthorization(_db, sid, line, member);
          if (auth == null) continue;
          final state =
              await readVerifiedOpaqueAgentState(_db, auth, history: before);
          if (state != null) verified.add(state);
        }
        // The public version stays selected until this candidate is published.
        if (row.groupId case final group? when group.isNotEmpty) {
          await (_db.update(target)
                ..where((_) =>
                    scope &
                    target.groupId.equals(group) &
                    target.visibility.equals('public') &
                    target.isSelected.equals(true)))
              .write(const MessagesCompanion(isSelected: Value(false)));
        }
        final updated = await (_db.update(target)..where((_) => quarantined))
            .write(MessagesCompanion(
          visibility: const Value('public'),
          quarantineReason: const Value(null),
          isSelected: const Value(true),
          content: content == null ? const Value.absent() : Value(content),
          provenance: Value(jsonEncode({
            ...decodeDict(row.provenance),
            'quarantine_resolution': {'action': action.code},
          })),
        ));
        if (updated != 1) throw StateError('隔离消息已变化，请刷新对话');
        final after =
            await finalizeEffectiveHistoryMutation(_db, sid, line, before);
        for (final state in verified) {
          if (!await advanceVerifiedOpaqueAgentState(_db, state, after)) {
            throw StateError('角色状态已变化，请刷新对话');
          }
        }
        if (after.nonAppendRevision > before.nonAppendRevision) {
          await clearLiveHistorySummaries(_db, sid, line, members);
        }
        await audit(after.revision);
      });
    } finally {
      leaveSessionGeneration(_db, sid);
    }
  }

  Future<void> _editMessageInScope(String sid, String mid, String content,
          {String? storyLineId}) =>
      _db.transaction(() async {
        final row =
            await _selectLiveMessage(sid, mid, storyLineId: storyLineId);
        if (row != null) {
          if (row.visibility == 'quarantined') {
            throw StateError('请使用隔离消息的编辑后公开操作');
          }
          final line = row.storyLineId;
          final before = await captureEffectiveHistoryState(_db, sid, line);
          final updated = await (_db.update(_db.messages)
                ..where((t) =>
                    t.id.equals(mid) &
                    t.sessionId.equals(sid) &
                    t.storyLineId.equals(line)))
              .write(MessagesCompanion(content: Value(content)));
          if (updated == 1) {
            await finalizeEffectiveHistoryMutation(_db, sid, line, before);
            return;
          }
        }
        if (storyLineId != null) {
          throw StateError('消息已变化，请刷新对话');
        }
      });

  Future<void> deleteMessage(String sid, String mid) =>
      _deleteMessageInScope(sid, mid);

  Future<void> _deleteMessageInScope(String sid, String mid,
          {String? storyLineId}) =>
      _db.transaction(() async {
        final row =
            await _selectLiveMessage(sid, mid, storyLineId: storyLineId);
        if (row == null) {
          if (storyLineId != null) throw StateError('消息已变化，请刷新对话');
          return;
        }
        if (row.visibility == 'quarantined') {
          throw StateError('请使用隔离消息的丢弃操作');
        }
        final line = row.storyLineId;
        final before = await captureEffectiveHistoryState(_db, sid, line);
        final deleted = await (_db.delete(_db.messages)
              ..where((t) =>
                  t.id.equals(mid) &
                  t.sessionId.equals(sid) &
                  t.storyLineId.equals(line)))
            .goAndReturn();
        if (storyLineId != null && deleted.isEmpty) {
          throw StateError('消息已变化，请刷新对话');
        }
        await cleanDeletedMessageReferences(_db, deleted);
        await finalizeEffectiveHistoryMutation(_db, sid, line, before);
      });

  /// 标记消息重新生成：不删除，旧版本设 is_selected=false。
  /// 返回 {id, group_id, version, character_id}，handleUser 据此生成新版本。
  Future<Map<String, dynamic>> regenerateMessage(String sid, String mid,
          {String storyLineId = defaultStoryLineId}) =>
      _db.transaction(() async {
        final row =
            await _selectLiveMessage(sid, mid, storyLineId: storyLineId);
        if (row == null) throw Exception('message not found');
        if (row.visibility != 'public') {
          throw StateError('消息不可重新生成');
        }
        await withEffectiveHistoryMutation(_db, sid, storyLineId, () async {
          await (_db.update(_db.messages)
                ..where((t) =>
                    t.id.equals(mid) &
                    t.sessionId.equals(sid) &
                    t.storyLineId.equals(storyLineId)))
              .write(const MessagesCompanion(isSelected: Value(false)));
        });
        return {
          'id': mid,
          'group_id': row.groupId,
          'version': row.version,
          'character_id': row.characterId,
        };
      });

  Future<List<Message>> _selectLiveMessageVersions(
          String sid, String line, List<String> groupIds) =>
      _db.transaction(() async {
        if (!await _isLiveMessageLine(sid, line)) {
          return <Message>[];
        }
        return (_db.select(_db.messages)
              ..where((t) =>
                  t.sessionId.equals(sid) &
                  t.storyLineId.equals(line) &
                  t.visibility.equals('public') &
                  t.groupId.isIn(groupIds))
              ..orderBy([(t) => OrderingTerm.asc(t.version)]))
            .get();
      });

  /// 获取某 group 的所有版本（按 version 升序），用于 <n/m> 切换。
  Future<List<ChatMessage>> getMessageVersions(String sid, String groupId,
      {String storyLineId = defaultStoryLineId}) async {
    final rows = await _selectLiveMessageVersions(sid, storyLineId, [groupId]);
    return rows
        .map((m) => ChatMessage(
              role: m.role,
              content: m.content,
              characterId: m.characterId,
              modelId: m.modelId,
              messageId: m.id,
              createdAt: m.createdAt,
            ))
        .toList();
  }

  /// 切换到某版本（选中它，取消同组其他）。
  Future<void> selectMessageVersion(
      String sid, String groupId, String messageId,
      {String storyLineId = defaultStoryLineId}) async {
    await _db.transaction(() async {
      if (!await _isLiveMessageLine(sid, storyLineId)) {
        throw Exception('message version not found');
      }
      final before = await captureEffectiveHistoryState(_db, sid, storyLineId);
      final rows = await (_db.select(_db.messages)
            ..where((t) =>
                t.sessionId.equals(sid) &
                t.storyLineId.equals(storyLineId) &
                t.visibility.equals('public') &
                t.groupId.equals(groupId)))
          .get();
      if (rows.isEmpty || rows.every((r) => r.id != messageId)) {
        throw Exception('message version not found');
      }
      for (final r in rows) {
        await (_db.update(_db.messages)
              ..where((t) =>
                  t.id.equals(r.id) &
                  t.sessionId.equals(sid) &
                  t.storyLineId.equals(storyLineId)))
            .write(MessagesCompanion(isSelected: Value(r.id == messageId)));
      }
      await finalizeEffectiveHistoryMutation(_db, sid, storyLineId, before);
    });
  }

  /// 某 group 的分支信息：版本数 + 当前选中索引。
  /// 返回 null 表示该消息无分支（独立消息）。
  Future<({int count, int index})?> getGroupInfo(String sid, String groupId,
      {String storyLineId = defaultStoryLineId}) async {
    final rows = await _selectLiveMessageVersions(sid, storyLineId, [groupId]);
    if (rows.length <= 1) return null; // 单版本不算分支
    final selectedIdx = rows.indexWhere((r) => r.isSelected);
    return (count: rows.length, index: selectedIdx < 0 ? 0 : selectedIdx);
  }

  /// 批量获取多个 group 的分支信息（C3：消除 _loadHistory 逐 group
  /// 串行 getGroupInfo 的 N+1 查询）。单次 isIn 查询后内存分组；
  /// 只返回版本数 ≥2 的分支，单版本/不存在的 group 不出现在结果中
  /// （与 getGroupInfo 返回 null 的语义一致）。
  Future<Map<String, ({int count, int index})>> getGroupInfos(
      String sid, List<String> groupIds,
      {String storyLineId = defaultStoryLineId}) async {
    if (groupIds.isEmpty) return {};
    final rows = await _selectLiveMessageVersions(sid, storyLineId, groupIds);
    // 全局按 version 升序 ⇒ 每个 group 内的相对顺序也是 version 升序
    final byGroup = <String, List<Message>>{};
    for (final r in rows) {
      final g = r.groupId;
      if (g == null) continue;
      (byGroup[g] ??= []).add(r);
    }
    final result = <String, ({int count, int index})>{};
    for (final entry in byGroup.entries) {
      final versions = entry.value;
      if (versions.length <= 1) continue; // 单版本不算分支
      final selectedIdx = versions.indexWhere((r) => r.isSelected);
      result[entry.key] = (
        count: versions.length,
        index: selectedIdx < 0 ? 0 : selectedIdx,
      );
    }
    return result;
  }
}
