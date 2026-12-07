// Synthetic SQLite projections are retained in the audit JSONL.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/editing.dart';
import 'package:muse_app/application/author_desk.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/chat/author_desk.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_working_copy.dart';

class _EntryFaults extends QueryInterceptor {
  Future<void> Function()? afterScopedRead, afterWriteCommit;
  bool loseCommitReply = false, failRefresh = false;
  bool _updated = false, _failRead = false;
  int updates = 0;
  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String sql, List<Object?> args) async {
    final scoped =
        sql.contains('"worldbooks"') && sql.contains('"novel_id" IS NULL');
    if (scoped && _failRead) {
      _failRead = false;
      throw StateError('synthetic refresh failure');
    }
    final rows = await executor.runSelect(sql, args);
    if (scoped && afterScopedRead != null) {
      final callback = afterScopedRead!;
      afterScopedRead = null;
      await callback();
    }
    return rows;
  }

  @override
  Future<int> runUpdate(
      QueryExecutor executor, String sql, List<Object?> args) async {
    final count = await executor.runUpdate(sql, args);
    if (sql.startsWith('UPDATE "worldbooks"')) {
      updates++;
      _updated = true;
    }
    return count;
  }

  @override
  Future<void> commitTransaction(TransactionExecutor inner) async {
    await inner.send();
    if (!_updated) return;
    _updated = false;
    if (afterWriteCommit != null) {
      final callback = afterWriteCommit!;
      afterWriteCommit = null;
      await callback();
    }
    if (failRefresh) {
      failRefresh = false;
      _failRead = true;
    }
    if (loseCommitReply) {
      loseCommitReply = false;
      throw StateError('synthetic commit reply lost');
    }
  }
}

