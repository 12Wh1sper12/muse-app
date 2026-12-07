import 'dart:io';
import 'dart:typed_data';

import '../api.dart';
import '../models.dart';
import 'observable.dart';

enum ShelfSortOrder { activity, name }

class ShelfSnapshot {
  final List<NovelSummary> novels;
  final List<GameSessionSummary> sessions;
  final bool sessionsUnavailable;

  ShelfSnapshot({
    required Iterable<NovelSummary> novels,
    required Iterable<GameSessionSummary> sessions,
    required this.sessionsUnavailable,
  })  : novels = List.unmodifiable(novels),
        sessions = List.unmodifiable(sessions);

  List<NovelSummary> visible({
    String query = '',
    ShelfSortOrder order = ShelfSortOrder.activity,
  }) {
    final q = query.trim().toLowerCase();
    final result = novels
        .where((n) => '${n.name}\n${n.description}'.toLowerCase().contains(q))
        .toList();
    final activity = {for (final novel in novels) novel.id: novel.updatedAt};
    for (final session in sessions) {
      final id = session.sourceNovelId;
      final time = session.lastTime;
      final previous = activity[id];
      if (id != null &&
          time != null &&
          previous != null &&
          time.isAfter(previous)) {
        activity[id] = time;
      }
    }
    result.sort((a, b) {
      final cmp = order == ShelfSortOrder.name
          ? a.name.toLowerCase().compareTo(b.name.toLowerCase())
          : activity[b.id]!.compareTo(activity[a.id]!);
      return cmp == 0 ? a.id.compareTo(b.id) : cmp;
    });
    return result;
  }
}

Future<ShelfSnapshot> loadShelfSnapshot(
  ApiClient api, {
  Future<List<GameSessionSummary>> Function()? sessionLoader,
}) async {
  final novels = await api.listNovelSummaries();
  try {
    final sessions = await (sessionLoader ?? api.listGameSessions)();
    return ShelfSnapshot(
        novels: novels, sessions: sessions, sessionsUnavailable: false);
  } catch (_) {
    return ShelfSnapshot(
        novels: novels, sessions: const [], sessionsUnavailable: true);
  }
}

class NovelCardRef {
  final String id, name;
  const NovelCardRef(this.id, this.name);
}

class NovelWorkspaceSnapshot {
  final NovelSummary novel;
  final List<NovelCardRef> _availableCards;
  final List<ManagedWorldbookSummary> worldbooks;
  final List<Conversation> sessions;
  final Set<String> globalCardIds;
  final List<NovelChapterListItem> chapters;
  final Map<String, GameSessionSummary> sessionSummaries;
  final bool sessionSummariesUnavailable;

  NovelWorkspaceSnapshot({
    required this.novel,
    required Iterable<NovelCardRef> availableCards,
    required Iterable<ManagedWorldbookSummary> worldbooks,
    required Iterable<Conversation> sessions,
    required Iterable<String> globalCardIds,
    required Iterable<NovelChapterListItem> chapters,
    required Map<String, GameSessionSummary> sessionSummaries,
    required this.sessionSummariesUnavailable,
  })  : _availableCards = List.unmodifiable(availableCards),
        worldbooks = List.unmodifiable(worldbooks),
        sessions = List.unmodifiable(sessions),
        globalCardIds = Set.unmodifiable(globalCardIds),
        chapters = List.unmodifiable(chapters),
        sessionSummaries = Map.unmodifiable(sessionSummaries);

  List<NovelCardRef> get privateCards => List.unmodifiable(
      _availableCards.where((card) => !globalCardIds.contains(card.id)));

  List<NovelCardRef> get visibleCards {
    final participants =
        sessions.expand((session) => session.memberIds).toSet();
    return _availableCards
        .where((card) =>
            !globalCardIds.contains(card.id) || participants.contains(card.id))
        .toList();
  }

  Map<String, String> get cardNames => {
        for (final card in _availableCards) card.id: card.name,
      };

  Conversation? get latestSession {
    final ordered = [...sessions]..sort((a, b) {
        final ta = sessionSummaries[a.id]?.lastTime ?? a.createdAt;
        final tb = sessionSummaries[b.id]?.lastTime ?? b.createdAt;
        return tb.compareTo(ta);
      });
    return ordered.firstOrNull;
  }
}

class NovelWorkspaceController extends ObservableState {
  final ApiClient api;
  final String novelId;

