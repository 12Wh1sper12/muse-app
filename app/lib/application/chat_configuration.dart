import 'dart:convert';

import '../api.dart';
import '../core/db/app_database.dart';
import '../core/chat/chat_recovery_identity.dart';
import '../core/chat/worldbook_source_policy.dart';
import '../core/llm/chat_params.dart';
import '../core/llm/resolve.dart';
import '../core/services/key_store.dart';
import 'observable.dart';
import 'provider_settings.dart';

export '../core/llm/chat_params.dart'
    show ChatParams, ReasoningLevel, StoryScale;

enum ConfigurationField { worldbooks, model, params, speakerStrategy }

enum ConfigurationResult { saved, failed, uncertain, conflict, notAllowed }

typedef PendingAgentBindingSave = ({
  String id,
  AgentBindingProposal proposal,
  bool authorize,
});

final class ChatConfigurationSaveAllResult {
  final Map<ConfigurationField, ConfigurationResult> fieldResults;
  final String? bindingCharacterId, bindingNotice, overrideNotice;
  final bool bindingSaved, overrideSaved, stoppedEarly;

  ChatConfigurationSaveAllResult({
    Map<ConfigurationField, ConfigurationResult> fieldResults = const {},
    this.bindingCharacterId,
    this.bindingSaved = false,
    this.bindingNotice,
    this.overrideSaved = false,
    this.overrideNotice,
    required this.stoppedEarly,
  }) : fieldResults = Map.unmodifiable(fieldResults);
}

/// Narrow application adapter; writes retain the existing granular API.
/// Overridable reads/receipts allow real SQLite fault tests without new APIs.
class ChatConfigurationAccess {
  final ApiClient api;
  ChatConfigurationAccess(this.api);
  Future<List<String>> worldbooks(String sid) async {
    final state = await api.inspectSessionWorldbooks(sid);
    if (state.manualIds == null) throw const FormatException('手动挂载无法解析');
    return List.of(state.manualIds!);
  }

  Future<String> model(String sid) => api.getModelOverride(sid);
  Future<ChatParams> params(String sid) => api.getChatParams(sid);
  Future<String> globalModel() => KeyStore.readDefaultModel();
  SessionWorldbookState? mountBase;
  Future<SessionWorldbookState> mounts(String sid) async =>
      mountBase = await api.inspectSessionWorldbooks(sid);
  Future<void> writeWorldbooks(String sid, List<String> ids) async {
    final base = mountBase;
    if (base == null || base.sessionId != sid || base.manualIds == null) {
      throw const WorldbookMountConflict();
    }
    await api.changeSessionWorldbookMounts(
        sessionId: sid,
        storyLineId: base.storyLineId,
        expectedSessionIdentity: base.identity,
        expectedRawManualIds: base.rawManualIds,
        addIds: ids.where((id) => !base.manualIds!.contains(id)).toList(),
        removeIds:
            base.manualIds!.toSet().where((id) => !ids.contains(id)).toList());
  }

  Future<void> writeModel(String sid, String model) =>
      api.updateModelOverride(sid, model);
  Future<void> writeParams(String sid, ChatParams params) =>
      api.updateChatParams(sid, params);
  Future<void> committed(ConfigurationField field) async {}
}

