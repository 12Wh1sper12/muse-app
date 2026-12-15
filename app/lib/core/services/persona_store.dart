// 玩家设定的本机存储（偏好文件里的一项）。
library;

import 'dart:convert';

import '../persona.dart';
import '../util.dart';
import 'key_store.dart';

const _prefKey = 'player_persona';

/// Reads the saved persona; a missing or unreadable value is the default.
Future<PlayerPersona> readPlayerPersona() async {
  final raw = await KeyStore.readPref(_prefKey);
  if (raw.isEmpty) return const PlayerPersona();
  try {
    return PlayerPersona.fromJson(jsonDecode(raw));
  } catch (e) {
    logSwallowed('readPlayerPersona', e);
    return const PlayerPersona();
  }
}

/// Saves [persona] after trimming it; an empty persona clears the setting.
/// Throws [FormatException] for a field that is too long and [StateError]
/// when the value does not read back.
Future<PlayerPersona> writePlayerPersona(PlayerPersona persona) async {
  final value = persona.normalized();
  final encoded = value == const PlayerPersona() ? '' : jsonEncode(value);
  await KeyStore.writePref(_prefKey, encoded);
  if (await KeyStore.readPref(_prefKey) != encoded) {
    throw StateError('玩家设定没有保存成功');
  }
  return value;
}
