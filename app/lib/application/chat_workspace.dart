import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart';

import '../api.dart';
import '../core/chat/chat_recovery_identity.dart';
import '../core/services/key_store.dart';
import 'chat_draft_store.dart';
import 'chat_recovery_store.dart';
import 'chat_session.dart';
import 'greeting_preview.dart';
import 'greeting_start.dart';
import 'observable.dart';
import 'chat_configuration.dart';
import 'provider_settings.dart';
import 'chat_author_notes.dart';

/// 输入框构造时的初始草稿（含恢复的光标范围）。只存在于工作区就绪后、
/// 首个编辑器构造前；application 层不持有 Flutter 的 TextEditingValue。
class ChatDraftSeed {
  final String text;
  final int? selectionBase;
  final int? selectionExtent;
  const ChatDraftSeed(
      {required this.text, this.selectionBase, this.selectionExtent});
}

/// 显式故事线切换的结果（M2-6A）。`refreshUncertain` 表示回执或重读
/// 尚未核实；数据库可能已提交，重试只做安全重读，不重复执行切换。
enum ChatLineSwitchResult {
  done,
  alreadyCurrent,
  notAllowed,
  draftFailed,
  notApplied,
  refreshUncertain,
  draftUnverified,
}

enum ChatModelRouteKind { normal, override, abnormal }

final class ChatActiveModelRoute {
  final String label;
  final ChatModelRouteKind kind;

  const ChatActiveModelRoute({required this.label, required this.kind});
  const ChatActiveModelRoute.empty()
      : label = '',
        kind = ChatModelRouteKind.normal;

  bool get showInHeader => kind != ChatModelRouteKind.normal;

  @override
  bool operator ==(Object other) =>
      other is ChatActiveModelRoute &&
      label == other.label &&
      kind == other.kind;

  @override
  int get hashCode => Object.hash(label, kind);
}

enum ChatComposerPrimaryAction {
  stop,
  send,
  continueEmpty,
  retryFirstReply,
  disabled
}

enum ChatComposerNoticeKind {
  none,
  draftUnsaved,
  switchingStoryLine,
  recoveryPending,
  preparingTurn,
  confirmingResult,
  savingFirstMessage,
}

final class ChatComposerState {
  final bool canSend, canContinueEmpty, canStop, canSelectSpeaker;
  final bool canConfigure, canOpenTools, inputReadOnly;
  final bool busy, generating, preparingTurn, starting, isPreview;
  final bool pendingFirstGeneration, draftSaveFailed, isGroup, autoMode;
  final String draft;
  final ChatComposerNoticeKind noticeKind;
  final String? statusNotice, speakerChipLabel;
  final int autoTicks;
  final ChatComposerPrimaryAction primaryAction;

  const ChatComposerState({
    required this.canSend,
    required this.canContinueEmpty,
    required this.canStop,
    required this.canSelectSpeaker,
    required this.canConfigure,
    required this.canOpenTools,
    required this.inputReadOnly,
    required this.busy,
    required this.generating,
    required this.preparingTurn,
    required this.starting,
    required this.isPreview,
    required this.pendingFirstGeneration,
    required this.draft,
    required this.draftSaveFailed,
    required this.noticeKind,
    required this.statusNotice,
    required this.isGroup,
    required this.autoMode,
    required this.autoTicks,
    required this.speakerChipLabel,
    required this.primaryAction,
  });

  Object get _value => (
        canSend,
        canContinueEmpty,
        canStop,
        canSelectSpeaker,
        canConfigure,
        canOpenTools,
        inputReadOnly,
        busy,
        generating,
        preparingTurn,
        starting,
        isPreview,
        pendingFirstGeneration,
        draft,
        draftSaveFailed,
        noticeKind,
        statusNotice,
        isGroup,
        autoMode,
        autoTicks,
        speakerChipLabel,
        primaryAction,
      );

  @override
  bool operator ==(Object other) =>
      other is ChatComposerState && _value == other._value;

  @override
  int get hashCode => _value.hashCode;
}

enum ChatRepairDestination {
  none,
  worldbookSources,
  agentBindings,
  providerSettings,
  storyLineUpgrade,
}

final class ChatFeedbackState {
  final bool visible;
  final String? message;
  final ChatRepairDestination repairDestination;
  final bool canRunRepair,
      showGenerateSavedFirstReply,
      canGenerateSavedFirstReply;
  final String recoveryInput;
  final bool canRecheckLine, showRetry;
  final String retryLabel;
  final bool showAcknowledgeRecovery;

  const ChatFeedbackState({
    required this.visible,
    required this.message,
    required this.repairDestination,
    required this.canRunRepair,
    required this.showGenerateSavedFirstReply,
    required this.canGenerateSavedFirstReply,
    required this.recoveryInput,
    required this.canRecheckLine,
    required this.showRetry,
    required this.retryLabel,
    required this.showAcknowledgeRecovery,
  });

  Object get _value => (
        visible,
        message,
        repairDestination,
        canRunRepair,
        showGenerateSavedFirstReply,
        canGenerateSavedFirstReply,
        recoveryInput,
        canRecheckLine,
        showRetry,
        retryLabel,
        showAcknowledgeRecovery,
      );

  @override
  bool operator ==(Object other) =>
      other is ChatFeedbackState && _value == other._value;

  @override
  int get hashCode => _value.hashCode;
}

/// Owns preview → durable first reply → normal ChatController without widgets.
/// The preview operation is retained across failures and never created in build.
///
/// M2-2：可选接入 [ChatDraftStore]。store 为 null 时行为与 M2-1 完全一致
/// （无持久化）；接入后草稿按作用域自动保存/恢复/清除，编辑序号沿用
/// M2-1 的 revision 机制，不建立第二套输入状态。
class ChatWorkspace extends ObservableState {
  // One formal editor per store/session (the DB has one current story line).
  // Preview ownership remains per card; draft records stay per session/line.
  // Claiming retires the old writer
  // and drains its final write before reading the new owner's serial floor.
  // This is process-local lifecycle coordination, not a new storage protocol.
  static final _draftOwners = Expando<Map<String, ChatWorkspace>>();
  ChatDraftScope? _ownedDraftScope;
  bool _draftReady = false;
  bool _draftRetired = false;
  int _draftOwnershipEpoch = 0;
  bool get draftReadOnly => draftLoading || _draftRetired;
  int _draftTextVersion = 0, _saveRequest = 0;
  String _versionText = '';
  String? _versionScope;
  bool get draftLoading => store != null && !_draftReady;

  /// Read-only lifecycle projection; observing an owner never grants ownership.
  ({ChatWorkspace? owner, bool retired, int epoch}) get draftOwnership => (
        owner: store == null || _ownedDraftScope == null
            ? null
            : _draftOwners[store!]?[_draftOwnerKey(_ownedDraftScope!)],
        retired: _draftRetired,
        epoch: _draftOwnershipEpoch
      );
  final ApiClient api;
  final ChatGateway gateway;
  final MessageVersionHistory versionHistory;
  final bool _coordinator;
  final Map<String, dynamic> card;
  final GreetingPreview? preview;
  final ChatDraftStore? store;
  final ChatRecoveryStore? recoveryStore;
  final Future<void> Function(String, String) _switchLine;
  ChatRecoveryIdentity get _identity => ChatRecoveryIdentity(versionHistory.db);
  Map<String, dynamic>? _restartRecord;
  bool _recoveryBlocked = false, _acknowledging = false;
  String? _recoveryMessage;
  String? _previewIdentity;
  String _speakerStrategy = 'manual';
  String? _groupIdentity, _groupAnchorLine;
  String get speakerStrategy => _speakerStrategy;
  String get speakerStrategyLabel => switch (speakerStrategy) {
        'manual' => '手动发言',
        'all' => '全员发言',
        'round_robin' => '轮流发言',
        'natural' => '自然发言',
        'pooled' => '综合发言',
        _ => speakerStrategy,
      };

  String _groupSpeakerChip(ChatViewState state) {
    if (!manualSpeakerSelection) return speakerStrategyLabel;
    if (state.autoMode) {
      final name = state.names[state.streamingMessage?.characterId];
      return name == null ? '自动进行中' : '$name发言中';
    }
    final name = state.names[state.selectedSpeaker];
    return name == null ? '选择发言角色' : '下一位发言：$name';
  }

  void applySavedConfiguration(ChatConfiguration editor) {
    final strategy = editor.strategyBase;
    if (strategy != null &&
        editor.results[ConfigurationField.speakerStrategy] ==
            ConfigurationResult.saved) {
      adoptSavedSpeakerStrategy(strategy);
    }
  }

  void adoptSavedSpeakerStrategy(String strategy) {
    final controller = _chat;
    if (_disposed ||
        controller == null ||
        !controller.group ||
        controller.state.busy) {
      return;
    }
    _speakerStrategy = strategy;
    controller.adoptSpeakerRequirement(strategy == 'manual');
    notifyListeners();
  }

