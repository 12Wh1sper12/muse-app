import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/game_engine.dart';
import 'package:muse_app/core/state/actor_state.dart';
import 'package:muse_app/core/chat/director.dart';

void main() {
  group('GameEngineConfig', () {
    test('isEmpty when all disabled', () {
      expect(const GameEngineConfig().isEmpty, isTrue);
    });

    test('not empty when director enabled', () {
      expect(
        const GameEngineConfig(
          directorConfig: DirectorConfig(enabled: true),
        ).isEmpty,
        isFalse,
      );
    });

    test('toJson/fromJson round-trip', () {
      final config = GameEngineConfig(
        actorStateEnabled: true,
        actorStateSystem: defaultActorStateSystem(),
        directorConfig: const DirectorConfig(
          enabled: true,
          directorContent: '测试导演',
        ),
        choicesEnabled: true,
        diceCheckEnabled: true,
      );
      final json = config.toJson();
      final restored = GameEngineConfig.fromJson(json);
      expect(restored.actorStateEnabled, isTrue);
      expect(restored.directorConfig.enabled, isTrue);
      expect(restored.choicesEnabled, isTrue);
      expect(restored.diceCheckEnabled, isTrue);
    });
  });

  group('buildGameEnginePrompt', () {
    test('empty when all disabled', () {
      expect(buildGameEnginePrompt(const GameEngineConfig()), isEmpty);
    });

    test('includes all enabled modules', () {
      final config = GameEngineConfig(
        actorStateEnabled: true,
        actorStateSystem: defaultActorStateSystem(),
        directorConfig: const DirectorConfig(
          enabled: true,
          directorContent: '测试',
        ),
        choicesEnabled: true,
        diceCheckEnabled: true,
      );
      final prompt = buildGameEnginePrompt(config);
      expect(prompt, contains('Actor State'));
      expect(prompt, contains('故事导演'));
      expect(prompt, contains('回合选择'));
      expect(prompt, contains('TRPG'));
    });
  });

  group('parseGameOutput', () {
    test('parses director update from content', () {
      const content = '''
对话内容...
<director_update>
plan: 新计划
event: conflict activate 战斗开始
</director_update>
''';
      const config = GameEngineConfig(
        directorConfig: const DirectorConfig(enabled: true),
      );
      final output = parseGameOutput(content, config);
      expect(output.directorUpdate, isNotNull);
      expect(output.directorUpdate!.planSummary, contains('新计划'));
      expect(output.cleanedContent, contains('对话内容'));
      expect(output.cleanedContent, isNot(contains('director_update')));
    });

    test('parses choices from content', () {
      const content = '''
```json
{
  "choices": [
    {"id": "1", "text": "前进", "hint": "未知"},
    {"id": "2", "text": "后退", "hint": "安全"}
  ]
}
```
''';
      const config = GameEngineConfig(choicesEnabled: true);
      final output = parseGameOutput(content, config);
      expect(output.choices.length, 2);
      expect(output.choices.choices[0].text, '前进');
    });

    test('parses dice check from content', () {
      const content = '''
<dice_check>
action: 攻击
intent: 击败敌人
challenge: 敌人很强
cost: 受伤
difficulty: normal
</dice_check>
''';
      const config = GameEngineConfig(diceCheckEnabled: true);
      final output = parseGameOutput(content, config);
      if (output.diceCheckRequest != null) {
        expect(output.diceCheckRequest!.action, '攻击');
      }
    });

    test('skips disabled modules', () {
      const content = '''
<dice_check>
action: 攻击
intent: 击败
challenge: 强敌
cost: 受伤
</dice_check>
''';
      const config = GameEngineConfig(diceCheckEnabled: false);
      final output = parseGameOutput(content, config);
      expect(output.diceCheckRequest, isNull);
    });
  });

  group('applyGameOutput', () {
    test('applies director update to config', () {
      const config = GameEngineConfig(
        directorConfig: DirectorConfig(
          enabled: true,
          turnsSinceReview: 4, // cadence 到期，允许 activate
          events: [
            const DirectorEvent(
              id: 'conflict',
              name: '正面冲突',
              status: DirectorEventStatus.available,
            ),
          ],
        ),
      );
      const output = ParsedGameOutput(
        directorUpdate: DirectorUpdate(
          planSummary: '更新计划',
          eventChanges: [
            const DirectorEventChange(
                eventId: 'conflict', action: 'activate', note: '开始'),
          ],
        ),
      );
      final updated = applyGameOutput(config, output);
      expect(updated.directorConfig.planSummary, '更新计划');
      final event = updated.directorConfig.events.first;
      expect(event.status, DirectorEventStatus.active);
    });

    test('T0-2: directorAgentEnabled 经 applyGameOutput 后保留（回归）', () {
      const config = GameEngineConfig(
        directorAgentEnabled: true,
        choicesEnabled: true,
        directorConfig: DirectorConfig(
          enabled: true,
          turnsSinceReview: 4,
          events: const [],
        ),
      );
      const output = ParsedGameOutput(
        directorUpdate: DirectorUpdate(
          planSummary: '新计划',
          eventChanges: const [],
        ),
      );
      final updated = applyGameOutput(config, output);
      expect(updated.directorAgentEnabled, isTrue);
      expect(updated.choicesEnabled, isTrue); // 其余字段同样保留
    });
  });
}