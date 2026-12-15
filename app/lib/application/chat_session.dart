import 'dart:async';

import 'observable.dart';

import '../api/chat_contract.dart';
import '../models.dart';
import '../core/util.dart' show newId;
import '../core/persona.dart';
import '../core/prompt.dart' show promptMacroContext;
import '../core/regex.dart';
import '../core/chat/message_version_history.dart';
import '../core/chat/chat_recovery_identity.dart';

export '../core/chat/message_version_history.dart'
    show MessageVersionHistory, MessageCompletion, StoredMessageVersion;

enum ChatPhase { idle, generating, stopping, reconciling }

enum _RetrySource { other, continuation, emptyGroupContinuation }

const _continueSpeakerPrompt = '请先在「同行的人」选择失败角色，再点「继续故事」。';

/// Application-side scope rejection before any provider request is started.
class ChatTurnPreflightFailure extends StateError {
  ChatTurnPreflightFailure(super.message);
}

class ChatFeedback {
  final String message;
  final String? action;
  final String? errorCode;
  final bool error;
  const ChatFeedback(this.message,
      {this.action, this.errorCode, this.error = false});
}

/// An editor owns this frozen target, never the page's current selection.
class ChatMessageEdit {
  final String sessionId, storyLineId, messageId, original, identity;
  final bool publishQuarantine;
  String get initialText => original;
  const ChatMessageEdit._(this.sessionId, this.storyLineId, this.messageId,
      this.original, this.identity,
      {this.publishQuarantine = false});
}

enum ChatMessageEditResult { saved, failed, stale }

/// A snapshot is replaced as a whole; views never mutate controller collections.
class ChatViewState {
  final String sessionName;
  final List<String> memberIds;
  final String storyLineId;
  final List<StoryLine> storyLines;
  final List<ChatMessage> messages;
  final Map<String, String> names;
  final Map<String, String> avatars;
  final Map<String, ({int count, int index})> groups;
  final Map<String, MessageCompletion> completions;
  final List<Map<String, String>> choices;
  final String draft;
  final String? selectedSpeaker;
  final bool retryNeedsSpeakerSelection;
  final ChatPhase phase;
  final bool preparingTurn;
  final bool loading;
  final bool ready;
  final bool awaitingConfirmation;
  final bool foreground;
  final bool interaction;
  final bool autoMode;
  final bool automaticInteractionLocked;
  final int autoTicks;
  final int? streamingIndex;
  final ChatFeedback? feedback;
  final String? notice;
  final int noticeSequence;
  const ChatViewState({
    required this.sessionName,
    required this.memberIds,
    required this.storyLineId,
    required this.storyLines,
    required this.messages,
    required this.names,
    required this.avatars,
    required this.groups,
    this.completions = const {},
    required this.choices,
    required this.draft,
    required this.selectedSpeaker,
    this.retryNeedsSpeakerSelection = false,
    required this.phase,
    this.preparingTurn = false,
    required this.loading,
    required this.ready,
    required this.awaitingConfirmation,
    required this.foreground,
    required this.interaction,
    required this.autoMode,
    this.automaticInteractionLocked = false,
    required this.autoTicks,
    required this.streamingIndex,
    required this.feedback,
    required this.notice,
    required this.noticeSequence,
  });
  bool get busy => phase != ChatPhase.idle;
  bool get canSend =>
      ready &&
      foreground &&
      !awaitingConfirmation &&
      !busy &&
      !loading &&
      !interaction &&
      !automaticInteractionLocked;
  bool get canRetry =>
      foreground &&
      !busy &&
      !loading &&
      !interaction &&
      !automaticInteractionLocked;
  bool get canChoose => canSend && !autoMode && choices.isNotEmpty;

  /// Same authoritative group snapshot, retained under its established name.
  Map<String, ({int count, int index})> get versionInfo => groups;

  /// Bypass/ledger rows are not AI replies. A later public user row already
  /// depends on the reply, so even the last AI reply becomes read-only then.
  ChatMessage? get lastAiMessage => messages
      .where((m) => m.isAssistant && m.variant == null && !m.quarantined)
      .lastOrNull;
  bool isVersionTarget(ChatMessage message) {
    final last =
        messages.where((m) => m.variant == null && !m.quarantined).lastOrNull;
    return last != null &&
        last.isAssistant &&
        last.messageId != null &&
        last.messageId == message.messageId &&
        last.groupId == message.groupId;
  }

  ({int count, int index}) versionOf(ChatMessage message) =>
      groups[message.groupId] ?? (count: 1, index: 0);
  bool canSwitchVersion(ChatMessage message) =>
      canSend && isVersionTarget(message);
  bool canSwipeLeft(ChatMessage message) =>
      canSwitchVersion(message) && versionOf(message).index > 0;
  bool canSwipeRight(ChatMessage message) =>
      canSwitchVersion(message) &&
      versionOf(message).index < versionOf(message).count - 1;
  ChatMessage? get streamingMessage =>
      streamingIndex == null ? null : messages[streamingIndex!];
  String get storyLineName =>
      storyLines
          .where((line) => line.id == storyLineId)
          .map((line) => line.name)
          .firstOrNull ??
      '主线';
}

class ChatController extends ObservableState {
  final ChatGateway gateway;
  final MessageVersionHistory? versionHistory;
  final String sessionId;
  List<String> _memberIds;
  List<String> get memberIds => List.unmodifiable(_memberIds);
  final bool group;
  bool _requiresSpeakerSelection;
  bool get requiresSpeakerSelection => _requiresSpeakerSelection;

  /// Formal group Chat holds the mutation gate even between automatic ticks.
  /// Legacy controller consumers retain their pause-on-navigation behavior.
  final bool lockAutomaticInteractions;
  final bool coordinator;
  final PromptProjectionMode promptProjection;
  final Duration autoInterval;
  final int maxAutoTicks;
  final int maxAutoIdle;

  /// Optional durable recovery evidence, outside the business gateway contract.
  final Future<void> Function(ChatTurnRequest request)? beforeTurn;
  final Future<void> Function(ChatTurnResult result)? afterTurn;
  ChatController({
    required this.gateway,
    this.versionHistory,
    required this.sessionId,
    required List<String> memberIds,
    this.group = false,
    bool requiresSpeakerSelection = true,
    this.lockAutomaticInteractions = false,
    this.coordinator = false,
    this.promptProjection = PromptProjectionMode.legacy,
    this.autoInterval = const Duration(seconds: 8),
    this.maxAutoTicks = 50,
    this.maxAutoIdle = 3,
    this.beforeTurn,
    this.afterTurn,
  })  : _memberIds = List.unmodifiable(memberIds),
        _requiresSpeakerSelection = requiresSpeakerSelection {
    _publish();
  }

  void adoptSpeakerRequirement(bool requiresSelection) {
    if (_disposed ||
        state.busy ||
        !group ||
        _requiresSpeakerSelection == requiresSelection) {
      return;
    }
    _requiresSpeakerSelection = requiresSelection;
    _speaker = null;
    _publish();
  }

  late ChatViewState _state;
  ChatViewState get state => _state;
  bool _disposed = false;
  String _name = '';
  String _line = defaultStoryLineId;
  List<StoryLine> _lines = [];
  final _messages = <ChatMessage>[];
  final _names = <String, String>{};
  final _avatars = <String, String>{};
  Map<String, Map<String, dynamic>> _cards = {};
  PlayerPersona _player = const PlayerPersona();
  final _display = <(String, String, int), String>{};
  Map<String, String> _memberRevisions = {};
  final _groups = <String, ({int count, int index})>{};
  Map<String, MessageCompletion> _completions = {};
  List<Map<String, String>> _choices = [];
  String? _choiceLine, _choiceReply, _turnReply;
  int? _choiceEpoch;
  bool _choosing = false;
  void _clearChoices() {
    _choices = [];
    _choiceLine = null;
    _choiceReply = null;
    _choiceEpoch = null;
    _turnReply = null;
  }

  String _draft = '';
  int _draftRevision = 0;
  int? _restoredRevision;
  ({ChatTurnRequest request, _RetrySource source})? _pendingRetry;
  String? _retrySpeaker;
  String? _speaker;
  ChatPhase _phase = ChatPhase.idle;
  bool _loading = true;
  bool _ready = false;
  bool _foreground = true;
  ({
    ChatTurnRequest request,
    ChatTurnResult result,
    int? recoverAt,
    bool manualContinuation,
  })? _uncertain;
  bool _interaction = false;
  bool _messageInspection = false, _editSaving = false;
  ChatMessageEdit? _activeEdit;
  bool _restartConfirmation = false;
  bool _preparingTurn = false;
  ({String text, int revision})? _preparationInput;

