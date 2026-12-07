part of '../api.dart';

extension ApiWritingAgentExecution on ApiClient {
  Future<Map<String, List<Map<String, dynamic>>>> writingAgentMaterialChoices(
          String novelId) =>
      _db.transaction(() async {
        await _assertWritingNovel(novelId);
        return {
          'chapters': await listChapters(novelId),
          'deletedChapters': (await (_db.select(_db.deletedChapterSources)
                    ..where((t) => t.novelId.equals(novelId)))
                  .get())
              .map(
                  (r) => {'id': r.id, 'title': r.title, 'revision': r.revision})
              .toList(),
          'cards': await writingCharacters(novelId),
          'worldbooks': (await (_db.select(_db.worldbooks)
                    ..where((t) => t.novelId.equals(novelId)))
                  .get())
              .map((r) => {'id': r.id, 'name': r.name})
              .toList()
        };
      });
  Future<WritingAgentRequest> _writingRequest(
      String novelId, String sessionId, String id) async {
    await _agentSession(novelId, sessionId);
    final r = await (_db.select(_db.writingAgentRequests)
          ..where((t) =>
              t.id.equals(id) &
              t.novelId.equals(novelId) &
              t.sessionId.equals(sessionId)))
        .getSingleOrNull();
    if (r == null) throw const WritingAgentScopeError();
    return r;
  }

  /// Freeze intent and append its user message in one local transaction. No
  /// provider is called here; caller may start the returned prepared intent once.
  Future<Map<String, dynamic>> prepareWritingAgentRequest(
          {required String novelId,
          required String sessionId,
          required String requestId,
          required int expectedVersion,
          required String model,
          String assistant = '写作助手',
          String generationParams = '{}',
          bool allowDraft = true,
          Map<String, dynamic>? excerpt}) =>
      _db.transaction(() async {
        _agentIdentity(requestId);
        final session = await _agentSession(novelId, sessionId);
        final prior = await (_db.select(_db.writingAgentRequests)
              ..where((t) => t.id.equals(requestId)))
            .getSingleOrNull();
        if (prior != null) {
          final s = jsonDecode(prior.snapshot) as Map<String, dynamic>;
          if (prior.novelId != novelId ||
              prior.sessionId != sessionId ||
              s['version'] != expectedVersion ||
              s['model'] != model ||
              s['assistant'] != assistant ||
              s['generationParams'] != generationParams ||
              writingAgentAllowsDraft(s) != allowDraft ||
              jsonEncode(s['excerpt']) != jsonEncode(excerpt)) {
            throw const WritingAgentConflict();
          }
          return prior.toJson();
        }
        if (session.version != expectedVersion ||
            session.taskDraft.trim().isEmpty ||
            model.trim().isEmpty) {
          throw const WritingAgentConflict();
        }
        final active = await (_db.select(_db.writingAgentRequests)
              ..where((t) =>
                  t.sessionId.equals(sessionId) &
                  t.status.isIn(['prepared', 'running'])))
            .get();
        if (active.isNotEmpty) throw const WritingAgentConflict();
        final frozen = await freezeWritingAgentContext(novelId, sessionId,
            expectedVersion: expectedVersion);
        if (excerpt != null) {
          if (excerpt.length != 3 ||
              excerpt['chapterId'] is! String ||
              excerpt['revision'] is! int ||
              excerpt['text'] is! String ||
              (excerpt['text'] as String).isEmpty) {
            throw const FormatException('invalid excerpt');
          }
          final c =
              await _writingChapter(novelId, excerpt['chapterId'] as String);
          if (c.revision != excerpt['revision'] ||
              !c.content.contains(excerpt['text'] as String)) {
            throw const WritingAgentConflict();
          }
        }
        final history = await listWritingAgentMessages(novelId, sessionId);
        final snapshot = jsonEncode({
          'novelId': novelId,
          'sessionId': sessionId,
          'version': expectedVersion,
          'task': frozen.taskDraft,
          'model': model,
          'assistant': assistant,
          'generationParams': generationParams,
          if (!allowDraft) 'allowDraft': false,
          'selection': frozen.selection.toJson(),
          'excerpt': excerpt,
          'items': [
            for (final i in frozen.items)
              {
                'kind': i.kind,
                'id': i.id,
                'payloadJson': i.payloadJson,
                'chapterRevision': i.chapterRevision,
                'cardRevisionId': i.cardRevisionId,
                'fingerprint': i.fingerprint
              }
          ],
          'history': [
            for (final m
                in history.skip(history.length > 40 ? history.length - 40 : 0))
              {'id': m.id, 'role': m.role, 'content': m.content}
          ]
        });
        final now = DateTime.now();
        await _db.into(_db.writingAgentRequests).insert(
            WritingAgentRequestsCompanion.insert(
                id: requestId,
                novelId: novelId,
                sessionId: sessionId,
                snapshot: snapshot,
                status: 'prepared',
                response: '',
                createdAt: now));
        await appendWritingAgentMessage(
            novelId: novelId,
            sessionId: sessionId,
            operationId: '$requestId:user',
            role: 'user',
            content: frozen.taskDraft);
        // Clear only the task whose version we just froze. New edits use next version.
        await saveWritingAgentDraft(
            novelId: novelId,
            sessionId: sessionId,
            expectedVersion: expectedVersion,
            name: session.name,
            taskDraft: '',
            selection: frozen.selection);
        return (await _writingRequest(novelId, sessionId, requestId)).toJson();
      });