  bool get manualSpeakerSelection => _speakerStrategy == 'manual';
  String _retainedPreviewInput = '';
  String? get recoveryMessage => _recoveryMessage;
  bool get needsRecoveryConfirmation => _restartRecord != null;
  bool get recoveryBlocked => _recoveryBlocked;
  String get recoveryInput =>
      _restartRecord?['content'] as String? ?? _retainedPreviewInput;

  /// 预览作用域的角色卡 ID。getCard 返回的 data JSON 不含 id，
  /// 必须由 prepare 显式携带；open 路径为 null（正式会话不使用预览作用域）。
  final String? _cardId;
  late final GreetingStartOperation? _start;
  ChatController? _chat;
  ChatController? get chat => _chat;
  String _draft = '';
  int _previewDraftRevision = 0;
  int? _firstReplyRevision;
  bool _starting = false, _disposed = false, _foreground = true;
  String? _error;
  ({String messageId, String content})? _savedFirstReply;
  ChatIsolation? isolation;
  ({String code, String message})? setupIssue;
  bool _dismissedIsolationPrompt = false;
  String? get error => _error;
  bool get starting => _starting;
  bool get isPreview => _chat == null;
  bool get pendingFirstGeneration => _savedFirstReply != null;
  bool get showIsolationPrompt =>
      isolation?.shouldAsk == true && !_dismissedIsolationPrompt;
  bool get canSend =>
      !_disposed &&
      !_draftRetired &&
      !draftLoading &&
      !lineSwitching &&
      !_restoring &&
      !_recoveryBlocked &&
      !needsRecoveryConfirmation &&
      (_chat?.state.canSend ??
          (!_starting && !(preview?.frozen ?? true) && _foreground));
  String get draft => _chat?.state.draft ?? _draft;
  ChatComposerState get composerState {
    final state = _chat?.state;
    final busy = state?.busy ?? false;
    final generating = state?.phase == ChatPhase.generating;
    final preparing = state?.preparingTurn ?? false;
    final pendingFirst = pendingFirstGeneration;
    final text = draft;
    final empty = text.trim().isEmpty;
    final ready = canSend && !preparing;
    final send = ready && (!empty || pendingFirst);
    final continueEmpty = ready && !isPreview && empty && !pendingFirst;
    final isGroup = _chat?.group == true;
    final (noticeKind, statusNotice) = switch (true) {
      _ when draftSaveFailed => (ChatComposerNoticeKind.draftUnsaved, '草稿未保存'),
      _ when lineSwitching => (
          ChatComposerNoticeKind.switchingStoryLine,
          '正在切换故事线…'
        ),
      _ when needsRecoveryConfirmation || recoveryBlocked => (
          ChatComposerNoticeKind.recoveryPending,
          '恢复结果待核对'
        ),
      _ when preparing => (ChatComposerNoticeKind.preparingTurn, '正在准备请求…'),
      _ when busy && !generating => (
          ChatComposerNoticeKind.confirmingResult,
          '正在确认结果…'
        ),
      _ when starting => (ChatComposerNoticeKind.savingFirstMessage, '正在保存首句…'),
      _ => (ChatComposerNoticeKind.none, null),
    };
    final action = switch (true) {
      _ when generating => ChatComposerPrimaryAction.stop,
      _ when send && pendingFirst => ChatComposerPrimaryAction.retryFirstReply,
      _ when send => ChatComposerPrimaryAction.send,
      _ when continueEmpty => ChatComposerPrimaryAction.continueEmpty,
      _ => ChatComposerPrimaryAction.disabled,
    };
    return ChatComposerState(
      canSend: send,
      canContinueEmpty: continueEmpty,
      canStop: generating,
      canSelectSpeaker: state?.canSend == true && !preparing,
      canConfigure: canConfigure && !preparing,
      canOpenTools: !busy && !preparing,
      inputReadOnly: draftReadOnly || lineSwitching || recoveryBlocked,
      busy: busy,
      generating: generating,
      preparingTurn: preparing,
      starting: starting,
      isPreview: isPreview,
      pendingFirstGeneration: pendingFirst,
      draft: text,
      draftSaveFailed: draftSaveFailed,
      noticeKind: noticeKind,
      statusNotice: statusNotice,
      isGroup: isGroup,
      autoMode: state?.autoMode ?? false,
      autoTicks: state?.autoTicks ?? 0,
      speakerChipLabel: isGroup ? _groupSpeakerChip(state!) : null,
      primaryAction: action,
    );
  }

  ChatFeedbackState get feedbackState {
    final state = _chat?.state;
    final feedback = state?.feedback;
    final failure = error ??
        (feedback?.error == true ? feedback!.message : setupIssue?.message);
    final recovery = recoveryMessage;
    final visible = recovery != null ||
        failure != null ||
        feedback?.action != null ||
        pendingFirstGeneration;
    final destination = switch (feedback?.errorCode ?? setupIssue?.code) {
      'strict_worldbook_authorization_changed' ||
      'worldbook_scope_invalid' =>
        ChatRepairDestination.worldbookSources,
      'binding_pending' ||
      'binding_preset' ||
      'strict_agent_unready' ||
      'strict_binding_mismatch' ||
      'strict_binding_changed' ||
      'strict_route_unverified' ||
      'strict_legacy_override_pending' =>
        ChatRepairDestination.agentBindings,
      'provider_settings' ||
      'provider_route' ||
      'model_id' ||
      'model_unavailable' ||
      'strict_model_route_changed' =>
        ChatRepairDestination.providerSettings,
      'strict_line_pending' => ChatRepairDestination.storyLineUpgrade,
      _ => ChatRepairDestination.none,
    };
    final showGenerate = pendingFirstGeneration &&
        (feedback?.action == null || setupIssue != null);
    return ChatFeedbackState(
      visible: visible,
      message: visible
          ? recovery ?? failure ?? feedback?.message ?? '首句已保存，继续生成回复'
          : null,
      repairDestination: destination,
      canRunRepair: canConfigure,
      showGenerateSavedFirstReply: showGenerate,
      canGenerateSavedFirstReply: showGenerate &&
          canSend &&
          state?.preparingTurn != true &&
          setupIssue == null,
      recoveryInput: recoveryInput,
      canRecheckLine: canRecheckLine,
      showRetry: !recoveryBlocked &&
          !needsRecoveryConfirmation &&
          (error != null ||
              feedback?.action != null ||
              (isPreview && preview?.frozen == true)),
      retryLabel: feedback?.action ?? '重试',
      showAcknowledgeRecovery: needsRecoveryConfirmation && !recoveryBlocked,
    );
  }

  Future<String> loadSceneSummary(String sessionId) async {
    final config = await api.getGameEngineConfig(sessionId);
    final director = config['director'];
    if (director is! Map) return '';
    return [
      for (final field in ['current_location', 'current_event'])
        if ((director[field]?.toString().trim() ?? '').isNotEmpty)
          director[field].toString().trim(),
    ].join(' · ');
  }

  Future<String> loadCompactModelLabel() async {
    final raw = await KeyStore.readDefaultModel();
    return raw.split(':').last.split('/').last;
  }

  Future<ChatActiveModelRoute> loadActiveModelRoute() async {
    String compactModel(String raw) => raw.trim().split(':').last.split('/').last;

    final globalDefault = (await KeyStore.readDefaultModel()).trim();
    final chat = _chat;
    final cardModel = (card['default_model_id']?.toString() ?? '').trim();
    if (chat != null) {
      if (isolation?.strict == true) {
        try {
          final settings = await api.inspectSessionModelOverrides(
              chat.sessionId, chat.state.storyLineId);
          final models = {
            for (final id in settings.members)
              if (settings.byCharacter[id]?.modelId.trim() case final model?
                  when model.isNotEmpty)
                model,
          };
          if (models.isNotEmpty) {
            return ChatActiveModelRoute(
              label: models.length == 1
                  ? compactModel(models.single)
                  : '多角色覆盖',
              kind: ChatModelRouteKind.override,
            );
          }
        } catch (_) {
          // An unavailable line projection falls back to the remaining routes.
        }
      }
      final sessionOverride =
          (await api.getModelOverride(chat.sessionId)).trim();
      if (sessionOverride.isNotEmpty) {
        return ChatActiveModelRoute(
          label: compactModel(sessionOverride),
          kind: ChatModelRouteKind.override,
        );
      }
    }
    if ((chat == null || chat.state.memberIds.length == 1) &&
        cardModel.isNotEmpty &&
        cardModel != globalDefault) {
      return ChatActiveModelRoute(
        label: compactModel(cardModel),
        kind: ChatModelRouteKind.override,
      );
    }
    if (globalDefault.isEmpty) {
      return const ChatActiveModelRoute(
        label: '未配置模型',
        kind: ChatModelRouteKind.abnormal,
      );
    }
    return ChatActiveModelRoute(
      label: compactModel(globalDefault),
      kind: ChatModelRouteKind.normal,
    );
  }

