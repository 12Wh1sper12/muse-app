import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/provider_settings.dart';
import 'package:muse_app/application/worldbook_generation_session.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/resolve.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/ui/library/bookshelf_candidate_page.dart';
import 'package:muse_app/ui/muse_app.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/settings/provider_settings_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_generate_page.dart';

// This sentinel is used only with the in-memory secure-storage replacement.
const _fakeKey = 'synthetic-only-not-a-credential';
const _model = 'opencode:deepseek-v4.1-flash';
const _url = 'https://opencode.ai/inference/go/openai/v1';

class _ThrowingService extends ProviderSettingsService {
  @override
  Future<void> addCustom(String provider,
      {required String key, required String url, String label = ''}) async {
    throw StateError(key);
  }
}

class _GatedService extends ProviderSettingsService {
  final gate = Completer<void>();
  int calls = 0;
  @override
  Future<void> addCustom(String provider,
      {required String key, required String url, String label = ''}) async {
    calls++;
    await gate.future;
    await super.addCustom(provider, key: key, url: url, label: label);
  }
}

class _DiscoveryService extends ProviderSettingsService {
  _DiscoveryService({this.results = const [], this.gate, this.error});

  final List<String> results;
  final Completer<List<String>>? gate;
  final Object? error;
  int discoverCalls = 0;
  String? provider;
  String? baseUrl;
  String? apiKey;

  @override
  Future<List<String>> discoverWith({
    required String provider,
    required String baseUrl,
    required String apiKey,
  }) {
    discoverCalls++;
    this.provider = provider;
    this.baseUrl = baseUrl;
    this.apiKey = apiKey;
    if (error != null) throw error!;
    return gate?.future ?? Future.value(results);
  }
}

const _a2Secret = 'sentinel-a2-secret';

class _CountingStore extends FlutterSecureStoragePlatform {
  _CountingStore(Map<String, String> initial)
      : data = Map<String, String>.from(initial);

  final Map<String, String> data;
  int writes = 0;
  final List<String> attempts = [];
  final Set<String> failWrites = {};
  final Set<String> failReadsAfterWrite = {};
  final Set<String> armed = {};

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async =>
      data.containsKey(key);

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async {
    attempts.add('delete:$key');
    writes++;
    if (failWrites.contains(key)) {
      throw PlatformException(
        code: 'synthetic_platform_fault',
        message: 'synthetic_platform_fault',
        details: 'synthetic_platform_details',
      );
    }
    data.remove(key);
    if (failReadsAfterWrite.contains(key)) {
      armed.add(key);
    }
  }

  @override
  Future<void> deleteAll({required Map<String, String> options}) async {
    attempts.add('deleteAll');
    writes++;
    data.clear();
  }

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async {
    if (armed.remove(key)) {
      throw PlatformException(
        code: 'synthetic_platform_fault',
        message: 'synthetic_platform_fault',
        details: 'synthetic_platform_details',
      );
    }
    return data[key];
  }

  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) async =>
      Map<String, String>.from(data);

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    attempts.add('write:$key');
    writes++;
    if (failWrites.contains(key)) {
      throw PlatformException(
        code: 'synthetic_platform_fault',
        message: 'synthetic_platform_fault',
        details: 'synthetic_platform_details',
      );
    }
    data[key] = value;
    if (failReadsAfterWrite.contains(key)) {
      armed.add(key);
    }
  }
}

class _LeakWatch {
  final List<String> logs = [];
  final void Function(String?, {int? wrapWidth}) _debug = debugPrint;
  final void Function(FlutterErrorDetails)? _error = FlutterError.onError;

  _LeakWatch() {
    debugPrint = (String? message, {int? wrapWidth}) {
      logs.add(message ?? '');
    };
    FlutterError.onError = (FlutterErrorDetails details) {
      logs.add(details.exceptionAsString());
    };
  }

  void restore() {
    debugPrint = _debug;
    FlutterError.onError = _error;
  }

  bool contains(String needle) => logs.any((line) => line.contains(needle));
}

