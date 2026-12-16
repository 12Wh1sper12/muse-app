/// A card's web mode: its switches, whether it is a front-end card, and which
/// network hosts it names.
///
/// The switches live in the card JSON under `extensions.muse.web`, next to
/// the multi-character mark (see `multi_character.dart`), so they follow card
/// revisions, copies into works and backups without a schema change:
///
/// ```text
/// extensions.muse.web.enabled      bool  run the card's web pages
/// extensions.muse.web.network      bool  "允许联网资源": Muse fetches for it
/// extensions.muse.web.hosts        [String]  hosts the player confirmed
/// extensions.muse.web.interactive  bool  pages may send and generate (step 3)
/// ```
///
/// Everything is off until the player turns it on, card by card.
///
/// Pure Dart: no Flutter import.
library;

import '../regex.dart';
import 'web_block.dart';

const _museExtension = 'muse';
const _webKey = 'web';

/// The web mode switches of one card.
class WebCardSettings {
  /// Run the card's web pages instead of showing them as code.
  final bool enabled;

  /// Let Muse fetch the card's remote resources (pages, scripts, images) from
  /// [hosts]. The web view itself never reaches the network.
  final bool network;

  /// Hosts the player confirmed when turning [network] on, lower case.
  final List<String> hosts;

  /// Let pages send messages and start generations (step 3).
  final bool interactive;

  const WebCardSettings({
    this.enabled = false,
    this.network = false,
    this.hosts = const [],
    this.interactive = false,
  });

  static const off = WebCardSettings();

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'network': network,
        'hosts': hosts,
        'interactive': interactive,
      };

  WebCardSettings copyWith({
    bool? enabled,
    bool? network,
    List<String>? hosts,
    bool? interactive,
  }) =>
      WebCardSettings(
        enabled: enabled ?? this.enabled,
        network: network ?? this.network,
        hosts: hosts ?? this.hosts,
        interactive: interactive ?? this.interactive,
      );

  @override
  bool operator ==(Object other) =>
      other is WebCardSettings &&
      other.enabled == enabled &&
      other.network == network &&
      other.interactive == interactive &&
      other.hosts.length == hosts.length &&
      Iterable.generate(hosts.length).every((i) => other.hosts[i] == hosts[i]);

  @override
  int get hashCode =>
      Object.hash(enabled, network, interactive, Object.hashAll(hosts));

  @override
  String toString() => 'WebCardSettings(${toJson()})';
}

/// The switches saved in [card]; all off when none are saved. Values of the
/// wrong type count as off, and hosts that are not host names are dropped.
WebCardSettings readWebCardSettings(Map<String, dynamic> card) {
  final extensions = card['extensions'];
  if (extensions is! Map) return WebCardSettings.off;
  final muse = extensions[_museExtension];
  if (muse is! Map) return WebCardSettings.off;
  final web = muse[_webKey];
  if (web is! Map) return WebCardSettings.off;
  final hosts = web['hosts'];
  return WebCardSettings(
    enabled: web['enabled'] == true,
    network: web['network'] == true,
    hosts: [
      if (hosts is List)
        for (final h in hosts)
          if (h is String && normalizeWebHost(h) != null) normalizeWebHost(h)!,
    ],
    interactive: web['interactive'] == true,
  );
}

/// The patch that saves [settings], for `patchCard` / `updateCard`. Other keys
/// under `extensions` and `extensions.muse` stay as they are.
Map<String, dynamic> webCardSettingsPatch(WebCardSettings settings) => {
      'extensions': {
        _museExtension: {_webKey: settings.toJson()},
      },
    };

/// A copy of [card] with [settings] saved; [card] is not changed.
Map<String, dynamic> withWebCardSettings(
    Map<String, dynamic> card, WebCardSettings settings) {
  final out = Map<String, dynamic>.from(card);
  final extensions = out['extensions'] is Map
      ? Map<String, dynamic>.from(out['extensions'] as Map)
      : <String, dynamic>{};
  final muse = extensions[_museExtension] is Map
      ? Map<String, dynamic>.from(extensions[_museExtension] as Map)
      : <String, dynamic>{};
  muse[_webKey] = settings.toJson();
  extensions[_museExtension] = muse;
  out['extensions'] = extensions;
  return out;
}

