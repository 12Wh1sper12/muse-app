part of '../api.dart';

extension SessionModelOverridesApi on ApiClient {
  SessionModelOverrideService get _modelOverrides =>
      SessionModelOverrideService(_db, _strictSessionAllowed);

  Future<SessionModelOverrideSettings> inspectSessionModelOverrides(
          String sessionId, String storyLineId) =>
      _modelOverrides.inspect(sessionId, storyLineId);

  Future<SessionModelOverrideProposal> previewSessionModelOverride(
    SessionModelOverrideSettings base, {
    required SessionModelOverrideAction action,
    String? characterId,
    String? modelId,
  }) =>
      _modelOverrides.preview(base,
          action: action, characterId: characterId, modelId: modelId);

  Future<void> confirmSessionModelOverride(
    SessionModelOverrideProposal proposal, {
    bool Function()? editorOwnsScope,
  }) =>
      _modelOverrides.confirm(proposal, editorOwnsScope: editorOwnsScope);

  Future<void> _removeModelOverridesForCards(Set<String> cardIds) async {
    if (cardIds.isEmpty) return;
    final sessions = await (_db.select(_db.conversations)
          ..where((row) => row.strictModelOverrides.isNotNull()))
        .get();
    for (final session in sessions) {
      final raw = removeMemberModelOverrides(session, cardIds);
      if (!raw.present) continue;
      await (_db.update(_db.conversations)
            ..where((row) => row.id.equals(session.id)))
          .write(ConversationsCompanion(strictModelOverrides: raw));
    }
  }
}
