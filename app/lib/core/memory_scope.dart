import 'dart:convert';

import 'chat/story_line.dart';
import 'db/app_database.dart';
import 'effective_history.dart';

/// Namespace chosen by an explicit write route, never inferred from text.
enum MemoryNamespace { agent, public, global, legacyUnclassified }

enum MemoryWriteAuthority {
  automaticDerivation,
  authorizedSource,
  userOperation
}

/// The only write-routing vocabulary for derived vector memories.
///
/// Automatic derivation is agent-owned by default. Public/global routes require
/// an explicit trusted source or user operation. The legacy value is a named
/// compatibility route excluded from strict reads.
class MemoryWriteRoute {
  final MemoryNamespace namespace;
  final MemoryWriteAuthority authority;

  const MemoryWriteRoute._(this.namespace, this.authority);

  const MemoryWriteRoute.agent()
      : this._(MemoryNamespace.agent, MemoryWriteAuthority.automaticDerivation);

  const MemoryWriteRoute.legacyUnclassified()
      : this._(MemoryNamespace.legacyUnclassified,
            MemoryWriteAuthority.automaticDerivation);

  factory MemoryWriteRoute.publicMemory(
      {required MemoryWriteAuthority authority}) {
    _requireExplicitAuthority(MemoryNamespace.public, authority);
    return MemoryWriteRoute._(MemoryNamespace.public, authority);
  }

  factory MemoryWriteRoute.globalMemory(
      {required MemoryWriteAuthority authority}) {
    _requireExplicitAuthority(MemoryNamespace.global, authority);
    return MemoryWriteRoute._(MemoryNamespace.global, authority);
  }

  static void _requireExplicitAuthority(
      MemoryNamespace namespace, MemoryWriteAuthority authority) {
    if (authority == MemoryWriteAuthority.automaticDerivation) {
      throw ArgumentError.value(authority, 'authority',
          '$namespace memory requires an authorized source or user operation');
    }
  }

  bool get requiresOwner =>
      namespace == MemoryNamespace.agent || namespace == MemoryNamespace.global;

  String get visibility => switch (namespace) {
        MemoryNamespace.public => 'public',
        MemoryNamespace.legacyUnclassified => 'legacy_unclassified',
        MemoryNamespace.agent => 'private',
        MemoryNamespace.global => 'global',
      };
}

/// Resolve the immutable turn line supplied by the caller, or the session's
/// current line for legacy direct calls. Missing old sessions retain `main`.
Future<String> resolveMemoryStoryLineId(
    AppDatabase db, String sessionId, String? storyLineId) async {
  final explicit = storyLineId?.trim();
  if (explicit != null && explicit.isNotEmpty) return explicit;
  final row = await (db.select(db.conversations)
        ..where((t) => t.id.equals(sessionId)))
      .getSingleOrNull();
  if (row == null) return defaultStoryLineId;
  return decodeStoryLineState(row.storyLines).current.id;
}

bool memoryStoryLineExists(Conversation session, String line) =>
    storyLineExists(decodeStoryLineState(session.storyLines).lines, line);

bool matchesDerivedMemoryMessage(Message message,
        {required String? role,
        required String content,
        required String? owner,
        required Set<String> members,
        required bool requiresOwner}) =>
    (message.role == 'user' || message.role == 'assistant') &&
    message.role == role &&
    content.trim().isNotEmpty &&
    message.content == content &&
    message.characterId == owner &&
    (owner == null ? !requiresOwner : members.contains(owner));

class _HistoryScope {
  final int revision;
  final Map<String, int> indexById;
  final List<String> encodedItems;
  final prefixDigestByCursor = <int, String>{};

  _HistoryScope(this.revision, List<Message> rows)
      : indexById = {for (var i = 0; i < rows.length; i++) rows[i].id: i},
        encodedItems = encodeEffectiveHistoryItems(rows);

  String _digestAt(int cursor) => prefixDigestByCursor.putIfAbsent(
      cursor, () => effectiveHistoryPrefixDigest(encodedItems, cursor + 1));

  String? digestFor(String? sourceMessageId) {
    if (sourceMessageId == null) return _digestAt(encodedItems.length - 1);
    final cursor = indexById[sourceMessageId];
    return cursor == null ? null : _digestAt(cursor);
  }
}

/// Reuses effective_history.dart as the only effective-message and digest
/// implementation. Validation happens before similarity scoring and Top-K.
class MemoryHistoryValidator {
  final AppDatabase db;
  final bool strict;
  final _scopes = <(String, String), Future<_HistoryScope>>{};

  MemoryHistoryValidator(this.db, {required this.strict});

  Future<_HistoryScope> _scope(String sessionId, String storyLineId) =>
      _scopes.putIfAbsent((sessionId, storyLineId), () async {
        final rows = await readEffectiveHistory(db, sessionId, storyLineId);
        return _HistoryScope(
          await readHistoryRevision(db, sessionId, storyLineId),
          rows,
        );
      });

  Future<bool> accept(Memory row) async {
    if (row.visibility == 'legacy_unclassified') return !strict;
    if (row.visibility != 'public' && row.visibility != 'private') {
      return false;
    }
    final scope = await _scope(row.sessionId, row.storyLineId);
    return _matchesClassifiedMemoryProof(row, scope.revision, scope.digestFor);
  }
}

bool matchesClassifiedMemoryHistory(
    Memory row, List<Message> history, int revision, String digest) =>
    _matchesClassifiedMemoryProof(row, revision, (sourceMessageId) {
      if (sourceMessageId == null) return digest;
      final cursor = history.indexWhere((m) => m.id == sourceMessageId);
      return cursor < 0 ? null : effectiveHistoryDigest(history.take(cursor + 1));
    });

bool _matchesClassifiedMemoryProof(
    Memory row, int revision, String? Function(String?) digestFor) {
  if (row.effectiveHistoryDigest.isEmpty || row.effectiveHistoryRevision < 0) {
    return false;
  }
  // A derived row must never claim a revision newer than its source history.
  if (row.effectiveHistoryRevision > revision) return false;
  final sourceMessageId = row.sourceMessageId;
  if (sourceMessageId != null) {
    if (sourceMessageId.isEmpty) return false;
    // source_message_id is a writer declaration that the derived content
    // depends only on this effective public-history prefix. Writers that
    // also consume external state must use exact full identity or remain
    // unavailable to strict reads; prefix equality is not sufficient there.
    return row.effectiveHistoryDigest == digestFor(sourceMessageId);
  }
  // Without a cursor the digest is a full-history identity. Revision and
  // digest both have to match, completing the session/line/revision/digest
  // scope key check rather than comparing digest alone.
  return row.effectiveHistoryRevision == revision &&
      row.effectiveHistoryDigest == digestFor(null);
}

/// Member and novel ownership checks happen on conversation rows before any
/// cross-session memory candidate is read.
List<String> memoryMemberIds(Conversation session) {
  final decoded = jsonDecode(session.memberIds);
  if (decoded is! List ||
      decoded.any((id) => id is! String || id.trim().isEmpty)) {
    throw const FormatException('invalid session members');
  }
  return decoded.cast<String>();
}
