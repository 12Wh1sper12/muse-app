import 'tail_follow.dart';
// ISOLATED R4 COPY: only navigation/render experiment wiring differs.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_configuration.dart';
import 'package:muse_app/application/provider_settings.dart';
import 'package:muse_app/application/chat_author_notes.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/ui/chat/chat_design.dart';
import 'package:muse_app/ui/chat/chat_frame_probe.dart';
import 'reading_view.dart';
import 'jump_control.dart';
import 'package:muse_app/ui/chat/chat_draft_editor.dart';
import 'package:muse_app/ui/chat/chat_message_editor.dart';
import 'package:muse_app/ui/chat/chat_configuration_sheet.dart';
import 'package:muse_app/ui/chat/chat_author_notes_sheet.dart';
import 'package:muse_app/ui/narrative/narrative_text.dart';
import 'package:muse_app/ui/chat/workspace_selector.dart';

/// M2-2F 功能性状态色：草稿未保存提示（克制暖红，非 C 主题色板成员）。
const draftUnsavedWarning = Color(0xFFC4786B);

/// Production native Chat surface; acceptance fixtures use this same widget.
class R4ChatPage extends StatefulWidget {
  final ChatWorkspace workspace;
  final R4JumpControl control;
  final ChatConfigurationAccess? configurationAccess;
  final ProviderSettingsService? configurationProviders;
  final ChatAuthorNotesAccess? authorNotesAccess;
  final ChatReadingPreferences? readingPreferences;
  const R4ChatPage(
      {super.key,
      required this.workspace,
      required this.control,
      this.configurationAccess,
      this.configurationProviders,
      this.authorNotesAccess,
      this.readingPreferences});
  @override
  State<R4ChatPage> createState() => R4ChatPageState();
}

class R4ChatPageState extends State<R4ChatPage> with WidgetsBindingObserver {
  ChatWorkspace get w => widget.workspace;
  final scroll = ScrollController(keepScrollOffset: false);
  final readerKey = GlobalKey<R4ReadingViewState>();
  bool jumpRunning = false;
  late final TailFollower tail;
  bool get candidate => widget.control.mode == R4Mode.candidate;
  String? _tailLine;
  Map<String, int> _selected = {};
  Object? _renderSignature;
  Future<Map<String, dynamic>> candidateLatest() async {
    final sw = Stopwatch()..start();
    final rebase = readerKey.currentState?.rebaseTail();
    final future = tail.request();
    final ticket = tail.epoch;
    final receipt = <String, dynamic>{
      'mode': 'candidate',
      'rebase': rebase,
      'started_us': DateTime.now().microsecondsSinceEpoch,
      'epoch': ticket
    };
    widget.control.last = receipt;
    follow = true;
    jumpVisible.value = false;
    final done = await future;
    receipt.addAll({
      'elapsed_us': sw.elapsedMicroseconds,
      'result': done,
      'cancelled': done['operation'] == 'cancelled',
      'final': mounted ? jumpStatus() : {'mounted': false}
    });
    // Each invocation returns its own immutable receipt.
    return Map.of(receipt);
  }

  void cancelTail(String reason) {
    if (!candidate) return;
    tail.cancel(reason);
    follow = false;
    if (mounted) jumpVisible.value = !w.isPreview;
  }

  final collapsed = ValueNotifier(false), jumpVisible = ValueNotifier(false);
  final openingOffsets = <int, double>{};
  int openingIndex = 0;
  bool wasPreview = true, wasBusy = false, wasStarting = false, follow = true;
  bool wasDraftSaveFailed = false;
  String? lastStream;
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

  Map<String, dynamic> jumpStatus() => {
        'mode': widget.control.mode.name,
        'tail_visible': readerKey.currentState?.tailVisible ?? false,
        'tail_aligned': readerKey.currentState?.tailAligned ?? false,
        'pixels': scroll.hasClients ? scroll.position.pixels : null,
        'min': scroll.hasClients ? scroll.position.minScrollExtent : null,
        'max': scroll.hasClients ? scroll.position.maxScrollExtent : null,
        'follow': candidate ? tail.intent : follow,
        if (candidate) 'tail_operation': tail.status,
        if (candidate)
          'anchor_epoch': readerKey.currentState?.registry.renderEpoch,
        if (candidate) 'tail_centered': readerKey.currentState?.tailCentered,
        'origin': readerKey.currentState?.originId,
        'line': w.chat?.state.storyLineId,
        'mounted': mounted,
        'reader_generation': readerKey.currentState?.generation,
        'reader_geometry': readerKey.currentState?.geometry()
      };