class _ProposalModel extends LLMModel {
  final Future<void> Function() beforeReply;
  _ProposalModel(this.beforeReply) : super(id: 'b3', label: 'synthetic');
  @override
  Stream<String> streamLegacy(List<Map<String, dynamic>> messages,
      {LLMParams params = const LLMParams()}) async* {
    await beforeReply();
    yield '{"reply":"proposal","edits":[{"kind":"worldbook","op":"update","id":"one","value":"stale proposal"}]}';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const global = WorldbookManagementScope.global();
  late Directory dir;
  late AppDatabase db, db2;
  late ApiClient api, api2;
  late _EntryFaults faults;
  late String novelA, novelB, book;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('muse-b3-entry-');
    final path = '${dir.path}/synthetic.db';
    faults = _EntryFaults();
    db = AppDatabase.forTesting(
        NativeDatabase(File(path)).interceptWith(faults));
    api = ApiClient.forDatabase(db);
    novelA = await api.createNovel(name: 'A', data: {});
    novelB = await api.createNovel(name: 'B', data: {});
    book = await api.saveWorldbook(name: 'G', description: 'keep', entries: [
      {'content': 'first'},
      {'content': 'second'}
    ]);
    await db.customStatement('PRAGMA journal_mode=WAL');
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    db2 = AppDatabase.forTesting(NativeDatabase(File(path)));
    api2 = ApiClient.forDatabase(db2);
  });
  tearDown(() async {
    await db2.close();
    await db.close();
    await dir.delete(recursive: true);
  });
  Future<String> raw() async =>
      (await (db.select(db.worldbooks)..where((t) => t.id.equals(book)))
              .getSingle())
          .entries;
  Future<WorldbookEntryDocument> load([ApiClient? client]) => (client ?? api)
      .inspectManagedWorldbookEntries(scope: global, bookId: book);
  WorldbookEntryAttempt patch(ApiClient client, WorldbookEntryDocument base,
          int index, String text) =>
      client.prepareWorldbookEntryEdit(
          base: base,
          intentId: 'patch-$index-$text',
          mutation: WorldbookEntryMutation.patch(
              base.entry(index), {'content': text}));
  Future<WorldbookEntryStatus> write(WorldbookEntryAttempt attempt,
          [ApiClient? client]) async =>
      (await (client ?? api).commitWorldbookEntryEdit(attempt)).status;
  Matcher error(WorldbookEntryStatus status) =>
      throwsA(isA<WorldbookEntryEditException>()
          .having((e) => e.status, 'status', status));

  test('trusted read is scoped complete and does not mutate raw', () async {
    final before = await raw();
    final base = await load();
    expect(base.rawEntries, before);
    expect(base.entryCount, 2);
    expect(base.token, isNotEmpty);
    expect(
        base.token,
        isNot(
            (await api.getManagedWorldbookSummary(scope: global, bookId: book))!
                .deletionToken));
    expect(await raw(), before);
    expect(api.inspectManagedWorldbookEntries(scope: global, bookId: 'missing'),
        error(WorldbookEntryStatus.missing));
  });
  test('add patch disable delete re-read without changing book metadata',
      () async {
    var base = await load();
    var attempt = api.prepareWorldbookEntryEdit(
        base: base,
        intentId: 'add',
        mutation: WorldbookEntryMutation.add(
            {'comment': '', 'content': '', 'keys': []}));
    expect(await write(attempt), WorldbookEntryStatus.saved);
    base = await load();
    expect(base.entryCount, 3);
    final uid = base.value(2, 'uid');
    expect(uid, isA<String>());
    attempt = api.prepareWorldbookEntryEdit(
        base: base,
        intentId: 'disable',
        mutation: WorldbookEntryMutation.patch(
            base.entry(2), {'enabled': false, 'content': 'changed'}));
    final result = await api.commitWorldbookEntryEdit(attempt);
    expect(result.latest!.token, result.committed!.token);
    expect(result.latest!.description, 'keep');
    expect(result.latest!.value(2, 'uid'), uid);
    expect(result.latest!.value(2, 'enabled'), false);
    base = result.latest!;
    expect(
        await write(api.prepareWorldbookEntryEdit(
            base: base,
            intentId: 'delete',
            mutation: WorldbookEntryMutation.delete(base.entry(2)))),
        WorldbookEntryStatus.saved);
    expect((await load()).entryCount, 2);
  });
  for (final index in [0, 1]) {
    test('two connections stale editor conflicts even for target $index',
        () async {
      final a = await load(), b = await load(api2);
      expect(await write(patch(api, a, 0, 'A')), WorldbookEntryStatus.saved);
      expect(await write(patch(api2, b, index, 'B'), api2),
          WorldbookEntryStatus.conflict);
      expect((await load()).value(0, 'content'), 'A');
      print('B3_SQLITE:${jsonEncode({
            'case': 'stale-$index',
            'before': b.rawEntries,
            'after': await raw()
          })}');
    });
  }
  test('two live SQLite transactions cannot both commit competing bases',
      () async {
    final a = await load(), b = await load(api2);
    final results = await Future.wait(
        [write(patch(api, a, 0, 'A')), write(patch(api2, b, 1, 'B'), api2)]);
    expect(results.where((s) => s == WorldbookEntryStatus.saved), hasLength(1));
    expect(
        results.every((s) => [
              WorldbookEntryStatus.saved,
              WorldbookEntryStatus.conflict,
              WorldbookEntryStatus.databaseFailure
            ].contains(s)),
        isTrue);
    final after = await raw();
    expect(after.contains('"A"') && after.contains('"B"'), isFalse);
    print('B3_SQLITE:${jsonEncode({
          'case': 'live-two-connections',
          'results': results.map((s) => s.name).toList(),
          'after': after
        })}');
  });
  test('metadata and raw representation changes conflict', () async {
    final base = await load();
    await db2.customStatement(
        'UPDATE worldbooks SET entries = entries || ? WHERE id = ?',
        [' ', book]);
    expect(await write(patch(api, base, 0, 'stale')),
        WorldbookEntryStatus.conflict);
    final next = await load();
    await db2.customStatement(
        'UPDATE worldbooks SET description = ? WHERE id = ?',
        ['changed', book]);
    expect(await write(patch(api, next, 0, 'stale')),
        WorldbookEntryStatus.conflict);
  });
  test(
      'book delete wins against stale edit and edit invalidates B2 delete token',
      () async {
    final old =
        (await api.getManagedWorldbookSummary(scope: global, bookId: book))!;
    final base = await load();
    expect(await write(patch(api, base, 0, 'new')), WorldbookEntryStatus.saved);
    expect(
        await api.deleteManagedWorldbook(
            scope: global, bookId: book, expectedBookToken: old.deletionToken),
        ManagedWorldbookDeleteResult.changed);
    final edit = patch(api, await load(), 0, 'after delete');
    await api2.deleteWorldbook(book);
    expect(await write(edit), WorldbookEntryStatus.missing);
    expect(await api.getWorldbookMeta(book), isNull);
  });
  test('global novel A B scopes isolate reads writes and immutable handles',
      () async {
    final private =
        await api.copyGlobalWorldbookToNovel(novelId: novelA, sourceId: book);
    final aScope = WorldbookManagementScope.novel(novelA);
    final a = await api.inspectManagedWorldbookEntries(
        scope: aScope, bookId: private);
    for (final scope in [global, WorldbookManagementScope.novel(novelB)]) {
      await expectLater(
          api.inspectManagedWorldbookEntries(scope: scope, bookId: private),
          error(WorldbookEntryStatus.scopeInvalid));
    }
    await expectLater(
        api.inspectManagedWorldbookEntries(scope: aScope, bookId: book),
        error(WorldbookEntryStatus.scopeInvalid));
    expect(
        () => api.prepareWorldbookEntryEdit(
            base: a,
            intentId: 'bad',
            mutation:
                WorldbookEntryMutation.patch((a).entry(0), {'content': 'ok'})),
        returnsNormally);
    final original = await load();
    expect(
        () => api.prepareWorldbookEntryEdit(
            base: a,
            intentId: 'wrong-handle',
            mutation: WorldbookEntryMutation.delete(original.entry(0))),
        error(WorldbookEntryStatus.entryInvalid));
    expect(
        () => api2.prepareWorldbookEntryEdit(
            base: a,
            intentId: 'wrong-db',
            mutation: WorldbookEntryMutation.delete(a.entry(0))),
        error(WorldbookEntryStatus.scopeInvalid));
    expect(
        await write(patch(api, a, 0, 'private')), WorldbookEntryStatus.saved);
    expect((await load()).rawEntries, original.rawEntries);
  });
  test('novel becomes invalid or recreated owner anchor prevents old write',
      () async {
    book =
        await api.copyGlobalWorldbookToNovel(novelId: novelA, sourceId: book);
    final scope = WorldbookManagementScope.novel(novelA);
    var base =
        await api.inspectManagedWorldbookEntries(scope: scope, bookId: book);
    await db2.customStatement(
        'UPDATE scenarios SET created_at = created_at + 1 WHERE id = ?',
        [novelA]);
    expect(await write(patch(api, base, 0, 'stale owner')),
        WorldbookEntryStatus.scopeInvalid);
    base = await api.inspectManagedWorldbookEntries(scope: scope, bookId: book);
    await db2.customStatement('UPDATE scenarios SET data = ? WHERE id = ?',
        ['{"version":1}', novelA]);
    expect(await write(patch(api, base, 0, 'invalid owner')),
        WorldbookEntryStatus.scopeInvalid);
  });
  for (final trigger in [
    "BEFORE UPDATE ON worldbooks BEGIN SELECT RAISE(ABORT, 'synthetic'); END",
    'BEFORE UPDATE ON worldbooks BEGIN SELECT RAISE(IGNORE); END',
    "AFTER UPDATE ON worldbooks BEGIN UPDATE worldbooks SET description='trigger changed' WHERE id=NEW.id; END",
  ]) {
    test('SQL failure affected rows or readback anomaly rolls back: $trigger',
        () async {
      final before = await (db.select(db.worldbooks)
            ..where((t) => t.id.equals(book)))
          .getSingle();
      final attempt = patch(api, await load(), 0, 'must rollback');
      await db.customStatement('CREATE TRIGGER synthetic $trigger');
      expect(await write(attempt), WorldbookEntryStatus.databaseFailure);
      expect(
          await (db.select(db.worldbooks)..where((t) => t.id.equals(book)))
              .getSingle(),
          before);
    });
  }
  test(
      'lost success receipt reconciles without replay and duplicate intent shares future',
      () async {
    final base = await load();
    final mutation = WorldbookEntryMutation.add({'content': 'one'});
    final attempt = api.prepareWorldbookEntryEdit(
        base: base, intentId: 'stable', mutation: mutation);
    expect(
        identical(
            attempt,
            api.prepareWorldbookEntryEdit(
                base: base, intentId: 'stable', mutation: mutation)),
        isTrue);
    final first = api.commitWorldbookEntryEdit(attempt);
    expect(identical(first, api.commitWorldbookEntryEdit(attempt)), isTrue);
    await expectLater(() async {
      await first;
      throw StateError('reply lost');
    }, throwsStateError);
    expect((await api.reconcileWorldbookEntryEdit(attempt)).state,
        WorldbookEntryReconcileState.expectedPresent);
    expect(await write(attempt), WorldbookEntryStatus.saved);
    expect((await load()).entryCount, 3);
    expect(
        () => api.prepareWorldbookEntryEdit(
            base: base,
            intentId: 'stable',
            mutation: WorldbookEntryMutation.add({'content': 'other'})),
        error(WorldbookEntryStatus.invalidPatch));
  });
  test('reconcile before changed missing is read only and never rebases',
      () async {
    final base = await load();
    final attempt = patch(api, base, 0, 'expected');
    expect((await api.reconcileWorldbookEntryEdit(attempt)).state,
        WorldbookEntryReconcileState.originalPresent);
    expect(await write(patch(api2, await load(api2), 1, 'other'), api2),
        WorldbookEntryStatus.saved);
    final before = await raw();
    expect((await api.reconcileWorldbookEntryEdit(attempt)).state,
        WorldbookEntryReconcileState.changed);
    expect(await raw(), before);
    await api2.deleteWorldbook(book);
    expect((await api.reconcileWorldbookEntryEdit(attempt)).state,
        WorldbookEntryReconcileState.missing);
  });
  test('no-op does not update raw even with a write-blocking trigger',
      () async {
    final base = await load();
    await db.customStatement(
        "CREATE TRIGGER no_write BEFORE UPDATE ON worldbooks BEGIN SELECT RAISE(ABORT, 'no update'); END");
    expect(await write(patch(api, base, 0, 'first')),
        WorldbookEntryStatus.unchanged);
    expect(await raw(), base.rawEntries);
  });
  for (final malformed in ['[', '[{"x":1,"x":2}]', '[{"probability":{}}]']) {
    test('unsafe JSON read only and mutation refused $malformed', () async {
      await db.customStatement(
          'UPDATE worldbooks SET entries=? WHERE id=?', [malformed, book]);
      final base = await load();
      expect(base.editable, isFalse);
      expect(
          () => api.prepareWorldbookEntryEdit(
              base: base,
              intentId: 'no',
              mutation: WorldbookEntryMutation.add({'content': 'x'})),
          error(base.issue!));
      expect(await raw(), malformed);
    });
  }
  test('raw old saves require base and never default entries to empty',
      () async {
    final base = await load();
    await expectLater(api.saveWorldbook(id: book, name: 'bad', entries: []),
        error(WorldbookEntryStatus.unsupported));
    await expectLater(
        api.saveWorldbook(id: book, name: 'bad', expectedBase: base),
        error(WorldbookEntryStatus.invalidPatch));
    await expectLater(
        api.saveWorldbook(
            id: book,
            name: 'bad',
            entries: [
              {'content': 'x'}
            ],
            expectedBase: base),
        error(WorldbookEntryStatus.unsupported));
    expect(await raw(), base.rawEntries);
  });
  test('old editing service uses load base and conflicts after B3 save',
      () async {
    final service = WorldbookEditingService(api);
    await service.load(book, scope: global);
    final stale = await api.getWorldbook(book);
    expect(await write(patch(api2, await load(api2), 0, 'new'), api2),
        WorldbookEntryStatus.saved);
    await expectLater(
        service.save(
            id: book,
            name: 'G',
            description: 'keep',
            entries: stale,
            loadMode: 'auto'),
        error(WorldbookEntryStatus.conflict));
    expect((await load()).value(0, 'content'), 'new');
  });
  test('old checked writer first makes B3 stale and preserves raw unknowns',
      () async {
    const original = r'[ {"content":"x","n":-0e02,"u":{"v":[null,2]}} ]';
    await db.customStatement(
        'UPDATE worldbooks SET entries=? WHERE id=?', [original, book]);
    final base = await load();
    final next = await api.getWorldbook(book);
    next.single['content'] = 'old writer';
    await api.saveWorldbook(
        id: book,
        name: 'G',
        description: 'keep',
        entries: next,
        expectedBase: base);
    expect(await raw(), original.replaceFirst('"x"', '"old writer"'));
    expect(
        await write(patch(api, base, 0, 'B3')), WorldbookEntryStatus.conflict);
    final changed = await load();
    await expectLater(
        api.saveWorldbook(
            id: book,
            name: 'G',
            entries: [
              {'content': 'simplified'}
            ],
            expectedBase: changed),
        error(WorldbookEntryStatus.unsupported));
  });
  test('author desk uses scoped patch and preserves unknown representation',
      () async {
    const original =
        r'[ {"uid":"a","comment":"title","key":"a","content":"x","u":1e+02} ]';
    await db.customStatement(
        'UPDATE worldbooks SET entries=? WHERE id=?', [original, book]);
    final card = await api.createCard({'name': 'C'});
    final session = await api.createSession(
        mode: 'single',
        memberIds: [card['id'] as String],
        worldbookIds: [book]);
    final result = await api.applyAuthorEdit(
        session.id,
        const AuthorEdit(
            kind: 'worldbook', op: 'update', worldbookId: 'a', value: 'desk'),
        expectedWorldbookBase:
            (await api.getAuthorDeskEditingContext(session.id)).worldbookBase);
    expect(result['ok'], true);
    expect(await raw(), original.replaceFirst('"x"', '"desk"'));
  });
  test('real SQLite committed then reply lost is uncertain and never replays',
      () async {
    final base = await load();
    final attempt = api.prepareWorldbookEntryEdit(
        base: base,
        intentId: 'uncertain-add',
        mutation: WorldbookEntryMutation.add({'content': 'exactly one'}));
    faults.loseCommitReply = true;
    final countBefore = faults.updates;
    expect(await write(attempt), WorldbookEntryStatus.uncertain);
    expect((await api.reconcileWorldbookEntryEdit(attempt)).state,
        WorldbookEntryReconcileState.expectedPresent);
    expect(await write(attempt), WorldbookEntryStatus.uncertain);
    expect(faults.updates, countBefore + 1);
    expect((await load()).entryCount, 3);
    print('B3_SQLITE:${jsonEncode({
          'case': 'commit-reply-lost',
          'updates': faults.updates - countBefore,
          'raw': await raw()
        })}');
  });
  test(
      'saved receipt survives independent refresh failure without another write',
      () async {
    final attempt = patch(api, await load(), 0, 'saved');
    faults.failRefresh = true;
    final receipt = await api.commitWorldbookEntryEdit(attempt);
    expect(receipt.status, WorldbookEntryStatus.saved);
    expect(receipt.committed!.value(0, 'content'), 'saved');
    expect(receipt.refreshFailed, true);
    expect((await api.reconcileWorldbookEntryEdit(attempt)).state,
        WorldbookEntryReconcileState.expectedPresent);
  });
  test(
      'postcommit later writer is returned as latest without denying own commit',
      () async {
    final attempt = patch(api, await load(), 0, 'our commit');
    faults.afterWriteCommit = () async {
      expect(
          await write(patch(api2, await load(api2), 1, 'later commit'), api2),
          WorldbookEntryStatus.saved);
    };
    final receipt = await api.commitWorldbookEntryEdit(attempt);
    expect(receipt.status, WorldbookEntryStatus.saved);
    expect(receipt.committed!.value(1, 'content'), 'second');
    expect(receipt.latest!.value(1, 'content'), 'later commit');
    expect(receipt.latest!.token, isNot(receipt.committed!.token));
  });
  for (final winningDelete in [false, true]) {
    test(
        'desk loaded base cannot overwrite a concurrent B3 ${winningDelete ? 'delete' : 'save'}',
        () async {
      // Explicit synthetic fixture setup, not a production editing bypass.
      await db.customStatement('UPDATE worldbooks SET entries=? WHERE id=?', [
        '[{"uid":"one","content":"old"},{"uid":"two","content":"second"}]',
        book
      ]);
      final card = await api.createCard({'name': 'desk role'});
      final session = await api.createSession(
          mode: 'single',
          memberIds: [card['id'] as String],
          worldbookIds: [book]);
      final proposalBase =
          (await api.getAuthorDeskEditingContext(session.id)).worldbookBase;
      if (winningDelete) {
        final other = await load(api2);
        final deletion = api2.prepareWorldbookEntryEdit(
            base: other,
            intentId: 'B3 delete',
            mutation: WorldbookEntryMutation.delete(other.entry(0)));
        expect(await write(deletion, api2), WorldbookEntryStatus.saved);
      } else {
        expect(await write(patch(api2, await load(api2), 0, 'B3 winner'), api2),
            WorldbookEntryStatus.saved);
      }
      final result = await api.applyAuthorEdit(
          session.id,
          const AuthorEdit(
              kind: 'worldbook',
              op: 'update',
              worldbookId: 'one',
              value: 'desk stale'),
          expectedWorldbookBase: proposalBase);
      expect(result['ok'], false);
      expect(result['entry_status'], 'conflict');
      expect((await load()).value(0, 'content'),
          winningDelete ? 'second' : 'B3 winner');
    });
  }
  test(
      'known same-instance restore invalidates bases even with identical persisted bytes',
      () async {
    final base = await load();
    final attempt = patch(api, base, 0, 'old editor');
    final backup = await api.exportAll();
    await api.importAll(backup);
    expect((await load()).rawEntries, base.rawEntries);
    expect(await write(attempt), WorldbookEntryStatus.scopeInvalid);
    expect((await api.reconcileWorldbookEntryEdit(attempt)).state,
        WorldbookEntryReconcileState.scopeInvalid);
  });
  test('content CAS documents the A B A limit without permanent version claims',
      () async {
    final base = await load();
    final attempt = patch(api, base, 0, 'after ABA');
    await db2.customStatement(
        'UPDATE worldbooks SET entries=? WHERE id=?', ['[]', book]);
    await db2.customStatement(
        'UPDATE worldbooks SET entries=? WHERE id=?', [base.rawEntries, book]);
    // External exact restoration is indistinguishable without a durable version.
    expect(await write(attempt), WorldbookEntryStatus.saved);
  });

  test('in-flight new generation keeps the original live-book conflict guard',
      () async {
    final card = await api.createCard({'name': 'inflight'});
    final member = card['id'] as String;
    final session = await api.createSession(
        mode: 'single', memberIds: [member], worldbookIds: [book]);
    final copy = await TurnWorkingCopy.capture(db,
        sessionId: session.id,
        storyLineId: 'main',
        cards: {member: await boundCard(db, session.id, member)});
    try {
      final producerPatch = await copy.freeze();
      expect(
          await write(
              patch(api2, await load(api2), 0, 'edited during generation'),
              api2),
          WorldbookEntryStatus.saved);
      final before = await db.select(db.conversations).get();
      await expectLater(db.transaction(() => producerPatch.apply(db)),
          throwsA(isA<TurnSnapshotConflictException>()));
      expect(await db.select(db.conversations).get(), before);
      expect((await load()).value(0, 'content'), 'edited during generation');
    } finally {
      await copy.close();
    }
  });
  test('old desk calls without a proposal-time base are safely blocked',
      () async {
    final card = await api.createCard({'name': 'desk'});
    final session = await api.createSession(
        mode: 'single',
        memberIds: [card['id'] as String],
        worldbookIds: [book]);
    final before = await raw();
    final result = await api.applyAuthorEdit(
        session.id,
        const AuthorEdit(
            kind: 'worldbook',
            op: 'add',
            name: 'unsafe',
            value: 'old proposal'));
    expect(result['ok'], false);
    expect(await raw(), before);
  });
  test('author service carries proposal-time base across the model await',
      () async {
    await db.customStatement('UPDATE worldbooks SET entries=? WHERE id=?',
        ['[{"uid":"one","content":"original"}]', book]);
    final card = await api.createCard({'name': 'desk'});
    final session = await api.createSession(
        mode: 'single',
        memberIds: [card['id'] as String],
        worldbookIds: [book]);
    final service = AuthorDeskService(api, session.id,
        resolver: (_) async => _ProposalModel(() async {
              expect(
                  await write(
                      patch(api2, await load(api2), 0, 'during model request'),
                      api2),
                  WorldbookEntryStatus.saved);
            }));
    final reply = await service.send('propose', model: 'synthetic:only');
    expect(reply.edits, hasLength(1));
    final result = await service.apply(reply.edits.single);
    expect(result['ok'], false);
    expect(result['entry_status'], 'conflict');
    expect((await load()).value(0, 'content'), 'during model request');
    expect((await service.apply(reply.edits.single))['ok'], false);
  });
  test('author proposal session mounts cannot be changed before confirmation',
      () async {
    final card = await api.createCard({'name': 'authorization'});
    final session = await api.createSession(
        mode: 'single',
        memberIds: [card['id'] as String],
        worldbookIds: [book]);
    final expected =
        (await api.getAuthorDeskEditingContext(session.id)).worldbookBase;
    await api.updateSessionWorldbookIds(session.id, []);
    final before = await raw();
    final result = await api.applyAuthorEdit(
        session.id,
        const AuthorEdit(
            kind: 'worldbook', op: 'add', name: 'no', value: 'not authorized'),
        expectedWorldbookBase: expected);
    expect(result['ok'], false);
    expect(await raw(), before);
  });
  test(
      'legacy adapter also refuses unsafe unrepresentable unknown numeric maps',
      () async {
    await db.customStatement('UPDATE worldbooks SET entries=? WHERE id=?',
        ['[{"content":"x","huge":1e999}]', book]);
    final base = await load();
    expect(base.editable, true);
    final simple = await api.getWorldbook(book);
    simple.single['content'] = 'change';
    await expectLater(
        api.saveWorldbook(
            id: book, name: 'G', entries: simple, expectedBase: base),
        error(WorldbookEntryStatus.unsupported));
    expect(await raw(), base.rawEntries);
    expect(await write(patch(api, base, 0, 'safe span change')),
        WorldbookEntryStatus.saved);
    expect(await raw(), '[{"content":"safe span change","huge":1e999}]');
  });
}
