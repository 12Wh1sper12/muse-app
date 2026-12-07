import 'dart:convert';

enum EntryJsonProblem { malformed, ambiguous, unsupported, invalidPatch }

class EntryJsonException implements Exception {
  final EntryJsonProblem problem;
  final String? location;
  const EntryJsonException(this.problem, {this.location});
  @override
  String toString() => 'worldbook_entry_json_${problem.name}';
}

// Offsets are UTF-16 string offsets, never byte offsets. Original substrings
// remain authoritative; unknown numbers are never decoded or re-encoded.
class _JsonSpan {
  final int start, end;
  final Map<String, _JsonSpan>? members;
  final List<_JsonSpan>? items;
  const _JsonSpan(this.start, this.end, {this.members, this.items});
}

class _SpanParser {
  final String raw;
  int at = 0;
  _SpanParser(this.raw);
  Never bad() => throw const EntryJsonException(EntryJsonProblem.malformed);
  void whitespace() {
    while (
        at < raw.length && const [32, 9, 10, 13].contains(raw.codeUnitAt(at))) {
      at++;
    }
  }

  _JsonSpan parse([int depth = 0, String path = r'$']) {
    if (depth > 256) {
      throw EntryJsonException(EntryJsonProblem.unsupported, location: path);
    }
    whitespace();
    final start = at;
    if (at >= raw.length) bad();
    final char = raw[at++];
    if (char == '{' || char == '[') {
      final members = <String, _JsonSpan>{};
      final items = <_JsonSpan>[];
      final close = char == '{' ? '}' : ']';
      whitespace();
      if (at < raw.length && raw[at] == close) {
        at++;
      } else {
        while (true) {
          if (char == '{') {
            whitespace();
            if (at >= raw.length || raw[at] != '"') bad();
            final keySpan = parse(depth + 1);
            final key =
                jsonDecode(raw.substring(keySpan.start, keySpan.end)) as String;
            if (members.containsKey(key)) {
              throw EntryJsonException(EntryJsonProblem.ambiguous,
                  location: '$path.$key');
            }
            whitespace();
            if (at >= raw.length || raw[at++] != ':') bad();
            members[key] = parse(depth + 1, '$path.$key');
          } else {
            items.add(parse(depth + 1, '$path[${items.length}]'));
          }
          whitespace();
          if (at >= raw.length) bad();
          final separator = raw[at++];
          if (separator == close) break;
          if (separator != ',') bad();
        }
      }
      return _JsonSpan(start, at,
          members: char == '{' ? members : null,
          items: char == '[' ? items : null);
    }
    if (char == '"') {
      var closed = false;
      while (at < raw.length) {
        final c = raw.codeUnitAt(at++);
        if (c == 34) {
          closed = true;
          break;
        }
        if (c == 92) {
          if (at >= raw.length) bad();
          at++;
        }
      }
      if (!closed) bad();
      try {
        jsonDecode(raw.substring(start, at));
      } catch (_) {
        bad();
      }
      return _JsonSpan(start, at);
    }
    at = start;
    final token = RegExp(
            r'(?:true|false|null|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?)')
        .matchAsPrefix(raw, at);
    if (token == null) bad();
    at = token.end;
    return _JsonSpan(start, at);
  }
}

class WorldbookEntryJson {
  /// Parses one JSON value while rejecting duplicate object keys and trailing
  /// data. The importer uses this shared span parser so JSON ambiguity is
  /// rejected before any database write.
  static Object? decodeStrict(String raw) {
    final parser = _SpanParser(raw);
    parser.parse();
    parser.whitespace();
    if (parser.at != raw.length) {
      throw const EntryJsonException(EntryJsonProblem.malformed);
    }
    return jsonDecode(raw);
  }

  static String preserveCharacterBook(String raw, Map<String, dynamic> card) {
    final parser = _SpanParser(raw);
    var root = parser.parse();
    final decoded = jsonDecode(raw) as Map;
    if (decoded['name'] == null &&
        decoded['description'] == null &&
        decoded['data'] is Map) {
      root = root.members!['data']!;
    }
    final book = root.members!['character_book'];
    final normalized = jsonEncode(card);
    if (book == null) return normalized;
    final target = _SpanParser(normalized).parse().members!['character_book'];
    if (target == null) return normalized;
    return normalized.replaceRange(
        target.start, target.end, raw.substring(book.start, book.end));
  }

