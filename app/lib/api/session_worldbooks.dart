part of '../api.dart';

enum WorldbookReferenceSource {
  manual,
  sessionEmbedded,
  boundCard,
  characterEmbedded
}

enum WorldbookReferenceIssue {
  valid,
  missing,
  novelGlobal,
  foreignPrivate,
  independentPrivate,
  malformed,
  unverified,
}

class WorldbookReference {
  final WorldbookReferenceSource source;
  final WorldbookReferenceIssue issue;
  final String? id, characterId, name;
  final String path;
  const WorldbookReference(this.source, this.issue,
      {this.id, this.characterId, this.name, this.path = ''});
  bool get legal => issue == WorldbookReferenceIssue.valid;
}

/// Read-only identity and embedded data from the session's actual bound card.
class BoundWorldbookSource {
  final String characterId, name;
  final String? revisionId;
  final Object? characterBook;
  const BoundWorldbookSource(
      this.characterId, this.name, this.revisionId, this.characterBook);
}

class SessionWorldbookState {
  final String? rawSourcePolicy;
  final String sessionId, storyLineId, identity, rawManualIds, sessionName;
  final String? novelId, novelName;
  final List<String>? manualIds;
  final List<Map<String, dynamic>> candidates;
  final List<WorldbookReference> references;
  final List<Object?> embeddedEntries;
  final List<BoundWorldbookSource> boundSources;
  SessionWorldbookState(
      {required this.sessionId,
      this.rawSourcePolicy,
      required this.storyLineId,
      required this.identity,
      required this.rawManualIds,
      required this.sessionName,
      required this.novelId,
      required this.novelName,
      required List<String>? manualIds,
      required List<Map<String, dynamic>> candidates,
      required List<WorldbookReference> references,
      List<Object?> embeddedEntries = const [],
      List<BoundWorldbookSource> boundSources = const []})
      : manualIds = manualIds == null ? null : List.unmodifiable(manualIds),
        candidates = List.unmodifiable(
            candidates.map((e) => Map<String, dynamic>.unmodifiable(e))),
        references = List.unmodifiable(references),
        embeddedEntries = List.unmodifiable(embeddedEntries),
        boundSources = List.unmodifiable(boundSources);
}

class WorldbookMountConflict implements Exception {
  const WorldbookMountConflict();
  @override
  String toString() => '会话身份或挂载已变化，请重新核对；编辑选择已保留。';
}

List<String> _strictWorldbookIds(Object? value) {
  if (value is! List || value.any((e) => e is! String || e.trim().isEmpty)) {
    throw const FormatException('世界书引用形状无效');
  }
  return value.cast<String>();
}

extension ApiSessionWorldbooks on ApiClient {
  Future<void> changeSessionWorldbookSources({
    required String sessionId,
    required String expectedRawManualIds,
    required String? expectedRawPolicy,
    required String expectedSessionIdentity,
    required String storyLineId,
    required List<String> finalWorldbookIds,
    required String sourcePolicy,
  }) async {
    enterSessionGeneration(_db, sessionId);
    try {
      await _db.transaction(() async {
        final row = await (_db.select(_db.conversations)
              ..where((t) => t.id.equals(sessionId))).getSingle();
        if (row.worldbookIds != expectedRawManualIds ||
            row.worldbookSourcePolicy != expectedRawPolicy ||
            decodeStoryLineState(row.storyLines).currentId != storyLineId ||
            await ChatRecoveryIdentity(_db).formal(sessionId, storyLineId) != expectedSessionIdentity) {
          throw const WorldbookMountConflict();
        }
        await WorldbookSourcePolicy.parse(row.worldbookSourcePolicy).validateSession(_db, row);
        _strictWorldbookIds(finalWorldbookIds);
        if (finalWorldbookIds.toSet().length != finalWorldbookIds.length) {
          throw const WorldbookSourcePolicyException('duplicate_mount');
        }
        for (final id in finalWorldbookIds) {
          final book = await (_db.select(_db.worldbooks)
                ..where((t) => t.id.equals(id))).getSingleOrNull();
          if (book == null || book.novelId != row.novelId) {
            throw const WorldbookSourcePolicyException('owner_or_mount');
          }
          WorldbookEntryJson.parse(book.entries);
        }
        final policy = WorldbookSourcePolicy.parse(sourcePolicy);
        await policy.validate(_db, members: sessionMemberIds(row),
            bindings: activeBindings(row), novelId: row.novelId, mounts: finalWorldbookIds);
        await (_db.update(_db.conversations)..where((t) => t.id.equals(sessionId)))
            .write(ConversationsCompanion(worldbookIds: Value(jsonEncode(finalWorldbookIds)),
              worldbookSourcePolicy: Value(jsonEncode(policy.toJson()))));
      });
    } finally {
      leaveSessionGeneration(_db, sessionId);
    }
  }

