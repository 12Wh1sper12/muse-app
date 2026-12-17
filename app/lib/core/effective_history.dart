import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import 'chat/story_line.dart';
import 'db/app_database.dart';
import 'state_snapshot.dart';
import 'turn_snapshot.dart';

const effectiveHistoryDigestVersion = 2;

bool isEffectiveHistoryMessage(Message message) =>
    message.visibility == 'public' &&
    message.variant == null &&
    (message.groupId == null || message.groupId == '' || message.isSelected);

/// Capture the effective events in the same order as normal chat history.
Future<List<Message>> readEffectiveHistory(
    AppDatabase db, String sessionId, String storyLineId) {
  return (db.select(db.messages)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.storyLineId.equals(storyLineId) &
            t.visibility.equals('public') &
            t.variant.isNull() &
            (t.groupId.isNull() |
                t.groupId.equals('') |
                t.isSelected.equals(true)))
        ..orderBy([
          (t) => OrderingTerm.asc(t.createdAt),
          (_) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
        ]))
      .get();
}

List<Map<String, dynamic>> effectiveHistoryDigestPayload(
    Iterable<Message> history) {
  var position = 0;
  return [
    for (final message in history)
      {
        'position': position++,
        'id': message.id,
        'role': message.role,
        'character_id': message.characterId,
        'content': message.content,
        'group_id': message.groupId,
        'version': message.version,
        'is_selected': message.isSelected,
        'variant': message.variant,
        'story_line_id': message.storyLineId,
      },
  ];
}

String effectiveHistoryDigest(Iterable<Message> history) {
  final payload = canonicalJson([
    ...effectiveHistoryDigestPayload(history),
  ]);
  return sha256.convert(utf8.encode(payload)).toString();
}

/// Each item includes its original position and can be reused by any prefix.
List<String> encodeEffectiveHistoryItems(Iterable<Message> history) =>
    effectiveHistoryDigestPayload(history).map(canonicalJson).toList();

/// Hashes the canonical v2 array containing the first [length] encoded items.
String effectiveHistoryPrefixDigest(List<String> encodedItems, int length) {
  final payload = '[${encodedItems.take(length).join(',')}]';
  return sha256.convert(utf8.encode(payload)).toString();
}

class EffectiveHistoryState {
  final int revision;
  final String digest;

  final int nonAppendRevision;
  final int length;

  /// The last effective message before a mutation.
  final String? lastId;

  /// Every message of the line before a mutation, effective or not. Only a
  /// captured state carries it; the state snapshot follows history with it.
  final Set<String>? lineMessageIds;

  const EffectiveHistoryState({
    required this.revision,
    required this.digest,
    required this.nonAppendRevision,
    required this.length,
    this.lastId,
    this.lineMessageIds,
  });
}

/// Capture the current effective history identity inside the caller's
/// transaction. The revision row is created lazily for old databases.
Future<EffectiveHistoryState> captureEffectiveHistoryState(
    AppDatabase db, String sessionId, String storyLineId) async {
  await db.customStatement(
    'INSERT OR IGNORE INTO turn_story_revisions '
    '(session_id, story_line_id, revision) VALUES (?, ?, 0)',
    [sessionId, storyLineId],
  );
  final state = await readEffectiveHistoryState(db, sessionId, storyLineId);
  final ids = await db.customSelect(
    'SELECT id FROM messages WHERE session_id = ? AND story_line_id = ?',
    variables: [
      Variable.withString(sessionId),
      Variable.withString(storyLineId)
    ],
  ).get();
  return EffectiveHistoryState(
    revision: state.revision,
    digest: state.digest,
    nonAppendRevision: state.nonAppendRevision,
    length: state.length,
    lastId: state.lastId,
    lineMessageIds: {for (final row in ids) row.read<String>('id')},
  );
}

Future<EffectiveHistoryState> readEffectiveHistoryState(
    AppDatabase db, String sessionId, String storyLineId) async {
  final revisions = await readHistoryRevisions(db, sessionId, storyLineId);
  final history = await readEffectiveHistory(db, sessionId, storyLineId);
  return EffectiveHistoryState(
    revision: revisions.revision,
    digest: effectiveHistoryDigest(history),
    nonAppendRevision: revisions.nonAppendRevision,
    length: history.length,
    lastId: history.isEmpty ? null : history.last.id,
  );
}

/// Finalize a history mutation inside the same transaction as the caller's
/// writes. An unrelated metadata change leaves the effective revision alone.
Future<EffectiveHistoryState> finalizeEffectiveHistoryMutation(AppDatabase db,
    String sessionId, String storyLineId, EffectiveHistoryState before,
    {bool forceAdvance = false}) async {
  final history = await readEffectiveHistory(db, sessionId, storyLineId);
  final digest = effectiveHistoryDigest(history);
  final historyChanged = digest != before.digest;
  final changed = forceAdvance || historyChanged;
  // A stable final digest alone cannot record an edit followed by a later
  // reversal. Advance this counter in the same transaction as each durable
  // non-append change. The entire line shares one conservative counter.
  final nonAppendChange = historyChanged &&
      (history.length <= before.length ||
          effectiveHistoryDigest(history.take(before.length)) != before.digest);
  final nonAppendRevision =
      before.nonAppendRevision + (nonAppendChange ? 1 : 0);
  if (historyChanged) {
    await _followStateSnapshot(db, sessionId, storyLineId, history, before);
  }
  if (changed) {
    final updated = await db.customUpdate(
      'UPDATE turn_story_revisions SET revision = revision + 1, non_append_revision = ? '
      'WHERE session_id = ? AND story_line_id = ? AND revision = ? AND non_append_revision = ?',
      variables: [
        Variable.withInt(nonAppendRevision),
        Variable.withString(sessionId),
        Variable.withString(storyLineId),
        Variable.withInt(before.revision),
        Variable.withInt(before.nonAppendRevision),
      ],
    );
    if (updated != 1) {
      throw StateError('effective history revision changed concurrently');
    }
  }
  return EffectiveHistoryState(
    revision: before.revision + (changed ? 1 : 0),
    digest: digest,
    nonAppendRevision: nonAppendRevision,
    length: history.length,
  );
}

