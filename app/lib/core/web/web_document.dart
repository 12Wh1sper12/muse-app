/// Builds the entry page of a card's web block, and rewrites the texts Muse
/// serves to it.
///
/// The entry page wraps the block's HTML with, in order:
///
/// 1. a Content-Security-Policy that allows the page's own origin, `data:`
///    and `blob:` and nothing else, so even a request that slipped past
///    rewriting cannot leave the web view;
/// 2. an import map that sends ES module imports from the allowed and
///    bundled hosts to Muse (`/~net/…`);
/// 3. the bridge script, which runs before any of the card's code: it takes
///    away network APIs that bypass Muse (WebRTC, WebSocket, EventSource,
///    sendBeacon), sends remote URLs set from scripts to Muse, reports the
///    page height, and provides the few Tavern Helper functions step 1
///    supports;
/// 4. the bundled libraries Tavern Helper preloads (jQuery, lodash, zod,
///    Vue…), from `/~lib/`;
/// 5. the block's HTML in `<body>`.
///
/// Front-end cards are written for an iframe whose `100vh` is the whole
/// window. Here the frame grows with its content, so `vh` in styles is turned
/// into a fixed height the app passes in ([WebEntryPage.viewportHeight]).
///
/// Pure Dart: no Flutter import.
library;

import 'dart:convert';

import 'web_library.dart';
import 'web_origin.dart';

/// Everything one entry page needs.
class WebEntryPage {
  final WebOrigin origin;

  /// The HTML of the web block (the text inside the code fence).
  final String source;

  /// The bridge nonce of this page load (see `web_bridge.dart`).
  final String nonce;

  /// Hosts whose URLs are sent to Muse: the card's hosts and the manifest's,
  /// whether or not the card may use the network (Muse refuses the rest).
  final Set<String> hosts;

  final WebLibraryManifest manifest;

  /// The height `100vh` stands for, in logical pixels.
  final double viewportHeight;

  /// Tavern Helper's message ids: the floor of the message this block is in,
  /// and the last floor of the chat (0-based, as in SillyTavern).
  final int messageFloor;
  final int lastFloor;

  const WebEntryPage({
    required this.origin,
    required this.source,
    required this.nonce,
    required this.hosts,
    required this.manifest,
    required this.viewportHeight,
    required this.messageFloor,
    required this.lastFloor,
  });

  /// The full HTML document.
  String build() {
    final hosts = {...this.hosts, ...manifest.hosts}.toList()..sort();
    final config = {
      'nonce': nonce,
      'base': origin.base,
      'hosts': hosts,
      'viewportHeight': viewportHeight,
      'messageFloor': messageFloor,
      'lastFloor': lastFloor,
    };
    final body =
        rewriteServedHtml(source, origin: origin, hosts: hosts.toSet());
    final libraries = StringBuffer();
    for (final library in manifest.preloads) {
      if (library.type == WebLibraryType.asset) continue;
      final url = _attr(origin.libraryUrl(library.file));
      libraries.writeln(switch (library.type) {
        WebLibraryType.style => '<link rel="stylesheet" href="$url">',
        WebLibraryType.module => '<script type="module" src="$url"></script>',
        WebLibraryType.script => '<script src="$url"></script>',
        WebLibraryType.asset => '',
      });
    }
    return '''<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="${_attr(webContentSecurityPolicy)}">
<script type="importmap">${_scriptJson(importMapFor(origin, hosts))}</script>
<style>
:root{--muse-vh:${_px(viewportHeight / 100)}px}
*,*::before,*::after{box-sizing:border-box}
html,body{margin:0;padding:0;max-width:100%;overflow-x:hidden}
</style>
<script>window.__museConfig=${_scriptJson(config)};</script>
<script>$webBridgeScript</script>
$libraries</head>
<body>
$body
</body>
</html>
''';
  }
}

