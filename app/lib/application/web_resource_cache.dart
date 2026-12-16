/// Remote resources Muse fetches for a card's web pages ("允许联网资源"),
/// kept per card on disk.
///
/// - Only GET over https, only to the hosts the caller allows; a redirect is
///   followed only when it stays on an allowed host.
/// - The first copy fetched is kept and used from then on: nothing updates on
///   its own. [checkUpdates] fetches again and reports what changed; the new
///   copies are used only after [applyUpdates].
/// - The cache is not part of backups; after a restore pages fetch again.
///
/// Files: `<root>/<card label>/index.json` (url → entry) and
/// `<root>/<card label>/<sha256>` (bodies, by content hash).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:http/http.dart' as http;

/// The largest body kept for one URL.
const maxWebResourceBytes = 16 * 1024 * 1024;

/// How long one fetch may take.
const webResourceTimeout = Duration(seconds: 30);

const _maxRedirects = 5;

/// One cached copy.
class WebCachedResource {
  final Uri url;
  final String contentType;
  final String hash;
  final int size;
  final DateTime fetchedAt;
  final Uint8List bytes;

  const WebCachedResource({
    required this.url,
    required this.contentType,
    required this.hash,
    required this.size,
    required this.fetchedAt,
    required this.bytes,
  });
}

/// Why a fetch gave nothing.
enum WebFetchFailure { notAllowed, status, tooLarge, network, timeout }

class WebFetchException implements Exception {
  final WebFetchFailure reason;
  final String detail;
  const WebFetchException(this.reason, [this.detail = '']);
  @override
  String toString() =>
      'WebFetchException(${reason.name}${detail.isEmpty ? '' : ': $detail'})';
}

/// What [WebResourceCache.checkUpdates] found for one URL.
enum WebUpdateState { unchanged, changed, failed }

class WebResourceUpdate {
  final Uri url;
  final WebUpdateState state;
  final WebFetchFailure? failure;
  const WebResourceUpdate(this.url, this.state, {this.failure});
}

class _Entry {
  final String contentType;
  final String hash;
  final int size;
  final DateTime fetchedAt;

  /// A newer copy found by [WebResourceCache.checkUpdates], not yet in use.
  final String? pendingHash;
  final String? pendingType;
  final int? pendingSize;

  const _Entry(this.contentType, this.hash, this.size, this.fetchedAt,
      {this.pendingHash, this.pendingType, this.pendingSize});

  Map<String, Object?> toJson() => {
        'type': contentType,
        'hash': hash,
        'size': size,
        'at': fetchedAt.toUtc().toIso8601String(),
        if (pendingHash != null) 'pendingHash': pendingHash,
        if (pendingType != null) 'pendingType': pendingType,
        if (pendingSize != null) 'pendingSize': pendingSize,
      };

  static _Entry? fromJson(Object? json) {
    if (json is! Map) return null;
    final type = json['type'], hash = json['hash'], size = json['size'];
    final at = DateTime.tryParse('${json['at']}');
    if (type is! String || hash is! String || size is! int || at == null) {
      return null;
    }
    if (!_hashShape.hasMatch(hash)) return null;
    final pending = json['pendingHash'];
    return _Entry(type, hash, size, at,
        pendingHash:
            pending is String && _hashShape.hasMatch(pending) ? pending : null,
        pendingType: json['pendingType'] as String?,
        pendingSize: json['pendingSize'] as int?);
  }
}

final _hashShape = RegExp(r'^[0-9a-f]{64}$');

/// The cache of one card.
class WebResourceCache {
  /// The card's folder (`<root>/<label>`).
  final Directory dir;

  /// Whether a URL may be fetched (the card's network switch and hosts).
  final bool Function(Uri url) allow;

  final http.Client Function() _client;
  final DateTime Function() _now;

  Map<String, _Entry>? _index;
  final _inflight = <String, Future<WebCachedResource>>{};
  Future<void> _writing = Future.value();

  WebResourceCache({
    required this.dir,
    required this.allow,
    http.Client Function()? client,
    DateTime Function()? now,
  })  : _client = client ?? http.Client.new,
        _now = now ?? DateTime.now;

  /// The cache of the card whose origin label is [label], under [root].
  factory WebResourceCache.forCard(Directory root, String label,
      {required bool Function(Uri url) allow, http.Client Function()? client}) {
    if (!RegExp(r'^[a-z0-9]+$').hasMatch(label)) {
      throw ArgumentError.value(label, 'label');
    }
    return WebResourceCache(
        dir: Directory('${root.path}/$label'), allow: allow, client: client);
  }