  NovelWorkspaceController({required this.api, required this.novelId});

  bool loading = false, busy = false, notFound = false;
  NovelWorkspaceSnapshot? snapshot;
  String? loadError, actionError;
  int _readEpoch = 0;
  bool _disposed = false;

  Future<void> load() => refresh();

  Future<void> refresh() async {
    if (_disposed) return;
    final epoch = ++_readEpoch;
    loading = true;
    loadError = null;
    notFound = false;
    notifyListeners();
    try {
      final novels = await api.listNovelSummaries();
      if (epoch != _readEpoch) return;
      final novel = novels.where((item) => item.id == novelId).firstOrNull;
      if (novel == null) {
        snapshot = null;
        notFound = true;
        return;
      }
      final books = await api
          .inspectManagedWorldbooks(WorldbookManagementScope.novel(novelId));
      final cards = await api.listCards(novelId: novelId);
      final globalCards = await api.listCards(includePrivate: false);
      final sessions = await api.listNovelSessions(novelId);
      final chapters = await api.listChapterMetadata(novelId);
      var summaries = <String, GameSessionSummary>{};
      var summariesUnavailable = false;
      try {
        summaries = {for (final s in await api.listGameSessions()) s.id: s};
      } catch (_) {
        summariesUnavailable = true;
      }
      if (epoch != _readEpoch) return;
      snapshot = NovelWorkspaceSnapshot(
        novel: novel,
        availableCards: cards.map((card) => NovelCardRef(card.id, card.name)),
        worldbooks: books,
        sessions: sessions,
        globalCardIds: globalCards.map((card) => card.id),
        chapters: chapters,
        sessionSummaries: summaries,
        sessionSummariesUnavailable: summariesUnavailable,
      );
    } catch (error) {
      if (epoch == _readEpoch) loadError = error.toString();
    } finally {
      if (epoch == _readEpoch) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> updateMetadata({
    String? name,
    String? description,
    Map<String, dynamic>? dataPatch,
  }) =>
      _run(() async {
        await api.updateNovel(novelId,
            name: name, description: description, dataPatch: dataPatch);
        await refresh();
      });

  Future<String> updateCover(Uint8List bytes, String ext) => _run(() async {
        final path = await api.setNovelCover(novelId, bytes, ext);
        await refresh();
        return path;
      });

  Future<File?> coverFile(String? path) => api.novelCoverFile(path);

  Future<void> deleteNovel() => _run(() async {
        await api.deleteNovel(novelId);
        if (_disposed) return;
        _readEpoch++;
        loading = false;
        snapshot = null;
        notFound = true;
      });

  Future<String?> managedWorldbookSourceId(String cardId) =>
      api.cardManagedWorldbookId(cardId);

  /// An empty [mode] uses the persisted novel default at creation time.
  Future<({String sessionId, List<String> memberIds, String mode})>
      createSession({
    required List<String> memberIds,
    required String mode,
    String? name,
    String? opening,
    String? openingCardId,
    List<String> extraWorldbookIds = const [],
    String? speakerStrategy,
    GameChatOpening? selectedOpening,
    Map<String, String?>? managedBookSelections,
  }) =>
          _run(() async {
            final mounts = {...extraWorldbookIds};
            for (final id in memberIds) {
              final source = await managedWorldbookSourceId(id);
              final selection = managedBookSelections?[id];
              // The original is global. A novel must explicitly select a private
              // replacement, which createSessionFromNovel validates on commit.
              if (source != null && selection != null) mounts.add(selection);
            }
            return api.createSessionFromNovel(
              novelId,
              memberIds: memberIds,
              mode: mode.isEmpty ? null : mode,
              name: name ?? '',
              opening: selectedOpening ??
                  (opening == null
                      ? GameChatOpening.none
                      : GameChatOpening.custom(opening)),
              openingCardId: openingCardId,
              speakerStrategy: speakerStrategy,
              managedBookSelections: managedBookSelections,
              extraWorldbookIds: mounts.toList(),
            );
          });

  Future<T> _run<T>(Future<T> Function() action) async {
    if (_disposed || busy) throw StateError('作品操作暂不可用');
    busy = true;
    actionError = null;
    notifyListeners();
    try {
      return await action();
    } catch (error) {
      actionError = error.toString();
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _readEpoch++;
    super.dispose();
  }
}
