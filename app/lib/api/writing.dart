part of '../api.dart';

extension ApiWriting on ApiClient {
  String _deletedChapterFingerprint(String id, String novelId, int revision,
          String title, String content, String summary, DateTime deletedAt) =>
      sha256
          .convert(utf8.encode(jsonEncode([
            id,
            novelId,
            revision,
            title,
            content,
            summary,
            deletedAt.millisecondsSinceEpoch
          ])))
          .toString();

  Future<void> _validateDeletedChapterSource(DeletedChapterSource row) async {
    await _assertWritingNovel(row.novelId);
    if (row.id.trim().isEmpty ||
        row.revision < 0 ||
        row.fingerprint !=
            _deletedChapterFingerprint(row.id, row.novelId, row.revision,
                row.title, row.content, row.summary, row.deletedAt) ||
        await (_db.select(_db.manuscriptChapters)
                  ..where((t) => t.id.equals(row.id)))
                .getSingleOrNull() !=
            null) {
      throw const FormatException('invalid deleted chapter source');
    }
  }

  /// Historical evidence only. Callers that generate or write use _writingChapter.
  Future<
      ({
        String id,
        int revision,
        String title,
        String content,
        String summary
      })> _historicalWritingChapter(String novelId, String chapterId) async {
    await _assertWritingNovel(novelId);
    final live = await (_db.select(_db.manuscriptChapters)
          ..where((t) => t.id.equals(chapterId) & t.novelId.equals(novelId)))
        .getSingleOrNull();
    if (live != null) {
      return (
        id: live.id,
        revision: live.revision,
        title: live.title,
        content: live.content,
        summary: live.summary
      );
    }
    final deleted = await (_db.select(_db.deletedChapterSources)
          ..where((t) => t.id.equals(chapterId) & t.novelId.equals(novelId)))
        .getSingleOrNull();
    if (deleted == null) throw const WritingTargetMissing();
    await _validateDeletedChapterSource(deleted);
    return (
      id: deleted.id,
      revision: deleted.revision,
      title: deleted.title,
      content: deleted.content,
      summary: deleted.summary
    );
  }

  Future<void> _assertWritingNovel(String novelId) async {
    final row = await (_db.select(_db.scenarios)
          ..where((t) => t.id.equals(novelId)))
        .getSingleOrNull();
    if (row == null || (jsonDecode(row.data) as Map)['version'] != 2) {
      throw const WritingTargetMissing();
    }
  }

  Future<ManuscriptChapter> _writingChapter(
      String novelId, String chapterId) async {
    await _assertWritingNovel(novelId);
    final row = await (_db.select(_db.manuscriptChapters)
          ..where((t) => t.id.equals(chapterId) & t.novelId.equals(novelId)))
        .getSingleOrNull();
    if (row == null) throw const WritingTargetMissing();
    return row;
  }

  Future<Map<String, dynamic>> getWritingChapter(
          String novelId, String chapterId) async =>
      _chapterMap(await _writingChapter(novelId, chapterId));

  Future<String?> recentWritingChapter(String novelId) async {
    await _assertWritingNovel(novelId);
    final row = await (_db.select(_db.writingWorkspaces)
          ..where((t) => t.novelId.equals(novelId)))
        .getSingleOrNull();
    if (row == null) return null;
    await _writingChapter(novelId, row.chapterId);
    return row.chapterId;
  }

  Future<void> rememberWritingChapter(String novelId, String chapterId) =>
      _db.transaction(() async {
        await _writingChapter(novelId, chapterId);
        await _db.into(_db.writingWorkspaces).insertOnConflictUpdate(
            WritingWorkspacesCompanion.insert(
                novelId: novelId,
                chapterId: chapterId,
                updatedAt: Value(DateTime.now())));
      });

  Future<List<WritingBuffer>> writingDrafts(
      String novelId, String chapterId) async {
    await _writingChapter(novelId, chapterId);
    final rows = await (_db.select(_db.writingDrafts)
          ..where((t) =>
              t.novelId.equals(novelId) &
              t.chapterId.equals(chapterId) &
              t.committedRevision.isNull())
          ..orderBy([
            (t) => OrderingTerm.desc(t.updatedAt),
            (t) => OrderingTerm.asc(t.id)
          ]))
        .get();
    return rows.map(_writingBuffer).toList();
  }

  WritingBuffer _writingBuffer(WritingDraft r) => WritingBuffer(
      id: r.id,
      novelId: r.novelId,
      chapterId: r.chapterId,
      version: r.version,
      baseRevision: r.baseRevision,
      title: r.title,
      content: r.content,
      committedRevision: r.committedRevision);

