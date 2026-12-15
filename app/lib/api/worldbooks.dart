// ApiClient 独立世界书库领域：库书 CRUD / 酒馆 lorebook 导入。
part of '../api.dart';

// Keeps the legacy StateError contract while allowing the management boundary to
// distinguish a confirmed reference from an unverifiable reference structure.
class _WorldbookReferenced extends StateError {
  _WorldbookReferenced(List<String> refs) : super('世界书仍被引用：${refs.join('、')}');
}

/// Import files are deliberately smaller than card/backup files. This limit is
/// independent of the W2 snapshot limit and bounds both memory and parse time
/// before the confirmation boundary.
const maxWorldbookImportBytes = 8 * 1024 * 1024;

enum WorldbookImportProblem {
  tooLarge,
  malformed,
  rootNotObject,
  unknownTopLevelField,
  missingName,
  invalidEntries,
  invalidEntry,
  duplicateAlias,
  unsupportedField,
  invalidField,
  duplicateIdentity,
}

class WorldbookImportException implements Exception {
  final WorldbookImportProblem problem;
  final String? location;
  const WorldbookImportException(this.problem, {this.location});
  @override
  String toString() => 'worldbook_import_${problem.name}'
      '${location == null ? '' : ' @ $location'}';
}

class WorldbookImportPreview {
  final String fileName;
  final int byteLength;
  final String name;
  final List<Map<String, dynamic>> entries;
  final bool? recursiveScanning;

  /// Source rules that were kept without effect or mapped to the nearest
  /// Muse behavior. Shown before the user confirms the import.
  final List<String> warnings;
  const WorldbookImportPreview({
    required this.fileName,
    required this.byteLength,
    required this.name,
    required this.entries,
    required this.recursiveScanning,
    this.warnings = const [],
  });
  int get entryCount => entries.length;
}

const _worldbookTopLevelFields = {'name', 'entries', 'recursive_scanning'};
const _worldbookAliasGroups = [
  ['keys', 'key'],
  ['secondary_keys', 'keysecondary'],
  ['selectiveLogic', 'selective_logic'],
  ['order', 'insertion_order'],
];
const _worldbookKnownEntryFields = {
  'comment',
  'title',
  'name',
  'content',
  'keys',
  'key',
  'secondary_keys',
  'keysecondary',
  'selective',
  'selectiveLogic',
  'selective_logic',
  'enabled',
  'constant',
  'probability',
  'scan_depth',
  'sticky',
  'cooldown',
  'delay',
  'order',
  'insertion_order',
  'group',
  'groupOverride',
  'groupWeight',
  'ignoreBudget',
  'position',
  'match_mode',
  'uid',
  'id',
  // These are recognized external controls with no equivalent Muse behavior.
  'recursive',
  'preventRecursion',
  'excludeRecursion',
};

bool _finiteNum(Object? value) => value is num && value.isFinite;

void _importInvalid(WorldbookImportProblem problem, String location) {
  throw WorldbookImportException(problem, location: location);
}

List<String> _importAliases(Object? value, String location) {
  final List<String> result;
  if (value is String) {
    result = [value];
  } else if (value is List && value.every((item) => item is String)) {
    result = value.cast<String>();
  } else {
    _importInvalid(WorldbookImportProblem.invalidField, location);
    return const [];
  }
  if (result.any((item) => item.trim().isEmpty) ||
      result.toSet().length != result.length) {
    _importInvalid(WorldbookImportProblem.duplicateAlias, location);
  }
  return result;
}