  String get title => _chat?.state.sessionName ?? preview?.name ?? '';
  bool get canChangeOpening =>
      isPreview && !_draftRetired && !_starting && preview!.canSwitch;

  /// 草稿自动保存的去抖窗口：输入合并落盘，避免每键一次磁盘写。
  static const draftSaveDebounce = Duration(milliseconds: 600);

  /// 输入框构造时的初始草稿种子（文本＋恢复光标）；仅就绪后首次构造有效。
  ChatDraftSeed? get draftSeed => _draftSeed;

  Timer? _draftSaveTimer;
  int? _draftSelectionBase, _draftSelectionExtent;
  String _observedDraft = '', _observedLineId = '';
  bool _restoring = false;
  bool _draftSaveFailed = false;
  String? _draftNotice;
  ChatDraftSeed? _draftSeed;

  /// 进行中的故事线迁移（观察器触发），供显式切换等待其收敛。
  Future<void>? _lineMigration;

  /// 显式切换进行中的目标线；输入区以此显示真实切换加载态。
  String? _lineSwitchTarget;
  bool get lineSwitching => _lineSwitchTarget != null;
  bool _lineRecoveryPending = false;
  bool get canRecheckLine =>
      !_draftRetired && _lineRecoveryPending && !_acknowledging;
  bool get canSwitchStoryLine =>
      !_disposed &&
      !_draftRetired &&
      !draftLoading &&
      !_restoring &&
      !lineSwitching &&
      !_recoveryBlocked &&
      !needsRecoveryConfirmation &&
      _chat?.state.canSend == true &&
      _chat?.state.preparingTurn != true;

  bool get canConfigure {
    final state = _chat?.state;
    return !_disposed &&
        !_draftRetired &&
        !draftLoading &&
        !_restoring &&
        !lineSwitching &&
        !_recoveryBlocked &&
        !needsRecoveryConfirmation &&
        state != null &&
        state.ready &&
        state.foreground &&
        !state.loading &&
        !state.busy &&
        !state.preparingTurn &&
        !state.interaction &&
        !state.autoMode &&
        !state.awaitingConfirmation;
  }

  Future<void> refreshIsolationStatus() async {
    final controller = _chat;
    if (_disposed || controller == null || !controller.state.ready) return;
    final sid = controller.sessionId;
    final line = controller.state.storyLineId;
    final status = await api.getChatIsolation(sid, line);
    final issue = await api.inspectChatGeneration(sid, line);
    final saved = await api.pendingFirstGameReply(sid, line);
    if (_disposed ||
        !identical(controller, _chat) ||
        controller.state.storyLineId != line) {
      return;
    }
    isolation = status;
    setupIssue = issue;
    _savedFirstReply = saved;
    _changed();
  }

  void dismissIsolationPrompt() {
    _dismissedIsolationPrompt = true;
    _changed();
  }

  Future<void> retainLegacyIsolation() async {
    final controller = _chat;
    final status = isolation;
    if (!canConfigure ||
        controller == null ||
        status?.shouldAsk != true ||
        !controller.beginInteraction()) {
      return;
    }
    try {
      await api.retainLegacyChat(controller.sessionId, status!.revision);
      await refreshIsolationStatus();
    } finally {
      await controller.endInteraction();
    }
  }

  bool get canEditAuthorNotes => canConfigure && _chat?.state.autoMode != true;
  Future<ChatAuthorNotes?> openAuthorNotes(
      {bool Function()? ownsWorkspace, ChatAuthorNotesAccess? access}) async {
    final controller = _chat;
    final ownership = _draftOwnershipEpoch;
    if (!canEditAuthorNotes ||
        controller == null ||
        !controller.beginInteraction()) {
      return null;
    }
    return ChatAuthorNotes(
        db: versionHistory.db,
        api: api,
        sessionId: controller.sessionId,
        lineId: controller.state.storyLineId,
        ownsWorkspace: () =>
            !_disposed &&
            !_draftRetired &&
            ownership == _draftOwnershipEpoch &&
            identical(_chat, controller) &&
            !_recoveryBlocked &&
            !needsRecoveryConfirmation &&
            controller.state.ready &&
            controller.state.foreground &&
            !controller.state.busy &&
            controller.state.interaction &&
            (ownsWorkspace?.call() ?? true),
        release: () => controller.endInteraction(),
        access: access);
  }

  Future<void> choose(Map<String, String> choice) async {
    if (!canSend || _chat == null || !_chat!.state.canChoose) return;
    await _chat!.choose(choice);
  }

  Future<ChatConfiguration?> openConfiguration(
      {bool Function()? ownsWorkspace,
      bool worldbooksOnly = false,
      bool includeWorldbooks = false,
      ChatConfigurationAccess? access,
      ProviderSettingsService? providers}) async {
    final controller = _chat;
    final ownership = _draftOwnershipEpoch;
    if (!canConfigure || controller == null || !controller.beginInteraction()) {
      return null;
    }
    return ChatConfiguration(
        api: api,
        db: versionHistory.db,
        sessionId: controller.sessionId,
        storyLineId: controller.state.storyLineId,
        ownsWorkspace: () =>
            !_disposed &&
            !_draftRetired &&
            ownership == _draftOwnershipEpoch &&
            identical(_chat, controller) &&
            !_recoveryBlocked &&
            !needsRecoveryConfirmation &&
            controller.state.ready &&
            controller.state.foreground &&
            !controller.state.busy &&
            controller.state.interaction &&
            controller.state.storyLineId.isNotEmpty &&
            (ownsWorkspace?.call() ?? true),
        release: () => controller.endInteraction(),
        metadata: () =>
            gateway.loadMetadata(controller.sessionId, controller.memberIds),
        worldbooksOnly: worldbooksOnly,
        includeWorldbooks: includeWorldbooks,
        configureGroupStrategy: includeWorldbooks && controller.group,
        access: access,
        providers: providers);
  }

  /// 已保存开场的只读投影（M2-6A）。开场在会话创建时固定，宏当时已展开，
  /// 不重算、不重发；在 open() 时读取一次。几个开场存成同一组版本时，跟着
  /// 聊天里当前选中的那条走。
  ({bool found, String text, String characterId}) _savedOpening =
      (found: false, text: '', characterId: '');
  String? _savedOpeningGroup;
  ({bool found, String text, String characterId}) get savedOpening {
    final group = _savedOpeningGroup;
    final shown = group == null
        ? null
        : _chat?.state.messages
            .where((m) => m.groupId == group && m.variant == null)
            .firstOrNull;
    if (shown == null) return _savedOpening;
    return (
      found: true,
      text: shown.content,
      characterId: shown.characterId ?? _savedOpening.characterId
    );
  }

  Future<void> _loadSavedOpening(String sessionId) async {
    final db = versionHistory.db;
    final row = await (db.select(db.messages)
          ..where((t) =>
              t.sessionId.equals(sessionId) &
              t.role.equals('assistant') &
              t.visibility.equals('public') &
              t.variant.isNull() &
              t.isSelected.equals(true) &
              t.provenance.like('%"kind":"game_opening"%'))
          ..limit(1))
        .getSingleOrNull();
    if (row != null) {
      _savedOpening =
          (found: true, text: row.content, characterId: row.characterId ?? '');
      _savedOpeningGroup =
          (row.groupId?.isEmpty ?? true) ? null : row.groupId;
    }
  }

  /// M2-6A 测试观测（无业务写路径）：群聊身份锚点（F-A3）。正式逻辑只
  /// 读该值做守卫；应用代码不应调用本 getter。
  ({String line, String identity})? get groupAnchor =>
      (_groupAnchorLine == null || _groupIdentity == null)
          ? null
          : (line: _groupAnchorLine!, identity: _groupIdentity!);

  /// 最近一次草稿自动保存是否尚未把“当前版本”确认落盘。
  /// 只有当前版本的写 committed（或内存已清空）才撤销；superseded 与
  /// 过期 committed 均保持置位。UI 在 composer 状态槽显示提示。
  bool get draftSaveFailed => _draftSaveFailed;

  ChatWorkspace._(
      this.api, this.gateway, this.versionHistory, this.card, this.preview,
      {GreetingStartCommand? startCommand,
      this.store,
      this.recoveryStore,
      required bool coordinator,
      Future<void> Function(String, String)? switchLineCommand,
      String? cardId})
      : _cardId = cardId,
        _coordinator = coordinator,
        _switchLine = switchLineCommand ?? api.switchStoryLineInSession {
    _start = preview == null
        ? null
        : GreetingStartOperation(api, preview!, startCommand: startCommand);
  }

