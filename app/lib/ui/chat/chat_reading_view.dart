import 'dart:async';

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import '../../application/chat_session.dart' show ChatViewState;
import '../../application/chat_workspace.dart';
import '../../application/observable.dart' show mapEquals;
import '../../core/chat/narrative_parser.dart';
import '../../models.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';
import '../narrative/narrative_text.dart';
import '../narrative/narrative_style.dart';
import '../web/web_block_view.dart';
import '../web/web_view_host.dart' show WebModeScope;
import 'chat_choices_view.dart';
import 'chat_design.dart';
import 'chat_feedback_notice.dart';
import 'chat_frame_probe.dart';
import 'chat_version_swipe.dart';

class _MessageProseCache {
  _MessageProseCache(this.raw, this.streaming)
      : blocks = narrativeParser
            .parse(raw, options: NarrativeParseOptions(streaming: streaming))
            .blocks;

  final String raw;
  final bool streaming;
  final List<NarrativeBlock> blocks;
  final _paragraphs = <(NarrativeBlock, double, Brightness, bool), Widget>{};

  Widget paragraph(int index, double scale, Brightness brightness,
      NarrativeStyle style) {
    final block = blocks[index];
    final isLast = index == blocks.length - 1;
    return _paragraphs.putIfAbsent(
      (block, scale, brightness, isLast),
      () => _Paragraph(
        block: block,
        scale: scale,
        style: style,
        bottom: isLast ? 0 : style.paragraphSpacing,
      ),
    );
  }
}

/// A shared reading column for player and character prose.
/// How the reader lays out turns.
enum ChatReadingLook {
  /// Bylines with avatars, the player's turns behind a bar.
  chat,

  /// A page of prose: the player's turns are short muted lines starting
  /// with "›", characters are named only when more than one speaks.
  book,

  /// SillyTavern's reading page (the game chat): no bubbles or bars; a
  /// small portrait in a column on the left, the name and the prose
  /// aligned in one column beside it; narration in italics.
  portrait,
}

class ChatReadingView extends StatefulWidget {
  final ChatWorkspace workspace;
  final ScrollController scroll;
  final GlobalKey? tailEndKey;
  final GlobalKey? viewportKey;
  final double scale;
  final bool plain;
  final Widget? preferenceNotice;
  final VoidCallback? onInspectWorldbooks;
  final VoidCallback? onConfigureBindings,
      onProviderSettings,
      onUpgrade,
      onRetainLegacy;
  final void Function(ChatMessage)? onMessageMenu;
  final Widget Function(ChatMessage)? userActions;
  final Widget Function(ChatMessage) actions;
  final Widget Function(ChatMessage)? quarantineActions;
  final ChatReadingLook look;

  /// Draw the prose in the page theme's fixed [MusePaletteTheme] (a mode
  /// shell's palette) instead of the stock palette. The book look always
  /// does.
  final bool pagePalette;

  /// Shown above the first turn (the book page's chapter heading).
  final Widget? header;
  const ChatReadingView({
    super.key,
    required this.workspace,
    required this.scroll,
    this.tailEndKey,
    this.viewportKey,
    required this.scale,
    required this.plain,
    this.preferenceNotice,
    this.onInspectWorldbooks,
    this.onConfigureBindings,
    this.onProviderSettings,
    this.onUpgrade,
    this.onRetainLegacy,
    this.onMessageMenu,
    this.userActions,
    this.quarantineActions,
    required this.actions,
    this.look = ChatReadingLook.chat,
    this.pagePalette = false,
    this.header,
  });
  @override
  State<ChatReadingView> createState() => _ChatReadingViewState();
}

class _ChatReadingViewState extends State<ChatReadingView> {
  final _messageProse = <String, _MessageProseCache>{};
  final _openingProse = <String, _MessageProseCache>{};
  List<ChatMessage> last = [];
  Map<String, String> names = {};
  Map<String, String> avatars = {};
  int? opening;
  bool preview = true;
  bool canInspect = false;
  bool canResolveQuarantine = false;
  int? streaming;
  bool preparing = false;
  String? _preparingSpeaker;
  double horizontalDistance = 0;
  double _openingDragOffset = 0;
  bool _openingDragging = false;

  @override
  void initState() {
    super.initState();
    remember();
    widget.workspace.addListener(changed);
  }

