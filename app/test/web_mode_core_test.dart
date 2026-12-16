// Web mode, step 1a: the pure Dart side (web blocks, card switches and
// signals, origins, library manifest, request rules, bridge, entry page).
// Test data is written for these tests, not copied from cards.
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/narrative_parser.dart';
import 'package:muse_app/core/regex.dart';
import 'package:muse_app/core/web/web_block.dart';
import 'package:muse_app/core/web/web_bridge.dart';
import 'package:muse_app/core/web/web_card.dart';
import 'package:muse_app/core/web/web_document.dart';
import 'package:muse_app/core/web/web_library.dart';
import 'package:muse_app/core/web/web_origin.dart';
import 'package:muse_app/core/web/web_resources.dart';

const _page = '<!DOCTYPE html>\n<html><head><title>t</title></head>'
    '<body><div id="app"></div></body></html>';

final _manifest = WebLibraryManifest.fromJson({
  'libraries': [
    {
      'id': 'jquery',
      'version': '3.7.1',
      'license': 'MIT',
      'file': 'jquery.min.js',
      'type': 'script',
      'preload': true,
      'global': 'jQuery',
      'urls': [
        'https://cdn.jsdelivr.net/npm/jquery',
        'https://code.jquery.com/jquery-3.7.1.min.js',
      ],
    },
    {
      'id': 'vue',
      'file': 'vue.esm.js',
      'type': 'module',
      'urls': ['https://cdn.jsdelivr.net/npm/vue'],
    },
    {
      'id': 'vue-runtime',
      'file': 'vue.runtime.esm.js',
      'type': 'module',
      'urls': [
        'https://cdn.jsdelivr.net/npm/vue/dist/vue.runtime.esm-browser.js'
      ],
    },
    {'id': 'bad', 'file': '../etc/passwd', 'type': 'script', 'urls': []},
    {'id': 'untyped', 'file': 'x.js', 'urls': []},
    'junk',
  ],
});