class _StrictGate extends ProviderSettingsService {
  int strictCalls = 0;
  int looseCalls = 0;
  int manualCalls = 0;
  int selectCalls = 0;

  @override
  Future<List<Map<String, dynamic>>> models() async {
    looseCalls++;
    return [
      {
        'id': _model,
        'provider': 'opencode',
        'model': 'deepseek-v4.1-flash',
        'enabled': true,
      }
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> modelsStrict() async {
    strictCalls++;
    throw StateError('model registry unavailable');
  }

  @override
  Future<void> addManualModel(String provider, String model) async {
    manualCalls++;
    await super.addManualModel(provider, model);
  }

  @override
  Future<void> selectModel(String id, {bool enabled = true}) async {
    selectCalls++;
    await super.selectModel(id, enabled: enabled);
  }
}

_CountingStore _installStore(Map<String, String> initial) {
  final store = _CountingStore(initial);
  FlutterSecureStoragePlatform.instance = store;
  addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
  return store;
}

bool _textsContain(WidgetTester tester, String needle) {
  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    final value = text.data ?? text.textSpan?.toPlainText() ?? '';
    if (value.contains(needle)) return true;
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
  });
  tearDown(() => db.close());

  Finder field(String id) => find.byKey(Key('provider-$id'));
  Future<void> settle(WidgetTester t) async {
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await t.pumpAndSettle();
    await t.tap(finder);
    await settle(t);
  }

  Future<void> mount(WidgetTester t, {ProviderSettingsService? service}) async {
    await t.pumpWidget(MaterialApp(
        theme: museTheme(), home: ProviderSettingsPage(service: service)));
    await settle(t);
  }

  Future<void> enter(WidgetTester t, String id, String text) async {
    await t.ensureVisible(field(id));
    await t.enterText(field(id), text);
  }

  Future<void> fill(WidgetTester t) async {
    await enter(t, 'id', 'opencode');
    await enter(t, 'label', 'OpenCode Go');
    await enter(t, 'url', _url);
    await enter(t, 'key', _fakeKey);
    await enter(t, 'model', 'deepseek-v4.1-flash');
  }

  void noSecretEcho(WidgetTester t) {
    // Boolean assertions keep the sentinel out of matcher failure diagnostics.
    expect(
        t
            .widget<TextField>(find.descendant(
                of: field('key'), matching: find.byType(TextField)))
            .obscureText,
        isTrue);
    expect(
        t.widgetList<Text>(find.byType(Text)).every((text) =>
            !(text.data ?? text.textSpan?.toPlainText() ?? '')
                .contains(_fakeKey)),
        isTrue,
        reason: 'A credential must never appear in visible text');
  }

  testWidgets('fetch models selects into draft without saving', (t) async {
    final service = _DiscoveryService(
        results: const ['cn:deepseek-v4.1-flash', 'llama3:8b']);
    await mount(t, service: service);
    await enter(t, 'id', '  opencode  ');
    await enter(t, 'url', '  https://draft.example/v1  ');
    await enter(t, 'key', '  unsaved-key  ');
    await enter(t, 'model', 'manual-model');

    await tap(t, field('fetch-models'));
    expect(find.text('选择模型'), findsOneWidget);
    await tap(t, find.text('llama3:8b'));
    await tap(t, find.text('确认所选模型'));

    expect(service.discoverCalls, 1);
    expect(service.provider, 'opencode');
    expect(service.baseUrl, 'https://draft.example/v1');
    expect(service.apiKey, 'unsaved-key');
    expect(
        t.widget<TextFormField>(field('model')).controller!.text, 'llama3:8b');
    expect(await KeyStore.readCustomProviders(), isEmpty);
    expect(await KeyStore.readModelEntries(), isEmpty);
    expect(await KeyStore.readDefaultModel(), isEmpty);
  });

