import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
// The platform interface is already pulled by flutter_secure_storage.
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/application/provider_settings.dart';
import 'package:muse_app/core/llm/resolve.dart';
import 'package:muse_app/core/services/key_store.dart';

const _secret = 'sentinel-a1-secret';
const _secretUrl = 'https://sentinel-a1-url.invalid';
const _platformText = 'synthetic_platform_fault';
const _platformDetails = 'synthetic_platform_details';
const _modelKey = 'model_entries';
const _defaultKey = 'default_model';
const _customKey = 'custom_providers';
const _globalKey = 'global_llm_params';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const storageChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  Future<_FaultStore> install([Map<String, String>? initial]) async {
    final store = _FaultStore(initial ?? const {});
    FlutterSecureStoragePlatform.instance = MethodChannelFlutterSecureStorage();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storageChannel, (call) async {
      final arguments = (call.arguments as Map?)?.cast<String, dynamic>() ??
          const <String, dynamic>{};
      final key = arguments['key'] as String?;
      switch (call.method) {
        case 'read':
          store.readCalls++;
          if (store._readShouldThrow(key)) {
            throw PlatformException(
              code: _platformText,
              message: _platformText,
              details: _platformDetails,
            );
          }
          return store.values[key];
        case 'write':
          store.attempts.add('write:$key');
          if (store.failWrites.contains(key)) {
            throw PlatformException(
              code: _platformText,
              message: _platformText,
              details: _platformDetails,
            );
          }
          store.values[key!] =
              store.mismatchWrites[key] ?? arguments['value'] as String;
          store._armPostWriteRead(key);
          return null;
        case 'delete':
          store.attempts.add('delete:$key');
          if (store.failWrites.contains(key)) {
            throw PlatformException(
              code: _platformText,
              message: _platformText,
              details: _platformDetails,
            );
          }
          if (store.mismatchWrites.containsKey(key)) {
            store.values[key!] = store.mismatchWrites[key]!;
          } else {
            store.values.remove(key);
          }
          store._armPostWriteRead(key);
          return null;
        case 'containsKey':
          return store.values.containsKey(key);
        case 'readAll':
          return Map<String, String>.from(store.values);
        case 'deleteAll':
          store.attempts.add('deleteAll');
          store.values.clear();
          return null;
        default:
          throw UnsupportedError('unsupported secure storage call');
      }
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(storageChannel, null);
      FlutterSecureStoragePlatform.instance =
          MethodChannelFlutterSecureStorage();
    });
    return store;
  }

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('A1 strict reads fail closed and legacy reads still swallow', () async {
    final store = await install({
      'base_url_fixture': _secretUrl,
      'provider_label_fixture': 'Label',
      'api_key_fixture': _secret,
      _globalKey: '{"temperature":0.5}',
    });
    expect(await KeyStore.readBaseUrlStrict('missing'), isEmpty);
    expect(await KeyStore.readProviderLabelStrict('missing'), isEmpty);
    expect(await KeyStore.readGlobalParamsStrict(), '{"temperature":0.5}');
    expect(await KeyStore.readApiKeyStrict('missing'), isEmpty);

    store.failReads.addAll([
      'base_url_fixture',
      'provider_label_fixture',
      'api_key_fixture',
      _globalKey,
    ]);
    await _expectSafeStateError(
        KeyStore.readBaseUrlStrict('fixture'), 'Unable to read base URL');
    expect(await KeyStore.readBaseUrl('fixture'), isEmpty);
    await _expectSafeStateError(KeyStore.readProviderLabelStrict('fixture'),
        'Unable to read provider label');
    expect(await KeyStore.readProviderLabel('fixture'), isEmpty);
    await _expectSafeStateError(
        KeyStore.readGlobalParamsStrict(), 'Unable to read global parameters');
    expect(await KeyStore.readGlobalParams(), isEmpty);
    await _expectSafeStateError(
        KeyStore.readApiKeyStrict('fixture'), 'Unable to read API key');
    expect(await KeyStore.read('fixture'), isEmpty);
    expect(store.attempts, isEmpty);
  });

  test('A1 strict writes throw safe errors', () async {
    final store = await install();
    store.failWrites.addAll([
      _customKey,
      'provider_label_fixture',
      _modelKey,
      _globalKey,
    ]);
    await _expectSafeStateError(
        KeyStore.writeCustomProvidersStrict(const ['fixture']),
        'Unable to write custom providers');
    await _expectSafeStateError(
        KeyStore.writeProviderLabelStrict('fixture', 'Label'),
        'Unable to write provider label');
    await _expectSafeStateError(
        KeyStore.writeModelEntriesStrict(const [
          {
            'id': 'fixture:one',
            'provider': 'fixture',
            'model': 'one',
            'enabled': true,
          }
        ]),
        'Unable to write model entries');
    await _expectSafeStateError(
        KeyStore.writeGlobalParamsStrict('{"temperature":0.5}'),
        'Unable to write global parameters');
    expect(store.values, isEmpty);
  });

  test('A1 pre-write model read failure writes nothing', () async {
    const raw =
        '[{"id":"fixture:kept","provider":"fixture","model":"kept","enabled":true}]';
    final store = await install({
      _modelKey: raw,
      _defaultKey: 'fixture:kept',
      'api_key_fixture': _secret,
    });
    store.failReads.add(_modelKey);
    final before = store.snapshot();
    final error = await _expectFailure(
        ProviderSettingsService().addManualModel('fixture', 'one'));
    _expectReport(error, SettingsWriteOutcome.noneWritten);
    expect(store.attempts, isEmpty);
    expect(store.values, before);
  });

  test('A1 pre-write custom registry read failure writes nothing', () async {
    final store = await install({
      _customKey: '["existing"]',
      'api_key_existing': _secret,
      'base_url_existing': _secretUrl,
      'provider_label_existing': 'Existing',
    });
    store.failReads.add(_customKey);
    final before = store.snapshot();
    final error = await _expectFailure(ProviderSettingsService()
        .addCustom('fixture', key: _secret, url: _secretUrl, label: 'Label'));
    _expectReport(error, SettingsWriteOutcome.noneWritten);
    expect(store.attempts, isEmpty);
    expect(store.values, before);
  });

  test('A1 pre-write default read failure writes nothing', () async {
    const raw =
        '[{"id":"fixture:kept","provider":"fixture","model":"kept","enabled":true}]';
    final store = await install({
      _modelKey: raw,
      _defaultKey: 'fixture:kept',
      'api_key_fixture': _secret,
    });
    store.failReads.add(_defaultKey);
    final before = store.snapshot();
    final error = await _expectFailure(
        ProviderSettingsService().setModelEnabled('fixture:kept', false));
    _expectReport(error, SettingsWriteOutcome.noneWritten);
    expect(store.attempts, isEmpty);
    expect(store.values, before);
  });

  test('A1 migrateOldDefault ark base URL read failure writes nothing',
      () async {
    final store = await install({
      _defaultKey: 'ark:legacy',
      'base_url_ark': _secretUrl,
      'api_key_ark': _secret,
    });
    store.failReads.add('base_url_ark');
    final before = store.snapshot();
    final error =
        await _expectFailure(ProviderSettingsService().migrateOldDefault());
    _expectReport(error, SettingsWriteOutcome.noneWritten);
    expect(store.attempts, isEmpty);
    expect(store.values, before);
  });

  test('A1 migrateOldDefault openai base URL read failure writes nothing',
      () async {
    final store = await install({
      _defaultKey: 'ark:legacy',
      'base_url_ark': _secretUrl,
      'api_key_ark': _secret,
    });
    store.failReads.add('base_url_openai');
    final before = store.snapshot();
    final error =
        await _expectFailure(ProviderSettingsService().migrateOldDefault());
    _expectReport(error, SettingsWriteOutcome.noneWritten);
    expect(store.attempts, isEmpty);
    expect(store.values, before);
  });

  test('A1 migrateOldDefault non-ark does not consult base URL reads',
      () async {
    final store = await install({
      _defaultKey: 'openai:kept',
      'api_key_openai': _secret,
    });
    store.failReads.addAll(['base_url_openai', 'base_url_ark']);
    await ProviderSettingsService().migrateOldDefault();
    expect(store.attempts, ['write:$_modelKey']);
    expect(store.values[_defaultKey], 'openai:kept');
    expect(store.values.containsKey('base_url_openai'), isFalse);
    final entries = jsonDecode(store.values[_modelKey]!) as List<dynamic>;
    expect(entries.single['id'], 'openai:kept');
    expect(entries.single['enabled'], isTrue);
  });

  test('A1 migrateOldDefault ark success still copies the base URL', () async {
    final store = await install({
      _defaultKey: 'ark:legacy',
      'base_url_ark': _secretUrl,
    });
    await ProviderSettingsService().migrateOldDefault();
    expect(store.attempts, [
      'write:base_url_openai',
      'write:$_defaultKey',
      'write:$_modelKey',
    ]);
    expect(store.values['base_url_openai'], _secretUrl);
    expect(store.values[_defaultKey], 'openai:legacy');
    final entries = jsonDecode(store.values[_modelKey]!) as List<dynamic>;
    expect(entries.single['id'], 'openai:legacy');
  });

  test('A1 saveConfig first write failure attempts no later key', () async {
    final store = await install({'api_key_fixture': _secret});
    store.failWrites.add('api_key_fixture');
    final before = store.snapshot();
    final error = await _expectFailure(ProviderSettingsService().saveConfig(
        'fixture',
        key: _secret,
        url: _secretUrl,
        customLabel: 'Label'));
    _expectReport(error, SettingsWriteOutcome.partial, {
      SettingsKeyPhase.apiKey: SettingsKeyResult.failed,
    });
    expect(store.attempts, ['write:api_key_fixture']);
    expect(store.values, before);
    expect(error.toString(), contains('written=none'));
    expect(error.toString(), contains('failed=apiKey'));
  });

  test('A1 saveConfig middle write failure leaves later phases unattempted',
      () async {
    final store = await install();
    store.failWrites.add('base_url_fixture');
    final error = await _expectFailure(ProviderSettingsService().saveConfig(
        'fixture',
        key: _secret,
        url: _secretUrl,
        customLabel: 'Label'));
    _expectReport(error, SettingsWriteOutcome.partial, {
      SettingsKeyPhase.apiKey: SettingsKeyResult.succeeded,
      SettingsKeyPhase.baseUrl: SettingsKeyResult.failed,
    });
    expect(store.attempts, ['write:api_key_fixture', 'write:base_url_fixture']);
    expect(store.values['api_key_fixture'], _secret);
    expect(store.values.containsKey('base_url_fixture'), isFalse);
    expect(store.values.containsKey('provider_label_fixture'), isFalse);
    expect(error.toString(), contains('written=apiKey'));
    expect(error.toString(), isNot(contains('rollback')));
  });

  test('A1 saveConfig last write failure keeps earlier phases succeeded',
      () async {
    final store = await install();
    store.failWrites.add('provider_label_fixture');
    final error = await _expectFailure(ProviderSettingsService().saveConfig(
        'fixture',
        key: _secret,
        url: _secretUrl,
        customLabel: 'Label'));
    _expectReport(error, SettingsWriteOutcome.partial, {
      SettingsKeyPhase.apiKey: SettingsKeyResult.succeeded,
      SettingsKeyPhase.baseUrl: SettingsKeyResult.succeeded,
      SettingsKeyPhase.providerLabel: SettingsKeyResult.failed,
    });
    expect(store.attempts, [
      'write:api_key_fixture',
      'write:base_url_fixture',
      'write:provider_label_fixture',
    ]);
    expect(store.values['api_key_fixture'], _secret);
    expect(store.values['base_url_fixture'], _secretUrl);
    expect(store.values.containsKey('provider_label_fixture'), isFalse);
  });

  test('A1 saveConfig read-back mismatch marks that phase failed', () async {
    final store = await install();
    store.mismatchWrites['base_url_fixture'] = 'https://readback.invalid';
    final error = await _expectFailure(ProviderSettingsService().saveConfig(
        'fixture',
        key: _secret,
        url: _secretUrl,
        customLabel: 'Label'));
    _expectReport(error, SettingsWriteOutcome.partial, {
      SettingsKeyPhase.apiKey: SettingsKeyResult.succeeded,
      SettingsKeyPhase.baseUrl: SettingsKeyResult.failed,
    });
    expect(store.attempts, ['write:api_key_fixture', 'write:base_url_fixture']);
    expect(store.values['api_key_fixture'], _secret);
    expect(store.values['base_url_fixture'], 'https://readback.invalid');
    expect(store.values.containsKey('provider_label_fixture'), isFalse);
  });

  test('A1 saveConfig verify read failure is unverified and does not roll back',
      () async {
    final store = await install();
    store.failReadsAfterWrite.add('base_url_fixture');
    final error = await _expectFailure(ProviderSettingsService().saveConfig(
        'fixture',
        key: _secret,
        url: _secretUrl,
        customLabel: 'Label'));
    _expectReport(error, SettingsWriteOutcome.unverified, {
      SettingsKeyPhase.apiKey: SettingsKeyResult.succeeded,
      SettingsKeyPhase.baseUrl: SettingsKeyResult.unverified,
    });
    expect(store.attempts, ['write:api_key_fixture', 'write:base_url_fixture']);
    expect(store.values['api_key_fixture'], _secret);
    expect(store.values['base_url_fixture'], _secretUrl);
    expect(store.values.containsKey('provider_label_fixture'), isFalse);
    expect(error.report.outcome, isNot(SettingsWriteOutcome.noneWritten));
    expect(error.toString(), contains('written=apiKey'));
    expect(error.toString(), contains('unverified=baseUrl'));
    expect(error.toString(), isNot(contains('rollback')));
  });

  test('A1 addManualModel write failure does not write default', () async {
    final store = await install({'api_key_fixture': _secret});
    store.failWrites.add(_modelKey);
    final before = store.snapshot();
    final error = await _expectFailure(
        ProviderSettingsService().addManualModel('fixture', 'one'));
    _expectReport(error, SettingsWriteOutcome.partial, {
      SettingsKeyPhase.modelEntries: SettingsKeyResult.failed,
    });
    expect(store.attempts, ['write:$_modelKey']);
    expect(store.values, before);
  });

  test('A1 addManualModel read-back mismatch does not write default', () async {
    final store = await install();
    store.mismatchWrites[_modelKey] = '[]';
    final error = await _expectFailure(
        ProviderSettingsService().addManualModel('fixture', 'one'));
    _expectReport(error, SettingsWriteOutcome.partial, {
      SettingsKeyPhase.modelEntries: SettingsKeyResult.failed,
    });
    expect(store.attempts, ['write:$_modelKey']);
    expect(store.values[_modelKey], '[]');
    expect(store.values.containsKey(_defaultKey), isFalse);
  });

  test('A1 addManualModel verify read failure is unverified', () async {
    final store = await install();
    store.failReadsAfterWrite.add(_modelKey);
    final error = await _expectFailure(
        ProviderSettingsService().addManualModel('fixture', 'one'));
    _expectReport(error, SettingsWriteOutcome.unverified, {
      SettingsKeyPhase.modelEntries: SettingsKeyResult.unverified,
    });
    expect(store.attempts, ['write:$_modelKey']);
    expect(store.values.containsKey(_defaultKey), isFalse);
    expect(jsonDecode(store.values[_modelKey]!).single['id'], 'fixture:one');
    expect(error.report.outcome, isNot(SettingsWriteOutcome.noneWritten));
    expect(error.toString(), contains('unverified=modelEntries'));
    expect(error.toString(), contains('written=none'));
  });

  test('A1 addDiscoveredModels writes entries before default', () async {
    final store = await install();
    final service = ProviderSettingsService();
    expect(await service.addDiscoveredModels('fixture', const []), 0);
    expect(store.attempts, isEmpty);
    expect(
        await service.addDiscoveredModels('fixture', ['one', 'one', 'two']), 2);
    expect(store.attempts, ['write:$_modelKey', 'write:$_defaultKey']);
    expect(store.values[_defaultKey], 'fixture:one');
    final entries = jsonDecode(store.values[_modelKey]!) as List<dynamic>;
    expect(entries.map((entry) => entry['id']), ['fixture:one', 'fixture:two']);
    expect(entries.map((entry) => entry['enabled']), [true, false]);
  });

  test('A1 discovered models may contain colons and parse from first colon',
      () async {
    final store = await install();
    final service = ProviderSettingsService();

    expect(
        await service.addDiscoveredModels('wb2api', const [
          ' cn:deepseek-v4.1-flash ',
          'cn:glm-5.3',
        ]),
        2);
    expect(await service.addDiscoveredModels('ollama', const ['llama3:8b']), 1);

    final entries =
        (jsonDecode(store.values[_modelKey]!) as List<dynamic>).cast<Map>();
    expect(entries.map((entry) => entry['id']), [
      'wb2api:cn:deepseek-v4.1-flash',
      'wb2api:cn:glm-5.3',
      'ollama:llama3:8b',
    ]);
    for (final expected in const [
      (provider: 'wb2api', model: 'cn:deepseek-v4.1-flash'),
      (provider: 'wb2api', model: 'cn:glm-5.3'),
      (provider: 'ollama', model: 'llama3:8b'),
    ]) {
      expect(parseModel('${expected.provider}:${expected.model}'), expected);
    }
    expect(entries.map((entry) => entry['model']), [
      'cn:deepseek-v4.1-flash',
      'cn:glm-5.3',
      'llama3:8b',
    ]);
  });

  test('A1 discovered model batch still rejects any empty model atomically',
      () async {
    final store = await install();
    final before = store.snapshot();

    await expectLater(
        ProviderSettingsService()
            .addDiscoveredModels('fixture', ['one', '  ', 'two']),
        throwsA(isA<FormatException>()));

    expect(store.attempts, isEmpty);
    expect(store.values, before);
  });

  test('A1 discovered model batch still rejects provider colon atomically',
      () async {
    final store = await install();
    final before = store.snapshot();

    await expectLater(
        ProviderSettingsService().addDiscoveredModels('bad:provider', ['one']),
        throwsA(isA<FormatException>()));

    expect(store.attempts, isEmpty);
    expect(store.values, before);
  });

  test('A1 addDiscoveredModels entries failure does not write default',
      () async {
    final store = await install({'api_key_fixture': _secret});
    store.failWrites.add(_modelKey);
    final before = store.snapshot();
    final error = await _expectFailure(
        ProviderSettingsService().addDiscoveredModels('fixture', ['one']));
    _expectReport(error, SettingsWriteOutcome.partial, {
      SettingsKeyPhase.modelEntries: SettingsKeyResult.failed,
    });
    expect(store.attempts, ['write:$_modelKey']);
    expect(store.values, before);
  });

  test('A1 addDiscoveredModels keeps entries when default write fails',
      () async {
    final store = await install();
    store.failWrites.add(_defaultKey);
    final error = await _expectFailure(ProviderSettingsService()
        .addDiscoveredModels('fixture', ['one', 'two']));
    _expectReport(error, SettingsWriteOutcome.partial, {
      SettingsKeyPhase.modelEntries: SettingsKeyResult.succeeded,
      SettingsKeyPhase.defaultModel: SettingsKeyResult.failed,
    });
    expect(store.attempts, ['write:$_modelKey', 'write:$_defaultKey']);
    expect(store.values.containsKey(_defaultKey), isFalse);
    final entries = jsonDecode(store.values[_modelKey]!) as List<dynamic>;
    expect(entries.map((entry) => entry['id']), ['fixture:one', 'fixture:two']);
    expect(entries.first['enabled'], isTrue);
    expect(error.toString(), contains('written=modelEntries'));
    expect(error.toString(), contains('failed=defaultModel'));
  });

  test('A1 addDiscoveredModels keeps entries when default read-back mismatches',
      () async {
    final store = await install();
    store.mismatchWrites[_defaultKey] = 'fixture:missing';
    final error = await _expectFailure(
        ProviderSettingsService().addDiscoveredModels('fixture', ['one']));
    _expectReport(error, SettingsWriteOutcome.partial, {
      SettingsKeyPhase.modelEntries: SettingsKeyResult.succeeded,
      SettingsKeyPhase.defaultModel: SettingsKeyResult.failed,
    });
    expect(store.attempts, ['write:$_modelKey', 'write:$_defaultKey']);
    expect(store.values[_defaultKey], 'fixture:missing');
    expect(jsonDecode(store.values[_modelKey]!).single['id'], 'fixture:one');
  });

  test('A1 addDiscoveredModels leaves default unverified without rollback',
      () async {
    final store = await install();
    store.failReadsAfterWrite.add(_defaultKey);
    final error = await _expectFailure(
        ProviderSettingsService().addDiscoveredModels('fixture', ['one']));
    _expectReport(error, SettingsWriteOutcome.unverified, {
      SettingsKeyPhase.modelEntries: SettingsKeyResult.succeeded,
      SettingsKeyPhase.defaultModel: SettingsKeyResult.unverified,
    });
    expect(store.attempts, ['write:$_modelKey', 'write:$_defaultKey']);
    expect(store.values[_defaultKey], 'fixture:one');
    expect(jsonDecode(store.values[_modelKey]!).single['id'], 'fixture:one');
    expect(error.report.outcome, isNot(SettingsWriteOutcome.noneWritten));
    expect(error.toString(), contains('written=modelEntries'));
    expect(error.toString(), contains('unverified=defaultModel'));
    expect(error.toString(), isNot(contains('rollback')));
  });

  test('A1 repeated discovery does not repair a missing default', () async {
    final store = await install();
    final service = ProviderSettingsService();
    store.failWrites.add(_defaultKey);
    await _expectFailure(
        service.addDiscoveredModels('fixture', ['one', 'two']));
    store.failWrites.clear();
    store.attempts.clear();
    expect(await service.addDiscoveredModels('fixture', ['one', 'two']), 0);
    expect(store.attempts, isEmpty);
    expect(store.values.containsKey(_defaultKey), isFalse);
    final entries = jsonDecode(store.values[_modelKey]!) as List<dynamic>;
    expect(entries.map((entry) => entry['id']), ['fixture:one', 'fixture:two']);
  });

  test('A1 saveGlobalParams write failure stays on that single key', () async {
    final store = await install({_globalKey: '{"temperature":0.1}'});
    store.failWrites.add(_globalKey);
    final before = store.snapshot();
    final error = await _expectFailure(ProviderSettingsService()
        .saveGlobalParams(temperature: .5, topP: .9, maxTokens: 100));
    _expectReport(error, SettingsWriteOutcome.partial, {
      SettingsKeyPhase.globalParams: SettingsKeyResult.failed,
    });
    expect(store.attempts, ['write:$_globalKey']);
    expect(store.values, before);
  });

  test('A1 saveGlobalParams read-back mismatch is failed', () async {
    final store = await install();
    store.mismatchWrites[_globalKey] = '{}';
    final error = await _expectFailure(ProviderSettingsService()
        .saveGlobalParams(temperature: .5, topP: .9, maxTokens: 100));
    _expectReport(error, SettingsWriteOutcome.partial, {
      SettingsKeyPhase.globalParams: SettingsKeyResult.failed,
    });
    expect(store.attempts, ['write:$_globalKey']);
    expect(store.values[_globalKey], '{}');
  });

  test('A1 saveGlobalParams verify read failure is unverified', () async {
    final store = await install();
    store.failReadsAfterWrite.add(_globalKey);
    final error = await _expectFailure(ProviderSettingsService()
        .saveGlobalParams(temperature: .5, topP: .9, maxTokens: 100));
    _expectReport(error, SettingsWriteOutcome.unverified, {
      SettingsKeyPhase.globalParams: SettingsKeyResult.unverified,
    });
    expect(store.attempts, ['write:$_globalKey']);
    expect(store.values[_globalKey], isNotEmpty);
    expect(error.report.outcome, isNot(SettingsWriteOutcome.noneWritten));
    expect(error.toString(), contains('unverified=globalParams'));
    expect(error.toString(), contains('written=none'));
  });

  test('A1 saveGlobalParams success writes only the global key', () async {
    final store = await install({'api_key_fixture': _secret});
    await ProviderSettingsService()
        .saveGlobalParams(temperature: .5, topP: .9, maxTokens: 100);
    expect(store.attempts, ['write:$_globalKey']);
    expect(jsonDecode(store.values[_globalKey]!), {
      'temperature': 0.5,
      'top_p': 0.9,
      'max_tokens': 100,
    });
    expect(store.values['api_key_fixture'], _secret);
  });

  test('A1 successful saves keep void and int results', () async {
    await install();
    final service = ProviderSettingsService();
    final Future<void> saved = service.saveConfig('fixture',
        key: _secret, url: _secretUrl, customLabel: 'Label');
    await saved;
    final Future<int> added =
        service.addDiscoveredModels('fixture', ['one', 'two']);
    expect(await added, 2);
    expect(await KeyStore.read('fixture'), _secret);
    expect(await KeyStore.readBaseUrl('fixture'), _secretUrl);
    expect(await KeyStore.readProviderLabel('fixture'), 'Label');
    expect(await KeyStore.readDefaultModel(), 'fixture:one');
  });

  test('A1 duplicate manual model stays an exact StateError', () async {
    final store = await install();
    final service = ProviderSettingsService();
    await service.addManualModel('fixture', 'one');
    final attempts = store.attempts.length;
    final before = store.snapshot();
    Object? failure;
    try {
      await service.addManualModel('fixture', 'one');
    } catch (error) {
      failure = error;
    }
    expect(failure, isA<StateError>());
    expect(failure, isNot(isA<SettingsWriteException>()));
    expect((failure! as StateError).message, 'Model already exists');
    expect(failure.toString(), 'Bad state: Model already exists');
    expect(store.attempts, hasLength(attempts));
    expect(store.values, before);
  });

  test('A1 addCustom keeps succeeded config when registry write fails',
      () async {
    final store = await install({'api_key_other': _secret});
    store.failWrites.add(_customKey);
    final error = await _expectFailure(ProviderSettingsService()
        .addCustom('fixture', key: _secret, url: _secretUrl, label: 'Label'));
    _expectReport(error, SettingsWriteOutcome.partial, {
      SettingsKeyPhase.apiKey: SettingsKeyResult.succeeded,
      SettingsKeyPhase.baseUrl: SettingsKeyResult.succeeded,
      SettingsKeyPhase.providerLabel: SettingsKeyResult.succeeded,
      SettingsKeyPhase.customProviders: SettingsKeyResult.failed,
    });
    expect(store.attempts, [
      'write:api_key_fixture',
      'write:base_url_fixture',
      'write:provider_label_fixture',
      'write:$_customKey',
    ]);
    expect(store.values['api_key_fixture'], _secret);
    expect(store.values['base_url_fixture'], _secretUrl);
    expect(store.values['provider_label_fixture'], 'Label');
    expect(store.values.containsKey(_customKey), isFalse);
    expect(store.values['api_key_other'], _secret);
    expect(error.toString(), contains('written=apiKey,baseUrl,providerLabel'));
  });
}