  /// Until the recovery evidence is durable, leaving the page must persist
  /// the submitted input too. No on-disk clear may outrun that evidence.
  String get persistenceDraft {
    final pending = _preparationInput;
    return pending != null &&
            _draft.isEmpty &&
            _draftRevision == pending.revision
        ? pending.text
        : _draft;
  }

  int _loadEpoch = 0;
  int _turnEpoch = 0;
  ChatCancellation? _cancel;
  ChatMessage? _streaming;
  final _provisional = <String, ChatMessage>{};
  final _turnRows = <ChatMessage>{};
  Timer? _tokenTimer;
  final _tokens = StringBuffer();
  bool _auto = false;
  bool _autoTickBusy = false;
  int _autoEpoch = 0;
  Timer? _autoTimer;
  int _ticks = 0;
  int _idle = 0;
  ChatFeedback? _feedback;
  Future<void> Function()? _retry;
  String? _notice;
  int _noticeSequence = 0;

  void _publish() {
    if (_disposed) return;
    final streaming = _streaming == null ? -1 : _messages.indexOf(_streaming!);
    final pending = _pendingRetry?.request;
    final retrySource = _pendingRetry?.source;
    final retryNeedsSpeakerSelection = group &&
        !requiresSpeakerSelection &&
        pending != null &&
        pending.skipUserSave &&
        pending.speakerOverride == null &&
        _retry == null &&
        pending.storyLineId == _line &&
        (retrySource == _RetrySource.emptyGroupContinuation ||
            (retrySource == _RetrySource.other &&
                _draft.trim().isNotEmpty &&
                pending.content == _draft.trim()));
    _state = ChatViewState(
      sessionName: _name,
      memberIds: memberIds,
      storyLineId: _line,
      storyLines: List.unmodifiable(_lines),
      messages: List.unmodifiable(_messages.map(_copyMessage)),
      names: Map.unmodifiable(_names),
      avatars: Map.unmodifiable(_avatars),
      groups: Map.unmodifiable(_groups),
      completions: Map.unmodifiable(_completions),
      choices: List.unmodifiable(_choices),
      draft: _draft,
      selectedSpeaker: retryNeedsSpeakerSelection ? _retrySpeaker : _speaker,
      retryNeedsSpeakerSelection: retryNeedsSpeakerSelection,
      phase: _phase,
      preparingTurn: _preparingTurn,
      loading: _loading,
      ready: _ready,
      awaitingConfirmation: _uncertain != null || _restartConfirmation,
      foreground: _foreground,
      interaction: _interaction,
      autoMode: _auto,
      automaticInteractionLocked: _auto && lockAutomaticInteractions,
      autoTicks: _ticks,
      streamingIndex: streaming < 0 ? null : streaming,
      feedback: _feedback,
      notice: _notice,
      noticeSequence: _noticeSequence,
    );
    notifyListeners();
  }

  Future<void> initialize() => refresh();

  void requireRestartConfirmation() {
    _restartConfirmation = true;
    _pauseAuto();
    _publish();
  }

  void acknowledgeRestart() {
    _restartConfirmation = false;
    _publish();
  }

  /// Resolving the line precedes history. A failed line load never falls back
  /// to main or enables a send with an unverified scope.
  Future<void> refresh() async {
    if (_disposed || state.busy || _interaction) return;
    if (_uncertain != null) {
      await _resolveUncertain();
      return;
    }
    final epoch = ++_loadEpoch;
    _clearChoices();
    _pauseAuto();
    _loading = true;
    _ready = false;
    _feedback = null;
    _retry = null;
    _publish();
    try {
      final metadata = await gateway.loadMetadata(sessionId, memberIds);
      if (!_ownsLoad(epoch)) return;
      final lines = await gateway.loadStoryLines(sessionId);
      if (!_ownsLoad(epoch)) return;
      final changed = _line != lines.currentId;
      _line = lines.currentId;
      _lines = lines.lines;
      if (changed) {
        _messages.clear();
        _groups.clear();
        _choices = [];
        _pendingRetry = null;
      }
      final history = await _readHistory(_line);
      if (!_ownsLoad(epoch)) return;
      _applyMetadata(metadata);
      _setHistory(history);
      _ready = true;
    } catch (error) {
      if (_ownsLoad(epoch)) {
        _failure('无法加载对话，输入已保留。$error', refresh, '刷新对话');
      }
    } finally {
      if (_ownsLoad(epoch)) {
        _loading = false;
        _publish();
      }
    }
  }

  bool _ownsLoad(int epoch) => !_disposed && epoch == _loadEpoch;

  /// 界面上显示的正文：按卡里只改显示（markdownOnly）的正则脚本处理，
  /// 保存的原文不变，复制和编辑仍用原文。
  ///
  /// 角色的话用这位角色卡的脚本；玩家的话按成员顺序用每张卡的脚本，同一条
  /// 脚本只运行一次。[depth] 是离最新一条消息的距离（0 为最新）。
  String displayContent(ChatMessage message, {required int depth}) {
    final content = message.content;
    if (content.isEmpty || message.variant != null || _cards.isEmpty) {
      return content;
    }
    final owner = message.isUser ? '' : (message.characterId ?? '');
    if (!message.isUser && !_cards.containsKey(owner)) return content;
    final key = (owner, content, depth);
    final cached = _display[key];
    if (cached != null) return cached;
    if (_display.length > 400) _display.clear();
    var out = content;
    final seen = <String>{};
    for (final entry in _cards.entries) {
      if (!message.isUser && entry.key != owner) continue;
      final scripts = [
        for (final script in cardRegexScripts(entry.value))
          if (regexLayersOf(script).contains(RegexLayer.display) &&
              seen.add(script.toString()))
            script,
      ];
      if (scripts.isEmpty) continue;
      out = applyRegexScripts(out, scripts,
          placement: message.isUser ? 'user_input' : 'ai_output',
          layers: const {RegexLayer.display},
          depth: depth,
          macros: promptMacroContext(entry.value, _player));
    }
    return _display[key] = out;
  }

  void _applyMetadata(ChatMetadata metadata) {
    if (metadata.memberIds.isEmpty ||
        metadata.memberIds.any((id) => !metadata.cards.containsKey(id))) {
      throw StateError('会话成员或角色卡未加载，请更新会话设置后刷新');
    }
    final changed = !listEquals(_memberIds, metadata.memberIds) ||
        !mapEquals(_memberRevisions, metadata.memberRevisions);
    if (changed) _clearChoices();
    if (changed && _auto) {
      _stopAutoWithNotice('成员或角色修订已变化，请核对后重新启动');
    }
    _memberIds = List.unmodifiable(metadata.memberIds);
    _name = metadata.name;
    _names.addAll(metadata.names);
    _avatars.addAll(metadata.avatars);
    _cards = {for (final id in _memberIds) id: metadata.cards[id]!};
    _player = metadata.player;
    _display.clear();
    _memberRevisions = Map.unmodifiable(metadata.memberRevisions);
    if (!_memberIds.contains(_speaker)) _speaker = null;
    final retry = _pendingRetry;
    if (changed && retry != null) {
      _speaker = null;
      _retrySpeaker = null;
      if (retry.source != _RetrySource.other) {
        _pendingRetry = null;
        _retry = null;
        _feedback = const ChatFeedback('会话成员或角色资料已变化。输入和已保存内容已保留。');
        return;
      }
      // Keep knowledge of the already saved user, while dropping the removed
      // speaker/partial target and any implicit replay of successful roles.
      final pending = retry.request;
      _pendingRetry = (
        source: retry.source,
        request: ChatTurnRequest(
            sessionId: sessionId,
            storyLineId: pending.storyLineId,
            content: pending.content,
            cards: _cards,
            characterNames: _names,
            memberRevisions: _memberRevisions,
            coordinator: coordinator,
            requireStrict: pending.requireStrict,
            outputPublicationPolicy: pending.outputPublicationPolicy,
            promptProjection: promptProjection,
            userAlreadySaved: pending.userAlreadySaved,
            savedUserMessageId: pending.savedUserMessageId,
            skipUserSave: pending.skipUserSave),
      );
      _retry = null;
      _feedback = const ChatFeedback('会话成员已变化，请重新选择角色后发送；输入和已保存内容已保留。');
    }
  }

  bool _ownsTurn(int epoch, String line) =>
      !_disposed && epoch == _turnEpoch && line == _line && state.busy;

