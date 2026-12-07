import 'dart:async';
import 'dart:convert';

import '../api.dart';
import '../core/manuscript.dart';
import '../core/util.dart';
import '../core/writing_agent.dart';
import 'last_activity_store.dart';
import 'observable.dart';
import 'provider_settings.dart';
import 'writing_agent_session.dart';
import 'writing_session.dart';

class WritingChapterSummary {
  const WritingChapterSummary({
    required this.id,
    required this.title,
    required this.content,
    required this.summary,
    required this.revision,
    required this.sort,
    required this.volume,
    required this.updatedAt,
  });

  factory WritingChapterSummary.fromRow(Map<String, dynamic> row) =>
      WritingChapterSummary(
        id: row['id'] as String,
        title: row['title'] as String,
        content: row['content'] as String,
        summary: row['summary'] as String,
        revision: row['revision'] as int,
        sort: row['sort'] as int,
        volume: row['volume'] as String,
        updatedAt: DateTime.parse(row['updated_at'] as String),
      );

  final String id, title, content, summary, volume;
  final int revision, sort;
  final DateTime updatedAt;

  int get wordCount => content.replaceAll(RegExp(r'\s+'), '').runes.length;
}

class WritingCardChoice {
  const WritingCardChoice(this.id, this.name, this.revisionId, this.sourceStatus);

  final String id, name;
  final String? revisionId;

  /// The material projection may omit revision provenance.
  final String? sourceStatus;
}

class WritingWorldbookChoice {
  const WritingWorldbookChoice(this.id, this.name);

  final String id, name;
}

class WritingReferenceChoices {
  WritingReferenceChoices({
    required Iterable<WritingChapterSummary> chapters,
    required Iterable<WritingCardChoice> cards,
    required Iterable<WritingWorldbookChoice> worldbooks,
  })  : chapters = List.unmodifiable(chapters),
        cards = List.unmodifiable(cards),
        worldbooks = List.unmodifiable(worldbooks);

  final List<WritingChapterSummary> chapters;
  final List<WritingCardChoice> cards;
  final List<WritingWorldbookChoice> worldbooks;
}

enum WritingProposalKind { chapterReplace, characterCreate }

class WritingProposalView {
  const WritingProposalView({
    required this.id,
    required this.requestId,
    required this.state,
    required this.kind,
    required this.summary,
    this.targetId,
    this.expectedRevision,
    this.proposedContent,
    this.characterName,
    this.characterDescription,
    this.characterPersonality,
    this.originalTitle,
    this.originalContent,
    this.originalRevision,
  });

  final String id, requestId, state, summary;
  final WritingProposalKind kind;
  final String? targetId, proposedContent;
  final String? characterName, characterDescription, characterPersonality;
  final String? originalTitle, originalContent;
  final int? expectedRevision, originalRevision;

  bool get isChapter => kind == WritingProposalKind.chapterReplace;

  static WritingProposalView _decode(
    Map<String, dynamic> row,
    Map<String, dynamic>? request,
  ) {
    final payload = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
    final kind = switch (payload['kind']) {
      'chapter_replace' => WritingProposalKind.chapterReplace,
      'character_create' => WritingProposalKind.characterCreate,
      _ => throw const FormatException('Unknown writing proposal kind'),
    };
    final isChapter = kind == WritingProposalKind.chapterReplace;
    final targetId = isChapter ? payload['targetId'] as String : null;
    final expectedRevision = isChapter ? payload['expectedRevision'] as int : null;
    Map<String, dynamic>? original;
    int? originalRevision;
    if (isChapter && request != null) {
      final snapshot =
          jsonDecode(request['snapshot'] as String) as Map<String, dynamic>;
      final item = (snapshot['items'] as List)
          .whereType<Map<String, dynamic>>()
          .where((item) => item['kind'] == 'chapter' && item['id'] == targetId)
          .firstOrNull;
      if (item != null) {
        original =
            jsonDecode(item['payloadJson'] as String) as Map<String, dynamic>;
        originalRevision = item['chapterRevision'] as int?;
      }
    }
    return WritingProposalView(
      id: row['id'] as String,
      requestId: row['requestId'] as String,
      state: row['state'] as String,
      kind: kind,
      summary: payload['summary'] as String? ?? '',
      targetId: targetId,
      expectedRevision: expectedRevision,
      proposedContent: isChapter ? payload['content'] as String : null,
      characterName: payload['name'] as String?,
      characterDescription: payload['description'] as String?,
      characterPersonality: payload['personality'] as String?,
      originalTitle: original?['title'] as String?,
      originalContent: original?['content'] as String?,
      originalRevision: originalRevision,
    );
  }
}

