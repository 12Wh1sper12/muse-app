/// Which requests from a card's web page Muse answers, and how.
///
/// The web view is cut off from the network; every request it makes comes
/// here (Android intercepts all requests, iOS sees the `muse-card://` ones
/// after URL rewriting). The rules, decided with the player:
///
/// - the entry page and the bundled library copies are always served;
/// - a remote URL a library copy covers is served from the copy;
/// - any other remote URL is fetched by Muse only when the card's
///   "允许联网资源" switch is on and its host is one the player confirmed,
///   and only for GET; Muse caches what it fetches and does not update it on
///   its own (see `application/web_resource_cache.dart`);
/// - everything else is refused.
///
/// Pure Dart: no Flutter import, no I/O. The caller fetches, caches and
/// reads library files.
library;

import 'web_card.dart';
import 'web_library.dart';
import 'web_origin.dart';

/// What to answer one request with.
sealed class WebResourceDecision {
  const WebResourceDecision();
}

/// Answer with the entry page.
class ServeEntryPage extends WebResourceDecision {
  const ServeEntryPage();
  @override
  String toString() => 'ServeEntryPage()';
}

/// Answer with a bundled library copy.
class ServeLibrary extends WebResourceDecision {
  final WebLibrary library;
  const ServeLibrary(this.library);
  @override
  String toString() => 'ServeLibrary(${library.file})';
}

/// Answer from the cache, or fetch [url] (GET, https) and cache it.
class ServeRemote extends WebResourceDecision {
  final Uri url;
  const ServeRemote(this.url);
  @override
  String toString() => 'ServeRemote($url)';
}

/// Let the web view handle it itself (`data:`, `blob:`, `about:blank`).
class PassThrough extends WebResourceDecision {
  const PassThrough();
  @override
  String toString() => 'PassThrough()';
}

/// Why a request was refused, for the page's console and the debug log.
enum WebDenyReason {
  /// Not GET.
  method,

  /// The card's "允许联网资源" switch is off.
  networkOff,

  /// The host is not one the player confirmed.
  hostNotAllowed,

  /// Not a URL Muse serves (another origin, an unknown path, file:…).
  unknown,

  /// The card's web mode is off.
  webOff,
}

class Deny extends WebResourceDecision {
  final WebDenyReason reason;
  const Deny(this.reason);
  @override
  String toString() => 'Deny(${reason.name})';
}

/// The rules for one card's pages.
class WebResourcePolicy {
  final WebOrigin origin;
  final WebCardSettings settings;
  final WebLibraryManifest manifest;

  const WebResourcePolicy({
    required this.origin,
    required this.settings,
    required this.manifest,
  });

  WebResourceDecision decide(String method, String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return const Deny(WebDenyReason.unknown);
    switch (uri.scheme) {
      case 'data' || 'blob':
        return const PassThrough();
      case 'about':
        return url == 'about:blank'
            ? const PassThrough()
            : const Deny(WebDenyReason.unknown);
    }
    if (!settings.enabled) return const Deny(WebDenyReason.webOff);
    final get = method.toUpperCase() == 'GET';
    if (origin.owns(uri)) {
      if (uri.path == webEntryPath || uri.path == '/' || uri.path.isEmpty) {
        return get ? const ServeEntryPage() : const Deny(WebDenyReason.method);
      }
      if (uri.path.startsWith(webLibraryPrefix)) {
        final library =
            manifest.byFile(uri.path.substring(webLibraryPrefix.length));
        if (library == null) return const Deny(WebDenyReason.unknown);
        return get ? ServeLibrary(library) : const Deny(WebDenyReason.method);
      }
      final remote = origin.remoteOf(uri);
      return remote == null
          ? const Deny(WebDenyReason.unknown)
          : _remote(get, remote);
    }
    if (uri.scheme == 'http' || uri.scheme == 'https') {
      return _remote(get, uri.replace(scheme: 'https'));
    }
    return const Deny(WebDenyReason.unknown);
  }

  WebResourceDecision _remote(bool get, Uri url) {
    if (!get) return const Deny(WebDenyReason.method);
    final library = manifest.match(url.toString());
    if (library != null) return ServeLibrary(library);
    if (!settings.network) return const Deny(WebDenyReason.networkOff);
    final host = normalizeWebHost(url.host);
    if (host == null || !settings.hosts.contains(host)) {
      return const Deny(WebDenyReason.hostNotAllowed);
    }
    // Always https on the default port, without the fragment.
    return ServeRemote(Uri(
      scheme: 'https',
      host: host,
      path: url.path.isEmpty ? '/' : url.path,
      query: url.hasQuery ? url.query : null,
    ));
  }
}
