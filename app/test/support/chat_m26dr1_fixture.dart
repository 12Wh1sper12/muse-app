// Independent synthetic data only; production main does not import this file.
import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/story_line.dart';
import 'package:muse_app/core/db/app_database.dart';

const snapshotEventId = 'm26dr1-defined-event';
const snapshotActorA =
    '{"actors":{"hero":{"hp":81}},"future_actor":[null,true]}';
const snapshotActorB = '{"actors":{"hero":{"hp":42}}}';

Map<String, dynamic> snapshotRuntimeA() => {
      'author_notes': 'M26DR1 A作者笔记',
      'world_state': 'M26DR1 A灯塔',
      'plan_status': 'running',
      'event_status': {snapshotEventId: 'active'},
      'future_director': {
        'nested': [
          null,
          true,
          7,
          1.25,
          'M26DR1',
          {'keep': false}
        ]
      },
      'future_null': null,
    };
Map<String, dynamic> snapshotRuntimeB() => {
      'author_notes': 'M26DR1 B独立笔记',
      'world_state': 'M26DR1 B庭院',
      'event_status': {snapshotEventId: 'planted'},
      'future_director': {
        'B': [false, null, 9]
      },
    };

class SnapshotAcceptanceData {
  final String session, lineB, invalidLine;
  final List<String> members;
  const SnapshotAcceptanceData(
      this.session, this.lineB, this.invalidLine, this.members);
}

Future<SnapshotAcceptanceData> createSnapshotAcceptanceFixture(
    ApiClient api, AppDatabase db) async {
  final members = <String>[];
  for (final name in ['守灯人', '引路人']) {
    final card = await api.createCard({'name': 'M26DR1 $name'});
    members.add(card['id'] as String);
  }
  final session = (await api.createSession(
          mode: 'group', memberIds: members, name: 'M26DR1 · 导演快照'))
      .id;
  final lineB = await api.createStoryLineInSession(session, 'M26DR1 B庭院');
  final invalid = await api.createStoryLineInSession(session, 'M26DR1 无法核实');
  var state = await api.getStoryLineState(session);
  state = saveStoryLineSnapshot(state, lineB,
      actorStateJson: snapshotActorB,
      directorJson: jsonEncode(snapshotRuntimeB()));
  state = saveStoryLineSnapshot(state, invalid,
      actorStateJson: '{"do_not_adopt":true}',
      directorJson: '{"future_only":{"keep":[null,true]}}');
  await (db.update(db.conversations)..where((t) => t.id.equals(session))).write(
      ConversationsCompanion(
          storyLines: Value(encodeStoryLineState(state)),
          actorState: const Value(snapshotActorA),
          params:
              const Value('{"temperature":0.4,"future_m26dr1":[null,true,7]}'),
          worldbookState: const Value('{"sticky":{"m26dr1":7}}'),
          gameEngineConfig: Value(jsonEncode({
            'config_overrides': {
              'director': {
                'enabled': false,
                'events': [
                  {
                    'id': snapshotEventId,
                    'name': 'M26DR1 已定义事件',
                    'enabled': true
                  }
                ],
              }
            },
            'runtime': {
              'director': snapshotRuntimeA(),
              'relationships': [
                {'from': members.first, 'to': members.last}
              ],
              'future_runtime': {
                'keep': [null, true, 7]
              },
            }
          }))));
  for (final pair in [
    ('main', 'user', 'M26DR1 A原始用户消息'),
    ('main', 'assistant', 'M26DR1 A原始合成回复'),
    (lineB, 'user', 'M26DR1 B原始用户消息')
  ]) {
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'm26dr1-$session-${pair.$1}-${pair.$2}',
        sessionId: session,
        storyLineId: Value(pair.$1),
        role: pair.$2,
        content: Value(pair.$3)));
  }
  return SnapshotAcceptanceData(session, lineB, invalid, members);
}