  void remember() {
    final w = widget.workspace;
    final state = w.chat?.state;
    last = state?.messages ?? const [];
    names = state?.names ?? const {};
    avatars = state?.avatars ?? const {};
    opening = w.preview?.index;
    preview = w.isPreview;
    streaming = state?.streamingIndex;
    preparing = state?.preparingTurn ?? false;
    _preparingSpeaker = preparing ? state?.selectedSpeaker : null;
    canInspect = w.chat?.canInspectMessages ?? false;
    canResolveQuarantine = w.chat?.state.canSend ?? false;
  }

  void changed() {
    final w = widget.workspace;
    final state = w.chat?.state;
    final next = state?.messages ?? const <ChatMessage>[];
    final nextStreaming = state?.streamingIndex;
    final nextPreparing = state?.preparingTurn ?? false;
    var same = identical(last, next);
    var idsMayHaveChanged = last.length != next.length || streaming != null;
    if (!same && last.length == next.length) {
      same = true;
      // Token updates normally change the tail. Start there so a changed
      // streaming row does not require comparing the saved history.
      for (var i = next.length - 1; i >= 0; i--) {
        final a = last[i], b = next[i];
        if (a.messageId != b.messageId) idsMayHaveChanged = true;
        if (same &&
            (
              a.content,
              a.messageId,
              a.groupId,
              a.variant,
              a.characterId,
              a.visibility,
              a.quarantineReason
            ) !=
            (
              b.content,
              b.messageId,
              b.groupId,
              b.variant,
              b.characterId,
              b.visibility,
              b.quarantineReason
            )) {
          same = false;
        }
        if (!same && (nextStreaming != null || idsMayHaveChanged)) break;
      }
    }
    // Provisional rows can gain a persisted ID, move, or disappear. Reconcile
    // their cache entries at the end of streaming, and after history changes.
    if (nextStreaming == null && idsMayHaveChanged && _messageProse.isNotEmpty) {
      final liveIds = {
        for (var i = 0; i < next.length; i++) _messageId(next[i], i),
      };
      _messageProse.removeWhere((id, _) => !liveIds.contains(id));
    }
    if (same &&
        opening == w.preview?.index &&
        preview == w.isPreview &&
        streaming == nextStreaming &&
        preparing == nextPreparing &&
        (!nextPreparing || _preparingSpeaker == state?.selectedSpeaker) &&
        canInspect == (w.chat?.canInspectMessages ?? false) &&
        canResolveQuarantine == (w.chat?.state.canSend ?? false) &&
        mapEquals(names, state?.names ?? const {}) &&
        mapEquals(avatars, state?.avatars ?? const {})) {
      last = next;
      return;
    }
    remember();
    if (mounted) setState(() {});
  }

  String _messageId(ChatMessage message, int index) =>
      message.messageId ?? 'stream-$index';

  ({int count, Widget Function(int) build}) _prose(
    Map<String, _MessageProseCache> cache,
    String id,
    String text,
    bool isStreaming,
    Brightness brightness,
    NarrativeStyle style, {
    Widget Function(NarrativeBlock block, int index, Widget fallback)? web,
  }) {
    final scale = widget.scale;
    if (widget.plain) {
      final parts = text.split('\n\n');
      return (
        count: parts.length,
        build: (index) => Padding(
          padding: EdgeInsets.only(bottom: style.paragraphSpacing),
          child: Text(
            parts[index],
            textScaler: TextScaler.noScaling,
            textHeightBehavior: museTextHeightBehavior,
            style: TextStyle(
              fontSize: style.fontSize * scale,
              height: style.height,
              color: style.bodyColor,
              fontFamily: MuseTypography.fontFamily,
              locale: MuseTypography.locale,
              leadingDistribution: museTextHeightBehavior.leadingDistribution,
            ),
          ),
        ),
      );
    }
    final cached = cache[id];
    final document = cached != null &&
            cached.raw == text &&
            cached.streaming == isStreaming
        ? cached
        : cache[id] = _MessageProseCache(text, isStreaming);
    return (
      count: document.blocks.length,
      build: (index) {
        final paragraph = document.paragraph(index, scale, brightness, style);
        final block = document.blocks[index];
        if (web == null || block.kind != BlockKind.web) return paragraph;
        return web(block, index, paragraph);
      },
    );
  }

