library;

/// Stable editor identity and monotonically increasing buffer version.
class WritingBuffer {
  const WritingBuffer(
      {required this.id,
      required this.novelId,
      required this.chapterId,
      required this.version,
      required this.baseRevision,
      required this.title,
      required this.content,
      this.committedRevision});
  final String id, novelId, chapterId, title, content;
  final int version, baseRevision;
  final int? committedRevision;
}

class WritingDraftConflict implements Exception {
  const WritingDraftConflict();
  @override
  String toString() => '草稿版本已变化，输入仍保留';
}

class WritingTargetMissing implements Exception {
  const WritingTargetMissing();
  @override
  String toString() => '作品或章节已删除，不能保存到原位置';
}
