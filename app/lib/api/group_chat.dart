part of '../api.dart';

enum GroupHistoryMode { newStory, continueCurrent }

class SessionCardVersion {
  final String cardId;
  final String revisionId;
  final String? currentRevisionId;
  final Map<String, dynamic> used;
  final Map<String, dynamic> current;
  const SessionCardVersion(this.cardId, this.revisionId, this.currentRevisionId,
      this.used, this.current);
  List<String> get changedFields => {...used.keys, ...current.keys}
      .where((key) => jsonEncode(used[key]) != jsonEncode(current[key]))
      .toList();
}

extension ApiGroupChat on ApiClient {
  Future<Conversation> createGroupSession({
    required List<String> memberIds,
    String? novelId,
    String speakerStrategy = 'manual',
    bool autoContinue = false,
    List<String>? worldbookIds,
    Map<String, String?>? managedBookSelections,
    String name = '',
  }) =>
      createSession(
        mode: 'group',
        memberIds: memberIds,
        novelId: novelId,
        speakerStrategy: speakerStrategy,
        autoContinue: autoContinue,
        worldbookIds: worldbookIds,
        managedBookSelections: managedBookSelections,
        name: name,
      );

  Future<List<Message>> _groupPublicHistory(String sid, String line) =>
      readEffectiveHistory(_db, sid, line);

  String _historyToken(List<Message> rows) => sha256
      .convert(utf8.encode(jsonEncode([
        for (final row in rows)
          {
            'id': row.id,
            'role': row.role,
            'character': row.characterId,
            'content': row.content,
            'at': row.createdAt.toIso8601String()
          }
      ])))
      .toString();

  Future<Map<String, String>> _sourceHistoryBindings(
      dynamic source, List<Message> history) async {
    final result = activeBindings(source);
    for (final id in result.keys) {
      await boundCard(_db, source.id, id);
    }
    final stored = decodeBindings(source.memberRevisions);
    for (final id
        in history.map((m) => m.characterId).whereType<String>().toSet()) {
      final revisionId = stored[id];
      if (revisionId == null) {
        continue; // Never invent a departed identity from the current library.
      }
      final revision = await (_db.select(_db.cardRevisions)
            ..where((t) => t.id.equals(revisionId) & t.cardId.equals(id)))
          .getSingleOrNull();
      if (revision == null) throw StateError('来源历史角色资料修订缺失');
      await boundCard(_db, source.id, id);
      result[id] = revisionId;
    }
    return result;
  }

  Future<({String line, String historyToken, Map<String, String> revisions})>
      groupSourceSnapshot(String sid) => _db.transaction(() async {
            final source = await (_db.select(_db.conversations)
                  ..where((t) => t.id.equals(sid)))
                .getSingle();
            if (source.mode != 'single') throw StateError('请选择来源单聊');
            final line = _activeStoryLineId(source.storyLines);
            final history = await _groupPublicHistory(sid, line);
            return (
              line: line,
              historyToken: _historyToken(history),
              revisions: await _sourceHistoryBindings(source, history)
            );
          });

  Future<List<({String id, String name, String revision})>>
      listGroupInviteCards(String sid) async {
    final session = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    final members = decodeStrList(session.memberIds);
    final cards = await _db.select(_db.characterCards).get();
    return [
      for (final card in cards)
        if (!members.contains(card.id) &&
            card.currentRevisionId != null &&
            (card.novelId == null || card.novelId == session.novelId))
          (id: card.id, name: card.name, revision: card.currentRevisionId!)
    ];
  }

  Future<Map<String, String>> getSessionBindings(String sid) async {
    final row = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    return activeBindings(row);
  }

  Future<List<SessionCardVersion>> sessionCardVersions(String sid) =>
      _db.transaction(() async {
        final bindings = await getSessionBindings(sid);
        final result = <SessionCardVersion>[];
        for (final entry in bindings.entries) {
          final source = await (_db.select(_db.cardRevisions)
                ..where((t) =>
                    t.id.equals(entry.value) & t.cardId.equals(entry.key)))
              .getSingleOrNull();
          if (source == null) throw StateError('会话绑定的资料修订已缺失');
          final card = await (_db.select(_db.characterCards)
                ..where((t) => t.id.equals(entry.key)))
              .getSingleOrNull();
          final targetId = card?.currentRevisionId;
          final target = targetId == null
              ? null
              : await (_db.select(_db.cardRevisions)
                    ..where((t) =>
                        t.id.equals(targetId) & t.cardId.equals(entry.key)))
                  .getSingleOrNull();
          if (targetId != null && target == null) {
            throw StateError('库中资料修订已缺失，请刷新后重试');
          }
          result.add(SessionCardVersion(
              entry.key,
              source.id,
              target?.id,
              jsonDecode(source.data) as Map<String, dynamic>,
              target == null
                  ? {}
                  : jsonDecode(target.data) as Map<String, dynamic>));
        }
        return result;
      });