/// The state follows the last effective message (TURN_COMMIT_CONTRACT §3).
/// A message that is new, or still last, takes the current state as its
/// snapshot. An older message that becomes last, after a delete or a version
/// switch, brings its snapshot back. History without snapshots keeps the
/// current state. Another story line's state lives in its own snapshot.
Future<void> _followStateSnapshot(
    AppDatabase db,
    String sessionId,
    String storyLineId,
    List<Message> history,
    EffectiveHistoryState before) async {
  final known = before.lineMessageIds;
  if (known == null || history.isEmpty) return;
  final session = await (db.select(db.conversations)
        ..where((t) => t.id.equals(sessionId)))
      .getSingleOrNull();
  if (session == null ||
      decodeStoryLineState(session.storyLines).currentId != storyLineId) {
    return;
  }
  final last = history.last;
  if (last.id == before.lastId || !known.contains(last.id)) {
    final provenance = withStateSnapshot(last.provenance, session.actorState);
    if (provenance != last.provenance) {
      await (db.update(db.messages)
            ..where((t) =>
                t.id.equals(last.id) &
                t.sessionId.equals(sessionId) &
                t.storyLineId.equals(storyLineId)))
          .write(MessagesCompanion(provenance: Value(provenance)));
    }
    return;
  }
  final snapshot = stateSnapshotAt(history, history.length - 1);
  if (snapshot == null || snapshot.state == session.actorState) return;
  await (db.update(db.conversations)..where((t) => t.id.equals(sessionId)))
      .write(ConversationsCompanion(actorState: Value(snapshot.state)));
}

/// A new version of [messageId] starts from the state before it, or from its
/// own state when [inclusive] (continuing the message). Call this only on a
/// turn's working copy: a failed turn discards it, and the commit lands the
/// state with the new version.
Future<void> rewindStateForVersion(AppDatabase db, String sessionId,
    String storyLineId, String messageId,
    {required bool inclusive}) async {
  final session = await (db.select(db.conversations)
        ..where((t) => t.id.equals(sessionId)))
      .getSingleOrNull();
  if (session == null ||
      decodeStoryLineState(session.storyLines).currentId != storyLineId) {
    return;
  }
  final history = await readEffectiveHistory(db, sessionId, storyLineId);
  final index = history.indexWhere((m) => m.id == messageId);
  if (index < 0) return;
  final snapshot = stateSnapshotAt(history, inclusive ? index : index - 1);
  if (snapshot == null || snapshot.state == session.actorState) return;
  await (db.update(db.conversations)..where((t) => t.id.equals(sessionId)))
      .write(ConversationsCompanion(actorState: Value(snapshot.state)));
}

final _historyMutationScopes = Object();

Future<EffectiveHistoryState> withEffectiveHistoryMutation(
    AppDatabase db,
    String sessionId,
    String storyLineId,
    Future<void> Function() action) async {
  final scope = (db, sessionId, storyLineId);
  final active = Zone.current[_historyMutationScopes]
          as Set<(AppDatabase, String, String)>? ??
      const {};
  return db.transaction(() async {
    if (active.contains(scope)) {
      // A nested write may roll back its savepoint independently. The outer
      // boundary owns the final before/after comparison and revision advance.
      await action();
      return readEffectiveHistoryState(db, sessionId, storyLineId);
    }
    final before =
        await captureEffectiveHistoryState(db, sessionId, storyLineId);
    await runZoned(action, zoneValues: {
      _historyMutationScopes: {...active, scope}
    });
    return finalizeEffectiveHistoryMutation(db, sessionId, storyLineId, before);
  });
}

Future<void> advanceEffectiveHistoryRevision(
    AppDatabase db, String sessionId, String storyLineId) async {
  final before = await captureEffectiveHistoryState(db, sessionId, storyLineId);
  await finalizeEffectiveHistoryMutation(db, sessionId, storyLineId, before,
      forceAdvance: true);
}

Future<int> readHistoryRevision(
        AppDatabase db, String sessionId, String storyLineId) async =>
    (await readHistoryRevisions(db, sessionId, storyLineId)).revision;

Future<({int revision, int nonAppendRevision})> readHistoryRevisions(
    AppDatabase db, String sessionId, String storyLineId) async {
  final row = await db.customSelect(
    'SELECT revision, non_append_revision FROM turn_story_revisions WHERE session_id = ? AND story_line_id = ?',
    variables: [
      Variable.withString(sessionId),
      Variable.withString(storyLineId)
    ],
  ).getSingleOrNull();
  return (
    revision: row?.read<int>('revision') ?? 0,
    nonAppendRevision: row?.read<int>('non_append_revision') ?? 0,
  );
}

bool matchesEffectiveHistory(
    List<Message> history, int trustedRevision, int revision, String digest) {
  return revision >= 0 &&
      revision == trustedRevision &&
      (digest == effectiveHistoryDigest(history) ||
          (history.isEmpty && revision == 0 && digest.isEmpty));
}
