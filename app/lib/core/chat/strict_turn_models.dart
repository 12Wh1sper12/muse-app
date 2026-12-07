import 'dart:convert';

import '../agent_binding.dart';
import '../db/app_database.dart';
import '../effective_history.dart';
import '../llm/chat_params.dart';
import '../llm/llm.dart';
import '../llm/model_registry.dart';
import '../session_contract.dart';
import '../session_model_overrides.dart';
import '../turn_model_snapshot.dart';
import '../turn_repository.dart';
import '../turn_snapshot.dart';
import 'worldbook_scope.dart';
import 'worldbook_snapshot.dart';

export 'worldbook_snapshot.dart'
    show strictWorldbookScanDigest, strictWorldbookSourceDigest;

typedef FrozenCharacterModel = ({
  String modelId,
  String bindingModelId,
  LLMModel instance,
  FrozenCharacterParameters parameters,
});

const strictModelSnapshotConflict = StrictAgentGateException(
  'strict_model_snapshot_conflict',
  '原回合或世界书资料已变化，请按当前资料重新发送。',
);
const strictModelRouteChanged = StrictAgentGateException(
  'strict_model_route_changed',
  '原回合的模型服务地址已变化，请按当前设置重新发送。',
);
const strictModelPartialUnverified = StrictAgentGateException(
  'strict_model_partial_unverified',
  '这条未完成回复缺少可核实的原始请求配置，可以选择重新生成。',
);

class StrictTurnModels {
  final String operationId;
  final AgentBindingService bindings;
  final String? retryRunId;
  final bool resumePartial;
  final void Function(String digest)? onPrepared;

  const StrictTurnModels(this.operationId, this.bindings,
      {this.retryRunId, this.resumePartial = false, this.onPrepared});

  /// Restore only journal-bound material. A snapshot row is recovery evidence,
  /// never proof that the business transaction committed.
  Future<TurnWorldbookSnapshot> recoverWorldbooks(
      Conversation session, String storyLineId) async {
    final previous = await TurnRepository(bindings.db)
        .readModelOperation(session.id, storyLineId, operationId);
    if (retryRunId == null ||
        previous == null ||
        previous.preparedRunId != retryRunId ||
        previous.committedRunId != null) {
      throw strictModelSnapshotConflict;
    }
    final snapshot = await TurnWorldbookSnapshot.recover(bindings.db,
        sessionId: session.id,
        storyLineId: storyLineId,
        expectedNovelId: session.novelId,
        expectedBindings: activeBindings(session),
        operationId: operationId);
    final scope = snapshot.buildScope();
    if (previous.snapshot['worldbook_source_digest'] !=
            strictWorldbookSourceDigest(scope, session.worldbookState) ||
        previous.snapshot['worldbook_scan_digest'] !=
            strictWorldbookScanDigest(snapshot) ||
        strictWorldbookAuthorizationDigest(scope) !=
            strictWorldbookAuthorizationDigest(
                await GenerationWorldbookScope.resolve(
                    bindings.db, session.id))) {
      throw strictModelSnapshotConflict;
    }
    return snapshot;
  }