  /// A read-only, trusted projection. It never scans lore or returns foreign
  /// titles/content. Each source remains visible independently of other sources.
  Future<SessionWorldbookState> inspectSessionWorldbooks(String sessionId) =>
      _db.transaction(() async {
        final session = await (_db.select(_db.conversations)
              ..where((t) => t.id.equals(sessionId)))
            .getSingle();
        final line = decodeStoryLineState(session.storyLines).currentId;
        final identity =
            await ChatRecoveryIdentity(_db).formal(sessionId, line);
        final refs = <WorldbookReference>[];
        final boundSources = <BoundWorldbookSource>[];
        List<Object?> embeddedEntries = [];
        final candidates = <Map<String, dynamic>>[];
        String? novelName;
        var ownerValid = true;
        if (session.novelId != null) {
          try {
            await _assertWritingNovel(session.novelId!);
            final owner = await (_db.select(_db.scenarios)
                  ..where((t) => t.id.equals(session.novelId!)))
                .getSingle();
            novelName = owner.name;
          } catch (_) {
            ownerValid = false;
          }
        }
        bool entriesValid(String raw) {
          try {
            final entries = jsonDecode(raw);
            return entries is List && entries.every((e) => e is Map);
          } catch (_) {
            return false;
          }
        }

        if (ownerValid) {
          final books = await (_db.select(_db.worldbooks)
                ..where((t) => session.novelId == null
                    ? t.novelId.isNull()
                    : t.novelId.equals(session.novelId!)))
              .get();
          for (final book in books) {
            if (!entriesValid(book.entries) ||
                !const ['auto', 'resident'].contains(book.loadMode)) {
              continue;
            }
            candidates.add({
              'id': book.id,
              'name': book.name,
              'novel_id': book.novelId,
              'description': book.description,
              'load_mode': book.loadMode,
              'entry_count': (jsonDecode(book.entries) as List).length
            });
          }
        } else {
          refs.add(const WorldbookReference(WorldbookReferenceSource.manual,
              WorldbookReferenceIssue.unverified));
        }
        Future<void> reference(String id, WorldbookReferenceSource source,
            String? character, String path) async {
          // Classify ownership before reading any title, entries or description.
          final query = _db.selectOnly(_db.worldbooks)
            ..addColumns([_db.worldbooks.id, _db.worldbooks.novelId])
            ..where(_db.worldbooks.id.equals(id));
          final row = await query.getSingleOrNull();
          var issue = WorldbookReferenceIssue.valid;
          String? name;
          if (row == null) {
            issue = WorldbookReferenceIssue.missing;
          } else {
            final owner = row.read(_db.worldbooks.novelId);
            if (session.novelId == null && owner != null) {
              issue = WorldbookReferenceIssue.independentPrivate;
            } else if (session.novelId != null && owner == null) {
              issue = WorldbookReferenceIssue.novelGlobal;
            } else if (owner != session.novelId) {
              issue = WorldbookReferenceIssue.foreignPrivate;
            } else {
              final book = candidates.where((b) => b['id'] == id).firstOrNull;
              if (book == null) {
                issue = WorldbookReferenceIssue.unverified;
              } else {
                name = book['name'] as String;
              }
            }
          }
          refs.add(WorldbookReference(source, issue,
              id: id, characterId: character, name: name, path: path));
        }

        void malformed(WorldbookReferenceSource source, String? character,
                String path) =>
            refs.add(WorldbookReference(
                source, WorldbookReferenceIssue.malformed,
                characterId: character, path: path));
        Future<void> ids(Object? value, WorldbookReferenceSource source,
            String? character, String path) async {
          try {
            final values = _strictWorldbookIds(value);
            for (var i = 0; i < values.length; i++) {
              await reference(values[i], source, character, '$path[$i]');
            }
          } catch (_) {
            malformed(source, character, path);
          }
        }

        Future<void> external(Object? value, WorldbookReferenceSource source,
            String? character, String path) async {
          if (value is Map) {
            for (final e in value.entries) {
              final location = '$path.${e.key}';
              if (e.key == 'worldbook_id') {
                if (e.value is String &&
                    (e.value as String).trim().isNotEmpty) {
                  await reference(
                      e.value as String, source, character, location);
                } else {
                  malformed(source, character, location);
                }
              } else if (e.key == 'worldbook_ids') {
                await ids(e.value, source, character, location);
              }
              await external(e.value, source, character, location);
            }
          } else if (value is List) {
            for (var i = 0; i < value.length; i++) {
              await external(value[i], source, character, '$path[$i]');
            }
          }
        }

        Future<void> embedded(Object? value, WorldbookReferenceSource source,
            String? character, String path) async {
          if (value is! List) {
            malformed(source, character, path);
            return;
          }
          for (var i = 0; i < value.length; i++) {
            if (value[i] is! Map) {
              malformed(source, character, '$path[$i]');
            } else {
              await external(value[i], source, character, '$path[$i]');
            }
          }
        }

        List<String>? manual;
        try {
          manual = _strictWorldbookIds(jsonDecode(session.worldbookIds));
          await ids(
              manual, WorldbookReferenceSource.manual, null, 'worldbook_ids');
        } catch (_) {
          malformed(WorldbookReferenceSource.manual, null, 'worldbook_ids');
        }
        try {
          final raw = jsonDecode(session.worldbook);
          embeddedEntries = raw is List ? List<Object?>.from(raw) : [raw];
          await embedded(raw, WorldbookReferenceSource.sessionEmbedded, null,
              'session.worldbook');
        } catch (_) {
          malformed(WorldbookReferenceSource.sessionEmbedded, null,
              'session.worldbook');
        }
        try {
          final bindings = activeBindings(session);
          for (final member in sessionMemberIds(session)) {
            try {
              final card = await boundCard(_db, sessionId, member);
              boundSources.add(BoundWorldbookSource(
                  member,
                  card['name']?.toString() ?? member,
                  bindings[member],
                  card['character_book']));
              if (card['worldbook_ids'] != null) {
                await ids(
                    card['worldbook_ids'],
                    WorldbookReferenceSource.boundCard,
                    member,
                    'card.worldbook_ids');
              }
              final inner = card['character_book'];
              if (inner != null) {
                if (inner is! Map) {
                  malformed(WorldbookReferenceSource.characterEmbedded, member,
                      'card.character_book');
                } else {
                  await embedded(
                      inner['entries'] ?? [],
                      WorldbookReferenceSource.characterEmbedded,
                      member,
                      'card.character_book.entries');
                }
              }
            } catch (_) {
              refs.add(WorldbookReference(WorldbookReferenceSource.boundCard,
                  WorldbookReferenceIssue.unverified,
                  characterId: member, path: 'card'));
            }
          }
        } catch (_) {
          refs.add(const WorldbookReference(WorldbookReferenceSource.boundCard,
              WorldbookReferenceIssue.unverified,
              path: 'card'));
        }
        return SessionWorldbookState(
            sessionId: sessionId,
            rawSourcePolicy: session.worldbookSourcePolicy,
            storyLineId: line,
            identity: identity,
            rawManualIds: session.worldbookIds,
            sessionName: session.name,
            novelId: session.novelId,
            novelName: novelName,
            manualIds: manual,
            candidates: candidates,
            references: refs,
            embeddedEntries: embeddedEntries,
            boundSources: boundSources);
      });

