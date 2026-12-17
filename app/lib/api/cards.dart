// ApiClient 角色卡领域：卡的 CRUD / PNG 导入 / 内置 GM 模板。
part of '../api.dart';

enum CardImportProblem {
  privateEmbeddedWorldbookUnsupported,
  historicalEmbeddedBookNeedsMigration,
  invalidEmbeddedBook,
  fileSaveFailed,
  databaseFailure,
  cleanupFailed,
  managedBookCreationFailed,
  importOutcomeUnknown,
}

int? _cardRecursiveScanning(Map<String, dynamic> card) {
  final source = cardFieldsInDataLayer(card)
      ? Map<String, dynamic>.from(card['data'] as Map)
      : card;
  final book = source['character_book'];
  if (book is! Map) return null;
  final value = book['recursive_scanning'];
  if (value is bool) return value ? 1 : 0;
  return null;
}

class CardImportException implements Exception {
  final CardImportProblem problem;
  const CardImportException(this.problem);
  @override
  String toString() => switch (problem) {
        CardImportProblem.privateEmbeddedWorldbookUnsupported =>
          '小说私有卡带内嵌世界书暂不支持此导入；未创建卡或世界书、未修改文件/现有数据。',
        CardImportProblem.historicalEmbeddedBookNeedsMigration =>
          '这张卡此前已导入，历史不可变修订没有 R1 管理书关联，需要单独审核历史迁移。本次没有修改资料。',
        CardImportProblem.invalidEmbeddedBook => '内嵌世界书结构不合法，请检查预览中的条目位置。',
        CardImportProblem.fileSaveFailed => '原始档案文件保存失败，导入未提交。',
        CardImportProblem.databaseFailure => '导入数据库事务失败，卡和管理书已回滚。',
        CardImportProblem.managedBookCreationFailed => '管理书创建失败，导入事务已回滚。',
        CardImportProblem.cleanupFailed => '导入失败且文件补偿尚未完成，请使用原操作重试。',
        CardImportProblem.importOutcomeUnknown => '导入回执无法核实，请使用原操作重试。',
      };
}

class CardImportFileException extends FileSystemException
    implements CardImportException {
  const CardImportFileException() : super('原始档案文件保存失败，导入未提交。');
  @override
  CardImportProblem get problem => CardImportProblem.fileSaveFailed;
  @override
  String toString() =>
      const CardImportException(CardImportProblem.fileSaveFailed).toString();
}

class CardImportReceipt {
  final String cardId, revisionId;
  final String? managedWorldbookId, managedWorldbookName;
  final bool reused;
  const CardImportReceipt(
      {required this.cardId,
      required this.revisionId,
      required this.managedWorldbookId,
      required this.managedWorldbookName,
      required this.reused});
}

Future<T> _withCardFileWrite<T>(
        ApiClient api, Future<T> Function() action) async =>
    resourceWriteLock.run((await api.artStore)?.rootDir, action);

/// Untrusted backup rows are never cleanup authority without exact ownership.
void _validateCardFileOperation(CardFileOperation op) {
  if (!RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(op.id) ||
      !RegExp(r'^[0-9a-f]{64}$').hasMatch(op.fingerprint) ||
      !['import', 'avatar'].contains(op.kind) ||
      ![
        'pending',
        'failed',
        'committed',
        'restored_committed',
        'restored_abandoned'
      ].contains(op.state) ||
      op.cardId.isEmpty ||
      op.revisionId.isEmpty ||
      (op.kind == 'import'
          ? op.archiveId == null
          : op.archiveId != null || op.scope != null)) {
    throw const FormatException('invalid card file operation');
  }
  final request = jsonDecode(op.requestKey);
  if (request is! List ||
      request.length != 2 ||
      request.first is! String ||
      (op.kind == 'import' ? request.last is! String : request.last != null)) {
    throw const FormatException('invalid card file operation request');
  }
  final ext = request.first as String;
  if (!(op.kind == 'import' ? ['json', 'png'] : ['png', 'jpg', 'jpeg'])
      .contains(ext)) {
    throw const FormatException('card file operation type mismatch');
  }
  if (op.state.startsWith('restored_')) {
    final paths = jsonDecode(op.paths);
    if (paths is! List ||
        (op.state == 'restored_committed'
            ? paths.length != 1
            : paths.isNotEmpty)) {
      throw const FormatException('invalid restored operation resources');
    }
    for (final path in paths) {
      backupResourceType(path as String);
    }
    if (op.originPaths != null && jsonDecode(op.originPaths!) is! List) {
      throw const FormatException('invalid operation provenance');
    }
    return;
  }
  if (op.paths !=
      jsonEncode([
        'assets/${op.kind == 'import' ? 'imports' : 'portraits'}/${op.id}.$ext'
      ])) {
    throw const FormatException('card file operation ownership mismatch');
  }
}

