// 阶段 2 单元测试：Agent 编排器 + 工具网关 + 内置工具。
//
// 覆盖：
// - ToolGateway 注册/裁决/权限裁剪
// - runAgentLoop 工具调用循环（mock LLM 模拟工具调用）
// - 内置只读工具（read_history/read_card/grep）
// - 向后兼容：不支持 tools 的 provider 走 legacy
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:muse_app/core/agent/gateway.dart';
import 'package:muse_app/core/agent/loop.dart';
import 'package:muse_app/core/agent/tool.dart';
import 'package:muse_app/core/agent/tools/builtin_readonly.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/chat/worldbook_snapshot.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/llm/providers.dart';

/// Mock LLM：按预设脚本返回响应（模拟工具调用循环）。
class _ScriptedLlm extends LLMModel {
  /// 预设响应脚本：每次 streamWithResult 返回下一项。
  final List<StreamResult> _script;
  int _callIndex = 0;

  _ScriptedLlm(this._script)
      : super(id: 'scripted', label: 'Scripted');

  @override
  bool get supportsTools => true;

  @override
  Stream<String> streamLegacy(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
  }) async* {
    yield _script.isNotEmpty ? _script.first.content : '';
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
    final result = _callIndex < _script.length
        ? _script[_callIndex]
        : const StreamResult(content: '');
    _callIndex++;
    if (result.content.isNotEmpty) onToken?.call(result.content);
    return result;
  }
}

/// Mock LLM：不支持工具调用（测试降级路径）。
class _NoToolsLlm extends LLMModel {
  final String response;
  _NoToolsLlm(this.response)
      : super(id: 'notools', label: 'NoTools');

  @override
  bool get supportsTools => false;

  @override
  Stream<String> streamLegacy(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
  }) async* {
    yield response;
  }
}

/// 测试用 echo 工具：返回参数原样。
class _EchoTool extends Tool {
  _EchoTool({this.result});

  final ToolExecutionResult? result;

  @override
  String get name => 'echo';

  @override
  String get description => '回显参数（测试用）';

  @override
  Map<String, dynamic> get parameters => {
        'type': 'object',
        'properties': {
          'message': {'type': 'string'},
        },
        'required': ['message'],
      };

  @override
  ToolCapability get capability => ToolCapability.readonly;

  @override
  Future<ToolExecutionResult> execute(
    Map<String, dynamic> args,
    ToolContext context,
  ) async {
    return result ??
        ToolExecutionResult.success('echo: ${args['message'] ?? ''}');
  }
}

/// 测试用 mutate 工具（测试权限裁决）。
class _MutateTool extends Tool {
  @override
  String get name => 'write_state';