  /// The URLs kept, sorted.
  Future<List<Uri>> urls() async =>
      ((await _load()).keys.map(Uri.parse).toList())
        ..sort((a, b) => '$a'.compareTo('$b'));

  /// The URLs with a newer copy waiting for [applyUpdates].
  Future<List<Uri>> pendingUpdates() async => [
        for (final MapEntry(:key, :value) in (await _load()).entries)
          if (value.pendingHash != null) Uri.parse(key),
      ];

  /// The kept copy of [url], or null.
  Future<WebCachedResource?> cached(Uri url) async {
    final key = _key(url);
    final entry = (await _load())[key];
    if (entry == null) return null;
    final file = File('${dir.path}/${entry.hash}');
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    return WebCachedResource(
      url: url,
      contentType: entry.contentType,
      hash: entry.hash,
      size: entry.size,
      fetchedAt: entry.fetchedAt,
      bytes: bytes,
    );
  }

  /// The kept copy of [url]; fetched and kept the first time. Throws
  /// [WebFetchException] when it cannot be had.
  Future<WebCachedResource> get(Uri url) async {
    final hit = await cached(url);
    if (hit != null) return hit;
    final key = _key(url);
    return _inflight[key] ??= () async {
      try {
        final fetched = await _fetch(url);
        final hash = sha256.convert(fetched.bytes).toString();
        final at = _now();
        await _store(key, hash, fetched.bytes,
            (_) => _Entry(fetched.contentType, hash, fetched.bytes.length, at));
        return WebCachedResource(
          url: url,
          contentType: fetched.contentType,
          hash: hash,
          size: fetched.bytes.length,
          fetchedAt: at,
          bytes: fetched.bytes,
        );
      } finally {
        unawaited(Future(() {
          _inflight.remove(key);
        }));
      }
    }();
  }

  /// Fetches every kept URL again and notes which changed. Nothing in use
  /// changes until [applyUpdates].
  Future<List<WebResourceUpdate>> checkUpdates() async {
    final out = <WebResourceUpdate>[];
    for (final url in await urls()) {
      final key = _key(url);
      try {
        final fetched = await _fetch(url);
        final hash = sha256.convert(fetched.bytes).toString();
        final current = (await _load())[key];
        if (current == null) continue;
        if (hash == current.hash) {
          await _store(
              key,
              null,
              null,
              (old) =>
                  _Entry(old!.contentType, old.hash, old.size, old.fetchedAt));
          out.add(WebResourceUpdate(url, WebUpdateState.unchanged));
        } else {
          await _store(
              key,
              hash,
              fetched.bytes,
              (old) => _Entry(
                  old!.contentType, old.hash, old.size, old.fetchedAt,
                  pendingHash: hash,
                  pendingType: fetched.contentType,
                  pendingSize: fetched.bytes.length));
          out.add(WebResourceUpdate(url, WebUpdateState.changed));
        }
      } on WebFetchException catch (e) {
        out.add(
            WebResourceUpdate(url, WebUpdateState.failed, failure: e.reason));
      }
    }
    return out;
  }

  /// Puts the copies [checkUpdates] found into use.
  Future<int> applyUpdates() async {
    var count = 0;
    for (final url in await pendingUpdates()) {
      await _store(_key(url), null, null, (old) {
        count++;
        return _Entry(old!.pendingType ?? old.contentType, old.pendingHash!,
            old.pendingSize ?? old.size, _now());
      });
    }
    await _sweep();
    return count;
  }

  /// Drops the newer copies [checkUpdates] found.
  Future<void> discardUpdates() async {
    for (final url in await pendingUpdates()) {
      await _store(_key(url), null, null,
          (old) => _Entry(old!.contentType, old.hash, old.size, old.fetchedAt));
    }
    await _sweep();
  }

  /// Deletes the card's whole cache.
  Future<void> clear() async {
    _index = {};
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// The bytes kept on disk.
  Future<int> size() async {
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final f in dir.list()) {
      if (f is File) total += await f.length();
    }
    return total;
  }

  // ---- fetching ----

