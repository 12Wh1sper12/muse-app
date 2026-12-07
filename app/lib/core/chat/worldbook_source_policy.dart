import 'dart:convert';
import 'package:drift/drift.dart';

import '../db/app_database.dart';
import '../session_contract.dart';

class WorldbookSourcePolicyException implements Exception {
  final String code;
  const WorldbookSourcePolicyException(this.code);
  @override
  String toString() => code == 'replacement_mount_in_use'
      ? '该书正在替代角色卡内嵌世界书。请明确切换管理书，或恢复内嵌来源并卸载。（$code）'
      : '来源选择无法安全核实，请检查角色修订和世界书挂载。（$code）';
}

class WorldbookSourcePolicy {
  final List<Map<String, String>> replacements;
  const WorldbookSourcePolicy.includeAll() : replacements = const [];
  WorldbookSourcePolicy.replace(List<Map<String, String>> values)
      : replacements =
            List.unmodifiable(values.map(Map<String, String>.unmodifiable));

  factory WorldbookSourcePolicy.parse(String? raw) {
    if (raw == null) return const WorldbookSourcePolicy.includeAll();
    try {
      final value = jsonDecode(raw);
      validateUniqueFields(raw);
      if (value is! Map ||
          value.length != 3 ||
          value['version'] != 1 ||
          value['version'] is! int ||
          value['replacements'] is! List) {
        throw const WorldbookSourcePolicyException('invalid_json');
      }
      final mode = value['mode'];
      final items = value['replacements'] as List;
      if (mode != 'include_all' && mode != 'replace_embedded' ||
          (mode == 'include_all') != items.isEmpty) {
        throw const WorldbookSourcePolicyException('invalid_mode');
      }
      final keys = <String>{};
      final replacements = <Map<String, String>>[];
      for (final item in items) {
        const fields = {
          'cardId',
          'revisionId',
          'sourceKind',
          'sourceWorldbookId',
          'selectedWorldbookId'
        };
        if (item is! Map ||
            item.length != fields.length ||
            !fields.every((key) =>
                item[key] is String &&
                (item[key] as String).trim().isNotEmpty) ||
            item['sourceKind'] != 'character_book') {
          throw const WorldbookSourcePolicyException('invalid_replacement');
        }
        final replacement = Map<String, String>.from(item);
        if (!keys.add(jsonEncode(
            [item['cardId'], item['revisionId'], item['sourceKind']]))) {
          throw const WorldbookSourcePolicyException('duplicate');
        }
        replacements.add(replacement);
      }
      return WorldbookSourcePolicy.replace(replacements);
    } on WorldbookSourcePolicyException {
      rethrow;
    } catch (_) {
      throw const WorldbookSourcePolicyException('invalid_json');
    }
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'mode': replacements.isEmpty ? 'include_all' : 'replace_embedded',
        'replacements': replacements,
      };

  static void validateUniqueFields(String raw) {
    final containers = <Set<String>?>[];
    var at = 0;
    while (at < raw.length) {
      final character = raw[at];
      if (character == '{' || character == '[') {
        containers.add(character == '{' ? <String>{} : null);
      } else if (character == '}' || character == ']') {
        containers.removeLast();
      } else if (character == '"') {
        final start = at++;
        while (raw[at] != '"') {
          at += raw[at] == r'\' ? 2 : 1;
        }
        final end = ++at;
        while (at < raw.length && raw[at].trim().isEmpty) {
          at++;
        }
        if (at < raw.length && raw[at] == ':') {
          final key = jsonDecode(raw.substring(start, end)) as String;
          if (!containers.last!.add(key)) {
            throw const WorldbookSourcePolicyException('duplicate_field');
          }
        }
        continue;
      }
      at++;
    }
  }

