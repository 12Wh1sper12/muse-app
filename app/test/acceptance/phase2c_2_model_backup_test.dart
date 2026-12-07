import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/turn_model_snapshot.dart';
import 'package:muse_app/core/turn_snapshot.dart';
import '../support/pre_v29_fixture.dart';

Future<({String session, String owner, String revision})> seed(
    ApiClient api, AppDatabase db) async {
  final card = await api.createCard({'name': 'Model backup fixture'});
  final owner = card['id'] as String;
  final session =
      (await api.createSession(mode: 'single', memberIds: [owner])).id;
  final revision = (await api.getSessionBindings(session))[owner]!;
  final now = DateTime.utc(2026);
  await db.into(db.characterAgentBindings).insert(
        CharacterAgentBindingsCompanion.insert(
          sessionId: session,
          storyLineId: 'main',
          characterId: owner,
          cardRevisionId: revision,
          modelId: 'mock:actor',
          createdAt: now,
          updatedAt: now,
        ),
      );
  return (session: session, owner: owner, revision: revision);
}

// The original attempt fails and a separate run commits using the same
// operation. Keep the origin sorted after the retry to exercise indexing.
Future<void> seedJournal(
  AppDatabase db,
  ({String session, String owner, String revision}) scope, {
  bool complete = true,
}) async {
  const runInsert = '''
    INSERT INTO turn_runs (run_id,session_id,story_line_id,owner_id,
      base_session_revision,base_story_revision,phase,active_attempt_id,
      lease_expires_at,committed_session_revision,committed_story_revision,
      created_at,updated_at)
    VALUES (?,?,'main','fixture',0,0,?,?,1,?,?,1,1)
  ''';
  await db.customStatement(
      'INSERT INTO turn_session_revisions (session_id,revision) VALUES (?,0)',
      [scope.session]);
  await db.customStatement(
      "INSERT INTO turn_story_revisions (session_id,story_line_id,revision) "
      "VALUES (?,'main',0)",
      [scope.session]);
  await db.customStatement(runInsert, [
    'z-origin',
    scope.session,
    complete ? 'failed' : 'running',
    complete ? null : 'original',
    null,
    null,
  ]);
  const attemptInsert = '''
    INSERT INTO turn_attempts
      (run_id,attempt_id,attempt_number,phase,created_at,updated_at)
    VALUES (?,?,1,?,1,1)
  ''';
  await db.customStatement(
      attemptInsert, ['z-origin', 'original', complete ? 'failed' : 'running']);
  final parameters = {
    'temperature': 0.23,
    'top_p': 0.7,
    'max_tokens': 600,
    'frequency_penalty': 0,
    'presence_penalty': 0,
    'stop': <String>[],
    'reasoning': null,
    'context_window': 8192,
    'story_scale': 'off',
  };
  final payload = <String, dynamic>{
    'snapshot_schema': 1,
    'operation_id': 'fixture-operation',
    'session_id': scope.session,
    'story_line_id': 'main',
    'anchor_message_id': null,
    'anchor_message_version': null,
    'base_session_revision': 0,
    'base_story_revision': 0,
    'effective_history_revision': 0,
    'effective_history_non_append_revision': 0,
    'effective_history_digest': effectiveHistoryDigest([]),
    'intent_digest': '1' * 64,
    'member_digest': '2' * 64,
    'worldbook_source_digest': '3' * 64,
    'worldbook_scan_digest': '4' * 64,
    'agents': [
      {
        'character_id': scope.owner,
        'card_revision_id': scope.revision,
        'binding_revision': 0,
        'authorization_digest': '5' * 64,
        'model_id': 'mock:actor',
        'route_digest': '6' * 64,
        'parameters': parameters,
        'parameters_digest': turnSnapshotDigest(parameters),
        'source': 'binding',
      }
    ],
  };
  Future<void> write(String run, String attempt, int sequence, String kind,
          String semantics, Map<String, dynamic> body) =>
      db.customStatement('''
        INSERT INTO turn_events (run_id, sequence, attempt_id, session_id,
          story_line_id, base_session_revision, base_story_revision, kind,
          semantics, payload_json, created_at)
        VALUES (?,?,?,?,'main',0,0,?,?,?,1)
      ''', [
        run,
        sequence,
        attempt,
        scope.session,
        kind,
        semantics,
        jsonEncode(body)
      ]);

  await write(
      'z-origin', 'original', 0, turnModelSnapshotKind, 'provisional', payload);
  if (complete) {
    await db.customStatement(
        runInsert, ['a-retry', scope.session, 'committed', null, 0, 0]);
    await db.customStatement(attemptInsert, ['a-retry', 'retry', 'committed']);
    final reference = turnModelSnapshotReference(payload);
    await write('a-retry', 'retry', 0, turnModelSnapshotAttemptKind,
        'provisional', reference);
    await write('a-retry', 'retry', 1, turnModelSnapshotCommittedKind,
        'committed', reference);
  }
}