  void updateDraft(String value) {
    if (_disposed || value == _draft) return;
    _draft = value;
    _draftRevision++;
    _publish();
  }

  /// 当前草稿编辑序号：草稿持久化的水位来源（只读）。
  int get draftRevision => _draftRevision;

  /// Establish the store's lower bound before editing. This is not an edit:
  /// no text, selection, pending recovery token or notification is changed.
  void seedDraftRevision(int floor) {
    if (!_disposed && floor > _draftRevision) _draftRevision = floor;
  }

  /// 播种持久化恢复的草稿（打开会话或故事线切换时）。
  /// 只提升序号不回退；调用方保证此时输入为空或确需覆盖。
  void restoreDraft(String text,
      {int? selectionBase, int? selectionExtent, required int serial}) {
    if (_disposed || text.isEmpty) return;
    _draft = text;
    if (serial > _draftRevision) _draftRevision = serial;
    _publish();
  }

  /// Selection/composing-only edits invalidate pending draft-clear/recovery
  /// decisions without introducing Flutter editing values into application state.
  void noteDraftInteraction() {
    if (!_disposed) _draftRevision++;
  }

  /// Story-line ownership transfer (M2-6A): the composer adopts the target
  /// line's own persisted record. Unlike [updateDraft] this never clears the
  /// old line's file through the observer; the workspace owns the migration
  /// receipt and suppresses its reactive handler while this publishes.
  void adoptDraftForLine(String text, {int? serial}) {
    if (_disposed) return;
    _draft = text;
    if (serial != null && serial > _draftRevision) {
      _draftRevision = serial;
    } else {
      _draftRevision++;
    }
    _publish();
  }

  void selectSpeaker(String id) {
    if (_disposed ||
        (!requiresSpeakerSelection && !state.retryNeedsSpeakerSelection) ||
        !state.canSend ||
        !memberIds.contains(id)) {
      return;
    }
    if (state.retryNeedsSpeakerSelection) {
      _retrySpeaker = id;
    } else {
      _speaker = id;
    }
    _publish();
  }

  /// [userAlreadySaved] is used only after the greeting/first-user transaction.
  /// The loaded history already contains that user row; retries keep this flag.
  Future<void> send({bool userAlreadySaved = false}) async {
    if (_preparingTurn) return;
    if (userAlreadySaved) return sendSavedUser(_draft.trim());
    if (_disposed || _auto || !state.canSend || _draft.trim().isEmpty) return;
    final retry = _pendingRetry;
    final pending = retry?.source == _RetrySource.other ? retry?.request : null;
    if (pending != null &&
        state.retryNeedsSpeakerSelection &&
        _retrySpeaker == null) {
      return;
    }
    if (group && requiresSpeakerSelection && _speaker == null) {
      _failure('请先选择要发言的角色；输入已保留。', null, null);
      _publish();
      return;
    }
    final request = pending != null &&
            pending.storyLineId == _line &&
            pending.content == _draft.trim()
        ? ChatTurnRequest(
            sessionId: sessionId,
            storyLineId: _line,
            content: pending.content,
            cards: _cards,
            characterNames: _names,
            memberRevisions: _memberRevisions,
            coordinator: coordinator,
            requireStrict: pending.requireStrict,
            outputPublicationPolicy: pending.outputPublicationPolicy,
            promptProjection: promptProjection,
            userAlreadySaved: pending.userAlreadySaved,
            savedUserMessageId: pending.savedUserMessageId,
            skipUserSave: pending.skipUserSave,
            speakerOverride: pending.speakerOverride ??
                (group ? _retrySpeaker ?? _speaker : memberIds.firstOrNull),
            replyToMessageId: pending.replyToMessageId,
            directorOperationId:
                pending.requireStrict ? newId() : pending.directorOperationId,
            directorRetry: !pending.requireStrict && pending.directorRetry)
        : _request(_draft.trim(),
            speaker: group ? _speaker : null,
            userAlreadySaved: userAlreadySaved);
    _draft = '';
    _draftRevision++;
    await _run(request, recoverAt: _draftRevision);
  }

  /// Generate for a durable first user row while preserving any newer draft
  /// typed during local creation/metadata loading.
  Future<void> sendSavedUser(String content,
      {String? messageId, bool preserveDraft = false}) async {
    if (_disposed ||
        _auto ||
        _preparingTurn ||
        !state.canSend ||
        content.trim().isEmpty) {
      return;
    }
    int? recovery;
    if (!preserveDraft && _draft.trim() == content.trim()) {
      _draft = '';
      _draftRevision++;
      recovery = _draftRevision;
    }
    await _run(
        _request(content.trim(),
            userAlreadySaved: true, savedUserMessageId: messageId),
        recoverAt: recovery);
  }

  ChatTurnRequest _request(String content,
          {String? speaker,
          String? target,
          bool skipUserSave = false,
          bool resumePartial = false,
          bool extendMessage = false,
          bool userAlreadySaved = false,
          String? savedUserMessageId}) =>
      ChatTurnRequest(
        sessionId: sessionId,
        storyLineId: _line,
        content: content,
        cards: _cards,
        characterNames: _names,
        memberRevisions: _memberRevisions,
        coordinator: coordinator,
        promptProjection: promptProjection,
        speakerOverride: speaker,
        replyToMessageId: target,
        directorOperationId: newId(),
        skipUserSave: skipUserSave,
        userAlreadySaved: userAlreadySaved,
        savedUserMessageId: savedUserMessageId,
        resumePartial: resumePartial,
        extendMessage: extendMessage,
      );

  Future<void> choose(Map<String, String> choice) async {
    if (_disposed || _choosing || _auto || !state.canSend) return;
    final reply =
        _messages.where((m) => m.variant == null && !m.quarantined).lastOrNull;
    if (!_choices.any((c) => identical(c, choice)) ||
        _choiceLine != _line ||
        _choiceEpoch != _turnEpoch ||
        _choiceReply == null ||
        reply?.messageId != _choiceReply ||
        (choice['text'] ?? '').trim().isEmpty) {
      _feedback = const ChatFeedback('选项已失效，请从当前生成结果选择。', error: true);
      _publish();
      return;
    }
    if (group && requiresSpeakerSelection && _speaker == null) {
      _feedback = const ChatFeedback('请先选择要发言的角色。', error: true);
      _publish();
      return;
    }
    if (!beginInteraction()) return;
    _choosing = true;
    var held = true;
    final line = _line;
    final text = choice['text']!;
    _clearChoices();
    _publish(); // Consume before the first await, even if preflight fails.
    try {
      final metadata = await gateway.loadMetadata(sessionId, memberIds);
      if (_disposed ||
          !_foreground ||
          !listEquals(metadata.memberIds, memberIds) ||
          !mapEquals(metadata.memberRevisions, _memberRevisions) ||
          !await _verifyVersionTarget(reply!) ||
          _messages
                  .where((m) => m.variant == null && !m.quarantined)
                  .lastOrNull
                  ?.content !=
              reply.content) {
        if (!_disposed) {
          _feedback =
              const ChatFeedback('选项的会话、故事线或回复已变化，请核对后继续。', error: true);
        }
        return;
      }
      held = false;
      await endInteraction();
      if (_disposed ||
          !_foreground ||
          line != _line ||
          !state.canSend ||
          _auto) {
        return;
      }
      // Same durable recovery/send protocol as user input, while retaining any
      // separately typed draft. No second choice persistence or replay path.
      await _run(_request('【选择：$text】', speaker: group ? _speaker : null));
    } catch (_) {
      if (!_disposed) {
        _failure('无法核实选择结果，未自动重发；原草稿保留。', refresh, '刷新对话');
        _publish();
      }
    } finally {
      if (held) await endInteraction();
      _choosing = false;
    }
  }

  Future<void> regenerate(ChatMessage message) => _generateVersion(message);

  Future<void> resumePartialReply(ChatMessage message) =>
      _generateVersion(message, resumePartial: true);

  /// 继续写：让同一个角色接着最后一条 AI 消息往下写。结果是这条消息的新版本
  /// （原文 + 续写），可以滑回原版。
  Future<void> continueMessage(ChatMessage message) =>
      _generateVersion(message, extendMessage: true);

