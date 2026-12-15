import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../support/pre_v29_fixture.dart';

class _InterruptedMigration extends AppDatabase {
  _InterruptedMigration(super.executor, {required this.publish})
      : super.forTesting();

  final bool publish;

  @override
  Future<void> customStatement(String statement, [List<dynamic>? args]) async {
    if (statement == 'PRAGMA user_version = 31') {
      final column = (await customSelect('PRAGMA table_xinfo(conversations)')
              .get())
          .singleWhere(
              (row) => row.read<String>('name') == 'strict_model_overrides');
      expect(column.read<String>('type'), 'TEXT');
      expect(
          (await customSelect('PRAGMA table_xinfo(messages)').get())
              .any((row) => row.read<String>('name') == 'quarantine_reason'),
          isTrue);
      expect(
          (await customSelect('PRAGMA table_xinfo(scenarios)').get())
              .any((row) => row.read<String>('name') == 'kind'),
          isTrue);
      if (publish) {
        await super.customStatement(statement, args);
        expect(
            (await customSelect('PRAGMA user_version').getSingle())
                .read<int>('user_version'),
            31);
      }
      throw StateError('stop before migration commit');
    }
    await super.customStatement(statement, args);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (from, publish) in [
    (27, false),
    (27, true),
    (28, false),
    (28, true),
    (29, false),
    (29, true),
    (30, false),
    (30, true)
  ]) {
    test(
        'v$from upgrade rolls back and reopens after interrupted publication=$publish',
        () async {
      final temp = await Directory.systemTemp.createTemp('muse-v$from-to-v29-');
      addTearDown(() => temp.delete(recursive: true));
      final file = File.fromUri(temp.uri.resolve('test.db'));
      final original = AppDatabase.forTesting(NativeDatabase(file));
      try {
        final api = ApiClient.forDatabase(original);
        final card =
            (await api.createCard({'name': 'Old owner'}))['id'] as String;
        final session =
            await api.createSession(mode: 'single', memberIds: [card]);
        await api.createNovel(name: 'Old novel', data: {});
        await api.updateModelOverride(session.id, 'mock:old-director');
        final fixed = (await api.getSessionBindings(session.id))[card]!;
        await original.into(original.characterAgentBindings).insert(
            CharacterAgentBindingsCompanion.insert(
                sessionId: session.id,
                storyLineId: 'main',
                characterId: card,
                cardRevisionId: fixed,
                createdAt: DateTime.utc(2026),
                updatedAt: DateTime.utc(2026),
                modelId: 'mock:original'));
        await TurnRepository(original).acquire(
            sessionId: session.id,
            storyLineId: 'main',
            runId: 'old-run',
            ownerId: 'old-lease');
        await original.into(original.messages).insert(MessagesCompanion.insert(
              id: 'old-message',
              sessionId: session.id,
              role: 'assistant',
              characterId: Value(card),
              content: const Value('pre-v29 content'),
            ));
        if (from >= 28) {
          await original.customStatement(
              "UPDATE conversations SET strict_model_overrides = '{\"version\":1,\"lines\":{}}'");
        }
      } finally {
        await original.close();
      }

      // Materialize the exact pre-v28 table shape before opening the migration.
      final fixture = sqlite.sqlite3.open(file.path);
      try {
        if (from == 27) {
          fixture.execute(
              'ALTER TABLE conversations DROP COLUMN strict_model_overrides');
        }
        for (final statement in (from == 30
            ? removeV31NovelKindSchema
            : from == 29
                ? removeV30IsolationSchema
                : removeV29MessageSchema)) {
          fixture.execute(statement);
        }
        fixture.userVersion = from;
      } finally {
        fixture.dispose();
      }

      List<Object?> inspect(File input, int version) {
        final raw =
            sqlite.sqlite3.open(input.path, mode: sqlite.OpenMode.readOnly);
        try {
          expect(raw.userVersion, version);
          final columns = raw.select('PRAGMA table_xinfo(conversations)');
          final vis = raw
              .select('PRAGMA table_xinfo(messages)')
              .where((r) => r['name'] == 'visibility');
          expect(vis.length, version >= 29 ? 1 : 0);
          final overlays =
              columns.where((row) => row['name'] == 'strict_model_overrides');
          if (version == 27) {
            expect(overlays, isEmpty);
          } else {
            expect(overlays.single['notnull'], 0);
            expect(
                raw
                    .select('SELECT strict_model_overrides FROM conversations')
                    .single['strict_model_overrides'],
                from == 27 ? isNull : '{"version":1,"lines":{}}');
          }
          return [
            for (final sql in [
              'SELECT id, name, data FROM scenarios',
              'SELECT model_override, member_revisions FROM conversations',
              'SELECT * FROM character_agent_bindings',
              'SELECT * FROM turn_events ORDER BY run_id, sequence',
              'SELECT rowid, id, content FROM messages ORDER BY rowid',
            ])
              raw.select(sql).map((row) => row.values.toList()).toList(),
          ];
        } finally {
          raw.dispose();
        }
      }

      final before = inspect(file, from);
      final interrupted =
          _InterruptedMigration(NativeDatabase(file), publish: publish);
      try {
        await expectLater(
            interrupted.select(interrupted.conversations).get(),
            throwsA(isA<StateError>().having((error) => error.message,
                'message', 'stop before migration commit')));
      } finally {
        await interrupted.close();
      }
      expect(inspect(file, from), before);
      final protectionCopy = temp.listSync().whereType<File>().singleWhere(
          (item) =>
              item.path.contains('v$from-pre-migration-') &&
              item.path.endsWith('.db'));
      expect(inspect(protectionCopy, from), before);

      for (var opening = 0; opening < 2; opening++) {
        final db = AppDatabase.forTesting(NativeDatabase(file));
        try {
          final conversation = await db.select(db.conversations).getSingle();
          expect(conversation.strictModelOverrides,
              from == 27 ? isNull : isNotNull);
          expect(conversation.modelOverride, 'mock:old-director');
          final message = await db.select(db.messages).getSingle();
          expect(
              (message.visibility, message.quarantineReason), ('public', null));
          expect(await db.select(db.quarantineAudits).get(), isEmpty);
          expect((await db.select(db.scenarios).getSingle()).kind, 'book');
          await _verifyVisibilityGuards(db);
          await _verifyNovelKindGuards(db);
        } finally {
          await db.close();
        }
      }
      expect(inspect(file, 31), before);
      expect(inspect(protectionCopy, from), before);
    });
  }