/// The policy put on every entry page. `'self'` is the card's own origin,
/// which is where Muse answers everything, remote resources included.
const webContentSecurityPolicy = "default-src 'self'; "
    "script-src 'self' 'unsafe-inline' 'unsafe-eval' blob: data:; "
    "style-src 'self' 'unsafe-inline' blob: data:; "
    "img-src 'self' blob: data:; "
    "font-src 'self' blob: data:; "
    "media-src 'self' blob: data:; "
    "connect-src 'self' blob: data:; "
    "frame-src 'self' blob: data:; "
    "worker-src 'self' blob:; "
    "object-src 'none'; "
    "base-uri 'self'; "
    "form-action 'none'";

/// The import map sending module imports from [hosts] to Muse.
Map<String, Object> importMapFor(WebOrigin origin, Iterable<String> hosts) => {
      'imports': {
        for (final host in hosts) ...{
          'https://$host/': '${origin.base}$webNetworkPrefix$host/',
          'http://$host/': '${origin.base}$webNetworkPrefix$host/',
        },
      },
    };

final _remoteUrl = RegExp(
  r'''(?:https?:)?//([A-Za-z0-9.-]+)(?::\d+)?(?=[/?#"'`\s)<>\\]|$)''',
  caseSensitive: false,
);

/// [text] with every http(s) or protocol-relative URL on one of [hosts]
/// pointed at Muse (`<origin>/~net/<host>…`). URLs on other hosts are left
/// alone: the policy and the closed network refuse them anyway, and text
/// such as SVG namespace URIs must stay as written.
String rewriteRemoteUrls(String text,
    {required WebOrigin origin, required Set<String> hosts}) {
  if (hosts.isEmpty || !text.contains('//')) return text;
  return text.replaceAllMapped(_remoteUrl, (m) {
    final host = m.group(1)!.toLowerCase();
    if (!hosts.contains(host)) return m.group(0)!;
    return '${origin.base}$webNetworkPrefix$host';
  });
}

final _vh = RegExp(r'(-?\d*\.?\d+)(?:d|s|l)?vh\b', caseSensitive: false);

/// CSS [text] with viewport-height units (`vh`, `dvh`, `svh`, `lvh`) turned
/// into multiples of `--muse-vh`.
String replaceViewportUnits(String text) => text.replaceAllMapped(_vh, (m) {
      final value = double.tryParse(m.group(1)!);
      if (value == null) return m.group(0)!;
      return 'calc(var(--muse-vh) * ${_px(value)})';
    });

final _styleBlock =
    RegExp(r'(<style\b[^>]*>)([\s\S]*?)(</style>)', caseSensitive: false);
final _styleAttr =
    RegExp(r'''(\sstyle\s*=\s*)("[^"]*"|'[^']*')''', caseSensitive: false);

/// An HTML text served to a page: remote URLs pointed at Muse, `vh` replaced
/// in `<style>` blocks and `style` attributes.
String rewriteServedHtml(String html,
    {required WebOrigin origin, required Set<String> hosts}) {
  var out = rewriteRemoteUrls(html, origin: origin, hosts: hosts);
  out = out.replaceAllMapped(_styleBlock,
      (m) => '${m.group(1)}${replaceViewportUnits(m.group(2)!)}${m.group(3)}');
  out = out.replaceAllMapped(
      _styleAttr, (m) => '${m.group(1)}${replaceViewportUnits(m.group(2)!)}');
  return out;
}

/// A text Muse serves to a page, by its content type: HTML as in
/// [rewriteServedHtml], CSS with `vh` replaced too, scripts and JSON with
/// URLs only; anything else unchanged.
String rewriteServedText(String text, String contentType,
    {required WebOrigin origin, required Set<String> hosts}) {
  final type = contentType.split(';').first.trim().toLowerCase();
  if (type == 'text/html') {
    return rewriteServedHtml(text, origin: origin, hosts: hosts);
  }
  if (type == 'text/css') {
    return replaceViewportUnits(
        rewriteRemoteUrls(text, origin: origin, hosts: hosts));
  }
  if (type.contains('javascript') ||
      type.contains('json') ||
      type == 'text/plain') {
    return rewriteRemoteUrls(text, origin: origin, hosts: hosts);
  }
  return text;
}