  static Future<ChatWorkspace> prepare(ApiClient api, String cardId,
      {required MessageVersionHistory versionHistory,
      ChatGateway? gateway,
      GreetingStartCommand? startCommand,
      ChatDraftStore? draftStore,
      ChatRecoveryStore? recoveryStore,
      bool coordinator = turnCoordinatorDefaultEnabled}) async {
    final card = await api.getCard(cardId);
    var preview = await GreetingPreview.load(api, cardId);
    final saved = await recoveryStore?.read('preview:$cardId');
    if (saved != null) preview = GreetingPreview.restore(preview, saved);
    final workspace = ChatWorkspace._(api, gateway ?? ApiChatGateway(api),
        versionHistory, Map.unmodifiable(card), preview,
        startCommand: startCommand,
        store: draftStore,
        recoveryStore: recoveryStore,
        coordinator: coordinator,
        cardId: cardId);
    workspace._firstReplyRevision = saved?['firstSerial'] as int?;
    if (recoveryStore != null) {
      workspace._previewIdentity = await workspace._identity.preview(cardId);
      if (saved != null &&
          saved['cardIdentity'] != workspace._previewIdentity) {
        workspace._recoveryBlocked = true;
        workspace._recoveryMessage = '角色身份或修订已变化，开场和草稿已保留；请先核对资料。';
        return workspace;
      }
    }
    await workspace._restorePreviewDraft();
    if (saved == null) await workspace._persistPreview();
    if (preview.frozen) {
      final proof = await workspace._identity
          .verifyCreation(preview.operationId, preview.creationRequest);
      if (proof == CreationProof.conflict) {
        workspace._recoveryBlocked = true;
        workspace._recoveryMessage = '首发身份与数据库记录冲突，已保留开场与首句；请先核对资料。';
      } else if (proof == CreationProof.matched) {
        final opened = await ChatWorkspace.open(
            api,
            ChatRecoveryIdentity.creationSessionId(preview.operationId),
            [cardId],
            versionHistory: versionHistory,
            gateway: gateway,
            draftStore: draftStore,
            recoveryStore: recoveryStore,
            coordinator: coordinator);
        // The frozen sentence is already durable. A newer preview draft is
        // retained in its original file; never overwrite a formal draft.
        if (workspace._previewDraftRevision != workspace._firstReplyRevision &&
            workspace.draft.isNotEmpty) {
          opened._recoveryMessage = '首句已核实保存。另有开场草稿仍保留在原文件，请核对后继续编辑。';
          opened._retainedPreviewInput = workspace.draft;
        } else if (workspace.draft.isEmpty ||
            workspace.draft.trim() == preview.firstReply) {
          // A confirmed creation consumed exactly this frozen input. Retire
          // only that intent, never a newer or mismatched preview draft.
          await draftStore?.clear(workspace._previewScope,
              serial: workspace._firstReplyRevision ?? 0);
          await recoveryStore?.remove('preview:$cardId');
        }
        // Do not dispose the temporary workspace: that would enqueue a save
        // into the original preview scope while recovery is being inspected.
        workspace._disposed = true;
        return opened;
      } else {
        workspace._recoveryMessage = '首句尚未创建。已恢复冻结开场与首句；点击重试才会提交，不会自动生成。';
      }
    }
    return workspace;
  }

  static Future<ChatWorkspace> open(
      ApiClient api, String sessionId, List<String> members,
      {required MessageVersionHistory versionHistory,
      ChatGateway? gateway,
      ChatDraftStore? draftStore,
      ChatRecoveryStore? recoveryStore,
      bool coordinator = turnCoordinatorDefaultEnabled,
      Future<void> Function(String, String)? switchLineCommand}) async {
    final port = gateway ?? ApiChatGateway(api);
    final meta = await port.loadMetadata(sessionId, members);
    final workspace = ChatWorkspace._(api, port, versionHistory,
        Map.unmodifiable(meta.cards[meta.memberIds.first]!), null,
        store: draftStore,
        recoveryStore: recoveryStore,
        coordinator: coordinator,
        switchLineCommand: switchLineCommand);
    final session =
        await (versionHistory.db.select(versionHistory.db.conversations)
              ..where((t) => t.id.equals(sessionId)))
            .getSingle();
    workspace._speakerStrategy = session.speakerStrategy;
    workspace._attach(workspace._controller(
        gateway: port,
        sessionId: sessionId,
        memberIds: meta.memberIds,
        // Group identity is the durable session mode. A group reduced to one
        // member must keep the group guards; member count is not the mode.
        group: session.mode == 'group',
        versionHistory: versionHistory));
    workspace._restoring = true;
    try {
      await workspace.chat!.initialize();
    } finally {
      workspace._restoring = false;
    }
    if (!workspace.chat!.state.ready && recoveryStore != null) {
      workspace._recoveryBlocked = true;
      workspace._recoveryMessage = '会话或故事线尚未核实，草稿未改动；请返回后重新打开。';
    }
    if (workspace.chat!.group) {
      workspace._groupAnchorLine = workspace.chat!.state.storyLineId;
      workspace._groupIdentity = await workspace._identity
          .formal(sessionId, workspace._groupAnchorLine!);
    }
    await workspace._loadSavedOpening(sessionId);
    if (workspace.chat!.group &&
        workspace.manualSpeakerSelection &&
        workspace.chat!.state.canSend) {
      workspace.chat!.selectSpeaker(meta.memberIds.first);
    }
    await workspace._restoreFormalDraft();
    await workspace._restoreInterruptedTurn();
    await workspace.refreshIsolationStatus();
    return workspace;
  }

  ChatController _controller(
          {required ChatGateway gateway,
          required String sessionId,
          required List<String> memberIds,
          bool group = false,
          required MessageVersionHistory versionHistory}) =>
      ChatController(
          gateway: gateway,
          sessionId: sessionId,
          memberIds: memberIds,
          group: group,
          coordinator: _coordinator,
          requiresSpeakerSelection: manualSpeakerSelection,
          lockAutomaticInteractions: group,
          maxAutoTicks: group ? 3 : 50,
          versionHistory: versionHistory,
          beforeTurn: (request) async {
            if (_draftRetired ||
                _recoveryBlocked ||
                needsRecoveryConfirmation ||
                lineSwitching ||
                _restoring) {
              throw ChatTurnPreflightFailure('请先核对恢复状态，本次未发起请求。');
            }
            await _verifyGroupRequest(request);
            if (recoveryStore == null) return;
            final identity =
                await _identity.formal(sessionId, request.storyLineId);
            await recoveryStore!.write('turn:$sessionId', {
              'identity': identity,
              'line': request.storyLineId,
              'kind': _chat?.state.autoMode == true
                  ? 'auto'
                  : request.userAlreadySaved || request.skipUserSave
                      ? 'generation'
                      : 'send',
              'content': request.skipUserSave || request.userAlreadySaved
                  ? ''
                  : request.content,
            });
          },
          afterTurn: recoveryStore == null
              ? null
              : (result) async {
                  if (result.outcome == ChatTurnOutcome.committed) {
                    await recoveryStore!.remove('turn:$sessionId');
                  }
                });

  /// Read-only guard for the formal group surface. The generic gateway and
  /// its established strategy/retry contract remain unchanged.
  Future<void> _verifyGroupRequest(ChatTurnRequest request) async {
    if (_chat?.group != true) return;
    final identity =
        await _identity.formal(request.sessionId, _groupAnchorLine!);
    final row = await (versionHistory.db.select(versionHistory.db.conversations)
          ..where((t) => t.id.equals(request.sessionId)))
        .getSingle();
    if (identity != _groupIdentity || row.speakerStrategy != _speakerStrategy) {
      throw ChatTurnPreflightFailure('会话成员、绑定或策略已变化；已暂停，请返回后核对资料。输入已保留。');
    }
    final target = request.replyToMessageId;
    if (target == null) return;
    final db = versionHistory.db;
    final message = await (db.select(db.messages)
          ..where((t) =>
              t.id.equals(target) &
              t.sessionId.equals(request.sessionId) &
              t.storyLineId.equals(request.storyLineId) &
              t.visibility.equals('public')))
        .getSingleOrNull();
    String? revision;
    try {
      final data = jsonDecode(message?.provenance ?? 'null');
      if (data is Map) revision = data['card_revision_id'] as String?;
    } catch (_) {/* Unknown metadata remains read-only. */}
    if (message == null ||
        message.role != 'assistant' ||
        message.variant != null ||
        message.characterId != request.speakerOverride ||
        revision == null ||
        revision != request.memberRevisions[message.characterId]) {
      throw ChatTurnPreflightFailure('无法核实原回复的角色修订；原文和版本已保留，本次未重写。');
    }
  }

