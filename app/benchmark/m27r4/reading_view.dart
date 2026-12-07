import 'anchor_identity.dart';
// ISOLATED R4 COPY. No production imports this file.
import 'jump_control.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent, RenderProxyBox;
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/application/observable.dart' show mapEquals;
import 'package:muse_app/core/chat/narrative_parser.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/ui/narrative/narrative_text.dart';
import 'package:muse_app/ui/chat/chat_design.dart';
import 'package:muse_app/ui/chat/chat_frame_probe.dart';
import 'package:muse_app/ui/chat/chat_feedback_notice.dart';
import 'package:muse_app/ui/chat/message_version_bar.dart';
import 'package:muse_app/ui/chat/chat_choices_view.dart';

typedef _Parsed = ({String raw, bool streaming, List<NarrativeBlock> blocks});

/// One lazy sliver across message boundaries AND paragraphs of long messages.
/// A saved message is parsed once; the original NarrativeText paints each block.
class R4ReadingView extends StatefulWidget {
  final ChatWorkspace workspace;
  final ScrollController scroll;
  final R4JumpControl control;
  final double scale;
  final bool plain;
  final Widget? preferenceNotice;
  final void Function(ChatMessage) onMessageMenu;
  final Widget Function(ChatMessage) actions;
  const R4ReadingView(
      {super.key,
      required this.workspace,
      required this.scroll,
      required this.control,
      required this.scale,
      required this.plain,
      this.preferenceNotice,
      required this.onMessageMenu,
      required this.actions});
  @override
  State<R4ReadingView> createState() => R4ReadingViewState();
}

class R4ReadingViewState extends State<R4ReadingView> {
  final registry = AnchorRegistry();
  static int _nextLease = 0;
  int _lease = ++_nextLease;
  bool tailCentered = false;
  LogicalAnchor? readingOrigin;
  double? readingFraction;
  String? readingContent;
  Object? _layoutSignature;
  final rowAnchors = <int, LogicalAnchor>{};
  AnchorScope get scope => (
        workspace: _lease,
        sessionId: widget.workspace.chat?.sessionId ?? 'preview',
        storyLineId: widget.workspace.chat?.state.storyLineId ?? 'preview'
      );
  Map<String, dynamic> rebaseTail() {
    final state = widget.workspace.chat?.state;
    if (state == null || state.messages.isEmpty) {
      return {'rebased': false, 'reason': 'missing-target'};
    }
    final m = state.messages.last;
    if (m.messageId == null &&
        state.streamingIndex != state.messages.length - 1) {
      return {'rebased': false, 'reason': 'unknown-target-identity'};
    }
    final p = widget.scroll.position;
    if (tailVisible ||
        p.extentAfter < p.viewportDimension * 2 ||
        (state.streamingIndex == null &&
            (m.content.length > 12000 ||
                m.content.split('\n\n').length >= 64))) {
      return {'rebased': false, 'reason': 'visible-near-or-long-safe-fallback'};
    }
    setState(() {
      tailCentered = true;
      readingOrigin = null;
      readingFraction = null;
      generation++;
    });
    return {
      'rebased': true,
      'kind': 'scope-terminal',
      'generation': generation
    };
  }

