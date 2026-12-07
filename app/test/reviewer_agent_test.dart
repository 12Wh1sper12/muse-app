// 阶段 4 集成测试：reviewer 子 Agent 工具循环。
//
// 覆盖：
// - runReviewerAgent 单轮工具调用（调 read_card 后给结论）
// - runReviewerAgent 多轮工具调用（调 read_card + read_history）
// - runReviewerAgent 无工具调用（直接给结论，toolTrace 为空）
// - runReviewerAgent 降级（provider 不支持 tools 时走 runReviewer）
// - runReviewerAgent 空内容（直接返回 pass）
// - ReviewResult.toolTrace 序列化/反序列化
// - buildReviewerSystemPrompt enableTools 切换
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/agent/gateway.dart';
import 'package:muse_app/core/agent/tool.dart';
import 'package:muse_app/core/agent/tools/builtin_readonly.dart';
import 'package:muse_app/core/chat/reviewer.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/llm/tool_call.dart';

/// Mock LLM：按预设脚本返回响应（模拟 reviewer 工具调用循环）。
class _ScriptedReviewerLlm extends LLMModel {
  final List<StreamResult> _script;
  int _callIndex = 0;

  _ScriptedReviewerLlm(this._script)
      : super(id: 'scripted-reviewer', label: 'Scripted Reviewer');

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
class _NoToolsReviewerLlm extends LLMModel {
  final String response;
  _NoToolsReviewerLlm(this.response)
      : super(id: 'notools-reviewer', label: 'NoTools Reviewer');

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

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  group('buildReviewerSystemPrompt', () {
    test('enableTools=false 不含工具说明', () {
      final prompt = buildReviewerSystemPrompt(
        characterName: '艾莉',
        enableTools: false,
      );
      expect(prompt, isNot(contains('可用工具')));
      expect(prompt, contains('艾莉'));
    });

    test('enableTools=true 含工具说明', () {
      final prompt = buildReviewerSystemPrompt(enableTools: true);
      expect(prompt, contains('可用工具'));
      expect(prompt, contains('read_history'));
      expect(prompt, contains('read_card'));
      expect(prompt, contains('grep'));
    });
  });

  group('ReviewResult.toolTrace', () {
    test('toJson 含 tool_trace', () {
      const result = ReviewResult(
        severity: ReviewSeverity.major,
        summary: '设定不一致',
        details: '角色表现出知道不该知道的信息',
        toolTrace: [
          {'tool': 'read_card', 'round': 1},
          {'tool': 'read_history', 'round': 2},
        ],
      );
      final json = result.toJson();
      expect(json['tool_trace'], isNotNull);
      expect((json['tool_trace'] as List).length, 2);
    });

    test('toJson 无 toolTrace 时不包含 tool_trace 键', () {
      const result = ReviewResult(severity: ReviewSeverity.pass);
      final json = result.toJson();
      expect(json.containsKey('tool_trace'), isFalse);
    });

    test('fromJson 解析 tool_trace', () {
      final result = ReviewResult.fromJson({
        'severity': 'major',
        'summary': '问题',
        'details': '详情',
        'tool_trace': [
          {'tool': 'grep', 'round': 1},
        ],
      });
      expect(result.toolTrace.length, 1);
      expect(result.toolTrace.first['tool'], 'grep');
    });

    test('fromJson 无 tool_trace 时默认空列表', () {
      final result = ReviewResult.fromJson({
        'severity': 'pass',
        'summary': '',
        'details': '',
      });
      expect(result.toolTrace, isEmpty);
    });
  });

  group('runReviewerAgent', () {
    test('单轮工具调用：调 read_card 后给 JSON 结论', () async {
      // 准备角色卡数据
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
            id: 'c1',
            name: '艾莉',
            data: const Value(
                '{"name":"艾莉","description":"冷静的精灵法师","personality":"冷静"}'),
          ));

      final llm = _ScriptedReviewerLlm([
        // 第一轮：调工具
        const StreamResult(
          content: '',
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'read_card',
              arguments: {'card_id': 'c1'},
            ),
          ],
          stopReason: StopReason.toolUse,
        ),
        // 第二轮：最终 JSON 结论
        const StreamResult(
          content:
              '{"severity":"major","summary":"角色表现出不冷静","details":"艾莉应冷静，但回复中表现出慌张"}',
        ),
      ]);
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());
      final context = ToolContext(db: db, sessionId: 'test');

      final result = await runReviewerAgent(
        llm: llm,
        content: '我...我不知道该怎么办！好害怕！',
        gateway: gw,
        context: context,
        characterName: '艾莉',
      );