  @override
  String get description => '修改状态（测试用 mutate 工具）';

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

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  group('ToolGateway', () {
    test('typed fatal errors take precedence over legacy error markers',
        () async {
      final fatal = StateError('stop the agent');
      final gateway = ToolGateway();
      const call = ToolCall(id: 'c1', name: 'echo', arguments: {});
      final context = ToolContext(db: db, sessionId: 'test');
      gateway.register(_EchoTool(result: ToolExecutionResult.fatal(
          fatal, 'worldbook_scope_invalid: legacy marker')));
      await expectLater(gateway.execute(call, AgentRole.body, context),
          throwsA(same(fatal)));

      for (final (marker, matcher) in [
        ('worldbook_scope_invalid:', isA<WorldbookScopeException>()),
        ('worldbook_snapshot_unavailable:', isA<WorldbookSnapshotException>()),
      ]) {
        gateway.register(_EchoTool(result: ToolExecutionResult.error(marker)));
        await expectLater(gateway.execute(call, AgentRole.body, context),
            throwsA(matcher));
      }
    });

    test('注册和注销工具', () {
      final gw = ToolGateway();
      final tool = _EchoTool();
      gw.register(tool);
      expect(gw.registeredNames, contains('echo'));

      gw.unregister('echo');
      expect(gw.registeredNames, isNot(contains('echo')));
    });

    test('registerAll 批量注册', () {
      final gw = ToolGateway();
      gw.registerAll([_EchoTool(), _MutateTool()]);
      expect(gw.registeredNames.length, 2);
    });

    test('decide 允许已注册工具', () {
      final gw = ToolGateway();
      gw.register(_EchoTool());
      const call = ToolCall(id: 'c1', name: 'echo', arguments: {});
      final decision = gw.decide(call, AgentRole.body);
      expect(decision.allowed, isTrue);
      expect(decision.tool, isNotNull);
    });

    test('decide 拒绝未知工具', () {
      final gw = ToolGateway();
      const call = ToolCall(id: 'c1', name: 'unknown', arguments: {});
      final decision = gw.decide(call, AgentRole.body);
      expect(decision.allowed, isFalse);
      expect(decision.reason, contains('未知工具'));
    });

    test('decide 按角色白名单拒绝', () {
      final gw = ToolGateway();
      gw.register(_EchoTool());
      gw.register(_MutateTool());
      // reviewer 只允许 echo
      gw.setRolePermissions(AgentRole.reviewer, {'echo'});

      const echoCall = ToolCall(id: 'c1', name: 'echo', arguments: {});
      const writeCall =
          ToolCall(id: 'c2', name: 'write_state', arguments: {});

      expect(gw.decide(echoCall, AgentRole.reviewer).allowed, isTrue);
      expect(gw.decide(writeCall, AgentRole.reviewer).allowed, isFalse);
      // body 未配置权限，默认允许所有
      expect(gw.decide(writeCall, AgentRole.body).allowed, isTrue);
    });

    test('decide reviewer 拒绝 mutate 工具（即使白名单允许）', () {
      final gw = ToolGateway();
      gw.register(_MutateTool());
      // 即使白名单允许，reviewer 也不能用 mutate 工具
      gw.setRolePermissions(AgentRole.reviewer, {'write_state'});

      const call = ToolCall(id: 'c1', name: 'write_state', arguments: {});
      final decision = gw.decide(call, AgentRole.reviewer);
      expect(decision.allowed, isFalse);
      expect(decision.reason, contains('只读工具'));
    });

    test('definitionsForRole 按角色裁剪', () {
      final gw = ToolGateway();
      gw.registerAll([_EchoTool(), _MutateTool()]);
      gw.setRolePermissions(AgentRole.reviewer, {'echo'});

      final reviewerDefs = gw.definitionsForRole(AgentRole.reviewer);
      expect(reviewerDefs.length, 1);
      expect(reviewerDefs.first.name, 'echo');

      final bodyDefs = gw.definitionsForRole(AgentRole.body);
      expect(bodyDefs.length, 2); // body 无限制
    });

    test('execute 成功执行', () async {
      final gw = ToolGateway();
      gw.register(_EchoTool());
      const call = ToolCall(
        id: 'c1',
        name: 'echo',
        arguments: {'message': 'hello'},
      );
      final context = ToolContext(db: db, sessionId: 'test');
      final result = await gw.execute(call, AgentRole.body, context);
      expect(result.isError, isFalse);
      expect(result.content, 'echo: hello');
      expect(result.toolCallId, 'c1');
    });

    test('execute 拒绝时返回 error 结果', () async {
      final gw = ToolGateway();
      const call = ToolCall(id: 'c1', name: 'unknown', arguments: {});
      final context = ToolContext(db: db, sessionId: 'test');
      final result = await gw.execute(call, AgentRole.body, context);
      expect(result.isError, isTrue);
      expect(result.content, contains('被拒绝'));
    });
  });

  group('runAgentLoop', () {
    test('无工具调用：直接返回最终回复', () async {
      final llm = _ScriptedLlm([
        const StreamResult(content: '这是最终回复'),
      ]);
      final gw = ToolGateway();
      final context = ToolContext(db: db, sessionId: 'test');
      final messages = <Map<String, dynamic>>[
        {'role': 'user', 'content': '你好'}
      ];

      final result = await runAgentLoop(
        llm: llm,
        messages: messages,
        gateway: gw,
        role: AgentRole.body,
        context: context,
      );

      expect(result.content, '这是最终回复');
      expect(result.rounds.length, 1);
      expect(result.rounds.first.isFinal, isTrue);
      expect(result.truncated, isFalse);
    });

    test('单轮工具调用：LLM 调工具后给最终回复', () async {
      final llm = _ScriptedLlm([
        const StreamResult(
          content: '',
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'echo',
              arguments: {'message': 'test'},
            ),
          ],
          stopReason: StopReason.toolUse,
        ),
        const StreamResult(content: '工具返回：echo: test'),
      ]);
      final gw = ToolGateway();
      gw.register(_EchoTool());
      final context = ToolContext(db: db, sessionId: 'test');
      final messages = <Map<String, dynamic>>[
        {'role': 'user', 'content': '调用 echo 工具'}
      ];

      final result = await runAgentLoop(
        llm: llm,
        messages: messages,
        gateway: gw,
        role: AgentRole.body,
        context: context,
      );

      expect(result.content, '工具返回：echo: test');
      expect(result.rounds.length, 2);
      expect(result.rounds[0].toolCalls.length, 1);
      expect(result.rounds[0].toolResults.length, 1);
      expect(result.rounds[0].toolResults.first.content, 'echo: test');
      expect(result.rounds[1].isFinal, isTrue);
      // messages 应包含 assistant + tool 消息
      expect(messages.length, 4); // user + assistant(tool_calls) + tool + assistant(最终)
    });

