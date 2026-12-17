import 'package:flutter/widgets.dart';

import '../../business.dart';
import '../../application/web_mode.dart';
import 'web_runtime.dart';

export 'web_runtime.dart';

/// What a platform web view needs from Muse for one page load. The UI
/// builds the view through a [WebViewBuilder] so tests can stand in a fake.
class WebViewSpec {
  /// The page to load first (the entry page of the page's own origin).
  final String entryUrl;

  /// How the origin is served: a custom scheme (iOS) or intercepted https
  /// requests (Android).
  final WebOriginStyle originStyle;

  /// The page's origin, for telling its own navigations from others.
  final WebOrigin origin;

  /// Answers one request; null lets the web view handle it (`data:`,
  /// `blob:`, `about:blank`).
  final Future<WebPageResponse?> Function(String method, String url) respond;

  /// A raw message the page sent through the bridge.
  final void Function(Object? raw) onMessage;

  /// The page's `alert`, `confirm` and `prompt`, shown as Muse dialogs.
  final Future<void> Function(String message) alert;
  final Future<bool> Function(String message) confirm;
  final Future<String?> Function(String message, String? value) prompt;

  /// The page failed to load.
  final void Function(String error) onError;

  /// Whether the page scrolls inside the view (full screen) or the view
  /// grows with the page (in the chat).
  final bool fullScreen;

  const WebViewSpec({
    required this.entryUrl,
    required this.originStyle,
    required this.origin,
    required this.respond,
    required this.onMessage,
    required this.alert,
    required this.confirm,
    required this.prompt,
    required this.onError,
    this.fullScreen = false,
  });
}

typedef WebViewBuilder = Widget Function(
    BuildContext context, WebViewSpec spec);

/// Web mode's services for the pages under it: where libraries and caches
/// come from, which views are live, each card's switches, and how to build
/// a platform web view.
class WebModeScope extends InheritedWidget {
  final WebModeEnvironment environment;
  final WebRuntime runtime;

  /// The switches of card [cardId] (the copy the message's character uses).
  final Future<WebCardSettings> Function(String cardId) settingsOf;

  final WebViewBuilder viewBuilder;

  const WebModeScope({
    super.key,
    required this.environment,
    required this.runtime,
    required this.settingsOf,
    required this.viewBuilder,
    required super.child,
  });

  static WebModeScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WebModeScope>();

  @override
  bool updateShouldNotify(WebModeScope oldWidget) =>
      environment != oldWidget.environment ||
      runtime != oldWidget.runtime ||
      settingsOf != oldWidget.settingsOf ||
      viewBuilder != oldWidget.viewBuilder;
}