List<Map<String, dynamic>> events(Map<String, dynamic> backup) =>
    (backup['turn_events'] as List).cast<Map<String, dynamic>>();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase source;
  late AppDatabase target;
  late ApiClient sourceApi;
  late ApiClient targetApi;

  setUp(() async {
    source = AppDatabase.forValidation();
    target = AppDatabase.forValidation();
    final files = await Directory.systemTemp.createTemp('muse-2c2-backup-');
    sourceApi =
        ApiClient.forDatabase(source, cardArtStore: CardArtStore(files.path));
    targetApi =
        ApiClient.forDatabase(target, cardArtStore: CardArtStore(files.path));
    addTearDown(() async {
      await source.close();
      await target.close();
      await files.delete(recursive: true);
    });
  });

  test('JSON 3 remains readable and model journal uses JSON 5 / portable 1',
      () async {
    final scope = await seed(sourceApi, source);
    Map<String, dynamic> v27(String raw, int format) {
      final old = jsonDecode(raw) as Map<String, dynamic>
        ..['physicalSchemaVersion'] = 27
        ..['formatVersion'] = format
        ..['v27PhysicalContract'] = 1;
      removeV29SnapshotFields(old);
      for (final row in (old['conversations'] as List).cast<Map>()) {
        row.remove('strict_model_overrides');
      }
      return old;
    }

    final legacy = v27(await sourceApi.exportAll(), 3);
    await targetApi.importAll(jsonEncode(legacy));
    await seedJournal(source, scope);

    final json = await sourceApi.exportAll();
    final frozen = jsonDecode(json) as Map<String, dynamic>;
    expect((frozen['physicalSchemaVersion'], frozen['formatVersion']), (30, 6));
    expect(events(frozen), hasLength(3));
    await targetApi.importAll(jsonEncode(v27(json, 4)));
    expect(events(jsonDecode(await targetApi.exportAll())), events(frozen));
    await targetApi.importAll(json);
    expect(events(jsonDecode(await targetApi.exportAll())), events(frozen));

    final portable = await sourceApi.exportPortableBackup();
    expect((jsonDecode(portable) as Map)['packageVersion'], 1);
    await targetApi.importPortableBackup(portable,
        operationId: 'fixture-restore');
    expect(events(jsonDecode(await targetApi.exportAll())), events(frozen));
  });

  for (final defect in [
    'old format',
    'checksum',
    'origin',
    'attempt',
    'scope'
  ]) {
    test('rejects model journal with invalid $defect before replacing data',
        () async {
      await seedJournal(source, await seed(sourceApi, source));
      final raw =
          jsonDecode(await sourceApi.exportAll()) as Map<String, dynamic>;
      final journal = events(raw);
      final ref = journal
          .singleWhere((row) => row['kind'] == turnModelSnapshotCommittedKind);
      switch (defect) {
        case 'old format':
          raw['formatVersion'] = 3;
        case 'checksum':
          ref['payload_digest'] = '0' * 64;
        case 'origin':
          final payload =
              jsonDecode(ref['payload_json'] as String) as Map<String, dynamic>;
          payload['snapshot_digest'] = '0' * 64;
          ref['payload_json'] = jsonEncode(payload);
          ref['payload_digest'] = turnSnapshotDigest(payload);
        case 'attempt':
          journal.removeWhere(
              (row) => row['kind'] == turnModelSnapshotAttemptKind);
          ref['sequence'] = 0;
        case 'scope':
          ref['session_id'] = 'another-session';
      }
      final original = await seed(targetApi, target);
      await expectLater(
          targetApi.importAll(jsonEncode(raw)), throwsFormatException);
      expect((await target.select(target.conversations).getSingle()).id,
          original.session);
    });
  }

  test('portable restore abandons an active model run and retains its evidence',
      () async {
    await seedJournal(source, await seed(sourceApi, source), complete: false);
    final portable = await sourceApi.exportPortableBackup();
    await targetApi.importPortableBackup(portable,
        operationId: 'interrupted-restore');
    final snapshot =
        jsonDecode(await targetApi.exportAll()) as Map<String, dynamic>;
    final run = (snapshot['turn_runs'] as List).single as Map;
    expect(run['phase'], 'failed');
    expect(run['active_attempt_id'], isNull);
    expect(run['error_code'], 'backup_model_operation_historical');
    expect(events(snapshot).single['kind'], turnModelSnapshotKind);
  });

  for (final deleteSession in [true, false]) {
    test(
        'scope retirement clears model origin and references session=$deleteSession',
        () async {
      final scope = await seed(sourceApi, source);
      await seedJournal(source, scope);
      if (deleteSession) {
        await sourceApi.deleteSession(scope.session);
      } else {
        await sourceApi.deleteCard(scope.owner);
      }
      final retired = await source
          .customSelect('SELECT run_id, sequence, kind, payload_json '
              'FROM turn_events ORDER BY run_id, sequence')
          .get();
      expect(
          retired.map(
              (row) => (row.read<String>('run_id'), row.read<int>('sequence'))),
          [('a-retry', 0), ('a-retry', 1), ('z-origin', 0)]);
      expect(retired.map((row) => row.read<String>('kind')),
          everyElement('turnSnapshotRetired'));
      expect(retired.map((row) => row.readNullable<String>('payload_json')),
          everyElement(isNull));
    });
  }
}
