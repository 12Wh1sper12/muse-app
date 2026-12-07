/// v26 narrow committed turn snapshot codec.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

const int turnSnapshotSchema = 1;

const turnSnapshotKind = 'turn_snapshot';
const archivedTurnSnapshotKind = 'turnSnapshotArchived';

bool isTurnSnapshotKind(String kind) =>
    kind == turnSnapshotKind || kind == archivedTurnSnapshotKind;

/// Returns canonical JSON (sorted object keys, no insignificant whitespace).
String canonicalJson(Object? value) {
  Object? normalize(Object? input) {
    if (input is Map) {
      final keys = input.keys.map((key) => key.toString()).toList()..sort();
      return <String, dynamic>{
        for (final key in keys) key: normalize(input[key]),
      };
    }
    if (input is List) return input.map(normalize).toList();
    return input;
  }

  return jsonEncode(normalize(value));
}

String turnSnapshotDigest(Map<String, dynamic> payload) =>
    sha256.convert(utf8.encode(canonicalJson(payload))).toString();

const _snapshotFields = {
  'snapshot_schema',
  'run_id',
  'attempt_id',
  'session_id',
  'story_line_id',
  'base_session_revision',
  'base_story_revision',
  'effective_history_revision',
  'effective_history_digest',
  'public_history_ids',
  'agents',
};
const _agentFields = {
  'character_id',
  'card_revision_id',
  'model_id',
  'preset_digest',
  'private_state_revision',
  'summary_cursor_message_id',
  'summary_cursor_rowid',
  'summary_prefix_digest',
  'publication_policy',
};

bool _id(Object? value) =>
    value is String && value.trim().isNotEmpty && !value.contains('\u0000');

bool _revision(Object? value) => value is int && value >= 0;

bool _digest(Object? value) =>
    value is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(value);

bool _fields(Map<String, dynamic> value, Set<String> fields) =>
    value.length == fields.length && value.keys.every(fields.contains);

/// Validate the narrow snapshot. Reject missing or unknown fields so backup
/// cannot persist private text in an extension to this journal event.
Map<String, dynamic> decodeTurnSnapshot(String raw) {
  final value = jsonDecode(raw);
  if (value is! Map<String, dynamic> ||
      !_fields(value, _snapshotFields) ||
      value['snapshot_schema'] is! int ||
      value['snapshot_schema'] != turnSnapshotSchema ||
      !['run_id', 'attempt_id', 'session_id', 'story_line_id']
          .every((key) => _id(value[key])) ||
      ![
        'base_session_revision',
        'base_story_revision',
        'effective_history_revision'
      ].every((key) => _revision(value[key])) ||
      value['public_history_ids'] is! List ||
      value['agents'] is! List ||
      (value['effective_history_digest'] != '' &&
          !_digest(value['effective_history_digest']))) {
    throw const FormatException('invalid turn snapshot shape');
  }
  final historyIds = <String>{};
  for (final id in value['public_history_ids'] as List) {
    if (!_id(id) || !historyIds.add(id as String)) {
      throw const FormatException('invalid turn snapshot history ID');
    }
  }
  final owners = <String>{};
  for (final agent in value['agents'] as List) {
    if (agent is! Map<String, dynamic> ||
        !_fields(agent, _agentFields) ||
        !['character_id', 'card_revision_id', 'model_id']
            .every((key) => _id(agent[key])) ||
        !_digest(agent['preset_digest']) ||
        !_revision(agent['private_state_revision']) ||
        !const {'public', 'private', 'quarantine'}
            .contains(agent['publication_policy']) ||
        !owners.add(agent['character_id'] as String)) {
      throw const FormatException('invalid turn snapshot agent');
    }
    final cursor = agent['summary_cursor_message_id'];
    final rowid = agent['summary_cursor_rowid'];
    final prefix = agent['summary_prefix_digest'];
    if (cursor == null
        ? rowid != null || prefix != null
        : !_id(cursor) ||
            rowid is! int ||
            rowid <= 0 ||
            (prefix != null && !_digest(prefix))) {
      throw const FormatException('invalid turn snapshot cursor');
    }
  }
  return value;
}

/// D1 digest: the complete canonical payload is hashed at write time and
/// rechecked only for validation. The payload itself is never rewritten.
String validateTurnSnapshotAndDigest(String raw) {
  final payload = decodeTurnSnapshot(raw);
  return turnSnapshotDigest(payload);
}

Set<String> turnSnapshotMessageIds(Map<String, dynamic> snapshot) => {
      ...(snapshot['public_history_ids'] as List).cast<String>(),
      for (final agent in (snapshot['agents'] as List).cast<Map>())
        if (agent['summary_cursor_message_id'] case final String id) id,
    };

typedef TurnSnapshotEvidence = ({
  String originalPayload,
  Map<String, dynamic> snapshot,
  Set<String> deletedMessageIds,
});

/// Archive metadata is outside the original payload so D3 rowids and the
/// original payload bytes survive even when the referenced live rows do not.
TurnSnapshotEvidence decodeTurnSnapshotEvidence(String kind, String raw) {
  if (kind == turnSnapshotKind) {
    return (
      originalPayload: raw,
      snapshot: decodeTurnSnapshot(raw),
      deletedMessageIds: const <String>{},
    );
  }
  final archive = jsonDecode(raw);
  if (archive is! Map<String, dynamic> ||
      !_fields(archive, {'snapshot_payload', 'deleted_message_ids'}) ||
      archive['snapshot_payload'] is! String ||
      archive['deleted_message_ids'] is! List) {
    throw const FormatException('invalid archived turn snapshot shape');
  }
  final payload = archive['snapshot_payload'] as String;
  final snapshot = decodeTurnSnapshot(payload);
  final members = turnSnapshotMessageIds(snapshot);
  final deleted = <String>{};
  for (final id in archive['deleted_message_ids'] as List) {
    if (id is! String || !members.contains(id) || !deleted.add(id)) {
      throw const FormatException('invalid archived turn snapshot deletion ID');
    }
  }
  if (deleted.isEmpty) {
    throw const FormatException('archived turn snapshot has no deletion IDs');
  }
  return (
    originalPayload: payload,
    snapshot: snapshot,
    deletedMessageIds: deleted
  );
}
