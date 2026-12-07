import 'dart:convert';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/story_line.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/turn_commit_buffer.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';
import 'package:muse_app/core/turn_working_copy.dart';

void main() {
  late AppDatabase db;
  late TurnRepository repository;
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TurnRepository(db);
  });
  tearDown(() => db.close());

  for (final point in const [
    'conversation',
    'memory',
    'usage',
    'effect',
    'session_revision',
    'story_revision',
    'run',
    'attempt',
    'event',
  ]) {
    test(
        '$point failure rolls back all business rows and retries the same buffer',
        () async {
      await seedBusinessSession(db);
      final before = await businessRows(db);
      final prepared = await prepareBusiness(db, repository);
      expect(await businessRows(db), before,
          reason: 'provider staging cannot write live business tables');
      await db.customStatement(_failureTrigger(point));
      await expectLater(prepared.commit(), throwsA(isA<Exception>()));
      expect(await businessRows(db), before);
      expect(
          await repository.currentRevision(
              sessionId: 'session', storyLineId: 'line-b'),
          prepared.run.baseRevision);
      expect((await repository.getRun('run'))!.phase, TurnRunPhase.committing);
      expect(
          (await repository.getEffect(
              'run', prepared.buffer.businessPatch!.effectId))!['status'],
          'staged');
      expect(
          (await repository.readEvents('run'))
              .where((e) => e.kind == TurnEventKind.turnCompleted),
          isEmpty);
      await db.customStatement('DROP TRIGGER fail_commit');
      final retried = await prepared.commit();
      expect(retried.didCommit, isTrue);
      final committedRows = await businessRows(db);
      final replay = await prepared.commit();
      expect(replay.committedRevision, retried.committedRevision);
      expect(await businessRows(db), committedRows);
      expect(await db.select(db.messages).get(), hasLength(1));
      expect(await db.select(db.usageStats).get(), hasLength(1));
      final memories = await db.select(db.memories).get();
      expect(memories, hasLength(2));
      expect(memories.singleWhere((r) => r.id == 'memory-session').isSuperseded,
          isTrue);
      expect(memories.singleWhere((r) => r.id == 'new-memory-run').prevId,
          'memory-session');
      final session = await sessionRow(db, 'session');
      expect(session.memory, 'new summary');
      expect(session.rotationIndex, 1);
      expect(decodeStoryLineState(session.storyLines).current.directorSnapshot,
          await currentRuntimeDirectorJson(db, 'session'));
    });
  }

  test('CAS revision conflict applies no business patch', () async {
    await seedBusinessSession(db);
    final prepared = await prepareBusiness(db, repository);
    final before = await businessRows(db);
    await db.customStatement(
        "UPDATE turn_session_revisions SET revision = revision + 1 WHERE session_id = 'session'");
    final result = await prepared.commit();
    expect(result.status, TurnCommitStatus.revisionConflict);
    expect(await businessRows(db), before);
    expect((await repository.getRun('run'))!.errorCode, 'revision_conflict');
    expect((await repository.readEvents('run')).last.kind,
        TurnEventKind.turnConflicted);
  });

  for (final replacement in ['missing', 'message_only']) {
    test('$replacement buffer cannot commit a staged business effect',
        () async {
      await seedBusinessSession(db);
      final prepared = await prepareBusiness(db, repository);
      final before = await businessRows(db);
      await expectLater(
          repository.commit(
              runId: 'run',
              ownerId: 'owner',
              attemptId: 'attempt',
              baseRevision: prepared.run.baseRevision,
              messageBuffer: replacement == 'missing'
                  ? null
                  : TurnCommitBuffer(
                      sessionId: 'session', storyLineId: 'line-b')),
          throwsA(isA<TurnRepositoryScopeException>()));
      expect(await businessRows(db), before);
      expect(
          (await repository.getEffect(
              'run', prepared.buffer.businessPatch!.effectId))!['status'],
          'staged');
      await prepared.commit();
      expect(await db.select(db.usageStats).get(), hasLength(1));
    });
  }

  test('old snapshot cannot be rebound to a new run with advanced revisions',
      () async {
    await seedBusinessSession(db);
    final old = await prepareBusiness(db, repository);
    await repository.markCancelled(
        runId: 'run', ownerId: 'owner', attemptId: 'attempt');
    await db.customStatement(
        "UPDATE turn_session_revisions SET revision = revision + 1 WHERE session_id = 'session'");
    final next = await repository.acquire(
        sessionId: 'session',
        storyLineId: 'line-b',
        runId: 'next',
        ownerId: 'owner');
    await repository.startAttempt(
        runId: 'next', ownerId: 'owner', attemptId: 'attempt');
    await repository.stageEffect(
        old.buffer.businessPatch!.effect('next', 'attempt'),
        ownerId: 'owner');
    await repository.beginCommit(
        runId: 'next', ownerId: 'owner', attemptId: 'attempt');
    final before = await businessRows(db);
    await expectLater(
        repository.commit(
            runId: 'next',
            ownerId: 'owner',
            attemptId: 'attempt',
            baseRevision: next.baseRevision,
            messageBuffer: old.buffer),
        throwsA(isA<TurnRepositoryScopeException>()));
    expect(await businessRows(db), before);
  });

  test('expired lease cannot apply frozen business patch', () async {
    await seedBusinessSession(db);
    final prepared = await prepareBusiness(db, repository);
    final before = await businessRows(db);
    await db.customStatement(
        "UPDATE turn_runs SET lease_expires_at = 0 WHERE run_id = 'run'");
    await expectLater(prepared.commit(), throwsA(isA<TurnStaleRunException>()));
    expect(await businessRows(db), before);
    await repository.recoverOnStartup();
    expect((await repository.getRun('run'))!.phase, TurnRunPhase.failed);
    expect(
        (await repository.getEffect(
            'run', prepared.buffer.businessPatch!.effectId))!['status'],
        'abandoned');
    await expectLater(
        repository.acquire(
            sessionId: 'session',
            storyLineId: 'line-b',
            runId: 'run',
            ownerId: 'owner'),
        throwsA(isA<TurnStaleRunException>()));
  });

  for (final retain in [false, true]) {
    test(
        'new attempt retain=$retain cannot carry abandoned effects into commit',
        () async {
      await seedBusinessSession(db);
      final prepared = await prepareBusiness(db, repository);
      await repository.markFailed(
          runId: 'run',
          ownerId: 'owner',
          attemptId: 'attempt',
          errorCode: 'commit_error',
          retainStagedEffects: true);
      if (!retain) {
        await db.customStatement(
            "UPDATE turn_effects SET status = 'abandoned' WHERE run_id = 'run'");
      }
      await repository.startAttempt(
          runId: 'run',
          ownerId: 'owner',
          attemptId: 'second',
          reuseStagedEffects: retain);
      if (retain) {
        expect(
            (await repository.getEffect(
                'run', prepared.buffer.businessPatch!.effectId))!['attempt_id'],
            'second');
      } else {
        expect(
            await repository.getEffect(
                'run', prepared.buffer.businessPatch!.effectId),
            isNull);
      }
      final prior = await repository.readEvents('run');
      final machine = TurnRunMachine.create(
          runId: 'run',
          sessionId: 'session',
          storyLineId: 'line-b',
          baseRevision: prepared.run.baseRevision,
          initialSequence: prior.last.sequence + 1);
      machine.start('second');
      final effect = prepared.buffer.businessPatch!.effect('run', 'second');
      machine.stageEffect(effect);
      await repository.stageEffect(effect, ownerId: 'owner');
      machine.beginCommit();
      await repository.beginCommit(
          runId: 'run', ownerId: 'owner', attemptId: 'second');
      await repository.appendEvents(machine.events);
      final result = await repository.commit(
          runId: 'run',
          ownerId: 'owner',
          attemptId: 'second',
          baseRevision: prepared.run.baseRevision,
          messageBuffer: prepared.buffer,
          buildTerminalEvents: (_, committed) =>
              machine.previewCommittedEvents(committed!));
      expect(result.effectIds, [effect.effectId]);
      expect(await db.select(db.messages).get(), hasLength(1));
      expect(await db.select(db.usageStats).get(), hasLength(1));
    });
  }

  test('commit refuses an abandoned effect before any business application',
      () async {
    await seedBusinessSession(db);
    final prepared = await prepareBusiness(db, repository);
    final before = await businessRows(db);
    await db.customStatement(
        "UPDATE turn_effects SET status = 'abandoned' WHERE run_id = 'run'");
    await expectLater(
        prepared.commit(), throwsA(isA<TurnRepositoryScopeException>()));
    expect(await businessRows(db), before);
  });

  for (final change in const [
    'session_delete',
    'line_switch',
    'member_change',
    'session_config',
    'novel_config',
    'card_delete',
    'card_owner',
    'book_delete',
    'book_owner',
    'book_content',
    'memory_insert',
    'message_insert',
  ]) {
    test(
        '$change without revision bump rejects snapshot and preserves competing edit',
        () async {
      await seedBusinessSession(db, novelId: 'novel', withBook: true);
      final prepared = await prepareBusiness(db, repository);
      await _changeInput(db, change);
      final edited = await businessRows(db);
      await expectLater(
          prepared.commit(), throwsA(isA<TurnSnapshotConflictException>()));
      expect(await businessRows(db), edited);
      expect(
          await repository.currentRevision(
              sessionId: 'session', storyLineId: 'line-b'),
          prepared.run.baseRevision);
    });
  }

  test(
      'two sessions merge shared access deltas and preserve new unknown dimensions',
      () async {
    await seedBusinessSession(db, novelId: 'novel');
    await seedBusinessSession(db, id: 'other', novelId: 'novel');
    await seedBusinessSession(db, id: 'source', novelId: 'novel');
    final first = await prepareBusiness(db, repository,
        runId: 'run-a', accessShared: 'memory-source');
    final second = await prepareBusiness(db, repository,
        sessionId: 'other', runId: 'run-b', accessShared: 'memory-source');
    await (db.update(db.memories)..where((t) => t.id.equals('memory-source')))
        .write(const MemoriesCompanion(
            importanceDims:
                Value('{"access_count":0,"future":{"revision":3}}')));
    await Future.wait([first.commit(), second.commit()]);
    final memory = await (db.select(db.memories)
          ..where((t) => t.id.equals('memory-source')))
        .getSingle();
    expect(jsonDecode(memory.importanceDims), {
      'access_count': 2,
      'future': {'revision': 3}
    });
    final committed = await businessRows(db);
    await first.commit();
    await second.commit();
    expect(await businessRows(db), committed);
    expect(await db.select(db.usageStats).get(), hasLength(2));
  });

  test(
      'shared access merge rolls back on terminal SQL failure and retries once',
      () async {
    await seedBusinessSession(db, novelId: 'novel');
    await seedBusinessSession(db, id: 'source', novelId: 'novel');
    final prepared =
        await prepareBusiness(db, repository, accessShared: 'memory-source');
    final before = await businessRows(db);
    await db.customStatement(_failureTrigger('event'));
    await expectLater(prepared.commit(), throwsA(isA<Exception>()));
    expect(await businessRows(db), before);
    await db.customStatement('DROP TRIGGER fail_commit');
    await prepared.commit();
    final memory = await (db.select(db.memories)
          ..where((t) => t.id.equals('memory-source')))
        .getSingle();
    expect(jsonDecode(memory.importanceDims)['access_count'], 1);
    final committed = await businessRows(db);
    await prepared.commit();
    expect(await businessRows(db), committed);
  });

  test(
      'capture replaces a stale caller card and collects its current mounted book',
      () async {
    await seedBusinessSession(db, novelId: 'novel');
    await db.into(db.worldbooks).insert(WorldbooksCompanion.insert(
        id: 'fresh-book', name: 'Fresh', novelId: const Value('novel')));
    await (db.update(db.characterCards)..where((t) => t.id.equals('c1'))).write(
        const CharacterCardsCompanion(
            data:
                Value('{"name":"Latest One","worldbook_ids":["fresh-book"]}')));
    final copy = await TurnWorkingCopy.capture(db,
        sessionId: 'session',
        storyLineId: 'line-b',
        cards: const {
          'c1': {
            'name': 'Old One',
            'worldbook_ids': ['deleted-book']
          },
        });
    try {
      expect(copy.cards['c1']!['name'], 'Latest One');
      expect(copy.cards['c1']!['worldbook_ids'], ['fresh-book']);
      expect((await copy.db.select(copy.db.worldbooks).get()).map((r) => r.id),
          ['fresh-book']);
    } finally {
      await copy.close();
    }
  });

  for (final change in const ['content', 'source_novel', 'source_members']) {
    test('shared memory $change blocks a stale access delta', () async {
      await seedBusinessSession(db, novelId: 'novel');
      await seedBusinessSession(db, id: 'source', novelId: 'novel');
      final prepared =
          await prepareBusiness(db, repository, accessShared: 'memory-source');
      if (change == 'content') {
        await (db.update(db.memories)
              ..where((t) => t.id.equals('memory-source')))
            .write(const MemoriesCompanion(content: Value('edited elsewhere')));
      } else {
        await (db.update(db.conversations)..where((t) => t.id.equals('source')))
            .write(change == 'source_novel'
                ? const ConversationsCompanion(novelId: Value('foreign'))
                : const ConversationsCompanion(memberIds: Value('[]')));
      }
      final edited = await businessRows(db);
      await expectLater(
          prepared.commit(), throwsA(isA<TurnSnapshotConflictException>()));
      expect(await businessRows(db), edited,
          reason: 'even failures after local writes roll everything back');
    });
  }

  test('working copy excludes foreign novel and orphan global memories',
      () async {
    await seedBusinessSession(db, novelId: 'novel');
    await seedBusinessSession(db, id: 'foreign', novelId: 'foreign-novel');
    await db.into(db.memories).insert(MemoriesCompanion.insert(
        id: 'orphan', sessionId: 'missing', characterId: const Value('c1')));
    final copy = await TurnWorkingCopy.capture(db,
        sessionId: 'session',
        storyLineId: 'line-b',
        cards: const {
          'c1': {'name': 'One'}
        });
    try {
      expect((await copy.db.select(copy.db.memories).get()).map((r) => r.id),
          ['memory-session']);
      expect(await copy.db.select(copy.db.conversations).get(), hasLength(1));
      expect(await copy.db.select(copy.db.usageStats).get(), isEmpty);
    } finally {
      await copy.close();
    }
  });

  test(
      'scope rejections cover inactive line, foreign card/book and scenario package',
      () async {
    await seedBusinessSession(db, novelId: 'novel', withBook: true);
    Future<void> capture({String line = 'line-b'}) async {
      final copy = await TurnWorkingCopy.capture(db,
          sessionId: 'session',
          storyLineId: line,
          cards: const {
            'c1': {'name': 'One'}
          });
      await copy.close();
    }

    await expectLater(capture(line: 'other-line'),
        throwsA(isA<TurnWorkingCopyScopeException>()));
    await _changeInput(db, 'card_owner');
    await expectLater(capture(), throwsA(isA<TurnWorkingCopyScopeException>()));
    await (db.update(db.characterCards)..where((t) => t.id.equals('c1')))
        .write(const CharacterCardsCompanion(novelId: Value(null)));
    await _changeInput(db, 'book_owner');
    await expectLater(capture(), throwsA(isA<TurnWorkingCopyScopeException>()));
    await (db.update(db.worldbooks)..where((t) => t.id.equals('book')))
        .write(const WorldbooksCompanion(novelId: Value(null)));
    await (db.update(db.scenarios)..where((t) => t.id.equals('novel')))
        .write(const ScenariosCompanion(data: Value('{"version":1}')));
    await expectLater(capture(), throwsA(isA<TurnWorkingCopyScopeException>()));
  });

  test('frozen business patch cannot replay changed content or cross session',
      () async {
    await seedBusinessSession(db);
    final prepared = await prepareBusiness(db, repository);
    await prepared.commit();
    final committed = await businessRows(db);
    final copy = await TurnWorkingCopy.capture(db,
        sessionId: 'session',
        storyLineId: 'line-b',
        cards: const {
          'c1': {'name': 'One'}
        });
    late TurnCommitBuffer altered;
    try {
      await (copy.db.update(copy.db.conversations)
            ..where((t) => t.id.equals('session')))
          .write(const ConversationsCompanion(memory: Value('changed replay')));
      altered = TurnCommitBuffer(sessionId: 'session', storyLineId: 'line-b')
        ..attachBusinessPatch(await copy.freeze());
    } finally {
      await copy.close();
    }
    await expectLater(
        repository.commit(
            runId: 'run',
            ownerId: 'owner',
            attemptId: 'attempt',
            baseRevision: prepared.run.baseRevision,
            messageBuffer: altered),
        throwsA(isA<TurnRepositoryScopeException>()));
    expect(await businessRows(db), committed);
    expect(
        () => TurnCommitBuffer(sessionId: 'foreign', storyLineId: 'line-b')
          ..attachBusinessPatch(prepared.buffer.businessPatch!),
        throwsStateError);
    expect(
        () => prepared.buffer.deleteMessage(
            id: 'any', sessionId: 'session', storyLineId: 'line-b'),
        throwsStateError);
  });

  test('freeze rejects a new memory chain to a deleted or foreign target',
      () async {
    await seedBusinessSession(db);
    final copy = await TurnWorkingCopy.capture(db,
        sessionId: 'session',
        storyLineId: 'line-b',
        cards: const {
          'c1': {'name': 'One'}
        });
    try {
      await copy.db.delete(copy.db.memories).go();
      await copy.db.into(copy.db.memories).insert(MemoriesCompanion.insert(
          id: 'dangling',
          sessionId: 'session',
          prevId: const Value('memory-session')));
      await expectLater(
          copy.freeze(), throwsA(isA<TurnWorkingCopyScopeException>()));
    } finally {
      await copy.close();
    }
  });

  test(
      'startup recovery abandons an uncommitted full patch without applying it',
      () async {
    await seedBusinessSession(db);
    final before = await businessRows(db);
    final prepared = await prepareBusiness(db, repository);
    await repository.recoverOnStartup();
    expect(await businessRows(db), before);
    expect((await repository.getRun('run'))!.errorCode, 'startup_abandoned');
    expect(
        (await repository.getEffect(
            'run', prepared.buffer.businessPatch!.effectId))!['status'],
        'abandoned');
    await expectLater(
        prepared.commit(), throwsA(isA<TurnRepositoryException>()));
    expect(await repository.readCommittedEvents('run'), isEmpty);
    expect((await repository.recoverOnStartup()).changed, isFalse);
    await expectLater(
        repository.acquire(
            sessionId: 'session',
            storyLineId: 'line-b',
            runId: 'run',
            ownerId: 'owner'),
        throwsA(isA<TurnStaleRunException>()));
    final fresh = await repository.acquire(
        sessionId: 'session',
        storyLineId: 'line-b',
        runId: 'fresh-run',
        ownerId: 'owner');
    expect(fresh.phase, TurnRunPhase.created);
  });
}

