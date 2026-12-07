import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/memory_scope.dart';
import 'package:muse_app/core/memory_vec.dart';
import 'package:muse_app/core/scoped_summary.dart';
import 'package:muse_app/core/session_contract.dart';

void main() {
  late AppDatabase source;
  late AppDatabase target;
  late ApiClient sourceApi;
  late ApiClient targetApi;
  final embedder = LocalHashEmbedder();
  final now = DateTime.utc(2026);
  const publicKey = ScopedSummaryKey.public('s', 'main');
  const privateKey = ScopedSummaryKey.private('s', 'main', 'c');

  Future<void> append(AppDatabase db, String id,
      {String session = 's',
      String line = 'main',
      String role = 'assistant',
      String? group,
      int version = 0,
      bool selected = true}) {
    return withEffectiveHistoryMutation(db, session, line, () async {
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: id,
            sessionId: session,
            storyLineId: Value(line),
            content: Value('Text of $id'),
            role: role,
            characterId: const Value('c'),
            groupId: Value(group),
            version: Value(version),
            isSelected: Value(selected),
            createdAt: Value(now),
          ));
    });
  }

  Future<void> seed(AppDatabase db, String session) async {
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: 'c',
          name: 'C',
          currentRevisionId: const Value('r'),
        ));
    await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
          id: 'r',
          cardId: 'c',
          data: '{}',
          sourceStatus: 'created',
        ));
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: session,
          memberIds: const Value('["c"]'),
          memberRevisions: const Value('{"c":"r"}'),
        ));
    await db.into(db.characterAgentBindings).insert(
          CharacterAgentBindingsCompanion.insert(
            sessionId: session,
            storyLineId: 'main',
            characterId: 'c',
            cardRevisionId: 'r',
            modelId: 'mock:actor',
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  setUp(() async {
    source = AppDatabase.forValidation();
    target = AppDatabase.forValidation();
    addTearDown(source.close);
    addTearDown(target.close);
    sourceApi = ApiClient.forDatabase(source);
    targetApi = ApiClient.forDatabase(target);
    await seed(source, 's');
    await seed(target, 'keep');
    await append(target, 'keep-message', session: 'keep');
    final identity = await captureEffectiveHistoryState(target, 'keep', 'main');
    await target.into(target.characterAgentStates).insert(
          CharacterAgentStatesCompanion.insert(
            authorizationDigest: Value(fixedAgentAuthorizationDigest(
                (await readFixedAgentAuthorization(
                    target, 'keep', 'main', 'c'))!)),
            sessionId: 'keep',
            storyLineId: 'main',
            characterId: 'c',
            stateJson: const Value('{"keep":true}'),
            effectiveHistoryDigest: Value(identity.digest),
            effectiveHistoryRevision: Value(identity.revision),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await target.customStatement(
        "INSERT INTO turn_session_revisions VALUES ('keep', 1)");
    await target.customStatement(
        "INSERT INTO turn_runs VALUES ('keep-run', 'keep', 'main', 'owner', "
        "0, 0, 'committed', NULL, 0, 1, 1, NULL, 0, 0)");
    await target.customStatement("INSERT INTO turn_attempts VALUES "
        "('keep-run', 'a', 1, 'committed', NULL, 0, 0)");
    await target.customStatement(
        "INSERT INTO turn_events VALUES ('keep-run', 0, 'a', 'keep', 'main', "
        "0, 0, 'turnCompleted', 'committed', NULL, 0)");
  });

  Future<Map<String, dynamic>> snapshot() async =>
      jsonDecode(await sourceApi.exportAll()) as Map<String, dynamic>;

  Future<void> reject(Map<String, dynamic> data, String diagnostic) async {
    await requireStrictAgentReady(target, 'keep', 'main', 'c');
    final before = await targetApi.exportAll();
    await expectLater(
      targetApi.importAll(jsonEncode(data)),
      throwsA(isA<FormatException>()
          .having((e) => e.message, 'message', contains(diagnostic))),
    );
    expect(await targetApi.exportAll(), before);
    await requireStrictAgentReady(target, 'keep', 'main', 'c');
    expect(
        (await target.select(target.messages).getSingle()).id, 'keep-message');
    expect(
        (await target
                .customSelect('SELECT sequence FROM turn_events')
                .getSingle())
            .read<int>('sequence'),
        0);
  }

  Future<void> derive(String id, {bool public = false, String line = 'main'}) =>
      ingestDerived(
          source,
          's',
          [
            {
              'source_message_id': id,
              'role': 'assistant',
              'character_id': 'c',
              'content': 'Text of $id',
            }
          ],
          embedder,
          storyLineId: line,
          route: public
              ? MemoryWriteRoute.publicMemory(
                  authority: MemoryWriteAuthority.userOperation)
              : const MemoryWriteRoute.agent());

  for (final defect in [
    'missing main',
    'missing branch',
    'extra line',
    'extra session',
    'negative revision',
    'empty digest'
  ]) {
    test('v26 history manifest rejects $defect atomically', () async {
      final line = await sourceApi.createStoryLineInSession('s', 'Branch');
      final data = await snapshot();
      final manifest = (data['effective_history_scopes'] as List).cast<Map>();
      expect(manifest.map((row) => row['story_line_id']),
          unorderedEquals(['main', line]));
      switch (defect) {
        case 'missing main' || 'missing branch':
          final missing = defect == 'missing main' ? 'main' : line;
          manifest.removeWhere((row) => row['story_line_id'] == missing);
          await reject(data, 'missing effective history scope');
        case 'extra line' || 'extra session':
          manifest.add({
            ...manifest.first,
            if (defect == 'extra line')
              'story_line_id': 'unknown'
            else
              'session_id': 'unknown',
          });
          await reject(data, 'unexpected effective history scope');
        case 'negative revision' || 'empty digest':
          if (defect == 'negative revision') {
            manifest.first['revision'] = -1;
          } else {
            manifest.first['digest'] = '';
          }
          await reject(data, 'invalid effective history scope');
      }
    });
  }

  for (final defect in [
    'content',
    'owner',
    'other session',
    'other line',
    'role',
    'unselected cursor',
    'prefix digest',
    'removed cursor',
    'future revision'
  ]) {
    test('classified memory rejects a live $defect claim atomically', () async {
      await append(source, 'valid');
      await derive('valid', public: true);
      final line = await sourceApi.createStoryLineInSession('s', 'Branch');
      await source
          .into(source.conversations)
          .insert(ConversationsCompanion.insert(id: 'other'));
      await append(source, 'foreign', session: 'other');
      await append(source, 'branch', line: line);
      await append(source, 'system', role: 'system');
      await append(source, 'unselected', group: 'g', selected: false);
      final data = await snapshot();
      final row = (data['memories'] as List).single as Map;
      switch (defect) {
        case 'content':
          row['content'] = 'Forged payload';
        case 'owner':
          row['character_id'] = null;
        case 'other session':
          row['source_message_id'] = 'foreign';
        case 'other line':
          row['source_message_id'] = 'branch';
        case 'role':
          final scope = await captureEffectiveHistoryState(source, 's', 'main');
          row['source_message_id'] = 'system';
          row['content'] = 'Text of system';
          row['effective_history_digest'] = scope.digest;
          row['effective_history_revision'] = scope.revision;
        case 'unselected cursor':
          row['source_message_id'] = 'unselected';
          row['content'] = 'Text of unselected';
        case 'prefix digest':
          row['effective_history_digest'] = 'a' * 64;
        case 'removed cursor':
          row['source_message_id'] = null;
        case 'future revision':
          row['effective_history_revision'] = 100;
      }
      await reject(data, 'v27 memory source');
    });
  }

  test('edited, selected-away and detached caches remain historical', () async {
    await append(source, 'edited');
    await append(source, 'old-choice', group: 'g');
    await append(source, 'new-choice', group: 'g', version: 1, selected: false);
    await append(source, 'deleted');
    await derive('edited', public: true);
    await derive('old-choice');
    await derive('deleted', public: true);
    await sourceApi.editMessage('s', 'edited', 'Updated text');
    await sourceApi.selectMessageVersion('s', 'g', 'new-choice');
    await sourceApi.deleteMessage('s', 'deleted');
    await append(source, 'live');
    await derive('live');
    await append(source, 'suffix');
    final identity = await captureEffectiveHistoryState(source, 's', 'main');
    await source.into(source.memories).insert(MemoriesCompanion.insert(
          id: 'exact',
          sessionId: 's',
          content: const Value('Exact projection'),
          visibility: const Value('public'),
          effectiveHistoryRevision: Value(identity.revision),
          effectiveHistoryDigest: Value(identity.digest),
          embedding: Value(jsonEncode(embedder.embed('Exact projection'))),
        ));
    await source.into(source.conversations).insert(
        ConversationsCompanion.insert(
            id: 'reader', memberIds: const Value('["c"]')));
    final original = await source.select(source.memories).get();
    await targetApi.importAll(await sourceApi.exportAll());
    final restored = await target.select(target.memories).get();
    expect(
        restored,
        unorderedEquals([
          for (final row in original)
            if (['Text of edited', 'Text of old-choice', 'Text of deleted']
                .contains(row.content))
              row.copyWith(isSuperseded: true)
            else
              row,
        ]));
    expect(
        restored
            .singleWhere((m) => m.content == 'Text of deleted')
            .sourceMessageId,
        isNull);
    final live = await retrieve(target, 's', 'projection', embedder,
        privateOwnerId: 'c', strict: true, retrieveThreshold: -1, topK: 20);
    expect(live.map((m) => m.content),
        unorderedEquals(['Text of live', 'Exact projection']));
    final cross = await retrieve(target, null, 'projection', embedder,
        characterId: 'c', excludeSessionId: 'reader', retrieveThreshold: -1);
    expect(cross, isEmpty);
  });

  test('edited summary is excluded while business history round-trips',
      () async {
    await append(source, 'edited');
    await refreshScopedSummary(source, publicKey,
        messageTrigger: 1, generate: (_, __) async => 'Before edit');
    await sourceApi.editMessage('s', 'edited', 'Updated text');
    expect(await readScopedSummaryForInjection(source, publicKey), isNull);
    final data = await snapshot();
    expect(data['conversation_public_summaries'], isEmpty);
    expect(await source.select(source.conversationPublicSummaries).get(),
        hasLength(1));
    await targetApi.importAll(jsonEncode(data));
    expect((await target.select(target.messages).getSingle()).content,
        'Updated text');
    expect(await readScopedSummaryForInjection(target, publicKey), isNull);
  });

  test('retired-line public proof remains historical after restore', () async {
    final line = await sourceApi.createStoryLineInSession('s', 'Branch');
    await append(source, 'branch-projection', line: line);
    await derive('branch-projection', public: true, line: line);
    final original = await source.select(source.memories).getSingle();
    expect(
        await retrieve(source, 's', original.content, embedder,
            storyLineId: line, strict: true, retrieveThreshold: -1),
        [original]);
    await sourceApi.deleteStoryLineInSession('s', line);
    await targetApi.importAll(await sourceApi.exportAll());
    expect(await target.select(target.memories).getSingle(), original);
    expect(
        await retrieve(target, 's', original.content, embedder,
            storyLineId: line, strict: true, retrieveThreshold: -1),
        isEmpty);
    expect(
        await retrieve(target, 's', original.content, embedder,
            storyLineId: line, retrieveThreshold: -1),
        isEmpty);
  });

  test('private prefix restores summary without granting full Agent identity',
      () async {
    await append(source, 'first');
    await refreshScopedSummary(source, privateKey,
        messageTrigger: 1, generate: (_, __) async => 'Private summary');
    final identity = await captureEffectiveHistoryState(source, 's', 'main');
    final authorization =
        (await readFixedAgentAuthorization(source, 's', 'main', 'c'))!;
    await source
        .into(source.characterAgentStates)
        .insert(CharacterAgentStatesCompanion.insert(
          sessionId: 's',
          storyLineId: 'main',
          characterId: 'c',
          authorizationDigest:
              Value(fixedAgentAuthorizationDigest(authorization)),
          stateJson: const Value('{"opaque":true}'),
          effectiveHistoryRevision: Value(identity.revision),
          effectiveHistoryDigest: Value(identity.digest),
          createdAt: now,
          updatedAt: now,
        ));
    await requireStrictAgentReady(source, 's', 'main', 'c');
    final exactBackup = await snapshot();
    await append(source, 'suffix');
    final data = await snapshot();
    expect(data['character_agent_states'], isEmpty);
    expect(data['character_private_summaries'], hasLength(1));
    expect(
        (await source.select(source.characterAgentStates).getSingle())
            .stateJson,
        '{"opaque":true}');
    await targetApi.importAll(jsonEncode(data));
    expect(await readScopedSummaryForInjection(target, privateKey),
        'Private summary');
    await expectLater(
        requireStrictAgentReady(target, 's', 'main', 'c'), throwsStateError);
    data['character_agent_states'] = exactBackup['character_agent_states'];
    await expectLater(
        targetApi.importAll(jsonEncode(data)), throwsFormatException);
    expect(await readScopedSummaryForInjection(target, privateKey),
        'Private summary');
  });
}
