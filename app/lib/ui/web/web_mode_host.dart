import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../../business.dart';
import '../../application/web_mode.dart';
import 'inapp_web_view.dart';
import 'web_view_host.dart';

WebModeEnvironment? _shared;

/// The app's web mode environment: libraries from the app bundle, caches in
/// the app support folder (not backed up), the origin style of this
/// platform.
WebModeEnvironment defaultWebModeEnvironment() =>
    _shared ??= WebModeEnvironment(
      loadManifestText: () =>
          rootBundle.loadString('assets/web_libs/manifest.json'),
      loadLibrary: (file) async =>
          (await rootBundle.load('assets/web_libs/$file')).buffer.asUint8List(),
      cacheRoot: () async {
        try {
          return await getApplicationSupportDirectory();
        } catch (_) {
          return null;
        }
      },
      originStyle: defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.macOS
          ? WebOriginStyle.customScheme
          : WebOriginStyle.https,
    );

/// Puts web mode under a chat page: one [WebRuntime] for the page, each
/// card's switches read once from [api].
class WebModeHost extends StatefulWidget {
  final ApiClient api;
  final Widget child;

  /// Stand-ins for tests; the app uses the defaults.
  final WebModeEnvironment? environment;
  final WebViewBuilder? viewBuilder;

  const WebModeHost({
    super.key,
    required this.api,
    required this.child,
    this.environment,
    this.viewBuilder,
  });

  @override
  State<WebModeHost> createState() => _WebModeHostState();
}

/// Test stand-ins used when a page builds [WebModeHost] itself (the game
/// chat page): a fake web view instead of the platform one.
@visibleForTesting
WebViewBuilder? debugWebViewBuilder;

@visibleForTesting
WebModeEnvironment? debugWebModeEnvironment;

/// The environment pages outside the chat use (the character page's cache
/// tools): the test stand-in when set, else the app's.
WebModeEnvironment currentWebModeEnvironment() =>
    debugWebModeEnvironment ?? defaultWebModeEnvironment();

class _WebModeHostState extends State<WebModeHost> {
  final _runtime = WebRuntime();
  final _settings = <String, Future<WebCardSettings>>{};

  Future<WebCardSettings> _settingsOf(String cardId) =>
      _settings[cardId] ??= () async {
        try {
          final card = await widget.api.getCard(cardId);
          return card.isEmpty ? WebCardSettings.off : readWebCardSettings(card);
        } catch (_) {
          return WebCardSettings.off;
        }
      }();

  @override
  void didUpdateWidget(WebModeHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.api, widget.api)) _settings.clear();
  }

  @override
  void dispose() {
    _runtime.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WebModeScope(
        environment: widget.environment ??
            debugWebModeEnvironment ??
            defaultWebModeEnvironment(),
        runtime: _runtime,
        settingsOf: _settingsOf,
        viewBuilder:
            widget.viewBuilder ?? debugWebViewBuilder ?? inAppWebViewBuilder,
        child: widget.child,
      );
}
