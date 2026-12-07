// 集成测试：游戏引擎全链路验证。
// 验证 engine config → prompt 注入 → LLM 回复 → parseGameOutput 的完整管道。
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/game_engine.dart';
import 'package:muse_app/core/state/actor_state.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/state/dice_check.dart';

void main() {
  group('full pipeline: prompt → parse', () {
    test('director config round-trips through prompt and parse', () {
      const config = GameEngineConfig(
        directorConfig: DirectorConfig(
          enabled: true,
          directorContent: '测试导演指令',
          planSummary: '当前计划',
          events: [
            const DirectorEvent(
              id: 'conflict',
              name: '正面冲突',
              status: DirectorEventStatus.active,
              summary: '制造对抗',
              publicSummary: '敌人出现',
            ),
            const DirectorEvent(
              id: 'romance',
              name: '恋爱推进',
              status: DirectorEventStatus.available,
              summary: '推动感情线',
              publicSummary: '感情线',
            ),
          ],
        ),
      );

      // 1) 构建 prompt
      final prompt = buildGameEnginePrompt(config);
      expect(prompt, isNotEmpty);
      expect(prompt, contains('故事导演'));
      expect(prompt, contains('测试导演指令'));
      expect(prompt, contains('正面冲突'));
      expect(prompt, contains('恋爱推进'));

      // 2) 模拟 LLM 回复（含导演更新）
      const llmResponse = '''
这是AI的回复内容...

<director_update>
plan: 主角击败了守卫，进入秘境。下一步探索暗道。
event: conflict advance 守卫被击败，警报升级
event: secret_realm activate 暗道被发现
</director_update>
''';

      // 3) 解析
      final output = parseGameOutput(llmResponse, config);
      expect(output.directorUpdate, isNotNull);
      expect(output.directorUpdate!.planSummary, contains('主角击败了守卫'));
      expect(output.directorUpdate!.eventChanges.length, 2);

      // 4) 应用更新
      final updated = applyGameOutput(config, output);
      expect(updated.directorConfig.planSummary, contains('主角击败了守卫'));
      final conflictEvent =
          updated.directorConfig.events.firstWhere((e) => e.id == 'conflict');
      expect(conflictEvent.status, DirectorEventStatus.active);
    });

    test('choices config round-trips through prompt and parse', () {
      const config = GameEngineConfig(choicesEnabled: true);

      // 1) 构建 prompt
      final prompt = buildGameEnginePrompt(config);
      expect(prompt, contains('回合选择'));
      expect(prompt, contains('choices'));

      // 2) 模拟 LLM 回复（含 choices）
      const llmResponse = '''
```json
{
  "choices": [
    {"id": "1", "text": "进入秘境探索", "hint": "可能发现宝物"},
    {"id": "2", "text": "返回城镇补给", "hint": "安全但耗时"},
    {"id": "3", "text": "在附近巡逻", "hint": "可能发现线索"}
  ]
}
```
''';

      // 3) 解析
      final output = parseGameOutput(llmResponse, config);
      expect(output.choices.length, 3);
      expect(output.choices.choices[0].text, '进入秘境探索');
      expect(output.cleanedContent, isNot(contains('```json')));
    });

    test('dice check config round-trips through prompt and parse', () {
      const config = GameEngineConfig(diceCheckEnabled: true);

      // 1) 构建 prompt
      final prompt = buildGameEnginePrompt(config);
      expect(prompt, contains('TRPG'));
      expect(prompt, contains('d20'));

      // 2) 模拟 LLM 回复（含检定）
      const llmResponse = '''
<dice_check>
action: 尝试撬锁
intent: 打开宝箱
challenge: 锁很复杂
cost: 触发陷阱
difficulty: hard
roll_mode: advantage
</dice_check>
''';

      // 3) 解析
      final output = parseGameOutput(llmResponse, config);
      expect(output.diceCheckRequest, isNotNull);
      expect(output.diceCheckRequest!.action, '尝试撬锁');
      expect(output.diceCheckRequest!.difficulty, 'hard');
      expect(output.diceCheckRequest!.rollMode, RollMode.advantage);

      // 4) 执行检定
      final result = resolveDiceCheck(
        request: output.diceCheckRequest!,
        seed: 12345,
      );
      expect(result.rolls, isNotEmpty);
      expect(result.summary, contains('🎲'));
    });

    test('all modules combined: prompt injection and parse', () {
      final config = GameEngineConfig(
        actorStateEnabled: true,
        actorStateSystem: defaultActorStateSystem(),
        directorConfig: const DirectorConfig(enabled: true),
        choicesEnabled: true,
        diceCheckEnabled: true,
      );

      // 1) Prompt 包含所有模块
      final prompt = buildGameEnginePrompt(config);
      expect(prompt, contains('Actor State'));
      expect(prompt, contains('故事导演'));
      expect(prompt, contains('回合选择'));
      expect(prompt, contains('TRPG'));

      // 2) 模拟包含多种输出的 LLM 回复
      const llmResponse = '''
这是叙述内容...

<director_update>
plan: 新的计划
event: conflict activate 开始
</director_update>

```json
{
  "choices": [
    {"id": "1", "text": "选项A"},
    {"id": "2", "text": "选项B"}
  ]
}
```

<dice_check>
action: 测试
intent: 测试意图
challenge: 测试挑战
cost: 测试代价
</dice_check>
''';

      // 3) 解析所有输出
      final output = parseGameOutput(llmResponse, config);
      expect(output.directorUpdate, isNotNull);
      expect(output.choices.length, 2);
      expect(output.diceCheckRequest, isNotNull);

      // 4) 清理后的内容不含标签
      expect(output.cleanedContent, isNot(contains('director_update')));
      expect(output.cleanedContent, isNot(contains('```json')));
      expect(output.cleanedContent, isNot(contains('dice_check')));
      expect(output.cleanedContent, contains('这是叙述内容'));
    });
  });

  group('integration: game engine → generation handler data flow', () {
    test('GameEngineConfig JSON round-trip through conversation storage', () {
      // 模拟会话存储中的 game engine config
      final config = GameEngineConfig(
        actorStateEnabled: true,
        actorStateSystem: defaultActorStateSystem(),
        directorConfig: const DirectorConfig(
          enabled: true,
          directorContent: '导演指令',
        ),
        choicesEnabled: true,
        diceCheckEnabled: false,
      );

      // 序列化（模拟存入数据库）
      final json = config.toJson();

      // 反序列化（模拟从数据库读取）
      final restored = GameEngineConfig.fromJson(json);

      // 验证完整恢复
      expect(restored.actorStateEnabled, isTrue);
      expect(restored.actorStateSystem.templates.length,
          config.actorStateSystem.templates.length);
      expect(restored.directorConfig.enabled, isTrue);
      expect(restored.directorConfig.directorContent, '导演指令');
      expect(restored.choicesEnabled, isTrue);
      expect(restored.diceCheckEnabled, isFalse);

      // 验证 prompt 可正常构建
      final prompt = buildGameEnginePrompt(restored);
      expect(prompt, contains('Actor State'));
      expect(prompt, contains('导演指令'));
      expect(prompt, contains('回合选择'));
      expect(prompt, isNot(contains('TRPG'))); // diceCheckEnabled=false
    });

    test('empty config produces no prompt', () {
      final json = const GameEngineConfig().toJson();
      final restored = GameEngineConfig.fromJson(json);
      expect(restored.isEmpty, isTrue);
      expect(buildGameEnginePrompt(restored), isEmpty);
    });

    test('director state mutation survives serialization cycle', () {
      // 初始状态
      var config = const GameEngineConfig(
        directorConfig: DirectorConfig(
          enabled: true,
          turnsSinceReview: 4, // cadence 到期，允许 activate
          events: [
            DirectorEvent(
              id: 'conflict',
              name: '冲突',
              status: DirectorEventStatus.available,
            ),
          ],
        ),
      );

      // 模拟一轮导演更新
      const output = ParsedGameOutput(
        directorUpdate: DirectorUpdate(
          planSummary: '新计划',
          eventChanges: [
            const DirectorEventChange(
                eventId: 'conflict', action: 'activate', note: '开始'),
          ],
        ),
      );
      config = applyGameOutput(config, output);

      // 序列化 + 反序列化
      final json = config.toJson();
      final restored = GameEngineConfig.fromJson(json);

      // 验证状态持久化
      expect(restored.directorConfig.planSummary, '新计划');
      final event = restored.directorConfig.events.first;
      expect(event.status, DirectorEventStatus.active);
      expect(event.directorInstructionNote, '开始');
    });
  });
}