// 内容规则检查（对齐 denova reviewer 子 Agent 的 grep 检查层）。
//
// 职责：对生成内容做确定性正则检查，命中禁用句式时记录违规。
// 非阻断——仅记录和反馈，不重试生成。
//
// 对齐 denova 的机制：denova reviewer 子 Agent 用 grep 工具检索两类禁用句式：
// - `——`（破折号）
// - `不是.{0,10}是`（"不是...是..."句式）
// muse 将其下沉为本地 Dart 正则检查，零 LLM 成本。
library;

/// 规则严重级别。
enum ContentRuleSeverity { warning, error }

/// 内容检查规则。
class ContentRule {
  final String id;
  final String name;
  final String pattern; // 正则表达式字符串
  final ContentRuleSeverity severity;
  final String description;

  const ContentRule({
    required this.id,
    required this.name,
    required this.pattern,
    this.severity = ContentRuleSeverity.warning,
    this.description = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'pattern': pattern,
        'severity': severity.name,
        'description': description,
      };

  factory ContentRule.fromJson(Map<String, dynamic> json) {
    return ContentRule(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      pattern: json['pattern'] as String? ?? '',
      severity: _parseSeverity(json['severity'] as String?),
      description: json['description'] as String? ?? '',
    );
  }
}

ContentRuleSeverity _parseSeverity(String? s) {
  switch (s) {
    case 'error':
      return ContentRuleSeverity.error;
    default:
      return ContentRuleSeverity.warning;
  }
}

/// 规则违规记录。
class ContentRuleViolation {
  final String ruleId;
  final String ruleName;
  final String pattern;
  final ContentRuleSeverity severity;
  final String snippet; // 命中的文本片段（截断至 50 字符）
  final int? lineNumber; // 1-based 行号

  const ContentRuleViolation({
    required this.ruleId,
    required this.ruleName,
    required this.pattern,
    required this.severity,
    required this.snippet,
    this.lineNumber,
  });

  Map<String, dynamic> toJson() => {
        'rule_id': ruleId,
        'rule_name': ruleName,
        'pattern': pattern,
        'severity': severity.name,
        'snippet': snippet,
        if (lineNumber != null) 'line_number': lineNumber,
      };
}

/// 默认内容规则（对齐 denova CREATOR.md 的禁用句式）。
///
/// denova 的 reviewer 子 Agent 用 grep 检索以下两类句式：
/// - `——`（破折号）
/// - `不是.{0,10}是`（"不是...是..."句式）
List<ContentRule> defaultContentRules() => const [
      ContentRule(
        id: 'dash',
        name: '破折号',
        pattern: '——',
        severity: ContentRuleSeverity.warning,
        description: '禁止使用破折号"——"',
      ),
      ContentRule(
        id: 'not_but_is',
        name: '不是...是...句式',
        pattern: r'不是.{0,10}是',
        severity: ContentRuleSeverity.warning,
        description: '禁止"不是...是..."句式',
      ),
    ];

/// 对文本执行内容规则检查，返回所有违规记录。
///
/// 非阻断——仅检测并记录，不修改原文本。
List<ContentRuleViolation> checkContentRules(
  String text,
  List<ContentRule> rules,
) {
  final violations = <ContentRuleViolation>[];
  if (text.isEmpty || rules.isEmpty) return violations;

  // 预计算行起始偏移，用于定位行号。
  final lineStarts = <int>[0];
  for (var i = 0; i < text.length; i++) {
    if (text[i] == '\n' && i + 1 < text.length) {
      lineStarts.add(i + 1);
    }
  }

  for (final rule in rules) {
    if (rule.pattern.isEmpty) continue;
    try {
      final regex = RegExp(rule.pattern, dotAll: false);
      for (final match in regex.allMatches(text)) {
        final matchedText = match.group(0) ?? '';
        if (matchedText.isEmpty) continue;
        // 截取片段，避免过长。
        final snippet = matchedText.length > 50
            ? '${matchedText.substring(0, 47)}...'
            : matchedText;
        final lineNumber = _lineNumberOf(lineStarts, match.start);
        violations.add(ContentRuleViolation(
          ruleId: rule.id,
          ruleName: rule.name,
          pattern: rule.pattern,
          severity: rule.severity,
          snippet: snippet,
          lineNumber: lineNumber,
        ));
      }
    } on FormatException {
      // 非法正则跳过。
      continue;
    }
  }

  return violations;
}

int _lineNumberOf(List<int> lineStarts, int offset) {
  // 二分查找行号（1-based）。
  var lo = 0;
  var hi = lineStarts.length - 1;
  while (lo < hi) {
    final mid = (lo + hi + 1) ~/ 2;
    if (lineStarts[mid] <= offset) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  return lo + 1;
}

/// 格式化违规报告（用于日志/provenance）。
String formatViolationsReport(List<ContentRuleViolation> violations) {
  if (violations.isEmpty) return '';
  final buf = StringBuffer();
  buf.writeln('内容规则检查发现 ${violations.length} 处违规：');
  for (final v in violations) {
    final line = v.lineNumber != null ? ' (行 ${v.lineNumber})' : '';
    buf.writeln('- [${v.severity.name}] ${v.ruleName}$line: "${v.snippet}"');
  }
  return buf.toString();
}
