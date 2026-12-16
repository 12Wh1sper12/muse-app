part of '../api.dart';

/// 玩家设定（{{user}} 的名字与自我介绍）和全局附加指令。全局一份，存在本机
/// 偏好的同一条记录里。
extension ApiPersona on ApiClient {
  Future<PlayerPersona> playerPersona() => persona_store.readPlayerPersona();

  /// Trims and saves [persona]; an empty persona clears it. Throws
  /// [FormatException] for a field that is too long.
  Future<PlayerPersona> savePlayerPersona(PlayerPersona persona) =>
      persona_store.writePlayerPersona(persona);

  /// The persona and the global instruction, read together.
  Future<PromptPreferences> promptPreferences() =>
      persona_store.readPromptPreferences();

  /// Trims and saves both in one write. Throws [FormatException] for a field
  /// that is too long or a depth out of range.
  Future<PromptPreferences> savePromptPreferences(
          PromptPreferences preferences) =>
      persona_store.writePromptPreferences(preferences);
}
