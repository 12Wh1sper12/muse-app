import 'dart:async';

import '../api.dart';
import '../core/writing.dart' show WritingTargetMissing;
import 'last_activity_store.dart';
import 'novel_workspace.dart';

final class WorkspaceChange {
  final bool shelf;
  final bool conversations;

  const WorkspaceChange({
    required this.shelf,
    required this.conversations,
  });

  @override
  bool operator ==(Object other) =>
      other is WorkspaceChange &&
      other.shelf == shelf &&
      other.conversations == conversations;

  @override
  int get hashCode => Object.hash(shelf, conversations);
}

sealed class ResumeTarget {
  const ResumeTarget();
}

final class GameResumeTarget extends ResumeTarget {
  final String sessionId;
  final List<String> memberIds;
  final String? novelId;
  final String? novelName;

  GameResumeTarget({
    required this.sessionId,
    required Iterable<String> memberIds,
    this.novelId,
    this.novelName,
  }) : memberIds = List.unmodifiable(memberIds);
}

final class WritingResumeTarget extends ResumeTarget {
  final String novelId;
  final String novelName;
  final String chapterId;
  final String chapterTitle;

  const WritingResumeTarget({
    required this.novelId,
    required this.novelName,
    required this.chapterId,
    required this.chapterTitle,
  });
}

final class ConversationListSnapshot {
  final List<GameSessionSummary> sessions;
  final List<NovelSummary> novels;

  ConversationListSnapshot({
    required Iterable<GameSessionSummary> sessions,
    required Iterable<NovelSummary> novels,
  })  : sessions = List.unmodifiable(sessions),
        novels = List.unmodifiable(novels);
}

abstract interface class WorkspaceQueries {
  Stream<WorkspaceChange> get changes;
  Future<ShelfSnapshot> loadShelf();
  Future<ConversationListSnapshot> loadConversations();
  Future<ResumeTarget?> resolveLastActivity({
    ConversationListSnapshot? snapshot,
  });
}

class ApiWorkspaceQueries implements WorkspaceQueries {
  final ApiClient _api;
  final Future<LastActivity?> Function() _loadLastActivity;
  final Future<void> Function() _clearLastActivity;
  final bool _observeLastActivity;

  ApiWorkspaceQueries(
    this._api, {
    Future<LastActivity?> Function()? loadLastActivity,
    Future<void> Function()? clearLastActivity,
  })  : _observeLastActivity = loadLastActivity == null,
        _loadLastActivity = loadLastActivity ?? LastActivityStore.load,
        _clearLastActivity = clearLastActivity ?? LastActivityStore.clear;

  @override
  Stream<WorkspaceChange> get changes {
    final dbChanges = _api.watchWorkspaceChanges().map((change) =>
        WorkspaceChange(
            shelf: change.shelf, conversations: change.conversations));
    if (!_observeLastActivity) return dbChanges;

    StreamSubscription<WorkspaceChange>? dbSub;
    StreamSubscription<void>? activitySub;
    late final StreamController<WorkspaceChange> controller;
    controller = StreamController<WorkspaceChange>.broadcast(
      onListen: () {
        dbSub = dbChanges.listen(
          controller.add,
          onError: controller.addError,
        );
        activitySub = LastActivityStore.changes.listen((_) {
          controller.add(
            const WorkspaceChange(shelf: false, conversations: true),
          );
        });
      },
      onCancel: () {
        final subs = [dbSub, activitySub];
        dbSub = null;
        activitySub = null;
        for (final sub in subs) {
          if (sub != null) unawaited(sub.cancel());
        }
      },
    );
    return controller.stream;
  }

  @override
  Future<ShelfSnapshot> loadShelf() => loadShelfSnapshot(_api);

  @override
  Future<ConversationListSnapshot> loadConversations() async {
    final sessions = await _api.listGameSessions(includeRepairable: true);
    final novels = await _api.listNovelSummaries();
    return ConversationListSnapshot(sessions: sessions, novels: novels);
  }

  @override
  Future<ResumeTarget?> resolveLastActivity({
    ConversationListSnapshot? snapshot,
  }) async {
    final last = await _loadLastActivity();
    if (last == null) return null;
    if (last.kind == LastActivityKind.game) {
      final sessions = snapshot?.sessions ??
          await _api.listGameSessions(includeRepairable: true);
      final session = sessions.where((s) => s.id == last.sessionId).firstOrNull;
      if (session == null) {
        await _clearLastActivity();
        return null;
      }
      return GameResumeTarget(
        sessionId: session.id,
        memberIds: session.memberIds,
        novelId: session.sourceNovelId,
        novelName: session.sourceNovelName,
      );
    }

    final novelId = last.novelId;
    final chapterId = last.chapterId;
    if (novelId == null || chapterId == null) return null;
    final novels = snapshot?.novels ?? await _api.listNovelSummaries();
    final novel = novels.where((n) => n.id == novelId).firstOrNull;
    if (novel == null) return null;
    try {
      final chapter = await _api.getWritingChapter(novel.id, chapterId);
      return WritingResumeTarget(
        novelId: novel.id,
        novelName: novel.name,
        chapterId: chapterId,
        chapterTitle: chapter['title'] as String,
      );
    } on WritingTargetMissing {
      return null;
    }
  }
}