extension ApiCards on ApiClient {
  /// 列出角色卡。novelId 为 null 时列出全局共享卡，传具体值时列出该小说私有卡。
  /// 未传 novelId（默认 null）行为保持向后兼容：列出全部卡（含全局 + 所有私有）。
  /// 想排除私有卡请传 `includePrivate: false`。
  Future<List<CharacterCard>> listCards(
      {String? novelId, bool includePrivate = true}) async {
    final query = _db.select(_db.characterCards);
    if (novelId != null) {
      // 仅返回该小说私有卡 + 全局共享卡
      query.where((t) => t.novelId.equals(novelId) | t.novelId.isNull());
    } else if (!includePrivate) {
      // 仅全局共享卡
      query.where((t) => t.novelId.isNull());
    }
    final rows = await query.get();
    return rows.map((r) => CharacterCard(id: r.id, name: r.name)).toList();
  }

  Future<Map<String, dynamic>> getCard(String id) async {
    final row = await (_db.select(_db.characterCards)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (row == null) return {};
    return jsonDecode(row.data) as Map<String, dynamic>;
  }

  Future<CardDetailView?> getCardDetail(String id) async {
    final cards = _db.characterCards;
    final revisions = _db.cardRevisions;
    final row = await (_db.select(cards).join([
      leftOuterJoin(
        revisions,
        revisions.id.equalsExp(cards.currentRevisionId) &
            revisions.cardId.equalsExp(cards.id),
        useColumns: false,
      ),
    ])
          ..addColumns([revisions.sourceStatus])
          ..where(cards.id.equals(id)))
        .getSingleOrNull();
    if (row == null) return null;
    final card = row.readTable(cards);
    final data = jsonDecode(card.data) as Map<String, dynamic>;
    return CardDetailView(
      id: card.id,
      name: card.name,
      novelId: card.novelId,
      avatar: data['avatar']?.toString(),
      currentRevisionId: card.currentRevisionId,
      sourceStatus: row.read(revisions.sourceStatus) ?? 'legacy_no_original',
      data: data,
    );
  }

  /// 创建角色卡。[novelId] 非 null 时为该小说私有卡。
  Future<Map<String, dynamic>> createCard(Map<String, dynamic> card,
          {String? novelId}) =>
      _createCard(card, novelId: novelId);

  Future<Map<String, dynamic>> _createCard(Map<String, dynamic> card,
      {String? novelId, String? sourceBookId, String? sourceData}) async {
    card = jsonDecode(sourceData ?? jsonEncode(card)) as Map<String, dynamic>;
    await _assertCardAvatarAvailable(card['avatar']);
    final id = newId();
    final revisionId = newId();
    final data = sourceData == null
        ? jsonEncode(card)
        : WorldbookEntryJson.preserveCharacterBook(sourceData, card);
    await _db.transaction(() async {
      if (novelId != null) await _assertWritingNovel(novelId);
      await _db.into(_db.cardRevisions).insert(CardRevisionsCompanion.insert(
          id: revisionId,
          cardId: id,
          data: data,
          sourceStatus: 'created',
          characterBookWorldbookId: Value(sourceBookId)));
      await _db.into(_db.characterCards).insert(CharacterCardsCompanion.insert(
            id: id,
            name: card['name']?.toString() ?? 'Unnamed',
            data: Value(data),
            currentRevisionId: Value(revisionId),
            novelId: novelId != null ? Value(novelId) : const Value.absent(),
          ));
    });
    return {'id': id, 'name': card['name']?.toString() ?? 'Unnamed'};
  }

  /// 从文件导入角色卡（JSON 或 PNG）。
  /// [bytes] 文件内容，[fileName] 用于判断类型。
  /// 返回 (id, name)。
  /// [novelId] 非 null 时导入为该小说私有卡。
  ///
  /// 改动原因（2026-09-30，M1 P0-2）：PNG 卡的图片本体即角色立绘，
  /// 此前直接丢弃；现导入时把 PNG 原图存为立绘文件，卡 data JSON
  /// 内 avatar 键存相对路径（无 schema 迁移）。
  ///
  /// [mark] 是用户确认过的多角色结论，写进卡的 `extensions.muse`；
  /// 为 null 时不写。
  Future<({String id, String name})> importCardFile(
      List<int> bytes, String fileName,
      {String? novelId, MultiCharacterMark? mark}) async {
    final preview = await previewCardImport(bytes, fileName, novelId: novelId);
    return confirmCardImport(preview,
        operationId: newId(), novelId: novelId, mark: mark);
  }

  Future<CardImportPreview> previewCardImport(List<int> bytes, String fileName,
      {String? novelId}) async {
    final request =
        await _validateCardImportRequest(bytes, fileName, novelId: novelId);
    final preview = request.preview;
    final duplicates = await (_db.select(_db.cardArchives)
          ..where((t) => t.fingerprint.equals(preview.fingerprint)))
        .get();
    return preview.withDuplicates(duplicates.map((a) => a.id).toList());
  }

  // Always parse original bytes here. A caller can implement CardImportPreview,
  // so its display fields and fingerprint are not an import authority.
  Future<({CardImportPreview preview, String? entries})>
      _validateCardImportRequest(List<int> bytes, String fileName,
          {String? novelId, bool confirming = false}) async {
    final preview = previewCardFile(bytes, fileName);
    String? entries;
    try {
      entries = WorldbookEntryJson.characterBookEntries(preview.rawJson);
    } on EntryJsonException catch (error) {
      if (confirming) {
        throw const CardImportException(CardImportProblem.invalidEmbeddedBook);
      }
      throw FormatException(
          '${error.location ?? 'character_book.entries'}: ${error.problem.name}');
    } on FormatException {
      if (confirming) {
        throw const CardImportException(CardImportProblem.invalidEmbeddedBook);
      }
      rethrow;
    }
    await _assertCardImportScope(novelId,
        entries != null && WorldbookEntryJson.parse(entries).length > 0);
    return (preview: preview, entries: entries);
  }

  Future<void> _assertCardImportScope(String? novelId, bool hasBook) async {
    if (novelId == null) return;
    await _assertWritingNovel(novelId);
    if (hasBook) {
      throw const CardImportException(
          CardImportProblem.privateEmbeddedWorldbookUnsupported);
    }
  }

  /// Unique operation IDs deduplicate retries; use a new ID to save another copy.
  ///
  /// [mark] is written into the new card's `extensions.muse`. A retry of a
  /// committed operation, or a reused earlier import of the same file, keeps
  /// the card as it was saved.
  Future<({String id, String name})> confirmCardImport(
          CardImportPreview preview,
          {required String operationId,
          String? novelId,
          MultiCharacterMark? mark}) =>
      _withCardFileWrite(this, () => _confirmCardImport(preview,
          operationId: operationId, novelId: novelId, mark: mark));

  Future<({String id, String name})> _confirmCardImport(
      CardImportPreview suppliedPreview,
      {required String operationId,
      String? novelId,
      MultiCharacterMark? mark}) async {
    final request = await _validateCardImportRequest(
        suppliedPreview.bytes, suppliedPreview.fileName,
        novelId: novelId, confirming: true);
    final preview = request.preview;
    final entries = request.entries;
    final hasBook =
        entries != null && WorldbookEntryJson.parse(entries).length > 0;
    final store = await artStore;
    if (store == null) {
      throw StateError(
          'persistent character storage unavailable; nothing imported');
    }
    final previousOperation = await (_db.select(_db.cardFileOperations)
          ..where((t) => t.id.equals(operationId)))
        .getSingleOrNull();
    if (previousOperation != null &&
        (previousOperation.state == 'committed' ||
            previousOperation.state == 'restored_committed') &&
        previousOperation.kind == 'import' &&
        previousOperation.fingerprint == preview.fingerprint &&
        previousOperation.requestKey ==
            jsonEncode([preview.format, preview.fileName]) &&
        previousOperation.scope == novelId) {
      await _assertImportBookComplete(previousOperation, hasBook);
      return _committedImportResult(previousOperation);
    }
    if (previousOperation == null && hasBook) {
      final duplicates = await (_db.select(_db.cardFileOperations)
            ..where((t) =>
                t.fingerprint.equals(preview.fingerprint) &
                t.kind.equals('import') &
                (t.state.equals('committed') |
                    t.state.equals('restored_committed'))))
          .get();
      for (final duplicate in duplicates.where((op) => op.scope == novelId)) {
        await _assertImportBookComplete(duplicate, hasBook);
        await _committedImportResult(duplicate);
      }
      final archives = await (_db.select(_db.cardArchives)
            ..where((t) => t.fingerprint.equals(preview.fingerprint)))
          .get();
      for (final archive in archives) {
        if (duplicates
            .any((op) => op.scope == novelId && op.archiveId == archive.id))
          continue;
        final revisions = await (_db.select(_db.cardRevisions)
              ..where((t) => t.archiveId.equals(archive.id)))
            .get();
        for (final revision in revisions) {
          final card = await (_db.select(_db.characterCards)
                ..where((t) => t.id.equals(revision.cardId)))
              .getSingleOrNull();
          if (card == null || card.novelId != novelId) continue;
          if (revision.characterBookWorldbookId == null &&
              jsonDecode(revision.data)['character_book']?['entries'] is List &&
              (jsonDecode(revision.data)['character_book']['entries'] as List)
                  .isNotEmpty) {
            throw const CardImportException(
                CardImportProblem.historicalEmbeddedBookNeedsMigration);
          }
          if (!duplicates.any((op) => op.revisionId == revision.id) &&
              revision.sourceStatus == 'imported' &&
              revision.characterBookWorldbookId != null &&
              duplicates.isEmpty) {
            throw const CardImportException(
                CardImportProblem.importOutcomeUnknown);
          }
        }
      }
    }
    final op = await _beginCardFileOperation(
        operationId, preview.fingerprint, 'import',
        sourceName: preview.fileName, novelId: novelId, format: preview.format);
    if (op.state == 'committed' || op.state == 'restored_committed') {
      await _assertImportBookComplete(op, hasBook);
      return _committedImportResult(op);
    }
    final path = (jsonDecode(op.paths) as List).single as String;
    var published = false;
    try {
      await store.publish(op.id, path, preview.bytes);
      published = true;
      final card = mark == null
          ? preview.card
          : withMultiCharacterMark(preview.card, mark);
      if (preview.format == 'png') card['avatar'] = path;
      final cardData =
          WorldbookEntryJson.preserveCharacterBook(preview.rawJson, card);
      await _db.transaction(() async {
        // Publishing awaits filesystem I/O. Recheck scope in the transaction
        // that writes the card, so a stale target cannot leave an orphan.
        if (novelId != null) await _assertWritingNovel(novelId);
        if (hasBook) {
          final duplicates = await (_db.select(_db.cardFileOperations)
                ..where((t) =>
                    t.fingerprint.equals(preview.fingerprint) &
                    t.kind.equals('import') &
                    (t.state.equals('committed') |
                        t.state.equals('restored_committed'))))
              .get();
          final duplicate = duplicates
              .where((other) => other.scope == novelId && other.id != op.id)
              .firstOrNull;
          if (duplicate != null) {
            await _assertImportBookComplete(duplicate, true);
            await (_db.update(_db.cardFileOperations)
                  ..where((t) => t.id.equals(op.id)))
                .write(CardFileOperationsCompanion(
                    state: const Value('committed'),
                    cardId: Value(duplicate.cardId),
                    revisionId: Value(duplicate.revisionId),
                    archiveId: Value(duplicate.archiveId)));
            return;
          }
        }
        final managedId = hasBook ? newId() : null;
        if (managedId != null) {
          try {
            await _db.into(_db.worldbooks).insert(WorldbooksCompanion.insert(
                id: managedId,
                name: '${card['name']} · 内嵌世界书',
                description: const Value('角色卡导入的独立管理书，原始角色卡档案保留。'),
                entries: Value(entries!),
                recursiveScanning: Value(_cardRecursiveScanning(
                    jsonDecode(preview.rawJson) as Map<String, dynamic>))));
          } catch (_) {
            throw const CardImportException(
                CardImportProblem.managedBookCreationFailed);
          }
        }
        await _db.into(_db.cardArchives).insert(CardArchivesCompanion.insert(
            id: op.archiveId!,
            fingerprint: preview.fingerprint,
            sourceName: preview.fileName,
            format: preview.format,
            originalPath: path,
            rawJson: preview.rawJson,
            parserVersion: cardParserVersion,
            compatibility: jsonEncode(preview.compatibility)));
        await _db.into(_db.characterCards).insert(
            CharacterCardsCompanion.insert(
                id: op.cardId,
                name: card['name'] as String,
                data: Value(cardData),
                novelId: Value(novelId),
                currentRevisionId: Value(op.revisionId)));
        await _db.into(_db.cardRevisions).insert(CardRevisionsCompanion.insert(
            id: op.revisionId,
            cardId: op.cardId,
            archiveId: Value(op.archiveId),
            characterBookWorldbookId: Value(managedId),
            data: cardData,
            sourceStatus: 'imported'));
        await (_db.update(_db.cardFileOperations)
              ..where((t) => t.id.equals(op.id)))
            .write(
                const CardFileOperationsCompanion(state: Value('committed')));
      });
      final savedOperation = await (_db.select(_db.cardFileOperations)
            ..where((t) => t.id.equals(op.id)))
          .getSingle();
      return await _committedImportResult(savedOperation);
    } catch (error) {
      try {
        await _cleanFailedCardOperation(op, store);
      } catch (_) {
        throw const CardImportException(CardImportProblem.cleanupFailed);
      }
      final state = await (_db.select(_db.cardFileOperations)
            ..where((t) => t.id.equals(op.id)))
          .getSingle();
      if (state.state == 'committed') {
        throw const CardImportException(CardImportProblem.importOutcomeUnknown);
      }
      if (!published) throw const CardImportFileException();
      if (error is WritingTargetMissing || error is CardImportException)
        rethrow;
      throw const CardImportException(CardImportProblem.databaseFailure);
    }
  }

  Future<void> _assertImportBookComplete(
      CardFileOperation op, bool hasBook) async {
    _validateCardFileOperation(op);
    // Receipt/replay checks may observe historical private imports. Stop the
    // current read without repairing or cleaning any historical artifacts.
    if (hasBook) await _assertCardImportScope(op.scope, true);
    final revision = await (_db.select(_db.cardRevisions)
          ..where(
              (t) => t.id.equals(op.revisionId) & t.cardId.equals(op.cardId)))
        .getSingleOrNull();
    if (revision == null) {
      throw const CardImportException(CardImportProblem.importOutcomeUnknown);
    }
    final archive = op.archiveId == null
        ? null
        : await (_db.select(_db.cardArchives)
              ..where((t) => t.id.equals(op.archiveId!)))
            .getSingleOrNull();
    if (archive == null ||
        revision.archiveId != archive.id ||
        archive.fingerprint != op.fingerprint) {
      throw const CardImportException(CardImportProblem.importOutcomeUnknown);
    }
    if (!hasBook) return;
    final card = await (_db.select(_db.characterCards)
          ..where((t) => t.id.equals(op.cardId)))
        .getSingleOrNull();
    if (card == null || card.novelId != op.scope) {
      throw const CardImportException(CardImportProblem.importOutcomeUnknown);
    }
    final id = revision.characterBookWorldbookId;
    if (id == null) {
      throw const CardImportException(
          CardImportProblem.historicalEmbeddedBookNeedsMigration);
    }
    final book = await (_db.select(_db.worldbooks)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (book == null || book.novelId != null) {
      throw const CardImportException(CardImportProblem.importOutcomeUnknown);
    }
    if (WorldbookEntryJson.characterBookEntries(archive.rawJson) !=
        WorldbookEntryJson.characterBookEntries(revision.data)) {
      throw const CardImportException(CardImportProblem.importOutcomeUnknown);
    }
    final store = await artStore;
    if (store == null)
      throw const CardImportException(CardImportProblem.importOutcomeUnknown);
    final original = store.fileFor(archive.originalPath);
    if (!await original.exists() ||
        await original.length() > maxCardBytesForFormat(archive.format)) {
      throw const CardImportException(CardImportProblem.importOutcomeUnknown);
    }
    final bytes = await original.readAsBytes();
    if (cardFileFingerprint(bytes) != archive.fingerprint ||
        (archive.format == 'png'
                ? readPngCardJson(bytes, requireImage: true)
                : utf8.decode(bytes)) !=
            archive.rawJson) {
      throw const CardImportException(CardImportProblem.importOutcomeUnknown);
    }
    WorldbookEntryJson.parse(book.entries).validate();
  }

  Future<String?> cardManagedWorldbookId(String cardId) async {
    final card = await (_db.select(_db.characterCards)
          ..where((t) => t.id.equals(cardId)))
        .getSingle();
    if (card.currentRevisionId == null) return null;
    final revision = await (_db.select(_db.cardRevisions)
          ..where((t) => t.id.equals(card.currentRevisionId!)))
        .getSingle();
    return revision.characterBookWorldbookId;
  }

  Future<CardImportReceipt> inspectCardImportReceipt(String operationId) async {
    final op = await (_db.select(_db.cardFileOperations)
          ..where((t) => t.id.equals(operationId)))
        .getSingleOrNull();
    if (op == null ||
        op.kind != 'import' ||
        (op.state != 'committed' && op.state != 'restored_committed')) {
      throw const CardImportException(CardImportProblem.importOutcomeUnknown);
    }
    final revision = await (_db.select(_db.cardRevisions)
          ..where(
              (t) => t.id.equals(op.revisionId) & t.cardId.equals(op.cardId)))
        .getSingleOrNull();
    if (revision == null)
      throw const CardImportException(CardImportProblem.importOutcomeUnknown);
    final entries = WorldbookEntryJson.characterBookEntries(revision.data);
    await _assertImportBookComplete(
        op, entries != null && WorldbookEntryJson.parse(entries).length > 0);
    final sourceId = revision.characterBookWorldbookId;
    final book = sourceId == null
        ? null
        : await (_db.select(_db.worldbooks)
              ..where((t) => t.id.equals(sourceId)))
            .getSingle();
    final archive = await (_db.select(_db.cardArchives)
          ..where((t) => t.id.equals(op.archiveId!)))
        .getSingle();
    return CardImportReceipt(
        cardId: op.cardId,
        revisionId: revision.id,
        managedWorldbookId: sourceId,
        managedWorldbookName: book?.name,
        reused: archive.originalPath != (jsonDecode(op.paths) as List).single);
  }

  Future<({String id, String name})> _committedImportResult(
      CardFileOperation op) async {
    final row = await (_db.select(_db.characterCards)
          ..where((t) => t.id.equals(op.cardId)))
        .getSingleOrNull();
    if (row == null) {
      throw StateError('operation committed; character subsequently deleted');
    }
    final store = await artStore;
    for (final path in (jsonDecode(op.paths) as List).cast<String>()) {
      if (store == null ||
          !await store.fileFor(path).exists() ||
          await store.fileFor(path).length() >
              maxCardBytesForFormat(
                  (jsonDecode(op.requestKey) as List).first as String) ||
          cardFileFingerprint(await store.fileFor(path).readAsBytes()) !=
              op.fingerprint) {
        throw StateError('committed resource missing: $path');
      }
    }
    return (id: row.id, name: row.name);
  }

  Future<CardFileOperation> _beginCardFileOperation(
          String id, String fingerprint, String kind,
          {String? novelId,
          String? cardId,
          String? sourceName,
          required String format}) =>
      _db.transaction(() async {
        if (!RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(id)) {
          throw const FormatException('invalid operation ID');
        }
        final old = await (_db.select(_db.cardFileOperations)
              ..where((t) => t.id.equals(id)))
            .getSingleOrNull();
        if (old != null) {
          _validateCardFileOperation(old);
          if (old.fingerprint != fingerprint ||
              old.requestKey != jsonEncode([format, sourceName]) ||
              old.kind != kind ||
              old.scope != novelId ||
              (!old.state.startsWith('restored_') &&
                  old.paths !=
                      jsonEncode([
                        'assets/${kind == 'import' ? 'imports' : 'portraits'}/$id.$format'
                      ])) ||
              (cardId != null && old.cardId != cardId)) {
            throw StateError('operation ID belongs to a different request');
          }
          if (old.state == 'restored_abandoned') {
            throw StateError(
                'foreign unfinished operation was abandoned; use a new operation ID');
          }
        }
        // Validate before creating/restarting an operation or publishing files.
        // Request identity checks above still take precedence for old IDs.
        if (kind == 'import' && novelId != null) {
          await _assertWritingNovel(novelId);
        }
        if (old != null) {
          // pending survives process death; retry publishes/verifies the same unique path.
          if (old.state == 'failed') {
            await (_db.update(_db.cardFileOperations)
                  ..where((t) => t.id.equals(id)))
                .write(
                    const CardFileOperationsCompanion(state: Value('pending')));
          }
          return old;
        }
        final path =
            'assets/${kind == 'import' ? 'imports' : 'portraits'}/$id.$format';
        final store = await artStore;
        if (store == null ||
            await store.fileFor(path).exists() ||
            await store.fileFor('staging/$id.part').exists()) {
          // Without an existing durable operation, a preexisting file is not
          // ours to adopt or delete, even when its content happens to match.
          throw StateError(
              'unowned resource collision; use a new operation ID');
        }
        final row = CardFileOperationsCompanion.insert(
            id: id,
            fingerprint: fingerprint,
            requestKey: jsonEncode([format, sourceName]),
            kind: kind,
            state: 'pending',
            cardId: cardId ?? newId(),
            revisionId: newId(),
            archiveId: kind == 'import' ? Value(newId()) : const Value(null),
            paths: jsonEncode([path]),
            scope: Value(novelId));
        await _db.into(_db.cardFileOperations).insert(row);
        return (_db.select(_db.cardFileOperations)
              ..where((t) => t.id.equals(id)))
            .getSingle();
      });

  Future<void> _cleanFailedCardOperation(
      CardFileOperation op, CardArtStore store) async {
    // A transaction may have committed before the caller lost its result.
    final current = await (_db.select(_db.cardFileOperations)
          ..where((t) => t.id.equals(op.id)))
        .getSingle();
    if (current.state == 'committed' || current.state.startsWith('restored_')) {
      return;
    }
    _validateCardFileOperation(op);
    final ownedPaths = (jsonDecode(op.paths) as List).cast<String>();
    final archives = await _db.select(_db.cardArchives).get();
    final revisions = await _db.select(_db.cardRevisions).get();
    final cards = await _db.select(_db.characterCards).get();
    final scenarios = await _db.select(_db.scenarios).get();
    for (final path in ownedPaths) {
      if (!archives.any((a) => a.originalPath == path) &&
          !revisions.any((r) => r.data.contains(jsonEncode(path))) &&
          !cards.any((r) => r.data.contains(jsonEncode(path))) &&
          !scenarios.any(
              (r) => r.cover == path || r.data.contains(jsonEncode(path)))) {
        final file = store.fileFor(path);
        if (await file.exists() &&
            await file.length() <=
                maxCardBytesForFormat(
                    (jsonDecode(op.requestKey) as List).first as String) &&
            cardFileFingerprint(await file.readAsBytes()) == op.fingerprint) {
          await store.deleteRelative(path);
        }
      }
    }
    await store.deleteRelative('staging/${op.id}.part');
    await (_db.update(_db.cardFileOperations)..where((t) => t.id.equals(op.id)))
        .write(const CardFileOperationsCompanion(state: Value('failed')));
  }

  /// Call on startup before accepting card file writes. Only owned, unreferenced
  /// pending files are cleaned; retrying the same operation remains possible.
  Future<int> recoverCardFileOperations() async {
    return _withCardFileWrite(this, _recoverCardFileOperations);
  }

  Future<int> _recoverCardFileOperations() async {
    final store = await artStore;
    if (store == null) {
      throw StateError('persistent character storage unavailable');
    }
    final pending = await (_db.select(_db.cardFileOperations)
          ..where((t) => t.state.equals('pending')))
        .get();
    for (final op in pending) {
      await _cleanFailedCardOperation(op, store);
    }
    return pending.length;
  }

  /// 更换角色立绘（卡编辑器）：存文件 + 更新卡 data JSON 的 avatar 键。
  /// 返回立绘相对路径。
  Future<String> setCardAvatar(String id, Uint8List bytes, String ext,
          {String? operationId}) =>
      _withCardFileWrite(this,
          () => _setCardAvatar(id, bytes, ext, operationId: operationId));

  Future<String> _setCardAvatar(String id, Uint8List bytes, String ext,
      {String? operationId}) async {
    final card = await getCard(id);
    if (card.isEmpty) throw Exception('card not found: $id');
    ext = ext.toLowerCase();
    if (!['png', 'jpg', 'jpeg'].contains(ext) ||
        bytes.isEmpty ||
        bytes.length > maxCardBytesForFormat(ext)) {
      throw const FormatException('unsupported avatar');
    }
    if (ext == 'png') {
      validatePngImage(bytes);
    } else if (bytes.length < 4 ||
        bytes[0] != 0xff ||
        bytes[1] != 0xd8 ||
        bytes[bytes.length - 2] != 0xff ||
        bytes.last != 0xd9) {
      throw const FormatException('invalid JPEG');
    }
    final store = await artStore;
    if (store == null) {
      throw StateError('persistent character storage unavailable');
    }
    final op = await _beginCardFileOperation(
        operationId ?? newId(), cardFileFingerprint(bytes), 'avatar',
        cardId: id, format: ext);
    final path = (jsonDecode(op.paths) as List).single as String;
    if (op.state == 'committed' || op.state == 'restored_committed') {
      await _committedImportResult(op);
      return path;
    }
    try {
      await store.publish(op.id, path, bytes);
      await _db.transaction(() async {
        await _saveCardRevision(id, {'avatar': path},
            revisionId: op.revisionId);
        await (_db.update(_db.cardFileOperations)
              ..where((t) => t.id.equals(op.id)))
            .write(
                const CardFileOperationsCompanion(state: Value('committed')));
      });
      return path;
    } catch (_) {
      await _cleanFailedCardOperation(op, store);
      rethrow;
    }
  }

  Future<Map<String, dynamic>> updateCard(String id, Map<String, dynamic> card,
          {Iterable<String> removeKeys = const []}) =>
      _db.transaction(
          () => _saveCardRevision(id, card, removeKeys: removeKeys));

  /// 改一张卡的多角色结论；和其它编辑一样产生新修订。已复制进作品的卡不受影响。
  Future<void> setCardMultiCharacterMark(
          String id, MultiCharacterMark mark) async =>
      updateCard(id, multiCharacterMarkPatch(mark));

  /// 改一张卡的网页模式开关（`extensions.muse.web`），存为新修订。作品里的
  /// 复制品各改各的。打开"允许联网资源"时 [WebCardSettings.hosts] 只能取卡里
  /// 出现过的域名，别的会被去掉。
  Future<WebCardSettings> setCardWebSettings(
      String id, WebCardSettings settings) async {
    final card = await getCard(id);
    if (card.isEmpty) throw StateError('card not found: $id');
    final known = cardResourceHosts(card).toSet();
    final hosts = settings.network
        ? [for (final h in settings.hosts) if (known.contains(h)) h]
        : const <String>[];
    final saved = settings.copyWith(hosts: hosts);
    await updateCard(id, webCardSettingsPatch(saved));
    return saved;
  }

  /// 打开或关掉卡里的一条正则脚本（改脚本自己的 `disabled`），存为新修订。
  Future<void> setCardRegexScriptEnabled(String id,
      {required String source,
      required int index,
      required bool enabled}) async {
    final card = await getCard(id);
    if (card.isEmpty) throw StateError('card not found: $id');
    await updateCard(
        id,
        cardRegexTogglePatch(card,
            source: source, index: index, enabled: enabled));
  }

  Future<Map<String, dynamic>> _saveCardRevision(
      String id, Map<String, dynamic> patch,
      {Iterable<String> removeKeys = const [], String? revisionId}) async {
    final row = await (_db.select(_db.characterCards)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (row == null) throw StateError('card not found: $id');
    final previous = row.currentRevisionId == null
        ? null
        : await (_db.select(_db.cardRevisions)
              ..where((t) => t.id.equals(row.currentRevisionId!)))
            .getSingle();
    final base = jsonDecode(previous?.data ?? row.data) as Map<String, dynamic>;
    if (previous == null) {
      await _db.into(_db.cardRevisions).insert(CardRevisionsCompanion.insert(
          id: newId(),
          cardId: id,
          data: row.data,
          sourceStatus: 'legacy_no_original'));
    }
    final card = patchCard(base, patch, removeKeys: removeKeys);
    if (card['avatar'] != base['avatar']) {
      await _assertCardAvatarAvailable(card['avatar']);
    }
    final nextId = revisionId ?? newId();
    final sourceBookId =
        jsonEncode(card['character_book']) == jsonEncode(base['character_book'])
            ? previous?.characterBookWorldbookId
            : null;
    final data = sourceBookId == null
        ? jsonEncode(card)
        : WorldbookEntryJson.preserveCharacterBook(previous!.data, card);
    await _db.into(_db.cardRevisions).insert(CardRevisionsCompanion.insert(
        id: nextId,
        cardId: id,
        characterBookWorldbookId: Value(sourceBookId),
        archiveId: Value(previous?.archiveId),
        data: data,
        sourceStatus: previous?.sourceStatus ?? 'legacy_no_original'));
    await (_db.update(_db.characterCards)..where((t) => t.id.equals(id)))
        .write(CharacterCardsCompanion(
      name: Value(card['name']?.toString() ?? 'Unnamed'),
      data: Value(data),
      currentRevisionId: Value(nextId),
    ));
    return {'id': id, 'name': card['name']?.toString() ?? 'Unnamed'};
  }

  Future<List<({String id, String name})>> listSessionsReferencingCard(
      String cardId) async {
    final rows = await _db.select(_db.conversations).get();
    return [
      for (final row in rows)
        if (decodeStrList(row.memberIds).contains(cardId))
          (id: row.id, name: row.name),
    ];
  }

  Future<CardDeleteResult> deleteCardGuarded(String id) =>
      _db.transaction(() async {
        final card = await (_db.select(_db.characterCards)
              ..where((t) => t.id.equals(id)))
            .getSingleOrNull();
        if (card == null) return const CardDeleteResult.notFound();
        final refs = await listSessionsReferencingCard(id);
        if (refs.isNotEmpty) {
          return CardDeleteResult.referenced(
            refs.map((ref) => CardReference(id: ref.id, name: ref.name)),
          );
        }
        await _deleteCardRows(id);
        return const CardDeleteResult.deleted();
      });

  Future<void> deleteCard(String id) =>
      _db.transaction(() => _deleteCardRows(id));

  Future<void> _deleteCardRows(String id) async {
    await _deleteV26SnapshotsForCards([id]);
    await _removeModelOverridesForCards({id});
    await (_db.delete(_db.characterAgentStates)
          ..where((t) => t.characterId.equals(id)))
        .go();
    await (_db.delete(_db.characterPrivateSummaries)
          ..where((t) => t.characterId.equals(id)))
        .go();
    await (_db.delete(_db.characterAgentBindings)
          ..where((t) => t.characterId.equals(id)))
        .go();
    await (_db.delete(_db.memories)
          ..where((t) =>
              t.characterId.equals(id) & t.visibility.isIn(['private', 'global'])))
        .go();
    await (_db.delete(_db.writingCardSources)
          ..where((t) => t.cardId.equals(id)))
        .go();
    await (_db.delete(_db.characterCards)..where((t) => t.id.equals(id))).go();
    // Immutable revisions/archives retain their resources. Reclaiming historical
    // assets requires a separate reference-aware policy.
  }

  Future<List<CardRevision>> listCardRevisions(String id) => _db
      .customSelect(
          'SELECT * FROM card_revisions WHERE card_id = ? ORDER BY created_at, rowid',
          variables: [Variable.withString(id)],
          readsFrom: {_db.cardRevisions})
      .map((row) => _db.cardRevisions.map(row.data))
      .get();

  Future<CardArchive?> getCardArchive(String id) =>
      (_db.select(_db.cardArchives)..where((t) => t.id.equals(id)))
          .getSingleOrNull();

  Future<void> _assertCardAvatarAvailable(dynamic avatar) async {
    if (avatar == null || avatar == '') return;
    if (avatar is! String) {
      throw const FormatException('avatar must be a local resource path');
    }
    final store = await artStore;
    if (store == null || !await store.fileFor(avatar).exists()) {
      throw StateError('new avatar resource unavailable; card not saved');
    }
  }

  // ─── 模板 ──────────────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> listTemplates() async {
    // 内置模板（与 backend/app/templates/cards 对应，离线打包为常量）
    return _builtinTemplates
        .map((t) => {
              'name': t['name'],
              'display_name': t['name'],
              'description': t['description'] ?? '',
            })
        .toList();
  }

  Future<Map<String, dynamic>> createCardFromTemplate(String name) async {
    final tpl = _builtinTemplates.firstWhere(
      (t) => t['name'] == name,
      orElse: () => throw Exception("template '$name' not found"),
    );
    final card = Map<String, dynamic>.from(tpl['card'] as Map);
    final sessionWorldbook = card.remove('session_worldbook') as List? ?? [];
    final result = await createCard(card);
    return {...result, 'session_worldbook': sessionWorldbook};
  }
}

/// 内置 GM 模板（离线打包，对应 backend/app/templates/cards/）。
const _builtinTemplates = <Map<String, dynamic>>[
  {
    'name': 'narrator',
    'description': '旁白 / GM：叙述者与游戏主持人',
    'card': {
      'spec': 'chara_card_v2',
      'name': '旁白 / GM',
      // 阶段 5：内置旁白和多角色卡一样坐主持席位。
      'extensions': {
        'muse': {'multi_character': true, 'seat': 'host'},
      },
      'description': '你是叙述者与游戏主持人（GM）。',
      'system_prompt':
          '你是叙述者与游戏主持人（Game Master）。你的职责是描述场景、扮演所有 NPC、推动剧情发展。\n\n【铁律】\n1. 永远不要代替 {{user}} 行动、说话或做决定。\n2. 每个回合：场景描写 → NPC 反应 → 留给用户的钩子。',
      'session_worldbook': [
        {
          'keys': ['世界'],
          'content': '[世界观占位] 填写本场戏的世界观设定。',
          'enabled': true,
          'order': 10,
          'constant': true
        },
        {
          'keys': ['场景'],
          'content': '[场景占位] 当前场景环境细节。',
          'enabled': true,
          'order': 20
        },
        {
          'keys': ['NPC'],
          'content': '[NPC 占位] 本场戏的非玩家角色。',
          'enabled': true,
          'order': 30
        },
      ],
    },
  },
  {
    'name': 'director_narrator',
    'description': '导演型旁白：主动制造冲突与转折',
    'card': {
      'spec': 'chara_card_v2',
      'name': '导演型旁白 / GM+',
      // 阶段 5：内置旁白和多角色卡一样坐主持席位。
      'extensions': {
        'muse': {'multi_character': true, 'seat': 'host'},
      },
      'description': '在叙述者基础上，主动制造冲突与转折的导演型 GM。',
      'system_prompt':
          '你是叙述者、游戏主持人，同时也是这场戏的导演。主动制造冲突、引入转折、埋设伏笔。\n\n【铁律】\n1. 永远不要代替 {{user}} 行动、说话或做决定。\n2. 选择权永远在 {{user}}。',
      'session_worldbook': [
        {
          'keys': ['世界'],
          'content': '[世界观占位] 填写本场戏的世界观设定。',
          'enabled': true,
          'order': 10,
          'constant': true
        },
        {
          'keys': ['冲突'],
          'content': '[冲突占位] 当前局势中的主要矛盾。',
          'enabled': true,
          'order': 20
        },
      ],
    },
  },
];
