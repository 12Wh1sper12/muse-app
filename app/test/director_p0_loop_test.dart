import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/agent/director_agent.dart';
import 'package:muse_app/core/agent/gateway.dart';
import 'package:muse_app/core/agent/tool.dart';
import 'package:muse_app/core/agent/tools/builtin_readonly.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';

class _Llm extends LLMModel {
  final bool withTools;
  final StreamResult Function(int, CancelToken?) response;
  int calls = 0;
  _Llm(this.response, {this.withTools = true})
      : super(id: 'injected', label: 'injected');
  @override
  bool get supportsTools => withTools;
  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
          {LLMParams params = const LLMParams()}) =>
      const Stream.empty();
  @override
  Future<StreamResult> streamWithResult(List<Map<String, dynamic>> messages,
          {LLMParams params = const LLMParams(),
          void Function(String)? onToken,
          List<ToolDefinition>? tools,
          ToolChoiceConfig? toolChoice,
          CancelToken? cancelToken}) async =>
      response(++calls, cancelToken);
}

void main() {
  test(
      'legacy combined-director empty brief retains its previous patch semantics',
      () {
    const previous = DirectorConfig(enabled: true, agentBrief: 'previous');
    final update =
        parseDirectorUpdate('<director_update>\nbrief:\n</director_update>')!;
    expect(applyDirectorUpdate(previous, update).agentBrief, 'previous');
    expect(
        applyDirectorUpdate(previous, update, replaceAgentBrief: true)
            .agentBrief,
        '');
  });
  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());
  Future<DirectorAgentResult> run(
    _Llm llm, {
    CancelToken? token,
    bool enabled = true,
    bool emptyGateway = false,
    int maxRounds = 3,
    List<Map<String, dynamic>> history = const [],
  }) =>
      runDirectorAgent(
          llm: llm,
          config: DirectorConfig(enabled: enabled),
          gateway: ToolGateway()
            ..registerAll(emptyGateway ? [] : builtinReadonlyTools()),
          context: ToolContext(db: db, sessionId: 'p0'),
          history: history,
          cancelToken: token,
          maxRounds: maxRounds);

  for (final branch in ['no tool support', 'empty gateway', 'tool response']) {
    test(
        'cancel token reaches $branch and discards otherwise valid partial output',
        () async {
      final token = CancelToken();
      final llm = _Llm((_, actual) {
        expect(actual, same(token));
        actual!.cancel();
        return const StreamResult(
            content: '<director_update>\nbrief: visible\n</director_update>');
      }, withTools: branch != 'no tool support');
      final result =
          await run(llm, token: token, emptyGateway: branch == 'empty gateway');
      expect(result.status, DirectorRunStatus.cancelled);
      expect(result.hasUpdate, isFalse);
      expect(llm.calls, 1);
    });
  }

  test(
      'cancel at forced final round propagates token and discards final update',
      () async {
    final token = CancelToken();
    final llm = _Llm((round, actual) {
      expect(actual, same(token));
      if (round == 1) {
        return const StreamResult(toolCalls: [
          ToolCall(id: 'read', name: 'read_history', arguments: {'limit': 1})
        ]);
      }
      actual!.cancel();
      return const StreamResult(
          content: '<director_update>\nbrief: final\n</director_update>');
    });
    final result = await run(llm, token: token, maxRounds: 1);
    expect(result.status, DirectorRunStatus.cancelled);
    expect(result.hasUpdate, isFalse);
    expect(llm.calls, 2);
  });

  test('disabled director explicitly skips without provider call', () async {
    final llm = _Llm((_, __) => throw StateError('must not call'));
    expect((await run(llm, enabled: false)).status, DirectorRunStatus.skipped);
    expect(llm.calls, 0);
  });

  test('explicit empty brief is valid for covariant production history',
      () async {
    final llm = _Llm((_, __) => const StreamResult(
        content: '<director_update>\nbrief:\n</director_update>'));
    final result = await run(llm, history: <Map<String, String?>>[
      {'role': 'user', 'content': 'player'}
    ]);
    expect(result.status, DirectorRunStatus.success);
    expect(result.hasUpdate, isTrue);
    expect(result.update!.hasAgentBrief, isTrue);
    expect(result.update!.agentBrief, '');
  });

  test('missing brief is invalid even when private plan parses successfully',
      () async {
    final llm = _Llm((_, __) => const StreamResult(
        content: '<director_update>\nplan: private\n</director_update>'));
    final result = await run(llm);
    expect(result.status, DirectorRunStatus.invalidOutput);
    expect(result.hasUpdate, isFalse);
    expect(result.update!.directorPlan, 'private');
  });

  test('tool budget truncation cannot commit a director update', () async {
    final llm = _Llm((round, _) => round == 1
        ? const StreamResult(toolCalls: [
            ToolCall(id: 'read', name: 'read_history', arguments: {'limit': 1})
          ])
        : const StreamResult(
            content: '<director_update>\nbrief: final\n</director_update>'));
    final result = await run(llm, maxRounds: 1);
    expect(result.truncated, isTrue);
    expect(result.status, DirectorRunStatus.invalidOutput);
    expect(result.hasUpdate, isFalse);
  });
}
