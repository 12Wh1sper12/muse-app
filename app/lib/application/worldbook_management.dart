import '../api.dart';
import 'observable.dart';

class WorldbookImportOperation {
  final ApiClient api;
  WorldbookImportPreview? _preview;
  Future<String>? _pending;
  String? result;
  bool _submitted = false;
  bool _previewing = false;
  WorldbookImportOperation(this.api);

  WorldbookImportPreview? get preview => _preview;

  Future<WorldbookImportPreview> previewFile(
      List<int> bytes, String fileName) async {
    if (_submitted || _previewing) {
      throw StateError('Import already submitted');
    }
    _previewing = true;
    try {
      return _preview = await api.previewWorldbookImportFile(bytes, fileName);
    } finally {
      _previewing = false;
    }
  }

  Future<String> confirm() {
    if (_previewing) throw StateError('Wait for the preview to finish');
    if (result case final saved?) return Future.value(saved);
    if (_pending case final pending?) return pending;
    final preview = _preview;
    if (preview == null) throw StateError('Preview is required');
    _submitted = true;
    final future = api.confirmWorldbookImport(preview).then((saved) {
      result = saved;
      return saved;
    });
    late final Future<String> operation;
    operation = future.whenComplete(() {
      if (identical(_pending, operation)) _pending = null;
    });
    return _pending = operation;
  }
}

// The adapter is also the fault-injection seam for tests. Production delegates
// exclusively to the existing scoped management and W1 copy boundaries.
class WorldbookManagementAccess {
  final ApiClient api;
  WorldbookManagementAccess(this.api);
  Future<List<ManagedWorldbookSummary>> inspect(
          WorldbookManagementScope scope) =>
      api.inspectManagedWorldbooks(scope);
  Future<ManagedWorldbookSummary?> summary(
          WorldbookManagementScope scope, String id) =>
      api.getManagedWorldbookSummary(scope: scope, bookId: id);
  Future<List<Map<String, dynamic>>> novels() => api.listNovels();
  Future<String> create(WorldbookManagementScope scope, String name,
          String description, String mode) =>
      api.createManagedWorldbook(
          scope: scope, name: name, description: description, loadMode: mode);
  Future<String> copy(String novelId, String sourceId) =>
      api.copyGlobalWorldbookToNovel(novelId: novelId, sourceId: sourceId);
  Future<ManagedWorldbookDeleteResult> delete(
          WorldbookManagementScope scope, ManagedWorldbookSummary confirmed) =>
      api.deleteManagedWorldbook(
          scope: scope,
          bookId: confirmed.id,
          expectedBookToken: confirmed.deletionToken);
}

enum WorldbookWriteStatus { success, rejected, uncertain, notSubmitted }

class WorldbookWriteReceipt {
  final WorldbookWriteStatus status;
  final String? id;
  final ManagedWorldbookDeleteResult? deletion;
  const WorldbookWriteReceipt(this.status, {this.id, this.deletion});
}

class WorldbookManagementController extends ObservableState {
  final WorldbookManagementScope scope;
  final String? novelName;
  final WorldbookManagementAccess access;
  WorldbookManagementController(
      {required this.scope, required this.access, this.novelName});

  List<ManagedWorldbookSummary>? _books;
  List<ManagedWorldbookSummary>? get books => _books;
  String query = '';
  String? readError, notice, lastReturnedId;
  bool loading = false, busy = false, scopeInvalid = false;
  bool _disposed = false;
  int _readEpoch = 0;
  bool get canWrite => !_disposed && !busy && !scopeInvalid && _books != null;
  String get owner => scope.novelId == null
      ? '全局资料库原件'
      : '小说私有 · ${novelName ?? scope.novelId}';
  List<ManagedWorldbookSummary> get visible {
    final q = query.trim().toLowerCase();
    return (_books ?? const <ManagedWorldbookSummary>[])
        .where((b) => b.name.toLowerCase().contains(q))
        .toList();
  }

  void search(String value) {
    if (_disposed) return;
    query = value;
    notifyListeners();
  }