  Future<void> _persistPreview() async {
    if (_draftRetired || preview == null || recoveryStore == null) return;
    final snapshot = preview!.recoverySnapshot();
    snapshot['cardIdentity'] = _previewIdentity;
    if (_firstReplyRevision != null) {
      snapshot['firstSerial'] = _firstReplyRevision;
    }
    await recoveryStore!.write('preview:$_cardId', snapshot);
  }

  void _savePreviewSelection() {
    unawaited(_persistPreview().catchError((Object _) {
      if (!_disposed) {
        _recoveryMessage = '开场恢复记录未保存，请重试后再离开。';
        _changed();
      }
    }));
  }

  Future<void> _restoreInterruptedTurn() async {
    if (recoveryStore == null || _chat == null) return;
    try {
      final record = await recoveryStore!.read('turn:${_chat!.sessionId}');
      if (record == null) return;
      final line = record['line'];
      if (line is! String ||
          record['content'] is! String ||
          !['send', 'generation', 'auto'].contains(record['kind']) ||
          record['identity'] !=
              await _identity.formal(_chat!.sessionId, line)) {
        throw StateError('恢复记录与数据库身份不一致；原文件已保留。');
      }
      _restartRecord = record;
      _chat!.requireRestartConfirmation();
      _recoveryMessage = record['kind'] == 'send'
          ? '上次发送结果待确认。请核对历史；不会自动补发。原输入保留在恢复记录中。'
          : '上次生成或自动发言已中断。请核对已保存内容；重启后不会自动继续。';
    } catch (_) {
      _recoveryBlocked = true;
      _recoveryMessage = '恢复记录无法与当前数据库核对，文件已保留；暂不能发送。';
      _chat!.requireRestartConfirmation();
    }
  }

  /// Acknowledges human inspection only. It does not claim that a normal user
  /// message or provider generation has been proven committed or rolled back.
  Future<void> acknowledgeRecovery() async {
    if (_disposed ||
        _acknowledging ||
        _recoveryBlocked ||
        _restartRecord == null) {
      return;
    }
    _acknowledging = true;
    try {
      await _chat!.refresh();
      if (!_chat!.state.ready) return;
      final record = _restartRecord!;
      if (record['identity'] !=
          await _identity.formal(_chat!.sessionId, record['line'] as String)) {
        throw StateError('数据库身份变化');
      }
      // Retain submitted text as an archive when acknowledging; only the
      // active marker is removed. No implicit draft refill or message replay.
      await recoveryStore!.write(
          'reviewed:${_chat!.sessionId}:${record['line']}:'
          '${DateTime.now().microsecondsSinceEpoch}',
          record);
      await recoveryStore!.remove('turn:${_chat!.sessionId}');
      if (_disposed) return;
      _restartRecord = null;
      _recoveryMessage = null;
      _chat!.acknowledgeRestart();
    } catch (_) {
      _recoveryMessage = '核对未完成，恢复记录已保留，请稍后重试。';
    } finally {
      _acknowledging = false;
      _changed();
    }
  }

  void _attach(ChatController controller) {
    _chat = controller;
    controller.addListener(_changed);
    if (!_foreground) controller.suspend();
  }

  void _changed() {
    if (!_disposed) {
      _trackDraftText();
      _observeDraft();
      notifyListeners();
    }
  }

  // —— 草稿持久化 ————————————————————————————————————

  PreviewDraftScope get _previewScope => PreviewDraftScope(cardId: _cardId!);

  FormalDraftScope _formalScope(ChatController chat) => FormalDraftScope(
      sessionId: chat.sessionId, storyLineId: chat.state.storyLineId);

  String _draftOwnerKey(ChatDraftScope scope) => scope is FormalDraftScope
      ? 'owner-session:${scope.sessionId}'
      : scope.key;

  Future<void> _claimDraftScope(ChatDraftScope scope) async {
    final store = this.store;
    if (store == null) return;
    if (_disposed) throw StateError('草稿工作区已关闭。');
    _draftReady = false;
    final owners = _draftOwners[store] ??= <String, ChatWorkspace>{};
    final key = _draftOwnerKey(scope);
    final old = owners[key];
    final previous = _ownedDraftScope;
    if (previous != null &&
        _draftOwnerKey(previous) != key &&
        identical(owners[_draftOwnerKey(previous)], this)) {
      owners.remove(_draftOwnerKey(previous));
    }
    if (old != null && !identical(old, this)) old._retireDraftOwnership();
    owners[key] = this;
    _ownedDraftScope = scope;
    _draftRetired = false;
    _draftOwnershipEpoch++;
    await store.flush();
    if (_disposed || !identical(owners[key], this)) {
      throw StateError('草稿工作区已由新的页面接管。');
    }
  }

  bool _ownsDraftScope(ChatDraftScope scope) =>
      store == null ||
      identical(_draftOwners[store!]?[_draftOwnerKey(scope)], this);

  void _retireDraftOwnership() {
    if (_disposed || _draftRetired) return;
    _flushDraftSave();
    _draftSaveTimer?.cancel();
    _draftRetired = true;
    _draftOwnershipEpoch++;
    // Keep the observable readable until the actual page is disposed. A
    // pre-created replacement must not destroy widgets still on the route.
    notifyListeners();
  }

  /// An explicitly presented page may reclaim editing only after re-reading
  /// its current durable scope. Never replay the retired in-memory snapshot.
  Future<void> activateDraftOwnership(
      {bool Function()? isPresented, bool refreshHistory = false}) async {
    if (_disposed ||
        (!_draftRetired && _draftReady) ||
        store == null ||
        isPresented?.call() == false) {
      return;
    }
    if (_chat case final chat?) {
      _restoring = true;
      try {
        if (refreshHistory) {
          await chat.refresh();
          if (_disposed || isPresented?.call() == false || !chat.state.ready) {
            return;
          }
        }
        await _adoptLineDraft(chat, store!, chat.state.storyLineId,
            isPresented: isPresented);
      } finally {
        _restoring = false;
        _changed();
      }
    } else {
      await _restorePreviewDraft(isPresented: isPresented);
      _changed();
    }
  }

  void _trackDraftText() {
    final scope = _chat == null ? _previewScope.key : _formalScope(_chat!).key;
    if (_versionText != draft || _versionScope != scope) {
      _versionText = draft;
      _versionScope = scope;
      _draftTextVersion++;
    }
  }

  ChatDraftRecord? _draftSnapshot() {
    final chat = _chat;
    if (chat != null) {
      final text = chat.persistenceDraft;
      if (text.isEmpty) return null;
      return ChatDraftRecord(
          scope: _formalScope(chat),
          text: text,
          selectionBase: _draftSelectionBase,
          selectionExtent: _draftSelectionExtent,
          editSerial: chat.draftRevision,
          updatedAt: DateTime.now());
    }
    if (_draft.isEmpty) return null;
    return ChatDraftRecord(
        scope: _previewScope,
        text: _draft,
        selectionBase: _draftSelectionBase,
        selectionExtent: _draftSelectionExtent,
        editSerial: _previewDraftRevision,
        updatedAt: DateTime.now());
  }

  void _scheduleDraftSave() {
    if (store == null ||
        _disposed ||
        _draftRetired ||
        _recoveryBlocked ||
        !_draftReady) {
      return;
    }
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(draftSaveDebounce, _flushDraftSave);
  }

  /// 立即入队当前草稿状态（去抖到期 / 离开前台 / 离开页面）。
  /// 文本为空即清除该作用域：清稿与迟到的旧写共用同一串行队列与水位。
  void _flushDraftSave() {
    final store = this.store;
    _draftSaveTimer?.cancel();
    _draftSaveTimer = null;
    if (store == null ||
        _disposed ||
        _draftRetired ||
        _recoveryBlocked ||
        !_draftReady) {
      return;
    }
    final record = _draftSnapshot();
    if (record != null) {
      _saveWithStateTracking(store, record);
    } else {
      final chat = _chat;
      final scope = chat == null ? _previewScope : _formalScope(chat);
      final serial = chat?.draftRevision ?? _previewDraftRevision;
      store.clear(scope, serial: serial).then((_) {
        // 清除成功且内存仍无文本：没有任何未保存的输入。
        if (!_disposed && _draftSaveFailed && _draftSnapshot() == null) {
          _draftSaveFailed = false;
          notifyListeners();
        }
      }).catchError((Object error) {
        // 清除失败不置位：没有需要保护的未保存文本。
      });
    }
  }

