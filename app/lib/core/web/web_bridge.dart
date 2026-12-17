/// The messages a card's web page may send to Muse.
///
/// The page talks to Muse only through one handler; each message is a JSON
/// object `{"v": 1, "nonce": …, "type": …, "payload": {…}}`. The nonce is
/// made fresh for every page load and written into the page's bridge script;
/// a message without the right nonce, of an unknown type, too large or with
/// a bad payload is dropped. Step 1 (display) allows only the types below;
/// later steps add more, each with its own checks.
///
/// Pure Dart: no Flutter import.
library;

import 'dart:convert';
import 'dart:math';

/// The largest message accepted, in UTF-16 code units of its JSON text.
const maxWebBridgeMessage = 64 * 1024;

/// The tallest page height reported, in logical pixels.
const maxWebPageHeight = 100000.0;

/// The longest text kept from a page's error or log message.
const maxWebLogText = 2000;

/// A fresh nonce for one page load: 128 random bits as hex.
String newWebBridgeNonce([Random? random]) {
  final r = random ?? Random.secure();
  return List.generate(
      16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

/// A message from the page that passed the checks.
sealed class WebBridgeMessage {
  const WebBridgeMessage();
}

/// The bridge script is running.
class WebPageReady extends WebBridgeMessage {
  const WebPageReady();
  @override
  bool operator ==(Object other) => other is WebPageReady;
  @override
  int get hashCode => 0;
}

/// The page's content height changed.
class WebPageResized extends WebBridgeMessage {
  final double height;
  const WebPageResized(this.height);
  @override
  bool operator ==(Object other) =>
      other is WebPageResized && other.height == height;
  @override
  int get hashCode => height.hashCode;
  @override
  String toString() => 'WebPageResized($height)';
}

/// An uncaught error or a log line from the page, for the debug log only.
class WebPageLog extends WebBridgeMessage {
  final bool error;
  final String text;
  const WebPageLog(this.text, {this.error = false});
  @override
  bool operator ==(Object other) =>
      other is WebPageLog && other.text == text && other.error == error;
  @override
  int get hashCode => Object.hash(text, error);
  @override
  String toString() => 'WebPageLog(${error ? 'error: ' : ''}$text)';
}

/// Checks one raw message from the page sent with [nonce]; null when it
/// must be dropped.
WebBridgeMessage? parseWebBridgeMessage(Object? raw, {required String nonce}) {
  if (raw is! String || raw.length > maxWebBridgeMessage) return null;
  final Object? json;
  try {
    json = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (json is! Map || json['v'] != 1 || json['nonce'] != nonce) return null;
  final payload = json['payload'] ?? const <String, Object?>{};
  if (payload is! Map) return null;
  switch (json['type']) {
    case 'ready':
      return const WebPageReady();
    case 'resize':
      final height = payload['height'];
      if (height is! num || !height.isFinite || height < 0) return null;
      return WebPageResized(min(height.toDouble(), maxWebPageHeight));
    case 'log' || 'error':
      final text = payload['text'];
      if (text is! String) return null;
      return WebPageLog(
        text.length > maxWebLogText ? text.substring(0, maxWebLogText) : text,
        error: json['type'] == 'error',
      );
  }
  return null;
}
