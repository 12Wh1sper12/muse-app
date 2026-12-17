import 'dart:async';

import 'package:flutter/material.dart';

import '../../business.dart';
import '../../application/web_mode.dart';
import '../../core/chat/narrative_parser.dart' show NarrativeBlock;
import '../theme/muse_tokens.dart';
import 'web_view_host.dart';

/// Where a web block sits in the chat.
class WebBlockPlace {
  /// The card whose copy speaks this message; its switches decide.
  final String cardId;

  /// A stable key for this block (message id and block index).
  final String key;

  /// Tavern Helper's message ids: this message's floor and the last floor.
  final int messageFloor;
  final int lastFloor;

  /// Whether the block is in one of the latest two AI messages and runs on
  /// its own.
  final bool autoRun;

  const WebBlockPlace({
    required this.cardId,
    required this.key,
    required this.messageFloor,
    required this.lastFloor,
    required this.autoRun,
  });
}

/// One web block in the chat. Shows [fallback] (the code block, as before)
/// unless the card's web mode is on; then the page itself when the block is
/// live, or the fallback with a "运行网页" button when it is not.
class WebBlockView extends StatefulWidget {
  final NarrativeBlock block;
  final WebBlockPlace place;
  final Widget fallback;

  const WebBlockView({
    super.key,
    required this.block,
    required this.place,
    required this.fallback,
  });

  @override
  State<WebBlockView> createState() => _WebBlockViewState();
}

class _WebBlockViewState extends State<WebBlockView> {
  WebModeScope? _scope;
  Future<WebCardSettings>? _settings;
  String? _settingsCard;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = WebModeScope.maybeOf(context);
    if (!identical(scope?.runtime, _scope?.runtime)) {
      _scope?.runtime.removeListener(_changed);
      scope?.runtime.addListener(_changed);
    }
    if (!identical(scope, _scope) || _settingsCard != widget.place.cardId) {
      _settingsCard = widget.place.cardId;
      _settings = scope?.settingsOf(widget.place.cardId);
    }
    _scope = scope;
  }

  @override
  void didUpdateWidget(WebBlockView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.place.cardId != widget.place.cardId) {
      _settingsCard = widget.place.cardId;
      _settings = _scope?.settingsOf(widget.place.cardId);
    }
    if (oldWidget.place.key != widget.place.key) {
      _scope?.runtime.release(oldWidget.place.key);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _scope?.runtime.removeListener(_changed);
    _scope?.runtime.release(widget.place.key);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final settings = _settings;
    if (scope == null || settings == null) return widget.fallback;
    return FutureBuilder<WebCardSettings>(
      future: settings,
      builder: (context, snapshot) {
        final s = snapshot.data;
        if (s == null || !s.enabled) return widget.fallback;
        final key = widget.place.key;
        final runtime = scope.runtime;
        if (widget.place.autoRun &&
            !runtime.isLive(key) &&
            !runtime.isFolded(key)) {
          // Start after this frame: acquiring notifies listeners.
          scheduleMicrotask(() {
            if (mounted && widget.place.autoRun && !runtime.isFolded(key)) {
              runtime.acquire(key);
            }
          });
        }
        if (!runtime.isLive(key)) {
          return _Stopped(
            key: ValueKey('web-stopped-$key'),
            fallback: widget.fallback,
            folded: runtime.isFolded(key),
            onRun: () => runtime.acquire(key),
          );
        }
        return WebCardFrame(
          key: ValueKey('web-frame-$key'),
          cardId: widget.place.cardId,
          settings: s,
          source: widget.block.source,
          messageFloor: widget.place.messageFloor,
          lastFloor: widget.place.lastFloor,
          fallback: widget.fallback,
          onFold: () => runtime.fold(key),
          onFullScreen: () => openWebFullScreen(context,
              scope: scope,
              cardId: widget.place.cardId,
              settings: s,
              source: widget.block.source,
              messageFloor: widget.place.messageFloor,
              lastFloor: widget.place.lastFloor),
        );
      },
    );
  }
}

