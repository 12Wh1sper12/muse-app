import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../application/chat_session.dart';
import '../../application/p0c_lab_fixture.dart';
import '../../models.dart';
import '../narrative/narrative_style.dart';
import '../narrative/narrative_text.dart';
import 'message_version_bar.dart';

/// Disposable acceptance host, not the D2/full Chat page. SQLite selection,
/// generation and cancellation use the real controller and ApiChatGateway.
class P0cLabPage extends StatefulWidget {
  final P0cLabFixture fixture;
  const P0cLabPage({super.key, required this.fixture});
  @override
  State<P0cLabPage> createState() => _P0cLabPageState();
}

class _P0cLabPageState extends State<P0cLabPage> with WidgetsBindingObserver {
  ChatController get c => widget.fixture.controller;
  final scroll = ScrollController();
  final frames = <FrameTiming>[];
  final style = NarrativeStyle.immersiveDefault();
  Timer? timer;
  String? measuring;
  String metrics = '';
  bool rich = true, large = false;
  ChatPhase priorPhase = ChatPhase.idle;
  (String, bool, bool)? bodyKey;
  Widget? bodyWidget;
  String? displayedId;

  @override
  void initState() {
    super.initState();
    c.addListener(changed);
    WidgetsBinding.instance.addObserver(this);
    SchedulerBinding.instance.addTimingsCallback(timings);
  }

  void timings(List<FrameTiming> batch) {
    if (measuring != null) frames.addAll(batch);
  }

  void changed() {
    if (!mounted) return;
    final id = c.state.messages
        .where((m) => m.isAssistant && m.variant == null && m.messageId != null)
        .lastOrNull
        ?.messageId;
    if (displayedId != id) {
      displayedId = id;
      if (scroll.hasClients) scroll.jumpTo(0);
    }
    if (priorPhase == ChatPhase.idle && c.state.phase == ChatPhase.generating) {
      beginMeasure('streaming');
    } else if (priorPhase != ChatPhase.idle &&
        c.state.phase == ChatPhase.idle &&
        measuring == 'streaming') {
      // FrameTiming batches can arrive after the final visible frame.
      timer = Timer(const Duration(milliseconds: 600), finishMeasure);
    }
    priorPhase = c.state.phase;
    setState(() {});
  }

  void beginMeasure(String name) {
    timer?.cancel();
    frames.clear();
    measuring = name;
    metrics = '';
  }

