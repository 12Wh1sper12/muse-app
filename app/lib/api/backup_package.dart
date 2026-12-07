part of '../api.dart';

class BackupRestoreCommittedException implements Exception {
  final String operationId;
  final Object cause;
  const BackupRestoreCommittedException(this.operationId, this.cause);
  @override
  String toString() => '恢复数据已写入，结果确认中断。请重试同一备份以确认。';
}

typedef _PortableProjectionKey = (String, String, String, String);

const _portablePrivateProjections = [
  'character_agent_states',
  'character_private_summaries',
];

_PortableProjectionKey _portableProjectionKey(
        String table, Map<String, dynamic> row) =>
    (
      table,
      row['session_id'] as String,
      row['story_line_id'] as String,
      row['character_id'] as String,
    );

String _restoreResourcePath(String operationId, String id, String source) =>
    'assets/artwork/restore_${operationId}_$id.${source.split('.').last.toLowerCase()}';

Map<String, dynamic> _mappedPortableSnapshot(
    PortableBackupPackage package,
    List<Map<String, dynamic>> ownership,
    Map<_PortableProjectionKey, FixedAgentAuthorization> authorizations) {
  final mapping = <String, String>{
    for (final row in ownership)
      row['sourcePath'] as String: row['path'] as String
  };
  final destinations = mapping.values
      .map((path) => Platform.isWindows ? path.toLowerCase() : path);
  if (mapping.length != ownership.length ||
      destinations.toSet().length != ownership.length) {
    throw const FormatException('restore resource paths are not one-to-one');
  }
  final snapshot =
      jsonDecode(jsonEncode(package.snapshot)) as Map<String, dynamic>;
  visitBackupResources(snapshot, (path, _) => mapping[path]!);
  final sourceRevisions = {
    for (final row in (package.snapshot['card_revisions'] as List? ?? const [])
        .cast<Map>())
      row['id']: row,
  };
  final preserved = <String, String>{};
  for (final row
      in (snapshot['card_revisions'] as List? ?? const []).cast<Map>()) {
    if (row['characterBookWorldbookId'] == null) continue;
    final original = sourceRevisions[row['id']]!;
    if (row['data'] == original['data']) continue;
    final data = WorldbookEntryJson.preserveCharacterBook(
        original['data'] as String,
        jsonDecode(row['data'] as String) as Map<String, dynamic>);
    row['data'] = data;
    preserved[row['id'] as String] = data;
  }
  for (final row in (snapshot['cards'] as List? ?? const []).cast<Map>()) {
    final data = preserved[row['current_revision_id']];
    if (data != null) row['data'] = data;
  }
  for (final value in snapshot['card_file_operations'] as List? ?? const []) {
    final row = value as Map;
    final source = (package.snapshot['card_file_operations'] as List)
        .cast<Map>()
        .singleWhere((r) => r['id'] == row['id']);
    row['originPaths'] ??= source['originPaths'] ?? source['paths'];
    row['state'] = ['committed', 'restored_committed'].contains(row['state'])
        ? 'restored_committed'
        : 'restored_abandoned';
    if (row['state'] == 'restored_abandoned') {
      row['paths'] = '[]';
    }
  }
  if (authorizations.isNotEmpty) {
    _rebindPortableProjections(
        package.snapshot, snapshot, mapping, authorizations);
  }
  return snapshot;
}