  static String? characterBookEntries(String raw) {
    final parser = _SpanParser(raw);
    var root = parser.parse();
    parser.whitespace();
    if (parser.at != raw.length || root.members == null) {
      throw const EntryJsonException(EntryJsonProblem.malformed);
    }
    final decoded = jsonDecode(raw) as Map;
    if (decoded['name'] == null &&
        decoded['description'] == null &&
        decoded['data'] is Map) {
      root = root.members!['data']!;
    }
    final book = root.members!['character_book'];
    if (book == null || raw.substring(book.start, book.end) == 'null') {
      return null;
    }
    if (book.members == null) {
      throw const EntryJsonException(EntryJsonProblem.unsupported);
    }
    final entries = book.members!['entries'];
    if (entries == null ||
        raw.substring(entries.start, entries.end) == 'null') {
      return null;
    }
    var result = raw.substring(entries.start, entries.end);
    var list = WorldbookEntryJson.parse(result);
    for (var index = 0; index < list.length; index++) {
      try {
        WorldbookEntryJson.parse('[${list.entryRaw(index)}]').validate();
      } on EntryJsonException catch (error) {
        throw FormatException(
            'character_book.entries[$index]: ${error.problem.name}');
      }
    }
    return result;
  }

  final String raw;
  final _JsonSpan _root;
  WorldbookEntryJson._(this.raw, this._root);

  factory WorldbookEntryJson.parse(String raw) {
    final parser = _SpanParser(raw);
    final root = parser.parse();
    parser.whitespace();
    if (parser.at != raw.length) {
      throw const EntryJsonException(EntryJsonProblem.malformed);
    }
    if (root.items == null || root.items!.any((e) => e.members == null)) {
      throw const EntryJsonException(EntryJsonProblem.unsupported);
    }
    return WorldbookEntryJson._(raw, root);
  }

  int get length => _root.items!.length;
  _JsonSpan _entry(int index) {
    if (index < 0 || index >= length) {
      throw const EntryJsonException(EntryJsonProblem.invalidPatch);
    }
    return _root.items![index];
  }

  String entryRaw(int index) {
    final node = _entry(index);
    return raw.substring(node.start, node.end);
  }

  Object? value(int index, String key) {
    final span = _entry(index).members![key];
    return span == null
        ? null
        : jsonDecode(raw.substring(span.start, span.end));
  }

  /// Whether the original object contains [key]. This deliberately differs
  /// from [value], because an explicit JSON null is distinct from a missing
  /// field and must survive an import/edit round trip.
  bool hasKey(int index, String key) => _entry(index).members!.containsKey(key);

  /// Muse's derived list title. The source JSON is never changed by this
  /// helper; empty strings and non-string extension values are skipped.
  String displayTitle(int index) {
    String? nonBlank(Object? value) =>
        value is String && value.trim().isNotEmpty ? value : null;
    final name = nonBlank(value(index, 'name'));
    if (name != null) return name;
    final title = nonBlank(value(index, 'title'));
    if (title != null) return title;
    final comment = nonBlank(value(index, 'comment'));
    if (comment != null) return comment;
    final rawKeys = value(index, 'keys') ?? value(index, 'key');
    final keys = rawKeys is String
        ? [rawKeys]
        : rawKeys is List
            ? rawKeys.whereType<String>()
            : const <String>[];
    return keys.firstWhere((key) => key.trim().isNotEmpty,
        orElse: () => '未命名条目');
  }

  /// Raw key selected by the Muse rename operation. Presence, rather than a
  /// non-null value, is intentional: explicit null remains an existing field
  /// that a rename replaces in place.
  String renameField(int index) {
    if (hasKey(index, 'name')) return 'name';
    if (hasKey(index, 'title')) return 'title';
    return 'name';
  }

  String fieldFor(int index, List<String> aliases) {
    final present = aliases.where((key) => value(index, key) != null).toList();
    if (present.length > 1) {
      throw const EntryJsonException(EntryJsonProblem.ambiguous);
    }
    if (present.isNotEmpty) return present.single;
    return aliases.firstWhere((key) => _entry(index).members!.containsKey(key),
        orElse: () => aliases.first);
  }

  static const writable = {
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
    'match_mode',
    'enabled',
    'constant',
    'probability',
    'scan_depth',
    'order',
    'insertion_order',
    'sticky',
    'cooldown',
    'delay',
    'group',
    'groupOverride',
    'groupWeight',
    'ignoreBudget',
  };
  static const _aliases = [
    ['keys', 'key'],
    ['secondary_keys', 'keysecondary'],
    ['selectiveLogic', 'selective_logic'],
    ['order', 'insertion_order'],
  ];

