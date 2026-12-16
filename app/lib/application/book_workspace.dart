import '../api.dart';
import 'novel_characters.dart';
import 'observable.dart';

/// What the book page shows: the book, its chapters, its conversations and
/// the characters copied into it.
class BookSnapshot {
  final NovelSummary book;
  final List<NovelChapterListItem> chapters;
  final List<GameSessionSummary> conversations;
  final List<NovelMember> members;

  BookSnapshot({
    required this.book,
    required Iterable<NovelChapterListItem> chapters,
    required Iterable<GameSessionSummary> conversations,
    required Iterable<NovelMember> members,
  })  : chapters = List.unmodifiable(chapters),
        conversations = List.unmodifiable(conversations),
        members = List.unmodifiable(members);

  /// Library cards already copied into this book, by library card id.
  Set<String> get librarySources => {
        for (final member in members)
          if (member.sourceCardId case final id?) id,
      };
}

/// Result of adding a library card to a book.
enum BookCharacterAdd { added, alreadyInBook }

/// State and actions of one book page (写作模式). Conversations are created
/// through the unified [ApiClient.createSessionFromNovel] path, characters
/// are copied in from the character library.
class BookWorkspaceController extends ObservableState {
  final ApiClient api;
  final String bookId;

  BookWorkspaceController({required this.api, required this.bookId});

  bool loading = false, busy = false, notFound = false;
  BookSnapshot? snapshot;
  String? loadError;
  int _epoch = 0;
  bool _disposed = false;

  Future<void> refresh() async {
    if (_disposed) return;
    final epoch = ++_epoch;
    loading = true;
    loadError = null;
    notifyListeners();
    try {
      final books = await api.listNovelSummaries(kind: NovelKind.book);
      if (epoch != _epoch) return;
      final book = books.where((b) => b.id == bookId).firstOrNull;
      if (book == null) {
        snapshot = null;
        notFound = true;
        return;
      }
      final chapters = await api.listChapterMetadata(bookId);
      final conversations = await api.listNovelConversations(bookId);
      final members = await api.listNovelMembers(bookId);
      if (epoch != _epoch) return;
      notFound = false;
      snapshot = BookSnapshot(
        book: book,
        chapters: chapters,
        conversations: conversations,
        members: members,
      );
    } catch (error) {
      if (epoch == _epoch) loadError = error.toString();
    } finally {
      if (epoch == _epoch) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> updateInfo({required String name, required String description}) =>
      _run(() async {
        await api.updateNovel(bookId, name: name, description: description);
        await refresh();
      });

  Future<void> deleteBook() => _run(() async {
        await api.deleteNovel(bookId);
        if (_disposed) return;
        _epoch++;
        loading = false;
        snapshot = null;
        notFound = true;
      });

  /// Library cards that can be copied in, newest first.
  Future<List<GameCardSummary>> libraryCards() => api.listGameCards();

  /// Copies a library card into the book at its current revision. The
  /// library card stays as it is; the book keeps its own copy.
  Future<BookCharacterAdd> addFromLibrary(String cardId) => _run(() async {
        final existing = await api.writingCharacters(bookId);
        if (existing.any((c) => c['source_card_id'] == cardId)) {
          return BookCharacterAdd.alreadyInBook;
        }
        final detail = await api.getCardDetail(cardId);
        final revision = detail?.currentRevisionId;
        if (detail == null || detail.novelId != null || revision == null) {
          throw StateError('角色库里找不到这张卡');
        }
        await NovelCharacters(api).add(bookId, cardId, revision);
        await refresh();
        return BookCharacterAdd.added;
      });

  /// The embedded worldbook a book character brings along, which a new
  /// conversation must map to a book-private copy.
  Future<String?> managedWorldbookSourceId(String cardId) =>
      api.cardManagedWorldbookId(cardId);

  /// Starts a conversation with [memberIds]. [opening] is saved as the
  /// first message, as the preview showed it;
  /// [openingVersions] (the preview's other openings) become its versions.
  Future<String> createConversation({
    required List<String> memberIds,
    required String name,
    required GameChatOpening opening,
    List<GameChatOpening> openingVersions = const [],
    Map<String, Object?> initialVariables = const {},
    String? openingCardId,
    Map<String, String?>? managedBookSelections,
  }) =>
      _run(() async {
        final created = await api.createSessionFromNovel(
          bookId,
          memberIds: memberIds,
          name: name,
          mode: memberIds.length > 1 ? 'group' : 'single',
          speakerStrategy: 'manual',
          opening: opening,
          openingVersions: openingVersions,
          initialVariables: initialVariables,
          openingCardId: openingCardId,
          managedBookSelections: managedBookSelections,
        );
        await refresh();
        return created.sessionId;
      });

  Future<T> _run<T>(Future<T> Function() action) async {
    if (_disposed || busy) throw StateError('书的操作暂不可用');
    busy = true;
    notifyListeners();
    try {
      return await action();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    super.dispose();
  }
}
