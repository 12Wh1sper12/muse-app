import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'support/session_isolation_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const global = WorldbookManagementScope.global();
  late Directory dir;
  late AppDatabase db;
  late ApiClient api;
  late String a, b, legacy;
  late WorldbookManagementScope own, other;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('muse-b22-management-');
    db = AppDatabase.forTesting(NativeDatabase(File('${dir.path}/test.db')));
    api = legacyChatApi(db);
    a = await api.createNovel(name: 'same novel', data: {});
    b = await api.createNovel(name: 'same novel', data: {});
    legacy = await api.saveScenario(name: 'same novel', data: {'version': 1});
    own = WorldbookManagementScope.novel(a);
    other = WorldbookManagementScope.novel(b);
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<Worldbook> row(String id) =>
      (db.select(db.worldbooks)..where((t) => t.id.equals(id))).getSingle();
  Future<List<Worldbook>> books() => db.select(db.worldbooks).get();
  Future<List<Object>> protectedRows() async => [
        await db.select(db.conversations).get(),
        await db.select(db.characterCards).get(),
        await db.select(db.cardRevisions).get(),
        await db.select(db.generationWorldbookSnapshots).get(),
        await db.select(db.messages).get(),
      ];
  Future<String> book(WorldbookManagementScope scope) =>
      api.createManagedWorldbook(
          scope: scope,
          name: '  same book  ',
          description: ' exact description ',
          loadMode: 'resident');
  Future<ManagedWorldbookDeleteResult> remove(
          String id, WorldbookManagementScope scope, {String? token}) async =>
      api.deleteManagedWorldbook(
          scope: scope,
          bookId: id,
          expectedBookToken: token ??
              (await api.getManagedWorldbookSummary(scope: scope, bookId: id))!
                  .deletionToken);

  test(
      'management SQL scopes isolate global/A/B including same names; old list unchanged',
      () async {
    final g = await book(global), aa = await book(own), bb = await book(other);
    for (final pair in [(global, g), (own, aa), (other, bb)]) {
      final summaries = await api.inspectManagedWorldbooks(pair.$1);
      expect(summaries.map((s) => s.id), [pair.$2]);
      final summary = summaries.single;
      expect(summary.name, 'same book');
      expect(summary.description, ' exact description ');
      expect(summary.loadMode, 'resident');
      expect(summary.novelId, pair.$1.novelId);
      expect(summary.entryCount, 0);
      expect(summary.issues, isEmpty);
      expect((await row(pair.$2)).entries, '[]');
      expect(() => summaries.clear(), throwsUnsupportedError);
      expect(() => summary.issues.add(ManagedWorldbookIssue.invalidLoadMode),
          throwsUnsupportedError);
    }
    expect(
        (await api.listWorldbooks(novelId: a, includePrivate: false))
            .map((s) => s['id']),
        containsAll([g, aa]));
    expect(
        await api.getManagedWorldbookSummary(scope: own, bookId: bb), isNull);
    expect(await api.getManagedWorldbookSummary(scope: global, bookId: aa),
        isNull);
    expect(await api.getManagedWorldbookSummary(scope: own, bookId: g), isNull);
    expect(await api.getManagedWorldbookSummary(scope: own, bookId: 'missing'),
        isNull);
    expect(await remove(bb, own, token: 'forged'),
        ManagedWorldbookDeleteResult.scopeInvalid);
    expect(await remove(aa, global, token: 'forged'),
        ManagedWorldbookDeleteResult.scopeInvalid);
    expect(await books(), hasLength(3));
  });

  for (final kind in [
    'missing',
    'legacy',
    'empty',
    'malformed',
    'non-map',
    'wrong-version'
  ]) {
    test(
        'invalid $kind novel rejected for query/detail/create/delete without writes',
        () async {
      var id = kind == 'legacy'
          ? legacy
          : kind == 'empty'
              ? ''
              : 'missing';
      if (['malformed', 'non-map', 'wrong-version'].contains(kind)) {
        id = a;
        await (db.update(db.scenarios)..where((t) => t.id.equals(a)))
            .write(ScenariosCompanion(
                data: Value(kind == 'malformed'
                    ? '{bad'
                    : kind == 'non-map'
                        ? '[]'
                        : '{"version":1}')));
      }
      final scope = WorldbookManagementScope.novel(id);
      final before = await books();
      final unchanged = await protectedRows();
      await expectLater(api.inspectManagedWorldbooks(scope),
          throwsA(isA<WorldbookManagementScopeException>()));
      await expectLater(
          api.getManagedWorldbookSummary(scope: scope, bookId: 'anything'),
          throwsA(isA<WorldbookManagementScopeException>()));
      await expectLater(
          book(scope), throwsA(isA<WorldbookManagementScopeException>()));
      expect(await remove('anything', scope, token: 'bad'),
          ManagedWorldbookDeleteResult.scopeInvalid);
      expect(await books(), before);
      expect(await protectedRows(), unchanged);
    });
  }

  for (final raw in [
    '{bad',
    'null',
    '{}',
    '[1]',
    '[{"content":"ok","unknown":{"x":[null,1]}}]'
  ]) {
    test(
        'malformed or compatible entries $raw retained visibly and byte-for-byte',
        () async {
      final id = await book(own);
      await (db.update(db.worldbooks)..where((t) => t.id.equals(id)))
          .write(WorldbooksCompanion(entries: Value(raw)));
      final before = await books();
      final summary = (await api.inspectManagedWorldbooks(own)).single;
      final detail =
          (await api.getManagedWorldbookSummary(scope: own, bookId: id))!;
      final valid = raw.startsWith('[{"');
      expect(summary.id, id);
      expect(summary.entryCount, valid ? 1 : null);
      expect(detail.issues.contains(ManagedWorldbookIssue.malformedEntries),
          !valid);
      expect(detail.deletionToken, summary.deletionToken);
      expect(await api.inspectManagedWorldbooks(global), isEmpty);
      expect(await api.getManagedWorldbookSummary(scope: other, bookId: id),
          isNull);
      if (!valid) {
        expect(await remove(id, own), ManagedWorldbookDeleteResult.unverified);
      }
      expect(await books(), before);
    });
  }

  test(
      'bad load mode is visible as invalid, not auto, and cannot be deleted blindly',
      () async {
    final id = await book(global);
    await (db.update(db.worldbooks)..where((t) => t.id.equals(id)))
        .write(const WorldbooksCompanion(loadMode: Value('broken')));
    final summary = (await api.inspectManagedWorldbooks(global)).single;
    expect(summary.entryCount, 0);
    expect(summary.loadMode, 'broken');
    expect(summary.issues, {ManagedWorldbookIssue.invalidLoadMode});
    expect(await remove(id, global), ManagedWorldbookDeleteResult.unverified);
    expect((await row(id)).loadMode, 'broken');
  });

  for (final scopeName in ['global', 'private']) {
    test('$scopeName create validates name/mode and never overwrites same name',
        () async {
      final scope = scopeName == 'global' ? global : own;
      for (final name in ['', ' \n\t ']) {
        await expectLater(api.createManagedWorldbook(scope: scope, name: name),
            throwsFormatException);
      }
      for (final mode in ['', 'AUTO', 'unknown']) {
        await expectLater(
            api.createManagedWorldbook(
                scope: scope, name: 'valid', loadMode: mode),
            throwsFormatException);
      }
      expect(await books(), isEmpty);
      final one = await book(scope), two = await book(scope);
      expect(one, isNot(two));
      expect(await books(), hasLength(2));
      expect((await row(one)).entries, '[]');
      expect((await row(two)).novelId, scope.novelId);
    });
    test('$scopeName insertion failure rolls back completely', () async {
      await db.customStatement(
          "CREATE TRIGGER abort_create BEFORE INSERT ON worldbooks BEGIN SELECT RAISE(ABORT, 'fault'); END");
      final before = await protectedRows();
      await expectLater(
          book(scopeName == 'global' ? global : own), throwsA(anything));
      expect(await books(), isEmpty);
      expect(await protectedRows(), before);
    });
  }

  test('legacy low-level save still accepts a legacy scenario owner', () async {
    final id =
        await api.saveWorldbook(name: 'legacy compatibility', novelId: legacy);
    expect((await row(id)).novelId, legacy);
    await expectLater(book(WorldbookManagementScope.novel(legacy)),
        throwsA(isA<WorldbookManagementScopeException>()));
  });

  for (final field in [
    'name',
    'description',
    'entries',
    'load_mode',
    'created_at',
    'id',
    'novel_id'
  ]) {
    test(
        'confirmation token covers persisted $field and does not delete a changed row',
        () async {
      final id = await book(own);
      final summary =
          (await api.getManagedWorldbookSummary(scope: own, bookId: id))!;
      final value = switch (field) {
        'entries' => ' [] ',
        'created_at' => 100,
        'id' => 'new-id',
        'novel_id' => b,
        'load_mode' => 'auto',
        _ => 'changed',
      };
      await db.customStatement(
          'UPDATE worldbooks SET $field = ? WHERE id = ?', [value, id]);
      final before = await books();
      final result = await remove(field == 'id' ? 'new-id' : id, own,
          token: summary.deletionToken);
      expect(
          result,
          field == 'novel_id'
              ? ManagedWorldbookDeleteResult.scopeInvalid
              : ManagedWorldbookDeleteResult.changed);
      expect(await books(), before);
    });
  }

  test(
      'deleted is confirmed once; absent and repeat requests are alreadyMissing',
      () async {
    for (final scope in [global, own]) {
      final id = await book(scope);
      final token =
          (await api.getManagedWorldbookSummary(scope: scope, bookId: id))!
              .deletionToken;
      expect(await remove(id, scope, token: token),
          ManagedWorldbookDeleteResult.deleted);
      expect(await api.getManagedWorldbookSummary(scope: scope, bookId: id),
          isNull);
      expect(await remove(id, scope, token: token),
          ManagedWorldbookDeleteResult.alreadyMissing);
    }
    expect(await remove('never-existed', global, token: 'bad'),
        ManagedWorldbookDeleteResult.alreadyMissing);
  });

  for (final source in [
    'manual',
    'current-card',
    'bound-old',
    'session-embedded'
  ]) {
    test('reference added after confirmation is protected: $source', () async {
      final id = await book(own);
      final token =
          (await api.getManagedWorldbookSummary(scope: own, bookId: id))!
              .deletionToken;
      final card = await api.createCard({
        'name': 'member',
        if (source == 'bound-old')
          'character_book': {
            'entries': [
              {
                'worldbook_ids': [id]
              }
            ]
          }
      });
      final sid = (await api.createSession(
              mode: 'single', memberIds: [card['id'] as String], novelId: a))
          .id;
      if (source == 'manual') {
        final state = await api.inspectSessionWorldbooks(sid);
        await api.changeSessionWorldbookMounts(
            sessionId: sid,
            storyLineId: state.storyLineId,
            expectedSessionIdentity: state.identity,
            expectedRawManualIds: state.rawManualIds,
            addIds: [id],
            removeIds: []);
      } else if (source == 'current-card') {
        await api.updateCard(card['id'] as String, {
          'worldbook_ids': [id]
        });
      } else if (source == 'bound-old') {
        await api.updateCard(card['id'] as String, {
          'character_book': {'entries': []}
        });
      } else {
        await api.updateSessionWorldbook(sid, [
          {
            'nested': {'worldbook_id': id}
          }
        ]);
      }
      final before = await protectedRows();
      expect(await remove(id, own, token: token),
          ManagedWorldbookDeleteResult.protected);
      expect(await protectedRows(), before);
      expect((await row(id)).id, id);
    });
  }

  test(
      'unverifiable reference returns unverified and preserves malformed raw values',
      () async {
    final id = await book(global);
    final card = await api.createCard({'name': 'member'});
    final sid = (await api
            .createSession(mode: 'single', memberIds: [card['id'] as String]))
        .id;
    await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
        .write(const ConversationsCompanion(worldbook: Value('{broken')));
    final before = await protectedRows();
    expect(await remove(id, global), ManagedWorldbookDeleteResult.unverified);
    expect(await protectedRows(), before);
  });

  for (final fault in ['abort', 'ignore', 'reinsert', 'reinsert-owner']) {
    test(
        'delete $fault trigger cannot produce a false committed success or partial writes',
        () async {
      final id = await book(global);
      final token =
          (await api.getManagedWorldbookSummary(scope: global, bookId: id))!
              .deletionToken;
      final card = await api.createCard({'name': 'member'});
      await api.createSession(
          mode: 'single', memberIds: [card['id'] as String], name: 'unchanged');
      final before = await protectedRows();
      final rows = await books();
      final sql = switch (fault) {
        'abort' =>
          "CREATE TRIGGER fault AFTER DELETE ON worldbooks BEGIN UPDATE conversations SET name = 'partial'; SELECT RAISE(ABORT, 'fault'); END",
        'ignore' =>
          'CREATE TRIGGER fault BEFORE DELETE ON worldbooks BEGIN SELECT RAISE(IGNORE); END',
        'reinsert-owner' =>
          "CREATE TRIGGER fault AFTER DELETE ON worldbooks BEGIN INSERT INTO worldbooks(id,name,novel_id) VALUES (OLD.id,'replacement','$a'); END",
        _ =>
          "CREATE TRIGGER fault AFTER DELETE ON worldbooks BEGIN INSERT INTO worldbooks(id,name) VALUES (OLD.id,'replacement'); END",
      };
      await db.customStatement(sql);
      expect(await remove(id, global, token: token),
          ManagedWorldbookDeleteResult.uncertain);
      expect(await books(), rows);
      expect(await protectedRows(), before);
      // A read-only recheck does not repeat the failed delete or change its row.
      expect(
          (await api.getManagedWorldbookSummary(scope: global, bookId: id))!
              .deletionToken,
          token);
    });
  }

  test(
      'shared protection also covers deleteNovel without blocking its own valid internal references',
      () async {
    final id = await book(own);
    final card = await api.createCard({
      'name': 'external',
      'character_book': {
        'entries': [
          {'worldbook_id': id}
        ]
      }
    });
    final before = await books();
    await expectLater(api.deleteNovel(a), throwsStateError);
    expect(await books(), before);
    await api.updateCard(card['id'] as String, {
      'character_book': {'entries': []}
    });
    final internal = await api.createCard({
      'name': 'internal',
      'character_book': {
        'entries': [
          {
            'worldbook_ids': [id]
          }
        ]
      }
    }, novelId: a);
    await api.createSession(
        mode: 'single',
        memberIds: [internal['id'] as String],
        novelId: a,
        worldbook: [
          {'worldbook_id': id}
        ]);
    await api.deleteNovel(a);
    expect(await books(), isEmpty);
    expect(await api.getNovel(a), isNull);
  });

  test(
      'copy/query/create preserve real W2 material and all legacy mounts; managed delete preserves Q6 recovery',
      () async {
    const storage =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final prior = HttpOverrides.current;
    HttpOverrides.global = null;
    final requests = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests.add(await utf8.decoder.bind(request).join());
      request.response.headers.contentType =
          ContentType('text', 'event-stream');
      request.response.write(
          'data: {"choices":[{"delta":{"content":"OK"}}]}\n\ndata: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      await request.response.close();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            storage,
            (call) async => call.method == 'read' &&
                    (call.arguments as Map)['key'] == 'base_url_b22wire'
                ? 'http://127.0.0.1:${server.port}/v1'
                : null);
    try {
      final source = await api.saveWorldbook(name: 'same book', entries: [
        {
          'content': 'B22_FROZEN_SENTINEL',
          'constant': true,
          'vendor': {
            'x': [null, 1]
          }
        }
      ]);
      // Noncanonical whitespace tests byte preservation, not only Map equality.
      final sourceRow = await row(source);
      await (db.update(db.worldbooks)..where((t) => t.id.equals(source))).write(
          WorldbooksCompanion(entries: Value(' ${sourceRow.entries}\n')));
      final card = await api.createCard({'name': 'member'});
      final member = card['id'] as String;
      final sid = (await api.createSession(
              mode: 'single', memberIds: [member], worldbookIds: [source]))
          .id;
      await api.createSession(
          mode: 'single',
          memberIds: [member],
          novelId: a,
          worldbookIds: ['old-missing', source, 'old-missing']);
      Future<void> generate(String op, {bool retry = false}) async {
        await handleUser(db,
            sessionId: sid,
            content: 'hello',
            cards: {member: await boundCard(db, sid, member)},
            defaultProvider: 'b22wire:actor',
            directorOperationId: op,
            directorRetry: retry,
            skipUserSave: retry);
      }

      await generate('b22-op');
      expect(requests.single, contains('B22_FROZEN_SENTINEL'));
      final original = await row(source);
      final mountRowsBefore = await db.select(db.conversations).get();
      final frozen = await db.select(db.generationWorldbookSnapshots).get();
      final protected = await protectedRows();
      final one =
          await api.copyGlobalWorldbookToNovel(novelId: a, sourceId: source);
      final two =
          await api.copyGlobalWorldbookToNovel(novelId: a, sourceId: source);
      final third =
          await api.copyGlobalWorldbookToNovel(novelId: b, sourceId: source);
      expect({source, one, two, third}, hasLength(4));
      for (final id in [one, two, third]) {
        expect((await row(id)).entries, original.entries);
      }
      expect(await row(source), original);
      await api.inspectManagedWorldbooks(global);
      await api.inspectManagedWorldbooks(own);
      await api.getManagedWorldbookSummary(scope: other, bookId: one);
      await book(global);
      await book(own);
      expect(await protectedRows(), protected);
      stdout.writeln(jsonEncode({
        'evidence': 'B22_SQLITE_COPY_AND_READ_CREATE',
        'source': original.toJson(),
        'copies': [
          for (final id in [one, two, third]) (await row(id)).toJson()
        ],
        'mountsBefore': [
          for (final r in mountRowsBefore) {'id': r.id, 'raw': r.worldbookIds}
        ],
        'mountsAfter': [
          for (final r in await db.select(db.conversations).get())
            {'id': r.id, 'raw': r.worldbookIds}
        ],
        'snapshotsBefore': [for (final r in frozen) r.toJson()],
        'snapshotsAfter': [
          for (final r
              in await db.select(db.generationWorldbookSnapshots).get())
            r.toJson()
        ],
      }));
      await expectLater(
          api.copyGlobalWorldbookToNovel(novelId: a, sourceId: one),
          throwsStateError);
      await expectLater(
          api.copyGlobalWorldbookToNovel(novelId: legacy, sourceId: source),
          throwsA(anything));
      final beforeFailure = await books();
      await db.customStatement(
          "CREATE TRIGGER copy_failure BEFORE INSERT ON worldbooks BEGIN SELECT RAISE(ABORT,'fault'); END");
      await expectLater(
          api.copyGlobalWorldbookToNovel(novelId: a, sourceId: source),
          throwsA(anything));
      expect(await books(), beforeFailure);
      await db.customStatement('DROP TRIGGER copy_failure');
      // Remove only the real active mount through M2. The deliberately invalid
      // novel session above remains unchanged and still protects its own source.
      final state = await api.inspectSessionWorldbooks(sid);
      await api.changeSessionWorldbookMounts(
          sessionId: sid,
          storyLineId: state.storyLineId,
          expectedSessionIdentity: state.identity,
          expectedRawManualIds: state.rawManualIds,
          addIds: [],
          removeIds: [source]);
      expect(
          await remove(source, global), ManagedWorldbookDeleteResult.protected);
      // The old illegal novel mount is deliberately retained; for Q6 use a
      // separate book whose only remaining use is its historical frozen round.
      final q6 = await api.saveWorldbook(name: 'Q6', entries: [
        {'content': 'Q6_ONLY_HISTORY', 'constant': true}
      ]);
      final base = await api.inspectSessionWorldbooks(sid);
      await api.changeSessionWorldbookMounts(
          sessionId: sid,
          storyLineId: base.storyLineId,
          expectedSessionIdentity: base.identity,
          expectedRawManualIds: base.rawManualIds,
          addIds: [q6],
          removeIds: []);
      await generate('b22-q6');
      final q6base = await api.inspectSessionWorldbooks(sid);
      await api.changeSessionWorldbookMounts(
          sessionId: sid,
          storyLineId: q6base.storyLineId,
          expectedSessionIdentity: q6base.identity,
          expectedRawManualIds: q6base.rawManualIds,
          addIds: [],
          removeIds: [q6]);
      final beforeDelete =
          await db.select(db.generationWorldbookSnapshots).get();
      expect(await remove(q6, global), ManagedWorldbookDeleteResult.deleted);
      expect(
          await db.select(db.generationWorldbookSnapshots).get(), beforeDelete);
      stdout.writeln(jsonEncode({
        'evidence': 'B22_SQLITE_Q6_DELETE',
        'deletedBookId': q6,
        'bookAfter':
            await api.getManagedWorldbookSummary(scope: global, bookId: q6) ==
                    null
                ? null
                : 'unexpected',
        'snapshotsBefore': [for (final r in beforeDelete) r.toJson()],
        'snapshotsAfter': [
          for (final r
              in await db.select(db.generationWorldbookSnapshots).get())
            r.toJson()
        ],
      }));
      await db.close();
      db = AppDatabase.forTesting(NativeDatabase(File('${dir.path}/test.db')));
      api = legacyChatApi(db);
      await generate('b22-q6', retry: true);
      expect(requests.last, contains('Q6_ONLY_HISTORY'));
      expect(
          await db.select(db.generationWorldbookSnapshots).get(), beforeDelete);
      await generate('b22-fresh');
      expect(requests.last, isNot(contains('Q6_ONLY_HISTORY')));
      final retained = await db.select(db.generationWorldbookSnapshots).get();
      expect(retained.first, frozen.single);
    } finally {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(storage, null);
      await server.close(force: true);
      HttpOverrides.global = prior;
    }
  });
}
