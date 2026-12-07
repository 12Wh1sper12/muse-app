import 'dart:async';
import 'dart:convert';

import '../core/llm/providers.dart';
import '../core/llm/resolve.dart';
import '../core/services/key_store.dart';

export '../core/llm/providers.dart' show validateProviderBaseUrl;

/// Fixed phases of one settings write. The report never stores key material.
enum SettingsKeyPhase {
  apiKey,
  baseUrl,
  providerLabel,
  customProviders,
  modelEntries,
  defaultModel,
  legacyOpenAiBaseUrl,
  globalParams,
}

/// Per-phase result. Confirmation failure is [unverified], not a claim that
/// the write was rolled back or never issued.
enum SettingsKeyResult { notAttempted, succeeded, failed, unverified }

/// Operation result. [succeeded] is not thrown. [noneWritten] means every
/// phase is [SettingsKeyResult.notAttempted]. A write that was issued and
/// then failed is [partial] even when no phase reached [succeeded].
enum SettingsWriteOutcome { noneWritten, partial, unverified, succeeded }

/// Immutable per-phase report for one settings operation.
class SettingsWriteReport {
  SettingsWriteReport(Map<SettingsKeyPhase, SettingsKeyResult> source)
      : results = Map.unmodifiable({
          for (final phase in SettingsKeyPhase.values)
            phase: source[phase] ?? SettingsKeyResult.notAttempted,
        });

  final Map<SettingsKeyPhase, SettingsKeyResult> results;

  SettingsKeyResult operator [](SettingsKeyPhase phase) => results[phase]!;

  SettingsWriteOutcome get outcome {
    final values = results.values;
    if (values.every((result) => result == SettingsKeyResult.notAttempted)) {
      return SettingsWriteOutcome.noneWritten;
    }
    if (values.any((result) => result == SettingsKeyResult.unverified)) {
      return SettingsWriteOutcome.unverified;
    }
    if (values.any((result) => result == SettingsKeyResult.failed)) {
      return SettingsWriteOutcome.partial;
    }
    return SettingsWriteOutcome.succeeded;
  }

  /// Phase names and results only. Safe for old UI that prints the error.
  String safeMessage() {
    String names(SettingsKeyResult result) {
      final found = <String>[
        for (final phase in SettingsKeyPhase.values)
          if (results[phase] == result) phase.name,
      ];
      return found.isEmpty ? 'none' : found.join(',');
    }

    return 'outcome=${outcome.name} '
        'written=${names(SettingsKeyResult.succeeded)} '
        'failed=${names(SettingsKeyResult.failed)} '
        'unverified=${names(SettingsKeyResult.unverified)} '
        'notAttempted=${names(SettingsKeyResult.notAttempted)}';
  }
}

/// Failure of a settings write. Success paths do not throw this.
///
/// [toString] names the phases that were confirmed so a generic catch can
/// still tell which writes landed. It has no key material and no platform
/// exception text.
class SettingsWriteException extends StateError {
  SettingsWriteException(this.report) : super(report.safeMessage());

  final SettingsWriteReport report;

  @override
  String toString() => 'SettingsWriteException: ${report.safeMessage()}';
}

final class ProviderSetupResult {
  final String provider, defaultModelId;
  final int enabledModelCount;
  final SettingsWriteReport report;

  const ProviderSetupResult({
    required this.provider,
    required this.defaultModelId,
    required this.enabledModelCount,
    required this.report,
  });
}

/// Extracted persistence/registry actions. Hosts own dialogs and field drafts.
///
/// Writes are serialized per call. Secure-store multi-key writes are not a
/// transaction and are not rolled back. A failed call throws
/// [SettingsWriteException] with the phases already confirmed.
class ProviderSettingsService {
  static final _setupTrackerKey = Object();

  ProviderSettingsService(
      {Future<void> Function(List<Map<String, dynamic>>)? writeModelEntries,
      Future<List<String>> Function()? readCustomProviders,
      Future<List<Map<String, dynamic>>> Function()? readModelEntries,
      Future<String> Function()? readDefaultModel})
      : _writeModelEntries =
            writeModelEntries ?? KeyStore.writeModelEntriesStrict,
        _readCustomProviders =
            readCustomProviders ?? KeyStore.readCustomProvidersStrict,
        _readModelEntries = readModelEntries ?? KeyStore.readModelEntriesStrict,
        _readDefaultModel = readDefaultModel ?? KeyStore.readDefaultModelStrict;