  Future<void> _generateVersion(ChatMessage message,
      {bool resumePartial = false, bool extendMessage = false}) async {
    if (_disposed || !state.canSend || message.messageId == null) return;
    if (!state.isVersionTarget(message)) {
      _feedback = const ChatFeedback('历史版本仅供查看或复制；后续剧情已依赖这条消息。');
      _publish();
      return;
    }
    message = _messages.firstWhere((m) => m.messageId == message.messageId);
    if (!memberIds.contains(message.characterId)) {
      _failure('该角色已移出会话，请选择当前成员继续对话。输入已保留。', null, null);
      _publish();
      return;
    }
    if (!beginInteraction()) return;
    _clearChoices();
    var verified = false;
    try {
      verified = await _verifyVersionTarget(message);
    } catch (error) {
      if (!_disposed) {
        _ready = false;
        _failure('无法确认消息版本，请刷新后重写。$error', refresh, '刷新结果');
      }
    } finally {
      await endInteraction();
    }
    if (!verified) return;
    await _run(_request(resumePartial || extendMessage ? '[CONTINUED]' : '',
        speaker: message.characterId,
        target: message.messageId,
        resumePartial: resumePartial,
        extendMessage: extendMessage,
        skipUserSave: true));
  }

  /// One explicit continuation uses the existing automatic-turn wire format;
  /// it leaves the player's next-message draft untouched.
  Future<void> continueConversation() async {
    if (_disposed || !state.canSend) return;
    final pending = _pendingRetry;
    if (pending != null &&
        pending.source == _RetrySource.emptyGroupContinuation) {
      await _retryContinuation(pending.request);
      return;
    }
    await _run(
        _request('[Continue the conversation]',
            speaker: group ? _speaker : null, skipUserSave: true),
        manualContinuation: true);
  }

  Future<void> _retryContinuation(ChatTurnRequest pending) async {
    if (!state.canSend || pending.storyLineId != _line) return;
    final speaker = pending.speakerOverride ?? _retrySpeaker;
    if (speaker == null) {
      if (_feedback == null) {
        _feedback = const ChatFeedback(_continueSpeakerPrompt, error: true);
        _publish();
      }
      return;
    }
    if (!memberIds.contains(speaker)) return;
    await _run(
        ChatTurnRequest(
            sessionId: pending.sessionId,
            storyLineId: pending.storyLineId,
            content: pending.content,
            cards: pending.cards,
            characterNames: pending.characterNames,
            memberRevisions: pending.memberRevisions,
            coordinator: pending.coordinator,
            requireStrict: pending.requireStrict,
            outputPublicationPolicy: pending.outputPublicationPolicy,
            promptProjection: pending.promptProjection,
            userAlreadySaved: pending.userAlreadySaved,
            savedUserMessageId: pending.savedUserMessageId,
            skipUserSave: pending.skipUserSave,
            speakerOverride: speaker,
            replyToMessageId: pending.replyToMessageId,
            directorOperationId: pending.directorOperationId,
            directorRetry: pending.directorRetry),
        manualContinuation: true);
  }

  void stop() {
    if (_disposed) return;
    _clearChoices();
    _pauseAuto();
    if (state.busy && _phase != ChatPhase.reconciling) {
      _phase = ChatPhase.stopping;
      _cancel?.cancel();
    }
    _publish();
  }

  bool get _canStartTurn =>
      !_disposed &&
      _ready &&
      _foreground &&
      _uncertain == null &&
      !_restartConfirmation &&
      !state.busy &&
      !_loading &&
      !_interaction;

  Future<bool> _run(ChatTurnRequest request,
      {int? recoverAt,
      int? automaticEpoch,
      bool manualContinuation = false}) async {
    if (_disposed ||
        _preparingTurn ||
        !_canStartTurn ||
        (_auto && automaticEpoch == null) ||
        (automaticEpoch != null && (!_auto || automaticEpoch != _autoEpoch)) ||
        request.storyLineId != _line) {
      return false;
    }
    _preparingTurn = true;
    if (recoverAt != null) {
      _preparationInput = (text: request.content, revision: recoverAt);
    }
    try {
      try {
        if (beforeTurn case final prepare?) {
          _publish();
          await prepare(request);
        }
      } finally {
        _preparingTurn = false;
        _preparationInput = null;
      }
    } catch (error) {
      if (!_disposed) {
        if (recoverAt != null &&
            _draftRevision == recoverAt &&
            _draft.isEmpty) {
          _draft = request.content;
          _draftRevision++;
        }
        _pauseAuto();
        _failure(
            error is ChatTurnPreflightFailure
                ? error.message
                : '恢复记录未能保存，本次未发起请求；输入已保留。',
            null,
            null);
        _publish();
      }
      return false;
    }
    // Suspending/disposal while the evidence write was in flight never starts
    // a provider request. The conservative marker remains for next launch.
    if (_disposed ||
        !_foreground ||
        request.storyLineId != _line ||
        (automaticEpoch != null && (!_auto || automaticEpoch != _autoEpoch))) {
      if (!_disposed &&
          request.storyLineId == _line &&
          recoverAt != null &&
          _draftRevision == recoverAt &&
          _draft.isEmpty) {
        _draft = request.content;
        _draftRevision++;
      }
      _publish();
      return false;
    }
    final epoch = ++_turnEpoch;
    ++_loadEpoch;
    _phase = ChatPhase.generating;
    _feedback = null;
    _retry = null;
    _pendingRetry = null;
    _retrySpeaker = null;
    _clearChoices();
    _turnRows.clear();
    final cancel = ChatCancellation();
    _cancel = cancel;
    if (!request.skipUserSave && !request.userAlreadySaved) {
      final user = ChatMessage(role: 'user', content: request.content);
      _messages.add(user);
      _turnRows.add(user);
    }
    _publish();
    ChatTurnResult result;
    try {
      result = await gateway.generate(request, cancel,
          (event) => _onEvent(epoch, request.storyLineId, event));
    } catch (error) {
      // A port that throws gives us no persistence proof. Refresh, do not resend.
      result =
          ChatTurnResult(outcome: ChatTurnOutcome.unknown, error: '$error');
    }
    if (!_ownsTurn(epoch, request.storyLineId)) return false;
    try {
      if (afterTurn != null) await afterTurn!(result);
    } catch (_) {
      // Receipt is authoritative; a leftover marker only requires a harmless
      // human review on restart. Never replay to repair a journal write.
    }
    if (!_ownsTurn(epoch, request.storyLineId)) return false;
    _flushTokens();
    if (result.outcome != ChatTurnOutcome.committed) _clearChoices();
    _discardUnconfirmedRows(result);
    _clearStream();
    _phase = ChatPhase.reconciling;
    _publish();
    _setTerminalFeedback(request, result, recoverAt, manualContinuation);
    try {
      final metadata = await gateway.loadMetadata(sessionId, memberIds);
      if (!_ownsTurn(epoch, request.storyLineId)) return false;
      final lines = await gateway.loadStoryLines(sessionId);
      if (!_ownsTurn(epoch, request.storyLineId)) return false;
      final history = await _readHistory(lines.currentId);
      if (!_ownsTurn(epoch, request.storyLineId)) return false;
      _setHistory(history);
      _applyMetadata(metadata);
      _lines = lines.lines;
      if (lines.currentId != _line) {
        _pauseAuto();
        _line = lines.currentId;
        _pendingRetry = null;
        _choices = [];
        if (_uncertain == null) {
          _feedback = const ChatFeedback('故事线已切换，已显示当前故事线。输入已保留。');
          _retry = null;
        }
      }
      if (_choices.isNotEmpty) {
        final last = _messages
            .where((m) => m.variant == null && !m.quarantined)
            .lastOrNull;
        if (result.outcome == ChatTurnOutcome.committed &&
            _choiceEpoch == epoch &&
            _choiceLine == _line &&
            _turnReply != null &&
            last?.messageId == _turnReply) {
          _choiceReply = _turnReply;
        } else {
          _clearChoices();
        }
      }
    } catch (error) {
      if (!_ownsTurn(epoch, request.storyLineId)) return false;
      _clearChoices();
      _ready = false;
      _pauseAuto();
      // Committed is kept even when display reconciliation fails. This action
      // reloads only; it can never launch generation or duplicate a user row.
      final prefix = result.outcome == ChatTurnOutcome.committed
          ? '本轮已保存，暂时无法刷新结果。'
          : result.outcome == ChatTurnOutcome.cancelled &&
                  (coordinator || result.strict)
              ? '本轮已撤回，暂时无法刷新对话。'
              : '暂时无法确认对话显示。';
      _failure('$prefix$error', refresh, '刷新结果');
    } finally {
      if (!_disposed && epoch == _turnEpoch) {
        _phase = ChatPhase.idle;
        _cancel = null;
        _publish();
      }
    }
    if (result.outcome != ChatTurnOutcome.committed && _auto) {
      _stopAutoWithNotice('本轮未完成，请核对结果后手动继续');
    }
    return result.outcome == ChatTurnOutcome.committed;
  }