  Future<Map<String, dynamic>> jumpLatest({bool animate = false}) async {
    if (candidate) return candidateLatest();
    final control = widget.control,
        workspace = w,
        line = w.chat?.state.storyLineId;
    final mode = control.mode;
    final ticket = ++control.epoch;
    control.cancelReason = null;
    final sw = Stopwatch()..start();
    final receipt = <String, dynamic>{
      'mode': mode.name,
      'animate': animate,
      'started_us': DateTime.now().microsecondsSinceEpoch
    };
    control.last = receipt;
    var stages = 0;
    int? firstCorrect;
    bool valid() =>
        mounted &&
        identical(w, workspace) &&
        w.chat?.state.storyLineId == line &&
        control.epoch == ticket;
    Future<void> frame() async {
      await WidgetsBinding.instance.endOfFrame;
      if (valid() &&
          (readerKey.currentState?.tailAligned ?? false) &&
          firstCorrect == null) {
        firstCorrect = sw.elapsedMicroseconds;
      }
    }

    follow = false;
    jumpRunning = true;
    if (mode == R4Mode.anchor) {
      receipt['rebase'] = readerKey.currentState!.rebase();
      await frame();
    }
    if (valid() && animate && mode != R4Mode.staged) {
      await scroll.animateTo(scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 450), curve: Curves.linear);
      await frame();
    } else if (mode == R4Mode.staged) {
      while (valid() && stages < 2048) {
        final p = scroll.position, delta = p.maxScrollExtent - p.pixels;
        if (delta <= .5 && (readerKey.currentState?.tailVisible ?? false)) {
          break;
        }
        scroll.jumpTo((p.pixels + p.viewportDimension * 4)
            .clamp(p.minScrollExtent, p.maxScrollExtent));
        stages++;
        await frame();
      }
    } else if (valid()) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      stages++;
      await frame();
    }
    if (mode == R4Mode.anchor) {
      for (var i = 0; i < 8 && valid(); i++) {
        if ((readerKey.currentState?.tailVisible ?? false) &&
            scroll.position.extentAfter < .5) {
          break;
        }
        scroll.jumpTo(scroll.position.maxScrollExtent);
        stages++;
        await frame();
      }
    }
    final actionUs = sw.elapsedMicroseconds;
    if (control.epoch == ticket) jumpRunning = false;
    if (valid()) {
      onScroll();
      for (var i = 0; i < 3 && firstCorrect == null; i++) {
        await frame();
      }
    }
    receipt.addAll({
      'elapsed_us': sw.elapsedMicroseconds,
      'navigation_us': actionUs,
      'first_correct_framework_us': firstCorrect,
      'stages': stages,
      'cancelled': !valid(),
      'cancellation_reason': control.cancelReason,
      'final': jumpStatus()
    });
    return Map.of(receipt);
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (candidate) {
      final signature = (
        MediaQuery.sizeOf(context).width,
        MediaQuery.viewInsetsOf(context).bottom
      );
      if (_renderSignature != null && signature != _renderSignature) {
        tail.renderChanged('width-keyboard');
      }
      _renderSignature = signature;
    }
    final route = ModalRoute.of(context);
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (!identical(route, _pageRoute) || current != _routeCurrent) {
      final returning =
          identical(route, _pageRoute) && current && !_routeCurrent;
      _pageRoute = route;
      _routeCurrent = current;
      if (!current) cancelTail('route-hidden');
      ++_presentationEpoch;
      if (current && _appForeground) {
        _scheduleDraftPresentation(
            refreshHistory: returning && w.draftOwnership.retired);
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
    if (candidate) tail.renderChanged('reading');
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

  double? readerViewport;

  bool readerMetricsChanged(ScrollMetricsNotification notification) {
    if (candidate) {
      tail.notice('metrics');
      return false;
    }
    final next = notification.metrics.viewportDimension;
    final resized = readerViewport != null && readerViewport != next;
    readerViewport = next;
    if (resized && follow && !w.isPreview) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scroll.hasClients && follow && !jumpRunning) {
          scroll.jumpTo(scroll.position.maxScrollExtent);
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    tail = TailFollower(
        schedule: (callback) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) callback();
          });
          WidgetsBinding.instance.ensureVisualUpdate();
        },
        aligned: () =>
            mounted &&
            scroll.hasClients &&
            (readerKey.currentState?.tailAligned ?? false),
        correct: () {
          if (mounted && scroll.hasClients) {
            scroll.jumpTo(scroll.position.maxScrollExtent);
          }
        });
    widget.control.onCancel = cancelTail;
    _tailLine = w.chat?.state.storyLineId;
    _selected = {
      for (final e in w.chat?.state.groups.entries ??
          <MapEntry<String, ({int count, int index})>>[])
        e.key: e.value.index
    };
    widget.control.latest = jumpLatest;
    widget.control.status = jumpStatus;
    wasPreview = w.isPreview;
    wasBusy = w.chat?.state.busy ?? false;
    openingIndex = w.preview?.index ?? 0;
    w.addListener(changed);
    _wasDraftRetired = w.draftOwnership.retired;
    reading = widget.readingPreferences ?? ChatReadingPreferences.shared;
    reading.addListener(readingChanged);
    unawaited(loadReading());
    scroll.addListener(onScroll);
    WidgetsBinding.instance.addObserver(this);
    ChatFrameProbe.install();
    // 草稿恢复提示产生于页面挂载之前，挂载后主动消费一次。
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
    if (candidate) {
      follow = tail.intent;
    } else {
      follow =
          !jumpRunning && scroll.position.maxScrollExtent - scroll.offset < 96;
    }
    jumpVisible.value = !w.isPreview && !follow;
    if (w.isPreview) {
      openingOffsets[openingIndex] = scroll.offset;
      collapsed.value = false;
    } else if (scroll.position.extentBefore > 120) {
      collapsed.value = true;
    } else if (scroll.position.extentBefore < 40) {
      collapsed.value = false;
    }
  }

  @override
  void didUpdateWidget(covariant R4ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace, w)) {
      cancelTail('workspace-replaced');
      oldWidget.workspace.removeListener(changed);
      w.addListener(changed);
      ++_workspaceAction;
      _wasDraftRetired = w.draftOwnership.retired;
      if (_routeCurrent && _appForeground) _scheduleDraftPresentation();
      lastWorkspaceError = null;
      lastFeedback = null;
      readingFeedback = null;
      ++_readingAction;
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
    if (!mounted) return;
    if (candidate) {
      final state = w.chat?.state;
      final selected = {
        for (final e in state?.groups.entries ??
            <MapEntry<String, ({int count, int index})>>[])
          e.key: e.value.index
      };
      final versionChanged = _selected.entries.any(
          (e) => selected.containsKey(e.key) && selected[e.key] != e.value);
      if (_tailLine != state?.storyLineId || versionChanged) {
        tail.renderChanged(versionChanged ? 'selected-version' : 'story-line',
            preserveIntent: false);
        follow = false;
      }
      _tailLine = state?.storyLineId;
      _selected = selected;
      tail.notice('projection');
    }
    final retired = w.draftOwnership.retired;
    if (retired && !_wasDraftRetired) ++_workspaceAction;
    _wasDraftRetired = retired;
    final feedback = w.chat?.state.feedback;
    final recoveryChanged = feedback != lastFeedback &&
        (feedback?.action != null || feedback?.error == true);
    final newWorkspaceError = w.error != null && w.error != lastWorkspaceError;
    lastWorkspaceError = w.error;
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
      // A lazy footer may be offscreen, so no section necessarily schedules a
      // frame for informational feedback. Flush this post-frame presentation.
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
    final stream = w.chat?.state.streamingMessage?.content;
    final entering = wasPreview && !w.isPreview;
    if (!candidate &&
        (entering ||
            (stream != lastStream && follow && !w.isPreview) ||
            (recoveryChanged && follow) ||
            newWorkspaceError)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scroll.hasClients) {
          scroll.jumpTo(scroll.position.maxScrollExtent);
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    lastStream = stream;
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
      cancelTail('lifecycle');
      ++_presentationEpoch;
      w.suspend();
    }
  }

  Future<void> leave() async {
    cancelTail('back');
    if (MediaQuery.viewInsetsOf(context).bottom > 0) {
      FocusScope.of(context).unfocus();
      return;
    }
    if (w.chat?.state.busy == true || w.starting) {
      final yes = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                  title: const Text('离开对话？'),
                  content: const Text('离开将停止当前生成。已保存的消息仍会保留。'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('继续阅读')),
                    TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('停止并离开'))
                  ]));
      if (yes != true || !mounted) return;
    }
    w.suspend();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> openings() async {
    final p = w.preview;
    if (p == null || p.frozen) return;
    final chosen = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .8),
            child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(22),
                children: [
                  const Text('换个开始', style: TextStyle(fontSize: 20)),
                  const SizedBox(height: 8),
                  const Text('选择只改变预览；回应后才建立正式对话。',
                      style: TextStyle(fontSize: 12)),
                  for (var i = 0; i < p.openings.length; i++)
                    Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.all(16),
                                side: BorderSide(
                                    color: i == p.index
                                        ? immersiveChatStyle.dialogueColor
                                        : chatLine),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12))),
                            onPressed: () => Navigator.pop(context, i),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                      '${i + 1}. ${ChatLabels.of(w).openingTitle(i)}'),
                                  const SizedBox(height: 8),
                                  Text(p.openings[i].text.replaceAll('\n', ' '),
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 12,
                                          height: 1.75,
                                          color: immersiveChatStyle
                                              .narrationColor))
                                ]))),
                ])),
      ),
    );
    if (chosen != null && mounted) w.selectOpening(chosen);
  }

  Future<void> readingSettings() async {
    if (!canReadSettings) return;
    final workspace = w, controller = w.chat, store = reading;
    if (controller != null && !controller.beginInteraction()) return;
    FocusScope.of(context).unfocus();
    var buffer = store.value;
    try {
      final result = await showModalBottomSheet<ChatReadingValue>(
          context: context,
          isScrollControlled: true,
          builder: (context) => StatefulBuilder(
              builder: (context, setBuffer) => SafeArea(
                  child: ConstrainedBox(
                      constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(context).height * .8),
                      child: ListView(
                          shrinkWrap: true,
                          padding: const EdgeInsets.all(22),
                          children: [
                            const Text('阅读设置', style: TextStyle(fontSize: 20)),
                            const SizedBox(height: 10),
                            const Text('全局阅读偏好 · 保留克制夜页主题',
                                style: TextStyle(fontSize: 12)),
                            const SizedBox(height: 16),
                            Wrap(spacing: 8, children: [
                              for (final f in [1.0, 1.25, 1.5])
                                ChoiceChip(
                                    label: Text('${(f * 100).round()}%'),
                                    selected: f == buffer.factor,
                                    onSelected: (_) => setBuffer(() =>
                                        buffer = buffer.copyWith(factor: f)))
                            ]),
                            const SizedBox(height: 14),
                            SwitchListTile(
                                key: const Key('reading-plain'),
                                contentPadding: EdgeInsets.zero,
                                title: const Text('纯文本阅读'),
                                subtitle: const Text('保留原始标记，不改变消息内容'),
                                value: buffer.plain,
                                onChanged: (value) => setBuffer(() =>
                                    buffer = buffer.copyWith(plain: value))),
                            FilledButton(
                                key: const Key('reading-save'),
                                onPressed: () => Navigator.pop(context, buffer),
                                child: const Text('保存阅读设置')),
                            TextButton(
                                key: const Key('reading-cancel'),
                                onPressed: () => Navigator.pop(context),
                                child: const Text('取消')),
                          ])))));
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

  Future<void> cast() async {
    final workspace = w;
    final controller = w.chat;
    if (controller != null && !controller.beginInteraction()) return;
    String? action;
    try {
      if (controller != null) await controller.inspectParticipants();
      if (!mounted || !identical(w, workspace)) return;
      final state = controller?.state;
      final members = state?.memberIds ?? [w.preview!.cardId];
      action = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        builder: (context) => SafeArea(
            child: ConstrainedBox(
                constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * .8),
                child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(22),
                    children: [
                      const Text('同行的人', style: TextStyle(fontSize: 20)),
                      if (controller?.group == true)
                        Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(w.manualSpeakerSelection
                                ? '手动发言：发送与继续使用所选角色。自动轮次沿用会话策略，默认首位有效成员。'
                                : '会话策略：${_speakerStrategyLabel(w.speakerStrategy)}。由现有发言规划选择角色。')),
                      for (final id in members)
                        ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading:
                                ChatAvatar(state?.names[id] ?? w.preview!.name),
                            title: Text(state?.names[id] ?? w.preview!.name),
                            subtitle: Text(id == members.first
                                ? ChatLabels.of(w).caption
                                : '故事中的同行者'),
                            trailing: controller?.group == true &&
                                    w.manualSpeakerSelection
                                ? TextButton(
                                    onPressed: () => Navigator.pop(context, id),
                                    child: Text(state?.selectedSpeaker == id
                                        ? '已选择'
                                        : '选择发言'))
                                : null),
                      if (controller?.group == true)
                        ListTile(
                            key: const Key('chat-auto-start'),
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.play_circle_outline),
                            title: const Text('启动自动发言 · 最多 3 轮'),
                            subtitle: const Text('每轮一次生成请求；可随时停止。离页、后台与重启后暂停。'),
                            onTap: () => Navigator.pop(context, ':auto')),
                    ]))),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('无法核实会话角色：$error')));
      }
    } finally {
      await controller?.endInteraction();
    }
    if (!mounted ||
        !identical(w, workspace) ||
        controller == null ||
        !identical(w.chat, controller)) {
      return;
    }
    if (action == ':auto') {
      controller.toggleAutoMode();
    } else if (action != null) {
      controller.selectSpeaker(action);
    }
  }

  Future<void> tools() async {
    final workspace = w;
    final controller = w.chat;
    final action = _workspaceAction;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => WorkspaceSelector(
          workspace: workspace,
          select: (w) => (
                w.canSwitchStoryLine,
                w.canConfigure,
                w.canEditAuthorNotes,
                w.chat?.state.storyLineName
              ),
          builder: (context, _) => SafeArea(
              child: ConstrainedBox(
                  constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * .8),
                  // M2-6A 起条目增多，窄屏/大字号下必须可滚动。
                  child: ListView(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      children: [
                        const ListTile(title: Text('对话工具')),
                        ListTile(
                            leading: const Icon(Icons.auto_stories_outlined),
                            title: const Text('继续故事'),
                            subtitle: controller == null
                                ? const Text('正式聊天后可用')
                                : null,
                            enabled: identical(w, workspace) &&
                                controller?.state.canSend == true,
                            onTap: () {
                              if (!_ownsSheet(context, workspace, action) ||
                                  !workspace.canSend) {
                                return;
                              }
                              Navigator.pop(context);
                              controller?.continueConversation();
                            }),
                        ListTile(
                            key: const Key('chat-story-lines'),
                            leading: const Icon(Icons.alt_route_outlined),
                            title: const Text('故事线'),
                            subtitle: controller == null
                                ? const Text('正式聊天后可用')
                                : Text('当前：${controller.state.storyLineName}'),
                            enabled: identical(w, workspace) &&
                                workspace.canSwitchStoryLine,
                            onTap: () {
                              if (!_ownsSheet(context, workspace, action) ||
                                  !workspace.canSwitchStoryLine) {
                                return;
                              }
                              Navigator.pop(context);
                              storyLines(expected: workspace);
                            }),
                        ListTile(
                            key: const Key('chat-opening-review'),
                            leading: const Icon(Icons.menu_book_outlined),
                            title: const Text('本次开场'),
                            subtitle: controller == null
                                ? const Text('正式聊天后可用')
                                : null,
                            enabled: controller != null,
                            onTap: () {
                              if (!_ownsSheet(context, workspace, action)) {
                                return;
                              }
                              Navigator.pop(context);
                              openingReview();
                            }),
                        ListTile(
                            key: const Key('chat-worldbooks'),
                            enabled: identical(w, workspace) &&
                                workspace.canConfigure,
                            leading: const Icon(Icons.public),
                            title: const Text('世界书'),
                            onTap: () {
                              if (!_ownsSheet(context, workspace, action) ||
                                  !workspace.canConfigure) {
                                return;
                              }
                              Navigator.pop(context);
                              configure(workspace, true);
                            }),
                        ListTile(
                            key: const Key('chat-model-configuration'),
                            enabled: identical(w, workspace) &&
                                workspace.canConfigure,
                            leading: const Icon(Icons.settings_outlined),
                            title: const Text('模型与会话配置'),
                            onTap: () {
                              if (!_ownsSheet(context, workspace, action) ||
                                  !workspace.canConfigure) {
                                return;
                              }
                              Navigator.pop(context);
                              configure(workspace, false);
                            }),
                        ListTile(
                            key: const Key('chat-author-notes'),
                            enabled: identical(w, workspace) &&
                                workspace.canEditAuthorNotes,
                            leading: const Icon(Icons.edit_note),
                            title: const Text('作者笔记'),
                            onTap: () {
                              if (!_ownsSheet(context, workspace, action) ||
                                  !workspace.canEditAuthorNotes) {
                                return;
                              }
                              Navigator.pop(context);
                              authorNotes(workspace);
                            }),
                      ])))),
    );
  }

  Future<void> configure(ChatWorkspace workspace, bool worldbooksOnly) async {
    if (!mounted ||
        !identical(w, workspace) ||
        !(_pageRoute?.isCurrent ?? true)) {
      return;
    }
    final action = _workspaceAction;
    final editor = await workspace.openConfiguration(
        worldbooksOnly: worldbooksOnly,
        access: widget.configurationAccess,
        providers: widget.configurationProviders,
        ownsWorkspace: () =>
            mounted && identical(w, workspace) && action == _workspaceAction);
    if (editor == null) return;
    try {
      if (!mounted ||
          !identical(w, workspace) ||
          action != _workspaceAction ||
          !(_pageRoute?.isCurrent ?? true)) {
        return;
      }
      await showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          builder: (_) => ChatConfigurationSheet(editor: editor));
    } finally {
      await editor.close();
    }
  }

  Future<void> authorNotes(ChatWorkspace workspace) async {
    if (!mounted ||
        !identical(w, workspace) ||
        !(_pageRoute?.isCurrent ?? true)) {
      return;
    }
    final action = _workspaceAction;
    final editor = await workspace.openAuthorNotes(
        access: widget.authorNotesAccess,
        ownsWorkspace: () =>
            mounted && identical(w, workspace) && action == _workspaceAction);
    if (editor == null) return;
    try {
      if (!mounted ||
          !identical(w, workspace) ||
          action != _workspaceAction ||
          !(_pageRoute?.isCurrent ?? true)) {
        return;
      }
      await showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          builder: (_) => ChatAuthorNotesSheet(editor: editor));
    } finally {
      await editor.close();
    }
  }

  /// M2-6A：真实故事线列表与显式切换。列表来自既有 controller 状态
  /// （gateway.loadStoryLines 的唯一事实源）；切换执行 workspace 的
  /// 安全流程并按结果给出真实反馈。
  Future<void> storyLines({ChatWorkspace? expected}) async {
    if (expected != null && !identical(w, expected)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前会话已变化，请重新打开故事线列表。')));
      return;
    }
    final workspace = w;
    final controller = w.chat;
    final action = _workspaceAction;
    if (controller == null || !mounted) return;
    final target = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => WorkspaceSelector(
          workspace: workspace,
          select: (w) => (w.chat?.state, w.canSwitchStoryLine),
          builder: (context, _) {
            final state = controller.state;
            return SafeArea(
                child: ConstrainedBox(
                    constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(context).height * .8),
                    child: ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.all(22),
                        children: [
                          const Text('故事线', style: TextStyle(fontSize: 20)),
                          const Padding(
                              padding: EdgeInsets.symmetric(vertical: 10),
                              child: Text(
                                  '切换前会保存当前线的草稿并读取所选线；'
                                  '生成、自动发言或结果待核对期间不可切换。',
                                  style: TextStyle(fontSize: 12))),
                          if (state.storyLines.isEmpty)
                            const Padding(
                                padding: EdgeInsets.symmetric(vertical: 18),
                                child: Text('本会话暂无故事线记录。')),
                          for (final line in state.storyLines)
                            ListTile(
                                key: Key('story-line-${line.id}'),
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(line.id == state.storyLineId
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_off_outlined),
                                title: Text(line.name),
                                subtitle: line.id == state.storyLineId
                                    ? const Text('当前故事线')
                                    : null,
                                enabled: line.id != state.storyLineId &&
                                    identical(w, workspace) &&
                                    workspace.canSwitchStoryLine,
                                onTap: () {
                                  if (!_ownsSheet(context, workspace, action)) {
                                    if (mounted && !identical(w, workspace)) {
                                      ScaffoldMessenger.of(this.context)
                                          .showSnackBar(const SnackBar(
                                              content:
                                                  Text('当前会话已变化，本次未切换故事线。')));
                                    }
                                    return;
                                  }
                                  if (!workspace.canSwitchStoryLine) return;
                                  Navigator.pop(context, line.id);
                                }),
                        ])));
          }),
    );
    if (target == null || !mounted) return;
    if (!identical(w, workspace) || !identical(w.chat, controller)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前会话已变化，本次未切换故事线。')));
      return;
    }
    if (action != _workspaceAction ||
        !(_pageRoute?.isCurrent ?? true) ||
        workspace.draftOwnership.retired) {
      return;
    }
    final result = await workspace.switchStoryLine(target);
    if (!mounted ||
        action != _workspaceAction ||
        !(_pageRoute?.isCurrent ?? true) ||
        !identical(w, workspace) ||
        !identical(w.chat, controller)) {
      return;
    }
    final line =
        controller.state.storyLines.where((l) => l.id == target).firstOrNull;
    final confirmed = line != null && controller.state.storyLineId == target;
    final message = switch (result) {
      ChatLineSwitchResult.done =>
        confirmed ? '已切换到「${line.name}」。' : '故事线已变化，请重新核实当前结果。',
      ChatLineSwitchResult.alreadyCurrent => '已是当前故事线。',
      ChatLineSwitchResult.draftFailed => '当前线草稿未能保存，本次未切换；输入已保留，请重试。',
      ChatLineSwitchResult.notApplied => '切换未能保存，当前线未变化；输入与草稿已保留。',
      ChatLineSwitchResult.refreshUncertain =>
        '切换可能已保存，页面尚未完成核实；请刷新结果后核对。两条线的草稿与输入均未丢弃。',
      ChatLineSwitchResult.draftUnverified =>
        '数据库已切换，但目标线草稿尚未核实；原文件与旧线输入已保留，暂不能发送。',
      ChatLineSwitchResult.notAllowed => '当前状态不可切换故事线。',
    };
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// M2-6A：已保存开场的只读回看。内容来自 open 时预载的只读投影；
  /// 不重算宏、不生成、不发送。
  Future<void> openingReview() async {
    if (w.chat == null || !mounted) return;
    final opening = w.savedOpening;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
          child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .8),
              child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(22),
                  children: [
                    const Text('本次开场', style: TextStyle(fontSize: 20)),
                    const SizedBox(height: 6),
                    Text(
                        opening.found
                            ? '这段开场在本会话创建时已固定保存；此处只读回看，不重新生成或重新发送。'
                            : '本会话没有固定开场记录（群聊继承或旧会话）；此处不会生成或补发开场。',
                        style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 12),
                    if (opening.found)
                      NarrativeText(
                          data: opening.text,
                          style: immersiveChatStyle,
                          selectable: true)
                    else
                      const Padding(
                          padding: EdgeInsets.symmetric(vertical: 18),
                          child: Text('无固定开场记录。')),
                  ]))),
    );
  }

  Future<void> messageMenu(ChatMessage message) async {
    final controller = w.chat;
    if (controller == null || !controller.beginMessageInspection()) return;
    final line = controller.state.storyLineId;
    try {
      final fresh = await controller.inspectMessage(message, line);
      final versions = await controller.readVersions(fresh);
      if (!mounted) return;
      final editable = controller.canEditMessage(fresh);
      final edit = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .8),
              child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(22),
                  children: [
                    Text(fresh.isUser ? '你的消息' : 'AI 消息与版本',
                        style: const TextStyle(fontSize: 20)),
                    const SizedBox(height: 8),
                    const Text('历史版本仅供查看或复制，不改变后续剧情。',
                        style: TextStyle(fontSize: 12)),
                    ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.copy_outlined),
                        title: const Text('复制当前原文'),
                        onTap: () async {
                          await Clipboard.setData(
                              ClipboardData(text: fresh.content));
                          if (context.mounted) Navigator.pop(context, false);
                        }),
                    if (editable)
                      ListTile(
                          key: const Key('message-edit-open'),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.edit_outlined),
                          title: const Text('编辑末条消息'),
                          onTap: () => Navigator.pop(context, true))
                    else
                      Text(
                          fresh.isAssistant
                              ? 'AI 原文只读；仅末条回复可明确重写。'
                              : '这条消息只读；已有后续内容或当前结果尚待核对。',
                          style: const TextStyle(fontSize: 12)),
                    ExpansionTile(title: const Text('查看消息原文'), children: [
                      Padding(
                          padding: const EdgeInsets.all(12),
                          child: SelectableText(fresh.content))
                    ]),
                    for (var i = 0; i < versions.length; i++)
                      ExpansionTile(
                          title: Text(
                              '${i + 1}/${versions.length}${versions[i].selected ? ' · 当前' : ''}${versions[i].completion == MessageCompletion.stopped ? ' · 已停止' : ''}'),
                          children: [
                            Padding(
                                padding: const EdgeInsets.all(12),
                                child: SelectableText(versions[i].content)),
                            TextButton(
                                onPressed: () => Clipboard.setData(
                                    ClipboardData(text: versions[i].content)),
                                child: Text('复制版本 ${i + 1}'))
                          ]),
                  ])),
        ),
      );
      if (edit == true && mounted && identical(w.chat, controller)) {
        final target = await controller.prepareMessageEdit(fresh, line);
        if (!mounted) return;
        await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (_) =>
                ChatMessageEditor(controller: controller, edit: target));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('消息或作用域已变化，请刷新后重新打开；未修改原文。')));
      }
    } finally {
      await controller.endMessageInspection();
    }
  }

  @override
  Widget build(BuildContext context) {
    ChatFrameProbe.count('page');
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final labels = ChatLabels.of(w);
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16 * factor;
    return PopScope(
      canPop: !keyboard && !wasBusy && !w.starting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(leave());
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        backgroundColor: immersiveChatStyle.backgroundColor,
        appBar: AppBar(
            toolbarHeight: 52,
            backgroundColor: immersiveChatStyle.backgroundColor,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            shape: const Border(bottom: BorderSide(color: chatLine)),
            leading: IconButton(
                tooltip: '返回',
                onPressed: leave,
                icon: const Icon(Icons.chevron_left)),
            title: Text(labels.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 16,
                    letterSpacing: 1.6,
                    fontWeight: FontWeight.w500)),
            centerTitle: true,
            actions: [
              WorkspaceSelector(
                  workspace: w,
                  select: (w) => (
                        w.canConfigure,
                        w.starting,
                        w.isPreview,
                        w.chat?.state.autoMode
                      ),
                  builder: (context, _) => IconButton(
                      tooltip: '阅读设置',
                      onPressed: canReadSettings ? readingSettings : null,
                      icon: const Icon(Icons.menu_book_outlined, size: 21))),
              IconButton(
                  tooltip: '会话菜单',
                  onPressed: tools,
                  icon: const Icon(Icons.more_horiz, size: 21))
            ]),
        body: SafeArea(
            top: false,
            child: Column(children: [
              ValueListenableBuilder<bool>(
                  valueListenable: collapsed,
                  builder: (context, hidden, _) => AnimatedSize(
                      duration: const Duration(milliseconds: 200),
                      alignment: Alignment.topCenter,
                      child: hidden && !w.isPreview
                          ? const SizedBox.shrink()
                          : WorkspaceSelector(
                              workspace: w,
                              select: (w) => (
                                    w.isPreview,
                                    w.chat?.state.storyLineId,
                                    w.chat?.state.storyLineName,
                                    w.chat?.state.memberIds
                                        .map((id) =>
                                            '$id:${w.chat?.state.names[id]}')
                                        .join('|')
                                  ),
                              builder: (context, _) => Container(
                                  height: 48,
                                  decoration: const BoxDecoration(
                                      border: Border(
                                          bottom: BorderSide(color: chatLine))),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14),
                                  child: Row(children: [
                                    Expanded(
                                        child: SingleChildScrollView(
                                            scrollDirection: Axis.horizontal,
                                            child: Row(children: [
                                              for (final id
                                                  in w.chat?.memberIds ??
                                                      [w.preview!.cardId])
                                                TextButton(
                                                    onPressed: cast,
                                                    style: TextButton.styleFrom(
                                                        padding:
                                                            const EdgeInsets
                                                                .only(
                                                                right: 12)),
                                                    child: Row(children: [
                                                      ChatAvatar(w.chat?.state
                                                              .names[id] ??
                                                          w.preview!.name),
                                                      const SizedBox(width: 7),
                                                      Text(
                                                          w.chat?.state
                                                                  .names[id] ??
                                                              w.preview!.name,
                                                          style: TextStyle(
                                                              fontSize: 11,
                                                              color:
                                                                  immersiveChatStyle
                                                                      .bodyColor))
                                                    ]))
                                            ]))),
                                    if (!w.isPreview)
                                      Text(w.chat!.state.storyLineName,
                                          style: TextStyle(
                                              fontSize: 11,
                                              color: immersiveChatStyle
                                                  .narrationColor)),
                                  ]))))),
              Expanded(
                  child: NotificationListener<ScrollMetricsNotification>(
                      onNotification: readerMetricsChanged,
                      child: R4ReadingView(
                          key: readerKey,
                          control: widget.control,
                          workspace: w,
                          scroll: scroll,
                          scale: scale,
                          plain: plain,
                          preferenceNotice: readingFeedback == null
                              ? null
                              : Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 10),
                                  child: Text(readingFeedback!,
                                      key: const Key('reading-result'))),
                          onMessageMenu: messageMenu,
                          actions: (message) => _ReplyActions(
                              workspace: w,
                              message: message,
                              onHistory: () => messageMenu(message))))),
              ValueListenableBuilder<bool>(
                  valueListenable: jumpVisible,
                  builder: (context, show, _) => show
                      ? Align(
                          alignment: Alignment.centerRight,
                          child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                              child: OutlinedButton(
                                  onPressed: () {
                                    unawaited(jumpLatest());
                                  },
                                  child: const Text('回到最新 ↓',
                                      style: TextStyle(fontSize: 12)))))
                      : const SizedBox.shrink()),
              WorkspaceSelector(
                  workspace: w,
                  select: (w) => (
                        w.isPreview,
                        w.preview?.index,
                        w.canChangeOpening,
                        w.preview?.frozen
                      ),
                  builder: (context, _) => w.isPreview
                      ? _OpeningNav(workspace: w, onChoose: openings)
                      : const SizedBox.shrink()),
              WorkspaceSelector(
                  workspace: w,
                  select: (w) => (
                        w.draft,
                        w.canSend,
                        w.starting,
                        w.isPreview,
                        w.lineSwitching,
                        w.chat?.state.phase,
                        w.chat?.state.selectedSpeaker,
                        w.chat?.state.autoMode,
                        w.chat?.state.autoTicks,
                        w.chat?.state.streamingIndex,
                        w.pendingFirstGeneration,
                        w.needsRecoveryConfirmation,
                        w.recoveryBlocked,
                        w.draftReadOnly,
                        w.draftSaveFailed
                      ),
                  builder: (context, _) => _ChatComposer(
                      workspace: w,
                      factor: factor,
                      onCast: cast,
                      onTools: tools)),
            ])),
      ),
    );
  }

  @override
  void dispose() {
    tail.dispose();
    if (widget.control.status == jumpStatus) {
      widget.control.status = null;
      widget.control.latest = null;
      widget.control.onCancel = null;
    }
    ++_presentationEpoch;
    ++_workspaceAction;
    reading.removeListener(readingChanged);
    ++_readingAction;
    w.removeListener(changed);
    w.dispose();
    WidgetsBinding.instance.removeObserver(this);
    scroll.dispose();
    collapsed.dispose();
    jumpVisible.dispose();
    super.dispose();
  }
}