Future<void> _expectSafeStateError(
    Future<Object?> action, String message) async {
  final logs = <String>[];
  Object? failure;
  await _watch(logs, () async {
    try {
      await action;
    } catch (error) {
      failure = error;
    }
  });
  expect(failure, isA<StateError>());
  expect(failure, isNot(isA<SettingsWriteException>()));
  final error = failure! as StateError;
  expect(error.message, message);
  _expectNoSecret('${error.message} ${error.toString()}', logs);
}

Future<SettingsWriteException> _expectFailure(Future<Object?> action) async {
  final logs = <String>[];
  Object? failure;
  await _watch(logs, () async {
    try {
      await action;
    } catch (error) {
      failure = error;
    }
  });
  expect(failure, isA<SettingsWriteException>());
  expect(failure, isA<StateError>());
  final error = failure! as SettingsWriteException;
  _expectNoSecret('${error.message} ${error.toString()}', logs);
  expect(error.message, error.report.safeMessage());
  expect(error.toString(),
      'SettingsWriteException: ${error.report.safeMessage()}');
  return error;
}

void _expectReport(
  SettingsWriteException error,
  SettingsWriteOutcome outcome, [
  Map<SettingsKeyPhase, SettingsKeyResult> changed = const {},
]) {
  expect(error.report.outcome, outcome);
  expect(error.toString(), contains('outcome=${outcome.name}'));
  for (final phase in SettingsKeyPhase.values) {
    expect(
        error.report[phase], changed[phase] ?? SettingsKeyResult.notAttempted,
        reason: phase.name);
  }
  String names(SettingsKeyResult result) {
    final found = [
      for (final phase in SettingsKeyPhase.values)
        if ((changed[phase] ?? SettingsKeyResult.notAttempted) == result)
          phase.name,
    ];
    return found.isEmpty ? 'none' : found.join(',');
  }

  final text = error.toString();
  expect(text, contains('written=${names(SettingsKeyResult.succeeded)}'));
  expect(text, contains('failed=${names(SettingsKeyResult.failed)}'));
  expect(text, contains('unverified=${names(SettingsKeyResult.unverified)}'));
  expect(
      text, contains('notAttempted=${names(SettingsKeyResult.notAttempted)}'));
}