Future<void> seedBusinessSession(AppDatabase db,
    {String id = 'session', String? novelId, bool withBook = false}) async {
  if (novelId != null &&
      (await (db.select(db.scenarios)..where((t) => t.id.equals(novelId)))
              .getSingleOrNull()) ==
          null) {
    await db.into(db.scenarios).insert(ScenariosCompanion.insert(
        id: novelId,
        name: novelId,
        data: const Value('{"version":2,"gameEngineConfig":{}}')));
  }
  if ((await (db.select(db.characterCards)..where((t) => t.id.equals('c1')))
          .getSingleOrNull()) ==
      null) {
    await db
        .into(db.characterCards)
        .insert(CharacterCardsCompanion.insert(id: 'c1', name: 'One'));
  }
  if (withBook) {
    await db.into(db.worldbooks).insert(WorldbooksCompanion.insert(
        id: 'book', name: 'Book', novelId: Value(novelId)));
  }
  await db.into(db.conversations).insert(ConversationsCompanion.insert(
        id: id,
        novelId: Value(novelId),
        memberIds: const Value('["c1"]'),
        worldbookIds: Value(withBook ? '["book"]' : '[]'),
        actorState: const Value('{"actors":{}}'),
        gameEngineConfig: const Value(
            '{"config_overrides":{},"runtime":{"director":{"future_director":{"ok":true}}},"future_root":{"v":4}}'),
        storyLines: const Value(
            '{"current_id":"line-b","future_story":3,"lines":[{"id":"main","name":"Main"},{"id":"line-b","name":"Branch","future_line":5}]}'),
      ));
  await db.into(db.memories).insert(MemoriesCompanion.insert(
      id: 'memory-$id',
      sessionId: id,
      characterId: const Value('c1'),
      content: const Value('old fact'),
      importanceDims: const Value('{"access_count":0}')));
}

