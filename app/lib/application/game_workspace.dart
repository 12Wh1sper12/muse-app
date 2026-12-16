import '../api.dart';
import 'novel_characters.dart';
import 'observable.dart';

/// 发言方式：群聊里每一轮谁说话。键是会话里存的 `speaker_strategy`。
const gameSpeakerStrategies = <String, String>{
  'natural': '自然：点名的先说，其余按发言积极度',
  'round_robin': '轮流：一轮一个人',
  'all': '全员：每轮每人都说',
  'manual': '手动：每轮由你指定',
};

/// A group story line lets the cast pick who speaks; a one-character story
/// line has nobody to pick.
String defaultGameSpeakerStrategy(int memberCount) =>
    memberCount > 1 ? 'natural' : 'manual';

/// What the 副本 page shows: the 副本, its story lines and the characters
/// copied into it.
class GameSnapshot {
  final NovelSummary game;
  final List<GameSessionSummary> storyLines;
  final List<NovelMember> members;

  GameSnapshot({
    required this.game,
    required Iterable<GameSessionSummary> storyLines,
    required Iterable<NovelMember> members,
  })  : storyLines = List.unmodifiable(storyLines),
        members = List.unmodifiable(members);

  /// Library cards already copied into this 副本, by library card id.
  Set<String> get librarySources => {
        for (final member in members)
          if (member.sourceCardId case final id?) id,
      };

  /// The member in the host seat. A 副本 has at most one.
  NovelMember? get host => members.where((m) => m.isHost).firstOrNull;
}

/// Result of adding a library card to a 副本.
enum GameCharacterAdd {
  added,

  /// A multi-character card that would host, while the 副本 already has a
  /// host: it was added as an ordinary member.
  addedAsMember,
  alreadyInGame,
}

/// State and actions of one 副本 page (游戏模式). Story lines are created
/// through the unified [ApiClient.createSessionFromNovel] path, characters
/// are copied in from the character library.
class GameWorkspaceController extends ObservableState {
  final ApiClient api;
  final String gameId;

  GameWorkspaceController({required this.api, required this.gameId});

  bool loading = false, busy = false, notFound = false;
  GameSnapshot? snapshot;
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
      final games = await api.listNovelSummaries(kind: NovelKind.game);
      if (epoch != _epoch) return;
      final game = games.where((g) => g.id == gameId).firstOrNull;
      if (game == null) {
        snapshot = null;
        notFound = true;
        return;
      }
      final storyLines = await api.listNovelConversations(gameId);
      final members = await api.listNovelMembers(gameId);
      if (epoch != _epoch) return;
      notFound = false;
      snapshot =
          GameSnapshot(game: game, storyLines: storyLines, members: members);
    } catch (error) {
      if (epoch == _epoch) loadError = error.toString();
    } finally {
      if (epoch == _epoch) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> updateInfo(
          {required String name, required String description}) =>
      _run(() async {
        await api.updateNovel(gameId, name: name, description: description);
        await refresh();
      });

  Future<void> deleteGame() => _run(() async {
        await api.deleteNovel(gameId);
        if (_disposed) return;
        _epoch++;
        loading = false;
        snapshot = null;
        notFound = true;
      });

  /// Copies a library card into the 副本 at its current revision. The
  /// library card stays as it is. A second host is seated as a member: a
  /// 副本 has at most one host.
  Future<GameCharacterAdd> addFromLibrary(String cardId) => _run(() async {
        final before = await api.listNovelMembers(gameId);
        if (before.any((m) => m.sourceCardId == cardId)) {
          return GameCharacterAdd.alreadyInGame;
        }
        final detail = await api.getCardDetail(cardId);
        final revision = detail?.currentRevisionId;
        if (detail == null || detail.novelId != null || revision == null) {
          throw StateError('角色库里找不到这张卡');
        }
        final copyId = await NovelCharacters(api).add(gameId, cardId, revision);
        var result = GameCharacterAdd.added;
        final after = await api.listNovelMembers(gameId);
        final copy = after.where((m) => m.id == copyId).firstOrNull;
        if (copy != null &&
            copy.isHost &&
            after.any((m) => m.id != copyId && m.isHost)) {
          await api.setCardMultiCharacterMark(
              copyId, const MultiCharacterMark.multi(seat: CardSeat.member));
          result = GameCharacterAdd.addedAsMember;
        }
        await refresh();
        return result;
      });

  /// Seats a multi-character member. Taking the host seat moves the previous
  /// host to an ordinary seat. Only this 副本's copies change.
  Future<void> setSeat(String memberId, CardSeat seat) => _run(() async {
        final members = await api.listNovelMembers(gameId);
        final member = members.where((m) => m.id == memberId).firstOrNull;
        if (member == null) throw StateError('副本里没有这个角色');
        if (member.multiCharacter?.multiCharacter != true) {
          throw StateError('只有多角色卡能坐主持席位');
        }
        if (seat == CardSeat.host) {
          for (final other in members) {
            if (other.id != memberId && other.isHost) {
              await api.setCardMultiCharacterMark(other.id,
                  const MultiCharacterMark.multi(seat: CardSeat.member));
            }
          }
        }
        await api.setCardMultiCharacterMark(
            memberId, MultiCharacterMark.multi(seat: seat));
        await refresh();
      });

  /// The embedded worldbook a character brings along, which a new story
  /// line must map to a copy private to this 副本.
  Future<String?> managedWorldbookSourceId(String cardId) =>
      api.cardManagedWorldbookId(cardId);

  /// Starts a story line with [memberIds]. [opening] is saved as the first
  /// message, as the preview showed it.
  Future<String> createStoryLine({
    required List<String> memberIds,
    required String name,
    required GameChatOpening opening,
    List<GameChatOpening> openingVersions = const [],
    Map<String, Object?> initialVariables = const {},
    String? openingCardId,
    String? speakerStrategy,
    Map<String, String?>? managedBookSelections,
  }) =>
      _run(() async {
        final created = await api.createSessionFromNovel(
          gameId,
          memberIds: memberIds,
          name: name,
          mode: memberIds.length > 1 ? 'group' : 'single',
          speakerStrategy:
              speakerStrategy ?? defaultGameSpeakerStrategy(memberIds.length),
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
    if (_disposed || busy) throw StateError('副本的操作暂不可用');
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