  Future<PreparedTurnModels> prepare({
    required AppDatabase copy,
    required Conversation session,
    required String storyLineId,
    required List<String> speakers,
    required ChatParams params,
    required Map<String, dynamic> intent,
    required Message? anchor,
    required GenerationWorldbookScope worldbooks,
  }) async {
    final live = bindings.db;
    requirePersistedStrict(session, storyLineId, bindings.allowed);
    await live.transaction(() async {
      final current = await (live.select(live.conversations)
            ..where((t) => t.id.equals(session.id)))
          .getSingle();
      requirePersistedStrict(current, storyLineId, bindings.allowed);
      if (current.isolationRevision != session.isolationRevision) {
        throw strictRolloutRevoked;
      }
    });
    final repo = TurnRepository(live);
    final previous =
        await repo.readModelOperation(session.id, storyLineId, operationId);
    final old = previous?.snapshot;
    if (retryRunId == null
        ? previous != null
        : previous == null ||
            previous.preparedRunId != retryRunId ||
            previous.committedRunId != null) {
      throw strictModelSnapshotConflict;
    }
    final revision = await TurnRepository(copy)
        .readAcquiredRevision(session.id, storyLineId);
    final history =
        await readEffectiveHistoryState(copy, session.id, storyLineId);
    final sourceDigest =
        strictWorldbookSourceDigest(worldbooks, session.worldbookState);
    final base = <String, dynamic>{
      'snapshot_schema': old?['snapshot_schema'] ?? 2,
      'operation_id': operationId,
      'session_id': session.id,
      'story_line_id': storyLineId,
      'base_session_revision': revision.session,
      'base_story_revision': revision.storyLine,
      'effective_history_revision': history.revision,
      'effective_history_non_append_revision': history.nonAppendRevision,
      'effective_history_digest': history.digest,
      'intent_digest': turnSnapshotDigest(intent),
      'member_digest': turnSnapshotDigest({
        'members': sessionMemberIds(session),
        'bindings': activeBindings(session),
      }),
      'anchor_message_id': anchor?.id,
      'anchor_message_version': anchor?.version,
      'worldbook_source_digest': sourceDigest,
    };
    if (old != null &&
        base.entries.any((entry) => old[entry.key] != entry.value)) {
      throw strictModelSnapshotConflict;
    }
    final originalAgents =
        (old?['agents'] as List?)?.cast<Map<String, dynamic>>();
    if (originalAgents != null &&
        (originalAgents.length != speakers.length ||
            List.generate(speakers.length, (i) => i).any(
                (i) => originalAgents[i]['character_id'] != speakers[i]))) {
      throw strictModelSnapshotConflict;
    }
    final origin = resumePartial
        ? await _partialOrigin(
            repo, session.id, storyLineId, anchor, speakers.singleOrNull)
        : null;
    final currentOverrides = old == null && origin == null
        ? readSessionModelOverrideLines(session)[storyLineId]?.byCharacter ??
            const <String, SessionModelOverride>{}
        : null;
    final frozen = <String, FrozenCharacterModel>{};
    final agents = <Map<String, dynamic>>[];
    for (final (index, speaker) in speakers.indexed) {
      final original = originalAgents?[index] ?? origin?.agent;
      final override = currentOverrides?[speaker];
      final source = original?['source'] ?? override?.source.wire ?? 'binding';
      final changeId = original?['change_id'] ?? override?.changeId;
      final selected = source == 'binding'
          ? null
          : (original?['model_id'] as String?) ?? override!.modelId;
      final StrictAgentGeneration resolved;
      try {
        resolved = await bindings.resolveGeneration((
          sessionId: session.id,
          storyLineId: storyLineId,
          characterId: speaker
        ), overrideModelId: selected);
      } on AgentBindingException catch (error) {
        final code = switch (error.code) {
          'agent_state_unready' ||
          'agent_state_legacy_memory' =>
            'strict_agent_unready',
          'binding_card' || 'strict_binding_changed' => 'strict_binding_mismatch',
          _ => error.code,
        };
        throw StrictAgentGateException(code, error.message);
      }
      final authorization = resolved.authorization;
      if (authorization !=
          await readFixedAgentAuthorization(
              copy, session.id, storyLineId, speaker)) {
        throw strictModelSnapshotConflict;
      }
      final binding = authorization.binding;
      final model = selected ?? binding.modelId;
      final route = strictAgentRouteDigest(resolved.instance);
      if (original != null && original['route_digest'] != route) {
        throw strictModelRouteChanged;
      }
      final parameters = original == null
          ? FrozenCharacterParameters(
              params.applyTo(resolved.preset),
              params.reasoning,
              params.contextWindow ?? resolveContextWindow(model),
              params.storyScale ?? StoryScale.off)
          : FrozenCharacterParameters.fromJson(
              original['parameters'] as Map<String, dynamic>);
      final encoded = parameters.toJson();
      final agent = <String, dynamic>{
        'character_id': speaker,
        'card_revision_id': binding.cardRevisionId,
        'binding_revision': binding.revision,
        'authorization_digest': fixedAgentAuthorizationDigest(authorization),
        'model_id': model,
        'route_digest': route,
        'parameters': encoded,
        'parameters_digest': turnSnapshotDigest(encoded),
        'source': source,
        if (changeId != null) 'change_id': changeId,
      };
      if (original != null && canonicalJson(original) != canonicalJson(agent)) {
        throw strictModelSnapshotConflict;
      }
      agents.add(agent);
      frozen[speaker] = (
        modelId: model,
        bindingModelId: binding.modelId,
        instance: resolved.instance,
        parameters: parameters
      );
    }
    return PreparedTurnModels(
        frozen,
        {...base, 'agents': agents},
        old,
        origin?.reference,
        strictWorldbookAuthorizationDigest(worldbooks),
        session.worldbookState,
        currentOverrides == null
            ? null
            : {
                for (final speaker in speakers)
                  speaker: currentOverrides[speaker]
              });
  }
}

class PreparedTurnModels {
  final Map<String, FrozenCharacterModel> speakers;
  final Map<String, dynamic> _payload;
  final Map<String, dynamic>? _old;
  final Map<String, dynamic>? origin;
  final String _worldbookAuthorizationDigest;
  final Map<String, SessionModelOverride?>? _newSelections;

  final String? _scannerState;
  GenerationWorldbookSnapshot? _preparedWorldbook;
  String? _preparedModelDigest;
  String? _preparedRunId;
  String? _preparedAttemptId;

