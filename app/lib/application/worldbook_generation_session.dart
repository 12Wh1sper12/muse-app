import 'dart:async';
import 'dart:convert';

import '../api.dart';
import '../core/llm/llm.dart';
import '../core/llm/resolve.dart';
import '../core/util.dart';
import '../core/worldbook_generation_protocol.dart';
import 'observable.dart';

typedef WorldbookModelResolver = Future<LLMModel> Function(String name);

enum WorldbookGenerationState {
  idle,
  requesting,
  parsing,
  preview,
  committing,
  saved,
}

enum WorldbookCommitStatus { saved, rejected, uncertain, notSubmitted }

class WorldbookCommitReceipt {
  final WorldbookCommitStatus status;
  final String? id;
  const WorldbookCommitReceipt(this.status, {this.id});
}

class WorldbookGenerationModelNotConfigured implements Exception {
  const WorldbookGenerationModelNotConfigured();
}

class WorldbookGenerationTimeout implements Exception {
  const WorldbookGenerationTimeout();
}

class WorldbookGenerationNovelMissing implements Exception {
  const WorldbookGenerationNovelMissing();
}

/// One active generation task per novel, across pages and controllers. The
/// lease is keyed by the novel id and released in the request's finally block,
/// so an exception never leaves the novel permanently locked.
class WorldbookGenerationLeaseRegistry {
  static final Map<String, Object> _active = {};

  static bool claim(String novelId, Object owner) {
    final current = _active[novelId];
    if (current != null && !identical(current, owner)) return false;
    _active[novelId] = owner;
    return true;
  }

  static void release(String novelId, Object owner) {
    if (identical(_active[novelId], owner)) _active.remove(novelId);
  }

  static bool isActive(String novelId) => _active.containsKey(novelId);

  static void debugReset() => _active.clear();
}

/// Persistence boundary for committing a generated book. The adapter is the
/// fault-injection seam for tests; production delegates to the scoped
/// management API and reads the new book back by id.
class WorldbookGenerationCommitGateway {
  final ApiClient api;
  WorldbookGenerationCommitGateway(this.api);

  Future<String> create({
    required String novelId,
    required String name,
    required List<Map<String, dynamic>> entries,
  }) =>
      api.createManagedWorldbookWithEntries(
        scope: WorldbookManagementScope.novel(novelId),
        name: name,
        entries: entries,
      );

  Future<Map<String, dynamic>?> read({
    required String novelId,
    required String bookId,
  }) async {
    try {
      return await api.getNovelWorldbook(novelId: novelId, bookId: bookId);
    } on StateError {
      return null;
    }
  }

  Future<List<ManagedWorldbookSummary>> inspect(String novelId) =>
      api.inspectManagedWorldbooks(WorldbookManagementScope.novel(novelId));
}

const Map<String, String> worldbookGenerationMaterialLabels = {
  'novelName': '小说名称',
  'request': '本次描述',
  'storyDescription': '故事简介',
  'characters': '人物设定',
  'privateWorldbooks': '已有小说私有世界书',
};

/// What this send will contain, derived from the exact material map that is
/// encoded into the request. The UI displays this object, so the confirmation
/// cannot drift from the request payload.
class WorldbookOutboundInfo {
  final bool modelConfigured;
  final String provider;
  final String model;
  final String configuredModelName;
  final List<String> requiredMaterials;
  final List<String> optionalMaterials;

  const WorldbookOutboundInfo({
    required this.modelConfigured,
    required this.provider,
    required this.model,
    required this.configuredModelName,
    required this.requiredMaterials,
    required this.optionalMaterials,
  });

  factory WorldbookOutboundInfo.from({
    required bool modelConfigured,
    required String provider,
    required String model,
    required String configuredModelName,
    required Map<String, dynamic> materials,
  }) {
    final keys = materials.keys.toSet();
    return WorldbookOutboundInfo(
      modelConfigured: modelConfigured,
      provider: provider,
      model: model,
      configuredModelName: configuredModelName,
      requiredMaterials: List.unmodifiable([
        for (final key in const ['novelName', 'request'])
          if (keys.contains(key)) worldbookGenerationMaterialLabels[key]!,
      ]),
      optionalMaterials: List.unmodifiable([
        for (final key in const [
          'storyDescription',
          'characters',
          'privateWorldbooks'
        ])
          if (keys.contains(key)) worldbookGenerationMaterialLabels[key]!,
      ]),
    );
  }
}

