import 'dart:async';
import 'observable.dart';
import '../api.dart';
import '../core/manuscript.dart';
import '../core/util.dart';
import '../core/writing.dart';

enum WritingFlushOutcome {
  committed,
  draftOnlyConflict,
  draftOnlyBodyFailed,
  draftUnsaved,
  notLoaded,
}

/// An editor owns its queue and draft ID. Every queued operation captures text;
/// completions acknowledge only that input sequence, never a newer buffer.
class WritingController extends ObservableState {
  WritingController(
      {required this.api,
      required this.novelId,
      required this.chapterId,
      this.debounce = const Duration(milliseconds: 800)})
      : draftId = newId();
  final ApiClient api;
  final String novelId, chapterId, draftId;
  final Duration debounce;
  String title = '', content = '';
  int revision = 0;
  bool loading = true, saving = false, conflict = false;
  String? _saveError, openingError;
  String? get error => _saveError ?? openingError;
  Map<String, dynamic>? remote;
  List<WritingBuffer> recoverable = [];
  WritingBuffer? persisted;
  int _input = 0, _durable = 0, _committed = 0, _draftVersion = 0;
  bool _disposed = false;
  bool _hydrated = false;
  Future<void>? _loadFuture;
  Timer? _timer;
  Future<void> _tail = Future.value();
  bool get durable => _durable == _input;
  bool get hasInput => _input > 0;
  bool get hasLoadedBody => _hydrated;
  bool get bodySaved => _hydrated && _committed == _input && !conflict;
  String get status => loading
      ? '正在打开正文…'
      : !_hydrated
          ? '正文尚未打开'
          : !durable
              ? '尚未保存草稿'
              : conflict
                  ? '草稿已保存 · 正文存在冲突'
                  : bodySaved
                      ? '正文已保存'
                      : saving
                          ? '草稿已保存 · 正文保存中…'
                          : '草稿已保存 · 正文未保存';

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.catchError((Object _) {});
    return next;
  }

  Future<void> load() =>
      _loadFuture ??= _load().whenComplete(() => _loadFuture = null);

  Future<void> _load() async {
    loading = true;
    openingError = null;
    _emit();
    try {
      // Once hydrated, retry only the unfinished metadata write. Re-reading
      // chapter/drafts here would overwrite input accepted after that failure.
      if (!_hydrated) {
        final row = await api.getWritingChapter(novelId, chapterId);
        final drafts = await api.writingDrafts(novelId, chapterId);
        recoverable = drafts;
        title = row['title'] as String;
        content = row['content'] as String;
        revision = row['revision'] as int;
        remote = row;
        _hydrated = true;
        if (drafts.isNotEmpty && drafts.first.baseRevision == revision) {
          final draft = drafts.first;
          title = draft.title;
          content = draft.content;
          revision = draft.baseRevision;
          conflict = revision != row['revision'];
          _input++;
          await _queuePersist(_input, title, content);
        }
      }
      await api.rememberWritingChapter(novelId, chapterId);
    } catch (_) {
      openingError = '章节打开失败，内容仍保留。请重试。';
    }
    loading = false;
    _emit();
  }

  /// Retry the operation responsible for the displayed error. Saving may
  /// succeed independently while a failed opening metadata write remains due.
  Future<void> retry() async {
    if (_saveError != null) {
      await flush();
    } else if (openingError != null) {
      await load();
    } else {
      await flush();
    }
  }

  void edit(String nextTitle, String nextContent) {
    title = nextTitle;
    content = nextContent;
    final input = ++_input;
    _timer?.cancel();
    _queuePersist(input, title, content);
    _timer = Timer(debounce, flush);
    _emit();
  }

  Future<void> _queuePersist(int input, String title, String content) =>
      _enqueue(() async {
        try {
          final saved = await api.persistWritingDraft(
              id: draftId,
              novelId: novelId,
              chapterId: chapterId,
              expectedVersion: _draftVersion,
              baseRevision: revision,
              title: title,
              content: content);
          _draftVersion = saved.version;
          persisted = saved;
          _durable = input;
          _saveError = null;
        } catch (_) {
          _saveError = '草稿尚未保存，请留在本页重试。输入仍保留。';
        }
        _emit();
      });

  /// Returns whether the current input is durable, even if body CAS failed.
  Future<bool> flush() async {
    await flushDetailed();
    return durable;
  }

  Future<WritingFlushOutcome> flushDetailed() async {
    _timer?.cancel();
    await _tail;
    if (!durable) await _queuePersist(_input, title, content);
    await _enqueue(() async {
      if (!durable || bodySaved || conflict || persisted == null) return;
      final input = _durable;
      final buffer = persisted!;
      saving = true;
      _emit();
      try {
        revision = await api.commitWritingDraft(buffer);
        _committed = input;
        _saveError = null;
      } on ChapterConflictException {
        conflict = true;
        _saveError = '正文已被其他入口修改。草稿已保留，请对照恢复。';
        await refreshRemote();
      } catch (_) {
        _saveError = '正文保存失败，已落盘草稿仍保留。请重试。';
      }
      saving = false;
      _emit();
    });
    await _tail;
    if (!hasLoadedBody) return WritingFlushOutcome.notLoaded;
    if (!durable) return WritingFlushOutcome.draftUnsaved;
    if (conflict) return WritingFlushOutcome.draftOnlyConflict;
    if (bodySaved) return WritingFlushOutcome.committed;
    return WritingFlushOutcome.draftOnlyBodyFailed;
  }

  Future<void> refreshRemote() async {
    try {
      remote = await api.getWritingChapter(novelId, chapterId);
    } catch (_) {
      remote = null;
      _saveError = '原章节已不可用，草稿仍保留。';
    }
    _emit();
  }

  /// Called only after the UI displays and confirms this exact remote revision.
  Future<void> saveAfterComparison(int comparedRevision) async {
    await _tail;
    revision = comparedRevision;
    conflict = false;
    _input++;
    await _queuePersist(_input, title, content);
    await flush();
  }

  Future<String?> saveAsChapter() async {
    await flush();
    if (!durable || persisted == null) return null;
    try {
      return await api.copyWritingDraftToChapter(persisted!);
    } catch (_) {
      _saveError = '另存章节失败，草稿仍保留。请重试。';
      _emit();
      return null;
    }
  }

  Future<void> restore(WritingBuffer buffer) async {
    if (buffer.novelId != novelId || buffer.chapterId != chapterId) {
      throw const WritingDraftConflict();
    }
    await flush();
    if (!durable) return;
    title = buffer.title;
    content = buffer.content;
    revision = buffer.baseRevision;
    await refreshRemote();
    conflict = remote == null || remote!['revision'] != revision;
    _input++;
    await _queuePersist(_input, title, content);
    _emit();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _disposed = true;
    super.dispose();
  }
}
