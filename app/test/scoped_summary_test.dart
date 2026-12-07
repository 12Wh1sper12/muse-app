import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/story_line.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/scoped_summary.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });
  tearDown(() async => db.close());

  Future<void> session(
    String id, {
    List<String> lines = const [defaultStoryLineId],
    List<String> members = const ['c1'],
  }) async {
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: id,
          memberIds: Value(jsonEncode(members)),
          memberRevisions: Value(jsonEncode({
            for (final member in members) member: '$member-rev',
          })),
          storyLines: Value(encodeStoryLineState(StoryLineState(
            currentId: defaultStoryLineId,
            lines: [
              for (final line in lines)
                StoryLine(id: line, name: line, createdAt: '2026-01-01'),
            ],
          ))),
        ));
  }

  Future<void> owner(String id, {String line = defaultStoryLineId}) async {
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
        id: id, name: id, data: const Value('{}')));
    await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
        id: '$id-rev', cardId: id, data: '{}', sourceStatus: 'created'));
    final now = DateTime.utc(2026);
    await db.into(db.characterAgentBindings).insert(
        CharacterAgentBindingsCompanion.insert(
            sessionId: 's',
            storyLineId: line,
            characterId: id,
            cardRevisionId: '$id-rev',
            modelId: 'mock:actor',
            createdAt: now,
            updatedAt: now));
  }

  Future<void> message(
    String sessionId,
    String id,
    String content, {
    String line = defaultStoryLineId,
    String? groupId,
    bool selected = true,
  }) async {
    await withEffectiveHistoryMutation(db, sessionId, line, () async {
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: id,
            sessionId: sessionId,
            storyLineId: Value(line),
            role: 'user',
            content: Value(content),
            groupId: Value(groupId),
            isSelected: Value(selected),
            createdAt: Value(DateTime.utc(2026)),
          ));
    });
  }

  Future<void> messages(String sessionId, int start, int count,
      {String line = defaultStoryLineId,
      String prefix = 'm',
      String? idPrefix}) async {
    for (var i = start; i < start + count; i++) {
      await message(sessionId, '${idPrefix ?? prefix}$i', '$prefix$i-content',
          line: line);
    }
  }

  String canonical(String previous, List<Map<String, dynamic>> messages) => [
        if (previous.isNotEmpty) ...previous.split('|'),
        for (final message in messages) message['content'].toString(),
      ].join('|');

  Future<ScopedSummaryRefreshResult> refresh(ScopedSummaryKey key,
          {int messageTrigger = 12, int tokenTrigger = 3000}) async =>
      refreshScopedSummary(db, key,
          messageTrigger: messageTrigger,
          tokenTrigger: tokenTrigger,
          generate: (previous, messages) async =>
              canonical(previous, messages));

  Future<ConversationPublicSummary?> publicRow(
          [String sessionId = 's', String line = defaultStoryLineId]) =>
      (db.select(db.conversationPublicSummaries)
            ..where((t) =>
                t.sessionId.equals(sessionId) & t.storyLineId.equals(line)))
          .getSingleOrNull();

  test('C4 triggers are 12 new messages or approximately 3000 tokens',
      () async {
    expect(scopedSummaryMessageTrigger, 12);
    expect(scopedSummaryTokenTrigger, 3000);
    await session('s');
    await messages('s', 1, 11);
    final below = await refreshScopedSummary(
        db, const ScopedSummaryKey.public('s', 'main'),
        generate: (previous, messages) async => canonical(previous, messages));
    expect(below.status, ScopedSummaryRefreshStatus.belowThreshold);
    expect(await publicRow(), isNull);

    await message('s', 'm12', 'm12-content');
    final full = await refresh(const ScopedSummaryKey.public('s', 'main'));
    expect(full.status, ScopedSummaryRefreshStatus.rebuilt);
    expect((await publicRow())!.summary.split('|'), hasLength(12));

    await message('s', 'long', List.filled(3000, '字').join());
    final byTokens = await refresh(const ScopedSummaryKey.public('s', 'main'),
        messageTrigger: 100);
    expect(byTokens.status, ScopedSummaryRefreshStatus.extended);
    expect((await publicRow())!.summary.split('|'), hasLength(13));
  });

  test('proven prefix remains readable until incremental refresh is due',
      () async {
    await session('s');
    const key = ScopedSummaryKey.public('s', 'main');
    await messages('s', 1, 12);
    final initial = await refresh(key);
    final old = (await publicRow())!;
    Future<ScopedSummaryRefreshResult> withoutGeneration() =>
        refreshScopedSummary(db, key,
            generate: (_, __) async => fail('unexpected summary generation'));

    expect((await withoutGeneration()).status,
        ScopedSummaryRefreshStatus.unchanged);
    await messages('s', 13, 11);
    final below = await withoutGeneration();
    expect(below.status, ScopedSummaryRefreshStatus.belowThreshold);
    expect(below.summary, old.summary);
    expect(below.sourceRevision, old.effectiveHistoryRevision);
    expect(below.sourceDigest, old.effectiveHistoryDigest);
    expect(below.input!.cursorMessageId, old.summaryCursorMessageId);
    expect(below.input!.cursorRowid, old.summaryCursorRowid);
    expect(below.observedHistory!.revision, 23);
    expect(below.observedHistory!.digest, isNot(below.sourceDigest));
    expect(await readScopedSummaryForInjection(db, key), initial.summary);
    expect(await publicRow(), old);

    await message('s', 'm24', 'm24-content');
    final full = await refreshScopedSummary(db, key,
        generate: (previous, messages) async {
      expect(previous, old.summary);
      expect(messages.map((event) => event['content']),
          List.generate(12, (index) => 'm${index + 13}-content'));
      return canonical(previous, messages);
    });
    expect(full.status, ScopedSummaryRefreshStatus.extended);
    final row = (await publicRow())!;
    final history = await readEffectiveHistory(db, 's', 'main');
    expect(row.summaryRevision, old.summaryRevision + 1);
    expect(row.effectiveHistoryRevision, 24);
    expect(row.effectiveHistoryDigest, effectiveHistoryDigest(history));
    expect(row.summaryPrefixDigest, row.effectiveHistoryDigest);
    expect(row.summaryCursorMessageId, history.last.id);
    expect(full.sourceRevision, row.effectiveHistoryRevision);
    expect(full.sourceDigest, row.effectiveHistoryDigest);
    expect(full.input!.cursorMessageId, row.summaryCursorMessageId);
    expect(full.input!.cursorRowid, row.summaryCursorRowid);
    expect(await readScopedSummaryForInjection(db, key), full.summary);
  });

  test('blank text with valid cursor metadata covers no messages', () async {
    await session('s');
    const key = ScopedSummaryKey.public('s', 'main');
    await messages('s', 1, 12);
    await refresh(key);
    await db.update(db.conversationPublicSummaries).write(
        const ConversationPublicSummariesCompanion(summary: Value('  ')));
    expect(await readScopedSummaryInput(db, key), isNull);
    final result = await refreshScopedSummary(db, key,
        generate: (previous, history) async {
      expect(previous, isEmpty);
      expect(history.map((row) => row['content']),
          List.generate(12, (i) => 'm${i + 1}-content'));
      return 'full-text';
    });
    expect(result.status, ScopedSummaryRefreshStatus.rebuilt);
    expect(await readScopedSummaryForInjection(db, key), 'full-text');
  });

  for (final conflict in [false, true]) {
    test(
        'refresh ${conflict ? 'conflict' : 'empty output'} returns only a proven pair',
        () async {
      await session('s');
      const key = ScopedSummaryKey.public('s', 'main');
      await messages('s', 1, 12);
      final old = await refresh(key);
      await messages('s', 13, 12);
      final result =
          await refreshScopedSummary(db, key, generate: (_, __) async {
        if (conflict) await message('s', 'concurrent', 'concurrent');
        return conflict ? 'stale generated text' : '  ';
      });
      expect(
          result.status,
          conflict
              ? ScopedSummaryRefreshStatus.conflict
              : ScopedSummaryRefreshStatus.unchanged);
      expect(result.summary, old.summary);
      expect(result.sourceRevision, old.sourceRevision);
      expect(result.sourceDigest, old.sourceDigest);
      expect(result.observedHistory!.revision, conflict ? 25 : 24);
      expect(await readScopedSummaryForInjection(db, key), old.summary);
    });
  }

  test('conflict does not return text invalidated during generation', () async {
    await session('s');
    const key = ScopedSummaryKey.public('s', 'main');
    await messages('s', 1, 12);
    await refresh(key);
    await messages('s', 13, 12);
    final result = await refreshScopedSummary(db, key, generate: (_, __) async {
      await withEffectiveHistoryMutation(db, 's', 'main', () async {
        await (db.update(db.messages)..where((t) => t.id.equals('m1')))
            .write(const MessagesCompanion(content: Value('changed')));
      });
      return 'stale output';
    });
    expect(result.status, ScopedSummaryRefreshStatus.conflict);
    expect(result.summary, isEmpty);
    expect(result.sourceDigest, isNull);
    expect(await readScopedSummaryInput(db, key), isNull);
  });

  test('empty output rechecks the old prefix physical cursor', () async {
    await session('s');
    const key = ScopedSummaryKey.public('s', 'main');
    await messages('s', 1, 12);
    await refresh(key);
    await message('s', 'suffix', 'suffix');
    // Leave a gap after m12 so its rowid can change without changing event order.
    await db
        .customStatement("UPDATE messages SET rowid = 99 WHERE id = 'suffix'");
    final result = await refreshScopedSummary(db, key, messageTrigger: 1,
        generate: (_, __) async {
      await db
          .customStatement("UPDATE messages SET rowid = 50 WHERE id = 'm12'");
      return '';
    });
    expect(result.status, ScopedSummaryRefreshStatus.unchanged);
    expect(result.input, isNull);
    expect(await readScopedSummaryInput(db, key), isNull);
  });

  for (final defect in [
    'missing revision',
    'foreign revision',
    'different fixed revision',
    'unqualified model',
    'outside novel'
  ]) {
    test('private summary refuses $defect', () async {
      await session('s');
      await owner('c1');
      await messages('s', 1, 12);
      const key = ScopedSummaryKey.private('s', 'main', 'c1');
      await refresh(key);
      final binding = db.update(db.characterAgentBindings);
      switch (defect) {
        case 'missing revision':
          await binding.write(const CharacterAgentBindingsCompanion(
              cardRevisionId: Value('unknown')));
        case 'foreign revision':
          await owner('c2');
          await (binding..where((t) => t.characterId.equals('c1'))).write(
              const CharacterAgentBindingsCompanion(
                  cardRevisionId: Value('c2-rev')));
        case 'different fixed revision':
          await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
              id: 'next', cardId: 'c1', data: '{}', sourceStatus: 'created'));
          await db.update(db.conversations).write(const ConversationsCompanion(
              memberRevisions: Value('{"c1":"next"}')));
        case 'unqualified model':
          await binding.write(
              const CharacterAgentBindingsCompanion(modelId: Value('actor')));
        case 'outside novel':
          await db.update(db.characterCards).write(
              const CharacterCardsCompanion(novelId: Value('other-novel')));
      }
      expect(await readScopedSummaryInput(db, key), isNull);
      await expectLater(
          refresh(key), throwsA(isA<ScopedSummaryScopeException>()));
    });
  }

  for (final change in ['model binding', 'effective card revision']) {
    test('private refresh refuses a changed $change during generation',
        () async {
      await session('s');
      await owner('c1');
      await messages('s', 1, 12);
      const key = ScopedSummaryKey.private('s', 'main', 'c1');
      final result =
          await refreshScopedSummary(db, key, generate: (_, __) async {
        if (change == 'model binding') {
          await db.update(db.characterAgentBindings).write(
              const CharacterAgentBindingsCompanion(
                  modelId: Value('mock:other')));
        } else {
          await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
              id: 'next', cardId: 'c1', data: '{}', sourceStatus: 'created'));
          await db.update(db.conversations).write(const ConversationsCompanion(
              memberRevisions: Value('{"c1":"next"}')));
        }
        return 'old authorization output';
      });
      expect(result.status, ScopedSummaryRefreshStatus.conflict);
      expect(result.summary, isEmpty);
      expect(await db.select(db.characterPrivateSummaries).get(), isEmpty);
    });
  }

  test('empty public placeholder skips and then rebuilds from full history',
      () async {
    await session('s');
    const key = ScopedSummaryKey.public('s', 'main');
    final now = DateTime.utc(2026);
    await db.into(db.conversationPublicSummaries).insert(
        ConversationPublicSummariesCompanion.insert(
            sessionId: 's',
            storyLineId: 'main',
            createdAt: now,
            updatedAt: now));

    await message('s', 'm1', 'first');
    final below = await refresh(key);
    expect(below.status, ScopedSummaryRefreshStatus.belowThreshold);
    expect((await publicRow())!.summaryCursorMessageId, isNull);
    final rebuilt = await refresh(key, messageTrigger: 1);
    expect(rebuilt.status, ScopedSummaryRefreshStatus.rebuilt);
    expect(rebuilt.summary, 'first');
    expect(await readScopedSummaryForInjection(db, key), 'first');
  });

  test('editing history before the cursor invalidates injection and rebuilds',
      () async {
    await session('s');
    await messages('s', 1, 12);
    await refresh(const ScopedSummaryKey.public('s', 'main'));
    await withEffectiveHistoryMutation(db, 's', 'main', () async {
      await (db.update(db.messages)..where((t) => t.id.equals('m1')))
          .write(const MessagesCompanion(content: Value('EDITED')));
    });
    expect(
        await readScopedSummaryForInjection(
            db, const ScopedSummaryKey.public('s', 'main')),
        isNull);
    await messages('s', 13, 12);
    final result = await refreshScopedSummary(
        db, const ScopedSummaryKey.public('s', 'main'),
        generate: (previous, messages) async {
      expect(previous, isEmpty);
      expect(messages, hasLength(24));
      return canonical(previous, messages);
    });
    expect(result.status, ScopedSummaryRefreshStatus.rebuilt);
    expect(result.fallbackReason, 'prefix_changed');
    expect(result.summary, contains('EDITED'));
    expect(result.summary, isNot(contains('m1-content')));
  });

  test('truncating the summary cursor falls back to the surviving full history',
      () async {
    await session('s');
    await messages('s', 1, 12);
    await refresh(const ScopedSummaryKey.public('s', 'main'));
    await withEffectiveHistoryMutation(db, 's', 'main', () async {
      await (db.delete(db.messages)..where((t) => t.id.equals('m12'))).go();
    });
    await messages('s', 13, 12);
    final result = await refreshScopedSummary(
        db, const ScopedSummaryKey.public('s', 'main'),
        generate: (previous, messages) async {
      expect(previous, isEmpty);
      expect(messages, hasLength(23));
      return canonical(previous, messages);
    });
    expect(result.status, ScopedSummaryRefreshStatus.rebuilt);
    expect(result.fallbackReason, 'cursor_missing');
    expect(result.summary, isNot(contains('m12-content')));
  });

  test('switching the selected version before the cursor forces a rebuild',
      () async {
    await session('s');
    await messages('s', 1, 11);
    await message('s', 'm12', 'OLD_VERSION', groupId: 'g');
    await refresh(const ScopedSummaryKey.public('s', 'main'));
    await withEffectiveHistoryMutation(db, 's', 'main', () async {
      await (db.update(db.messages)..where((t) => t.id.equals('m12')))
          .write(const MessagesCompanion(isSelected: Value(false)));
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'new12',
            sessionId: 's',
            storyLineId: const Value('main'),
            role: 'user',
            content: const Value('NEW_VERSION'),
            groupId: const Value('g'),
            version: const Value(1),
            createdAt: Value(DateTime.utc(2026)),
          ));
    });
    await messages('s', 13, 11);
    final result = await refreshScopedSummary(
        db, const ScopedSummaryKey.public('s', 'main'),
        generate: (previous, messages) async {
      expect(previous, isEmpty);
      expect(messages, hasLength(23));
      return canonical(previous, messages);
    });
    expect(result.status, ScopedSummaryRefreshStatus.rebuilt);
    expect(result.fallbackReason, 'cursor_missing');
    expect(result.summary, contains('NEW_VERSION'));
    expect(result.summary, isNot(contains('OLD_VERSION')));
  });

  test('equal prefix digest without a forward revision is not append-only',
      () async {
    await session('s');
    await messages('s', 1, 12);
    await refresh(const ScopedSummaryKey.public('s', 'main'));
    // Deliberately bypass the mutation wrapper to model an old/untrusted writer.
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'raw13',
        sessionId: 's',
        role: 'user',
        content: const Value('RAW')));
    final result = await refreshScopedSummary(
        db, const ScopedSummaryKey.public('s', 'main'),
        generate: (previous, messages) async {
      expect(previous, isEmpty);
      expect(messages, hasLength(13));
      return canonical(previous, messages);
    });
    expect(result.status, ScopedSummaryRefreshStatus.rebuilt);
    expect(result.fallbackReason, 'revision_did_not_advance');
  });

  test('public and private summaries never borrow another scope or owner',
      () async {
    await session('s',
        lines: const ['main', 'branch'], members: const ['c1', 'c2']);
    await owner('c1');
    await owner('c2');
    await session('other');
    await messages('s', 1, 12);
    await messages('s', 1, 12, line: 'branch', idPrefix: 'branch');
    await message('other', 'other1', 'other-content');
    await refresh(const ScopedSummaryKey.public('s', 'main'));
    await refresh(const ScopedSummaryKey.private('s', 'main', 'c1'));
    expect(
        await readScopedSummaryForInjection(
            db, const ScopedSummaryKey.public('s', 'main')),
        isNotNull);
    expect(
        await readScopedSummaryForInjection(
            db, const ScopedSummaryKey.private('s', 'main', 'c1')),
        isNotNull);
    expect(
        await readScopedSummaryForInjection(
            db, const ScopedSummaryKey.public('s', 'branch')),
        isNull);
    expect(
        await readScopedSummaryForInjection(
            db, const ScopedSummaryKey.private('s', 'main', 'c2')),
        isNull);
    expect(
        await readScopedSummaryForInjection(
            db, const ScopedSummaryKey.public('other', 'main')),
        isNull);

    final otherOwner = await refreshScopedSummary(
        db, const ScopedSummaryKey.private('s', 'main', 'c2'),
        messageTrigger: 1, generate: (previous, messages) async {
      expect(previous, isEmpty);
      return canonical(previous, messages);
    });
    expect(otherOwner.status, ScopedSummaryRefreshStatus.rebuilt);
    final states = await db.select(db.characterPrivateSummaries).get();
    expect(states.map((row) => row.characterId).toSet(), {'c1', 'c2'});
    expect(states.every((row) => row.effectiveHistoryRevision == 12), isTrue);
    expect((await publicRow())!.summary, isNotNull);
  });

  test(
      'source mutation during model work is an observable conflict with no row',
      () async {
    await session('s');
    await messages('s', 1, 12);
    final result = await refreshScopedSummary(
        db, const ScopedSummaryKey.public('s', 'main'),
        generate: (previous, messages) async {
      await message('s', 'concurrent', 'CONCURRENT');
      return 'MUST_NOT_COMMIT';
    });
    expect(result.status, ScopedSummaryRefreshStatus.conflict);
    expect(await publicRow(), isNull);
  });

  test('commit rebinding reads the real revision and physical cursor',
      () async {
    await session('s');
    await messages('s', 1, 12);
    final generated = await refresh(const ScopedSummaryKey.public('s', 'main'));
    final producer = generated.input!;
    await db.customStatement("UPDATE messages SET rowid = 99 WHERE id = 'm12'");
    final actualCursor = (await db
            .customSelect(
                "SELECT rowid AS rowid FROM messages WHERE id = 'm12'")
            .getSingle())
        .read<int>('rowid');
    await rebindCommittedScopedSummary(
        db, const ScopedSummaryKey.public('s', 'main'),
        committedHistoryRevision: 12, producer: producer);
    final rebound = await publicRow();
    expect(rebound!.effectiveHistoryRevision, 12);
    expect(rebound.summaryCursorRowid, actualCursor);
    expect(rebound.summaryPrefixRowid, actualCursor);

    final reboundInput = (await readScopedSummaryInput(
        db, const ScopedSummaryKey.public('s', 'main')))!;
    await message('s', 'm13', 'm13-content');
    await expectLater(
        rebindCommittedScopedSummary(
            db, const ScopedSummaryKey.public('s', 'main'),
            committedHistoryRevision: 13, producer: reboundInput),
        throwsA(isA<ScopedSummaryConflictException>()));
  });

  test('committed rebind rejects a changed private grant with an identical row',
      () async {
    await session('s');
    await owner('c1');
    await messages('s', 1, 12);
    const key = ScopedSummaryKey.private('s', 'main', 'c1');
    final result = await refresh(key);
    final row = await db.select(db.characterPrivateSummaries).getSingle();
    await db.update(db.characterAgentBindings).write(
        const CharacterAgentBindingsCompanion(modelId: Value('mock:other')));
    await expectLater(
        rebindCommittedScopedSummary(db, key,
            committedHistoryRevision: 12, producer: result.input!),
        throwsA(isA<ScopedSummaryConflictException>()));
    expect(await db.select(db.characterPrivateSummaries).getSingle(), row);
  });
}
