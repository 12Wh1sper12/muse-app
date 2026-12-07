part of '../api.dart';

extension ApiWritingAgent on ApiClient {
  void _agentIdentity(String id) {
    if (id.trim().isEmpty) {
      throw const FormatException('empty operation identity');
    }
  }

  Future<WritingAgentSession> _agentSession(
      String novelId, String sessionId) async {
    await _assertWritingNovel(novelId);
    final row = await (_db.select(_db.writingAgentSessions)
          ..where((t) => t.id.equals(sessionId) & t.novelId.equals(novelId)))
        .getSingleOrNull();
    if (row == null) throw const WritingAgentScopeError();
    return row;
  }

  WritingAgentSessionData _agentSessionData(WritingAgentSession r) =>
      WritingAgentSessionData(
          id: r.id,
          novelId: r.novelId,
          name: r.name,
          taskDraft: r.taskDraft,
          version: r.version,
          selection: WritingAgentSelection.decode(r.selection),
          createdAt: r.createdAt,
          updatedAt: r.updatedAt);

  WritingAgentMessageData _agentMessageData(WritingAgentMessage r) =>
      WritingAgentMessageData(
          id: r.id,
          novelId: r.novelId,
          sessionId: r.sessionId,
          sequence: r.sequence,
          role: r.role,
          content: r.content,
          createdAt: r.createdAt);

  Future<WritingAgentSessionData> createWritingAgentSession(
          {required String novelId,
          required String operationId,
          String name = ''}) =>
      _db.transaction(() async {
        _agentIdentity(operationId);
        await _assertWritingNovel(novelId);
        final old = await (_db.select(_db.writingAgentSessions)
              ..where((t) => t.id.equals(operationId)))
            .getSingleOrNull();
        if (old != null) {
          if (old.novelId != novelId || old.creationName != name) {
            throw const WritingAgentConflict();
          }
          return _agentSessionData(old);
        }
        final now = DateTime.now();
        await _db.into(_db.writingAgentSessions).insert(
            WritingAgentSessionsCompanion.insert(
                id: operationId,
                novelId: novelId,
                creationName: name,
                name: name,
                taskDraft: '',
                selection: WritingAgentSelection().encode(),
                version: 0,
                createdAt: now,
                updatedAt: now));
        return _agentSessionData(await _agentSession(novelId, operationId));
      });

  Future<List<WritingAgentSessionData>> listWritingAgentSessions(
          String novelId) =>
      _db.transaction(() async {
        await _assertWritingNovel(novelId);
        final rows = await (_db.select(_db.writingAgentSessions)
              ..where((t) => t.novelId.equals(novelId))
              ..orderBy([
                (t) => OrderingTerm.desc(t.updatedAt),
                (t) => OrderingTerm.asc(t.id)
              ]))
            .get();
        return rows.map(_agentSessionData).toList();
      });

  Future<WritingAgentSessionData> getWritingAgentSession(
          String novelId, String sessionId) =>
      _db.transaction(() async =>
          _agentSessionData(await _agentSession(novelId, sessionId)));

  /// Full replacement CAS for the small editable workspace. A stale save never
  /// overwrites newer task input or an explicitly changed selection.
  Future<WritingAgentSessionData> saveWritingAgentDraft(
          {required String novelId,
          required String sessionId,
          required int expectedVersion,
          required String name,
          required String taskDraft,
          required WritingAgentSelection selection}) =>
      _db.transaction(() async {
        final old = await _agentSession(novelId, sessionId);
        if (expectedVersion < 0 || old.version != expectedVersion) {
          throw const WritingAgentConflict();
        }
        final previous = WritingAgentSelection.decode(old.selection);
        for (final id in selection.chapterIds) {
          // Editing a task may retain an explicitly selected deleted source;
          // adding a new source, previewing and sending always require live data.
          if (previous.chapterIds.contains(id)) {
            await _historicalWritingChapter(novelId, id);
          } else {
            await _writingChapter(novelId, id);
          }
        }
        await _readAgentSelection(
            novelId,
            WritingAgentSelection(
                cards: selection.cards, worldbookIds: selection.worldbookIds));
        final changed = await (_db.update(_db.writingAgentSessions)
              ..where((t) =>
                  t.id.equals(sessionId) &
                  t.novelId.equals(novelId) &
                  t.version.equals(expectedVersion)))
            .write(WritingAgentSessionsCompanion(
                name: Value(name),
                taskDraft: Value(taskDraft),
                selection: Value(selection.encode()),
                version: Value(expectedVersion + 1),
                updatedAt: Value(DateTime.now())));
        if (changed != 1) throw const WritingAgentConflict();
        return _agentSessionData(await _agentSession(novelId, sessionId));
      });

