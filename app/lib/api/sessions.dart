// ApiClient 会话领域：会话 CRUD + 会话级配置（世界书挂载/导演/模型覆盖/
// ChatParams/游戏引擎配置分层读写）。
part of '../api.dart';

extension ApiSessions on ApiClient {
  Future<Conversation> createSession({
    required String mode,
    required List<String> memberIds,
    String? novelId,
    String speakerStrategy = 'manual',
    bool autoContinue = false,
    String? modelOverride,
    List<Map<String, dynamic>>? worldbook,
    List<String>? worldbookIds,
    Map<String, String?>? managedBookSelections,
    String name = '',
  }) =>
      _createSession(
        mode: mode,
        memberIds: memberIds,
        novelId: novelId,
        speakerStrategy: speakerStrategy,
        autoContinue: autoContinue,
        modelOverride: modelOverride,
        worldbook: worldbook,
        worldbookIds: worldbookIds,
        managedBookSelections: managedBookSelections,
        name: name,
      );

  Future<Conversation> _createSession({
    required String mode,
    required List<String> memberIds,
    String? novelId,
    required String speakerStrategy,
    required bool autoContinue,
    String? modelOverride,
    List<Map<String, dynamic>>? worldbook,
    List<String>? worldbookIds,
    Map<String, String?>? managedBookSelections,
    required String name,
    Future<void> Function(String id)? finish,
  }) async {
    final id = newId();
    await _db.transaction(() async {
      final bindings = await currentBindings(_db, memberIds, novelId: novelId);
      final isolation = _newSessionIsolation(id);
      final mounts = [...?worldbookIds];
      final policy = await WorldbookSourcePolicy.forNewSession(_db,
          bindings: bindings,
          novelId: novelId,
          selections: managedBookSelections,
          mounts: mounts);
      await _db.into(_db.conversations).insert(ConversationsCompanion.insert(
            id: id,
            name: Value(name),
            memberRevisions: Value(jsonEncode(bindings)),
            memoryScope: const Value('independent'),
            isolationMode: isolation.isolationMode,
            isolationDecision: isolation.isolationDecision,
            novelId: novelId != null ? Value(novelId) : const Value.absent(),
            mode: Value(mode),
            memberIds: Value(jsonEncode(memberIds)),
            speakerStrategy: Value(speakerStrategy),
            autoContinue: Value(autoContinue),
            modelOverride: Value(modelOverride),
            worldbook: Value(jsonEncode(worldbook ?? [])),
            worldbookIds: Value(jsonEncode(mounts)),
            worldbookSourcePolicy: Value(jsonEncode(policy.toJson())),
          ));
      await finish?.call(id);
      await _initializeNewStrictLine(id, defaultStoryLineId);
    });
    return Conversation(
      id: id,
      mode: mode,
      memberIds: memberIds,
      speakerStrategy: speakerStrategy,
    );
  }

  Future<List<Map<String, dynamic>>> listSessions() async {
    final rows = await _db.select(_db.conversations).get();
    // 单次查询全部消息、Dart 侧取每会话最后一条（替代逐会话 N+1，C5）
    final lastBySession = <String, ({String content, DateTime at})>{};
    final allMsgs = await (_db.select(_db.messages)
          ..where((t) =>
              t.visibility.equals('public') &
              t.variant.isNull() &
              (t.groupId.isNull() |
                  t.groupId.equals('') |
                  t.isSelected.equals(true)))
          ..orderBy([
            (t) => OrderingTerm.desc(t.createdAt),
            (_) => OrderingTerm.desc(const CustomExpression<int>('rowid'))
          ]))
        .get();
    for (final m in allMsgs) {
      lastBySession.putIfAbsent(
          m.sessionId, () => (content: m.content, at: m.createdAt));
    }
    final result = <Map<String, dynamic>>[];
    for (final r in rows) {
      final last = lastBySession[r.id];
      result.add({
        'id': r.id,
        'name': r.name,
        'novel_id': r.novelId,
        'mode': r.mode,
        'member_ids': decodeStrList(r.memberIds),
        'speaker_strategy': r.speakerStrategy,
        'last_message': last?.content,
        'last_time': last?.at,
      });
    }
    // 有消息的排前面，按最后时间倒序
    result.sort((a, b) {
      final ta = a['last_time'] as DateTime?;
      final tb = b['last_time'] as DateTime?;
      if (ta == null && tb == null) return 0;
      if (ta == null) return 1;
      if (tb == null) return -1;
      return tb.compareTo(ta);
    });
    return result;
  }

