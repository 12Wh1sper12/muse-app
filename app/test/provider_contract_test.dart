import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/agent/projection.dart';
import 'package:muse_app/core/llm/provider_contract.dart';
import 'package:muse_app/core/llm/providers.dart';
import 'package:muse_app/core/turn_run_protocol.dart';

void main() {
  AgentProjection projection({
    AgentProjectionRole role = AgentProjectionRole.director,
    AgentVisibility visibility = AgentVisibility.omniscient,
    bool includePrivate = true,
    Iterable<String> cards = const ['card-1'],
    Iterable<String> lore = const ['book-1'],
    Iterable<String> history = const ['message-1'],
    TurnRevision revision = const TurnRevision(session: 4, storyLine: 7),
  }) =>
      AgentProjection(
        sessionId: 'session-1',
        storyLineId: 'line-1',
        role: role,
        visibility: visibility,
        includePrivate: includePrivate,
        allowedCardIds: cards,
        allowedWorldbookIds: lore,
        allowedHistoryIds: history,
        baseRevision: revision,
      );

  test('request and provisional response carry the complete envelope', () {
    final p = projection();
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
    final response = ProviderResponse(binding: binding, content: 'draft');

    expect(request.toJson()['run_id'], 'run-1');
    expect(request.toJson()['attempt_id'], 'attempt-1');
    expect(request.toJson()['scope'], p.toJson());
    expect(request.toJson()['base_revision'], {
      'session': 4,
      'story_line': 7,
    });

    final envelope = response.toJson();
    expect(envelope['run_id'], 'run-1');
    expect(envelope['attempt_id'], 'attempt-1');
    expect(envelope['scope'], p.toJson());
    expect(envelope['base_revision'], {
      'session': 4,
      'story_line': 7,
    });
    expect(envelope['provisional'], isTrue);
    expect(envelope['content'], 'draft');
  });

  test('invalid identity and revision fail closed before provider work', () {
    final p = projection();
    expect(
      () => ProviderRequest(
        binding: ProviderBinding(
          runId: '',
          attemptId: 'attempt-1',
          projection: p,
          baseRevision: p.baseRevision,
        ),
        messages: const [],
      ),
      throwsA(isA<ProviderContractViolation>()),
    );

    expect(
      () => ProviderRequest(
        binding: ProviderBinding(
          runId: 'run-1',
          attemptId: 'attempt-1',
          projection: p,
          baseRevision: const TurnRevision(session: 4, storyLine: 8),
        ),
        messages: const [],
      ),
      throwsA(isA<ProviderContractViolation>()),
    );

    final invalidRole = projection(
      role: AgentProjectionRole.writer,
      visibility: AgentVisibility.omniscient,
    );
    expect(
      () => ProviderRequest(
        binding: ProviderBinding(
          runId: 'run-1',
          attemptId: 'attempt-1',
          projection: invalidRole,
          baseRevision: invalidRole.baseRevision,
        ),
        messages: const [],
      ),
      throwsA(isA<CapabilityScopeViolation>()),
    );

    final invalidReviewer = projection(
      role: AgentProjectionRole.reviewer,
      visibility: AgentVisibility.omniscient,
    );
    expect(invalidReviewer.isWellFormed, isFalse);
    expect(
      () => ProviderRequest(
        binding: ProviderBinding(
          runId: 'run-1',
          attemptId: 'attempt-1',
          projection: invalidReviewer,
          baseRevision: invalidReviewer.baseRevision,
        ),
        messages: const [],
      ),
      throwsA(isA<CapabilityScopeViolation>()),
    );
  });

  test('response binding mismatch and committed masquerade are rejected', () {
    final p = projection();
    final request = ProviderRequest(
      binding: ProviderBinding(
        runId: 'run-1',
        attemptId: 'attempt-1',
        projection: p,
        baseRevision: p.baseRevision,
      ),
      messages: const [],
    );
    expect(
      () => ProviderResponse(binding: request.binding, provisional: false),
      throwsA(isA<ProviderContractViolation>()),
    );

    final wrongScope = ProviderResponse(
      binding: ProviderBinding(
        runId: 'run-1',
        attemptId: 'attempt-1',
        projection: projection(lore: const ['other-book']),
        baseRevision: p.baseRevision,
      ),
    );
    expect(
      () => wrongScope.validateFor(request),
      throwsA(isA<ProviderContractViolation>()),
    );
  });

  test('legacy adapter returns only provisional output', () async {
    final p = projection();
    final binding = ProviderBinding(
      runId: 'run-1',
      attemptId: 'attempt-1',
      projection: p,
      baseRevision: p.baseRevision,
    );
    final request = ProviderRequest(
      binding: binding,
      messages: const [
        {'role': 'user', 'content': 'adapter test'},
      ],
    );
    final result = await LegacyLlmProviderAdapter(
      MockProvider(id: 'mock', label: 'mock', model: 'contract'),
    ).complete(request);

    expect(result.provisional, isTrue);
    expect(result.binding.runId, 'run-1');
    expect(result.binding.attemptId, 'attempt-1');
    result.validateFor(request);
  });
}
