// Web mode 1b: web blocks in the chat. A fake web view stands in for the
// platform one; it records what Muse hands it and lets the test send page
// messages back.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/web_mode.dart';
import 'package:muse_app/core/chat/narrative_parser.dart';
import 'package:muse_app/ui/web/web_block_view.dart';
import 'package:muse_app/ui/web/web_view_host.dart';

const _page = '<!DOCTYPE html><html><body><p>状态栏</p></body></html>';

NarrativeBlock _webBlock() =>
    narrativeParser.parse('```html\n$_page\n```').blocks.single;

WebModeEnvironment _environment() => WebModeEnvironment(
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
      loadLibrary: (file) async => Uint8List.fromList(utf8.encode('//$file')),
      cacheRoot: () async => null,
      originStyle: WebOriginStyle.https,
    );

void main() {
  late List<WebViewSpec> views;
  late WebRuntime runtime;
  late Map<String, WebCardSettings> cards;

  setUp(() {
    views = [];
    runtime = WebRuntime();
    cards = {};
  });

  Widget fakeView(BuildContext context, WebViewSpec spec) {
    views.add(spec);
    return const ColoredBox(key: Key('fake-web-view'), color: Colors.white);
  }

  Widget host(Widget child, {WebModeEnvironment? environment}) => MaterialApp(
        home: Scaffold(
          body: WebModeScope(
            environment: environment ?? _environment(),
            runtime: runtime,
            settingsOf: (id) async => cards[id] ?? WebCardSettings.off,
            viewBuilder: fakeView,
            child: SingleChildScrollView(child: child),
          ),
        ),
      );

  Widget block(
          {String key = 'm1/0', bool autoRun = true, String card = 'c1'}) =>
      WebBlockView(
        key: ValueKey(key),
        block: _webBlock(),
        fallback: const Text('代码块', key: Key('fallback')),
        place: WebBlockPlace(
          cardId: card,
          key: key,
          messageFloor: 3,
          lastFloor: 5,
          autoRun: autoRun,
        ),
      );

  testWidgets('web mode off: the code block, as before', (tester) async {
    await tester.pumpWidget(host(block()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fallback')), findsOneWidget);
    expect(views, isEmpty);
    expect(runtime.live, isEmpty);
  });

  testWidgets('no scope (book page, previews): the code block', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: block())));
    expect(find.byKey(const Key('fallback')), findsOneWidget);
  });

  testWidgets(
      'web mode on: the page, sized by the page, with source and full screen',
      (tester) async {
    cards['c1'] = const WebCardSettings(enabled: true);
    await tester.pumpWidget(host(block()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fake-web-view')), findsOneWidget);
    expect(find.byKey(const Key('fallback')), findsNothing);
    final spec = views.last;
    expect(spec.fullScreen, isFalse);
    expect(spec.originStyle, WebOriginStyle.https);

    final entry =
        await tester.runAsync(() => spec.respond('GET', spec.entryUrl));
    final html = utf8.decode(entry!.body);
    expect(html, contains('<p>状态栏</p>'));
    expect(html, contains('"messageFloor":3'));
    final nonce = RegExp(r'"nonce":"([0-9a-f]+)"').firstMatch(html)!.group(1)!;

    double frameHeight() =>
        tester.getSize(find.byKey(const Key('web-frame-view'))).height;
    spec.onMessage(jsonEncode({
      'v': 1,
      'nonce': nonce,
      'type': 'resize',
      'payload': {'height': 321},
    }));
    await tester.pumpAndSettle();
    expect(frameHeight(), 321);
    spec.onMessage(jsonEncode({
      'v': 1,
      'nonce': 'forged',
      'type': 'resize',
      'payload': {'height': 50},
    }));
    await tester.pumpAndSettle();
    expect(frameHeight(), 321);

    await tester.tap(find.byKey(const Key('web-source')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fallback')), findsOneWidget);

    await tester.tap(find.byKey(const Key('web-fullscreen')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('web-fullscreen-frame')), findsOneWidget);
    expect(views.last.fullScreen, isTrue);
    expect(views.last.origin.base, spec.origin.base);
  });

  testWidgets('older blocks wait for "运行网页"; at most three live',
      (tester) async {
    cards['c1'] = const WebCardSettings(enabled: true);
    await tester.pumpWidget(host(Column(children: [
      for (var i = 0; i < 4; i++) block(key: 'm$i/0', autoRun: false),
    ])));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('web-run')), findsNWidgets(4));
    expect(views, isEmpty);

    for (var i = 0; i < 4; i++) {
      final run = find.descendant(
          of: find.byKey(ValueKey('m$i/0')),
          matching: find.byKey(const Key('web-run')));
      await tester.ensureVisible(run);
      await tester.pumpAndSettle();
      await tester.tap(run);
      await tester.pumpAndSettle();
    }
    expect(runtime.live, ['m1/0', 'm2/0', 'm3/0']);
    expect(find.byKey(const Key('fake-web-view')), findsNWidgets(3));
    expect(find.byKey(const Key('web-run')), findsOneWidget,
        reason: 'the one used longest ago stopped');
  });

  testWidgets('a stopped block is one strip; source on demand; 收起 stays folded',
      (tester) async {
    cards['c1'] = const WebCardSettings(enabled: true);
    await tester.pumpWidget(host(block(autoRun: false)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('web-strip')), findsOneWidget);
    expect(find.byKey(const Key('fallback')), findsNothing,
        reason: 'the code block waits behind 源码');
    await tester.tap(find.byKey(const Key('web-strip-source')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fallback')), findsOneWidget);

    // A block that runs on its own, folded by the player, stays folded.
    await tester.pumpWidget(host(block(key: 'm9/0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fake-web-view')), findsOneWidget);
    await tester.tap(find.byKey(const Key('web-fold')));
    await tester.pumpAndSettle();
    expect(runtime.live, isEmpty);
    expect(runtime.isFolded('m9/0'), isTrue);
    expect(find.byKey(const Key('web-strip')), findsOneWidget);
    expect(find.byKey(const Key('fake-web-view')), findsNothing);

    await tester.tap(find.byKey(const Key('web-run')));
    await tester.pumpAndSettle();
    expect(runtime.isFolded('m9/0'), isFalse);
    expect(find.byKey(const Key('fake-web-view')), findsOneWidget);
  });

  testWidgets('a blocked network request shows the hint', (tester) async {
    cards['c1'] = const WebCardSettings(enabled: true);
    await tester.pumpWidget(host(block()));
    await tester.pumpAndSettle();
    final r = await tester.runAsync(
        () => views.last.respond('GET', 'https://files.example-cdn.net/a.png'));
    expect(r!.status, 403);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('web-network-hint')), findsOneWidget);
  });

  testWidgets('page dialogs are Muse dialogs', (tester) async {
    cards['c1'] = const WebCardSettings(enabled: true);
    await tester.pumpWidget(host(block()));
    await tester.pumpAndSettle();
    final answer = views.last.confirm('确定要重来吗？');
    await tester.pumpAndSettle();
    expect(find.text('确定要重来吗？'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(await answer, isTrue);

    final typed = views.last.prompt('名字？', '阿雅');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '小林');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(await typed, '小林');
  });

  testWidgets('a failed load falls back with the reason', (tester) async {
    cards['c1'] = const WebCardSettings(enabled: true);
    await tester.pumpWidget(host(block()));
    await tester.pumpAndSettle();
    views.last.onError('net::ERR_FAILED');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fallback')), findsOneWidget);
    expect(find.byKey(const Key('web-error')), findsOneWidget);
  });

  test('runtime keeps the three used most recently', () {
    final r = WebRuntime();
    var notified = 0;
    r.addListener(() => notified++);
    expect(r.acquire('a'), isTrue);
    r.acquire('b');
    r.acquire('c');
    r.touch('a');
    r.acquire('d');
    expect(r.live, ['c', 'a', 'd']);
    expect(r.acquire('d'), isFalse);
    r.release('c');
    expect(r.live, ['a', 'd']);
    expect(notified, 5);
  });
}