  PreparedTurnModels(
      this.speakers,
      this._payload,
      this._old,
      this.origin,
      this._worldbookAuthorizationDigest,
      this._scannerState,
      this._newSelections);

  /// Bind the prepared row and original journal before handing control back
  /// to external code. Neither is a successful business commit receipt.
  Future<void> bindWorldbookEvidence(AppDatabase db,
      GenerationWorldbookSnapshot expected, String modelDigest) async {
    final prepared = await TurnRepository(db).requireWorldbookEvidence(
        expected: expected,
        modelDigest: modelDigest,
        scannerState: _scannerState);
    _preparedWorldbook = expected;
    _preparedModelDigest = modelDigest;
    _preparedRunId = prepared.$1;
    _preparedAttemptId = prepared.$2;
  }

  Map<String, dynamic> seal(String scanDigest) {
    final payload = {..._payload, 'worldbook_scan_digest': scanDigest};
    if (_old != null && canonicalJson(_old) != canonicalJson(payload)) {
      throw strictModelSnapshotConflict;
    }
    // Validate a newly captured parameter set before publishing it.
    return decodeTurnModelSnapshot(jsonEncode(payload));
  }

  Future<void> revalidateSources(AppDatabase db,
      {bool preparing = false}) async {
    if (!preparing) {
      final expected = _preparedWorldbook;
      final digest = _preparedModelDigest;
      if (expected == null || digest == null) throw strictModelSnapshotConflict;
      await TurnRepository(db).requireWorldbookEvidence(
          expected: expected,
          modelDigest: digest,
          scannerState: _scannerState,
          preparedRunId: _preparedRunId,
          preparedAttemptId: _preparedAttemptId);
    }
    final sid = _payload['session_id'] as String;
    final line = _payload['story_line_id'] as String;
    final session = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    final scope = await GenerationWorldbookScope.resolve(db, sid);
    final revision = await TurnRepository(db).readAcquiredRevision(sid, line);
    if (preparing && _newSelections != null) {
      final current = readSessionModelOverrideLines(session)[line]?.byCharacter;
      if (_newSelections.entries
          .any((entry) => current?[entry.key] != entry.value)) {
        throw strictModelSnapshotConflict;
      }
    }
    if (_worldbookAuthorizationDigest !=
            strictWorldbookAuthorizationDigest(scope) ||
        _payload['member_digest'] !=
            turnSnapshotDigest({
              'members': sessionMemberIds(session),
              'bindings': activeBindings(session),
            }) ||
        _payload['base_session_revision'] != revision.session ||
        _payload['base_story_revision'] != revision.storyLine) {
      throw strictModelSnapshotConflict;
    }
  }
}

Future<({Map<String, dynamic> agent, Map<String, dynamic> reference})?>
    _partialOrigin(TurnRepository repo, String sid, String line, Message? row,
        String? speaker) async {
  if (row == null ||
      speaker == null ||
      row.characterId != speaker ||
      row.role != 'assistant' ||
      !isEffectiveHistoryMessage(row) ||
      row.provenance == null) {
    throw strictModelPartialUnverified;
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(row.provenance!);
  } on FormatException {
    throw strictModelPartialUnverified;
  }
  if (decoded is! Map<String, dynamic> ||
      !const {'stopped', 'failed', 'truncated'}
          .contains(decoded['generation_status']) ||
      decoded['generation_operation_id'] is! String ||
      decoded['character_id'] != speaker ||
      decoded['generation_model_message_digest'] !=
          strictModelMessageDigest(
              sid, line, row.id, row.version, speaker, row.content)) {
    throw strictModelPartialUnverified;
  }
  final journal = await repo.readModelOperation(
      sid, line, decoded['generation_operation_id'] as String);
  if (journal == null || journal.committedRunId == null) {
    throw strictModelPartialUnverified;
  }
  final reference = turnModelSnapshotReference(journal.snapshot);
  final agent = (journal.snapshot['agents'] as List)
      .cast<Map<String, dynamic>>()
      .where((entry) => entry['character_id'] == speaker)
      .singleOrNull;
  if (agent == null ||
      decoded['generation_model_snapshot_digest'] !=
          reference['snapshot_digest'] ||
      decoded['card_revision_id'] != agent['card_revision_id'] ||
      row.modelId != agent['model_id']) {
    throw strictModelPartialUnverified;
  }
  return (agent: agent, reference: reference);
}

String strictModelMessageDigest(String sid, String line, String messageId,
        int version, String speaker, String content) =>
    turnSnapshotDigest({
      'session_id': sid,
      'story_line_id': line,
      'message_id': messageId,
      'version': version,
      'character_id': speaker,
      'content': content,
    });
