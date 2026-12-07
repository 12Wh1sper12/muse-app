import 'dart:convert';
import 'package:drift/drift.dart';

import '../db/app_database.dart';
import '../session_contract.dart';
import '../turn_snapshot.dart';
import 'worldbook_source_policy.dart';

class WorldbookScopeException implements Exception {
  const WorldbookScopeException();

  @override
  String toString() => 'worldbook_scope_invalid: 世界书授权已失效，请检查本会话挂载后重试。';
}

class GenerationWorldbookScope {
  GenerationWorldbookScope._({
    required this.sessionId,
    required this.novelId,
    required this.cards,
    required this.books,
    required this.sessionWorldbookIds,
    required this.characterWorldbookIds,
    this.sourcePolicy = const WorldbookSourcePolicy.includeAll(),
    this.revisionSources = const {},
    required List<Map<String, dynamic>> sessionEmbeddedEntries,
    required Map<String, List<Map<String, dynamic>>> characterEmbeddedEntries,
    required Map<String, List<Map<String, dynamic>>> bookEntries,
  })  : _sessionEmbeddedEntries = sessionEmbeddedEntries,
        _characterEmbeddedEntries = characterEmbeddedEntries,
        _bookEntries = bookEntries,
        allowedWorldbookIds = Set.unmodifiable({
          ...sessionWorldbookIds,
          for (final ids in characterWorldbookIds.values) ...ids,
        });

  final String sessionId;
  final String? novelId;
  final WorldbookSourcePolicy sourcePolicy;
  final Map<String, Map<String, dynamic>> revisionSources;
  final Map<String, Map<String, dynamic>> cards;
  final List<Worldbook> books;
  final Set<String> sessionWorldbookIds;
  final Map<String, Set<String>> characterWorldbookIds;
  final Set<String> allowedWorldbookIds;
  final List<Map<String, dynamic>> _sessionEmbeddedEntries;
  final Map<String, List<Map<String, dynamic>>> _characterEmbeddedEntries;
  final Map<String, List<Map<String, dynamic>>> _bookEntries;

  /// W2-1b：快照序列化用的原始输入（保持创建顺序，重建时逐字节一致）。
  List<Map<String, dynamic>> get sessionEmbeddedEntries =>
      List.unmodifiable(_sessionEmbeddedEntries.map(_stripRuntimeMetadata));

  Map<String, List<Map<String, dynamic>>> get characterEmbeddedEntries => {
        for (final entry in _characterEmbeddedEntries.entries)
          entry.key: List.unmodifiable(entry.value.map(_stripRuntimeMetadata)),
      };

  static Future<GenerationWorldbookScope> resolve(
    AppDatabase db,
    String sessionId,
  ) async {
    final session = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .getSingleOrNull();
    if (session == null) throw const WorldbookScopeException();
    return resolveForSession(db, session);
  }