void _validateImportedEntry(Map<String, dynamic> entry, int index,
    Set<String> identities, Set<String> aliases) {
  final prefix = 'entries[$index]';
  if (entry.containsKey('uid') && entry.containsKey('id')) {
    _importInvalid(WorldbookImportProblem.duplicateAlias, '$prefix.uid/id');
  }
  for (final group in _worldbookAliasGroups) {
    final present = group.where(entry.containsKey).toList();
    if (present.length > 1) {
      _importInvalid(
          WorldbookImportProblem.duplicateAlias, '$prefix.${group.join('/')}');
    }
  }
  for (final key in entry.keys) {
    if (!_worldbookKnownEntryFields.contains(key)) continue;
    final value = entry[key];
    final location = '$prefix.$key';
    if (const {'recursive', 'preventRecursion', 'excludeRecursion'}
        .contains(key)) {
      _importInvalid(WorldbookImportProblem.unsupportedField, location);
    }
    if (value == null) continue;
    if (const {'comment', 'name', 'content', 'match_mode'}.contains(key)) {
      if (value is! String ||
          (key == 'match_mode' && value != '' && value != 'regex')) {
        _importInvalid(WorldbookImportProblem.invalidField, location);
      }
    } else if (key == 'title') {
      // Third-party title extensions are retained verbatim, including legacy
      // non-string values. They are not selected as a display title unless
      // their value is a non-blank string.
    } else if (const {'keys', 'key', 'secondary_keys', 'keysecondary'}
        .contains(key)) {
      final values = _importAliases(value, location);
      for (final alias in values) {
        if (!aliases.add(alias)) {
          _importInvalid(WorldbookImportProblem.duplicateAlias, location);
        }
      }
    } else if (const {
      'selective',
      'constant',
      'enabled',
      'ignoreBudget',
      'groupOverride'
    }.contains(key)) {
      if (value is! bool) {
        _importInvalid(WorldbookImportProblem.invalidField, location);
      }
    } else if (const {'selectiveLogic', 'selective_logic'}.contains(key)) {
      if (value is! int || value < 0 || value > 3) {
        _importInvalid(WorldbookImportProblem.invalidField, location);
      }
    } else if (const {'probability'}.contains(key)) {
      if (!_finiteNum(value) || value < 0 || value > 100) {
        _importInvalid(WorldbookImportProblem.invalidField, location);
      }
    } else if (const {'scan_depth', 'sticky', 'cooldown', 'delay'}
        .contains(key)) {
      if (!_finiteNum(value) || value < 0 || value != value.round()) {
        _importInvalid(WorldbookImportProblem.invalidField, location);
      }
    } else if (const {'order', 'insertion_order'}.contains(key)) {
      if (!_finiteNum(value) || value != value.round()) {
        _importInvalid(WorldbookImportProblem.invalidField, location);
      }
    } else if (key == 'group') {
      if (!(value is String ||
          value is bool ||
          (_finiteNum(value) && value > 0))) {
        _importInvalid(WorldbookImportProblem.invalidField, location);
      }
    } else if (key == 'groupWeight') {
      if (!_finiteNum(value) || value <= 0) {
        _importInvalid(WorldbookImportProblem.invalidField, location);
      }
    } else if (key == 'position') {
      if (value is! String ||
          !const {'before_char', 'after_char', 'in_chat'}.contains(value)) {
        _importInvalid(WorldbookImportProblem.invalidField, location);
      }
    } else if (key == 'uid' || key == 'id') {
      if (!(value is String || _finiteNum(value)) ||
          (value is String && value.trim().isEmpty)) {
        _importInvalid(WorldbookImportProblem.invalidField, location);
      }
      final identity = '${value.runtimeType}:$value';
      if (!identities.add(identity)) {
        _importInvalid(WorldbookImportProblem.duplicateIdentity, location);
      }
    }
  }
}

WorldbookImportPreview parseWorldbookImportFile(
    List<int> bytes, String fileName) {
  if (bytes.length > maxWorldbookImportBytes) {
    throw const WorldbookImportException(WorldbookImportProblem.tooLarge);
  }
  final Object? decoded;
  try {
    decoded = WorldbookEntryJson.decodeStrict(utf8.decode(bytes));
  } on EntryJsonException {
    throw const WorldbookImportException(WorldbookImportProblem.malformed);
  } on FormatException {
    throw const WorldbookImportException(WorldbookImportProblem.malformed);
  }
  if (decoded is! Map<String, dynamic>) {
    throw const WorldbookImportException(WorldbookImportProblem.rootNotObject);
  }
  if (decoded['entries'] is Map) {
    return _parseSillyTavernWorld(decoded, bytes.length, fileName);
  }
  final unknown =
      decoded.keys.where((key) => !_worldbookTopLevelFields.contains(key));
  if (unknown.isNotEmpty) {
    throw WorldbookImportException(WorldbookImportProblem.unknownTopLevelField,
        location: unknown.first);
  }
  final name = decoded['name'];
  if (name is! String || name.trim().isEmpty) {
    throw const WorldbookImportException(WorldbookImportProblem.missingName);
  }
  final rawEntries = decoded['entries'];
  if (rawEntries is! List) {
    throw const WorldbookImportException(WorldbookImportProblem.invalidEntries);
  }
  final recursive = decoded['recursive_scanning'];
  if (recursive != null && recursive is! bool) {
    throw const WorldbookImportException(WorldbookImportProblem.invalidField,
        location: 'recursive_scanning');
  }
  return _validatedWorldbookImport(
      fileName: fileName,
      byteLength: bytes.length,
      name: name.trim(),
      rawEntries: rawEntries,
      recursiveScanning: recursive as bool?);
}

