import 'dart:async';
import 'dart:convert';
import '../api.dart';
import 'observable.dart';

enum EntryEditorState {
  loading,
  clean,
  dirty,
  saving,
  savedAndRefreshing,
  conflict,
  uncertain,
  savedButChangedAgain,
  missing,
  scopeInvalid,
  malformed,
  unsupported,
  databaseFailure,
}

String entryStateMessage(EntryEditorState state) => switch (state) {
      EntryEditorState.loading => '正在读取…',
      EntryEditorState.clean => '已保存',
      EntryEditorState.dirty => '尚有未保存的修改',
      EntryEditorState.saving => '正在保存…',
      EntryEditorState.savedAndRefreshing => '已保存，尚待重新读取确认；请勿重复保存。',
      EntryEditorState.conflict => '资料已有其他修改。草稿已保留，请查看最新资料或明确放弃草稿后重载。',
      EntryEditorState.uncertain => '保存结果待核实。请先核实，不能重复提交。',
      EntryEditorState.savedButChangedAgain => '本次已保存，但资料随后又有修改。草稿已保留。',
      EntryEditorState.missing => '这本世界书或条目已不存在。',
      EntryEditorState.scopeInvalid => '当前作品或资料归属已失效，请返回作品。',
      EntryEditorState.malformed => '资料格式存在歧义或损坏，仅可查看；原件已保留。',
      EntryEditorState.unsupported => '资料包含无法安全编辑的类型，仅可查看。',
      EntryEditorState.databaseFailure => '未能完成读取或保存。草稿已保留，请检查后重载。',
    };

EntryEditorState _stateFor(WorldbookEntryStatus s) => switch (s) {
      WorldbookEntryStatus.conflict => EntryEditorState.conflict,
      WorldbookEntryStatus.uncertain => EntryEditorState.uncertain,
      WorldbookEntryStatus.missing ||
      WorldbookEntryStatus.entryInvalid =>
        EntryEditorState.missing,
      WorldbookEntryStatus.scopeInvalid => EntryEditorState.scopeInvalid,
      WorldbookEntryStatus.malformed ||
      WorldbookEntryStatus.ambiguous =>
        EntryEditorState.malformed,
      WorldbookEntryStatus.unsupported ||
      WorldbookEntryStatus.invalidPatch =>
        EntryEditorState.unsupported,
      _ => EntryEditorState.databaseFailure,
    };

// Fault injection seam. Production uses only the accepted B3-2 boundary.
class EntryEditingAccess {
  final ApiClient api;
  EntryEditingAccess(this.api);
  Future<WorldbookEntryDocument> inspect(
          WorldbookManagementScope scope, String id) =>
      api.inspectManagedWorldbookEntries(scope: scope, bookId: id);
  WorldbookEntryAttempt prepare(WorldbookEntryDocument base, String intent,
          WorldbookEntryMutation mutation) =>
      api.prepareWorldbookEntryEdit(
          base: base, intentId: intent, mutation: mutation);
  Future<WorldbookEntryReceipt> commit(WorldbookEntryAttempt attempt) =>
      api.commitWorldbookEntryEdit(attempt);
  Future<WorldbookEntryReconciliation> reconcile(
          WorldbookEntryAttempt attempt) =>
      api.reconcileWorldbookEntryEdit(attempt);
}

// Shared by every route for one API instance + trusted scope + real book ID.
// A lock plus stale-base rejection serializes writes; it never rebases a draft.
class EntryBookController extends ObservableState {
  static final _registries = Expando<Map<String, EntryBookController>>();
  static int _intent = 0;
  static EntryBookController acquire(
      ApiClient api, WorldbookManagementScope scope, String bookId,
      {EntryEditingAccess? access}) {
    final registry = _registries[api] ??= {};
    final key = jsonEncode([scope.novelId, bookId]);
    final book = registry.putIfAbsent(
        key,
        () => EntryBookController(
            scope: scope,
            bookId: bookId,
            access: access ?? EntryEditingAccess(api)));
    book._references++;
    return book;
  }