  final Future<void> Function(List<Map<String, dynamic>>) _writeModelEntries;
  final Future<List<String>> Function() _readCustomProviders;
  final Future<List<Map<String, dynamic>>> Function() _readModelEntries;
  final Future<String> Function() _readDefaultModel;

  Future<List<String>> customProvidersStrict() => _readCustomProviders();
  Future<List<Map<String, dynamic>>> modelsStrict() => _readModelEntries();
  Future<String> defaultModelStrict() => _readDefaultModel();
  Future<List<Map<String, dynamic>>> models() => KeyStore.readModelEntries();
  Future<List<String>> customProviders() => KeyStore.readCustomProviders();
  Future<({String key, String url, String label})> config(
          String provider) async =>
      (
        key: await KeyStore.read(provider),
        url: await KeyStore.readBaseUrl(provider),
        label: await KeyStore.readProviderLabel(provider),
      );
  Future<Map<String, dynamic>> globalParams() async {
    final raw = await KeyStore.readGlobalParams();
    return raw.isEmpty
        ? {}
        : Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  Future<void> _tail = Future.value();
  Future<T> _queue<T>(Future<T> Function() action) {
    final operation = _tail.then((_) => action());
    _tail = operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  Future<T> _before<T>(
      _WriteTracker tracker, Future<T> Function() read) async {
    try {
      return await read();
    } on SettingsWriteException {
      rethrow;
    } catch (_) {
      throw SettingsWriteException(tracker.report());
    }
  }

  Future<void> _commit(
    _WriteTracker tracker,
    SettingsKeyPhase phase,
    Future<void> Function() write,
    Future<bool> Function() confirmed,
  ) async {
    try {
      await write();
    } on SettingsWriteException {
      rethrow;
    } catch (_) {
      tracker.stop(phase, SettingsKeyResult.failed);
    }
    try {
      final ok = await confirmed();
      if (!ok) tracker.stop(phase, SettingsKeyResult.failed);
    } on SettingsWriteException {
      rethrow;
    } catch (_) {
      tracker.stop(phase, SettingsKeyResult.unverified);
    }
    tracker.mark(phase, SettingsKeyResult.succeeded);
    // Each composite call observes its own confirmations, including writes
    // from an override that awaits and then delegates to the base service.
    final setup = Zone.current[_setupTrackerKey];
    if (setup is (ProviderSettingsService, _WriteTracker) &&
        identical(setup.$1, this)) {
      setup.$2.mark(phase, SettingsKeyResult.succeeded);
    }
  }

  Future<void> _commitString(
    _WriteTracker tracker,
    SettingsKeyPhase phase,
    Future<void> Function() write,
    Future<String> Function() read,
    String expected,
  ) {
    return _commit(
      tracker,
      phase,
      write,
      () async => (await read()) == expected,
    );
  }

  Future<void> _commitEntries(
      _WriteTracker tracker, List<Map<String, dynamic>> entries) {
    final expected = jsonEncode(entries);
    return _commit(
      tracker,
      SettingsKeyPhase.modelEntries,
      () => _writeModelEntries(entries),
      () async => jsonEncode(await _readModelEntries()) == expected,
    );
  }

  Future<void> _config(
    _WriteTracker tracker,
    String provider,
    String key,
    String url,
    String? label, {
    bool allowEmptyUrl = false,
  }) async {
    if (!allowEmptyUrl &&
        (url.isNotEmpty || defaultBaseUrl(provider).isEmpty)) {
      final error = validateProviderBaseUrl(url);
      if (error != null) throw FormatException(error);
    }
    await _commitString(
      tracker,
      SettingsKeyPhase.apiKey,
      () => KeyStore.write(provider, key),
      () => KeyStore.readApiKeyStrict(provider),
      key,
    );
    await _commitString(
      tracker,
      SettingsKeyPhase.baseUrl,
      () => KeyStore.writeBaseUrl(provider, url),
      () => KeyStore.readBaseUrlStrict(provider),
      url,
    );
    if (label != null) {
      await _commitString(
        tracker,
        SettingsKeyPhase.providerLabel,
        () => KeyStore.writeProviderLabelStrict(provider, label),
        () => KeyStore.readProviderLabelStrict(provider),
        label,
      );
    }
  }

  Future<void> saveConfig(String provider,
          {required String key, required String url, String? customLabel}) =>
      _queue(() async {
        final tracker = _WriteTracker();
        await _config(
            tracker, provider, key.trim(), url.trim(), customLabel?.trim());
      });

  Future<void> addCustom(String provider,
          {required String key, required String url, String label = ''}) =>
      _queue(() async {
        if (provider.isEmpty || provider.contains(':')) {
          throw const FormatException('Invalid provider ID');
        }
        final tracker = _WriteTracker();
        final names = await _before(tracker, _readCustomProviders);
        await _config(tracker, provider, key.trim(), url.trim(), label.trim());
        if (names.contains(provider)) return;
        final updated = [...names, provider];
        final expected = jsonEncode(updated);
        await _commit(
          tracker,
          SettingsKeyPhase.customProviders,
          () => KeyStore.writeCustomProvidersStrict(updated),
          () async => jsonEncode(await _readCustomProviders()) == expected,
        );
      });

  Future<ProviderSetupResult> saveProviderSetup({
    required String provider,
    required String key,
    required String url,
    String label = '',
    String? manualModel,
    ({List<String> models, String defaultModel})? discoveredSelection,
  }) async {
    final normalizedProvider = provider.trim();
    if (normalizedProvider.isEmpty || normalizedProvider.contains(':')) {
      throw const FormatException('Invalid provider ID');
    }
    final normalizedUrl = url.trim();
    if (normalizedUrl.isNotEmpty ||
        defaultBaseUrl(normalizedProvider).isEmpty) {
      final urlError = validateProviderBaseUrl(normalizedUrl);
      if (urlError != null) throw FormatException(urlError);
    }

    final model =
        discoveredSelection?.defaultModel.trim() ?? manualModel?.trim() ?? '';
    final discovered =
        discoveredSelection?.models.map((name) => name.trim()).toList();
    if (discovered != null) {
      if (discovered.any((name) => name.isEmpty) ||
          discovered.toSet().length != discovered.length ||
          !discovered.contains(model)) {
        throw const FormatException('Invalid model selection');
      }
    } else if (model.isEmpty) {
      throw const FormatException('Model name is empty');
    }

    final tracker = _WriteTracker();
    const entriesPhase = SettingsKeyPhase.modelEntries;
    const defaultPhase = SettingsKeyPhase.defaultModel;
    const succeeded = SettingsKeyResult.succeeded;
    const unverified = SettingsKeyResult.unverified;
    final defaultId = '$normalizedProvider:$model';
    final ids =
        discovered?.map((name) => '$normalizedProvider:$name').toList() ??
            [defaultId];

    Future<T> runModelStep<T>(
      SettingsKeyPhase fallbackPhase,
      Future<T> Function() action, {
      SettingsKeyResult failure = SettingsKeyResult.failed,
    }) async {
      try {
        return await action();
      } on SettingsWriteException catch (issue) {
        tracker.merge(issue.report);
        if (failure == unverified ||
            issue.report.outcome == SettingsWriteOutcome.noneWritten) {
          tracker.mark(fallbackPhase, failure);
        }
        throw SettingsWriteException(tracker.report());
      } catch (_) {
        tracker.stop(fallbackPhase, failure);
      }
    }

    return runZoned(() async {
      // Preserve the original exception and report if connection setup fails.
      await addCustom(normalizedProvider, key: key, url: url, label: label);
      // Overrides that handle the connection themselves may have no receipt.
      tracker.mark(SettingsKeyPhase.apiKey, succeeded);
      tracker.mark(SettingsKeyPhase.baseUrl, succeeded);
      tracker.mark(SettingsKeyPhase.providerLabel, succeeded);

      if (discovered != null) {
        final added = await runModelStep(
            entriesPhase,
            () => addDiscoveredModels(normalizedProvider, [
                  model,
                  ...discovered.where((name) => name != model),
                ]));
        if (added > 0) tracker.mark(entriesPhase, succeeded);
        for (final id in ids) {
          await runModelStep(entriesPhase, () => setModelEnabled(id, true));
          tracker.mark(entriesPhase, succeeded);
        }
        await runModelStep(entriesPhase, () => selectModel(defaultId));
      } else {
        final entries = await runModelStep(entriesPhase, modelsStrict);
        await runModelStep(entriesPhase, () {
          if (entries.any((entry) => entry['id'] == defaultId)) {
            return selectModel(defaultId);
          }
          return addManualModel(normalizedProvider, model);
        });
      }
      tracker.mark(entriesPhase, succeeded);
      tracker.mark(defaultPhase, succeeded);

      await runModelStep(defaultPhase, () async {
        // Keep the strict readback order of each original setup path.
        final String persisted;
        final List<Map<String, dynamic>> entries;
        if (discovered != null) {
          entries = await modelsStrict();
          persisted = await defaultModelStrict();
        } else {
          persisted = await defaultModelStrict();
          entries = await modelsStrict();
        }
        final enabled = {
          for (final entry in entries)
            if (entry['enabled'] == true) entry['id'],
        };
        if (persisted != defaultId || !enabled.containsAll(ids)) {
          throw StateError('Unverified model setup');
        }
      }, failure: unverified);

      return ProviderSetupResult(
        provider: normalizedProvider,
        defaultModelId: defaultId,
        enabledModelCount: ids.length,
        report: tracker.report(),
      );
    }, zoneValues: {_setupTrackerKey: (this, tracker)});
  }

  Future<void> deleteCustom(String provider) => _queue(() async {
        final tracker = _WriteTracker();
        final names = await _before(tracker, _readCustomProviders);
        await _config(tracker, provider, '', '', '', allowEmptyUrl: true);
        final updated = names.where((name) => name != provider).toList();
        final expected = jsonEncode(updated);
        await _commit(
          tracker,
          SettingsKeyPhase.customProviders,
          () => KeyStore.writeCustomProvidersStrict(updated),
          () async => jsonEncode(await _readCustomProviders()) == expected,
        );
      });

  Future<void> migrateOldDefault() => _queue(() async {
        final tracker = _WriteTracker();
        final entries = await _before(tracker, _readModelEntries);
        if (entries.isNotEmpty) return;
        var model = await _before(tracker, _readDefaultModel);
        if (model.isEmpty) return;
        var parsed = parseModel(model);
        if (parsed.provider == 'ark') {
          final oldUrl =
              await _before(tracker, () => KeyStore.readBaseUrlStrict('ark'));
          final openAiUrl = await _before(
              tracker, () => KeyStore.readBaseUrlStrict('openai'));
          if (oldUrl.isNotEmpty && openAiUrl.isEmpty) {
            await _commitString(
              tracker,
              SettingsKeyPhase.legacyOpenAiBaseUrl,
              () => KeyStore.writeBaseUrl('openai', oldUrl),
              () => KeyStore.readBaseUrlStrict('openai'),
              oldUrl,
            );
          }
          model = 'openai:${parsed.model}';
          parsed = parseModel(model);
          final migrated = model;
          await _commitString(
            tracker,
            SettingsKeyPhase.defaultModel,
            () => KeyStore.writeDefaultModel(migrated),
            _readDefaultModel,
            migrated,
          );
        }
        await _commitEntries(tracker, [
          {
            'id': '${parsed.provider}:${parsed.model}',
            'provider': parsed.provider,
            'model': parsed.model,
            'enabled': true
          }
        ]);
      });

  Future<void> selectModel(String id, {bool enabled = true}) =>
      _queue(() => _setModelEnabled(id, enabled, selectDefault: enabled));

  Future<void> setModelEnabled(String id, bool enabled) =>
      _queue(() => _setModelEnabled(id, enabled));

  Future<void> _setModelEnabled(String id, bool enabled,
      {bool selectDefault = false}) async {
    final tracker = _WriteTracker();
    final entries = await _before(tracker, _readModelEntries);
    if (!entries.any((entry) => entry['id'] == id)) {
      throw StateError('Model not found');
    }
    final currentDefault = await _before(tracker, _readDefaultModel);
    final updated = entries
        .map((entry) => {
              ...entry,
              'enabled': entry['id'] == id ? enabled : entry['enabled']
            })
        .toList();
    await _commitEntries(tracker, updated);
    if (enabled && (selectDefault || currentDefault.isEmpty)) {
      await _commitString(
        tracker,
        SettingsKeyPhase.defaultModel,
        () => KeyStore.writeDefaultModel(id),
        _readDefaultModel,
        id,
      );
    } else if (!enabled && currentDefault == id) {
      final active = updated.where((entry) => entry['enabled'] == true);
      final next = active.isEmpty ? '' : active.first['id'] as String;
      await _commitString(
        tracker,
        SettingsKeyPhase.defaultModel,
        () => KeyStore.writeDefaultModel(next),
        _readDefaultModel,
        next,
      );
    }
  }

  Future<void> removeModel(String id) => _queue(() async {
        final tracker = _WriteTracker();
        final entries = await _before(tracker, _readModelEntries);
        final wasEnabled =
            entries.any((entry) => entry['id'] == id && entry['enabled'] == true);
        final updated = entries.where((entry) => entry['id'] != id).toList();
        await _commitEntries(tracker, updated);
        if (wasEnabled) {
          final active = updated.where((entry) => entry['enabled'] == true);
          final next = active.isEmpty ? '' : active.first['id'] as String;
          await _commitString(
            tracker,
            SettingsKeyPhase.defaultModel,
            () => KeyStore.writeDefaultModel(next),
            _readDefaultModel,
            next,
          );
        }
      });

  Future<void> addManualModel(String provider, String model) =>
      _queue(() async {
        if (model.trim().isEmpty) {
          throw const FormatException('Model name is empty');
        }
        final tracker = _WriteTracker();
        final entries = await _before(tracker, _readModelEntries);
        final id = '$provider:${model.trim()}';
        if (entries.any((entry) => entry['id'] == id)) {
          throw StateError('Model already exists');
        }
        await _commitEntries(tracker, [
          ...entries,
          {
            'id': id,
            'provider': provider,
            'model': model.trim(),
            'enabled': true
          },
        ]);
        await _commitString(
          tracker,
          SettingsKeyPhase.defaultModel,
          () => KeyStore.writeDefaultModel(id),
          _readDefaultModel,
          id,
        );
      });

  Future<int> addDiscoveredModels(String provider, List<String> models) =>
      _queue(() async {
        final normalizedProvider = provider.trim();
        final normalizedModels = models.map((model) => model.trim()).toList();
        if (normalizedProvider.isEmpty ||
            normalizedProvider.contains(':') ||
            normalizedModels.any((model) => model.isEmpty)) {
          throw const FormatException('Invalid discovered model batch');
        }
        final tracker = _WriteTracker();
        final entries = await _before(tracker, _readModelEntries);
        final existing = entries.map((entry) => entry['id']).toSet();
        var hasDefault = entries.any((entry) => entry['enabled'] == true);
        var count = 0;
        String? newDefault;
        for (final model in normalizedModels) {
          final id = '$normalizedProvider:$model';
          if (!existing.add(id)) continue;
          final enabled = !hasDefault;
          entries.add({
            'id': id,
            'provider': normalizedProvider,
            'model': model,
            'enabled': enabled
          });
          if (enabled) newDefault = id;
          hasDefault = true;
          count++;
        }
        if (count == 0) return 0;
        await _commitEntries(tracker, entries);
        if (newDefault != null) {
          final defaultId = newDefault;
          await _commitString(
            tracker,
            SettingsKeyPhase.defaultModel,
            () => KeyStore.writeDefaultModel(defaultId),
            _readDefaultModel,
            defaultId,
          );
        }
        return count;
      });

  Future<List<String>> discover(String provider) async {
    await _tail;
    return fetchModelsFor(provider);
  }

  Future<List<String>> discoverWith({
    required String provider,
    required String baseUrl,
    required String apiKey,
  }) async {
    await _tail;
    final url = baseUrl.trim();
    final error = validateProviderBaseUrl(url);
    if (error != null) throw FormatException(error);
    return getModel(provider, '', apiKey: apiKey, baseUrl: url)
        .listModels();
  }

  Future<void> saveGlobalParams(
          {required double temperature,
          required double topP,
          required int maxTokens}) =>
      _queue(() async {
        final tracker = _WriteTracker();
        final encoded = jsonEncode({
          'temperature': temperature,
          'top_p': topP,
          'max_tokens': maxTokens
        });
        await _commitString(
          tracker,
          SettingsKeyPhase.globalParams,
          () => KeyStore.writeGlobalParamsStrict(encoded),
          KeyStore.readGlobalParamsStrict,
          encoded,
        );
      });
}

class _WriteTracker {
  final Map<SettingsKeyPhase, SettingsKeyResult> _results = {
    for (final phase in SettingsKeyPhase.values)
      phase: SettingsKeyResult.notAttempted,
  };

  SettingsWriteReport report() => SettingsWriteReport(_results);

  void merge(SettingsWriteReport report) {
    for (final entry in report.results.entries) {
      if (entry.value != SettingsKeyResult.notAttempted) {
        mark(entry.key, entry.value);
      }
    }
  }

  Never stop(SettingsKeyPhase phase, SettingsKeyResult result) {
    _results[phase] = result;
    throw SettingsWriteException(report());
  }

  void mark(SettingsKeyPhase phase, SettingsKeyResult result) {
    _results[phase] = result;
  }
}