WorldbookImportPreview _validatedWorldbookImport({
  required String fileName,
  required int byteLength,
  required String name,
  required List<Object?> rawEntries,
  required bool? recursiveScanning,
  List<String> warnings = const [],
}) {
  final entries = <Map<String, dynamic>>[];
  final identities = <String>{};
  for (var index = 0; index < rawEntries.length; index++) {
    final raw = rawEntries[index];
    if (raw is! Map) {
      _importInvalid(WorldbookImportProblem.invalidEntry, 'entries[$index]');
    }
    final entry = Map<String, dynamic>.from(raw as Map);
    _validateImportedEntry(entry, index, identities, <String>{});
    if (!entry.containsKey('uid') && !entry.containsKey('id')) {
      entry['uid'] = newId();
    }
    entries.add(entry);
  }
  return WorldbookImportPreview(
      fileName: fileName,
      byteLength: byteLength,
      name: name,
      entries: List.unmodifiable([
        for (final entry in entries)
          Map<String, dynamic>.unmodifiable({
            for (final item in entry.entries)
              item.key: _freezeImportedJson(item.value),
          }),
      ]),
      recursiveScanning: recursiveScanning,
      warnings: List.unmodifiable(warnings));
}

// SillyTavern world files (its `worlds/*.json`) differ from Muse's import
// shape: entries are an object keyed by uid, the name comes from the file
// name, `position` is a number and `disable` replaces `enabled`. They are
// converted here and then validated like any other import. Rules Muse cannot
// apply are kept in the entry without effect and reported as warnings, rather
// than rejecting the whole file.
const _sillyTavernWorldTopLevelFields = {'name', 'entries', 'originalData'};

/// SillyTavern-only entry rules Muse keeps but does not apply, with the label
/// used in warnings. A rule counts as used when its value is truthy.
const _sillyTavernInactiveRules = {
  'delayUntilRecursion': '仅在递归时触发',
  'vectorized': '向量匹配',
  'caseSensitive': '区分大小写',
  'matchWholeWords': '整词匹配',
};

WorldbookImportPreview _parseSillyTavernWorld(
    Map<String, dynamic> decoded, int byteLength, String fileName) {
  final unknown = decoded.keys
      .where((key) => !_sillyTavernWorldTopLevelFields.contains(key));
  if (unknown.isNotEmpty) {
    throw WorldbookImportException(WorldbookImportProblem.unknownTopLevelField,
        location: unknown.first);
  }
  final declared = decoded['name'];
  final String name;
  if (declared is String && declared.trim().isNotEmpty) {
    name = declared.trim();
  } else if (declared == null) {
    final base = fileName.split(RegExp(r'[/\\]')).last;
    final dot = base.lastIndexOf('.');
    name = (dot > 0 ? base.substring(0, dot) : base).trim();
  } else {
    name = '';
  }
  if (name.isEmpty) {
    throw const WorldbookImportException(WorldbookImportProblem.missingName);
  }

  // SillyTavern shows entries by displayIndex; entries without one keep file
  // order after those that have one.
  final items = (decoded['entries'] as Map).values.toList();
  num? displayIndex(int index) {
    final item = items[index];
    final value = item is Map ? item['displayIndex'] : null;
    return value is num && value.isFinite ? value : null;
  }

  final order = List<int>.generate(items.length, (index) => index)
    ..sort((a, b) {
      final left = displayIndex(a);
      final right = displayIndex(b);
      if (left != null && right != null && left != right) {
        return left.compareTo(right);
      }
      if ((left == null) != (right == null)) return left == null ? 1 : -1;
      return a.compareTo(b);
    });

  final counts = <String, int>{};
  final converted = <Object?>[];
  for (var index = 0; index < order.length; index++) {
    final item = items[order[index]];
    converted.add(item is Map
        ? _fromSillyTavernEntry(Map<String, dynamic>.from(item),
            'entries[$index]', (warning) => counts.update(warning, (n) => n + 1,
                ifAbsent: () => 1))
        : item);
  }
  return _validatedWorldbookImport(
      fileName: fileName,
      byteLength: byteLength,
      name: name,
      rawEntries: converted,
      recursiveScanning: null,
      warnings: [
        for (final item in counts.entries) '${item.value} 个条目${item.key}',
      ]);
}