    test('maxRounds 截断：LLM 持续调工具', () async {
      // LLM 每轮都调工具，永不停止
      const infiniteToolCall = StreamResult(
        content: '中间草稿',
        toolCalls: [
          const ToolCall(
            id: 'call_loop',
            name: 'echo',
            arguments: {'message': 'loop'},
          ),
        ],
        stopReason: StopReason.toolUse,
      );
      final llm = _ScriptedLlm([
        ...List.filled(3, infiniteToolCall),
        const StreamResult(content: '最终回复'),
      ]);
      final gw = ToolGateway();
      gw.register(_EchoTool());
      final context = ToolContext(db: db, sessionId: 'test');
      final tokens = <String>[];

      final result = await runAgentLoop(
        llm: llm,
        messages: [{'role': 'user', 'content': 'test'}],
        gateway: gw,
        role: AgentRole.body,
        context: context,
        maxRounds: 3,
        onToken: tokens.add,
      );

      expect(result.truncated, isTrue);
      // 3 轮工具调用 + 1 轮强制最终回复
      expect(result.rounds.length, 4);
      expect(tokens, ['最终回复']);
    });

    test('附录-8：maxRounds<=0 不抛 StateError（钳到 1 轮）', () async {
      final llm = _ScriptedLlm([
        const StreamResult(content: '一轮回复'),
      ]);
      final gw = ToolGateway();
      gw.register(_EchoTool());
      final context = ToolContext(db: db, sessionId: 'test');

      // 修复前：循环体不执行，收尾 rounds.last 抛 StateError
      final result = await runAgentLoop(
        llm: llm,
        messages: [{'role': 'user', 'content': 'test'}],
        gateway: gw,
        role: AgentRole.body,
        context: context,
        maxRounds: 0,
      );
      expect(result.content, '一轮回复');
      expect(result.rounds, isNotEmpty);
    });

    test('不支持 tools 的 provider 走 legacy', () async {
      final llm = _NoToolsLlm('legacy 回复');
      final gw = ToolGateway();
      gw.register(_EchoTool());
      final context = ToolContext(db: db, sessionId: 'test');
      final tokens = <String>[];

      final result = await runAgentLoop(
        llm: llm,
        messages: [{'role': 'user', 'content': 'test'}],
        gateway: gw,
        role: AgentRole.body,
        context: context,
        onToken: tokens.add,
      );

      expect(result.content, 'legacy 回复');
      expect(result.rounds.length, 1);
      expect(tokens, ['legacy 回复']);
    });

    test('无可用工具时走单次 complete', () async {
      final llm = _ScriptedLlm([
        const StreamResult(content: '无工具也能回复'),
      ]);
      final gw = ToolGateway(); // 未注册任何工具
      final context = ToolContext(db: db, sessionId: 'test');
      final tokens = <String>[];

      final result = await runAgentLoop(
        llm: llm,
        messages: [{'role': 'user', 'content': 'test'}],
        gateway: gw,
        role: AgentRole.body,
        context: context,
        onToken: tokens.add,
      );

      expect(result.content, '无工具也能回复');
      expect(tokens, ['无工具也能回复']);
    });

