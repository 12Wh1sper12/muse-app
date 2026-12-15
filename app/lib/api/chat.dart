part of '../api.dart';

typedef _StrictModelReceipt = ({
  String operationId,
  String sessionId,
  String storyLineId,
  ChatTurnOutcome outcome,
  String? preparedDigest,
  String? preparedRunId,
});

/// The only chat UI adapter that knows about Engine, journal and providers.
class ApiChatGateway extends ChatGateway {
  final ApiClient api;
  ({
    ChatTurnRequest request,
    Set<String> before,
    _ChatApiEvents events,
    String? thrown,
    bool cancelled,
    String id
  })? _legacyReceipt;
  final _strictRunReceipts = <String, _StrictModelReceipt>{};
  ApiChatGateway(this.api);

  void _rememberStrictReceipt(String runId, _StrictModelReceipt receipt) {
    _strictRunReceipts.removeWhere((id, existing) =>
        id != runId &&
        existing.sessionId == receipt.sessionId &&
        existing.storyLineId == receipt.storyLineId &&
        existing.outcome != ChatTurnOutcome.unknown);
    if (receipt.outcome == ChatTurnOutcome.failed ||
        receipt.outcome == ChatTurnOutcome.unknown) {
      _strictRunReceipts[runId] = receipt;
    } else {
      _strictRunReceipts.remove(runId);
    }
  }

