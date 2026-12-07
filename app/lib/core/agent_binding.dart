import 'dart:convert';

import 'package:drift/drift.dart';

import 'chat/chat_recovery_identity.dart';
import 'chat/story_line.dart';
import 'db/app_database.dart';
import 'db/sqlite_busy_retry.dart';
import 'effective_history.dart';
import 'llm/resolve.dart';
import 'llm/llm.dart';
import 'llm/providers.dart';
import 'presets.dart';
import 'scoped_summary.dart';
import 'services/key_store.dart';
import 'session_contract.dart';
import 'turn_snapshot.dart';

typedef AgentBindingScope = ({
  String sessionId,
  String storyLineId,
  String characterId,
});

enum AgentBindingAction { initialize, edit, restoreInheritance }

enum AgentBindingModelSource { fixedCard, global, explicit, saved }

class AgentBindingException implements Exception {
  final String code;
  final String message;

  const AgentBindingException(this.code, this.message);

  @override
  String toString() => message;
}

/// The route displayed before approval. An explicit registered Mock is local.
typedef AgentModelRoute = ({String modelId, Uri? endpoint});

/// Validate against the same provider/model, key and URL used by resolveLlm.
/// The result can be recorded without carrying credentials.
Future<AgentModelRoute> resolveStrictAgentRoute(String modelId) async {
  final instance = await _resolveStrictAgentInstance(modelId);
  return (
    modelId: modelId,
    endpoint: instance.id == 'mock' ? null : Uri.parse(instance.baseUrl),
  );
}

/// Validate and construct the provider using one read of the endpoint. A
/// caller comparing routes checks the instance it will actually send with.
Future<LLMModel> _resolveStrictAgentInstance(String modelId) async {
  if (!isQualifiedAgentModelId(modelId) || modelId.contains(RegExp(r'\s'))) {
    throw const AgentBindingException('model_id', '请选择完整的服务商与模型标识。');
  }
  final (:provider, :model) = parseModel(modelId);
  try {
    final entries = (await KeyStore.readModelEntriesStrict())
        .where((entry) => entry['id'] == modelId)
        .toList();
    final entry = entries.singleOrNull;
    if (entry == null ||
        entry['provider'] != provider ||
        entry['model'] != model ||
        entry['enabled'] != true) {
      throw const AgentBindingException(
          'model_unavailable', '该模型缺失、已停用或与注册路由不一致。');
    }
    if (provider == 'mock') return getModel(provider, model);
    final key = await KeyStore.readApiKeyStrict(provider);
    final storedUrl = await KeyStore.readBaseUrlStrict(provider);
    final baseUrl = storedUrl.isEmpty ? defaultBaseUrl(provider) : storedUrl;
    final endpoint = Uri.tryParse(baseUrl.replaceFirst(RegExp(r'/+$'), ''));
    if (key.trim().isEmpty ||
        endpoint == null ||
        validateProviderBaseUrl(baseUrl) != null) {
      throw const AgentBindingException(
          'provider_route', '模型服务缺少有效凭据或 HTTP(S) 服务地址。');
    }
    return getModel(provider, model, apiKey: key, baseUrl: endpoint.toString());
  } on StateError {
    throw const AgentBindingException('provider_settings', '无法核实本机的模型注册与服务设置。');
  }
}

class AgentBindingSettings {
  final AgentBindingScope scope;
  final _BindingBase _base;
  final Preset? preset;
  final AgentBindingException? modelIssue;
  final AgentBindingException? presetIssue;
  final AgentBindingException? stateIssue;

  const AgentBindingSettings._(this.scope, this._base,
      {this.preset, this.modelIssue, this.presetIssue, this.stateIssue});

  CharacterAgentBinding? get binding => _base.binding;
  String get cardRevisionId => _base.fixed.cardRevision.id;
}

/// A successful preview describes the exact proposed recipient and sampling.
class AgentBindingProposal {
  final AgentBindingSettings base;
  final AgentBindingAction action;
  final AgentBindingModelSource source;
  final AgentModelRoute route;
  final Preset preset;
  final String? _requestedModel;
  final String _sampling;

  const AgentBindingProposal._(this.base, this.action, this.source, this.route,
      this.preset, this._requestedModel, this._sampling);
}

