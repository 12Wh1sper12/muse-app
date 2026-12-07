import '../api.dart';
import '../core/chat/chat_recovery_identity.dart';
import '../core/db/app_database.dart';
import 'observable.dart';

class ChatAuthorNotesAccess {
  final ApiClient api;
  ChatAuthorNotesAccess(this.api);
  Future<String> read(String sid) async =>
      (await api.getAuthorDeskContext(sid))['author_notes']?.toString() ?? '';
  Future<List<String>> write(String sid, String text) =>
      api.saveAuthorNotes(sid, text);
  Future<void> committed() async {}
}

enum AuthorNotesResult { saved, failed, uncertain, stale, notAllowed }

/// One edit buffer, tied to the original Controller's interaction lock.
class ChatAuthorNotes extends ObservableState {
  final AppDatabase db;
  final ApiClient api;
  final String sessionId, lineId;
  final bool Function() ownsWorkspace;
  final Future<void> Function() release;
  final ChatAuthorNotesAccess access;
  bool loading = true, saving = false, closed = false, blocked = false;
  String base = '', draft = '';
  String? identity, novelId, notice;
  List<String> warnings = [];
  bool warningsKnown = true;
  AuthorNotesResult? result;
  Future<void>? _inflight;
  String? _pending;
  List<String>? _pendingWarnings;
  ChatAuthorNotes(
      {required this.db,
      required this.api,
      required this.sessionId,
      required this.lineId,
      required this.ownsWorkspace,
      required this.release,
      ChatAuthorNotesAccess? access})
      : access = access ?? ChatAuthorNotesAccess(api);
  bool get canSave =>
      !loading &&
      !saving &&
      !closed &&
      !blocked &&
      _pending == null &&
      ownsWorkspace();
  bool get dirty => draft.trim() != base;
  Future<void> _scope({bool initialize = false}) async {
    if (closed || !ownsWorkspace()) throw StateError('原会话已失效');
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .getSingle();
    final lines = await api.getStoryLineState(sessionId);
    final current = await ChatRecoveryIdentity(db).formal(sessionId, lineId);
    if (closed ||
        !ownsWorkspace() ||
        lines.currentId != lineId ||
        !lines.lines.any((l) => l.id == lineId) ||
        (!initialize && (identity != current || novelId != row.novelId))) {
      blocked = true;
      throw StateError('会话作用域或绑定已变化');
    }
    if (initialize) {
      identity = current;
      novelId = row.novelId;
    }
  }

  Future<void> load() async {
    if (closed || saving) return;
    loading = true;
    notice = null;
    notifyListeners();
    try {
      await _scope(initialize: identity == null);
      final value = await access.read(sessionId);
      await _scope();
      base = draft = value;
      result = null;
    } catch (_) {
      notice = '作者笔记读取未完成；原数据保留，请取消后重新打开。';
      blocked = true;
    } finally {
      loading = false;
      if (!closed) notifyListeners();
    }
  }

  void edit(String text) {
    if (canSave) {
      draft = text;
      result = null;
      notice = null;
      notifyListeners();
    }
  }

  Future<void> save() {
    if (!canSave || !dirty) return Future.value();
    final operation = _save();
    _inflight = operation;
    return operation;
  }

  Future<void> _save() async {
    saving = true;
    notice = null;
    notifyListeners();
    final desired = draft.trim();
    List<String>? received;
    try {
      await db.transaction(() async {
        await _scope();
        if (await access.read(sessionId) != base) throw const _NotesConflict();
        received = await access.write(sessionId, draft);
        _pendingWarnings = received;
        warnings = List.unmodifiable(received!);
        warningsKnown = true;
        await _scope();
      });
      await access.committed();
      await _scope();
      if (await access.read(sessionId) != desired) throw const _NotesConflict();
      _accept(desired, received, '已保存并重新读取确认。');
    } on _NotesConflict {
      result = AuthorNotesResult.stale;
      blocked = true;
      notice = '笔记已被其他操作修改；编辑缓冲保留，请取消后重新核对。';
    } catch (_) {
      try {
        await _scope();
        final actual = await access.read(sessionId);
        if (actual == desired) {
          _accept(actual, received, '回执异常，已通过重新读取确认保存。');
        } else if (actual == base) {
          result = AuthorNotesResult.failed;
          notice = '未保存本次修改；编辑缓冲保留，可明确重试。';
        } else {
          throw StateError('结果不确定');
        }
      } catch (_) {
        result = AuthorNotesResult.uncertain;
        _pending = desired;
        notice = '保存结果尚未核实；文本保留，请重新读取，不会自动重写。';
      }
    } finally {
      saving = false;
      if (!closed) notifyListeners();
    }
  }

  void _accept(String actual, List<String>? received, String message) {
    base = actual;
    _pending = null;
    result = AuthorNotesResult.saved;
    notice = message;
    warningsKnown = received != null;
    warnings = List.unmodifiable(received ?? const <String>[]);
  }

  Future<void> recheck() async {
    if (closed || saving || _pending == null) return;
    saving = true;
    notifyListeners();
    try {
      await _scope();
      final actual = await access.read(sessionId);
      if (actual == _pending) {
        _accept(actual, _pendingWarnings, '仅重新读取，已确认笔记保存。');
      } else {
        blocked = true;
        result = AuthorNotesResult.stale;
        notice = '实际笔记与本次编辑不同；缓冲保留，请取消后核对。';
      }
    } catch (_) {
      notice = '仍无法核实原会话笔记；保留数据，本次没有写入。';
    } finally {
      saving = false;
      if (!closed) notifyListeners();
    }
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    await _inflight;
    await release();
    super.dispose();
  }
}

class _NotesConflict implements Exception {
  const _NotesConflict();
}
