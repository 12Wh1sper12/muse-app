part of '../api.dart';

extension AgentBindingsApi on ApiClient {
  Future<bool> allowsAgentBindingSettings(String sessionId) =>
      _db.transaction(() async =>
          (await _isolationSession(sessionId)).isolationMode == 'strict' &&
          _strictSessionAllowed(sessionId));

  AgentBindingService get _agentBindings =>
      AgentBindingService(_db, _strictSessionAllowed);

  Future<AgentBindingSettings> inspectAgentBinding(AgentBindingScope scope) =>
      _agentBindings.inspect(scope);

  Future<AgentBindingProposal> previewAgentBindingChange(
    AgentBindingSettings base, {
    required AgentBindingAction action,
    String? modelId,
    Map<String, Object?> sampling = const {},
  }) =>
      _agentBindings.preview(base,
          action: action, modelId: modelId, sampling: sampling);

  Future<AgentBindingSettings> confirmAgentBindingChange(
    AgentBindingProposal proposal, {
    required bool authorizePrivateContext,
    bool Function()? editorOwnsScope,
  }) =>
      _agentBindings.confirm(proposal,
          authorizePrivateContext: authorizePrivateContext,
          editorOwnsScope: editorOwnsScope);

  Future<StrictAgentBase> resolveStrictAgentBase(AgentBindingScope scope) =>
      _agentBindings.resolve(scope);

  Future<AgentStateVerification> previewAgentStateVerification(
          AgentBindingScope scope) =>
      _agentBindings.previewStateVerification(scope);

  Future<AgentBindingSettings> confirmAgentStateVerification(
    AgentStateVerification proposal, {
    required bool disposeLegacyMemory,
    bool Function()? editorOwnsScope,
  }) =>
      _agentBindings.confirmStateVerification(proposal,
          disposeLegacyMemory: disposeLegacyMemory,
          editorOwnsScope: editorOwnsScope);
}
