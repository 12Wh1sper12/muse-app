import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_snapshot.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'support/pre_v26_memory_schema.dart';
import 'support/pre_v29_fixture.dart';

void main() {
  late AppDatabase db;
  late ApiClient api;
  setUp(() {
    db = AppDatabase.forValidation();
    api = ApiClient.forDatabase(db);
  });
  tearDown(() => db.close());

  for (final defect in ['story', 'member', 'model', 'digest']) {
    test('FIX2 P2-01 strict Agent rejects invalid $defect', () async {
      final line = defect == 'story' ? 'nonexistent' : 'main';
      await _seedBinding(db, line,
          memberIds: defect == 'member' ? '[]' : '["c"]',
          model: defect == 'model' ? 'unqualified' : 'provider:model');
      final now = DateTime.utc(2026);
      await db
          .into(db.characterAgentStates)
          .insert(CharacterAgentStatesCompanion.insert(
            sessionId: 's',
            storyLineId: line,
            characterId: 'c',
            effectiveHistoryRevision: Value(defect == 'digest' ? 99 : 0),
            effectiveHistoryDigest: Value(defect == 'digest' ? 'a' * 64 : ''),
            createdAt: now,
            updatedAt: now,
          ));
      await expectLater(
          requireStrictAgentReady(db, 's', line, 'c'), throwsStateError);
    });
  }

  for (final defect in [
    'missing v26 table',
    'missing private owner',
    'missing legacy session'
  ]) {
    test('FIX2 P2-02 import rejects $defect', () async {
      await db
          .into(db.conversations)
          .insert(ConversationsCompanion.insert(id: 's'));
      await db
          .into(db.memories)
          .insert(MemoriesCompanion.insert(id: 'm', sessionId: 's'));
      final data = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
      final memory = (data['memories'] as List).single as Map<String, dynamic>;
      switch (defect) {
        case 'missing v26 table':
          data.remove('character_agent_states');
        case 'missing private owner':
          memory['character_id'] = 'missing';
          memory['visibility'] = 'private';
        case 'missing legacy session':
          memory['session_id'] = 'missing';
      }
      await expectLater(api.importAll(jsonEncode(data)), throwsFormatException);
      expect((await db.select(db.memories).getSingle()).sessionId, 's');
    });
  }

  test(
      'FIX2 P2-03 v24 physical backup records actual version and retains other DB files',
      () async {
    final dir = await Directory.systemTemp.createTemp('fix2-retention-');
    addTearDown(() => dir.delete(recursive: true));
    final filename = '${dir.path}/muse.db';
    final fixture = sqlite.sqlite3.open(filename);
    fixture.execute('CREATE TABLE conversations (id TEXT PRIMARY KEY)');
    fixture.execute(createPreV26Memories);
    fixture.execute(createPreV29Messages);
    fixture.userVersion = 24;
    fixture.dispose();
    final other = [
      for (var n = 0; n < 4; n++)
        await File('${dir.path}/other.db.v25-pre-migration-2099010101010$n.db')
            .writeAsString('other database retained')
    ];
    final migrated = AppDatabase.forTesting(NativeDatabase(File(filename)));
    try {
      await migrated.customSelect('SELECT 1').get();
    } finally {
      await migrated.close();
    }
    final backup = dir.listSync().whereType<File>().singleWhere((file) =>
        file.path.contains('muse.db.v24-pre-migration-') &&
        file.path.endsWith('.db'));
    final metadata =
        jsonDecode(await File('${backup.path}.json').readAsString()) as Map;
    expect(metadata['schemaVersion'], 24);
    final raw = sqlite.sqlite3.open(backup.path);
    try {
      expect(raw.userVersion, 24);
    } finally {
      raw.dispose();
    }
    expect(
        await Future.wait(other.map((f) => f.exists())), everyElement(isTrue));
  });

  for (final deletion in ['story', 'card', 'session', 'novel']) {
    test('FIX2 P1-05 $deletion deletion clears only affected v26 snapshots',
        () async {
      const line = 'branch';
      await _seedBinding(db, line);
      const payloadBase = {
        'snapshot_schema': 1,
        'run_id': 'affected',
        'attempt_id': 'a',
        'session_id': 's',
        'story_line_id': line,
        'base_session_revision': 0,
        'base_story_revision': 0,
        'effective_history_revision': 0,
        'effective_history_digest': '',
        'public_history_ids': <String>[],
      };
      await db.customStatement(
          "INSERT INTO turn_session_revisions VALUES ('s', 1)");
      await db.customStatement(
          "INSERT INTO turn_story_revisions (session_id, story_line_id, revision) VALUES ('s', 'branch', 1)");
      await db.customStatement("INSERT INTO turn_runs VALUES "
          "('affected', 's', 'branch', 'owner', 0, 0, 'committed', NULL, 0, 1, 1, NULL, 0, 0)");
      await db.customStatement(
          "INSERT INTO turn_attempts VALUES ('affected', 'a', 1, 'committed', NULL, 0, 0)");
      await db.customStatement(
          "INSERT INTO turn_events VALUES ('affected', 0, 'a', 's', "
          "'branch', 0, 0, 'turn_snapshot', 'committed', ?, 0)",
          [
            canonicalJson({
              ...payloadBase,
              'agents': [
                {
                  'character_id': 'c',
                  'card_revision_id': 'r',
                  'model_id': 'provider:model',
                  'preset_digest': 'a' * 64,
                  'private_state_revision': 0,
                  'summary_cursor_message_id': null,
                  'summary_cursor_rowid': null,
                  'summary_prefix_digest': null,
                  'publication_policy': 'public',
                }
              ],
            })
          ]);
      await db.customStatement(
          "INSERT INTO turn_events VALUES ('affected', 1, 'a', 's', "
          "'branch', 0, 0, 'turnCompleted', 'committed', NULL, 1)");
      await api.importAll(await api.exportAll());
      final repository = TurnRepository(db);
      final before = await repository.readCommittedEvents('affected');
      expect(before.first.kind.name, 'turnSnapshot');
      switch (deletion) {
        case 'story':
          await api.deleteStoryLineInSession('s', line);
        case 'card':
          await api.deleteCard('c');
        case 'session':
          await api.deleteSession('s');
        case 'novel':
          await api.deleteNovel('n');
      }
      await api.importAll(await api.exportAll());
      final rows = await db
          .customSelect("SELECT sequence, kind, payload_json FROM turn_events "
              "WHERE run_id='affected' ORDER BY sequence")
          .get();
      expect(rows.map((row) => row.read<String>('kind')),
          ['turnSnapshotRetired', 'turnCompleted']);
      expect(rows.first.read<int>('sequence'), 0);
      expect(rows.first.readNullable<String>('payload_json'), isNull);
      final replayed = await repository.readCommittedEvents('affected');
      expect(replayed.map((event) => event.kind.name),
          ['turnSnapshotRetired', 'turnCompleted']);
    });
  }
}

Future<void> _seedBinding(AppDatabase db, String line,
    {String memberIds = '["c"]', String model = 'provider:model'}) async {
  final now = DateTime.utc(2026);
  await db
      .into(db.scenarios)
      .insert(ScenariosCompanion.insert(id: 'n', name: 'N'));
  await db.into(db.conversations).insert(ConversationsCompanion.insert(
        id: 's',
        novelId: const Value('n'),
        memberIds: Value(memberIds),
        storyLines: const Value('[{"id":"main"},{"id":"branch"}]'),
      ));
  await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
        id: 'c',
        name: 'C',
        currentRevisionId: const Value('r'),
      ));
  await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
      id: 'r', cardId: 'c', data: '{}', sourceStatus: 'created'));
  await db.into(db.characterAgentBindings).insert(
        CharacterAgentBindingsCompanion.insert(
          sessionId: 's',
          storyLineId: line,
          characterId: 'c',
          cardRevisionId: 'r',
          modelId: model,
          createdAt: now,
          updatedAt: now,
        ),
      );
}