  void _setTerminalFeedback(ChatTurnRequest request, ChatTurnResult result,
      int? recoverAt, bool manualContinuation) {
    if (result.outcome == ChatTurnOutcome.committed) {
      _feedback = const ChatFeedback('本轮已保存');
      _retry = null;
      return;
    }
    if (result.outcome == ChatTurnOutcome.unknown) {
      _uncertain = (
        request: request,
        result: result,
        recoverAt: recoverAt,
        manualContinuation: manualContinuation,
      );
      _failure('尚未确认保存结果，请先刷新结果。${result.error ?? ''}', refresh, '刷新结果');
      return;
    }
    if (recoverAt != null && _draftRevision == recoverAt && _draft.isEmpty) {
      _draft = request.content;
      _draftRevision++;
      _restoredRevision = _draftRevision;
    }
    final cancelled = result.outcome == ChatTurnOutcome.cancelled;
    final coordinated = coordinator || result.strict;
    if (result.strict && cancelled && request.savedUserMessageId != null) {
      _feedback = const ChatFeedback('已停止，首句已保留。');
      _retry = null;
      return;
    }
    var retrySource = _RetrySource.other;
    if (manualContinuation) {
      retrySource = !coordinated &&
              result.emptyReply &&
              group &&
              !requiresSpeakerSelection
          ? _RetrySource.emptyGroupContinuation
          : _RetrySource.continuation;
    }
    final savedInputWithoutReply = !coordinated &&
        result.emptyReply &&
        result.userSaved &&
        request.replyToMessageId == null;
    final emptyReplyFeedback =
        '${savedInputWithoutReply ? '消息已保存，' : ''}${result.error ?? '模型未返回正文。'}';
    final target = result.directorStoppedBeforeSpeakers
        ? request.replyToMessageId
        : coordinated
            ? request.replyToMessageId
            : result.partialMessageId ?? request.replyToMessageId;
    final speaker = result.directorStoppedBeforeSpeakers
        ? request.speakerOverride
        : coordinated
            ? request.speakerOverride
            : result.failedSpeakerId ??
                (request.skipUserSave ? request.speakerOverride : null) ??
                (memberIds.length == 1 ? memberIds.first : null);
    // A legacy failure outside a known speaker after a group turn is not safe
    // to replay: preserve all successes and offer a refresh instead.
    if (!coordinated &&
        (group && speaker == null && !result.directorStoppedBeforeSpeakers ||
            !result.retrySafe)) {
      _pendingRetry = (
        source: retrySource,
        request: ChatTurnRequest(
            sessionId: sessionId,
            storyLineId: request.storyLineId,
            content: request.content,
            cards: request.cards,
            characterNames: request.characterNames,
            memberRevisions: request.memberRevisions,
            coordinator: false,
            outputPublicationPolicy: request.outputPublicationPolicy,
            promptProjection: request.promptProjection,
            directorRetry: true,
            directorOperationId:
                result.directorOperationId ?? request.directorOperationId,
            userAlreadySaved: request.userAlreadySaved,
            savedUserMessageId: request.savedUserMessageId,
            skipUserSave: request.skipUserSave || result.userSaved),
      );
      final selectionPrompt = retrySource == _RetrySource.emptyGroupContinuation
          ? _continueSpeakerPrompt
          : '请先选择失败角色，再继续对话。';
      _feedback = ChatFeedback(
          cancelled
              ? '已停止，已生成内容保留。可选择角色继续对话。'
              : result.emptyReply
                  ? '$emptyReplyFeedback $selectionPrompt'
                  : '[错误] 本轮部分内容已保存，请选择失败角色继续对话，或长按该角色消息重新生成。${result.error ?? ''}',
          error: !cancelled,
          errorCode: cancelled ? null : result.errorCode);
      _retry = null;
      return;
    }
    final retryRequest = ChatTurnRequest(
      sessionId: sessionId,
      storyLineId: request.storyLineId,
      content: request.content,
      cards: request.cards,
      characterNames: request.characterNames,
      memberRevisions: request.memberRevisions,
      coordinator: coordinator,
      requireStrict: result.strict,
      outputPublicationPolicy: request.outputPublicationPolicy,
      promptProjection: request.promptProjection,
      userAlreadySaved: request.userAlreadySaved,
      savedUserMessageId: request.savedUserMessageId,
      skipUserSave: request.skipUserSave || (!coordinated && result.userSaved),
      speakerOverride: speaker,
      replyToMessageId: target,
      directorRetry: !result.strict,
      modelOperationId: cancelled ? null : result.modelOperationId,
      modelRetryRunId:
          cancelled || result.modelOperationId == null ? null : result.runId,
      resumePartial: request.resumePartial,
      extendMessage: request.extendMessage,
      directorOperationId: result.strict
          ? null
          : result.directorOperationId ?? request.directorOperationId,
    );
    _pendingRetry = (source: retrySource, request: retryRequest);
    if (result.strict && !cancelled && !result.retrySafe) {
      if (result.errorCode == 'strict_model_partial_unverified' &&
          target != null) {
        _pendingRetry = null;
        final message =
            _messages.where((m) => m.messageId == target).singleOrNull;
        _failure(
            '这条截断回复缺少可核实的模型记录，可以重新生成。',
            message == null ? null : () => _generateVersion(message),
            message == null ? null : '重新生成',
            errorCode: result.errorCode);
      } else {
        _failure(result.error ?? '无法复用原回合。输入已保留，可以重新发送。', null, null,
            errorCode: result.errorCode);
      }
      return;
    }
    final action = result.strict && cancelled
        ? '重新发送'
        : target == null
            ? '重试'
            : '重新生成';
    _retry = () async {
      if (!state.canSend || retryRequest.storyLineId != _line) return;
      if (retrySource == _RetrySource.emptyGroupContinuation) {
        await _retryContinuation(retryRequest);
        return;
      }
      int? recovery;
      if (!manualContinuation &&
          _restoredRevision == _draftRevision &&
          _draft == request.content) {
        _draft = '';
        _draftRevision++;
        recovery = _draftRevision;
      }
      await _run(
          ChatTurnRequest(
              sessionId: sessionId,
              storyLineId: retryRequest.storyLineId,
              content: retryRequest.content,
              cards: _cards,
              characterNames: retryRequest.characterNames,
              memberRevisions: _memberRevisions,
              coordinator: coordinator,
              requireStrict: retryRequest.requireStrict,
              outputPublicationPolicy: retryRequest.outputPublicationPolicy,
              promptProjection: retryRequest.promptProjection,
              skipUserSave: retryRequest.skipUserSave,
              userAlreadySaved: retryRequest.userAlreadySaved,
              savedUserMessageId: retryRequest.savedUserMessageId,
              speakerOverride: retryRequest.speakerOverride,
              replyToMessageId: retryRequest.replyToMessageId,
              directorOperationId: retryRequest.directorOperationId,
              directorRetry: retryRequest.directorRetry,
              modelOperationId: retryRequest.modelOperationId,
              modelRetryRunId: retryRequest.modelRetryRunId,
              resumePartial: retryRequest.resumePartial,
              extendMessage: retryRequest.extendMessage),
          recoverAt: recovery,
          manualContinuation: manualContinuation);
    };
    _feedback = ChatFeedback(
      cancelled
          ? coordinated
              ? '已停止，本轮尚未保存的内容已撤回。输入已保留。'
              : '已停止，已生成内容保留。${target == null ? '' : '可重新生成本角色回复。'}'
          : savedInputWithoutReply
              ? emptyReplyFeedback
              : '[错误] 本轮未完成，输入已保留。${result.error ?? ''}',
      action: action,
      errorCode: cancelled ? null : result.errorCode,
      error: !cancelled,
    );
  }