  Future<void> validate(
    AppDatabase db, {
    required List<String> members,
    required Map<String, String> bindings,
    required String? novelId,
    required List<String> mounts,
  }) async {
    // Validate even programmatically constructed policies through the codec.
    final checked = WorldbookSourcePolicy.parse(jsonEncode(toJson()));
    if (checked.replacements.isNotEmpty &&
        novelId != null &&
        await (db.select(db.scenarios)..where((t) => t.id.equals(novelId)))
                .getSingleOrNull() ==
            null) {
      throw const WorldbookSourcePolicyException('owner_missing');
    }
    for (final item in checked.replacements) {
      final cardId = item['cardId']!;
      if (!members.contains(cardId) || bindings[cardId] != item['revisionId']) {
        throw const WorldbookSourcePolicyException('binding_mismatch');
      }
      final revision = await (db.select(db.cardRevisions)
            ..where((t) =>
                t.id.equals(item['revisionId']!) & t.cardId.equals(cardId)))
          .getSingleOrNull();
      if (revision == null ||
          revision.characterBookWorldbookId != item['sourceWorldbookId']) {
        throw const WorldbookSourcePolicyException('source_mismatch');
      }
      final card = jsonDecode(revision.data);
      if (card is! Map ||
          card['character_book'] is! Map ||
          (card['character_book'] as Map)['entries'] is! List ||
          ((card['character_book'] as Map)['entries'] as List).isEmpty ||
          ((card['character_book'] as Map)['entries'] as List)
              .any((entry) => entry is! Map)) {
        throw const WorldbookSourcePolicyException('source_missing');
      }
      final source = await (db.select(db.worldbooks)
            ..where((t) => t.id.equals(item['sourceWorldbookId']!)))
          .getSingleOrNull();
      final selected = await (db.select(db.worldbooks)
            ..where((t) => t.id.equals(item['selectedWorldbookId']!)))
          .getSingleOrNull();
      if (source == null ||
          source.novelId != null ||
          selected == null ||
          selected.novelId != novelId ||
          !mounts.contains(selected.id)) {
        throw const WorldbookSourcePolicyException('owner_or_mount');
      }
    }
  }

  static Future<WorldbookSourcePolicy> forNewSession(
    AppDatabase db, {
    required Map<String, String> bindings,
    required String? novelId,
    required Map<String, String?>? selections,
    required List<String> mounts,
  }) async {
    final replacements = <Map<String, String>>[];
    if (selections != null &&
        selections.keys.any((id) => !bindings.containsKey(id))) {
      throw const WorldbookSourcePolicyException('unknown_member');
    }
    for (final binding in bindings.entries) {
      final revision = await (db.select(db.cardRevisions)
            ..where((t) =>
                t.id.equals(binding.value) & t.cardId.equals(binding.key)))
          .getSingle();
      final sourceId = revision.characterBookWorldbookId;
      if (sourceId == null) {
        if (selections?[binding.key] != null) {
          throw const WorldbookSourcePolicyException('source_missing');
        }
        continue;
      }
      if (novelId != null &&
          (selections == null || !selections.containsKey(binding.key))) {
        throw const WorldbookSourcePolicyException('selection_required');
      }
      // An explicit null is the controlled member-update choice to use embedded.
      final selected = selections?.containsKey(binding.key) == true
          ? selections![binding.key]
          : sourceId;
      if (selected == null) {
        throw const WorldbookSourcePolicyException('selection_required');
      }
      if (novelId == null && selected != sourceId) {
        throw const WorldbookSourcePolicyException('initial_source_mismatch');
      }
      if (!mounts.contains(selected)) mounts.add(selected);
      replacements.add({
        'cardId': binding.key,
        'revisionId': binding.value,
        'sourceKind': 'character_book',
        'sourceWorldbookId': sourceId,
        'selectedWorldbookId': selected
      });
    }
    final policy = WorldbookSourcePolicy.replace(replacements);
    await policy.validate(db,
        members: bindings.keys.toList(),
        bindings: bindings,
        novelId: novelId,
        mounts: mounts);
    return policy;
  }

  Future<void> validateSession(AppDatabase db, Conversation session) =>
      validate(db,
          members: sessionMemberIds(session),
          bindings: activeBindings(session),
          novelId: session.novelId,
          mounts: (jsonDecode(session.worldbookIds) as List).cast<String>());
}
