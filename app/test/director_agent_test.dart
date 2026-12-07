// 阶段 3 集成测试：独立导演 Agent + 物理信息隔离。
//
// 覆盖：
// - buildDirectorAgentSystemPrompt 含完整私密信息（directorPlan + hiddenTruth）
// - buildDirectorVisiblePrompt 不含私密信息（角色可见，物理隔离）
// - GameEngineConfig.directorAgentEnabled 序列化/反序列化
// - buildGameEnginePrompt 按标志切换 visible vs full prompt
// - parseGameOutput 在 directorAgentEnabled=true 时不解析 <director_update>
// - runDirectorAgent 端到端流程（Mock LLM）
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/agent/director_agent.dart';
import 'package:muse_app/core/agent/gateway.dart';
import 'package:muse_app/core/agent/tool.dart';
import 'package:muse_app/core/agent/tools/builtin_readonly.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/chat/isolation.dart'; // 剧场模式 A5 测试
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/game_engine.dart';
import 'package:muse_app/core/llm/llm.dart';

/// Mock LLM：返回预设响应（模拟导演 Agent 输出 <director_update> 标签）。
class _MockDirectorLlm extends LLMModel {
  final String response;
  _MockDirectorLlm(this.response)
      : super(id: 'mock-director', label: 'Mock Director');

  @override
  bool get supportsTools => true;

  @override
  Stream<String> streamLegacy(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
  }) async* {
    yield response;
  }

  @override
  Future<StreamResult> streamWithResult(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
    void Function(String token)? onToken,
    List<ToolDefinition>? tools,
    ToolChoiceConfig? toolChoice,
    CancelToken? cancelToken,
  }) async {
    if (response.isNotEmpty) onToken?.call(response);
    return StreamResult(content: response);
  }
}

/// 捕获请求 messages 的导演 mock（C13 双槽 / C11 回响布局断言用）。
class _CapturingDirectorLlm extends _MockDirectorLlm {
  List<Map<String, dynamic>>? lastMessages;
  _CapturingDirectorLlm(super.response);

  @override
  Future<StreamResult> streamWithResult(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
    void Function(String token)? onToken,
    List<ToolDefinition>? tools,
    ToolChoiceConfig? toolChoice,
    CancelToken? cancelToken,
  }) async {
    lastMessages = messages;
    return super.streamWithResult(messages,
        params: params,
        onToken: onToken,
        tools: tools,
        toolChoice: toolChoice,
        cancelToken: cancelToken);
  }
}

