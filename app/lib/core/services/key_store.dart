// API key / baseURL / 默认模型安全存储（无 Python 对应物——Python 从环境变量读）。
//
// 用 flutter_secure_storage（Android Keystore / iOS Keychain），
// 避免 kelivo 的明文 API key 坑。
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../util.dart';
import 'key_store_backend.dart';

export 'key_store_backend.dart';

class _FlutterSecureStorageBackend implements KeyStoreBackend {
  const _FlutterSecureStorageBackend();

  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// 加密存储 LLM 配置。provider 维度隔离。
class KeyStore {
  static KeyStoreBackend _secretBackend = const _FlutterSecureStorageBackend();
  static KeyStoreBackend? _prefBackend;

  static KeyStoreBackend get secretBackend => _secretBackend;

  static void setPreferencesBackend(KeyStoreBackend? backend) {
    _prefBackend = backend;
  }

  static void setBackendsForTesting({
    KeyStoreBackend? secret,
    KeyStoreBackend? preferences,
  }) {
    _secretBackend = secret ?? const _FlutterSecureStorageBackend();
    _prefBackend = preferences;
  }

  static void resetBackendsForTesting() => setBackendsForTesting();

  static String _keyFor(String provider) => 'api_key_$provider';
  static String _urlFor(String provider) => 'base_url_$provider';

