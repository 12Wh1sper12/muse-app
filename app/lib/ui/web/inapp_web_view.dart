import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../application/web_mode.dart';
import 'web_view_host.dart';

/// The platform web view behind [WebViewSpec], on `flutter_inappwebview`.
///
/// The page never reaches the network itself:
/// - Android loads `https://c….muse.invalid/index.html`; every request goes
///   through `shouldInterceptRequest` and Muse answers it, and network loads
///   are blocked as well (`blockNetworkLoads`).
/// - iOS loads `muse-card://c…/index.html` through a custom scheme handler;
///   http(s) and ws(s) loads are blocked by a content rule.
/// - No files, no new windows, no downloads, no permissions; navigation away
///   from the page's own origin is cancelled.
/// - Safe Browsing and the fraud warning are off: they would call Google or
///   Apple about the page's URLs.
Widget inAppWebViewBuilder(BuildContext context, WebViewSpec spec) =>
    _InAppWebPage(spec: spec);

class _InAppWebPage extends StatefulWidget {
  final WebViewSpec spec;
  const _InAppWebPage({required this.spec});

  @override
  State<_InAppWebPage> createState() => _InAppWebPageState();
}

class _InAppWebPageState extends State<_InAppWebPage> {
  WebViewSpec get spec => widget.spec;

  bool get _customScheme => spec.originStyle == WebOriginStyle.customScheme;

  bool _allowed(Uri? url) {
    if (url == null) return false;
    if (const {'about', 'data', 'blob'}.contains(url.scheme)) return true;
    return spec.origin.owns(url);
  }

  late final InAppWebViewSettings _settings = InAppWebViewSettings(
    javaScriptEnabled: true,
    domStorageEnabled: true,
    databaseEnabled: true,
    resourceCustomSchemes: _customScheme ? const [webCardScheme] : const [],
    useShouldInterceptRequest: !_customScheme,
    blockNetworkLoads: !_customScheme,
    contentBlockers: _customScheme
        ? [
            ContentBlocker(
              trigger:
                  ContentBlockerTrigger(urlFilter: r'^(https?|wss?|ftp)://'),
              action:
                  ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
            ),
          ]
        : const [],
    useShouldOverrideUrlLoading: true,
    useOnDownloadStart: true,
    javaScriptCanOpenWindowsAutomatically: false,
    supportMultipleWindows: false,
    allowFileAccess: false,
    allowContentAccess: false,
    allowFileAccessFromFileURLs: false,
    allowUniversalAccessFromFileURLs: false,
    geolocationEnabled: false,
    safeBrowsingEnabled: false,
    isFraudulentWebsiteWarningEnabled: false,
    thirdPartyCookiesEnabled: false,
    mediaPlaybackRequiresUserGesture: true,
    allowsInlineMediaPlayback: true,
    allowsLinkPreview: false,
    allowsBackForwardNavigationGestures: false,
    cacheEnabled: false,
    transparentBackground: true,
    disableDefaultErrorPage: true,
    supportZoom: false,
    verticalScrollBarEnabled: spec.fullScreen,
    horizontalScrollBarEnabled: false,
  );

  Future<WebPageResponse?> _answer(WebResourceRequest request) =>
      spec.respond(request.method ?? 'GET', request.url.toString());

  @override
  Widget build(BuildContext context) => InAppWebView(
        // In the chat the list keeps vertical drags; taps reach the page.
        gestureRecognizers: spec.fullScreen
            ? {
                Factory<OneSequenceGestureRecognizer>(
                    EagerGestureRecognizer.new)
              }
            : null,
        initialUrlRequest: URLRequest(url: WebUri(spec.entryUrl)),
        initialSettings: _settings,
        onWebViewCreated: (controller) {
          controller.addJavaScriptHandler(
            handlerName: 'muse',
            callback: (args) {
              spec.onMessage(args.isEmpty ? null : args.first);
              return null;
            },
          );
        },
        shouldInterceptRequest: _customScheme
            ? null
            : (controller, request) async {
                final response = await _answer(request);
                if (response == null) return null;
                return WebResourceResponse(
                  data: response.body,
                  contentType: response.contentType,
                  contentEncoding: response.encoding ?? 'utf-8',
                  statusCode: response.status,
                  reasonPhrase: _reason(response.status),
                  headers: const {'Cache-Control': 'no-store'},
                );
              },
        onLoadResourceWithCustomScheme: _customScheme
            ? (controller, request) async {
                final response = await _answer(request);
                if (response == null || !response.ok) return null;
                return CustomSchemeResponse(
                  data: response.body,
                  contentType: response.contentType,
                  contentEncoding: response.encoding ?? 'utf-8',
                );
              }
            : null,
        shouldOverrideUrlLoading: (controller, action) async =>
            _allowed(action.request.url)
                ? NavigationActionPolicy.ALLOW
                : NavigationActionPolicy.CANCEL,
        onCreateWindow: (controller, action) async => false,
        onDownloadStartRequest: (controller, request) {},
        onPermissionRequest: (controller, request) async => PermissionResponse(
            resources: request.resources,
            action: PermissionResponseAction.DENY),
        onGeolocationPermissionsShowPrompt: (controller, origin) async =>
            GeolocationPermissionShowPromptResponse(
                origin: origin, allow: false, retain: false),
        onJsAlert: (controller, request) async {
          await spec.alert(request.message ?? '');
          return JsAlertResponse(
              handledByClient: true, action: JsAlertResponseAction.CONFIRM);
        },
        onJsConfirm: (controller, request) async {
          final ok = await spec.confirm(request.message ?? '');
          return JsConfirmResponse(
              handledByClient: true,
              action: ok
                  ? JsConfirmResponseAction.CONFIRM
                  : JsConfirmResponseAction.CANCEL);
        },
        onJsPrompt: (controller, request) async {
          final value =
              await spec.prompt(request.message ?? '', request.defaultValue);
          return JsPromptResponse(
              handledByClient: true,
              value: value,
              action: value == null
                  ? JsPromptResponseAction.CANCEL
                  : JsPromptResponseAction.CONFIRM);
        },
        onReceivedError: (controller, request, error) {
          if (request.isForMainFrame ?? false) spec.onError(error.description);
        },
        onConsoleMessage: kDebugMode
            ? (controller, message) =>
                debugPrint('web page: ${_short(message.message)}')
            : null,
      );
}

String _reason(int status) => switch (status) {
      200 => 'OK',
      403 => 'Forbidden',
      404 => 'Not Found',
      502 => 'Bad Gateway',
      _ => 'Error',
    };

String _short(String text) =>
    text.length <= 300 ? text : '${text.substring(0, 300)}…';