class WorldbookGenerationController extends ObservableState {
  final ApiClient api;
  final String novelId;
  final String novelName;
  final WorldbookModelResolver resolve;
  final Future<String> Function()? modelNameReader;
  final Duration totalTimeout;
  final WorldbookGenerationCommitGateway gateway;
  WorldbookGenerationState state = WorldbookGenerationState.idle;
  List<WorldbookGenerationCandidate> candidates = const [];
  Set<int> selected = <int>{};
  String? error;
  String? editError;
  String? savedId;
  String partial = '';
  bool includeStoryDescription = false;
  bool includeCharacters = false;
  bool includeExistingWorldbooks = false;
  WorldbookOutboundInfo? outbound;
  WorldbookCommitStatus? commitStatus;
  List<String> uncertainCandidates = const [];
  String _requestId = '';
  CancelToken? _cancel;
  LLMModel? _boundModel;
  String _boundModelName = '';
  String? _submittedName;
  int _submittedCount = 0;
  Set<String> _booksBeforeSubmit = const {};

  WorldbookGenerationController({
    required this.api,
    required this.novelId,
    required this.novelName,
    WorldbookModelResolver? resolver,
    this.modelNameReader,
    this.totalTimeout = const Duration(seconds: 180),
    WorldbookGenerationCommitGateway? gateway,
  })  : resolve = resolver ?? resolveLlm,
        gateway = gateway ?? WorldbookGenerationCommitGateway(api);

  bool get canCancel =>
      state == WorldbookGenerationState.requesting ||
      state == WorldbookGenerationState.parsing;
  bool get canCommit =>
      state == WorldbookGenerationState.preview &&
      selected.isNotEmpty &&
      editError == null &&
      commitStatus != WorldbookCommitStatus.uncertain;
  bool get uncertain => commitStatus == WorldbookCommitStatus.uncertain;

  void _emit() => notifyListeners();

  Future<String> _modelName() =>
      modelNameReader == null ? defaultModelName() : modelNameReader!();

  Future<LLMModel> _bindModel(String modelName) async {
    if (_boundModel != null && _boundModelName == modelName) {
      return _boundModel!;
    }
    final bound = await resolve(modelName);
    _boundModel = bound;
    _boundModelName = modelName;
    return bound;
  }

  /// Resolves the provider/model the next send would use and the material
  /// range selected right now. Failures stay on screen as "not configured"
  /// instead of aborting the settings page.
  Future<WorldbookOutboundInfo> describeOutbound() async {
    final modelName = (await _modelName()).trim();
    final materials = _materialPlan();
    if (modelName.isEmpty || modelName == 'mock') {
      return WorldbookOutboundInfo.from(
        modelConfigured: false,
        provider: '',
        model: '',
        configuredModelName: modelName,
        materials: materials,
      );
    }
    final llm = await _bindModel(modelName);
    return WorldbookOutboundInfo.from(
      modelConfigured: true,
      provider: llm.id,
      model: llm.model.isEmpty ? parseModel(modelName).model : llm.model,
      configuredModelName: modelName,
      materials: materials,
    );
  }

  Future<void> refreshOutbound() async {
    try {
      outbound = await describeOutbound();
    } on Object {
      outbound = null;
    }
    _emit();
  }

  Map<String, dynamic> _materialPlan() => <String, dynamic>{
        'novelName': novelName,
        'request': '',
        if (includeStoryDescription) 'storyDescription': '',
        if (includeCharacters) 'characters': const [],
        if (includeExistingWorldbooks) 'privateWorldbooks': const [],
      };

  Future<Map<String, dynamic>> _materials(String description) async {
    final novel = await api.getNovel(novelId);
    if (novel == null) throw const WorldbookGenerationNovelMissing();
    final materials = <String, dynamic>{
      'novelName': novel['name'] ?? novelName,
      'request': description,
    };
    if (includeStoryDescription) {
      materials['storyDescription'] = novel['description'] ?? '';
    }
    if (includeCharacters) {
      final cards = await api.writingCharacters(novelId);
      materials['characters'] = [
        for (final card in cards)
          {
            'name': card['name'],
            if (card['data'] is Map)
              for (final key in const [
                'description',
                'personality',
                'scenario',
                'mes_example'
              ])
                if ((card['data'] as Map)[key] is String)
                  key: (card['data'] as Map)[key],
          }
      ];
    }
    if (includeExistingWorldbooks) {
      final books = <Map<String, dynamic>>[];
      for (final book in (novel['worldbooks'] as List? ?? const [])) {
        final id = (book as Map)['id'];
        if (id is! String) {
          continue;
        }
        final full = await api.getNovelWorldbook(novelId: novelId, bookId: id);
        books.add({
          'name': full['name'],
          'entries': [
            for (final entry in (full['entries'] as List? ?? const []))
              if (entry is Map && entry['enabled'] != false)
                {
                  if (entry['name'] is String) 'name': entry['name'],
                  if (entry['content'] is String) 'content': entry['content'],
                }
          ],
        });
      }
      materials['privateWorldbooks'] = books;
    }
    return materials;
  }

