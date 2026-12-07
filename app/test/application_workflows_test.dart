import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/business.dart';
import 'package:muse_app/application/observable.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/manuscript.dart';
import 'package:muse_app/core/services/key_store.dart';

class _Model extends LLMModel {
  _Model(this.output) : super(id: 'fixture', label: 'Local fixture');
  final String output;
  final inputs = <List<Map<String, dynamic>>>[];
  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams()}) async* {
    inputs.add(messages);
    yield output;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late Directory sandbox;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    sandbox = await Directory.systemTemp.createTemp('muse-isolation-');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db, cardArtStore: CardArtStore(sandbox.path));
  });
  tearDown(() async {
    await db.close();
    final resolved = sandbox.resolveSymbolicLinksSync();
    expect(
        resolved,
        startsWith(
            '${Directory.systemTemp.resolveSymbolicLinksSync()}${Platform.pathSeparator}'));
    await sandbox.delete(recursive: true);
  });
  Future<String> card(
          {String first = '夜雨', List<String> alternates = const []}) async =>
      (await api.createCard({
        'name': '林澄',
        'first_mes': first,
        'alternate_greetings': alternates
      }))['id'] as String;

  test('business entry and application workflows have no presentation imports',
      () {
    final files = Directory('lib/application').listSync().whereType<File>();
    for (final file in files) {
      final source = file.readAsStringSync();
      expect(source, isNot(contains('package:flutter/')), reason: file.path);
      expect(source, isNot(contains("../screens/")), reason: file.path);
      expect(source, isNot(contains("../widgets/")), reason: file.path);
      expect(source, isNot(contains("../ui/")), reason: file.path);
    }
    expect(File('lib/business.dart').readAsStringSync(),
        isNot(contains("export 'main.dart'")));
  });

  test('observer removal and disposal cannot publish stale business state', () {
    final state = ObservableState();
    var count = 0;
    void removed() {
      count += 100;
    }

    state.addListener(() {
      count++;
      state.removeListener(removed);
    });
    state.addListener(removed);
    state.notifyListeners();
    expect(count, 1);
    state.dispose();
    state.notifyListeners();
    expect(count, 1);
    expect(() => state.addListener(() {}), throwsStateError);
  });

  test(
      'pending card preview blocks confirm and a second file from changing the intent',
      () async {
    final operation = CardImportOperation(api, operationId: 'preview-race');
    final bytes = utf8.encode('{"name":"first"}');
    final pending = operation.preview(bytes, 'first.json');
    expect(operation.confirm, throwsStateError);
    await expectLater(
        operation.preview(utf8.encode('{"name":"second"}'), 'second.json'),
        throwsStateError);
    await pending;
    final saved = await operation.confirm();
    expect(saved.name, 'first');
    await expectLater(operation.preview(bytes, 'first.json'), throwsStateError);
    expect(await db.select(db.characterCards).get(), hasLength(1));
  });

  for (final count in [0, 1, 3]) {
    test('$count opening candidates are preview-only with stable source text',
        () async {
      final id = await card(
          first: count == 0 ? '' : '开场',
          alternates: count == 3 ? ['二', '三'] : []);
      final preview = await GreetingPreview.load(api, id);
      expect(preview.openings.length, count);
      preview.switchBy(1);
      expect(await db.select(db.messages).get(), isEmpty);
      expect(await db.select(db.conversations).get(), isEmpty);
      expect(preview.canSwitch, count > 1);
    });
  }

  test('macro cache and alternate-only original index survive extraction',
      () async {
    final id = await card(
        first: '',
        alternates: ['', '{{char}} 对 {{USER}} 说 {{roll:1d6}} / {{unknown}}']);
    final preview = await GreetingPreview.load(api, id);
    expect(preview.selected.alternateIndex, 1);
    expect(preview.selected.text, startsWith('林澄 对 你 说 '));
    expect(preview.selected.text, contains('{{unknown}}'));
    final seen = preview.selected.text;
    preview.switchBy(1);
    expect(preview.selected.text, seen);
    expect((await api.getCard(id))['alternate_greetings'],
        ['', '{{char}} 对 {{USER}} 说 {{roll:1d6}} / {{unknown}}']);
  });

  test(
      'first-send double submit and later replay save one greeting and one user',
      () async {
    final id = await card(alternates: ['二']);
    final preview =
        await GreetingPreview.load(api, id, operationId: 'stable-create');
    preview.switchBy(1);
    final start = GreetingStartOperation(api, preview);
    final pending = start.commit('首句');
    final duplicate = start.commit('新的输入不覆盖已冻结首句');
    final receipts = await Future.wait([pending, duplicate]);
    expect(receipts[0].sessionId, receipts[1].sessionId);
    await start.commit('另一个草稿');
    final rows = await db.select(db.messages).get();
    expect(rows.map((r) => r.content), ['二', '首句']);
    expect(await db.select(db.conversations).get(), hasLength(1));
  });

  test(
      'uncertain first-send retries exact frozen intent after post-commit receipt loss',
      () async {
    final id = await card(alternates: ['二']);
    final preview =
        await GreetingPreview.load(api, id, operationId: 'lost-receipt');
    var lose = true;
    final start = GreetingStartOperation(api, preview, startCommand: ({
      required String operationId,
      required String cardId,
      required GameChatOpening opening,
      required String initialUserMessage,
    }) async {
      final saved = await api.startGameChat(
          operationId: operationId,
          cardId: cardId,
          opening: opening,
          initialUserMessage: initialUserMessage);
      if (lose) {
        lose = false;
        throw StateError('Synthetic post-commit receipt loss');
      }
      return saved;
    });
    await expectLater(start.commit('首句'), throwsStateError);
    preview.switchBy(1);
    final receipt = await start.commit('新草稿不自动重发');
    expect(receipt.reused, isTrue);
    expect((await db.select(db.messages).get()).map((r) => r.content),
        ['夜雨', '首句']);
  });

  test(
      'first-user SQL failure rolls back whole creation; same retry commits once',
      () async {
    final id = await card();
    final start = GreetingStartOperation(
        api, await GreetingPreview.load(api, id, operationId: 'atomic-first'));
    await db.customStatement(
        "CREATE TRIGGER fail_first_user BEFORE INSERT ON messages WHEN NEW.role = 'user' BEGIN SELECT RAISE(ABORT, 'injected'); END");
    await expectLater(start.commit('首句'), throwsA(anything));
    expect(await db.select(db.conversations).get(), isEmpty);
    expect(await db.select(db.messages).get(), isEmpty);
    await db.customStatement('DROP TRIGGER fail_first_user');
    await start.commit('其他草稿');
    expect((await db.select(db.messages).get()).map((r) => r.content),
        ['夜雨', '首句']);
  });

  test(
      'card edit preserves imported unknown fields and explicit optional removal',
      () async {
    final original = {
      'name': '旧名',
      'first_mes': '开场',
      'extensions': {'foreign': 7},
      'private': '私密',
      'alternate_greetings': ['一', '二']
    };
    final id = (await api.createCard(original))['id'] as String;
    await CardEditingService(api).save(
        cardId: id,
        original: original,
        changes: {'name': ' 新名 '},
        removeKeys: ['private']);
    final saved = await api.getCard(id);
    expect(saved['name'], '新名');
    expect(saved['extensions'], {'foreign': 7});
    expect(saved['alternate_greetings'], ['一', '二']);
    expect(saved.containsKey('private'), isFalse);
    expect(original['private'], '私密');
  });

  test(
      'worldbook metadata is required and description/unknown entry fields survive edit',
      () async {
    final id =
        await api.saveWorldbook(name: '旧书', description: '原描述', entries: []);
    final service = WorldbookEditingService(api);
    await expectLater(
        service.save(
            id: id, name: '新书', description: '', entries: [], loadMode: 'auto'),
        throwsStateError);
    final meta =
        await service.load(id, scope: const WorldbookManagementScope.global());
    await service.save(
        id: id,
        name: '新书',
        description: meta['description'] as String,
        entries: [
          {
            'keys': ['rain'],
            'content': '雨',
            'unknown': 42
          }
        ],
        loadMode: 'resident');
    expect((await api.getWorldbookMeta(id))!['description'], '原描述');
    expect((await api.getWorldbook(id)).single['unknown'], 42);
  });

  test(
      'session numeric validation retains explicit auto and rejects malformed values',
      () {
    expect(
        SessionConfigurationService.validateNumbers(
            reviewInterval: '4', maxTokens: '800', contextWindow: '0'),
        isNull);
    for (final value in ['-1', 'abc', '1.5']) {
      expect(
          SessionConfigurationService.validateNumbers(
              reviewInterval: '4', maxTokens: '800', contextWindow: value),
          isNotNull);
    }
  });

  test('unedited engine sections do not override novel or carry runtime state',
      () async {
    final id = await card();
    final session = await api.startGameChat(
        operationId: 'engine-config',
        cardId: id,
        opening: GameChatOpening.none);
    final patch = await SessionConfigurationService(api)
        .enginePatch(sessionId: session.sessionId, values: {
      'choices_enabled': true,
      'director_agent_enabled': true,
      'runtime': {'secret': true}
    }, editedKeys: {
      'choices_enabled',
      'runtime'
    });
    expect(patch, {'choices_enabled': true});
  });

  test(
      'card import preview is read-only and confirm is idempotent across duplicate calls',
      () async {
    final operation = CardImportOperation(api, operationId: 'card-import');
    await operation.preview(
        utf8.encode(jsonEncode({'name': '导入卡', 'first_mes': '你好'})),
        'card.json');
    expect(await db.select(db.characterCards).get(), isEmpty);
    final results =
        await Future.wait([operation.confirm(), operation.confirm()]);
    expect(results[0].id, results[1].id);
    await operation.confirm();
    expect(await db.select(db.characterCards).get(), hasLength(1));
    expect(await db.select(db.cardArchives).get(), hasLength(1));
  });

  test(
      'backup retry retains identity for same bytes and changes it for new intent',
      () async {
    final ids = <String>[];
    var fail = true;
    final operation = BackupRestoreRequest(api,
        restoreCommand: (text, {required operationId}) async {
      ids.add(operationId);
      if (fail) {
        fail = false;
        throw StateError('Synthetic restore error');
      }
    });
    await expectLater(operation.restore(utf8.encode('{}')), throwsStateError);
    await operation.restore(utf8.encode('{}'));
    expect(ids[0], ids[1]);
    await operation.restore(utf8.encode('{"different":true}'));
    expect(ids[2], isNot(ids[1]));
  });

  test(
      'author desk request persists private author history but does not auto-apply notes',
      () async {
    final id = await card();
    final session = await api.startGameChat(
        operationId: 'author', cardId: id, opening: GameChatOpening.none);
    final model = _Model('{"reply":"建议","notes":"待审阅指令"}');
    final result = await AuthorDeskService(api, session.sessionId,
        resolver: (_) async => model).send('讨论', model: 'fixture');
    expect(result.notes, '待审阅指令');
    expect(await api.getAuthorChat(session.sessionId), hasLength(2));
    expect((await api.getAuthorDeskContext(session.sessionId))['author_notes'],
        isNot('待审阅指令'));
    expect(await db.select(db.messages).get(), isEmpty);
  });

  test(
      'chapter revision freezes original revision and rejects applying over newer body',
      () async {
    final novel = await api.createNovel(name: '写作', data: {});
    final chapter =
        await api.createChapter(novelId: novel, title: '章', content: '旧正文');
    final model = _Model('{"reply":"建议","revision":"提案正文"}');
    final service = ChapterRevisionService(api, resolver: (_) async => model);
    final proposal = await service.request(chapter, '改稿', model: 'fixture');
    expect((await api.getChapter(chapter))!['content'], '旧正文');
    await api.saveChapter(
        id: chapter,
        expectedRevision: proposal.baseRevision,
        content: '其他入口新正文');
    await expectLater(
        service.apply(proposal), throwsA(isA<ChapterConflictException>()));
    expect((await api.getChapter(chapter))!['content'], '其他入口新正文');
  });

  test(
      'model discovery additions deduplicate and keep a single default; removal clears default',
      () async {
    final service = ProviderSettingsService();
    expect(await service.addDiscoveredModels('openai', ['a', 'a', 'b']), 2);
    expect(
        (await KeyStore.readModelEntries()).where((e) => e['enabled'] == true),
        hasLength(1));
    await service.selectModel('openai:b');
    expect(await KeyStore.readDefaultModel(), 'openai:b');
    await service.removeModel('openai:b');
    expect(await KeyStore.readDefaultModel(), 'openai:a');
    expect((await KeyStore.readModelEntries()).single['id'], 'openai:a');
  });

  test('manual model becomes default and duplicate does not mutate registry',
      () async {
    final service = ProviderSettingsService();
    await service.addManualModel('openai', 'a');
    await expectLater(service.addManualModel('openai', 'a'), throwsStateError);
    await service.addManualModel('openai', 'b');
    expect(await KeyStore.readDefaultModel(), 'openai:b');
    expect(
        (await KeyStore.readModelEntries())
            .where((e) => e['enabled'] == true)
            .map((e) => e['id']),
        unorderedEquals(['openai:a', 'openai:b']));
  });

  test(
      'silently failed model persistence cannot report success; queued retry recovers',
      () async {
    var fail = true;
    final service = ProviderSettingsService(writeModelEntries: (entries) async {
      if (!fail) {
        await KeyStore.writeModelEntries(entries);
      }
    });
    await expectLater(service.addManualModel('openai', 'a'), throwsStateError);
    expect(await KeyStore.readDefaultModel(), '');
    expect(await KeyStore.readModelEntries(), isEmpty);
    fail = false;
    await service.addManualModel('openai', 'b');
    expect(await KeyStore.readDefaultModel(), 'openai:b');
    expect((await service.models()).single['id'], 'openai:b');
  });

  test(
      'author model failure leaves history untouched and permits explicit retry',
      () async {
    final id = await card();
    final session = await api.startGameChat(
        operationId: 'author-fail', cardId: id, opening: GameChatOpening.none);
    var fail = true;
    final service =
        AuthorDeskService(api, session.sessionId, resolver: (_) async {
      if (fail) {
        throw StateError('Synthetic provider failure');
      }
      return _Model('{"reply":"恢复后回复"}');
    });
    await expectLater(
        service.send('保留的输入', model: 'fixture'), throwsStateError);
    expect(await api.getAuthorChat(session.sessionId), isEmpty);
    fail = false;
    await service.send('保留的输入', model: 'fixture');
    expect(await api.getAuthorChat(session.sessionId), hasLength(2));
  });

  test(
      'legacy model migration retains base URL and does not remigrate populated registry',
      () async {
    await KeyStore.writeDefaultModel('ark:legacy');
    await KeyStore.writeBaseUrl('ark', 'https://example.invalid/v1');
    final service = ProviderSettingsService();
    await service.migrateOldDefault();
    expect(await KeyStore.readDefaultModel(), 'openai:legacy');
    expect(await KeyStore.readBaseUrl('openai'), 'https://example.invalid/v1');
    await service.addManualModel('openai', 'new');
    await service.migrateOldDefault();
    expect(await KeyStore.readDefaultModel(), 'openai:new');
  });

  test(
      'provider and global-parameter writes serialize snapshots and retain latest values',
      () async {
    final service = ProviderSettingsService();
    await Future.wait([
      service.saveConfig('openai',
          key: ' first ', url: 'https://first.invalid'),
      service.saveConfig('openai',
          key: ' second ', url: 'https://second.invalid'),
      service.saveGlobalParams(temperature: .5, topP: .9, maxTokens: 100),
      service.saveGlobalParams(temperature: .8, topP: 1, maxTokens: 800),
    ]);
    expect(await KeyStore.read('openai'), 'second');
    expect(await KeyStore.readBaseUrl('openai'), 'https://second.invalid');
    expect(jsonDecode(await KeyStore.readGlobalParams())['max_tokens'], 800);
  });

  test(
      'custom provider config, label, registration and deletion retain persistence behavior',
      () async {
    final service = ProviderSettingsService();
    await service.addCustom('custom',
        key: 'fixture', url: 'https://example.invalid', label: '名称');
    expect(await KeyStore.readCustomProviders(), ['custom']);
    expect(await KeyStore.readProviderLabel('custom'), '名称');
    await service.deleteCustom('custom');
    expect(await KeyStore.read('custom'), '');
    expect(await KeyStore.readBaseUrl('custom'), '');
    expect(await KeyStore.readCustomProviders(), isEmpty);
  });

  test(
      'theme compatibility preserves explicit system mode and existing preference IDs',
      () async {
    await KeyStoreTheme.writeMode(ThemeModePreference.system);
    await KeyStoreTheme.writePreset(ThemeColorPreset.green);
    await KeyStoreTheme.writeTextScale(1.3);
    expect(await KeyStoreTheme.readMode(), ThemeModePreference.system);
    expect(await KeyStoreTheme.readPreset(), ThemeColorPreset.green);
    expect(await KeyStoreTheme.readTextScale(), 1.3);
  });
}