  Future<void> refresh() async {
    if (_disposed || busy || scopeInvalid) return;
    final epoch = ++_readEpoch;
    loading = true;
    readError = null;
    notifyListeners();
    try {
      final result = await access.inspect(scope);
      if (_disposed || epoch != _readEpoch) return;
      _books = List.unmodifiable([...result]..sort((a, b) {
          final name = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          return name == 0 ? a.id.compareTo(b.id) : name;
        }));
    } on WorldbookManagementScopeException {
      if (_disposed || epoch != _readEpoch) return;
      scopeInvalid = true;
      readError = '当前小说已失效或归属不合法。请返回作品重新打开，不能继续写入。';
    } catch (_) {
      if (_disposed || epoch != _readEpoch) return;
      readError = _books == null ? '世界书列表读取失败，请重试。' : '刷新失败，仍显示上次读取的列表。请重试刷新。';
    } finally {
      if (!_disposed && epoch == _readEpoch) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<ManagedWorldbookSummary?> inspectDetail(String id) async {
    if (_disposed || scopeInvalid) return null;
    try {
      return await access.summary(scope, id);
    } on WorldbookManagementScopeException {
      if (!_disposed) {
        scopeInvalid = true;
        readError = '当前小说已失效，不能继续写入。请返回作品。';
        notifyListeners();
      }
      rethrow;
    }
  }

  bool _begin() {
    if (!canWrite) return false;
    busy = true;
    loading = false;
    ++_readEpoch; // A pre-write read cannot overwrite the post-write facts.
    notice = null;
    lastReturnedId = null;
    notifyListeners();
    return true;
  }

  Future<void> _finish(String message) async {
    if (_disposed) return;
    busy = false;
    notice = message;
    notifyListeners();
    await refresh();
    if (!_disposed && readError != null && !scopeInvalid) {
      notice = '$message\n列表刷新失败；请只刷新列表，不要重复提交。';
      notifyListeners();
    }
  }

  Future<WorldbookWriteReceipt> create(
      String name, String description, String mode) async {
    if (name.trim().isEmpty || !const ['auto', 'resident'].contains(mode)) {
      if (!_disposed) {
        notice = '请填写合法名称并选择加载模式。';
        notifyListeners();
      }
      return const WorldbookWriteReceipt(WorldbookWriteStatus.notSubmitted);
    }
    return _insert(() => access.create(scope, name, description, mode), '新建');
  }

  Future<WorldbookWriteReceipt> copy(
      ManagedWorldbookSummary source, String targetNovelId) async {
    if (source.novelId != null ||
        source.issues.isNotEmpty ||
        (scope.novelId != null && scope.novelId != targetNovelId)) {
      return const WorldbookWriteReceipt(WorldbookWriteStatus.notSubmitted);
    }
    // Read-only validation before the non-idempotent boundary. The copy API
    // validates the target again in its transaction.
    return _insert(() async {
      await access.inspect(WorldbookManagementScope.novel(targetNovelId));
      return access.copy(targetNovelId, source.id);
    }, '复制');
  }

  Future<WorldbookWriteReceipt> _insert(
      Future<String> Function() write, String verb) async {
    if (!_begin()) {
      return const WorldbookWriteReceipt(WorldbookWriteStatus.notSubmitted);
    }
    String id;
    try {
      id = await write();
    } on WorldbookManagementScopeException {
      if (!_disposed && scope.novelId != null) scopeInvalid = true;
      await _finish('$verb未提交：目标小说已失效，请重新打开作品。');
      return const WorldbookWriteReceipt(WorldbookWriteStatus.rejected);
    } on FormatException {
      await _finish('$verb被拒绝：名称、加载模式或原件数据不合法。请检查资料。');
      return const WorldbookWriteReceipt(WorldbookWriteStatus.rejected);
    } catch (_) {
      // No returned ID means we cannot identify the result by name, even if a
      // read subsequently finds an apparently identical row. Never retry here.
      await _finish('$verb结果不明，未取得新 ID。已尝试只读核实列表；'
          '同名不能证明本次成功，请检查资料，不要直接重试。');
      return const WorldbookWriteReceipt(WorldbookWriteStatus.uncertain);
    }
    if (!_disposed) lastReturnedId = id;
    await _finish('$verb成功 · 新 ID：$id');
    return WorldbookWriteReceipt(WorldbookWriteStatus.success, id: id);
  }

  Future<WorldbookWriteReceipt> delete(
      ManagedWorldbookSummary confirmed) async {
    if (confirmed.novelId != scope.novelId || !_begin()) {
      return const WorldbookWriteReceipt(WorldbookWriteStatus.notSubmitted);
    }
    ManagedWorldbookDeleteResult result;
    try {
      result = await access.delete(scope, confirmed);
    } catch (_) {
      result = ManagedWorldbookDeleteResult.uncertain;
    }
    if (!_disposed && result == ManagedWorldbookDeleteResult.scopeInvalid) {
      scopeInvalid = true;
    }
    final message = switch (result) {
      ManagedWorldbookDeleteResult.deleted => '删除成功 · ID：${confirmed.id}',
      ManagedWorldbookDeleteResult.alreadyMissing => '对象已经不存在，请刷新查看。',
      ManagedWorldbookDeleteResult.changed => '数据已变化，本次未删除。请重新读取详情，再确认删除。',
      ManagedWorldbookDeleteResult.protected =>
        '仍被引用，不能删除。会话挂载、角色绑定及历史引用均未被清理。',
      ManagedWorldbookDeleteResult.scopeInvalid => '当前小说或归属不合法，不能删除。请返回重新打开。',
      ManagedWorldbookDeleteResult.unverified => '数据状态不能安全核实，未删除。请保留原资料。',
      ManagedWorldbookDeleteResult.uncertain =>
        '删除结果不确定。已尝试只读核实列表，请核对 ID；不会自动重删。',
    };
    await _finish(message);
    return WorldbookWriteReceipt(
        result == ManagedWorldbookDeleteResult.deleted ||
                result == ManagedWorldbookDeleteResult.alreadyMissing
            ? WorldbookWriteStatus.success
            : result == ManagedWorldbookDeleteResult.uncertain
                ? WorldbookWriteStatus.uncertain
                : WorldbookWriteStatus.rejected,
        id: confirmed.id,
        deletion: result);
  }

  @override
  void dispose() {
    _disposed = true;
    ++_readEpoch;
    super.dispose();
  }
}
