part of '../api.dart';

// A local management context, not a multi-user authentication credential.
// Callers bind it to the actual novel route; every operation rechecks the DB.
final class WorldbookManagementScope {
  final String? novelId;
  const WorldbookManagementScope.global() : novelId = null;
  const WorldbookManagementScope.novel(String id) : novelId = id;
}

class WorldbookManagementScopeException implements Exception {
  const WorldbookManagementScopeException();
  @override
  String toString() => '世界书管理范围无效，请重新打开作品。';
}

enum ManagedWorldbookIssue { malformedEntries, invalidLoadMode }

// Immutable read projection of the existing Worldbooks row. No entries are
// exposed or rewritten, including for malformed rows.
class ManagedWorldbookSummary {
  final String id, name, description, loadMode, deletionToken;
  final String? novelId;
  final int? entryCount;
  final Set<ManagedWorldbookIssue> issues;
  ManagedWorldbookSummary._(Worldbook row, this.entryCount,
      Set<ManagedWorldbookIssue> issues, this.deletionToken)
      : id = row.id,
        name = row.name,
        description = row.description,
        loadMode = row.loadMode,
        novelId = row.novelId,
        issues = Set.unmodifiable(issues);
}

enum ManagedWorldbookDeleteResult {
  deleted,
  alreadyMissing,
  changed,
  protected,
  scopeInvalid,
  unverified,
  // An unexpected transaction/commit failure does not authorize a retry.
  // Only a read may be used to recheck the current object.
  uncertain,
}

String _worldbookDeletionToken(Worldbook row) => sha256
    .convert(utf8.encode(jsonEncode([
      row.id,
      row.novelId,
      row.name,
      row.description,
      row.entries,
      row.loadMode,
      row.recursiveScanning,
      row.createdAt.toUtc().microsecondsSinceEpoch,
    ])))
    .toString();

ManagedWorldbookSummary _managedWorldbookSummary(Worldbook row) {
  final issues = <ManagedWorldbookIssue>{};
  int? count;
  try {
    final entries = jsonDecode(row.entries);
    if (entries is! List || entries.any((e) => e is! Map)) {
      issues.add(ManagedWorldbookIssue.malformedEntries);
    } else {
      count = entries.length;
    }
  } on FormatException {
    issues.add(ManagedWorldbookIssue.malformedEntries);
  }
  if (!const ['auto', 'resident'].contains(row.loadMode)) {
    issues.add(ManagedWorldbookIssue.invalidLoadMode);
  }
  return ManagedWorldbookSummary._(
      row, count, issues, _worldbookDeletionToken(row));
}

extension ApiWorldbookManagement on ApiClient {
  Future<void> _assertWorldbookManagementScope(
      WorldbookManagementScope scope) async {
    final novelId = scope.novelId;
    if (novelId == null) return;
    try {
      await _assertWritingNovel(novelId);
    } on WritingTargetMissing {
      throw const WorldbookManagementScopeException();
    } on FormatException {
      throw const WorldbookManagementScopeException();
    } on TypeError {
      throw const WorldbookManagementScopeException();
    }
  }

  Future<Worldbook?> _managedWorldbookRow(
          WorldbookManagementScope scope, String bookId) =>
      (_db.select(_db.worldbooks)
            ..where((t) =>
                t.id.equals(bookId) &
                (scope.novelId == null
                    ? t.novelId.isNull()
                    : t.novelId.equals(scope.novelId!))))
          .getSingleOrNull();

  Future<List<ManagedWorldbookSummary>> inspectManagedWorldbooks(
          WorldbookManagementScope scope) =>
      _db.transaction(() async {
        await _assertWorldbookManagementScope(scope);
        final rows = await (_db.select(_db.worldbooks)
              ..where((t) => scope.novelId == null
                  ? t.novelId.isNull()
                  : t.novelId.equals(scope.novelId!)))
            .get();
        return List.unmodifiable(rows.map(_managedWorldbookSummary));
      });

  // Missing and out-of-scope IDs both return null without disclosing a title.
  Future<ManagedWorldbookSummary?> getManagedWorldbookSummary({
    required WorldbookManagementScope scope,
    required String bookId,
  }) =>
      _db.transaction(() async {
        await _assertWorldbookManagementScope(scope);
        final row = await _managedWorldbookRow(scope, bookId);
        return row == null ? null : _managedWorldbookSummary(row);
      });

