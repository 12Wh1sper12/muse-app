import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;

import '../../application/chat_author_notes.dart';
import '../../application/chat_configuration.dart';
import '../../application/chat_reading_preferences.dart';
import '../../application/chat_session.dart';
import '../../application/chat_workspace.dart';
import '../../application/provider_settings.dart';
import '../../models.dart';
import '../library/global_workspace_navigation.dart';
import '../theme/muse_tokens.dart';
import 'chat_composer.dart';
import 'chat_frame_probe.dart';
import 'chat_header.dart';
import 'chat_isolation_upgrade.dart';
import 'chat_message_actions.dart';
import 'chat_reading_view.dart';
import 'chat_story_lines_sheet.dart';
import 'chat_tail_follow.dart';
import 'chat_tools_sheets.dart';
import 'workspace_selector.dart';

export 'chat_composer.dart' show draftUnsavedWarning;

/// Production native Chat / Game Mode surface (Denova pure-black mobile layout).
class ChatPage extends StatefulWidget {
  final ChatWorkspace workspace;
  final ChatConfigurationAccess? configurationAccess;
  final ProviderSettingsService? configurationProviders;
  final ChatAuthorNotesAccess? authorNotesAccess;
  final ChatReadingPreferences? readingPreferences;
  const ChatPage({
    super.key,
    required this.workspace,
    this.configurationAccess,
    this.configurationProviders,
    this.authorNotesAccess,
    this.readingPreferences,
  });
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  ChatWorkspace get w => widget.workspace;
  final scroll = ScrollController();
  final readerKey = GlobalKey(), tailEndKey = GlobalKey();
  late final ChatTailFollow tailFollow;
  bool _tailMove = false;
  int _readerPointers = 0;
  String? _tailLine;
  Map<String, int> _tailVersions = {};
  ChatPhase? _tailPhase;
  bool _tailTurnWasAtEnd = false;
  bool _tailTurnArmed = false;
  bool get follow => tailFollow.aligned;

  final _activeModelRoute =
      ValueNotifier<ChatActiveModelRoute>(const ChatActiveModelRoute.empty());
  String get _modelLabel => _activeModelRoute.value.label;
  int _modelRouteRequest = 0;
  (String?, String?, bool)? _requestedModelScope;
  (String?, String?, bool) get _modelScope => (
        w.chat?.sessionId,
        w.chat?.state.storyLineId,
        w.isolation?.strict == true,
      );
  bool _leaving = false;
  (String, String, ChatPhase)? _sceneIdentity;
  String _scene = '';

  void _updateScene() {
    final workspace = w;
    final chat = workspace.chat;
    if (chat == null) return;
    final identity = (chat.sessionId, chat.state.storyLineId, chat.state.phase);
    if (chat.state.busy) {
      _sceneIdentity = null;
      return;
    }
    if (_sceneIdentity == identity) return;
    if (_sceneIdentity?.$2 != identity.$2 ||
        _sceneIdentity?.$1 != identity.$1) {
      _scene = '';
    }
    _sceneIdentity = identity;
    unawaited(_readScene(workspace, identity));
  }

  Future<void> _readScene(
      ChatWorkspace workspace, (String, String, ChatPhase) identity) async {
    try {
      final value = await workspace.loadSceneSummary(identity.$1);
      if (!mounted || !identical(w, workspace) || _sceneIdentity != identity) {
        return;
      }
      if (value != _scene) setState(() => _scene = value);
    } catch (_) {
      // Scene metadata is optional.
    }
  }

