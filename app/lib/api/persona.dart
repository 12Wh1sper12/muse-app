part of '../api.dart';

/// 玩家设定（{{user}} 的名字与自我介绍）。全局一份，存在本机偏好里。
extension ApiPersona on ApiClient {
  Future<PlayerPersona> playerPersona() => persona_store.readPlayerPersona();

  /// Trims and saves [persona]; an empty persona clears it. Throws
  /// [FormatException] for a field that is too long.
  Future<PlayerPersona> savePlayerPersona(PlayerPersona persona) =>
      persona_store.writePlayerPersona(persona);
}
