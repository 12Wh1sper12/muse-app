/// Answers every request a card's web page makes, by the rules in
/// `core/web/web_resources.dart`: the entry page, the bundled libraries, and
/// (with "允许联网资源" on) the card's own hosts through
/// [WebResourceCache]. Nothing else gets an answer.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../core/web/web_document.dart';
import '../core/web/web_library.dart';
import '../core/web/web_origin.dart';
import '../core/web/web_resources.dart';
import 'web_resource_cache.dart';

/// One answer to the web view.
class WebPageResponse {
  final int status;
  final String contentType;
  final Uint8List body;

  const WebPageResponse(this.status, this.contentType, this.body);

  factory WebPageResponse.text(int status, String text,
          {String contentType = 'text/plain'}) =>
      WebPageResponse(
          status, contentType, Uint8List.fromList(utf8.encode(text)));

  bool get ok => status == 200;

  /// The type with a charset for text, as the web view wants it.
  String get mimeType => contentType;
  String? get encoding => _isText(contentType) ? 'utf-8' : null;
}

/// Reads a bundled library file (`assets/web_libs/<file>`).
typedef WebLibraryLoader = Future<Uint8List> Function(String file);

/// Something the page server saw, for the page's debug log.
typedef WebRequestLog = void Function(String url, WebResourceDecision decision,
    {int? status, String? detail});

class WebPageServer {
  final WebResourcePolicy policy;

  /// The entry page's HTML (built per page load: it carries the nonce).
  final String Function() entryPage;

  final WebLibraryLoader loadLibrary;

  /// The card's cache; null when the card may not use the network.
  final WebResourceCache? cache;

  /// Hosts whose URLs served texts point at Muse (the card's and the
  /// manifest's).
  final Set<String> rewriteHosts;

  final WebRequestLog? log;

  final Map<String, Uint8List> _libraries = {};

  WebPageServer({
    required this.policy,
    required this.entryPage,
    required this.loadLibrary,
    this.cache,
    Set<String>? rewriteHosts,
    this.log,
  }) : rewriteHosts = rewriteHosts ??
            {...policy.settings.hosts, ...policy.manifest.hosts};

  WebOrigin get origin => policy.origin;

  /// The answer to [method] [url]; null when the web view should handle it
  /// itself (`data:`, `blob:`, `about:blank`).
  Future<WebPageResponse?> respond(String method, String url) async {
    final decision = policy.decide(method, url);
    final response = await _answer(decision);
    log?.call(url, decision, status: response?.status);
    return response;
  }

  Future<WebPageResponse?> _answer(WebResourceDecision decision) async {
    switch (decision) {
      case PassThrough():
        return null;
      case Deny():
        return WebPageResponse.text(403, '');
      case ServeEntryPage():
        return WebPageResponse.text(200, entryPage(), contentType: 'text/html');
      case ServeLibrary(:final library):
        try {
          final bytes =
              _libraries[library.file] ??= await loadLibrary(library.file);
          return WebPageResponse(200, library.contentType, bytes);
        } catch (_) {
          return WebPageResponse.text(404, '');
        }
      case ServeRemote(:final url):
        final cache = this.cache;
        if (cache == null) return WebPageResponse.text(403, '');
        try {
          final resource = await cache.get(url);
          return WebPageResponse(200, resource.contentType,
              _rewrite(resource.contentType, resource.bytes));
        } on WebFetchException catch (e) {
          return WebPageResponse.text(
              e.reason == WebFetchFailure.notAllowed ? 403 : 502, '');
        }
    }
  }

  Uint8List _rewrite(String contentType, Uint8List bytes) {
    if (!_isText(contentType)) return bytes;
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      return bytes;
    }
    final out = rewriteServedText(text, contentType,
        origin: origin, hosts: rewriteHosts);
    return identical(out, text) || out == text
        ? bytes
        : Uint8List.fromList(utf8.encode(out));
  }
}

bool _isText(String contentType) {
  final type = contentType.split(';').first.trim().toLowerCase();
  return type.startsWith('text/') ||
      type.contains('javascript') ||
      type.contains('json') ||
      type == 'image/svg+xml';
}

/// The library manifest with the hosts a manifest URL may be on, read from
/// the asset text.
WebLibraryManifest parseWebLibraryManifest(String json) {
  try {
    return WebLibraryManifest.fromJson(jsonDecode(json));
  } on FormatException {
    return WebLibraryManifest.empty;
  }
}