enum WritingProposalApplyStatus {
  idle,
  applying,
  applied,
  appliedNeedsRefresh,
  draftNotCommitted,
  revisionConflict,
  notApplicable,
  outcomeUnverified,
}

class WritingProposalReviewController extends ObservableState {
  WritingProposalReviewController({
    required this.api,
    required this.novelId,
    required this.sessionId,
    required this.proposalId,
    this.flushActiveTarget,
    this.onApplied,
  });

  final ApiClient api;
  final String novelId, sessionId, proposalId;
  final Future<WritingFlushOutcome> Function()? flushActiveTarget;
  final Future<void> Function()? onApplied;

  bool loading = true, applying = false;
  WritingProposalView? proposal;
  String? loadError;
  bool targetReadFailed = false;
  String? targetReadError;
  String? currentTargetTitle, currentTargetContent;
  int? currentTargetRevision;
  String? errorMessage;
  WritingProposalApplyStatus applyStatus = WritingProposalApplyStatus.idle;
  bool _disposed = false, _conflictDetected = false;
  int _readEpoch = 0;

  bool get revisionConflict =>
      proposal?.isChapter == true &&
      !targetReadFailed &&
      (_conflictDetected ||
          (currentTargetRevision != null &&
              currentTargetRevision != proposal?.expectedRevision));
  bool get appliedNeedsRefresh =>
      applyStatus == WritingProposalApplyStatus.appliedNeedsRefresh;
  bool get canApply =>
      !_disposed &&
      !loading &&
      !applying &&
      loadError == null &&
      proposal?.state == 'pending' &&
      !targetReadFailed &&
      !revisionConflict &&
      !appliedNeedsRefresh &&
      applyStatus != WritingProposalApplyStatus.applied &&
      applyStatus != WritingProposalApplyStatus.outcomeUnverified;

  bool _isCurrent(int epoch) => !_disposed && epoch == _readEpoch;

  Future<void> load() async {
    if (_disposed || applying) return;
    await _load();
  }