typedef _AgentStateBase = ({
  _BindingBase binding,
  int historyRevision,
  int nonAppendRevision,
  String historyDigest,
  CharacterAgentState? state,
  String? sharedMemory,
  String legacyDigest,
});

class AgentStateVerification {
  final AgentBindingScope scope;
  final _AgentStateBase _base;
  final int legacyMemoryCount;

  const AgentStateVerification._(
      this.scope, this._base, this.legacyMemoryCount);

  bool get hasSharedMemory => _base.sharedMemory?.isNotEmpty ?? false;
  bool get requiresLegacyDisposition =>
      hasSharedMemory || legacyMemoryCount > 0;
}

typedef StrictAgentBase = ({
  FixedAgentAuthorization authorization,
  AgentModelRoute route,
  Preset preset,
});

typedef StrictAgentGeneration = ({
  FixedAgentAuthorization authorization,
  LLMModel instance,
  Preset preset,
});

String strictAgentRouteDigest(LLMModel instance) => turnSnapshotDigest({
      'provider': instance.id,
      'model': instance.model,
      'endpoint': instance.baseUrl,
    });

typedef _BindingBase = ({
  String identity,
  FixedAgentCard fixed,
  CharacterAgentBinding? binding,
});

const _conflict =
    AgentBindingException('binding_conflict', '原绑定、资料或模型设置已变化，请刷新后重新确认。');

class AgentBindingService {
  final AppDatabase db;
  final StrictSessionAllowed allowed;

  const AgentBindingService(this.db, this.allowed);

  Future<
          Map<String,
              ({FixedAgentCard fixed, AgentModelRoute route, String preset})>>
      planInitialBindings(Conversation session,
          {Map<String, String> models = const {}}) async {
    final plans = <String,
        ({FixedAgentCard fixed, AgentModelRoute route, String preset})>{};
    for (final owner in sessionMemberIds(session).toSet()) {
      final fixed = await readFixedAgentCard(db, session, owner);
      if (fixed == null) throw _cardIssue;
      final card = jsonDecode(fixed.cardRevision.data);
      if (card is! Map<String, dynamic>) throw _cardIssue;
      final cardModel = card['default_model_id'];
      if (!models.containsKey(owner) && cardModel != null && cardModel is! String) {
        throw _invalidModelId;
      }
      final model =
          models[owner] ?? (cardModel as String? ?? await _readGlobalModel());
      plans[owner] = (
        fixed: fixed,
        route: await resolveStrictAgentRoute(model),
        preset: canonicalJson((await _inheritedPreset(card)).asParams()),
      );
    }
    return plans;
  }

  /// Apply an all-member plan inside the owning creation or migration transaction.
  Future<void> applyInitialBindings(
      String sid,
      String line,
      Map<String,
              ({FixedAgentCard fixed, AgentModelRoute route, String preset})>
          plans) async {
    final history = await readEffectiveHistoryState(db, sid, line);
    for (final entry in plans.entries) {
      final scope = (sessionId: sid, storyLineId: line, characterId: entry.key);
      final plan = entry.value;
      final old = await (db.select(db.characterAgentBindings)
            ..where((t) => _binds(t, scope)))
          .getSingleOrNull();
      final now = DateTime.now();
      final binding = await db.into(db.characterAgentBindings).insertReturning(
          CharacterAgentBindingsCompanion.insert(
            sessionId: sid,
            storyLineId: line,
            characterId: entry.key,
            cardRevisionId: plan.fixed.cardRevision.id,
            modelId: plan.route.modelId,
            presetJson: Value(plan.preset),
            revision: Value(old == null ? 0 : old.revision + 1),
            createdAt: old?.createdAt ?? now,
            updatedAt: old != null && now.isBefore(old.updatedAt)
                ? old.updatedAt
                : now,
          ),
          onConflict: DoUpdate((_) => CharacterAgentBindingsCompanion(
                cardRevisionId: Value(plan.fixed.cardRevision.id),
                modelId: Value(plan.route.modelId),
                presetJson: Value(plan.preset),
                revision: Value(old == null ? 0 : old.revision + 1),
                updatedAt: Value(old != null && now.isBefore(old.updatedAt)
                    ? old.updatedAt
                    : now),
              )));
      final authorization = (
        binding: binding,
        cardRevision: plan.fixed.cardRevision,
        sessionNovelId: plan.fixed.sessionNovelId,
        cardNovelId: plan.fixed.cardNovelId,
      );
      await _writeCleanState(authorization, history.revision, history.digest,
          await readOpaqueAgentState(db, binding));
    }
  }

