// 预设：采样参数 + 提示文本的可序列化模型（翻译自 Python app/presets.py）。
library;

/// 采样参数预设。
class Preset {
  final String name;
  final double temperature;
  final double topP;
  final int maxTokens;
  final double frequencyPenalty;
  final double presencePenalty;
  final List<String> stop;

  const Preset({
    this.name = 'default',
    this.temperature = 0.8,
    this.topP = 1.0,
    this.maxTokens = 800,
    this.frequencyPenalty = 0.0,
    this.presencePenalty = 0.0,
    this.stop = const [],
  });

  factory Preset.fromJson(Map<String, dynamic> j) => Preset(
        name: j['name'] as String? ?? 'default',
        temperature: (j['temperature'] as num?)?.toDouble() ?? 0.8,
        topP: (j['top_p'] as num?)?.toDouble() ?? 1.0,
        maxTokens: (j['max_tokens'] as num?)?.toInt() ?? 800,
        frequencyPenalty:
            (j['frequency_penalty'] as num?)?.toDouble() ?? 0.0,
        presencePenalty: (j['presence_penalty'] as num?)?.toDouble() ?? 0.0,
        stop: (j['stop'] as List?)?.cast<String>() ?? const [],
      );

  /// 采样参数（供 LLM 请求 payload 使用）。
  Map<String, dynamic> asParams() => {
        'temperature': temperature,
        'top_p': topP,
        'max_tokens': maxTokens,
        'frequency_penalty': frequencyPenalty,
        'presence_penalty': presencePenalty,
        'stop': stop,
      };

  Preset copyWith({
    String? name,
    double? temperature,
    double? topP,
    int? maxTokens,
    double? frequencyPenalty,
    double? presencePenalty,
    List<String>? stop,
  }) =>
      Preset(
        name: name ?? this.name,
        temperature: temperature ?? this.temperature,
        topP: topP ?? this.topP,
        maxTokens: maxTokens ?? this.maxTokens,
        frequencyPenalty: frequencyPenalty ?? this.frequencyPenalty,
        presencePenalty: presencePenalty ?? this.presencePenalty,
        stop: stop ?? this.stop,
      );
}

/// 默认预设（对应 Python DEFAULT_PRESET = Preset()）。
const defaultPreset = Preset();
