import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/turn_working_copy.dart';

import 'support/turn_live_fixture.dart';

void main() {
  late AppDatabase db;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await seedTurnLiveFixture(db, messageCount: 2, memoryCount: 1);
    await db.customStatement(
        'UPDATE conversations SET member_ids = ? WHERE id = ?',
        ['["c2"]', 's1']);
  });
  tearDown(() => db.close());

  Future<TurnWorkingCopy> capture() async {
    final copy = await TurnWorkingCopy.capture(db,
        sessionId: 's1',
        storyLineId: 'main',
        cards: {
          'c2': {'name': 'c2'}
        });
    addTearDown(copy.close);
    return copy;
  }

  test(
      'unchanged departed member history and memory allow current member writes',
      () async {
    final beforeMemories = await db.select(db.memories).get();
    final copy = await capture();
    await copy.db.into(copy.db.messages).insert(MessagesCompanion.insert(
        id: 'current',
        sessionId: 's1',
        role: 'assistant',
        characterId: const Value('c2'),
        content: const Value('Current member reply')));
    final patch = await copy.freeze();
    await patch.apply(db);
    expect(await db.select(db.messages).get(), hasLength(3));
    expect(await db.select(db.memories).get(), beforeMemories);
  });

  test('departed memory permits only nonnegative retrieval access increments',
      () async {
    await db.customStatement(
        'UPDATE memories SET importance_dims = ? WHERE id = ?',
        ['{"access_count":2,"custom":"keep"}', 'memory-0']);
    final copy = await capture();
    await copy.db.customStatement(
        'UPDATE memories SET importance_dims = ? WHERE id = ?',
        ['{"access_count":3,"custom":"keep"}', 'memory-0']);
    final patch = await copy.freeze();
    await patch.apply(db);
    final row = await (db.select(db.memories)
          ..where((t) => t.id.equals('memory-0')))
        .getSingle();
    expect(row.importanceDims, '{"access_count":3,"custom":"keep"}');
  });

  for (final dims in [
    '{"access_count":1,"custom":"keep"}',
    '{"access_count":3,"custom":"changed"}',
    '{"access_count":3,"custom":"keep","new":true}'
  ]) {
    test(
        'departed memory rejects count rollback or other dimension changes: $dims',
        () async {
      await db.customStatement(
          'UPDATE memories SET importance_dims = ? WHERE id = ?',
          ['{"access_count":2,"custom":"keep"}', 'memory-0']);
      final before = await liveBusinessRows(db);
      final copy = await capture();
      await copy.db.customStatement(
          'UPDATE memories SET importance_dims = ? WHERE id = ?',
          [dims, 'memory-0']);
      await expectLater(
          copy.freeze(), throwsA(isA<TurnWorkingCopyScopeException>()));
      expect(await liveBusinessRows(db), before);
    });
  }

  for (final table in ['messages', 'memories']) {
    for (final operation in ['insert', 'update', 'delete']) {
      test('departed member $table $operation is rejected', () async {
        final before = await liveBusinessRows(db);
        final copy = await capture();
        final id = table == 'messages' ? 'history-1' : 'memory-0';
        if (operation == 'insert') {
          if (table == 'messages') {
            await copy.db.into(copy.db.messages).insert(
                MessagesCompanion.insert(
                    id: 'unauthorized',
                    sessionId: 's1',
                    role: 'assistant',
                    characterId: const Value('c1'),
                    content: const Value('Unauthorized')));
          } else {
            await copy.db.into(copy.db.memories).insert(
                MemoriesCompanion.insert(
                    id: 'unauthorized',
                    sessionId: 's1',
                    characterId: const Value('c1'),
                    content: const Value('Unauthorized')));
          }
        } else if (operation == 'update') {
          await copy.db.customStatement(
              'UPDATE $table SET content = ? WHERE id = ?',
              ['Unauthorized', id]);
        } else {
          await copy.db
              .customStatement('DELETE FROM $table WHERE id = ?', [id]);
        }
        await expectLater(
            copy.freeze(), throwsA(isA<TurnWorkingCopyScopeException>()));
        expect(await liveBusinessRows(db), before);
      });
    }
  }
}
