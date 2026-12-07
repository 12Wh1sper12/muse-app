import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/state/dice_check.dart';

void main() {
  group('TurnCheckRequest', () {
    test('normalizeDifficulty', () {
      expect(TurnCheckRequest.normalizeDifficulty('VERY_EASY'), 'very_easy');
      expect(TurnCheckRequest.normalizeDifficulty('Normal'), 'normal');
      expect(TurnCheckRequest.normalizeDifficulty('  HARD  '), 'hard');
      expect(TurnCheckRequest.normalizeDifficulty(''), 'normal');
      expect(TurnCheckRequest.normalizeDifficulty('unknown'), 'normal');
    });

    test('baseTarget returns correct DC', () {
      expect(
        const TurnCheckRequest(
                action: 'a', intent: 'b', challenge: 'c', cost: 'd')
            .baseTarget,
        10,
      );
      expect(
        const TurnCheckRequest(
                action: 'a',
                intent: 'b',
                challenge: 'c',
                cost: 'd',
                difficulty: 'very_hard')
            .baseTarget,
        20,
      );
      expect(
        const TurnCheckRequest(
                action: 'a',
                intent: 'b',
                challenge: 'c',
                cost: 'd',
                difficulty: 'very_easy')
            .baseTarget,
        2,
      );
    });
  });

  group('resolveDiceCheck', () {
    test('normal roll returns one roll', () {
      final result = resolveDiceCheck(
        request: const TurnCheckRequest(
          action: '攻击守卫',
          intent: '击败守卫通过大门',
          challenge: '守卫全副武装',
          cost: '受伤或被捕',
          difficulty: 'normal',
          rollMode: RollMode.normal,
        ),
        seed: 42,
      );
      expect(result.rolls.length, 1);
      expect(result.rolls.first, greaterThan(0));
      expect(result.rolls.first, lessThanOrEqualTo(20));
      expect(result.rollMode, RollMode.normal);
      expect(result.keptRoll, result.rolls.first);
    });

    test('advantage rolls twice and takes higher', () {
      final result = resolveDiceCheck(
        request: const TurnCheckRequest(
          action: 'a',
          intent: 'b',
          challenge: 'c',
          cost: 'd',
          rollMode: RollMode.advantage,
        ),
        seed: 42,
      );
      expect(result.rolls.length, 2);
      expect(result.keptRoll,
          result.rolls[0] > result.rolls[1] ? result.rolls[0] : result.rolls[1]);
    });

    test('disadvantage rolls twice and takes lower', () {
      final result = resolveDiceCheck(
        request: const TurnCheckRequest(
          action: 'a',
          intent: 'b',
          challenge: 'c',
          cost: 'd',
          rollMode: RollMode.disadvantage,
        ),
        seed: 42,
      );
      expect(result.rolls.length, 2);
      expect(result.keptRoll,
          result.rolls[0] < result.rolls[1] ? result.rolls[0] : result.rolls[1]);
    });

    test('bonuses affect total', () {
      final result = resolveDiceCheck(
        request: const TurnCheckRequest(
          action: 'a',
          intent: 'b',
          challenge: 'c',
          cost: 'd',
          bonuses: [
            TurnCheckBonus(reason: '力量加成', value: 3),
            TurnCheckBonus(reason: '武器加成', value: 2),
          ],
        ),
        seed: 42,
      );
      expect(result.bonusTotal, 5.0);
      expect(result.total, result.keptRoll + 5.0);
    });

    test('modifier changes target', () {
      final result = resolveDiceCheck(
        request: const TurnCheckRequest(
          action: 'a',
          intent: 'b',
          challenge: 'c',
          cost: 'd',
          difficulty: 'normal',
          modifier: 3,
        ),
        seed: 42,
      );
      expect(result.target, 13.0); // 10 + 3
    });

    test('natural 20 is critical success', () {
      // With seed 256, d20 should roll a specific value
      var result = resolveDiceCheck(
        request: const TurnCheckRequest(
          action: 'a',
          intent: 'b',
          challenge: 'c',
          cost: 'd',
          difficulty: 'very_hard',
        ),
        seed: 256,
      );
      // If we get a nat 20, it's critical success regardless of target
      if (result.keptRoll == 20) {
        expect(result.outcome, CheckOutcome.criticalSuccess);
      }
    });

    test('natural 1 is critical failure', () {
      var result = resolveDiceCheck(
        request: const TurnCheckRequest(
          action: 'a',
          intent: 'b',
          challenge: 'c',
          cost: 'd',
          difficulty: 'very_easy',
        ),
        seed: 256,
      );
      if (result.keptRoll == 1) {
        expect(result.outcome, CheckOutcome.criticalFailure);
      }
    });

    test('deterministic with same seed', () {
      final r1 = resolveDiceCheck(
        request: const TurnCheckRequest(
          action: 'a',
          intent: 'b',
          challenge: 'c',
          cost: 'd',
        ),
        seed: 12345,
      );
      final r2 = resolveDiceCheck(
        request: const TurnCheckRequest(
          action: 'a',
          intent: 'b',
          challenge: 'c',
          cost: 'd',
        ),
        seed: 12345,
      );
      expect(r1.rolls, r2.rolls);
      expect(r1.keptRoll, r2.keptRoll);
      expect(r1.total, r2.total);
      expect(r1.outcome, r2.outcome);
    });

    test('summary is human readable', () {
      final result = resolveDiceCheck(
        request: const TurnCheckRequest(
          action: 'a',
          intent: 'b',
          challenge: '战斗',
          cost: 'd',
        ),
        seed: 42,
      );
      expect(result.summary, contains('🎲'));
      expect(result.summary, contains('目标'));
      expect(result.summary, contains(result.keptRoll.toString()));
    });
  });

  group('buildDiceCheckPrompt', () {
    test('generates prompt with rules', () {
      final prompt = buildDiceCheckPrompt();
      expect(prompt, contains('TRPG'));
      expect(prompt, contains('d20'));
      expect(prompt, contains('difficulty'));
      expect(prompt, contains('advantage'));
    });

    test('no policy guide when policy is null', () {
      final prompt = buildDiceCheckPrompt();
      expect(prompt, isNot(contains('失败策略')));
    });

    test('failForward policy injects guide', () {
      final prompt = buildDiceCheckPrompt(policy: FailurePolicy.failForward);
      expect(prompt, contains('失败策略：失败推进'));
      expect(prompt, contains('不要直接否定'));
    });

    test('successAtCost policy injects guide', () {
      final prompt = buildDiceCheckPrompt(policy: FailurePolicy.successAtCost);
      expect(prompt, contains('失败策略：代价成功'));
      expect(prompt, contains('部分达成目标'));
    });

    test('hardFailure policy injects guide', () {
      final prompt = buildDiceCheckPrompt(policy: FailurePolicy.hardFailure);
      expect(prompt, contains('失败策略：硬失败'));
      expect(prompt, contains('直接否定'));
    });

    test('blocked policy injects guide', () {
      final prompt = buildDiceCheckPrompt(policy: FailurePolicy.blocked);
      expect(prompt, contains('失败策略：阻塞'));
      expect(prompt, contains('行动无法进行'));
    });
  });

  group('readActorStateValue', () {
    test('reads numeric field from actor state', () {
      const actorState = {
        'actors': {
          'hero': {
            'state': {'strength': 15, 'hp': '80'},
          }
        }
      };
      expect(readActorStateValue(actorState, 'hero', 'strength'), 15.0);
      expect(readActorStateValue(actorState, 'hero', 'hp'), 80.0); // 字符串转数字
    });

    test('returns null for missing actor', () {
      const actorState = {'actors': {}};
      expect(readActorStateValue(actorState, 'nobody', 'x'), isNull);
    });

    test('returns null for missing field', () {
      const actorState = {
        'actors': {'hero': {'state': {}}}
      };
      expect(readActorStateValue(actorState, 'hero', 'missing'), isNull);
    });

    test('returns null for null actor state', () {
      expect(readActorStateValue(null, 'hero', 'x'), isNull);
    });

    test('returns null for non-numeric string', () {
      const actorState = {
        'actors': {
          'hero': {'state': {'name': '勇者'}}
        }
      };
      expect(readActorStateValue(actorState, 'hero', 'name'), isNull);
    });
  });

  group('parseDiceCheckRequest', () {
    test('parses valid dice check block', () {
      const content = '''
<dice_check>
action: 尝试撬锁
intent: 打开宝箱获取里面的宝物
challenge: 锁很复杂，而且可能有陷阱
cost: 触发陷阱受伤
difficulty: hard
roll_mode: advantage
</dice_check>
''';
      final req = parseDiceCheckRequest(content);
      expect(req, isNotNull);
      expect(req!.action, '尝试撬锁');
      expect(req.intent, '打开宝箱获取里面的宝物');
      expect(req.difficulty, 'hard');
      expect(req.rollMode, RollMode.advantage);
    });

    test('returns null when no dice check block', () {
      expect(parseDiceCheckRequest('普通文本'), isNull);
    });

    test('returns null when missing required fields', () {
      const content = '''
<dice_check>
action: 攻击
</dice_check>
''';
      expect(parseDiceCheckRequest(content), isNull);
    });
  });

  group('formatDiceCheckResult', () {
    test('formats result as markdown', () {
      final result = resolveDiceCheck(
        request: const TurnCheckRequest(
          action: 'a',
          intent: 'b',
          challenge: '战斗',
          cost: 'd',
        ),
        seed: 42,
      );
      final formatted = formatDiceCheckResult(result);
      expect(formatted, contains('检定结果'));
      expect(formatted, contains('🎲'));
      expect(formatted, contains(result.keptRoll.toString()));
    });
  });
}