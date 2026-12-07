import '../api.dart';
import '../core/chat/director.dart';
import '../core/llm/chat_params.dart';

/// Editable data patch, independent of form fields, focus and navigation.
class CardEditingService {
  CardEditingService(this.api);
  final ApiClient api;

  Future<Map<String, dynamic>> save(
      {String? cardId,
      String? novelId,
      required Map<String, dynamic> original,
      required Map<String, dynamic> changes,
      Iterable<String> removeKeys = const []}) async {
    final removed = removeKeys.toSet();
    if (removed.contains('name')) {
      throw const FormatException('请先填写角色名称');
    }
    final effectiveName =
        (changes.containsKey('name') ? changes['name'] : original['name'])
                ?.toString().trim() ??
            '';
    if (effectiveName.isEmpty) {
      throw const FormatException('请先填写角色名称');
    }
    if (cardId == null) {
      final data = <String, dynamic>{...original, ...changes}
        ..removeWhere((key, _) => removed.contains(key))
        ..['name'] = effectiveName;
      return api.createCard(data, novelId: novelId);
    }
    final patch = Map<String, dynamic>.of(changes)
      ..removeWhere((key, _) => removed.contains(key));
    if (patch.containsKey('name') ||
        (changes.isEmpty &&
            removed.isEmpty &&
            original['name']?.toString() != effectiveName)) {
      patch['name'] = effectiveName;
    }
    return api.updateCard(cardId, patch, removeKeys: removed);
  }
}

class WorldbookEditingService {
  WorldbookEditingService(this.api);
  final ApiClient api;
  final Map<String, WorldbookEntryDocument> _loaded = {};

  /// Metadata must load successfully before a frontend allows editing/saving;
  /// otherwise an unavailable description could be replaced by an empty one.
  Future<Map<String, dynamic>> load(String id,
      {WorldbookManagementScope? scope}) async {
    _loaded.remove(id);
    if (scope == null) {
      throw WorldbookEntryEditException(WorldbookEntryStatus.scopeInvalid);
    }
    final base =
        await api.inspectManagedWorldbookEntries(scope: scope, bookId: id);
    _loaded[id] = base;
    return {
      'id': id,
      'name': base.name,
      'description': base.description,
      'load_mode': base.loadMode,
      'novel_id': scope.novelId,
      'entry_count': base.entryCount
    };
  }

  Future<void> save(
      {required String id,
      required String name,
      required String description,
      required List<Map<String, dynamic>> entries,
      required String loadMode}) async {
    if (!_loaded.containsKey(id)) {
      throw StateError('Load worldbook metadata before saving');
    }
    if (name.trim().isEmpty) throw const FormatException('请先填写世界书名称');
    await api.saveWorldbook(
        id: id,
        name: name.trim(),
        description: description,
        entries: entries,
        loadMode: loadMode,
        novelId: _loaded[id]!.scope.novelId,
        expectedBase: _loaded[id]);
    // A successful old-form save cannot be reused as a new editing base.
    _loaded.remove(id);
  }
}

class SessionConfigurationService {
  SessionConfigurationService(this.api);
  final ApiClient api;

  static String? validateNumbers(
      {required String reviewInterval,
      required String maxTokens,
      required String contextWindow}) {
    String? positive(String raw, String label) {
      if (raw.trim().isEmpty) return null;
      final n = int.tryParse(raw.trim());
      return n == null || n <= 0 ? '$label需为正整数' : null;
    }

    return positive(reviewInterval, '事件评审间隔') ??
        positive(maxTokens, '单次回复上限') ??
        (contextWindow.trim() == '0' ? null : positive(contextWindow, '上下文长度'));
  }

  /// Only edited keys override the novel. Runtime never enters this patch.
  /// Director events are synchronized against the current source, retaining
  /// existing progress/custom events using the engine's established function.
  Future<Map<String, dynamic>> enginePatch(
      {required String sessionId,
      String? novelId,
      required Map<String, dynamic> values,
      required Set<String> editedKeys}) async {
    const allowed = {
      'director',
      'director_agent_enabled',
      'actor_state_enabled',
      'choices_enabled',
      'dice_check_enabled',
      'monologue_enabled',
      'failure_policy',
      'reviewer'
    };
    final patch = <String, dynamic>{
      for (final e in values.entries)
        if (allowed.contains(e.key) &&
            (novelId != null || editedKeys.contains(e.key)))
          e.key: e.value,
    };
    if (patch['director'] case final Map raw) {
      final desired = Map<String, dynamic>.from(raw);
      final current = novelId != null
          ? await api.getNovelGameEngineConfig(novelId)
          : await api.getGameEngineConfig(sessionId);
      final dir = current['director'] as Map? ?? {};
      final events = (dir['events'] as List? ?? [])
          .map((e) =>
              DirectorEvent.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final synced = desired['enabled'] == true
          ? syncEventsFromPacks(
              events, (desired['selected_packs'] as List? ?? []).cast<String>())
          : events;
      patch['director'] = {
        ...desired,
        'events': synced.map((e) => e.toJson()).toList()
      };
    }
    return patch;
  }

  /// Same sequence/boundary as the old screen; this is not an atomic multi-save.
  /// A retry resubmits the desired settings after a partial failure.
  Future<void> saveSession(
      {required String sessionId,
      required List<Map<String, dynamic>> worldbookEntries,
      required List<String> worldbookIds,
      required Map<String, dynamic> enginePatch,
      required String modelOverride,
      required List<String> members,
      required ChatParams chatParams}) async {
    final base = await api.inspectSessionWorldbooks(sessionId);
    if (base.manualIds == null ||
        worldbookIds.toSet().length != worldbookIds.length) {
      throw const FormatException('世界书挂载无法安全核实');
    }
    await api.changeSessionWorldbookMounts(
        sessionId: sessionId,
        storyLineId: base.storyLineId,
        expectedSessionIdentity: base.identity,
        expectedRawManualIds: base.rawManualIds,
        addIds:
            worldbookIds.where((id) => !base.manualIds!.contains(id)).toList(),
        removeIds: base.manualIds!
            .toSet()
            .where((id) => !worldbookIds.contains(id))
            .toList());
    await api.updateSessionWorldbook(sessionId, worldbookEntries);
    if (enginePatch.isNotEmpty) {
      await api.updateGameEngineConfig(sessionId, enginePatch);
    }
    await api.updateModelOverride(sessionId, modelOverride.trim());
    await api.updateSessionMembers(sessionId, members);
    await api.updateChatParams(sessionId, chatParams);
  }
}