  /// 保存快照并维护「草稿未保存」状态。文本失败后保留在输入框，
  /// 以 owner、scope、正文版本及最新保存请求识别当前回执。
  /// 当前 superseded 置位；过期结果不影响新状态。选区/composing-only
  /// 修订不会改变正文版本，因此不使有效的正文 committed 回执失效。
  void _saveWithStateTracking(ChatDraftStore store, ChatDraftRecord record) {
    _trackDraftText();
    final version = _draftTextVersion;
    final ownership = _draftOwnershipEpoch;
    final request = ++_saveRequest;
    bool current() =>
        !_disposed &&
        _ownsDraftScope(record.scope) &&
        ownership == _draftOwnershipEpoch &&
        request == _saveRequest &&
        version == _draftTextVersion &&
        _draftSnapshot()?.scope == record.scope;
    store.save(record).then((outcome) {
      if (!current()) return;
      final failed = outcome != ChatDraftSaveOutcome.committed;
      if (_draftSaveFailed != failed) {
        _draftSaveFailed = failed;
        notifyListeners();
      }
    }).catchError((Object error) {
      if (!current()) return;
      if (!_draftSaveFailed) {
        _draftSaveFailed = true;
        notifyListeners();
      }
    });
  }

  /// 观察控制器草稿/故事线变化：调度保存、入队发送清稿、刷新故事线作用域。
  void _observeDraft() {
    final chat = _chat, store = this.store;
    if (chat == null ||
        store == null ||
        _draftRetired ||
        !_draftReady ||
        _restoring ||
        _recoveryBlocked) {
      return;
    }
    final line = chat.state.storyLineId;
    final text = chat.state.draft;
    if (line != _observedLineId) {
      final previousLine = _observedLineId;
      final previousText = _observedDraft;
      _observedLineId = line;
      _draftSaveTimer?.cancel();
      _lineMigration =
          _migrateLineDraft(chat, store, previousLine, previousText, line);
      return;
    }
    // The submitted input is still the persistence draft during preflight.
    if (text.isEmpty && chat.persistenceDraft.isNotEmpty) return;
    if (text == _observedDraft) return;
    _observedDraft = text;
    if (text.isEmpty) {
      _draftSaveTimer?.cancel();
      unawaited(store
          .clear(_formalScope(chat), serial: chat.draftRevision)
          .catchError((Object _) {}));
    } else {
      _scheduleDraftSave();
    }
  }

  /// 故事线变化时的一次迁移（M2-6A）。旧线草稿先取得可靠落盘回执
  /// （F-A1：IO 失败如实暴露，不再伪装成 superseded），成功后输入框收养
  /// 新线自己的持久记录（F-A2：旧文本不跨线残留，空记录即空输入框）。
  /// 全程持 `_restoring`，抑制观察器对收养发布的再次响应。
  Future<void> _migrateLineDraft(ChatController chat, ChatDraftStore store,
      String previousLine, String previousText, String line) async {
    _restoring = true;
    _draftReady = false;
    try {
      if (previousLine.isNotEmpty && previousText.isNotEmpty) {
        try {
          final outcome = await store.save(ChatDraftRecord(
              scope: FormalDraftScope(
                  sessionId: chat.sessionId, storyLineId: previousLine),
              text: previousText,
              selectionBase: _draftSelectionBase,
              selectionExtent: _draftSelectionExtent,
              editSerial: chat.draftRevision,
              updatedAt: DateTime.now()));
          if (outcome != ChatDraftSaveOutcome.committed) {
            throw StateError('旧线草稿保存未获确认');
          }
        } catch (_) {
          // 回执失败：数据库中的线已经变化，无法回退切换；保留可见文本
          // 并明确置位失败状态，不静默丢弃，也不假装迁移成功。
          if (!_disposed) {
            _draftSaveFailed = true;
            _draftNotice ??= '故事线已变化，上一条线的草稿未能保存；文本仍显示在输入框，请手动复制后重试。';
            _blockLineRecovery('故事线已变化，旧线草稿尚未确认保存；请返回后核对，暂不能发送。');
            _lineRecoveryPending =
                false; // old save needs human inspection first
            notifyListeners();
          }
          return;
        }
      }
      if (!_disposed && !_draftRetired) {
        await _adoptLineDraft(chat, store, line);
      }
    } finally {
      _restoring = false;
    }
  }

  /// 无记录与已按协议隔离的损坏记录可为空；抛错表示身份/存储未核实。
  Future<bool> _adoptLineDraft(
      ChatController chat, ChatDraftStore store, String line,
      {bool Function()? isPresented}) async {
    ChatDraftRecord? record;
    try {
      final scope =
          FormalDraftScope(sessionId: chat.sessionId, storyLineId: line);
      await _claimDraftScope(scope);
      final ownership = _draftOwnershipEpoch;
      final load = await store.load(scope);
      if (_disposed ||
          !_ownsDraftScope(scope) ||
          ownership != _draftOwnershipEpoch ||
          isPresented?.call() == false) {
        return false;
      }
      chat.seedDraftRevision(load.serialFloor);
      record = load.record;
      if (record != null && record.scope != scope) {
        throw StateError('草稿作用域不匹配');
      }
      if (load.corrupted) {
        _draftNotice ??= '上次的对话草稿无法读取，已按空输入继续；原文件已保留。';
      }
    } catch (_) {
      _blockLineRecovery('目标故事线草稿无法与当前会话和故事线核对；'
          '原文件及旧线输入已保留，暂不能发送或生成。请重新核实草稿。');
      return false;
    }
    if (_disposed ||
        !identical(chat, _chat) ||
        chat.state.storyLineId != line) {
      return false;
    }
    chat.adoptDraftForLine(record?.text ?? '', serial: record?.editSerial);
    _draftReady = true;
    _trackDraftText();
    _draftSelectionBase = record?.selectionBase;
    _draftSelectionExtent = record?.selectionExtent;
    _draftSeed = null;
    _observedDraft = chat.state.draft;
    _observedLineId = line;
    notifyListeners();
    return true;
  }

  void _blockLineRecovery(String message) {
    if (_disposed) return;
    _draftSaveTimer?.cancel();
    _lineRecoveryPending = true;
    _recoveryBlocked = true;
    _error = _recoveryMessage = message;
    _chat?.requireRestartConfirmation();
  }

  /// Only re-read database/history/target draft. Never replay the switch write,
  /// remove an identity anchor, or acknowledge an unrelated interrupted turn.
  Future<void> _recheckLine() async {
    final chat = _chat;
    if (_draftRetired ||
        chat == null ||
        _acknowledging ||
        !chat.state.canRetry) {
      return;
    }
    final ownership = _draftOwnershipEpoch;
    _acknowledging = true;
    _restoring = true;
    try {
      await chat.refresh();
      final actual = await api.getStoryLineState(chat.sessionId);
      if (_disposed || _draftRetired || ownership != _draftOwnershipEpoch) {
        return;
      }
      if (!chat.state.ready ||
          actual.currentId != chat.state.storyLineId ||
          !actual.lines.any((l) => l.id == actual.currentId) ||
          !chat.state.storyLines.any((l) => l.id == actual.currentId)) {
        throw StateError('故事线尚未核实');
      }
      if (store != null &&
          !await _adoptLineDraft(chat, store!, actual.currentId)) {
        return;
      }
      if (chat.group) {
        final identity =
            await _identity.formal(chat.sessionId, actual.currentId);
        _groupAnchorLine = actual.currentId;
        _groupIdentity = identity;
      }
      final confirmed = await api.getStoryLineState(chat.sessionId);
      if (confirmed.currentId != actual.currentId ||
          !confirmed.lines.any((l) => l.id == actual.currentId)) {
        throw StateError('核实期间故事线再次变化');
      }
      _observedLineId = actual.currentId;
      _observedDraft = chat.state.draft;
      _lineRecoveryPending = _recoveryBlocked = false;
      _error = _recoveryMessage = null;
      chat.acknowledgeRestart();
    } catch (_) {
      _blockLineRecovery('故事线和草稿尚未完成核实，原记录已保留；请重新核实，暂不能发送。');
    } finally {
      _restoring = false;
      _acknowledging = false;
      _changed();
    }
  }

  Future<void> _restoreFormalDraft() async {
    final chat = _chat;
    if (chat == null) return;
    _observedLineId = chat.state.storyLineId;
    await _loadFormalRecord(chat, store, _formalScope(chat));
    _observedDraft = chat.state.draft;
  }

  Future<void> _loadFormalRecord(ChatController chat, ChatDraftStore? store,
      FormalDraftScope scope) async {
    if (store == null) return;
    try {
      await _claimDraftScope(scope);
      final ownership = _draftOwnershipEpoch;
      final load = await store.load(scope);
      if (_disposed ||
          !_ownsDraftScope(scope) ||
          ownership != _draftOwnershipEpoch) {
        return;
      }
      chat.seedDraftRevision(load.serialFloor);
      final record = load.record;
      if (record != null &&
          !_disposed &&
          identical(chat, _chat) &&
          chat.state.storyLineId == scope.storyLineId &&
          chat.state.draft.isEmpty &&
          chat.state.canSend) {
        _restoring = true;
        try {
          chat.restoreDraft(record.text,
              selectionBase: record.selectionBase,
              selectionExtent: record.selectionExtent,
              serial: record.editSerial);
        } finally {
          _restoring = false;
        }
        _draftSelectionBase = record.selectionBase;
        _draftSelectionExtent = record.selectionExtent;
        _draftSeed = ChatDraftSeed(
            text: record.text,
            selectionBase: record.selectionBase,
            selectionExtent: record.selectionExtent);
        _observedDraft = chat.state.draft;
      }
      if (load.corrupted) {
        _draftNotice ??= '上次的对话草稿无法读取，已按空输入继续；原文件已保留。';
      }
      _draftReady = true;
      _trackDraftText();
    } catch (_) {
      _recoveryBlocked = recoveryStore != null;
      if (_recoveryBlocked) chat.requireRestartConfirmation();
      _recoveryMessage = '草稿无法与当前会话和故事线核对，原文件已保留；暂不能发送。';
      _draftNotice ??= '草稿存储暂时不可用，本次输入不会被持久保存。';
    }
  }