  static Future<GenerationWorldbookScope> resolveForSession(
      AppDatabase db, Conversation session) async {
    try {
      final sessionId = session.id;
      final memberIds = sessionMemberIds(session);
      activeBindings(session);
      final policy = WorldbookSourcePolicy.parse(session.worldbookSourcePolicy);
      await policy.validateSession(db, session);
      final cards = <String, Map<String, dynamic>>{
        for (final id in memberIds)
          id: await boundCardForSession(db, session, id),
      };
      final revisionSources = <String, Map<String, dynamic>>{};
      for (final binding in activeBindings(session).entries) {
        final revision = await (db.select(db.cardRevisions)
              ..where((t) =>
                  t.id.equals(binding.value) & t.cardId.equals(binding.key)))
            .getSingle();
        revisionSources[binding.key] = {
          'cardId': binding.key,
          'revisionId': revision.id,
          'sourceWorldbookId': revision.characterBookWorldbookId,
          'data': revision.data,
        };
      }
      final sessionEmbedded = _withSourceMetadata(
          _entryList(jsonDecode(session.worldbook)),
          'session:$sessionId',
          null);
      final sessionIds = _jsonIdList(session.worldbookIds);
      _collectExternalReferences(sessionEmbedded, sessionIds);

      final characterIds = <String, Set<String>>{};
      final characterEmbedded = <String, List<Map<String, dynamic>>>{};
      for (final id in memberIds) {
        final card = cards[id]!;
        final ids = _idList(card['worldbook_ids']);
        final replaced =
            policy.replacements.any((item) => item['cardId'] == id);
        final embedded = replaced
            ? <Map<String, dynamic>>[]
            : _characterBookEntries(card['character_book'], sourceId: id);
        _collectExternalReferences(embedded, ids);
        characterIds[id] = ids;
        characterEmbedded[id] = embedded;
      }

      final allIds = <String>{
        ...sessionIds,
        for (final ids in characterIds.values) ...ids,
      };
      final booksById = <String, Worldbook>{};
      final entriesById = <String, List<Map<String, dynamic>>>{};
      for (final id in allIds) {
        final book = await (db.select(db.worldbooks)
              ..where((t) => t.id.equals(id)))
            .getSingleOrNull();
        if (book == null ||
            (session.novelId == null
                ? book.novelId != null
                : book.novelId != session.novelId)) {
          throw const WorldbookScopeException();
        }
        booksById[id] = book;
        entriesById[id] = _withSourceMetadata(
            _entryList(jsonDecode(book.entries)), id, book.recursiveScanning);
      }

      return GenerationWorldbookScope._(
        sessionId: sessionId,
        novelId: session.novelId,
        sourcePolicy: policy,
        revisionSources: revisionSources,
        cards: Map.unmodifiable(cards),
        books: List.unmodifiable(allIds.map((id) => booksById[id]!)),
        sessionWorldbookIds: Set.unmodifiable(sessionIds),
        characterWorldbookIds: Map.unmodifiable({
          for (final entry in characterIds.entries)
            entry.key: Set.unmodifiable(entry.value),
        }),
        sessionEmbeddedEntries: sessionEmbedded,
        characterEmbeddedEntries: characterEmbedded,
        bookEntries: entriesById,
      );
    } on WorldbookSourcePolicyException {
      rethrow;
    } on WorldbookScopeException {
      rethrow;
    } catch (_) {
      throw const WorldbookScopeException();
    }
  }

  /// W2-1b：从持久快照重建本轮 scope。输入按创建顺序存储，经同一私有
  /// 构造与派生路径重建，保证 sessionEntries()/characterEntries() 等
  /// 投影与创建时的 live resolve 逐字节一致。
  factory GenerationWorldbookScope.fromFrozen({
    WorldbookSourcePolicy sourcePolicy =
        const WorldbookSourcePolicy.includeAll(),
    Map<String, Map<String, dynamic>> revisionSources = const {},
    required String sessionId,
    required String? novelId,
    required Map<String, Map<String, dynamic>> cards,
    required List<Worldbook> books,
    required List<String> sessionWorldbookIds,
    required Map<String, List<String>> characterWorldbookIds,
    required List<Map<String, dynamic>> sessionEmbeddedEntries,
    required Map<String, List<Map<String, dynamic>>> characterEmbeddedEntries,
  }) {
    return GenerationWorldbookScope._(
      sessionId: sessionId,
      novelId: novelId,
      sourcePolicy: sourcePolicy,
      revisionSources: revisionSources,
      cards: Map.unmodifiable(cards),
      books: List.unmodifiable(books),
      sessionWorldbookIds: Set.unmodifiable(sessionWorldbookIds),
      characterWorldbookIds: Map.unmodifiable({
        for (final entry in characterWorldbookIds.entries)
          entry.key: Set.unmodifiable(entry.value),
      }),
      sessionEmbeddedEntries: _withSourceMetadata(
          sessionEmbeddedEntries, 'session:$sessionId', null),
      characterEmbeddedEntries: {
        for (final entry in characterEmbeddedEntries.entries)
          entry.key: _withSourceMetadata(entry.value, entry.key,
              _characterBookRecursive(cards[entry.key])),
      },
      bookEntries: {
        for (final book in books)
          book.id: _withSourceMetadata(_entryList(jsonDecode(book.entries)),
              book.id, book.recursiveScanning),
      },
    );
  }