Map<String, dynamic> _fromSillyTavernEntry(Map<String, dynamic> entry,
    String location, void Function(String warning) warn) {
  void rename(String from, String to) {
    if (entry.containsKey(from) && !entry.containsKey(to)) {
      entry[to] = entry.remove(from);
    }
  }

  rename('key', 'keys');
  rename('keysecondary', 'secondary_keys');
  rename('scanDepth', 'scan_depth');

  // Original SillyTavern values whose meaning changes here are kept under
  // `extensions`, the same place SillyTavern puts them in a card's book.
  final existing = entry['extensions'];
  final extensions = existing is Map
      ? Map<String, dynamic>.from(existing)
      : <String, dynamic>{};

  if (entry.containsKey('disable') && !entry.containsKey('enabled')) {
    final disable = entry.remove('disable');
    if (disable is! bool) {
      _importInvalid(WorldbookImportProblem.invalidField, '$location.disable');
    }
    entry['enabled'] = !(disable as bool);
  }

  // SillyTavern ignores probability unless useProbability is on.
  final probability = entry['probability'];
  if (entry['useProbability'] == false && probability is num &&
      probability != 100) {
    extensions['probability'] = probability;
    entry['probability'] = 100;
  }

  final position = entry['position'];
  if (position is num) {
    extensions['position'] = position;
    switch (position) {
      case 0:
        entry['position'] = 'before_char';
      case 1:
        entry['position'] = 'after_char';
      case 4:
        entry['position'] = 'in_chat';
      case 2 || 3:
        entry['position'] = 'in_chat';
        warn('插入在作者注里，Muse 没有作者注位置，已改为按深度插入对话中。');
      case 5 || 6:
        entry['position'] = 'after_char';
        warn('插入在示例消息前后，已改为放在角色设定之后。');
      case 7:
        entry['position'] = 'after_char';
        entry['enabled'] = false;
        warn('只能通过 outlet 宏使用，Muse 不支持，已停用。');
      default:
        entry['position'] = 'after_char';
        warn('使用了未知的插入位置，已改为放在角色设定之后。');
    }
  }

  for (final (key, extension, label) in const [
    ('preventRecursion', 'prevent_recursion', '不再触发递归'),
    ('excludeRecursion', 'exclude_recursion', '不被递归触发'),
  ]) {
    if (!entry.containsKey(key)) continue;
    final value = entry.remove(key);
    if (value == true) {
      extensions[extension] = true;
      warn('使用了「$label」，Muse 暂不支持，已保留但不生效。');
    } else if (value != false && value != null) {
      _importInvalid(WorldbookImportProblem.invalidField, '$location.$key');
    }
  }

  for (final rule in _sillyTavernInactiveRules.entries) {
    final value = entry[rule.key];
    if (value == true || (value is num && value > 0)) {
      warn('使用了「${rule.value}」，Muse 暂不支持，已保留但不生效。');
    }
  }
  final filter = entry['characterFilter'];
  if (filter is Map &&
      ((filter['names'] is List && (filter['names'] as List).isNotEmpty) ||
          (filter['tags'] is List && (filter['tags'] as List).isNotEmpty))) {
    warn('只对指定角色生效，Muse 暂不支持，已保留但对所有角色生效。');
  }

  if (extensions.isNotEmpty) entry['extensions'] = extensions;
  return entry;
}

Object? _freezeImportedJson(Object? value) => switch (value) {
      Map map => Map.unmodifiable({
          for (final entry in map.entries)
            entry.key.toString(): _freezeImportedJson(entry.value)
        }),
      List list => List.unmodifiable(list.map(_freezeImportedJson)),
      _ => value,
    };