  Future<void> _restorePreviewDraft({bool Function()? isPresented}) async {
    final store = this.store;
    if (store == null) return;
    try {
      await _claimDraftScope(_previewScope);
      final ownership = _draftOwnershipEpoch;
      final load = await store.load(_previewScope);
      if (_disposed ||
          !_ownsDraftScope(_previewScope) ||
          ownership != _draftOwnershipEpoch ||
          isPresented?.call() == false) {
        return;
      }
      if (load.serialFloor > _previewDraftRevision) {
        _previewDraftRevision = load.serialFloor;
      }
      final record = load.record;
      _draft = '';
      _draftSeed = null;
      _draftSelectionBase = _draftSelectionExtent = null;
      if (record != null && record.text.isNotEmpty) {
        _draft = record.text;
        if (record.editSerial > _previewDraftRevision) {
          _previewDraftRevision = record.editSerial;
        }
        _draftSeed = ChatDraftSeed(
            text: record.text,
            selectionBase: record.selectionBase,
            selectionExtent: record.selectionExtent);
        _draftSelectionBase = record.selectionBase;
        _draftSelectionExtent = record.selectionExtent;
      }
      if (load.corrupted) {
        _draftNotice ??= '上次的开场草稿无法读取，已按空输入继续；原文件已保留。';
      }
      _draftReady = true;
    } on Exception {
      _draftNotice ??= '草稿存储暂时不可用，本次输入不会被持久保存。';
    }
    _observedDraft = _draft;
  }

  /// 一次性取出草稿恢复提示（损坏 / 存储不可用 / 保存失败）。
  String? takeDraftNotice() {
    final notice = _draftNotice;
    _draftNotice = null;
    return notice;
  }

  // —— 输入与发送 ————————————————————————————————————

  void updateDraft(String value) => updateDraftValue(value);

  /// 编辑器入口：文本变化时携带最新光标，供保存快照使用。
  void updateDraftValue(String value,
      {int? selectionBase, int? selectionExtent}) {
    if (_disposed || draftReadOnly) return;
    if (selectionBase != null) _draftSelectionBase = selectionBase;
    if (selectionExtent != null) _draftSelectionExtent = selectionExtent;
    if (_chat case final controller?) {
      controller.updateDraft(value);
    } else if (_draft != value) {
      _draft = value;
      _previewDraftRevision++;
      _observedDraft = value;
      _scheduleDraftSave();
      _changed();
    }
  }

  /// Editing metadata stays in the UI; only invalidate stale draft ownership.
  void noteDraftInteraction({int? selectionBase, int? selectionExtent}) {
    if (_disposed || draftReadOnly) return;
    if (selectionBase != null) _draftSelectionBase = selectionBase;
    if (selectionExtent != null) _draftSelectionExtent = selectionExtent;
    if (_chat case final controller?) {
      controller.noteDraftInteraction();
    } else {
      _previewDraftRevision++;
    }
  }

  /// Explicit bounded navigation, overriding the preview's old cyclic policy.
  void selectOpening(int index) {
    final p = preview;
    if (!canChangeOpening ||
        p == null ||
        index < 0 ||
        index >= p.openings.length) {
      return;
    }
    p.switchBy(index - p.index);
    _savePreviewSelection();
    _changed();
  }

  Future<void> continueConversation() async {
    if (isPreview || !composerState.canContinueEmpty) return;
    await _chat!.continueConversation();
  }

  Future<void> send() async {
    if (_disposed ||
        !canSend ||
        _chat?.state.preparingTurn == true ||
        (draft.trim().isEmpty && !pendingFirstGeneration)) {
      return;
    }
    if (_chat case final controller?) {
      final first = _savedFirstReply;
      if (first != null) {
        if (setupIssue != null) return;
        if (controller.state.feedback?.action != null) {
          await retry();
          return;
        }
        await controller.sendSavedUser(first.content,
            messageId: first.messageId, preserveDraft: true);
        await refreshIsolationStatus();
      } else {
        await controller.send();
      }
      return;
    }
    await _createAndSend();
  }

  Future<void> _createAndSend() async {
    if (_disposed || _starting || !_foreground || _recoveryBlocked) return;
    _starting = true;
    _error = null;
    _changed();
    try {
      if (!preview!.frozen) _firstReplyRevision = _previewDraftRevision;
      preview!.freeze(_draft);
      // 首句固化前先把预览草稿确认落盘，覆盖“正在保存首句”窗口；
      // 落盘失败不阻断发送，只提示。
      _draftSaveTimer?.cancel();
      final previewSnapshot = _draftSnapshot();
      if (previewSnapshot != null && store != null) {
        try {
          await store!.save(previewSnapshot);
        } on Exception {
          _draftSaveFailed = true;
          _draftNotice ??= '草稿暂时未能保存到磁盘，输入仍保留在页面中。';
        }
      }
      // Never invoke creation before its exact frozen identity is durable.
      if (_disposed || _draftRetired) return;
      if (recoveryStore != null) await _persistPreview();
      if (_disposed || _draftRetired) return;
      final receipt = await _start!.commit(_draft);
      if (_disposed || _draftRetired) return;
      final controller = _controller(
          gateway: gateway,
          sessionId: receipt.sessionId,
          memberIds: receipt.memberIds,
          versionHistory: versionHistory);
      _attach(controller);
      if (store != null) {
        await _claimDraftScope(_formalScope(controller));
        final ownership = _draftOwnershipEpoch;
        final loaded = await store!.load(_formalScope(controller));
        if (_disposed || _draftRetired || ownership != _draftOwnershipEpoch) {
          return;
        }
        controller.seedDraftRevision(loaded.serialFloor);
        _draftReady = true;
      }
      _observedLineId = controller.state.storyLineId;
      _observedDraft = controller.state.draft;
      controller.updateDraft(
          _firstReplyRevision == _previewDraftRevision ? '' : _draft);
      // 预览草稿已固化为首句：清除预览作用域；迟到的旧写由水位拦截。
      final clearSerial = _firstReplyRevision ?? _previewDraftRevision;
      var transferred = controller.state.draft.isEmpty;
      if (!transferred && recoveryStore != null && store != null) {
        final newer = _draftSnapshot();
        if (newer != null) {
          try {
            transferred =
                await store!.save(newer) == ChatDraftSaveOutcome.committed;
          } catch (_) {
            _draftSaveFailed = true;
          }
        }
      }
      if (recoveryStore == null || transferred) {
        unawaited(store
            ?.clear(_previewScope, serial: clearSerial)
            .catchError((Object _) {}));
      }
      await controller.initialize();
      // Receipt is confirmed. Only this preview's recovery intent is retired.
      if (recoveryStore != null) {
        await recoveryStore!.remove('preview:$_cardId');
      }
      if (_disposed) return;
      if (!controller.state.ready) {
        _error = '首句已保存，暂时无法打开对话。刷新后继续生成。';
        return;
      }
      await refreshIsolationStatus();
      if (controller.state.canSend && setupIssue == null) {
        final first = _savedFirstReply;
        if (first != null) {
          await controller.sendSavedUser(first.content,
              messageId: first.messageId, preserveDraft: true);
          await refreshIsolationStatus();
        }
      }
    } catch (error) {
      if (!_disposed) _error = '暂时无法开始对话。原开场和首句已冻结，重试将使用同一操作。$error';
    } finally {
      _starting = false;
      _changed();
    }
  }

  Future<void> retry() async {
    if (_draftRetired) return;
    if (!_disposed && _lineRecoveryPending) {
      await _recheckLine();
      return;
    }
    if (_disposed ||
        _starting ||
        _recoveryBlocked ||
        needsRecoveryConfirmation) {
      return;
    }
    if (_chat case final controller?) {
      _error = null;
      if (controller.state.feedback?.action != null) {
        await controller.retry();
        if (_savedFirstReply != null || isolation?.strict == true) {
          await refreshIsolationStatus();
        }
      } else if (_savedFirstReply != null && controller.state.canSend) {
        await send();
      } else {
        await controller.retry();
      }
    } else {
      await _createAndSend();
    }
  }