  final WorldbookManagementScope scope;
  final String bookId;
  final EntryEditingAccess access;
  EntryBookController(
      {required this.scope, required this.bookId, required this.access});
  WorldbookEntryDocument? document, latestPreview;
  WorldbookEntryAttempt? attempt;
  WorldbookEntryReceipt? receipt;
  WorldbookEntryReconcileState? reconciliation;
  EntryEditorState state = EntryEditorState.loading;
  Future<void>? _flight;
  bool _closed = false;
  int _epoch = 0, _references = 0;
  bool get busy => _flight != null;
  bool get writable =>
      !_closed &&
      !busy &&
      document?.editable == true &&
      (state == EntryEditorState.clean || state == EntryEditorState.dirty);
  Future<void> waitIdle() async {
    await _flight;
  }

  void release() {
    if (--_references > 0) return;
    if (busy) {
      _flight!.whenComplete(() {
        if (_references == 0) _retire();
      });
    } else {
      _retire();
    }
  }

  void _retire() {
    final registry = _registries[access.api];
    final key = jsonEncode([scope.novelId, bookId]);
    if (identical(registry?[key], this)) registry?.remove(key);
    dispose();
  }

  Future<void> load() async {
    if (_closed || busy) return;
    final epoch = ++_epoch;
    state = EntryEditorState.loading;
    notifyListeners();
    try {
      final next = await access.inspect(scope, bookId);
      if (_closed || epoch != _epoch) return;
      document = next;
      state = next.editable ? EntryEditorState.clean : _stateFor(next.issue!);
      attempt = null;
      receipt = null;
      reconciliation = null;
    } on WorldbookEntryEditException catch (e) {
      if (!_closed && epoch == _epoch) state = _stateFor(e.status);
    } catch (_) {
      if (!_closed && epoch == _epoch) state = EntryEditorState.databaseFailure;
    }
    if (!_closed && epoch == _epoch) notifyListeners();
  }

  Future<WorldbookEntryReceipt?> write(
      WorldbookEntryDocument base, WorldbookEntryMutation mutation) async {
    if (_closed) return null;
    await waitIdle();
    if (_closed || !writable) return null;
    if (document!.token != base.token) {
      state = EntryEditorState.conflict;
      notifyListeners();
      return null;
    }
    ++_epoch; // Invalidate pre-write readbacks.
    try {
      attempt = access.prepare(
          base,
          'entry-session-${DateTime.now().microsecondsSinceEpoch}-${++_intent}',
          mutation);
    } on WorldbookEntryEditException catch (e) {
      state = _stateFor(e.status);
      notifyListeners();
      return null;
    } catch (_) {
      state = EntryEditorState.databaseFailure;
      notifyListeners();
      return null;
    }
    final done = Completer<void>();
    _flight = done.future;
    state = EntryEditorState.saving;
    notifyListeners();
    WorldbookEntryReceipt result;
    try {
      result = await access.commit(attempt!);
    } catch (_) {
      result = const WorldbookEntryReceipt(WorldbookEntryStatus.uncertain);
    }
    if (!_closed) {
      receipt = result;
      if (result.succeeded && result.committed != null) {
        if (result.refreshFailed || result.latest == null) {
          document = result.committed;
          state = EntryEditorState.savedAndRefreshing;
        } else if (result.latest!.token == result.committed!.token) {
          document = result.latest;
          state = EntryEditorState.clean;
        } else {
          latestPreview = result.latest;
          state = EntryEditorState.savedButChangedAgain;
        }
      } else {
        state = _stateFor(result.status);
      }
    }
    _flight = null;
    done.complete();
    if (!_closed) notifyListeners();
    return result;
  }