void _rebindPortableProjections(
    Map<String, dynamic> source,
    Map<String, dynamic> mapped,
    Map<String, String> resources,
    Map<_PortableProjectionKey, FixedAgentAuthorization> authorizations) {
  // These rows carry membership, story scope, fixed binding, model and preset.
  for (final table in ['conversations', 'character_agent_bindings']) {
    if (jsonEncode(source[table]) != jsonEncode(mapped[table])) {
      throw const FormatException('portable restore changed Agent binding');
    }
  }
  final cards = {
    for (final row in (mapped['cards'] as List).cast<Map<String, dynamic>>())
      row['id']: row,
  };
  final revisions = {
    for (final row in (mapped['card_revisions'] as List? ?? const [])
        .cast<Map<String, dynamic>>())
      row['id']: row,
  };
  for (final table in _portablePrivateProjections) {
    for (final row
        in (mapped[table] as List? ?? const []).cast<Map<String, dynamic>>()) {
      final sourceAuth = authorizations[_portableProjectionKey(table, row)];
      if (sourceAuth == null) continue;
      final original = sourceAuth.cardRevision;
      final card = cards[original.cardId];
      if (card == null || card['novel_id'] != sourceAuth.cardNovelId) {
        throw const FormatException('portable restore changed Agent owner');
      }
      final revision = revisions[original.id];
      // The JSON importer can synthesize a legacy revision from the card.
      if (revision == null &&
          (card['current_revision_id'] != null ||
              original.id != 'legacy:${original.cardId}')) {
        throw const FormatException('portable restore lost Agent revision');
      }
      final target = revision == null
          ? original.copyWith(data: card['data'] as String? ?? '{}')
          : CardRevision.fromJson(revision);
      if (target.copyWith(data: original.data) != original) {
        throw const FormatException('portable restore changed Agent revision');
      }
      if (target.data == original.data) continue;
      final expected = jsonDecode(original.data) as Map<String, dynamic>;
      final originalAvatar = expected['avatar'];
      final avatar = resources[originalAvatar];
      expected['avatar'] = avatar;
      if (avatar == null ||
          avatar == originalAvatar ||
          canonicalJson(jsonDecode(target.data)) != canonicalJson(expected)) {
        throw const FormatException(
            'portable restore changed Agent card outside resource mapping');
      }
      row['authorization_digest'] = fixedAgentAuthorizationDigest((
        binding: sourceAuth.binding,
        cardRevision: target,
        sessionNovelId: sourceAuth.sessionNovelId,
        cardNovelId: sourceAuth.cardNovelId,
      ));
    }
  }
}

void _validateBackupRestoreOperation(BackupRestoreOperation operation) {
  if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(operation.id) ||
      !RegExp(r'^[0-9a-f]{64}$').hasMatch(operation.fingerprint) ||
      !['pending', 'failed', 'committed', 'restored_history']
          .contains(operation.state)) {
    throw const FormatException('invalid backup restore operation');
  }
  final resources = jsonDecode(operation.resources);
  if (resources is! List || resources.length > maxBackupResources) {
    throw const FormatException('invalid restore ownership manifest');
  }
  final ids = <String>{};
  for (final resource in resources) {
    if (resource is! Map<String, dynamic> ||
        resource['id'] is! String ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(resource['id'] as String) ||
        !ids.add(resource['id'] as String) ||
        resource['sourcePath'] is! String ||
        resource['path'] is! String ||
        resource['sha256'] is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(resource['sha256'] as String) ||
        resource['size'] is! int ||
        (resource['size'] as int) < 0 ||
        (resource['size'] as int) > maxBackupResourceBytes) {
      throw const FormatException('invalid restore resource ownership');
    }
    final source = resource['sourcePath'] as String;
    backupResourceType(source);
    if (resource['path'] !=
        _restoreResourcePath(operation.id, resource['id'] as String, source)) {
      throw const FormatException(
          'restore path does not belong to this operation');
    }
  }
}