  /// 读取某 provider 的 API key（未配置返回空串）。
  static Future<String> read(String provider) async {
    try {
      return await _secretBackend.read(_keyFor(provider)) ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Settings verification read. A missing key is empty; storage failure throws.
  /// Chat and navigation keep the swallowing [read].
  static Future<String> readApiKeyStrict(String provider) async {
    try {
      return await _secretBackend.read(_keyFor(provider)) ?? '';
    } catch (_) {
      throw StateError('Unable to read API key');
    }
  }

  /// 写入/更新某 provider 的 API key（空串则清除）。
  static Future<void> write(String provider, String apiKey) async {
    if (apiKey.isEmpty) {
      await _secretBackend.delete(_keyFor(provider));
    } else {
      await _secretBackend.write(_keyFor(provider), apiKey);
    }
  }

  /// 读取某 provider 的 baseURL（未配置返回空串，由调用方回落默认值）。
  static Future<String> readBaseUrl(String provider) async {
    try {
      return await _secretBackend.read(_urlFor(provider)) ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Settings read. A missing URL is empty; storage failure throws.
  /// Chat resolution keeps the swallowing [readBaseUrl].
  static Future<String> readBaseUrlStrict(String provider) async {
    try {
      return await _secretBackend.read(_urlFor(provider)) ?? '';
    } catch (_) {
      throw StateError('Unable to read base URL');
    }
  }

  /// 写入/更新某 provider 的 baseURL（空串则清除）。
  static Future<void> writeBaseUrl(String provider, String baseUrl) async {
    if (baseUrl.isEmpty) {
      await _secretBackend.delete(_urlFor(provider));
    } else {
      await _secretBackend.write(_urlFor(provider), baseUrl);
    }
  }

  /// 全局默认模型（"provider:model"）。
  static const _defaultModelKey = 'default_model';

  static Future<String> _readDefaultModelRaw() async =>
      await _secretBackend.read(_defaultModelKey) ?? '';

  static Future<String> readDefaultModel() async {
    try {
      return await _readDefaultModelRaw();
    } catch (_) {
      return '';
    }
  }

  /// Strictly reads the global default model for settings read-modify-write
  /// flows. A missing value is a legitimate empty default; storage failures
  /// remain distinguishable from that state.
  static Future<String> readDefaultModelStrict() async {
    try {
      return await _readDefaultModelRaw();
    } catch (_) {
      throw StateError('Unable to read default model');
    }
  }

  static Future<void> writeDefaultModel(String model) async {
    if (model.isEmpty) {
      await _secretBackend.delete(_defaultModelKey);
    } else {
      await _secretBackend.write(_defaultModelKey, model);
    }
  }

  /// 通用偏好键前缀（主题/外观等非敏感配置）。
  static const _prefPrefix = 'pref_';

  static Future<String> readPref(String key) async {
    try {
      final backend = _prefBackend ?? _secretBackend;
      return await backend.read('$_prefPrefix$key') ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> writePref(String key, String value) async {
    try {
      final backend = _prefBackend ?? _secretBackend;
      if (value.isEmpty) {
        await backend.delete('$_prefPrefix$key');
      } else {
        await backend.write('$_prefPrefix$key', value);
      }
    } catch (e) {
      logSwallowed('KeyStore.writePref($key)', e); // T2-15：写失败留痕
    }
  }

  /// 自定义 provider 注册表（名称列表，JSON 存于 pref）。
  static const _customKey = 'custom_providers';
  static const _labelPrefix = 'provider_label_';

  static Future<List<String>> readCustomProviders() async {
    try {
      final v = await _secretBackend.read(_customKey) ?? '';
      if (v.isEmpty) return [];
      final list = jsonDecode(v) as List;
      return list.map((e) => e.toString()).toList();
    } catch (_) {
      return [];
    }
  }

  /// Strictly reads the custom-provider registry for read-modify-write paths.
  ///
  /// A missing or genuinely empty value is an empty registry. Storage errors,
  /// malformed JSON, and values with the wrong shape fail closed so callers
  /// cannot replace an unknown registry with a partial one.
  static Future<List<String>> readCustomProvidersStrict() async {
    try {
      final value = await _secretBackend.read(_customKey);
      if (value == null || value.isEmpty) return [];
      final decoded = jsonDecode(value);
      if (decoded is! List || decoded.any((entry) => entry is! String)) {
        throw const FormatException('Invalid custom provider registry');
      }
      return List<String>.from(decoded);
    } on FormatException {
      throw StateError('Invalid custom provider registry');
    } catch (_) {
      throw StateError('Unable to read custom provider registry');
    }
  }

  static Future<void> writeCustomProviders(List<String> names) async {
    try {
      await _secretBackend.write(_customKey, jsonEncode(names));
    } catch (e) {
      logSwallowed('KeyStore.writeCustomProviders', e); // T2-15
    }
  }

  /// Settings write. Failure throws a fixed message and does not log the
  /// platform exception. The swallowing [writeCustomProviders] stays for
  /// callers that are not the settings service.
  static Future<void> writeCustomProvidersStrict(List<String> names) async {
    try {
      await _secretBackend.write(_customKey, jsonEncode(names));
    } catch (_) {
      throw StateError('Unable to write custom providers');
    }
  }

  /// 自定义 provider 显示名（未设置回落为名称本身）。
  static Future<String> readProviderLabel(String provider) async {
    try {
      return await _secretBackend.read('$_labelPrefix$provider') ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Settings read. A missing label is empty; storage failure throws.
  static Future<String> readProviderLabelStrict(String provider) async {
    try {
      return await _secretBackend.read('$_labelPrefix$provider') ?? '';
    } catch (_) {
      throw StateError('Unable to read provider label');
    }
  }

  static Future<void> writeProviderLabel(String provider, String label) async {
    try {
      if (label.isEmpty) {
        await _secretBackend.delete('$_labelPrefix$provider');
      } else {
        await _secretBackend.write('$_labelPrefix$provider', label);
      }
    } catch (e) {
      logSwallowed('KeyStore.writeProviderLabel($provider)', e); // T2-15
    }
  }

  /// Settings write. Failure throws a fixed message with no platform text
  /// and no label value. The swallowing [writeProviderLabel] is unchanged.
  static Future<void> writeProviderLabelStrict(
      String provider, String label) async {
    try {
      if (label.isEmpty) {
        await _secretBackend.delete('$_labelPrefix$provider');
      } else {
        await _secretBackend.write('$_labelPrefix$provider', label);
      }
    } catch (_) {
      throw StateError('Unable to write provider label');
    }
  }

  // ── 模型条目（provider:model 列表，带启用状态） ──

  /// 模型条目 JSON 列表：[{id, provider, model, enabled}, ...]
  static const _modelEntriesKey = 'model_entries';

  /// 读取全部模型条目。
  static Future<List<Map<String, dynamic>>> readModelEntries() async {
    try {
      final v = await _secretBackend.read(_modelEntriesKey) ?? '';
      if (v.isEmpty) return [];
      final list = jsonDecode(v) as List;
      return list.map((e) => (e as Map).cast<String, dynamic>()).toList();
    } catch (_) {
      return [];
    }
  }

  /// Strictly reads the model registry for read-modify-write paths.
  ///
  /// A missing or genuinely empty value is an empty registry. Storage errors,
  /// malformed JSON, and values with the wrong shape fail closed so callers
  /// cannot replace an unknown registry with a partial one.
  static Future<List<Map<String, dynamic>>> readModelEntriesStrict() async {
    try {
      final value = await _secretBackend.read(_modelEntriesKey);
      if (value == null || value.isEmpty) return [];
      final decoded = jsonDecode(value);
      if (decoded is! List || decoded.any((entry) => entry is! Map)) {
        throw const FormatException('Invalid model registry');
      }
      final entries = decoded
          .map((entry) => Map<String, dynamic>.from(entry as Map))
          .toList();
      if (entries.any((entry) =>
          entry['id'] is! String ||
          entry['provider'] is! String ||
          entry['model'] is! String ||
          entry['enabled'] is! bool)) {
        throw const FormatException('Invalid model registry');
      }
      return entries;
    } on FormatException {
      throw StateError('Invalid model registry');
    } catch (_) {
      throw StateError('Unable to read model registry');
    }
  }

  /// 写入全部模型条目。
  static Future<void> writeModelEntries(
      List<Map<String, dynamic>> entries) async {
    try {
      await _secretBackend.write(_modelEntriesKey, jsonEncode(entries));
    } catch (e) {
      logSwallowed('KeyStore.writeModelEntries', e); // T2-15
    }
  }

  /// Settings write. Failure throws a fixed message and does not log the
  /// stored payload or the platform exception.
  static Future<void> writeModelEntriesStrict(
      List<Map<String, dynamic>> entries) async {
    try {
      await _secretBackend.write(_modelEntriesKey, jsonEncode(entries));
    } catch (_) {
      throw StateError('Unable to write model entries');
    }
  }

  // ── 全局 LLM 参数（temperature / top_p / max_tokens） ──

  /// 全局参数 JSON：{temperature, top_p, max_tokens}
  static const _globalParamsKey = 'global_llm_params';

  /// 读取全局 LLM 参数（返回 JSON 字符串，空串表示未设置）。
  static Future<String> readGlobalParams() async {
    try {
      return await _secretBackend.read(_globalParamsKey) ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Settings read. A missing value is empty; storage failure throws.
  /// Chat preset resolution keeps the swallowing [readGlobalParams].
  static Future<String> readGlobalParamsStrict() async {
    try {
      return await _secretBackend.read(_globalParamsKey) ?? '';
    } catch (_) {
      throw StateError('Unable to read global parameters');
    }
  }

  /// 写入全局 LLM 参数（空串则清除）。
  static Future<void> writeGlobalParams(String json) async {
    try {
      if (json.isEmpty) {
        await _secretBackend.delete(_globalParamsKey);
      } else {
        await _secretBackend.write(_globalParamsKey, json);
      }
    } catch (e) {
      logSwallowed('KeyStore.writeGlobalParams', e); // T2-15
    }
  }

  /// Settings write. Failure throws a fixed message and does not log [json]
  /// or the platform exception.
  static Future<void> writeGlobalParamsStrict(String json) async {
    try {
      if (json.isEmpty) {
        await _secretBackend.delete(_globalParamsKey);
      } else {
        await _secretBackend.write(_globalParamsKey, json);
      }
    } catch (_) {
      throw StateError('Unable to write global parameters');
    }
  }
}