  // Read only. No result of reconciliation is permission to replay an attempt.
  Future<void> verify() async {
    if (_closed || busy || attempt == null) return;
    final epoch = ++_epoch;
    try {
      if (state == EntryEditorState.uncertain) {
        final result = await access.reconcile(attempt!);
        if (_closed || epoch != _epoch) return;
        reconciliation = result.state;
        latestPreview = result.current;
      } else if (state == EntryEditorState.savedAndRefreshing) {
        final next = await access.inspect(scope, bookId);
        if (_closed || epoch != _epoch) return;
        latestPreview = next;
        if (next.token == receipt?.committed?.token) {
          document = next;
          state = EntryEditorState.clean;
        } else {
          state = EntryEditorState.savedButChangedAgain;
        }
      }
    } catch (_) {/* Retain the original blocked state and known receipt. */}
    if (!_closed) notifyListeners();
  }

  Future<WorldbookEntryDocument?> preview() async {
    try {
      return await access.inspect(scope, bookId);
    } catch (_) {
      return null;
    }
  }

  Future<void> managementWrite(Future<bool?> Function() action) async {
    await waitIdle();
    if (_closed || busy) return;
    ++_epoch;
    attempt = null;
    receipt = null;
    reconciliation = null;
    final done = Completer<void>();
    _flight = done.future;
    state = EntryEditorState.saving;
    notifyListeners();
    try {
      final removed = await action();
      if (!_closed) {
        state = removed == true
            ? EntryEditorState.missing
            : removed == null
                ? EntryEditorState.uncertain
                : EntryEditorState.conflict;
      }
    } catch (_) {
      if (!_closed) state = EntryEditorState.uncertain;
    }
    _flight = null;
    done.complete();
    if (!_closed) notifyListeners();
  }

  Future<void> setEnabled(int index, bool value) async {
    final base = document;
    if (!writable || base == null) return;
    await write(base,
        WorldbookEntryMutation.patch(base.entry(index), {'enabled': value}));
  }

  @override
  void dispose() {
    _closed = true;
    ++_epoch;
    super.dispose();
  }
}

const entryAliases = <String, List<String>>{
  'comment': ['comment'],
  'keys': ['keys', 'key'],
  'secondary_keys': ['secondary_keys', 'keysecondary'],
  'selectiveLogic': ['selectiveLogic', 'selective_logic'],
  'order': ['order', 'insertion_order'],
};
const entryFields = [
  'name',
  'comment',
  'content',
  'constant',
  'keys',
  'enabled',
  'secondary_keys',
  'selective',
  'selectiveLogic',
  'probability',
  'scan_depth',
  'match_mode',
  'order',
  'sticky',
  'cooldown',
  'delay',
  'group',
  'groupOverride',
  'groupWeight',
  'ignoreBudget'
];
bool _same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

class EntryEditorController extends ObservableState {
  final EntryBookController book;
  final Duration debounce;
  late WorldbookEntryDocument base;
  int? index;
  EntryEditorController(this.book,
      {this.index, this.debounce = const Duration(milliseconds: 550)}) {
    base = book.document!;
    _initialize();
    book.addListener(_bookChanged);
  }
  final Map<String, String> fields = {}, errors = {};
  final Map<String, String> pendingTags = {};
  // Session-only display authority; never part of typed draft/history or patches.
  final Map<String, String> _invalidNumericInputs = {};
  Map<String, String> get invalidNumericInputs =>
      Map.unmodifiable(_invalidNumericInputs);
  static const _numericFields = {
    'probability',
    'scan_depth',
    'order',
    'sticky',
    'cooldown',
    'delay',
    'groupWeight',
  };
  String numericInputText(String key, {required num defaultValue}) =>
      _invalidNumericInputs.containsKey(key)
          ? _invalidNumericInputs[key]!
          : '${value(key) ?? defaultValue}';

  void setInvalidNumericInput(String key, String rawText, String message,
      {bool composing = false}) {
    if (!acceptsInput || !_numericFields.contains(key)) return;
    _invalidNumericInputs[key] = rawText;
    errors[key] = message;
    if (composing) {
      _composing.add(key);
    } else {
      _composing.remove(key);
    }
    _timer?.cancel();
    notifyListeners();
  }