  @override
  Future<ChatMetadata> loadMetadata(String sid, List<String> knownIds) async {
    final session = await (api._db.select(api._db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
    if (session == null) throw StateError('会话已不存在');
    final memberIds = decodeStrList(session.memberIds);
    if (memberIds.isEmpty) throw StateError('请先在会话设置中添加角色');
    final names = <String, String>{};
    final avatars = <String, String>{};
    final cards = <String, Map<String, dynamic>>{};
    for (final id in memberIds) {
      final card = await boundCard(api._db, sid, id);
      if (card.isEmpty) throw StateError('角色已不存在，请更新会话成员');
      final file = await api.cardAvatarFile(card['avatar']?.toString());
      names[id] = (card['name'] ?? id).toString();
      avatars[id] = file != null && await file.exists() ? file.path : '';
      cards[id] = card;
    }
    // Historical identities are display-only. They never enter generation's
    // card allowlist, including after leaving and reopening the conversation.
    final history = await api._db.customSelect(
        'SELECT DISTINCT character_id FROM messages WHERE session_id = ? AND character_id IS NOT NULL',
        variables: [Variable.withString(sid)]).get();
    for (final id in {
      ...knownIds,
      ...history.map((r) => r.read<String>('character_id'))
    }) {
      if (memberIds.contains(id)) continue;
      try {
        final card = await boundCard(api._db, sid, id);
        if (card.isEmpty) continue;
        names[id] = (card['name'] ?? id).toString();
        final file = await api.cardAvatarFile(card['avatar']?.toString());
        avatars[id] = file != null && await file.exists() ? file.path : '';
      } catch (_) {
        // A removed card must not prevent current members from loading.
      }
    }
    return ChatMetadata(
        memberRevisions: activeBindings(session),
        name: session.name,
        memberIds: memberIds,
        names: names,
        avatars: avatars,
        cards: cards,
        // Only display-only regex scripts use the persona here (for
        // {{user}} in their replacement). Reading it for every chat delays
        // each metadata refresh behind a preference read.
        player: cards.values.any(cardHasDisplayRegex)
            ? await api.playerPersona()
            : const PlayerPersona());
  }

  @override
  Future<StoryLineState> loadStoryLines(String sid) =>
      api.getStoryLineState(sid);

  @override
  Future<ChatHistory> loadHistory(String sid, String line) =>
      api._db.transaction(() async {
        final messages =
            await api.getMessages(sid, limit: 100, storyLineId: line);
        final groups =
            messages.map((m) => m.groupId).whereType<String>().toSet();
        final info = groups.isEmpty
            ? <String, ({int count, int index})>{}
            : await api.getGroupInfos(sid, groups.toList(), storyLineId: line);
        return ChatHistory(messages, info);
      });

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) async {
    final db = api._db;
    final sid = request.sessionId;
    final line = request.storyLineId;
    final token = CancelToken();
    final directorOperationId =
        request.directorOperationId ?? (request.skipUserSave ? null : newId());
    final persistedStrict = await db.transaction(() async =>
        (await (db.select(db.conversations)..where((t) => t.id.equals(sid)))
                .getSingleOrNull())
            ?.isolationMode ==
        'strict');
    final strict = persistedStrict ||
        request.requireStrict ||
        request.modelOperationId != null ||
        request.modelRetryRunId != null ||
        request.resumePartial;
    final coordinated = request.coordinator || strict;
    final runId = coordinated ? 'chat_${newId()}' : null;
    final modelOperationId =
        strict ? request.modelOperationId ?? 'model_${newId()}' : null;
    final repo = TurnRepository(db);
    String? expectedModelDigest;
    Future<ChatTurnResult> resultForStrict(ChatTurnResult result) async {
      if (strict) {
        final prepared = result.outcome == ChatTurnOutcome.failed
            ? await repo.readModelOperation(sid, line, modelOperationId!)
            : null;
        final digest =
            prepared == null ? null : turnSnapshotDigest(prepared.snapshot);
        if (result.outcome == ChatTurnOutcome.failed &&
            digest != expectedModelDigest) {
          throw const TurnRepositoryScopeException(
              'model preparation evidence changed');
        }
        _rememberStrictReceipt(runId!, (
          operationId: modelOperationId!,
          sessionId: sid,
          storyLineId: line,
          outcome: result.outcome,
          preparedDigest: expectedModelDigest,
          preparedRunId: prepared?.preparedRunId,
        ));
      }
      return result;
    }

    final events = _ChatApiEvents(onEvent);
    void cancelTransport() {
      if (!events.speakerEnded) events.cancelledSpeaker ??= events.speaker;
      token.cancel();
    }

    cancellation.addListener(cancelTransport);
    String? thrown;
    var entered = false;
    Set<String> before = {};
    try {
      String? modelRetryRunId;
      if (strict &&
          (request.modelOperationId != null ||
              request.modelRetryRunId != null)) {
        final receipt = _strictRunReceipts[request.modelRetryRunId];
        if (receipt == null ||
            receipt.operationId != modelOperationId ||
            receipt.sessionId != sid ||
            receipt.storyLineId != line ||
            receipt.outcome != ChatTurnOutcome.failed) {
          return const ChatTurnResult(
              outcome: ChatTurnOutcome.failed,
              strict: true,
              retrySafe: false,
              error: '原回合没有可核实的失败结果，请先刷新。');
        }
        _strictRunReceipts.remove(request.modelRetryRunId);
        final original =
            await repo.readModelOperation(sid, line, modelOperationId!);
        if (original?.committedRunId != null) {
          return ChatTurnResult(
              outcome: ChatTurnOutcome.committed,
              runId: original!.committedRunId,
              strict: true,
              modelOperationId: modelOperationId);
        }
        if (original?.preparedRunId != receipt.preparedRunId ||
            (original == null ? null : turnSnapshotDigest(original.snapshot)) !=
                receipt.preparedDigest ||
            (original != null &&
                (await repo.getRun(original.preparedRunId))?.errorCode ==
                    'backup_model_operation_historical')) {
          return ChatTurnResult(
              outcome: ChatTurnOutcome.failed,
              strict: true,
              retrySafe: false,
              error: strictModelSnapshotConflict.message);
        }
        modelRetryRunId = original?.preparedRunId;
        expectedModelDigest = receipt.preparedDigest;
      }
      if (strict) {
        if (!persistedStrict && request.resumePartial) {
          throw strictModelPartialUnverified;
        }
        await runSqliteWriteTransaction(db, () async {
          await db.customStatement(
              'UPDATE conversations SET isolation_revision = isolation_revision WHERE 0');
          final session = await (db.select(db.conversations)
                ..where((t) => t.id.equals(sid)))
              .getSingleOrNull();
          if (session == null) return;
          requirePersistedStrict(session, line, (_) => true);
          if (!isActiveStoryLine(session.storyLines, line)) {
            throw StateError('故事线已变化，请刷新对话后重试');
          }
          if (api._strictSessionAllowed(sid) && !request.resumePartial &&
              request.modelOperationId == null &&
              request.modelRetryRunId == null) {
            await api._initializeNewStrictLine(sid, line,
                requireConfigured: true);
          }
        });
      }
      // Freeze active-line identity before provider/model awaits. In particular,
      // core's historical `main` fallback must never redirect a UI request.
      final active = await api.getStoryLineState(sid);
      if (active.currentId != line) {
        throw StateError('故事线已变化，请刷新对话后重试');
      }
      if (request.userAlreadySaved && !request.skipUserSave) {
        final history = await api.getMessages(sid, limit: 1, storyLineId: line);
        if (history.isEmpty ||
            !history.last.isUser ||
            history.last.content != request.content ||
            (request.savedUserMessageId != null &&
                (await api.pendingFirstGameReply(sid, line))?.messageId !=
                    request.savedUserMessageId)) {
          throw StateError('已保存的首条消息已变化，请刷新对话后重试');
        }
      }
      if (!coordinated) {
        final ids = await db.customSelect(
            'SELECT id FROM messages WHERE session_id = ? AND story_line_id = ?',
            variables: [
              Variable.withString(sid),
              Variable.withString(line)
            ]).get();
        before = ids.map((row) => row.read<String>('id')).toSet();
      }
      final provider = await defaultModelName();
      final reviewer =
          ReviewerConfig.fromJson(await api.getReviewerConfig(sid));
      if (!strict) {
        final model = await api.getModelOverride(sid);
        events.modelWarningFor = (id) {
          final card = request.cards[id]?['default_model_id']?.toString() ?? '';
          return validateModelName(model.isNotEmpty
              ? model
              : card.isNotEmpty
                  ? card
                  : provider);
        };
      }
      if ((await api.getStoryLineState(sid)).currentId != line) {
        throw StateError('故事线已变化，请刷新对话后重试');
      }
      final members = await api.getSessionMembers(sid);
      if (members.isEmpty ||
          members.length != request.cards.length ||
          members.any((id) => !request.cards.containsKey(id)) ||
          (request.speakerOverride != null &&
              !members.contains(request.speakerOverride))) {
        throw StateError('会话成员已变化，请刷新对话并重新选择角色；输入已保留');
      }
      final bindings = await api.getSessionBindings(sid);
      if (bindings.isNotEmpty &&
          (bindings.length != request.memberRevisions.length ||
              bindings.entries
                  .any((e) => request.memberRevisions[e.key] != e.value))) {
        throw StateError('会话资料版本已变化，请刷新后重试；输入已保留');
      }
      final promptNames =
          await _historicalPromptNames(sid, line, request.characterNames);
      entered = true;
      await handleUser(
        db,
        sessionId: sid,
        storyLineId: line,
        content: request.content,
        cards: request.cards,
        characterNames: promptNames,
        expectedBindings: request.memberRevisions,
        speakerOverride: request.speakerOverride,
        replyToMessageId: request.replyToMessageId,
        extendMessage: request.extendMessage,
        directorOperationId: directorOperationId,
        directorRetry: request.directorRetry,
        skipUserSave: request.skipUserSave,
        userAlreadySaved: request.userAlreadySaved,
        savedUserMessageId: request.savedUserMessageId,
        onlySpeakerId: request.skipUserSave ? request.speakerOverride : null,
        requireActiveStoryLine: true,
        events: events,
        defaultProvider: provider,
        reviewerConfig: reviewer,
        promptProjection: request.promptProjection,
        outputPublicationPolicy: strict
            ? OutputPublicationPolicy.quarantineOnHit
            : request.outputPublicationPolicy,
        cancelToken: token,
        runId: runId,
        strictSessionAllowed: strict ? api._strictSessionAllowed : null,
        strictModels: strict
            ? StrictTurnModels(modelOperationId!,
                AgentBindingService(db, api._strictSessionAllowed),
                retryRunId: modelRetryRunId,
                onPrepared: (digest) => expectedModelDigest = digest,
                resumePartial: request.resumePartial)
            : null,
        turnCoordinator: coordinated
            ? TurnCoordinator(repository: repo, ownerId: 'chat_api:$sid:$runId')
            : null,
      );
    } catch (error) {
      thrown = error.toString();
      events.errorCode ??= switch (error) {
        AgentBindingException(:final code) ||
        StrictAgentGateException(:final code) =>
          code,
        WorldbookScopeException() ||
        WorldbookSourcePolicyException() =>
          'worldbook_scope_invalid',
        _ => null,
      };
    } finally {
      events.closed = true;
      cancellation.removeListener(cancelTransport);
    }
    if (coordinated) {
      // A stop during the short SQL commit may still commit. Neither an empty
      // result nor the cancellation token is evidence of rollback.
      try {
        final run = await repo.getRun(runId!);
        if (run?.phase == TurnRunPhase.committed) {
          return await resultForStrict(ChatTurnResult(
              outcome: ChatTurnOutcome.committed,
              runId: runId,
              strict: strict,
              modelOperationId: modelOperationId,
              directorOperationId: directorOperationId));
        }
        if (run?.phase == TurnRunPhase.cancelled) {
          return await resultForStrict(ChatTurnResult(
              outcome: ChatTurnOutcome.cancelled,
              runId: runId,
              strict: strict,
              modelOperationId: modelOperationId,
              directorOperationId: strict ? null : directorOperationId));
        }
        final failed = run == null ||
            run.phase == TurnRunPhase.failed ||
            run.phase == TurnRunPhase.conflicted;
        final error = events.error ?? thrown ?? run?.errorCode;
        final errorCode = events.errorCode ?? run?.errorCode;
        final emptyReply = EmptyReplyReason.fromCode(errorCode ?? error);
        final message = _emptyReplyMessage(emptyReply) ?? error;
        if (run == null && cancellation.isCancelled) {
          return await resultForStrict(ChatTurnResult(
              outcome: ChatTurnOutcome.cancelled,
              runId: runId,
              strict: strict,
              modelOperationId: modelOperationId));
        }
        return await resultForStrict(ChatTurnResult(
          outcome: failed ? ChatTurnOutcome.failed : ChatTurnOutcome.unknown,
          runId: runId,
          strict: strict,
          modelOperationId: modelOperationId,
          directorOperationId: strict
              ? null
              : directorOperationId ?? events.directorOperationId,
          emptyReply: emptyReply != null,
          errorCode: failed ? errorCode : null,
          retrySafe: errorCode != 'strict_model_partial_unverified',
          error: failed && (strict || emptyReply != null)
              ? '回合未保存。${message ?? '请刷新后重试。'}'
              : message ?? '无法确认回合结果',
        ));
      } catch (error) {
        return resultForStrict(ChatTurnResult(
            outcome: ChatTurnOutcome.unknown,
            runId: runId,
            strict: strict,
            modelOperationId: modelOperationId,
            error: '无法确认回合结果：$error'));
      }
    }
    if (!entered) {
      return ChatTurnResult(
          outcome: cancellation.isCancelled
              ? ChatTurnOutcome.cancelled
              : ChatTurnOutcome.failed,
          error: thrown,
          errorCode: cancellation.isCancelled ? null : events.errorCode);
    }
    final receipt = (
      request: request,
      before: before,
      events: events,
      thrown: thrown,
      cancelled: cancellation.isCancelled,
      id: 'legacy_${newId()}'
    );
    _legacyReceipt = receipt;
    return _legacyResult(receipt);
  }

  Future<Map<String, String>> _historicalPromptNames(
      String sid, String line, Map<String, String> supplied) async {
    final names = <String, String>{...supplied};
    final rows = await api._db.customSelect(
        'SELECT DISTINCT character_id FROM messages '
        'WHERE session_id = ? AND story_line_id = ? AND character_id IS NOT NULL',
        variables: [Variable.withString(sid), Variable.withString(line)]).get();
    for (final row in rows) {
      final id = row.read<String>('character_id');
      if (names[id]?.trim().isNotEmpty == true) continue;
      final card = await (api._db.select(api._db.characterCards)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (card == null) continue;
      try {
        final data = jsonDecode(card.data);
        final name = data is Map ? data['name']?.toString().trim() : null;
        if (name != null && name.isNotEmpty) names[id] = name;
      } catch (_) {
        // Malformed historical card data falls through to the neutral label.
      }
      if (names[id]?.trim().isNotEmpty != true && card.name.trim().isNotEmpty) {
        names[id] = card.name.trim();
      }
    }
    return names;
  }

  Future<ChatTurnResult> _legacyResult(
      ({
        ChatTurnRequest request,
        Set<String> before,
        _ChatApiEvents events,
        String? thrown,
        bool cancelled,
        String id
      }) receipt) async {
    final (:request, :before, :events, :thrown, :cancelled, :id) = receipt;
    final sid = request.sessionId;
    final line = request.storyLineId;
    try {
      final rows = await api._db.customSelect(
          'SELECT id, role, character_id, variant, visibility FROM messages WHERE session_id = ? AND story_line_id = ? ORDER BY created_at, rowid',
          variables: [
            Variable.withString(sid),
            Variable.withString(line)
          ]).get();
      final added =
          rows.where((m) => !before.contains(m.read<String>('id'))).toList();
      final failure = events.error ?? thrown;
      final emptyReply = cancelled ? null : EmptyReplyReason.fromCode(failure);
      final userSaved = request.userAlreadySaved ||
          added.any((m) => m.read<String>('role') == 'user') ||
          (request.skipUserSave &&
              (emptyReply == null || await _hasSavedRetryInput(request)));
      final failedSpeaker = events.failedSpeaker ??
          (cancelled ? events.cancelledSpeaker : null) ??
          (thrown != null && !events.speakerEnded ? events.speaker : null);
      final partial = added.where((m) =>
          m.read<String>('role') == 'assistant' &&
          m.read<String>('visibility') == 'public' &&
          m.readNullable<String>('variant') == null &&
          m.readNullable<String>('character_id') == failedSpeaker);
      return ChatTurnResult(
        outcome: cancelled
            ? ChatTurnOutcome.cancelled
            : failure != null
                ? ChatTurnOutcome.failed
                : ChatTurnOutcome.committed,
        runId: id,
        directorOperationId:
            request.directorOperationId ?? events.directorOperationId,
        error: cancelled ? null : _emptyReplyMessage(emptyReply) ?? failure,
        errorCode: cancelled ? null : events.errorCode,
        emptyReply: emptyReply != null,
        userSaved: userSaved,
        failedSpeakerId: failedSpeaker,
        directorStoppedBeforeSpeakers:
            (events.directorStopped || events.directorOperationId != null) &&
                events.speaker == null,
        partialMessageId:
            partial.isEmpty ? null : partial.last.read<String>('id'),
        retrySafe: events.failedSpeakers.length <= 1 &&
            (partial.isEmpty ||
                !added.skip(added.indexOf(partial.last) + 1).any((row) =>
                    row.read<String>('role') == 'assistant' &&
                    row.readNullable<String>('variant') == null &&
                    row.readNullable<String>('character_id') != failedSpeaker)),
      );
    } catch (error) {
      // Unknown persistence must be reconciled, never blindly resent.
      return ChatTurnResult(
          outcome: ChatTurnOutcome.unknown,
          runId: id,
          error: '无法确认已保存的内容：$error');
    }
  }

  Future<bool> _hasSavedRetryInput(ChatTurnRequest request) async {
    final operation = request.directorOperationId;
    if (!request.directorRetry ||
        operation == null ||
        request.replyToMessageId != null) {
      return false;
    }
    final row = await api._db.customSelect(
      'SELECT 1 FROM generation_worldbook_snapshots AS s '
      'JOIN messages AS m ON m.id = s.anchor_message_id '
      'AND m.session_id = s.session_id AND m.story_line_id = s.story_line_id '
      'WHERE s.operation_id = ? AND s.session_id = ? AND s.story_line_id = ? '
      "AND s.anchor_type = 'user_message' AND m.role = 'user' "
      'AND m.variant IS NULL AND m.content = ?',
      variables: [
        Variable.withString(operation),
        Variable.withString(request.sessionId),
        Variable.withString(request.storyLineId),
        Variable.withString(request.content),
      ],
    ).getSingleOrNull();
    return row != null;
  }

  @override
  Future<ChatTurnResult> reconcile(
      ChatTurnRequest request, ChatTurnResult prior) async {
    if ((request.coordinator || prior.strict) && prior.runId != null) {
      final repo = TurnRepository(api._db);
      final run = await repo.getRun(prior.runId!);
      if (run == null ||
          run.sessionId != request.sessionId ||
          run.storyLineId != request.storyLineId) {
        return prior;
      }
      final outcome = switch (run.phase) {
        TurnRunPhase.committed => ChatTurnOutcome.committed,
        TurnRunPhase.cancelled => ChatTurnOutcome.cancelled,
        TurnRunPhase.failed ||
        TurnRunPhase.conflicted =>
          ChatTurnOutcome.failed,
        _ => ChatTurnOutcome.unknown,
      };
      final emptyReply = EmptyReplyReason.fromCode(run.errorCode);
      var retrySafe = true;
      if (prior.strict && prior.modelOperationId != null) {
        final receipt = _strictRunReceipts[run.runId];
        final prepared = await repo.readModelOperation(
            request.sessionId, request.storyLineId, prior.modelOperationId!);
        if (outcome == ChatTurnOutcome.committed &&
            prepared?.committedRunId != run.runId) {
          return prior;
        }
        if (receipt != null &&
            (receipt.operationId != prior.modelOperationId ||
                receipt.sessionId != request.sessionId ||
                receipt.storyLineId != request.storyLineId)) {
          return prior;
        }
        if (outcome == ChatTurnOutcome.failed) {
          final digest =
              prepared == null ? null : turnSnapshotDigest(prepared.snapshot);
          retrySafe = receipt != null &&
              digest == receipt.preparedDigest &&
              run.errorCode != 'backup_model_operation_historical';
          if (retrySafe) {
            _rememberStrictReceipt(run.runId, (
              operationId: receipt.operationId,
              sessionId: receipt.sessionId,
              storyLineId: receipt.storyLineId,
              outcome: outcome,
              preparedDigest: digest,
              preparedRunId: prepared?.preparedRunId,
            ));
          }
        } else if (outcome != ChatTurnOutcome.unknown) {
          _strictRunReceipts.remove(run.runId);
        }
      }
      return ChatTurnResult(
          outcome: outcome,
          runId: run.runId,
          strict: prior.strict,
          modelOperationId: prior.modelOperationId,
          retrySafe: retrySafe,
          emptyReply: emptyReply != null,
          errorCode: outcome == ChatTurnOutcome.failed ? run.errorCode : null,
          error: emptyReply != null
              ? '回合未保存。${_emptyReplyMessage(emptyReply)}'
              : prior.strict && outcome == ChatTurnOutcome.failed
                  ? '回合未保存，请刷新会话并重新验源后重试。'
                  : run.errorCode);
    }
    final receipt = _legacyReceipt;
    if (receipt != null &&
        receipt.id == prior.runId &&
        receipt.request.sessionId == request.sessionId &&
        receipt.request.storyLineId == request.storyLineId) {
      return _legacyResult(receipt);
    }
    return prior;
  }

  @override
  Future<void> edit(String sid, String line, String mid, String content) =>
      api._editMessageInScope(sid, mid, content, storyLineId: line);

  @override
  Future<void> delete(String sid, String line, String mid) =>
      api._deleteMessageInScope(sid, mid, storyLineId: line);

  @override
  Future<void> publishQuarantinedMessage(String sid, String mid,
          {String storyLineId = defaultStoryLineId}) =>
      api.publishQuarantinedMessage(sid, mid, storyLineId: storyLineId);

  @override
  Future<void> editAndPublishQuarantinedMessage(
          String sid, String mid, String content,
          {String storyLineId = defaultStoryLineId}) =>
      api.editAndPublishQuarantinedMessage(sid, mid, content,
          storyLineId: storyLineId);

  @override
  Future<void> discardQuarantinedMessage(String sid, String mid,
          {String storyLineId = defaultStoryLineId}) =>
      api.discardQuarantinedMessage(sid, mid, storyLineId: storyLineId);

  @override
  Future<void> switchVersion(
      String sid, String line, String group, int index) async {
    final versions =
        await api.getMessageVersions(sid, group, storyLineId: line);
    if (index < 0 || index >= versions.length) throw StateError('版本已变化，请刷新对话');
    await api.selectMessageVersion(sid, group, versions[index].messageId!,
        storyLineId: line);
  }

  @override
  Future<Trace?> trace(String sid, String line, String mid) =>
      api._getTraceInScope(sid, mid, storyLineId: line);
}

String? _emptyReplyMessage(EmptyReplyReason? reason) => switch (reason) {
      EmptyReplyReason.noContent => '模型未返回正文。',
      EmptyReplyReason.outputLimit => '模型未返回正文，输出达到上限。',
      EmptyReplyReason.possibleOutputLimit => '模型未返回正文，可能达到输出上限。',
      null => null,
    };

class _ChatApiEvents
    implements
        GenerationEvents,
        DirectorBatchEvents,
        QuarantineTurnEvents,
        GenerationFailureEvents {
  bool get directorStopped => error?.startsWith('director_') ?? false;
  final void Function(ChatEvent) emit;
  bool closed = false;
  String? error;
  String? errorCode;
  String? directorOperationId;
  String? speaker;
  bool speakerEnded = true;
  String? cancelledSpeaker;
  String? failedSpeaker;
  final failedSpeakers = <String>{};
  String? Function(String)? modelWarningFor;
  _ChatApiEvents(this.emit);
  void send(ChatEvent event) {
    if (!closed) emit(event);
  }

  @override
  void onSpeakerStart(String id, String name) {
    speaker = id;
    speakerEnded = false;
    send(SpeakerStart(id, name));
    final warning = modelWarningFor?.call(id);
    if (warning != null) {
      send(ChatModelWarning('$warning，本次为 mock 输出。请在「设置 → 模型服务设置」中配置。'));
    }
  }

  @override
  void onToken(String id, String token) => send(Token(id, token));
  @override
  void onSpeakerEnd(String id, String mid, String text) {
    if (speaker == id) speakerEnded = true;
    send(SpeakerEnd(id, mid, text));
  }

  @override
  void onQuarantined(String messageId, String reason) =>
      send(QuarantinedMessageEvent(messageId, reason));

  @override
  void onFailure(String code, String message) {
    errorCode ??= code;
    onError(message);
  }

  @override
  void onError(String text) {
    if (text.startsWith('worldbook_scope_invalid:')) {
      errorCode ??= 'worldbook_scope_invalid';
    }
    error ??= text;
    failedSpeaker ??= speaker;
    if (speaker != null) failedSpeakers.add(speaker!);
    send(ErrorEvent(text));
  }

  @override
  void onDone() => send(Done());
  @override
  void onChoices(List<Map<String, String>> choices) =>
      send(ChoicesEvent(choices));
  @override
  void onContentRuleViolations(List<Map<String, dynamic>> violations) =>
      send(ContentRuleViolationsEvent(violations));
  @override
  void onReview(String id, Map<String, dynamic> review) =>
      send(ReviewEvent(id, review));
  @override
  void onActorStateUpdate(List<Map<String, dynamic>> updates) =>
      send(ActorStateUpdateEvent(updates));
  @override
  void onDiceResult(String id, String mid, String text) =>
      send(DiceResultEvent(id, mid, text));
  @override
  void onMonologue(String id, String mid, String text) =>
      send(MonologueEvent(id, mid, text));
  @override
  void onDirectorLedger(String mid, String text) {
    send(DirectorLedgerEvent(mid, text));
  }

  @override
  void onDirectorBatchIdentity(String id) => directorOperationId = id;
  @override
  void onRelationshipLedger(String mid, String text) =>
      send(RelationshipLedgerEvent(mid, text));
  @override
  void onSuspicionLedger(String mid, String text) =>
      send(SuspicionLedgerEvent(mid, text));
}
