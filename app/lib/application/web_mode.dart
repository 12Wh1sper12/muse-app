/// Web mode's application side: one [WebModeEnvironment] per app holds the
/// bundled library manifest and the cache folder; [WebModeEnvironment.openPage]
/// gives everything one web view needs for one web block.
///
/// Flutter-free: the UI passes in how to read assets and where the cache
/// lives.
library;

import 'dart:io';
import 'package:http/http.dart' as http;

import '../core/web/web_bridge.dart';
import '../core/web/web_card.dart';
import '../core/web/web_document.dart';
import '../core/web/web_library.dart';
import '../core/web/web_origin.dart';
import '../core/web/web_resources.dart';
import 'web_page_server.dart';
import 'web_resource_cache.dart';

export '../core/web/web_bridge.dart'
    show
        WebBridgeMessage,
        WebPageReady,
        WebPageResized,
        WebPageLog,
        parseWebBridgeMessage,
        maxWebPageHeight;
export '../core/web/web_origin.dart'
    show WebOrigin, WebOriginStyle, webCardScheme;
export '../core/web/web_resources.dart'
    show WebResourceDecision, Deny, WebDenyReason;
export 'web_page_server.dart' show WebPageServer, WebPageResponse;
export 'web_resource_cache.dart'
    show WebResourceUpdate, WebUpdateState, WebFetchFailure;

/// The folder under the app's support directory that holds web caches.
const webCacheFolder = 'web_cache';

class WebModeEnvironment {
  /// Reads `assets/web_libs/manifest.json`.
  final Future<String> Function() loadManifestText;

  /// Reads `assets/web_libs/<file>`.
  final WebLibraryLoader loadLibrary;

  /// The folder caches go in; null when there is none (tests, no storage):
  /// then pages get no network resources.
  final Future<Directory?> Function() cacheRoot;

  /// Android serves pages from `https://c….muse.invalid`, iOS from
  /// `muse-card://c…` (see `web_origin.dart`).
  final WebOriginStyle originStyle;

  final http.Client Function()? client;

  WebModeEnvironment({
    required this.loadManifestText,
    required this.loadLibrary,
    required this.cacheRoot,
    required this.originStyle,
    this.client,
  });

  Future<WebLibraryManifest>? _manifest;

  Future<WebLibraryManifest> manifest() => _manifest ??= () async {
        try {
          return parseWebLibraryManifest(await loadManifestText());
        } catch (_) {
          return WebLibraryManifest.empty;
        }
      }();

  /// The origin of card [cardId].
  WebOrigin originOf(String cardId) =>
      WebOrigin.forCard(cardId, style: originStyle);

  /// The cache of card [cardId], or null with no cache folder. [allow]
  /// follows [settings]: network on and the host confirmed.
  Future<WebResourceCache?> cacheFor(
      String cardId, WebCardSettings settings) async {
    final root = await cacheRoot();
    if (root == null) return null;
    final hosts = settings.hosts.toSet();
    return WebResourceCache.forCard(
      Directory('${root.path}/$webCacheFolder'),
      _label(cardId),
      allow: (url) => settings.network && hosts.contains(url.host),
      client: client,
    );
  }

  /// Everything one web view needs to show [source] (a web block's HTML) of
  /// the card [cardId] with [settings].
  Future<WebPageSession> openPage({
    required String cardId,
    required WebCardSettings settings,
    required String source,
    required double viewportHeight,
    int messageFloor = 0,
    int lastFloor = 0,
    WebRequestLog? log,
  }) async {
    final manifest = await this.manifest();
    final origin = originOf(cardId);
    final nonce = newWebBridgeNonce();
    final cache = settings.network ? await cacheFor(cardId, settings) : null;
    final hosts = {...settings.hosts, ...manifest.hosts};
    final page = WebEntryPage(
      origin: origin,
      source: source,
      nonce: nonce,
      hosts: hosts,
      manifest: manifest,
      viewportHeight: viewportHeight,
      messageFloor: messageFloor,
      lastFloor: lastFloor,
    );
    final html = page.build();
    return WebPageSession._(
      origin: origin,
      nonce: nonce,
      server: WebPageServer(
        policy: WebResourcePolicy(
            origin: origin, settings: settings, manifest: manifest),
        entryPage: () => html,
        loadLibrary: loadLibrary,
        cache: cache,
        rewriteHosts: hosts,
        log: log,
      ),
    );
  }

  String _label(String cardId) => originOf(cardId).host.split('.').first;
}

/// One page load: its origin, its bridge nonce and its request answers.
class WebPageSession {
  final WebOrigin origin;
  final String nonce;
  final WebPageServer server;

  WebPageSession._(
      {required this.origin, required this.nonce, required this.server});

  String get entryUrl => origin.entryUrl;

  /// A message from the page, or null when it is not one of this page's.
  WebBridgeMessage? read(Object? raw) =>
      parseWebBridgeMessage(raw, nonce: nonce);
}

/// Checking a card's cached resources for updates (角色详情 "检查更新").
class WebCardCacheTools {
  final WebModeEnvironment environment;
  final String cardId;
  final WebCardSettings settings;

  WebCardCacheTools(this.environment, this.cardId, this.settings);

  Future<WebResourceCache?> _cache() => environment.cacheFor(cardId, settings);

  Future<List<Uri>> cachedUrls() async => await (await _cache())?.urls() ?? [];

  Future<int> size() async => await (await _cache())?.size() ?? 0;

  Future<List<WebResourceUpdate>> checkUpdates() async =>
      await (await _cache())?.checkUpdates() ?? const [];

  Future<int> applyUpdates() async =>
      await (await _cache())?.applyUpdates() ?? 0;

  Future<void> discardUpdates() async => (await _cache())?.discardUpdates();

  Future<void> clear() async => (await _cache())?.clear();
}