  int inputRevision = 0, draftRevision = 0;
  // Display-buffer synchronization is independent of accepted edit/history versions.
  int bufferRevision = 0;
  final Map<String, int> _fieldVersions = {};
  // Rejected edits never enter draft or an API patch; they do not block other
  // fields. Pending tag text remains visible until corrected or discarded.
  final Map<String, String> rejectedChanges = {};
  bool _leaveFrozen = false;
  bool get inputFrozen => _leaveFrozen;
  bool get debouncePending => _timer?.isActive == true;
  bool get acceptsInput =>
      !_closed &&
      !_deleting &&
      !_leaveFrozen &&
      base.editable &&
      (!blocked ||
          const {
            EntryEditorState.databaseFailure,
            EntryEditorState.conflict,
            EntryEditorState.uncertain,
            EntryEditorState.savedAndRefreshing,
            EntryEditorState.savedButChangedAgain,
          }.contains(book.state));
  bool get libraryResident =>
      base.loadMode == 'resident' ||
      (index != null && base.value(index!, 'library_resident') == true);
  bool _scans(Map<String, Object?> values) =>
      !libraryResident && values['constant'] != true;
  bool get keywordMatching => _scans(draft);
  void beginLeave() {
    if (_closed) return;
    _leaveFrozen = true;
    _timer?.cancel();
    notifyListeners();
  }

  void cancelLeave() {
    if (_closed) return;
    if (!_leaveFrozen) return;
    // One notification publishes the resync token with the enabled state. Input
    // widgets synchronize in didUpdateWidget before building enabled children.
    bufferRevision++;
    _leaveFrozen = false;
    _schedule();
    notifyListeners();
  }

  bool get hasUnstoredInput =>
      dirty || hasPendingTags || errors.isNotEmpty || composing;
  bool get hasPendingTags => pendingTags.values.any((s) => s.isNotEmpty);
  void rememberTag(String key, String text, bool composing) {
    if (!acceptsInput) return;
    pendingTags[key] = text;
    setComposing('tag-$key', composing);
  }

  Map<String, Object?> draft = {}, acknowledged = {};
  final List<Map<String, Object?>> _undo = [], _redo = [];
  final Set<String> _composing = {};
  Map<String, Object?>? _compositionStart;
  Timer? _timer;
  Future<void>? _saving;
  bool _closed = false, _deleting = false, deleted = false;
  bool get isNew => index == null;
  bool get dirty => !_same(draft, acknowledged);
  bool get canUndo => _undo.isNotEmpty && acceptsInput;
  bool get canRedo => _redo.isNotEmpty && acceptsInput;
  bool get composing => _composing.isNotEmpty;
  bool isComposing(String key) => _composing.contains(key);
  bool get blocked =>
      !base.editable ||
      (!book.writable && !book.busy && book.state != EntryEditorState.loading);
  bool get readyToCreate =>
      (draft['name'] as String? ?? '').trim().isNotEmpty &&
      draft['constant'] is bool;
  EntryEditorState get state => book.state != EntryEditorState.clean
      ? book.state
      : hasUnstoredInput
          ? EntryEditorState.dirty
          : EntryEditorState.clean;
  void _initialize() {
    fields.clear();
    draft = {};
    for (final key in entryFields) {
      var field = key;
      if (index != null) {
        try {
          field = key == 'name'
              ? base.renameField(index!)
              : base.fieldFor(index!, entryAliases[key] ?? [key]);
        } catch (_) {/* A readonly document remains readonly. */}
      }
      if (key == 'comment' &&
          index != null &&
          !base.hasField(index!, 'comment')) {
        // Compatibility metadata for callers that used fields['comment'] as
        // the old title target. Draft and patch storage below still use the
        // independent raw comment field.
        field = base.renameField(index!);
      }
      fields[key] = field;
      try {
        final rawField = key == 'comment' ? 'comment' : field;
        draft[key] = index == null ? null : base.value(index!, rawField);
      } catch (_) {
        draft[key] = null;
      }
    }
    if (isNew) draft['enabled'] = true;
    acknowledged = Map.of(draft);
    errors.clear();
    _invalidNumericInputs.clear();
    _composing.clear();
    _undo.clear();
    _redo.clear();
  }

