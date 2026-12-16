/// Where a card's web pages live, and how their URLs map to Muse.
///
/// Each card's pages load from an origin of their own, so that localStorage
/// works and is kept apart card by card:
///
/// - iOS: a custom scheme, `muse-card://c<hash>`, answered by a scheme
///   handler (WKWebView cannot intercept https);
/// - Android: `https://c<hash>.muse.invalid`, answered by request
///   interception (Android WebView gives custom schemes no usable origin).
///   `.invalid` never resolves, so nothing can reach a real server by it.
///
/// The web view never reaches the network: every request goes to Muse,
/// which answers it (see `web_resources.dart`).
///
/// Paths under an origin:
///
/// - `/index.html`                the entry page (see `web_document.dart`)
/// - `/~lib/<file>`               a library copy bundled with Muse
/// - `/~net/<host>/<path>?<query>` a remote resource, `https://<host>/<path>`
///
/// Remote URLs in the texts Muse serves are rewritten to the `/~net/` form,
/// because WKWebView on iOS cannot intercept https requests.
///
/// Pure Dart: no Flutter import.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

const webCardScheme = 'muse-card';

/// The host suffix of the https origins used on Android.
const webCardHostSuffix = '.muse.invalid';

/// How an origin is written; see the library comment.
enum WebOriginStyle { customScheme, https }

const webLibraryPrefix = '/~lib/';
const webNetworkPrefix = '/~net/';
const webEntryPath = '/index.html';

/// One card's origin.
class WebOrigin {
  final String scheme;

  /// `c` and 24 hex digits, with [webCardHostSuffix] in the https style.
  final String host;

  const WebOrigin._(this.scheme, this.host);

  /// The origin of the card copy [cardKey] (a card id). The same key always
  /// gives the same origin, so a card's localStorage outlives the page.
  factory WebOrigin.forCard(String cardKey,
      {WebOriginStyle style = WebOriginStyle.customScheme}) {
    final label =
        'c${sha256.convert(utf8.encode(cardKey)).toString().substring(0, 24)}';
    return switch (style) {
      WebOriginStyle.customScheme => WebOrigin._(webCardScheme, label),
      WebOriginStyle.https => WebOrigin._('https', '$label$webCardHostSuffix'),
    };
  }

  /// `muse-card://c…` or `https://c….muse.invalid`, without a trailing slash.
  String get base => '$scheme://$host';

  String get entryUrl => '$base$webEntryPath';

  String libraryUrl(String file) => '$base$webLibraryPrefix$file';

  /// Whether [uri] points into this origin.
  bool owns(Uri uri) =>
      uri.scheme == scheme && uri.host == host && !uri.hasPort;

  /// The local form of the remote [url] (`https://h/p?q` →
  /// `muse-card://c…/~net/h/p?q`); null when [url] is not an absolute or
  /// protocol-relative http(s) URL.
  String? local(String url) {
    final m = _remote.firstMatch(url);
    if (m == null) return null;
    final host = m.group(1)!.toLowerCase();
    if (host == this.host) return null;
    final rest = m.group(2) ?? '';
    return '$base$webNetworkPrefix$host${rest.startsWith('/') ? rest : '/$rest'}';
  }

  /// The remote URL a `/~net/` [uri] of this origin stands for, always https;
  /// null for any other URI.
  Uri? remoteOf(Uri uri) {
    if (!owns(uri) || !uri.path.startsWith(webNetworkPrefix)) return null;
    final rest = uri.path.substring(webNetworkPrefix.length);
    final slash = rest.indexOf('/');
    final host = slash < 0 ? rest : rest.substring(0, slash);
    if (host.isEmpty) return null;
    final path = slash < 0 ? '/' : rest.substring(slash);
    return Uri(
      scheme: 'https',
      host: host.toLowerCase(),
      path: path,
      query: uri.hasQuery ? uri.query : null,
    );
  }
}

final _remote = RegExp(r'^(?:https?:)?//([A-Za-z0-9.-]+)(?::\d+)?([/?#].*)?$');