  Future<void> deleteSession(String sid) async {
    enterSessionGeneration(_db, sid);
    try {
      await _db.transaction(() async {
        await (_db.delete(_db.messages)..where((t) => t.sessionId.equals(sid)))
            .go();
        await (_db.delete(_db.quarantineAudits)
              ..where((t) => t.sessionId.equals(sid)))
            .go();
        await (_db.delete(_db.memories)..where((t) => t.sessionId.equals(sid)))
            .go();
        await _deleteV26SnapshotsForSessions([sid]);
        await (_db.delete(_db.characterAgentStates)
              ..where((t) => t.sessionId.equals(sid)))
            .go();
        await (_db.delete(_db.characterPrivateSummaries)
              ..where((t) => t.sessionId.equals(sid)))
            .go();
        await (_db.delete(_db.characterAgentBindings)
              ..where((t) => t.sessionId.equals(sid)))
            .go();
        await (_db.delete(_db.conversationPublicSummaries)
              ..where((t) => t.sessionId.equals(sid)))
            .go();
        // W2-1b：世界书回合快照随会话删除（Q6），不随源世界书级联。
        await (_db.delete(_db.generationWorldbookSnapshots)
              ..where((t) => t.sessionId.equals(sid)))
            .go();
        await (_db.delete(_db.conversations)..where((t) => t.id.equals(sid)))
            .go();
      });
    } finally {
      leaveSessionGeneration(_db, sid);
    }
  }