  Future<WritingAgentMessageData> appendWritingAgentMessage(
          {required String novelId,
          required String sessionId,
          required String operationId,
          required String role,
          required String content}) =>
      _db.transaction(() async {
        _agentIdentity(operationId);
        if (role != 'user' && role != 'assistant') {
          throw const FormatException(
              'writing assistant role must be user or assistant');
        }
        await _agentSession(novelId, sessionId);
        final old = await (_db.select(_db.writingAgentMessages)
              ..where((t) => t.id.equals(operationId)))
            .getSingleOrNull();
        if (old != null) {
          if (old.novelId != novelId ||
              old.sessionId != sessionId ||
              old.role != role ||
              old.content != content) {
            throw const WritingAgentConflict();
          }
          return _agentMessageData(old);
        }
        final last = await (_db.select(_db.writingAgentMessages)
              ..where((t) =>
                  t.sessionId.equals(sessionId) & t.novelId.equals(novelId))
              ..orderBy([(t) => OrderingTerm.desc(t.sequence)])
              ..limit(1))
            .getSingleOrNull();
        final now = DateTime.now();
        await _db.into(_db.writingAgentMessages).insert(
            WritingAgentMessagesCompanion.insert(
                id: operationId,
                novelId: novelId,
                sessionId: sessionId,
                sequence: (last?.sequence ?? 0) + 1,
                role: role,
                content: content,
                createdAt: now));
        // Same transaction: failure here rolls back the appended message too.
        await (_db.update(_db.writingAgentSessions)
              ..where((t) => t.id.equals(sessionId)))
            .write(WritingAgentSessionsCompanion(updatedAt: Value(now)));
        return _agentMessageData(await (_db.select(_db.writingAgentMessages)
              ..where((t) => t.id.equals(operationId)))
            .getSingle());
      });

  Future<List<WritingAgentMessageData>> listWritingAgentMessages(
          String novelId, String sessionId) =>
      _db.transaction(() async {
        await _agentSession(novelId, sessionId);
        final rows = await (_db.select(_db.writingAgentMessages)
              ..where((t) =>
                  t.sessionId.equals(sessionId) & t.novelId.equals(novelId))
              ..orderBy([(t) => OrderingTerm.asc(t.sequence)]))
            .get();
        return rows.map(_agentMessageData).toList();
      });

  Future<void> deleteWritingAgentSession(String novelId, String sessionId) =>
      _db.transaction(() async {
        await _agentSession(novelId, sessionId);
        await (_db.delete(_db.writingAgentProposals)
              ..where((t) =>
                  t.sessionId.equals(sessionId) & t.novelId.equals(novelId)))
            .go();
        await (_db.delete(_db.writingAgentRequests)
              ..where((t) =>
                  t.sessionId.equals(sessionId) & t.novelId.equals(novelId)))
            .go();
        await (_db.delete(_db.writingAgentMessages)
              ..where((t) =>
                  t.sessionId.equals(sessionId) & t.novelId.equals(novelId)))
            .go();
        await (_db.delete(_db.writingAgentSessions)
              ..where(
                  (t) => t.id.equals(sessionId) & t.novelId.equals(novelId)))
            .go();
      });

  /// Preview and freeze are the same local snapshot operation. The optional CAS
  /// lets a future sender refuse to freeze a different task than the one shown.
  Future<WritingAgentContextSnapshot> freezeWritingAgentContext(
          String novelId, String sessionId,
          {int? expectedVersion}) =>
      _db.transaction(() async {
        final row = await _agentSession(novelId, sessionId);
        if (expectedVersion != null && row.version != expectedVersion) {
          throw const WritingAgentConflict();
        }
        final selection = WritingAgentSelection.decode(row.selection);
        return WritingAgentContextSnapshot(
            novelId: novelId,
            sessionId: sessionId,
            sessionVersion: row.version,
            taskDraft: row.taskDraft,
            selection: selection,
            readAt: DateTime.now(),
            items: await _readAgentSelection(novelId, selection));
      });