  /// Explicit manual-ID delta only. Preserves all unselected legacy IDs and
  /// uses the existing process-local generation exclusion, without a new lock.
  Future<List<String>> changeSessionWorldbookMounts({
    required String sessionId,
    required String storyLineId,
    required String expectedSessionIdentity,
    required String expectedRawManualIds,
    required List<String> addIds,
    required List<String> removeIds,
  }) async {
    enterSessionGeneration(_db, sessionId);
    try {
      return await _db.transaction(() async {
        final row = await (_db.select(_db.conversations)
              ..where((t) => t.id.equals(sessionId)))
            .getSingleOrNull();
        if (row == null ||
            row.worldbookIds != expectedRawManualIds ||
            decodeStoryLineState(row.storyLines).currentId != storyLineId ||
            await ChatRecoveryIdentity(_db).formal(sessionId, storyLineId) !=
                expectedSessionIdentity) {
          throw const WorldbookMountConflict();
        }
        final old = _strictWorldbookIds(jsonDecode(row.worldbookIds));
        final policy = WorldbookSourcePolicy.parse(row.worldbookSourcePolicy);
        await policy.validateSession(_db, row);
        if (policy.replacements.any((item) => removeIds.contains(item['selectedWorldbookId']))) {
          throw const WorldbookSourcePolicyException('replacement_mount_in_use');
        }
        _strictWorldbookIds(addIds);
        _strictWorldbookIds(removeIds);
        if (addIds.toSet().length != addIds.length ||
            removeIds.toSet().length != removeIds.length ||
            addIds.any((id) => old.contains(id) || removeIds.contains(id)) ||
            removeIds.any((id) => !old.contains(id))) {
          throw const FormatException('挂载差异无效，未保存');
        }
        if (row.novelId != null && addIds.isNotEmpty) {
          await _assertWritingNovel(row.novelId!);
        }
        for (final id in addIds) {
          final book = await (_db.select(_db.worldbooks)
                ..where((t) =>
                    t.id.equals(id) &
                    (row.novelId == null
                        ? t.novelId.isNull()
                        : t.novelId.equals(row.novelId!))))
              .getSingleOrNull();
          if (book == null ||
              book.novelId != row.novelId ||
              !const ['auto', 'resident'].contains(book.loadMode)) {
            throw const FormatException('新增世界书不属于当前会话合法范围');
          }
          final entries = jsonDecode(book.entries);
          if (entries is! List || entries.any((e) => e is! Map)) {
            throw const FormatException('新增世界书条目无法核实');
          }
        }
        final desired = [
          ...old.where((id) => !removeIds.contains(id)),
          ...addIds
        ];
        await (_db.update(_db.conversations)
              ..where((t) => t.id.equals(sessionId)))
            .write(ConversationsCompanion(
                worldbookIds: Value(jsonEncode(desired))));
        final saved = await (_db.select(_db.conversations)
              ..where((t) => t.id.equals(sessionId)))
            .getSingle();
        if (saved.worldbookIds != jsonEncode(desired)) {
          throw const WorldbookMountConflict();
        }
        return List<String>.unmodifiable(desired);
      });
    } finally {
      leaveSessionGeneration(_db, sessionId);
    }
  }
}