  // Freeze a SAVED visible logical row before a drag. The terminal coordinate
  // must not remain the origin while new content grows below a reading user.
  void freezeReading() {
    if (!tailCentered || widget.control.mode != R4Mode.candidate) return;
    final viewport = context.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return;
    final top = viewport.localToGlobal(Offset.zero).dy;
    LogicalAnchor? best;
    double? y;
    void visit(Element e) {
      final k = e.widget.key;
      if (k is ValueKey<LogicalAnchor> && k.value.kind == AnchorKind.saved) {
        final box = e.findRenderObject();
        if (box is RenderBox && box.hasSize && box.attached) {
          final next = box.localToGlobal(Offset.zero).dy;
          if (next >= top &&
              next < top + viewport.size.height &&
              (y == null || next < y!)) {
            best = k.value;
            y = next;
          }
        }
      }
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    if (best == null) return;
    final selected = best!.selectedId;
    final message = widget.workspace.chat!.state.messages
        .where((m) => m.messageId == selected)
        .firstOrNull;
    if (message == null) return;
    setState(() {
      readingOrigin = best;
      readingFraction = ((y! - top) / viewport.size.height).clamp(0, 1);
      readingContent = message.content;
      tailCentered = false;
      generation++;
    });
  }

  String? originId, originLine;
  int originFallback = 0, generation = 0;
  final messageStarts = <String, int>{};
  final tailKey = GlobalKey();
  Map<String, dynamic> geometry() {
    final box = context.findRenderObject();
    final tail = tailKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return {};
    final top = box.localToGlobal(Offset.zero).dy;
    return {
      'top': top,
      'bottom': top + box.size.height,
      'tail_y': tail is RenderBox && tail.hasSize
          ? tail.localToGlobal(Offset.zero).dy
          : null
    };
  }

  bool get tailVisible {
    final box = tailKey.currentContext?.findRenderObject();
    final scrollBox = context.findRenderObject();
    if (box is! RenderBox ||
        !box.hasSize ||
        scrollBox is! RenderBox ||
        !scrollBox.hasSize) {
      return false;
    }
    final y = box.localToGlobal(Offset.zero).dy;
    final top = scrollBox.localToGlobal(Offset.zero).dy;
    return y >= top - 1 && y <= top + scrollBox.size.height + 1;
  }

  bool get tailAligned {
    final g = geometry();
    return tailVisible &&
        g['tail_y'] != null &&
        ((g['bottom'] as double) - (g['tail_y'] as double) - 24).abs() < 2;
  }

  Map<String, dynamic> rebase() {
    final ids = messageStarts.keys.toList();
    if (ids.isEmpty) return {'rebased': false};
    setState(() {
      originId = ids.last;
      originFallback = messageStarts[originId]!;
      originLine = widget.workspace.chat!.state.storyLineId;
      generation++;
    });
    return {
      'rebased': true,
      'message_id': originId,
      'source_index': originFallback,
      'generation': generation
    };
  }

  final parsed = <String, _Parsed>{};
  final paragraphs = <(NarrativeBlock, double), Widget>{};
  List<ChatMessage> last = [];
  Map<String, String> names = {};
  int? opening;
  bool preview = true;
  bool canInspect = false;
  int? streaming;
  double horizontalDistance = 0;
  bool parsedChanged = false;
  double? cachedScale;

  @override
  void initState() {
    super.initState();
    remember();
    widget.workspace.addListener(changed);
  }

  void remember() {
    final w = widget.workspace;
    last = w.chat?.state.messages ?? const [];
    names = w.chat?.state.names ?? const {};
    opening = w.preview?.index;
    preview = w.isPreview;
    streaming = w.chat?.state.streamingIndex;
    canInspect = w.chat?.canInspectMessages ?? false;
  }

  void changed() {
    final w = widget.workspace;
    final next = w.chat?.state.messages ?? const <ChatMessage>[];
    var same = last.length == next.length;
    if (same) {
      for (var i = 0; i < next.length; i++) {
        final a = last[i], b = next[i];
        if ((a.content, a.messageId, a.groupId, a.variant, a.characterId) !=
            (b.content, b.messageId, b.groupId, b.variant, b.characterId)) {
          same = false;
          break;
        }
      }
    }
    if (same &&
        opening == w.preview?.index &&
        preview == w.isPreview &&
        streaming == w.chat?.state.streamingIndex &&
        canInspect == (w.chat?.canInspectMessages ?? false) &&
        mapEquals(names, w.chat?.state.names ?? {})) {
      return;
    }
    if (candidateIdentityChanged(last, next)) {
      registry.invalidate();
    }
    remember();
    if (mounted) setState(() {});
  }

  bool candidateIdentityChanged(List<ChatMessage> a, List<ChatMessage> b) {
    if (a.length != b.length) return true;
    for (var i = 0; i < a.length; i++) {
      if (a[i].messageId != b[i].messageId || a[i].content != b[i].content) {
        return true;
      }
    }
    return false;
  }

  List<Widget> prose(String id, String text, bool isStreaming) {
    if (widget.plain) {
      return [
        for (final part in text.split('\n\n'))
          Padding(
              padding:
                  EdgeInsets.only(bottom: immersiveChatStyle.paragraphSpacing),
              child: Text(part,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                      fontSize: 16 * widget.scale,
                      height: 1.8,
                      color: immersiveChatStyle.bodyColor))),
      ];
    }
    var document = parsed[id];
    if (document == null ||
        document.raw != text ||
        document.streaming != isStreaming) {
      document = (
        raw: text,
        streaming: isStreaming,
        blocks: narrativeParser
            .parse(text, options: NarrativeParseOptions(streaming: isStreaming))
            .blocks
      );
      parsed[id] = document;
      parsedChanged = true;
    }
    return [
      for (var i = 0; i < document.blocks.length; i++)
        paragraphs.putIfAbsent(
            (document.blocks[i], widget.scale),
            () => _Paragraph(
                block: document!.blocks[i],
                scale: widget.scale,
                bottom: i == document.blocks.length - 1
                    ? 0
                    : immersiveChatStyle.paragraphSpacing)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    ChatFrameProbe.count('reading');
    final w = widget.workspace;
    final labels = ChatLabels.of(w);
    final rows = <Widget>[];
    final candidate = widget.control.mode == R4Mode.candidate;
    final signature =
        (scope, widget.scale, widget.plain, MediaQuery.sizeOf(context).width);
    if (_layoutSignature != signature) {
      registry.invalidate();
      _layoutSignature = signature;
    }
    if (widget.workspace.chat?.state.streamingIndex == null) {
      registry.endStream();
    }
    registry.rows.clear();
    rowAnchors.clear();
    messageStarts.clear();
    if (originLine != null && originLine != w.chat?.state.storyLineId) {
      originId = null;
      originLine = null;
      generation++;
    }

    final liveIds = <String>{};
    if (w.isPreview) {
      final p = w.preview!;
      final index = p.index;
      rows.add(_OpeningHeading(
          title: labels.openingTitle(index),
          subtitle: labels.subtitle,
          index: index));
      rows.add(ChatByline(name: p.name, caption: labels.caption));
      liveIds.add('opening-$index');
      rows.addAll(prose('opening-$index', p.selected.text, false));
      if (p.selected.text.isEmpty) rows.add(const Text('写下第一句，开启你们的故事。'));
      rows.add(const Padding(
          padding: EdgeInsets.symmetric(vertical: 30),
          child: Center(
              child:
                  Text('—  故事在这里，等你回应  —', style: TextStyle(fontSize: 11)))));
    } else {
      final state = w.chat!.state;
      rows.add(Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Row(children: [
            Flexible(
                child: Text('${state.storyLineName} · ${labels.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 11,
                        color: immersiveChatStyle.narrationColor))),
            const SizedBox(width: 12),
            const Expanded(child: Divider(color: chatLine))
          ])));
      for (var i = 0; i < state.messages.length; i++) {
        final message = state.messages[i];
        final isStream = state.streamingIndex == i;
        final temporary = message.messageId == null && isStream;
        final known = message.messageId != null || temporary;
        final id = candidate && known
            ? (message.messageId ?? registry.temporary(streaming: true))
            : message.messageId ?? 'stream-$i';
        final start = rows.length;
        void markRows() {
          if (!candidate || !known) return;
          for (var r = start; r < rows.length; r++) {
            final kind = r == start
                ? AnchorRow.byline
                : r == rows.length - 1
                    ? AnchorRow.gap
                    : r == rows.length - 2
                        ? AnchorRow.actions
                        : AnchorRow.body;
            final a = registry.anchor(
                scope,
                temporary ? AnchorKind.temporary : AnchorKind.saved,
                temporary ? id : message.groupId ?? id,
                id,
                kind,
                r - start - 1);
            registry.rows[a] = r;
            rowAnchors[r] = a;
          }
        }

        liveIds.add(id);
        messageStarts[id] = rows.length;
        if (message.variant != null) {
          rows.add(Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Text('记录 · ${message.content}',
                  style: TextStyle(
                      fontSize: 12,
                      color: immersiveChatStyle.narrationColor))));
          markRows();
          continue;
        }
        if (message.isUser) {
          rows.add(Align(
              alignment: Alignment.centerRight,
              child: FractionallySizedBox(
                  widthFactor: .88,
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        ChatByline(
                            name: '你',
                            bottom: ChatSpacing.formalBylineGap,
                            caption: '旅人',
                            user: true,
                            trailing: IconButton(
                                tooltip: '这条消息的操作',
                                onPressed: w.chat!.canInspectMessages
                                    ? () => widget.onMessageMenu(message)
                                    : null,
                                icon: const Icon(Icons.more_horiz, size: 18))),
                        Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 13),
                            decoration: const BoxDecoration(
                                color: chatUserSurface,
                                borderRadius: BorderRadius.only(
                                    topLeft: Radius.circular(16),
                                    topRight: Radius.circular(16),
                                    bottomLeft: Radius.circular(16),
                                    bottomRight: Radius.circular(4))),
                            child: Text(message.content,
                                textScaler: TextScaler.noScaling,
                                style: TextStyle(
                                    fontSize: 16 * widget.scale, height: 1.8))),
                      ]))));
        } else {
          rows.add(ChatByline(
              bottom: ChatSpacing.formalBylineGap,
              name: state.names[message.characterId] ??
                  message.characterName ??
                  '角色',
              caption: message.characterId == state.memberIds.firstOrNull
                  ? labels.caption
                  : '同行者',
              trailing: IconButton(
                  tooltip: '这条回复的操作',
                  onPressed: w.chat!.canInspectMessages
                      ? () => widget.onMessageMenu(message)
                      : null,
                  icon: const Icon(Icons.more_horiz, size: 18))));
          final body = prose(id, message.content, state.streamingIndex == i);
          rows.addAll([
            for (final block in body)
              MessageVersionRegion(
                  controller: w.chat!, message: message, child: block)
          ]);
          if (state.streamingIndex == i) {
            rows.add(Text('正在书写…',
                style: TextStyle(
                    fontSize: 11, color: immersiveChatStyle.dialogueColor)));
          }
          rows.add(widget.actions(message));
        }
        rows.add(const SizedBox(height: ChatSpacing.messageGap));
        markRows();
      }
    }
    rows.add(ChatChoicesView(workspace: w));
    if (widget.preferenceNotice != null) rows.add(widget.preferenceNotice!);
    if (candidate) {
      rows.add(ChatFeedbackNotice(workspace: w));
      final a = registry.anchor(scope, AnchorKind.terminal, 'EOF',
          'current-projection', AnchorRow.terminal);
      registry.rows[a] = rows.length;
      rowAnchors[rows.length] = a;
      rows.add(SizedBox.shrink(key: tailKey));
    } else {
      rows.add(
          KeyedSubtree(key: tailKey, child: ChatFeedbackNotice(workspace: w)));
    }
    final previousDocuments = parsed.length;
    parsed.removeWhere(
        (key, _) => !liveIds.contains(key) && !key.startsWith('opening-'));
    // Reconcile once after this build has updated every document. Doing this
    // inside each parse repeatedly scanned all earlier messages on first open.
    // Keep only the current scale; plain text needs no rich paragraph widgets.
    if (widget.plain) {
      paragraphs.clear();
    } else if (parsedChanged ||
        previousDocuments != parsed.length ||
        cachedScale != widget.scale) {
      final live = parsed.values.expand((p) => p.blocks).toSet();
      paragraphs.removeWhere(
          (key, _) => !live.contains(key.$1) || key.$2 != widget.scale);
    }
    parsedChanged = false;
    cachedScale = widget.scale;
    final horizontal = MediaQuery.sizeOf(context).width > 600 ? 48.0 : 22.0;
    Widget row(int i) {
      ChatFrameProbe.count('row_build');
      final child =
          _R4LayoutProbe(child: w.isPreview ? openingRegion(rows[i]) : rows[i]);
      if (!candidate) return child;
      return Semantics(
          key: rowAnchors[i] == null
              ? null
              : ValueKey<LogicalAnchor>(rowAnchors[i]!),
          sortKey: OrdinalSortKey(i.toDouble()),
          child: IndexedSemantics(index: i, child: child));
    }

    SliverList list(int count, int Function(int) source) => SliverList(
        delegate:
            SliverChildBuilderDelegate((context, index) => row(source(index)),
                childCount: count,
                addSemanticIndexes: !candidate,
                findChildIndexCallback: !candidate
                    ? null
                    : (key) {
                        if (key is! ValueKey<LogicalAnchor>) return null;
                        final r = registry.resolve(key.value);
                        if (r == null) return null;
                        // The prefix is reversed. Resolve only inside this delegate.
                        for (var i = 0; i < count; i++) {
                          if (source(i) == r) return i;
                        }
                        return null;
                      },
                addAutomaticKeepAlives: false,
                addRepaintBoundaries: false));
    int? frozen;
    if (candidate && readingOrigin != null) {
      final old = readingOrigin!;
      final same = w.chat!.state.messages.any(
          (m) => m.messageId == old.selectedId && m.content == readingContent);
      if (same && old.scope == scope) {
        final current = registry.anchor(scope, old.kind, old.logicalId,
            old.selectedId, old.row, old.paragraph);
        frozen = registry.resolve(current);
      }
      if (frozen == null) {
        readingOrigin = null;
        readingFraction = null;
        widget.control.cancel('reading-anchor-invalid');
      }
    }
    final split = candidate && (tailCentered || frozen != null)
        ? frozen ?? rows.length - 1
        : originId == null
            ? null
            : (messageStarts[originId] ??
                originFallback.clamp(0, rows.length - 1));
    final centerKey = ValueKey('r4-origin-$generation');
    final view = Listener(
        onPointerDown: (_) {
          widget.control.cancel('pointer');
          freezeReading();
        },
        onPointerCancel: (_) => widget.control.cancel('pointer-cancel'),
        onPointerSignal: (_) => widget.control.cancel('pointer-signal'),
        child: ClipRect(
            child: RepaintBoundary(
                child: SelectionArea(
                    child: CustomScrollView(
          key: ValueKey('r4-reading-$generation'),
          controller: widget.scroll,
          semanticChildCount: candidate ? rows.length : null,
          center: split == null ? null : centerKey,
          anchor: split == null ? 0 : readingFraction ?? 1,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          scrollCacheExtent: const ScrollCacheExtent.pixels(180),
          slivers: split == null
              ? [
                  SliverPadding(
                      padding:
                          EdgeInsets.fromLTRB(horizontal, 20, horizontal, 24),
                      sliver: list(rows.length, (i) => i))
                ]
              : [
                  SliverPadding(
                      padding:
                          EdgeInsets.fromLTRB(horizontal, 20, horizontal, 0),
                      sliver: list(split, (i) => split - 1 - i)),
                  SliverPadding(
                      key: centerKey,
                      padding:
                          EdgeInsets.fromLTRB(horizontal, 0, horizontal, 24),
                      sliver: list(rows.length - split, (i) => split + i)),
                ],
        )))));

    return view;
  }

  Widget openingRegion(Widget child) {
    final w = widget.workspace;
    return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart:
            w.canChangeOpening ? (_) => horizontalDistance = 0 : null,
        onHorizontalDragUpdate: w.canChangeOpening
            ? (event) => horizontalDistance += event.delta.dx
            : null,
        onHorizontalDragEnd: w.canChangeOpening
            ? (_) {
                if (horizontalDistance.abs() >= 64) {
                  w.selectOpening(
                      w.preview!.index + (horizontalDistance < 0 ? 1 : -1));
                }
                horizontalDistance = 0;
              }
            : null,
        child: child);
  }

  @override
  void didUpdateWidget(covariant R4ReadingView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace, widget.workspace)) {
      oldWidget.workspace.removeListener(changed);
      widget.workspace.addListener(changed);
      _lease = ++_nextLease;
      registry.invalidate();
      tailCentered = false;
      readingOrigin = null;
      readingFraction = null;
      originId = originLine = null;
      generation++;
      remember();
    }
  }

  @override
  void dispose() {
    widget.workspace.removeListener(changed);
    super.dispose();
  }
}