  void validate() {
    for (var index = 0; index < length; index++) {
      for (final aliases in _aliases) {
        fieldFor(index, aliases);
      }
      for (final key in writable) {
        _validateValue(key, value(index, key), writing: false);
      }
      for (final key in ['uid', 'id']) {
        final id = value(index, key);
        if (id != null && id is! String && id is! num) {
          throw const EntryJsonException(EntryJsonProblem.unsupported);
        }
      }
    }
  }

  static void _validateValue(String key, Object? value,
      {required bool writing}) {
    if (value == null) return; // Explicit null is not a missing-key rewrite.
    var valid = true;
    if (const {'comment', 'name', 'content', 'group'}.contains(key)) {
      valid = value is String;
    } else if (key == 'title') {
      // title is a third-party extension. Preserve historical non-string
      // values on read, while only allowing string edits through this API.
      valid = !writing || value is String;
    } else if (key == 'match_mode') {
      valid = value is String && (!writing || value == 'regex' || value == '');
    } else if (const {'keys', 'key', 'secondary_keys', 'keysecondary'}
        .contains(key)) {
      valid =
          value is String || value is List && value.every((v) => v is String);
    } else if (const {
      'selective',
      'constant',
      'groupOverride',
      'ignoreBudget',
      'enabled'
    }.contains(key)) {
      valid = value is bool || (!writing && key == 'enabled' && value == 0);
    } else if (const {'selectiveLogic', 'selective_logic'}.contains(key)) {
      valid = value is int && value >= 0 && value <= 3;
    } else if (const {'scan_depth', 'sticky', 'cooldown', 'delay'}
        .contains(key)) {
      valid = value is num &&
          value.isFinite &&
          (!writing || value is int && value >= 0);
    } else if (const {'order', 'insertion_order'}.contains(key)) {
      valid = value is num && value.isFinite && (!writing || value is int);
    } else if (key == 'probability') {
      valid = value is num && value.isFinite && value >= 0 && value <= 100;
    } else if (key == 'groupWeight') {
      valid = value is num && value.isFinite && value > 0;
    }
    if (!valid) {
      throw EntryJsonException(writing
          ? EntryJsonProblem.invalidPatch
          : EntryJsonProblem.unsupported);
    }
  }

  String patch(int index, Map<String, Object?> changes) {
    validate();
    final entry = _entry(index);
    final replacements = <(int, int, String)>[];
    final additions = <String>[];
    for (final change in changes.entries) {
      final key = change.key;
      if (!writable.contains(key)) {
        throw const EntryJsonException(EntryJsonProblem.invalidPatch);
      }
      _validateValue(key, change.value, writing: true);
      final old = entry.members![key];
      // Semantic no-op preserves the original literal, including numeric syntax.
      if (old != null &&
          jsonEncode(value(index, key)) == jsonEncode(change.value)) {
        continue;
      }
      final encoded = jsonEncode(change.value);
      if (old == null) {
        additions.add('${jsonEncode(key)}:$encoded');
      } else {
        replacements.add((old.start, old.end, encoded));
      }
    }
    if (additions.isNotEmpty) {
      final pos = entry.members!.isEmpty
          ? entry.start + 1
          : entry.members!.values.last.end;
      replacements.add((
        pos,
        pos,
        '${entry.members!.isEmpty ? '' : ','}${additions.join(',')}'
      ));
    }
    var result = raw;
    replacements.sort((a, b) => b.$1.compareTo(a.$1));
    for (final (start, end, text) in replacements) {
      result = result.replaceRange(start, end, text);
    }
    WorldbookEntryJson.parse(result).validate();
    return result;
  }

  String append(Map<String, Object?> fields, String uid) {
    validate();
    if (fields.keys.any((key) => !writable.contains(key))) {
      throw const EntryJsonException(EntryJsonProblem.invalidPatch);
    }
    for (final field in fields.entries) {
      _validateValue(field.key, field.value, writing: true);
    }
    final fresh = jsonEncode({'uid': uid, ...fields});
    final pos = length == 0 ? _root.start + 1 : _root.items!.last.end;
    final result =
        raw.replaceRange(pos, pos, '${length == 0 ? '' : ','}$fresh');
    WorldbookEntryJson.parse(result).validate();
    return result;
  }

  String delete(int index) {
    validate();
    final target = _entry(index);
    if (length == 1) return raw.replaceRange(target.start, target.end, '');
    if (index < length - 1) {
      return raw.replaceRange(target.start, _entry(index + 1).start, '');
    }
    return raw.replaceRange(_entry(index - 1).end, target.end, '');
  }
}