  Future<AgentBindingSettings> inspect(AgentBindingScope scope) async {
    final settings = await db.transaction(() async {
      final base = await _readBase(scope);
      return _inspectProofs(scope, base);
    });
    final binding = settings.binding;
    if (binding == null) {
      _requireAllowed(scope);
      return settings;
    }
    try {
      await resolveStrictAgentRoute(binding.modelId);
    } on AgentBindingException catch (issue) {
      _requireAllowed(scope);
      return AgentBindingSettings._(scope, settings._base,
          preset: settings.preset,
          modelIssue: issue,
          presetIssue: settings.presetIssue,
          stateIssue: settings.stateIssue);
    }
    _requireAllowed(scope);
    return settings;
  }

  Future<AgentBindingProposal> preview(
    AgentBindingSettings base, {
    required AgentBindingAction action,
    String? modelId,
    Map<String, Object?> sampling = const {},
  }) async {
    if (await db.transaction(() => _readBase(base.scope)) != base._base) {
      throw _conflict;
    }
    return _preview(base, action, modelId, canonicalJson(sampling));
  }

  Future<AgentBindingSettings> confirm(
    AgentBindingProposal proposal, {
    required bool authorizePrivateContext,
    bool Function()? editorOwnsScope,
  }) async {
    final scope = proposal.base.scope;
    final preview = await _preview(proposal.base, proposal.action,
        proposal._requestedModel, proposal._sampling);
    final presetJson = canonicalJson(preview.preset.asParams());
    if (preview.route != proposal.route ||
        preview.source != proposal.source ||
        presetJson != canonicalJson(proposal.preset.asParams())) {
      throw _conflict;
    }
    _requireAllowed(scope, editorOwnsScope);
    enterSessionGeneration(db, scope.sessionId);
    try {
      return await runSqliteWriteTransaction(db, () async {
        // Reserve SQLite's writer before reading the scope or CAS base.
        // A second connection sees the winner's result before validating.
        await db.customStatement(
            'UPDATE character_agent_bindings SET revision = revision WHERE 0');
        final base = await _readBase(scope);
        if (base != proposal.base._base) throw _conflict;
        final old = base.binding;
        final oldPreset = proposal.base.preset;
        if (old != null &&
            old.cardRevisionId == base.fixed.cardRevision.id &&
            old.modelId == preview.route.modelId &&
            oldPreset != null &&
            canonicalJson(oldPreset.asParams()) == presetJson) {
          final result = await _inspectProofs(scope, base);
          _requireAllowed(scope, editorOwnsScope);
          return result;
        }

        final oldAuthorization = _authorization(base);
        final canResign = authorizePrivateContext && oldAuthorization != null;
        final state = canResign
            ? await readVerifiedOpaqueAgentState(db, oldAuthorization)
            : null;
        final key = ScopedSummaryKey.private(
            scope.sessionId, scope.storyLineId, scope.characterId);
        final summary =
            canResign ? await readScopedSummaryInput(db, key) : null;
        final now = DateTime.now();
        final updatedAt =
            old != null && now.isBefore(old.updatedAt) ? old.updatedAt : now;
        final changes = CharacterAgentBindingsCompanion(
          cardRevisionId: Value(base.fixed.cardRevision.id),
          modelId: Value(preview.route.modelId),
          presetJson: Value(presetJson),
          revision: Value(old == null ? 0 : old.revision + 1),
          updatedAt: Value(updatedAt),
        );
        if (old == null) {
          await db.into(db.characterAgentBindings).insert(changes.copyWith(
              sessionId: Value(scope.sessionId),
              storyLineId: Value(scope.storyLineId),
              characterId: Value(scope.characterId),
              cardRevisionId: Value(base.fixed.cardRevision.id),
              createdAt: Value(now)));
        } else {
          final changed = await (db.update(db.characterAgentBindings)
                ..where((row) =>
                    _binds(row, scope) & row.revision.equals(old.revision)))
              .write(changes);
          if (changed != 1) throw _conflict;
        }
        final saved = await _readBase(scope);
        final digest = fixedAgentAuthorizationDigest(_authorization(saved)!);
        if (state != null) {
          await (db.update(db.characterAgentStates)
                ..where((row) =>
                    row.sessionId.equals(scope.sessionId) &
                    row.storyLineId.equals(scope.storyLineId) &
                    row.characterId.equals(scope.characterId)))
              .write(CharacterAgentStatesCompanion(
                  authorizationDigest: Value(digest)));
        }
        if (summary != null) {
          await (db.update(db.characterPrivateSummaries)
                ..where((row) =>
                    row.sessionId.equals(scope.sessionId) &
                    row.storyLineId.equals(scope.storyLineId) &
                    row.characterId.equals(scope.characterId)))
              .write(CharacterPrivateSummariesCompanion(
                  authorizationDigest: Value(digest)));
        }
        if (old == null) await _initializeBoundMembers(scope);
        final result = await _inspectProofs(scope, saved);
        _requireAllowed(scope, editorOwnsScope);
        return result;
      });
    } finally {
      leaveSessionGeneration(db, scope.sessionId);
    }
  }