void main() {
  group('信息隔离 - prompt 构造', () {    test('C13 双槽：directorPlan/简报进回合槽，system 只留稳定段', () {
      const config = DirectorConfig(
        enabled: true,
        directorContent: '让冲突升级',
        directorPlan: '隐藏真相：反派其实是主角的哥哥',
        agentBrief: '主角遇到了一个神秘人',
      );
      final system = buildDirectorAgentSystemPrompt(config);
      final turn = buildDirectorAgentTurnContext(config);
      // 稳定槽：导演指令/输出格式
      expect(system, contains('让冲突升级'));
      expect(system, contains('### 输出格式'));
      // 稳定槽不再携带易变段（C13：易变段整体后移回合末 user）
      expect(system, isNot(contains('隐藏真相：反派其实是主角的哥哥')));
      expect(system, isNot(contains('主角遇到了一个神秘人')));
      expect(system, isNot(contains('### 当前世界状态')));
      // 回合槽：规划/简报/世界状态段
      expect(turn, contains('隐藏真相：反派其实是主角的哥哥'));
      expect(turn, contains('导演私密规划'));
      expect(turn, contains('主角遇到了一个神秘人'));
      expect(turn, contains('### 当前世界状态（你此前沉淀的要点）'));
    });

    test('C13 双槽：回响块进回合槽（echoBlock 参数）', () {
      const config = DirectorConfig(enabled: true, currentEvent: '对峙');
      final turn = buildDirectorAgentTurnContext(config,
          echoBlock: '【旧史回响】\n[来源: 公开流 #3 · 用户] 旧事');
      expect(turn, contains('旧史回响'));
      expect(turn, contains('[来源: 公开流 #3 · 用户]'));
      expect(
          buildDirectorAgentSystemPrompt(config), isNot(contains('旧史回响')));
    });

    test('buildDirectorAgentSystemPrompt 含事件 hiddenTruth', () {
      const config = DirectorConfig(
        enabled: true,
        events: [
          DirectorEvent(
            id: 'e1',
            name: '背叛',
            category: 'drama',
            summary: '盟友背叛',
            publicSummary: '盟友行为异常',
            hiddenTruth: '盟友被威胁才背叛',
          ),
        ],
      );
      final prompt = buildDirectorAgentSystemPrompt(config);
      expect(prompt, contains('盟友被威胁才背叛'));
      expect(prompt, contains('隐藏真相'));
    });

    test('buildDirectorVisiblePrompt 不含 directorPlan', () {
      const config = DirectorConfig(
        enabled: true,
        directorContent: '让冲突升级',
        directorPlan: '隐藏真相：反派其实是主角的哥哥',
        agentBrief: '主角遇到了一个神秘人',
      );
      final prompt = buildDirectorVisiblePrompt(config);
      // 关键断言：角色可见 prompt 物理上不含 directorPlan
      expect(prompt, isNot(contains('隐藏真相：反派其实是主角的哥哥')));
      expect(prompt, isNot(contains('导演私密规划')));
      // 但含 agentBrief
      expect(prompt, contains('主角遇到了一个神秘人'));
    });

    test('buildDirectorVisiblePrompt 不含 hiddenTruth', () {
      const config = DirectorConfig(
        enabled: true,
        events: [
          DirectorEvent(
            id: 'e1',
            name: '背叛',
            category: 'drama',
            summary: '盟友背叛',
            publicSummary: '盟友行为异常',
            hiddenTruth: '盟友被威胁才背叛',
            status: DirectorEventStatus.active,
          ),
        ],
      );
      final prompt = buildDirectorVisiblePrompt(config);
      expect(prompt, isNot(contains('盟友被威胁才背叛')));
      expect(prompt, contains('盟友行为异常'));
    });

    test('buildDirectorVisiblePrompt 不含 <director_update> 标签说明', () {
      const config = DirectorConfig(enabled: true);
      final prompt = buildDirectorVisiblePrompt(config);
      expect(prompt, isNot(contains('<director_update>')));
    });

    test('导演禁用时两个 prompt 都返回空', () {
      const config = DirectorConfig(enabled: false);
      expect(buildDirectorAgentSystemPrompt(config), '');
      expect(buildDirectorVisiblePrompt(config), '');
    });

    // ── 剧场模式 A5：导演全知/不知情会话级开关 ──
    test('剧场模式导演 prompt 不含 directorPlan', () {
      const config = DirectorConfig(
        enabled: true,
        directorPlan: '隐藏真相：反派其实是主角的哥哥',
        agentBrief: '主角遇到了一个神秘人',
        knowledgeMode: DirectorKnowledgeMode.theater,
      );
      final prompt = buildDirectorAgentSystemPrompt(config);
      final turn = buildDirectorAgentTurnContext(config);
      expect(prompt, isNot(contains('隐藏真相：反派其实是主角的哥哥')));
      expect(prompt, isNot(contains('导演私密规划')));
      expect(turn, isNot(contains('隐藏真相：反派其实是主角的哥哥')));
      expect(turn, isNot(contains('### 当前导演私密规划')));
      // 公开侧（agentBrief）照常注入回合槽（C13：易变段不再进 system）。
      expect(turn, contains('主角遇到了一个神秘人'));
      // 视角说明切换为不知情（稳定槽）。
      expect(prompt, contains('不知情模式'));
    });

    test('剧场模式导演 prompt 不含事件 hiddenTruth 与 plan 输出字段', () {
      const config = DirectorConfig(
        enabled: true,
        knowledgeMode: DirectorKnowledgeMode.theater,
        events: [
          DirectorEvent(
            id: 'e1',
            name: '背叛',
            category: 'drama',
            summary: '盟友背叛',
            publicSummary: '盟友行为异常',
            hiddenTruth: '盟友被威胁才背叛',
          ),
        ],
      );
      final prompt = buildDirectorAgentSystemPrompt(config);
      expect(prompt, isNot(contains('盟友被威胁才背叛')));
      expect(prompt, contains('盟友行为异常'));
      // 输出格式不再提示 plan 字段（导演不维护私密蓝图）。
      expect(prompt, isNot(contains('plan:')));
    });

    test('全知模式导演 prompt 仍含 hiddenTruth 与 plan 输出字段', () {
      const config = DirectorConfig(
        enabled: true,
        events: [
          DirectorEvent(
            id: 'e1',
            name: '背叛',
            category: 'drama',
            summary: '盟友背叛',
            publicSummary: '盟友行为异常',
            hiddenTruth: '盟友被威胁才背叛',
          ),
        ],
      );
      final prompt = buildDirectorAgentSystemPrompt(config);
      expect(prompt, contains('盟友被威胁才背叛'));
      expect(prompt, contains('plan:'));
    });
  });

  group('GameEngineConfig.directorAgentEnabled', () {
    test('toJson/fromJson 序列化', () {
      const config = GameEngineConfig(
        directorConfig: DirectorConfig(enabled: true),
        directorAgentEnabled: true,
      );
      final json = config.toJson();
      expect(json['director_agent_enabled'], true);

      final restored = GameEngineConfig.fromJson(json);
      expect(restored.directorAgentEnabled, true);
    });

    test('默认 false（向后兼容）', () {
      const config = GameEngineConfig();
      expect(config.directorAgentEnabled, false);
    });

    test('旧数据无 director_agent_enabled 键时默认 false', () {
      final json = {
        'director': {'enabled': true},
      };
      final restored = GameEngineConfig.fromJson(json);
      expect(restored.directorAgentEnabled, false);
    });

    test('copyWith', () {
      const config = GameEngineConfig();
      final updated = config.copyWith(directorAgentEnabled: true);
      expect(updated.directorAgentEnabled, true);
      expect(config.directorAgentEnabled, false); // 原对象不变
    });
  });

  group('buildGameEnginePrompt 按标志切换', () {
    test('directorAgentEnabled=false 用旧流程（含 directorPlan）', () {
      const config = GameEngineConfig(
        directorConfig: DirectorConfig(
          enabled: true,
          directorPlan: '隐藏真相：测试',
          agentBrief: '可见简报',
        ),
        directorAgentEnabled: false,
      );
      final prompt = buildGameEnginePrompt(config);
      expect(prompt, contains('隐藏真相：测试'));
      expect(prompt, contains('导演私密规划'));
    });

    test('directorAgentEnabled=true 用新流程（不含 directorPlan）', () {
      const config = GameEngineConfig(
        directorConfig: DirectorConfig(
          enabled: true,
          directorPlan: '隐藏真相：测试',
          agentBrief: '可见简报',
        ),
        directorAgentEnabled: true,
      );
      final prompt = buildGameEnginePrompt(config);
      expect(prompt, isNot(contains('隐藏真相：测试')));
      expect(prompt, isNot(contains('导演私密规划')));
      expect(prompt, contains('可见简报'));
    });
  });

  group('parseGameOutput 按标志切换', () {
    test('directorAgentEnabled=false 解析 <director_update> 标签', () {
      const config = GameEngineConfig(
        directorConfig: DirectorConfig(enabled: true),
        directorAgentEnabled: false,
      );
      const content = '角色回复<director_update>\nplan: 新规划\nbrief: 新简报\n</director_update>';
      final output = parseGameOutput(content, config);
      expect(output.directorUpdate, isNotNull);
      expect(output.directorUpdate!.directorPlan, '新规划');
      expect(output.directorUpdate!.agentBrief, '新简报');
      expect(output.cleanedContent, '角色回复');
    });

    test('directorAgentEnabled=true 不解析 <director_update> 标签', () {
      const config = GameEngineConfig(
        directorConfig: DirectorConfig(enabled: true),
        directorAgentEnabled: true,
      );
      const content = '角色回复<director_update>\nplan: 新规划\nbrief: 新简报\n</director_update>';
      final output = parseGameOutput(content, config);
      expect(output.directorUpdate, isNull);
      // 标签未被剥离（角色 LLM 不应产出此标签，但即使产出也不处理）
      expect(output.cleanedContent, contains('角色回复'));
    });
  });

  group('runDirectorAgent 端到端', () {
    late AppDatabase db;
    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });
    tearDown(() async => db.close());

    test('导演 Agent 产出 <director_update> 标签被正确解析', () async {
      final llm = _MockDirectorLlm(
        '剧情分析：主角面临抉择...\n'
        '<director_update>\n'
        'plan: 更新后的规划：伏笔即将揭晓\n'
        'brief: 角色可见：主角感到不安\n'
        '</director_update>',
      );
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());

      final result = await runDirectorAgent(
        llm: llm,
        config: const DirectorConfig(
          enabled: true,
          directorPlan: '旧规划',
          agentBrief: '旧简报',
        ),
        gateway: gw,
        context: ToolContext(db: db, sessionId: 'test'),
        history: [
          {'role': 'user', 'content': '你好'},
          {'role': 'assistant', 'content': '你好啊'},
        ],
      );

      expect(result.hasUpdate, isTrue);
      expect(result.update!.directorPlan, '更新后的规划：伏笔即将揭晓');
      expect(result.update!.agentBrief, '角色可见：主角感到不安');
    });

    test('C13/C11 端到端：system 稳定槽 + user 回合槽（含旧史回响）', () async {
      final llm = _CapturingDirectorLlm(
        '<director_update>\nbrief: 新简报\n</director_update>',
      );
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());

      // 老橡树旧事在尾窗（6 条）之外 → 2-gram 命中 → 回响注入
      final result = await runDirectorAgent(
        llm: llm,
        config: const DirectorConfig(
          enabled: true,
          directorPlan: '私密规划内容',
          agentBrief: '旧简报内容',
          currentEvent: '寻宝',
          directorMemory: '旧史梗概要点',
        ),
        gateway: gw,
        context: ToolContext(db: db, sessionId: 'test'),
        history: [
          {'role': 'user', 'content': '我们把宝物埋在了老橡树下'},
          for (var i = 0; i < 8; i++)
            {'role': 'assistant', 'content': '填充消息$i', 'character_id': 'c1'},
          {'role': 'user', 'content': '老橡树下的约定你还记得吗'},
        ],
      );

      expect(result.hasUpdate, isTrue);
      final messages = llm.lastMessages!;
      // 注意 runAgentLoop 会原地追加 assistant 轮——只断言前两条槽位。
      expect(messages[0]['role'], 'system');
      expect(messages[1]['role'], 'user');
      final system = messages[0]['content'] as String;
      final user = messages[1]['content'] as String;

      // 稳定槽：不携带易变段与历史
      expect(system, isNot(contains('私密规划内容')));
      expect(system, isNot(contains('旧简报内容')));
      expect(system, isNot(contains('老橡树')));
      expect(system, isNot(contains('旧史梗概要点')));
      // 回合槽：规划/简报/世界状态段/游标/梗概/回响/最近剧情
      expect(user, contains('### 当前导演私密规划'));
      expect(user, contains('私密规划内容'));
      expect(user, contains('旧简报内容'));
      expect(user, contains('### 当前世界状态（你此前沉淀的要点）'));
      expect(user, contains('当前事件：寻宝'));
      expect(user, contains('【更早剧情梗概（旧史检查点，重建自公开剧情）】'));
      expect(user, contains('旧史梗概要点'));
      expect(user, contains('【旧史回响（与当前情境相关的更早剧情摘录）】'));
      expect(user, contains('[来源: 公开流 #0 · 用户] 我们把宝物埋在了老橡树下'));
      expect(user, contains('### 最近剧情'));
      expect(user, contains('[用户] 老橡树下的约定你还记得吗'));
    });

    test('导演 Agent 无 <director_update> 标签时 hasUpdate=false', () async {
      final llm = _MockDirectorLlm('只有思考，没有标签');
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());

      final result = await runDirectorAgent(
        llm: llm,
        config: const DirectorConfig(enabled: true),
        gateway: gw,
        context: ToolContext(db: db, sessionId: 'test'),
        history: [],
      );

      expect(result.hasUpdate, isFalse);
      expect(result.content, '只有思考，没有标签');
    });

    test('导演禁用时返回空结果', () async {
      final llm = _MockDirectorLlm('不应被调用');
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());

      final result = await runDirectorAgent(
        llm: llm,
        config: const DirectorConfig(enabled: false),
        gateway: gw,
        context: ToolContext(db: db, sessionId: 'test'),
        history: [],
      );

      expect(result.content, '');
      expect(result.hasUpdate, isFalse);
    });

    // ── 剧场模式 A5：不知情导演的隔离断言与产出 warn ──
    test('剧场模式：system 侧构造产物混入私密 needle → 发前断言硬失败', () async {
      final llm = _MockDirectorLlm('不应被调用');
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());

      await expectLater(
        runDirectorAgent(
          llm: llm,
          config: const DirectorConfig(
            enabled: true,
            // 构造产物（导演指令）携带成员卡私密文本——构造层被破坏才会触发。
            directorContent: '反派其实是主角的哥哥',
            knowledgeMode: DirectorKnowledgeMode.theater,
          ),
          gateway: gw,
          context: ToolContext(db: db, sessionId: 'test'),
          history: [],
          secretNeedles: secretNeedles('反派其实是主角的哥哥'),
        ),
        throwsA(isA<LeakException>()),
      );
    });

    test('剧场模式：产出命中私密 needle → leakWarnings 记 warn（非阻断）', () async {
      final llm = _MockDirectorLlm(
        '剧情分析…\n'
        '<director_update>\n'
        'brief: 有人说反派其实是主角的哥哥\n'
        '</director_update>',
      );
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());

      final result = await runDirectorAgent(
        llm: llm,
        config: const DirectorConfig(
          enabled: true,
          knowledgeMode: DirectorKnowledgeMode.theater,
        ),
        gateway: gw,
        context: ToolContext(db: db, sessionId: 'test'),
        history: [],
        secretNeedles: secretNeedles('反派其实是主角的哥哥'),
      );

      expect(result.hasUpdate, isTrue);
      expect(result.leakWarnings, isNotEmpty);
    });

    test('全知模式：私密出现在产出与指令中不告警（导演合法引用）', () async {
      final llm = _MockDirectorLlm(
        '<director_update>\n'
        'plan: 反派其实是主角的哥哥\n'
        'brief: ok\n'
        '</director_update>',
      );
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());

      final result = await runDirectorAgent(
        llm: llm,
        config: const DirectorConfig(
          enabled: true,
          directorContent: '反派其实是主角的哥哥',
        ),
        gateway: gw,
        context: ToolContext(db: db, sessionId: 'test'),
        history: [],
        secretNeedles: secretNeedles('反派其实是主角的哥哥'),
      );

      expect(result.hasUpdate, isTrue);
      expect(result.leakWarnings, isEmpty);
    });
  });

  group('gateway 权限 - director 角色强制 readonly', () {
    test('director 拒绝 mutate 工具', () {
      final gw = ToolGateway();
      gw.register(_MutateTool());
      const call = ToolCall(id: 'c1', name: 'write_state', arguments: {});
      final decision = gw.decide(call, AgentRole.director);
      expect(decision.allowed, isFalse);
      expect(decision.reason, contains('只读工具'));
    });
  });

  _b678Group();
}

