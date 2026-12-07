import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/story_line.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;

  const mainActor = '{"actors":{"hero":{"hp":100}}}';
  const altActor = '{"actors":{"hero":{"hp":50}}}';
  const mainDirector =
      '{"plan_status":"running","director_plan":"latest main"}';
  const altDirector = '{"plan_status":"ready","director_plan":"saved alt"}';
  const overrides = {
    'director': {'enabled': true, 'review_interval': 7},
    'actor_state_enabled': true,
  };
  const relationships = [
    {'from': 'hero', 'to': 'friend', 'affinity': 20}
  ];

  setUp(() async {
    await Engine.initForTesting();
    db = Engine.instance.db;
    api = ApiClient();
  });

  tearDown(Engine.reset);

  Future<void> seed({String current = 'main'}) async {
    const lines = [
      StoryLine(
        id: 'main',
        name: 'Main',
        createdAt: '2026-01-01',
        actorStateSnapshot: '{"actors":{"hero":{"hp":1}}}',
        directorSnapshot: '{"plan_status":"idle","director_plan":"stale main"}',
      ),
      StoryLine(
        id: 'alt',
        name: 'Alternate',
        createdAt: '2026-01-02',
        actorStateSnapshot: altActor,
        directorSnapshot: altDirector,
      ),
      StoryLine(id: 'empty', name: 'Empty', createdAt: '2026-01-03'),
    ];
    for (final sid in ['s1', 'other']) {
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: sid,
            name: Value('Session $sid'),
            memory: const Value('untouched memory'),
            worldbookState: const Value('{"counter":8}'),
            actorState: Value(current == 'main' ? mainActor : altActor),
            storyLines: Value(encodeStoryLineState(
                StoryLineState(currentId: current, lines: lines))),
            gameEngineConfig: Value(jsonEncode({
              'config_overrides': overrides,
              'runtime': {
                'director':
                    jsonDecode(current == 'main' ? mainDirector : altDirector),
                'relationships': relationships,
              },
            })),
          ));
    }
  }

  // Compare every column, including the raw snapshot/config JSON, on failure.
  Future<Conversation> row(String sid) =>
      (db.select(db.conversations)..where((t) => t.id.equals(sid))).getSingle();

  Future<void> failDirectorWrite() => db.customStatement(
      "CREATE TRIGGER fail_story_director BEFORE UPDATE OF game_engine_config "
      "ON conversations WHEN NEW.id = 's1' "
      "BEGIN SELECT RAISE(ABORT, 'story director write fault'); END");

  Future<void> expectActive(String id, String? actor, String? director) async {
    final active = await row('s1');
    expect(decodeStoryLineState(active.storyLines).currentId, id);
    expect(active.actorState, actor);
    final structure = decodeGameEngineColumn(active.gameEngineConfig);
    expect(structure['runtime']['director'],
        director == null ? isEmpty : jsonDecode(director));
    expect(structure['config_overrides'], overrides);
    expect(structure['runtime']['relationships'], relationships);
  }

  test(
      'switch rolls back the whole conversation on director failure, retries '
      'and preserves latest snapshots on round trip', () async {
    await seed();
    final before = await row('s1');
    final otherBefore = await row('other');
    await failDirectorWrite();

    await expectLater(
        api.switchStoryLineInSession('s1', 'alt'),
        throwsA(predicate(
            (e) => e.toString().contains('story director write fault'))));
    expect(await row('s1'), before);
    expect(await row('other'), otherBefore);

    await db.customStatement('DROP TRIGGER fail_story_director');
    await api.switchStoryLineInSession('s1', 'alt');
    await expectActive('alt', altActor, altDirector);
    final savedMain =
        getStoryLineSnapshot(await api.getStoryLineState('s1'), 'main');
    expect(savedMain.actorStateJson, mainActor);
    expect(jsonDecode(savedMain.directorJson!), jsonDecode(mainDirector));

    const latestAltActor = '{"actors":{"hero":{"hp":37}}}';
    const latestAltDirector =
        '{"plan_status":"running","director_plan":"latest alt"}';
    await (db.update(db.conversations)..where((t) => t.id.equals('s1')))
        .write(const ConversationsCompanion(actorState: Value(latestAltActor)));
    await restoreDirectorRuntimeFromJson(db, 's1', latestAltDirector);
    await api.switchStoryLineInSession('s1', 'main');
    await expectActive('main', mainActor, mainDirector);
    final savedAlt =
        getStoryLineSnapshot(await api.getStoryLineState('s1'), 'alt');
    expect(savedAlt.actorStateJson, latestAltActor);
    expect(jsonDecode(savedAlt.directorJson!), jsonDecode(latestAltDirector));
    await api.switchStoryLineInSession('s1', 'alt');
    await expectActive('alt', latestAltActor, latestAltDirector);
    expect(await row('other'), otherBefore);
  });

  test(
      'delete current rolls back line removal and state on director failure, '
      'then the same request restores main', () async {
    await seed();
    await api.switchStoryLineInSession('s1', 'alt');
    final before = await row('s1');
    final otherBefore = await row('other');
    await failDirectorWrite();

    await expectLater(
        api.deleteStoryLineInSession('s1', 'alt'),
        throwsA(predicate(
            (e) => e.toString().contains('story director write fault'))));
    expect(await row('s1'), before);
    expect(await row('other'), otherBefore);

    await db.customStatement('DROP TRIGGER fail_story_director');
    await api.deleteStoryLineInSession('s1', 'alt');
    await expectActive('main', mainActor, mainDirector);
    final state = await api.getStoryLineState('s1');
    expect(state.lines.map((line) => line.id), ['main', 'empty']);
    expect(
        state.lines.map((line) => line.toJson()),
        decodeStoryLineState(before.storyLines)
            .lines
            .where((line) => line.id != 'alt')
            .map((line) => line.toJson()));
    expect(await row('other'), otherBefore);
  });

  test('same line, missing session/line and deleting main preserve state',
      () async {
    await seed();
    final before = await row('s1');
    final otherBefore = await row('other');
    await failDirectorWrite();
    await api.switchStoryLineInSession('s1', 'main');
    await api.switchStoryLineInSession('s1', 'missing');
    await api.switchStoryLineInSession('missing', 'alt');
    await api.deleteStoryLineInSession('s1', 'main');
    await api.deleteStoryLineInSession('s1', 'missing');
    await api.deleteStoryLineInSession('missing', 'alt');
    expect(await row('s1'), before);
    expect(await row('other'), otherBefore);
    expect(await db.select(db.conversations).get(), hasLength(2));
  });

  test('deleting a noncurrent line only removes that line and its snapshots',
      () async {
    await seed();
    final before = await row('s1');
    final otherBefore = await row('other');
    await failDirectorWrite();
    await api.deleteStoryLineInSession('s1', 'alt');
    final state = decodeStoryLineState(before.storyLines);
    final expected = before.copyWith(
        storyLines: Value(encodeStoryLineState(StoryLineState(
            currentId: state.currentId,
            lines: state.lines.where((line) => line.id != 'alt').toList()))));
    expect(await row('s1'), expected);
    expect(await row('other'), otherBefore);
  });

  test('switching to an empty snapshot clears active actor and director',
      () async {
    await seed();
    await api.switchStoryLineInSession('s1', 'empty');
    await expectActive('empty', null, null);
    await api.switchStoryLineInSession('s1', 'main');
    await expectActive('main', mainActor, mainDirector);
  });
}
