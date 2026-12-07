import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/choices.dart';

void main() {
  group('TurnChoice', () {
    test('toJson/fromJson round-trip', () {
      const choice = TurnChoice(
        id: '1',
        text: '探索前方的洞穴',
        hint: '可能发现宝物或遇到危险',
      );
      final json = choice.toJson();
      final restored = TurnChoice.fromJson(json);
      expect(restored.id, '1');
      expect(restored.text, '探索前方的洞穴');
      expect(restored.hint, '可能发现宝物或遇到危险');
    });
  });

  group('TurnChoices', () {
    test('isEmpty/isNotEmpty', () {
      expect(const TurnChoices().isEmpty, isTrue);
      expect(
        const TurnChoices(choices: [
          TurnChoice(id: '1', text: 'test'),
          TurnChoice(id: '2', text: 'test2'),
        ]).isNotEmpty,
        isTrue,
      );
    });
  });

  group('parseTurnChoices', () {
    test('parses JSON block format', () {
      const content = '''
这是对话内容...

```json
{
  "choices": [
    {"id": "1", "text": "进入秘境探索", "hint": "可能发现宝物"},
    {"id": "2", "text": "返回城镇补给", "hint": "安全但浪费时间"},
    {"id": "3", "text": "在附近巡逻", "hint": "可能发现线索"}
  ]
}
```

更多内容...
''';
      final choices = parseTurnChoices(content);
      expect(choices.length, 3);
      expect(choices.choices[0].id, '1');
      expect(choices.choices[0].text, '进入秘境探索');
      expect(choices.choices[1].text, '返回城镇补给');
    });

    test('parses XML block format', () {
      const content = '''
<choices>
<choice id="1" hint="高风险高回报">正面对抗守卫</choice>
<choice id="2" hint="可能发现秘密通道">绕道后门潜入</choice>
</choices>
''';
      final choices = parseTurnChoices(content);
      expect(choices.length, 2);
      expect(choices.choices[0].id, '1');
      expect(choices.choices[0].text, '正面对抗守卫');
      expect(choices.choices[0].hint, '高风险高回报');
    });

    test('returns empty for no choices', () {
      expect(parseTurnChoices('普通对话内容').isEmpty, isTrue);
    });

    test('requires at least 2 valid choices', () {
      const content = '''
```json
{
  "choices": [
    {"id": "1", "text": "只有一个选择"}
  ]
}
```
''';
      expect(parseTurnChoices(content).isEmpty, isTrue);
    });

    test('deduplicates by ID', () {
      const content = '''
```json
{
  "choices": [
    {"id": "1", "text": "选择A"},
    {"id": "1", "text": "重复的A"},
    {"id": "2", "text": "选择B"}
  ]
}
```
''';
      final choices = parseTurnChoices(content);
      expect(choices.length, 2);
      expect(choices.choices[0].text, '选择A');
    });

    test('caps at maxChoicesPerTurn', () {
      final choicesList = List.generate(
        10,
        (i) => '{"id": "$i", "text": "选择 $i"}',
      ).join(', ');
      final content = '```json\n{"choices": [$choicesList]}\n```';
      final choices = parseTurnChoices(content);
      expect(choices.length, maxChoicesPerTurn);
    });
  });

  group('buildChoiceMessage', () {
    test('builds message from choice', () {
      final msg = buildChoiceMessage(
        const TurnChoice(id: '1', text: '探索洞穴'),
      );
      expect(msg, contains('探索洞穴'));
    });
  });

  group('buildChoicesPrompt', () {
    test('generates prompt injection', () {
      final prompt = buildChoicesPrompt();
      expect(prompt, contains('回合选择'));
      expect(prompt, contains('choices'));
      expect(prompt, contains('```json'));
    });
  });
}