/// 测试用 mutate 工具。
class _MutateTool extends Tool {
  @override
  String get name => 'write_state';

  @override
  String get description => '修改状态（测试用）';

  @override
  Map<String, dynamic> get parameters => {'type': 'object'};

  @override
  ToolCapability get capability => ToolCapability.mutate;

  @override
  Future<ToolExecutionResult> execute(
    Map<String, dynamic> args,
    ToolContext context,
  ) async {
    return ToolExecutionResult.success('state updated');
  }
}

// B6/B7/B8/C13：独立导演轮 prompt 的新段与新字段（C13 后分稳定槽/回合槽断言）。
void _b678Group() {
  group('B8 信息四源 + B7 prompt 注入（导演 Agent）', () {
    test('全知：四源/输出字段在稳定槽，世界状态/游标在回合槽', () {
      const config = DirectorConfig(
        enabled: true,
        worldState: '要点',
        currentEvent: '事件',
        currentLocation: '地点',
      );
      final system = buildDirectorAgentSystemPrompt(config);
      final turn = buildDirectorAgentTurnContext(config);
      // 稳定槽：四源 + 输出格式
      expect(system, contains('### 信息四源（不得混淆）'));
      expect(system, contains('剧情蓝图 = 未来意图'));
      expect(system, contains('world_state: 更新后的世界状态要点'));
      expect(system, contains('current_event: 一句话写明此刻正在进行的事'));
      expect(system, contains('current_location: 本回合主要场景所在地点'));
      expect(system, contains('超长会被拒收'));
      // 回合槽：世界状态/游标
      expect(turn, contains('### 当前世界状态（你此前沉淀的要点）'));
      expect(turn, contains('### 世界游标（此刻锚点）'));
      expect(turn, contains('当前地点：地点'));
    });

    test('theater：四源无蓝图条目（稳定槽），游标/世界状态照常注入（回合槽）', () {
      const config = DirectorConfig(
        enabled: true,
        knowledgeMode: DirectorKnowledgeMode.theater,
        worldState: '公开投影',
        currentEvent: '公开事件',
      );
      final system = buildDirectorAgentSystemPrompt(config);
      final turn = buildDirectorAgentTurnContext(config);
      expect(system, contains('### 信息四源（不得混淆）'));
      expect(system.contains('剧情蓝图 = 未来意图'), isFalse);
      expect(turn, contains('公开投影'));
      expect(turn, contains('当前事件：公开事件'));
    });

    test('B6 注入端：agent 回合槽旧蓝图超长截断 + 提示', () {
      final config = DirectorConfig(
          enabled: true, directorPlan: 'q' * (directorPlanMaxChars + 50));
      final turn = buildDirectorAgentTurnContext(config);
      expect(turn, contains('q' * directorPlanMaxChars));
      expect(turn.contains('q' * (directorPlanMaxChars + 1)), isFalse);
      expect(turn, contains('（过长已截断：可用 plan 整篇替换为精简版）'));
    });

    test('C12：梗概进回合槽（非空时），截断到 600 字', () {
      final config = DirectorConfig(
        enabled: true,
        directorMemory: '记' * 700,
      );
      final turn = buildDirectorAgentTurnContext(config);
      expect(turn, contains('【更早剧情梗概（旧史检查点，重建自公开剧情）】'));
      expect(turn, contains('（这是压缩摘要：细节以公开剧情流为准。）'));
      expect(turn.contains('记' * 601), isFalse);
      // 空梗概整段省略
      expect(buildDirectorAgentTurnContext(const DirectorConfig(enabled: true))
          .contains('更早剧情梗概'), isFalse);
    });
  });
}
