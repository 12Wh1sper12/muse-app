// 回合选择系统（参考 denova internal/interactive/turn_submission.go choices 模块）。
//
// 职责：在 LLM 响应中解析 choices 结构，验证去重，UI 展示。
// 引擎层纯逻辑，不依赖 Flutter UI。
library;

import 'dart:convert';

// ── 常量 ──

const maxChoicesPerTurn = 4;
const maxChoiceBytes = 512;
const maxChoiceTextChars = 80;

// ── 数据结构 ──

class TurnChoice {
  final String id;
  final String text;
  final String hint; // 选择后的预期结果提示

  const TurnChoice({
    required this.id,
    required this.text,
    this.hint = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        if (hint.isNotEmpty) 'hint': hint,
      };

  factory TurnChoice.fromJson(Map<String, dynamic> json) {
    return TurnChoice(
      id: json['id'] as String? ?? '',
      text: json['text'] as String? ?? '',
      hint: json['hint'] as String? ?? '',
    );
  }
}

/// 回合选择集合（从 LLM 响应中解析）。
class TurnChoices {
  final List<TurnChoice> choices;

  const TurnChoices({this.choices = const []});

  bool get isEmpty => choices.isEmpty;
  bool get isNotEmpty => choices.isNotEmpty;
  int get length => choices.length;

  Map<String, dynamic> toJson() => {
        'choices': choices.map((c) => c.toJson()).toList(),
      };

  factory TurnChoices.fromJson(Map<String, dynamic> json) {
    return TurnChoices(
      choices: (json['choices'] as List<dynamic>?)
              ?.map((e) => TurnChoice.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }
}

// ── 解析 ──

/// 从 LLM 回复中解析 choices。
///
/// 支持两种格式：
/// 1. JSON 块：```json { "choices": [...] } ```
/// 2. XML 标签：<choices> <choice id="1">文本</choice> ... </choices>
TurnChoices parseTurnChoices(String content) {
  // 先尝试 JSON 块
  final jsonBlock = _extractJsonBlock(content);
  if (jsonBlock != null) {
    try {
      final parsed = TurnChoices.fromJson(jsonBlock);
      final validated = _validateChoices(parsed.choices);
      if (validated.isNotEmpty) return TurnChoices(choices: validated);
    } catch (_) {
      // JSON 解析失败，尝试 XML
    }
  }

  // 尝试 XML 标签
  final xmlChoices = _extractXmlChoices(content);
  if (xmlChoices.isNotEmpty) {
    final validated = _validateChoices(xmlChoices);
    if (validated.isNotEmpty) return TurnChoices(choices: validated);
  }

  return const TurnChoices();
}

Map<String, dynamic>? _extractJsonBlock(String content) {
  final regex = RegExp(r'```json\s*\n(.*?)\n\s*```', dotAll: true);
  final match = regex.firstMatch(content);
  if (match == null) return null;

  try {
    final decoded = json.decode(match.group(1)?.trim() ?? '');
    if (decoded is Map<String, dynamic>) return decoded;
    return null;
  } catch (_) {
    return null;
  }
}

List<TurnChoice> _extractXmlChoices(String content) {
  final choices = <TurnChoice>[];
  final blockRegex = RegExp(r'<choices>(.*?)</choices>', dotAll: true);
  final blockMatch = blockRegex.firstMatch(content);
  if (blockMatch == null) return choices;

  final block = blockMatch.group(1) ?? '';
  final itemRegex = RegExp(
      r'<choice\s+id="([^"]*)"(?:\s+hint="([^"]*)")?\s*>(.*?)</choice>',
      dotAll: true);
  for (final match in itemRegex.allMatches(block)) {
    final id = match.group(1)?.trim() ?? '';
    final hint = match.group(2)?.trim() ?? '';
    final text = match.group(3)?.trim() ?? '';
    if (id.isNotEmpty && text.isNotEmpty) {
      choices.add(TurnChoice(id: id, text: text, hint: hint));
    }
  }
  return choices;
}

// ── 验证 ──

List<TurnChoice> _validateChoices(List<TurnChoice> choices) {
  if (choices.isEmpty) return [];

  // 去重（按 ID）
  final seen = <String>{};
  final validated = <TurnChoice>[];

  for (final choice in choices.take(maxChoicesPerTurn)) {
    final id = choice.id.trim();
    final text = choice.text.trim();

    if (id.isEmpty || text.isEmpty) continue;
    if (seen.contains(id)) continue;

    seen.add(id);
    validated.add(TurnChoice(
      id: id,
      text: text.length > maxChoiceTextChars
          ? '${text.substring(0, maxChoiceTextChars)}...'
          : text,
      hint: choice.hint.trim(),
    ));
  }

  return validated.length >= 2 ? validated : []; // 至少 2 个有效选择
}

// ── 辅助 ──

/// 从选择文本构建发送给 LLM 的用户消息。
String buildChoiceMessage(TurnChoice choice) {
  return '【选择：${choice.text}】';
}

/// 构建 choices 的 prompt 注入（告诉模型产出选择）。
String buildChoicesPrompt() {
  return '''
## 回合选择

在回复末尾，请提供 2-4 个玩家可以选择的行动方向。使用以下格式：

```json
{
  "choices": [
    {"id": "1", "text": "行动描述", "hint": "可能的后果提示"},
    {"id": "2", "text": "另一个行动", "hint": "后果提示"}
  ]
}
```

要求：
- 每个选择描述简洁（不超过 80 字）
- 选择之间应有实质差异
- 考虑当前剧情状态和角色处境
- id 使用数字序号 "1", "2", "3", "4"
''';
}