  Set<String> reviewerWorldbookIds(String characterId) => Set.unmodifiable({
        ...sessionWorldbookIds,
        ...?characterWorldbookIds[characterId],
      });

  List<Worldbook> booksFor(Iterable<String> ids) {
    final byId = {for (final book in books) book.id: book};
    return List.unmodifiable(ids.map((id) {
      if (!allowedWorldbookIds.contains(id) || !byId.containsKey(id)) {
        throw const WorldbookScopeException();
      }
      return byId[id]!;
    }));
  }

  List<Map<String, dynamic>> sessionEntries() => [
        ..._sessionEmbeddedEntries.map(_stripRuntimeMetadata),
        ..._entriesForBooks(sessionWorldbookIds),
      ];

  List<Map<String, dynamic>> sessionScanEntries() => [
        ..._sessionEmbeddedEntries,
        ..._entriesForBooks(sessionWorldbookIds, annotate: true),
      ];

  List<Map<String, dynamic>> characterEntries(String characterId) {
    final ids = characterWorldbookIds[characterId];
    if (ids == null) throw const WorldbookScopeException();
    return [
      ...?_characterEmbeddedEntries[characterId]?.map(_stripRuntimeMetadata),
      ..._entriesForBooks(ids.where((id) => !sessionWorldbookIds.contains(id))),
    ];
  }

  List<Map<String, dynamic>> characterScanEntries(String characterId) {
    final ids = characterWorldbookIds[characterId];
    if (ids == null) throw const WorldbookScopeException();
    return [
      ...?_characterEmbeddedEntries[characterId],
      ..._entriesForBooks(ids.where((id) => !sessionWorldbookIds.contains(id)),
          annotate: true),
    ];
  }

  List<Map<String, dynamic>> entriesForBook(String id) {
    if (!allowedWorldbookIds.contains(id) || !_bookEntries.containsKey(id)) {
      throw const WorldbookScopeException();
    }
    return List.unmodifiable(_bookEntries[id]!.map(_stripRuntimeMetadata));
  }

  Iterable<Map<String, dynamic>> _entriesForBooks(Iterable<String> ids,
      {bool annotate = false}) sync* {
    for (final id in ids) {
      final book = booksFor([id]).single;
      for (final entry in entriesForBook(id)) {
        final runtime = Map<String, dynamic>.from(entry);
        if (sourcePolicy.replacements
                .any((item) => item['selectedWorldbookId'] == id) &&
            !const ['before_char', 'after_char', 'in_chat']
                .contains(runtime['position'])) {
          // Unsupported external positions stay in the stored original. The
          // runtime uses Muse's default slot without interpreting ST positions.
          runtime.remove('position');
        }
        yield annotate
            ? {
                ...runtime,
                '_worldbook_id': id,
                '_entry_id': _entryIdentity(runtime),
                if (book.recursiveScanning != null)
                  '_book_recursive_scanning': book.recursiveScanning,
                if (book.loadMode == 'resident') 'library_resident': true,
              }
            : {
                ...runtime,
                if (book.loadMode == 'resident') 'library_resident': true,
              };
      }
    }
  }

  static List<Map<String, dynamic>> _characterBookEntries(Object? value,
      {required String sourceId}) {
    if (value == null) return [];
    if (value is! Map) throw const WorldbookScopeException();
    final recursive = value['recursive_scanning'] is bool
        ? (value['recursive_scanning'] as bool ? 1 : 0)
        : null;
    return _withSourceMetadata(
        _entryList(value['entries'] ?? []), sourceId, recursive);
  }

