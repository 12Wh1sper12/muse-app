import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/chat/game_engine_structure.dart';

void main() {
  group('DirectorRunPolicy', () {
    test('normalize defaults empty mode to on_demand', () {
      final policy = DirectorRunPolicy.normalize(
        const DirectorRunPolicy(mode: DirectorRunMode.onDemand),
      );
      expect(policy.mode, DirectorRunMode.onDemand);
    });

    test('interval mode clamps negative turns', () {
      final policy = DirectorRunPolicy.normalize(
        const DirectorRunPolicy(
            mode: DirectorRunMode.interval, intervalTurns: -1),
      );
      expect(policy.intervalTurns, defaultDirectorIntervalTurns);
    });

    test('toJson/fromJson round-trip', () {
      const policy = DirectorRunPolicy(
        mode: DirectorRunMode.interval,
        intervalTurns: 5,
      );
      final json = policy.toJson();
      final restored = DirectorRunPolicy.fromJson(json);
      expect(restored.mode, DirectorRunMode.interval);
      expect(restored.intervalTurns, 5);
    });
  });

  group('shouldDirectorRun', () {
    test('manual mode never runs', () {
      expect(
        shouldDirectorRun(
          policy: const DirectorRunPolicy(mode: DirectorRunMode.manual),
          committedTurns: 10,
        ),
        isFalse,
      );
    });

    test('onDemand runs on material update', () {
      expect(
        shouldDirectorRun(
          policy: const DirectorRunPolicy(mode: DirectorRunMode.onDemand),
          committedTurns: 5,
          materialUpdate: true,
        ),
        isTrue,
      );
    });

    test('onDemand runs on waiting_opening', () {
      expect(
        shouldDirectorRun(
          policy: const DirectorRunPolicy(mode: DirectorRunMode.onDemand),
          committedTurns: 1,
          planStatus: 'waiting_opening',
        ),
        isTrue,
      );
    });

    test('interval runs every N turns', () {
      const policy = DirectorRunPolicy(
        mode: DirectorRunMode.interval,
        intervalTurns: 3,
      );
      expect(shouldDirectorRun(policy: policy, committedTurns: 3), isTrue);
      expect(shouldDirectorRun(policy: policy, committedTurns: 6), isTrue);
      expect(shouldDirectorRun(policy: policy, committedTurns: 4), isFalse);
      expect(shouldDirectorRun(policy: policy, committedTurns: 0), isFalse);
    });
  });

  group('DirectorEvent', () {
    test('toJson/fromJson round-trip', () {
      const event = DirectorEvent(
        id: 'test_event',
        name: '测试事件',
        category: '测试',
        status: DirectorEventStatus.active,
        summary: '测试摘要',
        intensity: 'high',
        requiredForeshadowing: ['clue_1'],
        compatibleGenres: ['fantasy'],
      );
      final json = event.toJson();
      final restored = DirectorEvent.fromJson(json);
      expect(restored.id, 'test_event');
      expect(restored.name, '测试事件');
      expect(restored.status, DirectorEventStatus.active);
      expect(restored.intensity, 'high');
      expect(restored.requiredForeshadowing, ['clue_1']);
      expect(restored.compatibleGenres, ['fantasy']);
    });
  });

  group('DirectorConfig', () {
    test('toJson/fromJson round-trip', () {
      final config = DirectorConfig(
        enabled: true,
        runPolicy: const DirectorRunPolicy(
          mode: DirectorRunMode.interval,
          intervalTurns: 4,
        ),
        events: defaultDirectorEventTemplates().take(3).toList(),
        directorContent: '测试导演指令',
        planStatus: 'running',
        planSummary: '主角准备进入秘境...',
      );
      final json = config.toJson();
      final restored = DirectorConfig.fromJson(json);
      expect(restored.enabled, isTrue);
      expect(restored.runPolicy.mode, DirectorRunMode.interval);
      expect(restored.events.length, 3);
      expect(restored.directorContent, '测试导演指令');
      expect(restored.planStatus, 'running');
    });

    test('copyWith partial update', () {
      const config = DirectorConfig(enabled: false);
      final updated = config.copyWith(
        enabled: true,
        planStatus: 'running',
      );
      expect(updated.enabled, isTrue);
      expect(updated.planStatus, 'running');
      expect(updated.runPolicy.mode, DirectorRunMode.onDemand); // unchanged
    });

    // 剧场模式 A5：导演全知/不知情会话级开关
    test('director_mode：缺省全知不落键，剧场模式往返', () {
      const omni = DirectorConfig(enabled: true);
      // 「缺省键不产生」：全知是缺省，toJson 不写键。
      expect(omni.toJson().containsKey('director_mode'), isFalse);
      expect(DirectorConfig.fromJson(omni.toJson()).isTheaterMode, isFalse);

      const theater = DirectorConfig(
        enabled: true,
        knowledgeMode: DirectorKnowledgeMode.theater,
      );
      final json = theater.toJson();
      expect(json['director_mode'], 'theater');
      final restored = DirectorConfig.fromJson(json);
      expect(restored.isTheaterMode, isTrue);
      expect(restored.knowledgeMode, DirectorKnowledgeMode.theater);
    });

    test('director_mode：旧数据无键缺省全知（向后兼容）', () {
      final restored = DirectorConfig.fromJson({'enabled': true});
      expect(restored.knowledgeMode, DirectorKnowledgeMode.omniscient);
    });

    test('parseDirectorKnowledgeMode：未知值回落全知', () {
      expect(parseDirectorKnowledgeMode(null), DirectorKnowledgeMode.omniscient);
      expect(parseDirectorKnowledgeMode('nonsense'),
          DirectorKnowledgeMode.omniscient);
      expect(parseDirectorKnowledgeMode('theater'), DirectorKnowledgeMode.theater);
    });
  });

  group('defaultDirectorEventTemplates', () {
    test('has 22 events', () {
      expect(defaultDirectorEventTemplates().length, 22);
    });

    test('all events have unique IDs', () {
      final events = defaultDirectorEventTemplates();
      final ids = events.map((e) => e.id).toSet();
      expect(ids.length, events.length);
    });

    test('all events have descriptionMarkdown', () {
      final events = defaultDirectorEventTemplates();
      for (final e in events) {
        expect(e.descriptionMarkdown.isNotEmpty, true,
            reason: '${e.id} 缺少 descriptionMarkdown');
      }
    });
  });

  group('allDirectorEventTemplates', () {
    test('has 68 events across 7 packs', () {
      expect(allDirectorEventTemplates().length, 68);
    });

    test('all events have unique IDs', () {
      final events = allDirectorEventTemplates();
      final ids = events.map((e) => e.id).toSet();
      expect(ids.length, events.length);
    });

    test('all events have non-empty packId', () {
      final events = allDirectorEventTemplates();
      for (final e in events) {
        expect(e.packId.isNotEmpty, true, reason: '${e.id} 缺少 packId');
      }
    });
  });

  group('buildDirectorPrompt', () {
    test('returns empty when disabled', () {
      expect(buildDirectorPrompt(const DirectorConfig(enabled: false)), isEmpty);
    });

    test('includes director content and events', () {
      const config = DirectorConfig(
        enabled: true,
        directorContent: '这是一个冒险故事',
        planSummary: '主角将面对第一个挑战',
        events: [
          DirectorEvent(
            id: 'conflict',
            name: '正面冲突',
            category: '冲突',
            status: DirectorEventStatus.active,
            summary: '制造对抗',
            publicSummary: '敌人出现',
          ),
          DirectorEvent(
            id: 'romance',
            name: '恋爱推进',
            category: '恋爱',
            status: DirectorEventStatus.available,
            summary: '推动感情线',
            publicSummary: '感情线',
          ),
        ],
      );
      final prompt = buildDirectorPrompt(config);
      expect(prompt, contains('故事导演'));
      expect(prompt, contains('这是一个冒险故事'));
      expect(prompt, contains('正面冲突'));
      expect(prompt, contains('恋爱推进'));
      expect(prompt, contains('进行中的事件'));
      expect(prompt, contains('可用事件卡'));
    });
  });

  group('parseDirectorUpdate', () {
    test('parses director update from content', () {
      const content = '''
一些对话内容...
<director_update>
plan: 主角击败了守卫，但引起了城堡的注意。下一步应探索暗道。
event: conflict advance 守卫被击败，警报升级
event: secret_realm activate 暗道被发现
</director_update>
更多内容...
''';
      final update = parseDirectorUpdate(content);
      expect(update, isNotNull);
      expect(update!.planSummary, contains('主角击败了守卫'));
      expect(update.eventChanges.length, 2);
      expect(update.eventChanges[0].eventId, 'conflict');
      expect(update.eventChanges[0].action, 'advance');
      expect(update.eventChanges[1].eventId, 'secret_realm');
      expect(update.eventChanges[1].action, 'activate');
    });

    test('returns null when no director update tag', () {
      expect(parseDirectorUpdate('普通对话'), isNull);
    });

    test('parses plan and brief separately (information isolation)', () {
      const content = '''
<director_update>
plan: 暗道通向密室，密室中有沉睡的守卫（角色未知）。
brief: 主角站在岔路口，看到两条暗道。
event: conflict advance 警报升级
</director_update>
''';
      final update = parseDirectorUpdate(content);
      expect(update, isNotNull);
      // plan 镜像到 planSummary（向后兼容）。
      expect(update!.planSummary, contains('暗道通向密室'));
      // directorPlan 与 agentBrief 分别填充。
      expect(update.directorPlan, contains('暗道通向密室'));
      expect(update.directorPlan, contains('角色未知'));
      expect(update.agentBrief, contains('主角站在岔路口'));
      expect(update.agentBrief, isNot(contains('密室')));
    });

    test('brief absent leaves agentBrief empty', () {
      const content = '''
<director_update>
plan: 只有私密规划，无可见简报。
</director_update>
''';
      final update = parseDirectorUpdate(content);
      expect(update, isNotNull);
      expect(update!.directorPlan, contains('只有私密规划'));
      expect(update.agentBrief, isEmpty);
    });
  });

  group('applyDirectorUpdate', () {
    test('applies event status changes', () {
      const config = DirectorConfig(
        enabled: true,
        turnsSinceReview: 4, // cadence 到期，允许 activate
        events: [
          DirectorEvent(
            id: 'conflict',
            name: '正面冲突',
            status: DirectorEventStatus.available,
          ),
          DirectorEvent(
            id: 'romance',
            name: '恋爱推进',
            // 初始为 active，演示 advance/resolve 流转。
            status: DirectorEventStatus.active,
          ),
        ],
      );
      const update = DirectorUpdate(
        planSummary: '新计划',
        eventChanges: [
          const DirectorEventChange(
              eventId: 'conflict', action: 'activate', note: '战斗开始'),
          const DirectorEventChange(
              eventId: 'romance', action: 'resolve', note: '感情升温'),
        ],
      );
      final result = applyDirectorUpdate(config, update);
      expect(result.planSummary, '新计划');
      expect(result.planStatus, 'running');

      final conflictEvent =
          result.events.firstWhere((e) => e.id == 'conflict');
      expect(conflictEvent.status, DirectorEventStatus.active);
      expect(conflictEvent.directorInstructionNote, '战斗开始');

      final romanceEvent =
          result.events.firstWhere((e) => e.id == 'romance');
      expect(romanceEvent.status, DirectorEventStatus.resolved);
    });

    test('cadence blocks activate when not due', () {
      const config = DirectorConfig(
        enabled: true,
        turnsSinceReview: 1, // 未到期（reviewInterval 默认 4）
        events: [
          DirectorEvent(
            id: 'conflict',
            name: '正面冲突',
            status: DirectorEventStatus.available,
          ),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          const DirectorEventChange(
              eventId: 'conflict', action: 'activate', note: '战斗'),
        ],
      );
      final result = applyDirectorUpdate(config, update);
      // activate 被拒绝，状态不变
      final event = result.events.first;
      expect(event.status, DirectorEventStatus.available);
    });

    test('cadence resets to 0 after activate when due', () {
      const config = DirectorConfig(
        enabled: true,
        turnsSinceReview: 4, // 到期
        events: [
          DirectorEvent(
            id: 'conflict',
            name: '正面冲突',
            status: DirectorEventStatus.available,
          ),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          const DirectorEventChange(
              eventId: 'conflict', action: 'activate', note: '战斗'),
        ],
      );
      final result = applyDirectorUpdate(config, update);
      expect(result.turnsSinceReview, 0);
      final event = result.events.first;
      expect(event.status, DirectorEventStatus.active);
    });

    test('applies directorPlan and agentBrief separately', () {
      const config = DirectorConfig(enabled: true);
      const update = DirectorUpdate(
        directorPlan: '密室中有沉睡的守卫（角色未知）',
        agentBrief: '主角站在岔路口',
      );
      final result = applyDirectorUpdate(config, update);
      expect(result.directorPlan, contains('沉睡的守卫'));
      expect(result.agentBrief, contains('主角站在岔路口'));
      // planSummary 也镜像更新（向后兼容）。
      expect(result.planSummary, contains('沉睡的守卫'));
    });

    test('preserves existing brief when update omits brief', () {
      const config = DirectorConfig(
        enabled: true,
        agentBrief: '旧简报',
        directorPlan: '旧规划',
      );
      const update = DirectorUpdate(directorPlan: '新规划');
      final result = applyDirectorUpdate(config, update);
      expect(result.directorPlan, '新规划');
      // brief 未提供，保留旧值。
      expect(result.agentBrief, '旧简报');
    });

    // 剧场模式 A5：不知情导演不读也不写私密蓝图
    test('剧场模式忽略 plan 字段，brief/事件照常', () {
      const config = DirectorConfig(
        enabled: true,
        directorPlan: '旧私密蓝图',
        planSummary: '旧摘要',
        agentBrief: '旧简报',
        turnsSinceReview: 4,
        knowledgeMode: DirectorKnowledgeMode.theater,
        events: [
          DirectorEvent(
            id: 'conflict',
            name: '正面冲突',
            status: DirectorEventStatus.available,
          ),
        ],
      );
      const update = DirectorUpdate(
        directorPlan: '新蓝图（不知情导演不该写）',
        agentBrief: '新简报',
        eventChanges: [
          DirectorEventChange(
              eventId: 'conflict', action: 'activate', note: '战斗开始'),
        ],
      );
      final result = applyDirectorUpdate(config, update);
      // plan/planSummary 保持原值——两种模式数据互不污染。
      expect(result.directorPlan, '旧私密蓝图');
      expect(result.planSummary, '旧摘要');
      // brief 与事件变更照常应用。
      expect(result.agentBrief, '新简报');
      expect(result.events.first.status, DirectorEventStatus.active);
      expect(result.turnsSinceReview, 0);
    });
  });

  group('buildDirectorPrompt information isolation', () {
    test('injects agentBrief into visible area and directorPlan into private area', () {
      const config = DirectorConfig(
        enabled: true,
        directorPlan: '密室守卫是反转关键（角色不应知道）',
        agentBrief: '主角看到两条暗道',
      );
      final prompt = buildDirectorPrompt(config);
      // 可见简报注入"角色可见"区域。
      expect(prompt, contains('角色可见'));
      expect(prompt, contains('主角看到两条暗道'));
      // 私密规划注入"导演私密"区域，带隔离标注。
      expect(prompt, contains('导演私密规划'));
      expect(prompt, contains('角色不应在叙事中表现出知道'));
      expect(prompt, contains('密室守卫是反转关键'));
    });

    test('falls back to planSummary for visible brief when agentBrief empty', () {
      const config = DirectorConfig(
        enabled: true,
        planSummary: '旧版计划摘要',
      );
      final prompt = buildDirectorPrompt(config);
      expect(prompt, contains('角色可见'));
      expect(prompt, contains('旧版计划摘要'));
      // 没有 directorPlan 时，不输出私密规划区块。
      expect(prompt, isNot(contains('导演私密规划')));
    });

    // 剧场模式 A5：不知情导演的角度——旧流程（角色兼任导演）同样不注入私密规划
    test('剧场模式不注入私密规划区（旧流程）', () {
      const config = DirectorConfig(
        enabled: true,
        directorPlan: '密室守卫是反转关键（角色不应知道）',
        agentBrief: '主角看到两条暗道',
        knowledgeMode: DirectorKnowledgeMode.theater,
      );
      final prompt = buildDirectorPrompt(config);
      // 公开侧照常。
      expect(prompt, contains('角色可见'));
      expect(prompt, contains('主角看到两条暗道'));
      // 私密规划区不注入，plan 字段也不提示产出。
      expect(prompt, isNot(contains('密室守卫是反转关键')));
      expect(prompt, isNot(contains('导演私密规划')));
      expect(prompt, isNot(contains('plan（私密规划）')));
    });
  });

  group('validateDirectorUpdate', () {
    test('rejects unknown event id', () {
      const config = DirectorConfig(
        enabled: true,
        events: [
          DirectorEvent(id: 'conflict', name: '冲突'),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          DirectorEventChange(eventId: 'nonexistent', action: 'activate'),
        ],
      );
      final result = validateDirectorUpdate(config, update);
      expect(result.allValid, isFalse);
      expect(result.rejected.length, 1);
      expect(result.rejected.first.reason, contains('事件 ID 不存在'));
    });

    test('rejects illegal status transition resolved→active', () {
      const config = DirectorConfig(
        enabled: true,
        turnsSinceReview: 4, // cadence 到期
        events: [
          DirectorEvent(
            id: 'conflict',
            name: '冲突',
            status: DirectorEventStatus.resolved, // 已解决
          ),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          DirectorEventChange(eventId: 'conflict', action: 'activate'),
        ],
      );
      final result = validateDirectorUpdate(config, update);
      expect(result.allValid, isFalse);
      expect(result.rejected.first.reason, contains('状态流转非法'));
      expect(result.rejected.first.reason, contains('resolved'));
    });

    test('rejects available→resolve (must activate first)', () {
      const config = DirectorConfig(
        enabled: true,
        events: [
          DirectorEvent(
            id: 'conflict',
            name: '冲突',
            status: DirectorEventStatus.available, // 未激活
          ),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          DirectorEventChange(eventId: 'conflict', action: 'resolve'),
        ],
      );
      final result = validateDirectorUpdate(config, update);
      expect(result.allValid, isFalse);
      // 被拒绝后，applyDirectorUpdate 应保持原状态。
      final applied = applyDirectorUpdate(config, update);
      expect(applied.events.first.status, DirectorEventStatus.available);
    });

    test('rejects activate when cadence not due', () {
      const config = DirectorConfig(
        enabled: true,
        turnsSinceReview: 1, // 未到期
        events: [
          DirectorEvent(id: 'conflict', name: '冲突'),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          DirectorEventChange(eventId: 'conflict', action: 'activate'),
        ],
      );
      final result = validateDirectorUpdate(config, update);
      expect(result.allValid, isFalse);
      expect(result.rejected.first.reason, contains('cadence 未到期'));
    });

    test('accepts legal transitions', () {
      const config = DirectorConfig(
        enabled: true,
        turnsSinceReview: 4, // cadence 到期
        events: [
          DirectorEvent(
              id: 'a', name: 'A', status: DirectorEventStatus.available),
          DirectorEvent(
              id: 'b', name: 'B', status: DirectorEventStatus.active),
          DirectorEvent(
              id: 'c', name: 'C', status: DirectorEventStatus.planted),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          // available → active（cadence 到期）
          DirectorEventChange(eventId: 'a', action: 'activate'),
          // active → active（advance）
          DirectorEventChange(eventId: 'b', action: 'advance'),
          // planted → resolved
          DirectorEventChange(eventId: 'c', action: 'resolve'),
        ],
      );
      final result = validateDirectorUpdate(config, update);
      expect(result.allValid, isTrue);
      expect(result.accepted.length, 3);
    });

    test('rejectedSummary formats feedback for prompt', () {
      const config = DirectorConfig(
        enabled: true,
        events: [
          DirectorEvent(
              id: 'a', name: 'A', status: DirectorEventStatus.resolved),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          DirectorEventChange(eventId: 'a', action: 'activate'),
        ],
      );
      final result = validateDirectorUpdate(config, update);
      final summary = result.rejectedSummary;
      expect(summary, contains('被拒绝的决策'));
      expect(summary, contains('event a activate'));
      expect(summary, contains('状态流转非法'));
    });

    test('partial acceptance: only valid changes applied', () {
      const config = DirectorConfig(
        enabled: true,
        turnsSinceReview: 4,
        events: [
          DirectorEvent(
              id: 'legal', name: 'L', status: DirectorEventStatus.available),
          DirectorEvent(
              id: 'illegal', name: 'I', status: DirectorEventStatus.resolved),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          DirectorEventChange(eventId: 'legal', action: 'activate'),
          DirectorEventChange(eventId: 'illegal', action: 'activate'),
        ],
      );
      final result = validateDirectorUpdate(config, update);
      expect(result.accepted.length, 1);
      expect(result.rejected.length, 1);
      // apply 后只有 legal 被激活。
      final applied = applyDirectorUpdate(config, update);
      final legalEvent =
          applied.events.firstWhere((e) => e.id == 'legal');
      expect(legalEvent.status, DirectorEventStatus.active);
      final illegalEvent =
          applied.events.firstWhere((e) => e.id == 'illegal');
      expect(illegalEvent.status, DirectorEventStatus.resolved); // 保持原状态
    });
  });

  group('附录-5：导演 prompt 公共 writer（单一文案来源）', () {
    const config = DirectorConfig(
      enabled: true,
      turnsSinceReview: 2, // reviewInterval 默认 4 → 未到期剩 2
      events: [
        DirectorEvent(
          id: 'e_active',
          name: '冲突',
          category: '冲突',
          status: DirectorEventStatus.active,
          publicSummary: '公开摘要A',
          summary: '内部摘要A',
          descriptionMarkdown: '写作指南A',
          directorInstructionNote: '备注A',
          hiddenTruth: '不可见真相',
        ),
        DirectorEvent(
          id: 'e_avail',
          name: '邂逅',
          category: '日常',
          status: DirectorEventStatus.available,
          summary: '摘要B',
        ),
      ],
    );

    test('事件节奏区块：到期/未到期文案', () {
      final bufDue = StringBuffer();
      writeEventCadenceBlock(
          bufDue, config.copyWith(turnsSinceReview: 4)); // 到期
      expect(bufDue.toString(), contains('本轮事件机会：到期'));

      final bufNotDue = StringBuffer();
      writeEventCadenceBlock(bufNotDue, config);
      expect(bufNotDue.toString(), contains('未到期（剩 2 回合）'));
    });

    test('进行中/可用事件区块：不含 hiddenTruth', () {
      final buf = StringBuffer();
      writeActiveEventsBlock(buf, config);
      writeAvailableEventsBlock(buf, config);
      final out = buf.toString();
      expect(out, contains('### 进行中的事件'));
      expect(out, contains('**冲突**：公开摘要A'));
      expect(out, contains('写作指南A'));
      expect(out, contains('导演备注：备注A'));
      expect(out, contains('### 可用事件卡'));
      expect(out, contains('**邂逅**（日常）：摘要B'));
      expect(out, isNot(contains('不可见真相')));
    });

    test('buildDirectorPrompt 与公共 writer 输出一致（反漂移）', () {
      final prompt = buildDirectorPrompt(config);
      final buf = StringBuffer();
      writeEventCadenceBlock(buf, config);
      writeActiveEventsBlock(buf, config);
      writeAvailableEventsBlock(buf, config);
      // writer 产出的每一行都必须原样出现在 prompt 中
      for (final line in buf.toString().split('\n')) {
        if (line.trim().isEmpty) continue;
        expect(prompt, contains(line), reason: 'prompt 缺行: $line');
      }
    });
  });

  group('T2-11 directorActivateAccepted（cadence 清零依据）', () {
    test('合法 activate 被接受 → true（cadence 到期）', () {
      const config = DirectorConfig(
        enabled: true,
        turnsSinceReview: 4, // cadence 到期
        events: [
          DirectorEvent(
              id: 'conflict',
              name: '冲突',
              status: DirectorEventStatus.available),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          DirectorEventChange(eventId: 'conflict', action: 'activate'),
        ],
      );
      expect(directorActivateAccepted(config, update), isTrue);
    });

    test('核心回归：到期时被拒绝的 activate（事件不存在）→ false，不清零', () {
      const config = DirectorConfig(
        enabled: true,
        turnsSinceReview: 4, // cadence 到期
        events: [
          DirectorEvent(
              id: 'conflict',
              name: '冲突',
              status: DirectorEventStatus.available),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          // 旧实现只看 action=='activate' + eventDue → 误判清零
          DirectorEventChange(eventId: 'ghost', action: 'activate'),
        ],
      );
      expect(directorActivateAccepted(config, update), isFalse);
    });

    test('到期时被拒绝的 activate（流转非法 resolved→active）→ false', () {
      const config = DirectorConfig(
        enabled: true,
        turnsSinceReview: 4,
        events: [
          DirectorEvent(
              id: 'conflict',
              name: '冲突',
              status: DirectorEventStatus.resolved),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          DirectorEventChange(eventId: 'conflict', action: 'activate'),
        ],
      );
      expect(directorActivateAccepted(config, update), isFalse);
    });

    test('cadence 未到期 activate 被门控拒绝 → false', () {
      const config = DirectorConfig(
        enabled: true,
        turnsSinceReview: 1, // 未到期
        events: [
          DirectorEvent(
              id: 'conflict',
              name: '冲突',
              status: DirectorEventStatus.available),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          DirectorEventChange(eventId: 'conflict', action: 'activate'),
        ],
      );
      expect(directorActivateAccepted(config, update), isFalse);
    });

    test('部分接受：含一条合法 activate → true', () {
      const config = DirectorConfig(
        enabled: true,
        turnsSinceReview: 4,
        events: [
          DirectorEvent(
              id: 'legal',
              name: 'L',
              status: DirectorEventStatus.available),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          DirectorEventChange(eventId: 'ghost', action: 'activate'),
          DirectorEventChange(eventId: 'legal', action: 'activate'),
        ],
      );
      expect(directorActivateAccepted(config, update), isTrue);
    });

    test('无 activate / null update → false', () {
      const config = DirectorConfig(
        enabled: true,
        turnsSinceReview: 4,
        events: [
          DirectorEvent(
              id: 'conflict',
              name: '冲突',
              status: DirectorEventStatus.active),
        ],
      );
      const update = DirectorUpdate(
        eventChanges: [
          DirectorEventChange(eventId: 'conflict', action: 'advance'),
        ],
      );
      expect(directorActivateAccepted(config, update), isFalse);
      expect(directorActivateAccepted(config, null), isFalse);
    });
  });

  group('D15 2a：syncEventsFromPacks 保留编剧台自定义卡', () {
    test('custom 包事件始终保留（available 状态也不被清）', () {
      final template = allDirectorEventTemplates().first;
      final existing = [
        template, // 选中包的真实模板卡
        const DirectorEvent(
            id: 'custom1', name: '自定义卡', packId: 'custom'),
        const DirectorEvent(
            id: 'gone', name: '未选包卡', packId: 'urban-core'),
        const DirectorEvent(
            id: 'active',
            name: '激活卡',
            packId: 'urban-core',
            status: DirectorEventStatus.active),
      ];
      final synced = syncEventsFromPacks(existing, [template.packId]);
      expect(synced.any((e) => e.id == template.id), isTrue); // 选中包重建
      expect(synced.any((e) => e.id == 'custom1'), isTrue); // custom 保留
      expect(synced.any((e) => e.id == 'active'), isTrue); // active 保留
      expect(synced.any((e) => e.id == 'gone'), isFalse); // 未选包清除（既有行为）
    });
  });

  group('B6 多行字段解析（parseDirectorUpdate）', () {
    test('plan 多行整篇读取（旧实现只取首行）', () {
      final update = parseDirectorUpdate(
        '<director_update>\n'
        'plan: 第一章 隐藏真相\n'
        '第二行 伏笔安排\n'
        '第三行 反转条件\n'
        'brief: 简报文本\n'
        '</director_update>',
      );
      expect(update, isNotNull);
      expect(update!.directorPlan, contains('第二行 伏笔安排'));
      expect(update.directorPlan, contains('第三行 反转条件'));
      expect(update.directorPlan, isNot(contains('简报文本')));
      expect(update.agentBrief, '简报文本');
    });

    test('brief 多行读取 + 值内中文冒号行不截断', () {
      final update = parseDirectorUpdate(
        '<director_update>\n'
        'brief: 场景：酒馆\n'
        '在场：甲与乙\n'
        'event: ev1 advance 推进\n'
        '</director_update>',
      );
      expect(update!.agentBrief, contains('场景：酒馆'));
      expect(update.agentBrief, contains('在场：甲与乙'));
      expect(update.agentBrief, isNot(contains('ev1')));
      expect(update.eventChanges, hasLength(1));
    });

    test('单行字段向后兼容（无后续字段时取到块尾）', () {
      final update = parseDirectorUpdate(
        '<director_update>\nbrief: 只有简报一行</director_update>',
      );
      expect(update!.agentBrief, '只有简报一行');
    });

    test('缺字段返回 null（非空串）', () {
      final update = parseDirectorUpdate(
        '<director_update>\nbrief: 简报</director_update>',
      );
      expect(update!.planSummary, isNull);
      expect(update.worldState, isNull);
      expect(update.currentEvent, isNull);
    });

    test('B7 游标字段截断：event 200 / location 100，空白折叠', () {
      final update = parseDirectorUpdate(
        '<director_update>\n'
        'current_event: ${'事' * 250}\n'
        'current_location: ${'地  点'}\n'
        '</director_update>',
      );
      expect(update!.currentEvent!.length, directorCursorEventMaxChars);
      expect(update.currentLocation, '地 点');
    });
  });

  group('B6 蓝图护栏（拒收端）', () {
    test('plan 超长 → 拒收保留旧蓝图（非 theater）', () {
      const config = DirectorConfig(
          enabled: true, directorPlan: '旧蓝图', planSummary: '旧蓝图');
      final update = DirectorUpdate(
          directorPlan: 'x' * (directorPlanMaxChars + 1));
      final applied = applyDirectorUpdate(config, update);
      expect(applied.directorPlan, '旧蓝图');
      expect(applied.planSummary, '旧蓝图');
    });

    test('plan 恰好等于上限 → 接受（整篇替换）', () {
      const config = DirectorConfig(enabled: true, directorPlan: '旧蓝图');
      final update = DirectorUpdate(directorPlan: 'y' * directorPlanMaxChars);
      final applied = applyDirectorUpdate(config, update);
      expect(applied.directorPlan, 'y' * directorPlanMaxChars);
    });

    test('plan 缺字（空串）→ 保留旧蓝图', () {
      const config = DirectorConfig(enabled: true, directorPlan: '旧蓝图');
      const update = DirectorUpdate(agentBrief: '简报');
      final applied = applyDirectorUpdate(config, update);
      expect(applied.directorPlan, '旧蓝图');
      expect(applied.agentBrief, '简报');
    });

    test('theater 模式 plan 整体忽略（超长也不落）', () {
      const config = DirectorConfig(
        enabled: true,
        knowledgeMode: DirectorKnowledgeMode.theater,
        directorPlan: '全知时期旧蓝图',
      );
      final update = DirectorUpdate(
          directorPlan: 'z' * (directorPlanMaxChars + 5), agentBrief: '简报');
      final applied = applyDirectorUpdate(config, update);
      expect(applied.directorPlan, '全知时期旧蓝图');
      expect(applied.agentBrief, '简报');
    });
  });

  group('B6 蓝图护栏（注入端）', () {
    test('buildDirectorPrompt 旧蓝图超长 → 截断到上限 + 替换提示', () {
      final config = DirectorConfig(
          enabled: true, directorPlan: 'p' * (directorPlanMaxChars + 100));
      final prompt = buildDirectorPrompt(config);
      expect(prompt, contains('p' * directorPlanMaxChars));
      expect(prompt.contains('p' * (directorPlanMaxChars + 1)), isFalse);
      expect(prompt, contains('（过长已截断：可用 plan 整篇替换为精简版）'));
    });

    test('truncateByChars 不拆散代理对', () {
      final s = 'a${'😀' * 10}b';
      // 截到 3：正好落在完整 Emoji 之后（'a' + 😀）
      expect(truncateByChars(s, 3), 'a😀');
      // 截到 4：落在高代理上（'abc' + 😀 的高位）→ 回退到 'abc'
      expect(truncateByChars('abc😀def', 4), 'abc');
      final t2 = truncateByChars('abc😀def', 5);
      expect(t2.length, 5); // abc + 完整 😀
      expect(t2, 'abc😀');
    });
  });

  group('B7 世界游标与 world_state（applyDirectorUpdate）', () {
    test('world_state 非空整篇替换；缺字段保留旧值', () {
      const config = DirectorConfig(
        enabled: true,
        worldState: '旧要点',
        currentEvent: '旧事件',
        currentLocation: '旧地点',
      );
      const update = DirectorUpdate(worldState: '新要点');
      final applied = applyDirectorUpdate(config, update);
      expect(applied.worldState, '新要点');
      expect(applied.currentEvent, '旧事件');
      expect(applied.currentLocation, '旧地点');
    });

    test('游标缺字段容错：只给 location 也更新游标（事件保旧值）', () {
      const config = DirectorConfig(
          enabled: true, currentEvent: '旧事件', currentLocation: '旧地点');
      const update = DirectorUpdate(currentLocation: '新地点');
      final applied = applyDirectorUpdate(config, update);
      expect(applied.currentEvent, '旧事件');
      expect(applied.currentLocation, '新地点');
    });

    test('只给 event：location 保旧值', () {
      const config = DirectorConfig(
          enabled: true, currentEvent: '旧事件', currentLocation: '旧地点');
      const update = DirectorUpdate(currentEvent: '新事件');
      final applied = applyDirectorUpdate(config, update);
      expect(applied.currentEvent, '新事件');
      expect(applied.currentLocation, '旧地点');
    });

    test('首回合无游标：只给 location 建立游标（事件空）', () {
      const config = DirectorConfig(enabled: true);
      const update = DirectorUpdate(currentLocation: '起点酒馆');
      final applied = applyDirectorUpdate(config, update);
      expect(applied.currentEvent, '');
      expect(applied.currentLocation, '起点酒馆');
    });

    test('两字段都缺 → 游标整体不动', () {
      const config = DirectorConfig(
          enabled: true, currentEvent: '旧事件', currentLocation: '旧地点');
      const update = DirectorUpdate(agentBrief: '简报');
      final applied = applyDirectorUpdate(config, update);
      expect(applied.currentEvent, '旧事件');
      expect(applied.currentLocation, '旧地点');
    });

    test('theater 模式游标/world_state 照常生效（源自公开流，非私密）', () {
      const config = DirectorConfig(
        enabled: true,
        knowledgeMode: DirectorKnowledgeMode.theater,
      );
      const update = DirectorUpdate(
        worldState: '公开流投影',
        currentEvent: '公开事件',
        currentLocation: '公开地点',
      );
      final applied = applyDirectorUpdate(config, update);
      expect(applied.worldState, '公开流投影');
      expect(applied.currentEvent, '公开事件');
      expect(applied.currentLocation, '公开地点');
    });
  });

  group('B7 runtime 持久化（缺省键不产生）', () {
    test('directorRuntimeJson 空游标不落键，非空落键', () {
      final empty = directorRuntimeJson(const DirectorConfig(enabled: true));
      expect(empty.containsKey('world_state'), isFalse);
      expect(empty.containsKey('current_event'), isFalse);

      final filled = directorRuntimeJson(const DirectorConfig(
        enabled: true,
        worldState: '要点',
        currentEvent: '事件',
        currentLocation: '地点',
      ));
      expect(filled['world_state'], '要点');
      expect(filled['current_event'], '事件');
      expect(filled['current_location'], '地点');
    });

    test('DirectorConfig toJson/fromJson 往返（含游标）', () {
      const config = DirectorConfig(
        enabled: true,
        worldState: '要点',
        currentEvent: '事件',
        currentLocation: '地点',
      );
      final restored = DirectorConfig.fromJson(config.toJson());
      expect(restored.worldState, '要点');
      expect(restored.currentEvent, '事件');
      expect(restored.currentLocation, '地点');
    });

    test('normalizeGameEngineConfig 从用户配置剥离游标键（防配置层混入）', () {
      final cleaned = normalizeGameEngineConfig({
        'director': {
          'enabled': true,
          'world_state': '不该在配置层',
          'current_event': '不该在配置层',
          'current_location': '不该在配置层',
        },
      });
      final director = cleaned['director'] as Map<String, dynamic>;
      expect(director.containsKey('world_state'), isFalse);
      expect(director.containsKey('current_event'), isFalse);
      expect(director.containsKey('current_location'), isFalse);
      expect(director['enabled'], isTrue);
    });

    test('parseDirectorRuntimeJson 接受新键的 v12 快照', () {
      final parsed = parseDirectorRuntimeJson(
          '{"plan_status":"running","current_event":"事件","world_state":"要点"}');
      expect(parsed['current_event'], '事件');
      expect(parsed['world_state'], '要点');
    });
  });

  group('B8 信息四源 + B7 prompt 注入', () {
    test('buildDirectorPrompt（全知）含四源/世界状态/游标段与新输出字段', () {
      const config = DirectorConfig(
        enabled: true,
        worldState: '要点',
        currentEvent: '事件',
        currentLocation: '地点',
      );
      final prompt = buildDirectorPrompt(config);
      expect(prompt, contains('### 信息四源（不得混淆）'));
      expect(prompt, contains('剧情蓝图 = 未来意图'));
      expect(prompt, contains('### 当前世界状态（你此前沉淀的要点）'));
      expect(prompt, contains('要点'));
      expect(prompt, contains('（以上为投影摘要：与公开流冲突时，以公开流为准。）'));
      expect(prompt, contains('### 世界游标（此刻锚点）'));
      expect(prompt, contains('当前事件：事件'));
      expect(prompt, contains('当前地点：地点'));
      expect(prompt, contains('world_state'));
      expect(prompt, contains('current_event'));
      expect(prompt, contains('current_location'));
    });

    test('buildDirectorPrompt 无游标时游标段整段省略；世界状态显示开局占位', () {
      const config = DirectorConfig(enabled: true);
      final prompt = buildDirectorPrompt(config);
      expect(prompt.contains('### 世界游标'), isFalse);
      expect(prompt, contains('（暂无，这是开局）'));
    });

    test('buildDirectorPrompt（theater）四源省蓝图条目，输出字段无 plan', () {
      const config = DirectorConfig(
        enabled: true,
        knowledgeMode: DirectorKnowledgeMode.theater,
        directorPlan: '旧蓝图',
      );
      final prompt = buildDirectorPrompt(config);
      expect(prompt, contains('### 信息四源（不得混淆）'));
      expect(prompt.contains('剧情蓝图 = 未来意图'), isFalse);
      expect(prompt, contains('world_state'));
      expect(prompt.contains('plan（私密规划）'), isFalse);
    });
  });
}