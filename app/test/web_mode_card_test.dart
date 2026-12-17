// Web mode 1b: a card's web switches are saved as a new revision, and only
// hosts the card names can be allowed. Test data is written for these tests.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/character_detail.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/application/web_mode.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/ui/roster/roster_detail_page.dart';
import 'package:muse_app/ui/roster/roster_import_page.dart';
import 'package:muse_app/ui/theme/muse_shell_theme_data.dart';
import 'package:muse_app/ui/theme/muse_shell_tokens.dart';
import 'package:muse_app/ui/web/web_mode_host.dart';

class _MemoryKeys implements KeyStoreBackend {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

Map<String, dynamic> frontEndCard() => {
      'spec': 'chara_card_v2',
      'spec_version': '2.0',
      'data': {
        'name': 'Panel',
        'first_mes': '<status/>',
        'extensions': {
          'depth_prompt': {'depth': 4, 'prompt': ''},
          'regex_scripts': [
            {
              'scriptName': '界面',
              'findRegex': '/<status\\/>/',
              'replaceString': '```html\n<body><script>'
                  "\$('body').load('https://testingcf.jsdelivr.net/gh/someone/ui/index.html')"
                  '</script></body>\n```',
              'placement': [2],
              'markdownOnly': true,
            },
          ],
          'tavern_helper': {
            'scripts': [
              {
                'name': '后台',
                'content': "import 'https://files.example-cdn.net/a.js'"
              },
            ],
          },
        },
      },
    };

void main() {
  late AppDatabase db;
  late ApiClient api;
  late Directory sandbox;

  setUp(() async {
    KeyStore.setBackendsForTesting(
        secret: _MemoryKeys(), preferences: _MemoryKeys());
    sandbox = await Directory.systemTemp.createTemp('muse-web-card-');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db, cardArtStore: CardArtStore(sandbox.path));
  });
  tearDown(() async {
    await db.close();
    await sandbox.delete(recursive: true);
    KeyStore.resetBackendsForTesting();
  });

  Future<String> importCard() async => (await api.importCardFile(
          utf8.encode(jsonEncode(frontEndCard())), 'panel.json'))
      .id;

  test('a front-end card imports with web mode off', () async {
    final id = await importCard();
    final card = await api.getCard(id);
    expect(readWebCardSettings(card), WebCardSettings.off);
    final signals = readWebCardSignals(card);
    expect(signals.isFrontEnd, isTrue);
    expect(signals.pageScripts, 1);
    expect(signals.helperScripts, 1);
    expect(signals.hosts, ['files.example-cdn.net', 'testingcf.jsdelivr.net']);
  });

  test('switches save a new revision; only the card\'s hosts are kept',
      () async {
    final id = await importCard();
    final before = (await api.getCardDetail(id))!.currentRevisionId;
    final saved = await api.setCardWebSettings(
        id,
        const WebCardSettings(
            enabled: true,
            network: true,
            hosts: ['testingcf.jsdelivr.net', 'tracker.other-host.net']));
    expect(saved.hosts, ['testingcf.jsdelivr.net']);
    final card = await api.getCard(id);
    expect(readWebCardSettings(card), saved);
    expect((card['extensions'] as Map)['depth_prompt'], isNotNull);
    expect((await api.getCardDetail(id))!.currentRevisionId, isNot(before));

    final off =
        await api.setCardWebSettings(id, saved.copyWith(network: false));
    expect(off.hosts, isEmpty);
    expect(readWebCardSettings(await api.getCard(id)).enabled, isTrue);
  });