/// The Tavern Helper scripts a card carries, in either of the shapes
/// SillyTavern exports: `extensions.tavern_helper.scripts` (or the older
/// list of `[key, value]` pairs) and the older `extensions.TavernHelper_scripts`.
List<Map<String, dynamic>> cardHelperScripts(Map<String, dynamic> card) {
  final extensions = card['extensions'];
  if (extensions is! Map) return const [];
  final out = <Map<String, dynamic>>[];
  void addAll(Object? list) {
    if (list is! List) return;
    for (final item in list) {
      if (item is Map) out.add(Map<String, dynamic>.from(item));
    }
  }

  final helper = extensions['tavern_helper'];
  if (helper is Map) {
    addAll(helper['scripts']);
  } else if (helper is List) {
    for (final pair in helper) {
      if (pair is List && pair.length == 2 && pair[0] == 'scripts') {
        addAll(pair[1]);
      }
    }
  }
  addAll(extensions['TavernHelper_scripts']);
  return out;
}

/// What the import page and the character page say about a card's web side.
class WebCardSignals {
  /// Display-only regex scripts whose replacement is a web page.
  final int pageScripts;

  /// Tavern Helper scripts the card carries.
  final int helperScripts;

  /// Hosts the card names, for "允许联网资源"; see [cardResourceHosts].
  final List<String> hosts;

  const WebCardSignals({
    required this.pageScripts,
    required this.helperScripts,
    required this.hosts,
  });

  /// Whether this is a front-end card: it shows web pages or runs scripts.
  bool get isFrontEnd => pageScripts > 0 || helperScripts > 0;

  /// Whether its pages need resources from the network.
  bool get usesNetwork => hosts.isNotEmpty;
}

final _scriptTag = RegExp(r'<script[\s>]', caseSensitive: false);

/// Reads [card] for its web side. Pure text checks: no script runs.
WebCardSignals readWebCardSignals(Map<String, dynamic> card) {
  var pages = 0;
  for (final script in cardRegexScripts(card)) {
    if (!regexLayersOf(script).contains(RegexLayer.display)) continue;
    final replacement = script['replaceString'] ??
        script['replaceRegex'] ??
        script['replace'] ??
        script['replacement'];
    if (replacement is! String) continue;
    if (isWebPageSource(replacement) || _scriptTag.hasMatch(replacement)) {
      pages++;
    }
  }
  return WebCardSignals(
    pageScripts: pages,
    helperScripts: cardHelperScripts(card).length,
    hosts: cardResourceHosts(card),
  );
}

final _url =
    RegExp(r'''(?:https?:)?//([A-Za-z0-9.-]+)(?::\d+)?(?=[/"'`\s)?#<>]|$)''');
final _ipv4 = RegExp(r'^\d{1,3}(?:\.\d{1,3}){3}$');

/// Hosts that are never fetched: the local machine, names that cannot be on
/// the internet, and XML namespace URIs, which name a format and are not
/// loaded.
const _neverFetched = {'www.w3.org', 'w3.org'};

/// [host] in lower case without a trailing dot, or null when it is not a
/// public host name Muse may fetch from: an IP address, `localhost`, a name
/// without a dot, or a reserved name such as `example.com` or `*.local`.
String? normalizeWebHost(String host) {
  var h = host.trim().toLowerCase();
  while (h.endsWith('.')) {
    h = h.substring(0, h.length - 1);
  }
  if (h.isEmpty || h.length > 253 || !h.contains('.')) return null;
  if (_ipv4.hasMatch(h)) return null;
  if (!RegExp(
          r'^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+$')
      .hasMatch(h)) {
    return null;
  }
  final tld = h.substring(h.lastIndexOf('.') + 1);
  if (const {
    'local',
    'localhost',
    'internal',
    'test',
    'invalid',
    'example',
    'lan',
    'home'
  }.contains(tld)) {
    return null;
  }
  if (h == 'example.com' ||
      h.endsWith('.example.com') ||
      h == 'example.org' ||
      h.endsWith('.example.org') ||
      h == 'example.net' ||
      h.endsWith('.example.net')) {
    return null;
  }
  if (_neverFetched.contains(h)) return null;
  return h;
}

/// The hosts named anywhere in [card] (regex scripts, Tavern Helper scripts,
/// greetings, its lorebook…), sorted. This is the list shown to the player
/// when they turn on "允许联网资源", and the most Muse fetches from for it.
List<String> cardResourceHosts(Map<String, dynamic> card) {
  final hosts = <String>{};
  void visit(Object? value) {
    if (value is String) {
      if (!value.contains('//')) return;
      for (final m in _url.allMatches(value)) {
        final host = normalizeWebHost(m.group(1)!);
        if (host != null) hosts.add(host);
      }
    } else if (value is Map) {
      value.values.forEach(visit);
    } else if (value is List) {
      value.forEach(visit);
    }
  }

  visit(card);
  return hosts.toList()..sort();
}
