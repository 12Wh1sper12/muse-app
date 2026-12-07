import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/agent/gateway.dart';
import 'package:muse_app/core/agent/projection.dart';
import 'package:muse_app/core/agent/tool.dart';
import 'package:muse_app/core/agent/tools/builtin_readonly.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/provider_contract.dart';
import 'package:muse_app/core/llm/providers.dart';
import 'package:muse_app/core/llm/tool_call.dart';
import 'package:muse_app/core/turn_run_protocol.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  AgentProjection projection({
    AgentProjectionRole role = AgentProjectionRole.reviewer,
    AgentVisibility visibility = AgentVisibility.publicOnly,
    Iterable<String> cards = const ['c1'],
    Iterable<String> worldbooks = const ['w1'],
    Iterable<String> history = const ['m1'],
    bool includePrivate = false,
  }) =>
      AgentProjection(
        sessionId: 's1',
        storyLineId: 'main',
        role: role,
        visibility: visibility,
        allowedCardIds: cards,
        allowedWorldbookIds: worldbooks,
        allowedHistoryIds: history,
        includePrivate: includePrivate,
        baseRevision: const TurnRevision(session: 2, storyLine: 3),
      );

  test('projection carries immutable scope and rejects out of range ids', () {
    final p = projection();
    expect(p.toJson()['session_id'], 's1');
    expect(p.toJson()['base_revision'], {'session': 2, 'story_line': 3});
    expect(() => p.requireCard('c2'), throwsA(isA<CapabilityScopeViolation>()));
    expect(() => p.requireStoryLine('branch'),
        throwsA(isA<CapabilityScopeViolation>()));
    expect(p.allowedCardIds, isA<Set<String>>());
    expect(() => p.allowedCardIds.add('c2'), throwsUnsupportedError);
  });

  test('read_history is bounded by session, line and history ids', () async {
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's1',
          memberIds: const Value('["c1"]'),
        ));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm1',
          sessionId: 's1',
          role: 'user',
          content: const Value('公开主线'),
        ));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm2',
          sessionId: 's1',
          role: 'user',
          content: const Value('越线秘密'),
          storyLineId: const Value('branch'),
        ));
    final tool = ReadHistoryTool();
    final context = ToolContext.scoped(db: db, projection: projection());

    final ok = await tool.execute({}, context);
    expect(ok.isError, isFalse);
    expect(ok.content, contains('公开主线'));
    expect(ok.content, isNot(contains('越线秘密')));

    await expectLater(tool.execute({'story_line_id': 'branch'}, context),
        throwsA(isA<CapabilityScopeViolation>()));
  });

  test('read_card only exposes allowed member and private switch', () async {
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's1',
          memberIds: const Value('["c1","c2"]'),
        ));
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: 'c1',
          name: 'A',
          data: const Value('{"name":"A","private":"secret-a"}'),
        ));
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: 'c2',
          name: 'B',
          data: const Value('{"name":"B","private":"secret-b"}'),
        ));

    final publicContext = ToolContext.scoped(db: db, projection: projection());
    final publicCard =
        await ReadCardTool().execute({'card_id': 'c1'}, publicContext);
    expect(publicCard.isError, isFalse);
    expect(publicCard.content, isNot(contains('secret-a')));
    await expectLater(ReadCardTool().execute({'card_id': 'c2'}, publicContext),
        throwsA(isA<CapabilityScopeViolation>()));

    final omniscient = ToolContext.scoped(
      db: db,
      projection: projection(
        role: AgentProjectionRole.director,
        visibility: AgentVisibility.omniscient,
        includePrivate: true,
      ),
    );
    final privateCard =
        await ReadCardTool().execute({'card_id': 'c1'}, omniscient);
    expect(privateCard.isError, isFalse);
    expect(privateCard.content, contains('secret-a'));
  });

  test('an empty history allowlist still denies read_history and grep',
      () async {
    await db
        .into(db.conversations)
        .insert(ConversationsCompanion.insert(id: 's1'));
    final context =
        ToolContext.scoped(db: db, projection: projection(history: []));
    final violation = throwsA(isA<CapabilityScopeViolation>());
    for (final hasHistory in [false, true]) {
      if (hasHistory) {
        await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'm1',
            sessionId: 's1',
            role: 'user',
            content: const Value('denied')));
      }
      await expectLater(ReadHistoryTool().execute({}, context), violation);
      await expectLater(
          GrepTool().execute({'pattern': '.*'}, context), violation);
    }
  });

  for (final (bindings, diagnostic) in [
    ('{}', '会话资料绑定无效'),
    ('{"c1":"missing"}', '角色卡绑定或归属无效'),
  ]) {
    test('read_card fails closed on $diagnostic only for scoped reads',
        () async {
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's1',
          memberIds: const Value('["c1"]'),
          memoryScope: const Value('independent'),
          memberRevisions: Value(bindings)));
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: 'c1',
          name: 'Unbound card',
          data: const Value('{"private":"PRIVATE_CARD"}')));
      final context = ToolContext.scoped(db: db, projection: projection());
      final legacy = ToolContext(db: db, sessionId: 's1');
      final tool = ReadCardTool();
      const args = {'card_id': 'c1'};
      await expectLater(
          tool.execute(args, context),
          throwsA(isA<CapabilityScopeViolation>()
              .having((error) => error.message, 'message', diagnostic)));
      final result = await tool.execute(args, legacy);
      expect(result.isError, isTrue);
      expect(result.content, '读取被拒绝：$diagnostic');
    });
  }

  test('gateway rejects a role that does not match a scoped projection',
      () async {
    final gateway = ToolGateway()..register(ReadHistoryTool());
    final context = ToolContext.scoped(db: db, projection: projection());
    const call = ToolCall(id: 'call-1', name: 'read_history', arguments: {});
    await expectLater(gateway.execute(call, AgentRole.director, context),
        throwsA(isA<CapabilityScopeViolation>()));
  });

  test(
      'provider adapter binds run/attempt/scope/revision and stays provisional',
      () async {
    final p = projection(role: AgentProjectionRole.director);
    final binding = ProviderBinding(
      runId: 'run-1',
      attemptId: 'attempt-1',
      projection: p,
      baseRevision: p.baseRevision,
    );
    final request = ProviderRequest(
      binding: binding,
      messages: const [
        {'role': 'user', 'content': 'hello'},
      ],
    );
    final response = await LegacyLlmProviderAdapter(
      MockProvider(id: 'mock', label: 'mock'),
    ).complete(request);
    expect(response.provisional, isTrue);
    expect(response.binding.runId, 'run-1');
    expect(response.binding.attemptId, 'attempt-1');

    expect(
      () => ProviderResponse(binding: binding, provisional: false),
      throwsA(isA<ProviderContractViolation>()),
    );
    final other = ProviderBinding(
      runId: 'run-2',
      attemptId: 'attempt-1',
      projection: p,
      baseRevision: p.baseRevision,
    );
    expect(
      () => ProviderResponse(binding: other).validateFor(request),
      throwsA(isA<ProviderContractViolation>()),
    );
  });

  test('private reviewer projection is rejected at construction boundary', () {
    final p = projection(
      includePrivate: true,
      visibility: AgentVisibility.privateScoped,
    );
    expect(p.isWellFormed, isFalse);
    expect(() => ToolContext.scoped(db: db, projection: p),
        throwsA(isA<CapabilityScopeViolation>()));
  });
}