extension ApiPortableBackup on ApiClient {
  /// All required resources are included or export fails. Limits bound inputs
  /// and retained binary buffers, not the Dart process heap.
  Future<String> exportPortableBackup() => _withCardFileWrite(this, () async {
        final snapshot = jsonDecode(await _db.transaction(_exportSnapshot))
            as Map<String, dynamic>;
        checkedBackupJson(snapshot);
        final references = backupResourceReferences(snapshot);
        final store = await artStore;
        if (references.isNotEmpty && store == null) {
          throw StateError('persistent resource storage unavailable');
        }
        final resources = <Map<String, dynamic>>[];
        var total = 0;
        for (final entry in references.entries) {
          final file = store!.fileFor(entry.key);
          if (!await file.exists()) {
            throw StateError('required backup resource missing: ${entry.key}');
          }
          final size = await file.length();
          if (size > maxBackupResourceBytes) {
            throw const FormatException('resource exceeds 32 MiB');
          }
          total += size;
          if (total > maxBackupResourceTotalBytes) {
            throw const FormatException('resource total exceeds 64 MiB');
          }
          final bytes = await file.readAsBytes();
          final fingerprint = cardFileFingerprint(bytes);
          if (bytes.length != size ||
              (entry.value != null && fingerprint != entry.value)) {
            throw StateError(
                'required resource changed or original fingerprint mismatch: ${entry.key}');
          }
          resources.add(PortableBackupResource(
                  'r${resources.length}',
                  entry.key,
                  size,
                  fingerprint,
                  backupResourceType(entry.key),
                  base64.encode(bytes))
              .toJson());
        }
        final package = jsonEncode({
          'packageVersion': 1,
          'snapshot': snapshot,
          'resources': resources
        });
        if (package.length > maxBackupPackageBytes ||
            utf8.encode(package).length > maxBackupPackageBytes) {
          throw const FormatException('backup package exceeds 128 MiB');
        }
        return package;
      });

  /// Validate in a disposable database before publishing anything to the target.
  /// Format 6 uses the JSON importer's isolation checks and recreates the
  /// local route verification gate in both the probe and the target database.
  Future<Map<_PortableProjectionKey, FixedAgentAuthorization>>
      _validatePortableSnapshot(PortableBackupPackage package) async {
    final snapshot = package.snapshot;
    final probe = AppDatabase.forValidation();
    try {
      await ApiClient.forDatabase(probe)
          ._importAll(checkedBackupJson(snapshot));
      final authorizations =
          <_PortableProjectionKey, FixedAgentAuthorization>{};
      if (!hasScopedBackupContract(snapshot) || package.resources.isEmpty) {
        return authorizations;
      }
      // Strict import independently checked the full state proof and summary
      // prefix proof. Capture only their original live, non-null grants.
      for (final table in _portablePrivateProjections) {
        for (final row in (snapshot[table] as List? ?? const [])
            .cast<Map<String, dynamic>>()) {
          final digest = row['authorization_digest'];
          if (digest == null) continue;
          final key = _portableProjectionKey(table, row);
          final authorization =
              await readFixedAgentAuthorization(probe, key.$2, key.$3, key.$4);
          if (authorization != null &&
              digest == fixedAgentAuthorizationDigest(authorization)) {
            authorizations[key] = authorization;
          }
        }
      }
      return authorizations;
    } finally {
      await probe.close();
    }
  }

