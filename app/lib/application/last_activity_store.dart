import 'dart:async';
import 'dart:convert';

import '../core/services/key_store.dart';

enum LastActivityKind { game, writing }

/// Persists the user's most recently opened Game session or Writing chapter so
/// app startup can land straight back into the active scene/manuscript.
class LastActivity {
  final LastActivityKind kind;
  final String? novelId;
  final String? novelName;
  final String? sessionId;
  final List<String> memberIds;
  final String? chapterId;

  const LastActivity._({
    required this.kind,
    this.novelId,
    this.novelName,
    this.sessionId,
    this.memberIds = const [],
    this.chapterId,
  });

  const LastActivity.game({
    required String sessionId,
    required List<String> memberIds,
    String? novelId,
    String? novelName,
  }) : this._(
          kind: LastActivityKind.game,
          sessionId: sessionId,
          memberIds: memberIds,
          novelId: novelId,
          novelName: novelName,
        );

  const LastActivity.writing({
    required String novelId,
    String? novelName,
    String? chapterId,
  }) : this._(
          kind: LastActivityKind.writing,
          novelId: novelId,
          novelName: novelName,
          chapterId: chapterId,
        );

  Map<String, dynamic> toJson() => {
        'version': 1,
        'kind': kind.name,
        if (novelId != null) 'novelId': novelId,
        if (novelName != null) 'novelName': novelName,
        if (sessionId != null) 'sessionId': sessionId,
        if (memberIds.isNotEmpty) 'memberIds': memberIds,
        if (chapterId != null) 'chapterId': chapterId,
      };

  static LastActivity? fromJson(dynamic raw) {
    if (raw is! Map || raw['version'] != 1) return null;
    final kind = raw['kind']?.toString();
    if (kind == LastActivityKind.game.name) {
      final sessionId = raw['sessionId']?.toString() ?? '';
      if (sessionId.isEmpty) return null;
      final members = raw['memberIds'] is List
          ? (raw['memberIds'] as List)
              .map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .toList()
          : <String>[];
      return LastActivity.game(
        sessionId: sessionId,
        memberIds: members,
        novelId: raw['novelId']?.toString(),
        novelName: raw['novelName']?.toString(),
      );
    }
    if (kind == LastActivityKind.writing.name) {
      final novelId = raw['novelId']?.toString() ?? '';
      if (novelId.isEmpty) return null;
      return LastActivity.writing(
        novelId: novelId,
        novelName: raw['novelName']?.toString(),
        chapterId: raw['chapterId']?.toString(),
      );
    }
    return null;
  }
}

class LastActivityStore {
  static const _prefKey = 'muse_last_activity';
  static final _changes = StreamController<void>.broadcast();

  /// Emits after [save] persists a new last-activity pointer so live
  /// conversation views can refresh their resume banner without SQLite writes.
  static Stream<void> get changes => _changes.stream;

  static Future<LastActivity?> load() async {
    try {
      final raw = await KeyStore.readPref(_prefKey);
      if (raw.trim().isEmpty) return null;
      return LastActivity.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(LastActivity activity) async {
    try {
      await KeyStore.writePref(_prefKey, jsonEncode(activity.toJson()));
      _changes.add(null);
    } catch (_) {
      // Non-fatal: startup auto-resume degrades gracefully to bookshelf.
    }
  }

  static Future<void> clear() async {
    try {
      await KeyStore.writePref(_prefKey, '');
    } catch (_) {}
  }
}
