import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../application/chat_workspace.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';
import 'chat_draft_editor.dart';
import 'chat_frame_probe.dart';

/// M2-2F functional warning color for unsaved draft.
const draftUnsavedWarning = Color(0xFFD37A73);

class ChatOpeningNav extends StatelessWidget {
  final ChatWorkspace workspace;
  final VoidCallback onChoose;
  const ChatOpeningNav({
    super.key,
    required this.workspace,
    required this.onChoose,
  });
  @override
  Widget build(BuildContext context) {
    final p = workspace.preview!;
    final count = p.openings.isEmpty ? 1 : p.openings.length;
    final palette = MusePaletteTheme.of(context);
    final buttonStyle = OutlinedButton.styleFrom(
      backgroundColor: palette.surface,
      foregroundColor: palette.ink2,
      disabledBackgroundColor: palette.surface,
      disabledForegroundColor: palette.ink3,
      minimumSize: const Size(44, 44),
      padding: EdgeInsets.zero,
      side: BorderSide.none,
      shape: const RoundedRectangleBorder(borderRadius: MuseRadii.fieldBorder),
      visualDensity: VisualDensity.standard,
      animationDuration: MuseMotion.resolve(context, MuseMotion.state),
      splashFactory: NoSplash.splashFactory,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Row(children: [
        OutlinedButton(
          key: const Key('opening-prev'),
          style: buttonStyle,
          onPressed: workspace.canChangeOpening && p.index > 0
              ? () => workspace.selectOpening(p.index - 1)
              : null,
          child: const Icon(Icons.chevron_left, semanticLabel: '上一个开场'),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton(
            style: buttonStyle,
            onPressed: !p.frozen && count > 1 ? onChoose : null,
            child: Text(
              '${(p.index + 1).toString().padLeft(2, '0')} / ${count.toString().padLeft(2, '0')}',
              maxLines: 1,
              style: MuseTypography.caption.copyWith(color: palette.ink2),
            ),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(
          key: const Key('opening-next'),
          style: buttonStyle,
          onPressed: workspace.canChangeOpening && p.index + 1 < count
              ? () => workspace.selectOpening(p.index + 1)
              : null,
          child: const Icon(Icons.chevron_right, semanticLabel: '下一个开场'),
        ),
      ]),
    );
  }
}

class ChatComposer extends StatefulWidget {
  final ChatWorkspace workspace;
  final ChatComposerState composer;
  final double factor;
  final String modelLabel;
  final ValueListenable<ChatActiveModelRoute>? activeModelRouteListenable;
  final VoidCallback onCast, onTools, onConfigure, onSending;

  /// The game chat's quieter field: squarer corners, and a paper-plane send
  /// button in the accent colour instead of a filled circle.
  final bool flat;
  const ChatComposer({
    super.key,
    required this.workspace,
    required this.composer,
    required this.factor,
    this.modelLabel = '',
    this.activeModelRouteListenable,
    required this.onCast,
    required this.onTools,
    required this.onConfigure,
    required this.onSending,
    this.flat = false,
  });
  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  late final text = ChatDraftEditor(widget.workspace);

  @override
  void didUpdateWidget(covariant ChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    text.bind(widget.workspace);
  }

  Future<void> sendConfirmedText() async {
    if (text.isComposing || !widget.workspace.composerState.canSend) return;
    unawaited(HapticFeedback.lightImpact());
    widget.onSending();
    await widget.workspace.send();
  }

  Future<void> continueEmptyStory() async {
    if (text.isComposing ||
        text.text.trim().isNotEmpty ||
        !widget.workspace.composerState.canContinueEmpty) {
      return;
    }
    unawaited(HapticFeedback.lightImpact());
    widget.onSending();
    await widget.workspace.continueConversation();
  }

  @override
  Widget build(BuildContext context) {
    ChatFrameProbe.count('composer');
    final w = widget.workspace, state = widget.composer;
    final speakerChip = state.speakerChipLabel;
    final palette = MusePaletteTheme.of(context);
    final motion = MuseMotion.resolve(context, MuseMotion.state);
    final quietButton = TextButton.styleFrom(
      minimumSize: const Size(44, 44),
      foregroundColor: palette.ink2,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      textStyle: MuseTypography.label,
      visualDensity: VisualDensity.standard,
      animationDuration: motion,
      splashFactory: NoSplash.splashFactory,
    );
    final statusNotice = state.statusNotice;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (state.isGroup && (state.autoMode || state.autoTicks > 0))
            Padding(
              padding: const EdgeInsets.only(bottom: 6, left: 6, right: 6),
              child: Row(children: [
                Expanded(
                  child: Text(
                    state.autoMode
                        ? '自动 ${state.autoTicks}/3'
                        : '自动已停止 · ${state.autoTicks}/3',
                    style: MuseTypography.caption.copyWith(color: palette.ink2),
                  ),
                ),
                if (state.autoMode)
                  TextButton.icon(
                    key: const Key('chat-auto-stop'),
                    onPressed: w.chat?.stop,
                    style: quietButton.copyWith(
                      foregroundColor: WidgetStatePropertyAll(palette.danger.fg),
                      textStyle: WidgetStatePropertyAll(MuseTypography.caption),
                    ),
                    icon: const Icon(Icons.stop_circle_outlined, size: 16),
                    label: const Text('停止自动'),
                  ),
              ]),
            ),
          if (state.generating) _GenerationHeartbeat(workspace: w),
          if (statusNotice != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4, left: 8, right: 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  statusNotice,
                  style: MuseTypography.caption.copyWith(
                    color: state.draftSaveFailed ? palette.danger.fg : palette.ink3,
                  ),
                ),
              ),
            ),
          if (speakerChip != null)
            Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                    style: quietButton,
                    onPressed: state.canSelectSpeaker ? widget.onCast : null,
                    icon: const Icon(Icons.expand_more),
                    label: Text(speakerChip))),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
            decoration: widget.flat
                ? BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                        color: palette.dialogue.withValues(alpha: 0.18)),
                  )
                : palette.cardDecoration(radius: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 120),
                  child: DefaultTextHeightBehavior(
                    textHeightBehavior: museTextHeightBehavior,
                    child: TextField(
                      key: const Key('chat-draft'),
                      readOnly: state.inputReadOnly,
                      controller: text,
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.newline,
                      style: MuseTypography.body.copyWith(
                        fontSize: (15 * widget.factor).clamp(12.0, double.infinity).toDouble(),
                        color: palette.ink,
                      ),
                      decoration: InputDecoration(
                        hintText: '你要做什么？',
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 4),
                        hintStyle: MuseTypography.body.copyWith(color: palette.ink3),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: text,
                  builder: (context, editing, _) {
                    final showContinue = state.canContinueEmpty &&
                        !text.isComposing &&
                        editing.text.trim().isEmpty;
                    final VoidCallback? onPrimary =
                        switch (state.primaryAction) {
                      ChatComposerPrimaryAction.stop => w.chat?.stop,
                      ChatComposerPrimaryAction.send ||
                      ChatComposerPrimaryAction.retryFirstReply =>
                        text.isComposing ? null : sendConfirmedText,
                      ChatComposerPrimaryAction.continueEmpty =>
                        showContinue ? continueEmptyStory : null,
                      ChatComposerPrimaryAction.disabled => null,
                    };
                    final sendActive = onPrimary != null;
                    final pending = !state.generating &&
                        (state.preparingTurn || state.busy);
                    final flat = widget.flat;
                    final background = state.canStop
                        ? Color.alphaBlend(palette.danger.tint, palette.surface)
                        : flat
                            ? Colors.transparent
                            : sendActive
                                ? palette.ink
                                : palette.surface2;
                    final foreground = state.canStop
                        ? palette.danger.mark
                        : flat
                            ? palette.dialogue
                            : sendActive
                                ? palette.canvas
                                : palette.mutedOnSurface2;
                    return Row(
                      children: [
                        IconButton(
                          tooltip: '对话工具',
                          onPressed: state.canOpenTools ? widget.onTools : null,
                          constraints:
                              const BoxConstraints(minWidth: 44, minHeight: 44),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.format_list_bulleted,
                            size: 19,
                            color: palette.ink2,
                          ),
                        ),
                        const SizedBox(width: 4),
                        if (widget.activeModelRouteListenable case final routeListenable?)
                          Flexible(
                            flex: 3,
                            child: ValueListenableBuilder<ChatActiveModelRoute>(
                              valueListenable: routeListenable,
                              builder: (context, route, _) =>
                                  _modelPill(route.label, palette, state.canConfigure),
                            ),
                          )
                        else if (widget.modelLabel.isNotEmpty)
                          Flexible(
                            flex: 3,
                            child: _modelPill(widget.modelLabel, palette, state.canConfigure),
                          ),
                        const Spacer(),
                        if (showContinue) ...[
                          TextButton(
                            key: const Key('chat-continue-empty'),
                            onPressed: continueEmptyStory,
                            style: quietButton,
                            child: const Text('继续'),
                          ),
                          const SizedBox(width: 4),
                        ],
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: IconButton(
                            key: const Key('chat-send'),
                            tooltip: state.canStop
                                ? '停止生成'
                                : text.isComposing
                                    ? '请先确认输入法候选词'
                                    : showContinue
                                        ? '继续'
                                        : state.pendingFirstGeneration
                                            ? '重试角色回复'
                                            : state.isPreview
                                                ? '发送首句'
                                                : '发送回应',
                            onPressed: onPrimary,
                            style: IconButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(44, 44),
                              fixedSize: const Size(44, 44),
                              visualDensity: VisualDensity.standard,
                              backgroundColor: background,
                              disabledBackgroundColor: widget.flat
                                  ? Colors.transparent
                                  : palette.surface2,
                              foregroundColor: foreground,
                              disabledForegroundColor: palette.mutedOnSurface2,
                              shape: widget.flat
                                  ? RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12))
                                  : const CircleBorder(),
                              animationDuration: motion,
                              splashFactory: NoSplash.splashFactory,
                              enableFeedback: false,
                            ),
                            icon: AnimatedSwitcher(
                              duration: motion,
                              child: pending
                                  ? SizedBox(
                                      key: const ValueKey('send-preparing'),
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        value: motion == Duration.zero ? 0.75 : null,
                                        strokeWidth: 2,
                                        color: palette.ink2,
                                      ),
                                    )
                                  : state.canStop
                                      ? const Icon(
                                          Icons.stop_rounded,
                                          key: ValueKey('send-stop'),
                                          size: 18,
                                        )
                                      : Icon(
                                          widget.flat
                                              ? Icons.send_outlined
                                              : Icons.arrow_upward_rounded,
                                          key: const ValueKey('send-ready'),
                                          size: widget.flat ? 22 : 18,
                                        ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _modelPill(
    String label,
    MusePaletteTheme palette,
    bool canConfigure,
  ) {
    if (label.isEmpty) return const SizedBox.shrink();
    return Material(
      color: palette.surface2,
      borderRadius: MuseRadii.pillBorder,
      child: InkWell(
        borderRadius: MuseRadii.pillBorder,
        splashFactory: NoSplash.splashFactory,
        highlightColor: palette.surfaceHover,
        onTap: canConfigure ? widget.onConfigure : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MuseTypography.caption.copyWith(
                  color: palette.mutedOnSurface2,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }
}

class _GenerationHeartbeat extends StatefulWidget {
  final ChatWorkspace workspace;
  const _GenerationHeartbeat({required this.workspace});

  @override
  State<_GenerationHeartbeat> createState() => _GenerationHeartbeatState();
}

class _GenerationHeartbeatState extends State<_GenerationHeartbeat> {
  final elapsed = Stopwatch()..start();
  late final Timer timer;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seconds = elapsed.elapsed.inSeconds;
    final clock =
        '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
    final count =
        widget.workspace.chat?.state.streamingMessage?.content.runes.length ??
            0;
    return MuseAmbientStatusText(
      count == 0 ? '正在思考与生成 · $clock' : '正在生成 · $clock · 已接收 $count 字',
      key: const Key('chat-generation-heartbeat'),
    );
  }
}