  Future<AgentStateVerification> previewStateVerification(
      AgentBindingScope scope) async {
    final (base, legacy) = await db.transaction(() => _readStateBase(scope));
    final proposal = AgentStateVerification._(scope, base, legacy.length);
    _requireAllowed(scope);
    return proposal;
  }

  Future<AgentBindingSettings> confirmStateVerification(
    AgentStateVerification proposal, {
    required bool disposeLegacyMemory,
    bool Function()? editorOwnsScope,
  }) async {
    final scope = proposal.scope;
    _requireAllowed(scope, editorOwnsScope);
    enterSessionGeneration(db, scope.sessionId);
    try {
      return await runSqliteWriteTransaction(db, () async {
        await db.customStatement(
            'UPDATE character_agent_states SET revision = revision WHERE 0');
        final (base, legacy) = await _readStateBase(scope);
        if (base != proposal._base) throw _conflict;
        final issue = _legacyIssue(base.sharedMemory, legacy);
        if (issue != null && !disposeLegacyMemory) throw issue;
        await archiveLegacyAgentMemories(db, legacy);
        if (proposal.hasSharedMemory) {
          final session = await _session(scope.sessionId);
          await (db.update(db.conversations)
                ..where((t) => t.id.equals(scope.sessionId)))
              .write(ConversationsCompanion(
                  memory: const Value(null),
                  archivedLegacyMemory:
                      Value(session.archivedLegacyMemory ?? session.memory)));
        }
        await _writeCleanState(_authorization(base.binding)!,
            base.historyRevision, base.historyDigest, base.state);
        final result = await _inspectProofs(scope, base.binding);
        _requireAllowed(scope, editorOwnsScope);
        return result;
      });
    } finally {
      leaveSessionGeneration(db, scope.sessionId);
    }
  }

  Future<(_AgentStateBase, List<Memory>)> _readStateBase(
      AgentBindingScope scope) async {
    final binding = await _readBase(scope);
    final authorization = _authorization(binding);
    if (authorization == null) {
      throw const AgentBindingException('binding_pending', '请先确认该角色的基础模型绑定。');
    }
    final session = await _session(scope.sessionId);
    final history =
        await readEffectiveHistoryState(db, scope.sessionId, scope.storyLineId);
    final legacy = await readUnarchivedLegacyAgentMemories(
        db, scope.sessionId, scope.storyLineId);
    return (
      (
        binding: binding,
        historyRevision: history.revision,
        nonAppendRevision: history.nonAppendRevision,
        historyDigest: history.digest,
        state: await readOpaqueAgentState(db, authorization.binding),
        sharedMemory: session.memory,
        legacyDigest: turnSnapshotDigest(
            {'rows': legacy.map((r) => r.toJson()).toList()}),
      ),
      legacy
    );
  }

  Future<Conversation> _session(String id) =>
      (db.select(db.conversations)..where((t) => t.id.equals(id))).getSingle();