class _OpeningNav extends StatelessWidget {
  final ChatWorkspace workspace;
  final VoidCallback onChoose;
  const _OpeningNav({required this.workspace, required this.onChoose});
  @override
  Widget build(BuildContext context) {
    final p = workspace.preview!;
    final count = p.openings.isEmpty ? 1 : p.openings.length;
    ButtonStyle buttonStyle = OutlinedButton.styleFrom(
        backgroundColor: immersiveChatStyle.backgroundColor,
        minimumSize: const Size(48, 48),
        padding: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        side: const BorderSide(color: chatLine));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
          color: immersiveChatStyle.surfaceColor,
          border: const Border(top: BorderSide(color: chatLine))),
      child: Row(children: [
        OutlinedButton(
            key: const Key('opening-prev'),
            style: buttonStyle,
            onPressed: workspace.canChangeOpening && p.index > 0
                ? () => workspace.selectOpening(p.index - 1)
                : null,
            child: const Icon(Icons.chevron_left, semanticLabel: '上一个开场')),
        const SizedBox(width: 8),
        Expanded(
            child: OutlinedButton(
                style: buttonStyle,
                onPressed: !p.frozen && count > 1 ? onChoose : null,
                child: Text(
                    '${(p.index + 1).toString().padLeft(2, '0')} / ${count.toString().padLeft(2, '0')} · ${count > 1 ? '换个开始' : '当前开场'}',
                    maxLines: 1,
                    style: const TextStyle(fontSize: 12)))),
        const SizedBox(width: 8),
        OutlinedButton(
            key: const Key('opening-next'),
            style: buttonStyle,
            onPressed: workspace.canChangeOpening && p.index + 1 < count
                ? () => workspace.selectOpening(p.index + 1)
                : null,
            child: const Icon(Icons.chevron_right, semanticLabel: '下一个开场')),
      ]),
    );
  }
}

