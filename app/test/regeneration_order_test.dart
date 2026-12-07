import 'package:drift/drift.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';

import 'support/turn_live_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late AppDatabase db;
  late ApiClient api;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
      final key = (call.arguments as Map?)?['key'];
      return key == 'default_model' ? 'mock:regeneration-order' : null;
    });
    await Engine.initForTesting();
    db = Engine.instance.db;
    api = ApiClient();
    await seedTurnLiveFixture(db);
    // A scoped scan may follow this index rather than rowid. Working-copy
    // capture must explicitly preserve insertion order, independent of plans.
    await db.customStatement('CREATE INDEX regeneration_order_scope '
        'ON messages(session_id, story_line_id, id DESC)');
  });

  tearDown(() {
    Engine.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
  });

  Future<void> seedMessages() async {
    final at = DateTime.utc(2026, 1, 1);
    Future<void> insert(String id,
        {int seconds = 0,
        String session = 's1',
        String line = 'main',
        int? version,
        bool selected = true}) async {
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: id,
          sessionId: session,
          role: version == null ? 'user' : 'assistant',
          characterId:
              version == null ? const Value.absent() : const Value('c1'),
          content: Value(id),
          groupId: version == null
              ? const Value.absent()
              : const Value('existing-group'),
          version: Value(version ?? 0),
          isSelected: Value(selected),
          storyLineId: Value(line),
          createdAt: Value(at.add(Duration(seconds: seconds)))));
    }

    // Time takes precedence over rowid; ties take precedence over lexical ID.
    await insert('later-inserted-first', seconds: 2);
    await insert('j-old-version', version: 0, selected: false);
    await insert('z-user-before');
    await insert('m-target', version: 1);
    await insert('a-user-after');
    await insert('z-other-session', session: 's2');
    await insert('z-other-line', line: 'alt');
    await insert('earlier-inserted-last', seconds: -2);
  }

  for (final gate in [false, true]) {
    for (final roundTrip in [false, true]) {
      test('regeneration follows display order gate=$gate backup=$roundTrip',
          () async {
        await seedMessages();
        if (roundTrip) await api.importAll(await api.exportAll());
        expect((await api.getMessages('s1')).map((m) => m.messageId), [
          'earlier-inserted-last',
          'z-user-before',
          'm-target',
          'a-user-after',
          'later-inserted-first',
        ]);
        final isolated = (await db.select(db.messages).get())
            .where((m) => m.sessionId != 's1' || m.storyLineId != 'main')
            .toList();
        final gateway = ApiChatGateway(api);
        final meta = await gateway.loadMetadata('s1', ['c1', 'c2']);
        final result = await gateway.generate(
            ChatTurnRequest(
                sessionId: 's1',
                storyLineId: 'main',
                content: '',
                cards: meta.cards,
                memberRevisions: meta.memberRevisions,
                coordinator: gate,
                skipUserSave: true,
                speakerOverride: 'c1',
                replyToMessageId: 'm-target'),
            ChatCancellation(),
            (_) {});
        expect(result.outcome, ChatTurnOutcome.committed);
        final rows = await db.select(db.messages).get();
        final ids = rows.map((m) => m.id).toSet();
        expect(ids, containsAll(['earlier-inserted-last', 'z-user-before']));
        expect(ids, isNot(contains('a-user-after')));
        expect(ids, isNot(contains('later-inserted-first')));
        expect(rows.where((m) => isolated.any((old) => old.id == m.id)),
            unorderedEquals(isolated));

        final versions = await api.getMessageVersions('s1', 'existing-group');
        expect(versions, hasLength(3));
        expect(versions.take(2).map((m) => m.messageId),
            ['j-old-version', 'm-target']);
        final replacement = versions.last.messageId!;
        final main = rows.where((m) =>
            m.sessionId == 's1' &&
            m.storyLineId == 'main' &&
            m.groupId == 'existing-group');
        expect(main.map((m) => m.version), unorderedEquals([0, 1, 2]));
        expect(main.where((m) => m.isSelected).single.id, replacement);
        for (final version in versions) {
          await api.selectMessageVersion(
              's1', 'existing-group', version.messageId!);
          expect((await api.getMessages('s1')).map((m) => m.messageId), [
            'earlier-inserted-last',
            if (version.messageId == 'j-old-version') version.messageId,
            'z-user-before',
            if (version.messageId != 'j-old-version') version.messageId,
          ]);
        }
      });
    }
  }
}
