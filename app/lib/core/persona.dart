// 玩家设定：{{user}} 用的名字，以及发给模型的自我介绍（酒馆的 persona）。
//
// 全局一份，存在本机偏好里（不进数据库，也不进备份），读写见
// services/persona_store.dart。作品里单独的玩家设定留给新的写作 / 游戏界面。
library;

class PlayerPersona {
  /// Name used in prompts when the player has not set one.
  static const defaultName = '玩家';

  /// Name used in a story's opening text when the player has not set one:
  /// the opening speaks to the reader directly.
  static const openingFallbackName = '你';

  static const maxNameLength = 40;
  static const maxDescriptionLength = 4000;

  final String name;
  final String description;

  const PlayerPersona({this.name = '', this.description = ''});

  bool get hasName => name.trim().isNotEmpty;

  /// The name {{user}} stands for in prompts.
  String get promptName => hasName ? name.trim() : defaultName;

  /// The name {{user}} stands for in an opening shown to the player.
  String get openingName => hasName ? name.trim() : openingFallbackName;

  /// Trimmed copy; throws [FormatException] when a field is too long.
  PlayerPersona normalized() {
    final n = name.trim();
    final d = description.trim();
    if (n.length > maxNameLength) {
      throw const FormatException('玩家名字太长');
    }
    if (d.length > maxDescriptionLength) {
      throw const FormatException('玩家设定太长');
    }
    return PlayerPersona(name: n, description: d);
  }

  Map<String, dynamic> toJson() => {'name': name, 'description': description};

  /// Lenient: anything that is not text reads as empty.
  factory PlayerPersona.fromJson(Object? json) {
    if (json is! Map) return const PlayerPersona();
    final name = json['name'];
    final description = json['description'];
    return PlayerPersona(
      name: name is String ? name : '',
      description: description is String ? description : '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PlayerPersona &&
      other.name == name &&
      other.description == description;

  @override
  int get hashCode => Object.hash(name, description);
}