void _expectNoSecret(String text, List<String> logs) {
  final combined = '$text\n${logs.join('\n')}';
  for (final needle in const [
    _secret,
    _secretUrl,
    'PlatformException',
    _platformText,
    _platformDetails,
  ]) {
    expect(combined, isNot(contains(needle)), reason: 'forbidden needle');
  }
}

Future<void> _watch(List<String> logs, Future<void> Function() body) {
  final previousDebug = debugPrint;
  final previousError = FlutterError.onError;
  debugPrint = (String? message, {int? wrapWidth}) {
    logs.add(message ?? '');
  };
  FlutterError.onError = (FlutterErrorDetails details) {
    logs.add(details.exceptionAsString());
  };
  return runZoned(
    () async {
      try {
        await body();
      } finally {
        debugPrint = previousDebug;
        FlutterError.onError = previousError;
      }
    },
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => logs.add(line),
    ),
  );
}

class _FaultStore {
  _FaultStore(Map<String, String> initial)
      : values = Map<String, String>.from(initial);

  final Map<String, String> values;
  final List<String> attempts = [];
  final Set<String> failReads = {};
  final Set<String> failReadsAfterWrite = {};
  final Set<String> _armedReads = {};
  final Set<String> failWrites = {};
  final Map<String, String> mismatchWrites = {};
  int readCalls = 0;

  Map<String, String> snapshot() => Map<String, String>.from(values);

  bool _readShouldThrow(String? key) =>
      key != null && (failReads.contains(key) || _armedReads.remove(key));

  void _armPostWriteRead(String? key) {
    if (key != null && failReadsAfterWrite.contains(key)) {
      _armedReads.add(key);
    }
  }
}