      expect(result.severity, ReviewSeverity.major);
      expect(result.summary, contains('不冷静'));
      expect(result.toolTrace.length, 1);
      expect(result.toolTrace.first['tool'], 'read_card');
      expect(result.toolTrace.first['round'], 1);
    });

    test('多轮工具调用：调 read_card + read_history', () async {
      // 准备数据
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
            id: 'c1',
            name: '艾莉',
            data: const Value('{"name":"艾莉","description":"精灵法师"}'),
          ));
      await db.into(db.conversations)
          .insert(ConversationsCompanion.insert(id: 's1'));
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'm1',
            sessionId: 's1',
            role: 'user',
            content: const Value('你好'),
            storyLineId: const Value('main'),
          ));

      final llm = _ScriptedReviewerLlm([
        // 第一轮：调 read_card
        const StreamResult(
          content: '',
          toolCalls: [
            ToolCall(
                id: 'call_1',
                name: 'read_card',
                arguments: {'card_id': 'c1'}),
          ],
          stopReason: StopReason.toolUse,
        ),
        // 第二轮：调 read_history
        const StreamResult(
          content: '',
          toolCalls: [
            ToolCall(
                id: 'call_2',
                name: 'read_history',
                arguments: {'limit': 5}),
          ],
          stopReason: StopReason.toolUse,
        ),
        // 第三轮：最终结论
        const StreamResult(
          content:
              '{"severity":"pass","summary":"无问题","details":""}',
        ),
      ]);
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());
      final context = ToolContext(db: db, sessionId: 's1');

      final result = await runReviewerAgent(
        llm: llm,
        content: '你好，旅行者。',
        gateway: gw,
        context: context,
      );

      expect(result.severity, ReviewSeverity.pass);
      expect(result.toolTrace.length, 2);
      expect(result.toolTrace[0]['tool'], 'read_card');
      expect(result.toolTrace[0]['round'], 1);
      expect(result.toolTrace[1]['tool'], 'read_history');
      expect(result.toolTrace[1]['round'], 2);
    });

    test('无工具调用：直接给 JSON 结论，toolTrace 为空', () async {
      final llm = _ScriptedReviewerLlm([
        const StreamResult(
          content:
              '{"severity":"minor","summary":"含禁用句式","details":"包含破折号"}',
        ),
      ]);
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());
      final context = ToolContext(db: db, sessionId: 'test');

      final result = await runReviewerAgent(
        llm: llm,
        content: '这是——测试',
        gateway: gw,
        context: context,
      );

      expect(result.severity, ReviewSeverity.minor);
      expect(result.toolTrace, isEmpty);
    });

    test('降级：provider 不支持 tools 走 runReviewer', () async {
      final llm = _NoToolsReviewerLlm(
        '{"severity":"pass","summary":"无问题","details":""}',
      );
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());
      final context = ToolContext(db: db, sessionId: 'test');

      final result = await runReviewerAgent(
        llm: llm,
        content: '测试内容',
        gateway: gw,
        context: context,
      );

      expect(result.severity, ReviewSeverity.pass);
      expect(result.toolTrace, isEmpty); // 降级路径无工具轨迹
    });

    test('空内容直接返回 pass', () async {
      final llm = _ScriptedReviewerLlm([]);
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());
      final context = ToolContext(db: db, sessionId: 'test');

      final result = await runReviewerAgent(
        llm: llm,
        content: '   ',
        gateway: gw,
        context: context,
      );

      expect(result.severity, ReviewSeverity.pass);
      expect(result.toolTrace, isEmpty);
    });

    test('maxRounds 限制工具调用轮次', () async {
      // LLM 永远调工具，不给出最终结论
      const infiniteToolCall = StreamResult(
        content: '',
        toolCalls: [
          const ToolCall(
              id: 'call_loop',
              name: 'read_history',
              arguments: {}),
        ],
        stopReason: StopReason.toolUse,
      );
      final llm =
          _ScriptedReviewerLlm(List.filled(10, infiniteToolCall));
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());
      final context = ToolContext(db: db, sessionId: 'test');

      final result = await runReviewerAgent(
        llm: llm,
        content: '测试',
        gateway: gw,
        context: context,
        maxRounds: 2,
      );

      // maxRounds=2，2 轮工具调用后强制收尾
      // toolTrace 应记录 2 次工具调用
      expect(result.toolTrace.length, 2);
    });

    test('LLM 返回非 JSON 时容错解析', () async {
      final llm = _ScriptedReviewerLlm([
        const StreamResult(content: '这显然是严重问题，critical 级别'),
      ]);
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());
      final context = ToolContext(db: db, sessionId: 'test');

      final result = await runReviewerAgent(
        llm: llm,
        content: '测试',
        gateway: gw,
        context: context,
      );

      // 容错解析：含 "critical" 关键词
      expect(result.severity, ReviewSeverity.critical);
    });
  });

  group('runReviewerAgent 权限', () {
    test('reviewer 调用 mutate 工具被拒绝（通过 gateway 裁剪）', () async {
      // 注册 mutate 工具，但 reviewer 角色应被 gateway 拒绝
      final llm = _ScriptedReviewerLlm([
        const StreamResult(
          content: '',
          toolCalls: [
            ToolCall(
                id: 'call_1',
                name: 'write_state',
                arguments: {}),
          ],
          stopReason: StopReason.toolUse,
        ),
        const StreamResult(
            content:
                '{"severity":"pass","summary":"无问题","details":""}'),
      ]);
      final gw = ToolGateway()..registerAll(builtinReadonlyTools());
      // 不注册 write_state，但即使注册了 reviewer 也无权调用
      final context = ToolContext(db: db, sessionId: 'test');

      final result = await runReviewerAgent(
        llm: llm,
        content: '测试',
        gateway: gw,
        context: context,
      );

      // write_state 未注册，gateway 返回 error 结果给 LLM
      // LLM 第二轮给出 pass 结论
      expect(result.severity, ReviewSeverity.pass);
      // toolTrace 仍记录了调用尝试（虽然被拒绝）
      expect(result.toolTrace.length, 1);
    });
  });
}