  Future<void> upgradeSessionCard(String sid, String cardId,
      {required String expectedRevisionId,
      required String targetRevisionId}) async {
    enterSessionGeneration(_db, sid);
    try {
      await _db.transaction(() async {
        final session = await (_db.select(_db.conversations)
              ..where((t) => t.id.equals(sid)))
            .getSingle();
        final bindings = decodeBindings(session.memberRevisions);
        if (!decodeStrList(session.memberIds).contains(cardId) ||
            bindings[cardId] != expectedRevisionId) {
          throw StateError('成员或资料版本已变化，请重新比较');
        }
        await currentBindings(_db, [cardId], novelId: session.novelId);
        final target = await (_db.select(_db.cardRevisions)
              ..where((t) =>
                  t.id.equals(targetRevisionId) & t.cardId.equals(cardId)))
            .getSingleOrNull();
        if (target == null) throw StateError('目标修订不存在或不属于该角色');
        bindings[cardId] = targetRevisionId;
        await (_db.update(_db.conversations)..where((t) => t.id.equals(sid)))
            .write(ConversationsCompanion(
                memberRevisions: Value(jsonEncode(bindings))));
      });
    } finally {
      leaveSessionGeneration(_db, sid);
    }
  }

  /// The caller freezes invited revisions at confirmation. Source members always
  /// retain the source conversation's revision, even after global card edits.
  Future<({String sessionId, List<String> memberIds, bool reused})>
      createGroupFromSingle({
    required String operationId,
    required String sourceSessionId,
    required String sourceStoryLineId,
    required Map<String, String> sourceRevisions,
    required String sourceHistoryToken,
    required Map<String, String> invitedRevisions,
    required GroupHistoryMode historyMode,
    String name = '',
  }) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(operationId)) {
      throw const FormatException('invalid operation ID');
    }
    final ordered = invitedRevisions.keys.toList()..sort();
    final sourceKeys = sourceRevisions.keys.toList()..sort();
    final request = jsonEncode({
      'source': sourceSessionId,
      'source_revisions': {
        for (final id in sourceKeys) id: sourceRevisions[id]
      },
      'source_history_token': sourceHistoryToken,
      'line': sourceStoryLineId,
      'invited': {for (final id in ordered) id: invitedRevisions[id]},
      'history_mode': historyMode.name,
      'name': name.trim()
    });
    final sid = _gameSessionIdFor('group_$operationId');
    return _db.transaction(() async {
      final existing = await (_db.select(_db.conversations)
            ..where((t) => t.id.equals(sid)))
          .getSingleOrNull();
      if (existing != null) {
        final record = existing.creationRecord == null
            ? null
            : jsonDecode(existing.creationRecord!);
        if (record is! Map ||
            record['group_request'] != request ||
            existing.mode != 'group') {
          throw StateError('操作身份已被不同创建请求使用');
        }
        return (
          sessionId: sid,
          memberIds: decodeStrList(existing.memberIds),
          reused: true
        );
      }
      final source = await (_db.select(_db.conversations)
            ..where((t) => t.id.equals(sourceSessionId)))
          .getSingleOrNull();
      if (source == null || source.mode != 'single') {
        throw StateError('来源单聊已不存在');
      }
      if (_activeStoryLineId(source.storyLines) != sourceStoryLineId) {
        throw StateError('来源故事线已变化，请重新确认');
      }
      final sourceHistory =
          await _groupPublicHistory(sourceSessionId, sourceStoryLineId);
      final actualSourceBindings =
          await _sourceHistoryBindings(source, sourceHistory);
      if (actualSourceBindings.length != sourceRevisions.length ||
          actualSourceBindings.entries
              .any((e) => sourceRevisions[e.key] != e.value)) {
        throw StateError('来源资料版本或历史身份已变化，请重新确认');
      }
      if (historyMode == GroupHistoryMode.continueCurrent &&
          _historyToken(sourceHistory) != sourceHistoryToken) {
        throw StateError('来源公开历史已变化，请刷新来源后重试');
      }
      final sourceIds = decodeStrList(source.memberIds);
      if (sourceIds.isEmpty ||
          ordered.isEmpty ||
          ordered.any(sourceIds.contains)) {
        throw StateError('请邀请至少一位新的角色');
      }
      final bindings = activeBindings(source);
      if (sourceIds.any((id) => !bindings.containsKey(id))) {
        throw StateError('来源会话资料绑定缺失');
      }
      await currentBindings(_db, [...sourceIds, ...ordered],
          novelId: source.novelId);
      if (historyMode == GroupHistoryMode.continueCurrent) {
        for (final id in sourceHistory
            .map((m) => m.characterId)
            .whereType<String>()
            .toSet()) {
          final historical = sourceRevisions[id];
          if (historical == null) {
            throw StateError('来源历史角色资料绑定缺失，无法确认身份；可选择新故事');
          }
          bindings[id] = historical;
        }
      }
      for (final id in ordered) {
        final revision = await (_db.select(_db.cardRevisions)
              ..where((t) =>
                  t.id.equals(invitedRevisions[id]!) & t.cardId.equals(id)))
            .getSingleOrNull();
        if (revision == null) throw StateError('邀请资料修订已不存在');
        if (historyMode == GroupHistoryMode.continueCurrent &&
            bindings.containsKey(id) &&
            bindings[id] != revision.id) {
          throw StateError('邀请资料版本与来源历史身份冲突，请使用来源历史版本或选择新故事');
        }
        bindings[id] = revision.id;
      }
      final ids = [...sourceIds, ...ordered];
      final isolation = _newSessionIsolation(sid);
      final sourcePolicy =
          WorldbookSourcePolicy.parse(source.worldbookSourcePolicy);
      await sourcePolicy.validateSession(_db, source);
      final mounts = decodeStrList(source.worldbookIds);
      final invitedPolicy = source.novelId == null
          ? await WorldbookSourcePolicy.forNewSession(_db,
              bindings: {for (final id in ordered) id: bindings[id]!},
              novelId: null,
              selections: null,
              mounts: mounts)
          : const WorldbookSourcePolicy.includeAll();
      final policy = WorldbookSourcePolicy.replace([
        ...sourcePolicy.replacements,
        ...invitedPolicy.replacements,
      ]);
      await policy.validate(_db,
          members: ids,
          bindings: bindings,
          novelId: source.novelId,
          mounts: mounts);
      await _db.into(_db.conversations).insert(ConversationsCompanion.insert(
          id: sid,
          name:
              Value(name.trim().isEmpty ? '${source.name} · 群聊' : name.trim()),
          novelId: Value(source.novelId),
          mode: const Value('group'),
          memberIds: Value(jsonEncode(ids)),
          memberRevisions: Value(jsonEncode(bindings)),
          memoryScope: const Value('independent'),
          isolationMode: isolation.isolationMode,
          isolationDecision: isolation.isolationDecision,
          worldbook: Value(source.worldbook),
          worldbookIds: Value(jsonEncode(mounts)),
          worldbookSourcePolicy: Value(jsonEncode(policy.toJson())),
          creationRecord: Value(jsonEncode({
            'operation_id': operationId,
            'group_request': request,
            'source_bindings': decodeBindings(source.memberRevisions)
          }))));
      final historyState =
          await captureEffectiveHistoryState(_db, sid, defaultStoryLineId);
      if (historyMode == GroupHistoryMode.continueCurrent) {
        for (final message in sourceHistory) {
          await _db.into(_db.messages).insert(MessagesCompanion.insert(
              id: newId(),
              sessionId: sid,
              role: message.role,
              characterId: Value(message.characterId),
              content: Value(message.content),
              createdAt: Value(message.createdAt),
              provenance: Value(jsonEncode({
                'kind': 'group_public_history',
                'source_session_id': sourceSessionId,
                'source_story_line_id': sourceStoryLineId,
                'source_message_id': message.id
              }))));
        }
      }
      await finalizeEffectiveHistoryMutation(
          _db, sid, defaultStoryLineId, historyState);
      await _initializeNewStrictLine(sid, defaultStoryLineId);
      return (sessionId: sid, memberIds: ids, reused: false);
    });
  }
}