  List<Map<String, dynamic>> _messagesFor(Map<String, dynamic> materials) => [
        {
          'role': 'system',
          'content':
              '你是 muse 的世界书生成器。只输出 JSON 数组；每项严格只有 title、mode、keywords、content 四个键。mode 只能是 constant 或 keyword。不要输出 uid、作用域或任何高级字段。目标约 6 条，最多 10 条。去除首尾空白后，title 必须为 1–40 个 runes，content 必须为 1–350 个 runes；keyword 模式的 keywords 必须为 1–6 个字符串，每个 keyword 必须为 1–32 个 runes；constant 模式的 keywords 必须为 []。不要输出 Markdown 代码围栏或解释文字。'
        },
        {'role': 'user', 'content': jsonEncode(materials)},
      ];

  Future<void> generate({required String description}) async {
    if (state == WorldbookGenerationState.committing || canCancel) return;
    final request = description.trim();
    if (request.isEmpty) {
      error = '请先填写本次描述；空白描述不会发起模型请求。';
      state = WorldbookGenerationState.idle;
      _emit();
      return;
    }
    if (!WorldbookGenerationLeaseRegistry.claim(novelId, this)) {
      error = '本小说已有一个生成任务正在进行，请先等待或取消后再试。';
      state = WorldbookGenerationState.idle;
      _emit();
      return;
    }
    final requestId = newId();
    _requestId = requestId;
    final cancel = CancelToken();
    _cancel = cancel;
    error = null;
    editError = null;
    commitStatus = null;
    uncertainCandidates = const [];
    savedId = null;
    partial = '';
    state = WorldbookGenerationState.requesting;
    _emit();
    try {
      final modelName = (await _modelName()).trim();
      if (modelName.isEmpty || modelName == 'mock') {
        throw const WorldbookGenerationModelNotConfigured();
      }
      final llm = await _bindModel(modelName);
      final materials = await _materials(request);
      final messages = _messagesFor(materials);
      final input = jsonEncode(messages);
      if (worldbookGenerationInputUpperBound(input) >
          worldbookGenerationInputBudgetTokens) {
        throw const WorldbookGenerationException(
            WorldbookGenerationProblem.inputTooLarge);
      }
      outbound = WorldbookOutboundInfo.from(
        modelConfigured: true,
        provider: llm.id,
        model: llm.model.isEmpty ? parseModel(modelName).model : llm.model,
        configuredModelName: modelName,
        materials: materials,
      );
      if (_requestId != requestId || cancel.isCancelled) return;
      final result = await llm.streamWithResult(
        messages,
        params: LLMParams(
          maxTokens: 4096,
          requireStreamTerminal: true,
          opencodeSession: 'ses_muse_worldbook_$requestId',
        ),
        cancelToken: cancel,
        onToken: (token) {
          if (_requestId == requestId && !cancel.isCancelled) {
            partial += token;
            _emit();
          }
        },
      ).timeout(totalTimeout, onTimeout: () {
        cancel.cancel();
        throw const WorldbookGenerationTimeout();
      });
      if (_requestId != requestId || cancel.isCancelled) return;
      state = WorldbookGenerationState.parsing;
      _emit();
      candidates = parseWorldbookGenerationOutput(result.content);
      selected = {for (var i = 0; i < candidates.length; i++) i};
      editError = null;
      state = WorldbookGenerationState.preview;
      _emit();
    } on Object catch (e) {
      if (_requestId == requestId &&
          (!cancel.isCancelled || e is WorldbookGenerationTimeout)) {
        error = switch (e) {
          WorldbookGenerationModelNotConfigured() => '尚未配置默认模型，请先在设置中配置后再生成。',
          WorldbookGenerationTimeout() => '生成超过 180 秒，已取消且没有写入任何世界书。',
          WorldbookGenerationNovelMissing() => '当前小说已不存在或上下文已变化，未发起生成。',
          WorldbookGenerationException(:final problem) =>
            _generationErrorMessage(problem),
          _ => '生成未完成，请检查网络或模型配置。',
        };
        state = WorldbookGenerationState.idle;
        _emit();
      }
    } finally {
      if (_requestId == requestId) _cancel = null;
      WorldbookGenerationLeaseRegistry.release(novelId, this);
    }
  }