  static List<Map<String, dynamic>> _withSourceMetadata(
          List<Map<String, dynamic>> entries,
          String sourceId,
          int? recursive) =>
      [
        for (final entry in entries) ...[
          if (entry.keys.any(_runtimeMetadataKeys.contains))
            throw const WorldbookScopeException(),
          {
            ...entry,
            '_worldbook_id': sourceId,
            '_entry_id': _entryIdentity(entry),
            if (recursive != null) '_book_recursive_scanning': recursive,
          }
        ]
      ];

  static const _runtimeMetadataKeys = {
    '_worldbook_id',
    '_entry_id',
    '_book_recursive_scanning',
  };

  static int? _characterBookRecursive(Map<String, dynamic>? card) {
    if (card == null) return null;
    final root = card['character_book'] is Map
        ? card
        : card['data'] is Map
            ? Map<String, dynamic>.from(card['data'] as Map)
            : card;
    final book = root['character_book'];
    final value = book is Map ? book['recursive_scanning'] : null;
    return value is bool ? (value ? 1 : 0) : null;
  }

  static Map<String, dynamic> _stripRuntimeMetadata(
          Map<String, dynamic> entry) =>
      Map<String, dynamic>.from(entry)
        ..removeWhere((key, _) => _runtimeMetadataKeys.contains(key));

  static String _entryIdentity(Map<String, dynamic> entry) => (entry['uid'] ??
          entry['id'] ??
          entry['insertion_order'] ??
          entry['order'] ??
          '')
      .toString();

  static List<Map<String, dynamic>> _entryList(Object? value) {
    if (value is! List || value.any((entry) => entry is! Map)) {
      throw const WorldbookScopeException();
    }
    return [
      for (final entry in value) Map<String, dynamic>.from(entry as Map),
    ];
  }

  static Set<String> _jsonIdList(String raw) {
    final decoded = jsonDecode(raw);
    return _idList(decoded);
  }

  static Set<String> _idList(Object? value) {
    if (value == null) return <String>{};
    if (value is! List ||
        value.any((id) => id is! String || id.trim().isEmpty)) {
      throw const WorldbookScopeException();
    }
    return value.cast<String>().toSet();
  }

  static void _collectExternalReferences(Object? value, Set<String> ids) {
    if (value is Map) {
      for (final entry in value.entries) {
        if (entry.key == 'worldbook_id') {
          final id = entry.value;
          if (id is! String || id.trim().isEmpty) {
            throw const WorldbookScopeException();
          }
          ids.add(id);
        } else if (entry.key == 'worldbook_ids') {
          ids.addAll(_idList(entry.value));
        }
        _collectExternalReferences(entry.value, ids);
      }
    } else if (value is List) {
      for (final item in value) {
        _collectExternalReferences(item, ids);
      }
    }
  }
}

/// Content is material, not permission. Keep mount/owner/policy/revision and
/// entry identity/eligibility checks live; only lore text may differ. Other
/// configuration changes conservatively fail closed (no W2 mount relaxation).
String strictWorldbookAuthorizationDigest(GenerationWorldbookScope scope) {
  dynamic withoutLore(dynamic value) {
    if (value is List) return value.map(withoutLore).toList();
    if (value is Map) {
      return {
        for (final entry in value.entries)
          if (entry.key != 'content') entry.key: withoutLore(entry.value),
      };
    }
    return value;
  }

  return turnSnapshotDigest({
    'novel_id': scope.novelId,
    'policy': scope.sourcePolicy.toJson(),
    'revisions': scope.revisionSources,
    'session_worldbook_ids': scope.sessionWorldbookIds.toList(),
    'character_worldbook_ids': {
      for (final e in scope.characterWorldbookIds.entries)
        e.key: e.value.toList(),
    },
    'session_entries': withoutLore(scope.sessionEmbeddedEntries),
    'character_entries': withoutLore(scope.characterEmbeddedEntries),
    'books': [
      for (final book in scope.books)
        {
          'id': book.id,
          'novel_id': book.novelId,
          'load_mode': book.loadMode,
          'recursive_scanning': book.recursiveScanning,
          'entries': withoutLore(jsonDecode(book.entries)),
        }
    ],
  });
}
