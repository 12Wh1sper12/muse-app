// 统一把 model_name 解析为可用的 LLMModel 实例（翻译自 Python app/llm/resolve.py）。
//
// 差异：Python 从 settings 环境变量读 API key / base_url；
// Dart 从 KeyStore（加密存储）读 key，base_url 由 ProviderSettings 提供。
library;

import 'llm.dart';
import 'providers.dart';
import '../services/key_store.dart';

/// 解析 "provider:model" → (provider, model)。无冒号时默认 mock。
({String provider, String model}) parseModel(String modelName) {
  final idx = modelName.indexOf(':');
  if (idx >= 0) {
    return (provider: modelName.substring(0, idx), model: modelName.substring(idx + 1));
  }
  return (provider: 'mock', model: modelName);
}

/// 默认 base_url（对应 Python settings 各 provider 默认值）。
String defaultBaseUrl(String provider) {
  switch (provider) {
    case 'openai':
      return 'https://api.openai.com/v1';
    case 'anthropic':
      return 'https://api.anthropic.com';
    default:
      return '';
  }
}

/// 校验 "provider:model" 格式。空串视为未配置（返回提示语），
/// 有冒号但 provider 未知或 model 为空视为格式错误。
/// 返回 null 表示合法。
String? validateModelName(String modelName) {
  final t = modelName.trim();
  if (t.isEmpty) return '尚未配置默认模型，将使用 mock 输出';
  final idx = t.indexOf(':');
  if (idx <= 0 || idx == t.length - 1) {
    return '模型格式应为 provider:model（如 ark:deepseek-v4-flash），当前是 "$t"';
  }
  return null;
}

/// 解析 model_name → LLMModel 实例（异步：需要读 KeyStore 取 API key / baseURL）。
Future<LLMModel> resolveLlm(String modelName,
    {String? apiKeyOverride, String? baseUrlOverride}) async {
  final (:provider, :model) = parseModel(modelName);
  final apiKey = apiKeyOverride ?? await KeyStore.read(provider);
  final storedUrl = baseUrlOverride ?? await KeyStore.readBaseUrl(provider);
  final baseUrl = baseUrlOverride ??
      (storedUrl.isNotEmpty ? storedUrl : defaultBaseUrl(provider));
  if (provider != 'mock' && baseUrl.isNotEmpty) {
    final error = validateProviderBaseUrl(baseUrl);
    if (error != null) throw FormatException(error);
  }
  return getModel(provider, model, apiKey: apiKey, baseUrl: baseUrl.trim());
}

/// 读取全局默认模型（"provider:model"），未配置返回 "mock"。
Future<String> defaultModelName() async {
  final stored = await KeyStore.readDefaultModel();
  return stored.isNotEmpty ? stored : 'mock';
}

/// 实时拉取某 provider 的模型列表（需已配 API Key；失败返回空，由调用方回落清单）。
Future<List<String>> fetchModelsFor(String provider) async {
  try {
    // `resolveLlm` expects "provider:model"; a bare provider has no colon and
    // would silently resolve to `mock`, so discovery never reached the network.
    final apiKey = await KeyStore.read(provider);
    final storedUrl = await KeyStore.readBaseUrl(provider);
    final baseUrl =
        storedUrl.isNotEmpty ? storedUrl : defaultBaseUrl(provider);
    if (validateProviderBaseUrl(baseUrl) != null) return [];
    return await getModel(provider, '', apiKey: apiKey, baseUrl: baseUrl.trim())
        .listModels();
  } catch (_) {
    return [];
  }
}
