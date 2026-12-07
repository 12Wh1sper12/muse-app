import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/provider_settings.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/settings/app_version.dart';
import 'package:muse_app/ui/settings/settings_hub_page.dart';

const _errorTextForTest = '设置读取失败，请稍后重试。';

class _DiscoveryService extends ProviderSettingsService {
  int discoverCalls = 0;
  int importCalls = 0;
  Map<String, List<String>> discoveredByProvider = const {};
  Map<String, Future<List<String>>> pendingByProvider = const {};
  @override
  Future<List<String>> discover(String provider) async {
    discoverCalls++;
    if (pendingByProvider.containsKey(provider)) {
      return pendingByProvider[provider]!;
    }
    return discoveredByProvider[provider] ??
        const ['fixture-model-a', 'fixture-model-b'];
  }

  @override
  Future<int> addDiscoveredModels(String provider, List<String> models) {
    importCalls++;
    return super.addDiscoveredModels(provider, models);
  }
}

class _StrictReadService extends ProviderSettingsService {
  bool failProviders = false;
  bool failModels = false;
  bool failDefault = false;
  bool failOperation = false;

  @override
  Future<void> deleteCustom(String provider) async {
    if (failOperation) throw StateError('operation unavailable');
    return super.deleteCustom(provider);
  }

  @override
  Future<void> removeModel(String id) async {
    if (failOperation) throw StateError('operation unavailable');
    return super.removeModel(id);
  }

  @override
  Future<List<String>> customProvidersStrict() async {
    if (failProviders) throw StateError('provider registry unavailable');
    return super.customProvidersStrict();
  }

  @override
  Future<List<Map<String, dynamic>>> modelsStrict() async {
    if (failModels) throw StateError('model registry unavailable');
    return super.modelsStrict();
  }

  @override
  Future<String> defaultModelStrict() async {
    if (failDefault) throw StateError('default model unavailable');
    return super.defaultModelStrict();
  }
}

class _PendingDefaultService extends ProviderSettingsService {
  final Completer<String> pendingDefault = Completer<String>();

  @override
  Future<String> defaultModelStrict() => pendingDefault.future;
}

class _ConfigFailureService extends ProviderSettingsService {
  bool fail = true;

  @override
  Future<({String key, String url, String label})> config(String provider) {
    if (fail) return Future.error(StateError('config unavailable'));
    return super.config(provider);
  }
}

class _SaveFailureService extends ProviderSettingsService {
  bool fail = true;

  @override
  Future<void> saveConfig(String provider,
      {required String key, required String url, String? customLabel}) async {
    if (fail) throw StateError('save unavailable');
    await super
        .saveConfig(provider, key: key, url: url, customLabel: customLabel);
  }
}

class _ManualFailureService extends ProviderSettingsService {
  @override
  Future<void> addManualModel(String provider, String model) async {
    throw StateError('synthetic storage failure');
  }
}

class _ToggleControlService extends ProviderSettingsService {
  Completer<void>? pendingToggle;
  bool failToggle = false;
  int toggleCalls = 0;

  @override
  Future<void> setModelEnabled(String id, bool enabled) async {
    toggleCalls++;
    if (failToggle) throw StateError('synthetic toggle failure');
    final pending = pendingToggle;
    if (pending != null) await pending.future;
    await super.setModelEnabled(id, enabled);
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

  void resetFaults() {
    failWrites.clear();
    failReadsAfterWrite.clear();
    armed.clear();
  }

  Never _fault() {
    throw PlatformException(
      code: 'synthetic_platform_fault',
      message: 'synthetic_platform_fault',
      details: 'synthetic_platform_details',
    );
  }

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
      _fault();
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
      _fault();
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
      _fault();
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

class _ReloadCountService extends ProviderSettingsService {
  int providerLoads = 0;
  int modelLoads = 0;
  bool failProviders = false;
  bool failModels = false;

  @override
  Future<List<String>> customProvidersStrict() async {
    providerLoads++;
    if (failProviders) {
      throw StateError('provider registry unavailable');
    }
    return super.customProvidersStrict();
  }

  @override
  Future<List<Map<String, dynamic>>> modelsStrict() async {
    modelLoads++;
    if (failModels) {
      throw StateError('model registry unavailable');
    }
    return super.modelsStrict();
  }
}

class _ManualReportService extends ProviderSettingsService {
  SettingsWriteException? failure;

  @override
  Future<void> addManualModel(String provider, String model) async {
    final error = failure;
    if (error != null) {
      throw error;
    }
    await super.addManualModel(provider, model);
  }
}

class _ImportReportService extends _DiscoveryService {
  SettingsWriteException? importFailure;
  int modelLoads = 0;

  @override
  Future<int> addDiscoveredModels(String provider, List<String> models) {
    importCalls++;
    final error = importFailure;
    if (error != null) {
      throw error;
    }
    return super.addDiscoveredModels(provider, models);
  }

  @override
  Future<List<Map<String, dynamic>>> modelsStrict() {
    modelLoads++;
    return super.modelsStrict();
  }
}

class _GlobalReportService extends ProviderSettingsService {
  SettingsWriteException? failure;

  @override
  Future<void> saveGlobalParams(
      {required double temperature,
      required double topP,
      required int maxTokens}) async {
    final error = failure;
    if (error != null) {
      throw error;
    }
    await super.saveGlobalParams(
        temperature: temperature, topP: topP, maxTokens: maxTokens);
  }
}

class _DeleteReportService extends ProviderSettingsService {
  SettingsWriteException? failure;

  @override
  Future<void> deleteCustom(String provider) async {
    final error = failure;
    if (error != null) {
      throw error;
    }
    await super.deleteCustom(provider);
  }
}

_CountingStore _installStore(Map<String, String> initial) {
  final store = _CountingStore(initial);
  FlutterSecureStoragePlatform.instance = store;
  addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
  return store;
}

SettingsWriteException _report(
        Map<SettingsKeyPhase, SettingsKeyResult> phases) =>
    SettingsWriteException(SettingsWriteReport(phases));

bool _textsContain(WidgetTester tester, String needle) {
  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    final value = text.data ?? text.textSpan?.toPlainText() ?? '';
    if (value.contains(needle)) return true;
  }
  return false;
}

String _buttonLabel(WidgetTester tester, Key key) {
  final finder =
      find.descendant(of: find.byKey(key), matching: find.byType(Text));
  return tester.widget<Text>(finder).data ?? '';
}

String _editorKey(WidgetTester tester) => tester
    .widget<TextFormField>(find.byKey(const Key('provider-edit-key')))
    .controller!
    .text;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<void> mount(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(MaterialApp(theme: museTheme(), home: child));
    await tester.pumpAndSettle();
  }

