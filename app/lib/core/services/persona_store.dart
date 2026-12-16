// 玩家设定和全局附加指令的本机存储（偏好文件里的同一项）。
//
// 两样都每一轮发给模型，存在一条记录里，回合只读一次偏好（偏好读取在没有
// 替身的测试里很慢，热路径上多一次读取会让时序敏感的测试不稳）。
library;

import 'dart:convert';

import '../persona.dart';
import '../util.dart';
import 'key_store.dart';

const _prefKey = 'player_persona';
const _instructionField = 'global_instruction';

Future<Map<String, dynamic>> _readRecord() async {
  final raw = await KeyStore.readPref(_prefKey);
  if (raw.isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : {};
  } catch (e) {
    logSwallowed('readPromptPreferences', e);
    return {};
  }
}

PromptPreferences _fromRecord(Map<String, dynamic> record) => PromptPreferences(
      player: PlayerPersona.fromJson(record),
      instruction: GlobalInstruction.fromJson(record[_instructionField]),
    );

/// Reads the player persona and the global instruction in one preference
/// read; a missing or unreadable value is the default.
Future<PromptPreferences> readPromptPreferences() async =>
    _fromRecord(await _readRecord());

/// Reads the saved persona; a missing or unreadable value is the default.
Future<PlayerPersona> readPlayerPersona() async =>
    (await readPromptPreferences()).player;

Future<void> _write(PromptPreferences value) async {
  final record = <String, dynamic>{
    if (value.player != const PlayerPersona()) ...value.player.toJson(),
    if (!value.instruction.isEmpty)
      _instructionField: value.instruction.toJson(),
  };
  final encoded = record.isEmpty ? '' : jsonEncode(record);
  await KeyStore.writePref(_prefKey, encoded);
  if (await KeyStore.readPref(_prefKey) != encoded) {
    throw StateError('设定没有保存成功');
  }
}

/// Saves both settings in one write after trimming them. Throws
/// [FormatException] for a field that is too long and [StateError] when the
/// value does not read back.
Future<PromptPreferences> writePromptPreferences(
    PromptPreferences preferences) async {
  final value = PromptPreferences(
    player: preferences.player.normalized(),
    instruction: preferences.instruction.normalized(),
  );
  await _write(value);
  return value;
}

/// Saves [persona] after trimming it and keeps the global instruction; an
/// empty persona clears the persona.
Future<PlayerPersona> writePlayerPersona(PlayerPersona persona) async {
  final current = await readPromptPreferences();
  final saved = await writePromptPreferences(
      PromptPreferences(player: persona, instruction: current.instruction));
  return saved.player;
}
