// 集成测试：Actor State 回合更新全链路。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/game_engine.dart';
import 'package:muse_app/core/state/actor_state.dart';
import 'package:muse_app/core/chat/director.dart';

void main() {
  group('parseStateUpdates', () {
    test('parses single state update', () {
      const content =
          '<state_update actor_id="hero" field="hp" op="set" value="80" reason="healing"/>';
      final updates = parseStateUpdates(content);
      expect(updates.length, 1);
      expect(updates[0].actorId, 'hero');
      expect(updates[0].field, 'hp');
      expect(updates[0].op, 'set');
      expect(updates[0].value, 80.0);
      expect(updates[0].reason, 'healing');
    });

    test('parses multiple state updates', () {
      const content = '''
<state_update actor_id="hero" field="hp" op="set" value="80"/>
<state_update actor_id="hero" field="mp" op="add" value="-10" reason="spell cost"/>
<state_update actor_id="hero" field="gold" op="add" value="50" reason="loot"/>
''';
      final updates = parseStateUpdates(content);
      expect(updates.length, 3);
      expect(updates[1].op, 'add');
      expect(updates[1].value, -10.0);
      expect(updates[2].value, 50.0);
    });

    test('returns empty for no updates', () {
      expect(parseStateUpdates('普通文本'), isEmpty);
    });

    test('skips invalid entries', () {
      const content = '<state_update actor_id="" field="hp"/>';
      expect(parseStateUpdates(content), isEmpty);
    });

    test('value defaults to null when omitted', () {
      const content =
          '<state_update actor_id="hero" field="status" op="remove"/>';
      final updates = parseStateUpdates(content);
      expect(updates.length, 1);
      expect(updates[0].value, isNull);
    });

    // T2-10：解析器重写（固定序正则 → key=value 逐对提取）
    test('属性乱序仍可解析', () {
      const content =
          '<state_update value="-10" reason="spell" op="add" field="mp" actor_id="hero"/>';
      final updates = parseStateUpdates(content);
      expect(updates.length, 1);
      expect(updates[0].actorId, 'hero');
      expect(updates[0].field, 'mp');
      expect(updates[0].op, 'add');
      expect(updates[0].value, -10.0);
      expect(updates[0].reason, 'spell');
    });

    test('单引号属性仍可解析', () {
      const content =
          "<state_update actor_id='hero' field='gold' op='add' value='50'/>";
      final updates = parseStateUpdates(content);
      expect(updates.length, 1);
      expect(updates[0].value, 50.0);
    });

    test('非自闭合写法仍可解析', () {
      const content =
          '<state_update actor_id="hero" field="hp" op="set" value="80">';
      final updates = parseStateUpdates(content);
      expect(updates.length, 1);
      expect(updates[0].value, 80.0);
    });

    test('带显式结束标签仍可解析', () {
      const content =
          '<state_update actor_id="hero" field="hp" op="set" value="80"></state_update>';
      final updates = parseStateUpdates(content);
      expect(updates.length, 1);
      expect(updates[0].value, 80.0);
    });

    test('单双引号混排 + 缺省 op 默认 set', () {
      const content =
          '''<state_update field="hp" actor_id='hero' value="75"/>''';
      final updates = parseStateUpdates(content);
      expect(updates.length, 1);
      expect(updates[0].op, 'set');
      expect(updates[0].value, 75.0);
    });
  });

  group('parsedGameOutput with state updates', () {
    test('state updates appear in parsed output', () {
      const content = '''
对话内容...
<state_update actor_id="hero" field="hp" op="set" value="75" reason="受伤"/>
<state_update actor_id="hero" field="gold" op="add" value="20"/>
更多内容...
''';
      final config = GameEngineConfig(
        actorStateEnabled: true,
        actorStateSystem: defaultActorStateSystem(),
      );
      final output = parseGameOutput(content, config);
      expect(output.stateUpdates.length, 2);
      expect(output.stateUpdates[0].actorId, 'hero');
      expect(output.stateUpdates[0].value, 75.0);
      expect(output.cleanedContent, isNot(contains('state_update')));
    });

    test('非自闭合与结束标签写法也从 cleanedContent 剥离（T2-10）', () {
      const content = '''
前文
<state_update actor_id="hero" field="hp" op="set" value="75">
<state_update actor_id="hero" field="mp" op="add" value="-5"></state_update>
后文
''';
      final config = GameEngineConfig(
        actorStateEnabled: true,
        actorStateSystem: defaultActorStateSystem(),
      );
      final output = parseGameOutput(content, config);
      expect(output.stateUpdates.length, 2);
      expect(output.cleanedContent, isNot(contains('state_update')));
      expect(output.cleanedContent, contains('前文'));
      expect(output.cleanedContent, contains('后文'));
    });
  });

  group('full cycle: state update → validation → apply', () {
    test('state update validated against template and applied', () {
      final system = defaultActorStateSystem();
      final initialState = <String, dynamic>{
        'actors': {
          'hero': {
            'name': '勇者',
            'template_id': 'protagonist',
            'state': {'hp': 100, 'mp': 100, 'gold': 0, 'level': 1, 'status': '正常'}
          }
        }
      };

      // 模拟 LLM 产出的状态更新
      const content = '''
<state_update actor_id="hero" field="hp" op="set" value="75" reason="受伤"/>
<state_update actor_id="hero" field="gold" op="add" value="50" reason="loot"/>
''';
      final updates = parseStateUpdates(content);

      // 验证 + 编译
      final ops = <ActorStateOp>[];
      for (final su in updates) {
        final template = system.templateById('protagonist')!;
        final field = template.fieldByRef(su.field);
        if (field == null) continue;
        final normalized = field.normalizeValue(su.value);
        ops.add(ActorStateOp(
          op: su.op == 'add' ? ActorStateOpType.add : ActorStateOpType.set,
          actorId: su.actorId,
          fieldId: field.id,
          value: normalized,
          reason: su.reason,
        ));
      }
      expect(ops.length, 2);

      // 应用
      final newState = applyActorStateOps(initialState, ops);
      final actors = newState['actors'] as Map<String, dynamic>;
      final hero = actors['hero'] as Map<String, dynamic>;
      final heroState = hero['state'] as Map<String, dynamic>;

      expect(heroState['hp'], 75.0);
      expect(heroState['gold'], 50.0);
      expect(heroState['mp'], 100); // unchanged
    });

    test('add operation accumulates', () {
      final initialState = {
        'actors': {
          'hero': {
            'state': {'gold': 100}
          }
        }
      };
      final ops = [
        const ActorStateOp(
          op: ActorStateOpType.add,
          actorId: 'hero',
          fieldId: 'gold',
          value: 50,
        ),
        const ActorStateOp(
          op: ActorStateOpType.add,
          actorId: 'hero',
          fieldId: 'gold',
          value: -30,
        ),
      ];
      final result = applyActorStateOps(initialState, ops);
      final actors = result['actors'] as Map<String, dynamic>;
      final hero = actors['hero'] as Map<String, dynamic>;
      final heroState = hero['state'] as Map<String, dynamic>;
      // 100 + 50 + (-30) = 120.0
      expect(heroState['gold'], 120.0);
    });

    test('invalid field name is skipped', () {
      final system = defaultActorStateSystem();
      const content =
          '<state_update actor_id="hero" field="nonexistent" value="123"/>';
      final updates = parseStateUpdates(content);

      final ops = <ActorStateOp>[];
      for (final su in updates) {
        final template = system.templateById('protagonist')!;
        final field = template.fieldByRef(su.field);
        if (field == null) continue; // skip invalid
        ops.add(ActorStateOp(
          op: ActorStateOpType.set,
          actorId: su.actorId,
          fieldId: field.id,
          value: field.normalizeValue(su.value),
        ));
      }
      expect(ops, isEmpty);
    });
  });

  group('T1-9 增量不归一化（钳制作用于结果值）', () {
    final system = defaultActorStateSystem();

    ActorStateField? findField(String fieldId) {
      for (final t in system.templates) {
        final f = t.fieldByRef(fieldId);
        if (f != null) return f;
      }
      return null;
    }

    /// 与 character_turn.dart 生产路径一致的管道：
    /// parse → add 用 normalizeDelta / set 用 normalizeValue → apply → clampAddOpResults
    /// （json 往返让嵌套 map 落到 Map<String, dynamic>，与 DB 读出一致）
    Map<String, dynamic> runPipeline(
        Map<String, dynamic> initialState, String content) {
      initialState =
          jsonDecode(jsonEncode(initialState)) as Map<String, dynamic>;
      final updates = parseStateUpdates(content);
      final ops = <ActorStateOp>[];
      for (final su in updates) {
        final field = findField(su.field);
        if (field == null) continue;
        final opType = su.op == 'add'
            ? ActorStateOpType.add
            : su.op == 'remove'
                ? ActorStateOpType.remove
                : ActorStateOpType.set;
        final value = opType == ActorStateOpType.add
            ? field.normalizeDelta(su.value)
            : field.normalizeValue(su.value);
        ops.add(ActorStateOp(
            op: opType,
            actorId: su.actorId,
            fieldId: field.id,
            value: value,
            reason: su.reason));
      }
      final newState = applyActorStateOps(initialState, ops);
      clampAddOpResults(newState, ops, findField);
      return newState;
    }

    Map<String, dynamic> heroStateOf(Map<String, dynamic> state) =>
        ((state['actors'] as Map)['hero'] as Map)['state']
            as Map<String, dynamic>;

    test('负增量扣血生效（此前被 min=0 钳成加 0 完全失效）', () {
      final result = runPipeline({
        'actors': {
          'hero': {
            'state': {'hp': 100}
          }
        }
      }, '<state_update actor_id="hero" field="hp" op="add" value="-10"/>');
      expect(heroStateOf(result)['hp'], 90.0);
    });

    test('min>0 字段负增量不再"扣减变增加"（str min=1 此前钳成 +1）', () {
      final result = runPipeline({
        'actors': {
          'hero': {
            'state': {'str': 10}
          }
        }
      }, '<state_update actor_id="hero" field="str" op="add" value="-3"/>');
      expect(heroStateOf(result)['str'], 7.0);
    });

    test('结果值越下限钳到 min（hp 5 + (-10) → 0）', () {
      final result = runPipeline({
        'actors': {
          'hero': {
            'state': {'hp': 5}
          }
        }
      }, '<state_update actor_id="hero" field="hp" op="add" value="-10"/>');
      expect(heroStateOf(result)['hp'], 0.0);
    });

    test('结果值越上限钳到 max（hp 9990 + 50 → 9999）', () {
      final result = runPipeline({
        'actors': {
          'hero': {
            'state': {'hp': 9990}
          }
        }
      }, '<state_update actor_id="hero" field="hp" op="add" value="50"/>');
      expect(heroStateOf(result)['hp'], 9999.0);
    });

    test('set 路径仍归一化（越界直接钳）', () {
      final result = runPipeline({
        'actors': {
          'hero': {
            'state': {'hp': 100}
          }
        }
      }, '<state_update actor_id="hero" field="hp" op="set" value="-5"/>');
      expect(heroStateOf(result)['hp'], 0.0);
    });

    test('无法解析的增量按 0 no-op', () {
      final result = runPipeline({
        'actors': {
          'hero': {
            'state': {'gold': 100}
          }
        }
      }, '<state_update actor_id="hero" field="gold" op="add" value="abc"/>');
      expect(heroStateOf(result)['gold'], 100);
    });
  });

  group('GameEngineConfig state persistence', () {
    test('actor state survives JSON round-trip', () {
      final state = {
        'actors': {
          'hero': {
            'name': '勇者',
            'template_id': 'protagonist',
            'state': {'hp': 80, 'mp': 50, 'gold': 100, 'level': 5, 'status': '正常'}
          }
        }
      };
      final config = GameEngineConfig(
        actorStateEnabled: true,
        actorStateSystem: defaultActorStateSystem(),
        actorState: state,
        directorConfig: const DirectorConfig(enabled: true),
      );

      final json = config.toJson();
      final restored = GameEngineConfig.fromJson(json);

      expect(restored.actorStateEnabled, isTrue);
      final restoredState = restored.actorState!;
      final actors = restoredState['actors'] as Map<String, dynamic>;
      final hero = actors['hero'] as Map<String, dynamic>;
      final heroState = hero['state'] as Map<String, dynamic>;
      expect(heroState['hp'], 80);
      expect(heroState['gold'], 100);
    });

    test('director state and actor state coexist in config', () {
      final config = GameEngineConfig(
        actorStateEnabled: true,
        actorStateSystem: defaultActorStateSystem(),
        actorState: {
          'actors': {
            'hero': {
              'state': {'hp': 100}
            }
          }
        },
        directorConfig: const DirectorConfig(
          enabled: true,
          planSummary: '当前计划',
          events: [
            DirectorEvent(
              id: 'conflict',
              name: '冲突',
              status: DirectorEventStatus.active,
            ),
          ],
        ),
      );

      final json = config.toJson();
      final restored = GameEngineConfig.fromJson(json);

      // 导演状态持久化
      expect(restored.directorConfig.planSummary, '当前计划');
      expect(restored.directorConfig.events.first.status,
          DirectorEventStatus.active);

      // Actor 状态持久化
      final restoredState = restored.actorState!;
      final actors2 = restoredState['actors'] as Map<String, dynamic>;
      final hero2 = actors2['hero'] as Map<String, dynamic>;
      final heroState2 = hero2['state'] as Map<String, dynamic>;
      expect(heroState2['hp'], 100);
    });
  });
}