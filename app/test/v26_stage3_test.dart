import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/backup_transfer.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/chat/story_line.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/memory_vec.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_snapshot.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import 'support/d_v26_fixture.dart';
import 'support/pre_v26_memory_schema.dart';
import 'support/pre_v29_fixture.dart';

const _legacyMemoryColumns = [
  'id',
  'session_id',
  'character_id',
  'content',
  'embedding',
  'importance',
  'importance_dims',
  'prev_id',
  'is_superseded',
  'created_at',
];

void _createV25Fixture(File file) {
  final raw = sqlite3.sqlite3.open(file.path);
  try {
    raw.execute('PRAGMA journal_mode = WAL');
    raw.execute('''CREATE TABLE conversations (
      id TEXT PRIMARY KEY,
      memory TEXT
    )''');
    raw.execute(createPreV26Memories);
    raw.execute(createPreV29Messages);
    raw.execute('PRAGMA user_version = 25');
    raw.execute('INSERT INTO conversations (id, memory) VALUES (?, ?)',
        ['fixture-session', 'v25-summary-before']);
    raw.execute(
      '''INSERT INTO memories
        (id, session_id, character_id, content, embedding, importance,
         importance_dims, prev_id, is_superseded, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
      [
        'fixture-previous',
        'fixture-session',
        'fixture-character',
        'previous content',
        '[0.25,0.75]',
        0.375,
        '{"emotional":0.1,"plot":0.2,"factual":0.3}',
        null,
        0,
        1700000000,
      ],
    );
    raw.execute(
      '''INSERT INTO memories
        (id, session_id, character_id, content, embedding, importance,
         importance_dims, prev_id, is_superseded, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
      [
        'fixture-current',
        'fixture-session',
        'fixture-character',
        'current content',
        '[0.5,1.0]',
        0.625,
        '{"emotional":0.4,"plot":0.5,"factual":0.6}',
        'fixture-previous',
        1,
        1700000001,
      ],
    );
  } finally {
    raw.dispose();
  }
}

List<Map<String, dynamic>> _legacyMemoryRows(File file) {
  final raw = sqlite3.sqlite3.open(file.path);
  try {
    return raw
        .select(
            'SELECT ${_legacyMemoryColumns.join(', ')} FROM memories ORDER BY id')
        .map(Map<String, dynamic>.from)
        .toList();
  } finally {
    raw.dispose();
  }
}

List<Map<String, dynamic>> _schemaShape(File file) {
  final raw = sqlite3.sqlite3.open(file.path);
  try {
    return raw
        .select("""SELECT type, name, tbl_name, sql FROM sqlite_master
          WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name, tbl_name""")
        .map(Map<String, dynamic>.from)
        .toList();
  } finally {
    raw.dispose();
  }
}

AppDatabase _openFixture(File file) =>
    AppDatabase.forTesting(NativeDatabase(file));

class _MigrationFaultDatabase extends AppDatabase {
  _MigrationFaultDatabase(super.executor) : super.forTesting();

  var armed = true;

  @override
  Migrator createMigrator() => _MigrationFaultMigrator(this);
}

class _MigrationFaultMigrator extends Migrator {
  _MigrationFaultMigrator(this.owner) : super(owner);

  final _MigrationFaultDatabase owner;

  @override
  Future<void> createTable(TableInfo table) {
    if (owner.armed && table.actualTableName == 'character_agent_states') {
      owner.armed = false;
      throw StateError('injected v26 migration failure');
    }
    return super.createTable(table);
  }
}

class _ReopenProbeDatabase extends AppDatabase {
  _ReopenProbeDatabase(super.executor) : super.forTesting();

  var upgradeCalls = 0;

  @override
  MigrationStrategy get migration {
    final base = super.migration;
    return MigrationStrategy(
      onCreate: base.onCreate,
      beforeOpen: base.beforeOpen,
      onUpgrade: (migrator, from, to) async {
        upgradeCalls += 1;
        await base.onUpgrade(migrator, from, to);
      },
    );
  }
}

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forValidation();
    await db.customSelect('SELECT 1').get();
  });

  tearDown(() => db.close());

  test('v27 physical schema and checks are present', () async {
    expect(
        (await db.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        31);
    final tables = await db
        .customSelect("SELECT name FROM sqlite_master WHERE type = 'table'")
        .get();
    final names = tables.map((r) => r.read<String>('name')).toSet();
    expect(
        names,
        containsAll([
          'character_agent_bindings',
          'character_agent_states',
          'character_private_summaries',
          'conversation_public_summaries',
        ]));
    final columns = await db.customSelect('PRAGMA table_info(memories)').get();
    expect(
        columns.map((r) => r.read<String>('name')),
        containsAll([
          'story_line_id',
          'visibility',
          'source_message_id',
          'effective_history_revision',
          'effective_history_digest',
        ]));
    await expectLater(
      db.customStatement(
          "INSERT INTO memories (id, session_id, visibility) VALUES ('bad', 's', 'unknown')"),
      throwsA(anything),
    );
  });

  test('v26 strict gate blocks legacy defaults and accepts trusted state',
      () async {
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's',
          memberIds: const Value('["c"]'),
          memberRevisions: const Value('{"c":"r"}'),
        ));
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
        id: 'c', name: 'C', currentRevisionId: const Value('r')));
    await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
        id: 'r', cardId: 'c', data: '{}', sourceStatus: 'created'));
    await db.into(db.memories).insert(MemoriesCompanion.insert(
        id: 'legacy', sessionId: 's', content: const Value('old')));
    await expectLater(
        requireStrictAgentReady(db, 's', 'main', 'c'), throwsStateError);
    final now = DateTime.utc(2026, 1, 1);
    await db
        .into(db.characterAgentBindings)
        .insert(CharacterAgentBindingsCompanion.insert(
          sessionId: 's',
          storyLineId: 'main',
          characterId: 'c',
          cardRevisionId: 'r',
          modelId: 'provider:model',
          createdAt: now,
          updatedAt: now,
        ));
    final authorization =
        (await readFixedAgentAuthorization(db, 's', 'main', 'c'))!;
    await db
        .into(db.characterAgentStates)
        .insert(CharacterAgentStatesCompanion.insert(
          sessionId: 's',
          storyLineId: 'main',
          characterId: 'c',
          authorizationDigest:
              Value(fixedAgentAuthorizationDigest(authorization)),
          effectiveHistoryDigest: Value(effectiveHistoryDigest([])),
          createdAt: now,
          updatedAt: now,
        ));
    await expectLater(
        requireStrictAgentReady(db, 's', 'main', 'c'),
        throwsA(isA<StateError>().having((error) => error.message, 'message',
            contains('legacy_unclassified'))));
    await (db.delete(db.memories)..where((t) => t.id.equals('legacy'))).go();
    await requireStrictAgentReady(db, 's', 'main', 'c');
  });

  for (final defect in [
    null,
    'unknown history ID',
    'fractional base revision',
    'mismatched base revision',
    'exported digest mismatch',
  ]) {
    test(
        defect == null
            ? 'backup restores v27 objects and remaps live rowid by message ID'
            : 'FIX2 P1-07 rejects $defect', () async {
      final now = DateTime.utc(2026, 1, 1);
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's',
          memberIds: const Value('["c"]'),
          memberRevisions: const Value('{"c":"r"}')));
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: 'c', name: 'C', currentRevisionId: const Value('r')));
      await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
          id: 'r', cardId: 'c', data: '{}', sourceStatus: 'created'));
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm1',
          sessionId: 's',
          role: 'user',
          characterId: const Value('c'),
          content: const Value('hi'),
          groupId: const Value('versioned')));
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'unselected',
          sessionId: 's',
          role: 'user',
          content: const Value('obsolete'),
          groupId: const Value('versioned'),
          version: const Value(2),
          isSelected: const Value(false)));
      await db.customStatement('UPDATE messages SET rowid = rowid + 998');
      await advanceEffectiveHistoryRevision(db, 's', 'main');
      final historyDigest =
          effectiveHistoryDigest(await readEffectiveHistory(db, 's', 'main'));
      await db
          .into(db.characterAgentBindings)
          .insert(CharacterAgentBindingsCompanion.insert(
            sessionId: 's',
            storyLineId: 'main',
            characterId: 'c',
            cardRevisionId: 'r',
            modelId: 'provider:model',
            createdAt: now,
            updatedAt: now,
          ));
      final authorization =
          (await readFixedAgentAuthorization(db, 's', 'main', 'c'))!;
      final grant = Value(fixedAgentAuthorizationDigest(authorization));
      await db
          .into(db.characterAgentStates)
          .insert(CharacterAgentStatesCompanion.insert(
            sessionId: 's',
            storyLineId: 'main',
            characterId: 'c',
            authorizationDigest: grant,
            stateJson: const Value('{"opaque":true}'),
            effectiveHistoryRevision: const Value(1),
            effectiveHistoryDigest: Value(historyDigest),
            createdAt: now,
            updatedAt: now,
          ));
      await db
          .into(db.characterPrivateSummaries)
          .insert(CharacterPrivateSummariesCompanion.insert(
            privateSummary: const Value('portable private summary'),
            authorizationDigest: grant,
            sessionId: 's',
            storyLineId: 'main',
            characterId: 'c',
            summaryCursorMessageId: const Value('m1'),
            summaryCursorRowid: const Value(999),
            summaryPrefixMessageId: const Value('m1'),
            summaryPrefixRowid: const Value(999),
            summaryPrefixDigest: Value(historyDigest),
            effectiveHistoryRevision: const Value(1),
            effectiveHistoryDigest: Value(historyDigest),
            createdAt: now,
            updatedAt: now,
          ));
      await db
          .into(db.conversationPublicSummaries)
          .insert(ConversationPublicSummariesCompanion.insert(
            sessionId: 's',
            storyLineId: 'main',
            summary: const Value('portable public summary'),
            summaryCursorMessageId: const Value('m1'),
            summaryCursorRowid: const Value(999),
            summaryPrefixMessageId: const Value('m1'),
            summaryPrefixRowid: const Value(999),
            summaryPrefixDigest: Value(historyDigest),
            effectiveHistoryRevision: const Value(1),
            effectiveHistoryDigest: Value(historyDigest),
            createdAt: now,
            updatedAt: now,
          ));
      await db.into(db.memories).insert(MemoriesCompanion.insert(
            id: 'public-memory',
            sessionId: 's',
            characterId: const Value('c'),
            content: const Value('hi'),
            visibility: const Value('public'),
            sourceMessageId: const Value('m1'),
            effectiveHistoryRevision: const Value(1),
            effectiveHistoryDigest: Value(historyDigest),
          ));
      await db.into(db.memories).insert(MemoriesCompanion.insert(
            id: 'private-memory',
            sessionId: 's',
            characterId: const Value('c'),
            content: const Value('private memory'),
            visibility: const Value('private'),
            effectiveHistoryRevision: const Value(1),
            effectiveHistoryDigest: Value(historyDigest),
          ));
      final source = ApiClient.forDatabase(db);
      final backup = await source.exportAll();
      final raw = jsonDecode(backup) as Map<String, dynamic>;
      final snapshotPayload = canonicalJson({
        'snapshot_schema': 1,
        'run_id': 'snapshot-run',
        'attempt_id': 'snapshot-attempt',
        'session_id': 's',
        'story_line_id': 'main',
        'base_session_revision': defect == 'fractional base revision'
            ? -7.5
            : (defect == 'mismatched base revision' ? 8 : 0),
        'base_story_revision': 0,
        'effective_history_revision': 0,
        'effective_history_digest': '',
        'public_history_ids': [
          defect == 'unknown history ID' ? 'absent' : 'm1'
        ],
        'agents': [
          {
            'character_id': 'c',
            'card_revision_id': 'r',
            'model_id': 'provider:model',
            'preset_digest': List.filled(64, 'a').join(),
            'private_state_revision': 0,
            'summary_cursor_message_id': 'm1',
            'summary_cursor_rowid': 999,
            'summary_prefix_digest': null,
            'publication_policy': 'private',
          }
        ],
      });
      raw['turn_session_revisions'] = [
        {'session_id': 's', 'revision': 1}
      ];
      raw['turn_story_revisions'] = [
        {
          'session_id': 's',
          'story_line_id': 'main',
          'revision': 1,
          'non_append_revision': 0
        }
      ];
      // Keep the exported history identity aligned with the journal revision
      // rows supplied by this fixture.
      (raw['effective_history_scopes'] as List).single['revision'] = 1;
      raw['turn_runs'] = [
        {
          'run_id': 'snapshot-run',
          'session_id': 's',
          'story_line_id': 'main',
          'owner_id': 'owner',
          'base_session_revision': 0,
          'base_story_revision': 0,
          'phase': 'committed',
          'active_attempt_id': null,
          'lease_expires_at': 0,
          'committed_session_revision': 1,
          'committed_story_revision': 1,
          'error_code': null,
          'created_at': 1,
          'updated_at': 1,
        }
      ];
      raw['turn_attempts'] = [
        {
          'run_id': 'snapshot-run',
          'attempt_id': 'snapshot-attempt',
          'attempt_number': 1,
          'phase': 'committed',
          'error_code': null,
          'created_at': 1,
          'updated_at': 1,
        }
      ];
      raw['turn_events'] = [
        {
          'run_id': 'snapshot-run',
          'sequence': 0,
          'attempt_id': 'snapshot-attempt',
          'session_id': 's',
          'story_line_id': 'main',
          'base_session_revision': 0,
          'base_story_revision': 0,
          'kind': 'turn_snapshot',
          'semantics': 'committed',
          'payload_json': snapshotPayload,
          if (defect == 'exported digest mismatch') 'payload_digest': '0' * 64,
          'created_at': 1,
        }
      ];
      final targetDb = AppDatabase.forValidation();
      try {
        if (defect != null) {
          await expectLater(
              ApiClient.forDatabase(targetDb).importAll(jsonEncode(raw)),
              throwsFormatException);
          expect(await targetDb.select(targetDb.conversations).get(), isEmpty);
          return;
        }
        await ApiClient.forDatabase(targetDb).importAll(jsonEncode(raw));
        expect(await targetDb.select(targetDb.characterAgentBindings).get(),
            hasLength(1));
        final privateSummary = await targetDb
            .select(targetDb.characterPrivateSummaries)
            .getSingle();
        expect(privateSummary.privateSummary, 'portable private summary');
        final state =
            await targetDb.select(targetDb.characterAgentStates).getSingle();
        expect(state.stateJson, '{"opaque":true}');
        expect(state.authorizationDigest, grant.value);
        await requireStrictAgentReady(targetDb, 's', 'main', 'c');
        final targetRowid = (await targetDb
                .customSelect("SELECT rowid FROM messages WHERE id = 'm1'")
                .getSingle())
            .read<int>('rowid');
        expect(privateSummary.summaryCursorRowid, targetRowid);
        expect(privateSummary.summaryPrefixRowid, targetRowid);
        final publicSummary =
            (await targetDb.select(targetDb.conversationPublicSummaries).get())
                .single;
        expect(publicSummary.summary, 'portable public summary');
        expect(publicSummary.summaryCursorRowid, targetRowid);
        expect(publicSummary.summaryPrefixRowid, targetRowid);
        final memories = await targetDb.select(targetDb.memories).get();
        expect(memories, hasLength(2));
        expect(
            memories
                .singleWhere((row) => row.id == 'public-memory')
                .sourceMessageId,
            'm1');
        final privateMemory =
            memories.singleWhere((row) => row.id == 'private-memory');
        expect(privateMemory.visibility, 'private');
        expect(privateMemory.characterId, 'c');
        final importedSnapshot = await targetDb
            .customSelect(
                "SELECT payload_json FROM turn_events WHERE kind = 'turn_snapshot'")
            .getSingle();
        expect(importedSnapshot.read<String>('payload_json'), snapshotPayload);
        expect(validateTurnSnapshotAndDigest(snapshotPayload), hasLength(64));
        final roundtrip =
            jsonDecode(await ApiClient.forDatabase(targetDb).exportAll())
                as Map<String, dynamic>;
        final event = (roundtrip['turn_events'] as List).single as Map;
        expect(event['payload_json'], snapshotPayload);
        expect(event['payload_digest'],
            sha256.convert(utf8.encode(snapshotPayload)).toString());
        expect(raw['physicalSchemaVersion'], 31);
      } finally {
        await targetDb.close();
      }
    });
  }

  test('turn snapshot D3 keeps payload rowid and rejects conflicting identity',
      () {
    final payload = <String, dynamic>{
      'snapshot_schema': 1,
      'run_id': 'run',
      'attempt_id': 'attempt',
      'session_id': 's',
      'story_line_id': 'main',
      'base_session_revision': 0,
      'base_story_revision': 0,
      'effective_history_revision': 0,
      'effective_history_digest': '',
      'public_history_ids': ['m1'],
      'agents': [
        {
          'character_id': 'c',
          'card_revision_id': 'r',
          'model_id': 'provider:model',
          'preset_digest': List.filled(64, 'a').join(),
          'private_state_revision': 0,
          'summary_cursor_message_id': 'm1',
          'summary_cursor_rowid': 999,
          'summary_prefix_digest': null,
          'publication_policy': 'private',
        }
      ],
    };
    final raw = canonicalJson(payload);
    expect(decodeTurnSnapshot(raw)['agents'], isNotEmpty);
    expect(validateTurnSnapshotAndDigest(raw), hasLength(64));
    expect(
        decodeTurnSnapshot(raw)['agents'].first['summary_cursor_rowid'], 999);
    final invalidPolicy = canonicalJson({
      ...payload,
      'agents': [
        {
          ...(payload['agents'] as List).single as Map<String, dynamic>,
          'publication_policy': 'unknown-policy',
        }
      ],
    });
    expect(() => decodeTurnSnapshot(invalidPolicy), throwsFormatException);
  });

  test('opening a newer database hard-fails before downgrade', () async {
    final dir = Directory.systemTemp.createTempSync('muse_v26_guard');
    final file = File('${dir.path}/muse.db');
    final initial = AppDatabase.forTesting(NativeDatabase(file));
    await initial.customSelect('SELECT 1').get();
    await initial.into(initial.conversations).insert(
          ConversationsCompanion.insert(
            id: 'downgrade-sentinel',
            memberIds: const Value('["c"]'),
          ),
        );
    await initial.close();
    final raw = sqlite3.sqlite3.open(file.path);
    raw.execute('PRAGMA user_version = 32');
    raw.dispose();
    final older = AppDatabase.forTesting(NativeDatabase(file));
    await expectLater(older.customSelect('SELECT 1').get(), throwsStateError);
    await older.close();
    final preserved = sqlite3.sqlite3.open(file.path);
    try {
      expect(
          preserved.select(
              "SELECT id FROM conversations WHERE id = 'downgrade-sentinel'"),
          hasLength(1));
      expect(
          preserved.select('PRAGMA user_version').single['user_version'], 32);
    } finally {
      preserved.dispose();
    }
    dir.deleteSync(recursive: true);
  });

  test('v25 upgrade leaves a retained pre-migration copy', () async {
    final dir = Directory.systemTemp.createTempSync('muse_v25_copy');
    final file = File('${dir.path}/muse.db');
    _createV25Fixture(file);
    final upgraded = AppDatabase.forTesting(NativeDatabase(file));
    await upgraded.customSelect('SELECT 1').get();
    await upgraded.close();
    expect(
        dir.listSync().whereType<File>().any((candidate) =>
            candidate.path.contains('.v25-pre-migration-') &&
            candidate.path.endsWith('.db')),
        isTrue);
    dir.deleteSync(recursive: true);
  });

  test('stage3 fix A rolls back mid-migration DDL and retries idempotently',
      () async {
    final dir = Directory.systemTemp.createTempSync('muse_v26_tx');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final file = File('${dir.path}/muse.db');
    _createV25Fixture(file);
    final beforeShape = _schemaShape(file);
    final beforeRows = _legacyMemoryRows(file);

    final failing = _MigrationFaultDatabase(NativeDatabase(file));
    Object? migrationError;
    try {
      await failing.customSelect('SELECT 1').get();
    } catch (error) {
      migrationError = error;
    } finally {
      await failing.close();
    }
    expect(migrationError, isA<StateError>(),
        reason: 'the create-table interceptor did not fire');

    final raw = sqlite3.sqlite3.open(file.path);
    try {
      expect(raw.select('PRAGMA user_version').single['user_version'], 25);
    } finally {
      raw.dispose();
    }
    expect(_schemaShape(file), beforeShape,
        reason: 'every added table/column/index/trigger must roll back');
    expect(_legacyMemoryRows(file), beforeRows);

    final migrated = _openFixture(file);
    await migrated.customSelect('SELECT 1').get();
    await migrated.close();
    final completed = sqlite3.sqlite3.open(file.path);
    try {
      expect(
          completed.select('PRAGMA user_version').single['user_version'], 31);
      expect(
          completed
              .select("SELECT name FROM sqlite_master WHERE type = 'table'")
              .map((row) => row['name']),
          containsAll([
            'character_agent_bindings',
            'character_agent_states',
            'character_private_summaries',
            'conversation_public_summaries',
          ]));
    } finally {
      completed.dispose();
    }
    expect(_legacyMemoryRows(file), beforeRows);
  });

  test('stage3 fix C safety copy includes committed WAL-only writes', () async {
    final dir = Directory.systemTemp.createTempSync('muse_v25_wal');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final file = File('${dir.path}/muse.db');
    _createV25Fixture(file);
    final writer = sqlite3.sqlite3.open(file.path);
    writer.execute('PRAGMA journal_mode = WAL');
    writer.execute('PRAGMA wal_autocheckpoint = 0');
    writer.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    final holder = sqlite3.sqlite3.open(file.path);
    var writerOpen = true;
    var holderOpen = true;
    try {
      writer.execute(
        '''INSERT INTO memories
          (id, session_id, character_id, content, embedding, importance,
           importance_dims, prev_id, is_superseded, created_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
        [
          'wal-only-current',
          'fixture-session',
          'fixture-character',
          'committed immediately before kill',
          '[1.0,0.5]',
          0.875,
          '{"emotional":0.7,"plot":0.8,"factual":0.9}',
          'fixture-current',
          0,
          1700000002,
        ],
      );
      writer.execute('UPDATE conversations SET memory = ? WHERE id = ?',
          ['v25-summary-after-kill', 'fixture-session']);
      expect(File('${file.path}-wal').existsSync(), isTrue);

      final mainOnly = File('${dir.path}/main-only.db');
      await file.copy(mainOnly.path);
      final mainOnlyRaw = sqlite3.sqlite3.open(mainOnly.path);
      try {
        expect(
            mainOnlyRaw.select(
                "SELECT id FROM memories WHERE id = 'wal-only-current'"),
            isEmpty,
            reason: 'fixture must prove the last commit exists only in WAL');
      } finally {
        mainOnlyRaw.dispose();
      }
      writer.dispose();
      writerOpen = false;

      final upgraded = _openFixture(file);
      await upgraded.customSelect('SELECT 1').get();
      await upgraded.close();
      holder.dispose();
      holderOpen = false;

      final backups = dir
          .listSync()
          .whereType<File>()
          .where((candidate) =>
              candidate.path.contains('.v25-pre-migration-') &&
              candidate.path.endsWith('.db'))
          .toList();
      expect(backups, hasLength(1));
      final backup = sqlite3.sqlite3.open(backups.single.path);
      try {
        expect(backup.select('PRAGMA user_version').single['user_version'], 25);
        expect(
            backup.select(
                "SELECT id FROM memories WHERE id = 'wal-only-current'"),
            hasLength(1));
        expect(backup.select('SELECT id FROM memories'), hasLength(3));
        expect(
            backup
                .select(
                    "SELECT memory FROM conversations WHERE id = 'fixture-session'")
                .single['memory'],
            'v25-summary-after-kill');
        expect(
            backup.select('PRAGMA integrity_check').single.values.single, 'ok');
      } finally {
        backup.dispose();
      }
    } finally {
      if (writerOpen) writer.dispose();
      if (holderOpen) holder.dispose();
    }
  });

  test('stage3 fix D genuine v25 fixture preserves every stable-ID field',
      () async {
    final dir = Directory.systemTemp.createTempSync('muse_v25_fields');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final file = File('${dir.path}/muse.db');
    _createV25Fixture(file);
    final before = _legacyMemoryRows(file);

    final upgraded = _openFixture(file);
    await upgraded.customSelect('SELECT 1').get();
    await upgraded.close();

    final after = _legacyMemoryRows(file);
    expect(after, before);
    final current = after.singleWhere((row) => row['id'] == 'fixture-current');
    expect(current, {
      'id': 'fixture-current',
      'session_id': 'fixture-session',
      'character_id': 'fixture-character',
      'content': 'current content',
      'embedding': '[0.5,1.0]',
      'importance': 0.625,
      'importance_dims': '{"emotional":0.4,"plot":0.5,"factual":0.6}',
      'prev_id': 'fixture-previous',
      'is_superseded': 1,
      'created_at': 1700000001,
    });
    final raw = sqlite3.sqlite3.open(file.path);
    try {
      expect(
          raw
              .select(
                  "SELECT memory FROM conversations WHERE id = 'fixture-session'")
              .single['memory'],
          'v25-summary-before');
      final defaults = raw
          .select(
              "SELECT story_line_id, visibility, effective_history_revision, effective_history_digest FROM memories WHERE id = 'fixture-current'")
          .single;
      expect(defaults['story_line_id'], 'main');
      expect(defaults['visibility'], 'legacy_unclassified');
      expect(defaults['effective_history_revision'], 0);
      expect(defaults['effective_history_digest'], '');
    } finally {
      raw.dispose();
    }
  });

  test('stage3 fix D reopening v27 performs no migration DDL', () async {
    final dir = Directory.systemTemp.createTempSync('muse_v26_reopen');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final file = File('${dir.path}/muse.db');
    _createV25Fixture(file);
    final upgraded = _openFixture(file);
    await upgraded.customSelect('SELECT 1').get();
    await upgraded.close();
    final beforeShape = _schemaShape(file);

    final reopened = _ReopenProbeDatabase(NativeDatabase(file));
    expect(
        (await reopened.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        31);
    expect(reopened.upgradeCalls, 0,
        reason: 'reopening an existing v29 database must not rerun migration');
    await reopened.close();
    expect(_schemaShape(file), beforeShape);
  });

  test('stage3 fix D deletion cleans v26 rows across every scope', () async {
    final now = DateTime.utc(2026, 1, 1);
    final api = ApiClient.forDatabase(db);
    for (final novelId in ['n1', 'n2']) {
      await db.into(db.scenarios).insert(ScenariosCompanion.insert(
          id: novelId, name: novelId, data: const Value('{}')));
    }
    for (final card in [('c1', 'r1', 'n1'), ('c2', 'r2', 'n2')]) {
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: card.$1,
          name: card.$1,
          novelId: Value(card.$3),
          currentRevisionId: Value(card.$2)));
      await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
          id: card.$2, cardId: card.$1, data: '{}', sourceStatus: 'created'));
    }
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's1',
          novelId: const Value('n1'),
          memberIds: const Value('["c1"]'),
          storyLines: Value(jsonEncode({
            'current_id': 'main',
            'lines': [
              {
                'id': 'main',
                'name': 'Main',
                'created_at': '2026-01-01T00:00:00.000Z'
              },
              {
                'id': 'branch',
                'name': 'Branch',
                'created_at': '2026-01-01T00:00:00.000Z'
              },
            ],
          })),
        ));
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's2',
          novelId: const Value('n2'),
          memberIds: const Value('["c2"]'),
        ));
    for (final scope in [
      ('s1', 'main', 'c1', 'r1'),
      ('s1', 'branch', 'c1', 'r1'),
      ('s2', 'main', 'c2', 'r2'),
    ]) {
      await db
          .into(db.characterAgentBindings)
          .insert(CharacterAgentBindingsCompanion.insert(
            sessionId: scope.$1,
            storyLineId: scope.$2,
            characterId: scope.$3,
            cardRevisionId: scope.$4,
            modelId: 'provider:model',
            createdAt: now,
            updatedAt: now,
          ));
      await db
          .into(db.characterAgentStates)
          .insert(CharacterAgentStatesCompanion.insert(
            sessionId: scope.$1,
            storyLineId: scope.$2,
            characterId: scope.$3,
            createdAt: now,
            updatedAt: now,
          ));
      await db
          .into(db.conversationPublicSummaries)
          .insert(ConversationPublicSummariesCompanion.insert(
            sessionId: scope.$1,
            storyLineId: scope.$2,
            createdAt: now,
            updatedAt: now,
          ));
      await db.into(db.memories).insert(MemoriesCompanion.insert(
            id: 'private-${scope.$1}-${scope.$2}',
            sessionId: scope.$1,
            storyLineId: Value(scope.$2),
            characterId: Value(scope.$3),
            visibility: const Value('private'),
          ));
      await db.into(db.memories).insert(MemoriesCompanion.insert(
            id: 'public-${scope.$1}-${scope.$2}',
            sessionId: scope.$1,
            storyLineId: Value(scope.$2),
            characterId: Value(scope.$3),
            visibility: const Value('public'),
          ));
    }

    final beforeBranchDelete = await (db.select(db.conversations)
          ..where((t) => t.id.equals('s1')))
        .getSingle();
    expect(
        decodeStoryLineState(beforeBranchDelete.storyLines)
            .lines
            .map((line) => line.id),
        ['main', 'branch']);
    await api.deleteStoryLineInSession('s1', 'branch');
    final afterBranchDelete = await (db.select(db.conversations)
          ..where((t) => t.id.equals('s1')))
        .getSingle();
    expect(
        decodeStoryLineState(afterBranchDelete.storyLines)
            .lines
            .map((line) => line.id),
        ['main']);
    for (final table in [
      'character_agent_bindings',
      'character_agent_states',
      'character_private_summaries',
      'conversation_public_summaries',
    ]) {
      final remaining = await db.customSelect(
          'SELECT * FROM $table WHERE session_id = ? AND story_line_id = ?',
          variables: [
            Variable.withString('s1'),
            Variable.withString('branch')
          ]).get();
      expect(remaining, isEmpty,
          reason: '$table: ${remaining.map((row) => row.data).toList()}');
    }
    expect(
        await (db.select(db.memories)
              ..where((t) =>
                  t.sessionId.equals('s1') &
                  t.storyLineId.equals('branch') &
                  t.visibility.equals('private')))
            .get(),
        isEmpty);
    expect(
        await (db.select(db.memories)
              ..where((t) =>
                  t.sessionId.equals('s1') &
                  t.storyLineId.equals('branch') &
                  t.visibility.equals('public')))
            .get(),
        hasLength(1));
    expect(await db.select(db.characterAgentBindings).get(), hasLength(2));

    final directory = await Directory.systemTemp.createTemp('fix2-delete-');
    addTearDown(() => directory.delete(recursive: true));
    final restored = AppDatabase.forValidation();
    addTearDown(restored.close);
    final target = ApiClient.forDatabase(restored,
        cardArtStore: CardArtStore('${directory.path}/target'));
    final source = ApiClient.forDatabase(db,
        cardArtStore: CardArtStore('${directory.path}/source'));
    await target.importAll(await source.exportAll());
    await target.importPortableBackup(await source.exportPortableBackup(),
        operationId: 'fix2-deleted-line');
    expect(
        await (restored.select(restored.memories)
              ..where((t) => t.id.equals('public-s1-branch')))
            .get(),
        hasLength(1));

    await api.deleteCard('c1');
    expect(
        await (db.select(db.characterAgentBindings)
              ..where((t) => t.characterId.equals('c1')))
            .get(),
        isEmpty);
    expect(
        await (db.select(db.characterAgentStates)
              ..where((t) => t.characterId.equals('c1')))
            .get(),
        isEmpty);
    expect(
        await (db.select(db.memories)
              ..where((t) =>
                  t.characterId.equals('c1') & t.visibility.equals('private')))
            .get(),
        isEmpty);
    expect(await db.select(db.characterAgentBindings).get(), hasLength(1));

    await api.deleteSession('s2');
    for (final table in [
      'character_agent_bindings',
      'character_agent_states',
      'character_private_summaries',
      'conversation_public_summaries',
    ]) {
      expect(
          await db.customSelect('SELECT * FROM $table WHERE session_id = ?',
              variables: [Variable.withString('s2')]).get(),
          isEmpty);
    }

    await api.deleteNovel('n1');
    expect(
        await (db.select(db.conversationPublicSummaries)
              ..where((t) => t.sessionId.equals('s1')))
            .get(),
        isEmpty);
    expect(
        await (db.select(db.conversations)..where((t) => t.id.equals('s1')))
            .get(),
        isEmpty);
  });

  test('stage3 fix D explicitly imports a v25 package with legacy defaults',
      () async {
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 'v25-session',
          memory: const Value('v25 legacy summary'),
          storyLines: Value(jsonEncode([
            {
              'id': 'branch',
              'name': 'Branch',
              'created_at': '2026-01-01T00:00:00.000Z'
            }
          ])),
        ));
    await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: 'v25-memory',
          sessionId: 'v25-session',
          content: const Value('v25 memory body'),
        ));
    final raw = jsonDecode(await ApiClient.forDatabase(db).exportAll())
        as Map<String, dynamic>;
    raw['physicalSchemaVersion'] = 25;
    raw['formatVersion'] = 2;
    removeV29SnapshotFields(raw);
    for (final row in (raw['conversations'] as List).cast<Map>()) {
      row.remove('strict_model_overrides');
    }
    raw.remove('effectiveHistoryDigestVersion');
    raw.remove('effective_history_scopes');
    for (final key in [
      'character_agent_bindings',
      'character_agent_states',
      'character_private_summaries',
      'conversation_public_summaries',
    ]) {
      raw.remove(key);
    }
    for (final memory in (raw['memories'] as List).cast<Map>()) {
      for (final key in [
        'story_line_id',
        'visibility',
        'source_message_id',
        'effective_history_revision',
        'effective_history_digest',
      ]) {
        memory.remove(key);
      }
    }

    final targetDb = AppDatabase.forValidation();
    final temp = await Directory.systemTemp.createTemp('v25-portable-restore-');
    addTearDown(() => temp.delete(recursive: true));
    try {
      final targetApi = ApiClient.forDatabase(targetDb,
          cardArtStore: CardArtStore('${temp.path}/target'));
      await targetApi.importAll(jsonEncode(raw));
      final restoredJson = await targetDb.select(targetDb.memories).getSingle();
      final portable = jsonEncode({
        'packageVersion': 1,
        'snapshot': raw,
        'resources': [],
      });
      expect(
          (await BackupTransfer(targetApi).preview(portable)).resourceCount, 0);
      await targetApi.importPortableBackup(portable, operationId: 'v25');
      final conversation = await (targetDb.select(targetDb.conversations)
            ..where((t) => t.id.equals('v25-session')))
          .getSingle();
      expect(conversation.memory, 'v25 legacy summary');
      final memory = await (targetDb.select(targetDb.memories)
            ..where((t) => t.id.equals('v25-memory')))
          .getSingle();
      expect(memory, restoredJson);
      expect(memory.content, 'v25 memory body');
      expect(memory.storyLineId, 'main');
      expect(memory.visibility, 'legacy_unclassified');
      expect(memory.effectiveHistoryRevision, 0);
      expect(memory.effectiveHistoryDigest, '');
      expect(await targetDb.select(targetDb.characterAgentBindings).get(),
          isEmpty);
      expect(
          (await targetDb.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          31);
    } finally {
      await targetDb.close();
    }
  });

  test('stage3 fix D post-import sweep rejects a dangling physical source',
      () async {
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 'sweep-session',
        ));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'sweep-message',
          sessionId: 'sweep-session',
          role: 'user',
        ));
    await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: 'sweep-memory',
          sessionId: 'sweep-session',
          sourceMessageId: const Value('sweep-message'),
        ));
    final raw = jsonDecode(await ApiClient.forDatabase(db).exportAll())
        as Map<String, dynamic>;
    (raw['memories'] as List).single['source_message_id'] = 'missing-message';

    final targetDb = AppDatabase.forValidation();
    try {
      await expectLater(
        ApiClient.forDatabase(targetDb).importAll(jsonEncode(raw)),
        throwsA(isA<FormatException>().having(
            (error) => error.message, 'message', contains('source message'))),
      );
      expect(await targetDb.select(targetDb.conversations).get(), isEmpty);
      expect(await targetDb.select(targetDb.memories).get(), isEmpty);
      expect(await targetDb.customSelect('SELECT * FROM turn_events').get(),
          isEmpty);
    } finally {
      await targetDb.close();
    }
  });

  test('stage3 fix D legacy writer leaves no strict-private reverse writes',
      () async {
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 'legacy-writer-session',
          memberIds: const Value('["c1"]'),
          memory: const Value('unchanged old summary'),
        ));
    final embedder = LocalHashEmbedder();
    await ingest(
        db,
        'legacy-writer-session',
        [
          {'character_id': 'c1', 'content': 'legacy writer public memory'}
        ],
        embedder);

    final row = await (db.select(db.memories)
          ..where((t) => t.sessionId.equals('legacy-writer-session')))
        .getSingle();
    expect(row.storyLineId, 'main');
    expect(row.visibility, 'legacy_unclassified');
    expect(row.characterId, 'c1');
    expect(row.sourceMessageId, isNull);
    expect(row.effectiveHistoryRevision, 0);
    expect(row.effectiveHistoryDigest, '');
    expect(await db.select(db.characterAgentStates).get(), isEmpty);
    expect(await db.select(db.conversationPublicSummaries).get(), isEmpty);
    expect(
        (await (db.select(db.conversations)
                  ..where((t) => t.id.equals('legacy-writer-session')))
                .getSingle())
            .memory,
        'unchanged old summary');
    final strictRows = await retrieve(
        db, 'legacy-writer-session', 'legacy writer public memory', embedder,
        strict: true);
    expect(strictRows, isEmpty,
        reason: 'legacy writes must never cross into strict/projected reads');
  });

  test('FIX2 P1-03 rejects missing memories before stamping version', () async {
    final dir = await Directory.systemTemp.createTemp('fix2-missing-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/muse.db');
    _createV25Fixture(file);
    final raw = sqlite3.sqlite3.open(file.path);
    raw.execute('DROP TABLE memories');
    raw.dispose();
    final migrated = _openFixture(file);
    try {
      await expectLater(
          migrated.customSelect('SELECT 1').get(), throwsStateError);
    } finally {
      await migrated.close();
    }
    final reopened = sqlite3.sqlite3.open(file.path);
    try {
      expect(reopened.userVersion, 25);
      expect(
          reopened.select(
              "SELECT 1 FROM sqlite_master WHERE name='character_agent_states'"),
          isEmpty);
    } finally {
      reopened.dispose();
    }
  });

  test('FIX2 P1-03 version boundary failure preserves a single v25 copy',
      () async {
    final dir = await Directory.systemTemp.createTemp('fix2-version-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/muse.db');
    _createV25Fixture(file);
    final before = _legacyMemoryRows(file);
    final interrupted = _BeforeVersionFault(NativeDatabase(file));
    try {
      await expectLater(
          interrupted.customSelect('SELECT 1').get(),
          throwsA(isA<StateError>()
              .having((e) => e.message, 'message', 'after upgrade')));
    } finally {
      await interrupted.close();
    }
    final physical = sqlite3.sqlite3.open(file.path);
    try {
      final tables = physical.select(
          "SELECT name FROM sqlite_master WHERE name='character_agent_states'");
      expect((physical.userVersion, tables.isNotEmpty),
          anyOf((25, false), (31, true)));
    } finally {
      physical.dispose();
    }
    final reopened = _openFixture(file);
    try {
      await reopened.customSelect('SELECT 1').get();
      expect(
          (await reopened.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          31);
    } finally {
      await reopened.close();
    }
    expect(_legacyMemoryRows(file), before);
    expect(
        dir.listSync().whereType<File>().where(
            (f) => f.path.contains('pre-migration-') && f.path.endsWith('.db')),
        hasLength(1));
  });

  test('FIX2 P1-03 converges an already complete v26 schema marked v25',
      () async {
    final dir = await Directory.systemTemp.createTemp('fix2-recover-stamp-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/muse.db');
    await writeDPhysicalV26(file);
    final raw = sqlite3.sqlite3.open(file.path);
    raw.userVersion = 25;
    raw.dispose();

    final recovered = _openFixture(file);
    try {
      expect(
          (await recovered.select(recovered.memories).getSingle())
              .sourceMessageId,
          'm1');
      expect(
          (await recovered.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          31);
      expect(dir.listSync().where((f) => f.path.contains('pre-migration-')),
          hasLength(2));
    } finally {
      await recovered.close();
    }
  });

  for (final version in [25, 26]) {
    test(
        'FIX2 P1-03 rejects an incorrect v26 index definition stamped v$version',
        () async {
      final dir = await Directory.systemTemp.createTemp('fix2-invalid-index-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/muse.db');
      await writeDPhysicalV26(file);
      final raw = sqlite3.sqlite3.open(file.path);
      raw.execute('DROP INDEX memories_scope_source_idx');
      raw.execute(
          'CREATE INDEX memories_scope_source_idx ON memories (story_line_id)');
      raw.userVersion = version;
      final before = _schemaShape(file);
      raw.dispose();
      final invalid = _openFixture(file);
      try {
        await expectLater(
            invalid.customSelect('SELECT 1').get(), throwsStateError);
      } finally {
        await invalid.close();
      }
      final after = sqlite3.sqlite3.open(file.path);
      try {
        expect(after.userVersion, version);
        expect(_schemaShape(file), before);
        expect(dir.listSync().where((f) => f.path.contains('pre-migration-')),
            isEmpty);
      } finally {
        after.dispose();
      }
    });
  }

  test('FIX2 P1-04 pinned WAL reader blocks unsafe migration', () async {
    final dir = await Directory.systemTemp.createTemp('fix2-busy-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/muse.db');
    _createV25Fixture(file);
    final writer = sqlite3.sqlite3.open(file.path);
    final reader = sqlite3.sqlite3.open(file.path);
    final migrated = _openFixture(file);
    try {
      writer.execute('PRAGMA wal_autocheckpoint=0');
      reader.execute('BEGIN');
      expect(
          reader.select('SELECT count(*) AS n FROM memories').single['n'], 2);
      writer.execute(
          "INSERT INTO memories(id,session_id) VALUES ('new-row','fixture-session')");
      expect(
          writer.select('PRAGMA wal_checkpoint(TRUNCATE)').single['busy'], 1);
      await expectLater(
          migrated.customSelect('SELECT 1').get(), throwsStateError);
      expect(writer.userVersion, 25);
      expect(writer.select("SELECT id FROM memories WHERE id='new-row'"),
          hasLength(1));
      expect(dir.listSync().where((f) => f.path.contains('pre-migration-')),
          isEmpty);
    } finally {
      await migrated.close();
      reader.dispose();
      writer.dispose();
    }
  });

  for (final defect in ['edited message', 'forged scope']) {
    test('FIX2 P1-06 rejects $defect without restoring stale summary',
        () async {
      final now = DateTime.utc(2026, 1, 1);
      final api = ApiClient.forDatabase(db);
      await db
          .into(db.conversations)
          .insert(ConversationsCompanion.insert(id: 's'));
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm',
          sessionId: 's',
          role: 'user',
          content: const Value('original')));
      final rowid =
          (await db.customSelect('SELECT rowid FROM messages').getSingle())
              .read<int>('rowid');
      final digest =
          effectiveHistoryDigest(await readEffectiveHistory(db, 's', 'main'));
      await db
          .into(db.conversationPublicSummaries)
          .insert(ConversationPublicSummariesCompanion.insert(
            sessionId: 's',
            storyLineId: 'main',
            summary: const Value('old summary'),
            summaryCursorMessageId: const Value('m'),
            summaryCursorRowid: Value(rowid),
            summaryPrefixMessageId: const Value('m'),
            summaryPrefixRowid: Value(rowid),
            summaryPrefixDigest: Value(digest),
            effectiveHistoryDigest: Value(digest),
            createdAt: now,
            updatedAt: now,
          ));
      final raw = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
      if (defect == 'edited message') {
        (raw['messages'] as List).single['content'] = 'edited, same ID';
        // Match the edited full-scope v2 digest while retaining the original
        // prefix digest, so validation must reject the stale prefix itself.
        final editedMessage = (await readEffectiveHistory(db, 's', 'main'))
            .single
            .copyWith(content: 'edited, same ID');
        (raw['conversation_public_summaries'] as List)
                .single['effective_history_digest'] =
            effectiveHistoryDigest([editedMessage]);
        (raw['effective_history_scopes'] as List).single['digest'] =
            effectiveHistoryDigest([editedMessage]);
      } else {
        (raw['conversation_public_summaries'] as List)
            .single['effective_history_revision'] = 17;
      }
      final target = AppDatabase.forValidation();
      addTearDown(target.close);
      await expectLater(
          ApiClient.forDatabase(target).importAll(jsonEncode(raw)),
          throwsA(isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains(defect == 'edited message'
                  ? 'prefix digest mismatch'
                  : 'history revision or digest mismatch'))));
      expect(await target.select(target.conversations).get(), isEmpty);
    });
  }

  test('FIX2 P1-08 legacy ingestion leaves classified memory untouched',
      () async {
    final embedder = LocalHashEmbedder();
    final row = MemoriesCompanion.insert(
      id: 'private',
      sessionId: 's',
      characterId: const Value('c'),
      visibility: const Value('private'),
      content: const Value('matching text'),
      embedding: Value(jsonEncode(embedder.embed('matching text'))),
    );
    await db.into(db.memories).insert(row);
    final before = await db.select(db.memories).getSingle();
    await ingest(
        db,
        's',
        [
          {
            'role': 'assistant',
            'character_id': 'c',
            'content': 'matching text'
          },
        ],
        embedder);
    final rows = await db.select(db.memories).get();
    expect(rows.singleWhere((r) => r.id == 'private'), before);
    expect(rows.singleWhere((r) => r.id != 'private').prevId, isNull);
  });
}

class _BeforeVersionFault extends AppDatabase {
  _BeforeVersionFault(super.executor) : super.forTesting();
  @override
  MigrationStrategy get migration {
    final original = super.migration;
    return MigrationStrategy(
      onCreate: original.onCreate,
      onUpgrade: original.onUpgrade,
      beforeOpen: (details) async {
        await original.beforeOpen?.call(details);
        throw StateError('after upgrade');
      },
    );
  }
}
