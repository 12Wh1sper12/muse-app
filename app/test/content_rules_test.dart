import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/content_rules.dart';

void main() {
  group('ContentRule', () {
    test('toJson/fromJson round-trip', () {
      const rule = ContentRule(
        id: 'test',
        name: '测试规则',
        pattern: r'\d+',
        severity: ContentRuleSeverity.error,
        description: '禁止数字',
      );
      final json = rule.toJson();
      final restored = ContentRule.fromJson(json);
      expect(restored.id, 'test');
      expect(restored.name, '测试规则');
      expect(restored.pattern, r'\d+');
      expect(restored.severity, ContentRuleSeverity.error);
      expect(restored.description, '禁止数字');
    });

    test('fromJson defaults missing fields', () {
      final rule = ContentRule.fromJson({});
      expect(rule.id, '');
      expect(rule.severity, ContentRuleSeverity.warning);
    });
  });

  group('defaultContentRules', () {
    test('has 2 denova-aligned rules', () {
      final rules = defaultContentRules();
      expect(rules.length, 2);
      expect(rules.map((r) => r.id).toSet(), {'dash', 'not_but_is'});
    });

    test('all rules have non-empty pattern', () {
      for (final r in defaultContentRules()) {
        expect(r.pattern.isNotEmpty, true, reason: '${r.id} pattern empty');
      }
    });
  });

  group('checkContentRules', () {
    test('detects dash', () {
      final violations = checkContentRules(
        '他走了过来——一声不响',
        defaultContentRules(),
      );
      expect(violations.length, 1);
      expect(violations.first.ruleId, 'dash');
      expect(violations.first.snippet, '——');
      expect(violations.first.lineNumber, 1);
    });

    test('detects not_but_is pattern', () {
      final violations = checkContentRules(
        '这不是勇气，是愚蠢',
        defaultContentRules(),
      );
      expect(violations.length, 1);
      expect(violations.first.ruleId, 'not_but_is');
      expect(violations.first.snippet, contains('不是'));
    });

    test('detects multiple violations across rules', () {
      const text = '他走了过来——一声不响。\n这不是勇气，是愚蠢';
      final violations = checkContentRules(text, defaultContentRules());
      expect(violations.length, 2);
      final ruleIds = violations.map((v) => v.ruleId).toSet();
      expect(ruleIds, containsAll(['dash', 'not_but_is']));
    });

    test('detects multiple violations of same rule', () {
      const text = '第一行——\n第二行——';
      final violations = checkContentRules(text, defaultContentRules());
      expect(violations.length, 2);
      expect(violations[0].lineNumber, 1);
      expect(violations[1].lineNumber, 2);
    });

    test('line number is correct for multi-line text', () {
      const text = '第一行\n第二行\n第三行——这里';
      final violations = checkContentRules(text, defaultContentRules());
      expect(violations.length, 1);
      expect(violations.first.lineNumber, 3);
    });

    test('snippet truncated when too long', () {
      // 用自定义规则匹配长文本，验证截断逻辑。
      final rules = [
        const ContentRule(id: 'long', name: '长匹配', pattern: r'x+'),
      ];
      final text = 'x' * 100;
      final violations = checkContentRules(text, rules);
      expect(violations.length, 1);
      expect(violations.first.snippet.length, lessThanOrEqualTo(50));
      expect(violations.first.snippet.endsWith('...'), true);
    });

    test('returns empty for clean text', () {
      final violations = checkContentRules(
        '他走过来，一声不响。这是勇气。',
        defaultContentRules(),
      );
      expect(violations, isEmpty);
    });

    test('returns empty for empty text', () {
      expect(checkContentRules('', defaultContentRules()), isEmpty);
    });

    test('returns empty for empty rules', () {
      expect(checkContentRules('——', const []), isEmpty);
    });

    test('skips invalid regex pattern', () {
      final rules = [
        const ContentRule(id: 'bad', name: '坏', pattern: '['), // 非法正则
      ];
      expect(checkContentRules('test', rules), isEmpty);
    });

    test('skips empty pattern', () {
      final rules = [
        const ContentRule(id: 'empty', name: '空', pattern: ''),
      ];
      expect(checkContentRules('test', rules), isEmpty);
    });

    test('custom rules from json', () {
      final rulesJson = [
        {'id': 'custom', 'name': '自定义', 'pattern': 'foo'},
      ];
      final rules = rulesJson
          .map((e) => ContentRule.fromJson(e as Map<String, dynamic>))
          .toList();
      final violations = checkContentRules('hello foo world', rules);
      expect(violations.length, 1);
      expect(violations.first.ruleId, 'custom');
      expect(violations.first.snippet, 'foo');
    });

    test('not_but_is respects {0,10} distance limit', () {
      // 距离 ≤10 命中。
      expect(
        checkContentRules('不是A是B', defaultContentRules())
            .where((v) => v.ruleId == 'not_but_is')
            .length,
        1,
      );
      // 距离 >10 不命中（12 个字符）。
      expect(
        checkContentRules('不是AAAAAAAAAAAA是B', defaultContentRules())
            .where((v) => v.ruleId == 'not_but_is')
            .length,
        0,
      );
    });
  });

  group('formatViolationsReport', () {
    test('returns empty for no violations', () {
      expect(formatViolationsReport(const []), isEmpty);
    });

    test('formats violations with severity and line number', () {
      final violations = checkContentRules(
        '——测试\n不是A是B',
        defaultContentRules(),
      );
      final report = formatViolationsReport(violations);
      expect(report, contains('2 处违规'));
      expect(report, contains('[warning]'));
      expect(report, contains('破折号'));
      expect(report, contains('不是...是...句式'));
      expect(report, contains('行 1'));
      expect(report, contains('行 2'));
    });
  });

  group('ContentRuleViolation', () {
    test('toJson includes all fields', () {
      const v = ContentRuleViolation(
        ruleId: 'test',
        ruleName: '测试',
        pattern: 'foo',
        severity: ContentRuleSeverity.error,
        snippet: 'foo',
        lineNumber: 5,
      );
      final json = v.toJson();
      expect(json['rule_id'], 'test');
      expect(json['rule_name'], '测试');
      expect(json['pattern'], 'foo');
      expect(json['severity'], 'error');
      expect(json['snippet'], 'foo');
      expect(json['line_number'], 5);
    });

    test('toJson omits null lineNumber', () {
      const v = ContentRuleViolation(
        ruleId: 'test',
        ruleName: '测试',
        pattern: 'foo',
        severity: ContentRuleSeverity.warning,
        snippet: 'foo',
      );
      final json = v.toJson();
      expect(json.containsKey('line_number'), isFalse);
    });
  });
}