  Object? value(String key) => draft[key];
  String text(String key) {
    if (key == 'comment' &&
        index != null &&
        !base.hasField(index!, 'comment') &&
        draft['comment'] == null) {
      // Legacy callers used comment as the title field. Keep their read path
      // compatible while the UI uses [memoText] for the independent memo.
      return draft['name'] is String ? draft['name'] as String : '';
    }
    return draft[key] is String ? draft[key] as String : '';
  }

  String memoText() =>
      draft['comment'] is String ? draft['comment'] as String : '';
  bool get enabled => draft['enabled'] != false && draft['enabled'] != 0;
  // A legacy String is a single opaque token in the editor. Commas are never
  // split or joined here: List tokens with commas cannot round-trip to String.
  List<String> tags(String key) => switch (draft[key]) {
        final String s => s.isEmpty ? [] : [s],
        final List list => list.whereType<String>().toList(),
        _ => [],
      };
  bool tagWritable(String key) => draft[key] is! String;
  void setComposing(String key, bool value) {
    if (!acceptsInput) return;
    if (value) {
      _composing.add(key);
      _timer?.cancel();
    } else {
      _composing.remove(key);
      _schedule();
    }
    notifyListeners();
  }

  void invalid(String key, String? message) {
    if (!acceptsInput) return;
    if (message == null) {
      errors.remove(key);
      _invalidNumericInputs.remove(key);
      _schedule();
    } else {
      errors[key] = message;
      _timer?.cancel();
    }
    notifyListeners();
  }

  bool change(String key, Object? value, {bool composing = false}) {
    // Keep the pre-R1 controller call shape source-compatible for integrations
    // that used `change('comment', ...)` as the old title editor. The new UI
    // calls [changeMemo] so a missing comment can still be added independently.
    if (key == 'comment' &&
        (isNew || index != null && !base.hasField(index!, 'comment'))) {
      key = 'name';
    }
    return _change(key, value, composing: composing);
  }

  bool changeMemo(String value, {bool composing = false}) =>
      _change('comment', value, composing: composing);

  bool _change(String key, Object? value, {bool composing = false}) {
    if (!acceptsInput || !entryFields.contains(key)) return false;
    if ((key == 'keys' || key == 'secondary_keys') && !tagWritable(key)) {
      return false;
    }
    final next = {...draft, key: value};
    final problem = _transitionProblem(draft, next);
    if (problem != null) {
      rejectedChanges[key] = problem;
      notifyListeners();
      return false;
    }
    rejectedChanges.remove(key);
    // Also cover typed numeric changes outside the page callback, including
    // correction back to the unchanged valid value.
    if (_numericFields.contains(key) && value is num) {
      _invalidNumericInputs.remove(key);
      errors.remove(key);
    }
    if (key == 'constant') {
      _composing.remove('tag-keys');
      _composing.remove('tag-secondary_keys');
    }
    final wasComposing = _composing.contains(key);
    if (composing) _compositionStart ??= Map.of(draft);
    final changed = !_same(draft[key], value);
    if (!composing && wasComposing && _compositionStart != null) {
      _undo.add(_compositionStart!);
      _redo.clear();
      _compositionStart = null;
    } else if (changed && !composing) {
      _undo.add(Map.of(draft));
      _redo.clear();
    }
    setComposing(key, composing);
    if (!changed) return true;
    draft = next;
    _fieldVersions[key] = (_fieldVersions[key] ?? 0) + 1;
    draftRevision++;
    _schedule();
    notifyListeners();
    return true;
  }

