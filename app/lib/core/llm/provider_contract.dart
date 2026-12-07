/// Run-bound provider protocol.
///
/// Network/provider adapters may produce text and tool calls, but they do not
/// get a database handle and they cannot mark a durable result as committed.
/// Every request/result carries the immutable run, attempt, projection and
/// acquire-time revision.  The coordinator/repository remains the only commit
/// boundary.
library provider_contract;

import '../agent/projection.dart';
import '../turn_run_protocol.dart';
import 'llm.dart';

class ProviderContractViolation implements Exception {
  final String message;

  const ProviderContractViolation(this.message);

  @override
  String toString() => 'ProviderContractViolation: $message';
}

/// Identity binding shared by a provider request and its response.
class ProviderBinding {
  final String runId;
  final String attemptId;
  final AgentProjection projection;
  final TurnRevision baseRevision;

  ProviderBinding({
    required this.runId,
    required this.attemptId,
    required this.projection,
    required this.baseRevision,
  });

  void requireValid() {
    if (runId.trim().isEmpty || attemptId.trim().isEmpty) {
      throw const ProviderContractViolation('runId and attemptId are required');
    }
    projection.requireWellFormed();
    if (projection.baseRevision != baseRevision) {
      throw const ProviderContractViolation(
          'baseRevision does not match projection');
    }
  }

  void requireSame(ProviderBinding other) {
    requireValid();
    other.requireValid();
    if (runId != other.runId ||
        attemptId != other.attemptId ||
        projection.sessionId != other.projection.sessionId ||
        projection.storyLineId != other.projection.storyLineId ||
        projection.role != other.projection.role ||
        projection.visibility != other.projection.visibility ||
        projection.includePrivate != other.projection.includePrivate ||
        projection.allowedCardIds.length !=
            other.projection.allowedCardIds.length ||
        !projection.allowedCardIds
            .containsAll(other.projection.allowedCardIds) ||
        projection.allowedWorldbookIds.length !=
            other.projection.allowedWorldbookIds.length ||
        !projection.allowedWorldbookIds
            .containsAll(other.projection.allowedWorldbookIds) ||
        projection.allowedHistoryIds.length !=
            other.projection.allowedHistoryIds.length ||
        !projection.allowedHistoryIds
            .containsAll(other.projection.allowedHistoryIds) ||
        baseRevision != other.baseRevision) {
      throw const ProviderContractViolation(
          'provider result binding does not match request binding');
    }
  }

  Map<String, dynamic> toJson() => {
        'run_id': runId,
        'attempt_id': attemptId,
        'scope': projection.toJson(),
        'base_revision': {
          'session': baseRevision.session,
          'story_line': baseRevision.storyLine,
        },
      };
}

/// Input sent to a provider adapter.  The adapter receives no DB object.
class ProviderRequest {
  final ProviderBinding binding;
  final List<Map<String, dynamic>> messages;
  final LLMParams params;
  final List<ToolDefinition>? tools;

  ProviderRequest({
    required this.binding,
    required List<Map<String, dynamic>> messages,
    this.params = const LLMParams(),
    this.tools,
  }) : messages = List.unmodifiable(
          messages.map((message) => Map<String, dynamic>.unmodifiable(message)),
        ) {
    binding.requireValid();
  }

  /// Diagnostic envelope.  The provider receives the run identity and frozen
  /// scope with the request; it never receives a database handle.
  Map<String, dynamic> toJson() => {
        ...binding.toJson(),
        'messages': messages,
      };
}

/// Provider output.  It is always provisional until the repository accepts a
/// staged effect.  There is intentionally no `commit` or database reference.
class ProviderResponse {
  final ProviderBinding binding;
  final String content;
  final Usage usage;
  final List<ToolCall> toolCalls;
  final bool provisional;

  ProviderResponse({
    required this.binding,
    this.content = '',
    this.usage = Usage.empty,
    List<ToolCall> toolCalls = const [],
    this.provisional = true,
  }) : toolCalls = List.unmodifiable(toolCalls) {
    binding.requireValid();
    if (!provisional) {
      throw const ProviderContractViolation(
          'provider output cannot be marked committed');
    }
  }

  /// Result envelope retained for staging/diagnostics.  `provisional` is
  /// intentionally present alongside run/attempt/scope/revision so a caller
  /// cannot mistake provider output for a durable commit.
  Map<String, dynamic> toJson() => {
        ...binding.toJson(),
        'provisional': provisional,
        'content': content,
        'usage': {
          'prompt_tokens': usage.promptTokens,
          'cached_tokens': usage.cachedTokens,
          'completion_tokens': usage.completionTokens,
        },
        'tool_calls': toolCalls.map((call) => call.toOpenAIMessage()).toList(),
      };

  void validateFor(ProviderRequest request) {
    binding.requireSame(request.binding);
    if (!provisional) {
      throw const ProviderContractViolation(
          'non-provisional provider output is not accepted');
    }
  }
}

/// Adapter for the existing `LLMModel` API.  It deliberately marks every
/// response provisional and leaves durable staging/commit to TurnCoordinator.
abstract class ScopedProvider {
  Future<ProviderResponse> complete(ProviderRequest request);
}

class LegacyLlmProviderAdapter implements ScopedProvider {
  final LLMModel model;

  const LegacyLlmProviderAdapter(this.model);

  @override
  Future<ProviderResponse> complete(ProviderRequest request) async {
    request.binding.requireValid();
    final result = await model.streamWithResult(
      request.messages
          .map((message) => Map<String, dynamic>.from(message))
          .toList(),
      params: request.params,
      tools: request.tools,
    );
    final response = ProviderResponse(
      binding: request.binding,
      content: result.content,
      usage: result.usage,
      toolCalls: result.toolCalls,
    );
    response.validateFor(request);
    return response;
  }
}
