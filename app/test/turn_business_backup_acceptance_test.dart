import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';

import 'turn_business_repository_acceptance_test.dart' as fixture;

void main() {
  late AppDatabase db;
  late TurnRepository repository;
  setUp(() async {
    await Engine.initForTesting();
    db = Engine.instance.db;
    repository = TurnRepository(db);
  });
  tearDown(Engine.reset);

  test(
      'complete committed patch round trips business rows, shared counts, usage and journal',
      () async {
    await fixture.seedBusinessSession(db, novelId: 'novel', withBook: true);
    await fixture.seedBusinessSession(db, id: 'source', novelId: 'novel');
    await _seedFixtureCardRevisions(db);
    final prepared = await fixture.prepareBusiness(db, repository,
        accessShared: 'memory-source');
    await prepared.commit();
    final api = ApiClient();
    final before = await fixture.businessRows(db);
    final eventsBefore = (await repository.readCommittedEvents('run'))
        .map((e) => e.sequence)
        .toList();
    final exported = await api.exportAll();
    await api.importAll(exported);
    expect(await fixture.businessRows(db), before);
    expect((await repository.getRun('run'))!.phase, TurnRunPhase.committed);
    expect(
        (await repository.getEffect(
            'run', prepared.buffer.businessPatch!.effectId))!['fingerprint'],
        prepared.buffer.businessPatch!.fingerprint);
    expect((await repository.readCommittedEvents('run')).map((e) => e.sequence),
        eventsBefore);
    await api.importAll(exported);
    expect(await fixture.businessRows(db), before);
    await prepared.commit();
    expect(await fixture.businessRows(db), before,
        reason:
            'committed replay after restore cannot reapply IDs or access counts');
  });

  test(
      'active full patch import abandons journal and retains only pre-turn business state',
      () async {
    await fixture.seedBusinessSession(db, novelId: 'novel');
    await fixture.seedBusinessSession(db, id: 'source', novelId: 'novel');
    await _seedFixtureCardRevisions(db);
    final before = await fixture.businessRows(db);
    final prepared = await fixture.prepareBusiness(db, repository,
        accessShared: 'memory-source');
    final api = ApiClient();
    final exported = await api.exportAll();
    await api.importAll(exported);
    expect(await fixture.businessRows(db), before);
    final run = (await repository.getRun('run'))!;
    expect(run.phase, TurnRunPhase.failed);
    expect(run.errorCode, 'backup_abandoned_active');
    expect(
        (await repository.getEffect(
            'run', prepared.buffer.businessPatch!.effectId))!['status'],
        'abandoned');
    expect(await repository.readCommittedEvents('run'), isEmpty);
    expect((await repository.recoverOnStartup()).changed, isFalse);
    await expectLater(
        repository.acquire(
            sessionId: 'session',
            storyLineId: 'line-b',
            runId: 'run',
            ownerId: 'owner'),
        throwsA(isA<TurnStaleRunException>()));
    await expectLater(
        prepared.commit(), throwsA(isA<TurnRepositoryException>()));
    expect(await fixture.businessRows(db), before);
  });

  test(
      'restore terminal event SQL failure rolls back business and journal then retries',
      () async {
    await fixture.seedBusinessSession(db, novelId: 'novel');
    await _seedFixtureCardRevisions(db);
    final prepared = await fixture.prepareBusiness(db, repository);
    await prepared.commit();
    final api = ApiClient();
    final exported = await api.exportAll();
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'keep-current',
        sessionId: 'session',
        role: 'user',
        storyLineId: const Value('line-b')));
    final before = await fixture.businessRows(db);
    final eventCount = (await repository.readEvents('run')).length;
    await db.customStatement(
        "CREATE TEMP TRIGGER fail_import BEFORE INSERT ON turn_events WHEN NEW.semantics = 'committed' BEGIN SELECT RAISE(ABORT, 'import journal failure'); END");
    await expectLater(api.importAll(exported), throwsA(isA<Exception>()));
    expect(await fixture.businessRows(db), before);
    expect((await repository.readEvents('run')).length, eventCount);
    expect((await repository.getRun('run'))!.phase, TurnRunPhase.committed);
    await db.customStatement('DROP TRIGGER fail_import');
    await api.importAll(exported);
    expect(
        (await db.select(db.messages).get()).map((m) => m.id), ['message-run']);
    expect(await db.select(db.usageStats).get(), hasLength(1));
  });
}

/// This fixture authors a v16 card directly with a stable ID. Establish its
/// initial immutable revision before capturing a turn; backup must then retain
/// every business row and the exact pointer, rather than invent a legacy one.
Future<void> _seedFixtureCardRevisions(AppDatabase db) =>
    db.transaction(() async {
      for (final card in await db.select(db.characterCards).get()) {
        if (card.currentRevisionId != null) continue;
        final revisionId = 'fixture-initial:${card.id}';
        await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
            id: revisionId,
            cardId: card.id,
            data: card.data,
            sourceStatus: 'created',
            createdAt: Value(card.createdAt)));
        await (db.update(db.characterCards)..where((t) => t.id.equals(card.id)))
            .write(
                CharacterCardsCompanion(currentRevisionId: Value(revisionId)));
      }
      await initializeLegacyBindings(db);
    });