  Future<({String contentType, Uint8List bytes})> _fetch(Uri url) async {
    final client = _client();
    try {
      var current = url;
      for (var hop = 0; hop <= _maxRedirects; hop++) {
        if (current.scheme != 'https' || !allow(current)) {
          throw WebFetchException(WebFetchFailure.notAllowed, current.host);
        }
        final request = http.Request('GET', current)
          ..followRedirects = false
          ..headers['accept'] = '*/*';
        final response = await client.send(request).timeout(webResourceTimeout);
        if (response.isRedirect ||
            const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          final location = response.headers['location'];
          await response.stream.drain<void>();
          if (location == null) {
            throw const WebFetchException(WebFetchFailure.status, 'redirect');
          }
          current = current.resolve(location);
          continue;
        }
        if (response.statusCode != 200) {
          await response.stream.drain<void>();
          throw WebFetchException(
              WebFetchFailure.status, '${response.statusCode}');
        }
        final declared = response.contentLength;
        if (declared != null && declared > maxWebResourceBytes) {
          throw const WebFetchException(WebFetchFailure.tooLarge);
        }
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response.stream.timeout(webResourceTimeout)) {
          builder.add(chunk);
          if (builder.length > maxWebResourceBytes) {
            throw const WebFetchException(WebFetchFailure.tooLarge);
          }
        }
        return (
          contentType:
              _contentTypeOf(current, response.headers['content-type']),
          bytes: builder.takeBytes(),
        );
      }
      throw const WebFetchException(
          WebFetchFailure.status, 'too many redirects');
    } on WebFetchException {
      rethrow;
    } on TimeoutException {
      throw const WebFetchException(WebFetchFailure.timeout);
    } catch (e) {
      throw WebFetchException(WebFetchFailure.network, '$e');
    } finally {
      client.close();
    }
  }

  // ---- storage ----

  String _key(Uri url) => url.removeFragment().toString();

  Future<Map<String, _Entry>> _load() async {
    if (_index != null) return _index!;
    final file = File('${dir.path}/index.json');
    final out = <String, _Entry>{};
    try {
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        if (json is Map) {
          for (final MapEntry(:key, :value) in json.entries) {
            final entry = _Entry.fromJson(value);
            if (key is String && entry != null) out[key] = entry;
          }
        }
      }
    } on FormatException {
      // A broken index starts over; bodies are swept on the next change.
    }
    return _index = out;
  }

  Future<void> _store(String key, String? hash, Uint8List? bytes,
      _Entry Function(_Entry? old) update) {
    final done = _writing.then((_) async {
      final index = await _load();
      await dir.create(recursive: true);
      if (hash != null && bytes != null) {
        final body = File('${dir.path}/$hash');
        if (!await body.exists()) {
          final tmp = File('${dir.path}/$hash.tmp');
          await tmp.writeAsBytes(bytes, flush: true);
          await tmp.rename(body.path);
        }
      }
      index[key] = update(index[key]);
      final tmp = File('${dir.path}/index.json.tmp');
      await tmp.writeAsString(
          jsonEncode({
            for (final MapEntry(:key, :value) in index.entries)
              key: value.toJson(),
          }),
          flush: true);
      await tmp.rename('${dir.path}/index.json');
    });
    _writing = done.catchError((_) {});
    return done;
  }

  /// Deletes bodies no entry uses.
  Future<void> _sweep() async {
    await _writing;
    if (!await dir.exists()) return;
    final index = await _load();
    final used = {
      for (final e in index.values) ...[
        e.hash,
        if (e.pendingHash != null) e.pendingHash!
      ],
    };
    await for (final f in dir.list()) {
      if (f is! File) continue;
      final name = f.uri.pathSegments.last;
      if (_hashShape.hasMatch(name) && !used.contains(name)) await f.delete();
    }
  }
}

const _typesByExtension = {
  'html': 'text/html',
  'htm': 'text/html',
  'css': 'text/css',
  'js': 'text/javascript',
  'mjs': 'text/javascript',
  'json': 'application/json',
  'svg': 'image/svg+xml',
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'avif': 'image/avif',
  'woff2': 'font/woff2',
  'woff': 'font/woff',
  'ttf': 'font/ttf',
  'otf': 'font/otf',
  'mp3': 'audio/mpeg',
  'ogg': 'audio/ogg',
  'wav': 'audio/wav',
  'mp4': 'video/mp4',
  'webm': 'video/webm',
};

/// The response's content type without parameters, or one guessed from the
/// URL's extension when the server gave none or a generic one (GitHub raw
/// files come as `text/plain`, which a browser will not run as a script).
String _contentTypeOf(Uri url, String? header) {
  final declared = header?.split(';').first.trim().toLowerCase() ?? '';
  final path = url.path;
  final dot = path.lastIndexOf('.');
  final guessed =
      dot < 0 ? null : _typesByExtension[path.substring(dot + 1).toLowerCase()];
  if (declared.isEmpty ||
      declared == 'application/octet-stream' ||
      declared == 'text/plain') {
    return guessed ??
        (declared.isEmpty ? 'application/octet-stream' : declared);
  }
  return declared;
}