  ChatTailGeometry tailGeometry() {
    final reader = readerKey.currentContext?.findRenderObject();
    final end = tailEndKey.currentContext?.findRenderObject();
    if (!scroll.hasClients ||
        reader is! RenderBox ||
        !reader.hasSize ||
        end is! RenderBox ||
        !end.hasSize ||
        !end.attached) {
      return (
        visible: false,
        aligned: false,
        distance: null,
        viewport: scroll.hasClients ? scroll.position.viewportDimension : 0
      );
    }
    final top = reader.localToGlobal(Offset.zero).dy;
    final bottom = top + reader.size.height;
    final y = end.localToGlobal(Offset.zero).dy + end.size.height;
    final visible = y >= top - 1 && y <= bottom + 1;
    return (
      visible: visible,
      aligned: visible &&
          (scroll.position.maxScrollExtent - scroll.position.pixels).abs() <= 1,
      distance: y + 24 - bottom,
      viewport: reader.size.height
    );
  }

  void moveTail([double? distance]) {
    if (!mounted || !scroll.hasClients) return;
    _tailMove = true;
    try {
      final position = scroll.position;
      scroll.jumpTo(distance == null
          ? position.maxScrollExtent
          : (position.pixels + distance)
              .clamp(position.minScrollExtent, position.maxScrollExtent));
    } finally {
      _tailMove = false;
    }
  }

  bool userReaderScroll(ScrollNotification notification) {
    final correctingBounds = notification is ScrollStartNotification &&
        notification.dragDetails == null &&
        (notification.metrics.pixels > notification.metrics.maxScrollExtent ||
            notification.metrics.pixels < notification.metrics.minScrollExtent);
    if (!_tailMove &&
        !correctingBounds &&
        (notification is ScrollStartNotification ||
            notification is UserScrollNotification &&
                notification.direction != ScrollDirection.idle)) {
      _tailTurnWasAtEnd = false;
      tailFollow.cancel('user-scroll');
    }
    if (notification is ScrollEndNotification) tailFollow.observe();
    return false;
  }

  final openingOffsets = <int, double>{};
  int openingIndex = 0;
  bool wasPreview = true, wasBusy = false, wasStarting = false;
  bool wasDraftSaveFailed = false;
  ChatFeedback? lastFeedback;
  String? lastWorkspaceError;
  late ChatReadingPreferences reading;
  double get factor => reading.value.factor;
  bool get plain => reading.value.plain;
  String? readingFeedback;
  int _readingAction = 0;
  int _presentationEpoch = 0, _workspaceAction = 0;
  ModalRoute<dynamic>? _pageRoute;
  bool _routeCurrent = false, _appForeground = true, _wasDraftRetired = false;

  void beginExplicitTurn() {
    final atEnd = tailGeometry().visible;
    _tailTurnArmed = true;
    _tailTurnWasAtEnd = atEnd;
    if (atEnd) tailFollow.request();
  }