  // Mirrors core/worldbook.dart: trim first, regex mode compiles the whole
  // token; ordinary mode compiles only /.../. Legacy String splitting is for
  // validation only and never becomes a write representation.
  List<String> _expressions(Object? value) => switch (value) {
        final String text => text
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList(),
        final List list => list.cast<String>(),
        _ => [],
      };
  bool _validExpression(String token, Object? mode) {
    final text = token.trim();
    if (text.isEmpty) return true;
    final String expression;
    if (mode == 'regex') {
      expression = text;
    } else if (text.length >= 2 && text.startsWith('/') && text.endsWith('/')) {
      expression = text.substring(1, text.length - 1);
    } else {
      return true;
    }
    try {
      RegExp(expression, caseSensitive: false, dotAll: true);
      return true;
    } on FormatException {
      return false;
    }
  }

  String? _transitionProblem(
      Map<String, Object?> before, Map<String, Object?> next) {
    final active = _scans(next);
    final activates = active &&
        (!_scans(before) || before['match_mode'] != next['match_mode']);
    for (final key in ['keys', 'secondary_keys']) {
      final checkAll =
          activates && (key == 'keys' || next['selective'] == true) ||
              key == 'secondary_keys' &&
                  active &&
                  before['selective'] != true &&
                  next['selective'] == true;
      // Count occurrences, not a Set: retaining one historical bad token does
      // not authorize appending a second identical bad token.
      final retained = <String, int>{};
      for (final token in _expressions(before[key])) {
        retained[token] = (retained[token] ?? 0) + 1;
      }
      for (final token in _expressions(next[key])) {
        final count = retained[token] ?? 0;
        if (count > 0) retained[token] = count - 1;
        if ((checkAll || count == 0) &&
            !_validExpression(token, next['match_mode'])) {
          return '${key == 'keys' ? '主要' : '附加'}关键词中有无法识别的正则表达式，本次关键词或模式修改未应用。';
        }
      }
    }
    return null;
  }

  void _restore(
      List<Map<String, Object?>> from, List<Map<String, Object?>> to) {
    final next = from.last;
    final problem = _transitionProblem(draft, next);
    if (problem != null) {
      rejectedChanges['history'] = problem;
      notifyListeners();
      return;
    }
    for (final key in entryFields) {
      if (!_same(draft[key], next[key])) {
        _fieldVersions[key] = (_fieldVersions[key] ?? 0) + 1;
      }
    }
    draftRevision++;
    inputRevision++;
    _composing.clear();
    _compositionStart = null;
    to.add(Map.of(draft));
    draft = from.removeLast();
    errors.clear();
    _invalidNumericInputs.clear();
    rejectedChanges.clear();
    _schedule();
    notifyListeners();
  }

  void undo() {
    if (canUndo) _restore(_undo, _redo);
  }

  void redo() {
    if (canRedo) _restore(_redo, _undo);
  }

  void _schedule() {
    _timer?.cancel();
    if (_closed ||
        _deleting ||
        _leaveFrozen ||
        blocked ||
        composing ||
        !dirty) {
      return;
    }
    _timer = Timer(debounce, flush);
  }

  void _bookChanged() {
    if (!_closed) notifyListeners();
  }