/// A web block that is not running: one slim strip with "展开" (run it)
/// and "源码" (the code block), so older pages do not interrupt the story.
class _Stopped extends StatefulWidget {
  final Widget fallback;
  final bool folded;
  final VoidCallback onRun;
  const _Stopped({
    super.key,
    required this.fallback,
    required this.folded,
    required this.onRun,
  });

  @override
  State<_Stopped> createState() => _StoppedState();
}

class _StoppedState extends State<_Stopped> {
  bool _source = false;

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          key: const Key('web-strip'),
          decoration: BoxDecoration(
            color: palette.dialogue.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
            child: Row(
              children: [
                Icon(Icons.web_asset_outlined, size: 18, color: palette.ink2),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('网页界面',
                          style: MuseTypography.label
                              .copyWith(color: palette.ink)),
                      Text(widget.folded ? '已收起' : '点「展开」运行',
                          style: MuseTypography.caption
                              .copyWith(color: palette.ink3)),
                    ],
                  ),
                ),
                _QuietButton(
                  key: const Key('web-strip-source'),
                  label: _source ? '收起源码' : '源码',
                  onPressed: () => setState(() => _source = !_source),
                ),
                _QuietButton(
                  key: const Key('web-run'),
                  label: '展开',
                  accent: true,
                  onPressed: widget.onRun,
                ),
              ],
            ),
          ),
        ),
        if (_source)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: widget.fallback,
          ),
      ],
    );
  }
}

class _QuietButton extends StatelessWidget {
  final String label;
  final bool accent;
  final VoidCallback onPressed;
  const _QuietButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.accent = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 40),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        foregroundColor: accent ? palette.dialogue : palette.ink3,
        textStyle: MuseTypography.caption,
        visualDensity: VisualDensity.standard,
        splashFactory: NoSplash.splashFactory,
      ),
      child: Text(label),
    );
  }
}

/// A live page: the web view sized to the page's height (up to most of the
/// screen), with "源码" and "全屏" buttons. Falls back when it cannot load.
class WebCardFrame extends StatefulWidget {
  final String cardId;
  final WebCardSettings settings;
  final String source;
  final int messageFloor, lastFloor;
  final Widget fallback;
  final VoidCallback? onFullScreen;

  /// Folds the page back into its strip.
  final VoidCallback? onFold;

  /// Full screen: the view fills its box and the page scrolls itself.
  final bool fullScreen;

  const WebCardFrame({
    super.key,
    required this.cardId,
    required this.settings,
    required this.source,
    required this.messageFloor,
    required this.lastFloor,
    required this.fallback,
    this.onFullScreen,
    this.onFold,
    this.fullScreen = false,
  });

  @override
  State<WebCardFrame> createState() => _WebCardFrameState();
}

class _WebCardFrameState extends State<WebCardFrame> {
  static const _initialHeight = 160.0;

