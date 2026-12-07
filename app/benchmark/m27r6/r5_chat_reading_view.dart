// Frozen R5, import paths only.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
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
class ChatReadingView extends StatefulWidget {
  final ChatWorkspace workspace;
  final ScrollController scroll;
  final GlobalKey? tailEndKey;
  final GlobalKey? viewportKey;
  final double scale;
  final bool plain;
  final Widget? preferenceNotice;
  final void Function(ChatMessage) onMessageMenu;
  final Widget Function(ChatMessage) actions;
  const ChatReadingView(
      {super.key,
      required this.workspace,
      required this.scroll,
      this.tailEndKey,
      this.viewportKey,
      required this.scale,
      required this.plain,
      this.preferenceNotice,
      required this.onMessageMenu,
      required this.actions});
  @override
  State<ChatReadingView> createState() => _ChatReadingViewState();
}

class _ChatReadingViewState extends State<ChatReadingView> {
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
    remember();
    if (mounted) setState(() {});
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
        final id = message.messageId ?? 'stream-$i';
        liveIds.add(id);
        if (message.variant != null) {
          rows.add(Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Text('记录 · ${message.content}',
                  style: TextStyle(
                      fontSize: 12,
                      color: immersiveChatStyle.narrationColor))));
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
      }
    }
    rows.add(ChatChoicesView(workspace: w));
    if (widget.preferenceNotice != null) rows.add(widget.preferenceNotice!);
    rows.add(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ChatFeedbackNotice(workspace: w),
      ExcludeSemantics(child: SizedBox.shrink(key: widget.tailEndKey)),
    ]));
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
    final view = ClipRect(
        child: RepaintBoundary(
            child: SelectionArea(
                child: CustomScrollView(
      key: const Key('chat-reading'),
      controller: widget.scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      scrollCacheExtent: const ScrollCacheExtent.pixels(180),
      slivers: [
        SliverPadding(
            padding: EdgeInsets.fromLTRB(
                MediaQuery.sizeOf(context).width > 600 ? 48 : 22,
                20,
                MediaQuery.sizeOf(context).width > 600 ? 48 : 22,
                24),
            sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                    (context, index) =>
                        w.isPreview ? openingRegion(rows[index]) : rows[index],
                    childCount: rows.length,
                    addAutomaticKeepAlives: false,
                    addRepaintBoundaries: false)))
      ],
    ))));
    return KeyedSubtree(key: widget.viewportKey, child: view);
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