  Future<void> importPortableBackup(String text,
          {required String operationId}) =>
      _withDatabaseRestore(_db, () async {
        final package = decodePortableBackup(text);
        if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(operationId)) {
          throw const FormatException('invalid restore operation ID');
        }
        final authorizations = await _validatePortableSnapshot(package);
        await _withCardFileWrite(this, () async {
        final store = await artStore;
        if (store == null) {
          throw StateError('persistent resource storage unavailable');
        }
        var operation = await (_db.select(_db.backupRestoreOperations)
              ..where((t) => t.id.equals(operationId)))
            .getSingleOrNull();
        if (operation != null) {
          _validateBackupRestoreOperation(operation);
          if (operation.fingerprint != package.fingerprint) {
            throw StateError('restore ID belongs to another package');
          }
          if (operation.state == 'committed') {
            for (final resource in jsonDecode(operation.resources) as List) {
              final file = store.fileFor(resource['path'] as String);
              if (!await file.exists() ||
                  await file.length() != resource['size'] ||
                  cardFileFingerprint(await file.readAsBytes()) !=
                      resource['sha256']) {
                throw StateError(
                    'restore already committed but a resource is missing or changed; database was not reapplied');
              }
            }
            return;
          }
          if (operation.state == 'restored_history') {
            throw StateError(
                'foreign restore history cannot be resumed; use a new operation ID');
          }
        }
        final ownership = package.resources
            .map((r) => <String, dynamic>{
                  'id': r.id,
                  'sourcePath': r.path,
                  'path': _restoreResourcePath(operationId, r.id, r.path),
                  'sha256': r.fingerprint,
                  'size': r.size,
                })
            .toList();
        final encodedOwnership = jsonEncode(ownership);
        // Check even the expanded path/provenance projection before creating an
        // operation or publishing resources, so derived-size overflow is safe.
        final snapshotJson = checkedBackupJson(
            _mappedPortableSnapshot(package, ownership, authorizations));
        if (operation == null) {
          for (final resource in ownership) {
            if (await store.fileFor(resource['path'] as String).exists()) {
              throw StateError('unowned restore resource collision');
            }
          }
          await _db.into(_db.backupRestoreOperations).insert(
              BackupRestoreOperationsCompanion.insert(
                  id: operationId,
                  fingerprint: package.fingerprint,
                  state: 'pending',
                  resources: encodedOwnership));
          operation = await (_db.select(_db.backupRestoreOperations)
                ..where((t) => t.id.equals(operationId)))
              .getSingle();
        } else {
          if (operation.resources != encodedOwnership) {
            throw StateError('restore ownership differs from package');
          }
          await (_db.update(_db.backupRestoreOperations)
                ..where((t) => t.id.equals(operationId)))
              .write(const BackupRestoreOperationsCompanion(
                  state: Value('pending')));
        }
        try {
          for (var index = 0; index < package.resources.length; index++) {
            final resource = package.resources[index];
            final path = ownership[index]['path'] as String;
            await store.publish(
                'restore_$operationId', path, resource.decode());
            final published = await store.fileFor(path).readAsBytes();
            if (published.length != resource.size ||
                cardFileFingerprint(published) != resource.fingerprint) {
              throw StateError(
                  'published restore resource failed verification');
            }
          }
          await _importAll(snapshotJson, completingRestoreId: operationId);
        } catch (error) {
          final persisted = await (_db.select(_db.backupRestoreOperations)
                ..where((t) => t.id.equals(operationId)))
              .getSingleOrNull();
          if (persisted?.state == 'committed') {
            throw BackupRestoreCommittedException(operationId, error);
          }
          await _cleanBackupRestoreOperation(operation, store);
          rethrow;
        }
        });
      });

  Future<void> _cleanBackupRestoreOperation(
      BackupRestoreOperation operation, CardArtStore store) async {
    final current = await (_db.select(_db.backupRestoreOperations)
          ..where((t) => t.id.equals(operation.id)))
        .getSingle();
    if (current.state == 'committed' || current.state == 'restored_history') {
      return;
    }
    _validateBackupRestoreOperation(current);
    final references = backupResourceReferences(
        jsonDecode(await _db.transaction(_exportSnapshot))
            as Map<String, dynamic>);
    for (final resource in jsonDecode(current.resources) as List) {
      final path = resource['path'] as String;
      final file = store.fileFor(path);
      if (!references.containsKey(path) &&
          await file.exists() &&
          await file.length() == resource['size'] &&
          cardFileFingerprint(await file.readAsBytes()) == resource['sha256']) {
        await store.deleteRelative(path);
      }
    }
    await store.deleteRelative('staging/restore_${operation.id}.part');
    await (_db.update(_db.backupRestoreOperations)
          ..where((t) => t.id.equals(operation.id)))
        .write(const BackupRestoreOperationsCompanion(state: Value('failed')));
  }

  Future<int> recoverBackupRestoreOperations() => _withCardFileWrite(this, () async {
        final pending = await (_db.select(_db.backupRestoreOperations)
              ..where((t) => t.state.equals('pending')))
            .get();
        if (pending.isEmpty) return 0;
        final store = await artStore;
        if (store == null) {
          throw StateError('persistent resource storage unavailable');
        }
        for (final operation in pending) {
          await _cleanBackupRestoreOperation(operation, store);
        }
        return pending.length;
      });

  Future<void> importBackupFile(String text,
      {required String operationId}) async {
    if (text.length > maxBackupPackageBytes ||
        utf8.encode(text).length > maxBackupPackageBytes) {
      throw const FormatException('backup file exceeds 128 MiB');
    }
    final decoded = jsonDecode(text);
    if (decoded is Map && decoded.containsKey('packageVersion')) {
      await importPortableBackup(text, operationId: operationId);
    } else {
      await importAll(text);
    }
  }
}