String _attr(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('"', '&quot;')
    .replaceAll('<', '&lt;');

/// JSON safe inside a `<script>` element.
String _scriptJson(Object value) => jsonEncode(value)
    .replaceAll('<', r'\u003c')
    .replaceAll('\u2028', r'\u2028')
    .replaceAll('\u2029', r'\u2029');

String _px(double value) {
  final rounded = (value * 10000).roundToDouble() / 10000;
  return rounded == rounded.roundToDouble()
      ? rounded.toInt().toString()
      : rounded.toString();
}

/// The bridge script, run first on every entry page. It reads
/// `window.__museConfig` (see [WebEntryPage.build]).
///
/// Messages go to Muse through `flutter_inappwebview.callHandler('muse', …)`;
/// those sent before the handler is ready wait in a queue.
const webBridgeScript = r'''
(function () {
  'use strict';
  var cfg = window.__museConfig || {};
  try { delete window.__museConfig; } catch (e) {}

  // ---- messages to Muse ----
  var queue = [];
  function deliver(text) {
    var b = window.flutter_inappwebview;
    if (b && typeof b.callHandler === 'function') { b.callHandler('muse', text); return true; }
    return false;
  }
  function send(type, payload) {
    var text = JSON.stringify({ v: 1, nonce: cfg.nonce, type: type, payload: payload || {} });
    if (!deliver(text)) queue.push(text);
  }
  window.addEventListener('flutterInAppWebViewPlatformReady', function () {
    while (queue.length && deliver(queue[0])) queue.shift();
  });

  // ---- network APIs that would bypass Muse ----
  ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCDataChannel', 'WebSocket',
   'EventSource', 'WebTransport'].forEach(function (name) {
    try { Object.defineProperty(window, name, { value: undefined, writable: false, configurable: false }); } catch (e) {}
  });
  try { navigator.sendBeacon = function () { return false; }; } catch (e) {}
  window.open = function () { return null; };

  // ---- remote URLs set from scripts go to Muse ----
  var hosts = {};
  (cfg.hosts || []).forEach(function (h) { hosts[h] = true; });
  var remote = /^\s*(?:https?:)?\/\/([A-Za-z0-9.-]+)(?::\d+)?([\/?#][\s\S]*)?$/i;
  function local(url) {
    if (typeof url !== 'string') return url;
    var m = remote.exec(url);
    if (!m) return url;
    var host = m[1].toLowerCase();
    if (!hosts[host]) return url;
    var rest = m[2] || '/';
    if (rest.charAt(0) !== '/') rest = '/' + rest;
    return cfg.base + '/~net/' + host + rest;
  }
  var vh = /(-?\d*\.?\d+)(?:d|s|l)?vh\b/gi;
  function css(text) {
    return String(text)
      .replace(/url\(\s*(['"]?)([^'")]+)\1\s*\)/g, function (all, q, u) {
        var l = local(u); return l === u ? all : 'url(' + q + l + q + ')';
      })
      .replace(vh, function (all, n) { return 'calc(var(--muse-vh) * ' + n + ')'; });
  }
  function srcset(text) {
    return String(text).split(',').map(function (part) {
      var bits = part.trim().split(/\s+/);
      bits[0] = local(bits[0]);
      return bits.join(' ');
    }).join(', ');
  }

  var nativeFetch = window.fetch;
  if (nativeFetch) {
    window.fetch = function (input, init) {
      if (typeof input === 'string') input = local(input);
      else if (input && typeof input.url === 'string' && local(input.url) !== input.url) {
        input = new Request(local(input.url), input);
      }
      return nativeFetch.call(this, input, init);
    };
  }
  var nativeOpen = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function (method, url) {
    var args = Array.prototype.slice.call(arguments);
    args[1] = local(String(url));
    return nativeOpen.apply(this, args);
  };

  function wrap(type, prop) {
    if (!type) return;
    var d = Object.getOwnPropertyDescriptor(type.prototype, prop);
    if (!d || !d.set) return;
    Object.defineProperty(type.prototype, prop, {
      configurable: true, enumerable: d.enumerable, get: d.get,
      set: function (v) { d.set.call(this, prop === 'srcset' ? srcset(v) : local(String(v))); }
    });
  }
  [[window.HTMLImageElement, 'src'], [window.HTMLImageElement, 'srcset'],
   [window.HTMLScriptElement, 'src'], [window.HTMLLinkElement, 'href'],
   [window.HTMLMediaElement, 'src'], [window.HTMLSourceElement, 'src'],
   [window.HTMLSourceElement, 'srcset'], [window.HTMLIFrameElement, 'src'],
   [window.HTMLVideoElement, 'poster']].forEach(function (p) { try { wrap(p[0], p[1]); } catch (e) {} });

  var nativeSet = Element.prototype.setAttribute;
  function fixed(name, value) {
    var n = String(name).toLowerCase();
    if (n === 'src' || n === 'href' || n === 'poster' || n === 'data') return local(String(value));
    if (n === 'srcset') return srcset(value);
    if (n === 'style') return css(value);
    return value;
  }
  Element.prototype.setAttribute = function (name, value) {
    return nativeSet.call(this, name, fixed(name, value));
  };

  // Markup inserted as HTML text (innerHTML, jQuery, templates) and styles
  // changed through element.style are fixed once they are in the document.
  var attrs = ['src', 'srcset', 'href', 'poster', 'data', 'style'];
  function fixElement(el) {
    if (!el || el.nodeType !== 1) return;
    attrs.forEach(function (a) {
      if (!el.hasAttribute(a)) return;
      var v = el.getAttribute(a), f = fixed(a, v);
      if (f !== v) nativeSet.call(el, a, f);
    });
    if (el.tagName === 'STYLE') {
      var t = el.textContent, ft = css(t);
      if (ft !== t) el.textContent = ft;
    }
  }
  function fixTree(node) {
    if (!node || node.nodeType !== 1) return;
    fixElement(node);
    var all = node.querySelectorAll ? node.querySelectorAll('[src],[srcset],[href],[poster],[data],[style],style') : [];
    for (var i = 0; i < all.length; i++) fixElement(all[i]);
  }
  new MutationObserver(function (records) {
    records.forEach(function (r) {
      if (r.type === 'attributes') fixElement(r.target);
      else for (var i = 0; i < r.addedNodes.length; i++) fixTree(r.addedNodes[i]);
    });
  }).observe(document.documentElement, { subtree: true, childList: true, attributes: true, attributeFilter: attrs });

  // ---- page height ----
  var lastHeight = -1, pending = false;
  function measure() {
    pending = false;
    var body = document.body;
    var h = Math.ceil(Math.max(document.documentElement.scrollHeight, body ? body.scrollHeight : 0));
    if (h !== lastHeight) { lastHeight = h; send('resize', { height: h }); }
  }
  function schedule() { if (!pending) { pending = true; requestAnimationFrame(measure); } }
  if (window.ResizeObserver) new ResizeObserver(schedule).observe(document.documentElement);
  window.addEventListener('load', schedule);

  // ---- errors, for the debug log ----
  window.addEventListener('error', function (e) {
    send('error', { text: String((e && e.message) || e) });
  });
  window.addEventListener('unhandledrejection', function (e) {
    send('error', { text: String(e && e.reason && (e.reason.message || e.reason)) });
  });

  // ---- messages from Muse ----
  window.__museReceive = function (message) {
    if (!message || typeof message !== 'object') return;
    if (message.type === 'viewport' && typeof message.height === 'number') {
      document.documentElement.style.setProperty('--muse-vh', (message.height / 100) + 'px');
    } else if (message.type === 'floors') {
      if (typeof message.messageFloor === 'number') cfg.messageFloor = message.messageFloor;
      if (typeof message.lastFloor === 'number') cfg.lastFloor = message.lastFloor;
    }
  };

  // ---- Tavern Helper functions supported in step 1 ----
  window.getCurrentMessageId = function () { return cfg.messageFloor; };
  window.getLastMessageId = function () { return cfg.lastFloor; };
  window.errorCatched = function (fn) {
    return function () {
      try {
        var result = fn.apply(this, arguments);
        if (result && typeof result.then === 'function') {
          return result.then(undefined, function (e) { send('error', { text: String(e && (e.message || e)) }); throw e; });
        }
        return result;
      } catch (e) {
        send('error', { text: String(e && (e.message || e)) });
        throw e;
      }
    };
  };

  send('ready');
})();
''';