  /// Draft CAS never modifies the body. Version zero means a fresh editor.
  Future<WritingBuffer> persistWritingDraft(
          {required String id,
          required String novelId,
          required String chapterId,
          required int expectedVersion,
          required int baseRevision,
          required String title,
          required String content}) =>
      _db.transaction(() async {
        final chapter = await _writingChapter(novelId, chapterId);
        if (id.isEmpty ||
            expectedVersion < 0 ||
            baseRevision < 0 ||
            baseRevision > chapter.revision) {
          throw const WritingDraftConflict();
        }
        final old = await (_db.select(_db.writingDrafts)
              ..where((t) => t.id.equals(id)))
            .getSingleOrNull();
        if (old == null) {
          if (expectedVersion != 0) throw const WritingDraftConflict();
          await _db.into(_db.writingDrafts).insert(
              WritingDraftsCompanion.insert(
                  id: id,
                  novelId: novelId,
                  chapterId: chapterId,
                  version: 1,
                  baseRevision: baseRevision,
                  title: title,
                  content: content,
                  updatedAt: Value(DateTime.now())));
        } else {
          if (old.novelId != novelId ||
              old.chapterId != chapterId ||
              old.version != expectedVersion) {
            throw const WritingDraftConflict();
          }
          final count = await (_db.update(_db.writingDrafts)
                ..where(
                    (t) => t.id.equals(id) & t.version.equals(expectedVersion)))
              .write(WritingDraftsCompanion(
                  version: Value(expectedVersion + 1),
                  baseRevision: Value(baseRevision),
                  title: Value(title),
                  content: Value(content),
                  committedRevision: const Value(null),
                  updatedAt: Value(DateTime.now())));
          if (count != 1) throw const WritingDraftConflict();
        }
        return _writingBuffer(await (_db.select(_db.writingDrafts)
              ..where((t) => t.id.equals(id)))
            .getSingle());
      });

  /// Body CAS and the exact draft version receipt share one SQLite transaction.
  /// A retry of an already committed version returns its receipt without writing.
  Future<int> commitWritingDraft(WritingBuffer buffer) =>
      _db.transaction(() async {
        final chapter = await _writingChapter(buffer.novelId, buffer.chapterId);
        final row = await (_db.select(_db.writingDrafts)
              ..where((t) => t.id.equals(buffer.id)))
            .getSingleOrNull();
        if (row == null ||
            row.version != buffer.version ||
            row.novelId != buffer.novelId ||
            row.chapterId != buffer.chapterId ||
            row.baseRevision != buffer.baseRevision ||
            row.title != buffer.title ||
            row.content != buffer.content) {
          throw const WritingDraftConflict();
        }
        if (row.committedRevision != null) return row.committedRevision!;
        if (chapter.revision != buffer.baseRevision) {
          throw ChapterConflictException(
              chapterId: chapter.id,
              expectedRevision: buffer.baseRevision,
              actualRevision: chapter.revision);
        }
        await saveChapter(
            id: chapter.id,
            expectedRevision: buffer.baseRevision,
            title: buffer.title,
            content: buffer.content);
        final affected = await (_db.update(_db.writingDrafts)
              ..where((t) =>
                  t.id.equals(buffer.id) & t.version.equals(buffer.version)))
            .write(WritingDraftsCompanion(
                committedRevision: Value(buffer.baseRevision + 1)));
        if (affected != 1) throw const WritingDraftConflict();
        return buffer.baseRevision + 1;
      });

  /// An explicit alternative for a conflict. Original buffer remains recoverable.
  Future<String> copyWritingDraftToChapter(WritingBuffer buffer) =>
      _db.transaction(() async {
        await _writingChapter(buffer.novelId, buffer.chapterId);
        final row = await (_db.select(_db.writingDrafts)
              ..where((t) => t.id.equals(buffer.id)))
            .getSingleOrNull();
        if (row == null ||
            row.version != buffer.version ||
            row.novelId != buffer.novelId ||
            row.chapterId != buffer.chapterId ||
            row.title != buffer.title ||
            row.content != buffer.content) {
          throw const WritingDraftConflict();
        }
        return createChapter(
            novelId: buffer.novelId,
            title: '${buffer.title}（恢复副本）',
            content: buffer.content);
      });

  Future<List<Map<String, dynamic>>> writingCharacters(String novelId) async {
    await _assertWritingNovel(novelId);
    final cards = await (_db.select(_db.characterCards)
          ..where((t) => t.novelId.equals(novelId)))
        .get();
    final result = <Map<String, dynamic>>[];
    for (final c in cards) {
      final source = await (_db.select(_db.writingCardSources)
            ..where((t) => t.cardId.equals(c.id)))
          .getSingleOrNull();
      result.add({
        'id': c.id,
        'name': c.name,
        'revision_id': c.currentRevisionId,
        'data': jsonDecode(c.data),
        'source_card_id': source?.sourceCardId,
        'source_revision_id': source?.sourceRevisionId
      });
    }
    return result;
  }