  Future<WebPageSession>? _page;
  double? _height;
  String? _error;
  bool _showSource = false;
  int _blocked = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _page ??= _open();
  }

  Future<WebPageSession> _open() {
    final scope = WebModeScope.maybeOf(context)!;
    final screen = MediaQuery.sizeOf(context).height;
    return scope.environment.openPage(
      cardId: widget.cardId,
      settings: widget.settings,
      source: widget.source,
      viewportHeight: screen,
      messageFloor: widget.messageFloor,
      lastFloor: widget.lastFloor,
      log: (url, decision, {status, detail}) {
        if (decision case Deny(reason: WebDenyReason.networkOff)) {
          if (mounted) setState(() => _blocked++);
        }
      },
    );
  }

  void _message(WebPageSession page, Object? raw) {
    final message = page.read(raw);
    if (!mounted) return;
    switch (message) {
      case WebPageResized(:final height):
        if (height != _height) setState(() => _height = height);
      case WebPageLog(:final text, :final error):
        if (error) debugPrint('web page error: $text');
      case WebPageReady() || null:
        break;
    }
  }

  Future<void> _alert(String text) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(text),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('好')),
          ],
        ),
      );

  Future<bool> _confirm(String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(text),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消')),
            TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('确定')),
          ],
        ),
      ) ??
      false;

  Future<String?> _prompt(String text, String? value) => showDialog<String>(
        context: context,
        builder: (context) => _PromptDialog(message: text, value: value ?? ''),
      );

  @override
  Widget build(BuildContext context) {
    final scope = WebModeScope.maybeOf(context);
    if (scope == null || _error != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          widget.fallback,
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('网页没能打开：$_error',
                  key: const Key('web-error'),
                  style: Theme.of(context).textTheme.bodySmall),
            ),
        ],
      );
    }
    final screen = MediaQuery.sizeOf(context).height;
    return FutureBuilder<WebPageSession>(
      future: _page,
      builder: (context, snapshot) {
        final page = snapshot.data;
        if (snapshot.hasError) {
          return widget.fallback;
        }
        final view = page == null
            ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
            : scope.viewBuilder(
                context,
                WebViewSpec(
                  entryUrl: page.entryUrl,
                  originStyle: scope.environment.originStyle,
                  origin: page.origin,
                  respond: page.server.respond,
                  onMessage: (raw) => _message(page, raw),
                  alert: _alert,
                  confirm: _confirm,
                  prompt: _prompt,
                  onError: (error) {
                    if (mounted) setState(() => _error = error);
                  },
                  fullScreen: widget.fullScreen,
                ),
              );
        if (widget.fullScreen) return view;
        final height =
            (_height ?? _initialHeight).clamp(48.0, screen * 0.8).toDouble();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 150),
              child: SizedBox(
                key: const Key('web-frame-view'),
                height: height,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: view,
                ),
              ),
            ),
            if (_blocked > 0 && !widget.settings.network)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '这张卡的网页要从网上加载资源，没有打开“允许联网资源”，部分内容显示不出来。可在角色详情里打开。',
                  key: const Key('web-network-hint'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            Row(
              children: [
                _QuietButton(
                  key: const Key('web-source'),
                  onPressed: () => setState(() => _showSource = !_showSource),
                  label: _showSource ? '收起源码' : '源码',
                ),
                if (widget.onFullScreen != null)
                  _QuietButton(
                    key: const Key('web-fullscreen'),
                    onPressed: widget.onFullScreen!,
                    label: '全屏',
                  ),
                if (widget.onFold != null)
                  _QuietButton(
                    key: const Key('web-fold'),
                    onPressed: widget.onFold!,
                    label: '收起',
                  ),
              ],
            ),
            if (_showSource) widget.fallback,
          ],
        );
      },
    );
  }
}

class _PromptDialog extends StatefulWidget {
  final String message, value;
  const _PromptDialog({required this.message, required this.value});

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final _controller = TextEditingController(text: widget.value);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.message),
            TextField(controller: _controller, autofocus: true),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.of(context).pop(_controller.text),
              child: const Text('确定')),
        ],
      );
}

/// Opens [source] full screen in a new page load of the same card.
Future<void> openWebFullScreen(
  BuildContext context, {
  required WebModeScope scope,
  required String cardId,
  required WebCardSettings settings,
  required String source,
  int messageFloor = 0,
  int lastFloor = 0,
}) =>
    Navigator.of(context).push<void>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) => WebModeScope(
        environment: scope.environment,
        runtime: scope.runtime,
        settingsOf: scope.settingsOf,
        viewBuilder: scope.viewBuilder,
        child: Scaffold(
          appBar: AppBar(title: const Text('网页')),
          body: SafeArea(
            child: WebCardFrame(
              key: const Key('web-fullscreen-frame'),
              cardId: cardId,
              settings: settings,
              source: source,
              messageFloor: messageFloor,
              lastFloor: lastFloor,
              fallback: const SizedBox.shrink(),
              fullScreen: true,
            ),
          ),
        ),
      ),
    ));