  void _onEvent(int epoch, String line, ChatEvent event) {
    if (!_ownsTurn(epoch, line)) return;
    switch (event) {
      case SpeakerStart(:final characterId, :final characterName):
        _flushTokens();
        _names[characterId] = characterName;
        _streaming = ChatMessage(
            role: 'assistant',
            content: '',
            characterId: characterId,
            characterName: characterName);
        if (coordinator) {
          final old = _provisional[characterId];
          if (old != null) _messages.remove(old);
          _provisional[characterId] = _streaming!;
        }
        _messages.add(_streaming!);
        _turnRows.add(_streaming!);
      case Token(:final characterId, :final content):
        if (_streaming?.characterId == characterId) {
          _tokens.write(content);
          _tokenTimer ??= Timer(const Duration(milliseconds: 50), () {
            if (_ownsTurn(epoch, line)) {
              _flushTokens();
              _publish();
            }
          });
          return;
        }
        final target = _provisional[characterId];
        if (target != null) target.content += content;
      case SpeakerEnd(:final characterId, :final messageId, :final content):
        if (messageId.isNotEmpty && content.isNotEmpty) _turnReply = messageId;
        _flushTokens();
        final target = coordinator
            ? _provisional.remove(characterId)
            : _streaming?.characterId == characterId
                ? _streaming
                : null;
        if (target != null) {
          if (content.isEmpty) {
            _messages.remove(target);
          } else {
            target.content = content;
            target.messageId = messageId.isEmpty ? null : messageId;
          }
        }
        if (identical(target, _streaming)) _streaming = null;
      case QuarantinedMessageEvent(:final messageId, :final reason):
        final target =
            _messages.where((m) => m.messageId == messageId).firstOrNull;
        if (target != null) {
          target.visibility = 'quarantined';
          target.quarantineReason = reason;
        }
        if (_turnReply == messageId) _turnReply = null;
      case ErrorEvent():
        // Terminal persistence, rather than this provisional callback, owns
        // retry and error classification (a cancellation may win the race).
        break;
      case Done():
        break;
      case ChatModelWarning(:final content):
        _notice = content;
        _noticeSequence++;
      case ChoicesEvent(:final choices):
        if (_phase == ChatPhase.generating && _cancel?.isCancelled != true) {
          _choices = List.unmodifiable(
              choices.map((c) => Map<String, String>.unmodifiable(c)));
          _choiceLine = line;
          _choiceEpoch = epoch;
        }
      case ContentRuleViolationsEvent(:final violations):
        _notice = '⚠️ 检测到 ${violations.length} 处内容规则违规（已记录）';
        _noticeSequence++;
      case ReviewEvent(:final characterId, :final review):
        final severity = review['severity'] as String? ?? 'pass';
        if (severity != 'pass') {
          _notice =
              '📝 审查：${_names[characterId] ?? characterId} $severity\n${review['summary'] ?? ''}';
          _noticeSequence++;
        }
      case ActorStateUpdateEvent(:final updates):
        if (updates.isNotEmpty) {
          _notice = '角色状态已更新（${updates.length} 项）';
          _noticeSequence++;
        }
      case DiceResultEvent(
          :final characterId,
          :final messageId,
          :final content
        ):
        _addSideRow(messageId, content, 'dice_check', characterId);
      case MonologueEvent(:final characterId, :final messageId, :final content):
        _addSideRow(messageId, content, 'monologue', characterId);
      case DirectorLedgerEvent(:final messageId, :final content):
        _addSideRow(messageId, content, 'director_ledger');
      case RelationshipLedgerEvent(:final messageId, :final content):
        _addSideRow(messageId, content, 'relationship_ledger');
      case SuspicionLedgerEvent(:final messageId, :final content):
        _addSideRow(messageId, content, 'suspicion_ledger');
    }
    _publish();
  }

  void _addSideRow(String id, String content, String variant,
      [String? speaker]) {
    if (_messages.any((m) => m.messageId == id)) return;
    final row = ChatMessage(
        role: 'assistant',
        content: content,
        messageId: id,
        characterId: speaker,
        variant: variant);
    _messages.add(row);
    _turnRows.add(row);
  }

  void _flushTokens() {
    _tokenTimer?.cancel();
    _tokenTimer = null;
    final text = _tokens.toString();
    _tokens.clear();
    if (_streaming != null) _streaming!.content += text;
  }

  void _clearStream() {
    _tokenTimer?.cancel();
    _tokenTimer = null;
    _tokens.clear();
    _streaming = null;
    _provisional.clear();
  }

  void _discardUnconfirmedRows(ChatTurnResult result) {
    _messages.removeWhere((row) =>
        _turnRows.contains(row) &&
        (row.messageId == null ||
            ((coordinator || result.strict) &&
                result.outcome != ChatTurnOutcome.committed)));
    _turnRows.clear();
  }

  Future<void> _resolveUncertain() async {
    final pending = _uncertain;
    if (_disposed || pending == null || state.busy || _loading) return;
    final epoch = ++_loadEpoch;
    _loading = true;
    _ready = false;
    _pauseAuto();
    _publish();
    try {
      final result = await gateway.reconcile(pending.request, pending.result);
      if (!_ownsLoad(epoch)) return;
      if (result.outcome == ChatTurnOutcome.unknown) {
        _failure('尚未确认保存结果，请稍后刷新结果。${result.error ?? ''}', refresh, '刷新结果');
        return;
      }
      _uncertain = null;
      _setTerminalFeedback(pending.request, result, pending.recoverAt,
          pending.manualContinuation);
      final metadata = await gateway.loadMetadata(sessionId, memberIds);
      if (!_ownsLoad(epoch)) return;
      final lines = await gateway.loadStoryLines(sessionId);
      if (!_ownsLoad(epoch)) return;
      final history = await _readHistory(lines.currentId);
      if (!_ownsLoad(epoch)) return;
      _applyMetadata(metadata);
      _lines = lines.lines;
      if (_line != lines.currentId) {
        _line = lines.currentId;
        _choices = [];
        _pendingRetry = null;
        _feedback = const ChatFeedback('故事线已切换，已显示当前故事线。输入已保留。');
        _retry = null;
      }
      _setHistory(history);
      _ready = true;
    } catch (error) {
      if (_ownsLoad(epoch)) {
        _ready = false;
        final message =
            _uncertain == null ? '本轮结果已确认，暂时无法刷新对话。$error' : '无法确认保存结果。$error';
        _failure(message, refresh, '刷新结果');
      }
    } finally {
      if (_ownsLoad(epoch)) {
        _loading = false;
        _publish();
      }
    }
  }

  Future<({ChatHistory history, Map<String, MessageCompletion> completions})>
      _readHistory(String line) async {
    final history = await gateway.loadHistory(sessionId, line);
    final completions = await versionHistory?.completions(sessionId, line,
            history.messages.map((m) => m.messageId).whereType<String>()) ??
        <String, MessageCompletion>{};
    return (history: history, completions: completions);
  }

  void _setHistory(
      ({
        ChatHistory history,
        Map<String, MessageCompletion> completions
      }) snapshot) {
    final history = snapshot.history;
    _completions = snapshot.completions;
    _messages
      ..clear()
      ..addAll(history.messages.map(_copyMessage));
    _groups
      ..clear()
      ..addAll(history.groups);
  }

  void _failure(String message, Future<void> Function()? retry, String? action,
      {String? errorCode}) {
    _feedback = ChatFeedback(message,
        action: action, error: true, errorCode: errorCode);
    _retry = retry;
  }

  Future<void> retry() async {
    if (_disposed || !state.canRetry) return;
    final action = _retry;
    if (action != null) await action();
  }

  void toggleAutoMode() {
    if (_auto) {
      stop();
    } else {
      if (!_canStartTurn || _preparingTurn || _autoTickBusy) return;
      _clearChoices();
      _auto = true;
      ++_autoEpoch;
      _ticks = 0;
      _idle = 0;
      _autoTimer = Timer.periodic(autoInterval, (_) => autoTick());
    }
    _publish();
  }

  Future<void> autoTick() async {
    if (!_auto || _autoTickBusy || _preparingTurn || !_canStartTurn) return;
    final epoch = _autoEpoch, line = _line;
    _autoTickBusy = true;
    _preparingTurn = true;
    try {
      // Refresh the actual selected versions and binding before every tick.
      // Changed scope is a stop, never permission to use a stale member list.
      final metadata = await gateway.loadMetadata(sessionId, memberIds);
      final lines = await gateway.loadStoryLines(sessionId);
      final history = await _readHistory(line);
      if (!_ownsAuto(epoch) || !_canStartTurn) return;
      if (lines.currentId != line ||
          !listEquals(metadata.memberIds, memberIds) ||
          !mapEquals(metadata.memberRevisions, _memberRevisions)) {
        _stopAutoWithNotice('故事线、成员或角色修订已变化，请刷新后核对');
        return;
      }
      _applyMetadata(metadata);
      _setHistory(history);
      _preparingTurn = false;
      final count = _messages.length;
      final succeeded = await _run(
          _request('[Continue the conversation]', skipUserSave: true),
          automaticEpoch: epoch);
      if (!_ownsAuto(epoch)) return;
      _ticks++;
      _idle = !succeeded || _messages.length <= count ? _idle + 1 : 0;
      if (_ticks >= maxAutoTicks || _idle >= maxAutoIdle) {
        _stopAutoWithNotice(_ticks >= maxAutoTicks
            ? '已达轮次上限（$maxAutoTicks 轮）'
            : '连续 $maxAutoIdle 轮无新内容');
      }
    } catch (_) {
      if (_ownsAuto(epoch)) _stopAutoWithNotice('无法核实当前成员或故事线，请刷新后核对');
    } finally {
      _preparingTurn = false;
      _autoTickBusy = false;
      _publish();
    }
  }

