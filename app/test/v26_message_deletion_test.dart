import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/scoped_summary.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_commit_buffer.dart';
import 'package:muse_app/core/chat/regeneration_impact.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_snapshot.dart';
import 'package:muse_app/core/turn_working_copy.dart';
import 'package:muse_app/models.dart';

void main() {
  late AppDatabase db;
  late ApiClient api;
  late ApiChatGateway gateway;

  setUp(() async {
    db = AppDatabase.forValidation();
    addTearDown(db.close);
    api = ApiClient.forDatabase(db);
    gateway = ApiChatGateway(api);
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's',
          memberIds: const Value('["c","departed"]'),
        ));
    for (final id in ['c', 'departed']) {
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
            id: id,
            name: id,
            currentRevisionId: Value('revision-$id'),
            data: const Value('{"default_model_id":"mock:actor"}'),
          ));
      await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
            id: 'revision-$id',
            cardId: id,
            data: '{"default_model_id":"mock:actor"}',
            sourceStatus: 'created',
          ));
    }
    final now = DateTime.utc(2026);
    await db.into(db.characterAgentBindings).insert(
          CharacterAgentBindingsCompanion.insert(
            sessionId: 's',
            storyLineId: 'main',
            characterId: 'c',
            cardRevisionId: 'revision-c',
            modelId: 'mock:actor',
            createdAt: now,
            updatedAt: now,
          ),
        );
  });

  Future<void> message(String id, int order,
      {String owner = 'c',
      String? group,
      int version = 0,
      bool selected = true}) async {
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: id,
          sessionId: 's',
          role: 'assistant',
          content: Value(id),
          characterId: Value(owner),
          groupId: Value(group),
          version: Value(version),
          isSelected: Value(selected),
          createdAt: Value(DateTime.utc(2026, 1, 1, 0, 0, order)),
        ));
  }

  Future<void> memory(String id, String? source,
      {String owner = 'c', String visibility = 'public'}) async {
    await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: id,
          sessionId: 's',
          characterId: Value(owner),
          visibility: Value(visibility),
          content: Value('Content of $id'),
          sourceMessageId: Value(source),
        ));
  }

  Future<AppDatabase> restore({String? backup}) async {
    final target = AppDatabase.forValidation();
    addTearDown(target.close);
    await ApiClient.forDatabase(target)
        .importAll(backup ?? await api.exportAll());
    return target;
  }

  Future<ChatTurnResult> regenerate(String anchor,
      {required void Function(ChatEvent) onEvent,
      PromptProjectionMode projection = PromptProjectionMode.legacy}) async {
    final metadata = await gateway.loadMetadata('s', ['c']);
    return gateway.generate(
      ChatTurnRequest(
        sessionId: 's',
        storyLineId: 'main',
        content: '',
        cards: metadata.cards,
        memberRevisions: metadata.memberRevisions,
        coordinator: true,
        promptProjection: projection,
        skipUserSave: true,
        speakerOverride: 'c',
        replyToMessageId: anchor,
      ),
      ChatCancellation(),
      onEvent,
    );
  }

  Future<CharacterAgentState> seedState(String owner, String cursor) async {
    final now = DateTime.utc(2026);
    final history = await readEffectiveHistory(db, 's', 'main');
    final revision = await readHistoryRevision(db, 's', 'main');
    final digest = effectiveHistoryDigest(history);
    final rowid = (await db.customSelect(
      'SELECT rowid AS cursor FROM messages WHERE id = ?',
      variables: [Variable.withString(cursor)],
    ).getSingle())
        .read<int>('cursor');
    final authorization =
        await readFixedAgentAuthorization(db, 's', 'main', owner);
    await db.into(db.characterAgentStates).insert(
          CharacterAgentStatesCompanion.insert(
            sessionId: 's',
            storyLineId: 'main',
            characterId: owner,
            authorizationDigest: Value(authorization == null
                ? null
                : fixedAgentAuthorizationDigest(authorization)),
            stateJson: const Value('{"kept":true}'),
            effectiveHistoryRevision: Value(revision),
            effectiveHistoryDigest: Value(digest),
            revision: const Value(7),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.characterPrivateSummaries).insert(
          CharacterPrivateSummariesCompanion.insert(
            sessionId: 's',
            storyLineId: 'main',
            characterId: owner,
            authorizationDigest: Value(authorization == null
                ? null
                : fixedAgentAuthorizationDigest(authorization)),
            privateSummary: Value('old summary of $owner'),
            summaryCursorMessageId: Value(cursor),
            summaryCursorRowid: Value(rowid),
            summaryPrefixMessageId: Value(cursor),
            summaryPrefixRowid: Value(rowid),
            summaryPrefixDigest: Value(digest),
            effectiveHistoryRevision: Value(revision),
            effectiveHistoryDigest: Value(digest),
            summaryRevision: const Value(3),
            revision: const Value(7),
            createdAt: now,
            updatedAt: now,
          ),
        );
    return (db.select(db.characterAgentStates)
          ..where((t) => t.characterId.equals(owner)))
        .getSingle();
  }

  Future<void> seedPublicSummary() async {
    await refreshScopedSummary(db, const ScopedSummaryKey.public('s', 'main'),
        messageTrigger: 1, generate: (_, __) async => 'OLD PUBLIC SUMMARY');
  }

  test('coordinated grouped regeneration clears the old live projections',
      () async {
    await message('anchor', 0, group: 'g');
    await message('tail', 1);
    await seedState('c', 'tail');
    await seedPublicSummary();
    final result = await regenerate('anchor', onEvent: (_) {});
    expect(result.outcome, ChatTurnOutcome.committed, reason: result.error);
    expect((await db.select(db.messages).get()).map((row) => row.id),
        isNot(contains('tail')));
    expect(await db.select(db.conversationPublicSummaries).get(), isEmpty);
    expect(await db.select(db.characterAgentStates).get(), isEmpty);
    expect(await db.select(db.characterPrivateSummaries).get(), isEmpty);
  });

  test('coordinated grouped regeneration rebuilds from surviving full history',
      () async {
    for (var i = 0; i < 11; i++) {
      await message('surviving-$i', i);
    }
    await seedPublicSummary();
    await withEffectiveHistoryMutation(db, 's', 'main', () async {
      await message('anchor', 11, group: 'g');
      await message('tail', 12);
    });
    final result = await regenerate('anchor',
        onEvent: (_) {}, projection: PromptProjectionMode.projected);
    expect(result.outcome, ChatTurnOutcome.committed, reason: result.error);
    final history = await readEffectiveHistory(db, 's', 'main');
    expect(history, hasLength(12));
    expect(history.map((row) => row.id), isNot(contains('tail')));
    final saved = await db.select(db.conversationPublicSummaries).getSingle();
    expect(saved.summary, isNot(contains('OLD PUBLIC SUMMARY')));
    expect(saved.summary, contains('(mock)'));
    expect(saved.effectiveHistoryDigest, effectiveHistoryDigest(history));
    expect(saved.effectiveHistoryRevision,
        await readHistoryRevision(db, 's', 'main'));
    expect(saved.summaryCursorMessageId, history.last.id);
    expect(
        await readScopedSummaryForInjection(
            db, const ScopedSummaryKey.public('s', 'main')),
        saved.summary);
  });

  for (final action in [
    'single deletion',
    'grouped truncation',
    'independent regeneration',
    'ordinary turn'
  ]) {
    test('$action preserves every departed Agent state field', () async {
      await message('anchor', 0,
          group: action == 'grouped truncation' ? 'g' : null);
      await message('tail', 1);
      final now = DateTime.utc(2026);
      await db.into(db.characterAgentBindings).insert(
            CharacterAgentBindingsCompanion.insert(
              sessionId: 's',
              storyLineId: 'main',
              characterId: 'departed',
              cardRevisionId: 'revision-departed',
              modelId: 'mock:actor',
              createdAt: now,
              updatedAt: now,
            ),
          );
      final before = await seedState('departed', 'tail');
      final beforeSummary =
          await db.select(db.characterPrivateSummaries).getSingle();
      await api.updateSessionMembers('s', ['c']);
      if (action == 'single deletion') {
        await gateway.delete('s', 'main', 'tail');
      } else if (action == 'ordinary turn') {
        final metadata = await gateway.loadMetadata('s', ['c']);
        final result = await gateway.generate(
            ChatTurnRequest(
              sessionId: 's',
              storyLineId: 'main',
              content: 'continue',
              cards: metadata.cards,
              memberRevisions: metadata.memberRevisions,
              coordinator: true,
              speakerOverride: 'c',
            ),
            ChatCancellation(),
            (_) {});
        expect(result.outcome, ChatTurnOutcome.committed, reason: result.error);
      } else {
        final result = await regenerate('anchor', onEvent: (_) {});
        expect(result.outcome, ChatTurnOutcome.committed, reason: result.error);
      }
      expect(await db.select(db.characterAgentStates).get(), [before]);
      expect(
          await db.select(db.characterPrivateSummaries).get(), [beforeSummary]);
      await expectLater(requireStrictAgentReady(db, 's', 'main', 'departed'),
          throwsStateError);
      if (action == 'single deletion' || action == 'grouped truncation') {
        expect((await db.select(db.messages).get()).map((m) => m.id),
            isNot(contains('tail')));
        final restored = await restore();
        expect(await restored.select(restored.characterAgentStates).get(),
            [before]);
        expect(await restored.select(restored.characterPrivateSummaries).get(),
            [beforeSummary]);
        await expectLater(
            requireStrictAgentReady(restored, 's', 'main', 'departed'),
            throwsStateError);

        final temp = await Directory.systemTemp.createTemp('departed-restore-');
        addTearDown(() => temp.delete(recursive: true));
        final target = AppDatabase.forValidation();
        addTearDown(target.close);
        final sourceApi = ApiClient.forDatabase(db,
            cardArtStore: CardArtStore('${temp.path}/source'));
        final targetApi = ApiClient.forDatabase(target,
            cardArtStore: CardArtStore('${temp.path}/target'));
        await targetApi.importPortableBackup(
            await sourceApi.exportPortableBackup(),
            operationId: 'departed');
        expect(
            await target.select(target.characterAgentStates).get(), [before]);
        expect(await target.select(target.characterPrivateSummaries).get(),
            [beforeSummary]);
        expect(
            await readFixedAgentAuthorization(target, 's', 'main', 'departed'),
            isNull);
        await expectLater(
            requireStrictAgentReady(target, 's', 'main', 'departed'),
            throwsStateError);
      }
    });
  }

  for (final mutation in ['insert', 'update', 'delete']) {
    test('freeze refuses to $mutation departed Agent state', () async {
      await message('anchor', 0);
      final state = await seedState('departed', 'anchor');
      if (mutation == 'insert') await db.delete(db.characterAgentStates).go();
      await api.updateSessionMembers('s', ['c']);
      final copy = await TurnWorkingCopy.capture(db,
          sessionId: 's', storyLineId: 'main', cards: const {});
      addTearDown(copy.close);
      switch (mutation) {
        case 'insert':
          await copy.db
              .into(copy.db.characterAgentStates)
              .insert(state.toCompanion(false));
        case 'update':
          await copy.db.update(copy.db.characterAgentStates).write(
              const CharacterAgentStatesCompanion(stateJson: Value('{}')));
        case 'delete':
          await copy.db.delete(copy.db.characterAgentStates).go();
      }
      await expectLater(
          copy.freeze(), throwsA(isA<TurnWorkingCopyScopeException>()));
    });
  }

  test('rejoining validates the preserved state against current history',
      () async {
    await db.update(db.conversations).write(const ConversationsCompanion(
        mode: Value('group'),
        memberRevisions:
            Value('{"c":"revision-c","departed":"revision-departed"}')));
    final now = DateTime.utc(2026);
    await db.into(db.characterAgentBindings).insert(
          CharacterAgentBindingsCompanion.insert(
            sessionId: 's',
            storyLineId: 'main',
            characterId: 'departed',
            cardRevisionId: 'revision-departed',
            modelId: 'mock:actor',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await message('anchor', 0);
    await message('tail', 1);
    final before = await seedState('departed', 'tail');
    const key = ScopedSummaryKey.private('s', 'main', 'departed');
    final beforeSummary =
        await db.select(db.characterPrivateSummaries).getSingle();
    expect(await readScopedSummaryForInjection(db, key),
        beforeSummary.privateSummary);
    await requireStrictAgentReady(db, 's', 'main', 'departed');
    await api.updateSessionMembers('s', ['c']);
    await gateway.delete('s', 'main', 'tail');
    await api.updateSessionMembers('s', ['c', 'departed']);
    expect(await db.select(db.characterAgentStates).get(), [before]);
    expect(await readFixedAgentAuthorization(db, 's', 'main', 'departed'),
        isNotNull);
    expect(
        await db.select(db.characterPrivateSummaries).get(), [beforeSummary]);
    expect(await readScopedSummaryInput(db, key), isNull);
    await expectLater(
        requireStrictAgentReady(db, 's', 'main', 'departed'), throwsStateError);
  });

  for (final viaGateway in [false, true]) {
    final entry = viaGateway ? 'gateway' : 'API';
    test('single deletion via $entry restores memories', () async {
      await message('removed', 0);
      await message('retained', 1);
      await memory('detached', 'removed');
      await memory('unrelated', 'retained');
      await memory('without-source', null, visibility: 'private');
      final before = await db.select(db.memories).get();
      await restore();

      if (viaGateway) {
        await gateway.delete('s', 'main', 'removed');
      } else {
        await api.deleteMessage('s', 'removed');
      }

      final target = await restore();
      expect((await target.select(target.messages).getSingle()).id, 'retained');
      expect(
          await target.select(target.memories).get(),
          unorderedEquals([
            for (final row in before)
              if (row.id == 'detached')
                row.copyWith(sourceMessageId: const Value(null))
              else
                row,
          ]));
    });
  }

  for (final coordinated in [false, true]) {
    final entry = coordinated ? 'coordinated' : 'legacy';
    test('grouped $entry truncation restores memories', () async {
      await message('anchor', 0, group: 'g');
      await message('sibling', 1, group: 'g', version: 1, selected: false);
      await message('tail', 2);
      await message('hidden-tail', 3, group: 'hidden', selected: false);
      await memory('detached', 'tail',
          owner: 'departed', visibility: 'private');
      await memory('hidden', 'hidden-tail');
      await memory('unrelated', 'sibling');
      await api.updateSessionMembers('s', ['c']);
      await restore();

      if (coordinated) {
        final result = await regenerate('anchor', onEvent: (_) {});
        expect(result.outcome, ChatTurnOutcome.committed, reason: result.error);
      } else {
        await handleUser(db,
            sessionId: 's',
            content: '',
            cards: const {
              'c': {'name': 'C'}
            },
            replyToMessageId: 'anchor',
            onlySpeakerId: 'c',
            skipUserSave: true,
            defaultProvider: 'mock:actor');
      }
      final ids = (await db.select(db.messages).get()).map((m) => m.id);
      expect(ids, containsAll(['anchor', 'sibling']));
      expect(ids, isNot(contains('tail')));
      expect(ids, isNot(contains('hidden-tail')));
      final target = await restore();
      final restored = {
        for (final row in await target.select(target.memories).get())
          row.id: row,
      };
      expect(restored['detached']!.sourceMessageId, isNull);
      expect(restored['detached']!.content, 'Content of detached');
      expect(restored['hidden']!.sourceMessageId, isNull);
      expect(restored['unrelated']!.sourceMessageId, 'sibling');
    });
  }

  test('message buffer detaches only references to rows absent at commit',
      () async {
    await message('removed', 0);
    await message('reinserted', 1);
    await memory('detached', 'removed');
    await memory('retained', 'reinserted');
    final reinserted = await (db.select(db.messages)
          ..where((row) => row.id.equals('reinserted')))
        .getSingle();
    final buffer = TurnCommitBuffer(sessionId: 's', storyLineId: 'main')
      ..deleteMessage(id: 'removed', sessionId: 's', storyLineId: 'main')
      ..deleteMessage(id: 'reinserted', sessionId: 's', storyLineId: 'main')
      ..insertMessage(
        id: 'reinserted',
        sessionId: 's',
        storyLineId: 'main',
        values: reinserted.toCompanion(false),
      );
    await db.transaction(() => buffer.apply(db));
    final target = await restore();
    final sources = {
      for (final row in await target.select(target.memories).get())
        row.id: row.sourceMessageId,
    };
    expect(sources, {'detached': null, 'retained': 'reinserted'});
  });

  Future<String> snapshot(
      String run, List<String> history, String cursor) async {
    final effective = await readEffectiveHistory(db, 's', 'main');
    final revision = await readHistoryRevision(db, 's', 'main');
    final body = canonicalJson({
      'snapshot_schema': 1,
      'run_id': run,
      'attempt_id': 'a',
      'session_id': 's',
      'story_line_id': 'main',
      'base_session_revision': 0,
      'base_story_revision': 0,
      'effective_history_revision': revision,
      'effective_history_digest': effectiveHistoryDigest(effective),
      'public_history_ids': history,
      'agents': [
        {
          'character_id': 'c',
          'card_revision_id': 'revision-c',
          'model_id': 'mock:actor',
          'preset_digest': 'a' * 64,
          'private_state_revision': 0,
          'summary_cursor_message_id': cursor,
          'summary_cursor_rowid': 999,
          'summary_prefix_digest': 'b' * 64,
          'publication_policy': 'public',
        }
      ],
    });
    final payload = ' $body ';
    await db.customStatement(
        "INSERT OR IGNORE INTO turn_session_revisions VALUES ('s', 1)");
    await db.customStatement(
        "INSERT OR IGNORE INTO turn_story_revisions (session_id, story_line_id, revision) VALUES ('s', 'main', 1)");
    await db.customStatement(
        "INSERT INTO turn_runs VALUES (?, 's', 'main', 'owner', 0, 0, "
        "'committed', NULL, 0, 1, 1, NULL, 0, 0)",
        [run]);
    await db.customStatement(
        "INSERT INTO turn_attempts VALUES (?, 'a', 1, 'committed', NULL, 0, 0)",
        [run]);
    await db.customStatement(
        "INSERT INTO turn_events VALUES (?, 0, 'a', 's', 'main', 0, 0, "
        "'turn_snapshot', 'committed', ?, 0)",
        [run, payload]);
    await db.customStatement(
        "INSERT INTO turn_events VALUES (?, 1, 'a', 's', 'main', 0, 0, "
        "'turnCompleted', 'committed', NULL, 0)",
        [run]);
    return payload;
  }

  test('regeneration impact keeps exact truncation and dependency scope',
      () async {
    await message('anchor', 0, group: 'g');
    await message('same-group-old-version', 1,
        group: 'g', version: 1, selected: false);
    await message('tail-selected', 2, group: 'tail');
    await message('tail-unselected', 3,
        group: 'tail', version: 1, selected: false);
    await memory('tail-memory', 'tail-selected');
    await snapshot('impact', ['tail-selected'], 'tail-selected');

    final impact = await readRegenerationImpact(db, 's', 'main', 'anchor');
    expect(impact, isNotNull);
    expect(impact!.truncated.map((row) => row.id),
        ['tail-selected', 'tail-unselected']);
    expect(impact.mutationRows.map((row) => row.id),
        ['anchor', 'tail-selected', 'tail-unselected']);
    expect(impact.cleanupMessageIds, ['tail-selected', 'tail-unselected']);
    expect(impact.memoryReferences.map((row) => row.id), ['tail-memory']);
    expect(impact.snapshotReferences.map((row) => row.runId), ['impact']);
    expect(impact.clearsLiveProjections, isTrue);
  });

  test('freeze repeats departed predicate after impact preflight', () async {
    await message('freeze-anchor', 0, owner: 'c', group: 'g');
    await api.updateSessionMembers('s', ['c']);
    final working = await TurnWorkingCopy.capture(
      db,
      sessionId: 's',
      storyLineId: 'main',
      cards: const {
        'c': {'name': 'c'}
      },
    );
    addTearDown(working.close);

    final impact =
        await readRegenerationImpact(working.db, 's', 'main', 'freeze-anchor');
    expect(impact, isNotNull);
    expect(
        departedMessageMutations(
          before: impact!.mutationRows,
          after: const <Message>[],
          memberIds: const {'c'},
        ),
        isEmpty);

    await (working.db.update(working.db.messages)
          ..where((row) => row.id.equals('freeze-anchor')))
        .write(const MessagesCompanion(characterId: Value('departed')));
    await expectLater(
        working.freeze(), throwsA(isA<TurnWorkingCopyScopeException>()));
  });

  test(
      'snapshot restores both deleted reference types with byte-exact D3 evidence',
      () async {
    await message('public-ref', 0);
    await message('cursor-ref', 1);
    await message('still-live', 2);
    final original = await snapshot('archived', ['public-ref'], 'cursor-ref');
    final unaffected = await snapshot('active', ['still-live'], 'still-live');
    await restore();

    await api.deleteMessage('s', 'public-ref');
    await api.deleteMessage('s', 'cursor-ref');
    final target = await restore();
    final backup = jsonDecode(await ApiClient.forDatabase(target).exportAll())
        as Map<String, dynamic>;
    final events = (backup['turn_events'] as List).cast<Map<String, dynamic>>();
    final archived = events.where((e) => e['run_id'] == 'archived').toList();
    expect(archived.map((e) => e['sequence']), [0, 1]);
    expect(archived.first['kind'], 'turnSnapshotArchived');
    expect(archived.last['kind'], 'turnCompleted');
    final archive = jsonDecode(archived.first['payload_json'] as String) as Map;
    expect(archive['snapshot_payload'], original);
    expect(archive['deleted_message_ids'],
        unorderedEquals(['public-ref', 'cursor-ref']));
    final active = events.singleWhere(
        (e) => e['run_id'] == 'active' && e['kind'] == 'turn_snapshot');
    expect(active['payload_json'], unaffected);

    final resourceDir = await Directory.systemTemp.createTemp('fix3-restore-');
    addTearDown(() => resourceDir.delete(recursive: true));
    final portable = AppDatabase.forValidation();
    addTearDown(portable.close);
    final portableApi = ApiClient.forDatabase(portable,
        cardArtStore: CardArtStore(resourceDir.path));
    await portableApi.importPortableBackup(await api.exportPortableBackup(),
        operationId: 'fix3-snapshot');
    final repository = TurnRepository(portable);
    final replayed = await repository.readCommittedEvents('archived');
    expect(replayed.map((e) => e.kind.name),
        ['turnSnapshotArchived', 'turnCompleted']);
    await portableApi.deleteCard('c');
    await restore(backup: await portableApi.exportAll());
    final retired = await repository.readCommittedEvents('archived');
    expect(retired.map((e) => e.kind.name),
        ['turnSnapshotRetired', 'turnCompleted']);
    expect(retired.first.sequence, replayed.first.sequence);

    archive['deleted_message_ids'] = ['public-ref'];
    archived.first['payload_json'] = jsonEncode(archive);
    await expectLater(
        restore(backup: jsonEncode(backup)), throwsFormatException);
  });

  for (final dependency in ['memory', 'snapshot history', 'snapshot cursor']) {
    test('foreign backup missing $dependency reference still rolls back',
        () async {
      await message('referenced', 0);
      await message('retained', 1);
      switch (dependency) {
        case 'memory':
          await memory('dependent', 'referenced');
        case 'snapshot history':
          await snapshot('run', ['referenced'], 'retained');
        case 'snapshot cursor':
          await snapshot('run', ['retained'], 'referenced');
      }
      final backup = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
      (backup['messages'] as List)
          .removeWhere((row) => (row as Map)['id'] == 'referenced');
      final target = AppDatabase.forValidation();
      addTearDown(target.close);
      await expectLater(
        ApiClient.forDatabase(target).importAll(jsonEncode(backup)),
        throwsA(isA<FormatException>().having(
            (e) => e.message,
            'message',
            dependency == 'memory'
                ? 'v27 memory source message is invalid'
                : 'turn snapshot message is outside its history scope')),
      );
      expect(await target.select(target.conversations).get(), isEmpty);
    });
  }

  test('deleting effective history invalidates stale live state and summary',
      () async {
    await message('old-prefix', 0);
    await message('cursor', 1);
    final digest =
        effectiveHistoryDigest(await readEffectiveHistory(db, 's', 'main'));
    final now = DateTime.utc(2026);
    await db.into(db.characterAgentStates).insert(
          CharacterAgentStatesCompanion.insert(
            sessionId: 's',
            storyLineId: 'main',
            characterId: 'c',
            effectiveHistoryDigest: Value(digest),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.conversationPublicSummaries).insert(
          ConversationPublicSummariesCompanion.insert(
            sessionId: 's',
            storyLineId: 'main',
            effectiveHistoryDigest: Value(digest),
            summaryCursorMessageId: const Value('cursor'),
            summaryCursorRowid: const Value(2),
            summaryPrefixMessageId: const Value('cursor'),
            summaryPrefixRowid: const Value(2),
            summaryPrefixDigest: Value(digest),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await restore();
    await api.deleteMessage('s', 'old-prefix');
    final target = await restore();
    expect(await target.select(target.characterAgentStates).get(), isEmpty);
    expect(
        await target.select(target.conversationPublicSummaries).get(), isEmpty);
    expect(
        await target.select(target.characterAgentBindings).get(), hasLength(1));
  });

  for (final grouped in [false, true]) {
    final action = grouped ? 'rejects truncating' : 'allows retaining';
    test('preflight $action departed history', () async {
      await message('anchor', 0, group: grouped ? 'g' : null);
      await message('departed-line', 1, owner: 'departed');
      await api.updateSessionMembers('s', ['c']);
      final before = await db.select(db.messages).get();
      var tokens = 0;
      final result = await regenerate('anchor', onEvent: (event) {
        if (event is Token) tokens++;
      });
      final after = await db.select(db.messages).get();
      if (grouped) {
        expect(result.outcome, ChatTurnOutcome.failed);
        expect(result.error, 'scope_violation');
        expect(tokens, 0);
        expect(after, before);
      } else {
        expect(result.outcome, ChatTurnOutcome.committed,
            reason: 'error=${result.error}, tokens=$tokens');
        expect(tokens, greaterThan(0));
        expect(after.singleWhere((r) => r.id == 'departed-line'),
            before.singleWhere((r) => r.id == 'departed-line'));
        expect(after.where((r) => r.groupId == 'anchor'), hasLength(2));
      }
    });
  }

  test('unselected departed tail is rejected before provider tokens', () async {
    await message('anchor', 0, group: 'g');
    await message('departed-version', 1,
        owner: 'departed', group: 'other', selected: false);
    await api.updateSessionMembers('s', ['c']);
    final before = await db.select(db.messages).get();
    var tokens = 0;
    final result = await regenerate('anchor', onEvent: (event) {
      if (event is Token) tokens++;
    });
    expect(result.outcome, ChatTurnOutcome.failed);
    expect(result.error, 'scope_violation');
    expect(tokens, 0);
    expect(await db.select(db.messages).get(), before);
  });
}