  ({int count, Widget Function(int) build}) _openingRows(
      ChatWorkspace workspace, Brightness brightness, NarrativeStyle style) {
    final preview = workspace.preview!;
    final index = preview.index;
    final labels = ChatLabels.of(workspace);
    final text = preview.selected.text;
    final prose = _prose(_openingProse, 'opening-$index',
        preview.displayText(text), false, brightness, style);
    if (widget.look == ChatReadingLook.portrait) {
      return (
        count: 3 + (text.isEmpty ? 1 : 0),
        build: (row) => switch (row) {
              0 => _OpeningHeading(
                  title: labels.openingTitle(index),
                  subtitle: labels.subtitle,
                  index: index,
                ),
              1 => _PortraitTurn(
                  key: const ValueKey('chat-prose-opening'),
                  name: preview.name,
                  cardId: preview.cardId,
                  avatarPath: preview.avatarPath,
                  children: List.generate(prose.count, prose.build),
                ),
              2 when text.isEmpty => Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '写下第一句开始对话。',
                    style: MuseTypography.body.copyWith(
                      color: MusePaletteTheme.of(context).ink3,
                      fontSize: 14,
                    ),
                  ),
                ),
              _ => const SizedBox(height: 24),
            },
      );
    }
    return (
      count: 3 + prose.count + (text.isEmpty ? 1 : 0),
      build: (row) {
        if (row == 0) {
          return _OpeningHeading(
            title: labels.openingTitle(index),
            subtitle: labels.subtitle,
            index: index,
          );
        }
        if (row == 1) {
          return ChatByline(
            name: preview.name,
            cardId: preview.cardId,
            avatarPath: preview.avatarPath,
          );
        }
        if (row < 2 + prose.count) return prose.build(row - 2);
        if (text.isEmpty && row == 2 + prose.count) {
          return Text(
            '写下第一句开始对话。',
            style: MuseTypography.body.copyWith(
              color: MusePaletteTheme.of(context).ink3,
              fontSize: 14,
            ),
          );
        }
        return const SizedBox(height: 24);
      },
    );
  }

  /// Web blocks of a character's message become live pages when the page
  /// puts web mode under the reader (the game chat page) and the card has it
  /// on; see `ui/web/web_block_view.dart`.
  Widget Function(NarrativeBlock, int, Widget)? _webBlocks(
      ChatViewState state, ChatMessage message, int index, String id) {
    final cardId = message.characterId;
    if (message.quarantined ||
        !message.isAssistant ||
        cardId == null ||
        widget.look == ChatReadingLook.book ||
        WebModeScope.maybeOf(context) == null) {
      return null;
    }
    final messages = state.messages;
    var newer = 0;
    for (var i = index + 1; i < messages.length && newer < 2; i++) {
      if (messages[i].isAssistant && messages[i].variant == null) newer++;
    }
    return (block, blockIndex, fallback) => WebBlockView(
          key: ValueKey('web-block-$id-$blockIndex'),
          block: block,
          fallback: fallback,
          place: WebBlockPlace(
            cardId: cardId,
            key: '$id/$blockIndex',
            messageFloor: index,
            lastFloor: messages.length - 1,
            autoRun: newer < 2,
          ),
        );
  }

  Widget _messageRow(
    ChatViewState state,
    int index,
    ChatMessage? versionTarget,
    ThemeData theme,
    NarrativeStyle style,
  ) {
    final message = state.messages[index];
    if (message.variant != null) {
      return ExpansionTile(
        title: const Text('检定记录'),
        children: [SelectableText(message.content)],
      );
    }

    final id = _messageId(message, index);
    final isStreaming = state.streamingIndex == index;
    if (widget.look == ChatReadingLook.book && !message.quarantined) {
      return _bookRow(state, message, id, index, isStreaming, versionTarget,
          theme, style, MusePaletteTheme.of(context));
    }
    final shown = widget.workspace.chat?.displayContent(message,
            depth: state.messages.length - 1 - index) ??
        message.content;
    final prose = _prose(_messageProse, id, shown,
        isStreaming && !message.quarantined, theme.brightness, style,
        web: _webBlocks(state, message, index, id));
    final paragraphs = Iterable<Widget>.generate(prose.count, prose.build);
    final palette = MusePaletteTheme.of(context);
    final Widget row;
    if (message.quarantined) {
      row = DecoratedBox(
        key: ValueKey('quarantine-card-${message.messageId}'),
        decoration: BoxDecoration(
          color: Color.alphaBlend(palette.danger.tint, palette.surface),
          borderRadius: MuseRadii.cardBorder,
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.shield_outlined, size: 16, color: palette.danger.mark),
                  const SizedBox(width: MuseSpacing.s8),
                  Flexible(
                    child: Text(
                      '防串戏拦截卡',
                      style: MuseTypography.label.copyWith(color: palette.danger.fg),
                    ),
                  ),
                ],
              ),
              Text(
                '已隔离 · 仅你可见，未进入其他角色上下文',
                style: MuseTypography.caption.copyWith(color: palette.ink2),
              ),
              const SizedBox(height: 8),
              ...paragraphs,
              if (widget.quarantineActions != null)
                widget.quarantineActions!(message),
            ],
          ),
        ),
      );
    } else if (widget.look == ChatReadingLook.portrait) {
      final characterName =
          state.names[message.characterId] ?? message.characterName ?? '角色';
      final showActions = !message.isUser &&
          !isStreaming &&
          !preparing &&
          versionTarget != null &&
          versionTarget.isAssistant &&
          message.messageId != null &&
          versionTarget.messageId == message.messageId &&
          versionTarget.groupId == message.groupId;
      final turn = _PortraitTurn(
        key: ValueKey('chat-prose-$id'),
        name: message.isUser ? '你' : characterName,
        user: message.isUser,
        cardId: message.characterId,
        avatarPath: message.isUser ? null : state.avatars[message.characterId],
        trailing: widget.userActions?.call(message),
        children: [
          ...paragraphs,
          if (!message.isUser && isStreaming) const SizedBox(height: 32),
          if (showActions) widget.actions(message),
        ],
      );
      row = isStreaming
          ? SelectionContainer.disabled(child: turn)
          : showActions
              // A horizontal swipe switches versions, as the ‹ › arrows do.
              ? ChatVersionSwipe(
                  key: const Key('chat-swipe-versions'),
                  controller: widget.workspace.chat!,
                  message: message,
                  child: turn)
              : turn;
    } else {
      final characterName =
          state.names[message.characterId] ?? message.characterName ?? '角色';
      final column = Column(
        key: ValueKey('chat-prose-$id'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (!message.isUser) ...[
                ChatAvatar(
                  characterName,
                  cardId: message.characterId,
                  avatarPath: state.avatars[message.characterId],
                  size: 24,
                ),
                const SizedBox(width: MuseSpacing.s8),
              ],
              Expanded(
                child: Text(
                  message.isUser ? '你' : characterName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textHeightBehavior: museTextHeightBehavior,
                  style: message.isUser
                      ? MuseTypography.style(12, 1.35, FontWeight.w500)
                          .copyWith(color: palette.ink3)
                      : MuseTypography.label.copyWith(color: palette.ink2),
                ),
              ),
              if (widget.userActions != null) widget.userActions!(message),
            ],
          ),
          const SizedBox(height: ChatSpacing.formalBylineGap),
          if (message.isUser)
            Container(
              key: ValueKey('chat-player-bar-$id'),
              decoration: BoxDecoration(
                border: BorderDirectional(
                  start: BorderSide(color: palette.playerBar, width: 2),
                ),
              ),
              padding: const EdgeInsetsDirectional.only(start: MuseSpacing.s12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: paragraphs.toList(growable: false),
              ),
            )
          else
            ...paragraphs,
          if (!message.isUser && isStreaming)
            const SizedBox(height: 32)
          else if (!message.isUser &&
              !preparing &&
              versionTarget != null &&
              versionTarget.isAssistant &&
              message.messageId != null &&
              versionTarget.messageId == message.messageId &&
              versionTarget.groupId == message.groupId)
            widget.actions(message),
        ],
      );
      row = isStreaming ? SelectionContainer.disabled(child: column) : column;
    }
    return row;
  }

  Widget _bookRow(
    ChatViewState state,
    ChatMessage message,
    String id,
    int index,
    bool isStreaming,
    ChatMessage? versionTarget,
    ThemeData theme,
    NarrativeStyle style,
    MusePaletteTheme palette,
  ) {
    final shown = widget.workspace.chat?.displayContent(message,
            depth: state.messages.length - 1 - index) ??
        message.content;
    if (message.isUser) {
      final muted = style.copyWith(
        bodyColor: palette.ink2,
        narrationColor: palette.ink2,
        dialogueColor: palette.ink2,
        dialogueBarColor: palette.ink3,
      );
      final prose =
          _prose(_messageProse, id, shown, false, theme.brightness, muted);
      return Row(
        key: ValueKey('chat-prose-$id'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 10),
              child: Text(
                '›',
                key: ValueKey('book-player-mark-$id'),
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: style.fontSize * widget.scale,
                  height: style.height,
                  color: palette.ink3,
                ),
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: List.generate(prose.count, prose.build),
            ),
          ),
          if (widget.userActions != null) widget.userActions!(message),
        ],
      );
    }
    final prose = _prose(_messageProse, id, shown,
        isStreaming && !message.quarantined, theme.brightness, style);
    final named = state.names.length > 1;
    final column = Column(
      key: ValueKey('chat-prose-$id'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (named || widget.userActions != null)
          Row(
            children: [
              Expanded(
                child: named
                    ? Text(
                        state.names[message.characterId] ??
                            message.characterName ??
                            '角色',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MuseTypography.caption
                            .copyWith(color: palette.ink3),
                      )
                    : const SizedBox.shrink(),
              ),
              if (widget.userActions != null) widget.userActions!(message),
            ],
          ),
        ...List.generate(prose.count, prose.build),
        if (isStreaming)
          const SizedBox(height: 32)
        else if (!preparing &&
            versionTarget != null &&
            versionTarget.isAssistant &&
            message.messageId != null &&
            versionTarget.messageId == message.messageId &&
            versionTarget.groupId == message.groupId)
          widget.actions(message),
      ],
    );
    return isStreaming ? SelectionContainer.disabled(child: column) : column;
  }

  @override
  Widget build(BuildContext context) {
    ChatFrameProbe.count('reading');
    final w = widget.workspace;
    final theme = Theme.of(context);
    // Mode shells (the book, the game) draw in their page's fixed palette.
    // The old chat page keeps the stock palette for the brightness: the app
    // theme's palette is interpolated while the theme animates, and
    // paragraphs are cached.
    final reading = NarrativeStyle.reading(theme.brightness,
        palette: widget.look == ChatReadingLook.book || widget.pagePalette
            ? theme.extension<MusePaletteTheme>()
            : null);
    // SillyTavern's proportions: italic grey narration, bold amber
    // dialogue, a blank line's worth between paragraphs.
    final style = widget.look == ChatReadingLook.portrait
        ? reading.copyWith(
            fontSize: 15,
            height: 1.6,
            cjkNoItalic: false,
            dialogueWeight: FontWeight.w600,
            paragraphSpacingEm: 0.8,
          )
        : reading;
    final isPreview = w.isPreview;
    final state = isPreview ? null : w.chat!.state;
    final openingRows =
        isPreview ? _openingRows(w, theme.brightness, style) : null;
    final messages = state?.messages ?? const <ChatMessage>[];
    final contentCount =
        openingRows?.count ?? (messages.isEmpty ? 1 : messages.length * 2);
    // Only trailing variants or quarantine rows need looking past to find
    // the version target. Reuse it for every visible row in this snapshot.
    final targetIndex =
        messages.lastIndexWhere((m) => m.variant == null && !m.quarantined);
    final versionTarget = targetIndex < 0 ? null : messages[targetIndex];
    final width = MediaQuery.sizeOf(context).width;
    final horizontal = width > MuseSpacing.maxReadingWidth + 48
        ? (width - MuseSpacing.maxReadingWidth) / 2
        : widget.look == ChatReadingLook.portrait
            ? 14.0
            : MuseSpacing.pageHorizontal(width);
    final showPreparing = preparing && state?.streamingIndex == null;
    final footer = [
      if (state != null && showPreparing)
        _PreparingTurnSlot(
          key: const Key('chat-preparing-slot'),
          state: state,
        ),
      ChatChoicesView(workspace: w),
      if (widget.preferenceNotice != null) widget.preferenceNotice!,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ChatFeedbackNotice(
            workspace: w,
            onInspectWorldbooks: widget.onInspectWorldbooks,
            onConfigureBindings: widget.onConfigureBindings,
            onProviderSettings: widget.onProviderSettings,
            onUpgrade: widget.onUpgrade,
            onRetainLegacy: widget.onRetainLegacy,
          ),
          ExcludeSemantics(child: SizedBox.shrink(key: widget.tailEndKey)),
        ],
      ),
    ];
    final view = ClipRect(
      child: RepaintBoundary(
        child: SelectionArea(
          child: CustomScrollView(
            key: const Key('chat-reading'),
            controller: widget.scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            scrollCacheExtent: const ScrollCacheExtent.pixels(180),
            slivers: [
              if (widget.header != null)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(horizontal, 14, horizontal, 0),
                  sliver: SliverToBoxAdapter(child: widget.header),
                ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(horizontal, 14, horizontal, 20),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      if (index >= contentCount) {
                        final child = footer[index - contentCount];
                        return isPreview ? openingRegion(child) : child;
                      }
                      if (openingRows != null) {
                        return openingRegion(openingRows.build(index));
                      }
                      if (messages.isEmpty) {
                        return showPreparing
                            ? const SizedBox.shrink()
                            : _EmptyChatRoomCard(state: state!);
                      }
                      final messageIndex = index >> 1;
                      if (index.isOdd) {
                        return messages[messageIndex].variant != null
                            ? const SizedBox.shrink()
                            : SizedBox(
                                height: widget.look == ChatReadingLook.portrait
                                    ? _portraitTurnGap
                                    : ChatSpacing.messageGap);
                      }
                      return _messageRow(
                          state!, messageIndex, versionTarget, theme, style);
                    },
                    childCount: contentCount + footer.length,
                    addAutomaticKeepAlives: false,
                    addRepaintBoundaries: false,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return KeyedSubtree(key: widget.viewportKey, child: view);
  }

  Widget openingRegion(Widget child) {
    final w = widget.workspace;
    final canDrag = w.canChangeOpening;
    if (!canDrag && !_openingDragging) return child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: canDrag
          ? (_) => setState(() {
                horizontalDistance = 0;
                _openingDragging = true;
              })
          : null,
      onHorizontalDragUpdate: canDrag
          ? (event) => setState(() {
                horizontalDistance += event.delta.dx;
                _openingDragOffset =
                    horizontalDistance.clamp(-48.0, 48.0).toDouble();
              })
          : null,
      onHorizontalDragEnd: canDrag || _openingDragging
          ? (_) {
              final distance = horizontalDistance;
              _resetOpeningDrag();
              if (w.canChangeOpening && distance.abs() >= 64) {
                w.selectOpening(w.preview!.index + (distance < 0 ? 1 : -1));
              }
            }
          : null,
      onHorizontalDragCancel: canDrag || _openingDragging
          ? _resetOpeningDrag
          : null,
      child: AnimatedContainer(
        duration: _openingDragging
            ? Duration.zero
            : MuseMotion.resolve(context, MuseMotion.enter),
        curve: MuseMotion.emphasizedDecelerate,
        transform: Matrix4.translationValues(_openingDragOffset, 0, 0),
        child: child,
      ),
    );
  }

  void _resetOpeningDrag() {
    setState(() {
      horizontalDistance = 0;
      _openingDragOffset = 0;
      _openingDragging = false;
    });
  }

  @override
  void didUpdateWidget(covariant ChatReadingView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace, widget.workspace)) {
      oldWidget.workspace.removeListener(changed);
      _messageProse.clear();
      _openingProse.clear();
      horizontalDistance = 0;
      _openingDragOffset = 0;
      _openingDragging = false;
      remember();
      widget.workspace.addListener(changed);
    } else if (!oldWidget.plain && widget.plain) {
      _messageProse.clear();
      _openingProse.clear();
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
  final NarrativeStyle style;
  const _Paragraph({
    required this.block,
    required this.scale,
    required this.style,
    required this.bottom,
  });
  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: NarrativeText.block(
          block: block,
          style: style,
          textScaler: TextScaler.linear(scale),
        ),
      );
}