  Future<void> _initializeBoundMembers(AgentBindingScope scope) async {
    final session = await _session(scope.sessionId);
    final legacy = await readUnarchivedLegacyAgentMemories(
        db, scope.sessionId, scope.storyLineId);
    if (_legacyIssue(session.memory, legacy) != null) return;
    final authorizations = <FixedAgentAuthorization>[];
    for (final owner in sessionMemberIds(session).toSet()) {
      final authorization = await readFixedAgentAuthorization(
          db, scope.sessionId, scope.storyLineId, owner);
      if (authorization == null) return;
      authorizations.add(authorization);
    }
    final history =
        await readEffectiveHistoryState(db, scope.sessionId, scope.storyLineId);
    for (final authorization in authorizations) {
      if (await readOpaqueAgentState(db, authorization.binding) == null) {
        await _writeCleanState(
            authorization, history.revision, history.digest, null);
      }
    }
  }

  Future<void> _writeCleanState(
      FixedAgentAuthorization authorization,
      int historyRevision,
      String historyDigest,
      CharacterAgentState? old) async {
    final binding = authorization.binding;
    final now = DateTime.now();
    final row = CharacterAgentStatesCompanion(
      stateJson: const Value('{"version":1}'),
      revision: const Value(0),
      effectiveHistoryRevision: Value(historyRevision),
      effectiveHistoryDigest: Value(historyDigest),
      authorizationDigest: Value(fixedAgentAuthorizationDigest(authorization)),
      updatedAt: Value(
          old != null && now.isBefore(old.updatedAt) ? old.updatedAt : now),
    );
    if (old == null) {
      await db.into(db.characterAgentStates).insert(row.copyWith(
            sessionId: Value(binding.sessionId),
            storyLineId: Value(binding.storyLineId),
            characterId: Value(binding.characterId),
            createdAt: Value(now),
          ));
    } else {
      final count = await (db.update(db.characterAgentStates)
            ..where((t) => matchesOpaqueAgentState(t, old)))
          .write(row);
      if (count != 1) throw _conflict;
    }
  }

  /// Resolve the persisted base for future strict operation preparation.
  Future<StrictAgentBase> resolve(AgentBindingScope scope) async {
    final resolved = await resolveGeneration(scope);
    return (
      authorization: resolved.authorization,
      route: (
        modelId: resolved.authorization.binding.modelId,
        endpoint: resolved.instance.id == 'mock'
            ? null
            : Uri.parse(resolved.instance.baseUrl),
      ),
      preset: resolved.preset,
    );
  }

  Future<StrictAgentGeneration> resolveGeneration(
      AgentBindingScope scope, {String? overrideModelId}) async {
    final (authorization, preset) = await db.transaction(() async {
      final base = await _readBase(scope);
      requirePersistedStrict(
          await _session(scope.sessionId), scope.storyLineId, allowed);
      final authorization = _authorization(base);
      if (authorization == null) {
        if (base.binding != null) throw _bindingChanged;
        throw const AgentBindingException('binding_pending', '请先确认该角色的基础模型绑定。');
      }
      final preset = _fixedPreset(authorization.binding.presetJson);
      try {
        await requireStrictAgentReady(
            db, scope.sessionId, scope.storyLineId, scope.characterId);
      } on StateError {
        throw (await _inspectProofs(scope, base)).stateIssue ?? _stateIssue;
      }
      return (authorization, preset);
    });
    final instance =
        await _resolveStrictAgentInstance(overrideModelId ?? authorization.binding.modelId);
    _requireAllowed(scope);
    return (authorization: authorization, instance: instance, preset: preset);
  }