extension ApiWorldbooks on ApiClient {
  Future<void> _assertWorldbookOwnerExists(String id) async {
    final row = await (_db.select(_db.scenarios)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (row == null) throw StateError('世界书所属作品不存在');
  }

  /// Copy a global book into a work without changing or linking the source.
  Future<String> copyGlobalWorldbookToNovel({
    required String novelId,
    required String sourceId,
  }) =>
      _db.transaction(() async {
        await _assertWritingNovel(novelId);
        final source = await (_db.select(_db.worldbooks)
              ..where((t) => t.id.equals(sourceId) & t.novelId.isNull()))
            .getSingleOrNull();
        if (source == null) throw StateError('全局世界书不存在');
        if (source.loadMode != 'auto' && source.loadMode != 'resident') {
          throw const FormatException('世界书加载模式损坏');
        }
        final entries = jsonDecode(source.entries);
        if (entries is! List || entries.any((e) => e is! Map)) {
          throw const FormatException('世界书条目损坏');
        }
        final id = newId();
        await _db.into(_db.worldbooks).insert(WorldbooksCompanion.insert(
              id: id,
              name: source.name,
              description: Value(source.description),
              entries: Value(source.entries),
              loadMode: Value(source.loadMode),
              recursiveScanning: Value(source.recursiveScanning),
              novelId: Value(novelId),
            ));
        return id;
      });

  Future<Worldbook> _novelWorldbook(String novelId, String bookId) async {
    await _assertWritingNovel(novelId);
    final book = await (_db.select(_db.worldbooks)
          ..where((t) => t.id.equals(bookId) & t.novelId.equals(novelId)))
        .getSingleOrNull();
    if (book == null) throw StateError('世界书不存在或不属于当前作品');
    return book;
  }

  Future<Map<String, dynamic>> getNovelWorldbook(
          {required String novelId, required String bookId}) =>
      _db.transaction(() async {
        final book = await _novelWorldbook(novelId, bookId);
        final entries = jsonDecode(book.entries);
        if (entries is! List || entries.any((e) => e is! Map)) {
          throw const FormatException('世界书条目损坏');
        }
        return {
          'id': book.id,
          'name': book.name,
          'description': book.description,
          'entries': entries,
          'load_mode': book.loadMode,
          'recursive_scanning': book.recursiveScanning,
        };
      });

  Future<void> updateNovelWorldbook(
      {required String novelId,
      required String bookId,
      required String name,
      required String description,
      required List<Map<String, dynamic>> entries,
      required String loadMode,
      WorldbookEntryDocument? expectedBase}) async {
    await saveWorldbook(
        id: bookId,
        name: name,
        description: description,
        entries: entries,
        loadMode: loadMode,
        novelId: novelId,
        expectedBase: expectedBase);
  }

  Future<void> deleteNovelWorldbook(
          {required String novelId, required String bookId}) =>
      _db.transaction(() async {
        await _novelWorldbook(novelId, bookId);
        await _deleteWorldbookChecked(bookId);
      });

  /// 列出所有独立世界书。
  Future<List<Map<String, dynamic>>> listWorldbooks(
      {String? novelId, bool includePrivate = true}) async {
    final query = _db.select(_db.worldbooks);
    if (novelId != null) {
      query.where((t) => t.novelId.equals(novelId) | t.novelId.isNull());
    } else if (!includePrivate) {
      query.where((t) => t.novelId.isNull());
    }
    final rows = await query.get();
    return rows
        .map((r) => {
              'id': r.id,
              'name': r.name,
              'description': r.description,
              'load_mode': r.loadMode,
              'recursive_scanning': r.recursiveScanning,
              'entry_count': (jsonDecode(r.entries) as List?)?.length ?? 0,
            })
        .toList();
  }

  /// 获取某世界书完整内容（entries）。
  Future<List<Map<String, dynamic>>> getWorldbook(String id) async {
    final row = await (_db.select(_db.worldbooks)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (row == null) return [];
    return decodeList(row.entries);
  }

  /// 获取某世界书的元信息（含 load_mode）。
  Future<Map<String, dynamic>?> getWorldbookMeta(String id) async {
    final row = await (_db.select(_db.worldbooks)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (row == null) return null;
    return {
      'id': row.id,
      'name': row.name,
      'description': row.description,
      'load_mode': row.loadMode,
      'recursive_scanning': row.recursiveScanning,
      'novel_id': row.novelId,
      'entry_count': (jsonDecode(row.entries) as List?)?.length ?? 0,
    };
  }

  /// Parses and imports the formal Muse Native Worldbook JSON subset.
  ///
  /// The legacy array-root adapter is intentionally no longer used by this
  /// formal entry point: validation completes before the single insert
  /// transaction, and invalid entries can never become empty placeholders.
  Future<String> importWorldbookFile(List<int> bytes, String fileName) async {
    final preview = parseWorldbookImportFile(bytes, fileName);
    return saveWorldbook(
        name: preview.name,
        entries: preview.entries,
        recursiveScanning: preview.recursiveScanning == null
            ? null
            : (preview.recursiveScanning! ? 1 : 0));
  }

  Future<WorldbookImportPreview> previewWorldbookImportFile(
          List<int> bytes, String fileName) async =>
      parseWorldbookImportFile(bytes, fileName);

  Future<String> confirmWorldbookImport(WorldbookImportPreview preview) async {
    // Preview owns the complete validated object graph. Reuse the existing
    // save boundary so duplicate names receive a new independent ID and no
    // existing source is overwritten or mounted.
    return saveWorldbook(
        name: preview.name,
        entries: preview.entries,
        recursiveScanning: preview.recursiveScanning == null
            ? null
            : (preview.recursiveScanning! ? 1 : 0));
  }

  /// 保存世界书（新建或更新）。返回 id。
  /// loadMode: 'auto'（按需扫描）| 'resident'（整本常驻，对齐 denova lore load_mode）。
  Future<String> saveWorldbook(
      {String? id,
      required String name,
      String description = '',
      List<Map<String, dynamic>>? entries,
      String loadMode = 'auto',
      int? recursiveScanning,
      String? novelId,
      WorldbookEntryDocument? expectedBase}) async {
    if (id != null) {
      if (expectedBase == null) {
        throw WorldbookEntryEditException(WorldbookEntryStatus.unsupported);
      }
      return _saveExistingWorldbook(
          base: expectedBase,
          id: id,
          novelId: novelId,
          name: name,
          description: description,
          entries: entries,
          loadMode: loadMode);
    }
    return _db.transaction(() async {
      final wid = id ?? newId();
      final data = jsonEncode(entries ?? []);
      if (novelId != null) await _assertWorldbookOwnerExists(novelId);
      await _db.into(_db.worldbooks).insert(
            WorldbooksCompanion.insert(
              id: wid,
              name: name,
              description: Value(description),
              entries: Value(data),
              loadMode: Value(loadMode),
              recursiveScanning: recursiveScanning == null
                  ? const Value.absent()
                  : Value(recursiveScanning),
              novelId: novelId != null ? Value(novelId) : const Value.absent(),
            ),
          );
      return wid;
    });
  }

  /// 删除世界书。
  Future<void> deleteWorldbook(String id) => _db.transaction(() async {
        final book = await (_db.select(_db.worldbooks)
              ..where((t) => t.id.equals(id)))
            .getSingleOrNull();
        if (book?.novelId != null) throw StateError('请使用作品世界书删除入口');
        await _deleteWorldbookChecked(id);
      });

  Future<void> _deleteWorldbookChecked(String id) async {
    await _assertWorldbookUnreferenced(id);
    await (_db.delete(_db.worldbooks)..where((t) => t.id.equals(id))).go();
  }

  Future<void> _assertWorldbookUnreferenced(String id,
      {Set<String> deletingSessions = const {},
      Set<String> deletingCards = const {},
      Set<String> deletingAgents = const {}}) async {
    final refs = <String>[];
    for (final revision in await _db.select(_db.cardRevisions).get()) {
      if (revision.characterBookWorldbookId == id) {
        refs.add('角色修订 ${revision.id}');
      }
    }
    dynamic decode(String raw, String label) {
      try {
        return jsonDecode(raw);
      } catch (_) {
        throw FormatException('无法核实$label，已阻止删除');
      }
    }

    List<String> ids(dynamic raw, String label) {
      if (raw is! List || raw.any((e) => e is! String || e.trim().isEmpty)) {
        throw FormatException('无法核实$label，已阻止删除');
      }
      return raw.cast<String>();
    }

    // Same recursive key recognition and null ID-list semantics as W2's
    // _collectExternalReferences. Kept here because W2's parser is private and
    // its generation protocol must remain unchanged.
    void external(Object? value, String label, Set<String> found) {
      if (value is Map) {
        for (final entry in value.entries) {
          if (entry.key == 'worldbook_id') {
            if (entry.value is! String ||
                (entry.value as String).trim().isEmpty) {
              throw FormatException('无法核实$label，已阻止删除');
            }
            found.add(entry.value as String);
          } else if (entry.key == 'worldbook_ids' && entry.value != null) {
            found.addAll(ids(entry.value, label));
          }
          external(entry.value, label, found);
        }
      } else if (value is List) {
        for (final item in value) {
          external(item, label, found);
        }
      }
    }

    void checkEmbedded(Object? entries, String label, {bool internal = false}) {
      if (entries is! List || entries.any((e) => e is! Map)) {
        throw FormatException('无法核实$label，已阻止删除');
      }
      final found = <String>{};
      external(entries, label, found);
      if (found.contains(id) && !internal) refs.add(label);
    }

    void checkCard(String raw, String label, {bool internal = false}) {
      final data = decode(raw, label);
      if (data is! Map<String, dynamic>) {
        throw FormatException('无法核实$label，已阻止删除');
      }
      if (data.containsKey('worldbook_ids') &&
          ids(data['worldbook_ids'], label).contains(id) &&
          !internal) {
        refs.add(label);
      }
      final inner = data['character_book'];
      if (inner != null) {
        if (inner is! Map) {
          throw FormatException('无法核实$label，已阻止删除');
        }
        checkEmbedded(inner['entries'] ?? [], label, internal: internal);
      }
    }

    for (final card in await _db.select(_db.characterCards).get()) {
      checkCard(card.data, '角色 ${card.id}',
          internal: deletingCards.contains(card.id));
    }
    for (final session in await _db.select(_db.conversations).get()) {
      final policy = WorldbookSourcePolicy.parse(session.worldbookSourcePolicy);
      if (!deletingSessions.contains(session.id) &&
          policy.replacements.any((item) =>
              item['sourceWorldbookId'] == id ||
              item['selectedWorldbookId'] == id)) {
        refs.add('会话来源选择 ${session.id}');
      }
      checkEmbedded(decode(session.worldbook, '会话 ${session.id} 的内嵌资料'),
          '会话 ${session.id} 的内嵌资料',
          internal: deletingSessions.contains(session.id));
      if (ids(decode(session.worldbookIds, '会话 ${session.id}'),
                  '会话 ${session.id}')
              .contains(id) &&
          !deletingSessions.contains(session.id)) {
        refs.add('会话 ${session.id}');
      }
      final bindings = activeBindings(session);
      for (final member in sessionMemberIds(session)) {
        final revisionId = bindings[member];
        if (revisionId == null) {
          final card = await (_db.select(_db.characterCards)
                ..where((t) => t.id.equals(member)))
              .getSingleOrNull();
          if (card == null) {
            throw StateError('会话 ${session.id} 的角色缺失，已阻止删除');
          }
          continue;
        }
        final revision = await (_db.select(_db.cardRevisions)
              ..where((t) => t.id.equals(revisionId) & t.cardId.equals(member)))
            .getSingleOrNull();
        if (revision == null) {
          throw StateError('会话 ${session.id} 的角色修订缺失，已阻止删除');
        }
        checkCard(revision.data, '会话 ${session.id} 的角色 $member',
            internal: deletingSessions.contains(session.id));
      }
    }
    for (final session in await _db.select(_db.writingAgentSessions).get()) {
      if (WritingAgentSelection.decode(session.selection)
              .worldbookIds
              .contains(id) &&
          !deletingAgents.contains(session.id)) {
        refs.add('写作助手 ${session.id}');
      }
    }
    final requests = await (_db.select(_db.writingAgentRequests)
          ..where((t) => t.status.isIn(['prepared', 'running'])))
        .get();
    for (final request in requests) {
      final snapshot = decode(request.snapshot, '写作请求 ${request.id}');
      if (snapshot is! Map || snapshot['selection'] is! Map) {
        throw const FormatException('无法核实进行中的写作请求，已阻止删除');
      }
      if (WritingAgentSelection.decode(jsonEncode(snapshot['selection']))
          .worldbookIds
          .contains(id)) {
        refs.add('写作请求 ${request.id}');
      }
    }
    if (refs.isNotEmpty) throw _WorldbookReferenced(refs);
  }
}