  void finishMeasure() {
    if (!mounted || measuring == null) return;
    final refresh = View.of(context).display.refreshRate;
    final budget = 1000000 / refresh;
    final costs = frames
        .map((f) => math.max(
            f.buildDuration.inMicroseconds, f.rasterDuration.inMicroseconds))
        .toList()
      ..sort();
    double percentile(double p) =>
        costs.isEmpty ? 0 : costs[((costs.length - 1) * p).round()] / 1000;
    double maxDuration(int Function(FrameTiming) read) =>
        frames.isEmpty ? 0 : frames.map(read).reduce(math.max) / 1000;
    final result = {
      'workload': measuring,
      'frames': frames.length,
      'refresh_hz': refresh,
      'budget_ms': budget / 1000,
      'p50_pipeline_ms': percentile(.5),
      'p95_pipeline_ms': percentile(.95),
      'max_pipeline_ms': percentile(1),
      'max_build_ms': maxDuration((f) => f.buildDuration.inMicroseconds),
      'max_raster_ms': maxDuration((f) => f.rasterDuration.inMicroseconds),
      'over_budget_frames': costs.where((cost) => cost > budget).length,
      'estimated_missed_vsyncs': costs.fold<int>(
          0, (n, cost) => n + math.max(0, (cost / budget).ceil() - 1)),
      'mode':
          const bool.fromEnvironment('dart.vm.profile') ? 'profile' : 'debug',
    };
    metrics = jsonEncode(result);
    developer.log('P0C_PERF $metrics', name: 'muse.p0c');
    // Retained in flutter run output for reproducible evidence extraction.
    // ignore: avoid_print
    print('P0C_PERF $metrics');
    setState(() => measuring = null);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      c.resume();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      c.suspend();
    }
  }

  Future<void> history(ChatMessage message) async {
    if (!c.beginInteraction()) return;
    try {
      final versions = await c.readVersions(message);
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: style.backgroundColor,
        builder: (context) => SafeArea(
            child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .8,
          child: Column(children: [
            const Padding(
                padding: EdgeInsets.all(16),
                child: Text('版本历史 · 只读 / 复制，不改变后续剧情')),
            Expanded(
                child: ListView(children: [
              for (var i = 0; i < versions.length; i++)
                Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              '版本 ${i + 1}/${versions.length} · ${versions[i].selected ? '选中 · ' : ''}${label(versions[i].completion)}'),
                          TextButton(
                              onPressed: () => Clipboard.setData(
                                  ClipboardData(text: versions[i].content)),
                              child: Text('复制版本 ${i + 1}')),
                          NarrativeText(
                              data: versions[i].content,
                              style: style,
                              textScaler: TextScaler.linear(large ? 1.5 : 1)),
                        ])),
            ])),
          ]),
        )),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('无法读取版本：$error')));
      }
    } finally {
      await c.endInteraction();
    }
  }

  String label(MessageCompletion? completion) => switch (completion) {
        MessageCompletion.stopped => '已停止 · 保留片段',
        MessageCompletion.complete => '完整',
        MessageCompletion.failed => '生成失败 · 保留片段',
        _ => '旧记录 · 状态未知',
      };

  @override
  Widget build(BuildContext context) {
    final state = c.state;
    final tail = state.messages
        .where((m) => m.isAssistant && m.variant == null && m.messageId != null)
        .lastOrNull;
    final historyRow =
        state.messages.where((m) => m.groupId == 'p0c-history').firstOrNull;
    return Scaffold(
      backgroundColor: style.backgroundColor,
      appBar: AppBar(
          backgroundColor: style.backgroundColor,
          title: const Text('P0-c · 消息版本验收')),
      body: SafeArea(
          child: Column(children: [
        const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
                '真实接线：Controller → ApiChatGateway → SQLite 内存库\n受控数据 / Mock 流式模型；非完整 Chat 页面',
                style: TextStyle(fontSize: 12))),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          TextButton(
              onPressed: () => setState(() => rich = !rich),
              child: Text(rich ? '富文本' : '纯文本')),
          TextButton(
              onPressed: () => setState(() => large = !large),
              child: Text(large ? '150%' : '100%')),
          TextButton(
              onPressed: state.canSend
                  ? () {
                      widget.fixture.gateway.failNextSwitch = true;
                      setState(() {});
                    }
                  : null,
              child: Text(
                  widget.fixture.gateway.failNextSwitch ? '故障已设' : '下次切换失败')),
          TextButton(
              onPressed: state.canSend
                  ? () => setState(() {
                        beginMeasure('long_scroll');
                        timer =
                            Timer(const Duration(seconds: 15), finishMeasure);
                      })
                  : null,
              child: const Text('记录滚动15秒')),
        ]),
        if (historyRow != null)
          Row(children: [
            const SizedBox(width: 16),
            const Text('历史回复'),
            Expanded(
                child: MessageVersionBar(
                    controller: c,
                    message: historyRow,
                    onHistory: () => history(historyRow))),
          ]),
        if (tail != null)
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                  '${label(state.completions[tail.messageId])} · ${state.phase.name}${state.interaction ? ' · 切换/查看中' : ''}')),
        const Divider(height: 1),
        Expanded(
            child: ClipRect(
                child: RepaintBoundary(
                    child: ListView(
                        controller: scroll,
                        padding: const EdgeInsets.all(16),
                        children: [
              if (tail != null && state.streamingMessage == null)
                MessageVersionRegion(
                    controller: c,
                    message: tail,
                    child: savedBody(tail.content)),
              if (state.streamingMessage != null) ...[
                const Text('正在生成新版本（可停止）'),
                text(state.streamingMessage!.content, true),
              ],
              if (state.messages.any((m) => m.variant != null))
                const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text('旁路记录位于聊天末尾；版本导航仍绑定最后一条 AI 正文。')),
              if (metrics.isNotEmpty)
                SelectableText(metrics, style: const TextStyle(fontSize: 12)),
            ])))),
        if (measuring != null) Text('性能采样：$measuring · ${frames.length} 帧'),
        if (state.feedback != null)
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(state.feedback!.message,
                  maxLines: 3,
                  style: TextStyle(
                      color: state.feedback!.error
                          ? Colors.redAccent
                          : style.narrationColor))),
        if (state.feedback?.action != null)
          TextButton(
              onPressed: state.canRetry ? c.retry : null,
              child: Text(state.feedback!.action!)),
        if (tail != null)
          MessageVersionBar(
              controller: c, message: tail, onHistory: () => history(tail)),
        if (state.busy)
          TextButton(
              onPressed: state.phase == ChatPhase.generating ? c.stop : null,
              child: Text(state.phase == ChatPhase.stopping ? '正在停止' : '停止生成')),
      ])),
    );
  }

  Widget text(String value, bool streaming) => rich
      ? NarrativeText(
          data: value,
          style: style,
          streaming: streaming,
          textScaler: TextScaler.linear(large ? 1.5 : 1),
          selectable: true)
      : SelectableText(value,
          textScaler: TextScaler.linear(large ? 1.5 : 1),
          style: TextStyle(
              fontFamily: 'NotoSansSC',
              color: style.bodyColor,
              fontSize: 16,
              height: 1.8));

  // Keep unchanged persisted prose out of per-token rebuilds. This is a widget
  // cache only; content/selection still come entirely from ChatViewState.
  Widget savedBody(String value) {
    final next = (value, rich, large);
    if (bodyKey != next) {
      bodyKey = next;
      bodyWidget = text(value, false);
    }
    return bodyWidget!;
  }

  @override
  void dispose() {
    timer?.cancel();
    c.removeListener(changed);
    c.dispose();
    scroll.dispose();
    SchedulerBinding.instance.removeTimingsCallback(timings);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
