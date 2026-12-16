import '../core/multi_character.dart';

final class WorkspaceDataChange {
  final bool shelf;
  final bool conversations;

  const WorkspaceDataChange({
    required this.shelf,
    required this.conversations,
  });
}

/// 作品类型（schema v31，`scenarios.kind`）。两类共用同一套结构——私有角色、
/// 世界书、对话——只决定界面外壳和可用功能。术语见 docs/GLOSSARY.md。
enum NovelKind {
  /// 副本：角色扮演（游戏模式）。
  game,

  /// 书：写作（写作模式），另有章节手稿和写作助手。
  book;

  static NovelKind parse(Object? value) => switch (value) {
        'game' => NovelKind.game,
        'book' => NovelKind.book,
        _ => throw FormatException('unknown novel kind: $value'),
      };
}

class NovelSummary {
  final String id, name, description, mode, speakerStrategy;
  final NovelKind kind;
  final String? cover, recentChapter;
  final int conversationCount, cardCount, worldbookCount;
  final DateTime updatedAt;

  const NovelSummary({
    required this.id,
    this.kind = NovelKind.book,
    required this.name,
    required this.description,
    required this.cover,
    required this.mode,
    required this.speakerStrategy,
    required this.conversationCount,
    required this.cardCount,
    required this.worldbookCount,
    required this.recentChapter,
    required this.updatedAt,
  });

  factory NovelSummary.fromRow(Map<String, dynamic> row) => NovelSummary(
        id: row['id'] as String,
        name: row['name'] as String,
        description: row['description'] as String? ?? '',
        kind: NovelKind.parse(row['kind']),
        cover: row['cover'] as String?,
        mode: row['mode']?.toString() ?? 'single',
        speakerStrategy: row['speakerStrategy']?.toString() ?? 'manual',
        conversationCount: row['conversation_count'] as int? ?? 0,
        cardCount: row['card_count'] as int? ?? 0,
        worldbookCount: row['worldbook_count'] as int? ?? 0,
        recentChapter: row['recent_chapter'] as String?,
        updatedAt: DateTime.parse(row['updated_at'] as String),
      );
}

/// 作品内的一个私有角色。从角色库加入的角色是按某个修订复制的独立副本，
/// 之后两边各改各的；[sourceCardId] 记着它从哪张库卡来，作品内新建的为空。
class NovelMember {
  final String id, name;
  final String? avatar, revisionId, sourceCardId, sourceRevisionId;

  /// 这份复制品自己的多角色结论（`extensions.muse`）；没写过时为 null。
  final MultiCharacterMark? multiCharacter;

  const NovelMember({
    required this.id,
    required this.name,
    required this.avatar,
    required this.revisionId,
    required this.sourceCardId,
    required this.sourceRevisionId,
    this.multiCharacter,
  });

  bool get copiedFromLibrary => sourceCardId != null;

  /// 在副本里坐主持席位：多角色卡且席位是主持。
  bool get isHost =>
      multiCharacter?.multiCharacter == true &&
      multiCharacter?.seat == CardSeat.host;
}

class NovelChapterListItem {
  final String id, novelId, volume, title;
  final bool confirmed;
  final int revision, sort;
  final DateTime createdAt, updatedAt;

  const NovelChapterListItem({
    required this.id,
    required this.novelId,
    required this.volume,
    required this.title,
    required this.confirmed,
    required this.revision,
    required this.sort,
    required this.createdAt,
    required this.updatedAt,
  });
}

class CardReference {
  final String id, name;

  const CardReference({required this.id, required this.name});
}

enum CardDeleteStatus { deleted, referenced, notFound }

class CardDeleteResult {
  final CardDeleteStatus status;
  final List<CardReference> referencingSessions;

  const CardDeleteResult.deleted()
      : status = CardDeleteStatus.deleted,
        referencingSessions = const [];

  CardDeleteResult.referenced(Iterable<CardReference> refs)
      : status = CardDeleteStatus.referenced,
        referencingSessions = List.unmodifiable(refs);

  const CardDeleteResult.notFound()
      : status = CardDeleteStatus.notFound,
        referencingSessions = const [];
}

class CardDetailView {
  final String id, name;
  final String? novelId, avatar, currentRevisionId, sourceStatus;
  final Map<String, dynamic> data;

  CardDetailView({
    required this.id,
    required this.name,
    this.novelId,
    this.avatar,
    this.currentRevisionId,
    this.sourceStatus,
    required Map<String, dynamic> data,
  }) : data = _freezeMap(data);

  static Map<String, dynamic> _freezeMap(Map<String, dynamic> map) =>
      Map.unmodifiable(map.map((key, value) => MapEntry(key, _freeze(value))));

  static Object? _freeze(Object? value) {
    if (value is Map<String, dynamic>) return _freezeMap(value);
    if (value is List) return List<Object?>.unmodifiable(value.map(_freeze));
    return value;
  }

  String _text(String key) => data[key]?.toString() ?? '';

  String get description => _text('description');
  String get personality => _text('personality');
  String get scenario => _text('scenario');
  String get firstMes => _text('first_mes');
  String get privateText => _text('private');
  String get defaultModelId => _text('default_model_id');
  List<String> get alternateGreetings {
    final greetings = data['alternate_greetings'];
    return greetings is List
        ? List.unmodifiable(greetings.map((value) => value.toString()))
        : const [];
  }

  String get mesExample => _text('mes_example');
  String get systemPrompt => _text('system_prompt');
  String get postHistoryInstructions => _text('post_history_instructions');
  String get creator => _text('creator');
  String get characterVersion => _text('character_version');
  String get creatorNotes => _text('creator_notes');
}