Future<PreparedBusiness> prepareBusiness(
    AppDatabase db, TurnRepository repository,
    {String sessionId = 'session',
    String runId = 'run',
    String? accessShared}) async {
  final run = await repository.acquire(
      sessionId: sessionId,
      storyLineId: 'line-b',
      runId: runId,
      ownerId: 'owner');
  await repository.startAttempt(
      runId: runId, ownerId: 'owner', attemptId: 'attempt');
  final copy = await TurnWorkingCopy.capture(db,
      sessionId: sessionId,
      storyLineId: 'line-b',
      cards: const {
        'c1': {'name': 'One'}
      });
  final buffer = TurnCommitBuffer(sessionId: sessionId, storyLineId: 'line-b');
  try {
    final local = copy.db;
    final row = await sessionRow(local, sessionId);
    final config = decodeGameEngineColumn(row.gameEngineConfig);
    config['runtime']['director'] = {
      'world_state': 'new world',
      'director_memory': 'checkpoint',
      'suspicion': []
    };
    config['runtime']['relationships'] = [];
    await (local.update(local.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .write(ConversationsCompanion(
      rotationIndex: const Value(1),
      worldbookState: const Value('{"msg_count":1}'),
      actorState: const Value('{"actors":{"c1":{"hp":40}}}'),
      gameEngineConfig: Value(encodeGameEngineColumn(config)),
      memory: const Value('new summary'),
    ));
    await local.into(local.messages).insert(MessagesCompanion.insert(
        id: 'message-$runId',
        sessionId: sessionId,
        role: 'assistant',
        characterId: const Value('c1'),
        content: const Value('reply'),
        storyLineId: const Value('line-b')));
    await (local.update(local.memories)
          ..where((t) => t.id.equals('memory-$sessionId')))
        .write(const MemoriesCompanion(isSuperseded: Value(true)));
    await local.into(local.memories).insert(MemoriesCompanion.insert(
        id: 'new-memory-$runId',
        sessionId: sessionId,
        characterId: const Value('c1'),
        content: const Value('new fact'),
        prevId: Value('memory-$sessionId')));
    if (accessShared != null) {
      final memory = await (local.select(local.memories)
            ..where((t) => t.id.equals(accessShared)))
          .getSingle();
      final dims = jsonDecode(memory.importanceDims) as Map<String, dynamic>;
      dims['access_count'] = (dims['access_count'] as int? ?? 0) + 1;
      await (local.update(local.memories)
            ..where((t) => t.id.equals(accessShared)))
          .write(MemoriesCompanion(importanceDims: Value(jsonEncode(dims))));
    }
    await local.into(local.usageStats).insert(UsageStatsCompanion.insert(
        id: 'usage-$runId',
        model: 'mock',
        promptTokens: const Value(5),
        completionTokens: const Value(3)));
    final finalRow = await sessionRow(local, sessionId);
    final snapshot = saveStoryLineSnapshot(
        decodeStoryLineState(finalRow.storyLines), 'line-b',
        actorStateJson: finalRow.actorState,
        directorJson: await currentRuntimeDirectorJson(local, sessionId));
    await (local.update(local.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .write(ConversationsCompanion(
            storyLines: Value(encodeStoryLineState(snapshot))));
    buffer.attachBusinessPatch(await copy.freeze());
  } finally {
    await copy.close();
  }
  final machine = TurnRunMachine.create(
      runId: runId,
      sessionId: sessionId,
      storyLineId: 'line-b',
      baseRevision: run.baseRevision);
  machine.start('attempt');
  final effect = buffer.businessPatch!.effect(runId, 'attempt');
  machine.stageEffect(effect);
  await repository.stageEffect(effect, ownerId: 'owner');
  machine.beginCommit();
  await repository.beginCommit(
      runId: runId, ownerId: 'owner', attemptId: 'attempt');
  await repository.appendEvents(machine.events);
  return PreparedBusiness(repository, run, buffer, machine);
}

class PreparedBusiness {
  final TurnRepository repository;
  final TurnRunRecord run;
  final TurnCommitBuffer buffer;
  final TurnRunMachine machine;
  PreparedBusiness(this.repository, this.run, this.buffer, this.machine);
  Future<TurnCommitResult> commit() => repository.commit(
      runId: run.runId,
      ownerId: 'owner',
      attemptId: 'attempt',
      baseRevision: run.baseRevision,
      messageBuffer: buffer,
      buildTerminalEvents: (actual, committed) => committed == null
          ? [machine.previewConflictEvent(actual)]
          : machine.previewCommittedEvents(committed));
}

Future<Conversation> sessionRow(AppDatabase db, String id) =>
    (db.select(db.conversations)..where((t) => t.id.equals(id))).getSingle();

Future<String> businessRows(AppDatabase db) async => jsonEncode({
      'sessions': (await (db.select(db.conversations)
                ..orderBy([(t) => OrderingTerm.asc(t.id)]))
              .get())
          .map((r) => r.toJson())
          .toList(),
      'messages': (await (db.select(db.messages)
                ..orderBy([(t) => OrderingTerm.asc(t.id)]))
              .get())
          .map((r) => r.toJson())
          .toList(),
      'memories': (await (db.select(db.memories)
                ..orderBy([(t) => OrderingTerm.asc(t.id)]))
              .get())
          .map((r) => r.toJson())
          .toList(),
      'usage': (await (db.select(db.usageStats)
                ..orderBy([(t) => OrderingTerm.asc(t.id)]))
              .get())
          .map((r) => r.toJson())
          .toList(),
      'cards': (await (db.select(db.characterCards)
                ..orderBy([(t) => OrderingTerm.asc(t.id)]))
              .get())
          .map((r) => r.toJson())
          .toList(),
      'books': (await (db.select(db.worldbooks)
                ..orderBy([(t) => OrderingTerm.asc(t.id)]))
              .get())
          .map((r) => r.toJson())
          .toList(),
      'novels': (await (db.select(db.scenarios)
                ..orderBy([(t) => OrderingTerm.asc(t.id)]))
              .get())
          .map((r) => r.toJson())
          .toList(),
    });

String _failureTrigger(String point) {
  final table = switch (point) {
    'conversation' => 'conversations',
    'memory' => 'memories',
    'usage' => 'usage_stats',
    'effect' => 'turn_effects',
    'session_revision' => 'turn_session_revisions',
    'story_revision' => 'turn_story_revisions',
    'run' => 'turn_runs',
    'attempt' => 'turn_attempts',
    _ => 'turn_events',
  };
  final op =
      const ['memory', 'usage', 'event'].contains(point) ? 'INSERT' : 'UPDATE';
  final when = switch (point) {
    'run' || 'attempt' => " WHEN NEW.phase = 'committed'",
    'effect' => " WHEN NEW.status = 'committed'",
    'event' => " WHEN NEW.semantics = 'committed'",
    _ => '',
  };
  return "CREATE TEMP TRIGGER fail_commit BEFORE $op ON $table$when BEGIN SELECT RAISE(ABORT, 'injected $point failure'); END";
}

Future<void> _changeInput(AppDatabase db, String change) async {
  switch (change) {
    case 'session_delete':
      await (db.delete(db.conversations)..where((t) => t.id.equals('session')))
          .go();
    case 'line_switch':
      await (db.update(db.conversations)..where((t) => t.id.equals('session')))
          .write(const ConversationsCompanion(
              storyLines: Value(
                  '{"current_id":"main","lines":[{"id":"main","name":"Main"}]}')));
    case 'member_change':
      await (db.update(db.conversations)..where((t) => t.id.equals('session')))
          .write(const ConversationsCompanion(memberIds: Value('[]')));
    case 'session_config':
      await writeConfigOverrides(db, 'session', {
        'director': {'enabled': false}
      });
    case 'novel_config':
      await (db.update(db.scenarios)..where((t) => t.id.equals('novel'))).write(
          const ScenariosCompanion(
              data: Value(
                  '{"version":2,"gameEngineConfig":{"choices_enabled":true}}')));
    case 'card_delete':
      await (db.delete(db.characterCards)..where((t) => t.id.equals('c1')))
          .go();
    case 'card_owner':
      await (db.update(db.characterCards)..where((t) => t.id.equals('c1')))
          .write(const CharacterCardsCompanion(novelId: Value('foreign')));
    case 'book_delete':
      await (db.delete(db.worldbooks)..where((t) => t.id.equals('book'))).go();
    case 'book_owner':
      await (db.update(db.worldbooks)..where((t) => t.id.equals('book')))
          .write(const WorldbooksCompanion(novelId: Value('foreign')));
    case 'book_content':
      await (db.update(db.worldbooks)..where((t) => t.id.equals('book'))).write(
          const WorldbooksCompanion(entries: Value('[{"content":"edited"}]')));
    case 'memory_insert':
      await db.into(db.memories).insert(
          MemoriesCompanion.insert(id: 'competing', sessionId: 'session'));
    case 'message_insert':
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'competing',
          sessionId: 'session',
          role: 'user',
          storyLineId: const Value('line-b')));
  }
}
