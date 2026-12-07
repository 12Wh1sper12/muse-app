// ApiClient 手稿章节领域（写作面 W1/W2/W3）：
//   - 章节 CRUD（卷分组排序、乐观锁保存、删除）
//   - creatorBrief 创作宪法读写（存 scenarios.data JSON，W3 改稿注入用）
//
// 改动原因：WB2 落地 WB1 的 manuscript_chapters 表访问层。乐观锁语义对齐
// denova revision_conflict：保存必须携带读时的 revision，冲突抛
// ChapterConflictException 由 UI 提示刷新，杜绝静默覆盖。
part of '../api.dart';

extension ApiManuscript on ApiClient {
  // ─── 章节 CRUD ────────────────────────────────────────────────────────────

  /// 列出某小说的全部章节，按 (volume, sort) 排序（分组展示的前置口径）。
  Future<List<Map<String, dynamic>>> listChapters(String novelId) async {
    final rows = await (_db.select(_db.manuscriptChapters)
          ..where((t) => t.novelId.equals(novelId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.volume),
            (t) => OrderingTerm.asc(t.sort),
          ]))
        .get();
    return rows.map(_chapterMap).toList();
  }

  Future<List<NovelChapterListItem>> listChapterMetadata(String novelId) => _db
      .customSelect(
        'SELECT id, novel_id, volume, title, confirmed, revision, sort, '
        'created_at, updated_at FROM manuscript_chapters '
        'WHERE novel_id = ? ORDER BY volume, sort',
        variables: [Variable.withString(novelId)],
        readsFrom: {_db.manuscriptChapters},
      )
      .map((row) => NovelChapterListItem(
            id: row.read<String>('id'),
            novelId: row.read<String>('novel_id'),
            volume: row.read<String>('volume'),
            title: row.read<String>('title'),
            confirmed: row.read<bool>('confirmed'),
            revision: row.read<int>('revision'),
            sort: row.read<int>('sort'),
            createdAt: row.read<DateTime>('created_at'),
            updatedAt: row.read<DateTime>('updated_at'),
          ))
      .get();

  /// 单章详情；不存在返回 null。
  Future<Map<String, dynamic>?> getChapter(String id) async {
    final row = await (_db.select(_db.manuscriptChapters)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    return row == null ? null : _chapterMap(row);
  }

  /// 新建章节，返回 id。sort 自动取该卷末尾 +1（追加语义）。
  Future<String> createChapter({
    required String novelId,
    String volume = '',
    required String title,
    String content = '',
  }) =>
      _db.transaction(() async {
        await _assertWritingNovel(novelId);
        final cid = newId();
        await _db.into(_db.manuscriptChapters).insert(
              ManuscriptChaptersCompanion.insert(
                id: cid,
                novelId: novelId,
                title: title,
                volume: Value(volume),
                content: Value(content),
                sort: Value(await _nextSort(novelId, volume)),
              ),
            );
        return cid;
      });

  /// 保存章节（乐观锁）：[expectedRevision] 必须等于当前行 revision，
  /// 成功后 revision+1 并刷新 updatedAt；传 [volume] 换卷时章节落到目标卷末尾。
  /// 影响行数为 0 抛 [ChapterConflictException]（章节不存在则抛普通异常）。
  Future<void> saveChapter({
    required String id,
    required int expectedRevision,
    String? title,
    String? content,
    String? volume,
    String? summary,
    bool? confirmed,
  }) async {
    // 换卷时 sort 重算到目标卷末尾，避免旧 sort 插进目标卷中间。
    int? newSort;
    if (volume != null) {
      final row = await (_db.select(_db.manuscriptChapters)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (row == null) throw Exception('章节不存在');
      if (row.volume != volume) {
        newSort = await _nextSort(row.novelId, volume);
      }
    }
    final affected = await (_db.update(_db.manuscriptChapters)
          ..where((t) => t.id.equals(id) & t.revision.equals(expectedRevision)))
        .write(ManuscriptChaptersCompanion(
      title: title != null ? Value(title) : const Value.absent(),
      content: content != null ? Value(content) : const Value.absent(),
      volume: volume != null ? Value(volume) : const Value.absent(),
      summary: summary != null ? Value(summary) : const Value.absent(),
      confirmed: confirmed != null ? Value(confirmed) : const Value.absent(),
      sort: newSort != null ? Value(newSort) : const Value.absent(),
      revision: Value(expectedRevision + 1),
      updatedAt: Value(DateTime.now()),
    ));
    if (affected == 0) {
      final row = await (_db.select(_db.manuscriptChapters)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (row == null) throw Exception('章节不存在');
      throw ChapterConflictException(
        chapterId: id,
        expectedRevision: expectedRevision,
        actualRevision: row.revision,
      );
    }
  }

  /// 删除章节。
  Future<void> deleteChapter(String id) async {
    await _db.transaction(() async {
      final chapter = await (_db.select(_db.manuscriptChapters)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (chapter == null) return; // Same deletion can safely be retried.
      // Drift stores DateTime at second precision by default.
      final deletedAt = DateTime.fromMillisecondsSinceEpoch(
          DateTime.now().millisecondsSinceEpoch ~/ 1000 * 1000,
          isUtc: true);
      // Archive before any cleanup; every statement belongs to this transaction.
      await _db.into(_db.deletedChapterSources).insert(
          DeletedChapterSourcesCompanion.insert(
              id: id,
              novelId: chapter.novelId,
              revision: chapter.revision,
              title: chapter.title,
              content: chapter.content,
              summary: chapter.summary,
              fingerprint: _deletedChapterFingerprint(
                  id,
                  chapter.novelId,
                  chapter.revision,
                  chapter.title,
                  chapter.content,
                  chapter.summary,
                  deletedAt),
              deletedAt: deletedAt));
      await (_db.delete(_db.writingDrafts)
            ..where((t) => t.chapterId.equals(id)))
          .go();
      await (_db.delete(_db.writingWorkspaces)
            ..where((t) => t.chapterId.equals(id)))
          .go();
      await (_db.delete(_db.manuscriptChapters)..where((t) => t.id.equals(id)))
          .go();
    });
  }

  // ─── creatorBrief 创作宪法（W3 改稿注入）──────────────────────────────────

  /// 读取小说的 creatorBrief（创作宪法，存 scenarios.data JSON 的
  /// creatorBrief 键）；缺失返回 ''。
  Future<String> getCreatorBrief(String novelId) async {
    final row = await (_db.select(_db.scenarios)
          ..where((t) => t.id.equals(novelId)))
        .getSingleOrNull();
    if (row == null) return '';
    final data = jsonDecode(row.data) as Map<String, dynamic>;
    return data['creatorBrief']?.toString() ?? '';
  }

  /// 写入 creatorBrief（读-改-写 data JSON，不触碰其他键）。
  Future<void> saveCreatorBrief(String novelId, String brief) async {
    final row = await (_db.select(_db.scenarios)
          ..where((t) => t.id.equals(novelId)))
        .getSingleOrNull();
    if (row == null) throw Exception('小说不存在');
    final data = jsonDecode(row.data) as Map<String, dynamic>;
    data['creatorBrief'] = brief;
    await (_db.update(_db.scenarios)..where((t) => t.id.equals(novelId)))
        .write(ScenariosCompanion(data: Value(jsonEncode(data))));
  }

  // ─── 内部 ────────────────────────────────────────────────────────────────

  /// 卷内下一个 sort（当前 max+1；空卷为 0）。
  Future<int> _nextSort(String novelId, String volume) async {
    final rows = await (_db.select(_db.manuscriptChapters)
          ..where((t) => t.novelId.equals(novelId) & t.volume.equals(volume)))
        .get();
    var max = -1;
    for (final r in rows) {
      if (r.sort > max) max = r.sort;
    }
    return max + 1;
  }

  Map<String, dynamic> _chapterMap(ManuscriptChapter r) => {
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
      };
}