  bool _ownsAuto(int epoch) =>
      !_disposed && _auto && epoch == _autoEpoch && _foreground;

  void _stopAutoWithNotice(String reason) {
    _pauseAuto();
    _notice = '自主对话已自动停止：$reason';
    _noticeSequence++;
  }

  void _pauseAuto() {
    _auto = false;
    ++_autoEpoch;
    _autoTimer?.cancel();
    _autoTimer = null;
  }

  void suspend() {
    if (_disposed) return;
    _foreground = false;
    _pauseAuto();
    stop();
    _publish();
  }

  Future<void> resume() async {
    if (_disposed || _foreground) return;
    _foreground = true;
    _publish();
    if (!state.busy && !_interaction) await refresh();
  }

  /// Hold for the entire picker/secondary route, including all its awaits.
  /// Busy navigation is rejected; idle navigation pauses automatic turns.
  bool beginInteraction() {
    if (_preparingTurn || !_canStartTurn) return false;
    _interaction = true;
    _pauseAuto();
    _publish();
    return true;
  }

  /// Read-only inspection remains available while a restart result is pending.
  /// No mutation can use this exception to the normal canSend gate.
  bool get canInspectMessages =>
      !_disposed &&
      _ready &&
      _foreground &&
      !_loading &&
      !state.busy &&
      !_interaction &&
      !_auto &&
      !_preparingTurn;

  /// The role sheet owns the existing interaction lock, including these reads.
  Future<void> inspectParticipants() async {
    final line = _line;
    bool owns() =>
        !_disposed &&
        _interaction &&
        _foreground &&
        !state.busy &&
        line == _line;
    if (!owns()) throw StateError('角色操作已结束。');
    final metadata = await gateway.loadMetadata(sessionId, memberIds);
    final lines = await gateway.loadStoryLines(sessionId);
    if (!owns() || lines.currentId != line) throw StateError('故事线已变化，请刷新后核对。');
    _applyMetadata(metadata);
    _publish();
  }

  bool beginMessageInspection() {
    if (!canInspectMessages) return false;
    _interaction = true;
    _messageInspection = true;
    _pauseAuto();
    _publish();
    return true;
  }

  bool get _ownsInspection =>
      !_disposed &&
      _messageInspection &&
      _interaction &&
      _foreground &&
      !state.busy &&
      !_preparingTurn;

  Future<ChatMessage> inspectMessage(ChatMessage message, String line) async {
    if (!_ownsInspection || line != _line || message.messageId == null) {
      throw StateError('消息作用域已变化，请重新打开。');
    }
    final metadata = await gateway.loadMetadata(sessionId, memberIds);
    final lines = await gateway.loadStoryLines(sessionId);
    if (!_ownsInspection || line != _line || lines.currentId != line) {
      throw StateError('当前故事线已变化，请刷新后重新打开。');
    }
    final snapshot = await _readHistory(line);
    if (!_ownsInspection || line != _line) throw StateError('消息操作已结束。');
    _applyMetadata(metadata);
    _setHistory(snapshot);
    _publish();
    final fresh =
        _messages.where((m) => m.messageId == message.messageId).firstOrNull;
    if (fresh == null || fresh.variant != null) {
      throw StateError('消息或选中版本已变化，请重新打开。');
    }
    return _copyMessage(fresh);
  }

  /// AI text can already have state/director effects. The content-only edit
  /// contract cannot revise those effects, so M2-4 keeps AI edits read-only.
  bool canEditMessage(ChatMessage message) {
    final last = _messages.lastOrNull;
    return versionHistory != null &&
        _ownsInspection &&
        !_editSaving &&
        !_restartConfirmation &&
        _uncertain == null &&
        _ready &&
        message.isUser &&
        message.variant == null &&
        (message.groupId == null || message.groupId!.isEmpty) &&
        last?.messageId != null &&
        last!.messageId == message.messageId &&
        last.isUser &&
        last.variant == null;
  }

  Future<ChatMessageEdit> prepareMessageEdit(
      ChatMessage message, String line) async {
    final fresh = await inspectMessage(message, line);
    if (!canEditMessage(fresh)) throw StateError('这条消息只供查看或复制。');
    final identity =
        await ChatRecoveryIdentity(versionHistory!.db).formal(sessionId, line);
    if (!_ownsInspection || !canEditMessage(fresh)) {
      throw StateError('编辑状态已变化。');
    }
    return _activeEdit = ChatMessageEdit._(
        sessionId, line, fresh.messageId!, fresh.content, identity);
  }

  Future<ChatMessageEdit> prepareQuarantineEdit(
      ChatMessage message, String line) async {
    final fresh = await inspectMessage(message, line);
    if (!fresh.quarantined ||
        _editSaving ||
        _restartConfirmation ||
        _uncertain != null) {
      throw StateError('隔离消息已变化，请刷新对话');
    }
    return _activeEdit = ChatMessageEdit._(
        sessionId, line, fresh.messageId!, fresh.content, '',
        publishQuarantine: true);
  }

  bool _ownsEdit(ChatMessageEdit edit) =>
      _ownsInspection &&
      identical(edit, _activeEdit) &&
      edit.sessionId == sessionId &&
      edit.storyLineId == _line &&
      !_restartConfirmation &&
      _uncertain == null;

  /// One short transaction rechecks identity/tail/content, calls the existing
  /// gateway edit, and reads back the saved row. The dialog already owns the
  /// inspection lock; no nested beginInteraction call is made here.
  Future<ChatMessageEditResult> saveMessageEdit(
      ChatMessageEdit edit, String content) async {
    if (!_ownsEdit(edit) || _editSaving || content.trim().isEmpty) {
      return ChatMessageEditResult.stale;
    }
    _editSaving = true;
    var targetChanged = false;
    try {
      if (edit.publishQuarantine) {
        final line = await gateway.loadStoryLines(sessionId);
        final history = await _readHistory(edit.storyLineId);
        final row = history.history.messages
            .where((message) => message.messageId == edit.messageId)
            .firstOrNull;
        if (!_ownsEdit(edit) ||
            line.currentId != edit.storyLineId ||
            row == null ||
            !row.quarantined ||
            row.content != edit.original) {
          return ChatMessageEditResult.stale;
        }
        await gateway.editAndPublishQuarantinedMessage(
            sessionId, edit.messageId, content,
            storyLineId: edit.storyLineId);
        await _refreshQuarantineResolution(edit.storyLineId);
        return ChatMessageEditResult.saved;
      }
      final reader = versionHistory!;
      final saved = await reader.db.transaction(() async {
        final lines = await gateway.loadStoryLines(sessionId);
        final identity = await ChatRecoveryIdentity(reader.db)
            .formal(sessionId, edit.storyLineId);
        final snapshot = await _readHistory(edit.storyLineId);
        final last = snapshot.history.messages.lastOrNull;
        if (!_ownsEdit(edit) ||
            lines.currentId != edit.storyLineId ||
            identity != edit.identity ||
            last?.messageId != edit.messageId ||
            last?.role != 'user' ||
            last?.variant != null ||
            (last?.groupId != null && last!.groupId!.isNotEmpty) ||
            last?.content != edit.original) {
          targetChanged = true;
          throw StateError('原消息、版本或故事线已变化，编辑缓冲已保留；请取消后重新打开。');
        }
        await gateway.edit(
            sessionId, edit.storyLineId, edit.messageId, content);
        if (!_ownsEdit(edit)) throw StateError('编辑已失效，未提交。');
        final readback = await _readHistory(edit.storyLineId);
        if (!_ownsEdit(edit) ||
            readback.history.messages.lastOrNull?.messageId != edit.messageId ||
            readback.history.messages.lastOrNull?.content != content) {
          throw StateError('保存内容未能核实。');
        }
        return readback;
      });
      if (_ownsEdit(edit)) {
        _setHistory(saved);
        _pendingRetry = null;
        _retry = null;
        _feedback = const ChatFeedback('消息已保存');
        _activeEdit = null;
        _publish();
      }
      return ChatMessageEditResult.saved;
    } catch (_) {
      // The SQLite transaction rolls back a throwing gateway or stale target.
      // Do not queue a hidden retry with the captured old editor buffer.
      return !targetChanged && _ownsEdit(edit)
          ? ChatMessageEditResult.failed
          : ChatMessageEditResult.stale;
    } finally {
      _editSaving = false;
    }
  }

