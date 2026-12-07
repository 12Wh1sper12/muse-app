import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:muse_app/core/db/app_database.dart';

Future<void> seedTurnLiveFixture(AppDatabase db,
    {int messageCount = 0,
    int memoryCount = 0,
    String memoryEmbedding = '[1,0]'}) async {
  await db.into(db.scenarios).insert(ScenariosCompanion.insert(
      id: 'task5-novel',
      name: 'Task 5 isolated novel',
      data: const Value('{"version":2,"name":"Task 5 isolated novel"}')));
  for (final c in ['c1', 'c2']) {
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
        id: c,
        name: c,
        data: Value(jsonEncode({
          'name': c,
          'description':
              'You are a fictional guide. Answer only the user question, briefly.',
          'first_mes': ''
        })),
        novelId: const Value('task5-novel')));
  }
  for (final sid in ['s1', 's2', 'source']) {
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
        id: sid,
        novelId: const Value('task5-novel'),
        name: Value(sid),
        mode: const Value('group'),
        memberIds: const Value('["c1","c2"]'),
        speakerStrategy: const Value('all'),
        storyLines: const Value(
            '{"current_id":"main","lines":[{"id":"main","name":"Main","created_at":1}]}')));
  }
  await db.into(db.memories).insert(MemoriesCompanion.insert(
      id: 'shared',
      sessionId: 'source',
      characterId: const Value('c1'),
      content: const Value('A useful shared memory'),
      embedding: const Value('[1,0]'),
      importanceDims: const Value('{"access_count":10,"custom":"keep"}')));
  for (var i = 0; i < messageCount; i++) {
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'history-$i',
        sessionId: 's1',
        role: i.isEven ? 'user' : 'assistant',
        content: Value(
            'History $i: ${List.filled(8, "The party traveled through an old city and discussed the next safe route.").join(" ")}'),
        characterId: const Value('c1'),
        storyLineId: const Value('main'),
        createdAt: Value(DateTime.fromMillisecondsSinceEpoch(1000 + i))));
  }
  for (var i = 0; i < memoryCount; i++) {
    await db.into(db.memories).insert(MemoriesCompanion.insert(
        id: 'memory-$i',
        sessionId: 's1',
        characterId: const Value('c1'),
        content: Value('Memory $i describes a previous event in the city.'),
        embedding: Value(memoryEmbedding),
        importanceDims: const Value('{"access_count":0,"importance":0.5}')));
  }
}

Future<Map<String, Object?>> liveBusinessRows(AppDatabase db) async => {
      for (final table in [
        'conversations',
        'character_cards',
        'scenarios',
        'messages',
        'memories',
        'usage_stats'
      ])
        table: (await db.customSelect('SELECT * FROM $table ORDER BY id').get())
            .map((r) => r.data)
            .toList(),
    };