void main() {
  group('web blocks', () {
    test('isWebPageSource needs a document tag', () {
      expect(isWebPageSource(_page), isTrue);
      expect(isWebPageSource('<head><style></style></head>'), isTrue);
      expect(isWebPageSource('<BODY>x</BODY>'), isTrue);
      expect(isWebPageSource('<div>状态栏</div>'), isFalse);
      expect(isWebPageSource('<header>x</header><bodyguard>'), isFalse);
      expect(isWebPageSource('const html = 1;'), isFalse);
    });

    test('a closed fence holding a page is a web block', () {
      final r = narrativeParser.parse('开场。\n\n```html\n$_page\n```\n\n结尾。');
      final web = r.blocks.where((b) => b.kind == BlockKind.web).toList();
      expect(web, hasLength(1));
      expect(web.single.source, _page);
      expect(web.single.codeText, _page);
      expect(r.blocks.first.kind, BlockKind.paragraph);
      expect(r.blocks.last.kind, BlockKind.paragraph);
    });

    test('an unclosed fence (still streaming) stays a code block', () {
      final r = narrativeParser.parse('```html\n<html><body>半截');
      expect(r.blocks.single.kind, BlockKind.codeBlock);
      expect(r.blocks.single.source, '');
    });

    test('HTML that is not a document stays a code block', () {
      final r = narrativeParser.parse('```html\n<div>状态</div>\n```');
      expect(r.blocks.single.kind, BlockKind.codeBlock);
    });
  });

  group('display regex limits', () {
    final big = '<!DOCTYPE html><body>${'x' * 100000}</body>';
    final script = {
      'scriptName': 'page',
      'findRegex': '/<page>/',
      'replaceString': big,
      'placement': [2],
      'markdownOnly': true,
    };
    final saved = {...script}..remove('markdownOnly');

    test('display-only runs take a page-sized replacement', () {
      final out = applyRegexScripts('<page>', [script],
          placement: 'ai_output', layers: const {RegexLayer.display});
      expect(out, big);
    });

    test('the saved and prompt layers keep the tight limit', () {
      expect(
          applyRegexScripts('<page>', [saved],
              placement: 'ai_output', layers: const {RegexLayer.saved}),
          '<page>');
      expect(
          applyRegexScripts('<page>', [script],
              placement: 'ai_output',
              layers: const {RegexLayer.display, RegexLayer.prompt}),
          '<page>');
    });
  });

  group('card switches', () {
    test('a card without the switch is off', () {
      expect(readWebCardSettings({}), WebCardSettings.off);
      expect(readWebCardSettings({'extensions': 'x'}), WebCardSettings.off);
    });

    test('write then read keeps the switch and the rest of the card', () {
      const on = WebCardSettings(
          enabled: true,
          network: true,
          hosts: ['files.catbox.moe'],
          interactive: false);
      final card = {
        'name': 'A',
        'extensions': {
          'depth_prompt': {'depth': 4},
          'muse': {'roles': 1},
        },
      };
      final out = withWebCardSettings(card, on);
      expect(readWebCardSettings(out), on);
      final ext = out['extensions'] as Map;
      expect(ext['depth_prompt'], {'depth': 4});
      expect((ext['muse'] as Map)['roles'], 1);
      expect(card['extensions'], isNot(contains('web')));
      expect((card['extensions'] as Map)['muse'], {'roles': 1});
      expect(jsonDecode(jsonEncode(out)), isA<Map>());
    });
  });

  group('card signals', () {
    Map<String, dynamic> card(
            {List<Object?> regex = const [], Object? helper}) =>
        {
          'name': 'A',
          'first_mes':
              '见 https://files.catbox.moe/a.png 与 http://localhost:8000/x',
          'extensions': {
            'regex_scripts': regex,
            if (helper != null) 'tavern_helper': helper,
          },
        };

    test('a display regex holding a page makes a front-end card', () {
      final s = readWebCardSignals(card(regex: [
        {
          'findRegex': '/<a>/',
          'replaceString': '```html\n$_page\n```',
          'markdownOnly': true
        },
        {
          'findRegex': '/<b>/',
          'replaceString': '<script>x()</script>',
          'markdownOnly': true
        },
        {'findRegex': '/<c>/', 'replaceString': _page},
        {
          'findRegex': '/<d>/',
          'replaceString': '<b>粗</b>',
          'markdownOnly': true
        },
      ]));
      expect(s.pageScripts, 2);
      expect(s.helperScripts, 0);
      expect(s.isFrontEnd, isTrue);
    });

    test('Tavern Helper scripts in all three shapes are counted', () {
      expect(
          cardHelperScripts(card(helper: {
            'scripts': [
              {'name': 'a'}
            ]
          })),
          hasLength(1));
      expect(
          cardHelperScripts(card(helper: [
            [
              'scripts',
              [
                {'name': 'a'},
                {'name': 'b'}
              ]
            ],
            ['variables', {}],
          ])),
          hasLength(2));
      expect(
          cardHelperScripts({
            'extensions': {
              'TavernHelper_scripts': [
                {'name': 'c'}
              ]
            },
          }),
          hasLength(1));
      expect(readWebCardSignals(card()).isFrontEnd, isFalse);
    });

    test('hosts are public names only, sorted and deduplicated', () {
      final hosts = cardResourceHosts({
        'a':
            'import x from "https://cdn.jsdelivr.net/npm/x"; //fonts.googleapis.com/css',
        'b': [
          '<img src="https://FILES.catbox.moe/b.png">',
          'http://127.0.0.1/x'
        ],
        'c': {
          'd': '<svg xmlns="http://www.w3.org/2000/svg"> https://example.com/x '
              'https://my.local/x https://cdn.jsdelivr.net/gh/y',
        },
        'e': '// just a comment, and a/b//c',
      });
      expect(hosts,
          ['cdn.jsdelivr.net', 'files.catbox.moe', 'fonts.googleapis.com']);
      expect(readWebCardSignals(card()).hosts, ['files.catbox.moe']);
    });

    test('normalizeWebHost', () {
      expect(normalizeWebHost('CDN.jsdelivr.NET.'), 'cdn.jsdelivr.net');
      for (final bad in [
        'localhost',
        '10.0.0.1',
        'intranet',
        'a.test',
        'x.invalid',
        'www.example.org',
        'bad_host.com',
        '-a.com',
        'www.w3.org'
      ]) {
        expect(normalizeWebHost(bad), isNull, reason: bad);
      }
    });
  });

  group('origins', () {
    test('one card, one stable origin per style', () {
      final a = WebOrigin.forCard('card-1');
      expect(a.base, matches(RegExp(r'^muse-card://c[0-9a-f]{24}$')));
      expect(WebOrigin.forCard('card-1').base, a.base);
      expect(WebOrigin.forCard('card-2').base, isNot(a.base));
      final h = WebOrigin.forCard('card-1', style: WebOriginStyle.https);
      expect(h.base, 'https://${a.host}.muse.invalid');
      expect(a.entryUrl, '${a.base}/index.html');
      expect(a.libraryUrl('jquery.min.js'), '${a.base}/~lib/jquery.min.js');
    });

    test('remote URLs map to /~net/ and back', () {
      final o = WebOrigin.forCard('k', style: WebOriginStyle.https);
      final local = o.local('https://Files.catbox.moe/a/b.png?x=1');
      expect(local, '${o.base}/~net/files.catbox.moe/a/b.png?x=1');
      expect(o.local('//cdn.x.com'), '${o.base}/~net/cdn.x.com/');
      expect(o.local('data:text/plain,x'), isNull);
      expect(o.local('${o.base}/a'), isNull);
      expect(o.remoteOf(Uri.parse(local!)).toString(),
          'https://files.catbox.moe/a/b.png?x=1');
      expect(o.remoteOf(Uri.parse('https://other.com/~net/a.com/x')), isNull);
      expect(o.owns(Uri.parse('${o.base}:8080/x')), isFalse);
    });
  });

  group('library manifest', () {
    test('bad entries are skipped', () {
      expect(_manifest.libraries.map((l) => l.id),
          ['jquery', 'vue', 'vue-runtime']);
      expect(_manifest.preloads.map((l) => l.file), ['jquery.min.js']);
      expect(_manifest.byFile('vue.esm.js')?.id, 'vue');
      expect(WebLibraryManifest.fromJson('nope').libraries, isEmpty);
    });

    test('match ignores scheme and version tags; longest wins', () {
      expect(
          _manifest.match('https://cdn.jsdelivr.net/npm/jquery')?.id, 'jquery');
      expect(
          _manifest
              .match('//cdn.jsdelivr.net/npm/jquery@3.7.1/dist/jquery.min.js')
              ?.id,
          'jquery');
      expect(
          _manifest.match('http://cdn.jsdelivr.net/npm/vue@latest')?.id, 'vue');
      expect(
          _manifest
              .match(
                  'https://cdn.jsdelivr.net/npm/vue@3/dist/vue.runtime.esm-browser.js')
              ?.id,
          'vue-runtime');
      expect(_manifest.match('https://cdn.jsdelivr.net/npm/vuex'), isNull);
      expect(_manifest.hosts, {'cdn.jsdelivr.net', 'code.jquery.com'});
    });
  });

  group('request rules', () {
    final origin = WebOrigin.forCard('k');
    WebResourcePolicy policy(WebCardSettings s) =>
        WebResourcePolicy(origin: origin, settings: s, manifest: _manifest);
    const offline = WebCardSettings(enabled: true);
    const online = WebCardSettings(
        enabled: true, network: true, hosts: ['files.catbox.moe']);

    test('web mode off denies everything but inline data', () {
      final p = policy(WebCardSettings.off);
      expect(p.decide('GET', origin.entryUrl), const TypeMatcher<Deny>());
      expect((p.decide('GET', origin.entryUrl) as Deny).reason,
          WebDenyReason.webOff);
      expect(p.decide('GET', 'data:image/png;base64,AA'), isA<PassThrough>());
    });

    test('the entry page and bundled libraries are served from the origin', () {
      final p = policy(offline);
      expect(p.decide('GET', origin.entryUrl), isA<ServeEntryPage>());
      expect((p.decide('POST', origin.entryUrl) as Deny).reason,
          WebDenyReason.method);
      final lib = p.decide('GET', origin.libraryUrl('jquery.min.js'));
      expect((lib as ServeLibrary).library.id, 'jquery');
      expect(p.decide('GET', origin.libraryUrl('nope.js')), isA<Deny>());
      expect(p.decide('GET', '${origin.base}/secret.txt'), isA<Deny>());
    });

    test('a CDN URL of a bundled library is served offline', () {
      final p = policy(offline);
      expect(p.decide('GET', 'https://code.jquery.com/jquery-3.7.1.min.js'),
          isA<ServeLibrary>());
      expect(
          p.decide('GET', '${origin.base}/~net/cdn.jsdelivr.net/npm/jquery@3'),
          isA<ServeLibrary>());
    });

    test(
        'other remote URLs need the network switch and a listed host, GET only',
        () {
      const url = 'https://files.catbox.moe/a.png';
      expect((policy(offline).decide('GET', url) as Deny).reason,
          WebDenyReason.networkOff);
      final p = policy(online);
      expect((p.decide('GET', url) as ServeRemote).url.toString(), url);
      expect(
          (p.decide('GET', '${origin.base}/~net/files.catbox.moe/a.png?v=2')
                  as ServeRemote)
              .url
              .toString(),
          '$url?v=2');
      expect((p.decide('POST', url) as Deny).reason, WebDenyReason.method);
      expect((p.decide('GET', 'https://evil.example.net/x') as Deny).reason,
          WebDenyReason.hostNotAllowed);
      expect((p.decide('GET', 'ftp://files.catbox.moe/a') as Deny).reason,
          WebDenyReason.unknown);
    });
  });

  group('bridge messages', () {
    final nonce = newWebBridgeNonce(Random(1));
    String msg(Map<String, Object?> m) =>
        jsonEncode({'v': 1, 'nonce': nonce, ...m});

    test('nonce is 32 hex digits', () {
      expect(nonce, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(newWebBridgeNonce(), isNot(newWebBridgeNonce()));
    });

    test('known messages are read', () {
      expect(parseWebBridgeMessage(msg({'type': 'ready'}), nonce: nonce),
          isA<WebPageReady>());
      final r = parseWebBridgeMessage(
          msg({
            'type': 'resize',
            'payload': {'height': 1e9}
          }),
          nonce: nonce);
      expect((r as WebPageResized).height, maxWebPageHeight);
      final e = parseWebBridgeMessage(
          msg({
            'type': 'error',
            'payload': {'text': 'x' * 5000}
          }),
          nonce: nonce);
      expect((e as WebPageLog).error, isTrue);
      expect(e.text.length, lessThanOrEqualTo(maxWebLogText + 1));
    });

    test('anything else is dropped', () {
      expect(parseWebBridgeMessage(msg({'type': 'ready'}), nonce: 'other'),
          isNull);
      expect(
          parseWebBridgeMessage(jsonEncode({'type': 'ready', 'nonce': nonce}),
              nonce: nonce),
          isNull);
      expect(
          parseWebBridgeMessage(
              msg({
                'type': 'resize',
                'payload': {'height': -1}
              }),
              nonce: nonce),
          isNull);
      expect(
          parseWebBridgeMessage(msg({'type': 'eval'}), nonce: nonce), isNull);
      expect(parseWebBridgeMessage('{', nonce: nonce), isNull);
      expect(parseWebBridgeMessage(42, nonce: nonce), isNull);
      expect(
          parseWebBridgeMessage(
              msg({
                'type': 'log',
                'payload': {'text': 'x' * maxWebBridgeMessage}
              }),
              nonce: nonce),
          isNull);
    });
  });

  group('entry page', () {
    final origin = WebOrigin.forCard('k', style: WebOriginStyle.https);
    const hosts = {'files.catbox.moe'};

    test('URLs on listed hosts point at Muse; others stay as written', () {
      const html = '<img src="https://files.catbox.moe/a.png">'
          '<img src="//files.catbox.moe/b.png">'
          '<img src="https://other.com/c.png">'
          '<svg xmlns="http://www.w3.org/2000/svg"></svg>';
      final out = rewriteRemoteUrls(html, origin: origin, hosts: hosts);
      expect(out, contains('src="${origin.base}/~net/files.catbox.moe/a.png"'));
      expect(out, contains('src="${origin.base}/~net/files.catbox.moe/b.png"'));
      expect(out, contains('https://other.com/c.png'));
      expect(out, contains('http://www.w3.org/2000/svg'));
    });

    test('vh units become multiples of the passed height in styles only', () {
      expect(replaceViewportUnits('min-height:100vh;height:50.5dvh'),
          'min-height:calc(var(--muse-vh) * 100);height:calc(var(--muse-vh) * 50.5)');
      const html = '<style>.a{height:100vh}</style>'
          '<div style="min-height: 80vh">text about 100vh</div>';
      final out = rewriteServedHtml(html, origin: origin, hosts: const {});
      expect(out, contains('.a{height:calc(var(--muse-vh) * 100)}'));
      expect(out, contains('style="min-height: calc(var(--muse-vh) * 80)"'));
      expect(out, contains('text about 100vh'));
    });

    test('served texts are rewritten by content type', () {
      expect(
          rewriteServedText(
              'a{background:url(https://files.catbox.moe/x.png);height:10vh}',
              'text/css; charset=utf-8',
              origin: origin,
              hosts: hosts),
          'a{background:url(${origin.base}/~net/files.catbox.moe/x.png);'
          'height:calc(var(--muse-vh) * 10)}');
      expect(
          rewriteServedText(
              'fetch("https://files.catbox.moe/d.json")', 'text/javascript',
              origin: origin, hosts: hosts),
          'fetch("${origin.base}/~net/files.catbox.moe/d.json")');
      expect(
          rewriteServedText('https://files.catbox.moe/', 'image/png',
              origin: origin, hosts: hosts),
          'https://files.catbox.moe/');
    });

    test(
        'the page puts policy, import map, bridge and libraries before the card',
        () {
      final page = WebEntryPage(
        origin: origin,
        source: '<div style="height:100vh">'
            '<img src="https://files.catbox.moe/a.png"></div></script>',
        nonce: 'n0nce',
        hosts: hosts,
        manifest: _manifest,
        viewportHeight: 640,
        messageFloor: 3,
        lastFloor: 5,
      ).build();
      expect(page, startsWith('<!DOCTYPE html>'));
      final csp = page.indexOf('Content-Security-Policy');
      final map = page.indexOf('type="importmap"');
      final bridge = page.indexOf('window.__museConfig=');
      final lib =
          page.indexOf('<script src="${origin.base}/~lib/jquery.min.js">');
      final body = page.indexOf('<body>');
      expect([csp, map, bridge, lib, body].every((i) => i > 0), isTrue);
      expect(csp < map && map < bridge && bridge < lib && lib < body, isTrue);
      expect(page, contains("default-src 'self'"));
      expect(page, contains("object-src 'none'"));
      expect(page, contains('--muse-vh:6.4px'));
      expect(
          page, contains('src="${origin.base}/~net/files.catbox.moe/a.png"'));
      expect(page, contains('height:calc(var(--muse-vh) * 100)'));
      expect(page, isNot(contains('vue.esm.js')), reason: 'only preloads');

      final mapJson =
          RegExp(r'<script type="importmap">(.*?)</script>').firstMatch(page)!;
      final imports = (jsonDecode(mapJson.group(1)!) as Map)['imports'] as Map;
      expect(imports['https://cdn.jsdelivr.net/'],
          '${origin.base}/~net/cdn.jsdelivr.net/');
      expect(imports['http://files.catbox.moe/'],
          '${origin.base}/~net/files.catbox.moe/');

      final cfg =
          RegExp(r'window\.__museConfig=(.*?);</script>').firstMatch(page)!;
      final config = jsonDecode(cfg.group(1)!) as Map;
      expect(config['nonce'], 'n0nce');
      expect(config['base'], origin.base);
      expect(config['messageFloor'], 3);
      expect(config['lastFloor'], 5);
      expect(config['hosts'],
          containsAll(['files.catbox.moe', 'code.jquery.com']));
    });

    test('config text cannot close its script element', () {
      final page = WebEntryPage(
        origin: origin,
        source: '',
        nonce: '</script><script>alert(1)</script>',
        hosts: const {},
        manifest: WebLibraryManifest.empty,
        viewportHeight: 700,
        messageFloor: 0,
        lastFloor: 0,
      ).build();
      final head = page.substring(0, page.indexOf('<body>'));
      expect(head, isNot(contains('</script><script>alert')));
    });

    test('the bridge script takes away direct network APIs', () {
      for (final name in [
        'RTCPeerConnection',
        'WebSocket',
        'EventSource',
        'sendBeacon'
      ]) {
        expect(webBridgeScript, contains(name));
      }
      expect(webBridgeScript, contains("callHandler('muse'"));
      expect(webBridgeScript, isNot(contains('</script')));
    });
  });
}