  Future<void> endMessageInspection() async {
    _activeEdit = null;
    _messageInspection = false;
    await endInteraction();
  }

  Future<void> endInteraction({bool refreshHistory = false}) async {
    if (_disposed || !_interaction) return;
    _interaction = false;
    try {
      if (refreshHistory) await refresh();
    } finally {
      if (!_disposed) {
        _interaction = false;
        _publish();
      }
    }
  }

  Future<void> editInspectedMessage(
      ChatMessage message, String content, String line) async {
    final fresh = await inspectMessage(message, line);
    if (fresh.quarantined ||
        fresh.content != message.content ||
        !_ownsInspection) {
      throw StateError('消息已变化，请重新打开。');
    }
    await gateway.edit(sessionId, line, fresh.messageId!, content);
    final history = await _readHistory(line);
    if (_ownsInspection && line == _line) {
      _clearChoices();
      _pendingRetry = null;
      _retry = null;
      _setHistory(history);
      _publish();
    }
  }

  Future<void> edit(ChatMessage message, String content, String line) =>
      _messageAction(line,
          () => gateway.edit(sessionId, line, message.messageId!, content));
  Future<void> delete(ChatMessage message, String line) => _messageAction(
      line, () => gateway.delete(sessionId, line, message.messageId!));
  Future<void> publishQuarantinedMessage(ChatMessage message, String line) =>
      _quarantineAction(
          message,
          line,
          (id) => gateway.publishQuarantinedMessage(sessionId, id,
              storyLineId: line));

  Future<void> discardQuarantinedMessage(ChatMessage message, String line) =>
      _quarantineAction(
          message,
          line,
          (id) => gateway.discardQuarantinedMessage(sessionId, id,
              storyLineId: line));

  Future<void> _quarantineAction(ChatMessage message, String line,
      Future<void> Function(String) action) async {
    final id = message.messageId;
    if (id == null ||
        !message.quarantined ||
        line != _line ||
        !beginMessageInspection()) {
      return;
    }
    try {
      final fresh = await inspectMessage(message, line);
      if (!fresh.quarantined || !_ownsInspection) return;
      await action(id);
      await _refreshQuarantineResolution(line);
    } catch (_) {
      if (!_disposed && line == _line) {
        _failure('隔离消息处置失败，请刷新后重试。', refresh, '刷新结果');
      }
    } finally {
      await endMessageInspection();
    }
  }

  Future<void> _refreshQuarantineResolution(String line) async {
    if (_disposed || line != _line) return;
    _clearChoices();
    _pendingRetry = null;
    _retry = null;
    try {
      final history = await _readHistory(line);
      if (!_disposed && line == _line) {
        _setHistory(history);
        _feedback = null;
      }
    } catch (_) {
      if (!_disposed && line == _line) {
        _ready = false;
        _failure('隔离消息处置已保存，请刷新结果。', refresh, '刷新结果');
      }
    }
    if (!_disposed) _publish();
  }

  Future<void> switchVersion(ChatMessage message, int delta) async {
    if (_disposed || !state.canSend || delta == 0) return;
    if (!state.isVersionTarget(message)) {
      _feedback = const ChatFeedback('历史版本仅供查看或复制；后续剧情已依赖这条消息。');
      _publish();
      return;
    }
    final current =
        _messages.firstWhere((m) => m.messageId == message.messageId);
    final group = current.groupId;
    final info = state.versionOf(current);
    final index = info.index + delta;
    if (index < 0 || index >= info.count) {
      _feedback =
          ChatFeedback(index < 0 ? '已经是第一个版本。' : '已经是最后一个版本；如需新版本，请明确点击重写。');
      _publish();
      return;
    }
    if (group == null) return;
    final line = _line;
    if (!beginInteraction()) return;
    // No optimistic selection: body and counter change as one history snapshot.
    _choices = [];
    _pendingRetry = null;
    _retry = null;
    _feedback = null;
    _publish();
    try {
      if (!await _verifyVersionTarget(current)) return;
      await gateway.switchVersion(sessionId, line, group, index);
      final history = await _readHistory(line);
      if (_disposed || line != _line) return;
      _setHistory(history);
    } catch (error) {
      if (!_disposed && line == _line) {
        // A throwing port may already have committed. Recover by re-reading,
        // never replaying a relative delta against an uncertain selection.
        try {
          final history = await _readHistory(line);
          if (_disposed || line != _line) return;
          _setHistory(history);
          _failure('切换未能确认，已重新读取保存的版本。$error', null, null);
        } catch (_) {
          if (_disposed || line != _line) return;
          _ready = false;
          _failure('无法确认选中版本，暂时保留原显示，请刷新后继续。$error', refresh, '刷新结果');
        }
      }
    } finally {
      await endInteraction();
    }
  }

  Future<void> swipeLeft(ChatMessage message) => switchVersion(message, -1);
  Future<void> swipeRight(ChatMessage message) => switchVersion(message, 1);

  /// Revalidate saved identity after taking the interaction lock. Another view
  /// may have appended a public reply or switched the active story line since
  /// this snapshot was shown. A changed snapshot is displayed, never mutated.
  Future<bool> _verifyVersionTarget(ChatMessage message) async {
    final line = _line;
    final lines = await gateway.loadStoryLines(sessionId);
    if (_disposed) return false;
    if (lines.currentId != line) {
      _ready = false;
      _failure('故事线已变化，请刷新对话后继续。', refresh, '刷新结果');
      return false;
    }
    final before = state.versionOf(message);
    final snapshot = await _readHistory(line);
    if (_disposed) return false;
    _setHistory(snapshot);
    if (!_isUnchangedVersionTarget(message, before)) {
      _feedback = const ChatFeedback('消息或选中版本已变化，已刷新；请确认后再操作。');
      return false;
    }
    return true;
  }

  bool _isUnchangedVersionTarget(
      ChatMessage message, ({int count, int index}) before) {
    final last =
        _messages.where((m) => m.variant == null && !m.quarantined).lastOrNull;
    return last != null &&
        last.isAssistant &&
        last.messageId == message.messageId &&
        last.groupId == message.groupId &&
        (_groups[last.groupId] ?? (count: 1, index: 0)) == before;
  }

  /// Secondary route holds beginInteraction/endInteraction while reading.
  Future<List<StoredMessageVersion>> readVersions(ChatMessage message) async {
    final group = _messages
        .where((m) => m.messageId == message.messageId)
        .firstOrNull
        ?.groupId;
    final reader = versionHistory;
    if (_disposed ||
        !_interaction ||
        group == null ||
        reader == null ||
        !_messages.any((m) => m.messageId == message.messageId)) {
      return const [];
    }
    return reader.read(sessionId, _line, group);
  }

  Future<void> _messageAction(
      String line, Future<void> Function() action) async {
    if (_disposed || !state.canSend || line != _line || !beginInteraction()) {
      return;
    }
    var applied = false;
    try {
      await action();
      applied = true;
      if (_disposed || line != _line) return;
      final history = await _readHistory(line);
      if (!_disposed && line == _line) {
        _setHistory(history);
        _feedback = null;
        _retry = null;
      }
    } catch (error) {
      if (!_disposed && line == _line) {
        if (applied) {
          _failure('消息操作已保存，暂时无法刷新结果。$error', refresh, '刷新结果');
        } else {
          _failure('消息操作未完成。$error', () => _messageAction(line, action), '重试');
        }
      }
    } finally {
      await endInteraction();
    }
  }

  Future<Trace?> trace(ChatMessage message, String line) async {
    if (_disposed || line != _line || message.messageId == null) return null;
    try {
      return await gateway.trace(sessionId, line, message.messageId!);
    } catch (error) {
      if (!_disposed && line == _line) {
        _failure('无法加载溯源。$error', null, null);
        _publish();
      }
      return null;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_loadEpoch;
    ++_turnEpoch;
    _cancel?.cancel();
    _pauseAuto();
    _clearStream();
    super.dispose();
  }
}

ChatMessage _copyMessage(ChatMessage message) => ChatMessage(
      role: message.role,
      content: message.content,
      characterId: message.characterId,
      characterName: message.characterName,
      modelId: message.modelId,
      messageId: message.messageId,
      groupId: message.groupId,
      createdAt: message.createdAt,
      variant: message.variant,
      visibility: message.visibility,
      quarantineReason: message.quarantineReason,
    );