  Future<_BindingBase> _readBase(AgentBindingScope scope) async {
    _requireAllowed(scope);
    final session = await (db.select(db.conversations)
          ..where((row) => row.id.equals(scope.sessionId)))
        .getSingleOrNull();
    if (session == null ||
        !isActiveStoryLine(session.storyLines, scope.storyLineId)) {
      throw const AgentBindingException('binding_scope', '原会话或活动故事线已失效。');
    }
    requirePersistedStrict(session, scope.storyLineId, allowed,
        requireReadyLine: false);
    final FixedAgentCard? fixed;
    try {
      fixed = await readFixedAgentCard(db, session, scope.characterId);
    } on FormatException {
      throw _cardIssue;
    }
    if (fixed == null) throw _cardIssue;
    final binding = await (db.select(db.characterAgentBindings)
          ..where((row) => _binds(row, scope)))
        .getSingleOrNull();
    if (binding != null && binding.cardRevisionId != fixed.cardRevision.id) {
      final previous = await (db.select(db.cardRevisions)
            ..where((row) => row.id.equals(binding.cardRevisionId) &
                row.cardId.equals(scope.characterId))).getSingleOrNull();
      if (previous == null) throw _cardIssue;
    }
    return (
      identity: await ChatRecoveryIdentity(db)
          .formal(scope.sessionId, scope.storyLineId),
      fixed: fixed,
      binding: binding,
    );
  }

  Future<AgentBindingProposal> _preview(AgentBindingSettings base,
      AgentBindingAction action, String? modelId, String sampling) async {
    _requireAllowed(base.scope);
    if ((base.binding == null) != (action == AgentBindingAction.initialize) ||
        (action == AgentBindingAction.restoreInheritance &&
            (modelId != null || sampling != '{}'))) {
      throw _conflict;
    }
    final Object? card;
    try {
      card = jsonDecode(base._base.fixed.cardRevision.data);
    } on FormatException {
      throw _cardIssue;
    }
    if (card is! Map<String, dynamic>) throw _cardIssue;
    final saved = action == AgentBindingAction.edit ? base.binding : null;
    final cardModel = card['default_model_id'];
    final inheritModel = modelId == null && saved == null;
    if (inheritModel && cardModel != null && cardModel is! String) {
      throw const AgentBindingException('model_id', '固定卡的默认模型标识无效。');
    }
    final fromCard =
        inheritModel && cardModel is String && cardModel.isNotEmpty;
    final source = modelId != null
        ? AgentBindingModelSource.explicit
        : saved != null
            ? AgentBindingModelSource.saved
            : fromCard
                ? AgentBindingModelSource.fixedCard
                : AgentBindingModelSource.global;
    final selected = modelId ??
        saved?.modelId ??
        (fromCard ? cardModel : await _readGlobalModel());
    final route = await resolveStrictAgentRoute(selected);
    final edits = jsonDecode(sampling) as Map<String, dynamic>;
    final savedPreset = saved == null ? null : base.preset;
    final preset =
        _mergePreset(savedPreset ?? await _inheritedPreset(card), edits);
    _requireAllowed(base.scope);
    return AgentBindingProposal._(
        base, action, source, route, preset, modelId, sampling);
  }

  Future<AgentBindingSettings> _inspectProofs(
      AgentBindingScope scope, _BindingBase base) async {
    final binding = base.binding;
    if (binding == null) return AgentBindingSettings._(scope, base);
    if (binding.cardRevisionId != base.fixed.cardRevision.id) {
      return AgentBindingSettings._(scope, base, stateIssue: _bindingChanged);
    }
    Preset? preset;
    AgentBindingException? presetIssue;
    try {
      preset = _fixedPreset(binding.presetJson);
    } on AgentBindingException catch (issue) {
      presetIssue = issue;
    }
    final authorization = _authorization(base);
    final state = authorization == null
        ? null
        : await readVerifiedOpaqueAgentState(db, authorization);
    final issue = _legacyIssue(
        (await _session(scope.sessionId)).memory,
        await readUnarchivedLegacyAgentMemories(
            db, scope.sessionId, scope.storyLineId));
    return AgentBindingSettings._(scope, base,
        preset: preset,
        presetIssue: presetIssue,
        stateIssue: issue ?? (state == null ? _stateIssue : null));
  }

  void _requireAllowed(AgentBindingScope scope, [bool Function()? ownsScope]) {
    if (!allowed(scope.sessionId) || !(ownsScope?.call() ?? true)) {
      throw const AgentBindingException(
          'binding_not_allowed', '当前会话的严格模式设置入口已失效。');
    }
  }
}

const _cardIssue =
    AgentBindingException('binding_card', '该角色已离开会话，或固定卡修订无法核实。');
const _stateIssue =
    AgentBindingException('agent_state_unready', '该角色的私有状态待独立验源。');