  // ─── 会话世界书 / 导演 ─────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> getSessionWorldbook(String sid) async {
    final row = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
    if (row == null) return [];
    return decodeList(row.worldbook);
  }

  Future<void> updateSessionWorldbook(
      String sid, List<Map<String, dynamic>> entries) async {
    await (_db.update(_db.conversations)..where((t) => t.id.equals(sid)))
        .write(ConversationsCompanion(
      worldbook: Value(jsonEncode(entries)),
      worldbookState: const Value(null), // 整体替换后重置 sticky state
    ));
  }

  /// 获取会话挂载的独立世界书 ID 列表。
  Future<List<String>> getSessionWorldbookIds(String sid) async {
    final row = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
    if (row == null) return [];
    return decodeStrList(row.worldbookIds);
  }

  /// Legacy raw storage boundary retained for historical fixtures and recovery
  /// regression construction, including deliberately invalid references.
  /// Production configuration must use changeSessionWorldbookMounts instead.
  /// This method does not establish authorization for generation.
  Future<void> updateSessionWorldbookIds(String sid, List<String> ids) async {
    await _db.transaction(() async {
      final session = await (_db.select(_db.conversations)
            ..where((t) => t.id.equals(sid)))
          .getSingle();
      final policy = WorldbookSourcePolicy.parse(session.worldbookSourcePolicy);
      await policy.validateSession(_db, session);
      await policy.validate(_db,
          members: sessionMemberIds(session),
          bindings: activeBindings(session),
          novelId: session.novelId,
          mounts: ids);
      await (_db.update(_db.conversations)..where((t) => t.id.equals(sid)))
          .write(ConversationsCompanion(worldbookIds: Value(jsonEncode(ids))));
    });
  }

  Future<Map<String, dynamic>> getDirector(String sid) async {
    // v11：旧 director 列已删除（废弃导演配置）。保留方法签名兼容旧调用方，
    // 读改走 getGameEngineConfig 的 director 子键。
    final cfg = await getGameEngineConfig(sid);
    return (cfg['director'] as Map<String, dynamic>?) ?? {};
  }

  Future<void> updateDirector(String sid, Map<String, dynamic> config) async {
    // v11：重定向到配置覆盖写入（director 子键深合并）。
    await updateGameEngineConfig(sid, {'director': config});
  }

  /// 获取会话级模型覆盖（model_override，覆盖所有角色卡的 default_model_id）。
  Future<String> getModelOverride(String sid) async {
    final row = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
    return row?.modelOverride ?? '';
  }

  /// 设置会话级模型覆盖（空串清除）。
  Future<void> updateModelOverride(String sid, String model) async {
    await (_db.update(_db.conversations)..where((t) => t.id.equals(sid))).write(
        ConversationsCompanion(
            modelOverride: Value(model.isEmpty ? null : model)));
  }

  /// 获取会话级 LLM 参数覆盖（ChatParams JSON）。
  Future<ChatParams> getChatParams(String sid) async {
    final row = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
    return ChatParams.fromJson(row?.params);
  }

  /// 更新会话级 LLM 参数覆盖。
  Future<void> updateChatParams(String sid, ChatParams params) async {
    await (_db.update(_db.conversations)..where((t) => t.id.equals(sid)))
        .write(ConversationsCompanion(params: Value(params.toJson())));
  }

  /// 获取会话自定义名（无则空串）。
  Future<String> getSessionSpeakerStrategy(String sid) async =>
      (await (_db.select(_db.conversations)..where((t) => t.id.equals(sid)))
              .getSingle())
          .speakerStrategy;

  Future<void> saveGroupSpeakerStrategy(String sid,
      {required String expected, required String strategy}) async {
    if (!const {'manual', 'all', 'round_robin', 'natural', 'pooled'}
        .contains(strategy)) {
      throw ArgumentError.value(strategy, 'strategy');
    }
    final changed = await (_db.update(_db.conversations)
          ..where((t) =>
              t.id.equals(sid) &
              t.mode.equals('group') &
              t.speakerStrategy.equals(expected)))
        .write(ConversationsCompanion(speakerStrategy: Value(strategy)));
    if (changed != 1) throw StateError('群聊发言策略已变化');
  }

  Future<String> getSessionName(String sid) async {
    final row = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
    return row?.name ?? '';
  }

  /// 重命名会话。
  Future<void> renameSession(String sid, String name) async {
    await (_db.update(_db.conversations)..where((t) => t.id.equals(sid)))
        .write(ConversationsCompanion(name: Value(name)));
  }

  /// 获取会话成员（characterId 列表）。
  Future<List<String>> getSessionMembers(String sid) async {
    final row = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
    return row == null ? [] : decodeStrList(row.memberIds);
  }

  Future<void> updateSessionMembers(String sid, List<String> memberIds,
      {String? sourcePolicy, List<String>? finalWorldbookIds}) async {
    enterSessionGeneration(_db, sid);
    try {
      await _db.transaction(() async {
        final session = await (_db.select(_db.conversations)
              ..where((t) => t.id.equals(sid)))
            .getSingle();
        if (session.mode == 'single' && memberIds.length > 1) {
          throw StateError('单聊邀请角色需创建新的群聊，原单聊保持完整');
        }
        final old = decodeBindings(session.memberRevisions);
        final oldPolicy =
            WorldbookSourcePolicy.parse(session.worldbookSourcePolicy);
        await oldPolicy.validateSession(_db, session);
        if (sourcePolicy == null &&
            oldPolicy.replacements
                .any((item) => !memberIds.contains(item['cardId']))) {
          throw const WorldbookSourcePolicyException(
              'combined_update_required');
        }
        if (session.memberRevisions == null &&
            session.memoryScope == 'legacy') {
          for (final previous in sessionMemberIds(session)) {
            final card = await (_db.select(_db.characterCards)
                  ..where((t) => t.id.equals(previous)))
                .getSingleOrNull();
            if (card != null) {
              old.addAll(await currentBindings(_db, [previous],
                  novelId: session.novelId));
            }
          }
        }
        final additions =
            memberIds.where((id) => !old.containsKey(id)).toList();
        final fresh =
            await currentBindings(_db, additions, novelId: session.novelId);
        for (final id in memberIds.where(old.containsKey)) {
          await boundCard(_db, sid, id);
        }
        final bindings = {...old, ...fresh};
        if (sourcePolicy == null) {
          for (final id in additions) {
            final revision = await (_db.select(_db.cardRevisions)
                  ..where((t) => t.id.equals(bindings[id]!)))
                .getSingle();
            if (revision.characterBookWorldbookId != null) {
              throw const WorldbookSourcePolicyException('selection_required');
            }
          }
        }
        final policy = WorldbookSourcePolicy.parse(
            sourcePolicy ?? session.worldbookSourcePolicy);
        final mounts = finalWorldbookIds ??
            (jsonDecode(session.worldbookIds) as List).cast<String>();
        await policy.validate(_db,
            members: memberIds,
            bindings: bindings,
            novelId: session.novelId,
            mounts: mounts);
        await (_db.update(_db.conversations)..where((t) => t.id.equals(sid)))
            .write(ConversationsCompanion(
                memberIds: Value(jsonEncode(memberIds)),
                strictModelOverrides: removeMemberModelOverrides(
                    session,
                    sessionMemberIds(session)
                        .toSet()
                        .difference(memberIds.toSet())),
                worldbookSourcePolicy: sourcePolicy == null
                    ? const Value.absent()
                    : Value(sourcePolicy),
                worldbookIds: finalWorldbookIds == null
                    ? const Value.absent()
                    : Value(jsonEncode(mounts)),
                memberRevisions: Value(jsonEncode(bindings))));
        if (sourcePolicy != null || finalWorldbookIds != null) {
          await GenerationWorldbookScope.resolve(_db, sid);
        }
      });
    } finally {
      leaveSessionGeneration(_db, sid);
    }
  }

  // ─── 游戏引擎配置（v11 分层）──────────────────────────────────────────────

  /// 获取游戏引擎配置（v11：展开视图 = 小说级 config + 会话 overrides +
  /// runtime.director + actor_state 列，形状与旧 blob 一致，UI 无感）。
  Future<Map<String, dynamic>> getGameEngineConfig(String sid) async {
    final row = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
    if (row == null) {
      return {
        'actor_state_enabled': false,
        'choices_enabled': false,
        'dice_check_enabled': false,
        'director': <String, dynamic>{},
      };
    }
    return loadGameEngineView(_db, row);
  }

  /// 读取配置分层（UI-4「共享值 + 覆盖项」渲染用）：
  /// {novel: 小说级 config, overrides: 会话覆盖}。
  Future<Map<String, dynamic>> getGameEngineConfigLayers(String sid) async {
    final row = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
    if (row == null) return {'novel': {}, 'overrides': {}};
    return loadGameEngineConfigLayers(_db, row);
  }

  /// 更新会话级配置覆盖（v11：只写 config_overrides，runtime 原样保留——
  /// 运行时状态物理不可被 UI 抹掉，原深合并防御逻辑随之简化）。
  Future<void> updateGameEngineConfig(
      String sid, Map<String, dynamic> config) async {
    await writeConfigOverrides(_db, sid, config);
  }

  /// 清空会话级配置覆盖（「重置为小说配置」）。
  Future<void> resetGameEngineConfigOverride(String sid) async {
    await resetConfigOverrides(_db, sid);
  }

  /// 删除部分覆盖键（UI-4 行内「重置该段为小说配置」）。
  Future<void> removeGameEngineConfigOverrideKeys(
      String sid, List<String> keys) async {
    await removeConfigOverrideKeys(_db, sid, keys);
  }

  /// 读取会话级 reviewer 配置（存储于 actor_state_system.reviewer 子键）。
  Future<Map<String, dynamic>> getReviewerConfig(String sid) async {
    final gameConfig = await getGameEngineConfig(sid);
    return (gameConfig['reviewer'] as Map<String, dynamic>?) ?? {};
  }
}