  testWidgets(
      'Ollama selects a batch and reads back the complete default model tag',
      (t) async {
    final discovery =
        _DiscoveryService(results: const ['llama3:8b', 'qwen:7b']);
    await mount(t, service: discovery);
    await tap(t, find.byKey(const Key('provider-preset-ollama')));
    await tap(t, field('fetch-models'));
    await tap(t, find.text('qwen:7b'));
    await tap(t, find.text('llama3:8b'));
    await tap(t, find.text('确认所选模型'));
    await tap(t, field('save'));
    expect(discovery.provider, 'ollama');
    expect(discovery.baseUrl, 'http://127.0.0.1:11434/v1');
    expect(discovery.apiKey, 'ollama');
    expect(await discovery.defaultModelStrict(), 'ollama:qwen:7b');
    final models = await discovery.modelsStrict();
    expect(
        models
            .where((model) => model['enabled'] == true)
            .map((model) => model['id']),
        unorderedEquals(['ollama:llama3:8b', 'ollama:qwen:7b']));
  });

  testWidgets('empty fetch result keeps manual model and shows status',
      (t) async {
    final service = _DiscoveryService();
    await mount(t, service: service);
    await enter(t, 'id', 'opencode');
    await enter(t, 'url', 'https://draft.example/v1');
    await enter(t, 'key', 'unsaved-key');
    await enter(t, 'model', 'manual-model');

    await tap(t, field('fetch-models'));

    expect(t.widget<Text>(find.byKey(const Key('provider-status'))).data,
        '未获取到模型列表，请检查 Base URL 与 API key，或稍后重试');
    expect(t.widget<TextFormField>(field('model')).controller!.text,
        'manual-model');
  });

  testWidgets('incomplete fetch fields show prerequisite without service call',
      (t) async {
    final service = _DiscoveryService(results: const ['one']);
    await mount(t, service: service);
    await enter(t, 'id', 'opencode');
    await enter(t, 'model', 'manual-model');

    await tap(t, field('fetch-models'));

    expect(t.widget<Text>(find.byKey(const Key('provider-status'))).data,
        '先填写 Provider ID、Base URL 和 API key 再拉取');
    expect(service.discoverCalls, 0);
    expect(t.widget<TextFormField>(field('model')).controller!.text,
        'manual-model');
  });

  testWidgets('colon provider uses existing validation copy without fetch',
      (t) async {
    final service = _DiscoveryService(results: const ['one']);
    await mount(t, service: service);
    await enter(t, 'id', 'bad:provider');
    await enter(t, 'url', 'https://draft.example/v1');
    await enter(t, 'key', 'unsaved-key');

    await tap(t, field('fetch-models'));

    expect(t.widget<Text>(find.byKey(const Key('provider-status'))).data,
        'Provider ID 不能包含冒号');
    expect(service.discoverCalls, 0);
  });

  testWidgets('fetching disables duplicate fetch and shows progress',
      (t) async {
    final gate = Completer<List<String>>();
    final service = _DiscoveryService(gate: gate);
    await mount(t, service: service);
    await enter(t, 'id', 'opencode');
    await enter(t, 'url', 'https://draft.example/v1');
    await enter(t, 'key', 'unsaved-key');

    await t.ensureVisible(field('fetch-models'));
    await t.pumpAndSettle();
    await t.tap(field('fetch-models'));
    await t.pump();

    expect(find.text('拉取中…'), findsOneWidget);
    expect(t.widget<OutlinedButton>(field('fetch-models')).onPressed, isNull);
    expect(service.discoverCalls, 1);
    gate.complete(const ['one']);
    await settle(t);
    await tap(t, find.text('取消'));
  });

  testWidgets('fetch exception shows only classified status', (t) async {
    final service =
        _DiscoveryService(error: StateError('synthetic sensitive detail'));
    await mount(t, service: service);
    await enter(t, 'id', 'opencode');
    await enter(t, 'url', 'https://draft.example/v1');
    await enter(t, 'key', 'unsaved-key');

    await tap(t, field('fetch-models'));

    expect(t.widget<Text>(find.byKey(const Key('provider-status'))).data,
        '未获取到模型列表，请检查 Base URL 与 API key，或稍后重试');
    expect(find.textContaining('synthetic sensitive detail'), findsNothing);
    expect(find.textContaining('StateError'), findsNothing);
  });

