import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
// The platform interface is already pulled by flutter_secure_storage; this
// test uses its existing MethodChannel implementation without adding a dep.
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/application/provider_settings.dart';
import 'package:muse_app/core/services/key_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const customKey = 'custom_providers';
  const modelKey = 'model_entries';
  const defaultKey = 'default_model';
  const storage = FlutterSecureStorage();
  const storageChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  Future<_MethodChannelStore> installMethodChannelStore(
      Map<String, String> initial) async {
    final store = _MethodChannelStore(initial);
    FlutterSecureStoragePlatform.instance = MethodChannelFlutterSecureStorage();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storageChannel, (call) async {
      final arguments = (call.arguments as Map?)?.cast<String, dynamic>() ??
          const <String, dynamic>{};
      final key = arguments['key'] as String?;
      switch (call.method) {
        case 'read':
          store.readCalls++;
          if (key == store.failingReadKey) {
            throw PlatformException(
              code: 'synthetic_read_failure',
              message: 'fixture secret read failure',
              details: 'fixture raw payload',
            );
          }
          return store.values[key];
        case 'write':
          store.values[key!] = arguments['value'] as String;
          store.writeCount++;
          store.writeCalls++;
          store.mutations.add('write:$key');
          return null;
        case 'delete':
          store.values.remove(key);
          store.writeCount++;
          store.deleteCalls++;
          store.mutations.add('delete:$key');
          return null;
        case 'containsKey':
          return store.values.containsKey(key);
        case 'readAll':
          return Map<String, String>.from(store.values);
        case 'deleteAll':
          store.values.clear();
          store.writeCount++;
          store.deleteAllCalls++;
          store.mutations.add('deleteAll');
          return null;
        default:
          throw UnimplementedError(
              'unsupported secure storage call: ${call.method}');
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

  test('missing registries remain writable for the first save', () async {
    final service = ProviderSettingsService();

    await service.addCustom('first',
        key: 'fixture', url: 'https://example.invalid');
    await service.addManualModel('first', 'model');

    expect(await service.customProviders(), ['first']);
    expect((await service.models()).single['id'], 'first:model');
    expect(await KeyStore.readDefaultModel(), 'first:model');
  });

  test(
      'default model strict read distinguishes storage failure from legacy empty',
      () async {
    const raw = 'fixture secret read failure';
    final store =
        await installMethodChannelStore({defaultKey: 'fixture:model'});
    store.failingReadKey = defaultKey;

    await expectLater(KeyStore.readDefaultModelStrict(), throwsStateError);
    await expectLater(KeyStore.readDefaultModel(), completion(isEmpty));
    try {
      await KeyStore.readDefaultModelStrict();
    } on StateError catch (error) {
      expect(error.message, 'Unable to read default model');
      expect('$error', isNot(contains(raw)));
      expect('$error', isNot(contains('fixture raw payload')));
    }

    store.failingReadKey = null;
    store.values.remove(defaultKey);
    expect(await KeyStore.readDefaultModelStrict(), isEmpty);
    store.values[defaultKey] = '';
    expect(await KeyStore.readDefaultModelStrict(), isEmpty);
    store.values[defaultKey] = 'fixture:model';
    expect(await KeyStore.readDefaultModelStrict(), 'fixture:model');
  });

  test('default model read failure blocks writes before set and legacy select',
      () async {
    const raw =
        '[{"id":"fixture:a","provider":"fixture","model":"a","enabled":true}]';
    final store = await installMethodChannelStore(
        {modelKey: raw, defaultKey: 'fixture:a'});
    final service = ProviderSettingsService();
    for (final operation in [
      (name: 'switch', run: () => service.setModelEnabled('fixture:a', false)),
      (
        name: 'switch enable',
        run: () => service.setModelEnabled('fixture:a', true)
      ),
      (
        name: 'legacy',
        run: () => service.selectModel('fixture:a', enabled: false)
      ),
      (
        name: 'legacy enable',
        run: () => service.selectModel('fixture:a', enabled: true)
      ),
    ]) {
      store.failingReadKey = defaultKey;
      final before = Map<String, String>.from(store.values);
      final writesBefore = store.writeCount;
      await expectLater(operation.run(), throwsStateError,
          reason: operation.name);
      expect(store.writeCount, writesBefore, reason: operation.name);
      expect(store.values, before, reason: operation.name);
      store.failingReadKey = null;
    }
  });

  test('migrating old default fails before any write when default read fails',
      () async {
    final store = await installMethodChannelStore({
      modelKey: '[]',
      defaultKey: 'ark:legacy',
    });
    store.failingReadKey = defaultKey;
    final before = Map<String, String>.from(store.values);
    await expectLater(
        ProviderSettingsService().migrateOldDefault(), throwsStateError);
    expect(store.writeCount, 0);
    expect(store.values, before);
  });

  test('custom registry corruption rejects add and delete before config writes',
      () async {
    const raw = '{"not":"a-list"}';
    FlutterSecureStorage.setMockInitialValues({
      customKey: raw,
      'api_key_existing': 'fixture-old',
      'base_url_existing': 'https://old.invalid',
      'provider_label_existing': 'Old',
    });
    final service = ProviderSettingsService();

    await expectLater(
      service.addCustom('new', key: 'fixture-new', url: 'https://new.invalid'),
      throwsStateError,
    );
    expect(await storage.read(key: customKey), raw);
    expect(await KeyStore.read('new'), isEmpty);
    expect(await KeyStore.readBaseUrl('new'), isEmpty);

    await expectLater(service.deleteCustom('existing'), throwsStateError);
    expect(await storage.read(key: customKey), raw);
    expect(await KeyStore.read('existing'), 'fixture-old');
    expect(await KeyStore.readBaseUrl('existing'), 'https://old.invalid');
    expect(await KeyStore.readProviderLabel('existing'), 'Old');
  });

  test(
      'custom registry wrong element types fail closed without rewriting bytes',
      () async {
    const raw = '["existing", 7]';
    FlutterSecureStorage.setMockInitialValues({customKey: raw});

    await expectLater(
      ProviderSettingsService()
          .addCustom('new', key: 'fixture', url: 'https://new.invalid'),
      throwsStateError,
    );
    expect(await storage.read(key: customKey), raw);
  });

  test('model registry corruption rejects every read-modify-write path',
      () async {
    const raw = '{"not":"a-list"}';
    final service = ProviderSettingsService();

    Future<void> reset({String defaultModel = 'old:model'}) async {
      FlutterSecureStorage.setMockInitialValues({
        modelKey: raw,
        defaultKey: defaultModel,
      });
    }

    await reset();
    await expectLater(service.addManualModel('new', 'model'), throwsStateError);
    expect(await storage.read(key: modelKey), raw);
    expect(await KeyStore.readDefaultModel(), 'old:model');

    await reset();
    await expectLater(service.selectModel('old:model'), throwsStateError);
    expect(await storage.read(key: modelKey), raw);
    expect(await KeyStore.readDefaultModel(), 'old:model');

    await reset();
    await expectLater(service.removeModel('old:model'), throwsStateError);
    expect(await storage.read(key: modelKey), raw);
    expect(await KeyStore.readDefaultModel(), 'old:model');

    await reset();
    await expectLater(
        service.addDiscoveredModels('new', ['model']), throwsStateError);
    expect(await storage.read(key: modelKey), raw);
    expect(await KeyStore.readDefaultModel(), 'old:model');

    await reset(defaultModel: 'ark:legacy');
    await expectLater(service.migrateOldDefault(), throwsStateError);
    expect(await storage.read(key: modelKey), raw);
    expect(await KeyStore.readDefaultModel(), 'ark:legacy');
  });

  test('model registry wrong entry shape fails closed without rewriting bytes',
      () async {
    const raw = '[{"id":"old:model"}]';
    FlutterSecureStorage.setMockInitialValues({modelKey: raw});

    await expectLater(ProviderSettingsService().addManualModel('new', 'model'),
        throwsStateError);
    expect(await storage.read(key: modelKey), raw);
  });

  test(
      'custom registry MethodChannel read failure is fail-closed and recoverable',
      () async {
    const raw = '["existing-a","existing-b"]';
    final store = await installMethodChannelStore({
      customKey: raw,
      defaultKey: 'existing-a:model',
      'api_key_existing-a': 'fixture-old-a',
      'base_url_existing-a': 'https://old-a.invalid',
      'provider_label_existing-a': 'Existing A',
      'api_key_existing-b': 'fixture-old-b',
      'base_url_existing-b': 'https://old-b.invalid',
      'provider_label_existing-b': 'Existing B',
    });
    final service = ProviderSettingsService();
    store.failingReadKey = customKey;

    Object? failure;
    try {
      await service.addCustom('recovered',
          key: 'fixture-new', url: 'https://new.invalid');
    } catch (error) {
      failure = error;
    }
    expect(failure, isA<StateError>());
    expect('$failure', isNot(contains('fixture raw payload')));
    expect('$failure', isNot(contains(raw)));
    expect(store.writeCount, 0);
    expect(store.values[customKey], raw);
    expect(store.values[defaultKey], 'existing-a:model');
    expect(store.values['api_key_recovered'], isNull);
    expect(store.values['base_url_recovered'], isNull);

    store.failingReadKey = null;
    await service.addCustom('recovered',
        key: 'fixture-new', url: 'https://new.invalid');
    expect(await service.customProviders(),
        ['existing-a', 'existing-b', 'recovered']);
    expect(store.values['api_key_existing-a'], 'fixture-old-a');
    expect(store.values['api_key_existing-b'], 'fixture-old-b');
    expect(store.values['api_key_recovered'], 'fixture-new');
    expect(store.values[defaultKey], 'existing-a:model');
  });

  test(
      'model registry MethodChannel read failure is fail-closed and recoverable',
      () async {
    const raw =
        '[{"id":"existing-a:first","provider":"existing-a","model":"first","enabled":true},'
        '{"id":"existing-b:second","provider":"existing-b","model":"second","enabled":false}]';
    final store = await installMethodChannelStore({
      modelKey: raw,
      defaultKey: 'existing-a:first',
    });
    final service = ProviderSettingsService();
    store.failingReadKey = modelKey;

    Object? failure;
    try {
      await service.addManualModel('recovered', 'new');
    } catch (error) {
      failure = error;
    }
    expect(failure, isA<StateError>());
    expect('$failure', isNot(contains('fixture raw payload')));
    expect('$failure', isNot(contains(raw)));
    expect(store.writeCount, 0);
    expect(store.values[modelKey], raw);
    expect(store.values[defaultKey], 'existing-a:first');

    store.failingReadKey = null;
    await service.addManualModel('recovered', 'new');
    await service.selectModel('existing-b:second');
    final entries = await service.models();
    expect(entries.map((entry) => entry['id']), [
      'existing-a:first',
      'existing-b:second',
      'recovered:new',
    ]);
    expect(
        entries.where((entry) => entry['enabled'] == true).map((e) => e['id']),
        unorderedEquals(
            ['existing-a:first', 'existing-b:second', 'recovered:new']));
    expect(await KeyStore.readDefaultModel(), 'existing-b:second');
    expect(store.values[modelKey], isNot(raw));
    expect(
        jsonDecode(store.values[modelKey]!)
            .map((entry) => (entry as Map)['id']),
        [
          'existing-a:first',
          'existing-b:second',
          'recovered:new',
        ]);
  });

  test('selecting defaults and manual additions preserve other enabled states',
      () async {
    final service = ProviderSettingsService();
    await service.addDiscoveredModels('fixture', ['one', 'two', 'disabled']);
    await service.addManualModel('fixture', 'three');
    final beforeSelect = await service.models();
    expect(beforeSelect.map((e) => e['enabled']), [true, false, false, true]);
    await service.selectModel('fixture:two');
    final afterSelect = await service.models();
    expect(afterSelect.where((e) => e['id'] != 'fixture:two'),
        beforeSelect.where((e) => e['id'] != 'fixture:two'));
    expect(afterSelect.singleWhere((e) => e['id'] == 'fixture:two')['enabled'],
        isTrue);
    expect(await KeyStore.readDefaultModel(), 'fixture:two');
    await service.selectModel('fixture:three');
    expect(await service.models(), afterSelect);
    expect(await KeyStore.readDefaultModel(), 'fixture:three');
    await service.addManualModel('fixture', 'four');
    final afterAdd = await service.models();
    expect(afterAdd.take(afterSelect.length), afterSelect);
    expect(afterAdd.last, {
      'id': 'fixture:four',
      'provider': 'fixture',
      'model': 'four',
      'enabled': true
    });
    expect(await KeyStore.readDefaultModel(), 'fixture:four');
  });

  test('legacy disabling reselects first enabled model or clears default',
      () async {
    final service = ProviderSettingsService();
    await service.addDiscoveredModels('fixture', ['one', 'disabled']);
    await service.addManualModel('fixture', 'two');
    await service.selectModel('fixture:two', enabled: false);
    expect((await service.models()).map((e) => e['enabled']),
        [true, false, false]);
    expect(await KeyStore.readDefaultModel(), 'fixture:one');
    await service.selectModel('fixture:one', enabled: false);
    expect((await service.models()).map((e) => e['enabled']),
        [false, false, false]);
    expect(await KeyStore.readDefaultModel(), isEmpty);
  });

  test(
      'removing current default reselects first enabled model or clears default',
      () async {
    final service = ProviderSettingsService();
    await service.addManualModel('fixture', 'one');
    await service.addManualModel('fixture', 'two');
    await service.addDiscoveredModels('fixture', ['disabled']);
    await service.addManualModel('fixture', 'three');
    await service.removeModel('fixture:three');
    expect(await KeyStore.readDefaultModel(), 'fixture:one');
    expect((await service.models()).map((e) => e['id']),
        ['fixture:one', 'fixture:two', 'fixture:disabled']);
    expect(
        (await service.models()).map((e) => e['enabled']), [true, true, false]);
    await service.removeModel('fixture:one');
    expect(await KeyStore.readDefaultModel(), 'fixture:two');
    await service.removeModel('fixture:two');
    expect(await KeyStore.readDefaultModel(), isEmpty);
    expect((await service.models()).single['id'], 'fixture:disabled');
    expect((await service.models()).single['enabled'], isFalse);
  });

  test(
      'discovery preserves states and enables first new model only without active models',
      () async {
    final service = ProviderSettingsService();
    expect(await service.addDiscoveredModels('fixture', ['one', 'two']), 2);
    expect((await service.models()).map((e) => e['enabled']), [true, false]);
    expect(await KeyStore.readDefaultModel(), 'fixture:one');
    await service.addManualModel('fixture', 'three');
    final before = await service.models();
    expect(await service.addDiscoveredModels('fixture', ['one', 'four']), 1);
    expect((await service.models()).take(before.length), before);
    expect((await service.models()).last['enabled'], isFalse);
    expect(await KeyStore.readDefaultModel(), 'fixture:three');
    await service.selectModel('fixture:one', enabled: false);
    await service.selectModel('fixture:three', enabled: false);
    final disabled = await service.models();
    expect(await service.addDiscoveredModels('fixture', ['five', 'six']), 2);
    final after = await service.models();
    expect(after.take(disabled.length), disabled);
    expect(after.skip(disabled.length).map((e) => e['enabled']), [true, false]);
    expect(await KeyStore.readDefaultModel(), 'fixture:five');
  });

  test('normal reselect and deduplication retain existing model entries',
      () async {
    final service = ProviderSettingsService();
    await service.addManualModel('old', 'one');
    await service.addManualModel('old', 'two');
    await expectLater(service.addManualModel('old', 'two'), throwsStateError);
    await service.selectModel('old:one');

    final entries = await service.models();
    expect(entries, hasLength(2));
    expect(
        entries.map((entry) => entry['id']).toList(), ['old:one', 'old:two']);
    expect(
        entries.where((entry) => entry['enabled'] == true).map((e) => e['id']),
        unorderedEquals(['old:one', 'old:two']));
    expect(await KeyStore.readDefaultModel(), 'old:one');
    expect(jsonEncode(await KeyStore.readModelEntriesStrict()),
        jsonEncode(entries));
  });

  for (final legacy in [false, true]) {
    test(
        'SP3 ${legacy ? 'legacy' : 'switch'} disabling non-default preserves C',
        () async {
      final service = ProviderSettingsService();
      for (final name in ['a', 'b', 'c']) {
        await service.addManualModel('fixture', name);
      }
      final before = await service.modelsStrict();
      if (legacy) {
        await service.selectModel('fixture:a', enabled: false);
      } else {
        await service.setModelEnabled('fixture:a', false);
      }
      final after = await service.modelsStrict();
      expect(after.first, {...before.first, 'enabled': false});
      expect(after.skip(1), before.skip(1));
      expect(after.map((e) => e['enabled']), [false, true, true]);
      expect(await KeyStore.readDefaultModel(), 'fixture:c');
    });

    test(
        'SP3 ${legacy ? 'legacy' : 'switch'} disabling default reselects then clears',
        () async {
      final service = ProviderSettingsService();
      for (final name in ['a', 'b', 'c']) {
        await service.addManualModel('fixture', name);
      }
      for (final id in ['c', 'a', 'b']) {
        if (legacy) {
          await service.selectModel('fixture:$id', enabled: false);
        } else {
          await service.setModelEnabled('fixture:$id', false);
        }
        final remaining = await service.modelsStrict();
        expect(
            remaining.map((e) => e['enabled']),
            switch (id) {
              'c' => [true, true, false],
              'a' => [false, true, false],
              _ => [false, false, false],
            });
        expect(
            await KeyStore.readDefaultModel(),
            switch (id) {
              'c' => 'fixture:a',
              'a' => 'fixture:b',
              _ => '',
            });
      }
    });
  }

  test('SP3 enabling preserves default and bootstraps from all disabled',
      () async {
    final service = ProviderSettingsService();
    await service.addDiscoveredModels('fixture', ['a', 'b', 'c']);
    final before = await service.modelsStrict();
    await service.setModelEnabled('fixture:c', true);
    expect(await service.modelsStrict(), [
      before[0],
      before[1],
      {...before[2], 'enabled': true}
    ]);
    expect(await KeyStore.readDefaultModel(), 'fixture:a');
    await service.selectModel('fixture:c');
    expect((await service.modelsStrict()).map((e) => e['enabled']),
        [true, false, true]);
    expect(await KeyStore.readDefaultModel(), 'fixture:c');
    await service.setModelEnabled('fixture:a', false);
    await service.setModelEnabled('fixture:c', false);
    expect((await service.modelsStrict()).map((e) => e['enabled']),
        [false, false, false]);
    expect(await KeyStore.readDefaultModel(), isEmpty);
    await service.setModelEnabled('fixture:b', true);
    expect((await service.modelsStrict()).map((e) => e['enabled']),
        [false, true, false]);
    expect(await KeyStore.readDefaultModel(), 'fixture:b');
  });

  test('SP3 invalid id and strict corruption or read failures write nothing',
      () async {
    const raw =
        '[{"id":"fixture:a","provider":"fixture","model":"a","enabled":true}]';
    final store = await installMethodChannelStore(
        {modelKey: raw, defaultKey: 'fixture:a'});
    final service = ProviderSettingsService();
    for (final legacy in [false, true]) {
      for (final enabled in [false, true]) {
        for (final fault in ['missing', 'corrupt', 'read']) {
          store.values[modelKey] =
              fault == 'corrupt' ? '{"invalid":true}' : raw;
          store.failingReadKey = fault == 'read' ? modelKey : null;
          final before = Map<String, String>.from(store.values);
          final id = fault == 'missing' ? 'fixture:missing' : 'fixture:a';
          await expectLater(
              legacy
                  ? service.selectModel(id, enabled: enabled)
                  : service.setModelEnabled(id, enabled),
              throwsStateError);
          expect(store.writeCount, 0);
          expect(store.values, before);
        }
      }
    }
    store.failingReadKey = null;
    store.values[modelKey] = raw;
    await service.setModelEnabled('fixture:a', false);
    expect((await service.modelsStrict()).single['enabled'], isFalse);
    expect(await KeyStore.readDefaultModel(), isEmpty);
  });

  test('SP3 duplicate manual addition is exact and zero-write', () async {
    final store = await installMethodChannelStore({});
    final service = ProviderSettingsService();
    await service.addManualModel('fixture', 'a');
    await service.addManualModel('fixture', 'b');
    await service.setModelEnabled('fixture:a', false);
    final before = Map<String, String>.from(store.values);
    final writesBefore = store.writeCount;
    await expectLater(
        service.addManualModel('fixture', ' a '),
        throwsA(isA<StateError>()
            .having((e) => e.message, 'message', 'Model already exists')));
    expect(store.writeCount, writesBefore);
    expect(store.values, before);
    expect(
        (await service.modelsStrict()).map((e) => e['enabled']), [false, true]);
    expect(await KeyStore.readDefaultModel(), 'fixture:b');
  });

  const discoveredBatchMessage = 'Invalid discovered model batch';
  const discoveredBatchText =
      'FormatException: Invalid discovered model batch';

  Future<({_DiscoverProbe service, _MethodChannelStore store})>
      openDiscoveredProbe() async {
    const raw =
        '[{"id":"fixture:kept","provider":"fixture","model":"kept","enabled":true}]';
    final store = await installMethodChannelStore({
      modelKey: raw,
      defaultKey: 'fixture:kept',
      'api_key_fixture': 'sentinel-c3-stored',
      'base_url_fixture': 'https://fixture.invalid',
    });
    return (service: _DiscoverProbe(), store: store);
  }

  Future<void> expectDiscoveredBatchRejected(
    _DiscoverProbe service,
    _MethodChannelStore store, {
    required String provider,
    required List<String> models,
    required String reason,
  }) async {
    Future<void> once(String phase) async {
      final before = Map<String, String>.from(store.values);
      final reads = store.readCalls;
      final writes = store.writeCalls;
      final deletes = store.deleteCalls;
      final clears = store.deleteAllCalls;
      final mutations = List<String>.from(store.mutations);
      final discovers = service.discoverCalls;
      Object? failure;
      try {
        await service.addDiscoveredModels(provider, models);
      } catch (error) {
        failure = error;
      }
      expect(failure, isA<FormatException>(), reason: '$reason/$phase');
      final error = failure! as FormatException;
      expect(error.message, discoveredBatchMessage, reason: '$reason/$phase');
      expect(error.source, isNull, reason: '$reason/$phase');
      expect(error.offset, isNull, reason: '$reason/$phase');
      expect(error.toString(), discoveredBatchText, reason: '$reason/$phase');
      expect(store.readCalls, reads, reason: '$reason/$phase');
      expect(store.writeCalls, writes, reason: '$reason/$phase');
      expect(store.deleteCalls, deletes, reason: '$reason/$phase');
      expect(store.deleteAllCalls, clears, reason: '$reason/$phase');
      expect(store.mutations, mutations, reason: '$reason/$phase');
      expect(store.values, before, reason: '$reason/$phase');
      expect(service.discoverCalls, discovers, reason: '$reason/$phase');
    }

    store.failingReadKey = null;
    await once('storage-readable');
    store.failingReadKey = modelKey;
    await once('model-read-armed');
    store.failingReadKey = null;
  }

  test(
      'C3 addDiscoveredModels rejects a blank provider before any read or write',
      () async {
    final opened = await openDiscoveredProbe();
    final service = opened.service;
    final store = opened.store;
    final initial = Map<String, String>.from(store.values);
    const legal = ['legal-model', 'also-legal'];
    for (final provider in ['', '   ', '\t\n', '\u00A0', ' \u00A0 ']) {
      await expectDiscoveredBatchRejected(
        service,
        store,
        provider: provider,
        models: legal,
        reason: 'blank provider ${jsonEncode(provider)}',
      );
    }
    expect(store.readCalls, 0);
    expect(store.writeCalls, 0);
    expect(store.deleteCalls, 0);
    expect(store.deleteAllCalls, 0);
    expect(store.mutations, isEmpty);
    expect(store.values, initial);
    expect(service.discoverCalls, 0);
  });

  test(
      'C3 addDiscoveredModels rejects a provider containing a colon before any read or write',
      () async {
    final opened = await openDiscoveredProbe();
    final service = opened.service;
    final store = opened.store;
    final initial = Map<String, String>.from(store.values);
    const legal = ['legal-model', 'also-legal'];
    for (final provider in [
      'sentinel-c3-secret:owned',
      ':fixture',
      'fixture:',
      ' : ',
      'sentinel-c3-secret:owned ',
    ]) {
      await expectDiscoveredBatchRejected(
        service,
        store,
        provider: provider,
        models: legal,
        reason: 'colon provider ${jsonEncode(provider)}',
      );
      await expectDiscoveredBatchRejected(
        service,
        store,
        provider: provider,
        models: const [],
        reason: 'colon provider with no models ${jsonEncode(provider)}',
      );
    }
    expect(store.readCalls, 0);
    expect(store.writeCalls, 0);
    expect(store.deleteCalls, 0);
    expect(store.deleteAllCalls, 0);
    expect(store.mutations, isEmpty);
    expect(store.values, initial);
    expect(service.discoverCalls, 0);
  });

  test(
      'C3 addDiscoveredModels rejects a blank model before any read or write',
      () async {
    final opened = await openDiscoveredProbe();
    final service = opened.service;
    final store = opened.store;
    final initial = Map<String, String>.from(store.values);
    for (final models in [
      [''],
      ['', ''],
    ]) {
      await expectDiscoveredBatchRejected(
        service,
        store,
        provider: 'fixture',
        models: models,
        reason: 'blank model ${jsonEncode(models)}',
      );
    }
    expect(store.readCalls, 0);
    expect(store.writeCalls, 0);
    expect(store.deleteCalls, 0);
    expect(store.deleteAllCalls, 0);
    expect(store.mutations, isEmpty);
    expect(store.values, initial);
    expect(service.discoverCalls, 0);
  });

  test(
      'C3 addDiscoveredModels rejects a whitespace-only model before any read or write',
      () async {
    final opened = await openDiscoveredProbe();
    final service = opened.service;
    final store = opened.store;
    final initial = Map<String, String>.from(store.values);
    for (final model in [' ', '   ', '\t', '\n', '\u00A0', ' \t\u00A0\n ']) {
      await expectDiscoveredBatchRejected(
        service,
        store,
        provider: 'fixture',
        models: [model],
        reason: 'whitespace model ${jsonEncode(model)}',
      );
    }
    expect(store.readCalls, 0);
    expect(store.writeCalls, 0);
    expect(store.deleteCalls, 0);
    expect(store.deleteAllCalls, 0);
    expect(store.mutations, isEmpty);
    expect(store.values, initial);
    expect(service.discoverCalls, 0);
  });

  test('C3 addDiscoveredModels accepts colons without changing current default',
      () async {
    final opened = await openDiscoveredProbe();
    final service = opened.service;
    final store = opened.store;
    const models = [
      'sentinel-c3-secret:bad',
      ':model',
      'model:',
      'a:b:c',
      ' : ',
      'legal-model',
    ];

    expect(await service.addDiscoveredModels('fixture', models), models.length);

    final entries = await service.modelsStrict();
    expect(entries.map((entry) => entry['id']), [
      'fixture:kept',
      for (final model in models) 'fixture:${model.trim()}',
    ]);
    expect(entries.skip(1).map((entry) => entry['model']),
        models.map((model) => model.trim()));
    expect(entries.skip(1).every((entry) => entry['enabled'] == false), isTrue);
    expect(await KeyStore.readDefaultModel(), 'fixture:kept');
    expect(store.mutations, ['write:model_entries']);
    expect(store.writeCalls, 1);
    expect(store.deleteCalls, 0);
    expect(store.deleteAllCalls, 0);
    expect(service.discoverCalls, 0);
  });

  test(
      'C3 addDiscoveredModels rejects a mixed legal and blank batch before any read or write',
      () async {
    final opened = await openDiscoveredProbe();
    final service = opened.service;
    final store = opened.store;
    final initial = Map<String, String>.from(store.values);
    const cases = <List<String>>[
      ['legal-model', ''],
      ['', 'legal-model'],
      ['legal-model', '   '],
      ['legal-model', '\u00A0'],
      ['legal-model', 'also-legal', ''],
      [' ', 'legal-model'],
      ['legal-model', '\t', 'also-legal'],
    ];
    for (final models in cases) {
      await expectDiscoveredBatchRejected(
        service,
        store,
        provider: 'fixture',
        models: models,
        reason: 'mixed batch ${jsonEncode(models)}',
      );
    }
    expect(store.readCalls, 0);
    expect(store.writeCalls, 0);
    expect(store.deleteCalls, 0);
    expect(store.deleteAllCalls, 0);
    expect(store.mutations, isEmpty);
    expect(store.values, initial);
    expect(service.discoverCalls, 0);
  });

  test(
      'C3 addDiscoveredModels keeps count dedup enablement and current default write order',
      () async {
    final store = await installMethodChannelStore({});
    final service = _DiscoverProbe();

    List<Map<String, dynamic>> entries() {
      final decoded = jsonDecode(store.values[modelKey]!) as List<dynamic>;
      return decoded
          .map((entry) => Map<String, dynamic>.from(entry as Map))
          .toList();
    }

    expect(await service.addDiscoveredModels('fixture', const []), 0);
    expect(store.mutations, isEmpty);
    expect(store.writeCalls, 0);
    expect(store.deleteCalls, 0);
    expect(store.deleteAllCalls, 0);
    expect(service.discoverCalls, 0);

    expect(
        await service.addDiscoveredModels('fixture', ['one', 'one', 'two']),
        2);
    expect(store.mutations, ['write:model_entries', 'write:default_model']);
    expect(store.values[defaultKey], 'fixture:one');
    expect(entries(), [
      {
        'id': 'fixture:one',
        'provider': 'fixture',
        'model': 'one',
        'enabled': true
      },
      {
        'id': 'fixture:two',
        'provider': 'fixture',
        'model': 'two',
        'enabled': false
      },
    ]);
    expect(store.writeCalls, 2);
    expect(store.deleteCalls, 0);
    expect(store.deleteAllCalls, 0);

    store.mutations.clear();
    expect(await service.addDiscoveredModels('fixture', ['one', 'four']), 1);
    expect(store.mutations, ['write:model_entries']);
    expect(store.values[defaultKey], 'fixture:one');
    expect(entries().map((entry) => entry['id']),
        ['fixture:one', 'fixture:two', 'fixture:four']);
    expect(entries().map((entry) => entry['enabled']), [true, false, false]);
    expect(store.writeCalls, 3);

    store.mutations.clear();
    final beforeDuplicates = Map<String, String>.from(store.values);
    expect(
        await service.addDiscoveredModels('fixture', ['one', 'two', 'four']),
        0);
    expect(store.mutations, isEmpty);
    expect(store.values, beforeDuplicates);
    expect(store.writeCalls, 3);
    expect(store.deleteCalls, 0);
    expect(store.deleteAllCalls, 0);

    store.mutations.clear();
    expect(await service.addDiscoveredModels('fixture', [' gpt-4o ']), 1);
    expect(store.mutations, ['write:model_entries']);
    expect(entries().last, {
      'id': 'fixture:gpt-4o',
      'provider': 'fixture',
      'model': 'gpt-4o',
      'enabled': false
    });
    expect(entries().take(3).map((entry) => entry['enabled']),
        [true, false, false]);
    expect(store.values[defaultKey], 'fixture:one');

    await service.setModelEnabled('fixture:one', false);
    expect(await KeyStore.readDefaultModel(), isEmpty);
    expect(entries().every((entry) => entry['enabled'] == false), isTrue);
    store.mutations.clear();
    final disabled = entries();
    expect(await service.addDiscoveredModels('fixture', ['five', 'six']), 2);
    expect(store.mutations, ['write:model_entries', 'write:default_model']);
    expect(store.values[defaultKey], 'fixture:five');
    final afterDisabled = entries();
    expect(afterDisabled.take(disabled.length), disabled);
    expect(
        afterDisabled.skip(disabled.length).map((entry) => entry['enabled']),
        [true, false]);
    expect(afterDisabled.skip(disabled.length).map((entry) => entry['id']),
        ['fixture:five', 'fixture:six']);

    store.mutations.clear();
    expect(
        await service.addDiscoveredModels(' fixture ', [' model ']), 1);
    expect(store.mutations, ['write:model_entries']);
    expect(entries().last, {
      'id': 'fixture:model',
      'provider': 'fixture',
      'model': 'model',
      'enabled': false
    });
    expect(store.values[defaultKey], 'fixture:five');
    expect(service.discoverCalls, 0);
    expect(store.deleteAllCalls, 0);
  });

  test(
      'C3 addDiscoveredModels trims stored ids and deduplicates normalized names',
      () async {
    final store = await installMethodChannelStore({});
    final service = _DiscoverProbe();
    expect(await service.addDiscoveredModels('fixture', ['gpt-4o']), 1);
    store.mutations.clear();

    expect(
        await service.addDiscoveredModels(
            ' fixture ', [' gpt-4o ', 'gpt-4o', ' new-model ']),
        1);

    final entries = (jsonDecode(store.values[modelKey]!) as List<dynamic>)
        .map((entry) => Map<String, dynamic>.from(entry as Map))
        .toList();
    expect(entries, [
      {
        'id': 'fixture:gpt-4o',
        'provider': 'fixture',
        'model': 'gpt-4o',
        'enabled': true
      },
      {
        'id': 'fixture:new-model',
        'provider': 'fixture',
        'model': 'new-model',
        'enabled': false
      },
    ]);
    expect(store.mutations, ['write:model_entries']);
    expect(store.values[defaultKey], 'fixture:gpt-4o');
  });
}

class _MethodChannelStore {
  _MethodChannelStore(Map<String, String> initial)
      : values = Map<String, String>.from(initial);

  final Map<String, String> values;
  String? failingReadKey;
  int writeCount = 0;
  int writeCalls = 0;
  int deleteCalls = 0;
  int deleteAllCalls = 0;
  int readCalls = 0;
  final List<String> mutations = [];
}

class _DiscoverProbe extends ProviderSettingsService {
  int discoverCalls = 0;

  @override
  Future<List<String>> discover(String provider) {
    discoverCalls++;
    return Future<List<String>>.value(const <String>[]);
  }
}