const _portraitTurnGap = 16.0;

/// One turn in the portrait look: the speaker's portrait on the left; the
/// name (and the message menu) over the prose in the column beside it.
class _PortraitTurn extends StatelessWidget {
  static const portraitWidth = 34.0, portraitHeight = 44.0, gap = 10.0;

  final String name;
  final bool user;
  final String? cardId, avatarPath;
  final Widget? trailing;
  final List<Widget> children;

  const _PortraitTurn({
    super.key,
    required this.name,
    this.user = false,
    this.cardId,
    this.avatarPath,
    this.trailing,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: user
              ? Container(
                  key: const Key('chat-portrait-player'),
                  width: portraitWidth,
                  height: portraitHeight,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.dialogue.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.person_outline,
                      size: 20, color: palette.ink2),
                )
              : ChatAvatar(
                  name,
                  cardId: cardId,
                  avatarPath: avatarPath,
                  size: portraitWidth,
                  height: portraitHeight,
                  radius: 8,
                ),
        ),
        const SizedBox(width: gap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The message menu keeps its 44-point target; the name sits
              // centred beside it.
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 30),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textHeightBehavior: museTextHeightBehavior,
                        style: MuseTypography.style(15, 1.3, FontWeight.w700)
                            .copyWith(color: palette.ink, letterSpacing: 0.3),
                      ),
                    ),
                    if (trailing != null) trailing!,
                  ],
                ),
              ),
              const SizedBox(height: 2),
              ...children,
            ],
          ),
        ),
      ],
    );
  }
}

