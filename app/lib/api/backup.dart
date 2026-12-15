// ApiClient 备份领域：全库导出/导入 JSON（含 v11 游戏引擎配置兼容迁移）。
// 字段完整性：逐列对照 tables.dart 补漏（2026-09-08：messages.story_line_id
// 与 character_cards.novel_id 此前一直未导出，导入后归属回退）——新加表列
// 时必须同步补这里 + backup_test 往返断言。
part of '../api.dart';

typedef _BackupHistory = ({
  List<Message> rows,
  int revision,
  String digest,
  int nonAppendRevision,
});

typedef _SummaryCoverage = ({
  String? cursor,
  int? cursorRowid,
  String? prefix,
  int? prefixRowid,
  String? prefixDigest,
  int revision,
  String digest,
});

Future<T> _withDatabaseRestore<T>(
    AppDatabase db, Future<T> Function() action) async {
  enterDatabaseRestore(db);
  try {
    return await action();
  } finally {
    leaveDatabaseRestore(db);
  }
}

extension ApiBackup on ApiClient {
  Future<void> _validateR1Sources() async {
    for (final revision in await _db.select(_db.cardRevisions).get()) {
      final id = revision.characterBookWorldbookId;
      if (id == null) continue;
      final book = await (_db.select(_db.worldbooks)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (book == null || book.novelId != null) {
        throw const FormatException(
            'card revision managed source missing or invalid');
      }
    }
    for (final session in await _db.select(_db.conversations).get()) {
      await WorldbookSourcePolicy.parse(session.worldbookSourcePolicy)
          .validateSession(_db, session);
    }
  }

  /// 导出整个库为 JSON 字符串（备份）。
  ///
  /// 格式 6 另含会话隔离决定；本机路由核验状态在恢复时重新建立。
  /// 导入时仍不会恢复 provider 执行中的 run（见 [_importTurnJournal]）。
  Future<String> exportAll() => _db.transaction(_exportSnapshot);

  /// Checks for rows without decoding or validating the current library.
  Future<bool> hasLocalLibraryData() async {
    final restoreJournal = _db.backupRestoreOperations.actualTableName;
    final tables = [
      for (final table in _db.allTables)
        if (table.actualTableName != restoreJournal) table.actualTableName,
      // These journal tables are created by SQL instead of Drift generation.
      'turn_session_revisions',
      'turn_story_revisions',
      'turn_runs',
      'turn_attempts',
      'turn_effects',
      'turn_events',
    ];
    for (final table in tables) {
      final row = await _db.customSelect('SELECT 1 FROM "$table" LIMIT 1')
          .getSingleOrNull();
      if (row != null) return true;
    }
    return false;
  }

  /// Business projections and the terminal journal must be read from the
  /// same SQLite snapshot; an export cannot straddle a turn commit.
  Future<String> _exportSnapshot() async {
    final cards = await _db.select(_db.characterCards).get();
    final convs = await _db.select(_db.conversations).get();
    await _validateR1Sources();
    // Export must not turn a damaged independent binding into a global upgrade.
    // The only projection allowed here is an explicitly unbound legacy row.
    await validateSessionBindings(_db, allowUnboundLegacy: true);
    await _validateSessionModelOverrides(convs);
    final exportBindings = <String, String>{};
    for (final session in convs) {
      if (session.memberRevisions != null) {
        exportBindings[session.id] = session.memberRevisions!;
        continue;
      }
      if (session.memoryScope != 'legacy') {
        throw const FormatException(
            'independent export is missing fixed card bindings');
      }
      final initial = <String, String>{};
      for (final id in sessionMemberIds(session)) {
        final card = cards.where((card) => card.id == id).firstOrNull;
        if (card == null) continue;
        if (card.novelId != null && card.novelId != session.novelId) {
          throw const FormatException(
              'legacy export member outside novel scope');
        }
        final revisionId = card.currentRevisionId;
        if (revisionId != null) {
          final revision = await (_db.select(_db.cardRevisions)
                ..where((t) => t.id.equals(revisionId) & t.cardId.equals(id)))
              .getSingleOrNull();
          if (revision == null) {
            throw const FormatException(
                'legacy export current revision missing or outside card scope');
          }
        }
        initial[id] = revisionId ?? 'legacy:$id';
      }
      exportBindings[session.id] = jsonEncode(initial);
    }
    final msgs = await (_db.select(_db.messages)
          ..orderBy(
              [(_) => OrderingTerm.asc(const CustomExpression<int>('rowid'))]))
        .get();
    final agentBindings = await _db.select(_db.characterAgentBindings).get();
    final histories = await _readBackupHistories(convs);
    final quarantineAudits = await (_db.select(_db.quarantineAudits)
          ..orderBy(
              [(_) => OrderingTerm.asc(const CustomExpression<int>('rowid'))]))
        .get();
    await _validateQuarantineScopes(convs, msgs, quarantineAudits, histories);
    final projections =
        await _backupProjections(convs, histories, exporting: true);
    final mems = await _backupMemories(convs, histories, exporting: true);
    final wbs = await _db.select(_db.worldbooks).get();
    final usage = await _db.select(_db.usageStats).get();
    final templates = await _db.select(_db.actorStateTemplates).get();
    final scenarios = await _db.select(_db.scenarios).get();
    final chapters = await _db.select(_db.manuscriptChapters).get();
    await _validateWritingState();
    await _validateWritingAgentState();
    await _validateWritingAgentExecution();
    final journal = await _exportTurnJournal();
    final historyScopes = [
      for (final entry in histories.entries)
        {
          'session_id': entry.key.$1,
          'story_line_id': entry.key.$2,
          'revision': entry.value.revision,
          'digest': entry.value.digest,
          'non_append_revision': entry.value.nonAppendRevision,
          'digest_version': effectiveHistoryDigestVersion,
        },
    ];
    return jsonEncode({
      'version': 1,
      'formatVersion': 7,
      'physicalSchemaVersion': 31,
      'v31PhysicalContract': 1,
      'effectiveHistoryDigestVersion': effectiveHistoryDigestVersion,
      'effective_history_scopes': historyScopes,
      'cardFoundationVersion': 2,
      'sessionContractVersion': 1,
      'writingContractVersion': 1,
      'writingAgentContractVersion': 1,
      'writingAgentExecutionVersion': 1,
      'deletedChapterSourcesVersion': 1,
      'deleted_chapter_sources':
          (await _db.select(_db.deletedChapterSources).get())
              .map((r) => r.toJson())
              .toList(),
      'writing_agent_requests':
          (await _db.select(_db.writingAgentRequests).get())
              .map((r) => r.toJson())
              .toList(),
      'writing_agent_proposals':
          (await _db.select(_db.writingAgentProposals).get())
              .map((r) => r.toJson())
              .toList(),
      // W2-1b：世界书回合快照随备份往返（内容、操作绑定、digest）。
      'generation_worldbook_snapshots':
          (await _db.select(_db.generationWorldbookSnapshots).get())
              .map((r) => r.toJson())
              .toList(),
      'writing_agent_sessions':
          (await _db.select(_db.writingAgentSessions).get())
              .map((r) => r.toJson())
              .toList(),
      'writing_agent_messages':
          (await _db.select(_db.writingAgentMessages).get())
              .map((r) => r.toJson())
              .toList(),
      'writing_drafts': (await _db.select(_db.writingDrafts).get())
          .map((r) => r.toJson())
          .toList(),
      'writing_workspaces': (await _db.select(_db.writingWorkspaces).get())
          .map((r) => r.toJson())
          .toList(),
      'writing_card_sources': (await _db.select(_db.writingCardSources).get())
          .map((r) => r.toJson())
          .toList(),
      'manifest': {
        'tables': [
          'character_cards',
          'card_archives',
          'card_revisions',
          'card_file_operations',
          'backup_restore_operations',
          'conversations',
          'messages',
          'quarantine_audits',
          'memories',
          'character_agent_bindings',
          'character_agent_states',
          'character_private_summaries',
          'conversation_public_summaries',
          'worldbooks',
          'usage_stats',
          'actor_state_templates',
          'scenarios',
          'manuscript_chapters',
          'deleted_chapter_sources',
          'writing_drafts',
          'writing_workspaces',
          'writing_card_sources',
          'writing_agent_sessions',
          'writing_agent_messages',
          'writing_agent_requests',
          'writing_agent_proposals',
          'generation_worldbook_snapshots',
          'turn_session_revisions',
          'turn_story_revisions',
          'turn_runs',
          'turn_attempts',
          'turn_effects',
          'turn_events',
        ],
        'journalPolicy': 'export_all; import_terminal_only; abandon_active',
        'cardResourcePolicy':
            'metadata_and_paths_only; portable_resources_require_package',
      },
      'card_archives': (await _db.select(_db.cardArchives).get())
          .map((r) => r.toJson())
          .toList(),
      'card_revisions': (await _db.select(_db.cardRevisions).get())
          .map((r) => r.toJson())
          .toList(),
      'card_file_operations': (await _db.select(_db.cardFileOperations).get())
          .map((r) => r.toJson())
          .toList(),
      'backup_restore_operations':
          (await _db.select(_db.backupRestoreOperations).get())
              .map((r) => r.toJson())
              .toList(),
      // novel_id：小说私有卡归属（缺失会导致导入后私有卡变全局共享）。
      'cards': cards
          .map((r) => {
                'id': r.id,
                'name': r.name,
                'data': r.data,
                'current_revision_id': r.currentRevisionId,
                if (r.novelId != null) 'novel_id': r.novelId,
                'created_at': r.createdAt.toIso8601String(),
              })
          .toList(),
      'conversations': convs
          .map((r) => {
                'id': r.id,
                'name': r.name,
                'mode': r.mode,
                'member_ids': r.memberIds,
                'speaker_strategy': r.speakerStrategy,
                'auto_continue': r.autoContinue,
                'rotation_index': r.rotationIndex,
                'model_override': r.modelOverride,
                strictModelOverridesField: r.strictModelOverrides,
                'params': r.params,
                'memory': r.memory,
                'worldbook': r.worldbook,
                'worldbook_state': r.worldbookState,
                'worldbook_ids': r.worldbookIds,
                'novel_id': r.novelId,
                // v11：game_engine_config（新结构）+ actor_state + story_lines。
                // 旧备份只导到 worldbook_ids 为止——游戏引擎配置/状态全丢，顺带补齐。
                'game_engine_config': r.gameEngineConfig,
                'actor_state': r.actorState,
                'story_lines': r.storyLines,
                // v17：单聊创建请求身份/指纹（批次2修复 F1），随备份保留。
                'creation_record': r.creationRecord,
                'member_revisions': exportBindings[r.id],
                'worldbook_source_policy': r.worldbookSourcePolicy,
                'memory_scope': r.memoryScope,
                'isolation_mode': r.isolationMode,
                'isolation_decision': r.isolationDecision,
                'isolation_revision': r.isolationRevision,
                'isolation_pending_lines': r.isolationPendingLines,
                'isolation_bootstrap_lines': r.isolationBootstrapLines,
                'archived_legacy_memory': r.archivedLegacyMemory,
                'isolation_recovery_bindings': r.isolationRecoveryBindings,
                'created_at': r.createdAt.toIso8601String(),
              })
          .toList(),
      'messages': msgs
          .map((r) => {
                'id': r.id,
                'session_id': r.sessionId,
                'role': r.role,
                'character_id': r.characterId,
                'content': r.content,
                'model_id': r.modelId,
                'provenance': r.provenance,
                'group_id': r.groupId,
                'version': r.version,
                'is_selected': r.isSelected,
                // B10（schema v12）：只渲染旁路行标记（null 缺省不落键）。
                if (r.variant != null) 'variant': r.variant,
                // 故事线归属（旧备份缺此键 → 导入后回退 main）。
                'story_line_id': r.storyLineId,
                'visibility': r.visibility,
                'quarantine_reason': r.quarantineReason,
                'created_at': r.createdAt.toIso8601String(),
              })
          .toList(),
      'quarantine_audits': [
        for (final audit in quarantineAudits)
          {
            'id': audit.id,
            'session_id': audit.sessionId,
            'story_line_id': audit.storyLineId,
            'message_id': audit.messageId,
            'character_id': audit.characterId,
            'action': audit.action,
            'reason_summary': audit.reasonSummary,
            'effective_history_revision_before':
                audit.effectiveHistoryRevisionBefore,
            'effective_history_revision_after':
                audit.effectiveHistoryRevisionAfter,
            'created_at': audit.createdAt.toIso8601String(),
          },
      ],
      'memories': mems
          .map((r) => {
                'id': r.id,
                'session_id': r.sessionId,
                'character_id': r.characterId,
                'content': r.content,
                'embedding': r.embedding,
                'importance': r.importance,
                'importance_dims': r.importanceDims,
                'prev_id': r.prevId,
                'is_superseded': r.isSuperseded,
                'story_line_id': r.storyLineId,
                'visibility': r.visibility,
                'source_message_id': r.sourceMessageId,
                'effective_history_revision': r.effectiveHistoryRevision,
                'effective_history_digest': r.effectiveHistoryDigest,
                'created_at': r.createdAt.toIso8601String(),
              })
          .toList(),
      'character_agent_bindings': agentBindings
          .map((r) => {
                'session_id': r.sessionId,
                'story_line_id': r.storyLineId,
                'character_id': r.characterId,
                'card_revision_id': r.cardRevisionId,
                'model_id': r.modelId,
                'preset_json': r.presetJson,
                'revision': r.revision,
                'created_at': r.createdAt.toIso8601String(),
                'updated_at': r.updatedAt.toIso8601String(),
              })
          .toList(),
      'character_agent_states': projections.states
          .map((r) => {
                'session_id': r.sessionId,
                'story_line_id': r.storyLineId,
                'character_id': r.characterId,
                'authorization_digest': r.authorizationDigest,
                'state_json': r.stateJson,
                'revision': r.revision,
                'effective_history_revision': r.effectiveHistoryRevision,
                'effective_history_digest': r.effectiveHistoryDigest,
                'created_at': r.createdAt.toIso8601String(),
                'updated_at': r.updatedAt.toIso8601String(),
              })
          .toList(),
      'character_private_summaries': projections.privateSummaries
          .map((r) => {
                'session_id': r.sessionId,
                'story_line_id': r.storyLineId,
                'character_id': r.characterId,
                'private_summary': r.privateSummary,
                'summary_cursor_message_id': r.summaryCursorMessageId,
                'summary_cursor_rowid': r.summaryCursorRowid,
                'summary_revision': r.summaryRevision,
                'authorization_digest': r.authorizationDigest,
                'non_append_revision': r.nonAppendRevision,
                'revision': r.revision,
                'effective_history_revision': r.effectiveHistoryRevision,
                'effective_history_digest': r.effectiveHistoryDigest,
                'summary_prefix_message_id': r.summaryPrefixMessageId,
                'summary_prefix_rowid': r.summaryPrefixRowid,
                'summary_prefix_digest': r.summaryPrefixDigest,
                'created_at': r.createdAt.toIso8601String(),
                'updated_at': r.updatedAt.toIso8601String(),
              })
          .toList(),
      'conversation_public_summaries': projections.publicSummaries
          .map((r) => {
                'session_id': r.sessionId,
                'story_line_id': r.storyLineId,
                'summary': r.summary,
                'summary_cursor_message_id': r.summaryCursorMessageId,
                'summary_cursor_rowid': r.summaryCursorRowid,
                'non_append_revision': r.nonAppendRevision,
                'summary_revision': r.summaryRevision,
                'effective_history_revision': r.effectiveHistoryRevision,
                'effective_history_digest': r.effectiveHistoryDigest,
                'summary_prefix_message_id': r.summaryPrefixMessageId,
                'summary_prefix_rowid': r.summaryPrefixRowid,
                'summary_prefix_digest': r.summaryPrefixDigest,
                'revision': r.revision,
                'created_at': r.createdAt.toIso8601String(),
                'updated_at': r.updatedAt.toIso8601String(),
              })
          .toList(),
      'worldbooks': wbs
          .map((r) => {
                'id': r.id,
                'name': r.name,
                'description': r.description,
                'entries': r.entries,
                'load_mode': r.loadMode,
                'recursive_scanning': r.recursiveScanning,
                'novel_id': r.novelId,
                'created_at': r.createdAt.toIso8601String(),
              })
          .toList(),
      'usage_stats': usage
          .map((r) => {
                'id': r.id,
                'model': r.model,
                'prompt_tokens': r.promptTokens,
                'cached_tokens': r.cachedTokens,
                'completion_tokens': r.completionTokens,
                'created_at': r.createdAt.toIso8601String(),
              })
          .toList(),
      'actor_state_templates': templates
          .map((r) => {
                'id': r.id,
                'name': r.name,
                'description': r.description,
                'system_json': r.systemJson,
                'created_at': r.createdAt.toIso8601String(),
              })
          .toList(),
      'scenarios': scenarios
          .map((r) => {
                'id': r.id,
                'name': r.name,
                'description': r.description,
                'cover': r.cover,
                'data': r.data,
                'created_at': r.createdAt.toIso8601String(),
                'kind': r.kind,
              })
          .toList(),
      'manuscript_chapters': chapters
          .map((r) => {
                'id': r.id,
                'novel_id': r.novelId,
                'volume': r.volume,
                'title': r.title,
                'content': r.content,
                'summary': r.summary,
                'confirmed': r.confirmed,
                'revision': r.revision,
                'sort': r.sort,
                'created_at': r.createdAt.toIso8601String(),
                'updated_at': r.updatedAt.toIso8601String(),
              })
          .toList(),
      ...journal,
    });
  }

  /// Validates restore data in an isolated in-memory database.
  static Future<void> validateBackupSnapshot(String jsonStr) async {
    final probe = AppDatabase.forValidation();
    try {
      await ApiClient.forDatabase(probe)._importAll(jsonStr);
    } finally {
      await probe.close();
    }
  }

  /// 从 JSON 字符串恢复整个库（覆盖现有数据）。
  Future<void> importAll(String jsonStr) => _withDatabaseRestore(
      _db, () => _withCardFileWrite(this, () => _importAll(jsonStr)));

  Future<void> _importAll(String jsonStr, {String? completingRestoreId}) async {
    final data = decodeBackupSnapshot(jsonStr);

    // Decode and validate journal rows before deleting application data. The
    // actual inserts still happen in the transaction below, so a malformed
    // row rolls back the complete restore instead of leaving a half-imported
    // database.
    final quarantineAudits = decodeQuarantineAudits(data);
    final journal = decodeTurnJournal(data);
    final (
      :deletedSources,
      :agentRequests,
      :agentProposals,
      :agentSessions,
      :agentMessages,
      :writingDrafts,
      :writingWorkspaces,
      :writingSources,
    ) = decodeBackupWritingData(data);
    if (data['cardFoundationVersion'] != null &&
        ![1, 2].contains(data['cardFoundationVersion'])) {
      throw const FormatException('unsupported card foundation version');
    }
    final archives = (data['card_archives'] as List? ?? const [])
        .map((r) => CardArchive.fromJson(Map<String, dynamic>.from(r as Map)))
        .toList();
    final revisions = (data['card_revisions'] as List? ?? const [])
        .map((r) => CardRevision.fromJson(Map<String, dynamic>.from(r as Map)))
        .toList();
    final operations = (data['card_file_operations'] as List? ?? const [])
        .map((r) =>
            CardFileOperation.fromJson(Map<String, dynamic>.from(r as Map)))
        .toList();
    for (final operation in operations) {
      _validateCardFileOperation(operation);
    }
    final restoreHistory =
        (data['backup_restore_operations'] as List? ?? const [])
            .map((r) => BackupRestoreOperation.fromJson(
                Map<String, dynamic>.from(r as Map)))
            .toList();
    for (final history in restoreHistory) {
      _validateBackupRestoreOperation(history);
    }
    final worldbookSnapshots = decodeBackupWorldbookSnapshots(data);

    await _db.transaction(() async {
      // Invalidate in-memory editor bases even when a restore reproduces the
      // same bytes. This is not a persistent version or a backup format change.
      _worldbookEntryEpoch[_db] = _entryEpoch(_db) + 1;
      // The journal has no Drift-generated table wrappers. Clearing it first
      // is deliberate: importing an old v1 backup (without journal fields)
      // must not retain a run/revision/event from the database being replaced.
      await _clearTurnJournal();
      await _db.delete(_db.writingAgentProposals).go();
      await _db.delete(_db.writingAgentRequests).go();
      await _db.delete(_db.writingAgentMessages).go();
      await _db.delete(_db.writingAgentSessions).go();
      await _db.delete(_db.writingDrafts).go();
      await _db.delete(_db.deletedChapterSources).go();
      await _db.delete(_db.generationWorldbookSnapshots).go();
      await _db.delete(_db.writingWorkspaces).go();
      await _db.delete(_db.writingCardSources).go();
      await _db.delete(_db.cardFileOperations).go();
      await _db.delete(_db.cardRevisions).go();
      await _db.delete(_db.cardArchives).go();
      await _db.delete(_db.characterAgentStates).go();
      await _db.delete(_db.characterPrivateSummaries).go();
      await _db.delete(_db.characterAgentBindings).go();
      await _db.delete(_db.conversationPublicSummaries).go();
      // 清空现有数据
      await _db.delete(_db.memories).go();
      await _db.delete(_db.messages).go();
      await _db.delete(_db.quarantineAudits).go();
      await _db.delete(_db.conversations).go();
      await _db.delete(_db.manuscriptChapters).go();
      await _db.delete(_db.characterCards).go();
      await _db.delete(_db.worldbooks).go();
      await _db.delete(_db.scenarios).go();
      await _db.delete(_db.actorStateTemplates).go();
      await _db.delete(_db.usageStats).go(); // B16：用量统计纳入备份

      for (final s in (data['scenarios'] as List? ?? const [])) {
        final m = s as Map<String, dynamic>;
        await _db.into(_db.scenarios).insert(ScenariosCompanion.insert(
            id: m['id'] as String,
            name: m['name'] as String? ?? '',
            description: Value(m['description'] as String? ?? ''),
            cover: Value(m['cover'] as String?),
            data: Value(m['data'] as String? ?? '{}'),
            createdAt: Value(parseBackupDate(m['created_at'])),
            // Validated by validatePhysicalBackupDeclaration; older backups
            // predate kinds and restore as books.
            kind: Value(m['kind'] as String? ?? 'book')));
      }
      for (final t in (data['actor_state_templates'] as List? ?? const [])) {
        final m = t as Map<String, dynamic>;
        await _db.into(_db.actorStateTemplates).insert(
            ActorStateTemplatesCompanion.insert(
                id: m['id'] as String,
                name: m['name'] as String? ?? '',
                description: Value(m['description'] as String? ?? ''),
                systemJson: Value(m['system_json'] as String? ?? '{}'),
                createdAt: Value(parseBackupDate(m['created_at']))));
      }
      for (final c in (data['cards'] as List? ?? const [])) {
        final m = c as Map<String, dynamic>;
        await _db
            .into(_db.characterCards)
            .insert(CharacterCardsCompanion.insert(
              id: m['id'] as String,
              name: (m['name'] ?? 'Unnamed') as String,
              data: Value(m['data'] as String? ?? '{}'),
              currentRevisionId: Value(m['current_revision_id'] as String?),
              novelId: Value(m['novel_id'] as String?), // 旧备份无此键 → 全局共享
              createdAt: Value(parseBackupDate(m['created_at'])),
            ));
      }
      for (final row in archives) {
        await _db.into(_db.cardArchives).insert(row);
      }
      for (final row in revisions) {
        await _db.into(_db.cardRevisions).insert(row);
      }
      for (final row in operations) {
        await _db.into(_db.cardFileOperations).insert(row.copyWith(
            state: ['committed', 'restored_committed'].contains(row.state)
                ? 'restored_committed'
                : 'restored_abandoned',
            originPaths: Value(row.originPaths ?? row.paths),
            paths: ['committed', 'restored_committed'].contains(row.state)
                ? row.paths
                : '[]'));
      }
      // Local restore ownership must survive replacement of business data.
      // Foreign history is never allowed to resurrect a pending cleanup job.
      for (final row in restoreHistory) {
        await _db.into(_db.backupRestoreOperations).insert(
            row.copyWith(state: 'restored_history'),
            mode: InsertMode.insertOrIgnore);
      }
      final restoredCards = await _db.select(_db.characterCards).get();
      for (final card in restoredCards) {
        if (card.currentRevisionId == null) {
          final revisionId = 'legacy:${card.id}';
          await _db.into(_db.cardRevisions).insert(
              CardRevisionsCompanion.insert(
                  id: revisionId,
                  cardId: card.id,
                  data: card.data,
                  sourceStatus: 'legacy_no_original',
                  createdAt: Value(card.createdAt)));
          await (_db.update(_db.characterCards)
                ..where((t) => t.id.equals(card.id)))
              .write(CharacterCardsCompanion(
                  currentRevisionId: Value(revisionId)));
        } else {
          final revision =
              revisions.where((r) => r.id == card.currentRevisionId).toList();
          if (revision.length != 1 ||
              revision.single.cardId != card.id ||
              revision.single.data != card.data) {
            throw const FormatException('card projection/revision mismatch');
          }
        }
      }
      for (final revision in revisions) {
        if (revision.archiveId != null &&
            !archives.any((a) => a.id == revision.archiveId)) {
          throw const FormatException('revision archive missing');
        }
      }
      final importedSessionIds = <String>{};
      for (final c in (data['conversations'] as List? ?? const [])) {
        final m = c as Map<String, dynamic>;
        if (data.containsKey('sessionContractVersion') &&
            (m['member_revisions'] is! String ||
                m['memory_scope'] is! String ||
                m['member_ids'] is! String)) {
          throw const FormatException(
              'current backup is missing required session contract fields');
        }
        final rawBindings = m['member_revisions'];
        if (rawBindings != null && rawBindings is! String) {
          throw const FormatException(
              'invalid fixed card binding storage type');
        }
        decodeBindings(rawBindings as String?);
        if (m['memory_scope'] != null && m['memory_scope'] is! String) {
          throw const FormatException('invalid session memory scope type');
        }
        if (m['memory_scope'] == 'independent' &&
            m['member_revisions'] == null) {
          throw const FormatException(
              'independent session is missing its fixed card bindings');
        }
        final v30 = const {30, 31}.contains(data['physicalSchemaVersion']);
        final strict = v30 && m['isolation_mode'] == 'strict';
        final storyState = decodeStoryLineState(m['story_lines'] as String?);
        final id = m['id'] as String;
        importedSessionIds.add(id);
        await _db.into(_db.conversations).insert(ConversationsCompanion.insert(
              id: id,
              name: Value(m['name'] as String? ?? ''),
              mode: Value(m['mode'] as String? ?? 'single'),
              memberIds: Value(m['member_ids'] as String? ?? '[]'),
              speakerStrategy:
                  Value(m['speaker_strategy'] as String? ?? 'manual'),
              autoContinue: Value(m['auto_continue'] as bool? ?? false),
              rotationIndex: Value(m['rotation_index'] as int? ?? 0),
              modelOverride: Value(m['model_override'] as String?),
              strictModelOverrides: Value(m[strictModelOverridesField] as String?),
              params: Value(m['params'] as String?),
              memory: Value(m['memory'] as String?),
              worldbook: Value(m['worldbook'] as String? ?? '[]'),
              worldbookState: Value(m['worldbook_state'] as String?),
              worldbookIds: Value(m['worldbook_ids'] as String? ?? '[]'),
              novelId: Value(m['novel_id'] as String?),
              // v11：兼容两种备份——新格式直接用 game_engine_config；
              // 旧格式（actor_state_system，如有）经 splitLegacyGameEngineBlob
              // 在线升级；旧 'director' 字段废弃丢弃。
              gameEngineConfig: Value(migrateBackupGameEngine(m)),
              actorState: Value(m['actor_state'] as String?),
              storyLines: Value(m['story_lines'] as String?),
              // v17：旧备份无该字段 → null（重放时按“记录缺失”拒绝）。
              creationRecord: Value(m['creation_record'] as String?),
              memberRevisions: Value(m['member_revisions'] as String?),
              worldbookSourcePolicy:
                  Value(m['worldbook_source_policy'] as String?),
              memoryScope: Value(m['memory_scope'] as String? ?? 'legacy'),
              isolationMode:
                  Value(v30 ? m['isolation_mode'] as String : 'legacy'),
              isolationDecision:
                  Value(v30 ? m['isolation_decision'] as String : 'pending'),
              isolationRevision:
                  Value(v30 ? m['isolation_revision'] as int : 0),
              isolationPendingLines:
                  Value(v30 ? m['isolation_pending_lines'] as String : '[]'),
              isolationBootstrapLines:
                  Value(v30 ? m['isolation_bootstrap_lines'] as String : '[]'),
              isolationRestorePendingLines: Value(strict
                  ? encodeIsolationLines({
                      storyState.current.id,
                      ...storyState.lines.map((line) => line.id),
                    })
                  : '[]'),
              archivedLegacyMemory:
                  Value(v30 ? m['archived_legacy_memory'] as String? : null),
              isolationRecoveryBindings: Value(
                  v30 ? m['isolation_recovery_bindings'] as String? : null),
              createdAt: Value(parseBackupDate(m['created_at'])),
            ));
      }
      await initializeLegacyBindings(_db);
      await validateSessionBindings(_db);
      // v25 packages intentionally omit these keys and therefore restore no
      // trusted Agent state.  A v27 package restores them only after cards,
      // conversations and revisions are present, so strict reads can validate
      // their ownership instead of treating empty defaults as initialized.
      for (final raw
          in (data['character_agent_bindings'] as List? ?? const [])) {
        final x = Map<String, dynamic>.from(raw as Map);
        final preset = x['preset_json'] as String? ?? '{}';
        final parsedPreset = jsonDecode(preset);
        if (parsedPreset is! Map) {
          throw const FormatException('invalid Agent binding preset');
        }
        await _db.into(_db.characterAgentBindings).insert(
              CharacterAgentBindingsCompanion.insert(
                sessionId: x['session_id'] as String,
                storyLineId: x['story_line_id'] as String,
                characterId: x['character_id'] as String,
                cardRevisionId: x['card_revision_id'] as String,
                modelId: x['model_id'] as String,
                presetJson: Value(preset),
                revision: Value(projectionRevision(x, 'revision')),
                createdAt: parseBackupDate(x['created_at']),
                updatedAt: parseBackupDate(x['updated_at']),
              ),
            );
      }
      for (final raw in (data['character_agent_states'] as List? ?? const [])) {
        final x = Map<String, dynamic>.from(raw as Map);
        final stateJson = x['state_json'] as String? ?? '{}';
        final parsedState = jsonDecode(stateJson);
        if (parsedState is! Map) {
          throw const FormatException('invalid Agent state JSON');
        }
        await _db.into(_db.characterAgentStates).insert(
              CharacterAgentStatesCompanion.insert(
                sessionId: x['session_id'] as String,
                storyLineId: x['story_line_id'] as String,
                characterId: x['character_id'] as String,
                authorizationDigest:
                    Value(x['authorization_digest'] as String?),
                stateJson: Value(stateJson),
                revision: Value(projectionRevision(x, 'revision')),
                effectiveHistoryRevision:
                    Value(projectionRevision(x, 'effective_history_revision')),
                effectiveHistoryDigest:
                    Value(x['effective_history_digest'] as String? ?? ''),
                createdAt: parseBackupDate(x['created_at']),
                updatedAt: parseBackupDate(x['updated_at']),
              ),
            );
      }
      for (final raw
          in (data['character_private_summaries'] as List? ?? const [])) {
        final x = Map<String, dynamic>.from(raw as Map);
        await _db.into(_db.characterPrivateSummaries).insert(
              CharacterPrivateSummariesCompanion.insert(
                sessionId: x['session_id'] as String,
                storyLineId: x['story_line_id'] as String,
                characterId: x['character_id'] as String,
                privateSummary: Value(x['private_summary'] as String? ?? ''),
                summaryCursorMessageId:
                    Value(x['summary_cursor_message_id'] as String?),
                summaryCursorRowid: Value(x['summary_cursor_rowid'] as int?),
                summaryRevision:
                    Value(projectionRevision(x, 'summary_revision')),
                authorizationDigest:
                    Value(x['authorization_digest'] as String?),
                nonAppendRevision: Value(x['non_append_revision'] as int?),
                revision: Value(projectionRevision(x, 'revision')),
                effectiveHistoryRevision:
                    Value(projectionRevision(x, 'effective_history_revision')),
                effectiveHistoryDigest:
                    Value(x['effective_history_digest'] as String? ?? ''),
                summaryPrefixMessageId:
                    Value(x['summary_prefix_message_id'] as String?),
                summaryPrefixRowid: Value(x['summary_prefix_rowid'] as int?),
                summaryPrefixDigest:
                    Value(x['summary_prefix_digest'] as String?),
                createdAt: parseBackupDate(x['created_at']),
                updatedAt: parseBackupDate(x['updated_at']),
              ),
            );
      }
      for (final raw
          in (data['conversation_public_summaries'] as List? ?? const [])) {
        final x = Map<String, dynamic>.from(raw as Map);
        await _db.into(_db.conversationPublicSummaries).insert(
              ConversationPublicSummariesCompanion.insert(
                sessionId: x['session_id'] as String,
                storyLineId: x['story_line_id'] as String,
                summary: Value(x['summary'] as String? ?? ''),
                summaryCursorMessageId:
                    Value(x['summary_cursor_message_id'] as String?),
                summaryCursorRowid: Value(x['summary_cursor_rowid'] as int?),
                nonAppendRevision: Value(x['non_append_revision'] as int?),
                summaryRevision:
                    Value(projectionRevision(x, 'summary_revision')),
                effectiveHistoryRevision:
                    Value(projectionRevision(x, 'effective_history_revision')),
                effectiveHistoryDigest:
                    Value(x['effective_history_digest'] as String? ?? ''),
                summaryPrefixMessageId:
                    Value(x['summary_prefix_message_id'] as String?),
                summaryPrefixRowid: Value(x['summary_prefix_rowid'] as int?),
                summaryPrefixDigest:
                    Value(x['summary_prefix_digest'] as String?),
                revision: Value(projectionRevision(x, 'revision')),
                createdAt: parseBackupDate(x['created_at']),
                updatedAt: parseBackupDate(x['updated_at']),
              ),
            );
      }
      final selectedGroups = <(String, String, String)>{};
      for (final m in (data['messages'] as List? ?? const [])) {
        final x = m as Map<String, dynamic>;
        final sessionId = x['session_id'] as String;
        if (!importedSessionIds.contains(sessionId)) {
          throw const FormatException('message references a missing conversation');
        }
        final lineId = x['story_line_id'] as String? ?? 'main';
        final groupId = x['group_id'] as String?;
        final selected = x['is_selected'] as bool? ?? true;
        final variant = x['variant'] as String?;
        final visibility = x['visibility'] as String? ?? 'public';
        if (groupId != null &&
            groupId.isNotEmpty &&
            selected &&
            variant == null &&
            visibility == 'public' &&
            !selectedGroups.add((sessionId, lineId, groupId))) {
          throw const FormatException('multiple selected public messages in one group');
        }
        await _db.into(_db.messages).insert(MessagesCompanion.insert(
              id: x['id'] as String,
              sessionId: sessionId,
              role: x['role'] as String,
              characterId: Value(x['character_id'] as String?),
              content: Value(x['content'] as String? ?? ''),
              modelId: Value(x['model_id'] as String?),
              provenance: Value(x['provenance'] as String?),
              groupId: Value(groupId),
              version: Value(x['version'] as int? ?? 0),
              isSelected: Value(selected),
              variant: Value(variant),
              visibility: Value(visibility),
              quarantineReason: Value(x['quarantine_reason'] as String?),
              storyLineId: Value(lineId),
              createdAt: Value(parseBackupDate(x['created_at'])),
            ));
      }
      for (final m in (data['memories'] as List? ?? const [])) {
        final x = m as Map<String, dynamic>;
        await _db.into(_db.memories).insert(MemoriesCompanion.insert(
              id: x['id'] as String,
              sessionId: x['session_id'] as String,
              characterId: Value(x['character_id'] as String?),
              content: Value(x['content'] as String? ?? ''),
              embedding: Value(x['embedding'] as String? ?? '[]'),
              importance: Value((x['importance'] as num?)?.toDouble() ?? 0.0),
              importanceDims: Value(x['importance_dims'] as String? ?? '{}'),
              prevId: Value(x['prev_id'] as String?),
              isSuperseded: Value(x['is_superseded'] as bool? ?? false),
              storyLineId: Value(x['story_line_id'] as String? ?? 'main'),
              visibility:
                  Value(x['visibility'] as String? ?? 'legacy_unclassified'),
              sourceMessageId: Value(x['source_message_id'] as String?),
              effectiveHistoryRevision:
                  Value(projectionRevision(x, 'effective_history_revision')),
              effectiveHistoryDigest:
                  Value(x['effective_history_digest'] as String? ?? ''),
              createdAt: Value(parseBackupDate(x['created_at'])),
            ));
      }
      for (final m in (data['worldbooks'] as List? ?? const [])) {
        final x = m as Map<String, dynamic>;
        await _db.into(_db.worldbooks).insert(WorldbooksCompanion.insert(
              id: x['id'] as String,
              name: x['name'] as String? ?? '',
              description: Value(x['description'] as String? ?? ''),
              entries: Value(x['entries'] as String? ?? '[]'),
              loadMode: Value(x['load_mode'] as String? ?? 'auto'),
              recursiveScanning:
                  Value((x['recursive_scanning'] as num?)?.toInt()),
              novelId: Value(x['novel_id'] as String?),
              createdAt: Value(parseBackupDate(x['created_at'])),
            ));
      }
      for (final m in (data['usage_stats'] as List? ?? const [])) {
        final x = m as Map<String, dynamic>;
        await _db.into(_db.usageStats).insert(UsageStatsCompanion.insert(
              id: x['id'] as String,
              model: x['model'] as String? ?? '',
              promptTokens: Value((x['prompt_tokens'] as num?)?.toInt() ?? 0),
              cachedTokens: Value((x['cached_tokens'] as num?)?.toInt() ?? 0),
              completionTokens:
                  Value((x['completion_tokens'] as num?)?.toInt() ?? 0),
              createdAt: Value(parseBackupDate(x['created_at'])),
            ));
      }
      for (final c in (data['manuscript_chapters'] as List? ?? const [])) {
        final m = c as Map<String, dynamic>;
        await _db.into(_db.manuscriptChapters).insert(
            ManuscriptChaptersCompanion.insert(
                id: m['id'] as String,
                novelId: m['novel_id'] as String,
                volume: Value(m['volume'] as String? ?? ''),
                title: m['title'] as String? ?? '',
                content: Value(m['content'] as String? ?? ''),
                summary: Value(m['summary'] as String? ?? ''),
                confirmed: Value(m['confirmed'] as bool? ?? false),
                revision: Value(m['revision'] as int? ?? 0),
                sort: Value(m['sort'] as int? ?? 0),
                createdAt: Value(parseBackupDate(m['created_at'])),
                updatedAt: Value(parseBackupDate(m['updated_at']))));
      }
      for (final r in writingDrafts) {
        await _db.into(_db.writingDrafts).insert(r);
      }
      for (final r in deletedSources) {
        await _db.into(_db.deletedChapterSources).insert(r);
      }
      // W2-1b：有效的导入快照被恢复；导入（替换语义）是最后一次写，
      // 之后不得再被清理；无快照的旧备份导入后不回填。
      for (final row in worldbookSnapshots) {
        await _db.into(_db.generationWorldbookSnapshots).insert(row);
      }
      for (final r in writingWorkspaces) {
        await _db.into(_db.writingWorkspaces).insert(r);
      }
      for (final r in writingSources) {
        await _db.into(_db.writingCardSources).insert(r);
      }
      await _validateWritingState();
      for (final r in agentSessions) {
        await _db.into(_db.writingAgentSessions).insert(r);
      }
      for (final r in agentMessages) {
        await _db.into(_db.writingAgentMessages).insert(r);
      }
      await _validateWritingAgentState();
      for (final r in agentRequests) {
        await _db.into(_db.writingAgentRequests).insert(r);
      }
      for (final r in agentProposals) {
        await _db.into(_db.writingAgentProposals).insert(r);
      }
      await _validateWritingAgentExecution();
      // Restore is historical data, never authority to replay an external call.
      await (_db.update(_db.writingAgentRequests)
            ..where((t) => t.status.isIn(['prepared', 'running'])))
          .write(const WritingAgentRequestsCompanion(
              status: Value('interrupted')));
      await _importTurnJournal(journal);
      await _sweepScopedImportedState();
      final sessions = await _db.select(_db.conversations).get();
      await _validateSessionModelOverrides(sessions);
      if (hasScopedBackupContract(data)) {
        final histories = await _readBackupHistories(sessions);
        await _backupProjections(sessions, histories, exporting: false);
        await _backupMemories(sessions, histories);
        _validateImportedHistoryScopes(
            data['effective_history_scopes'] as List, histories);
        if (const {29, 30, 31}.contains(data['physicalSchemaVersion'])) {
          await _validateQuarantineScopes(
              sessions,
              await _db.select(_db.messages).get(),
              quarantineAudits,
              histories);
          for (final audit in quarantineAudits) {
            await _db
                .into(_db.quarantineAudits)
                .insert(audit.toCompanion(false));
          }
        }
      } else {
        await _backupMemories(sessions, const {});
      }
      await _validateR1Sources();
      if (completingRestoreId != null) {
        final changed = await (_db.update(_db.backupRestoreOperations)
              ..where((t) => t.id.equals(completingRestoreId)))
            .write(const BackupRestoreOperationsCompanion(
                state: Value('committed')));
        if (changed != 1) {
          throw StateError('restore operation disappeared before commit');
        }
      }
    });
  }

  Future<void> _validateSessionModelOverrides(
      List<db_rows.Conversation> sessions) async {
    for (final session in sessions) {
      final lines = readSessionModelOverrideLines(session);
      final owners = lines.values.expand((line) => line.byCharacter.keys).toSet();
      for (final owner in owners) {
        if (await readFixedAgentCard(_db, session, owner) == null) {
          throw const FormatException('model override has an invalid fixed owner');
        }
      }
    }
  }

  Future<Map<(String, String), _BackupHistory>> _readBackupHistories(
      List<db_rows.Conversation> sessions) async {
    final histories = <(String, String), _BackupHistory>{};
    for (final session in sessions) {
      final story = decodeStoryLineState(session.storyLines);
      for (final line in {
        defaultStoryLineId,
        ...story.lines.map((l) => l.id)
      }) {
        final rows = await readEffectiveHistory(_db, session.id, line);
        final revisions = await readHistoryRevisions(_db, session.id, line);
        histories[(session.id, line)] = (
          rows: rows,
          revision: revisions.revision,
          nonAppendRevision: revisions.nonAppendRevision,
          digest: effectiveHistoryDigest(rows),
        );
      }
    }
    return histories;
  }

  void _validateImportedHistoryScopes(
      List<dynamic> raw, Map<(String, String), _BackupHistory> histories) {
    final declared = <(String, String)>{
      for (final row in raw)
        (row['session_id'] as String, row['story_line_id'] as String),
    };
    if (histories.keys.any((key) => !declared.contains(key))) {
      throw const FormatException('missing effective history scope');
    }
    if (declared.any((key) => !histories.containsKey(key))) {
      throw const FormatException('unexpected effective history scope');
    }
    for (final row in raw) {
      final history = histories[(row['session_id'], row['story_line_id'])]!;
      if (history.revision != row['revision'] ||
          history.digest != row['digest'] ||
          history.nonAppendRevision != row['non_append_revision']) {
        throw const FormatException('effective history identity mismatch');
      }
    }
  }

  /// An export may omit a stale live projection. Incoming live projections
  /// must prove their original source; departed projections remain historical.
  Future<
      ({
        List<CharacterAgentState> states,
        List<CharacterPrivateSummary> privateSummaries,
        List<ConversationPublicSummary> publicSummaries,
      })> _backupProjections(
    List<db_rows.Conversation> sessions,
    Map<(String, String), _BackupHistory> histories, {
    required bool exporting,
  }) async {
    final byId = {for (final session in sessions) session.id: session};
    final states = <CharacterAgentState>[];
    final privateSummaries = <CharacterPrivateSummary>[];
    final publicSummaries = <ConversationPublicSummary>[];

    Future<({bool departed, String digest})?> authorize(
        String sessionId, String line, String owner) async {
      final session = byId[sessionId];
      if (session == null || !histories.containsKey((sessionId, line))) {
        throw const FormatException(
            'v27 private projection has an invalid scope');
      }
      final departed = !sessionMemberIds(session).contains(owner);
      final authorization = await readFixedAgentAuthorization(
          _db, sessionId, line, owner,
          allowDeparted: departed);
      if (authorization == null) {
        if (exporting && !departed) return null;
        throw const FormatException(
            'v27 private projection has no fixed authorized binding');
      }
      return (
        departed: departed,
        digest: fixedAgentAuthorizationDigest(authorization)
      );
    }

    for (final row in await _db.select(_db.characterAgentStates).get()) {
      final authorization =
          await authorize(row.sessionId, row.storyLineId, row.characterId);
      if (authorization == null) continue;
      final history = histories[(row.sessionId, row.storyLineId)]!;
      if (row.effectiveHistoryRevision > history.revision) {
        throw const FormatException(
            'v27 Agent state history identity mismatch');
      }
      // A null grant preserves migrated opaque state as unknown provenance.
      // Only the independent, authorized form can be used by strict readiness.
      if (!authorization.departed &&
          row.authorizationDigest != null &&
          (row.authorizationDigest != authorization.digest ||
              !matchesEffectiveHistory(history.rows, history.revision,
                  row.effectiveHistoryRevision, row.effectiveHistoryDigest))) {
        if (exporting) continue;
        throw const FormatException(
            'v27 Agent state authorization or history identity mismatch');
      }
      states.add(row);
    }

    for (final row in await _db.select(_db.characterPrivateSummaries).get()) {
      final authorization =
          await authorize(row.sessionId, row.storyLineId, row.characterId);
      if (authorization == null) continue;
      if (!authorization.departed &&
          row.authorizationDigest != authorization.digest) {
        if (exporting) continue;
        throw const FormatException(
            'v27 private summary authorization mismatch');
      }
      final key = (row.sessionId, row.storyLineId);
      final history = histories[key]!;
      _validateSummaryMutationRevision(
          row.nonAppendRevision, row.effectiveHistoryRevision, history);
      final target = await _backupSummaryCursor(
          key,
          history,
          (
            cursor: row.summaryCursorMessageId,
            cursorRowid: row.summaryCursorRowid,
            prefix: row.summaryPrefixMessageId,
            prefixRowid: row.summaryPrefixRowid,
            prefixDigest: row.summaryPrefixDigest,
            revision: row.effectiveHistoryRevision,
            digest: row.effectiveHistoryDigest,
          ),
          emptySummary: row.privateSummary.trim().isEmpty,
          departed: authorization.departed,
          exporting: exporting);
      if (target == null) continue;
      privateSummaries.add(row);
      if (!exporting && target.rowid != null) {
        await (_db.update(_db.characterPrivateSummaries)
              ..where((t) =>
                  t.sessionId.equals(key.$1) &
                  t.storyLineId.equals(key.$2) &
                  t.characterId.equals(row.characterId)))
            .write(CharacterPrivateSummariesCompanion(
                summaryCursorRowid: Value(target.rowid),
                summaryPrefixRowid: Value(target.rowid)));
      }
    }

    for (final row in await _db.select(_db.conversationPublicSummaries).get()) {
      final key = (row.sessionId, row.storyLineId);
      final session = byId[key.$1];
      final history = histories[key];
      if (session == null ||
          history == null ||
          !memoryStoryLineExists(session, row.storyLineId)) {
        throw const FormatException(
            'v27 public summary has an invalid session/story scope');
      }
      _validateSummaryMutationRevision(
          row.nonAppendRevision, row.effectiveHistoryRevision, history);
      final target = await _backupSummaryCursor(
          key,
          history,
          (
            cursor: row.summaryCursorMessageId,
            cursorRowid: row.summaryCursorRowid,
            prefix: row.summaryPrefixMessageId,
            prefixRowid: row.summaryPrefixRowid,
            prefixDigest: row.summaryPrefixDigest,
            revision: row.effectiveHistoryRevision,
            digest: row.effectiveHistoryDigest,
          ),
          emptySummary: row.summary.trim().isEmpty,
          exporting: exporting);
      if (target == null) continue;
      publicSummaries.add(row);
      if (!exporting && target.rowid != null) {
        await (_db.update(_db.conversationPublicSummaries)
              ..where((t) =>
                  t.sessionId.equals(key.$1) & t.storyLineId.equals(key.$2)))
            .write(ConversationPublicSummariesCompanion(
                summaryCursorRowid: Value(target.rowid),
                summaryPrefixRowid: Value(target.rowid)));
      }
    }
    return (
      states: states,
      privateSummaries: privateSummaries,
      publicSummaries: publicSummaries
    );
  }

  void _validateSummaryMutationRevision(
      int? revision, int sourceRevision, _BackupHistory history) {
    if (revision != null &&
        (revision > history.nonAppendRevision ||
            history.nonAppendRevision - revision >
                history.revision - sourceRevision)) {
      throw const FormatException(
          'v27 summary mutation evidence conflicts with history');
    }
  }

  // A null result omits an expired export projection. A null rowid keeps an
  // empty or departed row with its stored evidence.
  Future<({int? rowid})?> _backupSummaryCursor(
    (String, String) key,
    _BackupHistory history,
    _SummaryCoverage coverage, {
    required bool emptySummary,
    required bool exporting,
    bool departed = false,
  }) async {
    final cursor = coverage.cursor;
    final exact = matchesEffectiveHistory(
        history.rows, history.revision, coverage.revision, coverage.digest);
    final older = coverage.revision < history.revision;
    if (coverage.revision > history.revision) {
      throw const FormatException(
          'v27 effective history revision or digest mismatch');
    }
    if (cursor == null) {
      if (!emptySummary || coverage.prefix != null) {
        throw const FormatException('v27 summary has incomplete coverage');
      }
      final emptyPlaceholder =
          coverage.revision == 0 && coverage.digest.isEmpty;
      if (exact || emptyPlaceholder || (departed && older)) {
        return (rowid: null);
      }
      if (exporting && older) return null;
      throw const FormatException(
          'v27 effective history revision or digest mismatch');
    }
    if (cursor.isEmpty ||
        coverage.cursorRowid == null ||
        cursor != coverage.prefix ||
        coverage.cursorRowid != coverage.prefixRowid ||
        coverage.digest != coverage.prefixDigest) {
      throw const FormatException(
          'v27 effective prefix digest mismatch or invalid coverage');
    }
    final physical = await _db.customSelect(
      'SELECT session_id, story_line_id, rowid FROM messages WHERE id = ?',
      variables: [Variable.withString(cursor)],
    ).getSingleOrNull();
    if (physical != null &&
        (
              physical.read<String>('session_id'),
              physical.read<String>('story_line_id')
            ) !=
            key) {
      throw const FormatException('v27 cursor is outside its history scope');
    }
    final proven = provesScopedSummaryHistory(history.rows, history.revision,
        history.digest, cursor, coverage.revision, coverage.digest);
    // Departure is recorded in the session's frozen bindings. Keep the
    // original row (including obsolete rowids) when its old source was removed.
    if (departed && (older || proven)) return (rowid: null);
    if (proven && physical != null) {
      final rowid = physical.read<int>('rowid');
      if (!exporting || coverage.cursorRowid == rowid) return (rowid: rowid);
    }
    if (exporting && older) return null;
    throw const FormatException('v27 effective prefix digest mismatch');
  }

  Future<List<Memory>> _backupMemories(
    List<db_rows.Conversation> sessions,
    Map<(String, String), _BackupHistory> histories, {
    bool exporting = false,
  }) async {
    final byId = {for (final session in sessions) session.id: session};
    final stories = {
      for (final session in sessions)
        session.id: decodeStoryLineState(session.storyLines),
    };
    final members = {
      for (final session in sessions)
        session.id: sessionMemberIds(session).toSet(),
    };
    final cards = {
      for (final row in await _db.select(_db.characterCards).get()) row.id: row,
    };
    final messages = {
      for (final row in await _db.select(_db.messages).get()) row.id: row,
    };
    final output = <Memory>[];
    final allMemories = {
      for (final row in await _db.select(_db.memories).get()) row.id: row
    };
    for (final row in allMemories.values) {
      final session = byId[row.sessionId];
      final story = stories[row.sessionId];
      final owner = row.characterId;
      final card = cards[owner];
      final global = row.visibility == 'global';
      final private = row.visibility == 'private';
      final requiresOwner = private || global;
      final prev = allMemories[row.prevId];
      if ((global && row.prevId != null && prev == null) ||
          (prev != null &&
              (global || prev.visibility == 'global') &&
              (row.visibility != prev.visibility ||
                  row.characterId != prev.characterId ||
                  row.sessionId != prev.sessionId ||
                  row.storyLineId != prev.storyLineId))) {
        throw const FormatException('v27 global memory version chain mismatch');
      }
      final legacy = row.visibility == 'legacy_unclassified';
      final hasProof = row.effectiveHistoryDigest.isNotEmpty;
      if (session == null ||
          story == null ||
          (!requiresOwner && !legacy && row.visibility != 'public') ||
          (requiresOwner &&
              (card == null ||
                  (card.novelId != null && card.novelId != session.novelId)))) {
        throw const FormatException(
            'v27 memory session/owner/visibility is invalid');
      }
      final sourceId = row.sourceMessageId;
      final source = messages[sourceId];
      if (global && (!hasProof || (sourceId == null && !row.isSuperseded))) {
        throw const FormatException('v27 global memory lacks source proof');
      }
      if (sourceId != null &&
          (sourceId.isEmpty ||
              source == null ||
              source.visibility == 'quarantined' ||
              source.sessionId != row.sessionId ||
              source.storyLineId != row.storyLineId)) {
        throw const FormatException('v27 memory source message is invalid');
      }
      final archivedPublic = row.visibility == 'public' &&
          story.retiredLineIds.contains(row.storyLineId);
      final liveLine = storyLineExists(story.lines, row.storyLineId);
      final frozenLegacy = legacy &&
          row.storyLineId == defaultStoryLineId &&
          row.effectiveHistoryRevision == 0 &&
          !hasProof &&
          source == null;
      if (!liveLine && !archivedPublic && !frozenLegacy) {
        throw const FormatException(
            'v27 memory has an invalid session/story scope');
      }
      if (legacy || !hasProof) {
        // Legacy and pre-proof classified rows have no live classified
        // identity. Keep their original classification and historical fields.
        if (hasProof || row.effectiveHistoryRevision != 0) {
          throw const FormatException(
              'v27 memory has an invalid unproven identity');
        }
        output.add(row);
        continue;
      }
      if (source != null &&
          (source.characterId != owner ||
              (source.role != 'user' && source.role != 'assistant'))) {
        throw const FormatException('v27 memory source role or owner mismatch');
      }
      if (archivedPublic) {
        output.add(row);
        continue;
      }
      final history = histories[(row.sessionId, row.storyLineId)]!;
      final currentMembers = members[row.sessionId]!;
      final ownerActive = owner == null || currentMembers.contains(owner);
      final ownerDeparted = !ownerActive &&
          decodeBindings(session.memberRevisions).containsKey(owner);
      final proofMatches = matchesClassifiedMemoryHistory(
          row, history.rows, history.revision, history.digest);
      final matchesSource = source == null ||
          matchesDerivedMemoryMessage(source,
              role: source.role,
              content: row.content,
              owner: owner,
              members: currentMembers,
              requiresOwner: requiresOwner);
      if (proofMatches && ownerActive && matchesSource) {
        output.add(row);
        continue;
      }
      final expired = (ownerActive || ownerDeparted) &&
          (row.effectiveHistoryRevision < history.revision && !proofMatches ||
              ownerDeparted &&
                  proofMatches &&
                  (source == null || row.content == source.content));
      if (expired && (exporting || row.isSuperseded)) {
        output.add(row.copyWith(isSuperseded: true));
        continue;
      }
      throw const FormatException(
          'v27 memory source or effective history identity mismatch');
    }
    return output;
  }

  Future<Map<String, dynamic>> _exportTurnJournal() async {
    Future<List<Map<String, dynamic>>> rows(String sql) async =>
        (await _db.customSelect(sql).get())
            .map((row) => Map<String, dynamic>.from(row.data))
            .toList(growable: false);

    final exportedEvents = await rows(
      'SELECT run_id, sequence, attempt_id, session_id, story_line_id, '
      'base_session_revision, base_story_revision, kind, semantics, '
      'payload_json, created_at FROM turn_events '
      'ORDER BY run_id, sequence',
    );
    final snapshotDigests = <String, String>{};
    for (final event in exportedEvents) {
      final kind = event['kind'] as String;
      if (!isTurnSnapshotKind(kind)) continue;
      final payload = event['payload_json'];
      if (payload is! String) {
        throw const FormatException('turn snapshot payload is missing');
      }
      final snapshot = decodeTurnSnapshotEvidence(kind, payload).snapshot;
      validateSnapshotEvent(snapshot, event);
      event['payload_digest'] = turnSnapshotDigest(snapshot);
      final identity = '${snapshot['run_id']}\u0000'
          '${snapshot['attempt_id']}\u0000${snapshot['snapshot_schema']}';
      final digest = turnSnapshotDigest(snapshot);
      final previous = snapshotDigests[identity];
      if (previous != null && previous != digest) {
        throw FormatException('conflicting turn snapshot $identity');
      }
      snapshotDigests[identity] = digest;
    }
    validateTurnModelJournal(exportedEvents, exporting: true);
    return {
      'turn_session_revisions': await rows(
        'SELECT session_id, revision FROM turn_session_revisions '
        'ORDER BY session_id',
      ),
      'turn_story_revisions': await rows(
        'SELECT session_id, story_line_id, revision, non_append_revision '
        'FROM turn_story_revisions ORDER BY session_id, story_line_id',
      ),
      'turn_runs': await rows(
        'SELECT run_id, session_id, story_line_id, owner_id, '
        'base_session_revision, base_story_revision, phase, '
        'active_attempt_id, lease_expires_at, committed_session_revision, '
        'committed_story_revision, error_code, created_at, updated_at '
        'FROM turn_runs ORDER BY created_at, run_id',
      ),
      'turn_attempts': await rows(
        'SELECT run_id, attempt_id, attempt_number, phase, error_code, '
        'created_at, updated_at FROM turn_attempts '
        'ORDER BY run_id, attempt_number, attempt_id',
      ),
      'turn_effects': await rows(
        'SELECT run_id, effect_id, attempt_id, story_line_id, kind, '
        'fingerprint, status, created_at FROM turn_effects '
        'ORDER BY run_id, rowid',
      ),
      'turn_events': exportedEvents,
    };
  }

  Future<void> _clearTurnJournal() async {
    // Delete children first for human-readable restore semantics, even though
    // the v14 journal currently has no foreign-key declarations.
    await _db.customStatement('DELETE FROM turn_events');
    await _db.customStatement('DELETE FROM turn_effects');
    await _db.customStatement('DELETE FROM turn_attempts');
    await _db.customStatement('DELETE FROM turn_runs');
    await _db.customStatement('DELETE FROM turn_story_revisions');
    await _db.customStatement('DELETE FROM turn_session_revisions');
  }

  Future<void> _importTurnJournal(DecodedTurnJournal journal) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final runs = <String, _ImportedRun>{};
    final modelRuns = {
      for (final event in journal.events)
        if (event['kind'] == turnModelSnapshotKind ||
            event['kind'] == turnModelSnapshotAttemptKind)
          event['run_id'],
    };

    final sessionIds = <String>{};
    for (final row in journal.sessionRevisions) {
      final sessionId = requiredJournalString(row, 'session_id');
      if (!sessionIds.add(sessionId)) {
        throw FormatException('duplicate turn session revision $sessionId');
      }
      final revision = requiredJournalInt(row, 'revision');
      if (revision < 0) {
        throw const FormatException('negative session revision');
      }
      await _db.customStatement(
        'INSERT INTO turn_session_revisions (session_id, revision) VALUES (?, ?)',
        [sessionId, revision],
      );
    }

    final storyKeys = <String>{};
    for (final row in journal.storyRevisions) {
      final sessionId = requiredJournalString(row, 'session_id');
      final storyLineId = requiredJournalString(row, 'story_line_id');
      final key = '$sessionId\u0000$storyLineId';
      if (!storyKeys.add(key)) {
        throw FormatException('duplicate turn story revision $key');
      }
      final revision = requiredJournalInt(row, 'revision');
      if (revision < 0) {
        throw const FormatException('negative story revision');
      }
      await _db.customStatement(
        'INSERT INTO turn_story_revisions '
        '(session_id, story_line_id, revision, non_append_revision) VALUES (?, ?, ?, ?)',
        [sessionId, storyLineId, revision, row['non_append_revision'] ?? 0],
      );
    }

    final runIds = <String>{};
    for (final row in journal.runs) {
      final runId = requiredJournalString(row, 'run_id');
      if (!runIds.add(runId)) {
        throw FormatException('duplicate turn run $runId');
      }
      final sessionId = requiredJournalString(row, 'session_id');
      final storyLineId = requiredJournalString(row, 'story_line_id');
      final ownerId = requiredJournalString(row, 'owner_id');
      final baseSession = requiredJournalInt(row, 'base_session_revision');
      final baseStory = requiredJournalInt(row, 'base_story_revision');
      if (baseSession < 0 || baseStory < 0) {
        throw FormatException('negative turn base revision for $runId');
      }
      final sourcePhase = requiredJournalString(row, 'phase');
      if (!_turnRunPhases.contains(sourcePhase)) {
        throw FormatException('unknown turn run phase $sourcePhase');
      }
      final sourceActiveAttempt =
          nullableJournalString(row, 'active_attempt_id');
      if (sourcePhase == 'created' && sourceActiveAttempt != null) {
        throw FormatException('created run $runId has an active attempt');
      }
      if (_turnActiveRunPhases.contains(sourcePhase) &&
          sourcePhase != 'created' &&
          sourceActiveAttempt == null) {
        throw FormatException('active run $runId has no active attempt');
      }
      if (!_turnActiveRunPhases.contains(sourcePhase) &&
          sourceActiveAttempt != null) {
        throw FormatException('terminal run $runId has an active attempt');
      }
      final leaseExpiresAt = requiredJournalInt(row, 'lease_expires_at');
      if (!sessionIds.contains(sessionId) ||
          !storyKeys.contains('$sessionId\u0000$storyLineId')) {
        throw FormatException('turn run $runId has no revision rows');
      }
      final sourceActive = _turnActiveRunPhases.contains(sourcePhase);
      final abandonedCode = leaseExpiresAt <= now
          ? 'backup_abandoned_stale_lease'
          : 'backup_abandoned_active';
      final phase = sourceActive ? 'failed' : sourcePhase;
      final errorCode = phase != 'committed' && modelRuns.contains(runId)
          ? 'backup_model_operation_historical'
          : sourceActive
              ? abandonedCode
              : nullableJournalString(row, 'error_code');
      final activeAttemptId = sourceActive ? null : sourceActiveAttempt;
      final committedSession =
          nullableJournalInt(row, 'committed_session_revision');
      final committedStory =
          nullableJournalInt(row, 'committed_story_revision');
      if (sourcePhase == 'committed' &&
          (committedSession == null || committedStory == null)) {
        throw FormatException('committed run $runId has no committed revision');
      }
      if (sourcePhase != 'committed' &&
          (committedSession != null || committedStory != null)) {
        throw FormatException(
            'non-committed run $runId has committed revision');
      }
      final imported = _ImportedRun(
        runId: runId,
        sessionId: sessionId,
        storyLineId: storyLineId,
        sourcePhase: sourcePhase,
        phase: phase,
        sourceWasActive: sourceActive,
        activeAttemptId: activeAttemptId,
        committedSessionRevision: committedSession,
        committedStoryRevision: committedStory,
        errorCode: errorCode,
      );
      runs[runId] = imported;
      await _db.customStatement(
        '''INSERT INTO turn_runs (
          run_id, session_id, story_line_id, owner_id,
          base_session_revision, base_story_revision, phase,
          active_attempt_id, lease_expires_at, committed_session_revision,
          committed_story_revision, error_code, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
        [
          runId,
          sessionId,
          storyLineId,
          ownerId,
          baseSession,
          baseStory,
          phase,
          activeAttemptId,
          sourceActive ? now : leaseExpiresAt,
          committedSession,
          committedStory,
          errorCode,
          requiredJournalInt(row, 'created_at'),
          requiredJournalInt(row, 'updated_at'),
        ],
      );
    }

    final attemptKeys = <String>{};
    for (final row in journal.attempts) {
      final runId = requiredJournalString(row, 'run_id');
      final run = runs[runId];
      if (run == null) throw FormatException('orphan turn attempt $runId');
      final attemptId = requiredJournalString(row, 'attempt_id');
      final key = '$runId\u0000$attemptId';
      if (!attemptKeys.add(key)) {
        throw FormatException('duplicate turn attempt $key');
      }
      final attemptNumber = requiredJournalInt(row, 'attempt_number');
      if (attemptNumber <= 0) {
        throw const FormatException('invalid turn attempt number');
      }
      final sourcePhase = requiredJournalString(row, 'phase');
      if (!_turnAttemptPhases.contains(sourcePhase)) {
        throw FormatException('unknown turn attempt phase $sourcePhase');
      }
      final sourceActive = _turnActiveAttemptPhases.contains(sourcePhase);
      final phase =
          sourceActive && run.sourceWasActive ? 'failed' : sourcePhase;
      final errorCode = sourceActive && run.sourceWasActive
          ? (run.errorCode ?? 'backup_abandoned_active')
          : nullableJournalString(row, 'error_code');
      await _db.customStatement(
        '''INSERT INTO turn_attempts
          (run_id, attempt_id, attempt_number, phase, error_code,
           created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)''',
        [
          runId,
          attemptId,
          attemptNumber,
          phase,
          errorCode,
          requiredJournalInt(row, 'created_at'),
          requiredJournalInt(row, 'updated_at'),
        ],
      );
    }

    final attemptsByRun = <String, Set<String>>{};
    for (final key in attemptKeys) {
      final split = key.indexOf('\u0000');
      final runId = key.substring(0, split);
      final attemptId = key.substring(split + 1);
      (attemptsByRun[runId] ??= <String>{}).add(attemptId);
    }

    final effectKeys = <String>{};
    for (final row in journal.effects) {
      final runId = requiredJournalString(row, 'run_id');
      final run = runs[runId];
      if (run == null) throw FormatException('orphan turn effect $runId');
      final effectId = requiredJournalString(row, 'effect_id');
      final key = '$runId\u0000$effectId';
      if (!effectKeys.add(key)) {
        throw FormatException('duplicate turn effect $key');
      }
      final attemptId = requiredJournalString(row, 'attempt_id');
      if (!(attemptsByRun[runId]?.contains(attemptId) ?? false)) {
        throw FormatException('orphan turn effect attempt $attemptId');
      }
      final storyLineId = requiredJournalString(row, 'story_line_id');
      if (storyLineId != run.storyLineId) {
        throw FormatException('turn effect scope mismatch for $effectId');
      }
      final status = requiredJournalString(row, 'status');
      if (!_turnEffectStatuses.contains(status)) {
        throw FormatException('unknown turn effect status $status');
      }
      if (status == 'committed' && run.phase != 'committed') {
        throw FormatException('uncommitted run $runId has committed effect');
      }
      if (run.phase == 'committed' && status != 'committed') {
        throw FormatException('committed run $runId has non-committed effect');
      }
      final importedStatus = run.phase == 'committed'
          ? status
          : (status == 'staged' ? 'abandoned' : status);
      await _db.customStatement(
        '''INSERT INTO turn_effects
          (run_id, effect_id, attempt_id, story_line_id, kind, fingerprint,
           status, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)''',
        [
          runId,
          effectId,
          attemptId,
          storyLineId,
          requiredJournalString(row, 'kind'),
          requiredJournalString(row, 'fingerprint'),
          importedStatus,
          requiredJournalInt(row, 'created_at'),
        ],
      );
    }

    final eventKeys = <String>{};
    final lastSequence = <String, int>{};
    final snapshotDigests = <String, String>{};
    for (final row in journal.events) {
      final runId = requiredJournalString(row, 'run_id');
      final run = runs[runId];
      if (run == null) throw FormatException('orphan turn event $runId');
      final sequence = requiredJournalInt(row, 'sequence');
      if (sequence < 0) {
        throw const FormatException('negative turn event sequence');
      }
      final key = '$runId\u0000$sequence';
      if (!eventKeys.add(key)) {
        throw FormatException('duplicate turn event $key');
      }
      final previous = lastSequence[runId];
      if (previous == null && sequence != 0) {
        throw FormatException(
            'turn event sequence must start at zero for $runId');
      }
      if (previous != null && sequence != previous + 1) {
        throw FormatException('turn event sequence gap for $runId');
      }
      lastSequence[runId] = sequence;
      final sessionId = requiredJournalString(row, 'session_id');
      final storyLineId = requiredJournalString(row, 'story_line_id');
      final attemptId = requiredJournalString(row, 'attempt_id');
      if (!(attemptsByRun[runId]?.contains(attemptId) ?? false)) {
        throw FormatException('orphan turn event attempt $attemptId');
      }
      if (sessionId != run.sessionId || storyLineId != run.storyLineId) {
        throw FormatException('turn event scope mismatch for $runId');
      }
      final baseSession = requiredJournalInt(row, 'base_session_revision');
      final baseStory = requiredJournalInt(row, 'base_story_revision');
      if (baseSession !=
              requiredJournalIntFromRun(
                  journal.runs, runId, 'base_session_revision') ||
          baseStory !=
              requiredJournalIntFromRun(
                  journal.runs, runId, 'base_story_revision')) {
        throw FormatException('turn event base revision mismatch for $runId');
      }
      final kind = requiredJournalString(row, 'kind');
      final semantics = requiredJournalString(row, 'semantics');
      if (!_turnEventKinds.contains(kind) ||
          !_turnEventSemantics.contains(semantics)) {
        throw const FormatException('unknown turn event kind or semantics');
      }
      if (_turnCommittedEventKinds.contains(kind) && semantics != 'committed') {
        throw FormatException(
            'committed event $kind has provisional semantics');
      }
      if (run.phase != 'committed' &&
          semantics == 'committed' &&
          (isTurnSnapshotKind(kind) ||
              _turnDurableEffectEventKinds.contains(kind))) {
        throw FormatException(
            'abandoned run $runId has committed effect event');
      }
      final payload = nullableJournalString(row, 'payload_json');
      if (kind == 'turnSnapshotRetired' && payload != null) {
        throw const FormatException('retired turn snapshot has a payload');
      }
      if (isTurnSnapshotKind(kind)) {
        if (payload == null) {
          throw const FormatException('turn snapshot payload is missing');
        }
        final snapshot = decodeTurnSnapshotEvidence(kind, payload).snapshot;
        final identity = '${snapshot['run_id']}\u0000'
            '${snapshot['attempt_id']}\u0000${snapshot['snapshot_schema']}';
        final digest = turnSnapshotDigest(snapshot);
        final previousDigest = snapshotDigests[identity];
        if (previousDigest != null && previousDigest != digest) {
          throw FormatException('conflicting turn snapshot $identity');
        }
        snapshotDigests[identity] = digest;
        validateSnapshotEvent(snapshot, row);
        if ((kind == archivedTurnSnapshotKind ||
                row.containsKey('payload_digest')) &&
            row['payload_digest'] != digest) {
          throw const FormatException('turn snapshot payload digest mismatch');
        }
      }
      await _db.customStatement(
        '''INSERT INTO turn_events (
          run_id, sequence, attempt_id, session_id, story_line_id,
          base_session_revision, base_story_revision, kind, semantics,
          payload_json, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
        [
          runId,
          sequence,
          attemptId,
          sessionId,
          storyLineId,
          baseSession,
          baseStory,
          kind,
          semantics,
          payload,
          requiredJournalInt(row, 'created_at'),
        ],
      );
    }
  }

  /// Check bindings and historical snapshot references against the imported
  /// rows. Archived payloads keep their original physical references.
  Future<void> _sweepScopedImportedState() async {
    final sessions = {
      for (final row in await _db.select(_db.conversations).get()) row.id: row,
    };
    final stories = {
      for (final row in sessions.values)
        row.id: decodeStoryLineState(row.storyLines),
    };
    final cardIds = {
      for (final row in await _db.select(_db.characterCards).get()) row.id,
    };
    final revisionKeys = {
      for (final row in await _db.select(_db.cardRevisions).get())
        (row.cardId, row.id),
    };
    final messageScopes = {
      for (final row in await _db.select(_db.messages).get())
        row.id: (row.sessionId, row.storyLineId),
    };

    void requireScope(String sessionId, String storyLineId, String owner) {
      final story = stories[sessionId];
      if (story == null || !storyLineExists(story.lines, storyLineId)) {
        throw FormatException('v27 $owner has an invalid session/story scope');
      }
    }

    final bindingKeys = <(String, String, String)>{};
    for (final row in await _db.select(_db.characterAgentBindings).get()) {
      requireScope(row.sessionId, row.storyLineId, 'binding');
      if (!cardIds.contains(row.characterId) ||
          !isQualifiedAgentModelId(row.modelId) ||
          !revisionKeys.contains((row.characterId, row.cardRevisionId))) {
        throw const FormatException(
            'v27 binding references an invalid owner, model or card revision');
      }
      bindingKeys.add((row.sessionId, row.storyLineId, row.characterId));
    }
    for (final row in await _db.select(_db.characterAgentStates).get()) {
      requireScope(row.sessionId, row.storyLineId, 'state');
      if (!bindingKeys
          .contains((row.sessionId, row.storyLineId, row.characterId))) {
        throw const FormatException('v27 state has no matching binding');
      }
    }
    for (final row in await _db.select(_db.characterPrivateSummaries).get()) {
      requireScope(row.sessionId, row.storyLineId, 'private summary');
      if (!bindingKeys
          .contains((row.sessionId, row.storyLineId, row.characterId))) {
        throw const FormatException(
            'v27 private summary has no matching binding');
      }
    }
    for (final row in await _db.select(_db.conversationPublicSummaries).get()) {
      requireScope(row.sessionId, row.storyLineId, 'public summary');
    }
    final events = await _db.customSelect(
      'SELECT session_id, story_line_id, kind, payload_json FROM turn_events '
      'WHERE kind IN (?, ?, ?)',
      variables: [
        Variable.withString(turnSnapshotKind),
        Variable.withString(archivedTurnSnapshotKind),
        Variable.withString(turnModelSnapshotKind),
      ],
    ).get();
    for (final event in events) {
      final sessionId = event.read<String>('session_id');
      final storyLineId = event.read<String>('story_line_id');
      requireScope(sessionId, storyLineId, 'turn snapshot');
      final kind = event.read<String>('kind');
      if (kind == turnModelSnapshotKind) {
        final snapshot =
            decodeTurnModelSnapshot(event.read<String>('payload_json'));
        final anchorScope = messageScopes[snapshot['anchor_message_id']];
        if (anchorScope != null && anchorScope != (sessionId, storyLineId)) {
          throw const FormatException('model snapshot anchor crosses scope');
        }
        for (final row in (snapshot['agents'] as List).cast<Map>()) {
          final owner = row['character_id'] as String;
          if (!bindingKeys.contains((sessionId, storyLineId, owner)) ||
              !revisionKeys.contains((owner, row['card_revision_id']))) {
            throw const FormatException(
                'model snapshot has an invalid owner or card revision');
          }
        }
        continue;
      }
      final evidence =
          decodeTurnSnapshotEvidence(kind, event.read<String>('payload_json'));
      final snapshot = evidence.snapshot;
      for (final id in turnSnapshotMessageIds(snapshot)) {
        final valid = evidence.deletedMessageIds.contains(id)
            ? !messageScopes.containsKey(id)
            : messageScopes[id] == (sessionId, storyLineId);
        if (!valid) {
          throw const FormatException(
              'turn snapshot message is outside its history scope');
        }
      }

      for (final row
          in (snapshot['agents'] as List).cast<Map<String, dynamic>>()) {
        final owner = row['character_id'] as String;
        if (!bindingKeys.contains((sessionId, storyLineId, owner)) ||
            !revisionKeys.contains((owner, row['card_revision_id'])) ||
            !isQualifiedAgentModelId(row['model_id'] as String)) {
          throw const FormatException(
              'turn snapshot agent binding or card revision is invalid');
        }
      }
    }
  }

  Future<void> _validateQuarantineScopes(
      List<db_rows.Conversation> sessions,
      List<Message> messages,
      List<QuarantineAudit> audits,
      Map<(String, String), _BackupHistory> histories) async {
    final candidates =
        messages.where((message) => message.visibility == 'quarantined');
    if (audits.isEmpty && candidates.isEmpty) return;
    final stories = {
      for (final session in sessions)
        session.id: decodeStoryLineState(session.storyLines),
    };
    final owners = {
      for (final session in sessions)
        session.id: {
          ...sessionMemberIds(session),
          ...decodeBindings(session.memberRevisions).keys,
        },
    };
    bool validScope(String sessionId, String line) =>
        histories.containsKey((sessionId, line)) ||
        (stories[sessionId]?.retiredLineIds.contains(line) ?? false);
    for (final message in candidates) {
      if (!validScope(message.sessionId, message.storyLineId) ||
          !(owners[message.sessionId]?.contains(message.characterId) ??
              false)) {
        throw const FormatException('invalid v29 quarantine message scope');
      }
    }
    final messageIds = {for (final message in messages) message.id: message};
    final revisions = <(String, String), int>{};
    for (final audit in audits) {
      final key = (audit.sessionId, audit.storyLineId);
      if (!validScope(audit.sessionId, audit.storyLineId) ||
          (audit.reasonSummary != null &&
              !isQuarantineHitSummary(audit.reasonSummary))) {
        throw const FormatException('invalid v29 quarantine audit scope');
      }
      final historyRevision = histories[key]?.revision ??
          revisions[key] ??
          await readHistoryRevision(_db, key.$1, key.$2);
      revisions[key] = historyRevision;
      final message = messageIds[audit.messageId];
      final validOwner = message != null
          ? message.sessionId == audit.sessionId &&
              message.storyLineId == audit.storyLineId &&
              message.characterId == audit.characterId &&
              message.role == 'assistant' &&
              message.variant == null
          : true; // The candidate may have been discarded or truncated.
      if (!validOwner ||
          !owners[audit.sessionId]!.contains(audit.characterId) ||
          audit.effectiveHistoryRevisionAfter > historyRevision ||
          (message != null &&
              audit.action == QuarantineAction.discarded.code)) {
        throw const FormatException(
            'invalid v29 quarantine audit owner or revision');
      }
    }
  }

  // Erase the snapshot payload while preserving journal sequence identities.
  Future<void> _deleteV26SnapshotsForSessions(List<String> ids,
      {String? storyLineId}) {
    return _db.customStatement(
        "UPDATE turn_events SET kind = 'turnSnapshotRetired', payload_json = NULL "
        "WHERE kind IN (?, ?, ?, ?, ?) "
        "AND session_id IN (SELECT value FROM json_each(?)) "
        "AND (? IS NULL OR story_line_id = ?)",
        [
          turnSnapshotKind,
          archivedTurnSnapshotKind,
          turnModelSnapshotKind,
          turnModelSnapshotAttemptKind,
          turnModelSnapshotCommittedKind,
          jsonEncode(ids),
          storyLineId,
          storyLineId
        ]);
  }

  Future<void> _deleteV26SnapshotsForCards(List<String> ids) async {
    final owners = jsonEncode(ids);
    await _db.customStatement(
        "UPDATE turn_events SET kind = 'turnSnapshotRetired', payload_json = NULL "
        "WHERE kind IN (?, ?) AND EXISTS ("
        "SELECT 1 FROM json_each(CASE WHEN json_valid(payload_json) THEN "
        "CASE WHEN kind = ? THEN json_extract(payload_json, '\$.snapshot_payload') "
        "ELSE payload_json END END, '\$.agents') AS agent "
        "WHERE json_extract(CASE WHEN agent.type = 'object' THEN agent.value END, "
        "'\$.character_id') IN (SELECT value FROM json_each(?)))",
        [
          turnSnapshotKind,
          archivedTurnSnapshotKind,
          archivedTurnSnapshotKind,
          owners
        ]);
    // Collect the origins before clearing their references in other runs.
    final affected = await _db.customSelect(
      "SELECT session_id, story_line_id, "
      "json_extract(payload_json, '\$.operation_id') AS operation_id "
      "FROM turn_events WHERE kind = ? AND EXISTS ("
      "SELECT 1 FROM json_each(CASE WHEN json_valid(payload_json) "
      "THEN payload_json END, '\$.agents') AS agent "
      "WHERE json_extract(CASE WHEN agent.type = 'object' THEN agent.value END, "
      "'\$.character_id') IN (SELECT value FROM json_each(?)))",
      variables: [
        Variable.withString(turnModelSnapshotKind),
        Variable.withString(owners),
      ],
    ).get();
    if (affected.isEmpty) return;
    await _db.customStatement(
      "UPDATE turn_events SET kind = 'turnSnapshotRetired', payload_json = NULL "
      "WHERE kind IN (?, ?, ?) AND EXISTS ("
      "SELECT 1 FROM json_each(?) AS operation "
      "WHERE json_extract(operation.value, '\$.session_id') = turn_events.session_id "
      "AND json_extract(operation.value, '\$.story_line_id') = turn_events.story_line_id "
      "AND json_extract(operation.value, '\$.operation_id') = "
      "json_extract(turn_events.payload_json, '\$.operation_id'))",
      [
        turnModelSnapshotKind,
        turnModelSnapshotAttemptKind,
        turnModelSnapshotCommittedKind,
        jsonEncode(affected.map((row) => row.data).toList()),
      ],
    );
  }
}

class _ImportedRun {
  final String runId;
  final String sessionId;
  final String storyLineId;
  final String sourcePhase;
  final String phase;
  final bool sourceWasActive;
  final String? activeAttemptId;
  final int? committedSessionRevision;
  final int? committedStoryRevision;
  final String? errorCode;

