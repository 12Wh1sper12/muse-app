import 'dart:async';
import 'dart:convert';
import 'observable.dart';
import '../api.dart';
import '../core/llm/llm.dart';
import '../core/llm/resolve.dart';
import '../core/llm/chat_params.dart';
import '../core/services/key_store.dart';
import '../core/util.dart';
import '../core/writing_agent.dart';
import '../core/writing_agent_protocol.dart';

typedef WritingModelResolver = Future<LLMModel> Function(String name);

class WritingAgentRequestSummary {
  WritingAgentRequestSummary({
    required this.id,
    required this.status,
    required this.task,
    required this.response,
    required this.allowDraft,
    required this.selection,
    Map<String, dynamic>? excerpt,
    this.createdAt,
  }) : excerpt = excerpt == null ? null : Map.unmodifiable(excerpt);

  final String id, status, task, response;
  final bool allowDraft;
  final WritingAgentSelection selection;
  final Map<String, dynamic>? excerpt;
  final DateTime? createdAt;

  static const _recoverableStatuses = {
    'interrupted',
    'stopped',
    'failed',
    'invalid',
  };

  bool get isInterruptedOrIncomplete => _recoverableStatuses.contains(status);

  static WritingAgentRequestSummary? _fromRow(Map<String, dynamic> row) {
    final status = row['status'];
    if (status is! String || !_recoverableStatuses.contains(status)) return null;
    try {
      final snapshot = jsonDecode(row['snapshot'] as String);
      if (snapshot is! Map<String, dynamic>) return null;
      final excerpt = snapshot['excerpt'];
      final summary = WritingAgentRequestSummary(
        id: row['id'] as String,
        status: status,
        task: snapshot['task'] as String? ?? '',
        response: row['response'] as String? ?? '',
        allowDraft: writingAgentAllowsDraft(snapshot),
        selection:
            WritingAgentSelection.decode(jsonEncode(snapshot['selection'])),
        excerpt: excerpt is Map<String, dynamic> &&
                excerpt.length == 3 &&
                excerpt['chapterId'] is String &&
                excerpt['revision'] is int &&
                excerpt['text'] is String
            ? excerpt
            : null,
        createdAt: switch (row['createdAt']) {
          DateTime date => date,
          int millis when millis.abs() <= 8640000000000000 =>
            DateTime.fromMillisecondsSinceEpoch(millis),
          String text => DateTime.tryParse(text),
          _ => null,
        },
      );
      return summary.task.trim().isNotEmpty ||
              summary.response.trim().isNotEmpty
          ? summary
          : null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }
}

/// One controller per mounted session. Its captured IDs never follow UI focus.
class WritingAgentController extends ObservableState {
  static final _liveOwners = Expando<Map<String, WritingAgentController>>();
  // A send that claims ownership during recovery must wait before preparing.
  static final _recoveries = Expando<Map<String, Future<void>>>();

  WritingAgentController(
      {required this.api,
      required this.novelId,
      required this.sessionId,
      WritingModelResolver? resolver})
      : resolve = resolver ?? resolveLlm;
  final ApiClient api;
  final String novelId, sessionId;
  final WritingModelResolver resolve;
  WritingAgentSessionData? session;
  String task = '', model = '', assistant = '写作助手', partial = '';
  WritingAgentSelection selection = WritingAgentSelection();
  Map<String, dynamic>? excerpt;
  List<WritingAgentMessageData> messages = [];
  List<Map<String, dynamic>> proposals = [], requests = [];
  bool loading = true, busy = false, durable = true;
  String? openingError, _saveError, _requestError;
  String? get error => openingError ?? _saveError ?? _requestError;
  bool _disposed = false;
  bool _hydrated = false, _recovered = false, _selectionEdited = false;
  Future<void>? _loadFuture;
  int _input = 0;
  CancelToken? _cancel;
  String? _requestId;
  bool liveOwnerActive = false;
  String get _ownerKey => '$novelId:$sessionId';
  Map<String, WritingAgentController> get _owners =>
      _liveOwners[api.databaseIdentity] ??= {};
  Map<String, Future<void>> get _recoveryQueue =>
      _recoveries[api.databaseIdentity] ??= {};

  /// Recoverable requests in reverse order of the persisted request list.
  List<WritingAgentRequestSummary> get recoverableRequests => List.unmodifiable(
      requests.reversed.map(WritingAgentRequestSummary._fromRow).nonNulls);

