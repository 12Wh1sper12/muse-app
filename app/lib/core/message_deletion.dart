import 'dart:convert';

import 'package:drift/drift.dart';

import 'db/app_database.dart';
import 'effective_history.dart';
import 'session_contract.dart';
import 'turn_snapshot.dart';

Future<void> invalidateDeletedMessageProjections(
  AppDatabase db,
  String sessionId,
  String storyLineId,
  List<Message> deleted, {
  required bool historyReplaced,
}) async {
  if (deleted.isEmpty ||
      deleted.every((row) => row.visibility == 'quarantined') ||
      (!historyReplaced && !deleted.any(isEffectiveHistoryMessage))) {
    return;
  }
  final session = await (db.select(db.conversations)
        ..where((t) => t.id.equals(sessionId)))
      .getSingleOrNull();
  final members = session == null ? null : sessionMemberIds(session);
  // Departed states remain historical rows with their original source stamps.
  // Only active projections participate in deletion-driven invalidation.
  await (db.delete(db.characterAgentStates)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.storyLineId.equals(storyLineId) &
            (members == null
                ? const Constant(true)
                : t.characterId.isIn(members))))
      .go();
  await clearLiveHistorySummaries(db, sessionId, storyLineId, members);
}

Future<void> clearLiveHistorySummaries(AppDatabase db, String sessionId,
    String storyLineId, Iterable<String>? members) async {
  await (db.delete(db.characterPrivateSummaries)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.storyLineId.equals(storyLineId) &
            (members == null
                ? const Constant(true)
                : t.characterId.isIn(members))))
      .go();
  await (db.delete(db.conversationPublicSummaries)
        ..where((t) =>
            t.sessionId.equals(sessionId) & t.storyLineId.equals(storyLineId)))
      .go();
}

/// Clear dependencies of rows actually removed by the caller, in the same
/// transaction. Coordinated turns call this on the live DB after freeze.
Future<void> cleanDeletedMessageReferences(
  AppDatabase db,
  Iterable<Message> deleted, {
  bool historyReplaced = false,
}) async {
  final scopes = <(String, String), List<Message>>{};
  for (final row in deleted) {
    (scopes[(row.sessionId, row.storyLineId)] ??= []).add(row);
  }
  for (final entry in scopes.entries) {
    final (sessionId, storyLineId) = entry.key;
    final ids = entry.value.map((row) => row.id).toSet();
    await db.customUpdate(
      'UPDATE memories SET source_message_id = NULL, '
      'is_superseded = CASE WHEN effective_history_digest <> \'\' '
      'AND visibility <> \'legacy_unclassified\' THEN 1 ELSE is_superseded END '
      'WHERE session_id = ? AND story_line_id = ? '
      'AND source_message_id IN (SELECT value FROM json_each(?))',
      variables: [
        Variable.withString(sessionId),
        Variable.withString(storyLineId),
        Variable.withString(jsonEncode(ids.toList())),
      ],
      updates: {db.memories},
      updateKind: UpdateKind.update,
    );

    await invalidateDeletedMessageProjections(
        db, sessionId, storyLineId, entry.value,
        historyReplaced: historyReplaced);
    final events = await db.customSelect(
      'SELECT run_id, sequence, kind, payload_json FROM turn_events '
      'WHERE session_id = ? AND story_line_id = ? AND kind IN (?, ?)',
      variables: [
        Variable.withString(sessionId),
        Variable.withString(storyLineId),
        Variable.withString(turnSnapshotKind),
        Variable.withString(archivedTurnSnapshotKind),
      ],
    ).get();
    for (final event in events) {
      final evidence = decodeTurnSnapshotEvidence(
          event.read<String>('kind'), event.read<String>('payload_json'));
      final removed =
          turnSnapshotMessageIds(evidence.snapshot).intersection(ids);
      if (removed.isEmpty) continue;
      await db.customStatement(
        'UPDATE turn_events SET kind = ?, payload_json = ? '
        'WHERE run_id = ? AND sequence = ?',
        [
          archivedTurnSnapshotKind,
          jsonEncode({
            'snapshot_payload': evidence.originalPayload,
            'deleted_message_ids': {
              ...evidence.deletedMessageIds,
              ...removed,
            }.toList()
              ..sort(),
          }),
          event.read<String>('run_id'),
          event.read<int>('sequence'),
        ],
      );
    }
  }
}
