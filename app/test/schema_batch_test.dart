import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/backup_transfer.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/memory_scope.dart';
import 'package:muse_app/core/memory_vec.dart';
import 'package:muse_app/core/scoped_summary.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_commit_buffer.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/d_v26_fixture.dart';

void main() {
  late AppDatabase db;
  final now = DateTime.utc(2026);
  const key = ScopedSummaryKey.public('fixture', 'main');
  const privateKey = ScopedSummaryKey.private('fixture', 'main', 'active');

  Future<void> append(String id) =>
      withEffectiveHistoryMutation(db, 'fixture', 'main', () async {
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: id,
              sessionId: 'fixture',
              role: 'assistant',
              characterId: const Value('active'),
              content: Value('body $id'),
              createdAt: Value(now),
            ));
      });

  Future<void> seed() async {
    for (final owner in ['active', 'retired']) {
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
            id: owner,
            name: owner,
            currentRevisionId: Value('$owner-r'),
          ));
      await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
            id: '$owner-r',
            cardId: owner,
            data: '{}',
            sourceStatus: 'created',
          ));
      await db
          .into(db.characterAgentBindings)
          .insert(CharacterAgentBindingsCompanion.insert(
            sessionId: 'fixture',
            storyLineId: 'main',
            characterId: owner,
            cardRevisionId: '$owner-r',
            modelId: 'test:actor',
            createdAt: now,
            updatedAt: now,
          ));
    }
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 'fixture',
          memberIds: const Value('["active","retired"]'),
          memberRevisions:
              const Value('{"active":"active-r","retired":"retired-r"}'),
        ));
    await append('m1');
  }

  Future<ScopedSummaryRefreshResult> refresh(ScopedSummaryKey key,
          [ScopedSummaryGenerator? gen]) =>
      refreshScopedSummary(
        db,
        key,
        messageTrigger: 1,
        generate: gen ?? (_, __) async => 'summary',
      );

  Future<void> derive(MemoryWriteRoute route) => ingestDerived(
      db,
      'fixture',
      [
        {
          'source_message_id': 'm1',
          'content': 'body m1',
          'role': 'assistant',
          'character_id': 'active'
        },
      ],
      LocalHashEmbedder(),
      storyLineId: 'main',
      route: route);

  Future<List<Map<String, dynamic>>> journal(AppDatabase database) async =>
      (await database.customSelect('SELECT * FROM turn_events').get())
          .map((row) => row.data)
          .toList();

  Future<CharacterAgentState> storeState({bool trusted = false}) async {
    final identity = await captureEffectiveHistoryState(db, 'fixture', 'main');
    final authorization =
        (await readFixedAgentAuthorization(db, 'fixture', 'main', 'active'))!;
    final stamp = trusted ? fixedAgentAuthorizationDigest(authorization) : null;
    await db.into(db.characterAgentStates).insertOnConflictUpdate(
          CharacterAgentStatesCompanion.insert(
            sessionId: 'fixture',
            storyLineId: 'main',
            characterId: 'active',
            stateJson: const Value('{"opaque":1}'),
            authorizationDigest: Value(stamp),
            effectiveHistoryRevision: Value(identity.revision),
            effectiveHistoryDigest: Value(identity.digest),
            createdAt: now,
            updatedAt: now,
          ),
        );
    return db.select(db.characterAgentStates).getSingle();
  }

  test(
      'closed D v26 file upgrades and reopens, with legacy coverage read-only for C4',
      () async {
    final dir = await Directory.systemTemp.createTemp('schema27-d-v26-');
    addTearDown(() => dir.delete(recursive: true));
    final file = await writeDPhysicalV26(File('${dir.path}/muse.db'));
    final old = _physicalSnapshot(file);
    expect(old['version'], 26);
    db = AppDatabase.forTesting(NativeDatabase(file));
    try {
      expect(
          (await db.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          30);
      expect(await journal(db), old['events']);
      final activeSummary = await (db.select(db.characterPrivateSummaries)
            ..where((row) => row.characterId.equals('active')))
          .getSingle();
      final retiredSummary = await (db.select(db.characterPrivateSummaries)
            ..where((row) => row.characterId.equals('retired')))
          .getSingle();
      expect(activeSummary.nonAppendRevision, isNull);
      expect(retiredSummary.effectiveHistoryDigest,
          activeSummary.effectiveHistoryDigest);
      expect(await readScopedSummaryForInjection(db, privateKey), 'summary');
      expect(await readScopedSummaryForInjection(db, key), 'summary');
      expect(
          await readScopedSummaryForInjection(
              db, const ScopedSummaryKey.private('fixture', 'main', 'retired')),
          isNull);
      final states = await db.select(db.characterAgentStates).get();
      expect(states.map((r) => r.stateJson),
          unorderedEquals(['{"opaque":"active"}', '{"opaque":"retired"}']));
      expect(states.every((r) => r.authorizationDigest == null), isTrue);
      await expectLater(
          requireStrictAgentReady(db, 'fixture', 'main', 'active'),
          throwsStateError);
      expect((await db.select(db.memories).getSingle()).sourceMessageId, 'm1');
      final restored = AppDatabase.forValidation();
      try {
        await ApiClient.forDatabase(restored)
            .importAll(await ApiClient.forDatabase(db).exportAll());
        expect(
            await restored.select(restored.characterAgentStates).get(), states);
        await expectLater(
            requireStrictAgentReady(restored, 'fixture', 'main', 'active'),
            throwsStateError);
      } finally {
        await restored.close();
      }

      await append('m2');
      final first = await refresh(key, (previous, events) async {
        expect(previous, isEmpty);
        expect(events.map((row) => row['content']), ['body m1', 'body m2']);
        return 'first v27';
      });
      expect(first.status, ScopedSummaryRefreshStatus.rebuilt);
      expect(first.fallbackReason, 'missing_mutation_evidence');
      await refresh(privateKey);
      expect(await db.select(db.characterAgentStates).get(), states);
      await expectLater(
          requireStrictAgentReady(db, 'fixture', 'main', 'active'),
          throwsStateError);
    } finally {
      await db.close();
    }
    final backup = dir.listSync().whereType<File>().singleWhere((f) =>
        f.path.contains('.v26-pre-migration-') && f.path.endsWith('.db'));
    expect(_physicalSnapshot(backup), old);

    db = AppDatabase.forTesting(NativeDatabase(file));
    try {
      await append('m3');
      final next = await refresh(key, (previous, events) async {
        expect(previous, 'first v27');
        expect(events.map((row) => row['content']), ['body m3']);
        return 'extended after reopen';
      });
      expect(next.status, ScopedSummaryRefreshStatus.extended);
      expect(next.sourceRevision, 3);
      expect(await journal(db), old['events']);
    } finally {
      await db.close();
    }
  });

  test('failed v27 constraint verification rolls back old D rows and journal',
      () async {
    final dir = await Directory.systemTemp.createTemp('schema27-rollback-');
    addTearDown(() => dir.delete(recursive: true));
    final file = await writeDPhysicalV26(File('${dir.path}/muse.db'));
    final old = _physicalSnapshot(file);
    final fault = _MigrationValidationFault(NativeDatabase(file));
    try {
      await expectLater(
          fault.customSelect('SELECT 1').get(),
          throwsA(isA<StateError>().having(
              (error) => error.message,
              'message',
              contains(
                  'v27 schema definition mismatch: memories_scope_source_idx'))));
    } finally {
      await fault.close();
    }
    expect(_physicalSnapshot(file), old);
    final backup = dir.listSync().whereType<File>().singleWhere((f) =>
        f.path.contains('.v26-pre-migration-') && f.path.endsWith('.db'));
    expect(_physicalSnapshot(backup), old);
    final retry = AppDatabase.forTesting(NativeDatabase(file));
    final fresh = AppDatabase.forValidation();
    try {
      expect(await journal(retry), old['events']);
      Future<Map<String, String>> constraints(AppDatabase db) async => {
            for (final row in await db
                .customSelect(
                    "SELECT name, sql FROM sqlite_master WHERE tbl_name IN "
                    "('memories', 'turn_story_revisions', 'character_agent_states', "
                    "'character_private_summaries', 'conversation_public_summaries') "
                    "AND sql IS NOT NULL ORDER BY name")
                .get())
              row.read<String>('name'): row.read<String>('sql'),
          };
      expect(await constraints(retry), await constraints(fresh));
    } finally {
      await retry.close();
      await fresh.close();
    }
  });

  for (final portable in [false, true]) {
    final path = portable ? 'portable' : 'JSON';
    test(
        '$path v27 real-file restore checks independent proof and remaps public/private cursors',
        () async {
      final dir = await Directory.systemTemp.createTemp('schema27-roundtrip-');
      addTearDown(() => dir.delete(recursive: true));
      db =
          AppDatabase.forTesting(NativeDatabase(File('${dir.path}/source.db')));
      addTearDown(db.close);
      await seed();
      await db.customStatement('UPDATE messages SET rowid = rowid + 100');
      final sourceApi = ApiClient.forDatabase(db,
          cardArtStore: CardArtStore('${dir.path}/source-assets'));
      // Start with a nonzero mutation count that must travel with both proofs.
      await sourceApi.editMessage('fixture', 'm1', 'changed');
      await sourceApi.editMessage('fixture', 'm1', 'body m1');
      await refresh(key);
      await refresh(privateKey);
      await append('m2');
      final state = await storeState(trusted: true);
      await derive(MemoryWriteRoute.globalMemory(
          authority: MemoryWriteAuthority.authorizedSource));
      final memory = await db.select(db.memories).getSingle();

      final snapshot = portable
          ? await sourceApi.exportPortableBackup()
          : await sourceApi.exportAll();
      final targetFile = File('${dir.path}/target.db');
      var target = AppDatabase.forTesting(NativeDatabase(targetFile));
      try {
        final targetApi = ApiClient.forDatabase(target,
            cardArtStore: CardArtStore('${dir.path}/target-assets'));
        if (portable) {
          expect(
              (await BackupTransfer(targetApi).preview(snapshot)).formatVersion,
              6);
          await targetApi.importPortableBackup(snapshot,
              operationId: 'new-v27');
        } else {
          await targetApi.importAll(snapshot);
        }
      } finally {
        await target.close();
      }
      target = AppDatabase.forTesting(NativeDatabase(targetFile));
      try {
        expect(await target.select(target.characterAgentStates).getSingle(),
            state);
        await requireStrictAgentReady(target, 'fixture', 'main', 'active');
        expect(await target.select(target.memories).getSingle(), memory);
        final public =
            await target.select(target.conversationPublicSummaries).getSingle();
        final private =
            await target.select(target.characterPrivateSummaries).getSingle();
        expect(public.nonAppendRevision, 2);
        expect(private.nonAppendRevision, 2);
        expect((public.summaryCursorRowid, private.summaryCursorRowid), (1, 1));
        expect(public.summaryCursorMessageId, 'm1');
        expect(private.summaryCursorMessageId, 'm1');
        for (final scope in [key, privateKey]) {
          final result = await refreshScopedSummary(target, scope,
              messageTrigger: 1, generate: (previous, events) async {
            expect(previous, 'summary');
            expect(events.map((row) => row['content']), ['body m2']);
            return 'new text';
          });
          expect(result.status, ScopedSummaryRefreshStatus.extended);
          expect(result.sourceRevision, 4);
        }
        expect(await target.select(target.characterAgentStates).getSingle(),
            state);
      } finally {
        await target.close();
      }
    });
  }

  test(
      'the D backup is rejected before JSON replacement or portable publication',
      () async {
    final dir = await Directory.systemTemp.createTemp('reject-d-v26-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/target.db');
    db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    await seed();
    final api = ApiClient.forDatabase(db,
        cardArtStore: CardArtStore('${dir.path}/assets'));
    final old = utf8.decode(gzip.decode(
        await File('test/support/fixtures/d-v26-schema-batch.json.gz')
            .readAsBytes()));
    final before = await api.exportAll();
    final expected = throwsA(isA<FormatException>().having(
        (error) => error.message,
        'message',
        contains('unsupported v26 backup contract')));
    await expectLater(api.importAll(old), expected);
    final envelope = jsonEncode({
      'packageVersion': 1,
      'snapshot': jsonDecode(old),
      'resources': [],
    });
    await expectLater(BackupTransfer(api).preview(envelope), expected);
    await expectLater(
        api.importPortableBackup(envelope, operationId: 'old-v26'), expected);
    expect(await api.exportAll(), before);
    expect(await db.select(db.backupRestoreOperations).get(), isEmpty);
    expect(await Directory('${dir.path}/assets').exists(), isFalse);
  });

  group('schema batch source boundaries', () {
    setUp(() async {
      db = AppDatabase.forValidation();
      addTearDown(db.close);
      await seed();
    });

    test('explicit global persists', () async {
      await derive(MemoryWriteRoute.globalMemory(
          authority: MemoryWriteAuthority.userOperation));
      expect((await db.select(db.memories).getSingle()).visibility, 'global');
    });

    test('pure append extends, covered edit and revert forces full', () async {
      await refresh(key);
      await append('m2');
      final result = await refresh(key, (previous, events) async {
        expect(previous, 'summary');
        expect(events.map((row) => row['content']), ['body m2']);
        return 'extended';
      });
      expect(result.status, ScopedSummaryRefreshStatus.extended);
      final api = ApiClient.forDatabase(db);
      await api.editMessage('fixture', 'm1', 'edited');
      await api.editMessage('fixture', 'm1', 'body m1');
      await append('m3');
      await refresh(key, (previous, events) async {
        expect(previous, '');
        expect(events.map((row) => row['content']),
            ['body m1', 'body m2', 'body m3']);
        return 'rebuilt';
      });
    });

    test('selecting away and back invalidates C4 at the same physical cursor',
        () async {
      await withEffectiveHistoryMutation(db, 'fixture', 'main', () async {
        await (db.update(db.messages)..where((t) => t.id.equals('m1')))
            .write(const MessagesCompanion(groupId: Value('versions')));
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: 'other',
              sessionId: 'fixture',
              role: 'assistant',
              groupId: const Value('versions'),
              version: const Value(1),
              isSelected: const Value(false),
              content: const Value('other version'),
              createdAt: Value(now),
            ));
      });
      await append('cursor');
      final original = await refresh(key);
      final before = await readHistoryRevisions(db, 'fixture', 'main');
      final api = ApiClient.forDatabase(db);
      final gateway = ApiChatGateway(api);
      await api.editMessage('fixture', 'm1', 'body m1');
      await api.editMessage('fixture', 'other', 'non-effective edit');
      expect(await readHistoryRevisions(db, 'fixture', 'main'), before);
      await gateway.switchVersion('fixture', 'main', 'versions', 1);
      await gateway.switchVersion('fixture', 'main', 'versions', 0);
      await append('next');
      final accepted = (await readScopedSummaryInput(db, key))!;
      expect(accepted.cursorRowid, original.input!.cursorRowid);
      expect(accepted.sourceDigest, original.sourceDigest);
      final refreshed = await refresh(key, (previous, events) async {
        expect(previous, isEmpty);
        expect(events.map((r) => r['content']),
            ['body m1', 'body cursor', 'body next']);
        return 'rebuilt';
      });
      expect(refreshed.fallbackReason, 'non_append_history_change');
      final after = await readHistoryRevisions(db, 'fixture', 'main');
      expect(after.nonAppendRevision, before.nonAppendRevision + 2);
    });

    test('suffix edits conservatively require a full refresh', () async {
      await refresh(key);
      await append('suffix');
      await ApiClient.forDatabase(db)
          .editMessage('fixture', 'suffix', 'edited suffix');
      expect(await readScopedSummaryForInjection(db, key), 'summary');
      final refreshed = await refresh(key, (previous, events) async {
        expect(previous, isEmpty);
        expect(events.map((r) => r['content']), ['body m1', 'edited suffix']);
        return 'rebuilt';
      });
      expect(refreshed.status, ScopedSummaryRefreshStatus.rebuilt);
      expect(refreshed.fallbackReason, 'non_append_history_change');
    });

    test('direct and coordinator non-append evidence rolls back with history',
        () async {
      await refresh(key);
      final before = await readHistoryRevisions(db, 'fixture', 'main');
      final api = ApiClient.forDatabase(db);
      await expectLater(db.transaction(() async {
        await api.editMessage('fixture', 'm1', 'direct attempt');
        expect(
            (await readHistoryRevisions(db, 'fixture', 'main'))
                .nonAppendRevision,
            1);
        throw StateError('direct rollback');
      }), throwsStateError);
      expect(await readHistoryRevisions(db, 'fixture', 'main'), before);
      expect((await db.select(db.messages).getSingle()).content, 'body m1');

      final repo = TurnRepository(db);
      final run = await repo.acquire(
          sessionId: 'fixture',
          storyLineId: 'main',
          runId: 'edit',
          ownerId: 'owner');
      await repo.startAttempt(
          runId: 'edit', ownerId: 'owner', attemptId: 'attempt');
      await repo.beginCommit(
          runId: 'edit', ownerId: 'owner', attemptId: 'attempt');
      final buffer = TurnCommitBuffer(sessionId: 'fixture', storyLineId: 'main')
        ..updateMessage(
            id: 'm1',
            sessionId: 'fixture',
            storyLineId: 'main',
            values: const MessagesCompanion(content: Value('committed edit')));
      await expectLater(
          repo.commit(
            runId: 'edit',
            ownerId: 'owner',
            attemptId: 'attempt',
            baseRevision: run.baseRevision,
            messageBuffer: buffer,
            buildTerminalEvents: (_, __) => throw StateError('commit rollback'),
          ),
          throwsStateError);
      expect(await readHistoryRevisions(db, 'fixture', 'main'), before);
      expect((await db.select(db.messages).getSingle()).content, 'body m1');
      expect(await readScopedSummaryForInjection(db, key), 'summary');
      final result = await repo.commit(
        runId: 'edit',
        ownerId: 'owner',
        attemptId: 'attempt',
        baseRevision: run.baseRevision,
        messageBuffer: buffer,
      );
      expect(result.didCommit, isTrue);
      expect(await readHistoryRevisions(db, 'fixture', 'main'), (
        revision: before.revision + 1,
        nonAppendRevision: before.nonAppendRevision + 1
      ));
      expect(await readScopedSummaryForInjection(db, key), isNull);
    });

    test(
        'restore rejects a global/private version edge and tampered mutation stamp',
        () async {
      await derive(const MemoryWriteRoute.agent());
      await derive(MemoryWriteRoute.globalMemory(
          authority: MemoryWriteAuthority.userOperation));
      await refresh(key);
      final api = ApiClient.forDatabase(db);
      final before = await api.exportAll();
      final mixedChain = jsonDecode(before) as Map<String, dynamic>;
      final memories = (mixedChain['memories'] as List).cast<Map>();
      memories.singleWhere((r) => r['visibility'] == 'global')['prev_id'] =
          memories.singleWhere((r) => r['visibility'] == 'private')['id'];
      await expectLater(
          api.importAll(jsonEncode(mixedChain)),
          throwsA(isA<FormatException>()
              .having((e) => e.message, 'message', contains('version chain'))));
      final tampered = jsonDecode(before) as Map<String, dynamic>;
      (tampered['effective_history_scopes'] as List)
          .single['non_append_revision'] = 1;
      await expectLater(
          api.importAll(jsonEncode(tampered)),
          throwsA(isA<FormatException>().having((e) => e.message, 'message',
              contains('history identity mismatch'))));
      expect(await api.exportAll(), before);
    });

    test('summary refresh leaves opaque state and source untouched', () async {
      await refresh(privateKey);
      final before = await storeState();
      await expectLater(
          requireStrictAgentReady(db, 'fixture', 'main', 'active'),
          throwsStateError);
      await append('m2');
      await refresh(privateKey);
      final after = await db.select(db.characterAgentStates).getSingle();
      expect(after, before);
      await expectLater(
          requireStrictAgentReady(db, 'fixture', 'main', 'active'),
          throwsStateError);
      final summary = await db.select(db.characterPrivateSummaries).getSingle();
      await storeState(trusted: true);
      await requireStrictAgentReady(db, 'fixture', 'main', 'active');
      expect(
          await db.select(db.characterPrivateSummaries).getSingle(), summary);
      await db.update(db.characterAgentBindings).write(
          const CharacterAgentBindingsCompanion(
              modelId: Value('test:changed')));
      expect(await readScopedSummaryForInjection(db, privateKey), isNull);
      await expectLater(
          requireStrictAgentReady(db, 'fixture', 'main', 'active'),
          throwsStateError);
    });
  });
}

