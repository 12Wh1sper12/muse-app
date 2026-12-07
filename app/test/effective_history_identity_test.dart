import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/session_contract.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forValidation();
    addTearDown(db.close);
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 's',
          memberIds: const Value('["c"]'),
        ));
  });

  Future<Message> insertMessage({
    String role = 'user',
    String? characterId,
    String content = 'body',
    String? groupId,
    int version = 0,
    bool selected = true,
    String? variant,
  }) async {
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'm',
          sessionId: 's',
          role: role,
          characterId: Value(characterId),
          content: Value(content),
          groupId: Value(groupId),
          version: Value(version),
          isSelected: Value(selected),
          variant: Value(variant),
        ));
    return (await db.select(db.messages).getSingle());
  }

  test('every effective identity field changes the canonical digest', () async {
    final base = await insertMessage();
    final baseDigest = effectiveHistoryDigest([base]);
    final variants = [
      base.copyWith(role: 'assistant'),
      base.copyWith(characterId: const Value('c')),
      base.copyWith(content: 'changed'),
      base.copyWith(groupId: const Value('g')),
      base.copyWith(version: 1),
      base.copyWith(isSelected: false),
      base.copyWith(variant: const Value('dice_check')),
      base.copyWith(storyLineId: 'alt'),
    ];
    for (final variant in variants) {
      expect(effectiveHistoryDigest([variant]), isNot(baseDigest));
    }
  });

  test('empty history to first message changes digest and advances revision',
      () async {
    final initial = await captureEffectiveHistoryState(db, 's', 'main');
    final changed =
        await withEffectiveHistoryMutation(db, 's', 'main', () async {
      await insertMessage();
    });
    expect(changed.digest, isNot(initial.digest));
    expect(changed.revision, initial.revision + 1);
  });

  test('metadata changes do not advance history and ABA still advances',
      () async {
    final base = await insertMessage(content: 'original');
    final initial = await captureEffectiveHistoryState(db, 's', 'main');
    await (db.update(db.conversations)..where((t) => t.id.equals('s')))
        .write(const ConversationsCompanion(name: Value('metadata only')));
    final unchanged =
        await finalizeEffectiveHistoryMutation(db, 's', 'main', initial);
    expect(unchanged.revision, initial.revision);
    expect(unchanged.digest, initial.digest);

    final changed =
        await withEffectiveHistoryMutation(db, 's', 'main', () async {
      await (db.update(db.messages)..where((t) => t.id.equals('m')))
          .write(const MessagesCompanion(content: Value('changed')));
    });
    expect(changed.revision, initial.revision + 1);
    expect(changed.digest, isNot(initial.digest));

    final restored =
        await withEffectiveHistoryMutation(db, 's', 'main', () async {
      await (db.update(db.messages)..where((t) => t.id.equals('m')))
          .write(const MessagesCompanion(content: Value('original')));
    });
    expect(restored.revision, changed.revision + 1);
    expect(restored.digest, initial.digest);
    expect(base.content, 'original');
  });

  test('failed history mutation rolls back rows and revision', () async {
    await insertMessage();
    final before = await captureEffectiveHistoryState(db, 's', 'main');
    await expectLater(
      withEffectiveHistoryMutation(db, 's', 'main', () async {
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: 'new',
              sessionId: 's',
              role: 'assistant',
              content: const Value('new'),
            ));
        throw StateError('injected history failure');
      }),
      throwsStateError,
    );
    final after = await captureEffectiveHistoryState(db, 's', 'main');
    expect(after.revision, before.revision);
    expect(after.digest, before.digest);
    expect(
        await (db.select(db.messages)..where((t) => t.id.equals('new'))).get(),
        isEmpty);
  });

  test('Gateway version selection changes only the requested story line',
      () async {
    final api = ApiClient.forDatabase(db);
    final gateway = ApiChatGateway(api);
    final alt = await api.createStoryLineInSession('s', 'Alt');
    for (final line in ['main', alt]) {
      await withEffectiveHistoryMutation(db, 's', line, () async {
        for (var version = 0; version < 2; version++) {
          await db.into(db.messages).insert(MessagesCompanion.insert(
                id: '$line-$version',
                sessionId: 's',
                storyLineId: Value(line),
                role: 'assistant',
                content: Value('Version $version'),
                groupId: Value('group-$line'),
                version: Value(version),
                isSelected: Value(version == 0),
              ));
        }
      });
    }
    final main = await readEffectiveHistory(db, 's', 'main');
    final mainRevision = await readHistoryRevision(db, 's', 'main');
    final before = await readEffectiveHistory(db, 's', alt);
    final revision = await readHistoryRevision(db, 's', alt);

    await gateway.switchVersion('s', alt, 'group-$alt', 1);
    final after = await readEffectiveHistory(db, 's', alt);
    expect(before.single.id, '$alt-0');
    expect(after.single.id, '$alt-1');
    expect(
        effectiveHistoryDigest(after), isNot(effectiveHistoryDigest(before)));
    expect(await readHistoryRevision(db, 's', alt), revision + 1);
    expect(await readEffectiveHistory(db, 's', 'main'), main);
    expect(await readHistoryRevision(db, 's', 'main'), mainRevision);

    await gateway.switchVersion('s', alt, 'group-$alt', 1);
    expect(await readEffectiveHistory(db, 's', alt), after);
    expect(await readHistoryRevision(db, 's', alt), revision + 1);
  });

  test('backup exports digest version and rejects old v26 digest packages',
      () async {
    await insertMessage(characterId: 'c');
    final api = ApiClient.forDatabase(db);
    final package = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    expect(package['effectiveHistoryDigestVersion'],
        effectiveHistoryDigestVersion);
    expect(package['effective_history_scopes'], isA<List>());

    final restored = AppDatabase.forValidation();
    addTearDown(restored.close);
    await ApiClient.forDatabase(restored).importAll(jsonEncode(package));
    expect(await restored.select(restored.messages).get(), hasLength(1));

    final old = Map<String, dynamic>.from(package)
      ..remove('effectiveHistoryDigestVersion')
      ..remove('effective_history_scopes');
    final rejected = AppDatabase.forValidation();
    addTearDown(rejected.close);
    await expectLater(
        ApiClient.forDatabase(rejected).importAll(jsonEncode(old)),
        throwsFormatException);
    expect(await rejected.select(rejected.conversations).get(), isEmpty);
  });

  test('backup rejects a hand-written v1 digest in character agent states',
      () async {
    await insertMessage(characterId: 'c');
    final now = DateTime.utc(2026, 1, 1);
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
        id: 'c', name: 'C', currentRevisionId: const Value('r')));
    await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
        id: 'r', cardId: 'c', data: '{}', sourceStatus: 'created'));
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
    await db.update(db.conversations).write(
        const ConversationsCompanion(memberRevisions: Value('{"c":"r"}')));
    final authorization =
        (await readFixedAgentAuthorization(db, 's', 'main', 'c'))!;
    final digest =
        effectiveHistoryDigest(await readEffectiveHistory(db, 's', 'main'));
    await db
        .into(db.characterAgentStates)
        .insert(CharacterAgentStatesCompanion.insert(
          sessionId: 's',
          storyLineId: 'main',
          characterId: 'c',
          authorizationDigest:
              Value(fixedAgentAuthorizationDigest(authorization)),
          effectiveHistoryRevision: const Value(0),
          effectiveHistoryDigest: Value(digest),
          createdAt: now,
          updatedAt: now,
        ));

    final api = ApiClient.forDatabase(db);
    final package = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    final states = package['character_agent_states'] as List;
    expect(states, hasLength(1));
    (states.single as Map<String, dynamic>)['effective_history_digest'] =
        sha256.convert(utf8.encode('[{"content":"body","id":"m"}]')).toString();

    final rejected = AppDatabase.forValidation();
    addTearDown(rejected.close);
    await expectLater(
      ApiClient.forDatabase(rejected).importAll(jsonEncode(package)),
      throwsA(isA<FormatException>().having(
        (error) => error.message,
        'message',
        contains('Agent state authorization or history identity mismatch'),
      )),
    );
    expect(await rejected.select(rejected.conversations).get(), isEmpty);
  });

  test('backup rejects a tampered history scope revision', () async {
    await insertMessage(characterId: 'c');
    final api = ApiClient.forDatabase(db);
    final package = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    final scope = (package['effective_history_scopes'] as List).single
        as Map<String, dynamic>;
    scope['revision'] = (scope['revision'] as int) + 1;

    final rejected = AppDatabase.forValidation();
    addTearDown(rejected.close);
    await expectLater(
      ApiClient.forDatabase(rejected).importAll(jsonEncode(package)),
      throwsA(isA<FormatException>().having(
        (error) => error.message,
        'message',
        contains('effective history identity mismatch'),
      )),
    );
    expect(await rejected.select(rejected.conversations).get(), isEmpty);
  });

  test('backup rejects a tampered history scope digest', () async {
    await insertMessage(characterId: 'c');
    final api = ApiClient.forDatabase(db);
    final package = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    final scope = (package['effective_history_scopes'] as List).single
        as Map<String, dynamic>;
    scope['digest'] = '0' * 64;

    final rejected = AppDatabase.forValidation();
    addTearDown(rejected.close);
    await expectLater(
      ApiClient.forDatabase(rejected).importAll(jsonEncode(package)),
      throwsA(isA<FormatException>().having(
        (error) => error.message,
        'message',
        contains('effective history identity mismatch'),
      )),
    );
    expect(await rejected.select(rejected.conversations).get(), isEmpty);
  });

  test('backup rejects a duplicate effective history scope', () async {
    await insertMessage(characterId: 'c');
    final api = ApiClient.forDatabase(db);
    final package = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    final scopes = package['effective_history_scopes'] as List;
    scopes.add(Map<String, dynamic>.from(scopes.single as Map));

    final rejected = AppDatabase.forValidation();
    addTearDown(rejected.close);
    await expectLater(
      ApiClient.forDatabase(rejected).importAll(jsonEncode(package)),
      throwsA(isA<FormatException>().having(
        (error) => error.message,
        'message',
        contains('duplicate effective history scope'),
      )),
    );
    expect(await rejected.select(rejected.conversations).get(), isEmpty);
  });

  test('backup rejects a malformed effective history scope digest', () async {
    await insertMessage(characterId: 'c');
    final api = ApiClient.forDatabase(db);
    final package = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    final scope = (package['effective_history_scopes'] as List).single
        as Map<String, dynamic>;
    scope['digest'] = 'not-a-digest';

    final rejected = AppDatabase.forValidation();
    addTearDown(rejected.close);
    await expectLater(
      ApiClient.forDatabase(rejected).importAll(jsonEncode(package)),
      throwsA(isA<FormatException>().having(
        (error) => error.message,
        'message',
        contains('invalid effective history scope'),
      )),
    );
    expect(await rejected.select(rejected.conversations).get(), isEmpty);
  });
}
