// 玩家设定：{{user}} 用的名字，以及发给模型的自我介绍（酒馆的 persona）。
//
// 全局一份，和全局附加指令存在本机偏好的同一条记录里（不进数据库，也不进
// 备份），读写见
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

/// 全局附加指令（酒馆的"全局作者注"）：每一轮都按深度插进聊天记录，所有书和
/// 副本共用。和玩家设定存在同一条偏好记录里，一轮只读一次。
class GlobalInstruction {
  static const defaultDepth = 4;
  static const maxDepth = 100;
  static const maxContentLength = 4000;

  final String content;

  /// 从最新一条消息往前数，插在第几条之前；0 表示放在最后。
  final int depth;

  const GlobalInstruction({this.content = '', this.depth = defaultDepth});

  bool get isEmpty => content.trim().isEmpty;

  /// Trimmed copy; throws [FormatException] when it is too long or the depth
  /// is out of range.
  GlobalInstruction normalized() {
    final c = content.trim();
    if (c.length > maxContentLength) {
      throw const FormatException('附加指令太长');
    }
    if (depth < 0 || depth > maxDepth) {
      throw const FormatException('插入深度要在 0 到 $maxDepth 之间');
    }
    return GlobalInstruction(content: c, depth: depth);
  }

  Map<String, dynamic> toJson() => {'content': content, 'depth': depth};

  /// Lenient: anything unreadable falls back to the defaults.
  factory GlobalInstruction.fromJson(Object? json) {
    if (json is! Map) return const GlobalInstruction();
    final content = json['content'];
    final depth = json['depth'];
    return GlobalInstruction(
      content: content is String ? content : '',
      depth: depth is num
          ? depth.toInt().clamp(0, maxDepth)
          : defaultDepth,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GlobalInstruction &&
      other.content == content &&
      other.depth == depth;

  @override
  int get hashCode => Object.hash(content, depth);
}

/// 每一轮发给模型前读一次的本机偏好：玩家设定和全局附加指令。
class PromptPreferences {
  final PlayerPersona player;
  final GlobalInstruction instruction;

  const PromptPreferences({
    this.player = const PlayerPersona(),
    this.instruction = const GlobalInstruction(),
  });
}