  String _generationErrorMessage(WorldbookGenerationProblem problem) =>
      switch (problem) {
        WorldbookGenerationProblem.inputTooLarge =>
          '输入内容超出 2800 tokens 预算上限（按 UTF-8 字节保守上界计算），请缩短描述或减少勾选资料。',
        WorldbookGenerationProblem.tooManyConstantEntries =>
          '生成结果被拒绝：常驻条目超过 2 条。',
        WorldbookGenerationProblem.invalidKeywords =>
          '生成结果被拒绝：关键词数量、长度或触发模式不合法。',
        _ => '生成结果被拒绝：${problem.name}。',
      };

  /// Revalidates the current selection. Returns the first problem so the UI
  /// can point at the exact candidate; commit stays blocked while it is set.
  void _revalidate() {
    editError = null;
    final constantCount = [
      for (final index in selected)
        if (index >= 0 &&
            index < candidates.length &&
            candidates[index].constant)
          index
    ].length;
    for (final index in selected.toList()..sort()) {
      if (index < 0 || index >= candidates.length) continue;
      try {
        validateWorldbookGenerationCandidate(candidates[index],
            location: '[${index + 1}]');
      } on WorldbookGenerationException catch (problem) {
        editError = '第 ${index + 1} 条：${_editProblemText(problem.problem)}';
        return;
      }
    }
    if (constantCount > worldbookGenerationMaxConstantEntries) {
      editError = '最多允许 2 条常驻条目，当前 $constantCount 条。';
    }
  }

  String _editProblemText(WorldbookGenerationProblem problem) =>
      switch (problem) {
        WorldbookGenerationProblem.invalidText => '标题需 1–40 字、正文需 1–350 字。',
        WorldbookGenerationProblem.invalidKeywords =>
          '关键词模式需 1–6 个关键词，每个 1–32 字；常驻条目不能带关键词。',
        WorldbookGenerationProblem.invalidMode => '触发模式只能是 constant 或 keyword。',
        _ => problem.name,
      };

  bool updateCandidate(int index, WorldbookGenerationCandidate value) {
    if (state != WorldbookGenerationState.preview ||
        index < 0 ||
        index >= candidates.length) {
      return false;
    }
    final next = [...candidates];
    next[index] = value;
    candidates = List.unmodifiable(next);
    _revalidate();
    _emit();
    return true;
  }

  bool setCandidateMode(int index, String mode) {
    if (state != WorldbookGenerationState.preview ||
        index < 0 ||
        index >= candidates.length ||
        !const {'constant', 'keyword'}.contains(mode)) {
      return false;
    }
    final current = candidates[index];
    return updateCandidate(
      index,
      current.copyWith(
        mode: mode,
        keywords: mode == 'constant' ? const [] : current.keywords,
      ),
    );
  }

  bool setCandidateEnabled(int index, bool enabled) {
    if (state != WorldbookGenerationState.preview ||
        index < 0 ||
        index >= candidates.length) {
      return false;
    }
    return updateCandidate(index, candidates[index].copyWith(enabled: enabled));
  }

  bool setCandidateKeywords(int index, List<String> keywords) {
    if (state != WorldbookGenerationState.preview ||
        index < 0 ||
        index >= candidates.length) {
      return false;
    }
    return updateCandidate(
        index,
        candidates[index].copyWith(keywords: [
          for (final keyword in keywords)
            if (keyword.trim().isNotEmpty) keyword.trim(),
        ]));
  }

  bool removeCandidate(int index) {
    if (state != WorldbookGenerationState.preview ||
        index < 0 ||
        index >= candidates.length) {
      return false;
    }
    final next = [...candidates]..removeAt(index);
    candidates = List.unmodifiable(next);
    selected = {
      for (final old in selected)
        if (old != index) old > index ? old - 1 : old,
    };
    _revalidate();
    _emit();
    return true;
  }

  void setSelected(int index, bool value) {
    if (state != WorldbookGenerationState.preview ||
        index < 0 ||
        index >= candidates.length) {
      return;
    }
    selected = {...selected};
    if (value) {
      selected.add(index);
    } else {
      selected.remove(index);
    }
    _revalidate();
    _emit();
  }