  test('the character page reads and saves the switches', () async {
    final id = await importCard();
    final controller = CharacterDetailController(api: api, cardId: id);
    await controller.load();
    expect(controller.webSettings, WebCardSettings.off);
    expect(controller.webSignals!.isFrontEnd, isTrue);
    await controller.setWebSettings(const WebCardSettings(enabled: true));
    expect(controller.webSettings.enabled, isTrue);
    expect(controller.changed, isTrue);
    controller.dispose();
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 30));
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
  }

  /// Pumps until [done] holds; slow runners need more than [settle].
  Future<void> until(WidgetTester t, FutureOr<bool> Function() done) async {
    for (var i = 0; i < 300 && !await done(); i++) {
      await t.pump(const Duration(milliseconds: 30));
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
  }

  Future<WebCardSettings> savedSettings(WidgetTester t, String id) async =>
      readWebCardSettings((await t.runAsync(() => api.getCard(id)))!);

  Future<void> tap(WidgetTester t, Finder target) async {
    if (target.evaluate().isEmpty) {
      await t.scrollUntilVisible(target, 200,
          scrollable: find.byType(Scrollable).first);
    }
    await Scrollable.ensureVisible(t.element(target), alignment: 0.5);
    await t.pump();
    await t.tap(target);
    await settle(t);
  }

  Finder switchIn(String key) =>
      find.descendant(of: find.byKey(Key(key)), matching: find.byType(Switch));

  testWidgets('import: the hint, and web mode turned on with the import',
      (t) async {
    String? popped;
    await t.pumpWidget(MaterialApp(
      home: MuseShellScope(
        palette: MuseShellPalette.library,
        child: Builder(
          builder: (context) => TextButton(
            key: const Key('launch'),
            onPressed: () async => popped =
                await Navigator.of(context).push<String>(museShellRoute(
                    context,
                    (_) => RosterImportPage(
                        api: api,
                        pickFile: () async => (
                              bytes: Uint8List.fromList(
                                  utf8.encode(jsonEncode(frontEndCard()))),
                              name: 'panel.json'
                            )))),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tap(t, find.byKey(const Key('launch')));
    await tap(t, find.byKey(const Key('roster-pick-file')));
    expect(find.byKey(const Key('roster-import-web')), findsOneWidget);
    expect(find.textContaining('1 个网页界面、1 个酒馆助手脚本'), findsOneWidget);
    expect(find.textContaining('允许联网资源'), findsOneWidget);
    expect(t.widget<Switch>(switchIn('web-mode-enabled')).value, isFalse);
    await tap(t, switchIn('web-mode-enabled'));
    await tap(t, find.byKey(const Key('confirm-roster-import')));
    await until(t, () => popped != null);
    expect(popped, isNotNull);
    final card = await t.runAsync(() => api.getCard(popped!));
    expect(readWebCardSettings(card!), const WebCardSettings(enabled: true));
  });

  testWidgets('detail: web mode, the hosts asked for, and check for updates',
      (t) async {
    final cacheRoot = Directory.systemTemp.createTempSync('muse-web-ui-');
    addTearDown(() => cacheRoot.deleteSync(recursive: true));
    var version = 1;
    debugWebModeEnvironment = WebModeEnvironment(
      loadManifestText: () async => '{"libraries": []}',
      loadLibrary: (_) async => Uint8List(0),
      cacheRoot: () async => cacheRoot,
      originStyle: WebOriginStyle.https,
      client: () => MockClient((request) async => http.Response.bytes(
          [version], 200,
          headers: {'content-type': 'text/javascript'})),
    );
    addTearDown(() => debugWebModeEnvironment = null);

    final id = (await t.runAsync(importCard))!;
    await t.pumpWidget(MaterialApp(
        home: MuseShellScope(
            palette: MuseShellPalette.library,
            child: RosterDetailPage(api: api, cardId: id))));
    await settle(t);
    expect(find.byKey(const Key('roster-detail-web')), findsOneWidget);
    expect(t.widget<Switch>(switchIn('web-mode-network')).onChanged, isNull,
        reason: 'needs web mode first');

    await tap(t, switchIn('web-mode-enabled'));
    await tap(t, switchIn('web-mode-network'));
    expect(find.byKey(const Key('web-host-testingcf.jsdelivr.net')),
        findsOneWidget);
    expect(find.byKey(const Key('web-host-files.example-cdn.net')),
        findsOneWidget);
    await t.tap(find.byKey(const Key('web-hosts-allow')));
    await settle(t);
    const allowed = WebCardSettings(
        enabled: true,
        network: true,
        hosts: ['files.example-cdn.net', 'testingcf.jsdelivr.net']);
    await until(t, () async => await savedSettings(t, id) == allowed);
    final settings = await savedSettings(t, id);
    expect(settings, allowed);

    // A page fetched something; the author then changed it.
    final page = await t.runAsync(() => debugWebModeEnvironment!.openPage(
        cardId: id, settings: settings, source: '', viewportHeight: 600));
    await t.runAsync(() =>
        page!.server.respond('GET', 'https://files.example-cdn.net/a.js'));
    version = 2;
    await tap(t, find.byKey(const Key('web-mode-check-updates')));
    await until(t, () => find.text('有更新').evaluate().isNotEmpty);
    expect(find.text('有更新'), findsOneWidget);
    await t.tap(find.byKey(const Key('web-updates-use')));
    await settle(t);
    Future<List<int>?> fetched() async => (await t.runAsync(() =>
            page!.server.respond('GET', 'https://files.example-cdn.net/a.js')))
        ?.body;
    await until(t, () async => listEquals(await fetched(), [2]));
    expect(await fetched(), [2]);

    await tap(t, switchIn('web-mode-network'));
    await until(t,
        () async => await savedSettings(t, id) == const WebCardSettings(enabled: true));
    expect(await savedSettings(t, id), const WebCardSettings(enabled: true));
  });
}