  Future<List<Map<String, dynamic>>> globalWritingSources(
      {bool includeRevisionStatus = false}) async {
    final cards = _db.characterCards;
    final revisions = _db.cardRevisions;
    final rows = await (_db.select(cards).join([
      if (includeRevisionStatus)
        leftOuterJoin(
          revisions,
          revisions.id.equalsExp(cards.currentRevisionId) &
              revisions.cardId.equalsExp(cards.id),
          useColumns: false,
        ),
    ])
          ..addColumns([if (includeRevisionStatus) revisions.sourceStatus])
          ..where(cards.novelId.isNull() & cards.currentRevisionId.isNotNull()))
        .get();
    return rows.map((row) {
      final card = row.readTable(cards);
      return <String, dynamic>{
        'id': card.id,
        'name': card.name,
        'revision_id': card.currentRevisionId,
        'data': jsonDecode(card.data),
        if (includeRevisionStatus)
          'source_status': row.read(revisions.sourceStatus) ?? 'legacy_no_original',
      };
    }).toList();
  }

  Future<String> createWritingCharacter(
          String novelId, Map<String, dynamic> data) =>
      _db.transaction(() async {
        await _assertWritingNovel(novelId);
        return (await createCard(data, novelId: novelId))['id'] as String;
      });

  Future<void> updateWritingCharacter(
          {required String novelId,
          required String cardId,
          required String expectedRevisionId,
          required Map<String, dynamic> patch}) =>
      _db.transaction(() async {
        await _assertWritingNovel(novelId);
        final card = await (_db.select(_db.characterCards)
              ..where((t) => t.id.equals(cardId) & t.novelId.equals(novelId)))
            .getSingleOrNull();
        if (card == null || card.currentRevisionId != expectedRevisionId) {
          throw StateError('角色已变化，请重新打开后比较');
        }
        await updateCard(cardId, patch);
      });

  /// Clone the explicitly chosen immutable global revision, never its mutable head.
  Future<String> referenceWritingCharacter(
          {required String novelId,
          required String sourceCardId,
          required String sourceRevisionId}) =>
      _db.transaction(() async {
        await _assertWritingNovel(novelId);
        final source = await (_db.select(_db.characterCards)
              ..where((t) => t.id.equals(sourceCardId) & t.novelId.isNull()))
            .getSingleOrNull();
        final revision = await (_db.select(_db.cardRevisions)
              ..where((t) =>
                  t.id.equals(sourceRevisionId) &
                  t.cardId.equals(sourceCardId)))
            .getSingleOrNull();
        if (source == null || revision == null) throw StateError('来源角色修订不可用');
        final id = (await _createCard(jsonDecode(revision.data) as Map<String, dynamic>,
            novelId: novelId, sourceBookId: revision.characterBookWorldbookId,
            sourceData: revision.characterBookWorldbookId == null ? null : revision.data))['id'] as String;
        await _db.into(_db.writingCardSources).insert(
            WritingCardSourcesCompanion.insert(
                cardId: id,
                novelId: novelId,
                sourceCardId: sourceCardId,
                sourceRevisionId: sourceRevisionId));
        return id;
      });

  /// Strict new-contract validation is shared by export and transactional restore.
  Future<void> _validateWritingState() async {
    for (final row in await _db.select(_db.deletedChapterSources).get()) {
      await _validateDeletedChapterSource(row);
    }
    for (final row in await _db.select(_db.writingWorkspaces).get()) {
      await _writingChapter(row.novelId, row.chapterId);
    }
    for (final row in await _db.select(_db.writingDrafts).get()) {
      final chapter = await _writingChapter(row.novelId, row.chapterId);
      if (row.id.isEmpty ||
          row.version < 1 ||
          row.baseRevision < 0 ||
          row.baseRevision > chapter.revision ||
          (row.committedRevision != null &&
              (row.committedRevision != row.baseRevision + 1 ||
                  row.committedRevision! > chapter.revision))) {
        throw const FormatException('invalid writing draft revision');
      }
      if (row.committedRevision == chapter.revision &&
          (row.title != chapter.title || row.content != chapter.content)) {
        throw const FormatException(
            'writing receipt does not match current body');
      }
    }
    for (final row in await _db.select(_db.writingCardSources).get()) {
      await _assertWritingNovel(row.novelId);
      final card = await (_db.select(_db.characterCards)
            ..where(
                (t) => t.id.equals(row.cardId) & t.novelId.equals(row.novelId)))
          .getSingleOrNull();
      final revision = await (_db.select(_db.cardRevisions)
            ..where((t) =>
                t.id.equals(row.sourceRevisionId) &
                t.cardId.equals(row.sourceCardId)))
          .getSingleOrNull();
      final source = await (_db.select(_db.characterCards)
            ..where((t) => t.id.equals(row.sourceCardId)))
          .getSingleOrNull();
      if (card == null ||
          revision == null ||
          row.cardId == row.sourceCardId ||
          (source != null && source.novelId != null)) {
        throw const FormatException('invalid writing character source scope');
      }
    }
  }
}