  void selectAll(bool value) {
    if (state != WorldbookGenerationState.preview) return;
    selected =
        value ? {for (var i = 0; i < candidates.length; i++) i} : <int>{};
    _revalidate();
    _emit();
  }

  Future<WorldbookCommitReceipt> commit({required String name}) async {
    if (!canCommit || name.trim().isEmpty) {
      return const WorldbookCommitReceipt(WorldbookCommitStatus.notSubmitted);
    }
    final selectedIndices = selected.toList()..sort();
    final toSave = [for (final index in selectedIndices) candidates[index]];
    for (final candidate in toSave) {
      try {
        validateWorldbookGenerationCandidate(candidate);
      } on WorldbookGenerationException {
        _revalidate();
        _emit();
        return const WorldbookCommitReceipt(WorldbookCommitStatus.rejected);
      }
    }
    state = WorldbookGenerationState.committing;
    commitStatus = null;
    error = null;
    uncertainCandidates = const [];
    _emit();
    _submittedName = name.trim();
    _submittedCount = toSave.length;
    try {
      _booksBeforeSubmit = {
        for (final book in await gateway.inspect(novelId)) book.id
      };
      final id = await gateway.create(
        novelId: novelId,
        name: name.trim(),
        entries: [for (final candidate in toSave) candidate.toEntry()],
      );
      final book = await gateway.read(novelId: novelId, bookId: id);
      final entries = book?['entries'];
      if (book == null ||
          entries is! List ||
          entries.length != _submittedCount ||
          book['name'] != name.trim()) {
        throw const _CommitReadbackMismatch();
      }
      savedId = id;
      state = WorldbookGenerationState.saved;
      commitStatus = WorldbookCommitStatus.saved;
      _emit();
      return WorldbookCommitReceipt(WorldbookCommitStatus.saved, id: id);
    } on WorldbookManagementScopeException {
      _rejectCommit('当前小说已失效或归属不合法，保存被拒绝；没有创建世界书。');
      return const WorldbookCommitReceipt(WorldbookCommitStatus.rejected);
    } on FormatException {
      _rejectCommit('书名或条目数据不合法，保存被拒绝；没有创建世界书。');
      return const WorldbookCommitReceipt(WorldbookCommitStatus.rejected);
    } on _CommitReadbackMismatch {
      _uncertainCommit('世界书已写入，但按新 ID 回读未通过确认。请只读核实，不要重复提交。');
      return const WorldbookCommitReceipt(WorldbookCommitStatus.uncertain);
    } on Object {
      _uncertainCommit('保存结果不明，未取得可确认的新 ID。请只读核实，不要重复提交。');
      return const WorldbookCommitReceipt(WorldbookCommitStatus.uncertain);
    }
  }

  void _rejectCommit(String message) {
    state = WorldbookGenerationState.preview;
    commitStatus = WorldbookCommitStatus.rejected;
    error = message;
    _emit();
  }

  void _uncertainCommit(String message) {
    state = WorldbookGenerationState.preview;
    commitStatus = WorldbookCommitStatus.uncertain;
    error = message;
    _emit();
  }

  /// Read-only check after an uncertain receipt. It never resubmits and never
  /// adopts a book by name alone; it only reports what a read can see.
  Future<void> recheckUncertain() async {
    if (commitStatus != WorldbookCommitStatus.uncertain) return;
    try {
      final books = await gateway.inspect(novelId);
      final name = _submittedName;
      final matches = [
        for (final book in books)
          if (book.name == name &&
              book.entryCount == _submittedCount &&
              !_booksBeforeSubmit.contains(book.id))
            book.id
      ];
      uncertainCandidates = List.unmodifiable(matches);
      error = switch (matches.length) {
        0 => '只读核实没有找到本次新书。请勿重复提交；请返回列表人工核对后再决定。',
        1 => '只读核实找到 1 本新书 · ID：${matches.single}。请返回列表打开核对；不会自动重试。',
        _ => '只读核实找到 ${matches.length} 本同名同条数的新书，无法唯一确认。请人工核对；不会自动重试。',
      };
    } on Object {
      error = '只读核实失败；保存结果仍不明确。请勿重复提交，请返回列表核对。';
    }
    _emit();
  }

  bool cancel() {
    if (!canCancel) return false;
    _cancel?.cancel();
    _requestId = newId();
    _cancel = null;
    state = WorldbookGenerationState.idle;
    error = null;
    WorldbookGenerationLeaseRegistry.release(novelId, this);
    _emit();
    return true;
  }
}

class _CommitReadbackMismatch implements Exception {
  const _CommitReadbackMismatch();
}
