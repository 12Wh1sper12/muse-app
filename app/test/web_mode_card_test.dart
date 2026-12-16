// Web mode 1b: a card's web switches are saved as a new revision, and only
// hosts the card names can be allowed. Test data is written for these tests.
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/character_detail.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/services/key_store.dart';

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
}