    test('T3-16（P0）：Anthropic 多轮工具回路消息格式转换接线', () async {
      final requests = <Map<String, dynamic>>[];
      var callCount = 0;
      final client = MockClient((req) async {
        callCount++;
        requests.add(jsonDecode(req.body) as Map<String, dynamic>);
        if (callCount == 1) {
          // 第一轮：LLM 发起 tool_use（Anthropic 流式事件）
          return http.Response(
              'data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"tu_1","name":"echo"}}\n\n'
              'data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\\"message\\":\\"hi\\"}"}}\n\n'
              'data: {"type":"content_block_stop","index":0}\n\n'
              'data: {"type":"message_delta","delta":{"stop_reason":"tool_use"}}\n\n',
              200);
        }
        // 第二轮：纯文本最终回复（Response.bytes：默认 latin1 装不下中文）
        return http.Response.bytes(
            utf8.encode(
                'data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"最终回复"}}\n\n'
                'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}\n\n'),
            200);
      });
      final p = AnthropicProvider(
          id: 'a', label: 'A', model: 'c', apiKey: 'k', httpClient: client);
      final gw = ToolGateway()..register(_EchoTool());
      final context = ToolContext(db: db, sessionId: 'test');

      final result = await runAgentLoop(
        llm: p,
        messages: [
          {'role': 'user', 'content': '调 echo'}
        ],
        gateway: gw,
        role: AgentRole.body,
        context: context,
      );

      // 修复前：第二轮请求带 OpenAI 格式 tool_calls/role:tool，Anthropic 必 400
      expect(result.content, '最终回复');
      expect(callCount, 2);

      // 第一轮请求：tools 用 Anthropic input_schema 格式
      final tools = requests[0]['tools'] as List;
      expect((tools.first as Map).containsKey('input_schema'), isTrue);

      // 第二轮请求：无 OpenAI 残留（tool_calls 键 / role:tool）
      final msgs = requests[1]['messages'] as List;
      for (final m in msgs) {
        final mm = m as Map;
        expect(mm.containsKey('tool_calls'), isFalse,
            reason: 'tool_calls 是 OpenAI 格式，Anthropic 会 400');
        expect(mm['role'], isNot('tool'),
            reason: 'role:tool 是 OpenAI 格式，Anthropic 会 400');
      }

      // assistant 消息：tool_use content block
      final assistant = msgs[1] as Map;
      expect(assistant['role'], 'assistant');
      final blocks = assistant['content'] as List;
      expect(blocks.first['type'], 'tool_use');
      expect(blocks.first['id'], 'tu_1');
      expect(blocks.first['name'], 'echo');
      expect(blocks.first['input'], {'message': 'hi'});

      // 工具结果：tool_result block 打包进 user 消息
      final toolResultMsg = msgs[2] as Map;
      expect(toolResultMsg['role'], 'user');
      final resultBlocks = toolResultMsg['content'] as List;
      expect(resultBlocks.first['type'], 'tool_result');
      expect(resultBlocks.first['tool_use_id'], 'tu_1');
      expect(resultBlocks.first['content'], 'echo: hi');
    });
  });

  group('内置只读工具', () {
    test('builtinReadonlyTools 返回 4 个工具', () {
      final tools = builtinReadonlyTools();
      expect(tools.length, 4);
      expect(tools.map((t) => t.name).toList(),
          containsAll(['read_history', 'read_card', 'read_lore', 'grep']));
      // 全部是 readonly
      for (final t in tools) {
        expect(t.capability, ToolCapability.readonly);
      }
    });

    test('read_history 读会话消息', () async {
      // 准备数据：建会话 + 2 条消息
      await db.into(db.conversations).insert(
          ConversationsCompanion.insert(id: 's1'));
      await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'm1',
        sessionId: 's1',
        role: 'user',
        content: const Value('用户消息'),
        storyLineId: const Value('main'),
      ));
      await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'm2',
        sessionId: 's1',
        role: 'assistant',
        content: const Value('AI 回复'),
        characterId: const Value('char1'),
        storyLineId: const Value('main'),
      ));

      final tool = ReadHistoryTool();
      final context = ToolContext(db: db, sessionId: 's1');
      final result = await tool.execute({}, context);

      expect(result.isError, isFalse);
      expect(result.content, contains('用户消息'));
      expect(result.content, contains('AI 回复'));
    });

    test('read_history 空会话', () async {
      await db.into(db.conversations).insert(
          ConversationsCompanion.insert(id: 'empty'));
      final tool = ReadHistoryTool();
      final context = ToolContext(db: db, sessionId: 'empty');
      final result = await tool.execute({}, context);
      expect(result.content, '无历史消息');
    });

    test('read_card 读角色卡', () async {
      await db.into(db.characterCards).insert(
          CharacterCardsCompanion.insert(
              id: 'c1',
              name: '艾莉',
              data: const Value('{"name":"艾莉","description":"精灵法师","personality":"冷静"}')));

      final tool = ReadCardTool();
      final context = ToolContext(db: db, sessionId: 's1');
      final result = await tool.execute({'card_id': 'c1'}, context);

      expect(result.isError, isFalse);
      expect(result.content, contains('艾莉'));
      expect(result.content, contains('精灵法师'));
    });

    test('read_card 不存在的卡', () async {
      final tool = ReadCardTool();
      final context = ToolContext(db: db, sessionId: 's1');
      final result = await tool.execute({'card_id': 'no_such'}, context);
      expect(result.isError, isTrue);
      expect(result.content, contains('不存在'));
    });

    test('read_card 缺参数', () async {
      final tool = ReadCardTool();
      final context = ToolContext(db: db, sessionId: 's1');
      final result = await tool.execute({}, context);
      expect(result.isError, isTrue);
      expect(result.content, contains('card_id'));
    });

    test('grep 检索破折号', () async {
      final tool = GrepTool();
      final context = ToolContext(db: db, sessionId: 's1');
      final result = await tool.execute({
        'pattern': '——',
        'text': '这是第一行\n这行有——破折号\n第三行没有',
      }, context);

      expect(result.isError, isFalse);
      expect(result.content, contains('1 处匹配'));
      expect(result.content, contains('破折号'));
    });

    test('grep 无匹配', () async {
      final tool = GrepTool();
      final context = ToolContext(db: db, sessionId: 's1');
      final result = await tool.execute({
        'pattern': '不存在的内容',
        'text': '这是一段文本',
      }, context);
      expect(result.content, '无匹配');
    });

    test('grep 无效正则', () async {
      final tool = GrepTool();
      final context = ToolContext(db: db, sessionId: 's1');
      final result = await tool.execute({
        'pattern': '[invalid',
        'text': 'test',
      }, context);
      expect(result.isError, isTrue);
      expect(result.content, contains('正则表达式无效'));
    });

    test('grep 缺 pattern 参数', () async {
      final tool = GrepTool();
      final context = ToolContext(db: db, sessionId: 's1');
      final result = await tool.execute({}, context);
      expect(result.isError, isTrue);
      expect(result.content, contains('pattern'));
    });

    test('read_lore 读世界书', () async {
      await db.into(db.worldbooks).insert(WorldbooksCompanion.insert(
            id: 'w1',
            name: '世界观设定',
            entries: const Value(
                '[{"keys":"城堡","content":"千年古堡","comment":"主场景"}]'),
          ));
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: 's1',
            worldbookIds: const Value('["w1"]'),
          ));

      final tool = ReadLoreTool();
      final context = ToolContext(db: db, sessionId: 's1');
      final result = await tool.execute({}, context);

      expect(result.isError, isFalse);
      expect(result.content, contains('城堡'));
      expect(result.content, contains('千年古堡'));
    });

    test('read_lore 关键词过滤', () async {
      await db.into(db.worldbooks).insert(WorldbooksCompanion.insert(
            id: 'w1',
            name: '设定集',
            entries: const Value(
                '[{"keys":"城堡","content":"古堡"},{"keys":"森林","content":"迷雾森林"}]'),
          ));
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: 's1',
            worldbookIds: const Value('["w1"]'),
          ));

      final tool = ReadLoreTool();
      final context = ToolContext(db: db, sessionId: 's1');
      final result = await tool.execute({'keyword': '森林'}, context);

      expect(result.isError, isFalse);
      expect(result.content, contains('迷雾森林'));
      expect(result.content, isNot(contains('古堡')));
    });
  });

  group('AgentRole 权限集成', () {
    test('reviewer 不能执行 mutate 工具', () async {
      final gw = ToolGateway();
      gw.registerAll([_EchoTool(), _MutateTool()]);
      final context = ToolContext(db: db, sessionId: 'test');

      const writeCall = ToolCall(
          id: 'c1', name: 'write_state', arguments: {});
      final result = await gw.execute(writeCall, AgentRole.reviewer, context);
      expect(result.isError, isTrue);
      expect(result.content, contains('只读工具'));
    });

    test('body 可以执行 mutate 工具', () async {
      final gw = ToolGateway();
      gw.registerAll([_EchoTool(), _MutateTool()]);
      final context = ToolContext(db: db, sessionId: 'test');

      const writeCall = ToolCall(
          id: 'c1', name: 'write_state', arguments: {});
      final result = await gw.execute(writeCall, AgentRole.body, context);
      expect(result.isError, isFalse);
      expect(result.content, 'state updated');
    });
  });
}