  Future<void> _load() async {
    final epoch = ++_readEpoch;
    loading = true;
    loadError = null;
    notifyListeners();
    try {
      final rows = await api.listWritingAgentProposals(novelId, sessionId);
      final row = rows.firstWhere((row) => row['id'] == proposalId);
      final requests = await api.listWritingAgentRequests(novelId, sessionId);
      final request = requests
          .where((request) => request['id'] == row['requestId'])
          .firstOrNull;
      final next = WritingProposalView._decode(row, request);
      if (!_isCurrent(epoch)) return;
      proposal = next;
      await _readTarget(epoch);
      if (!_isCurrent(epoch)) return;
      if (applyStatus == WritingProposalApplyStatus.outcomeUnverified) {
        errorMessage = null;
        if (next.state == 'accepted') {
          _requireRefresh();
        } else {
          applyStatus = WritingProposalApplyStatus.idle;
        }
      }
    } catch (_) {
      if (_isCurrent(epoch)) loadError = '提案读取失败，请重试。';
    } finally {
      if (_isCurrent(epoch)) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> _readTarget(int epoch) async {
    final target = proposal?.targetId;
    if (target == null) return;
    try {
      final current = await api.getWritingChapter(novelId, target);
      final title = current['title'] as String;
      final content = current['content'] as String;
      final revision = current['revision'] as int;
      if (!_isCurrent(epoch)) return;
      currentTargetTitle = title;
      currentTargetContent = content;
      currentTargetRevision = revision;
      targetReadFailed = false;
      targetReadError = null;
    } catch (_) {
      if (!_isCurrent(epoch)) return;
      targetReadFailed = true;
      targetReadError = '当前章节读取失败';
    }
  }

  Future<void> retryTargetRead() async {
    if (_disposed || applying) return;
    if (proposal == null || loadError != null) {
      await load();
      return;
    }
    final epoch = ++_readEpoch;
    loading = true;
    notifyListeners();
    await _readTarget(epoch);
    if (_isCurrent(epoch)) {
      loading = false;
      notifyListeners();
    }
  }

  Future<WritingProposalApplyStatus> apply() async {
    if (!canApply) return WritingProposalApplyStatus.notApplicable;
    applying = true;
    applyStatus = WritingProposalApplyStatus.applying;
    errorMessage = null;
    notifyListeners();
    try {
      final flush = flushActiveTarget;
      if (proposal!.isChapter && flush != null) {
        final outcome = await flush();
        final draftError = switch (outcome) {
          WritingFlushOutcome.committed => null,
          WritingFlushOutcome.draftOnlyConflict => '当前章节存在修订冲突，请先对照处理后再应用提案。',
          WritingFlushOutcome.draftOnlyBodyFailed => '当前草稿已保存，请重试保存正文后再应用提案。',
          WritingFlushOutcome.draftUnsaved => '当前草稿尚未保存，提案已保留。',
          WritingFlushOutcome.notLoaded => '请先打开并保存当前章节，再应用提案。',
        };
        if (draftError != null) {
          errorMessage = draftError;
          return applyStatus = WritingProposalApplyStatus.draftNotCommitted;
        }
      }
      if (_disposed) return WritingProposalApplyStatus.notApplicable;
      await api.acceptWritingAgentProposal(novelId, sessionId, proposalId);
      // Acceptance is confirmed even if updating the editor or assistant fails.
      try {
        await onApplied?.call();
      } catch (_) {
        _requireRefresh();
        return applyStatus;
      }
      return applyStatus = WritingProposalApplyStatus.applied;
    } on ChapterConflictException {
      applyStatus = WritingProposalApplyStatus.revisionConflict;
      _conflictDetected = true;
      await _readTarget(++_readEpoch);
      return applyStatus;
    } catch (_) {
      errorMessage = '应用结果未能确认，提案已保留，请重新读取。';
      return applyStatus = WritingProposalApplyStatus.outcomeUnverified;
    } finally {
      applying = false;
      notifyListeners();
    }
  }

  void _requireRefresh() {
    applyStatus = WritingProposalApplyStatus.appliedNeedsRefresh;
    errorMessage = '提案已应用，正文读取失败，请重新读取。';
  }

  Future<bool> reloadAfterApply() async {
    if (_disposed || applying || !appliedNeedsRefresh) return false;
    applying = true;
    notifyListeners();
    try {
      await onApplied?.call();
      if (_disposed) return false;
      await _load();
      if (_disposed || loadError != null || targetReadFailed) return false;
      applyStatus = WritingProposalApplyStatus.applied;
      errorMessage = null;
      return true;
    } catch (_) {
      return false;
    } finally {
      applying = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class WritingWorkbenchController extends ObservableState {
  WritingWorkbenchController({
    required this.api,
    required this.novelId,
    this.resolveModel,
  });

  final ApiClient api;
  final String novelId;
  final WritingModelResolver? resolveModel;
  String novelTitle = '';
  List<WritingChapterSummary> chapters = const [];
  WritingController? _writer;
  WritingController? get writer => _writer;
  String? get activeChapterId => _writer?.chapterId;
  WritingAgentController? _agent;
  WritingAgentController? get agent => _agent;
  bool loading = true, loadingAgent = false, openingChapter = false;
  String? loadError, chapterRefreshError, chapterOpenError, agentError;
  bool _disposed = false, _sending = false;
  int _readEpoch = 0, _openEpoch = 0;
  String? _openingChapterId, _autoReference;
  Future<void> _openTail = Future.value();
  Future<void>? _agentTransition, _agentReset;

  Future<void> loadInitial({String? initialChapterId, String? initialNovelName}) async {
    if (_disposed) return;
    final epoch = ++_readEpoch;
    final openEpoch = _openEpoch;
    if (novelTitle.isEmpty) novelTitle = initialNovelName ?? '';
    loading = true;
    loadError = null;
    notifyListeners();
    try {
      final novels = await api.listNovels();
      final novel = novels.where((row) => row['id'] == novelId).firstOrNull;
      final nextTitle = novel?['name'] as String?;
      final nextChapters = await _readChapters();
      bool exists(String? id) => nextChapters.any((chapter) => chapter.id == id);
      var target = initialChapterId;
      if (!exists(target)) {
        try {
          target = await api.recentWritingChapter(novelId);
        } catch (_) {
          target = null;
        }
      }
      if (!exists(target)) target = nextChapters.firstOrNull?.id;
      if (_disposed || epoch != _readEpoch) return;
      if (nextTitle != null && nextTitle.isNotEmpty) novelTitle = nextTitle;
      chapters = nextChapters;
      chapterRefreshError = null;
      if (openEpoch == _openEpoch && writer == null) {
        if (target == null) {
          _rememberActivity();
        } else {
          await openChapter(target);
        }
      }
    } catch (error) {
      if (!_disposed && epoch == _readEpoch) {
        loadError = '暂时无法打开写作台：$error';
      }
    } finally {
      if (!_disposed && epoch == _readEpoch) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<List<WritingChapterSummary>> _readChapters() async => List.unmodifiable(
      (await api.listChapters(novelId)).map(WritingChapterSummary.fromRow));

  Future<void> refreshChapters() async {
    if (_disposed) return;
    final epoch = ++_readEpoch;
    try {
      final next = await _readChapters();
      if (_disposed || epoch != _readEpoch) return;
      chapters = next;
      chapterRefreshError = null;
    } catch (_) {
      if (_disposed || epoch != _readEpoch) return;
      chapterRefreshError = '章节列表刷新失败，请重试。';
    } finally {
      if (!_disposed && epoch == _readEpoch) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<bool> openChapter(String chapterId, {bool reload = false}) {
    if (_disposed) return Future.value(false);
    final epoch = ++_openEpoch;
    _openingChapterId = chapterId;
    openingChapter = true;
    chapterOpenError = null;
    final next = _openTail.then((_) => _openChapter(chapterId, epoch, reload));
    _openTail = next.then<void>((_) {}, onError: (Object _) {});
    notifyListeners();
    return next;
  }

  bool _isOpenCurrent(int epoch) => !_disposed && epoch == _openEpoch;

  Future<bool> _openChapter(String chapterId, int epoch, bool reload) async {
    if (!_isOpenCurrent(epoch)) return false;
    final previous = writer;
    WritingController? candidate;
    try {
      if (!reload && previous?.chapterId == chapterId) {
        return previous!.hasLoadedBody;
      }
      if (previous != null) {
        final outcome = await previous.flushDetailed();
        if (!_isOpenCurrent(epoch)) return false;
        if (outcome == WritingFlushOutcome.draftUnsaved ||
            (reload && previous.hasLoadedBody && !previous.bodySaved)) {
          chapterOpenError = '当前草稿仍有待处理的改动，请先处理后再打开章节。';
          return false;
        }
      }
      final next = candidate =
          WritingController(api: api, novelId: novelId, chapterId: chapterId);
      await next.load();
      if (!_isOpenCurrent(epoch)) return false;
      if (!next.hasLoadedBody) chapterOpenError = next.openingError;
      if (previous != null &&
          (!next.hasLoadedBody || !previous.durable ||
              (reload && previous.hasLoadedBody && !previous.bodySaved))) {
        chapterOpenError = next.openingError ?? '请先保存当前草稿，再打开章节。';
        return false;
      }
      _replaceWriter(next);
      candidate = null;
      _rememberActivity();
      _syncAgentSelection();
      return next.hasLoadedBody;
    } finally {
      candidate?.dispose();
      if (_isOpenCurrent(epoch)) {
        _openingChapterId = null;
        openingChapter = false;
        notifyListeners();
      }
    }
  }

  void _replaceWriter(WritingController? next) {
    final previous = _writer;
    previous?.removeListener(notifyListeners);
    _writer = next;
    next?.addListener(notifyListeners);
    previous?.dispose();
  }

  void _rememberActivity() => unawaited(LastActivityStore.save(LastActivity.writing(
      novelId: novelId, novelName: novelTitle, chapterId: activeChapterId)));

  Future<String> createChapter({required String title, String content = ''}) async {
    final id = await api.createChapter(novelId: novelId, title: title, content: content);
    await refreshChapters();
    await openChapter(id);
    return id;
  }

  Future<void> renameChapter(String id, String nextTitle) async {
    final current = activeChapterId == id ? writer : null;
    if (current != null &&
        await current.flushDetailed() != WritingFlushOutcome.committed) {
      throw StateError('请先处理当前草稿，再重命名章节。');
    }
    final fresh = await api.getWritingChapter(novelId, id);
    await api.saveChapter(
      id: id, expectedRevision: fresh['revision'] as int, title: nextTitle,
    );
    await refreshChapters();
    if (activeChapterId == id && writer?.bodySaved == true) {
      await openChapter(id, reload: true);
    }
  }

  Future<void> deleteChapter(String id) async {
    await api.deleteChapter(id);
    if (_disposed) return;
    if (_openingChapterId == id) {
      ++_openEpoch;
      _openingChapterId = null;
      openingChapter = false;
    }
    if (activeChapterId == id) {
      _replaceWriter(null);
      _syncAgentSelection();
    }
    chapters = List.unmodifiable(chapters.where((chapter) => chapter.id != id));
    notifyListeners();
    await refreshChapters();
    if (activeChapterId == null && !openingChapter && chapters.isNotEmpty) {
      await openChapter(chapters.first.id);
    } else if (activeChapterId == null && !openingChapter) {
      _rememberActivity();
    }
  }

  Future<WritingReferenceChoices> loadReferenceChoices() async {
    final choices = await api.writingAgentMaterialChoices(novelId);
    return WritingReferenceChoices(
      chapters: choices['chapters']!.map(WritingChapterSummary.fromRow),
      cards: choices['cards']!.map((row) => WritingCardChoice(
          row['id'] as String, row['name'] as String,
          row['revision_id'] as String?, row['source_status'] as String?)),
      worldbooks: choices['worldbooks']!.map((row) =>
          WritingWorldbookChoice(row['id'] as String, row['name'] as String)),
    );
  }

  void setReferenceSelection(WritingAgentSelection selection) {
    final current = agent;
    if (current == null || current.busy || current.liveOwnerActive) return;
    _autoReference = null;
    current.edit(current.task, selected: selection);
  }

  void _syncAgentSelection() {
    final current = agent;
    if (current == null || current.liveOwnerActive) return;
    final selection = current.selection;
    final next = selection.chapterIds.where((id) => id != _autoReference).toList();
    final id = activeChapterId;
    _autoReference = null;
    if (id != null && !next.contains(id)) {
      next.insert(0, id);
      _autoReference = id;
    }
    if (!listEquals(next, selection.chapterIds)) {
      current.edit(current.task, selected: WritingAgentSelection(
        chapterIds: next, cards: selection.cards, worldbookIds: selection.worldbookIds,
      ));
    }
  }

  Future<void> ensureAgentSession() {
    if (_disposed) return Future.value();
    return _agentReset ??
        (_agentTransition ??= _loadAgent(reset: false)
            .whenComplete(() => _agentTransition = null));
  }

  Future<void> resetAgentSession() => _agentReset ??=
      _resetAgent().whenComplete(() => _agentReset = null);

  Future<void> _resetAgent() async {
    await _agentTransition;
    if (_disposed) return;
    await _loadAgent(reset: true);
  }

  Future<void> _loadAgent({required bool reset}) async {
    if (!reset && agent != null) {
      if (agent!.openingError != null) await agent!.retry();
      return;
    }
    loadingAgent = true;
    agentError = null;
    notifyListeners();
    WritingAgentController? candidate;
    try {
      final sessions = reset
          ? const <WritingAgentSessionData>[]
          : await api.listWritingAgentSessions(novelId);
      if (_disposed) return;
      final session = sessions.firstOrNull ??
          await api.createWritingAgentSession(
            novelId: novelId, operationId: newId(),
            name: reset ? '写作助手' : '默认写作助手',
          );
      if (_disposed) return;
      final next = candidate = WritingAgentController(
          api: api, novelId: novelId, sessionId: session.id, resolver: resolveModel);
      await next.load();
      if (_disposed) return;
      final previous = agent;
      await previous?.stop();
      if (_disposed) return;
      previous?.removeListener(notifyListeners);
      previous?.dispose();
      _agent = next;
      candidate = null;
      next.addListener(notifyListeners);
      _autoReference = null;
      _syncAgentSelection();
    } catch (error) {
      agentError = '写作助手初始化失败：$error';
    } finally {
      candidate?.dispose();
      loadingAgent = false;
      notifyListeners();
    }
  }

  Future<List<String>> loadAvailableModels() async =>
      (await ProviderSettingsService().models())
          .where((row) => row['enabled'] == true)
          .map((row) => row['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();

  List<WritingProposalView> get pendingProposals {
    final current = agent;
    if (current == null) return const [];
    final requests = {for (final row in current.requests) row['id']: row};
    final pending = <WritingProposalView>[];
    for (final row in current.proposals.where((row) => row['state'] == 'pending')) {
      try {
        pending.add(WritingProposalView._decode(row, requests[row['requestId']]));
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      }
    }
    return List.unmodifiable(pending);
  }

  List<WritingAgentRequestSummary> get recoverableRequests =>
      agent?.recoverableRequests ?? const [];

  bool restoreRequestDraft(String requestId) {
    final current = agent;
    if (current == null || current.liveOwnerActive ||
        !current.restoreRequestDraft(requestId)) {
      return false;
    }
    _autoReference = null;
    return true;
  }

  WritingProposalReviewController openProposalReview(
    String proposalId, {
    required bool Function() isComposing,
    required Future<void> Function(String targetId) onTargetChapterReloaded,
  }) {
    final current = agent;
    if (current == null) throw StateError('写作助手尚未打开。');
    late final WritingProposalReviewController review;
    review = WritingProposalReviewController(
      api: api,
      novelId: novelId,
      sessionId: current.sessionId,
      proposalId: proposalId,
      flushActiveTarget: () async {
        final active = writer;
        if (active == null || active.chapterId != review.proposal?.targetId) {
          return WritingFlushOutcome.committed;
        }
        if (isComposing()) return WritingFlushOutcome.draftUnsaved;
        return active.flushDetailed();
      },
      onApplied: () async {
        if (_disposed) return;
        final targetId = review.proposal?.targetId;
        if (identical(agent, current)) await current.refresh();
        if (_disposed) return;
        if (targetId != null && activeChapterId == targetId) {
          if (writer?.bodySaved != true || isComposing()) {
            throw StateError('当前编辑器仍有待处理的输入。');
          }
          if (!await openChapter(targetId, reload: true)) {
            throw StateError('章节读取失败。');
          }
          await onTargetChapterReloaded(targetId);
        }
        await refreshChapters();
      },
    );
    return review;
  }

  /// Returns a composer notice when the request could not be submitted.
  Future<String?> sendToAgent({
    required String task,
    bool allowDraft = true,
    String narrativeStyle = '默认',
    String? modelOverride,
    String? excerpt,
    String? excerptChapterId,
    int? excerptRevision,
    bool Function()? isComposing,
  }) async {
    final current = agent;
    final active = writer;
    if (_disposed ||
        _sending ||
        current == null ||
        current.busy ||
        task.trim().isEmpty) {
      return null;
    }
    _sending = true;
    try {
      if (active != null) {
        if (isComposing?.call() == true) {
          return '请先保存当前章节，再发送给助手。';
        }
        final outcome = await active.flushDetailed();
        if (outcome == WritingFlushOutcome.draftOnlyConflict) {
          return '当前章节存在修订冲突，请先对照处理后再发送给助手。';
        }
        if (outcome != WritingFlushOutcome.committed ||
            isComposing?.call() == true ||
            !active.bodySaved) {
          return '请先保存当前章节，再发送给助手。';
        }
      }
      if (_disposed ||
          !identical(writer, active) ||
          !identical(agent, current) ||
          current.busy ||
          openingChapter ||
          loadingAgent) {
        return null;
      }
      if (current.liveOwnerActive) {
        return '此会话正在生成，请等待生成结束后重新读取。';
      }
      if (current.openingError case final error?) return error;
      final savedExcerpt = current.excerpt;
      final selectedText = excerpt ?? (savedExcerpt?['text'] as String?);
      final selectedChapter = excerpt == null
          ? (savedExcerpt?['chapterId'] as String?)
          : excerptChapterId ?? active?.chapterId;
      final selectedRevision = excerpt == null
          ? (savedExcerpt?['revision'] as int?)
          : excerptRevision;
      if (selectedText != null &&
          (selectedText.isEmpty ||
              active == null ||
              active.chapterId != selectedChapter ||
              (selectedRevision != null && selectedRevision != active.revision) ||
              !active.content.contains(selectedText))) {
        return '所选片段已变化，请回正文重新选段。';
      }
      current.excerpt = selectedText == null
          ? null
          : {
              'chapterId': active!.chapterId,
              'revision': active.revision,
              'text': selectedText,
            };
      if (modelOverride != null) current.model = modelOverride;
      final hints = [
        if (!allowDraft) '权限：仅提供只读建议与修改方案，不要直接输出重写替换稿',
        if (narrativeStyle != '默认') '文风偏好：$narrativeStyle',
      ];
      final raw = task.trim();
      final prefix = hints.isEmpty ? '' : '[${hints.join('；')}]\n';
      current.edit(raw.startsWith(prefix) ? raw : '$prefix$raw');
      await current.send(allowDraft: allowDraft);
      return null;
    } finally {
      _sending = false;
    }
  }

  Future<WritingChapterSummary?> readConflictTarget() async {
    final active = writer;
    if (active == null || !active.conflict) return null;
    await active.refreshRemote();
    final remote = active.remote;
    return identical(active, writer) && remote != null
        ? WritingChapterSummary.fromRow(remote)
        : null;
  }

  /// The optional revision is the one the caller displayed for confirmation.
  Future<bool> resolveConflictKeepDraft({int? comparedRevision}) async {
    final active = writer;
    if (active == null || !active.conflict) return false;
    final revision = comparedRevision ??
        (await readConflictTarget())?.revision;
    if (!identical(active, writer) || revision == null ||
        active.remote?['revision'] != revision || !active.conflict) {
      return false;
    }
    await active.saveAfterComparison(revision);
    if (!active.bodySaved) return false;
    await refreshChapters();
    return true;
  }

  Future<String?> saveConflictDraftAsNewChapter() async {
    final active = writer;
    if (active == null || !active.conflict) return null;
    final id = await active.saveAsChapter();
    if (id != null) {
      await refreshChapters();
      if (identical(active, writer) && !openingChapter) await openChapter(id);
    }
    return id;
  }

  @override
  void dispose() {
    _disposed = true;
    final active = _writer;
    _writer = null;
    if (active != null) {
      active.removeListener(notifyListeners);
      unawaited(active.flushDetailed().whenComplete(active.dispose));
    }
    _agent?.removeListener(notifyListeners);
    _agent?.dispose();
    _agent = null;
    super.dispose();
  }
}