  test('fresh v31 enforces novel kinds and detects a dropped kind trigger',
      () async {
    final temp = await Directory.systemTemp.createTemp('muse-v31-physical-');
    addTearDown(() => temp.delete(recursive: true));
    final file = File.fromUri(temp.uri.resolve('fresh.db'));
    final db = AppDatabase.forTesting(NativeDatabase(file));
    try {
      final api = ApiClient.forDatabase(db);
      final novel = await api.createNovel(name: 'Fresh', data: {});
      expect(
          (await (db.select(db.scenarios)..where((t) => t.id.equals(novel)))
                  .getSingle())
              .kind,
          'book');
      await _verifyNovelKindGuards(db);
      await db.customStatement('DROP TRIGGER scenarios_v31_validate_update');
    } finally {
      await db.close();
    }
    final raw = sqlite.sqlite3.open(file.path, mode: sqlite.OpenMode.readOnly);
    try {
      expect(raw.userVersion, 31);
    } finally {
      raw.dispose();
    }
    final reopened = AppDatabase.forTesting(NativeDatabase(file));
    try {
      await expectLater(
          reopened.select(reopened.scenarios).get(), throwsStateError);
    } finally {
      await reopened.close();
    }
  });

  test(
      'fresh v29 enforces the same visibility checks and detects tampered objects',
      () async {
    final temp = await Directory.systemTemp.createTemp('muse-v29-physical-');
    addTearDown(() => temp.delete(recursive: true));
    final file = File.fromUri(temp.uri.resolve('fresh.db'));
    final db = AppDatabase.forTesting(NativeDatabase(file));
    try {
      await _verifyVisibilityGuards(db);
      await db.customStatement('DROP TRIGGER messages_v29_validate_update');
    } finally {
      await db.close();
    }
    final reopened = AppDatabase.forTesting(NativeDatabase(file));
    try {
      await expectLater(
          reopened.select(reopened.messages).get(), throwsStateError);
    } finally {
      await reopened.close();
    }
  });
}

Future<void> _verifyVisibilityGuards(AppDatabase db) async {
  await db.transaction(() async {
    for (final (visibility, reason, role, variant, owner) in [
      ('invalid', null, 'assistant', null, 'owner'),
      ('public', 'unexpected', 'assistant', null, 'owner'),
      ('quarantined', null, 'assistant', null, 'owner'),
      ('quarantined', ' ', 'assistant', null, 'owner'),
      ('quarantined', 'safe', 'user', null, 'owner'),
      ('quarantined', 'safe', 'assistant', 'monologue', 'owner'),
      ('quarantined', 'safe', 'assistant', null, null),
      ('quarantined', 'safe', 'assistant', null, ' '),
    ]) {
      await expectLater(
          db.customStatement(
              'INSERT INTO messages (id, session_id, visibility, quarantine_reason, role, variant, character_id) VALUES (?, ?, ?, ?, ?, ?, ?)',
              [
                'physical-test',
                'fixture',
                visibility,
                reason,
                role,
                variant,
                owner
              ]),
          throwsA(isA<sqlite.SqliteException>()));
    }
    await db.customStatement(
        'INSERT INTO messages (id, session_id, role, character_id, visibility, quarantine_reason) '
        "VALUES ('physical-test', 'fixture', 'assistant', 'owner', 'quarantined', 'safe')");
    for (final mutation in [
      "visibility = 'invalid'",
      'quarantine_reason = NULL',
      "variant = 'monologue'",
      'character_id = NULL',
      "role = 'user'",
      "visibility = 'public'"
    ]) {
      await expectLater(
          db.customStatement(
              "UPDATE messages SET $mutation WHERE id = 'physical-test'"),
          throwsA(isA<sqlite.SqliteException>()));
    }
    await db.customStatement("DELETE FROM messages WHERE id = 'physical-test'");
  });
}

Future<void> _verifyNovelKindGuards(AppDatabase db) async {
  await db.transaction(() async {
    for (final kind in ['', 'novel', 'Game']) {
      await expectLater(
          db.customStatement(
              "INSERT INTO scenarios (id, name, kind) VALUES ('kind-test', 'x', ?)",
              [kind]),
          throwsA(isA<sqlite.SqliteException>()));
    }
    await db.customStatement(
        "INSERT INTO scenarios (id, name, kind) VALUES ('kind-test', 'x', 'game')");
    await expectLater(
        db.customStatement(
            "UPDATE scenarios SET kind = 'other' WHERE id = 'kind-test'"),
        throwsA(isA<sqlite.SqliteException>()));
    await db.customStatement("DELETE FROM scenarios WHERE id = 'kind-test'");
  });
}