  Future<WritingAgentContextSnapshot> previewWritingAgentContext(
          String novelId, String sessionId) =>
      freezeWritingAgentContext(novelId, sessionId);

  Future<List<WritingAgentContextItem>> _readAgentSelection(
      String novelId, WritingAgentSelection selection,
      {bool allowDeletedSources = false}) async {
    final items = <WritingAgentContextItem>[];
    for (final id in selection.chapterIds) {
      // Keep historical backup validation separate from live context selection.
      final row = allowDeletedSources
          ? await _historicalWritingChapter(novelId, id)
          : await _writingChapter(novelId, id).then((r) => (
                id: r.id,
                revision: r.revision,
                title: r.title,
                content: r.content,
                summary: r.summary
              ));
      items.add(WritingAgentContextItem(
          kind: 'chapter',
          id: id,
          chapterRevision: row.revision,
          payloadJson: jsonEncode({
            'title': row.title,
            'content': row.content,
            'summary': row.summary,
          })));
    }
    for (final c in selection.cards) {
      final card = await (_db.select(_db.characterCards)
            ..where((t) => t.id.equals(c.cardId) & t.novelId.equals(novelId)))
          .getSingleOrNull();
      final revision = await (_db.select(_db.cardRevisions)
            ..where(
                (t) => t.id.equals(c.revisionId) & t.cardId.equals(c.cardId)))
          .getSingleOrNull();
      if (card == null || revision == null) {
        throw const WritingAgentScopeError();
      }
      if (jsonDecode(revision.data) is! Map<String, dynamic>) {
        throw const FormatException('invalid selected card revision');
      }
      items.add(WritingAgentContextItem(
          kind: 'card',
          id: c.cardId,
          cardRevisionId: c.revisionId,
          payloadJson: revision.data));
    }
    for (final id in selection.worldbookIds) {
      final row = await (_db.select(_db.worldbooks)
            ..where((t) => t.id.equals(id) & t.novelId.equals(novelId)))
          .getSingleOrNull();
      if (row == null) throw const WritingAgentScopeError();
      if (jsonDecode(row.entries) is! List) {
        throw const FormatException('invalid worldbook');
      }
      final payload = jsonEncode({
        'name': row.name,
        'description': row.description,
        'entries': jsonDecode(row.entries),
        'loadMode': row.loadMode
      });
      items.add(WritingAgentContextItem(
          kind: 'worldbook',
          id: id,
          payloadJson: payload,
          fingerprint: sha256.convert(utf8.encode(payload)).toString()));
    }
    return items;
  }

  Future<void> _validateWritingAgentState() async {
    final sessions = await _db.select(_db.writingAgentSessions).get();
    for (final s in sessions) {
      _agentIdentity(s.id);
      await _assertWritingNovel(s.novelId);
      if (s.version < 0 ||
          (s.version == 0 &&
              (s.name != s.creationName ||
                  s.taskDraft.isNotEmpty ||
                  s.selection != WritingAgentSelection().encode()))) {
        throw const FormatException(
            'invalid writing assistant session identity/version');
      }
      await _readAgentSelection(
          s.novelId, WritingAgentSelection.decode(s.selection),
          allowDeletedSources: true);
    }
    final sequences = <String, List<int>>{};
    for (final m in await _db.select(_db.writingAgentMessages).get()) {
      _agentIdentity(m.id);
      await _agentSession(m.novelId, m.sessionId);
      if (m.role != 'user' && m.role != 'assistant') {
        throw const FormatException('invalid role');
      }
      sequences.putIfAbsent(m.sessionId, () => []).add(m.sequence);
    }
    for (final list in sequences.values) {
      list.sort();
      for (var i = 0; i < list.length; i++) {
        if (list[i] != i + 1) {
          throw const FormatException('invalid assistant message order');
        }
      }
    }
  }
}
