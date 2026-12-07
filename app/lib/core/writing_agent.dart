/// Local-only writing assistant contracts. No Flutter, model, or tool runtime.
library;

import 'dart:convert';

class WritingAgentConflict implements Exception {
  const WritingAgentConflict();
}

class WritingAgentScopeError implements Exception {
  const WritingAgentScopeError();
}

class WritingAgentCardSelection {
  const WritingAgentCardSelection(this.cardId, this.revisionId);
  final String cardId;
  final String revisionId;
  Map<String, dynamic> toJson() => {'cardId': cardId, 'revisionId': revisionId};
}

/// Order is explicit and preserved. Duplicate targets are invalid.
class WritingAgentSelection {
  WritingAgentSelection({
    List<String> chapterIds = const [],
    List<WritingAgentCardSelection> cards = const [],
    List<String> worldbookIds = const [],
  })  : chapterIds = List.unmodifiable(chapterIds),
        cards = List.unmodifiable(cards),
        worldbookIds = List.unmodifiable(worldbookIds) {
    void identities(List<String> ids) {
      if (ids.any((id) => id.trim().isEmpty) ||
          ids.toSet().length != ids.length) {
        throw const FormatException(
            'invalid writing assistant selection identity');
      }
    }

    identities(this.chapterIds);
    identities(this.worldbookIds);
    identities(this.cards.map((c) => c.cardId).toList());
    if (this.cards.any((c) => c.revisionId.trim().isEmpty)) {
      throw const FormatException('missing card revision');
    }
  }
  final List<String> chapterIds;
  final List<WritingAgentCardSelection> cards;
  final List<String> worldbookIds;
  Map<String, dynamic> toJson() => {
        'chapterIds': chapterIds,
        'cards': cards.map((c) => c.toJson()).toList(),
        'worldbookIds': worldbookIds,
      };
  String encode() => jsonEncode(toJson());
  factory WritingAgentSelection.decode(String text) {
    final m = jsonDecode(text);
    if (m is! Map ||
        m.length != 3 ||
        m['chapterIds'] is! List ||
        m['cards'] is! List ||
        m['worldbookIds'] is! List) {
      throw const FormatException('invalid writing assistant selection');
    }
    return WritingAgentSelection(
      chapterIds: (m['chapterIds'] as List).cast<String>(),
      worldbookIds: (m['worldbookIds'] as List).cast<String>(),
      cards: (m['cards'] as List).map((c) {
        if (c is! Map || c.length != 2) {
          throw const FormatException('invalid card selection');
        }
        return WritingAgentCardSelection(
            c['cardId'] as String, c['revisionId'] as String);
      }).toList(),
    );
  }
}

class WritingAgentSessionData {
  const WritingAgentSessionData(
      {required this.id,
      required this.novelId,
      required this.name,
      required this.taskDraft,
      required this.version,
      required this.selection,
      required this.createdAt,
      required this.updatedAt});
  final String id, novelId, name, taskDraft;
  final int version;
  final WritingAgentSelection selection;
  final DateTime createdAt, updatedAt;
}

class WritingAgentMessageData {
  const WritingAgentMessageData(
      {required this.id,
      required this.novelId,
      required this.sessionId,
      required this.sequence,
      required this.role,
      required this.content,
      required this.createdAt});
  final String id, novelId, sessionId, role, content;
  final int sequence;
  final DateTime createdAt;
}

/// Immutable payload strings keep nested source JSON from being mutated by a
/// caller. Card JSON is selected source material, not a ready-to-send prompt.
class WritingAgentContextItem {
  const WritingAgentContextItem(
      {required this.kind,
      required this.id,
      required this.payloadJson,
      this.chapterRevision,
      this.cardRevisionId,
      this.fingerprint});
  final String kind, id, payloadJson;
  final int? chapterRevision;
  final String? cardRevisionId, fingerprint;
}

class WritingAgentContextSnapshot {
  WritingAgentContextSnapshot(
      {required this.novelId,
      required this.sessionId,
      required this.sessionVersion,
      required this.taskDraft,
      required this.selection,
      required this.readAt,
      required List<WritingAgentContextItem> items})
      : items = List.unmodifiable(items);
  final String novelId, sessionId, taskDraft;
  final int sessionVersion;
  final WritingAgentSelection selection;
  final DateTime readAt;
  final List<WritingAgentContextItem> items;
}
