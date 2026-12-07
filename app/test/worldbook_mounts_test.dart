import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'support/session_isolation_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late Directory dir;
  late String novel, other, own, global, foreign, member, sid;
  Future<List<String>> change(SessionWorldbookState base,
          {List<String> add = const [], List<String> remove = const []}) =>
      api.changeSessionWorldbookMounts(
          sessionId: base.sessionId,
          storyLineId: base.storyLineId,
          expectedSessionIdentity: base.identity,
          expectedRawManualIds: base.rawManualIds,
          addIds: add,
          removeIds: remove);
  Future<String> raw() async =>
      (await (db.select(db.conversations)..where((t) => t.id.equals(sid)))
              .getSingle())
          .worldbookIds;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('muse-b1-mounts-');
    db = AppDatabase.forTesting(NativeDatabase(File('${dir.path}/test.db')));
    api = legacyChatApi(db);
    novel = await api.createNovel(name: '当前小说', data: {});
    other = await api.createNovel(name: '外作', data: {});
    own = await api.saveWorldbook(name: '本小说书', novelId: novel, entries: [
      {'uid': 'own', 'constant': true, 'content': 'B1_AUTHORIZED_SENTINEL'}
    ]);
    global = await api.saveWorldbook(name: '全局原件');
    foreign = await api
        .saveWorldbook(name: 'FOREIGN_NAME_SECRET', novelId: other, entries: [
      {'content': 'FOREIGN_BODY_SECRET'}
    ]);
    member = (await api.createCard(
        {'name': '角色', 'default_model_id': 'b1wire:actor'}))['id'] as String;
    sid = (await api.createSession(
            mode: 'single', memberIds: [member], novelId: novel))
        .id;
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test(
      'trusted candidates isolate novels and independent games without changing legacy list query',
      () async {
    final state = await api.inspectSessionWorldbooks(sid);
    expect(state.candidates.map((b) => b['id']), [own]);
    expect(state.candidates.single['novel_id'], novel);
    expect(
        (await api.listWorldbooks(novelId: novel, includePrivate: false))
            .map((e) => e['id']),
        contains(global));
    final independent =
        (await api.createSession(mode: 'single', memberIds: [member])).id;
    expect(
        (await api.inspectSessionWorldbooks(independent))
            .candidates
            .map((b) => b['id']),
        [global]);
    await change(state, add: [own]);
    expect(await api.getSessionWorldbookIds(sid), [own]);
    final independentState = await api.inspectSessionWorldbooks(independent);
    await change(independentState, add: [global]);
    expect(await api.getSessionWorldbookIds(independent), [global]);
    await expectLater(
        change(await api.inspectSessionWorldbooks(independent), add: [own]),
        throwsFormatException);
  });

  test(
      'direct M2 rejects global, foreign, missing, duplicate and invalid delta without writes',
      () async {
    final base = await api.inspectSessionWorldbooks(sid);
    for (final ids in [
      [global],
      [foreign],
      ['missing'],
      [own, own],
      ['']
    ]) {
      await expectLater(change(base, add: ids), throwsFormatException);
      expect(await raw(), base.rawManualIds);
    }
    await expectLater(change(base, remove: ['missing']), throwsFormatException);
    await change(base, add: [own]);
    final loaded = await api.inspectSessionWorldbooks(sid);
    await expectLater(
        change(loaded, remove: [own, own]), throwsFormatException);
    await expectLater(change(loaded, add: [own]), throwsFormatException);
    expect(await raw(), jsonEncode([own]));
  });

  test(
      'diagnosis is read-only; explicit removal preserves other IDs/order/duplicates and all other sources',
      () async {
    await api.updateCard(member, {
      'worldbook_ids': [foreign],
      'character_book': {
        'entries': [
          {
            'nested': {'worldbook_id': foreign}
          }
        ]
      }
    });
    sid = (await api.createSession(
            mode: 'single',
            memberIds: [member],
            novelId: novel,
            worldbookIds: ['missing', foreign, global, 'missing'],
            worldbook: [
              {
                'nested': {
                  'worldbook_ids': [foreign]
                }
              }
            ]))
        .id;
    final before = await raw();
    final state = await api.inspectSessionWorldbooks(sid);
    expect(await raw(), before);
    expect(
        state.references
            .where((r) => r.id == foreign)
            .map((r) => r.source)
            .toSet(),
        WorldbookReferenceSource.values.toSet());
    expect(
        state.references
            .where((r) => r.id == foreign)
            .every((r) => r.name == null),
        isTrue);
    expect(jsonEncode(state.candidates), isNot(contains('FOREIGN_')));
    expect(state.references.where((r) => r.id == global).single.issue,
        WorldbookReferenceIssue.novelGlobal);
    final sessionBefore = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    await change(state, add: [own], remove: [global]);
    expect(await api.getSessionWorldbookIds(sid),
        ['missing', foreign, 'missing', own]);
    final next = await api.inspectSessionWorldbooks(sid);
    await change(next, remove: [foreign]);
    final remaining = await api.inspectSessionWorldbooks(sid);
    expect(
        remaining.references
            .where((r) => r.id == foreign)
            .map((r) => r.source)
            .toSet(),
        {
          WorldbookReferenceSource.boundCard,
          WorldbookReferenceSource.sessionEmbedded,
          WorldbookReferenceSource.characterEmbedded
        });
    final after = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    expect(after.worldbook, sessionBefore.worldbook);
    expect(after.memberRevisions, sessionBefore.memberRevisions);
    expect(after.worldbookState, sessionBefore.worldbookState);
    expect(await db.select(db.generationWorldbookSnapshots).get(), isEmpty);
  });

  test('bound revision is authoritative after the latest card is edited',
      () async {
    await api.updateCard(member, {
      'worldbook_ids': [foreign]
    });
    sid = (await api.createSession(
            mode: 'single', memberIds: [member], novelId: novel))
        .id;
    await api.updateCard(member, {
      'worldbook_ids': [own]
    });
    final refs = (await api.inspectSessionWorldbooks(sid)).references;
    expect(
        refs.any((r) =>
            r.id == foreign && r.source == WorldbookReferenceSource.boundCard),
        isTrue);
    expect(refs.any((r) => r.id == own), isFalse);
  });

  for (final broken in ['{broken', '{}', 'null', '[1]', '[""]']) {
    test(
        'bad manual JSON $broken is diagnosed and cannot become an empty writable base',
        () async {
      await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
          .write(ConversationsCompanion(worldbookIds: Value(broken)));
      final state = await api.inspectSessionWorldbooks(sid);
      expect(state.manualIds, isNull);
      expect(
          state.references.any((r) =>
              r.source == WorldbookReferenceSource.manual &&
              r.issue == WorldbookReferenceIssue.malformed),
          isTrue);
      await expectLater(change(state, add: [own]), throwsFormatException);
      expect(await raw(), broken);
    });
  }

  test(
      'CAS, session identity, missing session and generation exclusion reject atomically',
      () async {
    var base = await api.inspectSessionWorldbooks(sid);
    await api.updateSessionWorldbookIds(sid, [global]);
    await expectLater(
        change(base, add: [own]), throwsA(isA<WorldbookMountConflict>()));
    base = await api.inspectSessionWorldbooks(sid);
    await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
        .write(ConversationsCompanion(novelId: Value(other)));
    await expectLater(
        change(base, remove: [global]), throwsA(isA<WorldbookMountConflict>()));
    expect(await raw(), jsonEncode([global]));
    base = await api.inspectSessionWorldbooks(sid);
    enterSessionGeneration(db, sid);
    try {
      await expectLater(change(base, remove: [global]), throwsStateError);
    } finally {
      leaveSessionGeneration(db, sid);
    }
    await api.deleteSession(sid);
    await expectLater(
        change(base, remove: [global]), throwsA(isA<WorldbookMountConflict>()));
  });

  test(
      'legal M2 mount enters actual HTTP; live illegal reference rejects before HTTP; UI save leaves frozen material unchanged',
      () async {
    final savedOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requests = <String>[];
    server.listen((request) async {
      requests.add(await utf8.decoder.bind(request).join());
      request.response.headers.contentType =
          ContentType('text', 'event-stream');
      request.response.write(
          'data: {"choices":[{"delta":{"content":"OK"}}]}\n\ndata: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      await request.response.close();
    });
    const storage =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            storage,
            (call) async => call.method == 'read' &&
                    (call.arguments as Map)['key'] == 'base_url_b1wire'
                ? 'http://127.0.0.1:${server.port}/v1'
                : null);
    try {
      await change(await api.inspectSessionWorldbooks(sid), add: [own]);
      Future<void> generate(String op, {bool retry = false}) async {
        await handleUser(db,
            sessionId: sid,
            content: 'TRIGGER',
            cards: {member: await boundCard(db, sid, member)},
            defaultProvider: 'b1wire:actor',
            directorOperationId: op,
            directorRetry: retry,
            skipUserSave: retry);
      }

      await generate('b1-original');
      expect(requests, hasLength(1));
      expect(requests.single, contains('B1_AUTHORIZED_SENTINEL'));
      final frozen =
          (await db.select(db.generationWorldbookSnapshots).get()).single;
      await change(await api.inspectSessionWorldbooks(sid), remove: [own]);
      final retained =
          (await db.select(db.generationWorldbookSnapshots).get()).single;
      expect(retained.payloadJson, frozen.payloadJson);
      expect(retained.digest, frozen.digest);
      await generate('b1-original', retry: true);
      expect(requests.last, contains('B1_AUTHORIZED_SENTINEL'));
      await api.updateSessionWorldbookIds(
          sid, [foreign]); // intentional legacy corruption fixture
      final count = requests.length;
      await expectLater(
          generate('b1-new'), throwsA(isA<WorldbookScopeException>()));
      expect(requests, hasLength(count));
    } finally {
      await server.close(force: true);
      HttpOverrides.global = savedOverrides;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(storage, null);
    }
  });
}
