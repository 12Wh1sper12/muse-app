// Web mode 1b: the per-card resource cache and the page server that answers
// a web page's requests. Network is a fake client; nothing leaves the test.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muse_app/application/web_mode.dart';
import 'package:muse_app/application/web_page_server.dart';
import 'package:muse_app/application/web_resource_cache.dart';
import 'package:muse_app/core/web/web_card.dart';
import 'package:muse_app/core/web/web_library.dart';
import 'package:muse_app/core/web/web_origin.dart';
import 'package:muse_app/core/web/web_resources.dart';

void main() {
  late Directory root;
  late List<http.BaseRequest> requests;
  late Map<String, http.Response Function()> routes;

  http.Client client() => MockClient((request) async {
        requests.add(request);
        final route = routes[request.url.toString()];
        return route == null ? http.Response('nope', 404) : route();
      });

  setUp(() {
    root = Directory.systemTemp.createTempSync('muse_web_cache_');
    requests = [];
    routes = {};
  });
  tearDown(() => root.deleteSync(recursive: true));

  WebResourceCache cache(
          {Set<String> hosts = const {'files.example-cdn.net'}}) =>
      WebResourceCache.forCard(root, 'cabc',
          allow: (u) => hosts.contains(u.host), client: client);

  group('resource cache', () {
    final url = Uri.parse('https://files.example-cdn.net/a.png');

    test('fetches once, then answers from disk, also in a new instance',
        () async {
      routes['$url'] = () => http.Response.bytes([1, 2, 3], 200,
          headers: {'content-type': 'image/png'});
      final first = await cache().get(url);
      expect(first.bytes, [1, 2, 3]);
      expect(first.contentType, 'image/png');
      routes['$url'] = () => http.Response.bytes([9], 200);
      final again = await cache().get(url);
      expect(again.bytes, [1, 2, 3]);
      expect(requests, hasLength(1));
      expect(requests.single.method, 'GET');
      expect(await cache().urls(), [url]);
    });

    test('only https and allowed hosts; redirects stay on allowed hosts',
        () async {
      await expectLater(
          cache().get(Uri.parse('http://files.example-cdn.net/a.png')),
          throwsA(isA<WebFetchException>()));
      await expectLater(
          cache().get(Uri.parse('https://elsewhere.net/a.png')),
          throwsA(isA<WebFetchException>()
              .having((e) => e.reason, 'reason', WebFetchFailure.notAllowed)));
      routes['$url'] = () => http.Response('', 302,
          headers: {'location': 'https://tracker.evil-host.net/x'});
      await expectLater(
          cache().get(url),
          throwsA(isA<WebFetchException>()
              .having((e) => e.reason, 'reason', WebFetchFailure.notAllowed)));
      expect(requests.map((r) => r.url.host), ['files.example-cdn.net']);

      routes['$url'] =
          () => http.Response('', 301, headers: {'location': '/b.png'});
      routes['https://files.example-cdn.net/b.png'] = () =>
          http.Response.bytes([7], 200, headers: {'content-type': 'image/png'});
      expect((await cache().get(url)).bytes, [7]);
    });

    test('failures are not kept', () async {
      routes['$url'] = () => http.Response('gone', 500);
      await expectLater(cache().get(url), throwsA(isA<WebFetchException>()));
      expect(await cache().urls(), isEmpty);
    });

    test('too large bodies are refused', () async {
      routes['$url'] =
          () => http.Response.bytes(Uint8List(maxWebResourceBytes + 1), 200);
      await expectLater(
          cache().get(url),
          throwsA(isA<WebFetchException>()
              .having((e) => e.reason, 'reason', WebFetchFailure.tooLarge)));
    });

    test('content type comes from the extension when the server is vague',
        () async {
      final js = Uri.parse('https://files.example-cdn.net/x/index.js');
      routes['$js'] = () => http.Response('1', 200,
          headers: {'content-type': 'text/plain; charset=utf-8'});
      expect((await cache().get(js)).contentType, 'text/javascript');
    });

    test('check for updates keeps the old copy until applied', () async {
      routes['$url'] = () => http.Response.bytes([1], 200);
      final c = cache();
      await c.get(url);
      routes['$url'] = () => http.Response.bytes([2], 200);
      final updates = await c.checkUpdates();
      expect(updates.single.state, WebUpdateState.changed);
      expect((await c.get(url)).bytes, [1]);
      expect(await cache().pendingUpdates(), [url]);

      await c.discardUpdates();
      expect(await c.pendingUpdates(), isEmpty);
      expect((await c.get(url)).bytes, [1]);

      await c.checkUpdates();
      expect(await c.applyUpdates(), 1);
      expect((await cache().get(url)).bytes, [2]);
      final files =
          c.dir.listSync().whereType<File>().map((f) => f.path).toList();
      expect(files.where((p) => RegExp(r'[0-9a-f]{64}$').hasMatch(p)),
          hasLength(1),
          reason: 'the old body is swept');

      routes['$url'] = () => http.Response('', 500);
      expect((await c.checkUpdates()).single.state, WebUpdateState.failed);
      expect((await c.get(url)).bytes, [2]);
    });

    test('clear removes the card folder', () async {
      routes['$url'] = () => http.Response.bytes([1], 200);
      final c = cache();
      await c.get(url);
      expect(await c.size(), greaterThan(0));
      await c.clear();
      expect(c.dir.existsSync(), isFalse);
      expect(await c.urls(), isEmpty);
    });

    test('labels must be plain', () {
      expect(() => WebResourceCache.forCard(root, '../x', allow: (_) => true),
          throwsArgumentError);
    });
  });

  group('page server', () {
    final origin = WebOrigin.forCard('card-1', style: WebOriginStyle.https);
    final manifest = WebLibraryManifest.fromJson({
      'hostAliases': {'testingcf.jsdelivr.net': 'cdn.jsdelivr.net'},
      'libraries': [
        {
          'id': 'jquery',
          'file': 'jquery.min.js',
          'type': 'script',
          'urls': ['https://cdn.jsdelivr.net/npm/jquery'],
        },
      ],
    });
    const settings = WebCardSettings(
        enabled: true, network: true, hosts: ['files.example-cdn.net']);
    var libraryLoads = 0;

    WebPageServer server(WebCardSettings s) => WebPageServer(
          policy: WebResourcePolicy(
              origin: origin, settings: s, manifest: manifest),
          entryPage: () => '<!DOCTYPE html><p>entry</p>',
          loadLibrary: (file) async {
            libraryLoads++;
            return Uint8List.fromList(utf8.encode('/*$file*/'));
          },
          cache: s.network
              ? WebResourceCache.forCard(root, origin.host.split('.').first,
                  allow: (u) => s.hosts.contains(u.host), client: client)
              : null,
        );

    test('entry page, libraries (loaded once) and pass-through', () async {
      final s = server(settings);
      final entry = await s.respond('GET', origin.entryUrl);
      expect(entry!.status, 200);
      expect(entry.contentType, 'text/html');
      expect(entry.encoding, 'utf-8');
      final lib = await s.respond('GET',
          'https://testingcf.jsdelivr.net/npm/jquery@3/dist/jquery.min.js');
      expect(utf8.decode(lib!.body), '/*jquery.min.js*/');
      await s.respond('GET', origin.libraryUrl('jquery.min.js'));
      expect(libraryLoads, 1);
      expect(await s.respond('GET', 'data:text/plain,hi'), isNull);
      expect(requests, isEmpty);
    });

    test('remote texts are fetched, cached and rewritten', () async {
      routes['https://files.example-cdn.net/ui/index.html'] =
          () => http.Response(
              '<script src="https://files.example-cdn.net/ui/app.js"></script>'
              '<div style="height:100vh"></div>',
              200,
              headers: {'content-type': 'text/html'});
      final s = server(settings);
      final r = await s.respond(
          'GET', '${origin.base}/~net/files.example-cdn.net/ui/index.html');
      expect(r!.status, 200);
      final html = utf8.decode(r.body);
      expect(
          html,
          contains(
              'src="${origin.base}/~net/files.example-cdn.net/ui/app.js"'));
      expect(html, contains('calc(var(--muse-vh) * 100)'));
      await s.respond('GET', 'https://files.example-cdn.net/ui/index.html');
      expect(requests, hasLength(1));
    });

    test('refusals: switch off, other hosts, POST, fetch failures', () async {
      final off = server(const WebCardSettings(enabled: true));
      expect(
          (await off.respond('GET', 'https://files.example-cdn.net/a.png'))!
              .status,
          403);
      final s = server(settings);
      expect((await s.respond('GET', 'https://other-host.net/a.png'))!.status,
          403);
      expect(
          (await s.respond('POST', 'https://files.example-cdn.net/a'))!.status,
          403);
      expect(
          (await s.respond('GET', 'https://files.example-cdn.net/missing'))!
              .status,
          502);
      expect(
          (await server(WebCardSettings.off).respond('GET', origin.entryUrl))!
              .status,
          403);
      expect(requests.map((r) => r.url.path), ['/missing']);
    });
  });

  group('environment', () {
    WebModeEnvironment env({bool storage = true}) => WebModeEnvironment(
          loadManifestText: () async => jsonEncode({
            'libraries': [
              {
                'id': 'jquery',
                'file': 'jquery.min.js',
                'type': 'script',
                'preload': true,
                'urls': ['https://cdn.jsdelivr.net/npm/jquery'],
              },
            ],
          }),
          loadLibrary: (file) async =>
              Uint8List.fromList(utf8.encode('//$file')),
          cacheRoot: () async => storage ? root : null,
          originStyle: WebOriginStyle.https,
          client: client,
        );

    test('a page session serves its entry page and reads its own messages',
        () async {
      final page = await env().openPage(
        cardId: 'card-1',
        settings: const WebCardSettings(enabled: true),
        source: '<html><body>hi</body></html>',
        viewportHeight: 600,
        messageFloor: 2,
        lastFloor: 4,
      );
      expect(page.entryUrl, startsWith('https://c'));
      final entry = await page.server.respond('GET', page.entryUrl);
      final html = utf8.decode(entry!.body);
      expect(html, contains('<html><body>hi</body></html>'));
      expect(html, contains('${page.origin.base}/~lib/jquery.min.js'));
      expect(html, contains(page.nonce));
      final ready = jsonEncode({'v': 1, 'nonce': page.nonce, 'type': 'ready'});
      expect(page.read(ready), isA<WebPageReady>());
      final other = await env().openPage(
          cardId: 'card-1',
          settings: const WebCardSettings(enabled: true),
          source: '',
          viewportHeight: 600);
      expect(other.nonce, isNot(page.nonce));
      expect(other.read(ready), isNull);
      expect(other.origin.base, page.origin.base,
          reason: 'one origin per card');
    });

    test('network resources only with the switch on and storage present',
        () async {
      routes['https://files.example-cdn.net/a.png'] = () =>
          http.Response.bytes([5], 200, headers: {'content-type': 'image/png'});
      const on = WebCardSettings(
          enabled: true, network: true, hosts: ['files.example-cdn.net']);
      final page = await env()
          .openPage(cardId: 'c', settings: on, source: '', viewportHeight: 600);
      expect(
          (await page.server
                  .respond('GET', 'https://files.example-cdn.net/a.png'))!
              .body,
          [5]);
      final tools = WebCardCacheTools(env(), 'c', on);
      expect(await tools.cachedUrls(),
          [Uri.parse('https://files.example-cdn.net/a.png')]);
      await tools.clear();
      expect(await tools.cachedUrls(), isEmpty);

      final noStorage = await env(storage: false)
          .openPage(cardId: 'c', settings: on, source: '', viewportHeight: 600);
      expect(
          (await noStorage.server
                  .respond('GET', 'https://files.example-cdn.net/a.png'))!
              .status,
          403);
    });
  });
}