  bool restoreRequestDraft(String requestId) {
    if (_disposed || busy || !_hydrated) return false;
    final request =
        recoverableRequests.where((r) => r.id == requestId).firstOrNull;
    if (request == null) return false;
    excerpt = request.excerpt;
    edit(request.task, selected: request.selection);
    return true;
  }

  void _releaseOwnership() {
    if (identical(_owners[_ownerKey], this)) _owners.remove(_ownerKey);
  }

  Future<void> _recoverIfIdle() async {
    final owner = _owners[_ownerKey];
    liveOwnerActive = owner != null && !identical(owner, this);
    if (_disposed || _recovered || owner != null) return;
    final recovery = _recoveryQueue[_ownerKey] ??=
        api.recoverWritingAgentRequests(novelId, sessionId);
    try {
      await recovery;
      _recovered = true;
    } finally {
      if (identical(_recoveryQueue[_ownerKey], recovery)) {
        _recoveryQueue.remove(_ownerKey);
      }
    }
  }

  Future<void> _tail = Future.value();
  int _refreshEpoch = 0;
  void _emit() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _queue(Future<void> Function() f) {
    final next = _tail.then((_) => f());
    _tail = next.catchError((Object _) {});
    return next;
  }

  Future<void> load() =>
      _loadFuture ??= _queue(_load).whenComplete(() => _loadFuture = null);

  Future<void> _load() async {
    loading = true;
    openingError = null;
    _emit();
    try {
      await _recoverIfIdle();
      if (!_hydrated) {
        session = await api.getWritingAgentSession(novelId, sessionId);
        if (_input == 0) task = session!.taskDraft;
        if (!_selectionEdited) selection = session!.selection;
        _hydrated = true;
      }
      if (model.isEmpty) model = await defaultModelName();
      await refresh();
    } catch (_) {
      openingError = '助手打开失败，请重试。';
    }
    loading = false;
    _emit();
  }

  /// Retry the failed opening operation on this controller. Hydrated inputs are
  /// never reloaded, and a successful draft save cannot clear an opening error.
  Future<void> retry() async {
    if (openingError != null || !_hydrated) await load();
    if (!durable && _hydrated) await flush();
    if (openingError == null && _hydrated) {
      try {
        await refresh();
        _requestError = null;
      } catch (_) {
        _requestError = '会话已不可用或结果读取失败。';
      }
    }
    _emit();
  }

  Future<void> refresh() async {
    if (_disposed) return;
    final epoch = ++_refreshEpoch;
    await _recoverIfIdle();
    final nextMessages = await api.listWritingAgentMessages(novelId, sessionId);
    final nextProposals = await api.listWritingAgentProposals(novelId, sessionId);
    final nextRequests = await api.listWritingAgentRequests(novelId, sessionId);
    if (_disposed || epoch != _refreshEpoch) return;
    messages = nextMessages;
    proposals = nextProposals;
    requests = nextRequests;
    final owner = _owners[_ownerKey];
    liveOwnerActive = owner != null && !identical(owner, this);
    _emit();
  }

  Future<void> _persist(
      String text, WritingAgentSelection selected, int input) async {
    final s = session;
    if (s == null) throw StateError('session not loaded');
    session = await api.saveWritingAgentDraft(
        novelId: novelId,
        sessionId: sessionId,
        expectedVersion: s.version,
        name: s.name,
        taskDraft: text,
        selection: selected);
    if (input == _input) durable = true;
  }

  void edit(String value, {WritingAgentSelection? selected}) {
    task = value;
    if (selected != null) {
      selection = selected;
      _selectionEdited = true;
    }
    final text = task, chosen = selection, input = ++_input;
    durable = false;
    if (!_hydrated) {
      _emit();
      return;
    }
    unawaited(_queue(() async {
      try {
        await _persist(text, chosen, input);
        _saveError = null;
      } catch (_) {
        _saveError = '任务草稿尚未保存，输入仍保留。请重试。';
      }
      _emit();
    }));
    _emit();
  }

  Future<bool> flush() async {
    await _tail;
    if (!durable) {
      await _queue(() async {
        try {
          await _persist(task, selection, _input);
          _saveError = null;
        } catch (_) {
          _saveError = '任务草稿保存失败，输入仍保留。';
        }
      });
    }
    _emit();
    return durable;
  }