class _OpeningHeading extends StatelessWidget {
  final String title, subtitle;
  final int index;
  const _OpeningHeading(
      {required this.title, required this.subtitle, required this.index});
  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '开场 ${(index + 1).toString().padLeft(2, '0')}',
            style: MuseTypography.caption.copyWith(
              letterSpacing: 1.2,
              color: palette.ink3,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            style: MuseTypography.style(22, 1.3, FontWeight.w600)
                .copyWith(color: palette.ink),
          ),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: MuseTypography.style(13, 1.35, FontWeight.w400)
                  .copyWith(color: palette.ink2),
            ),
          ],
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _EmptyChatRoomCard extends StatelessWidget {
  final ChatViewState state;
  const _EmptyChatRoomCard({required this.state});

  @override
  Widget build(BuildContext context) {
    final members = state.memberIds;
    final palette = MusePaletteTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 16),
      child: MuseSurfaceBox(
        padding: const EdgeInsets.all(MuseSpacing.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (members.isNotEmpty) ...[
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  for (final id in members)
                    MuseSurfaceBox(
                      color: palette.surface2,
                      radius: MuseRadii.pill,
                      padding: const EdgeInsets.fromLTRB(5, 4, 10, 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ChatAvatar(
                            state.names[id] ?? '角色',
                            cardId: id,
                            avatarPath: state.avatars[id],
                            size: 24,
                          ),
                          const SizedBox(width: MuseSpacing.s8),
                          Flexible(
                            child: Text(
                              state.names[id] ?? '角色',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MuseTypography.label.copyWith(color: palette.ink2),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: MuseSpacing.s12),
            ],
            Text(
              '场景已就绪。在下方输入行动，或点击「继续」开启第一回合。',
              style: MuseTypography.body.copyWith(
                fontSize: 13.5,
                height: 1.6,
                color: palette.ink2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PreparingTurnSlot extends StatefulWidget {
  const _PreparingTurnSlot({super.key, required this.state});

  final ChatViewState state;

  @override
  State<_PreparingTurnSlot> createState() => _PreparingTurnSlotState();
}

class _PreparingTurnSlotState extends State<_PreparingTurnSlot> {
  late final Timer _timer;
  bool _showStatus = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _showStatus = true);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final id = state.selectedSpeaker ?? state.memberIds.firstOrNull;
    final name = state.names[id] ?? '角色';
    final palette = MusePaletteTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ChatAvatar(name, cardId: id, avatarPath: state.avatars[id], size: 24),
            const SizedBox(width: MuseSpacing.s8),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textHeightBehavior: museTextHeightBehavior,
                style: MuseTypography.label.copyWith(color: palette.ink2),
              ),
            ),
          ],
        ),
        const SizedBox(height: ChatSpacing.formalBylineGap),
        for (final (index, width) in const [0.82, 0.56].indexed) ...[
          if (index > 0) const SizedBox(height: 10),
          FractionallySizedBox(
            widthFactor: width,
            alignment: AlignmentDirectional.centerStart,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: palette.ink.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(6),
              ),
              child: const SizedBox(height: 14),
            ),
          ),
        ],
        AnimatedOpacity(
          opacity: _showStatus ? 1 : 0,
          duration: MuseMotion.resolve(context, MuseMotion.enter),
          child: _showStatus
              ? const Padding(
                  padding: EdgeInsets.only(top: MuseSpacing.s8),
                  child: MuseAmbientStatusText('正在整理上下文…'),
                )
              : null,
        ),
      ],
    );
  }
}