  Future<void> flush() async {
    _timer?.cancel();
    if (_saving != null) {
      await _saving;
      if (!_closed && dirty && !blocked) await flush();
      return;
    }
    if (_closed ||
        _deleting ||
        blocked ||
        composing ||
        !dirty ||
        (isNew && !readyToCreate)) {
      return;
    }
    final done = Completer<void>();
    _saving = done.future;
    final snapshot = Map<String, Object?>.of(draft);
    final versions = Map<String, int>.of(_fieldVersions);
    final wasNew = isNew;
    final oldCount = base.entryCount!;
    final patch = <String, Object?>{};
    for (final key in entryFields) {
      if (!_same(snapshot[key], acknowledged[key])) {
        final rawKey = key == 'comment' ? 'comment' : fields[key]!;
        final missing = index != null && !base.hasField(index!, rawKey);
        if (missing &&
            snapshot[key] is String &&
            (snapshot[key] as String).isEmpty) {
          continue;
        }
        patch[rawKey] = key == 'enabled'
            ? snapshot[key] != false && snapshot[key] != 0
            : key == 'constant'
                ? snapshot[key] == true
                : snapshot[key];
      }
    }
    if (wasNew) {
      final name = snapshot['name'];
      final comment = snapshot['comment'];
      if (name is String && name.isNotEmpty) patch['name'] = name;
      if (comment is String && comment.isNotEmpty) patch['comment'] = comment;
      patch['constant'] = snapshot['constant'];
      patch['enabled'] = snapshot['enabled'] ?? true;
      if (snapshot['constant'] == false && snapshot['scan_depth'] == null) {
        patch['scan_depth'] = 10;
      }
    }
    final result = await book.write(
        base,
        wasNew
            ? WorldbookEntryMutation.add(patch)
            : WorldbookEntryMutation.patch(base.entry(index!), patch));
    if (!_closed && result?.succeeded == true && result?.committed != null) {
      if (wasNew) index = oldCount;
      final committed = result!.committed!;
      for (final key in entryFields) {
        // Adopt only fields actually confirmed by this patch. Never copy an
        // entire decoded entry, or normalize untouched legacy representations.
        final field = key == 'comment' ? 'comment' : fields[key]!;
        if (!patch.containsKey(field)) continue;
        final actual = committed.value(index!, field);
        acknowledged[key] = actual;
        if ((_fieldVersions[key] ?? 0) == (versions[key] ?? 0)) {
          draft[key] = actual;
        }
      }
      // Only adopt this session's committed base. An external latest is never
      // made the base of an existing draft, even when it changed another entry.
      base = committed;
    }
    _saving = null;
    done.complete();
    if (!_closed) {
      notifyListeners();
      if (dirty && !blocked && book.state == EntryEditorState.clean) {
        _schedule();
      }
    }
  }

  Future<bool> leave() async {
    if (!hasUnstoredInput && !book.busy) return true;
    await flush();
    await book.waitIdle();
    while (!_closed &&
        dirty &&
        !blocked &&
        !composing &&
        (!isNew || readyToCreate)) {
      await flush();
      await book.waitIdle();
    }
    if (_closed) return false;
    if (isNew && !readyToCreate && !hasUnstoredInput) return true;
    return !hasUnstoredInput &&
        !book.busy &&
        book.state == EntryEditorState.clean;
  }

  // No save is issued for a delete. Cancel only unsent work; wait for already
  // submitted work and require a known, current base before confirmation.
  Future<bool> beginDelete() async {
    if (!acceptsInput) return false;
    _timer?.cancel();
    _deleting = true;
    await _saving;
    await book.waitIdle();
    if (_closed || isNew || blocked || book.state != EntryEditorState.clean) {
      _deleting = false;
      return false;
    }
    return true;
  }

  void cancelDelete() {
    _deleting = false;
    _schedule();
  }

  Future<bool> deleteConfirmed() async {
    if (!_deleting || isNew || blocked || _closed) return false;
    final result = await book.write(
        base, WorldbookEntryMutation.delete(base.entry(index!)));
    deleted = result?.succeeded == true;
    _deleting = false;
    return deleted;
  }

  Future<void> verify() async {
    await book.verify();
    if (!_closed && book.state == EntryEditorState.clean) _schedule();
  }

  Future<void> discardAndReload() async {
    _timer?.cancel();
    await _saving;
    await book.waitIdle();
    if (_closed) return;
    await book.load();
    if (_closed ||
        book.document == null ||
        book.state != EntryEditorState.clean) {
      return;
    }
    // An index is not identity across external reshapes. Reload the list instead
    // of attaching the old draft to an entry at the same numerical index.
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    book.removeListener(_bookChanged);
    super.dispose();
  }
}
