/// Independent-director batch receipts in the existing messages provenance JSON.
/// No schema, whole-turn version, or legacy co-director protocol changes.
library;

import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import '../db/app_database.dart';
import '../util.dart';
import '../agent/director_agent.dart' show buildDirectorVisiblePrompt;
import 'director.dart';
import 'game_engine_structure.dart' show directorRuntimeJson;

class DirectorBatchIdentityException implements Exception {
  const DirectorBatchIdentityException();
  @override
  String toString() => 'director_identity_unverified: 导演批次身份无法安全确认，请刷新并核对本轮结果';
}

String directorBatchDigest(Object? value) {
  Object? canonical(Object? v) {
    if (v is Map) {
      final keys = v.keys.cast<String>().toList()..sort();
      return {for (final key in keys) key: canonical(v[key])};
    }
    if (v is List) return v.map(canonical).toList();
    return v;
  }

  return sha256.convert(utf8.encode(jsonEncode(canonical(value)))).toString();
}

/// Only scanner-owned integer counters may be saved in receipt metadata.
Map<String, dynamic> directorScanCounters(Map<String, dynamic> state) => {
      for (final key in ['sticky', 'cooldown'])
        if (state[key] is Map)
          key: <String, dynamic>{
            for (final entry in (state[key] as Map).entries)
              if (entry.key is String && entry.value is int)
                entry.key: entry.value
          },
      if (state['msg_count'] is int) 'msg_count': state['msg_count'],
    };

class DirectorBatch {
  final String operationId;
  final String fingerprint;
  final String? targetId;
  String? ledgerId;
  Map<String, dynamic> receipt;
  DirectorBatch._(this.operationId, this.fingerprint, this.targetId,
      this.ledgerId, this.receipt);
  bool get committed => ledgerId != null;
  bool get prepared => receipt['prepared'] as bool;
  String? get publicPrompt => receipt['public_prompt'] as String?;