/// One editor owns the original Controller interaction lock until close.
/// Strict sessions also allow an independently confirmed Agent base change.
class ChatConfiguration extends ObservableState {
  final ApiClient api;
  final AppDatabase db;
  final String sessionId, storyLineId;
  final bool Function() ownsWorkspace;
  final Future<void> Function() release;
  final Future<ChatMetadata> Function() metadata;
  final ChatConfigurationAccess access;
  final ProviderSettingsService providers;
  final bool worldbooksOnly;
  final bool includeWorldbooks;
  final bool configureGroupStrategy;
  String? strategyBase, strategyDraft;
  bool loading = true, saving = false, closed = false, scopeInvalid = false;
  String? error;
  String? novelId;
  String? _identity;
  List<Map<String, dynamic>> books = [], models = [];
  List<Object?> embedded = [];
  List<String> _bookBase = [];
  SessionWorldbookState? mountState;
  List<String> get desiredBooks => [
        ..._bookBase.where(selectedBooks.contains),
        ...selectedBooks.where((id) => !_bookBase.contains(id)),
      ];
  List<String> get addedBooks =>
      desiredBooks.where((id) => !_bookBase.contains(id)).toList();
  List<String> get removedBooks =>
      _bookBase.toSet().where((id) => !selectedBooks.contains(id)).toList();
  List<WorldbookReference> get references => mountState?.references ?? const [];
  bool get manualReadable => mountState?.manualIds != null;
  final selectedBooks = <String>{};
  List<String> get unresolvedBooks =>
      _bookBase.where((id) => !books.any((b) => b['id'] == id)).toList();
  String modelBase = '', modelDraft = '', globalModel = '';
  ChatParams paramsBase = const ChatParams();
  final paramEdits = <String, dynamic>{};
  final modelIssues = <String, String>{};
  final cardModels = <({String id, String name, String model})>[];
  final agentBindings = <String, AgentBindingSettings>{};
  final agentBindingIssues = <String, AgentBindingException>{};
  SessionModelOverrideSettings? modelOverrides;
  String? modelOverridesIssue;
  final results = <ConfigurationField, ConfigurationResult>{};
  final notices = <ConfigurationField, String>{};
  final _pending = <ConfigurationField, Object>{};
  Future<Object?>? _inflight;
  bool _savingAll = false;
  bool allowsAgentBindings = false;
  bool isolationLinePending = false;
  bool restoredRoutesPending = false;
  bool get canSave =>
      !loading &&
      !saving &&
      !closed &&
      error == null &&
      !scopeInvalid &&
      _pending.isEmpty &&
      !results.values.contains(ConfigurationResult.uncertain) &&
      ownsWorkspace();
  bool get canRecheck => !loading && !saving && !closed;
  bool get strategyDirty => strategyDraft != strategyBase;
  bool get booksDirty => !_same(desiredBooks, _bookBase);
  bool get modelDirty => modelDraft != modelBase;
  bool get paramsDirty => paramEdits.isNotEmpty;
  bool get uncertain =>
      _pending.isNotEmpty ||
      results.values.contains(ConfigurationResult.uncertain);
  List<({String name, String effective, String source, String fallback, String? issue})>
      get modelSources => [
            for (final card in cardModels)
              (
                name: card.name,
                effective: modelBase.isNotEmpty
                    ? modelBase
                    : card.model.isNotEmpty
                        ? card.model
                        : globalModel,
                source: modelBase.isNotEmpty
                    ? '会话覆盖'
                    : card.model.isNotEmpty
                        ? '角色卡默认'
                        : '全局默认',
                fallback: card.model.isNotEmpty
                    ? '${card.model}（角色卡默认）'
                    : globalModel.isNotEmpty
                        ? '$globalModel（全局默认）'
                        : '未配置（引擎回落 Mock，非外部服务）',
                issue: modelIssues[modelBase.isNotEmpty
                    ? modelBase
                    : card.model.isNotEmpty
                        ? card.model
                        : globalModel]
              ),
          ];

  ChatConfiguration(
      {required this.api,
      required this.db,
      required this.sessionId,
      required this.storyLineId,
      required this.ownsWorkspace,
      required this.release,
      required this.metadata,
      this.worldbooksOnly = false,
      this.includeWorldbooks = false,
      this.configureGroupStrategy = false,
      ChatConfigurationAccess? access,
      ProviderSettingsService? providers})
      : access = access ?? ChatConfigurationAccess(api),
        providers = providers ?? ProviderSettingsService();

  static bool _same(Object? a, Object? b) {
    dynamic sorted(dynamic v) => switch (v) {
          Map m => {
              for (final k in (m.keys.cast<String>().toList()..sort()))
                k: sorted(m[k])
            },
          List l => l.map(sorted).toList(),
          _ => v,
        };
    return jsonEncode(sorted(a)) == jsonEncode(sorted(b));
  }

  void _owned() {
    if (closed || !ownsWorkspace()) throw StateError('原会话交互已结束');
  }

