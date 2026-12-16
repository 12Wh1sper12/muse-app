/// The library copies bundled with Muse for web pages.
///
/// Front-end cards expect jQuery, lodash, zod, Vue and friends to be there
/// already (Tavern Helper preloads them), and many import more from public
/// CDNs. Muse ships copies of the common ones; a request for a URL a manifest
/// entry covers is answered from the copy and never fetched, whether or not
/// the card may use the network.
///
/// The manifest is a JSON asset (`assets/web_libs/manifest.json`):
///
/// ```json
/// {"hostAliases": {"testingcf.jsdelivr.net": "cdn.jsdelivr.net"},
///  "libraries": [{
///   "id": "jquery", "version": "3.7.1", "license": "MIT",
///   "file": "jquery.min.js", "type": "script", "preload": true,
///   "global": "$",
///   "urls": ["https://testingcf.jsdelivr.net/npm/jquery", ...]
/// }]}
/// ```
///
/// A `urls` item covers the URL itself and, after dropping a version tag
/// (`@3`, `@3.7.1`, `@latest`), anything below it. A host in `hostAliases`
/// (a CDN's mirror) is matched as the host it stands for.
///
/// The files are built by `app/tool/web_libs/build.mjs`; each entry names its
/// license text under `assets/web_libs/licenses/`.
///
/// Pure Dart: no Flutter import.
library;

/// What kind of file a library is, for the entry page and the response type.
/// `asset` is a file a library loads itself (fonts, images).
enum WebLibraryType { script, module, style, asset }

class WebLibrary {
  final String id;
  final String version;
  final String license;

  /// The file name under `assets/web_libs/`.
  final String file;
  final WebLibraryType type;

  /// Put on every entry page before the card's own code (scripts and styles
  /// Tavern Helper preloads); otherwise served only when asked for.
  final bool preload;

  /// The global the library sets, for the record (`$`, `_`, `Vue`…).
  final String? global;

  /// The URLs this copy answers, without version tags.
  final List<String> urls;

  /// The license text, relative to `assets/web_libs/`.
  final String? licenseFile;

  const WebLibrary({
    required this.id,
    required this.version,
    required this.license,
    required this.file,
    required this.type,
    this.preload = false,
    this.global,
    this.urls = const [],
    this.licenseFile,
  });

  String get contentType => switch (type) {
        WebLibraryType.style => 'text/css',
        WebLibraryType.script || WebLibraryType.module => 'text/javascript',
        WebLibraryType.asset => _assetTypes[_extension(file)] ??
            'application/octet-stream',
      };
}

const _assetTypes = {
  'woff2': 'font/woff2',
  'woff': 'font/woff',
  'ttf': 'font/ttf',
  'otf': 'font/otf',
  'png': 'image/png',
  'gif': 'image/gif',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'svg': 'image/svg+xml',
  'webp': 'image/webp',
  'css': 'text/css',
  'js': 'text/javascript',
  'json': 'application/json',
};

String _extension(String file) {
  final dot = file.lastIndexOf('.');
  return dot < 0 ? '' : file.substring(dot + 1).toLowerCase();
}

class WebLibraryManifest {
  final List<WebLibrary> libraries;

  /// Mirror host → the host the manifest's URLs use.
  final Map<String, String> hostAliases;

  const WebLibraryManifest(this.libraries, {this.hostAliases = const {}});

  static const empty = WebLibraryManifest([]);

  /// Reads the manifest JSON. Entries without an id, a file or a known type
  /// are skipped, as are file names that leave the library folder.
  factory WebLibraryManifest.fromJson(Object? json) {
    final list = json is Map ? json['libraries'] : null;
    if (list is! List) return empty;
    final out = <WebLibrary>[];
    for (final item in list) {
      if (item is! Map) continue;
      final id = item['id'];
      final file = item['file'];
      final type = WebLibraryType.values
          .where((t) => t.name == item['type'])
          .firstOrNull;
      if (id is! String || id.isEmpty || file is! String || type == null) {
        continue;
      }
      if (!_safeFile.hasMatch(file)) continue;
      final urls = item['urls'];
      final licenseFile = item['licenseFile'];
      out.add(WebLibrary(
        id: id,
        version: item['version'] is String ? item['version'] as String : '',
        license: item['license'] is String ? item['license'] as String : '',
        file: file,
        type: type,
        preload: item['preload'] == true,
        global: item['global'] is String ? item['global'] as String : null,
        urls: [
          if (urls is List)
            for (final u in urls)
              if (u is String && u.isNotEmpty) _withoutVersions(_trimSlash(u)),
        ],
        licenseFile: licenseFile is String ? licenseFile : null,
      ));
    }
    final aliases = (json as Map)['hostAliases'];
    return WebLibraryManifest(out, hostAliases: {
      if (aliases is Map)
        for (final MapEntry(:key, :value) in aliases.entries)
          if (key is String && value is String)
            key.toLowerCase(): value.toLowerCase(),
    });
  }

  Iterable<WebLibrary> get preloads => libraries.where((l) => l.preload);

  WebLibrary? byFile(String file) =>
      libraries.where((l) => l.file == file).firstOrNull;

  /// The copy that answers [url], if any. The scheme is ignored (http,
  /// https and protocol-relative are the same); the longest match wins.
  WebLibrary? match(String url) {
    var key = _withoutVersions(_trimSlash(_schemeless(url.split('#').first)));
    final slash = key.indexOf('/');
    final host = slash < 0 ? key : key.substring(0, slash);
    final alias = hostAliases[host];
    if (alias != null) key = '$alias${key.substring(host.length)}';
    WebLibrary? best;
    var bestLength = -1;
    for (final library in libraries) {
      for (final u in library.urls) {
        final pattern = _schemeless(u);
        final hit = key == pattern ||
            key.startsWith('$pattern/') ||
            key.startsWith('$pattern?');
        if (hit && pattern.length > bestLength) {
          best = library;
          bestLength = pattern.length;
        }
      }
    }
    return best;
  }

  /// The hosts the manifest's URLs are on, mirrors included.
  Set<String> get hosts => {
        ...hostAliases.keys,
        for (final library in libraries)
          for (final u in library.urls)
            if (Uri.tryParse(u.startsWith('//') ? 'https:$u' : u)?.host
                case final host? when host.isNotEmpty)
              host.toLowerCase(),
      };
}

final _safeFile = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');
final _version = RegExp(r'@(?:latest|next|beta|[\^~]?v?\d[\w.+-]*)(?=/|\?|$)');

String _schemeless(String url) => url
    .replaceFirst(RegExp(r'^(?:https?:)?//', caseSensitive: false), '')
    .toLowerCase();

String _trimSlash(String url) =>
    url.endsWith('/') ? url.substring(0, url.length - 1) : url;

String _withoutVersions(String url) => url.replaceAll(_version, '');
