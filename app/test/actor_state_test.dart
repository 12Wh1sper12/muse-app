import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/state/actor_state.dart';

void main() {
  group('ActorStateField', () {
    test('number type normalizes and clamps', () {
      const field = ActorStateField(
        name: 'hp',
        type: ActorStateFieldType.number,
        defaultValue: 100,
        min: 0,
        max: 100,
      );
      expect(field.normalizeValue(50), 50.0);
      expect(field.normalizeValue(-10), 0.0); // clamp to min
      expect(field.normalizeValue(200), 100.0); // clamp to max
      expect(field.normalizeValue('not a number'), 100.0); // fallback to default
      expect(field.normalizeValue(null), 100.0);
    });

    test('enum type validates options', () {
      const field = ActorStateField(
        name: 'status',
        type: ActorStateFieldType.enum_,
        defaultValue: '正常',
        options: ['正常', '受伤', '中毒'],
      );
      expect(field.normalizeValue('受伤'), '受伤');
      expect(field.normalizeValue('invalid'), '正常'); // fallback
    });

    test('bool type normalizes', () {
      const field = ActorStateField(
        name: 'alive',
        type: ActorStateFieldType.bool_,
        defaultValue: true,
      );
      expect(field.normalizeValue(true), true);
      expect(field.normalizeValue(false), false);
      expect(field.normalizeValue('not bool'), true); // fallback to default
    });

    test('list type normalizes', () {
      const field = ActorStateField(
        name: 'inventory',
        type: ActorStateFieldType.list,
        defaultValue: [],
      );
      expect(field.normalizeValue(['sword']), ['sword']);
      expect(field.normalizeValue('not list'), []);
    });
  });

  group('ActorStateTemplate', () {
    test('fieldByRef finds by name (case-insensitive)', () {
      const template = ActorStateTemplate(
        id: 'test',
        fields: [
          const ActorStateField(name: 'HP', type: ActorStateFieldType.number),
          const ActorStateField(name: 'MP', type: ActorStateFieldType.number),
        ],
      );
      expect(template.fieldByRef('hp')?.name, 'HP');
      expect(template.fieldByRef('HP')?.name, 'HP');
      expect(template.fieldByRef('mp')?.name, 'MP');
      expect(template.fieldByRef('nonexistent'), isNull);
    });
  });

  group('normalizeActorStateID', () {
    test('strips non-ASCII chars', () {
      expect(normalizeActorStateID('主角abc'), 'abc');
      expect(normalizeActorStateID('protagonist_1'), 'protagonist_1');
      expect(normalizeActorStateID('test-123'), 'test-123');
    });
  });

  group('normalizeStatePanelActorID', () {
    test('strips control chars and dots', () {
      expect(normalizeStatePanelActorID('test.id'), 'testid');
      expect(normalizeStatePanelActorID('a\nb'), 'ab');
    });
  });

  group('StoryDirectorActorStateSystem', () {
    test('fromJson round-trip', () {
      final system = defaultActorStateSystem();
      final json = system.toJson();
      final restored = StoryDirectorActorStateSystem.fromJson(json);
      expect(restored.templates.length, system.templates.length);
      expect(restored.templates[0].id, 'protagonist');
      expect(restored.templates[0].fields.length, system.templates[0].fields.length);
    });

    test('templateById lookup', () {
      final system = defaultActorStateSystem();
      expect(system.templateById('protagonist')?.name, '主角');
      expect(system.templateById('npc')?.name, 'NPC');
      expect(system.templateById('nonexistent'), isNull);
    });

    test('isEmpty works', () {
      expect(const StoryDirectorActorStateSystem().isEmpty, isTrue);
      expect(defaultActorStateSystem().isEmpty, isFalse);
    });

    test('default system has 5 denova-aligned templates', () {
      // 对齐 denova actor-state.json 的 5 套模板。
      final system = defaultActorStateSystem();
      final ids = system.templates.map((t) => t.id).toSet();
      expect(ids, containsAll([
        'protagonist',
        'npc',
        'story_context',
        'opponent',
        'world_entities',
      ]));
      expect(system.templates.length, 5);
    });

    test('all default template fields have update_instruction', () {
      final system = defaultActorStateSystem();
      for (final template in system.templates) {
        for (final field in template.fields) {
          expect(
            field.updateInstruction.isNotEmpty,
            true,
            reason: '${template.id}.${field.name} 缺少 update_instruction',
          );
        }
      }
    });

    test('protagonist has denova six-ability stats and AC/DC', () {
      final system = defaultActorStateSystem();
      final protagonist = system.templateById('protagonist')!;
      final fieldIds = protagonist.fields.map((f) => f.name).toSet();
      // 六维属性
      expect(fieldIds, containsAll(['str', 'dex', 'con', 'int', 'wis', 'cha']));
      // AC/DC
      expect(fieldIds, containsAll(['ac', 'dc']));
      // 持续效果 + 当前处境 + 技能 + 关系
      expect(fieldIds, containsAll([
        'active_effects',
        'current_situation',
        'skills',
        'relationships',
      ]));
    });

    test('npc has affinity and known_about_protagonist', () {
      final system = defaultActorStateSystem();
      final npc = system.templateById('npc')!;
      final fieldIds = npc.fields.map((f) => f.name).toSet();
      expect(fieldIds, contains('affinity'));
      expect(fieldIds, contains('known_about_protagonist'));
      // 好感度范围 -100~100
      final affinity = npc.fieldByRef('affinity')!;
      expect(affinity.min, -100);
      expect(affinity.max, 100);
    });

    test('story_context tracks plot hooks and present characters', () {
      final system = defaultActorStateSystem();
      final ctx = system.templateById('story_context')!;
      final fieldIds = ctx.fields.map((f) => f.name).toSet();
      expect(fieldIds, containsAll([
        'time',
        'location',
        'current_event',
        'present_characters',
        'plot_hooks',
        'world_situation',
        'current_quest',
      ]));
    });

    test('opponent has threat level and exit condition', () {
      final system = defaultActorStateSystem();
      final opp = system.templateById('opponent')!;
      final fieldIds = opp.fields.map((f) => f.name).toSet();
      expect(fieldIds, containsAll(['threat_level', 'weakness', 'exit_condition']));
      // 威胁等级是枚举
      final threat = opp.fieldByRef('threat_level')!;
      expect(threat.type, ActorStateFieldType.enum_);
      expect(threat.options, contains('致命'));
    });

    test('world_entities has places factions lore_facts', () {
      final system = defaultActorStateSystem();
      final world = system.templateById('world_entities')!;
      final fieldIds = world.fields.map((f) => f.name).toSet();
      expect(fieldIds, containsAll(['places', 'factions', 'lore_facts']));
    });

    test('bootstrapInitialActors generates protagonist from new template', () {
      final system = defaultActorStateSystem();
      final initial = StoryDirectorActorStateSystem(
        templates: system.templates,
        initialActors: [
          const ActorStateInitialActor(
            id: 'hero',
            name: '勇者',
            templateId: 'protagonist',
            role: 'main',
            state: {'str': 15, 'ac': 14, 'current_situation': '潜入秘境'},
          ),
        ],
        traitPools: system.traitPools,
      );
      final state = bootstrapInitialActors(initial);
      final actors = state['actors'] as Map<String, dynamic>;
      final hero = actors['hero'] as Map<String, dynamic>;
      final heroState = hero['state'] as Map<String, dynamic>;
      // 模板默认值生效。
      expect(heroState['hp'], 100);
      expect(heroState['dex'], 10);
      // 实例覆盖生效。
      expect(heroState['str'], 15);
      expect(heroState['ac'], 14);
      expect(heroState['current_situation'], '潜入秘境');
    });
  });

  group('validateActorStatePatches', () {
    test('validates and compiles patches', () {
      final system = defaultActorStateSystem();
      final patches = [
        const ActorStatePatch(
          actorId: 'hero',
          actorName: '勇者',
          templateId: 'protagonist',
          state: {'hp': 80, 'mp': 50, 'gold': 100},
          reason: 'initial state',
          sourceTurnId: 'turn_1',
        ),
      ];
      final result = validateActorStatePatches(system, patches, 'turn_1');
      expect(result.appliedActors, ['hero']);
      expect(result.createdActors, ['hero']);
      expect(result.ops.length, 3); // hp, mp, gold
    });

    test('skips invalid template', () {
      final system = defaultActorStateSystem();
      final patches = [
        const ActorStatePatch(
          actorId: 'hero',
          templateId: 'nonexistent',
          state: {'hp': 80},
        ),
      ];
      final result = validateActorStatePatches(system, patches, 'turn_1');
      expect(result.isEmpty, isTrue);
    });

    test('skips invalid field names', () {
      final system = defaultActorStateSystem();
      final patches = [
        const ActorStatePatch(
          actorId: 'hero',
          templateId: 'protagonist',
          state: {'nonexistent_field': 123},
        ),
      ];
      final result = validateActorStatePatches(system, patches, 'turn_1');
      expect(result.ops, isEmpty);
    });
  });

  group('applyActorStateOps', () {
    test('applies set operations', () {
      final state = <String, dynamic>{};
      final ops = [
        const ActorStateOp(
          op: ActorStateOpType.set,
          actorId: 'hero',
          fieldId: 'hp',
          value: 80,
        ),
        const ActorStateOp(
          op: ActorStateOpType.set,
          actorId: 'hero',
          fieldId: 'mp',
          value: 50,
        ),
      ];
      final result = applyActorStateOps(state, ops);
      final actors = result['actors'] as Map<String, dynamic>;
      final hero = actors['hero'] as Map<String, dynamic>;
      final heroState = hero['state'] as Map<String, dynamic>;
      expect(heroState['hp'], 80);
      expect(heroState['mp'], 50);
    });

    test('add operation increments number', () {
      final state = {
        'actors': {
          'hero': {
            'state': {'hp': 80}
          }
        }
      };
      final ops = [
        const ActorStateOp(
          op: ActorStateOpType.add,
          actorId: 'hero',
          fieldId: 'hp',
          value: 10,
        ),
      ];
      final result = applyActorStateOps(state, ops);
      final actors = result['actors'] as Map<String, dynamic>;
      final hero = actors['hero'] as Map<String, dynamic>;
      final heroState = hero['state'] as Map<String, dynamic>;
      expect(heroState['hp'], 90.0);
    });

    test('remove operation deletes field', () {
      final state = {
        'actors': {
          'hero': {
            'state': {'hp': 80, 'mp': 50}
          }
        }
      };
      final ops = [
        const ActorStateOp(
          op: ActorStateOpType.remove,
          actorId: 'hero',
          fieldId: 'mp',
        ),
      ];
      final result = applyActorStateOps(state, ops);
      final actors = result['actors'] as Map<String, dynamic>;
      final hero = actors['hero'] as Map<String, dynamic>;
      final heroState = hero['state'] as Map<String, dynamic>;
      expect(heroState.containsKey('mp'), isFalse);
      expect(heroState['hp'], 80);
    });
  });

  group('parseTurnStateUpdates', () {
    test('parses valid JSON array', () {
      final raw = [
        {'op': 'set', 'path': 'actors.hero.state.hp', 'value': 75, 'reason': 'damage'},
        {'op': 'delta', 'path': 'actors.hero.state.gold', 'value': 50, 'reason': 'reward'},
      ];
      final updates = parseTurnStateUpdates(raw);
      expect(updates.length, 2);
      expect(updates[0].op, 'set');
      expect(updates[0].value, 75);
      expect(updates[1].op, 'delta');
    });

    test('returns empty for invalid input', () {
      expect(parseTurnStateUpdates(null), isEmpty);
      expect(parseTurnStateUpdates('not a list'), isEmpty);
      expect(parseTurnStateUpdates([]), isEmpty);
    });
  });

  group('buildActorStateContext', () {
    test('generates context string for LLM prompt', () {
      final system = defaultActorStateSystem();
      final state = {
        'actors': {
          'hero': {
            'name': '勇者',
            'template_id': 'protagonist',
            'state': {'hp': 80, 'mp': 50, 'level': 5, 'gold': 100, 'status': '正常'}
          }
        }
      };
      final ctx = buildActorStateContext(system, state);
      expect(ctx, contains('Actor State'));
      expect(ctx, contains('勇者'));
      expect(ctx, contains('hp'));
      expect(ctx, contains('80'));
    });

    test('returns empty for empty system', () {
      expect(buildActorStateContext(const StoryDirectorActorStateSystem(), null), isEmpty);
    });
  });

  group('drawTraitsFromPool', () {
    const pool = ActorTraitPool(
      id: 'test_pool',
      name: '测试池',
      traits: const [
        ActorTraitDefinition(id: 'a', name: 'A', weight: 1.0),
        ActorTraitDefinition(id: 'b', name: 'B', weight: 3.0),
        ActorTraitDefinition(id: 'c', name: 'C', weight: 0.0), // 零权重
      ],
    );

    test('draws exact count when available', () {
      final drawn = drawTraitsFromPool(pool, 2, rng: Random(42));
      expect(drawn.length, 2);
      expect(drawn.map((t) => t.traitId).toSet().length, 2); // 不重复
    });

    test('clamps drawCount to available traits', () {
      final drawn = drawTraitsFromPool(pool, 10, rng: Random(42));
      expect(drawn.length, 3); // 池里只有 3 个
    });

    test('returns empty for empty pool', () {
      const emptyPool = ActorTraitPool(id: 'empty', name: '空');
      expect(drawTraitsFromPool(emptyPool, 3), isEmpty);
    });

    test('returns empty for zero drawCount', () {
      expect(drawTraitsFromPool(pool, 0), isEmpty);
    });

    test('weighted random favors higher weight', () {
      // b 权重 3.0，a 权重 1.0，c 权重 0.0
      // 跑 1000 次，b 应该被抽中次数明显多于 a
      var bCount = 0;
      var aCount = 0;
      for (var i = 0; i < 1000; i++) {
        final drawn = drawTraitsFromPool(pool, 1, rng: Random(i));
        if (drawn.first.traitId == 'b') bCount++;
        if (drawn.first.traitId == 'a') aCount++;
      }
      expect(bCount, greaterThan(aCount * 2)); // b 至少是 a 的 2 倍
    });

    test('zero weight traits never drawn when others have weight', () {
      for (var i = 0; i < 100; i++) {
        final drawn = drawTraitsFromPool(pool, 1, rng: Random(i));
        expect(drawn.first.traitId, isNot('c')); // c 权重 0，永不被抽中
      }
    });

    test('instance carries source metadata', () {
      final drawn = drawTraitsFromPool(
        pool, 1,
        rng: Random(42),
        sourceKind: 'initial',
        sourceId: 'hero',
        sourceTurnId: 'turn_1',
      );
      expect(drawn.first.sourceKind, 'initial');
      expect(drawn.first.sourceId, 'hero');
      expect(drawn.first.sourceTurnId, 'turn_1');
      expect(drawn.first.poolId, 'test_pool');
    });
  });

  group('bootstrapInitialActors', () {
    const system = StoryDirectorActorStateSystem(
      templates: [
        ActorStateTemplate(
          id: 'hero',
          name: '主角',
          fields: const [
            ActorStateField(
              name: 'hp',
              type: ActorStateFieldType.number,
              defaultValue: 100,
              min: 0,
              max: 100,
            ),
            ActorStateField(
              name: 'level',
              type: ActorStateFieldType.number,
              defaultValue: 1,
            ),
          ],
          traitRules: const [
            ActorTraitRule(poolId: 'personality', drawCount: 1),
          ],
        ),
      ],
      initialActors: [
        ActorStateInitialActor(
          id: 'protagonist',
          name: '勇者',
          templateId: 'hero',
          role: 'main',
          state: {'level': 5}, // 覆盖 default
        ),
      ],
      traitPools: [
        ActorTraitPool(
          id: 'personality',
          name: '性格',
          traits: const [
            ActorTraitDefinition(id: 'brave', name: '勇敢'),
            ActorTraitDefinition(id: 'cautious', name: '谨慎'),
          ],
        ),
      ],
    );

    test('generates actors from templates with defaults', () {
      final state = bootstrapInitialActors(system, rng: Random(42));
      final actors = state['actors'] as Map<String, dynamic>;
      final hero = actors['protagonist'] as Map<String, dynamic>;

      expect(hero['name'], '勇者');
      expect(hero['template_id'], 'hero');
      expect(hero['role'], 'main');

      final heroState = hero['state'] as Map<String, dynamic>;
      expect(heroState['hp'], 100.0); // template default
      expect(heroState['level'], 5); // instance override
    });

    test('draws traits from pools per template rules', () {
      final state = bootstrapInitialActors(system, rng: Random(42));
      final actors = state['actors'] as Map<String, dynamic>;
      final hero = actors['protagonist'] as Map<String, dynamic>;

      final traits = hero['traits'] as List<dynamic>;
      expect(traits.length, 1); // drawCount: 1
      final trait = traits.first as Map<String, dynamic>;
      expect(trait['pool_id'], 'personality');
      expect(trait['source_kind'], 'initial');
    });

    test('returns empty for empty system', () {
      expect(bootstrapInitialActors(const StoryDirectorActorStateSystem()), isEmpty);
    });

    test('skips initial actors with unknown template', () {
      const badSystem = StoryDirectorActorStateSystem(
        templates: const [],
        initialActors: [
          ActorStateInitialActor(id: 'x', templateId: 'nonexistent'),
        ],
      );
      final state = bootstrapInitialActors(badSystem);
      expect((state['actors'] as Map).isEmpty, true);
    });

    test('normalizes field values via template', () {
      const clampSystem = StoryDirectorActorStateSystem(
        templates: [
          ActorStateTemplate(
            id: 't',
            fields: const [
              ActorStateField(
                name: 'hp',
                type: ActorStateFieldType.number,
                defaultValue: 50,
                min: 0,
                max: 100,
              ),
            ],
          ),
        ],
        initialActors: [
          ActorStateInitialActor(
            id: 'a',
            templateId: 't',
            state: {'hp': 999}, // 超过 max
          ),
        ],
      );
      final state = bootstrapInitialActors(clampSystem, rng: Random(0));
      final actors = state['actors'] as Map<String, dynamic>;
      final actor = actors['a'] as Map<String, dynamic>;
      final actorState = actor['state'] as Map<String, dynamic>;
      expect(actorState['hp'], 100.0); // 被 clamp 到 max
    });
  });

  group('bootstrapActorsFromMembers（F1：默认系统成员卡派生）', () {
    test('默认系统：每成员一张 npc actor（name 预填）+ story_context 锚点', () {
      final state =
          bootstrapActorsFromMembers(defaultActorStateSystem(), {
        'c1': {'name': '艾拉'},
        'c2': {'name': '库恩'},
      }, rng: Random(42));
      final actors = state['actors'] as Map<String, dynamic>;

      expect(actors.keys, containsAll(['c1', 'c2', 'story_context']));
      final c1 = actors['c1'] as Map<String, dynamic>;
      expect(c1['name'], '艾拉');
      expect(c1['template_id'], 'npc');
      final c1State = c1['state'] as Map<String, dynamic>;
      expect(c1State['name'], '艾拉'); // 卡名预填进模板字段
      expect(c1State['hp'], 50); // npc 模板默认值
      expect(c1State['affinity'], 0);

      final sc = actors['story_context'] as Map<String, dynamic>;
      expect(sc['template_id'], 'story_context');
      final scState = sc['state'] as Map<String, dynamic>;
      expect(scState['location'], ''); // 时空锚点默认空
    });

    test('空成员卡：只派生 story_context 锚点', () {
      final state = bootstrapActorsFromMembers(
        defaultActorStateSystem(),
        const {},
        rng: Random(42),
      );
      final actors = state['actors'] as Map<String, dynamic>;
      expect(actors.keys, ['story_context']);
    });

    test('空系统返回空', () {
      expect(
        bootstrapActorsFromMembers(
          const StoryDirectorActorStateSystem(),
          const {'c1': {'name': 'x'}},
        ),
        isEmpty,
      );
    });

    test('无 npc 模板的自定义系统：回退 initial_actors 路径', () {
      const system = StoryDirectorActorStateSystem(
        templates: [
          ActorStateTemplate(
            id: 'hero',
            fields: [
              ActorStateField(
                name: 'hp',
                type: ActorStateFieldType.number,
                defaultValue: 100,
              ),
            ],
          ),
        ],
        initialActors: [
          ActorStateInitialActor(id: 'protagonist', templateId: 'hero'),
        ],
      );
      final state = bootstrapActorsFromMembers(
        system,
        const {'c1': {'name': '艾拉'}},
      );
      final actors = state['actors'] as Map<String, dynamic>;
      expect(actors.keys, ['protagonist']);
      expect((actors['protagonist'] as Map)['template_id'], 'hero');
    });
  });
}