  /// First click owns busy synchronously. Task writes, prepare and later input
  /// writes share a queue; only the exact sent UI sequence may be cleared.
  Future<void> send({bool allowDraft = true}) async {
    if (_disposed ||
        busy ||
        loading ||
        openingError != null ||
        !_hydrated ||
        task.trim().isEmpty) {
      return;
    }
    if (_owners.containsKey(_ownerKey)) {
      liveOwnerActive = true;
      _emit();
      return;
    }
    _owners[_ownerKey] = this;
    liveOwnerActive = false;
    busy = true;
    partial = '';
    _requestError = null;
    final text = task, chosen = selection, input = _input;
    final requestId = newId(), chosenModel = model, chosenAssistant = assistant;
    final chosenExcerpt =
        excerpt == null ? null : Map<String, dynamic>.from(excerpt!);
    _requestId = requestId;
    final cancel = CancelToken();
    _cancel = cancel;
    _emit();
    Map<String, dynamic>? prepared;
    var streamed = '';
    try {
      await _queue(() async {
        await _recoveryQueue[_ownerKey];
        if (cancel.isCancelled) return;
        await _persist(text, chosen, input);
        final version = session!.version;
        final globalParams =
            ChatParams.fromJson(await KeyStore.readGlobalParams()).toJson();
        prepared = await api.prepareWritingAgentRequest(
            novelId: novelId,
            sessionId: sessionId,
            requestId: requestId,
            expectedVersion: version,
            model: chosenModel,
            assistant: chosenAssistant,
            generationParams: globalParams,
            allowDraft: allowDraft,
            excerpt: chosenExcerpt);
        session = await api.getWritingAgentSession(novelId, sessionId);
        if (input == _input) {
          task = '';
          durable = true;
        }
        _emit();
      });
      if (prepared == null) return;
      if (cancel.isCancelled) {
        await api.finishWritingAgentRequest(novelId, sessionId, requestId,
            response: '', outcome: 'stopped');
        return;
      }
      final llm = await resolve(chosenModel);
      if (cancel.isCancelled) {
        await api.finishWritingAgentRequest(novelId, sessionId, requestId,
            response: '', outcome: 'stopped');
        return;
      }
      await api.startWritingAgentRequest(novelId, sessionId, requestId);
      final snapshot =
          jsonDecode(prepared!['snapshot'] as String) as Map<String, dynamic>;
      final global =
          ChatParams.fromJson(snapshot['generationParams'] as String);
      final result = await llm.streamWithResult(writingAgentMessages(snapshot),
          params: LLMParams(
              temperature: global.temperature ?? .8,
              topP: global.topP ?? 1,
              maxTokens: global.maxTokens ?? 4096,
              reasoningBudgetTokens: global.reasoning?.budgetTokens,
              requireStreamTerminal: true),
          cancelToken: cancel, onToken: (token) {
        if (!cancel.isCancelled && !_disposed && _requestId == requestId) {
          streamed += token;
          partial = streamed;
          _emit();
        }
      });
      if (cancel.isCancelled || result.finishReason == 'cancel') {
        await api.finishWritingAgentRequest(novelId, sessionId, requestId,
            response: streamed, outcome: 'stopped');
      } else {
        await api.finishWritingAgentRequest(novelId, sessionId, requestId,
            response: result.content,
            outcome: result.stopReason == StopReason.stop &&
                    result.finishReason == 'stop'
                ? 'completed'
                : 'failed');
      }
    } catch (_) {
      if (_requestId == requestId) {
        _requestError = '生成未完成。已保存的任务与输出可在请求记录中恢复；请明确重试，不会自动重发。';
      }
      if (prepared != null) {
        try {
          await api.finishWritingAgentRequest(novelId, sessionId, requestId,
              response: streamed,
              outcome: cancel.isCancelled ? 'stopped' : 'failed');
        } catch (_) {/* Deleted or already terminal: never recreate. */}
      }
    } finally {
      if (_requestId == requestId) {
        _releaseOwnership();
        busy = false;
        _requestId = null;
        _cancel = null;
      }
      try {
        await refresh();
      } catch (_) {
        if (!_disposed && _requestId == null) {
          _requestError = '会话已不可用或结果读取失败。';
        }
      }
      _emit();
    }
  }

  Future<void> stop() async {
    _cancel?.cancel();
    final id = _requestId;
    if (id != null) {
      await _tail;
      try {
        await api.finishWritingAgentRequest(novelId, sessionId, id,
            response: partial, outcome: 'stopped');
        if (_requestId == id) {
          _releaseOwnership();
          busy = false;
          _requestId = null;
          _cancel = null;
        }
      } catch (_) {
        if (_requestId == id) _releaseOwnership();
      }
      try {
        await refresh();
      } catch (_) {/* A deleted session stays deleted. */}
    }
    _emit();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    if (_requestId == null) _releaseOwnership();
    super.dispose();
  }
}