  static Future<DirectorBatch> resolve(
    AppDatabase db, {
    required String sessionId,
    required String storyLineId,
    required String content,
    required bool reusesUser,
    required String? operationId,
    required bool isRetry,
    required String? replyToMessageId,
    required Object configuration,
    required Object cards,
    required DirectorConfig directorConfig,
    required int sessionEntryCount,
    required Map<String, dynamic> sessionState,
    required Set<String> characterIds,
  }) async {
    final rows = await (db.select(db.messages)
          ..where((t) =>
              t.sessionId.equals(sessionId) &
              t.storyLineId.equals(storyLineId) &
              t.visibility.equals('public'))
          ..orderBy([
            (t) => OrderingTerm.asc(t.createdAt),
            (_) => OrderingTerm.asc(const CustomExpression<int>('rowid'))
          ]))
        .get();
    final ledgers = rows.where((m) => m.variant == 'director_ledger').toList();
    Message? found;
    Map<String, dynamic> receipt = {};
    if (operationId != null) {
      for (final row in ledgers) {
        final data = decodeDict(row.provenance)['director_batch'];
        if (data is Map && data['operation_id'] == operationId) {
          if (found != null || data['version'] != 1) {
            throw const DirectorBatchIdentityException();
          }
          found = row;
          receipt = Map<String, dynamic>.from(data);
        }
      }
    } else if (reusesUser) {
      // Low-level legacy retry: only a single R2 receipt after the last player
      // row can establish identity. Never guess for unscoped pre-R2 ledgers.
      final userIndex =
          rows.lastIndexWhere((m) => m.role == 'user' && m.variant == null);
      final candidates = rows
          .skip(userIndex + 1)
          .where((m) => m.variant == 'director_ledger')
          .toList();
      if (candidates.isNotEmpty) {
        if (candidates.length != 1) {
          throw const DirectorBatchIdentityException();
        }
        final data = decodeDict(candidates.single.provenance)['director_batch'];
        if (data is! Map ||
            data['version'] != 1 ||
            data['operation_id'] is! String) {
          throw const DirectorBatchIdentityException();
        }
        found = candidates.single;
        receipt = Map<String, dynamic>.from(data);
        operationId = data['operation_id'] as String;
      }
    }
    if (isRetry && found == null) {
      final userIndex =
          rows.lastIndexWhere((m) => m.role == 'user' && m.variant == null);
      if (rows.skip(userIndex + 1).any((m) => m.variant == 'director_ledger')) {
        throw const DirectorBatchIdentityException();
      }
    }
    if (operationId != null && found == null) {
      final others = await (db.select(db.messages)
            ..where((t) =>
                t.variant.equals('director_ledger') &
                t.provenance.like('%$operationId%')))
          .get();
      if (others.any((m) =>
          (decodeDict(m.provenance)['director_batch']
              as Map?)?['operation_id'] ==
          operationId)) {
        throw const DirectorBatchIdentityException();
      }
    }
    final id = operationId ?? newId();
    if (found != null && (ledgers.isEmpty || ledgers.last.id != found.id)) {
      throw const DirectorBatchIdentityException();
    }
    if (found != null &&
        (!receipt.containsKey('target_id') ||
            receipt['target_id'] != null && receipt['target_id'] is! String)) {
      throw const DirectorBatchIdentityException();
    }
    final targetId =
        found == null ? replyToMessageId : receipt['target_id'] as String?;
    Message? target;
    if (targetId != null) {
      target = rows.where((m) => m.id == targetId).firstOrNull;
      if (target == null ||
          target.role != 'assistant' ||
          target.variant != null) {
        throw const DirectorBatchIdentityException();
      }
    }
    if (found != null && targetId != null && replyToMessageId == null) {
      throw const DirectorBatchIdentityException();
    }
    if (found != null && replyToMessageId != null) {
      final reply = rows.where((m) => m.id == replyToMessageId).firstOrNull;
      if (reply == null ||
          (reply.id != targetId &&
              decodeDict(reply.provenance)['director_operation_id'] != id) ||
          (reply.groupId?.isNotEmpty == true && !reply.isSelected)) {
        throw const DirectorBatchIdentityException();
      }
    }
    Map<String, Object?> identity(Message row) => {
          'id': row.id,
          'role': row.role,
          'character': row.characterId,
          'content': row.content,
          'version': row.version,
        };
    final history = rows.where((m) =>
        m.variant == null &&
        decodeDict(m.provenance)['director_operation_id'] != id &&
        (m.groupId == null ||
            m.groupId!.isEmpty ||
            m.isSelected ||
            m.id == targetId));
    final fingerprint = directorBatchDigest({
      'session': sessionId,
      'line': storyLineId,
      'input': content,
      'history': history.map(identity).toList(),
      'target': target == null ? null : identity(target),
      'configuration': configuration,
      'cards': cards,
    });
    if (found != null &&
        (receipt['fingerprint'] != fingerprint ||
            receipt['public_prompt'] is! String ||
            receipt['matches'] is! List)) {
      throw const DirectorBatchIdentityException();
    }
    final batch =
        DirectorBatch._(id, fingerprint, targetId, found?.id, receipt);
    if (found != null) {
      batch._verify(
          directorConfig, sessionEntryCount, sessionState, characterIds);
    }
    return batch;
  }

  /// Cadence and memory compaction may change after character output. Everything
  /// else in the persisted planning result must still identify the same batch.
  static String runtimeDigest(DirectorConfig config) {
    final json = directorRuntimeJson(config)
      ..remove('turns_since_review')
      ..remove('director_memory')
      ..remove('director_memory_watermark');
    return directorBatchDigest(json);
  }

  static bool _counters(Object? value) {
    if (value is! Map) return false;
    for (final entry in value.entries) {
      if (entry.key == 'msg_count') {
        if (entry.value is! int || (entry.value as int) < 0) return false;
      } else if (entry.key == 'sticky' || entry.key == 'cooldown') {
        final counters = entry.value;
        if (counters is! Map ||
            counters.entries.any((e) =>
                e.key is! String || e.value is! int || (e.value as int) < 0)) {
          return false;
        }
      } else {
        return false;
      }
    }
    return true;
  }

  /// Compare the entire cached string against the same public whitelist writer.
  /// For R2 compatibility only the numeric cadence may come from the old prompt;
  /// every candidate is rendered from trusted persisted configuration and must
  /// match byte-for-byte. No private source data is copied into the receipt.
  bool _publicProjectionMatches(DirectorConfig config) {
    final prompt = publicPrompt!;
    if (buildDirectorVisiblePrompt(
            config.copyWith(turnsSinceReview: config.reviewInterval)) ==
        prompt) {
      return true;
    }
    for (final match
        in RegExp(r'本轮事件机会：未到期（剩 (-?\d+) 回合）').allMatches(prompt)) {
      final remaining = int.tryParse(match.group(1)!);
      if (remaining != null &&
          buildDirectorVisiblePrompt(config.copyWith(
                  turnsSinceReview: config.reviewInterval - remaining)) ==
              prompt) {
        return true;
      }
    }
    return false;
  }

