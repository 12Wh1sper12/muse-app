import 'package:drift/drift.dart';

import '../db/app_database.dart';
import '../turn_snapshot.dart';

/// A snapshot event that would be affected by rows removed by regeneration.
/// The event payload remains owned by the journal and is never rewritten here.
class RegenerationSnapshotReference {
  final String runId;
  final int sequence;
  final String kind;
  final List<String> messageIds;

  const RegenerationSnapshotReference({
    required this.runId,
    required this.sequence,
    required this.kind,
    required this.messageIds,
  });
}

/// The complete impact of the regeneration write path.
///
/// [truncated] is the exact set deleted by grouped regeneration. [mutationRows]
/// includes those rows and a selected or standalone target that will change.
typedef RegenerationImpact = ({
  Message target,
  List<Message> truncated,
  List<Message> mutationRows,
  List<String> cleanupMessageIds,
  List<Memory> memoryReferences,
  List<RegenerationSnapshotReference> snapshotReferences,
  bool clearsLiveProjections,
});

/// Returns departed-member rows that would be changed by a mutation.
///
/// The same predicate is used by regeneration preflight and by working-copy
/// freeze. Departed history remains readable, but the current-member turn may
/// not delete, update, or insert a row owned by a departed member.
List<Message> departedMessageMutations({
  required Iterable<Message> before,
  required Iterable<Message> after,
  required Set<String> memberIds,
}) {
  final beforeById = {for (final row in before) row.id: row};
  final afterById = {for (final row in after) row.id: row};
  final ids = {...beforeById.keys, ...afterById.keys};
  final changed = <Message>[];
  for (final id in ids) {
    final previous = beforeById[id];
    final next = afterById[id];
    if (previous == next) continue;
    final previousOwner = previous?.characterId;
    final nextOwner = next?.characterId;
    final previousDeparted =
        previousOwner != null && !memberIds.contains(previousOwner);
    final nextDeparted = nextOwner != null && !memberIds.contains(nextOwner);
    if (previousDeparted || nextDeparted) {
      changed.add(next ?? previous!);
    }
  }
  return changed;
}

/// The existing rows touched by regeneration. The first regeneration of a
/// standalone message creates a group without truncating following rows.
Future<RegenerationImpact?> readRegenerationImpact(AppDatabase db,
    String sessionId, String storyLineId, String targetId) async {
  final target = await (db.select(db.messages)
        ..where((t) =>
            t.id.equals(targetId) &
            t.sessionId.equals(sessionId) &
            t.storyLineId.equals(storyLineId) &
            t.visibility.equals('public')))
      .getSingleOrNull();
  if (target == null) return null;

  final groupId = target.groupId;
  final scoped = groupId == null
      ? const <Message>[]
      : await (db.select(db.messages)
            ..where((t) =>
                t.sessionId.equals(sessionId) &
                t.storyLineId.equals(storyLineId))
            ..orderBy([
              (t) => OrderingTerm.asc(t.createdAt),
              (_) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
            ]))
          .get();
  final truncated = groupId == null
      ? const <Message>[]
      : scoped
          .skipWhile((row) => row.id != target.id)
          .skip(1)
          .where((row) => row.groupId != groupId)
          .toList(growable: false);

  // A grouped target changes only when it is selected. An ungrouped target is
  // promoted to the first version of a new group.
  final mutationRows = <Message>[
    if (groupId == null || target.isSelected) target,
    ...truncated,
  ];
  final cleanupMessageIds =
      truncated.map((row) => row.id).toList(growable: false);
  final memoryReferences = cleanupMessageIds.isEmpty
      ? const <Memory>[]
      : await (db.select(db.memories)
            ..where((t) =>
                t.sessionId.equals(sessionId) &
                t.storyLineId.equals(storyLineId) &
                t.sourceMessageId.isIn(cleanupMessageIds)))
          .get();

  final snapshotReferences = <RegenerationSnapshotReference>[];
  if (cleanupMessageIds.isNotEmpty) {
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
    final cleanupIds = cleanupMessageIds.toSet();
    for (final event in events) {
      final evidence = decodeTurnSnapshotEvidence(
          event.read<String>('kind'), event.read<String>('payload_json'));
      final messageIds = turnSnapshotMessageIds(evidence.snapshot).toList()
        ..sort();
      if (messageIds.toSet().intersection(cleanupIds).isEmpty) continue;
      snapshotReferences.add(RegenerationSnapshotReference(
        runId: event.read<String>('run_id'),
        sequence: event.read<int>('sequence'),
        kind: event.read<String>('kind'),
        messageIds: List.unmodifiable(messageIds),
      ));
    }
  }

  return (
    target: target,
    truncated: List<Message>.unmodifiable(truncated),
    mutationRows: List<Message>.unmodifiable(mutationRows),
    cleanupMessageIds: List<String>.unmodifiable(cleanupMessageIds),
    memoryReferences: List<Memory>.unmodifiable(memoryReferences),
    snapshotReferences:
        List<RegenerationSnapshotReference>.unmodifiable(snapshotReferences),
    clearsLiveProjections: truncated.any((row) => row.visibility == 'public'),
  );
}
