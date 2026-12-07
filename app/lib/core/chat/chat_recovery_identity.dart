import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../db/app_database.dart';
import 'story_line.dart';

enum CreationProof { absent, matched, conflict }

/// Read-only projection of existing persisted identities. No schema, API or
/// generation protocol changes. The creation derivation is the existing
/// muse-game-chat-v1 algorithm; a parity regression guards against drift.
class ChatRecoveryIdentity {
  final AppDatabase db;
  const ChatRecoveryIdentity(this.db);

  static String creationSessionId(String operationId) =>
      'g${sha256.convert(utf8.encode('muse-game-chat-v1:$operationId')).toString().substring(0, 30)}';

  Future<String> preview(String cardId) async {
    final row = await (db.select(db.characterCards)
          ..where((t) => t.id.equals(cardId)))
        .getSingleOrNull();
    if (row == null) throw StateError('对应角色不存在；预览记录已保留。');
    return sha256
        .convert(utf8.encode(jsonEncode([
          row.id,
          row.createdAt.millisecondsSinceEpoch,
          row.currentRevisionId,
          row.novelId,
        ])))
        .toString();
  }

  Future<CreationProof> verifyCreation(
      String operationId, Map<String, dynamic> request) async {
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(creationSessionId(operationId))))
        .getSingleOrNull();
    if (row == null) return CreationProof.absent;
    try {
      final record = jsonDecode(row.creationRecord ?? 'null');
      if (record is! Map ||
          record['operation_id'] != operationId ||
          row.mode != 'single' ||
          row.novelId != null ||
          jsonEncode(jsonDecode(row.memberIds)) !=
              jsonEncode([request['card']])) {
        return CreationProof.conflict;
      }
      final saved = record['request'];
      if (saved is! Map ||
          saved.length != request.length ||
          request.entries.any((e) => saved[e.key] != e.value)) {
        return CreationProof.conflict;
      }
      return CreationProof.matched;
    } on FormatException {
      return CreationProof.conflict;
    }
  }

  /// Mutable title/current line/version are deliberately excluded. Creation,
  /// membership and bound revisions identify the database object being used.
  Future<String> formal(String sessionId, String lineId) async {
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .getSingleOrNull();
    if (row == null) throw StateError('对应会话不存在；草稿已保留。');
    final lines = decodeStoryLineState(row.storyLines);
    if (!lines.lines.any((line) => line.id == lineId)) {
      throw StateError('对应故事线不存在；草稿已保留。');
    }
    var recoveryBindings = row.memberRevisions;
    final raw = row.isolationRecoveryBindings;
    if (row.isolationDecision == 'upgraded' && raw != null) {
      final previous = jsonDecode(raw);
      if (previous is Map<String, dynamic> &&
          previous['after'] == row.memberRevisions &&
          previous.containsKey('before') &&
          (previous['before'] == null || previous['before'] is String)) {
        recoveryBindings = previous['before'] as String?;
      }
    }
    return sha256
        .convert(utf8.encode(jsonEncode([
          row.id,
          row.createdAt.millisecondsSinceEpoch,
          row.mode,
          row.novelId,
          row.creationRecord,
          row.memberIds,
          recoveryBindings,
          lineId,
        ])))
        .toString();
  }
}