  String _phaseDigest() => directorBatchDigest({
        for (final key in [
          'operation_id',
          'fingerprint',
          'prepared',
          'matches',
          'character_scan_before',
          'session_scan_before',
          'session_scan_after'
        ])
          key: receipt[key],
      });

  /// Called only at the existing legitimate stage writes, after validation.
  /// Never creates or repairs a public prompt digest during receipt reuse.
  void sealPhase() {
    if (receipt['integrity_version'] == 1) {
      receipt['phase_digest'] = _phaseDigest();
    }
  }

  void _verify(DirectorConfig config, int entryCount,
      Map<String, dynamic> state, Set<String> characterIds) {
    Never invalid() => throw const DirectorBatchIdentityException();
    final matches = receipt['matches'];
    final scans = receipt['character_scan_before'];
    if (receipt['version'] is! int ||
        receipt['version'] != 1 ||
        receipt['prepared'] is! bool ||
        matches is! List ||
        scans is! Map ||
        receipt['runtime_digest'] != runtimeDigest(config) ||
        matches.any((i) => i is! int || i < 0 || i >= entryCount) ||
        matches.toSet().length != matches.length ||
        scans.entries
            .any((e) => !characterIds.contains(e.key) || !_counters(e.value)) ||
        (!prepared && scans.isNotEmpty) ||
        !_publicProjectionMatches(config)) {
      invalid();
    }
    const integrityKeys = [
      'integrity_version',
      'public_prompt_digest',
      'phase_digest',
      'session_scan_before',
      'session_scan_after'
    ];
    if (!integrityKeys.any(receipt.containsKey)) {
      // R2 has no evidence of the session's pre-preparation counters. A true
      // marker plus a character checkpoint proves preparation was reached. A
      // false marker or empty checkpoint cannot prove an unattempted stage.
      if (!prepared || scans.isEmpty) invalid();
      return;
    }
    final before = receipt['session_scan_before'];
    final after = receipt['session_scan_after'];
    if (receipt['integrity_version'] is! int ||
        receipt['integrity_version'] != 1 ||
        receipt['public_prompt_digest'] != directorBatchDigest(publicPrompt) ||
        receipt['phase_digest'] != _phaseDigest() ||
        !_counters(before) ||
        !_counters(after)) {
      invalid();
    }
    final b = before as Map, a = after as Map;
    if (entryCount == 0) {
      if (directorBatchDigest(b) != directorBatchDigest(a)) {
        invalid();
      }
    } else if (a['msg_count'] != (b['msg_count'] as int? ?? 0) + 1 ||
        a['sticky'] is! Map ||
        a['cooldown'] is! Map) {
      invalid();
    }
    if (directorBatchDigest(directorScanCounters(state)) !=
        directorBatchDigest(prepared ? after : before)) {
      invalid();
    }
  }

  Map<String, dynamic> committedReceipt(String prompt, List<int> matches,
          Map<String, dynamic> before, Map<String, dynamic> after) =>
      {
        'version': 1,
        'operation_id': operationId,
        'fingerprint': fingerprint,
        'target_id': targetId,
        'public_prompt': prompt,
        'integrity_version': 1,
        'public_prompt_digest': directorBatchDigest(prompt),
        'matches': matches,
        'prepared': false,
        'character_scan_before': <String, dynamic>{},
        'session_scan_before': before,
        'session_scan_after': after,
      };

  Future<void> save(
      AppDatabase db, String sessionId, String storyLineId) async {
    final row = await (db.select(db.messages)
          ..where((t) =>
              t.id.equals(ledgerId!) &
              t.sessionId.equals(sessionId) &
              t.storyLineId.equals(storyLineId) &
              t.variant.equals('director_ledger')))
        .getSingleOrNull();
    if (row == null) throw const DirectorBatchIdentityException();
    final metadata = decodeDict(row.provenance)..['director_batch'] = receipt;
    await (db.update(db.messages)..where((t) => t.id.equals(row.id)))
        .write(MessagesCompanion(provenance: Value(jsonEncode(metadata))));
  }
}