class _ReplyActions extends StatelessWidget {
  final ChatWorkspace workspace;
  final ChatMessage message;
  final VoidCallback onHistory;
  const _ReplyActions(
      {required this.workspace,
      required this.message,
      required this.onHistory});
  @override
  Widget build(BuildContext context) => WorkspaceSelector(
      workspace: workspace,
      select: (w) => (
            w.chat!.state.versionOf(message),
            w.chat!.state.canSend,
            w.chat!.state.isVersionTarget(message),
            w.chat!.state.completions[message.messageId],
            w.chat!.canInspectMessages
          ),
      builder: (context, _) {
        final c = workspace.chat!, state = c.state;
        final info = state.versionOf(message);
        final target = state.isVersionTarget(message);
        final stopped =
            state.completions[message.messageId] == MessageCompletion.stopped;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (stopped)
            Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text('已停止 · 保留已生成内容',
                    style: TextStyle(
                        fontSize: 11,
                        color: immersiveChatStyle.dialogueColor))),
          if (target)
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
              IconButton(
                  tooltip: '上一个回复版本',
                  onPressed: state.canSwipeLeft(message)
                      ? () => c.swipeLeft(message)
                      : null,
                  icon: const Icon(Icons.chevron_left, size: 20)),
              Semantics(
                  liveRegion: true,
                  label: '版本 ${info.index + 1} / ${info.count}',
                  child: Text('${info.index + 1} / ${info.count}',
                      style: TextStyle(
                          fontSize: 11,
                          color: immersiveChatStyle.dialogueColor))),
              IconButton(
                  tooltip: '下一个回复版本',
                  onPressed: state.canSwipeRight(message)
                      ? () => c.swipeRight(message)
                      : null,
                  icon: const Icon(Icons.chevron_right, size: 20)),
              TextButton.icon(
                  onPressed: state.canSwitchVersion(message)
                      ? () => c.regenerate(message)
                      : null,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('重写', style: TextStyle(fontSize: 12))),
              IconButton(
                  tooltip: '查看版本',
                  onPressed: c.canInspectMessages ? onHistory : null,
                  icon: const Icon(Icons.history, size: 18)),
            ]),
        ]);
      });
}