  testWidgets('production tabs open settings and preserve the works tab',
      (t) async {
    await t.pumpWidget(
        MuseApp(legacyHome: true, api: api, versionHistory: MessageVersionHistory(db)));
    await settle(t);
    await tap(t, find.widgetWithText(NavigationDestination, '作品'));
    final shelf = t.element(find.byType(BookshelfCandidatePage));
    await tap(t, find.byTooltip('设置').hitTestable());
    await tap(t, find.byKey(const Key('settings-model-service')));
    expect(find.byType(ProviderSettingsPage), findsOneWidget);
    await fill(t);
    await tap(t, field('save'));
    expect(find.text('已保存，默认模型：$_model'), findsOneWidget);
    expect(await defaultModelName(), _model);
    await t.pageBack();
    await settle(t);
    await t.pageBack();
    await settle(t);
    expect(identical(t.element(find.byType(BookshelfCandidatePage)), shelf),
        isTrue);
  });

  testWidgets(
      'sample saves through service, readback and generation UI without sending',
      (t) async {
    await mount(t);
    await fill(t);
    noSecretEcho(t);
    await tap(t, field('save'));
    expect(find.text('已保存，默认模型：$_model'), findsOneWidget);
    final service = ProviderSettingsService();
    expect(await service.customProviders(), ['opencode']);
    final config = await service.config('opencode');
    expect(config.url, _url);
    expect(config.label, 'OpenCode Go');
    expect(config.key == _fakeKey, isTrue, reason: 'Synthetic secret readback');
    expect(await defaultModelName(), _model);
    expect((await service.models()).single['id'], _model);
    expect(
        t.widget<TextFormField>(field('key')).controller!.text.isEmpty, isTrue);
    noSecretEcho(t);
    final controller = WorldbookGenerationController(
        api: api, novelId: 'unused', novelName: 'fixture');
    final outbound = await controller.describeOutbound();
    expect(outbound.configuredModelName, _model);
    expect(outbound.provider, 'opencode');
    expect(outbound.model, 'deepseek-v4.1-flash');
    controller.dispose();
    await t.pumpWidget(MaterialApp(
        theme: museTheme(),
        home: WorldbookGeneratePage(
            api: api, novelId: 'unused', novelName: 'fixture')));
    await settle(t);
    expect(find.textContaining('opencode').evaluate().isNotEmpty, isTrue);
    expect(find.textContaining('deepseek-v4.1-flash').evaluate().isNotEmpty,
        isTrue);
    // No generate/send action is invoked; resolution alone does not use HTTP.
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('empty required fields perform no persistence', (t) async {
    await mount(t);
    await tap(t, field('save'));
    expect(find.text('请填写此项'), findsNWidgets(4));
    expect(await KeyStore.readCustomProviders(), isEmpty);
    expect(await KeyStore.readModelEntries(), isEmpty);
    expect(await KeyStore.readDefaultModel(), isEmpty);
  });

  testWidgets('colon provider and whitespace model are rejected', (t) async {
    await mount(t);
    await fill(t);
    await enter(t, 'id', 'bad:provider');
    await enter(t, 'model', '   ');
    await tap(t, field('save'));
    expect(find.text('Provider ID 不能包含冒号'), findsOneWidget);
    expect(find.text('请填写此项'), findsOneWidget);
    expect(await KeyStore.readCustomProviders(), isEmpty);
    expect(await KeyStore.readModelEntries(), isEmpty);
  });

  testWidgets('invalid or credential-bearing base URL cannot save', (t) async {
    await mount(t);
    await fill(t);
    for (final url in [
      'invalid',
      'file:///tmp',
      'https://user:fixture@example.invalid/v1',
      'https://example.invalid/v1?token=fixture'
    ]) {
      await enter(t, 'url', url);
      await tap(t, field('save'));
      expect(find.text('请填写不含凭据、查询参数或片段的 HTTP(S) 地址'), findsOneWidget);
      expect(await KeyStore.readCustomProviders(), isEmpty);
    }
  });

  testWidgets('repeat save reselects existing model with no duplicates',
      (t) async {
    await mount(t);
    await fill(t);
    await tap(t, field('save'));
    await ProviderSettingsService().addManualModel('other', 'model');
    await enter(t, 'label', '');
    await enter(t, 'key', _fakeKey);
    await tap(t, field('save'));
    expect(find.text('已保存，默认模型：$_model'), findsOneWidget);
    final models = await KeyStore.readModelEntries();
    expect(models, hasLength(2));
    expect(models.where((m) => m['id'] == _model), hasLength(1));
    expect(models.where((m) => m['enabled'] == true).map((m) => m['id']),
        unorderedEquals([_model, 'other:model']));
    expect(await KeyStore.readDefaultModel(), _model);
    expect(await KeyStore.readProviderLabel('opencode'), isEmpty);
    expect(await KeyStore.readCustomProviders(), ['opencode']);
  });

  testWidgets('exception content is hidden and no success is displayed',
      (t) async {
    await mount(t, service: _ThrowingService());
    await fill(t);
    await tap(t, field('save'));
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(find.textContaining('已保存'), findsNothing);
    noSecretEcho(t);
    expect(
        t.widget<TextFormField>(field('key')).controller!.text.isEmpty, isTrue);
  });

  testWidgets(
      'silent persistence failure is visible and explicit retry recovers',
      (t) async {
    var fail = true;
    final service = ProviderSettingsService(writeModelEntries: (entries) async {
      if (!fail) await KeyStore.writeModelEntries(entries);
    });
    await mount(t, service: service);
    await fill(t);
    await tap(t, field('save'));
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(find.textContaining('已保存'), findsNothing);
    expect(await KeyStore.readDefaultModel(), isEmpty);
    expect(await service.models(), isEmpty);
    noSecretEcho(t);
    fail = false;
    await enter(t, 'key', _fakeKey);
    await tap(t, field('save'));
    expect(find.text('已保存，默认模型：$_model'), findsOneWidget);
    expect((await service.models()).single['id'], _model);
  });

  testWidgets('saving disables duplicate submission and editing', (t) async {
    final service = _GatedService();
    await mount(t, service: service);
    await fill(t);
    await tap(t, field('save'));
    expect(find.text('保存中…'), findsOneWidget);
    expect(t.widget<FilledButton>(field('save')).onPressed, isNull);
    expect(t.widget<OutlinedButton>(field('fetch-models')).onPressed, isNull);
    expect(t.widget<TextFormField>(field('id')).enabled, isFalse);
    expect(service.calls, 1);
    service.gate.complete();
    await settle(t);
    expect(find.text('已保存，默认模型：$_model'), findsOneWidget);
    expect((await service.models()), hasLength(1));
  });

  testWidgets('small screen and large text can reach save and validation',
      (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await mount(t);
    await fill(t);
    await t.scrollUntilVisible(field('save'), 500,
        scrollable: find.byType(Scrollable).first);
    final save = t.widget<FilledButton>(field('save')).onPressed;
    expect(save, isNotNull);
    save!();
    await settle(t);
    expect(find.text('已保存，默认模型：$_model'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('A2 provider success clears the key field', (t) async {
    final watch = _LeakWatch();
    try {
      await mount(t);
      await fill(t);
      await enter(t, 'key', _a2Secret);
      await tap(t, field('save'));
      expect(find.text('已保存，默认模型：$_model'), findsOneWidget);
      expect(t.widget<TextFormField>(field('key')).controller!.text.isEmpty,
          isTrue);
      expect(_textsContain(t, _a2Secret), isFalse);
      expect(await KeyStore.read('opencode') == _a2Secret, isTrue,
          reason: 'submitted key was stored');
      expect(watch.contains(_a2Secret), isFalse);
      expect(watch.contains('PlatformException'), isFalse);
    } finally {
      watch.restore();
    }
  });

  testWidgets('A2 provider partial failure clears the key and names phases',
      (t) async {
    final watch = _LeakWatch();
    try {
      final store = _installStore({});
      store.failWrites.add('provider_label_opencode');
      await mount(t);
      await fill(t);
      await enter(t, 'key', _a2Secret);
      await tap(t, field('save'));
      expect(find.text('保存失败。已写入：密钥是否已写入、接口地址。未写入：显示名。请重新填写 API key。'),
          findsOneWidget);
      expect(find.textContaining('全部失败'), findsNothing);
      expect(find.textContaining('全部成功'), findsNothing);
      expect(find.textContaining('设置未改动'), findsNothing);
      expect(find.textContaining('SettingsWriteException'), findsNothing);
      expect(find.textContaining('outcome='), findsNothing);
      expect(t.widget<TextFormField>(field('key')).controller!.text.isEmpty,
          isTrue);
      expect(_textsContain(t, _a2Secret), isFalse);
      expect((t.widget<FilledButton>(field('save')).child as Text).data,
          '保存并设为默认模型');
      expect(store.writes, greaterThan(0));
      expect(watch.contains(_a2Secret), isFalse);
      expect(watch.contains('PlatformException'), isFalse);
    } finally {
      watch.restore();
    }
  });

  testWidgets('A2 provider unverified save clears the key and asks to reload',
      (t) async {
    final watch = _LeakWatch();
    try {
      final store = _installStore({});
      store.failReadsAfterWrite.add('base_url_opencode');
      await mount(t);
      await fill(t);
      await enter(t, 'key', _a2Secret);
      await tap(t, field('save'));
      expect(find.text('保存结果未能确认，请重新加载后重新填写 API key。'), findsOneWidget);
      expect(find.textContaining('全部失败'), findsNothing);
      expect(find.textContaining('全部成功'), findsNothing);
      expect(find.textContaining('设置未改动'), findsNothing);
      expect(find.textContaining('SettingsWriteException'), findsNothing);
      expect(t.widget<TextFormField>(field('key')).controller!.text.isEmpty,
          isTrue);
      expect(_textsContain(t, _a2Secret), isFalse);
      expect((t.widget<FilledButton>(field('save')).child as Text).data,
          '保存并设为默认模型');
      expect(watch.contains(_a2Secret), isFalse);
      expect(watch.contains('PlatformException'), isFalse);
    } finally {
      watch.restore();
    }
  });

  testWidgets('A2 provider pre-write failure leaves storage unwritten',
      (t) async {
    final watch = _LeakWatch();
    try {
      final store = _installStore({'custom_providers': '{'});
      await mount(t);
      await fill(t);
      await enter(t, 'key', _a2Secret);
      await tap(t, field('save'));
      expect(find.text('保存失败，设置未改动。请重新填写 API key。'), findsOneWidget);
      expect(find.textContaining('全部失败'), findsNothing);
      expect(find.textContaining('全部成功'), findsNothing);
      expect(find.textContaining('已写入：'), findsNothing);
      expect(store.writes, 0);
      expect(store.attempts, isEmpty);
      expect(store.data['custom_providers'], '{');
      expect(store.data.containsKey('api_key_opencode'), isFalse);
      expect(t.widget<TextFormField>(field('key')).controller!.text.isEmpty,
          isTrue);
      expect(_textsContain(t, _a2Secret), isFalse);
      expect(watch.contains(_a2Secret), isFalse);
      expect(watch.contains('PlatformException'), isFalse);
    } finally {
      watch.restore();
    }
  });

  testWidgets('A2 provider stops when modelsStrict fails', (t) async {
    final watch = _LeakWatch();
    try {
      final service = _StrictGate();
      await mount(t, service: service);
      await fill(t);
      await enter(t, 'key', _a2Secret);
      await tap(t, field('save'));
      expect(service.strictCalls, greaterThan(0));
      expect(service.looseCalls, 0);
      expect(service.manualCalls, 0);
      expect(service.selectCalls, 0);
      expect(find.textContaining('已保存'), findsNothing);
      expect(t.widget<TextFormField>(field('key')).controller!.text.isEmpty,
          isTrue);
      expect(_textsContain(t, _a2Secret), isFalse);
      expect(watch.contains(_a2Secret), isFalse);
    } finally {
      watch.restore();
    }
  });
}
