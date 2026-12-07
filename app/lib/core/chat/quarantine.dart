import 'dart:convert';

import 'package:drift/drift.dart';

import '../db/app_database.dart';
import '../util.dart';

enum QuarantineAction {
  quarantined('quarantined'),
  editedAndPublished('edited_and_published'),
  publishedAnyway('published_anyway'),
  discarded('discarded');

  const QuarantineAction(this.code);
  final String code;
}

String quarantineHitSummary(int own, int other) => jsonEncode({
      if (own > 0) 'own_private': own,
      if (other > 0) 'other_private': other,
    });

bool isQuarantineHitSummary(Object? value) {
  if (value is! String) return false;
  try {
    final decoded = jsonDecode(value);
    return decoded is Map &&
        decoded.isNotEmpty &&
        decoded.entries.every((entry) =>
            const {'own_private', 'other_private'}.contains(entry.key) &&
            entry.value is int &&
            (entry.value as int) > 0);
  } on FormatException {
    return false;
  }
}

QuarantineAuditsCompanion quarantineAudit({
  required String sessionId,
  required String storyLineId,
  required String messageId,
  required String characterId,
  required QuarantineAction action,
  required String? reason,
  required int before,
  required int after,
}) =>
    QuarantineAuditsCompanion.insert(
      id: newId(),
      sessionId: sessionId,
      storyLineId: storyLineId,
      messageId: messageId,
      characterId: characterId,
      action: action.code,
      reasonSummary: Value(isQuarantineHitSummary(reason) ? reason : null),
      effectiveHistoryRevisionBefore: before,
      effectiveHistoryRevisionAfter: after,
    );
