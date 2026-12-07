import '../api.dart';
import 'provider_settings.dart';
import 'workspace_queries.dart';

final class ColdStartChecklistStatus {
  final bool hasModel;
  final bool hasCharacterOrNovel;
  final bool hasSession;
  final bool modelReadFailed;

  const ColdStartChecklistStatus({
    required this.hasModel,
    required this.hasCharacterOrNovel,
    required this.hasSession,
    this.modelReadFailed = false,
  });

  bool get shouldShow => !hasSession;

  int get completedCount =>
      (hasModel ? 1 : 0) + (hasCharacterOrNovel ? 1 : 0) + (hasSession ? 1 : 0);

  @override
  bool operator ==(Object other) =>
      other is ColdStartChecklistStatus &&
      hasModel == other.hasModel &&
      hasCharacterOrNovel == other.hasCharacterOrNovel &&
      hasSession == other.hasSession &&
      modelReadFailed == other.modelReadFailed;

  @override
  int get hashCode =>
      Object.hash(hasModel, hasCharacterOrNovel, hasSession, modelReadFailed);
}

Future<ColdStartChecklistStatus> loadColdStartChecklist({
  required ApiClient api,
  ProviderSettingsService? providers,
  ConversationListSnapshot? snapshot,
}) async {
  final hasSession = snapshot?.sessions.isNotEmpty ??
      (await api.listGameSessions(includeRepairable: true)).isNotEmpty;
  if (hasSession) {
    return const ColdStartChecklistStatus(
      hasModel: true,
      hasCharacterOrNovel: true,
      hasSession: true,
    );
  }

  var hasModel = false;
  var modelReadFailed = false;
  try {
    final model =
        await (providers ?? ProviderSettingsService()).defaultModelStrict();
    hasModel = model.trim().isNotEmpty;
  } on Object {
    modelReadFailed = true;
  }

  final hasNovel =
      snapshot?.novels.isNotEmpty ?? (await api.listNovelSummaries()).isNotEmpty;
  final hasCharacterOrNovel =
      hasNovel || (await api.listGameCards()).isNotEmpty;
  return ColdStartChecklistStatus(
    hasModel: hasModel,
    hasCharacterOrNovel: hasCharacterOrNovel,
    hasSession: false,
    modelReadFailed: modelReadFailed,
  );
}
