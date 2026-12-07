part of '../api.dart';

final _worldbookEntryEpoch = Expando<int>();
int _entryEpoch(AppDatabase db) => _worldbookEntryEpoch[db] ?? 0;

enum WorldbookEntryStatus {
  saved,
  unchanged,
  missing,
  scopeInvalid,
  conflict,
  entryInvalid,
  malformed,
  ambiguous,
  unsupported,
  invalidPatch,
  databaseFailure,
  uncertain,
}

class WorldbookEntryEditException extends StateError {
  final WorldbookEntryStatus status;
  WorldbookEntryEditException(this.status)
      : super('worldbook_entry_${status.name}');
}

WorldbookEntryStatus _jsonStatus(EntryJsonProblem problem) => switch (problem) {
      EntryJsonProblem.malformed => WorldbookEntryStatus.malformed,
      EntryJsonProblem.ambiguous => WorldbookEntryStatus.ambiguous,
      EntryJsonProblem.unsupported => WorldbookEntryStatus.unsupported,
      EntryJsonProblem.invalidPatch => WorldbookEntryStatus.invalidPatch,
    };

String _entryBookToken(Worldbook row) => sha256
    .convert(utf8.encode(jsonEncode([
      'muse-entry-cas-1',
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

class WorldbookEntryHandle {
  final WorldbookEntryDocument _document;
  final int index;
  final String raw;
  WorldbookEntryHandle._(this._document, this.index, this.raw);
}

class WorldbookEntryDocument {
  final AppDatabase _database;
  final Worldbook _row;
  final DateTime? _ownerCreatedAt;
  final int _epoch;
  final WorldbookManagementScope scope;
  final WorldbookEntryJson? _json;
  final WorldbookEntryStatus? issue;
  final Map<String, WorldbookEntryAttempt> _attempts = {};
  WorldbookEntryDocument._(this._database, this._row, this.scope,
      this._ownerCreatedAt, this._json, this.issue)
      : _epoch = _entryEpoch(_database);
  String get bookId => _row.id;
  String get name => _row.name;
  String get description => _row.description;
  String get loadMode => _row.loadMode;
  String get rawEntries => _row.entries;
  String get token => _entryBookToken(_row);
  bool get editable => issue == null;
  int? get entryCount => _json?.length;
  WorldbookEntryHandle entry(int index) {
    if (_json == null || index < 0 || index >= _json.length) {
      throw WorldbookEntryEditException(WorldbookEntryStatus.entryInvalid);
    }
    return WorldbookEntryHandle._(this, index, _json.entryRaw(index));
  }

  Object? value(int index, String field) => _json?.value(index, field);
  bool hasField(int index, String field) =>
      _json?.hasKey(index, field) ?? false;
  String displayTitle(int index) {
    if (_json == null) throw WorldbookEntryEditException(issue!);
    return _json.displayTitle(index);
  }

  String renameField(int index) {
    if (_json == null) throw WorldbookEntryEditException(issue!);
    return _json.renameField(index);
  }

  String fieldFor(int index, List<String> aliases) {
    if (_json == null) throw WorldbookEntryEditException(issue!);
    try {
      return _json.fieldFor(index, aliases);
    } on EntryJsonException catch (e) {
      throw WorldbookEntryEditException(_jsonStatus(e.problem));
    }
  }
}

enum _EntryMutationKind { add, patch, delete }

class WorldbookEntryMutation {
  final _EntryMutationKind _kind;
  final WorldbookEntryHandle? _handle;
  final Map<String, Object?> _fields;
  WorldbookEntryMutation.add(Map<String, Object?> fields)
      : _kind = _EntryMutationKind.add,
        _handle = null,
        _fields = Map.of(fields);
  WorldbookEntryMutation.patch(
      WorldbookEntryHandle handle, Map<String, Object?> changes)
      : _kind = _EntryMutationKind.patch,
        _handle = handle,
        _fields = Map.of(changes);
  WorldbookEntryMutation.delete(WorldbookEntryHandle handle)
      : _kind = _EntryMutationKind.delete,
        _handle = handle,
        _fields = const {};
}

class WorldbookEntryAttempt {
  final WorldbookEntryDocument base;
  final String intentId, _fingerprint;
  final Worldbook _after;
  Future<WorldbookEntryReceipt>? _completion;
  AuthorWorldbookEditBase? _authorBase;
  WorldbookEntryAttempt._(
      this.base, this.intentId, this._fingerprint, this._after);
  String get expectedRawEntries => _after.entries;
  String get expectedToken => _entryBookToken(_after);
}

class WorldbookEntryReceipt {
  final WorldbookEntryStatus status;
  final WorldbookEntryDocument? committed, latest;
  final bool refreshFailed;
  const WorldbookEntryReceipt(this.status,
      {this.committed, this.latest, this.refreshFailed = false});
  bool get succeeded =>
      status == WorldbookEntryStatus.saved ||
      status == WorldbookEntryStatus.unchanged;
}

enum WorldbookEntryReconcileState {
  expectedPresent,
  originalPresent,
  changed,
  missing,
  scopeInvalid,
  databaseFailure
}

class WorldbookEntryReconciliation {
  final WorldbookEntryReconcileState state;
  final WorldbookEntryDocument? current;
  const WorldbookEntryReconciliation(this.state, [this.current]);
}

// A body failure rolls back. Commit/transport failures outside the body remain
// uncertain: they are never interpreted as permission to resend an operation.
class _EntryRollback implements Exception {}

WorldbookEntryDocument _entryDocument(AppDatabase db, Worldbook row,
    WorldbookManagementScope scope, DateTime? owner) {
  WorldbookEntryJson? parsed;
  WorldbookEntryStatus? issue;
  try {
    parsed = WorldbookEntryJson.parse(row.entries);
    parsed.validate();
    if (!const ['auto', 'resident'].contains(row.loadMode)) {
      issue = WorldbookEntryStatus.unsupported;
    }
  } on EntryJsonException catch (e) {
    issue = _jsonStatus(e.problem);
  }
  return WorldbookEntryDocument._(db, row, scope, owner, parsed, issue);
}

extension ApiWorldbookEntryEditing on ApiClient {
  Future<DateTime?> _entryOwner(WorldbookManagementScope scope) async {
    await _assertWorldbookManagementScope(scope);
    if (scope.novelId == null) return null;
    return (await (_db.select(_db.scenarios)
              ..where((t) => t.id.equals(scope.novelId!)))
            .getSingle())
        .createdAt;
  }

  Future<WorldbookEntryStatus> _entryMissingStatus(String id) async {
    final query = _db.selectOnly(_db.worldbooks)
      ..addColumns([_db.worldbooks.id])
      ..where(_db.worldbooks.id.equals(id));
    return await query.getSingleOrNull() == null
        ? WorldbookEntryStatus.missing
        : WorldbookEntryStatus.scopeInvalid;
  }

  Future<WorldbookEntryDocument> inspectManagedWorldbookEntries({
    required WorldbookManagementScope scope,
    required String bookId,
  }) async {
    try {
      return await _db.transaction(() async {
        final owner = await _entryOwner(scope);
        final row = await _managedWorldbookRow(scope, bookId);
        if (row == null) {
          throw WorldbookEntryEditException(await _entryMissingStatus(bookId));
        }
        return _entryDocument(_db, row, scope, owner);
      });
    } on WorldbookEntryEditException {
      rethrow;
    } on WorldbookManagementScopeException {
      throw WorldbookEntryEditException(WorldbookEntryStatus.scopeInvalid);
    } catch (_) {
      throw WorldbookEntryEditException(WorldbookEntryStatus.databaseFailure);
    }
  }

  WorldbookEntryAttempt prepareWorldbookEntryEdit(
      {required WorldbookEntryDocument base,
      required String intentId,
      required WorldbookEntryMutation mutation}) {
    if (!identical(base._database, _db) || base._epoch != _entryEpoch(_db)) {
      throw WorldbookEntryEditException(WorldbookEntryStatus.scopeInvalid);
    }
    if (!base.editable) throw WorldbookEntryEditException(base.issue!);
    if (intentId.trim().isEmpty) {
      throw WorldbookEntryEditException(WorldbookEntryStatus.invalidPatch);
    }
    final handle = mutation._handle;
    if (handle != null &&
        (!identical(handle._document, base) ||
            base._json!.entryRaw(handle.index) != handle.raw)) {
      throw WorldbookEntryEditException(WorldbookEntryStatus.entryInvalid);
    }
    try {
      final fingerprint =
          jsonEncode([mutation._kind.name, handle?.index, mutation._fields]);
      final previous = base._attempts[intentId];
      if (previous != null) {
        if (previous._fingerprint != fingerprint) {
          throw WorldbookEntryEditException(WorldbookEntryStatus.invalidPatch);
        }
        return previous;
      }
      final json = base._json!;
      String after;
      switch (mutation._kind) {
        case _EntryMutationKind.add:
          var uid = newId();
          final ids = {
            for (var i = 0; i < json.length; i++)
              (json.value(i, 'uid') ??
                      json.value(i, 'id') ??
                      json.value(i, 'insertion_order') ??
                      0)
                  .toString()
          };
          while (ids.contains(uid)) {
            uid = newId();
          }
          after = json.append(mutation._fields, uid);
        case _EntryMutationKind.patch:
          after = json.patch(handle!.index, mutation._fields);
        case _EntryMutationKind.delete:
          after = json.delete(handle!.index);
      }
      final attempt = WorldbookEntryAttempt._(
          base, intentId, fingerprint, base._row.copyWith(entries: after));
      base._attempts[intentId] = attempt;
      return attempt;
    } on EntryJsonException catch (e) {
      throw WorldbookEntryEditException(_jsonStatus(e.problem));
    } on WorldbookEntryEditException {
      rethrow;
    } catch (_) {
      throw WorldbookEntryEditException(WorldbookEntryStatus.invalidPatch);
    }
  }

  Future<WorldbookEntryReceipt> commitWorldbookEntryEdit(
      WorldbookEntryAttempt attempt) {
    if (!identical(attempt.base._database, _db)) {
      return Future.value(
          const WorldbookEntryReceipt(WorldbookEntryStatus.scopeInvalid));
    }
    return attempt._completion ??= _commitEntryAttempt(attempt);
  }

  Future<WorldbookEntryReceipt> _commitEntryAttempt(
      WorldbookEntryAttempt attempt) async {
    final base = attempt.base;
    if (!identical(base._database, _db) || base._epoch != _entryEpoch(_db)) {
      return const WorldbookEntryReceipt(WorldbookEntryStatus.scopeInvalid);
    }
    WorldbookEntryDocument committed;
    try {
      committed = await _db.transaction(() async {
        try {
          if (attempt._authorBase != null) {
            await _assertAuthorWorldbookEditBase(attempt._authorBase!);
          }
          if (base._epoch != _entryEpoch(_db)) {
            throw WorldbookEntryEditException(
                WorldbookEntryStatus.scopeInvalid);
          }
          final owner = await _entryOwner(base.scope);
          if (owner != base._ownerCreatedAt) {
            throw WorldbookEntryEditException(
                WorldbookEntryStatus.scopeInvalid);
          }
          final row = await _managedWorldbookRow(base.scope, base.bookId);
          if (row == null) {
            throw WorldbookEntryEditException(
                await _entryMissingStatus(base.bookId));
          }
          if (_entryBookToken(row) != base.token) {
            throw WorldbookEntryEditException(WorldbookEntryStatus.conflict);
          }
          if (attempt.expectedToken != _entryBookToken(row)) {
            final count = await (_db.update(_db.worldbooks)
                  ..where((t) =>
                      t.id.equals(row.id) &
                      (row.novelId == null
                          ? t.novelId.isNull()
                          : t.novelId.equals(row.novelId!)) &
                      t.name.equals(row.name) &
                      t.description.equals(row.description) &
                      t.entries.equals(row.entries) &
                      t.loadMode.equals(row.loadMode) &
                      (row.recursiveScanning == null
                          ? t.recursiveScanning.isNull()
                          : t.recursiveScanning
                              .equals(row.recursiveScanning!)) &
                      t.createdAt.equals(row.createdAt)))
                .write(WorldbooksCompanion(
                    entries: Value(attempt.expectedRawEntries),
                    name: Value(attempt._after.name),
                    description: Value(attempt._after.description),
                    loadMode: Value(attempt._after.loadMode)));
            if (count != 1) throw _EntryRollback();
          }
          final verified = await _managedWorldbookRow(base.scope, base.bookId);
          if (verified == null ||
              _entryBookToken(verified) != attempt.expectedToken) {
            throw _EntryRollback();
          }
          return _entryDocument(_db, verified, base.scope, owner);
        } on WorldbookEntryEditException {
          rethrow;
        } on WorldbookManagementScopeException {
          rethrow;
        } catch (_) {
          throw _EntryRollback();
        }
      });
    } on WorldbookEntryEditException catch (e) {
      return WorldbookEntryReceipt(e.status);
    } on WorldbookManagementScopeException {
      return const WorldbookEntryReceipt(WorldbookEntryStatus.scopeInvalid);
    } on _EntryRollback {
      return const WorldbookEntryReceipt(WorldbookEntryStatus.databaseFailure);
    } catch (_) {
      return const WorldbookEntryReceipt(WorldbookEntryStatus.uncertain);
    }
    final status = base.token == attempt.expectedToken
        ? WorldbookEntryStatus.unchanged
        : WorldbookEntryStatus.saved;
    try {
      final latest = await inspectManagedWorldbookEntries(
          scope: base.scope, bookId: base.bookId);
      return WorldbookEntryReceipt(status,
          committed: committed, latest: latest);
    } catch (_) {
      return WorldbookEntryReceipt(status,
          committed: committed, refreshFailed: true);
    }
  }

  // Compatibility adapter for callers that loaded a real base. It does not
  // serialize old objects: same-index field deltas preserve their raw spans.
  // Arbitrary reshape/reorder/removal of fields is intentionally unsupported.
  Future<String> _saveExistingWorldbook(
      {required WorldbookEntryDocument base,
      required String id,
      required String? novelId,
      required String name,
      required String description,
      required List<Map<String, dynamic>>? entries,
      required String loadMode}) async {
    if (id != base.bookId ||
        novelId != base.scope.novelId ||
        !identical(base._database, _db)) {
      throw WorldbookEntryEditException(WorldbookEntryStatus.scopeInvalid);
    }
    if (entries == null) {
      throw WorldbookEntryEditException(WorldbookEntryStatus.invalidPatch);
    }
    if (!base.editable) throw WorldbookEntryEditException(base.issue!);
    if (!const ['auto', 'resident'].contains(loadMode)) {
      throw WorldbookEntryEditException(WorldbookEntryStatus.invalidPatch);
    }
    try {
      var raw = base.rawEntries;
      final original = base._json!;
      if (original.length == 0) {
        final encoded = jsonEncode(entries);
        WorldbookEntryJson.parse(encoded).validate();
        // Only new objects are encoded; retain whitespace around the old [].
        final open = raw.indexOf('[');
        raw = raw.replaceRange(
            open + 1, open + 1, encoded.substring(1, encoded.length - 1));
      } else if (entries.isEmpty) {
        for (var i = original.length - 1; i >= 0; i--) {
          raw = WorldbookEntryJson.parse(raw).delete(i);
        }
      } else if (entries.length == original.length) {
        for (var i = 0; i < entries.length; i++) {
          final old = jsonDecode(original.entryRaw(i)) as Map<String, dynamic>;
          final next = entries[i];
          if (old.keys.any((k) => !next.containsKey(k))) {
            throw WorldbookEntryEditException(WorldbookEntryStatus.unsupported);
          }
          final delta = <String, Object?>{};
          for (final field in next.entries) {
            if (jsonEncode(old[field.key]) == jsonEncode(field.value) &&
                old.containsKey(field.key)) {
              continue;
            }
            if (!WorldbookEntryJson.writable.contains(field.key)) {
              throw WorldbookEntryEditException(
                  WorldbookEntryStatus.unsupported);
            }
            delta[field.key] = field.value;
          }
          raw = WorldbookEntryJson.parse(raw).patch(i, delta);
        }
      } else {
        throw WorldbookEntryEditException(WorldbookEntryStatus.unsupported);
      }
      final attempt = WorldbookEntryAttempt._(
          base,
          newId(),
          'legacy-checked',
          base._row.copyWith(
              entries: raw,
              name: name,
              description: description,
              loadMode: loadMode));
      final result = await commitWorldbookEntryEdit(attempt);
      if (!result.succeeded) throw WorldbookEntryEditException(result.status);
      return id;
    } on EntryJsonException catch (e) {
      throw WorldbookEntryEditException(_jsonStatus(e.problem));
    } on WorldbookEntryEditException {
      rethrow;
    } catch (_) {
      // In particular, legacy Dart Maps may not represent an unknown numeric
      // literal exactly. Refuse the adapter instead of encoding old values.
      throw WorldbookEntryEditException(WorldbookEntryStatus.unsupported);
    }
  }

  Future<WorldbookEntryReconciliation> reconcileWorldbookEntryEdit(
      WorldbookEntryAttempt attempt) async {
    if (!identical(attempt.base._database, _db) ||
        attempt.base._epoch != _entryEpoch(_db)) {
      return const WorldbookEntryReconciliation(
          WorldbookEntryReconcileState.scopeInvalid);
    }
    try {
      if (attempt._authorBase != null) {
        await _assertAuthorWorldbookEditBase(attempt._authorBase!);
      }
      final current = await inspectManagedWorldbookEntries(
          scope: attempt.base.scope, bookId: attempt.base.bookId);
      if (current._ownerCreatedAt != attempt.base._ownerCreatedAt) {
        return const WorldbookEntryReconciliation(
            WorldbookEntryReconcileState.scopeInvalid);
      }
      final state = current.token == attempt.expectedToken
          ? WorldbookEntryReconcileState.expectedPresent
          : current.token == attempt.base.token
              ? WorldbookEntryReconcileState.originalPresent
              : WorldbookEntryReconcileState.changed;
      return WorldbookEntryReconciliation(state, current);
    } on WorldbookEntryEditException catch (e) {
      return WorldbookEntryReconciliation(switch (e.status) {
        WorldbookEntryStatus.missing => WorldbookEntryReconcileState.missing,
        WorldbookEntryStatus.scopeInvalid =>
          WorldbookEntryReconcileState.scopeInvalid,
        _ => WorldbookEntryReconcileState.databaseFailure,
      });
    }
  }
}