  /// 显式故事线切换（M2-6A）。顺序固定：先为当前线草稿取得可靠落盘回执
  /// （失败即中止，输入与数据库均不动，F-A1），再提交数据库切换事务，
  /// 最后经 refresh 核实新线身份（未核实即为不确定态，F-A4），显式
  /// 收养新线草稿（F-A2），并重导群聊身份锚点（F-A3）。
  Future<String?> createStoryLine(String name) async {
    final trimmed = name.trim();
    if (!canSwitchStoryLine || trimmed.isEmpty) {
      return null;
    }
    return _changeStoryLines(
        (sid) => api.createStoryLineInSession(sid, trimmed));
  }

  Future<bool> renameStoryLine(String lineId, String newName) async {
    final trimmed = newName.trim();
    if (!canSwitchStoryLine ||
        trimmed.isEmpty ||
        !_chat!.state.storyLines.any((line) => line.id == lineId)) {
      return false;
    }
    return await _changeStoryLines((sid) async {
          await api.renameStoryLineInSession(sid, lineId, trimmed);
          return true;
        }) ??
        false;
  }

  Future<bool> deleteStoryLine(String lineId) async {
    final chat = _chat;
    if (!canSwitchStoryLine ||
        chat == null ||
        lineId == defaultStoryLineId ||
        chat.state.storyLines.length <= 1 ||
        !chat.state.storyLines.any((line) => line.id == lineId)) {
      return false;
    }
    if (chat.state.storyLineId == lineId) {
      final result = await switchStoryLine(defaultStoryLineId);
      if (result != ChatLineSwitchResult.done || !identical(_chat, chat)) {
        return false;
      }
    }
    return await _changeStoryLines((sid) async {
          await api.deleteStoryLineInSession(sid, lineId);
          return true;
        }) ??
        false;
  }

  Future<T?> _changeStoryLines<T>(Future<T> Function(String) change) async {
    final chat = _chat;
    if (!canSwitchStoryLine || chat == null || !chat.beginInteraction()) {
      return null;
    }
    var saved = false;
    final T result;
    try {
      result = await change(chat.sessionId);
      saved = true;
    } finally {
      await chat.endInteraction(refreshHistory: saved);
      _changed();
    }
    if (!chat.state.ready) {
      throw StateError('故事线操作已保存，请刷新列表以核对结果。');
    }
    return result;
  }

  Future<ChatLineSwitchResult> switchStoryLine(String target) async {
    final chat = _chat;
    if (_disposed || _draftRetired || chat == null || target.isEmpty) {
      return ChatLineSwitchResult.notAllowed;
    }
    if (target == chat.state.storyLineId) {
      return ChatLineSwitchResult.alreadyCurrent;
    }
    if (!canSwitchStoryLine ||
        !chat.state.storyLines.any((l) => l.id == target)) {
      return ChatLineSwitchResult.notAllowed;
    }
    if (!chat.beginInteraction()) {
      return ChatLineSwitchResult.notAllowed; // 生成中/自动中/待确认等
    }
    final ownership = _draftOwnershipEpoch;
    _lineSwitchTarget = target;
    _error = null;
    _changed();
    _restoring =
        true; // explicit transfer owns adoption; observer must not race it
    final previous = chat.state.storyLineId;
    try {
      await _lineMigration;
      var writeFailed = false;
      try {
        _draftSaveTimer?.cancel();
        _draftSaveTimer = null;
        if (_disposed ||
            _draftRetired ||
            ownership != _draftOwnershipEpoch ||
            !_ownsDraftScope(_formalScope(chat))) {
          return ChatLineSwitchResult.draftFailed;
        }
        // F-A1：切换写库前先给当前线草稿拿到回执；失败即取消切换。
        final receipt = _draftSnapshot();
        try {
          if (receipt != null) {
            final outcome = await store?.save(receipt);
            if (store != null && outcome != ChatDraftSaveOutcome.committed) {
              throw StateError('当前线草稿保存未获确认');
            }
          } else {
            final scope = _formalScope(chat);
            if (!_ownsDraftScope(scope)) throw StateError('草稿所有权变化');
            await store?.clear(scope, serial: chat.draftRevision);
            final cleared = await store?.load(scope);
            if (cleared != null &&
                (cleared.corrupted || cleared.record != null)) {
              throw StateError('当前线清稿尚未核实');
            }
          }
        } catch (_) {
          _draftSaveFailed = true;
          _error = '上一条故事线的草稿未能保存，本次未切换；输入已保留，请重试。';
          return ChatLineSwitchResult.draftFailed;
        }
        if (_disposed ||
            _draftRetired ||
            ownership != _draftOwnershipEpoch ||
            !_ownsDraftScope(_formalScope(chat))) {
          _draftSaveFailed = true;
          _error = '当前线草稿所有权已变化，本次未切换；请核对当前页面。';
          return ChatLineSwitchResult.draftFailed;
        }
        try {
          await _switchLine(chat.sessionId, target);
        } catch (_) {
          // A thrown receipt says nothing about commit. Resolve by reading
          // the real DB below, never by replaying the write.
          writeFailed = true;
        }
      } finally {
        await chat.endInteraction(refreshHistory: true);
      }
      if (_disposed || _draftRetired || ownership != _draftOwnershipEpoch) {
        return ChatLineSwitchResult.notAllowed;
      }
      final dbState = await api.getStoryLineState(chat.sessionId);
      if (_disposed || _draftRetired || ownership != _draftOwnershipEpoch) {
        return ChatLineSwitchResult.notAllowed;
      }
      final actual = dbState.currentId;
      if (!dbState.lines.any((l) => l.id == actual) ||
          !chat.state.storyLines.any((l) => l.id == actual) ||
          chat.state.storyLineId != actual) {
        throw StateError('数据库与页面故事线尚未核实');
      }
      if (actual == previous) {
        if (chat.state.ready) {
          _error = '故事线切换未能保存，当前线未变化；输入与草稿已保留。';
          return ChatLineSwitchResult.notApplied;
        }
        throw StateError('原故事线历史尚未核实');
      }
      if (store != null && !await _adoptLineDraft(chat, store!, actual)) {
        return ChatLineSwitchResult.draftUnverified;
      }
      if (!chat.state.ready || actual != target || writeFailed) {
        throw StateError('切换回执或历史尚未核实');
      }
      if (chat.group) {
        // F-A3：身份哈希含故事线 ID；锚点必须随已核实的新线重导，
        // 成员/绑定/模式校验语义不变（M2-5）。
        _groupAnchorLine = target;
        _groupIdentity = await _identity.formal(chat.sessionId, target);
      }
      final confirmed = await api.getStoryLineState(chat.sessionId);
      if (confirmed.currentId != target ||
          !confirmed.lines.any((l) => l.id == target)) {
        throw StateError('核实期间目标故事线再次变化');
      }
      _error = null;
      await refreshIsolationStatus();
      return ChatLineSwitchResult.done;
    } catch (_) {
      _blockLineRecovery('故事线切换结果尚未完成核实；数据库可能已保存切换，'
          '原输入和两条线草稿已保留。请重新核实，不会重复执行切换。');
      return ChatLineSwitchResult.refreshUncertain;
    } finally {
      _restoring = false;
      _lineSwitchTarget = null;
      _changed();
    }
  }

  /// 已保存开场的只读回看（M2-6A）：见 [savedOpening]（open 时预载的
  /// 只读投影）；不重算宏、不生成、不发送。

  void suspend() {
    if (_disposed) return;
    _foreground = false;
    _flushDraftSave();
    _chat?.suspend();
    _changed();
  }

  Future<void> resume() async {
    if (_disposed || _foreground) return;
    _foreground = true;
    await _chat?.resume();
    await refreshIsolationStatus();
    _changed();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _draftSaveTimer?.cancel();
    final record = _draftSnapshot();
    final store = this.store;
    final chat = _chat;
    _disposed = true;
    if (store != null &&
        !_recoveryBlocked &&
        _draftReady &&
        _ownedDraftScope != null &&
        _ownsDraftScope(_ownedDraftScope!)) {
      if (record != null) {
        // 离开页面：最后状态立即入队；store 生命周期独立于工作区。
        _saveWithStateTracking(store, record);
      } else {
        final scope = chat == null ? _previewScope : _formalScope(chat);
        store
            .clear(scope, serial: chat?.draftRevision ?? _previewDraftRevision)
            .catchError((Object _) {});
      }
    }
    if (store != null &&
        _ownedDraftScope != null &&
        _ownsDraftScope(_ownedDraftScope!)) {
      _draftOwners[store]?.remove(_draftOwnerKey(_ownedDraftScope!));
    }
    _chat?.removeListener(_changed);
    _chat?.dispose();
    super.dispose();
  }
}
