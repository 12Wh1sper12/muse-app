// 模型注册表：集中声明已知模型的能力（参考 rikkahub ModelRegistry）。
//
// 给定任意 modelId，通过 token 模糊匹配推断其上下文窗口 / 是否推理模型，
// 未命中回落默认值。不依赖硬编码全量列表——自定义模型也能拿到合理默认。
library;

/// 模型规格：token 匹配 + 能力元数据。
class ModelSpec {
  /// 匹配片段（全部命中视为匹配该规格），如 'deepseek'、'v4'。
  final List<String> tokens;
  final int contextWindow;
  final bool reasoning;
  final String label; // 展示名（可为空，仅已知模型有）

  const ModelSpec(this.tokens,
      {this.contextWindow = 8192, this.reasoning = false, this.label = ''});
}

/// 已知模型（token 全部小写匹配 modelId）。
const _specs = <ModelSpec>[
  // ── 火山方舟 Ark ──
  ModelSpec(['deepseek', 'v4', 'flash'], contextWindow: 256000, label: 'DeepSeek V4 Flash'),
  ModelSpec(['deepseek', 'v3'], contextWindow: 128000, label: 'DeepSeek V3'),
  ModelSpec(['deepseek', 'r1'], contextWindow: 64000, reasoning: true, label: 'DeepSeek R1'),
  ModelSpec(['doubao', 'seed', 'flash'], contextWindow: 128000, label: '豆包 Seed Flash'),
  ModelSpec(['doubao', 'pro'], contextWindow: 32000, label: '豆包 Pro'),
  ModelSpec(['doubao', '1.5', 'pro'], contextWindow: 256000, label: '豆包 1.5 Pro'),
  ModelSpec(['kimi'], contextWindow: 128000, label: 'Kimi'),
  // ── OpenAI ──
  ModelSpec(['gpt', '4o', 'mini'], contextWindow: 128000, label: 'GPT-4o mini'),
  ModelSpec(['gpt', '4o'], contextWindow: 128000, label: 'GPT-4o'),
  ModelSpec(['gpt', '4', '1'], contextWindow: 1000000, label: 'GPT-4.1'),
  ModelSpec(['o3', 'mini'], contextWindow: 200000, reasoning: true, label: 'o3-mini'),
  ModelSpec(['o4', 'mini'], contextWindow: 200000, reasoning: true, label: 'o4-mini'),
  ModelSpec(['gpt', '5'], contextWindow: 272000, label: 'GPT-5'),
  // ── Anthropic ──
  ModelSpec(['claude', 'sonnet'], contextWindow: 200000, label: 'Claude Sonnet'),
  ModelSpec(['claude', 'opus'], contextWindow: 200000, label: 'Claude Opus'),
  ModelSpec(['claude', 'haiku'], contextWindow: 200000, label: 'Claude Haiku'),
  // ── 通用小模型（含本地/开源）──
  ModelSpec(['qwen'], contextWindow: 32768, label: 'Qwen'),
  ModelSpec(['llama'], contextWindow: 32768, label: 'Llama'),
  ModelSpec(['mistral'], contextWindow: 32768, label: 'Mistral'),
  ModelSpec(['gemma'], contextWindow: 32768, label: 'Gemma'),
];

/// 按 modelId 精确匹配最合适的规格（多命中取最长 token 组合）。
ModelSpec? _bestSpec(String modelId) {
  final id = modelId.toLowerCase();
  ModelSpec? best;
  var bestScore = 0;
  for (final s in _specs) {
    final ok = s.tokens.every((t) => id.contains(t));
    if (!ok) continue;
    if (s.tokens.length > bestScore) {
      bestScore = s.tokens.length;
      best = s;
    }
  }
  return best;
}

/// 某 modelId 的上下文窗口（未命中回落 [fallback]）。
int resolveContextWindow(String modelId, {int fallback = 8192}) =>
    _bestSpec(modelId)?.contextWindow ?? fallback;

/// 某 modelId 是否推理模型（思考型）。
bool isReasoningModel(String modelId) =>
    _bestSpec(modelId)?.reasoning ?? false;

/// 各 provider 的已知模型快捷清单（选择器展示；仍有实时拉取与自定义兜底）。
const providerKnownModels = <String, List<String>>{
  'openai': [
    // Ark 与 OpenAI 同属 OpenAI 兼容，合并到一个快捷清单
    'deepseek-v4-flash',
    'deepseek-v3',
    'deepseek-r1',
    'doubao-seed-1.6-flash',
    'doubao-pro-32k',
    'kimi-k2',
    'gpt-4o',
    'gpt-4o-mini',
    'gpt-4.1',
    'o3-mini',
    'gpt-5',
  ],
  'anthropic': [
    'claude-sonnet-4-5',
    'claude-3-5-haiku',
    'claude-opus-4-1',
  ],
};