const _bindingChanged =
    AgentBindingException('strict_binding_changed', '固定资料已更新，请重新确认模型绑定并验源。');
const _invalidModelId = AgentBindingException('model_id', '固定卡的默认模型标识无效。');

AgentBindingException? _legacyIssue(String? shared, List<Memory> legacy) {
  final hasShared = shared?.isNotEmpty ?? false;
  if (legacy.isEmpty && !hasShared) return null;
  final sources = [
    if (legacy.isNotEmpty) '本故事线有 ${legacy.length} 条未归档的未分类记忆',
    if (hasShared) '此会话有旧共享摘要',
  ];
  return AgentBindingException(
      'agent_state_legacy_memory', '${sources.join('，')}。请在 Agent 状态验源时确认处置。');
}

const _presetIssue =
    AgentBindingException('binding_preset', '基础采样参数未确认或无效，请重新确认。');

Future<String> _readGlobalModel() async {
  try {
    return await KeyStore.readDefaultModelStrict();
  } on StateError {
    throw const AgentBindingException('provider_settings', '无法核实本机的全局默认模型。');
  }
}

Expression<bool> _binds(
        $CharacterAgentBindingsTable row, AgentBindingScope scope) =>
    row.sessionId.equals(scope.sessionId) &
    row.storyLineId.equals(scope.storyLineId) &
    row.characterId.equals(scope.characterId);

FixedAgentAuthorization? _authorization(_BindingBase base) {
  final binding = base.binding;
  if (binding == null ||
      binding.cardRevisionId != base.fixed.cardRevision.id ||
      !isQualifiedAgentModelId(binding.modelId)) {
    return null;
  }
  return (
    binding: binding,
    cardRevision: base.fixed.cardRevision,
    sessionNovelId: base.fixed.sessionNovelId,
    cardNovelId: base.fixed.cardNovelId,
  );
}

Preset _fixedPreset(String json) {
  final fields = jsonDecode(json);
  if (fields is! Map<String, dynamic> ||
      !defaultPreset.asParams().keys.every(fields.containsKey)) {
    // Old v27 objects remain readable in backups; their sampling was never
    // fixed by 2b. Confirm explicitly before the strict resolver uses it.
    throw _presetIssue;
  }
  return _mergePreset(defaultPreset, fields);
}

Future<Preset> _inheritedPreset(Map<String, dynamic> card) async {
  final String stored;
  try {
    stored = await KeyStore.readGlobalParamsStrict();
  } on StateError {
    throw const AgentBindingException('provider_settings', '无法核实本机的全局采样设置。');
  }
  final Object? global;
  try {
    global = stored.isEmpty ? <String, dynamic>{} : jsonDecode(stored);
  } on FormatException {
    throw _presetIssue;
  }
  final local = card['preset'];
  if (global is! Map<String, dynamic> ||
      (local != null && local is! Map<String, dynamic>)) {
    throw _presetIssue;
  }
  final fields = defaultPreset.asParams().keys;
  final inherited = _mergePreset(defaultPreset, {
    for (final key in const ['temperature', 'top_p', 'max_tokens'])
      if (global.containsKey(key)) key: global[key],
  });
  return _mergePreset(inherited, {
    if (local is Map<String, dynamic>)
      for (final key in fields)
        if (local.containsKey(key)) key: local[key],
  });
}

Preset _mergePreset(Preset base, Map<String, dynamic> fields) {
  final params = {...base.asParams(), ...fields};
  bool between(String key, double min, double max) {
    final value = params[key];
    return value is num && value.isFinite && value >= min && value <= max;
  }

  final maxTokens = params['max_tokens'];
  final stop = params['stop'];
  if (fields.keys.any((key) => !base.asParams().containsKey(key)) ||
      !between('temperature', 0, 2) ||
      !between('top_p', 0, 1) ||
      !between('frequency_penalty', -2, 2) ||
      !between('presence_penalty', -2, 2) ||
      maxTokens is! num ||
      !maxTokens.isFinite ||
      maxTokens != maxTokens.toInt() ||
      maxTokens <= 0 ||
      stop is! List ||
      stop.any((value) => value is! String || value.isEmpty)) {
    throw _presetIssue;
  }
  return Preset.fromJson({...params, 'stop': List<String>.unmodifiable(stop)});
}
