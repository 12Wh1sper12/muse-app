// schema v11（游戏引擎配置「配置与运行时分离」）核心语义测试。
//
// 覆盖：
// 1. game_engine_structure 纯函数（split/normalize/merge/decode/parse）
// 2. game_engine_store 读写边界（写运行时不碰配置、写配置不碰运行时）
// 3. Bug A 回归：F4-init bootstrap 不抹 directorAgentEnabled/reviewer
// 4. Bug B 回归：故事线快照保存/恢复 runtime.director
// 5. 小说级共享语义：无覆盖跟随小说 / 有覆盖保持 / 重置后重新跟随
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/story_line.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'support/session_isolation_fixture.dart';

void main() {
  // ──────────────────────────────────────────────────────────────────────
  // 纯函数
  // ──────────────────────────────────────────────────────────────────────
  group('game_engine_structure 纯函数', () {
    final legacyBlob = <String, dynamic>{
      'actor_state_enabled': true,
      'actor_state_system': {
        'templates': [
          {
            'id': 'hero',
            'name': '主角',
            'fields': [
              {'name': 'hp', 'id': 'hp', 'type': 'number'}
            ]
          }
        ],
        'initial_actors': [],
        'trait_pools': [],
      },
      'actor_state': {
        'actors': {
          'hero': {
            'state': {'hp': 100}
          }
        }
      },
      'director_agent_enabled': true,
      'reviewer': {'mode': 'llm'},
      'choices_enabled': true,
      'director': {
        'enabled': true,
        'director_content': '导演指令',
        'review_interval': 4,
        'content_rules': ['规则1'],
        'plan_status': 'running',
        'turns_since_review': 3,
        'director_plan': '秘密计划',
        'agent_brief': '简报',
        'events': [
          {'id': 'e1', 'name': '事件', 'enabled': true, 'status': 'active'},
          {'id': 'e2', 'name': '事件2', 'enabled': false, 'status': 'available'},
        ],
      },
    };

    test('splitLegacyGameEngineBlob：旧 blob 拆 overrides + runtime（D4 语义）', () {
      final structure = splitLegacyGameEngineBlob(legacyBlob);
      final overrides = structure['config_overrides'] as Map<String, dynamic>;
      final runtime = structure['runtime']['director'] as Map<String, dynamic>;

      // overrides：纯用户配置（运行时字段/事件 status/actor_state 均剥离）
      expect(overrides['actor_state_enabled'], true);
      expect(overrides['director_agent_enabled'], true);
      expect(overrides['reviewer'], {'mode': 'llm'});
      expect(overrides.containsKey('actor_state'), false);
      final d = overrides['director'] as Map<String, dynamic>;
      expect(d['enabled'], true);
      expect(d['director_content'], '导演指令');
      expect(d['content_rules'], ['规则1']);
      expect(d.containsKey('plan_status'), false);
      expect(d.containsKey('turns_since_review'), false);
      expect(d.containsKey('director_plan'), false);
      final events = d['events'] as List;
      expect(events.length, 2);
      expect(events.first['status'], isNull); // status 已剥
      expect(events.first['enabled'], true); // 定义字段保留

      // runtime：运行时字段 + event_status（available 的不记录）
      expect(runtime['plan_status'], 'running');
      expect(runtime['turns_since_review'], 3);
      expect(runtime['director_plan'], '秘密计划');
      expect(runtime['agent_brief'], '简报');
      expect(runtime['event_status'], {'e1': 'active'});
    });

    test('normalizeGameEngineConfig：幂等（normalize 两次结果一致）', () {
      final once = normalizeGameEngineConfig(legacyBlob);
      final twice = normalizeGameEngineConfig(once);
      expect(jsonEncode(twice), jsonEncode(once));
    });

    // 剧场模式 A5：director_mode 是用户配置键——保留在 config 层，
    // 不进 runtime（与 plan_status/turns_since_review 等运行时键区分）。
    test('normalizeGameEngineConfig：director_mode 属用户键被保留', () {
      final blob = <String, dynamic>{
        'director': {
          'enabled': true,
          'director_mode': 'theater',
          'director_plan': '秘密计划', // 运行时键，normalize 剥除
        },
      };
      final normalized = normalizeGameEngineConfig(blob);
      final d = normalized['director'] as Map<String, dynamic>;
      expect(d['director_mode'], 'theater');
      expect(d.containsKey('director_plan'), isFalse);

      // splitLegacy：director_mode 走纯用户侧，runtime 不含。
      final structure = splitLegacyGameEngineBlob(blob);
      final overrides = (structure['config_overrides']
          as Map<String, dynamic>)['director'] as Map<String, dynamic>;
      expect(overrides['director_mode'], 'theater');
      final runtime = structure['runtime']['director'] as Map<String, dynamic>;
      expect(runtime.containsKey('director_mode'), isFalse);
      expect(runtime.containsKey('director_plan'), isTrue);
    });

    test('mergeGameEngineConfig：director_mode 随 director 子键覆盖', () {
      final novel = <String, dynamic>{
        'director': {'enabled': true, 'director_mode': 'theater'},
      };
      final overrides = <String, dynamic>{
        'director': {'director_mode': 'omniscient'},
      };
      final merged = mergeGameEngineConfig(novel, overrides);
      expect((merged['director'] as Map<String, dynamic>)['director_mode'],
          'omniscient');
    });

    test('mergeGameEngineConfig：director 深合并、events 整组替换', () {
      final novel = <String, dynamic>{
        'choices_enabled': true,
        'director': {
          'enabled': true,
          'director_content': '小说指令',
          'review_interval': 4,
          'events': [
            {'id': 'e1'},
            {'id': 'e2'},
          ],
        },
      };
      final overrides = <String, dynamic>{
        'director': {
          'review_interval': 6,
          'events': [
            {'id': 'e2', 'enabled': false}
          ],
        },
      };
      final merged = mergeGameEngineConfig(novel, overrides);
      expect(merged['choices_enabled'], true); // 未覆盖键保留
      final d = merged['director'] as Map<String, dynamic>;
      expect(d['enabled'], true); // 未覆盖子键保留
      expect(d['director_content'], '小说指令');
      expect(d['review_interval'], 6); // 覆盖生效
      expect((d['events'] as List).length, 1); // events 整组替换
      expect((d['events'] as List).first['id'], 'e2');
    });

    test('decodeGameEngineColumn：null/空/非法 → 空结构', () {
      expect(decodeGameEngineColumn(null)['config_overrides'], isEmpty);
      expect(decodeGameEngineColumn('')['runtime'], isEmpty);
      expect(decodeGameEngineColumn('not json')['config_overrides'], isEmpty);
      expect(decodeGameEngineColumn('[1,2]')['runtime'], isEmpty);
    });

    test('decodeGameEngineColumn：旧结构兜底升级（视为全量 overrides）', () {
      final structure = decodeGameEngineColumn(jsonEncode(legacyBlob));
      final overrides = structure['config_overrides'] as Map<String, dynamic>;
      expect(overrides['director_agent_enabled'], true);
      expect((overrides['director'] as Map).containsKey('plan_status'), false);
      expect(
          (structure['runtime']['director'] as Map)['plan_status'], 'running');
    });

    test('parseDirectorRuntimeJson：v11 快照原样 / 历史快照提取运行时', () {
      // v11 快照（runtime.director 形状）
      final v11 = parseDirectorRuntimeJson(
          '{"plan_status":"ready","event_status":{"e1":"active"}}');
      expect(v11['plan_status'], 'ready');
      expect(v11['event_status'], {'e1': 'active'});
      // 历史快照（旧 director 列 / 旧 blob director 子键）→ 提取运行时字段
      final legacy = parseDirectorRuntimeJson(jsonEncode({
        'enabled': true,
        'plan_status': 'running',
        'turns_since_review': 2,
        'events': [
          {'id': 'e1', 'status': 'planted'}
        ],
      }));
      expect(legacy['plan_status'], 'running');
      expect(legacy['turns_since_review'], 2);
      expect(legacy['event_status'], {'e1': 'planted'});
      // 空
      expect(parseDirectorRuntimeJson(null), isEmpty);
      expect(parseDirectorRuntimeJson('bad json'), isEmpty);
    });
  });

  // ──────────────────────────────────────────────────────────────────────
  // store 读写边界（内存库）
  // ──────────────────────────────────────────────────────────────────────
  group('game_engine_store 读写边界', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    Future<String> insertSession({String? novelId, String? column}) async {
      const id = 's_store';
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: id,
            mode: const Value('single'),
            memberIds: const Value('["c1"]'),
            novelId: Value(novelId),
            gameEngineConfig: Value(column),
          ));
      return id;
    }

    Future<dynamic> rawColumn(String sid) async =>
        (await (db.select(db.conversations)..where((t) => t.id.equals(sid)))
                .getSingle())
            .gameEngineConfig;

    test('writeDirectorRuntime 不碰 config_overrides（Bug A 结构性根治）', () async {
      final sid = await insertSession(
          column: jsonEncode({
        'config_overrides': {
          'director_agent_enabled': true,
          'reviewer': {'mode': 'llm'},
        },
        'runtime': <String, dynamic>{},
      }));
      await writeDirectorRuntime(
          db, sid, const DirectorConfig(enabled: true, turnsSinceReview: 5));
      final structure = decodeGameEngineColumn(await rawColumn(sid));
      final overrides = structure['config_overrides'] as Map;
      expect(overrides['director_agent_enabled'], true); // 配置原样
      expect(overrides['reviewer'], {'mode': 'llm'});
      final runtime = structure['runtime']['director'] as Map;
      expect(runtime['turns_since_review'], 5);
      expect(runtime['plan_status'], 'waiting_opening');
    });

    test('writeConfigOverrides 不碰 runtime', () async {
      final sid = await insertSession(
          column: jsonEncode({
        'config_overrides': <String, dynamic>{},
        'runtime': {
          'director': {'plan_status': 'running', 'turns_since_review': 3}
        },
      }));
      await writeConfigOverrides(db, sid, {
        'choices_enabled': true,
        'director': {'enabled': true},
      });
      final structure = decodeGameEngineColumn(await rawColumn(sid));
      final overrides = structure['config_overrides'] as Map;
      expect(overrides['choices_enabled'], true);
      expect((overrides['director'] as Map)['enabled'], true);
      final runtime = structure['runtime']['director'] as Map;
      expect(runtime['plan_status'], 'running'); // runtime 原样
      expect(runtime['turns_since_review'], 3);
    });

    test('writeActorState 只写 actor_state 列', () async {
      final column = jsonEncode({
        'config_overrides': {'choices_enabled': true},
        'runtime': <String, dynamic>{},
      });
      final sid = await insertSession(column: column);
      await writeActorState(db, sid, {
        'actors': {
          'hero': {'hp': 80}
        }
      });
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals(sid)))
          .getSingle();
      expect(row.actorState, contains('hero'));
      expect(row.gameEngineConfig, column); // 列原文一字未动
    });

    test('loadGameEngineView：novel + overrides + runtime + actor_state 组装',
        () async {
      // 小说级配置（故意混入运行时字段，验证底座规范化剥除）
      await db.into(db.scenarios).insert(ScenariosCompanion.insert(
            id: 'nv1',
            name: '小说',
            data: Value(jsonEncode({
              'gameEngineConfig': {
                'choices_enabled': true,
                'director': {
                  'enabled': true,
                  'plan_status': 'running', // 应被 normalize 剥掉
                  'events': [
                    {'id': 'e1', 'status': 'active'} // status 应被剥掉
                  ],
                },
              },
            })),
          ));
      const sid = 's_view';
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: sid,
            mode: const Value('single'),
            memberIds: const Value('["c1"]'),
            novelId: const Value('nv1'),
            gameEngineConfig: Value(jsonEncode({
              'config_overrides': {
                'director': {'director_content': '会话指令'}
              },
              'runtime': {
                'director': {'plan_status': 'ready', 'turns_since_review': 2}
              },
            })),
            actorState: const Value('{"actors":{"hero":{}}}'),
          ));
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals(sid)))
          .getSingle();
      final view = await loadGameEngineView(db, row);

      expect(view['choices_enabled'], true); // novel 底座
      final d = view['director'] as Map<String, dynamic>;
      expect(d['enabled'], true); // novel
      expect(d['director_content'], '会话指令'); // overrides 覆盖
      expect(d['plan_status'], 'ready'); // runtime 注入（盖过 novel 的污染值）
      expect(d['turns_since_review'], 2); // runtime
      final e1 = (d['events'] as List).first as Map;
      expect(
          e1['status'], 'available'); // novel 污染的 status 被剥，无 runtime 记录 → 默认
      expect(view['actor_state'], {
        'actors': {'hero': {}}
      }); // 列注入
    });

    test('附录-9：novelConfigOverride 生效（跳过 scenarios 查询）', () async {
      // scenarios 里的底座是 A（choices_enabled: true）；
      // override 传 B（choices_enabled: false）——view 必须反映 B，
      // 证明走了 override 而非查库。
      await db.into(db.scenarios).insert(ScenariosCompanion.insert(
            id: 'nvA',
            name: '小说',
            data: Value(jsonEncode({
              'gameEngineConfig': {'choices_enabled': true},
            })),
          ));
      const sid = 's_override';
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: sid,
            memberIds: const Value('["c1"]'),
            novelId: const Value('nvA'),
          ));
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals(sid)))
          .getSingle();
      final view = await loadGameEngineView(db, row,
          novelConfigOverride: const {'choices_enabled': false});
      expect(view['choices_enabled'], false); // override，非库里的 true
    });
  });

  // ──────────────────────────────────────────────────────────────────────
  // 集成语义：Bug A/B 回归 + 小说级共享（真实路径）
  // ──────────────────────────────────────────────────────────────────────
  group('v11 集成语义', () {
    late AppDatabase db;
    late ApiClient api;

    setUp(() async {
      // 经 initForTesting 初始化单例（避免 Engine.instance 懒加载
      // 创建第二个默认 AppDatabase 实例，drift 双实例警告）
      Engine.reset();
      final engine = await Engine.initForTesting();
      db = engine.db;
      api = legacyChatApi(Engine.instance.db);
      for (final id in ['c1', 'c2']) {
        await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
            id: id, name: id, data: Value(jsonEncode({'name': id}))));
      }
    });

    tearDown(() async {
      Engine.reset();
      await db.close();
    });

    test('F4-init bootstrap 不抹 directorAgentEnabled/reviewer（Bug A 回归）',
        () async {
      final conv =
          await api.createSession(mode: 'single', memberIds: const ['c1']);
      await api.updateGameEngineConfig(conv.id, {
        'actor_state_enabled': true,
        'director_agent_enabled': true,
        'reviewer': {'mode': 'llm'},
      });
      // 跑一轮（mock）：F4-init 会 bootstrap 初始 actor 状态
      await handleUser(
        db,
        sessionId: conv.id,
        content: '你好',
        cards: {
          'c1': {'name': '测试角色', 'description': ''}
        },
        defaultProvider: 'mock',
      );
      // 配置原样（旧实现整块写回 blob 会抹掉这两个字段）
      final cfg = await api.getGameEngineConfig(conv.id);
      expect(cfg['director_agent_enabled'], true);
      expect((cfg['reviewer'] as Map)['mode'], 'llm');
      // actor_state 列已 bootstrap
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals(conv.id)))
          .getSingle();
      expect(row.actorState, contains('actors'));
    });

    test('T2-13（P1-2）：多发言人同轮导演 cadence 不互相覆盖', () async {
      final conv = await api.createSession(
          mode: 'group', memberIds: const ['c1', 'c2'], speakerStrategy: 'all');
      await api.updateGameEngineConfig(conv.id, {
        'director': {'enabled': true},
      });
      // 单轮两发言人（mock）：每个角色 turn cadence +1。
      // 旧实现循环外共享开场快照：B 基于旧底子写回、覆盖 A 的 +1 → 终值 1；
      // 修复后 B 的 turn 前重读 DB 视图 → 终值 2。
      final results = await handleUser(
        db,
        sessionId: conv.id,
        content: '大家好',
        cards: {
          'c1': {'name': '角色一'},
          'c2': {'name': '角色二'},
        },
        defaultProvider: 'mock',
      );
      expect(results, hasLength(2));
      final runtimeJson = await currentRuntimeDirectorJson(db, conv.id);
      expect(runtimeJson, isNotNull);
      final runtime = jsonDecode(runtimeJson!) as Map<String, dynamic>;
      expect(runtime['turns_since_review'], 2);
    });

    test('故事线快照保存/恢复 runtime.director（Bug B 回归）', () async {
      final conv =
          await api.createSession(mode: 'single', memberIds: const ['c1']);
      await writeDirectorRuntime(
          db,
          conv.id,
          const DirectorConfig(
            enabled: true,
            planStatus: 'running',
            directorPlan: '秘密计划',
          ));
      // 建分支并切换（应把 main 的导演运行时存进快照）
      final branchId = await api.createStoryLineInSession(conv.id, '分支A');
      await api.switchStoryLineInSession(conv.id, branchId);

      final state = await api.getStoryLineState(conv.id);
      final snap = getStoryLineSnapshot(state, 'main');
      expect(snap.directorJson, contains('running')); // 旧实现读废弃列，存的是空值
      expect(snap.directorJson, contains('秘密计划'));

      // 切回 main：runtime.director 恢复
      await api.switchStoryLineInSession(conv.id, 'main');
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals(conv.id)))
          .getSingle();
      final structure = decodeGameEngineColumn(row.gameEngineConfig);
      final runtime = structure['runtime']['director'] as Map;
      expect(runtime['plan_status'], 'running');
      expect(runtime['director_plan'], '秘密计划');
    });

    test('小说级配置变更：无覆盖会话跟随，有覆盖会话保持', () async {
      // 小说 + 私有卡
      final novelId = await api.createNovel(
        name: '测试小说',
        data: {'mode': 'single', 'speakerStrategy': 'manual'},
      );
      await api.createCard({'name': '主角'}, novelId: novelId);
      await api.updateNovelGameEngineConfig(novelId, {'choices_enabled': true});
      final session = await api.createSessionFromNovel(novelId);

      // 无覆盖：会话跟随小说
      var cfg = await api.getGameEngineConfig(session.sessionId);
      expect(cfg['choices_enabled'], true);

      // 改小说配置 → 会话即时跟随（旧实现是创建时克隆，不跟随）
      await api
          .updateNovelGameEngineConfig(novelId, {'choices_enabled': false});
      cfg = await api.getGameEngineConfig(session.sessionId);
      expect(cfg['choices_enabled'], false);

      // 会话覆盖后 → 保持覆盖，不再跟随
      await api
          .updateGameEngineConfig(session.sessionId, {'choices_enabled': true});
      await api
          .updateNovelGameEngineConfig(novelId, {'choices_enabled': false});
      cfg = await api.getGameEngineConfig(session.sessionId);
      expect(cfg['choices_enabled'], true);

      // 重置 → 重新跟随小说
      await api.resetGameEngineConfigOverride(session.sessionId);
      cfg = await api.getGameEngineConfig(session.sessionId);
      expect(cfg['choices_enabled'], false);
    });
  });
}