  void narrow150(WidgetTester tester) {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  testWidgets('settings hub exposes four sections and reading preferences',
      (tester) async {
    await mount(tester, const SettingsHubPage());
    expect(find.text('模型服务与默认模型'), findsOneWidget);
    expect(find.byKey(const Key('settings-model-service')), findsOneWidget);
    expect(find.byKey(const Key('settings-global-params')), findsOneWidget);
    expect(find.text('阅读与写作外观'), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings-reading')));
    await tester.pumpAndSettle();
    expect(find.text('纯文本阅读'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text(museAppVersion), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text(museAppVersion), findsOneWidget);
  });

  testWidgets('provider list shows safe status, edits, tests, deletes and adds',
      (tester) async {
    final service = _DiscoveryService();
    await service.addCustom('fixture',
        key: 'mock', url: 'https://fixture.invalid/v1', label: 'Fixture');
    await service.addManualModel('fixture', 'model-a');
    await mount(tester, ProviderListPage(service: service));
    expect(find.text('fixture · Fixture'), findsOneWidget);
    expect(find.textContaining('https://fixture.invalid/v1'), findsOneWidget);
    expect(find.textContaining('API key：已配置'), findsOneWidget);
    expect(find.text('mock'), findsNothing);

    await tester.tap(find.byKey(const Key('provider-test-fixture')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();
    expect(service.discoverCalls, 1);
    expect(find.text('获取到 2 个模型'), findsOneWidget);

    await tester.tap(find.byKey(const Key('provider-edit-fixture')));
    await tester.pumpAndSettle();
    expect(find.text('fixture'), findsOneWidget);
    expect(find.text('Fixture'), findsOneWidget);
    expect(find.text('留空＝保持现有 key；密钥不会回填。'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('provider-delete-fixture')));
    await tester.pumpAndSettle();
    expect(find.text('删除后不可恢复：API key、Base URL 与显示名将被清除；模型条目需在『模型列表』中单独删除。'),
        findsOneWidget);
    await tester.tap(find.text('确认删除'));
    await tester.pumpAndSettle();
    expect(find.text('尚未配置 Provider。'), findsOneWidget);

    await tester.tap(find.byKey(const Key('provider-add')));
    await tester.pumpAndSettle();
    expect(find.text('模型服务设置'), findsOneWidget);
  });

  testWidgets(
      'provider list clears stale rows on strict read failure and retries',
      (tester) async {
    final service = _StrictReadService();
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(tester, ProviderListPage(service: service));
    expect(find.textContaining('fixture · fixture'), findsOneWidget);

    service.failProviders = true;
    await tester.drag(find.byType(Scrollable), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.text('fixture · fixture'), findsNothing);
    expect(find.text(_errorTextForTest), findsOneWidget);
    expect(find.byKey(const Key('provider-list-retry')), findsOneWidget);
    expect(
        tester
            .widget<FloatingActionButton>(find.byKey(const Key('provider-add')))
            .onPressed,
        isNull);

    service.failProviders = false;
    await tester.tap(find.byKey(const Key('provider-list-retry')));
    await tester.pumpAndSettle();
    expect(find.textContaining('fixture · fixture'), findsOneWidget);
    expect(
        tester
            .widget<FloatingActionButton>(find.byKey(const Key('provider-add')))
            .onPressed,
        isNotNull);
  });

  testWidgets(
      'model list clears stale state on strict read failure and retries',
      (tester) async {
    final service = _StrictReadService();
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await service.addManualModel('fixture', 'model-a');
    await mount(tester, ModelListPage(service: service));
    expect(find.text('fixture:model-a'), findsOneWidget);

    service.failModels = true;
    await tester.drag(find.byType(Scrollable), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.text('fixture:model-a'), findsNothing);
    expect(find.text(_errorTextForTest), findsOneWidget);
    expect(find.byKey(const Key('model-list-retry')), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('model-manual-add')))
            .onPressed,
        isNull);
    expect(
        tester
            .widget<OutlinedButton>(
                find.byKey(const Key('model-discover-import')))
            .onPressed,
        isNull);

    service.failModels = false;
    await tester.tap(find.byKey(const Key('model-list-retry')));
    await tester.pumpAndSettle();
    expect(find.text('fixture:model-a'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('model-manual-add')))
            .onPressed,
        isNotNull);
    expect(
        tester
            .widget<OutlinedButton>(
                find.byKey(const Key('model-discover-import')))
            .onPressed,
        isNotNull);
  });

  testWidgets(
      'model list treats default read failure as failed state and recovers',
      (tester) async {
    final service = _StrictReadService();
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await service.addManualModel('fixture', 'model-a');
    await mount(tester, ModelListPage(service: service));
    expect(find.text('fixture:model-a'), findsOneWidget);

    service.failDefault = true;
    await tester.drag(find.byType(Scrollable), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.text('fixture:model-a'), findsNothing);
    expect(find.text(_errorTextForTest), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('model-manual-add')))
            .onPressed,
        isNull);
    expect(
        tester
            .widget<OutlinedButton>(
                find.byKey(const Key('model-discover-import')))
            .onPressed,
        isNull);

    service.failDefault = false;
    await tester.tap(find.byKey(const Key('model-list-retry')));
    await tester.pumpAndSettle();
    expect(find.text('fixture:model-a'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('model-manual-add')))
            .onPressed,
        isNotNull);
  });

  testWidgets(
      'settings hub distinguishes default read failure from empty state',
      (tester) async {
    final service = _StrictReadService();
    await mount(tester, SettingsHubPage(service: service));
    expect(find.text('当前默认模型：未设置'), findsOneWidget);

    service.failDefault = true;
    await mount(tester, SettingsHubPage(service: service));
    expect(find.text('默认模型读取失败，请重试'), findsOneWidget);
    expect(find.text('当前默认模型：未设置'), findsNothing);
  });

  testWidgets('settings hub shows waiting state until default read settles',
      (tester) async {
    final service = _PendingDefaultService();
    await tester.pumpWidget(MaterialApp(
        theme: museTheme(), home: SettingsHubPage(service: service)));
    await tester.pump();
    final waitingTile = tester.widget<DenovaGroupedRow>(
        find.byKey(const Key('settings-model-service')));
    expect(waitingTile.subtitle, '正在读取默认模型…');
    expect(find.text('正在读取默认模型…'), findsOneWidget);
    expect(find.text('当前默认模型：未设置'), findsNothing);
    expect(find.text('默认模型读取失败，请重试'), findsNothing);

    service.pendingDefault.complete('');
    await tester.pumpAndSettle();
    expect(find.text('正在读取默认模型…'), findsNothing);
    expect(find.text('当前默认模型：未设置'), findsOneWidget);
    expect(find.text('默认模型读取失败，请重试'), findsNothing);

    final valued = _PendingDefaultService();
    await tester.pumpWidget(MaterialApp(
        theme: museTheme(), home: SettingsHubPage(service: valued)));
    await tester.pump();
    expect(find.text('正在读取默认模型…'), findsOneWidget);
    expect(find.text('当前默认模型：fixture:model-a'), findsNothing);
    valued.pendingDefault.complete('fixture:model-a');
    await tester.pumpAndSettle();
    expect(find.text('正在读取默认模型…'), findsNothing);
    expect(find.text('当前默认模型：fixture:model-a'), findsOneWidget);
    expect(find.text('当前默认模型：未设置'), findsNothing);
    expect(find.text('默认模型读取失败，请重试'), findsNothing);
  });

  testWidgets('provider operation failure keeps add enabled', (tester) async {
    final service = _StrictReadService()..failOperation = true;
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(tester, ProviderListPage(service: service));
    await tester.tap(find.byKey(const Key('provider-delete-fixture')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认删除'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('provider-list-notice')), findsOneWidget);
    expect(
        tester
            .widget<FloatingActionButton>(find.byKey(const Key('provider-add')))
            .onPressed,
        isNotNull);
  });

  testWidgets('model operation failure keeps add and discovery enabled',
      (tester) async {
    final service = _StrictReadService()..failOperation = true;
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await service.addManualModel('fixture', 'model-a');
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-delete-fixture:model-a')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认删除'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('model-list-notice')), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('model-manual-add')))
            .onPressed,
        isNotNull);
    expect(
        tester
            .widget<OutlinedButton>(
                find.byKey(const Key('model-discover-import')))
            .onPressed,
        isNotNull);
  });

  testWidgets(
      'model entries corruption shows error state instead of empty state',
      (tester) async {
    final service = _StrictReadService()..failModels = true;
    await mount(tester, ModelListPage(service: service));
    expect(find.text('尚未添加模型。'), findsNothing);
    expect(find.text(_errorTextForTest), findsOneWidget);
  });

  testWidgets('provider editor disables save until config reload succeeds',
      (tester) async {
    final service = _ConfigFailureService();
    await mount(
        tester, ProviderEditorPage(provider: 'fixture', service: service));
    expect(find.byKey(const Key('provider-edit-save')), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('provider-edit-save')))
            .onPressed,
        isNull);
    expect(find.byKey(const Key('provider-edit-retry')), findsOneWidget);
    expect(find.text('重试加载'), findsOneWidget);

    service.fail = false;
    await tester.tap(find.byKey(const Key('provider-edit-retry')));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('provider-edit-save')))
            .onPressed,
        isNotNull);
  });

  testWidgets(
      'editing provider config preserves model default and enabled states',
      (tester) async {
    final service = ProviderSettingsService();
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await service.addManualModel('fixture', 'one');
    await service.addManualModel('fixture', 'two');
    final before = await KeyStore.readModelEntries();
    final defaultBefore = await KeyStore.readDefaultModel();
    await mount(
        tester, ProviderEditorPage(provider: 'fixture', service: service));
    await tester.enterText(
        find.byKey(const Key('provider-edit-label')), 'Renamed');
    await tester.tap(find.byKey(const Key('provider-edit-save')));
    await tester.pumpAndSettle();
    expect(find.text('已保存'), findsOneWidget);
    expect(await KeyStore.readDefaultModel(), defaultBefore);
    expect(await KeyStore.readModelEntries(), before);
  });

  testWidgets('provider without models can save URL and display name',
      (tester) async {
    final service = ProviderSettingsService();
    await service.addCustom('empty', key: '', url: 'https://empty.invalid');
    await mount(
        tester, ProviderEditorPage(provider: 'empty', service: service));
    await tester.enterText(
        find.byKey(const Key('provider-edit-label')), 'Empty');
    await tester.enterText(
        find.byKey(const Key('provider-edit-url')), 'https://empty.invalid/v2');
    await tester.tap(find.byKey(const Key('provider-edit-save')));
    await tester.pumpAndSettle();
    expect(find.text('已保存'), findsOneWidget);
    expect(await KeyStore.readBaseUrl('empty'), 'https://empty.invalid/v2');
    expect(await KeyStore.readProviderLabel('empty'), 'Empty');
    expect(await KeyStore.readModelEntries(), isEmpty);
  });

  testWidgets('consecutive saves retain replacement key and model state',
      (tester) async {
    final service = ProviderSettingsService();
    await service.addCustom('fixture',
        key: 'mock-old', url: 'https://fixture.invalid');
    await service.addManualModel('fixture', 'one');
    await service.addManualModel('fixture', 'two');
    final entriesBefore = await KeyStore.readModelEntries();
    final defaultBefore = await KeyStore.readDefaultModel();
    await mount(
        tester, ProviderEditorPage(provider: 'fixture', service: service));
    final field = tester
        .widget<TextFormField>(find.byKey(const Key('provider-edit-key')));
    expect(field.controller!.text.isEmpty, isTrue);
    final editable = tester.widget<EditableText>(find.descendant(
        of: find.byKey(const Key('provider-edit-key')),
        matching: find.byType(EditableText)));
    expect(editable.obscureText, isTrue);
    expect(editable.enableIMEPersonalizedLearning, isFalse);
    await tester.enterText(
        find.byKey(const Key('provider-edit-key')), 'mock-new');
    await tester.tap(find.byKey(const Key('provider-edit-save')));
    await tester.pumpAndSettle();
    expect(find.text('已保存'), findsOneWidget);
    expect(field.controller!.text.isEmpty, isTrue);
    expect(await KeyStore.read('fixture') == 'mock-new', isTrue);
    await tester.enterText(
        find.byKey(const Key('provider-edit-label')), 'Renamed');
    await tester.tap(find.byKey(const Key('provider-edit-save')));
    await tester.pumpAndSettle();
    expect(find.text('已保存'), findsOneWidget);
    expect(await KeyStore.read('fixture') == 'mock-new', isTrue);
    expect(await KeyStore.readProviderLabel('fixture'), 'Renamed');
    expect(await KeyStore.readModelEntries(), entriesBefore);
    expect(await KeyStore.readDefaultModel(), defaultBefore);
  });

  testWidgets('consecutive saves retain newly configured key from empty state',
      (tester) async {
    final service = ProviderSettingsService();
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(
        tester, ProviderEditorPage(provider: 'fixture', service: service));
    await tester.enterText(
        find.byKey(const Key('provider-edit-key')), 'mock-new');
    await tester.tap(find.byKey(const Key('provider-edit-save')));
    await tester.pumpAndSettle();
    expect(find.text('已保存'), findsOneWidget);
    expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('provider-edit-key')))
            .controller!
            .text
            .isEmpty,
        isTrue);
    await tester.tap(find.byKey(const Key('provider-edit-save')));
    await tester.pumpAndSettle();
    expect(find.text('已保存'), findsOneWidget);
    expect(await KeyStore.read('fixture') == 'mock-new', isTrue);
  });

  testWidgets('failed save retains key input for successful retry',
      (tester) async {
    final service = _SaveFailureService();
    await service.addCustom('fixture',
        key: 'mock-old', url: 'https://fixture.invalid');
    await mount(
        tester, ProviderEditorPage(provider: 'fixture', service: service));
    await tester.enterText(
        find.byKey(const Key('provider-edit-key')), 'mock-new');
    await tester.tap(find.byKey(const Key('provider-edit-save')));
    await tester.pumpAndSettle();
    expect(find.text('保存失败，可能已部分写入；请重试或重新加载。'), findsOneWidget);
    expect(
        tester
                .widget<TextFormField>(
                    find.byKey(const Key('provider-edit-key')))
                .controller!
                .text ==
            'mock-new',
        isTrue);
    expect(await KeyStore.read('fixture') == 'mock-old', isTrue);
    service.fail = false;
    await tester.tap(find.byKey(const Key('provider-edit-save')));
    await tester.pumpAndSettle();
    expect(find.text('已保存'), findsOneWidget);
    expect(await KeyStore.read('fixture') == 'mock-new', isTrue);
    expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('provider-edit-key')))
            .controller!
            .text
            .isEmpty,
        isTrue);
  });

  testWidgets(
      'model list performs default, manual, discovery and removal actions',
      (tester) async {
    final service = _DiscoveryService();
    await service.addCustom('fixture',
        key: 'mock', url: 'https://fixture.invalid');
    await service.addManualModel('fixture', 'one');
    await service.addManualModel('fixture', 'two');
    await mount(tester, ModelListPage(service: service));
    expect(find.text('fixture:one'), findsOneWidget);
    await tester.tap(find.byKey(const Key('model-select-fixture:one')));
    await tester.pumpAndSettle();
    expect(await KeyStore.readDefaultModel(), 'fixture:one');

    await tester.tap(find.byKey(const Key('model-manual-add')));
    await tester.pumpAndSettle();
    expect(find.text('手动添加（添加并设为默认）'), findsNWidgets(2));
    await tester.enterText(find.byKey(const Key('manual-model')), 'three');
    await tester.tap(find.text('添加并设为默认'));
    await tester.pumpAndSettle();
    expect(await KeyStore.readDefaultModel(), 'fixture:three');

    await tester.tap(find.byKey(const Key('model-discover-import')));
    await tester.pumpAndSettle();
    expect(find.text('fixture-model-a'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('model-delete-fixture:three')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认删除'));
    await tester.pumpAndSettle();
    expect(await KeyStore.readDefaultModel(), 'fixture:one');
    expect(
        (await KeyStore.readModelEntries())
            .where((entry) => entry['enabled'] == true)
            .map((entry) => entry['id']),
        unorderedEquals(['fixture:one', 'fixture:two']));
  });

  testWidgets('model enabled switches are independent from default selection',
      (tester) async {
    final service = ProviderSettingsService();
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await service.addManualModel('fixture', 'a');
    await service.addManualModel('fixture', 'b');
    await service.addManualModel('fixture', 'c');
    await mount(tester, ModelListPage(service: service));

    for (final id in ['a', 'b', 'c']) {
      expect(
          tester
              .widget<Switch>(find.byKey(Key('model-enabled-fixture:$id')))
              .value,
          isTrue);
    }
    await tester.tap(find.byKey(const Key('model-enabled-fixture:a')));
    await tester.pumpAndSettle();
    expect(find.text('fixture · a · 未启用'), findsOneWidget);
    expect(await KeyStore.readDefaultModel(), 'fixture:c');
    expect((await KeyStore.readModelEntries()).map((entry) => entry['enabled']),
        [false, true, true]);

    await tester.tap(find.byKey(const Key('model-enabled-fixture:a')));
    await tester.pumpAndSettle();
    expect(find.text('fixture · a · 已启用'), findsOneWidget);
    expect(await KeyStore.readDefaultModel(), 'fixture:c');
    expect((await KeyStore.readModelEntries()).map((entry) => entry['enabled']),
        [true, true, true]);

    await tester.tap(find.byKey(const Key('model-select-fixture:a')));
    await tester.pumpAndSettle();
    expect(await KeyStore.readDefaultModel(), 'fixture:a');
    expect((await KeyStore.readModelEntries()).map((entry) => entry['enabled']),
        [true, true, true]);
  });

  testWidgets('model switch saving gates controls, deduplicates and recovers',
      (tester) async {
    final service = _ToggleControlService();
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await service.addManualModel('fixture', 'a');
    await service.addManualModel('fixture', 'b');
    await service.addManualModel('fixture', 'c');
    service.pendingToggle = Completer<void>();
    await mount(tester, ModelListPage(service: service));

    await tester.tap(find.byKey(const Key('model-enabled-fixture:a')));
    await tester.pump();
    expect(service.toggleCalls, 1);
    expect(
        tester
            .widget<Switch>(find.byKey(const Key('model-enabled-fixture:a')))
            .onChanged,
        isNull);
    expect(
        tester
            .widget<TextButton>(find.byKey(const Key('model-select-fixture:b')))
            .onPressed,
        isNull);
    expect(
        tester
            .widget<IconButton>(find.byKey(const Key('model-delete-fixture:a')))
            .onPressed,
        isNull);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('model-manual-add')))
            .onPressed,
        isNull);
    expect(
        tester
            .widget<OutlinedButton>(
                find.byKey(const Key('model-discover-import')))
            .onPressed,
        isNull);

    await tester.tap(find.byKey(const Key('model-enabled-fixture:a')));
    expect(service.toggleCalls, 1);
    service.pendingToggle!.complete();
    service.pendingToggle = null;
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<Switch>(find.byKey(const Key('model-enabled-fixture:a')))
            .onChanged,
        isNotNull);
    expect(find.text('fixture · a · 未启用'), findsOneWidget);

    service.failToggle = true;
    await tester.tap(find.byKey(const Key('model-enabled-fixture:a')));
    await tester.pumpAndSettle();
    expect(find.text('保存失败，可能已部分写入；请重试或重新加载。'), findsOneWidget);
    expect(
        tester
            .widget<Switch>(find.byKey(const Key('model-enabled-fixture:a')))
            .onChanged,
        isNotNull);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('model-manual-add')))
            .onPressed,
        isNotNull);
    expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('model-list-retry')))
            .onPressed,
        isNotNull);
    expect(
        tester
            .widget<OutlinedButton>(
                find.byKey(const Key('model-discover-import')))
            .onPressed,
        isNotNull);
  });

  testWidgets('duplicate manual add shows exact message and preserves snapshot',
      (tester) async {
    final service = ProviderSettingsService();
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await service.addManualModel('fixture', 'model-a');
    await service.addManualModel('fixture', 'model-b');
    await service.setModelEnabled('fixture:model-a', false);
    final before = await KeyStore.readModelEntries();
    final defaultBefore = await KeyStore.readDefaultModel();
    await mount(tester, ModelListPage(service: service));

    await tester.tap(find.byKey(const Key('model-manual-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('manual-model')), ' model-a ');
    await tester.tap(find.widgetWithText(FilledButton, '添加并设为默认'));
    await tester.pumpAndSettle();

    expect(find.text('该模型已存在，未重复添加。'), findsOneWidget);
    expect(find.text('保存失败，可能已部分写入；请重试或重新加载。'), findsNothing);
    expect(await KeyStore.readModelEntries(), before);
    expect(await KeyStore.readDefaultModel(), defaultBefore);
  });

  testWidgets('manual add empty input shows input guidance without saving',
      (tester) async {
    final service = ProviderSettingsService();
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-manual-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加并设为默认'));
    await tester.pumpAndSettle();
    expect(find.text('请填写 Provider 和模型 ID。'), findsOneWidget);
    expect(find.text('保存失败，可能已部分写入；请重试或重新加载。'), findsNothing);
    expect(await KeyStore.readModelEntries(), isEmpty);
    expect(await KeyStore.readDefaultModel(), isEmpty);
  });

  testWidgets('manual add service failure shows save error not input guidance',
      (tester) async {
    final service = _ManualFailureService();
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-manual-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('manual-model')), 'model-a');
    await tester.tap(find.text('添加并设为默认'));
    await tester.pumpAndSettle();
    expect(find.text('保存失败，可能已部分写入；请重试或重新加载。'), findsOneWidget);
    expect(find.text('请填写 Provider 和模型 ID。'), findsNothing);
    expect(find.textContaining('synthetic storage failure'), findsNothing);
    expect(await KeyStore.readModelEntries(), isEmpty);
    expect(await KeyStore.readDefaultModel(), isEmpty);
  });

  testWidgets(
      'discovery of existing models reports no additions or default change',
      (tester) async {
    final service = _DiscoveryService()
      ..discoveredByProvider = {
        'fixture': ['model-a']
      };
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await service.addManualModel('fixture', 'model-a');
    final before = await KeyStore.readModelEntries();
    final defaultBefore = await KeyStore.readDefaultModel();
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-discover-import')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('model-a'));
    await tester.tap(find.text('导入所选'));
    await tester.pumpAndSettle();
    expect(find.text('所选模型均已存在，未新增。'), findsOneWidget);
    expect(find.text('未获取到模型列表'), findsNothing);
    expect(service.importCalls, 1);
    expect(await KeyStore.readModelEntries(), before);
    expect(await KeyStore.readDefaultModel(), defaultBefore);
  });

  testWidgets(
      'discovery rejects an invalid batch with an import-specific notice',
      (tester) async {
    final service = _DiscoveryService()
      ..discoveredByProvider = {
        'fixture': ['   ']
      };
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-discover-import')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckboxListTile));
    await tester.tap(find.text('导入所选'));
    await tester.pumpAndSettle();
    expect(find.text('所选模型包含无效 id，整批未导入。'), findsOneWidget);
    expect(find.text('未获取到模型列表'), findsNothing);
    expect(service.importCalls, 1);
    expect(await KeyStore.readModelEntries(), isEmpty);
    expect(await KeyStore.readDefaultModel(), isEmpty);
  });

  testWidgets('discovery selection is cleared when switching providers',
      (tester) async {
    final service = _DiscoveryService()
      ..discoveredByProvider = {
        'provider-a': const ['model-a'],
        'provider-b': const ['model-b'],
      };
    await service.addCustom('provider-a', key: '', url: 'https://a.invalid');
    await service.addCustom('provider-b', key: '', url: 'https://b.invalid');
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-discover-import')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('model-a'));
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('provider-b').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('model-b'));
    await tester.tap(find.text('导入所选'));
    await tester.pumpAndSettle();
    final entries = await KeyStore.readModelEntries();
    expect(
        entries.map((e) => e['id']), unorderedEquals(['provider-b:model-b']));
    expect(entries.map((e) => e['id']), isNot(contains('provider-a:model-a')));
    expect(await KeyStore.readDefaultModel(), 'provider-b:model-b');
  });

  testWidgets('empty discovery result imports no models', (tester) async {
    final service = _DiscoveryService()..discoveredByProvider = {'fixture': []};
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-discover-import')));
    await tester.pumpAndSettle();
    expect(find.text('未获取到模型列表'), findsOneWidget);
    await tester.tap(find.text('导入所选'));
    await tester.pumpAndSettle();
    expect(await KeyStore.readModelEntries(), isEmpty);
    expect(await KeyStore.readDefaultModel(), isEmpty);
    expect(service.importCalls, 0);
    expect(find.byKey(const Key('model-list-notice')), findsNothing);
  });

  testWidgets('switching to empty discovery preserves existing model default',
      (tester) async {
    final service = _DiscoveryService()
      ..discoveredByProvider = {
        'provider-a': ['model-a'],
        'provider-b': []
      };
    await service.addCustom('provider-a', key: '', url: 'https://a.invalid');
    await service.addCustom('provider-b', key: '', url: 'https://b.invalid');
    await service.addManualModel('provider-a', 'existing');
    final before = await KeyStore.readModelEntries();
    final defaultBefore = await KeyStore.readDefaultModel();
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-discover-import')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('model-a'));
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('provider-b').last);
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.text('未获取到模型列表'), findsOneWidget);
    await tester.tap(find.text('导入所选'));
    await tester.pumpAndSettle();
    expect(service.importCalls, 0);
    expect(await KeyStore.readModelEntries(), before);
    expect(await KeyStore.readDefaultModel(), defaultBefore);
    expect(find.byKey(const Key('model-list-notice')), findsNothing);
  });

  testWidgets(
      'pending provider discovery removes stale checkboxes and selections',
      (tester) async {
    final pending = Completer<List<String>>();
    final service = _DiscoveryService()
      ..discoveredByProvider = {
        'provider-a': ['model-a']
      }
      ..pendingByProvider = {'provider-b': pending.future};
    await service.addCustom('provider-a', key: '', url: 'https://a.invalid');
    await service.addCustom('provider-b', key: '', url: 'https://b.invalid');
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-discover-import')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('model-a'));
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('provider-b').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.text('model-a'), findsNothing);
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '导入所选'))
            .onPressed,
        isNull);
    pending.complete(['model-a', 'model-b']);
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    expect(
        tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .every((row) => row.value == false),
        isTrue);
    await tester.tap(find.text('model-b'));
    await tester.tap(find.text('导入所选'));
    await tester.pumpAndSettle();
    expect((await KeyStore.readModelEntries()).map((entry) => entry['id']),
        unorderedEquals(['provider-b:model-b']));
    expect(service.importCalls, 1);
    expect(await KeyStore.readDefaultModel(), 'provider-b:model-b');
  });

  testWidgets('global params reject invalid values and save readback',
      (tester) async {
    await mount(tester, const GlobalParamsPage());
    expect(find.text('当前未设置 · 使用引擎默认值'), findsOneWidget);
    expect(find.textContaining('保存需三项同时填写'), findsNWidgets(3));
    expect(find.textContaining('已保存的值会预填到输入框；清空任一项后，需三项同时填写才能重新保存。'),
        findsOneWidget);
    await tester.enterText(find.byKey(const Key('global-temperature')), '2.1');
    await tester.enterText(find.byKey(const Key('global-top-p')), '0.5');
    await tester.enterText(find.byKey(const Key('global-max-tokens')), '10');
    await tester.tap(find.byKey(const Key('global-save')));
    await tester.pumpAndSettle();
    expect(find.text('请输入 0–2 之间的数值'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('global-temperature')), '0.7');
    await tester.tap(find.byKey(const Key('global-save')));
    await tester.pumpAndSettle();
    expect(find.text('全局参数已保存并重新读取确认。'), findsOneWidget);
    expect((await ProviderSettingsService().globalParams())['max_tokens'], 10);
  });

  testWidgets('global params reject NaN and Infinity with field errors',
      (tester) async {
    await mount(tester, const GlobalParamsPage());
    await tester.enterText(find.byKey(const Key('global-temperature')), 'NaN');
    await tester.enterText(find.byKey(const Key('global-top-p')), 'Infinity');
    await tester.enterText(find.byKey(const Key('global-max-tokens')), '10');
    await tester.tap(find.byKey(const Key('global-save')));
    await tester.pumpAndSettle();
    expect(find.text('请输入 0–2 之间的数值'), findsOneWidget);
    expect(find.text('请输入 0–1 之间的数值'), findsOneWidget);
    expect(await KeyStore.readGlobalParams(), isEmpty);
  });

  testWidgets('global params empty fields show simultaneous-fill status',
      (tester) async {
    await mount(tester, const GlobalParamsPage());
    await tester.tap(find.byKey(const Key('global-save')));
    await tester.pumpAndSettle();
    expect(find.text('三项需同时填写后才能保存。'), findsOneWidget);
    expect(await KeyStore.readGlobalParams(), isEmpty);
  });

  testWidgets(
      'reading preferences save receipt persists and about shows version',
      (tester) async {
    var raw = '';
    final prefs = ChatReadingPreferences(
        read: () async => raw, write: (value) async => raw = value);
    await mount(tester, ReadingPreferencesPage(preferences: prefs));
    await tester.tap(find.byKey(const Key('reading-factor-1.5')));
    await tester.tap(find.byKey(const Key('reading-plain-toggle')));
    await tester.tap(find.byKey(const Key('reading-preferences-save')));
    await tester.pumpAndSettle();
    expect(find.text('全局阅读偏好已保存并重新读取确认。'), findsOneWidget);
    expect(raw, contains('1.5'));
    expect(raw, contains('"plain":true'));
  });

  testWidgets('settings pages remain scrollable at 150 percent text scale',
      (tester) async {
    narrow150(tester);
    await mount(tester, const SettingsHubPage());
    await tester.scrollUntilVisible(
        find.byKey(const Key('settings-about')), 400,
        scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const Key('settings-about')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('provider list remains scrollable at 150 percent',
      (tester) async {
    narrow150(tester);
    final service = ProviderSettingsService();
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(tester, ProviderListPage(service: service));
    expect(find.text('fixture · fixture'), findsOneWidget);
    expect(find.byType(Card), findsOneWidget);
    for (final action in ['edit', 'test', 'delete']) {
      final button = find.byKey(Key('provider-$action-fixture'));
      await tester.ensureVisible(button);
      expect(button.hitTestable(), findsOneWidget);
    }
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('provider editor remains scrollable at 150 percent',
      (tester) async {
    narrow150(tester);
    await mount(tester, const ProviderEditorPage(provider: 'fixture'));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('model list remains scrollable at 150 percent', (tester) async {
    narrow150(tester);
    final service = ProviderSettingsService();
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await service.addManualModel('fixture', 'model-a');
    await service.addManualModel('fixture', 'model-b');
    await mount(tester, ModelListPage(service: service));
    expect(find.text('fixture:model-a'), findsOneWidget);
    expect(find.text('fixture · model-a · 已启用'), findsOneWidget);
    for (final action in ['select', 'delete']) {
      final button = find.byKey(Key('model-$action-fixture:model-a'));
      await tester.ensureVisible(button);
      expect(button.hitTestable(), findsOneWidget);
    }
    await tester.scrollUntilVisible(
        find.text('fixture · model-b · 当前默认模型 · 已启用'), 250,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('fixture · model-b · 当前默认模型 · 已启用'), findsOneWidget);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('global params remains scrollable at 150 percent',
      (tester) async {
    narrow150(tester);
    await mount(tester, const GlobalParamsPage());
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reading preferences remains scrollable at 150 percent',
      (tester) async {
    narrow150(tester);
    final prefs =
        ChatReadingPreferences(read: () async => '', write: (_) async {});
    await mount(tester, ReadingPreferencesPage(preferences: prefs));
    await tester.drag(find.byType(Scrollable), const Offset(0, -300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('about page remains scrollable at 150 percent', (tester) async {
    narrow150(tester);
    await mount(tester, const AboutPage());
    await tester.drag(find.byType(Scrollable), const Offset(0, -300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('manual add dialog remains usable at 150 percent',
      (tester) async {
    narrow150(tester);
    final service = ProviderSettingsService();
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-manual-add')));
    await tester.pumpAndSettle();
    expect(find.text('手动添加（添加并设为默认）'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('discovery import dialog remains usable at 150 percent',
      (tester) async {
    narrow150(tester);
    final service = _DiscoveryService()
      ..discoveredByProvider = {
        'fixture': ['fixture-model-a']
      };
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-discover-import')));
    await tester.pumpAndSettle();
    expect(find.text('发现导入'), findsNWidgets(2));
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(find.text('fixture-model-a'), findsOneWidget);
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.text('fixture-model-a'));
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A2 editor success stores the submitted key and clears the field',
      (tester) async {
    final watch = _LeakWatch();
    try {
      final service = ProviderSettingsService();
      await service.addCustom('fixture',
          key: 'mock-old', url: 'https://fixture.invalid');
      await mount(
          tester, ProviderEditorPage(provider: 'fixture', service: service));
      await tester.enterText(
          find.byKey(const Key('provider-edit-key')), _a2Secret);
      await tester.tap(find.byKey(const Key('provider-edit-save')));
      await tester.pumpAndSettle();
      expect(find.text('已保存'), findsOneWidget);
      expect(_editorKey(tester).isEmpty, isTrue);
      expect(_textsContain(tester, _a2Secret), isFalse);
      expect(await KeyStore.read('fixture') == _a2Secret, isTrue,
          reason: 'submitted key was stored');
      await tester.enterText(
          find.byKey(const Key('provider-edit-label')), 'Renamed');
      await tester.tap(find.byKey(const Key('provider-edit-save')));
      await tester.pumpAndSettle();
      expect(find.text('已保存'), findsOneWidget);
      expect(await KeyStore.read('fixture') == _a2Secret, isTrue,
          reason: 'existingKey kept the submitted key');
      expect(_editorKey(tester).isEmpty, isTrue);
      expect(_textsContain(tester, _a2Secret), isFalse);
      expect(watch.contains(_a2Secret), isFalse);
    } finally {
      watch.restore();
    }
  });

  testWidgets(
      'A2 editor failure keeps the new key and the previous existing key',
      (tester) async {
    final watch = _LeakWatch();
    try {
      final store = _installStore({
        'api_key_fixture': 'mock-old',
        'base_url_fixture': 'https://fixture.invalid',
      });
      store.failWrites.add('provider_label_fixture');
      await mount(
          tester,
          ProviderEditorPage(
              provider: 'fixture', service: ProviderSettingsService()));
      await tester.enterText(
          find.byKey(const Key('provider-edit-key')), _a2Secret);
      await tester.tap(find.byKey(const Key('provider-edit-save')));
      await tester.pumpAndSettle();
      expect(find.text('保存失败。已写入：密钥是否已写入、接口地址。未写入：显示名。'), findsOneWidget);
      expect(find.textContaining('全部失败'), findsNothing);
      expect(find.textContaining('全部成功'), findsNothing);
      expect(find.text('保存失败，设置未改动。'), findsNothing);
      expect(find.text('保存结果未能确认，请重新加载。'), findsNothing);
      expect(find.textContaining('SettingsWriteException'), findsNothing);
      expect(_editorKey(tester) == _a2Secret, isTrue,
          reason: 'draft stays in the field');
      expect(_textsContain(tester, _a2Secret), isFalse);
      expect(
          (tester
                  .widget<FilledButton>(
                      find.byKey(const Key('provider-edit-save')))
                  .child as Text)
              .data,
          '保存');
      store.resetFaults();
      tester
          .widget<TextFormField>(find.byKey(const Key('provider-edit-key')))
          .controller!
          .clear();
      await tester.tap(find.byKey(const Key('provider-edit-save')));
      await tester.pumpAndSettle();
      expect(find.text('已保存'), findsOneWidget);
      expect(store.data['api_key_fixture'] == 'mock-old', isTrue,
          reason: 'existingKey stayed on the previous key');
      expect(store.data['api_key_fixture'] == _a2Secret, isFalse);
      expect(watch.contains(_a2Secret), isFalse);
      expect(watch.contains('PlatformException'), isFalse);
    } finally {
      watch.restore();
    }
  });

  testWidgets(
      'A2 editor unverified keeps the new key and the previous existing key',
      (tester) async {
    final watch = _LeakWatch();
    try {
      final store = _installStore({
        'api_key_fixture': 'mock-old',
        'base_url_fixture': 'https://fixture.invalid',
      });
      store.failReadsAfterWrite.add('base_url_fixture');
      await mount(
          tester,
          ProviderEditorPage(
              provider: 'fixture', service: ProviderSettingsService()));
      await tester.enterText(
          find.byKey(const Key('provider-edit-key')), _a2Secret);
      await tester.tap(find.byKey(const Key('provider-edit-save')));
      await tester.pumpAndSettle();
      expect(find.text('保存结果未能确认，请重新加载。'), findsOneWidget);
      expect(find.textContaining('重新填写 API key'), findsNothing);
      expect(find.textContaining('全部失败'), findsNothing);
      expect(find.textContaining('全部成功'), findsNothing);
      expect(find.text('保存失败，设置未改动。'), findsNothing);
      expect(_editorKey(tester) == _a2Secret, isTrue,
          reason: 'draft stays in the field');
      expect(_textsContain(tester, _a2Secret), isFalse);
      expect(
          (tester
                  .widget<FilledButton>(
                      find.byKey(const Key('provider-edit-save')))
                  .child as Text)
              .data,
          '保存');
      store.resetFaults();
      tester
          .widget<TextFormField>(find.byKey(const Key('provider-edit-key')))
          .controller!
          .clear();
      await tester.tap(find.byKey(const Key('provider-edit-save')));
      await tester.pumpAndSettle();
      expect(find.text('已保存'), findsOneWidget);
      expect(store.data['api_key_fixture'] == 'mock-old', isTrue,
          reason: 'existingKey stayed on the previous key');
      expect(store.data['api_key_fixture'] == _a2Secret, isFalse);
      expect(watch.contains(_a2Secret), isFalse);
      expect(watch.contains('PlatformException'), isFalse);
    } finally {
      watch.restore();
    }
  });

  testWidgets('A2 provider list reload button reloads', (tester) async {
    final service = _ReloadCountService()..failProviders = true;
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(tester, ProviderListPage(service: service));
    expect(find.text(_errorTextForTest), findsOneWidget);
    expect(_buttonLabel(tester, const Key('provider-list-retry')), '重新加载');
    expect(find.text('重试'), findsNothing);
    final loads = service.providerLoads;
    service.failProviders = false;
    await tester.tap(find.byKey(const Key('provider-list-retry')));
    await tester.pumpAndSettle();
    expect(service.providerLoads, loads + 1);
    expect(find.textContaining('fixture · fixture'), findsOneWidget);
  });

  testWidgets('A2 model list reload button reloads', (tester) async {
    final service = _ReloadCountService()..failModels = true;
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await service.addManualModel('fixture', 'model-a');
    await mount(tester, ModelListPage(service: service));
    expect(find.text(_errorTextForTest), findsOneWidget);
    expect(_buttonLabel(tester, const Key('model-list-retry')), '重新加载');
    expect(find.text('重试'), findsNothing);
    final loads = service.modelLoads;
    service.failModels = false;
    await tester.tap(find.byKey(const Key('model-list-retry')));
    await tester.pumpAndSettle();
    expect(service.modelLoads, loads + 1);
    expect(find.text('fixture:model-a'), findsOneWidget);
  });

  testWidgets(
      'A2 model list partial failure names written and unwritten phases',
      (tester) async {
    final service = _ManualReportService()
      ..failure = _report({
        SettingsKeyPhase.modelEntries: SettingsKeyResult.succeeded,
        SettingsKeyPhase.defaultModel: SettingsKeyResult.failed,
      });
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-manual-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('manual-model')), 'model-a');
    await tester.tap(find.widgetWithText(FilledButton, '添加并设为默认'));
    await tester.pumpAndSettle();
    expect(find.text('保存失败。已写入：模型表。未写入：默认模型。'), findsOneWidget);
    expect(find.textContaining('全部失败'), findsNothing);
    expect(find.textContaining('全部成功'), findsNothing);
    expect(find.textContaining('重试导入'), findsNothing);
    expect(_buttonLabel(tester, const Key('model-list-retry')), '重新加载');
    expect(await KeyStore.readModelEntries(), isEmpty);
    expect(await KeyStore.readDefaultModel(), isEmpty);
  });

  testWidgets('A2 model list pre-write failure leaves storage unwritten',
      (tester) async {
    final store = _installStore({
      'custom_providers': '["fixture"]',
      'base_url_fixture': 'https://fixture.invalid',
      'model_entries': '[]',
    });
    await mount(tester, ModelListPage(service: ProviderSettingsService()));
    expect(find.text('尚未添加模型。'), findsOneWidget);
    final writes = store.writes;
    store.data['model_entries'] = '{';
    store.attempts.clear();
    await tester.tap(find.byKey(const Key('model-manual-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('manual-model')), 'model-a');
    await tester.tap(find.widgetWithText(FilledButton, '添加并设为默认'));
    await tester.pumpAndSettle();
    expect(find.text('保存失败，设置未改动。'), findsOneWidget);
    expect(find.textContaining('全部失败'), findsNothing);
    expect(find.textContaining('全部成功'), findsNothing);
    expect(store.writes, writes);
    expect(store.attempts, isEmpty);
    expect(store.data['model_entries'], '{');
  });

  testWidgets(
      'A2 discovery with saved entries and failed default asks to reload',
      (tester) async {
    final service = _ImportReportService()
      ..discoveredByProvider = {
        'fixture': ['model-a']
      }
      ..importFailure = _report({
        SettingsKeyPhase.modelEntries: SettingsKeyResult.succeeded,
        SettingsKeyPhase.defaultModel: SettingsKeyResult.failed,
      });
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-discover-import')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('model-a'));
    await tester.tap(find.text('导入所选'));
    await tester.pumpAndSettle();
    expect(find.text('保存失败。已写入：模型表。未写入：默认模型。请重新加载，再设默认模型。'), findsOneWidget);
    expect(find.text('未获取到模型列表'), findsNothing);
    expect(find.textContaining('重试导入'), findsNothing);
    expect(find.textContaining('整批'), findsNothing);
    expect(find.textContaining('全部失败'), findsNothing);
    expect(find.textContaining('全部成功'), findsNothing);
    expect(_buttonLabel(tester, const Key('model-list-retry')), '重新加载');
    final loads = service.modelLoads;
    await tester.tap(find.byKey(const Key('model-list-retry')));
    await tester.pumpAndSettle();
    expect(service.modelLoads, loads + 1);
    expect(service.importCalls, 1);
  });

  testWidgets(
      'A2 discovery with saved entries and unverified default asks to reload',
      (tester) async {
    final service = _ImportReportService()
      ..discoveredByProvider = {
        'fixture': ['model-a']
      }
      ..importFailure = _report({
        SettingsKeyPhase.modelEntries: SettingsKeyResult.succeeded,
        SettingsKeyPhase.defaultModel: SettingsKeyResult.unverified,
      });
    await service.addCustom('fixture', key: '', url: 'https://fixture.invalid');
    await mount(tester, ModelListPage(service: service));
    await tester.tap(find.byKey(const Key('model-discover-import')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('model-a'));
    await tester.tap(find.text('导入所选'));
    await tester.pumpAndSettle();
    expect(find.text('保存结果未能确认，请重新加载。模型表已写入，请重新加载后再设默认模型。'), findsOneWidget);
    expect(find.text('未获取到模型列表'), findsNothing);
    expect(find.textContaining('重试导入'), findsNothing);
    expect(find.textContaining('整批'), findsNothing);
    expect(find.textContaining('全部成功'), findsNothing);
    expect(_buttonLabel(tester, const Key('model-list-retry')), '重新加载');
  });

  testWidgets('A2 global params failure uses the single-key report',
      (tester) async {
    final service = _GlobalReportService()
      ..failure = _report({
        SettingsKeyPhase.globalParams: SettingsKeyResult.failed,
        SettingsKeyPhase.modelEntries: SettingsKeyResult.failed,
        SettingsKeyPhase.apiKey: SettingsKeyResult.succeeded,
      });
    await mount(tester, GlobalParamsPage(service: service));
    await tester.enterText(find.byKey(const Key('global-temperature')), '0.7');
    await tester.enterText(find.byKey(const Key('global-top-p')), '0.5');
    await tester.enterText(find.byKey(const Key('global-max-tokens')), '10');
    await tester.tap(find.byKey(const Key('global-save')));
    await tester.pumpAndSettle();
    expect(find.text('保存失败，全局参数未写入。'), findsOneWidget);
    expect(find.textContaining('模型表'), findsNothing);
    expect(find.textContaining('密钥是否已写入'), findsNothing);
    expect(find.textContaining('已写入：'), findsNothing);
    expect(find.textContaining('全部失败'), findsNothing);
    expect(find.textContaining('全部成功'), findsNothing);
    expect(
        (tester.widget<FilledButton>(find.byKey(const Key('global-save'))).child
                as Text)
            .data,
        '保存');
    expect(await KeyStore.readGlobalParams(), isEmpty);
  });

  testWidgets('A2 global params unverified asks to reload', (tester) async {
    final service = _GlobalReportService()
      ..failure = _report({
        SettingsKeyPhase.globalParams: SettingsKeyResult.unverified,
        SettingsKeyPhase.modelEntries: SettingsKeyResult.unverified,
      });
    await mount(tester, GlobalParamsPage(service: service));
    await tester.enterText(find.byKey(const Key('global-temperature')), '0.7');
    await tester.enterText(find.byKey(const Key('global-top-p')), '0.5');
    await tester.enterText(find.byKey(const Key('global-max-tokens')), '10');
    await tester.tap(find.byKey(const Key('global-save')));
    await tester.pumpAndSettle();
    expect(find.text('保存结果未能确认，请重新加载。'), findsOneWidget);
    expect(find.textContaining('模型表'), findsNothing);
    expect(find.textContaining('密钥是否已写入'), findsNothing);
    expect(find.textContaining('接口地址'), findsNothing);
    expect(find.textContaining('全部成功'), findsNothing);
    expect(
        (tester.widget<FilledButton>(find.byKey(const Key('global-save'))).child
                as Text)
            .data,
        '保存');
  });

  testWidgets('A2 provider delete partial failure names phases',
      (tester) async {
    final service = _DeleteReportService()
      ..failure = _report({
        SettingsKeyPhase.apiKey: SettingsKeyResult.succeeded,
        SettingsKeyPhase.baseUrl: SettingsKeyResult.succeeded,
        SettingsKeyPhase.providerLabel: SettingsKeyResult.succeeded,
        SettingsKeyPhase.customProviders: SettingsKeyResult.failed,
      });
    await service.addCustom('fixture',
        key: '', url: 'https://fixture.invalid', label: 'Fixture');
    await mount(tester, ProviderListPage(service: service));
    await tester.tap(find.byKey(const Key('provider-delete-fixture')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认删除'));
    await tester.pumpAndSettle();
    expect(find.text('保存失败。已写入：密钥是否已写入、接口地址、显示名。未写入：提供者列表。'), findsOneWidget);
    expect(find.textContaining('全部失败'), findsNothing);
    expect(find.textContaining('全部成功'), findsNothing);
    expect(_buttonLabel(tester, const Key('provider-list-retry')), '重新加载');
    expect(find.textContaining('fixture · Fixture'), findsOneWidget);
  });
}
