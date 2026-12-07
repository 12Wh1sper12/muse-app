import 'dart:convert';

import 'llm/chat_params.dart';
import 'presets.dart';
import 'session_contract.dart';
import 'session_model_overrides.dart';
import 'turn_snapshot.dart';

const turnModelSnapshotKind = 'turn_model_snapshot';
const turnModelSnapshotAttemptKind = 'turn_model_snapshot_attempt';
const turnModelSnapshotCommittedKind = 'turn_model_snapshot_committed';

const _scope = {
  'snapshot_schema',
  'operation_id',
  'session_id',
  'story_line_id',
};
const _snapshotFields = {
  ..._scope,
  'base_session_revision',
  'base_story_revision',
  'effective_history_revision',
  'effective_history_non_append_revision',
  'effective_history_digest',
  'intent_digest',
  'member_digest',
  'anchor_message_id',
  'anchor_message_version',
  'worldbook_source_digest',
  'worldbook_scan_digest',
  'agents',
};
const _agentFields = {
  'character_id',
  'card_revision_id',
  'binding_revision',
  'authorization_digest',
  'model_id',
  'route_digest',
  'parameters',
  'parameters_digest',
  'source',
};
const _parameterFields = {
  'temperature',
  'top_p',
  'max_tokens',
  'frequency_penalty',
  'presence_penalty',
  'stop',
  'reasoning',
  'context_window',
  'story_scale',
};

bool _id(Object? value) =>
    value is String && value.trim().isNotEmpty && !value.contains('\u0000');
bool _revision(Object? value) => value is int && value >= 0;
bool _digest(Object? value) =>
    value is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(value);
bool _fields(Map<String, dynamic> value, Set<String> fields) =>
    value.length == fields.length && value.keys.every(fields.contains);
bool _between(Object? value, num low, num high) =>
    value is num && value.isFinite && value >= low && value <= high;

Map<String, dynamic> _decode(String raw, Set<String> fields) {
  final value = jsonDecode(raw);
  if (value is! Map<String, dynamic> ||
      !_fields(value, fields) ||
      value['snapshot_schema'] is! int ||
      !const {1, 2}.contains(value['snapshot_schema']) ||
      !['operation_id', 'session_id', 'story_line_id']
          .every((key) => _id(value[key]))) {
    throw const FormatException('invalid turn model snapshot scope');
  }
  return value;
}

Map<String, dynamic> decodeTurnModelSnapshot(String raw) {
  final value = _decode(raw, _snapshotFields);
  final anchor = value['anchor_message_id'];
  final version = value['anchor_message_version'];
  final agents = value['agents'];
  if (!(anchor == null ? version == null : _id(anchor) && _revision(version)) ||
      ![
        'base_session_revision',
        'base_story_revision',
        'effective_history_revision',
        'effective_history_non_append_revision',
      ].every((key) => _revision(value[key])) ||
      ![
        'effective_history_digest',
        'intent_digest',
        'member_digest',
        'worldbook_source_digest',
        'worldbook_scan_digest',
      ].every((key) => _digest(value[key])) ||
      agents is! List ||
      agents.isEmpty) {
    throw const FormatException('invalid turn model snapshot proof');
  }
  final owners = <String>{};
  final changes = <String, (Object?, String, Object?)>{};
  for (final agent in agents) {
    if (agent is! Map<String, dynamic> ||
        !_id(agent['character_id']) ||
        !_id(agent['card_revision_id']) ||
        !_revision(agent['binding_revision']) ||
        !_digest(agent['authorization_digest']) ||
        !_digest(agent['route_digest']) ||
        agent['model_id'] is! String ||
        !isQualifiedAgentModelId(agent['model_id'] as String) ||
        !owners.add(agent['character_id'] as String)) {
      throw const FormatException('invalid turn model snapshot agent');
    }
    final source = agent['source'];
    final override = source == SessionModelSource.agent.wire ||
        source == SessionModelSource.all.wire;
    if (override && value['snapshot_schema'] == 2) {
      final change = agent['change_id'];
      if (!_fields(agent, {..._agentFields, 'change_id'}) ||
          !isSessionModelChangeId(change) ||
          (agent['model_id'] as String).contains(RegExp(r'\s'))) {
        throw const FormatException('invalid model override provenance');
      }
      final id = change as String;
      final identity =
          (source, agent['model_id'] as String, agent['route_digest']);
      final previous = changes[id];
      if (previous != null &&
          (source != SessionModelSource.all.wire || previous != identity)) {
        throw const FormatException('conflicting model override action');
      }
      changes[id] = identity;
    } else if (source != 'binding' || !_fields(agent, _agentFields)) {
      throw const FormatException('invalid turn model snapshot agent source');
    }
    final parameters = agent['parameters'];
    if (parameters is! Map<String, dynamic> ||
        !_fields(parameters, _parameterFields) ||
        !_between(parameters['temperature'], 0, 2) ||
        !_between(parameters['top_p'], 0, 1) ||
        !_between(parameters['frequency_penalty'], -2, 2) ||
        !_between(parameters['presence_penalty'], -2, 2) ||
        parameters['max_tokens'] is! int ||
        (parameters['max_tokens'] as int) <= 0 ||
        parameters['context_window'] is! int ||
        (parameters['context_window'] as int) <= 0 ||
        parameters['stop'] is! List ||
        (parameters['stop'] as List)
            .any((value) => value is! String || value.isEmpty) ||
        (parameters['reasoning'] != null &&
            !ReasoningLevel.values
                .any((entry) => entry.key == parameters['reasoning'])) ||
        !StoryScale.values
            .any((entry) => entry.key == parameters['story_scale']) ||
        agent['parameters_digest'] != turnSnapshotDigest(parameters)) {
      throw const FormatException('invalid turn model snapshot parameters');
    }
  }
  return value;
}

Map<String, dynamic> decodeTurnModelSnapshotReference(String raw) {
  final value = _decode(raw, {..._scope, 'snapshot_digest'});
  if (!_digest(value['snapshot_digest'])) {
    throw const FormatException('invalid turn model snapshot reference');
  }
  return value;
}

Map<String, dynamic> turnModelSnapshotReference(Map<String, dynamic> payload) =>
    {
      for (final key in _scope) key: payload[key],
      'snapshot_digest': turnSnapshotDigest(payload),
    };

class FrozenCharacterParameters {
  final Preset preset;
  final ReasoningLevel? reasoning;
  final int contextWindow;
  final StoryScale storyScale;

  FrozenCharacterParameters(
      this.preset, this.reasoning, this.contextWindow, this.storyScale);

  factory FrozenCharacterParameters.fromJson(Map<String, dynamic> json) =>
      FrozenCharacterParameters(
        Preset.fromJson(json),
        json['reasoning'] == null
            ? null
            : ReasoningLevel.fromKey(json['reasoning'] as String),
        json['context_window'] as int,
        StoryScale.fromKey(json['story_scale'] as String),
      );

  Map<String, dynamic> toJson() => {
        ...preset.asParams(),
        'reasoning': reasoning?.key,
        'context_window': contextWindow,
        'story_scale': storyScale.key,
      };
}