  Future<Map<String, dynamic>> startWritingAgentRequest(
          String novelId, String sessionId, String id) =>
      _db.transaction(() async {
        final r = await _writingRequest(novelId, sessionId, id);
        if (r.status != 'prepared') throw const WritingAgentConflict();
        final changed = await (_db.update(_db.writingAgentRequests)
              ..where((t) => t.id.equals(id) & t.status.equals('prepared')))
            .write(
                const WritingAgentRequestsCompanion(status: Value('running')));
        if (changed != 1) throw const WritingAgentConflict();
        return (await _writingRequest(novelId, sessionId, id)).toJson();
      });

  Future<List<Map<String, dynamic>>> listWritingAgentRequests(
          String novelId, String sessionId) =>
      _db.transaction(() async {
        await _agentSession(novelId, sessionId);
        return (await (_db.select(_db.writingAgentRequests)
                  ..where((t) =>
                      t.novelId.equals(novelId) & t.sessionId.equals(sessionId))
                  ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
                .get())
            .map((r) => r.toJson())
            .toList();
      });

  /// Session re-entry is explicit recovery, never provider replay. Controllers
  /// finish/cancel their own request before switching to another session.
  Future<void> recoverWritingAgentRequests(String novelId, String sessionId) =>
      _db.transaction(() async {
        await _agentSession(novelId, sessionId);
        await (_db.update(_db.writingAgentRequests)
              ..where((t) =>
                  t.novelId.equals(novelId) &
                  t.sessionId.equals(sessionId) &
                  t.status.isIn(['prepared', 'running'])))
            .write(const WritingAgentRequestsCompanion(
                status: Value('interrupted')));
      });

  /// Terminal publication and proposal insertion share a transaction. A late
  /// completion after stop/recovery/deletion cannot publish executable output.
  Future<void> finishWritingAgentRequest(
          String novelId, String sessionId, String id,
          {required String response, required String outcome}) =>
      _db.transaction(() async {
        final r = await _writingRequest(novelId, sessionId, id);
        if (!['completed', 'stopped', 'failed'].contains(outcome)) {
          throw const FormatException('invalid outcome');
        }
        if (!['prepared', 'running'].contains(r.status)) {
          if (r.response == response && r.status == outcome) return;
          throw const WritingAgentConflict();
        }
        if (outcome == 'completed' && r.status != 'running') {
          throw const WritingAgentConflict();
        }
        var status = outcome;
        WritingAgentOutput? parsed;
        if (outcome == 'completed') {
          try {
            parsed = parseWritingAgentOutput(
                response, jsonDecode(r.snapshot) as Map<String, dynamic>);
          } on FormatException {
            status = 'invalid';
          }
        }
        await (_db.update(_db.writingAgentRequests)
              ..where((t) => t.id.equals(id)))
            .write(WritingAgentRequestsCompanion(
                status: Value(status), response: Value(response)));
        if (parsed != null) {
          for (var i = 0; i < parsed.proposals.length; i++) {
            await _db.into(_db.writingAgentProposals).insert(
                WritingAgentProposalsCompanion.insert(
                    id: '$id:proposal:$i',
                    novelId: novelId,
                    sessionId: sessionId,
                    requestId: id,
                    payload: jsonEncode(parsed.proposals[i]),
                    state: 'pending'));
          }
        }
        final suggestion = parsed?.suggestion ?? response;
        if (suggestion.isNotEmpty) {
          await appendWritingAgentMessage(
              novelId: novelId,
              sessionId: sessionId,
              operationId: '$id:assistant',
              role: 'assistant',
              content: status == 'completed'
                  ? suggestion
                  : '【${_writingRequestStatus(status)}，仅供参考】\n$suggestion');
        }
      });

  String _writingRequestStatus(String s) => switch (s) {
        'stopped' => '已停止，输出不完整',
        'failed' => '生成失败',
        'invalid' => '格式无效',
        _ => '请求中断'
      };

  Future<List<Map<String, dynamic>>> listWritingAgentProposals(
          String novelId, String sessionId) =>
      _db.transaction(() async {
        await _agentSession(novelId, sessionId);
        return (await (_db.select(_db.writingAgentProposals)
                  ..where((t) =>
                      t.novelId.equals(novelId) &
                      t.sessionId.equals(sessionId)))
                .get())
            .map((r) => r.toJson())
            .toList();
      });

  Future<WritingAgentProposal> _writingProposal(
      String novelId, String sessionId, String id) async {
    await _agentSession(novelId, sessionId);
    final p = await (_db.select(_db.writingAgentProposals)
          ..where((t) =>
              t.id.equals(id) &
              t.novelId.equals(novelId) &
              t.sessionId.equals(sessionId)))
        .getSingleOrNull();
    if (p == null) throw const WritingAgentScopeError();
    final r = await _writingRequest(novelId, sessionId, p.requestId);
    if (r.status != 'completed') throw const WritingAgentConflict();
    final snapshot = jsonDecode(r.snapshot) as Map<String, dynamic>;
    if (!writingAgentAllowsDraft(snapshot)) {
      throw const WritingAgentConflict();
    }
    final output = parseWritingAgentOutput(r.response, snapshot);
    final index =
        output.proposals.indexWhere((v) => jsonEncode(v) == p.payload);
    if (index < 0 || p.id != '${r.id}:proposal:$index') {
      throw const WritingAgentConflict();
    }
    return p;
  }

  Future<void> rejectWritingAgentProposal(
          String novelId, String sessionId, String id) =>
      _db.transaction(() async {
        final p = await _writingProposal(novelId, sessionId, id);
        if (p.state == 'rejected') return;
        if (p.state != 'pending') throw const WritingAgentConflict();
        await (_db.update(_db.writingAgentProposals)
              ..where((t) => t.id.equals(id)))
            .write(
                const WritingAgentProposalsCompanion(state: Value('rejected')));
      });

  /// Only identity is accepted from the UI; immutable persisted parameters and
  /// frozen revision are authoritative. SQL post-write failures roll back both.
  Future<Map<String, dynamic>> acceptWritingAgentProposal(
          String novelId, String sessionId, String id) =>
      _db.transaction(() async {
        final p = await _writingProposal(novelId, sessionId, id);
        if (p.state == 'accepted' && p.receipt != null) {
          return _validatedWritingAgentReceipt(p);
        }
        if (p.state != 'pending' || p.receipt != null) {
          throw const WritingAgentConflict();
        }
        final data = jsonDecode(p.payload) as Map<String, dynamic>;
        Map<String, dynamic> receipt;
        if (data['kind'] == 'chapter_replace') {
          final c = await _writingChapter(novelId, data['targetId'] as String);
          if (c.revision != data['expectedRevision']) {
            throw ChapterConflictException(
                chapterId: c.id,
                expectedRevision: data['expectedRevision'] as int,
                actualRevision: c.revision);
          }
          await saveChapter(
              id: c.id,
              expectedRevision: c.revision,
              content: data['content'] as String);
          receipt = {
            'proposalId': id,
            'kind': 'chapter_replace',
            'targetId': c.id,
            'revision': c.revision + 1
          };
        } else {
          final cardId = await createWritingCharacter(novelId, {
            'name': data['name'],
            'description': data['description'],
            'personality': data['personality']
          });
          receipt = {
            'proposalId': id,
            'kind': 'character_create',
            'targetId': cardId,
            'revisionId': (await (_db.select(_db.characterCards)
                      ..where((t) => t.id.equals(cardId)))
                    .getSingle())
                .currentRevisionId
          };
        }
        await (_db.update(_db.writingAgentProposals)
              ..where((t) => t.id.equals(id) & t.state.equals('pending')))
            .write(WritingAgentProposalsCompanion(
                state: const Value('accepted'),
                receipt: Value(jsonEncode(receipt))));
        return receipt;
      });

  /// A receipt may refer to an older accepted revision, but never to a future
  /// body or a current revision whose content differs from the applied result.
  /// Shared by restore, export and runtime idempotent acceptance; no repair write.
  Future<Map<String, dynamic>> _validatedWritingAgentReceipt(
      WritingAgentProposal p) async {
    if (p.state != 'accepted' || p.receipt == null) {
      throw const FormatException('missing accepted receipt');
    }
    final receipt = jsonDecode(p.receipt!) as Map<String, dynamic>;
    final payload = jsonDecode(p.payload) as Map;
    if (receipt['proposalId'] != p.id ||
        receipt['kind'] != payload['kind'] ||
        receipt['targetId'] is! String) {
      throw const FormatException('bad receipt');
    }
    if (payload['kind'] == 'chapter_replace') {
      if (receipt.length != 4 ||
          receipt['targetId'] != payload['targetId'] ||
          receipt['revision'] is! int ||
          receipt['revision'] != payload['expectedRevision'] + 1) {
        throw const FormatException('bad chapter receipt');
      }
      final chapter = await _historicalWritingChapter(
          p.novelId, receipt['targetId'] as String);
      final revision = receipt['revision'] as int;
      if (chapter.revision < revision ||
          (chapter.revision == revision &&
              chapter.content != payload['content'])) {
        throw const FormatException(
            'chapter receipt lacks matching body evidence');
      }
    } else {
      if (receipt.length != 4 || receipt['revisionId'] is! String) {
        throw const FormatException('bad card receipt');
      }
      final c = await (_db.select(_db.characterCards)
            ..where((t) =>
                t.id.equals(receipt['targetId'] as String) &
                t.novelId.equals(p.novelId)))
          .getSingleOrNull();
      if (c == null) throw const FormatException('missing accepted card');
      final revision = await (_db.select(_db.cardRevisions)
            ..where((t) =>
                t.id.equals(receipt['revisionId'] as String) &
                t.cardId.equals(c.id)))
          .getSingleOrNull();
      if (revision == null ||
          revision.data !=
              jsonEncode({
                'name': payload['name'],
                'description': payload['description'],
                'personality': payload['personality']
              })) {
        throw const FormatException('invalid created card receipt');
      }
    }
    return receipt;
  }

  Future<void> _validateWritingAgentExecution() async {
    final requests = await _db.select(_db.writingAgentRequests).get();
    final activeSessions = <String>{};
    for (final r in requests) {
      _agentIdentity(r.id);
      await _agentSession(r.novelId, r.sessionId);
      if (![
        'prepared',
        'running',
        'completed',
        'stopped',
        'failed',
        'invalid',
        'interrupted'
      ].contains(r.status)) {
        throw const FormatException('bad request status');
      }
      final s = jsonDecode(r.snapshot) as Map<String, dynamic>;
      writingAgentAllowsDraft(s);
      if (['prepared', 'running'].contains(r.status) &&
          (r.response.isNotEmpty || !activeSessions.add(r.sessionId))) {
        throw const FormatException('invalid active request');
      }
      if (s['novelId'] != r.novelId ||
          s['sessionId'] != r.sessionId ||
          s['version'] is! int ||
          s['version'] < 0 ||
          s['task'] is! String ||
          (s['task'] as String).trim().isEmpty ||
          s['model'] is! String ||
          s['assistant'] is! String ||
          s['items'] is! List ||
          s['history'] is! List) {
        throw const FormatException('bad frozen request');
      }
      if (s['generationParams'] is! String ||
          jsonDecode(s['generationParams'] as String) is! Map) {
        throw const FormatException('bad generation parameters');
      }
      final excerpt = s['excerpt'];
      if (excerpt != null) {
        if (excerpt is! Map ||
            excerpt.length != 3 ||
            excerpt['text'] is! String ||
            (excerpt['text'] as String).isEmpty ||
            excerpt['revision'] is! int ||
            excerpt['revision'] < 0 ||
            excerpt['chapterId'] is! String) {
          throw const FormatException('invalid frozen excerpt');
        }
        final c = await _historicalWritingChapter(
            r.novelId, excerpt['chapterId'] as String);
        if (excerpt['revision'] > c.revision ||
            (excerpt['revision'] == c.revision &&
                !c.content.contains(excerpt['text'] as String))) {
          throw const FormatException('invalid excerpt source version');
        }
      }
      final selection =
          WritingAgentSelection.decode(jsonEncode(s['selection']));
      final ids = <String>{};
      for (final item in s['items'] as List) {
        if (item is! Map ||
            item['id'] is! String ||
            !ids.add('${item['kind']}:${item['id']}') ||
            jsonDecode(item['payloadJson'] as String) is! Map) {
          throw const FormatException('bad material');
        }
        if (item['kind'] == 'chapter') {
          final c =
              await _historicalWritingChapter(r.novelId, item['id'] as String);
          if (!selection.chapterIds.contains(c.id) ||
              item['chapterRevision'] is! int ||
              item['chapterRevision'] < 0 ||
              item['chapterRevision'] > c.revision) {
            throw const FormatException('bad chapter snapshot');
          }
          final source = jsonDecode(item['payloadJson'] as String) as Map;
          if (item['chapterRevision'] == c.revision &&
              (source.length != 3 ||
                  source['title'] != c.title ||
                  source['content'] != c.content ||
                  source['summary'] != c.summary)) {
            throw const FormatException('chapter snapshot differs from source');
          }
        } else if (item['kind'] == 'card') {
          if (!selection.cards.any((v) =>
              v.cardId == item['id'] &&
              v.revisionId == item['cardRevisionId'])) {
            throw const FormatException('bad card snapshot');
          }
          await _readAgentSelection(
              r.novelId,
              WritingAgentSelection(cards: [
                WritingAgentCardSelection(
                    item['id'] as String, item['cardRevisionId'] as String)
              ]));
          final revision = await (_db.select(_db.cardRevisions)
                ..where((t) => t.id.equals(item['cardRevisionId'] as String)))
              .getSingle();
          if (revision.data != item['payloadJson']) {
            throw const FormatException('modified immutable card snapshot');
          }
        } else if (item['kind'] == 'worldbook') {
          if (!selection.worldbookIds.contains(item['id']) ||
              item['fingerprint'] !=
                  sha256
                      .convert(utf8.encode(item['payloadJson'] as String))
                      .toString()) {
            throw const FormatException('bad worldbook snapshot');
          }
          await _readAgentSelection(r.novelId,
              WritingAgentSelection(worldbookIds: [item['id'] as String]));
        } else {
          throw const FormatException('bad material kind');
        }
      }
      if (ids.length !=
          selection.chapterIds.length +
              selection.cards.length +
              selection.worldbookIds.length) {
        throw const FormatException('incomplete frozen selection');
      }
      final historyIds = <String>{};
      if ((s['history'] as List).length > 40) {
        throw const FormatException('history too large');
      }
      for (final h in s['history'] as List) {
        if (h is! Map ||
            h.length != 3 ||
            !historyIds.add(h['id'] as String) ||
            h['id'] == '${r.id}:user' ||
            h['id'] == '${r.id}:assistant') {
          throw const FormatException('invalid frozen history identity');
        }
        final m = await (_db.select(_db.writingAgentMessages)
              ..where((t) =>
                  t.id.equals(h['id'] as String) &
                  t.novelId.equals(r.novelId) &
                  t.sessionId.equals(r.sessionId)))
            .getSingleOrNull();
        if (m == null || m.role != h['role'] || m.content != h['content']) {
          throw const FormatException('bad frozen history');
        }
      }
      final user = await (_db.select(_db.writingAgentMessages)
            ..where((t) =>
                t.id.equals('${r.id}:user') &
                t.novelId.equals(r.novelId) &
                t.sessionId.equals(r.sessionId)))
          .getSingleOrNull();
      if (user == null || user.role != 'user' || user.content != s['task']) {
        throw const FormatException('missing request message');
      }
      if (r.status == 'completed') {
        final output = parseWritingAgentOutput(r.response, s);
        final props = await (_db.select(_db.writingAgentProposals)
              ..where((t) => t.requestId.equals(r.id)))
            .get();
        if (props.length != output.proposals.length) {
          throw const FormatException('missing proposal');
        }
      } else if ((await (_db.select(_db.writingAgentProposals)
                ..where((t) => t.requestId.equals(r.id)))
              .get())
          .isNotEmpty) {
        throw const FormatException('unfinished request has proposals');
      }
    }
    for (final p in await _db.select(_db.writingAgentProposals).get()) {
      await _writingProposal(p.novelId, p.sessionId, p.id);
      if (!['pending', 'accepted', 'rejected'].contains(p.state) ||
          (p.state == 'accepted') != (p.receipt != null)) {
        throw const FormatException('bad proposal receipt state');
      }
      if (p.receipt != null) {
        await _validatedWritingAgentReceipt(p);
      }
    }
  }
}