// Inspect the old file with SQLite directly, without applying any migration.
Map<String, Object?> _physicalSnapshot(File file) {
  final db = sqlite3.open(file.path, mode: OpenMode.readOnly);
  try {
    List<Map<String, Object?>> rows(String sql) =>
        db.select(sql).map((row) => Map<String, Object?>.from(row)).toList();
    return {
      'version': db.userVersion,
      'schema': rows(
          'SELECT type, name, tbl_name, sql FROM sqlite_master ORDER BY name'),
      'messages': rows('SELECT rowid, * FROM messages ORDER BY rowid'),
      'states':
          rows('SELECT * FROM character_agent_states ORDER BY character_id'),
      'summaries': rows('SELECT * FROM conversation_public_summaries'),
      'memories': rows('SELECT rowid, * FROM memories ORDER BY rowid'),
      'revisions': rows('SELECT * FROM turn_story_revisions'),
      'events': rows('SELECT * FROM turn_events'),
    };
  } finally {
    db.dispose();
  }
}

class _MigrationValidationFault extends AppDatabase {
  _MigrationValidationFault(super.executor) : super.forTesting();

  @override
  Future<void> customStatement(String statement, [List<dynamic>? args]) async {
    await super.customStatement(statement, args);
    if (statement.contains(
        'CREATE TRIGGER IF NOT EXISTS memories_v27_validate_update')) {
      await super.customStatement('DROP INDEX memories_scope_source_idx');
    }
  }
}