  Future<void> _scope({bool initialize = false}) async {
    _owned();
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .getSingle();
    final lines = await api.getStoryLineState(sessionId);
    final identity =
        await ChatRecoveryIdentity(db).formal(sessionId, storyLineId);
    _owned();
    if (lines.currentId != storyLineId ||
        !lines.lines.any((l) => l.id == storyLineId) ||
        (!initialize && (identity != _identity || row.novelId != novelId))) {
      scopeInvalid = true;
      throw StateError('会话、作品、故事线或绑定身份变化');
    }
    if (initialize) {
      _identity = identity;
      novelId = row.novelId;
    }
  }

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      await _scope(initialize: _identity == null);
      final isolation = worldbooksOnly
          ? null
          : await api.getChatIsolation(sessionId, storyLineId);
      isolationLinePending = isolation?.linePending == true;
      allowsAgentBindings = !worldbooksOnly &&
          !isolationLinePending &&
          await api.allowsAgentBindingSettings(sessionId);
      restoredRoutesPending =
          !isolationLinePending && isolation?.localRoutesPending == true;
      if (worldbooksOnly || includeWorldbooks) {
        final inspected = await access.mounts(sessionId);
        final ids = inspected.manualIds == null
            ? <String>[]
            : await access.worldbooks(sessionId);
        await _scope();
        if (inspected.storyLineId != storyLineId ||
            inspected.identity != _identity ||
            inspected.manualIds != null && !_same(ids, inspected.manualIds)) {
          throw const WorldbookMountConflict();
        }
        mountState = inspected;
        books = inspected.candidates;
        embedded = inspected.embeddedEntries;
        _bookBase = List.of(inspected.manualIds ?? const <String>[]);
        selectedBooks
          ..clear()
          ..addAll(_bookBase);
        results.clear();
        notices.clear();
        _pending.clear();
        if (worldbooksOnly) return;
      }
      if (configureGroupStrategy) {
        strategyBase =
            strategyDraft = await api.getSessionSpeakerStrategy(sessionId);
      }
      final override = await access.model(sessionId);
      final params = await access.params(sessionId);
      final registry = await providers.models();
      final global = await access.globalModel();
      final meta = await metadata();
      final cards = [
        for (final id in meta.memberIds)
          (
            id: id,
            name: meta.names[id] ?? id,
            model: meta.cards[id]?['default_model_id']?.toString() ?? ''
          )
      ];
      final issues = <String, String>{};
      for (final id in {
        global,
        override,
        ...cards.map((c) => c.model),
        ...registry.map((m) => m['id']?.toString() ?? '')
      }) {
        if (id.isEmpty) {
          issues[id] = '未配置模型服务；引擎默认 Mock 不代表真实 provider 已就绪';
          continue;
        }
        if (!registry.any((e) => e['id'] == id)) {
          issues[id] = '模型不在现有注册表中';
          continue;
        }
        if (validateModelName(id) != null) {
          issues[id] = '模型标识无效';
          continue;
        }
        final parsed = parseModel(id);
        if (parsed.provider == 'mock') {
          issues[id] = '本地 Mock 模型（非真实外部 provider）';
          continue;
        }
        final config = await providers.config(parsed.provider);
        final url =
            config.url.isEmpty ? defaultBaseUrl(parsed.provider) : config.url;
        if (config.key.isEmpty || Uri.tryParse(url)?.hasAuthority != true) {
          issues[id] = 'provider 配置缺失或不可用';
        }
      }
      final bindings = <String, AgentBindingSettings>{};
      final bindingIssues = <String, AgentBindingException>{};
      if (allowsAgentBindings) {
        for (final card in cards) {
          try {
            bindings[card.id] = await api.inspectAgentBinding((
              sessionId: sessionId,
              storyLineId: storyLineId,
              characterId: card.id,
            ));
          } on AgentBindingException catch (issue) {
            bindingIssues[card.id] = issue;
          }
        }
        await _readModelOverrides();
      }
      await _scope();
      models = registry;
      globalModel = global;
      modelIssues
        ..clear()
        ..addAll(issues);
      cardModels
        ..clear()
        ..addAll(cards);
      agentBindings
        ..clear()
        ..addAll(bindings);
      agentBindingIssues
        ..clear()
        ..addAll(bindingIssues);
      modelBase = modelDraft = override;
      paramsBase = params;
      paramEdits.clear();
      results.clear();
      notices.clear();
      _pending.clear();
    } catch (_) {
      error = '配置读取未完成；原数据未改动，请重试或取消后重新打开。';
    } finally {
      loading = false;
      if (!closed) notifyListeners();
    }
  }

  Future<void> verifyRestoredRoutes() async {
    if (!canSave || !restoredRoutesPending) return;
    await _scope();
    await api.verifyRestoredChatRoutes(sessionId, storyLineId,
        ownsWorkspace: () => !closed && ownsWorkspace());
    await load();
  }

  Future<AgentBindingProposal> previewAgentBinding(
    String characterId, {
    required AgentBindingAction action,
    String? modelId,
    Map<String, Object?> sampling = const {},
  }) async {
    _requireAgentEditor();
    await _scope();
    final base = agentBindings[characterId];
    if (base == null) {
      throw const AgentBindingException('binding_card', '该角色的固定资料尚未核实，请刷新设置。');
    }
    final proposal = await api.previewAgentBindingChange(base,
        action: action, modelId: modelId, sampling: sampling);
    _requireAgentEditor();
    return proposal;
  }

  Future<AgentBindingSettings> saveAgentBinding(AgentBindingProposal proposal,
      {required bool authorizePrivateContext}) {
    _requireAgentEditor();
    final scope = proposal.base.scope;
    if (scope.sessionId != sessionId ||
        scope.storyLineId != storyLineId ||
        !identical(agentBindings[scope.characterId], proposal.base)) {
      throw const AgentBindingException('binding_conflict', '原编辑已失效，请刷新后重新确认。');
    }
    final operation = _saveAgentBinding(proposal, authorizePrivateContext);
    _inflight = operation.then<Object?>((_) => null,
        onError: (Object _, StackTrace __) => null);
    return operation;
  }

  Future<void> reloadAgentBinding(String characterId) async {
    _requireAgentEditor();
    await _scope();
    if (!cardModels.any((card) => card.id == characterId)) return;
    try {
      final binding = await api.inspectAgentBinding((
        sessionId: sessionId,
        storyLineId: storyLineId,
        characterId: characterId,
      ));
      _requireAgentEditor();
      agentBindings[characterId] = binding;
      agentBindingIssues.remove(characterId);
    } on AgentBindingException catch (issue) {
      if (!closed) {
        agentBindings.remove(characterId);
        agentBindingIssues[characterId] = issue;
      }
      rethrow;
    } finally {
      if (!closed) notifyListeners();
    }
  }

  Future<AgentBindingSettings> _saveAgentBinding(
      AgentBindingProposal proposal, bool authorizePrivateContext) async {
    saving = true;
    notifyListeners();
    try {
      await _scope();
      final result = await api.confirmAgentBindingChange(proposal,
          authorizePrivateContext: authorizePrivateContext,
          editorOwnsScope: () => !closed && ownsWorkspace());
      agentBindings[result.scope.characterId] = result;
      // The last initial binding can also prepare the other members.
      if (proposal.base.binding == null && result.stateIssue == null) {
        await _refreshAgentStateStatuses(except: result.scope.characterId);
      }
      return result;
    } finally {
      saving = false;
      if (!closed) notifyListeners();
    }
  }

  Future<AgentStateVerification> previewAgentStateVerification(
      String id) async {
    _requireAgentEditor();
    await _scope();
    final binding = agentBindings[id];
    if (binding?.binding == null) {
      throw const AgentBindingException('binding_pending', '请先确认该角色的基础模型绑定。');
    }
    final proposal = await api.previewAgentStateVerification(binding!.scope);
    _requireAgentEditor();
    return proposal;
  }

  Future<void> saveAgentStateVerification(AgentStateVerification proposal,
      {required bool disposeLegacyMemory}) {
    _requireAgentEditor();
    final operation =
        _saveAgentStateVerification(proposal, disposeLegacyMemory);
    _inflight = operation.then<Object?>((_) => null,
        onError: (Object _, StackTrace __) => null);
    return operation;
  }

  Future<void> _saveAgentStateVerification(
      AgentStateVerification proposal, bool disposeLegacyMemory) async {
    saving = true;
    notifyListeners();
    try {
      await _scope();
      if (proposal.scope.sessionId != sessionId ||
          proposal.scope.storyLineId != storyLineId) {
        throw const AgentBindingException('binding_scope', '原会话或活动故事线已失效。');
      }
      final result = await api.confirmAgentStateVerification(proposal,
          disposeLegacyMemory: disposeLegacyMemory,
          editorOwnsScope: () => !closed && ownsWorkspace());
      agentBindings[result.scope.characterId] = result;
      if (proposal.requiresLegacyDisposition) {
        await _refreshAgentStateStatuses(except: result.scope.characterId);
      }
    } finally {
      saving = false;
      if (!closed) notifyListeners();
    }
  }

  Future<void> _refreshAgentStateStatuses({required String except}) async {
    for (final binding in agentBindings.values.toList()) {
      final id = binding.scope.characterId;
      if (closed || !ownsWorkspace()) return;
      if (id == except || binding.binding == null) continue;
      try {
        final current = await api.inspectAgentBinding(binding.scope);
        if (!closed) agentBindings[id] = current;
      } on AgentBindingException catch (issue) {
        if (!closed) {
          agentBindings.remove(id);
          agentBindingIssues[id] = issue;
        }
      }
    }
  }

  void _requireAgentEditor() {
    if (!allowsAgentBindings || !canSave) {
      throw const AgentBindingException(
          'binding_not_allowed', '当前角色绑定设置已失效，请重新打开。');
    }
  }

  Future<SessionModelOverrideProposal> previewModelOverride({
    required SessionModelOverrideAction action,
    String? characterId,
    String? modelId,
  }) async {
    _requireAgentEditor();
    await _scope();
    final base = modelOverrides;
    if (base == null) {
      throw const AgentBindingException('override_conflict', '请重新读取模型覆盖。');
    }
    final proposal = await api.previewSessionModelOverride(base,
        action: action, characterId: characterId, modelId: modelId);
    _requireAgentEditor();
    return proposal;
  }

  Future<void> saveModelOverride(SessionModelOverrideProposal proposal) {
    _requireAgentEditor();
    if (!identical(modelOverrides, proposal.base)) {
      throw const AgentBindingException(
          'override_conflict', '模型覆盖设置已刷新，请重新确认。');
    }
    final operation = _saveModelOverride(proposal);
    _inflight = operation.then<Object?>((_) => null,
        onError: (Object _, StackTrace __) => null);
    return operation;
  }

  Future<void> _saveModelOverride(SessionModelOverrideProposal proposal) async {
    saving = true;
    notifyListeners();
    try {
      await _scope();
      await api.confirmSessionModelOverride(proposal,
          editorOwnsScope: () => !closed && ownsWorkspace());
      await _readModelOverrides();
      if (modelOverrides == null) {
        throw const AgentBindingException(
            'override_receipt', '写入已完成，读取设置失败，请重新核实保存结果。');
      }
    } finally {
      saving = false;
      if (!closed) notifyListeners();
    }
  }

  Future<void> reloadModelOverrides() async {
    _requireAgentEditor();
    await _scope();
    await _readModelOverrides();
    if (!closed) notifyListeners();
  }

  Future<void> _readModelOverrides() async {
    try {
      modelOverrides =
          await api.inspectSessionModelOverrides(sessionId, storyLineId);
      modelOverridesIssue = null;
    } on AgentBindingException catch (issue) {
      modelOverrides = null;
      modelOverridesIssue = issue.message;
    } catch (_) {
      modelOverrides = null;
      modelOverridesIssue = '无法读取当前故事线的模型覆盖。';
    }
  }

  /// Revalidate the current session identity before entering existing management.
  Future<({String id, String name})?> novelWorldbookContext() async {
    if (!canSave || novelId == null || mountState?.novelName == null) {
      return null;
    }
    try {
      await _scope();
      final fresh = await api.inspectSessionWorldbooks(sessionId);
      await _scope();
      if (fresh.identity != _identity ||
          fresh.novelId != novelId ||
          fresh.novelName == null) {
        throw const WorldbookMountConflict();
      }
      return (id: fresh.novelId!, name: fresh.novelName!);
    } catch (_) {
      scopeInvalid = true;
      error = '当前小说上下文已失效，请关闭后重新打开诊断；未执行复制或挂载。';
      if (!closed) notifyListeners();
      return null;
    }
  }

  /// Refresh only candidates and diagnostics after management, preserving edits.
  List<Map<String, String>> get managedReplacements {
    try {
      return WorldbookSourcePolicy.parse(mountState?.rawSourcePolicy)
          .replacements;
    } on WorldbookSourcePolicyException {
      return const [];
    }
  }

  Future<void> changeManagedSource(String cardId, String? selectedId) async {
    if (!canSave || booksDirty) return;
    final base = mountState;
    if (base == null || base.manualIds == null) return;
    saving = true;
    notifyListeners();
    try {
      await _scope();
      final policy = WorldbookSourcePolicy.parse(base.rawSourcePolicy);
      final target =
          policy.replacements.singleWhere((item) => item['cardId'] == cardId);
      final replacements = [
        for (final item in policy.replacements)
          if (item['cardId'] != cardId)
            item
          else if (selectedId != null)
            {...item, 'selectedWorldbookId': selectedId}
      ];
      final mounts = [...base.manualIds!];
      if (!replacements.any((item) =>
          item['selectedWorldbookId'] == target['selectedWorldbookId'])) {
        mounts.remove(target['selectedWorldbookId']);
      }
      if (selectedId != null && !mounts.contains(selectedId)) {
        mounts.add(selectedId);
      }
      await _scope();
      await api.changeSessionWorldbookSources(
          sessionId: sessionId,
          storyLineId: storyLineId,
          expectedSessionIdentity: base.identity,
          expectedRawManualIds: base.rawManualIds,
          expectedRawPolicy: base.rawSourcePolicy,
          finalWorldbookIds: mounts,
          sourcePolicy:
              jsonEncode(WorldbookSourcePolicy.replace(replacements).toJson()));
      await _scope();
      saving = false;
      await load();
    } catch (_) {
      notices[ConfigurationField.worldbooks] = '来源更新结果需要重新核对，请关闭后重新打开会话配置。';
      results[ConfigurationField.worldbooks] = ConfigurationResult.uncertain;
      saving = false;
      if (!closed) notifyListeners();
    }
  }

  Future<void> refreshWorldbookSources() async {
    if (!canSave) return;
    try {
      await _scope();
      final fresh = await api.inspectSessionWorldbooks(sessionId);
      await _scope();
      if (fresh.identity != _identity ||
          fresh.rawManualIds != mountState?.rawManualIds) {
        throw const WorldbookMountConflict();
      }
      mountState = fresh;
      books = fresh.candidates;
      embedded = fresh.embeddedEntries;
    } catch (_) {
      scopeInvalid = true;
      error = '会话来源已变化，请关闭后重新核对；未自动修改挂载。';
    }
    if (!closed) notifyListeners();
  }

  void selectBook(String id, bool selected) {
    if (!canSave || !manualReadable || !books.any((b) => b['id'] == id)) return;
    selected ? selectedBooks.add(id) : selectedBooks.remove(id);
    results.remove(ConfigurationField.worldbooks);
    notices.remove(ConfigurationField.worldbooks);
    notifyListeners();
  }

  void selectModel(String id) {
    if (canSave) {
      modelDraft = id;
      results.remove(ConfigurationField.model);
      notices.remove(ConfigurationField.model);
      notifyListeners();
    }
  }

  void removeManualBook(String id) {
    if (!canSave || !manualReadable || !_bookBase.contains(id)) return;
    selectedBooks.remove(id);
    results.remove(ConfigurationField.worldbooks);
    notices.remove(ConfigurationField.worldbooks);
    notifyListeners();
  }

  void editParam(String key, dynamic value) {
    if (!canSave) return;
    _apply(
        paramsBase, {key: value}); // type and key check before retaining edits
    paramEdits[key] = value;
    results.remove(ConfigurationField.params);
    notices.remove(ConfigurationField.params);
    notifyListeners();
  }

  static ChatParams _apply(ChatParams p, Map<String, dynamic> edits) {
    for (final e in edits.entries) {
      p = switch (e.key) {
        'temperature' => p.copyWith(temperature: e.value),
        'top_p' => p.copyWith(topP: e.value),
        'max_tokens' => p.copyWith(maxTokens: e.value),
        'context_window' => p.copyWith(contextWindow: e.value),
        'reasoning' => p.copyWith(
            reasoning: e.value == null
                ? null
                : ReasoningLevel.fromKey(e.value as String)),
        'story_scale' => p.copyWith(
            storyScale:
                e.value == null ? null : StoryScale.fromKey(e.value as String)),
        _ => throw ArgumentError('Unknown editable parameter'),
      };
    }
    return p;
  }

  void editSpeakerStrategy(String strategy) {
    if (!canSave || !configureGroupStrategy) return;
    strategyDraft = strategy;
    notifyListeners();
  }

  Future<Object> _read(ConfigurationField field) async => switch (field) {
        ConfigurationField.speakerStrategy =>
          await api.getSessionSpeakerStrategy(sessionId),
        ConfigurationField.worldbooks => await access.worldbooks(sessionId),
        ConfigurationField.model => await access.model(sessionId),
        ConfigurationField.params => (await access.params(sessionId)).toJson(),
      };
  Future<void> _verifyModelChoice() async {
    final latest = await providers.models();
    models = latest;
    globalModel = await access.globalModel();
    if (modelDraft.isEmpty) return;
    if (!latest.any((m) => m['id'] == modelDraft) ||
        validateModelName(modelDraft) != null) {
      modelIssues[modelDraft] = '模型注册已变化或标识无效';
      throw const _ModelUnavailable();
    }
    final parsed = parseModel(modelDraft);
    if (parsed.provider == 'mock') return;
    final config = await providers.config(parsed.provider);
    final url =
        config.url.isEmpty ? defaultBaseUrl(parsed.provider) : config.url;
    if (config.key.isEmpty || Uri.tryParse(url)?.hasAuthority != true) {
      modelIssues[modelDraft] = 'provider 配置已缺失或不可用';
      throw const _ModelUnavailable();
    }
  }

  bool _matches(ConfigurationField field, Object actual, Object wanted) =>
      field == ConfigurationField.params
          ? _same(jsonDecode(actual as String), jsonDecode(wanted as String))
          : _same(actual, wanted);

  /// Saves independent edits in order, retaining each field's own receipt.
  Future<ChatConfigurationSaveAllResult> saveAll({
    PendingAgentBindingSave? pendingBinding,
    SessionModelOverrideProposal? pendingOverride,
  }) async {
    if (_savingAll || !canSave) {
      return ChatConfigurationSaveAllResult(stoppedEarly: true);
    }
    _savingAll = true;
    try {
      final fields = <ConfigurationField, ConfigurationResult>{};
      if (modelDirty) {
        fields[ConfigurationField.model] =
            await save(ConfigurationField.model);
      }
      if (canSave && paramsDirty) {
        fields[ConfigurationField.params] =
            await save(ConfigurationField.params);
      }
      if (canSave && booksDirty) {
        fields[ConfigurationField.worldbooks] =
            await save(ConfigurationField.worldbooks);
      }
      if (canSave && strategyDirty) {
        fields[ConfigurationField.speakerStrategy] =
            await save(ConfigurationField.speakerStrategy);
      }

      String? bindingCharacterId, bindingNotice, overrideNotice;
      var bindingSaved = false, overrideSaved = false;
      if (pendingBinding != null && canSave) {
        bindingCharacterId = pendingBinding.id;
        try {
          await saveAgentBinding(pendingBinding.proposal,
              authorizePrivateContext: pendingBinding.authorize);
          bindingSaved = true;
          bindingNotice = '已保存并读取基础绑定。';
        } on AgentBindingException catch (issue) {
          bindingNotice = issue.message;
        } catch (_) {
          bindingNotice = '基础绑定结果待核对，请重新读取后确认。';
        }
      }
      if (pendingOverride != null && canSave) {
        try {
          await saveModelOverride(pendingOverride);
          overrideSaved = true;
          overrideNotice = '已保存并读取模型覆盖。';
        } on AgentBindingException catch (issue) {
          overrideNotice = issue.message;
        } catch (_) {
          overrideNotice = '模型覆盖结果待核对，请重新读取后确认。';
        }
      }
      return ChatConfigurationSaveAllResult(
        fieldResults: fields,
        bindingCharacterId: bindingCharacterId,
        bindingSaved: bindingSaved,
        bindingNotice: bindingNotice,
        overrideSaved: overrideSaved,
        overrideNotice: overrideNotice,
        stoppedEarly: !canSave,
      );
    } finally {
      _savingAll = false;
    }
  }

  Future<ConfigurationResult> save(ConfigurationField field) {
    if (!canSave) return Future.value(ConfigurationResult.notAllowed);
    final operation = _save(field);
    _inflight = operation;
    return operation;
  }

  Future<ConfigurationResult> _save(ConfigurationField field) async {
    if (!canSave) return ConfigurationResult.notAllowed;
    if ((field == ConfigurationField.worldbooks
            ? !worldbooksOnly && !includeWorldbooks
            : worldbooksOnly) ||
        !(switch (field) {
          ConfigurationField.worldbooks => booksDirty,
          ConfigurationField.model => modelDirty,
          ConfigurationField.speakerStrategy => strategyDirty,
          ConfigurationField.params => paramsDirty
        })) {
      return ConfigurationResult.notAllowed;
    }
    if (field == ConfigurationField.worldbooks && !manualReadable) {
      notices[field] = '手动挂载原始数据无法解析，已阻止有损写回。';
      notifyListeners();
      return ConfigurationResult.notAllowed;
    }
    if (field == ConfigurationField.model &&
        modelDraft.isNotEmpty &&
        (!models.any((m) => m['id'] == modelDraft) ||
            modelIssues[modelDraft] != null &&
                !(parseModel(modelDraft).provider == 'mock' &&
                    validateModelName(modelDraft) == null))) {
      notices[field] = '所选模型未配置或不可用，未保存。';
      notifyListeners();
      return ConfigurationResult.notAllowed;
    }
    saving = true;
    error = null;
    notifyListeners();
    Object? desired, previous;
    final edits = Map<String, dynamic>.from(paramEdits);
    try {
      await db.transaction(() async {
        await _scope();
        previous = await _read(field);
        switch (field) {
          case ConfigurationField.worldbooks:
            if (!_same(previous, _bookBase)) throw const _ConfigConflict();
            desired = desiredBooks;
            _owned();
            await access.writeWorldbooks(sessionId, desired as List<String>);
          case ConfigurationField.model:
            if (previous != modelBase) throw const _ConfigConflict();
            await _verifyModelChoice();
            desired = modelDraft;
            _owned();
            await access.writeModel(sessionId, modelDraft);
          case ConfigurationField.speakerStrategy:
            if (previous != strategyBase) throw const _ConfigConflict();
            desired = strategyDraft!;
            _owned();
            await api.saveGroupSpeakerStrategy(sessionId,
                expected: strategyBase!, strategy: strategyDraft!);
          case ConfigurationField.params:
            final current = ChatParams.fromJson(previous as String);
            final base = jsonDecode(paramsBase.toJson()) as Map;
            final fresh = jsonDecode(current.toJson()) as Map;
            if (edits.keys.any((k) => !_same(base[k], fresh[k]))) {
              throw const _ConfigConflict();
            }
            final updated = _apply(current, edits);
            // Compare through the same legacy read interpretation as the API:
            // missing reasoning/story_scale in a non-empty JSON means off.
            desired = ChatParams.fromJson(updated.toJson()).toJson();
            _owned();
            await access.writeParams(sessionId, updated);
        }
        await _scope(); // revoked UI or identity changes abort this short transaction
      });
      await access.committed(field);
      await _scope();
      final actual = await _read(field);
      if (!_matches(field, actual, desired!)) throw const _ConfigConflict();
      _accept(field, actual);
      results[field] = ConfigurationResult.saved;
      notices[field] = '已保存并重新读取确认。';
    } on _ModelUnavailable {
      results[field] = ConfigurationResult.failed;
      notices[field] = '模型注册或 provider 配置已变化；本项未保存，编辑缓冲保留。';
    } on WorldbookMountConflict {
      results[field] = ConfigurationResult.conflict;
      notices[field] = '会话身份或挂载已变化；选择保留，请重新打开核对。';
      scopeInvalid = true;
    } on _ConfigConflict {
      results[field] = ConfigurationResult.conflict;
      notices[field] = '数据库配置已变化；编辑缓冲已保留，请取消后重新打开核对。';
      scopeInvalid = true;
    } catch (_) {
      // A thrown commit/receipt must be reconciled by reads, never assumed rollback.
      try {
        await _scope();
        final actual = await _read(field);
        if (desired != null && _matches(field, actual, desired!)) {
          _accept(field, actual);
          results[field] = ConfigurationResult.saved;
          notices[field] = '回执异常，已通过重新读取确认保存。';
        } else if (previous != null && _matches(field, actual, previous!)) {
          results[field] = ConfigurationResult.failed;
          notices[field] = '未确认到本次修改；编辑缓冲保留，可明确重试本项。';
        } else {
          throw StateError('无法核实保存结果');
        }
      } catch (_) {
        results[field] = ConfigurationResult.uncertain;
        notices[field] = '保存结果尚未核实；请重新读取结果，不会自动重写。';
        if (desired != null) _pending[field] = desired!;
      }
    } finally {
      if (field == ConfigurationField.worldbooks &&
          results[field] == ConfigurationResult.saved) {
        await _refreshMounts();
      }
      if (allowsAgentBindings &&
          field == ConfigurationField.model &&
          results[field] == ConfigurationResult.saved) {
        await _readModelOverrides();
      }
      saving = false;
      if (!closed) notifyListeners();
    }
    return results[field] ?? ConfigurationResult.failed;
  }

  Future<void> _refreshMounts() async {
    try {
      final current = await access.mounts(sessionId);
      await _scope();
      mountState = current;
      books = current.candidates;
    } catch (_) {
      error = '挂载结果已核实；来源诊断刷新失败，请重新读取。';
    }
  }

  void _accept(ConfigurationField field, Object actual) {
    switch (field) {
      case ConfigurationField.worldbooks:
        _bookBase = List<String>.from(actual as List);
        selectedBooks
          ..clear()
          ..addAll(_bookBase);
      case ConfigurationField.model:
        modelBase = modelDraft = actual as String;
      case ConfigurationField.speakerStrategy:
        strategyBase = strategyDraft = actual as String;
      case ConfigurationField.params:
        paramsBase = ChatParams.fromJson(actual as String);
        paramEdits.clear();
    }
    _pending.remove(field);
  }

  Future<void> recheck() async {
    if (!canRecheck) return;
    saving = true;
    error = null;
    notifyListeners();
    try {
      await _scope();
      for (final field in _pending.keys.toList()) {
        final actual = await _read(field);
        if (_matches(field, actual, _pending[field]!)) {
          _accept(field, actual);
          results[field] = ConfigurationResult.saved;
          notices[field] = '仅重新读取，已确认本项保存。';
        } else {
          results[field] = ConfigurationResult.conflict;
          notices[field] = '实际值与本次编辑不一致；缓冲保留，请取消后核对。';
          scopeInvalid = true;
        }
      }
      await _scope();
    } catch (_) {
      error = '仍无法核实原会话结果，编辑缓冲与数据库均保留；本次仅重读。';
    } finally {
      if ((worldbooksOnly || includeWorldbooks) &&
          results[ConfigurationField.worldbooks] == ConfigurationResult.saved) {
        await _refreshMounts();
      }
      saving = false;
      if (!closed) notifyListeners();
    }
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    await _inflight;
    await release();
    super.dispose();
  }
}

class _ConfigConflict implements Exception {
  const _ConfigConflict();
}

class _ModelUnavailable implements Exception {
  const _ModelUnavailable();
}