  const _ImportedRun({
    required this.runId,
    required this.sessionId,
    required this.storyLineId,
    required this.sourcePhase,
    required this.phase,
    required this.sourceWasActive,
    required this.activeAttemptId,
    required this.committedSessionRevision,
    required this.committedStoryRevision,
    required this.errorCode,
  });
}

const _turnRunPhases = <String>{
  'created',
  'running',
  'cancelling',
  'committing',
  'committed',
  'failed',
  'cancelled',
  'conflicted',
};

const _turnActiveRunPhases = <String>{
  'created',
  'running',
  'cancelling',
  'committing',
};

const _turnAttemptPhases = <String>{
  'running',
  'cancelling',
  'committing',
  'committed',
  'failed',
  'cancelled',
  'conflicted',
};

const _turnActiveAttemptPhases = <String>{
  'running',
  'cancelling',
  'committing',
};

const _turnEffectStatuses = <String>{'staged', 'committed', 'abandoned'};

const _turnEventKinds = <String>{
  turnSnapshotKind,
  archivedTurnSnapshotKind,
  'turnSnapshotRetired',
  'attemptStarted',
  'provisionalToken',
  'effectStaged',
  'cancelRequested',
  'commitStarted',
  'attemptFailed',
  'effectCommitted',
  'speakerCommitted',
  'turnCompleted',
  'turnCancelled',
  'turnFailed',
  'turnConflicted',
  ...turnModelEventKinds,
};

const _turnEventSemantics = <String>{'provisional', 'committed'};

const _turnCommittedEventKinds = <String>{
  turnModelSnapshotCommittedKind,
  archivedTurnSnapshotKind,
  'effectCommitted',
  'speakerCommitted',
  'turnCompleted',
  'turnCancelled',
  'turnFailed',
  'turnConflicted',
};

const _turnDurableEffectEventKinds = <String>{
  turnModelSnapshotCommittedKind,
  'effectCommitted',
  'speakerCommitted',
  'turnCompleted',
};
