import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;

void main() {
  late AppDatabase db;
  late ApiClient api;
  late ApiChatGateway gateway;
  late String line;

  Future<void> insertMessage(
    String id, {
    required String storyLineId,
    String sessionId = 's',
    String content = 'original',
    String? groupId,
    int version = 0,
    bool selected = true,
    String? variant,
    String? provenance,
  }) async {
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: id,
          sessionId: sessionId,
          storyLineId: Value(storyLineId),
          role: 'assistant',
          content: Value(content),
          groupId: Value(groupId),
          version: Value(version),
          isSelected: Value(selected),
          variant: Value(variant),
          provenance: Value(provenance),
        ));
  }

  setUp(() async {
    db = AppDatabase.forValidation();
    addTearDown(db.close);
    api = ApiClient.forDatabase(db);
    gateway = ApiChatGateway(api);
    await db
        .into(db.conversations)
        .insert(ConversationsCompanion.insert(id: 's'));
    line = await api.createStoryLineInSession('s', 'Alt');
    await insertMessage('selected',
        storyLineId: line,
        groupId: 'g',
        version: 1,
        provenance: '{"model":"mock:fixture"}');
  });

  Future<Message> message(String id) =>
      (db.select(db.messages)..where((t) => t.id.equals(id))).getSingle();

  Future<({int revision, String digest})> identity(
    String sessionId,
    String storyLineId,
  ) async =>
      (
        revision: await readHistoryRevision(db, sessionId, storyLineId),
        digest: effectiveHistoryDigest(
          await readEffectiveHistory(db, sessionId, storyLineId),
        ),
      );

  final scopeError = isA<StateError>()
      .having((error) => error.message, 'message', '消息已变化，请刷新对话');

  test('Gateway edit advances the selected message history exactly once',
      () async {
    final before = await identity('s', line);
    final mainBefore = await identity('s', 'main');

    await gateway.edit('s', line, 'selected', 'changed');

    final after = await identity('s', line);
    expect((await message('selected')).content, 'changed');
    expect(after.digest, isNot(before.digest));
    expect(after.revision, before.revision + 1);
    expect(await identity('s', 'main'), mainBefore);
  });

  test('Gateway edit back restores the digest with a new history identity',
      () async {
    final before = await identity('s', line);
    await gateway.edit('s', line, 'selected', 'changed');
    final changed = await identity('s', line);

    await gateway.edit('s', line, 'selected', 'original');

    final restored = await identity('s', line);
    expect((await message('selected')).content, 'original');
    expect(restored.digest, before.digest);
    expect(restored, isNot(before));
    expect(restored.revision, changed.revision + 1);
  });

  test('same content, unselected versions, variants and metadata keep identity',
      () async {
    await insertMessage('unselected',
        storyLineId: line, groupId: 'g', selected: false);
    await insertMessage('variant', storyLineId: line, variant: 'monologue');
    final before = await identity('s', line);

    await gateway.edit('s', line, 'selected', 'original');
    expect((await message('selected')).content, 'original');
    expect(await identity('s', line), before);

    await gateway.edit('s', line, 'unselected', 'changed version');
    expect((await message('unselected')).content, 'changed version');
    expect(await identity('s', line), before);

    await gateway.edit('s', line, 'variant', 'changed variant');
    expect((await message('variant')).content, 'changed variant');
    expect(await identity('s', line), before);

    await api.renameStoryLineInSession('s', line, 'Renamed');
    expect((await api.getStoryLineState('s')).lines.last.name, 'Renamed');
    expect(await identity('s', line), before);
  });

  test('Gateway rejects wrong session, wrong line and missing target',
      () async {
    await db
        .into(db.conversations)
        .insert(ConversationsCompanion.insert(id: 'other'));
    final before = await identity('s', line);
    final mainBefore = await identity('s', 'main');
    final otherBefore = await identity('other', 'main');

    await expectLater(gateway.edit('other', line, 'selected', 'wrong session'),
        throwsA(scopeError));
    await expectLater(gateway.edit('s', 'main', 'selected', 'wrong line'),
        throwsA(scopeError));
    await expectLater(
        gateway.edit('s', line, 'missing', 'wrong id'), throwsA(scopeError));

    expect((await message('selected')).content, 'original');
    expect(await identity('s', line), before);
    expect(await identity('s', 'main'), mainBefore);
    expect(await identity('other', 'main'), otherBefore);
    expect(await identity('other', line),
        (revision: 0, digest: otherBefore.digest));
  });

  test('compatibility API uses the target line and ignores absent targets',
      () async {
    final before = await identity('s', line);
    final mainBefore = await identity('s', 'main');

    await api.editMessage('s', 'selected', 'compatibility edit');
    final after = await identity('s', line);
    expect((await message('selected')).content, 'compatibility edit');
    expect(after.digest, isNot(before.digest));
    expect(after.revision, before.revision + 1);
    expect(await identity('s', 'main'), mainBefore);

    await api.editMessage('s', 'missing', 'unused');
    await api.editMessage('other', 'selected', 'wrong session');
    expect((await message('selected')).content, 'compatibility edit');
    expect(await identity('s', line), after);
    expect(await identity('s', 'main'), mainBefore);
  });

  for (final keepPublicArchive in [false, true]) {
    test(
        'deleting the current line closes ordinary chat access '
        '(public archive: $keepPublicArchive)', () async {
      final sibling = await api.createStoryLineInSession('s', 'Sibling');
      await insertMessage('main-message', storyLineId: 'main');
      await insertMessage('sibling-message', storyLineId: sibling);
      await insertMessage('unselected',
          storyLineId: line, groupId: 'g', selected: false);
      if (keepPublicArchive) {
        await db.into(db.memories).insert(MemoriesCompanion.insert(
              id: 'retained-public',
              sessionId: 's',
              storyLineId: Value(line),
              visibility: const Value('public'),
            ));
      }
      await api.switchStoryLineInSession('s', line);
      final activeHistory = await gateway.loadHistory('s', line);
      expect(activeHistory.messages.single.messageId, 'selected');
      expect(activeHistory.groups['g'], (count: 2, index: 1));
      expect(
          (await gateway.trace('s', line, 'selected'))?.model, 'mock:fixture');

      await api.deleteStoryLineInSession('s', line);
      final story = await api.getStoryLineState('s');
      expect(story.currentId, 'main');
      expect(story.lines.map((item) => item.id), ['main', sibling]);
      expect(story.retiredLineIds, keepPublicArchive ? {line} : isEmpty);
      final selectedBefore = await message('selected');
      final unselectedBefore = await message('unselected');
      final revisionsBefore = {
        for (final id in ['main', line, sibling])
          id: await readHistoryRevisions(db, 's', id),
      };

      final retiredHistory = await gateway.loadHistory('s', line);
      expect(retiredHistory.messages, isEmpty);
      expect(retiredHistory.groups, isEmpty);
      expect(await api.getMessages('s', storyLineId: line), isEmpty);
      expect(
          await api.getMessageVersions('s', 'g', storyLineId: line), isEmpty);
      expect(await api.getGroupInfo('s', 'g', storyLineId: line), isNull);
      expect(await api.getGroupInfos('s', ['g'], storyLineId: line), isEmpty);
      expect(await api.getTrace('s', 'selected'), isNull);
      await expectLater(
          gateway.trace('s', line, 'selected'), throwsA(scopeError));
      await expectLater(
          gateway.edit('s', line, 'selected', 'new body'), throwsA(scopeError));
      await expectLater(
          gateway.delete('s', line, 'selected'), throwsA(scopeError));
      await expectLater(
          gateway.switchVersion('s', line, 'g', 0), throwsA(isA<StateError>()));
      await expectLater(
          api.selectMessageVersion('s', 'g', 'unselected', storyLineId: line),
          throwsException);
      await expectLater(
          api.regenerateMessage('s', 'selected', storyLineId: line),
          throwsException);
      await api.editMessage('s', 'selected', 'compatibility edit');
      await api.deleteMessage('s', 'selected');

      expect(await message('selected'), selectedBefore);
      expect(await message('unselected'), unselectedBefore);
      for (final entry in revisionsBefore.entries) {
        expect(await readHistoryRevisions(db, 's', entry.key), entry.value);
      }
      expect((await gateway.loadHistory('s', 'main')).messages.single.messageId,
          'main-message');
      expect(
          (await gateway.loadHistory('s', sibling)).messages.single.messageId,
          'sibling-message');
      await gateway.edit('s', sibling, 'sibling-message', 'updated sibling');
      expect((await message('sibling-message')).content, 'updated sibling');
    });
  }

  test('Gateway rejects a write that affects zero message rows', () async {
    final before = await identity('s', line);
    await db.customStatement('''
      CREATE TEMP TRIGGER ignore_message_edit BEFORE UPDATE OF content ON messages
      BEGIN
        SELECT RAISE(IGNORE);
      END
    ''');

    await expectLater(
        gateway.edit('s', line, 'selected', 'ignored'), throwsA(scopeError));

    expect((await message('selected')).content, 'original');
    expect(await identity('s', line), before);
  });

  test('Gateway rolls back the body when the revision update fails', () async {
    final before = await identity('s', line);
    await db.customStatement('''
      CREATE TEMP TRIGGER fail_revision BEFORE UPDATE ON turn_story_revisions
      BEGIN
        SELECT RAISE(ABORT, 'injected revision failure');
      END
    ''');

    await expectLater(
        gateway.edit('s', line, 'selected', 'changed'),
        throwsA(isA<SqliteException>().having(
          (error) => error.message,
          'message',
          contains('injected revision failure'),
        )));

    expect((await message('selected')).content, 'original');
    expect(await identity('s', line), before);
  });
}