  // New empty book only; the caller cannot supply an ID or content to overwrite.
  Future<String> createManagedWorldbook({
    required WorldbookManagementScope scope,
    required String name,
    String description = '',
    String loadMode = 'auto',
  }) =>
      _db.transaction(() async {
        await _assertWorldbookManagementScope(scope);
        if (name.trim().isEmpty) {
          throw const FormatException('请先填写世界书名称');
        }
        if (!const ['auto', 'resident'].contains(loadMode)) {
          throw const FormatException('世界书加载模式无效');
        }
        return saveWorldbook(
            name: name.trim(),
            description: description,
            loadMode: loadMode,
            novelId: scope.novelId,
            entries: []);
      });

  /// Creates a novel-private generated book and all validated entries in one
  /// transaction. The model never controls the book id, novel scope, or entry
  /// uid; those are supplied by the application boundary.
  Future<String> createManagedWorldbookWithEntries({
    required WorldbookManagementScope scope,
    required String name,
    required List<Map<String, dynamic>> entries,
    String description = '',
    String loadMode = 'auto',
  }) =>
      _db.transaction(() async {
        await _assertWorldbookManagementScope(scope);
        if (scope.novelId == null) {
          throw const WorldbookManagementScopeException();
        }
        if (name.trim().isEmpty ||
            !const ['auto', 'resident'].contains(loadMode) ||
            entries.isEmpty ||
            entries.length > worldbookGenerationMaxEntries) {
          throw const FormatException('世界书名称、加载模式或条目数量无效');
        }
        final frozen = [
          for (final entry in entries) Map<String, dynamic>.from(entry)
        ];
        WorldbookEntryJson.parse(jsonEncode(frozen)).validate();
        await _assertWorldbookOwnerExists(scope.novelId!);
        return saveWorldbook(
          name: name.trim(),
          description: description,
          loadMode: loadMode,
          novelId: scope.novelId,
          entries: frozen,
        );
      });

  Future<ManagedWorldbookDeleteResult> deleteManagedWorldbook({
    required WorldbookManagementScope scope,
    required String bookId,
    required String expectedBookToken,
  }) async {
    try {
      // A result is returned only after this entire transaction has completed.
      return await _db.transaction(() async {
        await _assertWorldbookManagementScope(scope);
        final row = await _managedWorldbookRow(scope, bookId);
        if (row == null) {
          // Existence only: never read another owner's name/content to classify.
          final query = _db.selectOnly(_db.worldbooks)
            ..addColumns([_db.worldbooks.id])
            ..where(_db.worldbooks.id.equals(bookId));
          return await query.getSingleOrNull() == null
              ? ManagedWorldbookDeleteResult.alreadyMissing
              : ManagedWorldbookDeleteResult.scopeInvalid;
        }
        if (_worldbookDeletionToken(row) != expectedBookToken) {
          return ManagedWorldbookDeleteResult.changed;
        }
        if (_managedWorldbookSummary(row).issues.isNotEmpty) {
          return ManagedWorldbookDeleteResult.unverified;
        }
        try {
          await _assertWorldbookUnreferenced(bookId);
        } on _WorldbookReferenced {
          return ManagedWorldbookDeleteResult.protected;
        } on WorldbookSourcePolicyException {
          return ManagedWorldbookDeleteResult.unverified;
        } on FormatException {
          return ManagedWorldbookDeleteResult.unverified;
        } on StateError {
          return ManagedWorldbookDeleteResult.unverified;
        } on TypeError {
          return ManagedWorldbookDeleteResult.unverified;
        }
        final count = await (_db.delete(_db.worldbooks)
              ..where((t) =>
                  t.id.equals(bookId) &
                  (scope.novelId == null
                      ? t.novelId.isNull()
                      : t.novelId.equals(scope.novelId!))))
            .go();
        final remaining = _db.selectOnly(_db.worldbooks)
          ..addColumns([_db.worldbooks.id])
          ..where(_db.worldbooks.id.equals(bookId));
        if (count != 1 || await remaining.getSingleOrNull() != null) {
          // Throw so that triggers/partial statements cannot commit a false
          // success. The outer boundary conservatively reports uncertainty.
          throw StateError('世界书删除结果无法核实');
        }
        return ManagedWorldbookDeleteResult.deleted;
      });
    } on WorldbookManagementScopeException {
      return ManagedWorldbookDeleteResult.scopeInvalid;
    } catch (_) {
      return ManagedWorldbookDeleteResult.uncertain;
    }
  }
}
