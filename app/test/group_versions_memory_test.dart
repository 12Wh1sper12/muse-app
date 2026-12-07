import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/turn_working_copy.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/memory_vec.dart' as memory;
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/chat/author_desk.dart';
import 'package:muse_app/core/agent/tool.dart';
import 'package:muse_app/core/agent/tools/builtin_readonly.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'support/pre_v26_memory_schema.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late String a, b, sid;
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('muse_batch3_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db, strictSessionAllowed: (_) => false, cardArtStore: CardArtStore(temp.path));
    a = (await api.createCard({'name': 'A', 'description': 'ORIGINAL_A'}))['id']
        as String;
    b = (await api.createCard({'name': 'B', 'description': 'ORIGINAL_B'}))['id']
        as String;
    sid = (await api.startGameChat(
            operationId: 'single', cardId: a, opening: GameChatOpening.none))
        .sessionId;
  });
  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });
  Future<String> revision(String id) async =>
      (await api.listCardRevisions(id)).last.id;
  Future<({String sessionId, List<String> memberIds, bool reused})> group(
      String op, GroupHistoryMode mode,
      {Map<String, String>? invited, String? name}) async {
    final source = await api.groupSourceSnapshot(sid);
    return api.createGroupFromSingle(
        operationId: op,
        sourceSessionId: sid,
        sourceStoryLineId: source.line,
        sourceRevisions: source.revisions,
        sourceHistoryToken: source.historyToken,
        invitedRevisions: invited ?? {b: await revision(b)},
        historyMode: mode,
        name: name ?? '');
  }

  Future<void> message(String id, String text,
          {String? groupId,
          bool selected = true,
          String? variant,
          String line = 'main',
          DateTime? time}) =>
      db
          .into(db.messages)
          .insert(MessagesCompanion.insert(
              id: id,
              sessionId: sid,
              role: 'assistant',
              characterId: Value(a),
              content: Value(text),
              groupId: Value(groupId),
              version: Value(selected ? 0 : 1),
              isSelected: Value(selected),
              variant: Value(variant),
              storyLineId: Value(line),
              provenance: const Value('{"prompt":"PRIVATE_DEBUG"}'),
              createdAt: Value(time ?? DateTime(2020))))
          .then((_) {});

  test(
      'new group leaves complete source state unchanged and starts without history, memory or runtime',
      () async {
    await message('m', 'PUBLIC');
    await db.customStatement(
        'UPDATE conversations SET memory=?, actor_state=?, game_engine_config=? WHERE id=?',
        [
          'PRIVATE_SUMMARY',
          '{}',
          '{"runtime":{"director":{"plan":"SECRET"}}}',
          sid
        ]);
    await db.into(db.memories).insert(MemoriesCompanion.insert(
        id: 'private', sessionId: sid, content: const Value('PRIVATE_MEMORY')));
    final before = await db.customSelect(
        'SELECT * FROM conversations WHERE id=?',
        variables: [Variable(sid)]).getSingle();
    final oldMessages = await db.select(db.messages).get();
    final result = await group('new', GroupHistoryMode.newStory);
    expect(result.sessionId, isNot(sid));
    final after = await db.customSelect(
        'SELECT * FROM conversations WHERE id=?',
        variables: [Variable(sid)]).getSingle();
    expect(after.data, before.data);
    expect(await db.select(db.messages).get(), oldMessages);
    final created = await (db.select(db.conversations)
          ..where((t) => t.id.equals(result.sessionId)))
        .getSingle();
    expect(created.mode, 'group');
    expect(created.memoryScope, 'independent');
    expect(created.memory, isNull);
    expect(created.actorState, isNull);
    expect(created.gameEngineConfig, isNull);
    expect((await db.select(db.memories).get()).single.sessionId, sid);
  });

  test(
      'continuation copies only effective selected-line public history in timestamp then insertion order and strips debug provenance',
      () async {
    final same = DateTime(2020);
    await message('z-first', 'FIRST', selected: false, time: same);
    await message('a-second', 'SECOND', groupId: 'g', time: same);
    await message('x-hidden', 'HIDDEN', groupId: 'g', selected: false);
    await message('x-variant', 'VARIANT', variant: 'monologue');
    await message('x-line', 'OTHER_LINE', line: 'other');
    await message('x-later', 'LATER', time: DateTime(2021));
    final result = await group('continue', GroupHistoryMode.continueCurrent);
    final rows = await (db.select(db.messages)
          ..where((t) => t.sessionId.equals(result.sessionId))
          ..orderBy(
              [(_) => OrderingTerm.asc(const CustomExpression<int>('rowid'))]))
        .get();
    expect(rows.map((r) => r.content), ['FIRST', 'SECOND', 'LATER']);
    expect(
        rows.every((r) =>
            r.characterId == a &&
            r.storyLineId == 'main' &&
            r.groupId == null &&
            r.variant == null),
        isTrue);
    expect(rows.map((r) => jsonDecode(r.provenance!)['source_message_id']),
        ['z-first', 'a-second', 'x-later']);
    expect(rows.any((r) => r.provenance!.contains('PRIVATE_DEBUG')), isFalse);
    await api.deleteSession(sid);
    expect(
        await (db.select(db.messages)
              ..where((t) => t.sessionId.equals(result.sessionId)))
            .get(),
        rows);
  });

  test(
      'durable creation request survives edits and rejects changed history mode, invited revision and source identity',
      () async {
    await message('m', 'OLD');
    final source = await api.groupSourceSnapshot(sid);
    final invited = {b: await revision(b)};
    Future<dynamic> create(
            {GroupHistoryMode mode = GroupHistoryMode.continueCurrent,
            String? token,
            Map<String, String>? cards}) =>
        api.createGroupFromSingle(
            operationId: 'same',
            sourceSessionId: sid,
            sourceStoryLineId: source.line,
            sourceRevisions: source.revisions,
            sourceHistoryToken: token ?? source.historyToken,
            invitedRevisions: cards ?? invited,
            historyMode: mode);
    final result = await create();
    await db.customStatement('UPDATE messages SET content=?', ['EDITED']);
    expect((await create()).reused, isTrue);
    await expectLater(
        create(mode: GroupHistoryMode.newStory), throwsStateError);
    await expectLater(create(token: 'changed'), throwsStateError);
    await api.updateCard(b, {'description': 'NEW_B'});
    await expectLater(create(cards: {b: await revision(b)}), throwsStateError);
    expect((await db.select(db.conversations).get()).length, 2);
    expect(
        (await db.select(db.messages).get())
            .where((m) => m.sessionId == result.sessionId),
        hasLength(1));
  });

  test('history changed after preview is rejected without partial group',
      () async {
    final source = await api.groupSourceSnapshot(sid);
    await message('late', 'NEW_PUBLIC');
    await expectLater(
        api.createGroupFromSingle(
            operationId: 'stale',
            sourceSessionId: sid,
            sourceStoryLineId: source.line,
            sourceRevisions: source.revisions,
            sourceHistoryToken: source.historyToken,
            invitedRevisions: {b: await revision(b)},
            historyMode: GroupHistoryMode.continueCurrent),
        throwsStateError);
    expect(await db.select(db.conversations).get(), hasLength(1));
  });

  test(
      'SQL failure after conversation and first copied message rolls back everything; same operation retries once',
      () async {
    await message('m1', 'ONE');
    await message('m2', 'TWO');
    await db.customStatement(
        "CREATE TRIGGER fail_group BEFORE INSERT ON messages WHEN NEW.session_id != '$sid' AND NEW.content='TWO' BEGIN SELECT RAISE(ABORT, 'fault'); END");
    await expectLater(
        group('atomic', GroupHistoryMode.continueCurrent), throwsA(anything));
    expect(await db.select(db.conversations).get(), hasLength(1));
    expect(await db.select(db.messages).get(), hasLength(2));
    await db.customStatement('DROP TRIGGER fail_group');
    final result = await group('atomic', GroupHistoryMode.continueCurrent);
    expect((await group('atomic', GroupHistoryMode.continueCurrent)).sessionId,
        result.sessionId);
    expect(await db.select(db.messages).get(), hasLength(4));
  });

  test(
      'source member keeps bound revision, invitation uses confirmed revision, explicit upgrade checks expected binding',
      () async {
    final original = (await api.getSessionBindings(sid))[a]!;
    final invited = await revision(b);
    await api.updateCard(a, {'description': 'GLOBAL_NEW_A'});
    await api.updateCard(b, {'description': 'GLOBAL_NEW_B'});
    final result = await group('versions', GroupHistoryMode.newStory,
        invited: {b: invited});
    expect(await api.getSessionBindings(result.sessionId),
        {a: original, b: invited});
    expect(
        (await ApiChatGateway(api).loadMetadata(result.sessionId, []))
            .cards[a]!['description'],
        'ORIGINAL_A');
    final versions = await api.sessionCardVersions(result.sessionId);
    expect(versions.first.changedFields, contains('description'));
    await api.upgradeSessionCard(result.sessionId, a,
        expectedRevisionId: original, targetRevisionId: await revision(a));
    expect(
        (await ApiChatGateway(api).loadMetadata(result.sessionId, []))
            .cards[a]!['description'],
        'GLOBAL_NEW_A');
    expect(
        (await ApiChatGateway(api).loadMetadata(sid, []))
            .cards[a]!['description'],
        'ORIGINAL_A');
    await expectLater(
        api.upgradeSessionCard(result.sessionId, a,
            expectedRevisionId: original, targetRevisionId: await revision(a)),
        throwsStateError);
  });

  test(
      'cross novel and deleted invited assets are rejected; deleting source or asset does not remove bound history',
      () async {
    final other = await api.createNovel(name: 'Other work', data: {});
    final private = (await api
        .createCard({'name': 'Private'}, novelId: other))['id'] as String;
    expect((await api.listGroupInviteCards(sid)).any((r) => r.id == private),
        isFalse);
    await expectLater(
        group('cross', GroupHistoryMode.newStory,
            invited: {private: await revision(private)}),
        throwsStateError);
    final rev = await revision(b);
    await api.deleteCard(b);
    await expectLater(
        group('deleted', GroupHistoryMode.newStory, invited: {b: rev}),
        throwsStateError);
    await api.deleteCard(a);
    expect(
        (await ApiChatGateway(api).loadMetadata(sid, []))
            .cards[a]!['description'],
        'ORIGINAL_A');
    expect(await api.listCardRevisions(a), isNotEmpty);
  });

  for (final gated in [false, true]) {
    test('stale frozen version is rejected before any user save gate=$gated',
        () async {
      final gateway = ApiChatGateway(api);
      final frozen = await gateway.loadMetadata(sid, []);
      final old = frozen.memberRevisions[a]!;
      await api.updateCard(a, {'description': 'UPGRADED'});
      await api.upgradeSessionCard(sid, a,
          expectedRevisionId: old, targetRevisionId: await revision(a));
      final result = await gateway.generate(
          ChatTurnRequest(
              sessionId: sid,
              storyLineId: 'main',
              content: 'OLD_REQUEST',
              cards: frozen.cards,
              memberRevisions: frozen.memberRevisions,
              coordinator: gated),
          ChatCancellation(),
          (_) {});
      expect(result.outcome, ChatTurnOutcome.failed);
      expect(result.error, contains('资料版本已变化'));
      expect(await db.select(db.messages).get(), isEmpty);
    });
  }

  test(
      'core generation holds configuration lock before its first await and releases on failure',
      () async {
    final pending = handleUser(db,
        sessionId: sid,
        content: 'hello',
        cards: {},
        expectedBindings: {'wrong': 'wrong'});
    await expectLater(api.updateSessionMembers(sid, [a, b]), throwsStateError);
    await expectLater(pending, throwsStateError);
    await api.updateSessionMembers(sid, [b]);
    expect(await api.getSessionMembers(sid), [b]);
  });

  test(
      'new memories stay independent in both directions; legacy scoped memories remain available, working copy captures no shared memory for new sessions',
      () async {
    final old = await api.createSession(mode: 'single', memberIds: [a]);
    await db.customStatement(
        "UPDATE conversations SET memory_scope='legacy' WHERE id=?", [old.id]);
    final emb = LocalHashEmbedder();
    await db.into(db.memories).insert(MemoriesCompanion.insert(
        id: 'old',
        sessionId: old.id,
        characterId: Value(a),
        content: const Value('SECRET_OLD'),
        embedding: Value(jsonEncode(emb.embed('secret')))));
    await db.into(db.memories).insert(MemoriesCompanion.insert(
        id: 'new',
        sessionId: sid,
        characterId: Value(a),
        content: const Value('SECRET_NEW'),
        embedding: Value(jsonEncode(emb.embed('secret')))));
    expect(
        await memory.retrieve(db, null, 'secret', emb,
            characterId: a, excludeSessionId: sid, retrieveThreshold: -1),
        isEmpty);
    expect(
        await memory.retrieve(db, null, 'secret', emb,
            characterId: a, excludeSessionId: old.id, retrieveThreshold: -1),
        isEmpty);
    expect(
        (await memory.retrieve(db, old.id, 'secret', emb,
                retrieveThreshold: -1))
            .single
            .content,
        'SECRET_OLD');
    final copy = await TurnWorkingCopy.capture(db,
        sessionId: sid, storyLineId: 'main', cards: {});
    expect((await copy.db.select(copy.db.memories).get()).map((r) => r.id),
        ['new']);
    await copy.close();
    expect(await db.select(db.memories).get(), hasLength(2));
  });

  test(
      'text and portable backups preserve bindings, memory policy and idempotent creation; old backup initializes legacy bindings',
      () async {
    final created = await group('backup', GroupHistoryMode.newStory);
    final expected = await api.getSessionBindings(created.sessionId);
    final text = await api.exportAll();
    final portable = await api.exportPortableBackup();
    final restore = AppDatabase.forValidation();
    addTearDown(restore.close);
    final other = ApiClient.forDatabase(restore,
        cardArtStore: CardArtStore('${temp.path}/restore'));
    await other.importAll(text);
    expect(await other.getSessionBindings(created.sessionId), expected);
    expect(
        (await (restore.select(restore.conversations)
                  ..where((t) => t.id.equals(created.sessionId)))
                .getSingle())
            .memoryScope,
        'independent');
    await other.importPortableBackup(portable, operationId: 'restore');
    expect(await other.getSessionBindings(created.sessionId), expected);
    final legacy = jsonDecode(text) as Map<String, dynamic>;
    legacy.remove('sessionContractVersion');
    for (final row in legacy['conversations'] as List) {
      (row as Map).remove('member_revisions');
      row.remove('memory_scope');
    }
    await other.importAll(jsonEncode(legacy));
    expect(await other.getSessionBindings(sid), {a: await revision(a)});
    expect(
        (await (restore.select(restore.conversations)
                  ..where((t) => t.id.equals(sid)))
                .getSingle())
            .memoryScope,
        'legacy');
  });

  test(
      'physical v17 migration pins then-current card, retains old memory and survives reopen',
      () async {
    final file = File('${temp.path}/v17.db');
    var physical = AppDatabase.forTesting(NativeDatabase(file));
    var client = ApiClient.forDatabase(physical, strictSessionAllowed: (_) => false);
    final id = (await client.createCard(
            {'name': 'Legacy', 'description': 'MIGRATION_VERSION'}))['id']
        as String;
    final oldSession =
        await client.createSession(mode: 'single', memberIds: [id]);
    await physical.into(physical.memories).insert(MemoriesCompanion.insert(
        id: 'legacy-memory',
        sessionId: oldSession.id,
        content: const Value('KEEP_OLD')));
    final current = (await client.listCardRevisions(id)).single.id;
    await physical.close();
    final raw = sqlite3.sqlite3.open(file.path);
    try {
      for (final statement in removeV26MemorySchema) {
        raw.execute(statement);
      }
      raw.execute('ALTER TABLE conversations DROP COLUMN member_revisions');
      raw.execute('ALTER TABLE conversations DROP COLUMN memory_scope');
      raw.execute('PRAGMA user_version=17');
    } finally {
      raw.dispose();
    }
    physical = AppDatabase.forTesting(NativeDatabase(file));
    client = ApiClient.forDatabase(physical);
    expect(await client.getSessionBindings(oldSession.id), {id: current});
    expect(
        (await physical.select(physical.conversations).get())
            .single
            .memoryScope,
        'legacy');
    await client.updateCard(id, {'description': 'GLOBAL_AFTER_MIGRATION'});
    await physical.close();
    physical = AppDatabase.forTesting(NativeDatabase(file));
    client = ApiClient.forDatabase(physical);
    expect(
        (await ApiChatGateway(client).loadMetadata(oldSession.id, []))
            .cards[id]!['description'],
        'MIGRATION_VERSION');
    expect((await physical.select(physical.memories).get()).single.content,
        'KEEP_OLD');
    expect(
        (await physical.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        30);
    await physical.close();
  });

  test(
      'removed member keeps historical revision across edits and backup restore',
      () async {
    await message('history', 'PUBLIC');
    final result = await group('departed', GroupHistoryMode.continueCurrent);
    final original = (await api.getSessionBindings(result.sessionId))[a]!;
    await api.updateSessionMembers(result.sessionId, [b]);
    await api.updateCard(
        a, {'name': 'Globally renamed', 'description': 'GLOBAL_CHANGE'});
    expect(
        (await ApiChatGateway(api).loadMetadata(result.sessionId, [])).names[a],
        'A');
    final before = await boundCard(db, result.sessionId, a);
    final text = await api.exportAll();
    await api.importAll(text);
    expect(await boundCard(db, result.sessionId, a), before);
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(result.sessionId)))
        .getSingle();
    expect(decodeBindings(row.memberRevisions)[a], original);
    expect(
        await api.getSessionBindings(result.sessionId), {b: await revision(b)});
  });

  test(
      'novel-owned new group shares ownership; deleting novel removes only its conversations and memory',
      () async {
    final novel = await api.createNovel(name: 'Owned', data: {});
    final card = (await api
        .createCard({'name': 'Private A'}, novelId: novel))['id'] as String;
    final source = await api.createSession(
        mode: 'single', memberIds: [card], novelId: novel);
    final snapshot = await api.groupSourceSnapshot(source.id);
    final created = await api.createGroupFromSingle(
        operationId: 'novel-group',
        sourceSessionId: source.id,
        sourceStoryLineId: snapshot.line,
        sourceRevisions: snapshot.revisions,
        sourceHistoryToken: snapshot.historyToken,
        invitedRevisions: {b: await revision(b)},
        historyMode: GroupHistoryMode.newStory);
    expect(
        (await (db.select(db.conversations)
                  ..where((t) => t.id.equals(created.sessionId)))
                .getSingle())
            .novelId,
        novel);
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'owned-message', sessionId: created.sessionId, role: 'user'));
    await db.into(db.memories).insert(MemoriesCompanion.insert(
        id: 'owned-memory', sessionId: created.sessionId));
    await api.deleteNovel(novel);
    expect((await db.select(db.conversations).get()).map((r) => r.id), [sid]);
    expect(await db.select(db.messages).get(), isEmpty);
    expect(await db.select(db.memories).get(), isEmpty);
    expect(await api.getCard(b), isNotEmpty);
    expect(await api.listCardRevisions(card), isNotEmpty);
  });

  test(
      'legacy compatibility reads only other legacy sessions in same novel; new sessions and other novels stay excluded',
      () async {
    final legacy = await api.createSession(mode: 'single', memberIds: [a]);
    final compatible = await api.createSession(mode: 'single', memberIds: [a]);
    final otherNovel = await api.createSession(
        mode: 'single', memberIds: [a], novelId: 'other-novel');
    await db.customStatement(
        "UPDATE conversations SET memory_scope='legacy' WHERE id != ?", [sid]);
    final emb = LocalHashEmbedder();
    for (final entry in {
      compatible.id: 'COMPATIBLE',
      otherNovel.id: 'CROSS_NOVEL',
      sid: 'INDEPENDENT'
    }.entries) {
      await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: entry.value,
          sessionId: entry.key,
          characterId: Value(a),
          content: Value(entry.value),
          embedding: Value(jsonEncode(emb.embed('query')))));
    }
    final rows = await memory.retrieve(db, null, 'query', emb,
        characterId: a, excludeSessionId: legacy.id, retrieveThreshold: -1);
    expect(rows.map((r) => r.content), ['COMPATIBLE']);
    final copy = await TurnWorkingCopy.capture(db,
        sessionId: legacy.id, storyLineId: 'main', cards: {});
    expect((await copy.db.select(copy.db.memories).get()).map((r) => r.content),
        ['COMPATIBLE']);
    await copy.freeze();
    await copy.close();
  });

  test(
      'invalid restored binding or memory policy fails atomically and leaves current database unchanged',
      () async {
    final before = await api.exportAll();
    final invalid = jsonDecode(before) as Map<String, dynamic>;
    (invalid['conversations'] as List).first['member_revisions'] =
        jsonEncode({a: 'missing-revision'});
    await expectLater(
        api.importAll(jsonEncode(invalid)), throwsFormatException);
    expect(await api.exportAll(), before);
    (invalid['conversations'] as List).first['member_revisions'] =
        jsonEncode(await api.getSessionBindings(sid));
    (invalid['conversations'] as List).first['memory_scope'] =
        'shared_everywhere';
    await expectLater(
        api.importAll(jsonEncode(invalid)), throwsFormatException);
    expect(await api.exportAll(), before);
  });

  test(
      'new independent group bindings and original creation request persist across physical reopen',
      () async {
    final file = File('${temp.path}/new.db');
    var physical = AppDatabase.forTesting(NativeDatabase(file));
    var client = ApiClient.forDatabase(physical);
    final first = (await client.createCard({'name': 'First'}))['id'] as String;
    final second =
        (await client.createCard({'name': 'Second'}))['id'] as String;
    final source =
        await client.createSession(mode: 'single', memberIds: [first]);
    final snapshot = await client.groupSourceSnapshot(source.id);
    final invited = {
      second: (await client.listCardRevisions(second)).single.id
    };
    Future<({String sessionId, List<String> memberIds, bool reused})>
        create() => client.createGroupFromSingle(
            operationId: 'physical-group',
            sourceSessionId: source.id,
            sourceStoryLineId: snapshot.line,
            sourceRevisions: snapshot.revisions,
            sourceHistoryToken: snapshot.historyToken,
            invitedRevisions: invited,
            historyMode: GroupHistoryMode.newStory);
    final created = await create();
    final bindings = await client.getSessionBindings(created.sessionId);
    await physical.close();
    physical = AppDatabase.forTesting(NativeDatabase(file));
    client = ApiClient.forDatabase(physical);
    expect(await client.getSessionBindings(created.sessionId), bindings);
    expect(
        (await (physical.select(physical.conversations)
                  ..where((t) => t.id.equals(created.sessionId)))
                .getSingle())
            .memoryScope,
        'independent');
    expect((await create()).reused, isTrue);
    expect(await physical.select(physical.conversations).get(), hasLength(2));
    await physical.close();
  });

  test(
      'continuation reads selected non-main line while new group starts at main and source stays untouched',
      () async {
    await message('main-history', 'MAIN_NOT_SELECTED');
    final line = await api.createStoryLineInSession(sid, 'Selected branch');
    await api.switchStoryLineInSession(sid, line);
    await message('branch-history', 'BRANCH_SELECTED_PUBLIC', line: line);
    final before = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    final result =
        await group('branch-group', GroupHistoryMode.continueCurrent);
    final copied = await (db.select(db.messages)
          ..where((t) => t.sessionId.equals(result.sessionId)))
        .get();
    expect(copied.map((m) => m.content), ['BRANCH_SELECTED_PUBLIC']);
    expect(copied.single.storyLineId, 'main');
    expect((await api.getStoryLineState(result.sessionId)).currentId, 'main');
    expect(
        await (db.select(db.conversations)..where((t) => t.id.equals(sid)))
            .getSingle(),
        before);
  });

  test(
      'new sessions reject missing members and single chat cannot be expanded in place',
      () async {
    await expectLater(api.createSession(mode: 'single', memberIds: ['absent']),
        throwsStateError);
    await expectLater(api.updateSessionMembers(sid, [a, b]), throwsStateError);
    expect(await api.getSessionMembers(sid), [a]);
    expect(await db.select(db.conversations).get(), hasLength(1));
  });

  test('working copy rejects mutation of immutable bound revisions', () async {
    final copy = await TurnWorkingCopy.capture(db,
        sessionId: sid, storyLineId: 'main', cards: {});
    await copy.db.customStatement(
        'UPDATE card_revisions SET data=?', ['{"name":"TAMPERED"}']);
    await expectLater(
        copy.freeze(), throwsA(isA<TurnWorkingCopyScopeException>()));
    await copy.close();
    expect((await boundCard(db, sid, a))['name'], 'A');
  });

  test(
      'independent backup missing fixed bindings cannot silently follow the latest global card',
      () async {
    final before = await api.exportAll();
    final malformed = jsonDecode(before) as Map<String, dynamic>;
    (malformed['conversations'] as List).first['member_revisions'] = null;
    await expectLater(
        api.importAll(jsonEncode(malformed)), throwsFormatException);
    expect(await api.exportAll(), before);
  });

  for (final invalid in [
    'null',
    '{}',
    'partial',
    'wrong-card',
    'empty-value',
    'number-value',
    'list-value',
    'list-root',
    'bad-json',
    'storage-map'
  ]) {
    for (final portable in [false, true]) {
      test('reject corrupt binding $invalid atomically portable=$portable',
          () async {
        final created = await group('corrupt-group', GroupHistoryMode.newStory);
        final before = await api.exportAll();
        final package =
            jsonDecode(portable ? await api.exportPortableBackup() : before)
                as Map<String, dynamic>;
        final snapshot = portable ? package['snapshot'] as Map : package;
        final row = (snapshot['conversations'] as List)
            .firstWhere((r) => r['id'] == created.sessionId);
        row['member_revisions'] = switch (invalid) {
          'null' => null,
          '{}' => '{}',
          'partial' => jsonEncode({a: await revision(a)}),
          'wrong-card' =>
            jsonEncode({a: await revision(b), b: await revision(b)}),
          'empty-value' => jsonEncode({a: '', b: await revision(b)}),
          'number-value' => jsonEncode({a: 1, b: await revision(b)}),
          'list-value' => jsonEncode({a: [], b: await revision(b)}),
          'list-root' => '[]',
          'bad-json' => '{bad',
          _ => {a: await revision(a), b: await revision(b)},
        };
        await expectLater(
            portable
                ? api.importPortableBackup(jsonEncode(package),
                    operationId: 'corrupt')
                : api.importAll(jsonEncode(package)),
            throwsFormatException);
        expect(await api.exportAll(), before);
      });
    }
  }

  for (final gate in [false, true]) {
    for (final raw in [null, '{}', '{"wrong":"wrong"}']) {
      test(
          'runtime corruption fails closed before generation gate=$gate raw=$raw',
          () async {
        final metadata = await ApiChatGateway(api).loadMetadata(sid, []);
        final before = await db.select(db.messages).get();
        await api.updateCard(a, {'description': 'UNCONFIRMED_GLOBAL'});
        await db.customStatement(
            'UPDATE conversations SET member_revisions=? WHERE id=?',
            [raw, sid]);
        await expectLater(boundCard(db, sid, a), throwsA(anything));
        final tool = await ReadCardTool()
            .execute({'card_id': a}, ToolContext(db: db, sessionId: sid));
        expect(tool.isError, isTrue);
        expect(tool.content, isNot(contains('UNCONFIRMED_GLOBAL')));
        await expectLater(api.getAuthorDeskContext(sid), throwsA(anything));
        if (gate) {
          await expectLater(
              handleUser(db,
                  sessionId: sid,
                  content: 'OLD_REQUEST',
                  cards: metadata.cards,
                  turnCoordinator: TurnCoordinator(
                      repository: TurnRepository(db), ownerId: 'corrupt')),
              throwsA(anything));
        } else {
          await expectLater(
              handleUser(db,
                  sessionId: sid,
                  content: 'OLD_REQUEST',
                  cards: metadata.cards),
              throwsA(anything));
        }
        expect(await db.select(db.messages).get(), before);
      });
    }
  }

  test(
      'author context, notes and library proposal use fixed session semantics after edit and deletion',
      () async {
    await api.updateCard(a, {'private': 'ORIGINAL_PRIVATE_NEEDLE_LONG_ENOUGH'});
    final initial = (await api.getSessionBindings(sid))[a]!;
    await api.upgradeSessionCard(sid, a,
        expectedRevisionId: initial, targetRevisionId: await revision(a));
    final pinned = await api.getSessionBindings(sid);
    await api.updateCard(a, {
      'description': 'UNCONFIRMED_GLOBAL',
      'private': 'UNCONFIRMED_PRIVATE_NEEDLE'
    });
    expect((await api.getAuthorDeskContext(sid))['cards'].single['description'],
        'ORIGINAL_A');
    expect(
        await api.saveAuthorNotes(sid, 'ORIGINAL_PRIVATE_NEEDLE_LONG_ENOUGH'),
        isNotEmpty);
    final result = await api.applyAuthorEdit(
        sid,
        AuthorEdit(
            kind: 'character_public',
            charId: a,
            field: 'description',
            value: 'LIBRARY_PROPOSAL'));
    expect(result['summary'], contains('当前会话仍使用原修订'));
    expect((await api.getCard(a))['description'], 'LIBRARY_PROPOSAL');
    expect(await api.getSessionBindings(sid), pinned);
    expect((await api.getAuthorDeskContext(sid))['cards'].single['description'],
        'ORIGINAL_A');
    await api.deleteCard(a);
    expect((await api.getAuthorDeskContext(sid))['cards'].single['description'],
        'ORIGINAL_A');
  });

  test(
      'copied historical identity survives library deletion, backup, and cannot be overwritten by invitation',
      () async {
    await message('old-a', 'PUBLIC_A');
    final oldRevision = (await api.getSessionBindings(sid))[a]!;
    await api.updateSessionMembers(sid, [b]);
    await api.updateCard(a, {'name': 'NEW_GLOBAL_A'});
    final c = (await api.createCard({'name': 'C'}))['id'] as String;
    final copied = await group(
        'history-identity', GroupHistoryMode.continueCurrent,
        invited: {c: await revision(c)});
    expect(
        (await ApiChatGateway(api).loadMetadata(copied.sessionId, [])).names[a],
        'A');
    expect(
        (await ApiChatGateway(api).loadMetadata(copied.sessionId, []))
            .cards
            .containsKey(a),
        isFalse);
    await expectLater(
        group('conflict-invite', GroupHistoryMode.continueCurrent,
            invited: {a: await revision(a)}),
        throwsStateError);
    final accepted = await group('old-invite', GroupHistoryMode.continueCurrent,
        invited: {a: oldRevision});
    expect((await api.getSessionBindings(accepted.sessionId))[a], oldRevision);
    final fresh = await group('new-invite', GroupHistoryMode.newStory,
        invited: {a: await revision(a)});
    expect(
        (await api.getSessionBindings(fresh.sessionId))[a], await revision(a));
    await api.deleteCard(a);
    await api.importAll(await api.exportAll());
    expect(
        (await ApiChatGateway(api).loadMetadata(copied.sessionId, [])).names[a],
        'A');
  });

  test(
      'source historical binding changes are part of preview and durable original request identity',
      () async {
    await message('historical-a', 'PUBLIC');
    final original = (await api.getSessionBindings(sid))[a]!;
    await api.updateSessionMembers(sid, [b]);
    final snapshot = await api.groupSourceSnapshot(sid);
    final c = (await api.createCard({'name': 'C'}))['id'] as String;
    final invited = {c: await revision(c)};
    Future<dynamic> create(String operation, dynamic frozen) =>
        api.createGroupFromSingle(
            operationId: operation,
            sourceSessionId: sid,
            sourceStoryLineId: frozen.line,
            sourceRevisions: frozen.revisions,
            sourceHistoryToken: frozen.historyToken,
            invitedRevisions: invited,
            historyMode: GroupHistoryMode.continueCurrent);
    await create('persisted-history', snapshot);
    await api.updateCard(a, {'name': 'Changed historical identity'});
    await api.updateSessionMembers(sid, [a]);
    await api.upgradeSessionCard(sid, a,
        expectedRevisionId: original, targetRevisionId: await revision(a));
    await api.updateSessionMembers(sid, [b]);
    final changed = await api.groupSourceSnapshot(sid);
    await expectLater(create('persisted-history', changed), throwsStateError);
    await expectLater(create('stale-history', snapshot), throwsStateError);
    final fresh = await group('fresh-no-history', GroupHistoryMode.newStory,
        invited: invited);
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(fresh.sessionId)))
        .getSingle();
    expect(decodeBindings(row.memberRevisions).containsKey(a), isFalse);
  });

  test(
      'missing real historical revision is never synthesized from the current global library',
      () async {
    await message('departed-a', 'PUBLIC');
    await api.updateSessionMembers(sid, [b]);
    final current = await api.getSessionBindings(sid);
    await db.customStatement(
        'UPDATE conversations SET member_revisions=? WHERE id=?',
        [jsonEncode(current), sid]);
    final c = (await api.createCard({'name': 'C'}))['id'] as String;
    await expectLater(
        group('unknown-history', GroupHistoryMode.continueCurrent,
            invited: {c: await revision(c)}),
        throwsStateError);
    expect(await db.select(db.conversations).get(), hasLength(1));
  });

  test(
      'group source with wrong-card revision fails closed even when public history is empty',
      () async {
    final snapshot = await api.groupSourceSnapshot(sid);
    final invalid = {a: await revision(b)};
    await db.customStatement(
        'UPDATE conversations SET member_revisions=? WHERE id=?',
        [jsonEncode(invalid), sid]);
    await expectLater(api.groupSourceSnapshot(sid), throwsStateError);
    await expectLater(api.listGameSessions(), throwsStateError);
    await expectLater(
        api.createGroupFromSingle(
            operationId: 'invalid-source',
            sourceSessionId: sid,
            sourceStoryLineId: snapshot.line,
            sourceRevisions: invalid,
            sourceHistoryToken: snapshot.historyToken,
            invitedRevisions: {b: await revision(b)},
            historyMode: GroupHistoryMode.newStory),
        throwsStateError);
    expect(await db.select(db.conversations).get(), hasLength(1));
  });

  for (final shape in ['null', 'empty', 'partial', 'wrong-card']) {
    for (final portable in [false, true]) {
      test(
          'independent export rejects $shape bindings without changing source portable=$portable',
          () async {
        final groupId =
            (await group('export-group', GroupHistoryMode.newStory)).sessionId;
        final beforeBindings = await api.getSessionBindings(groupId);
        final raw = switch (shape) {
          'null' => null,
          'empty' => '{}',
          'partial' => jsonEncode({a: beforeBindings[a]}),
          _ => jsonEncode({a: beforeBindings[b], b: beforeBindings[b]}),
        };
        await db.customStatement(
            'UPDATE conversations SET member_revisions=? WHERE id=?',
            [raw, groupId]);
        await api.updateCard(a, {'description': 'UNCONFIRMED_GLOBAL_EXPORT'});
        final before = await (db.select(db.conversations)
              ..where((t) => t.id.equals(groupId)))
            .getSingle();
        final cards = await db.select(db.characterCards).get();
        final revisions = await db.select(db.cardRevisions).get();
        await expectLater(
            portable ? api.exportPortableBackup() : api.exportAll(),
            throwsFormatException);
        expect(
            await (db.select(db.conversations)
                  ..where((t) => t.id.equals(groupId)))
                .getSingle(),
            before);
        expect(await db.select(db.characterCards).get(), cards);
        expect(await db.select(db.cardRevisions).get(), revisions);
      });
    }
  }

  for (final portable in [false, true]) {
    test(
        'true unbound legacy export projects initial binding without source writes and round trips portable=$portable',
        () async {
      await db.customStatement(
          "UPDATE conversations SET member_revisions=NULL, memory_scope='legacy' WHERE id=?",
          [sid]);
      await api.updateCard(a, {'description': 'LEGACY_INITIAL_AT_EXPORT'});
      final before = await (db.select(db.conversations)
            ..where((t) => t.id.equals(sid)))
          .getSingle();
      final backup =
          portable ? await api.exportPortableBackup() : await api.exportAll();
      expect(
          await (db.select(db.conversations)..where((t) => t.id.equals(sid)))
              .getSingle(),
          before);
      final restore = AppDatabase.forValidation();
      addTearDown(restore.close);
      final client = ApiClient.forDatabase(restore,
          cardArtStore: CardArtStore('${temp.path}/legacy-restore'));
      if (portable) {
        await client.importPortableBackup(backup, operationId: 'legacy-export');
      } else {
        await client.importAll(backup);
      }
      final restored = await (restore.select(restore.conversations)
            ..where((t) => t.id.equals(sid)))
          .getSingle();
      expect(restored.memoryScope, 'legacy');
      expect((await client.getSessionBindings(sid))[a], await revision(a));
      expect((await boundCard(restore, sid, a))['description'],
          'LEGACY_INITIAL_AT_EXPORT');
    });
  }
}
