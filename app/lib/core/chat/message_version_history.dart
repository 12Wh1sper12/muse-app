import 'dart:convert';

import 'package:drift/drift.dart';

import '../db/app_database.dart';

/// Missing provenance on older messages is unknown, never inferred as complete.
enum MessageCompletion {
  unknown,
  complete,
  stopped,
  failed,
  truncated,
  truncatedUnverified
}

class StoredMessageVersion {
  final String id;
  final String content;
  final int version;
  final bool selected;
  final MessageCompletion completion;
  const StoredMessageVersion(
      this.id, this.content, this.version, this.selected, this.completion);
}

/// Read-only projection of the existing messages table. Selection and counts
/// continue to belong to ChatGateway / getGroupInfos; this stores no UI state.
class MessageVersionHistory {
  final AppDatabase db;
  const MessageVersionHistory(this.db);

  Future<Map<String, MessageCompletion>> completions(
      String session, String line, Iterable<String> ids) async {
    final rows = await (db.select(db.messages)
          ..where((t) =>
              t.sessionId.equals(session) &
              t.storyLineId.equals(line) &
              t.id.isIn(ids)))
        .get();
    return {for (final row in rows) row.id: _completion(row.provenance)};
  }

  Future<List<StoredMessageVersion>> read(
      String session, String line, String group) async {
    final rows = await (db.select(db.messages)
          ..where((t) =>
              t.sessionId.equals(session) &
              t.storyLineId.equals(line) &
              t.visibility.equals('public') &
              t.groupId.equals(group))
          ..orderBy([(t) => OrderingTerm.asc(t.version)]))
        .get();
    return List.unmodifiable(rows.map((r) => StoredMessageVersion(
        r.id, r.content, r.version, r.isSelected, _completion(r.provenance))));
  }

  static MessageCompletion _completion(String? provenance) {
    try {
      final json = jsonDecode(provenance ?? '{}');
      if (json is! Map<String, dynamic>) return MessageCompletion.unknown;
      return switch (json['generation_status']) {
        'complete' => MessageCompletion.complete,
        'stopped' => MessageCompletion.stopped,
        'failed' => MessageCompletion.failed,
        'truncated' when json['generation_model_snapshot_digest'] is String =>
          MessageCompletion.truncated,
        'truncated' => MessageCompletion.truncatedUnverified,
        _ => MessageCompletion.unknown,
      };
    } on FormatException {
      return MessageCompletion.unknown;
    }
  }
}