class _Paragraph extends StatelessWidget {
  final NarrativeBlock block;
  final double scale, bottom;
  const _Paragraph(
      {required this.block, required this.scale, required this.bottom});
  @override
  Widget build(BuildContext context) {
    ChatFrameProbe.count('paragraph');
    Widget child = NarrativeText.block(
        block: block,
        style: immersiveChatStyle,
        textScaler: TextScaler.linear(scale));
    if (ChatFrameProbe.boundaries) child = RepaintBoundary(child: child);
    return Padding(padding: EdgeInsets.only(bottom: bottom), child: child);
  }
}

class _OpeningHeading extends StatelessWidget {
  final String title, subtitle;
  final int index;
  const _OpeningHeading(
      {required this.title, required this.subtitle, required this.index});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 22),
        child: Container(
            padding: const EdgeInsets.only(bottom: 19),
            decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: chatLine))),
            child: Stack(children: [
              Positioned(
                  right: 0,
                  top: -5,
                  child: Text('${index + 1}'.padLeft(2, '0'),
                      style: TextStyle(
                          fontSize: 62,
                          height: 1,
                          fontStyle: FontStyle.italic,
                          color: immersiveChatStyle.dialogueColor
                              .withValues(alpha: .28)))),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                    index == 0 ? '—  THE FIRST LETTER' : '—  ANOTHER BEGINNING',
                    style: TextStyle(
                        fontSize: 11,
                        letterSpacing: 2,
                        color: immersiveChatStyle.dialogueColor)),
                const SizedBox(height: 14),
                Padding(
                    padding: const EdgeInsets.only(right: 64),
                    child: Text(title,
                        style: const TextStyle(
                            fontSize: 27, height: 1.42, letterSpacing: 1.6))),
                const SizedBox(height: 9),
                Text(subtitle,
                    style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: immersiveChatStyle.narrationColor)),
              ]),
            ])),
      );
}

class _R4LayoutProbe extends SingleChildRenderObjectWidget {
  const _R4LayoutProbe({required super.child});
  @override
  RenderObject createRenderObject(BuildContext context) {
    ChatFrameProbe.count('row_render_create');
    return _R4ProbeBox();
  }
}

class _R4ProbeBox extends RenderProxyBox {
  @override
  void performLayout() {
    ChatFrameProbe.count('row_layout');
    super.performLayout();
  }
}
