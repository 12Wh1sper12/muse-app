import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/reviewer.dart';
import 'package:muse_app/core/llm/llm.dart';

// 用于测试的 mock LLM：返回预设的响应。
class _MockReviewLlm extends LLMModel {
  final String response;
  _MockReviewLlm(this.response)
      : super(id: 'mock-review', label: 'Mock Review');

  String get name => 'mock:review';

  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams()}) async* {
    yield response;
  }
}

void main() {
  group('ReviewResult', () {
    test('toJson/fromJson round-trip', () {
      const result = ReviewResult(
        severity: ReviewSeverity.major,
        summary: '设定不一致',
        details: '角色表现出知道不该知道的信息',
      );
      final json = result.toJson();
      final restored = ReviewResult.fromJson(json);
      expect(restored.severity, ReviewSeverity.major);
      expect(restored.summary, '设定不一致');
      expect(restored.details, '角色表现出知道不该知道的信息');
    });

    test('fromJson defaults', () {
      final r = ReviewResult.fromJson({});
      expect(r.severity, ReviewSeverity.pass);
      expect(r.summary, '');
    });

    test('hasIssues', () {
      expect(const ReviewResult().hasIssues, isFalse);
      expect(
          const ReviewResult(severity: ReviewSeverity.minor).hasIssues, isTrue);
      expect(
          const ReviewResult(severity: ReviewSeverity.critical).hasIssues,
          isTrue);
    });
  });

  group('ReviewerConfig', () {
    test('toJson/fromJson round-trip', () {
      const config = ReviewerConfig(
        mode: ReviewMode.always,
        maxTokens: 500,
        temperature: 0.1,
      );
      final json = config.toJson();
      final restored = ReviewerConfig.fromJson(json);
      expect(restored.mode, ReviewMode.always);
      expect(restored.maxTokens, 500);
      expect(restored.temperature, 0.1);
    });

    test('enabled', () {
      expect(const ReviewerConfig().enabled, isFalse);
      expect(
          const ReviewerConfig(mode: ReviewMode.onViolation).enabled, isTrue);
      expect(const ReviewerConfig(mode: ReviewMode.always).enabled, isTrue);
    });

    test('parses mode strings', () {
      expect(ReviewerConfig.fromJson({'mode': 'on_violation'}).mode,
          ReviewMode.onViolation);
      expect(ReviewerConfig.fromJson({'mode': 'always'}).mode,
          ReviewMode.always);
      expect(ReviewerConfig.fromJson({'mode': 'off'}).mode, ReviewMode.off);
      expect(ReviewerConfig.fromJson({}).mode, ReviewMode.off);
    });
  });

  group('buildReviewerSystemPrompt', () {
    test('includes core dimensions', () {
      final prompt = buildReviewerSystemPrompt();
      expect(prompt, contains('内容审查员'));
      expect(prompt, contains('设定一致性'));
      expect(prompt, contains('禁用句式'));
      expect(prompt, contains('行为合理性'));
      expect(prompt, contains('信息隔离'));
      expect(prompt, contains('JSON'));
      expect(prompt, contains('pass'));
      expect(prompt, contains('critical'));
    });

    test('includes character name when provided', () {
      final prompt = buildReviewerSystemPrompt(characterName: '艾莉娅');
      expect(prompt, contains('艾莉娅'));
    });

    test('includes director content when provided', () {
      final prompt = buildReviewerSystemPrompt(directorContent: '禁止露骨内容');
      expect(prompt, contains('禁止露骨内容'));
      expect(prompt, contains('创作者指令'));
    });
  });

  group('runReviewer', () {
    test('returns pass for empty content', () async {
      final llm = _MockReviewLlm('should not be called');
      final result = await runReviewer(llm: llm, content: '');
      expect(result.severity, ReviewSeverity.pass);
    });

    test('parses valid JSON response', () async {
      const response = '''
{
  "severity": "major",
  "summary": "角色表现出知道不该知道的信息",
  "details": "第3段中角色提到了密室的存在，但根据导演规划角色不应知道"
}
''';
      final llm = _MockReviewLlm(response);
      final result = await runReviewer(llm: llm, content: '角色发言内容');
      expect(result.severity, ReviewSeverity.major);
      expect(result.summary, contains('不该知道'));
      expect(result.details, contains('密室'));
    });

    test('parses JSON embedded in other text', () async {
      const response = '''
审查结论如下：
{"severity": "minor", "summary": "发现破折号", "details": "第2行使用了——"}
以上是审查结果。
''';
      final llm = _MockReviewLlm(response);
      final result = await runReviewer(llm: llm, content: '内容——');
      expect(result.severity, ReviewSeverity.minor);
      expect(result.summary, '发现破折号');
    });

    test('handles pass response', () async {
      const response = '{"severity": "pass", "summary": "无问题", "details": ""}';
      final llm = _MockReviewLlm(response);
      final result = await runReviewer(llm: llm, content: '正常内容');
      expect(result.severity, ReviewSeverity.pass);
      expect(result.hasIssues, isFalse);
    });

    test('falls back to keyword detection for non-JSON response', () async {
      const response = '这段内容存在严重问题，需要修改。';
      final llm = _MockReviewLlm(response);
      final result = await runReviewer(llm: llm, content: '内容');
      expect(result.severity, ReviewSeverity.critical);
      expect(result.details, contains('严重'));
    });

    test('falls back to pass for unparseable clean response', () async {
      const response = '一切正常，没有问题。';
      final llm = _MockReviewLlm(response);
      final result = await runReviewer(llm: llm, content: '内容');
      expect(result.severity, ReviewSeverity.pass);
    });

    test('returns pass on LLM error', () async {
      final llm = _ErrorLlm();
      final result = await runReviewer(llm: llm, content: '内容');
      expect(result.severity, ReviewSeverity.pass);
    });

    test('passes directorContent and characterName to prompt', () async {
      final captured = <List<Map<String, dynamic>>>[];
      final llm = _CapturingLlm(captured);
      await runReviewer(
        llm: llm,
        content: '内容',
        directorContent: '禁止血腥',
        characterName: '测试角色',
      );
      expect(captured.length, 1);
      final systemMsg = captured[0][0]['content'] as String;
      expect(systemMsg, contains('测试角色'));
      expect(systemMsg, contains('禁止血腥'));
    });
  });

  group('_parseReviewResponse', () {
    test('parses all severity levels', () async {
      // 通过 runReviewer 间接测试 _parseReviewResponse。
      final cases = [
        ('pass', ReviewSeverity.pass),
        ('minor', ReviewSeverity.minor),
        ('major', ReviewSeverity.major),
        ('critical', ReviewSeverity.critical),
      ];
      for (final (sev, expected) in cases) {
        final response =
            '{"severity": "$sev", "summary": "test", "details": ""}';
        final llm = _MockReviewLlm(response);
        final result = await runReviewer(llm: llm, content: 'x');
        expect(result.severity, expected, reason: 'severity $sev should parse to $expected');
      }
    });
  });
}

class _ErrorLlm extends LLMModel {
  _ErrorLlm() : super(id: 'mock-error', label: 'Mock Error');

  String get name => 'mock:error';

  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams()}) {
    throw Exception('LLM error');
  }
}

class _CapturingLlm extends LLMModel {
  final List<List<Map<String, dynamic>>> captured;
  _CapturingLlm(this.captured) : super(id: 'mock-capture', label: 'Mock Capture');

  String get name => 'mock:capture';

  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams()}) async* {
    captured.add(messages);
    yield '{"severity": "pass", "summary": "", "details": ""}';
  }
}