String _speakerStrategyLabel(String strategy) => switch (strategy) {
      'manual' => '手动发言',
      'all' => '全员发言',
      'round_robin' => '轮流发言',
      'natural' => '自然发言',
      'pooled' => '综合发言',
      _ => strategy,
    };

/// 输入区角色说明。手动选择只代表下一次手动发送/继续；
/// 自动轮次由现有规划器按策略选角，说明跟随策略而非手动选择，
/// 正在发言的角色只取自真实流式生成状态。
String _speakerCaption(ChatWorkspace w, ChatViewState? state) {
  if (w.chat?.group == true && !w.manualSpeakerSelection) {
    return '• ${_speakerStrategyLabel(w.speakerStrategy)} ⌄';
  }
  if (w.chat?.group == true && state?.autoMode == true) {
    final speaking = state?.streamingMessage?.characterId;
    final name = speaking == null ? null : state!.names[speaking];
    return name == null ? '自动进行中 · 按当前策略选角 ⌄' : '$name正在发言 · 自动按策略选角 ⌄';
  }
  return state?.selectedSpeaker == null
      ? '• 以「旅人」回应 ⌄'
      : '• ${state!.names[state.selectedSpeaker]}发言 ⌄';
}

class _ChatComposer extends StatefulWidget {
  final ChatWorkspace workspace;
  final double factor;
  final VoidCallback onCast, onTools;
  const _ChatComposer(
      {required this.workspace,
      required this.factor,
      required this.onCast,
      required this.onTools});
  @override
  State<_ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<_ChatComposer> {
  late final text = ChatDraftEditor(widget.workspace);
  @override
  void didUpdateWidget(covariant _ChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    text.bind(widget.workspace);
  }

  Future<void> sendConfirmedText() async {
    // Recheck the current editing value at the gesture, not only the last frame.
    if (!text.isComposing) await widget.workspace.send();
  }

  @override
  Widget build(BuildContext context) {
    ChatFrameProbe.count('composer');
    final w = widget.workspace, state = widget.workspace.chat?.state;
    final busy = state?.busy ?? false;
    final generating = state?.phase == ChatPhase.generating;
    final canSend =
        w.canSend && (w.draft.trim().isNotEmpty || w.pendingFirstGeneration);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 10),
      decoration: BoxDecoration(
          color: immersiveChatStyle.surfaceColor,
          border: w.isPreview
              ? null
              : const Border(top: BorderSide(color: chatLine))),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (w.chat?.group == true && (state!.autoMode || state.autoTicks > 0))
          Row(children: [
            Expanded(
                child: Text(
                    state.autoMode
                        ? '自动 ${state.autoTicks}/3'
                        : '自动已停止 · ${state.autoTicks}/3',
                    style: TextStyle(
                        fontSize: 12,
                        color: immersiveChatStyle.dialogueColor))),
            if (state.autoMode)
              TextButton.icon(
                  key: const Key('chat-auto-stop'),
                  onPressed: w.chat!.stop,
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: const Text('停止自动发言')),
          ]),
        SizedBox(
            height: 34,
            child: Row(children: [
              Flexible(
                  child: TextButton(
                      onPressed:
                          state == null || state.canSend ? widget.onCast : null,
                      style: TextButton.styleFrom(padding: EdgeInsets.zero),
                      child: Text(_speakerCaption(w, state),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 11,
                              color: immersiveChatStyle.narrationColor)))),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(
                      w.draftSaveFailed
                          ? '草稿未保存'
                          : w.lineSwitching
                              ? '正在切换故事线…'
                              : w.needsRecoveryConfirmation || w.recoveryBlocked
                                  ? '恢复结果待核对'
                                  : generating
                                      ? '故事正在继续…'
                                      : busy
                                          ? '正在确认结果…'
                                          : w.starting
                                              ? '正在保存首句…'
                                              : w.isPreview
                                                  ? '从这一句，走进故事'
                                                  : '下一页，由你续写',
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11,
                          color: w.draftSaveFailed
                              ? draftUnsavedWarning
                              : immersiveChatStyle.narrationColor))),
            ])),
        Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
                color: immersiveChatStyle.backgroundColor,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: chatLine)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              IconButton(
                  tooltip: '对话工具',
                  onPressed: busy ? null : widget.onTools,
                  icon: Icon(Icons.add,
                      color: immersiveChatStyle.narrationColor)),
              Expanded(
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 120),
                      child: TextField(
                          key: const Key('chat-draft'),
                          readOnly: w.draftReadOnly ||
                              w.lineSwitching ||
                              w.recoveryBlocked,
                          controller: text,
                          minLines: 1,
                          maxLines: 5,
                          textInputAction: TextInputAction.newline,
                          style: TextStyle(
                              fontSize: 14 * widget.factor,
                              height: 1.55,
                              color: immersiveChatStyle.bodyColor),
                          decoration: InputDecoration(
                              hintText: '写下你的回应…',
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(
                                  vertical: 12, horizontal: 2),
                              hintStyle: TextStyle(
                                  color: immersiveChatStyle.narrationColor
                                      .withValues(alpha: .85)))))),
              const SizedBox(width: 4),
              SizedBox(
                  width: 48,
                  height: 48,
                  child: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: text,
                      builder: (context, editing, _) => IconButton.filled(
                          key: const Key('chat-send'),
                          tooltip: generating
                              ? '停止生成'
                              : text.isComposing
                                  ? '请先确认输入法候选词'
                                  : '发送回应',
                          onPressed: generating
                              ? w.chat!.stop
                              : canSend && !text.isComposing
                                  ? sendConfirmedText
                                  : null,
                          style: IconButton.styleFrom(
                              backgroundColor: immersiveChatStyle.dialogueColor,
                              disabledBackgroundColor: immersiveChatStyle
                                  .dialogueColor
                                  .withValues(alpha: .18),
                              disabledForegroundColor: immersiveChatStyle
                                  .dialogueColor
                                  .withValues(alpha: .5),
                              foregroundColor:
                                  immersiveChatStyle.backgroundColor,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(11))),
                          icon: busy && !generating
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2))
                              : Icon(generating
                                  ? Icons.stop
                                  : Icons.arrow_upward)))),
            ])),
      ]),
    );
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }
}