  void _scheduleDraftPresentation({bool refreshHistory = false}) {
    final workspace = w;
    final epoch = ++_presentationEpoch;
    bool current() =>
        mounted &&
        _appForeground &&
        identical(w, workspace) &&
        epoch == _presentationEpoch &&
        (_pageRoute?.isCurrent ?? true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!current()) return;
      unawaited(workspace.activateDraftOwnership(
          isPresented: current, refreshHistory: refreshHistory));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _loadActiveModelRoute() async {
    final workspace = w;
    final request = ++_modelRouteRequest;
    _requestedModelScope = _modelScope;
    try {
      final route = await workspace.loadActiveModelRoute();
      if (!mounted || !identical(w, workspace) || request != _modelRouteRequest) {
        return;
      }
      if (route != _activeModelRoute.value) _activeModelRoute.value = route;
    } catch (_) {}
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (!identical(route, _pageRoute) || current != _routeCurrent) {
      final returning =
          identical(route, _pageRoute) && current && !_routeCurrent;
      _pageRoute = route;
      _routeCurrent = current;
      if (!current) tailFollow.cancel('route-hidden');
      ++_presentationEpoch;
      if (current && _appForeground) {
        _scheduleDraftPresentation(
            refreshHistory: returning && w.draftOwnership.retired);
        if (returning) unawaited(_loadActiveModelRoute());
      }
    }
  }

  bool _ownsSheet(BuildContext sheet, ChatWorkspace workspace, int action) =>
      mounted &&
      sheet.mounted &&
      identical(w, workspace) &&
      action == _workspaceAction &&
      (ModalRoute.of(sheet)?.isCurrent ?? true);

  bool get canReadSettings =>
      !reading.loading &&
      (w.isPreview
          ? !w.starting
          : w.canConfigure && w.chat?.state.autoMode != true);

  void readingChanged() {
    tailFollow.relayout();
    if (mounted) setState(() {});
  }

  Future<void> loadReading() async {
    final workspace = w, store = reading;
    final action = _readingAction;
    await store.load();
    if (mounted &&
        identical(w, workspace) &&
        identical(reading, store) &&
        action == _readingAction) {
      setState(() => readingFeedback = store.loadNotice);
    }
  }

  bool readerMetricsChanged(ScrollMetricsNotification notification) {
    tailFollow.observe();
    return false;
  }

  @override
  void initState() {
    super.initState();
    tailFollow = ChatTailFollow(
      schedule: (callback) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) callback();
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      },
      read: tailGeometry,
      jumpEstimated: () => moveTail(),
      alignMeasured: moveTail,
      estimatedEnd: () => !w.isPreview &&
              (w.chat?.state.messages.length ?? 101) <= 102 &&
              scroll.hasClients
          ? scroll.position.maxScrollExtent
          : null,
      settlingBounds: () =>
          scroll.hasClients &&
          scroll.position.outOfRange &&
          scroll.position.isScrollingNotifier.value,
    );
    _tailLine = w.chat?.state.storyLineId;
    _tailVersions = {
      for (final e in w.chat?.state.groups.entries ??
          <MapEntry<String, ({int count, int index})>>[])
        e.key: e.value.index
    };
    tailFollow.observe();
    wasPreview = w.isPreview;
    wasBusy = w.chat?.state.busy ?? false;
    openingIndex = w.preview?.index ?? 0;
    w.addListener(changed);
    _wasDraftRetired = w.draftOwnership.retired;
    reading = widget.readingPreferences ?? ChatReadingPreferences.shared;
    reading.addListener(readingChanged);
    unawaited(loadReading());
    unawaited(_loadActiveModelRoute());
    scroll.addListener(onScroll);
    WidgetsBinding.instance.addObserver(this);
    ChatFrameProbe.install();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final notice = w.takeDraftNotice();
      if (notice == null) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(notice)));
    });
  }

  void onScroll() {
    if (!scroll.hasClients) return;
    tailFollow.observe();
    if (w.isPreview) {
      openingOffsets[openingIndex] = scroll.offset;
    }
  }

  @override
  void didUpdateWidget(covariant ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace, w)) {
      tailFollow.cancel('workspace');
      oldWidget.workspace.removeListener(changed);
      w.addListener(changed);
      ++_workspaceAction;
      _wasDraftRetired = w.draftOwnership.retired;
      if (_routeCurrent && _appForeground) _scheduleDraftPresentation();
      lastFeedback = null;
      lastWorkspaceError = null;
      readingFeedback = null;
      ++_readingAction;
      _activeModelRoute.value = const ChatActiveModelRoute.empty();
      unawaited(_loadActiveModelRoute());
    }
    if (!identical(oldWidget.readingPreferences, widget.readingPreferences)) {
      reading.removeListener(readingChanged);
      reading = widget.readingPreferences ?? ChatReadingPreferences.shared;
      reading.addListener(readingChanged);
      ++_readingAction;
      unawaited(loadReading());
    }
  }

  void changed() {
    _updateScene();
    if (!mounted) return;
    final retired = w.draftOwnership.retired;
    if (retired && !_wasDraftRetired) ++_workspaceAction;
    _wasDraftRetired = retired;
    final state = w.chat?.state;
    if (_requestedModelScope != _modelScope) {
      unawaited(_loadActiveModelRoute());
    }
    final versions = {
      for (final e in state?.groups.entries ??
          <MapEntry<String, ({int count, int index})>>[])
        e.key: e.value.index
    };
    if (_tailLine != state?.storyLineId ||
        _tailVersions.entries.any((e) =>
            !versions.containsKey(e.key) || versions[e.key] != e.value)) {
      tailFollow.cancel('line-or-version');
    }
    _tailLine = state?.storyLineId;
    _tailVersions = versions;
    tailFollow.observe();
    final phase = state?.phase;
    if (phase != null && phase != ChatPhase.idle) {
      if (_tailPhase == null || _tailPhase == ChatPhase.idle) {
        if (!_tailTurnArmed) _tailTurnWasAtEnd = tailGeometry().visible;
        _tailTurnArmed = false;
      }
    } else if (phase == ChatPhase.idle &&
        _tailPhase != null &&
        _tailPhase != ChatPhase.idle) {
      if (_tailTurnWasAtEnd) tailFollow.maintainAfterTurn();
    }
    _tailPhase = phase;
    final feedback = w.chat?.state.feedback;
    final nextError =
        w.error ?? (feedback?.error == true ? feedback!.message : null);
    if (nextError != null && nextError != lastWorkspaceError) {
      final workspace = w, action = _workspaceAction;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !identical(w, workspace) ||
            action != _workspaceAction ||
            !_appForeground ||
            !_routeCurrent ||
            w.draftOwnership.retired ||
            (w.error ??
                    (w.chat?.state.feedback?.error == true
                        ? w.chat!.state.feedback!.message
                        : null)) !=
                nextError) {
          return;
        }
        if (tailGeometry().visible) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(nextError)));
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    lastWorkspaceError = nextError;
    final draftNotice = w.takeDraftNotice();
    if (draftNotice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(draftNotice)));
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    if (feedback != lastFeedback &&
        feedback != null &&
        !feedback.error &&
        feedback.action == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(feedback.message)));
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    lastFeedback = feedback;
    final next = w.preview?.index ?? 0;
    if (w.isPreview && next != openingIndex) {
      openingIndex = next;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scroll.hasClients) {
          scroll.jumpTo((openingOffsets[next] ?? 0)
              .clamp(0, scroll.position.maxScrollExtent));
        }
      });
    }
    final entering = wasPreview && !w.isPreview;
    if (entering) tailFollow.request();
    final busy = w.chat?.state.busy ?? false;
    if (wasPreview != w.isPreview ||
        wasBusy != busy ||
        wasStarting != w.starting ||
        wasDraftSaveFailed != w.draftSaveFailed) {
      setState(() {});
    }
    wasPreview = w.isPreview;
    wasBusy = busy;
    wasStarting = w.starting;
    wasDraftSaveFailed = w.draftSaveFailed;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _appForeground = true;
      final workspace = w;
      unawaited(workspace.resume().then((_) {
        if (mounted && identical(w, workspace) && _routeCurrent) {
          _scheduleDraftPresentation();
        }
      }));
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _appForeground = false;
      tailFollow.cancel('lifecycle');
      ++_presentationEpoch;
      w.suspend();
    }
  }

  Future<void> leave() async {
    tailFollow.cancel('back');
    final mediaQuery = context.getInheritedWidgetOfExactType<MediaQuery>();
    if ((mediaQuery?.data.viewInsets.bottom ?? 0) > 0) {
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    if (_leaving) return;
    if (w.chat?.state.busy == true || w.starting) {
      _leaving = true;
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('离开对话？'),
          content: const Text('离开将停止当前生成。已保存的消息仍会保留。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('继续阅读'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('停止并离开'),
            ),
          ],
        ),
      );
      _leaving = false;
      if (yes != true || !mounted) return;
    }
    w.suspend();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _showChatMenu() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final workspace = w;
    final choice = await showChatMenuSheet(
      context,
      workspace: workspace,
      activeModelLabel: _modelLabel,
      canReadSettings: () => canReadSettings,
    );
    if (!mounted || !identical(w, workspace)) return;
    switch (choice) {
      case 'author':
        await showChatAuthorBackstageSheet(
          context,
          workspace: workspace,
          isWorkspaceCurrent: () => identical(w, workspace),
          onAuthorNotes: () => authorNotes(workspace),
        );
      case 'settings':
        await configure(workspace, false);
      case 'reading':
        await readingSettings();
    }
  }

  Future<void> openings() async {
    final chosen = await showChatOpeningsSheet(context, () => w);
    if (chosen != null && mounted) w.selectOpening(chosen);
  }

  Future<void> readingSettings() async {
    if (!canReadSettings) return;
    final workspace = w, controller = w.chat, store = reading;
    if (controller != null && !controller.beginInteraction()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final result = await showChatReadingSettingsSheet(context, store.value);
      if (result == null ||
          !mounted ||
          !identical(w, workspace) ||
          !identical(reading, store)) {
        return;
      }
      final action = ++_readingAction;
      setState(() => readingFeedback = '正在保存并核实阅读偏好…');
      final receipt = await store.save(result);
      if (mounted &&
          identical(w, workspace) &&
          identical(reading, store) &&
          action == _readingAction) {
        setState(() => readingFeedback = receipt.message);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(receipt.message)));
      }
    } finally {
      await controller?.endInteraction();
    }
  }

  Future<void> cast() => showChatCastSheet(context, () => w);

  Future<void> tools() {
    final workspace = w, action = _workspaceAction;
    return showChatToolsSheet(
      context,
      workspace: workspace,
      isWorkspaceCurrent: () => identical(w, workspace),
      ownsSheet: (sheet) => _ownsSheet(sheet, workspace, action),
      canReadSettings: () => canReadSettings,
      onConfigure: (worldbooksOnly) => configure(workspace, worldbooksOnly),
      onAuthorNotes: () => authorNotes(workspace),
      onCast: cast,
      onOpeningReview: () => showChatOpeningReviewSheet(context, w),
      onStoryLines: () => storyLines(expected: workspace),
      onReadingSettings: readingSettings,
    );
  }

  Future<void> configure(ChatWorkspace workspace, bool worldbooksOnly,
      {bool focusBindings = false}) async {
    if (!mounted) return;
    final action = _workspaceAction;
    await showChatConfigurationSheet(
      context,
      workspace: workspace,
      worldbooksOnly: worldbooksOnly,
      focusBindings: focusBindings,
      access: widget.configurationAccess,
      providers: widget.configurationProviders,
      isWorkspaceCurrent: () => identical(w, workspace),
      ownsWorkspace: () => _ownsWorkspace(workspace, action),
      isRouteCurrent: () => _pageRoute?.isCurrent ?? true,
      onApplied: _loadActiveModelRoute,
      onUpgrade: upgradeIsolation,
    );
  }

  Future<void> upgradeIsolation() async {
    if (!mounted) return;
    final workspace = w, action = _workspaceAction;
    await showChatIsolationUpgradeSheet(
      context,
      workspace: workspace,
      ownsWorkspace: () => _ownsWorkspace(workspace, action),
    );
  }

  Future<void> retainLegacyIsolation() async {
    try {
      await w.retainLegacyIsolation();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法保存旧模式决定，请刷新后重试。')));
      }
    }
  }

  Future<void> providerSettings() async {
    final workspace = w;
    final controller = workspace.chat;
    if (!mounted ||
        !workspace.canConfigure ||
        controller == null ||
        !controller.beginInteraction()) {
      return;
    }
    try {
      await openChatProviderSettings(context);
    } finally {
      await controller.endInteraction();
      await workspace.refreshIsolationStatus();
      unawaited(_loadActiveModelRoute());
    }
  }

  Future<void> authorNotes(ChatWorkspace workspace) async {
    if (!mounted) return;
    final action = _workspaceAction;
    await showChatAuthorNotesSheet(
      context,
      workspace: workspace,
      access: widget.authorNotesAccess,
      ownsWorkspace: () => _ownsWorkspace(workspace, action),
      isRouteCurrent: () => _pageRoute?.isCurrent ?? true,
    );
  }

  bool _ownsWorkspace(ChatWorkspace workspace, int action) =>
      mounted && identical(w, workspace) && action == _workspaceAction;

  Future<void> storyLines({ChatWorkspace? expected}) async {
    if (!mounted) return;
    if (expected != null && !identical(w, expected)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前会话已变化，请重新打开故事线列表。')));
      return;
    }
    final workspace = w, action = _workspaceAction;
    await showChatStoryLinesSheet(
      context,
      workspace: workspace,
      isWorkspaceCurrent: () => identical(w, workspace),
      ownsRoute: () => _ownsRoute(action),
      ownsSheet: (sheet) => _ownsSheet(sheet, workspace, action),
    );
  }

  bool _ownsRoute(int action) =>
      action == _workspaceAction && (_pageRoute?.isCurrent ?? true);

  ChatController? _currentChat() => w.chat;

  Widget _messageActions(ChatMessage message) => ChatMessageMenu(
        workspace: w,
        message: message,
        onCopy: () => copyChatMessage(context, message),
        onEdit: () => editChatMessage(
          context,
          message,
          currentChat: _currentChat,
          workspaceAction: () => _workspaceAction,
        ),
        onDelete: () {
          final action = _workspaceAction;
          deleteChatMessage(
            context,
            message,
            currentChat: _currentChat,
            ownsRoute: () => _ownsRoute(action),
          );
        },
      );

  Widget _quarantineActions(ChatMessage message) => ChatQuarantineActions(
        controller: w.chat!,
        message: message,
        onEdit: () => editChatQuarantinedMessage(context, message, _currentChat),
      );

  @override
  Widget build(BuildContext context) {
    ChatFrameProbe.count('page');
    _updateScene();
    final workspace = w;
    final textScale = MediaQuery.textScalerOf(context);
    final scale = textScale.scale(17) / 17 * factor;
    final canvas = MusePaletteTheme.of(context).canvas;
    final globalNavigation = GlobalWorkspaceScope.maybeOf(context);
    final scaffold = Scaffold(
      backgroundColor: canvas,
      drawer: globalNavigation != null && !globalNavigation.usesTabs
          ? GlobalWorkspaceDrawer(api: globalNavigation.api, inGame: true)
          : null,
      resizeToAvoidBottomInset: true,
      appBar: ChatAppBar(
        workspace: workspace,
        activeModelRouteListenable: _activeModelRoute,
        textScale: textScale,
        onBack: leave,
        onStoryLines: () => storyLines(expected: w),
        onMenu: _showChatMenu,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (!w.isPreview && _scene.isNotEmpty)
              ChatSceneBookmarkBar(scene: _scene),
            Expanded(
              child: Stack(
                children: [
                  NotificationListener<ScrollMetricsNotification>(
                    onNotification: readerMetricsChanged,
                    child: NotificationListener<ScrollNotification>(
                      onNotification: userReaderScroll,
                      child: Listener(
                        onPointerDown: (_) {
                          _readerPointers++;
                          tailFollow.cancel('pointer');
                        },
                        onPointerUp: (_) {
                          if (_readerPointers > 0) _readerPointers--;
                        },
                        onPointerCancel: (_) {
                          if (_readerPointers > 0) _readerPointers--;
                          tailFollow.cancel('pointer-cancel');
                        },
                        onPointerSignal: (_) =>
                            tailFollow.cancel('pointer-signal'),
                        child: ChatReadingView(
                          key: ObjectKey(w),
                          viewportKey: readerKey,
                          tailEndKey: tailEndKey,
                          workspace: w,
                          onInspectWorldbooks: () => configure(w, true),
                          onConfigureBindings: () =>
                              configure(w, false, focusBindings: true),
                          onProviderSettings: providerSettings,
                          onUpgrade: upgradeIsolation,
                          onRetainLegacy: retainLegacyIsolation,
                          scroll: scroll,
                          scale: scale,
                          plain: plain,
                          preferenceNotice: readingFeedback == null
                              ? null
                              : Padding(
                                  padding: const EdgeInsets.symmetric(
                                      vertical: 10),
                                  child: Text(
                                    readingFeedback!,
                                    key: const Key('reading-result'),
                                    style: MuseTypography.caption.copyWith(
                                      color: MusePaletteTheme.of(context).ink2,
                                    ),
                                  ),
                                ),
                          quarantineActions: _quarantineActions,
                          userActions: _messageActions,
                          actions: (message) =>
                              ChatReplyActions(workspace: w, message: message),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: ChatJumpLatestOverlay(
                      workspace: workspace,
                      tailFollow: tailFollow,
                      canvas: canvas,
                    ),
                  ),
                ],
              ),
            ),
            WorkspaceSelector(
              workspace: w,
              select: (w) => (
                w.isPreview,
                w.preview?.index,
                w.canChangeOpening,
                w.preview?.frozen
              ),
              builder: (context, _) => w.isPreview
                  ? ChatOpeningNav(workspace: w, onChoose: openings)
                  : const SizedBox.shrink(),
            ),
            WorkspaceSelector(
              workspace: w,
              select: (w) => w.composerState,
              builder: (context, composer) => ChatComposer(
                workspace: w,
                composer: composer,
                factor: factor,
                activeModelRouteListenable: _activeModelRoute,
                onCast: cast,
                onTools: tools,
                onConfigure: () => configure(w, false),
                onSending: beginExplicitTurn,
              ),
            ),
          ],
        ),
      ),
    );
    return _ChatKeyboardPopScope(
      canPopWhenKeyboardClosed: !wasBusy && !w.starting,
      onLayoutChanged: () =>
          tailFollow.relayout(preserveConfirmedEnd: _readerPointers == 0),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(leave());
      },
      child: scaffold,
    );
  }

  @override
  void dispose() {
    _activeModelRoute.dispose();
    tailFollow.dispose();
    ++_presentationEpoch;
    ++_workspaceAction;
    reading.removeListener(readingChanged);
    ++_readingAction;
    w.removeListener(changed);
    w.dispose();
    WidgetsBinding.instance.removeObserver(this);
    scroll.dispose();
    super.dispose();
  }
}

class _ChatKeyboardPopScope extends StatefulWidget {
  const _ChatKeyboardPopScope({
    required this.canPopWhenKeyboardClosed,
    required this.onLayoutChanged,
    required this.onPopInvokedWithResult,
    required this.child,
  });

  final bool canPopWhenKeyboardClosed;
  final VoidCallback onLayoutChanged;
  final void Function(bool didPop, Object? result) onPopInvokedWithResult;
  final Widget child;

  @override
  State<_ChatKeyboardPopScope> createState() => _ChatKeyboardPopScopeState();
}

class _ChatKeyboardPopScopeState extends State<_ChatKeyboardPopScope> {
  (double, double)? _layout;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final layout = (
      MediaQuery.sizeOf(context).width,
      MediaQuery.viewInsetsOf(context).bottom,
    );
    final previous = _layout;
    _layout = layout;
    if (previous != null && previous != layout) widget.onLayoutChanged();
  }

  @override
  Widget build(BuildContext context) {
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return PopScope<Object?>(
      canPop: !keyboardOpen && widget.canPopWhenKeyboardClosed,
      onPopInvokedWithResult: widget.onPopInvokedWithResult,
      child: widget.child,
    );
  }
}
