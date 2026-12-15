import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/api/worldbook_entry_json.dart';
import 'package:muse_app/application/backup_transfer.dart';
import 'package:muse_app/application/bootstrap.dart';
import 'package:muse_app/core/backup_package.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/cards.dart';
import 'package:muse_app/core/db/app_database.dart' hide CharacterCard;
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/llm/chat_params.dart';
import 'package:muse_app/core/scoped_summary.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/core/session_contract.dart';
import 'card_foundation_test.dart' show cardPng, FailingArtStore;

class _CardRecoveryReadFailure extends QueryInterceptor {
  bool cardRecoveryAttempted = false;
  bool backupRecoveryAttempted = false;

  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String sql, List<Object?> args) async {
    if (sql.contains('card_file_operations')) {
      cardRecoveryAttempted = true;
      throw StateError('card recovery unreadable');
    }
    if (sql.contains('backup_restore_operations')) backupRecoveryAttempted = true;
    return executor.runSelect(sql, args);
  }
}

class _CommitResponseFailure extends QueryInterceptor {
  bool armed = false;
  @override
  Future<int> runUpdate(
      QueryExecutor executor, String sql, List<Object?> args) async {
    final count = await executor.runUpdate(sql, args);
    if (sql.contains('backup_restore_operations') &&
        args.contains('committed')) {
      armed = true;
    }
    return count;
  }

  @override
  Future<void> commitTransaction(TransactionExecutor inner) async {
    await inner.send();
    if (armed) {
      armed = false;
      throw StateError('injected lost commit response');
    }
  }
}

void main() {
  late Directory temp;
  late AppDatabase source;
  late AppDatabase target;
  late CardArtStore sourceStore;
  late CardArtStore targetStore;
  late ApiClient sourceApi;
  late ApiClient targetApi;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('portable_backup_');
    source = AppDatabase.forValidation();
    target = AppDatabase.forValidation();
    sourceStore = CardArtStore('${temp.path}/source');
    targetStore = CardArtStore('${temp.path}/target');
    sourceApi = ApiClient.forDatabase(source, cardArtStore: sourceStore);
    targetApi = ApiClient.forDatabase(target, cardArtStore: targetStore);
  });
  tearDown(() async {
    await source.close();
    await target.close();
    await temp.delete(recursive: true);
  });

  Future<void> write(CardArtStore store, String path, List<int> bytes) async {
    await store.fileFor(path).parent.create(recursive: true);
    await store.fileFor(path).writeAsBytes(bytes);
  }

  Future<Map<String, dynamic>> snapshot(ApiClient api) async {
    final data = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    data.remove(
        'backup_restore_operations'); // local ownership journal intentionally survives failed restores
    return data;
  }

  const sourceAvatar = 'avatars/bound.png';
  const oldAvatar = 'avatars/old.png';
  const privateBody = 'A private summary of the first message';
  final fixtureTime = DateTime.utc(2026);

  Future<({String session, String owner, ScopedSummaryKey key})> seedAgent({
    bool avatar = true,
    bool state = true,
  }) async {
    if (avatar) {
      await write(sourceStore, sourceAvatar, cardPng('{"name":"bound"}'));
    }
    final novel = await sourceApi.createNovel(name: 'Bound work', data: {});
    final owner = (await sourceApi.createCard({
      'name': 'Bound owner',
      'description': 'Keep the literal $sourceAvatar in the description',
      if (avatar) 'avatar': sourceAvatar,
    }, novelId: novel))['id'] as String;
    final session = (await sourceApi.createSession(
      mode: 'single',
      memberIds: [owner],
      novelId: novel,
    ))
        .id;
    final revision = (await sourceApi.getSessionBindings(session))[owner]!;
    await source.into(source.characterAgentBindings).insert(
          CharacterAgentBindingsCompanion.insert(
            sessionId: session,
            storyLineId: 'main',
            characterId: owner,
            cardRevisionId: revision,
            modelId: 'mock:bound',
            createdAt: fixtureTime,
            updatedAt: fixtureTime,
          ),
        );
    Future<void> append(String id) =>
        withEffectiveHistoryMutation(source, session, 'main', () async {
          await source.into(source.messages).insert(
                MessagesCompanion.insert(
                  id: id,
                  sessionId: session,
                  storyLineId: const Value('main'),
                  role: 'user',
                  content: Value(id),
                  createdAt: Value(fixtureTime),
                ),
              );
        });

    await append('covered-message');
    await source.customStatement(
      "UPDATE messages SET rowid = 1001 WHERE id = 'covered-message'",
    );
    final key = ScopedSummaryKey.private(session, 'main', owner);
    await refreshScopedSummary(
      source,
      key,
      messageTrigger: 1,
      generate: (_, __) async => privateBody,
    );
    await append('uncovered-tail');
    final authorization = (await readFixedAgentAuthorization(
      source,
      session,
      'main',
      owner,
    ))!;
    final history = await readEffectiveHistoryState(source, session, 'main');
    if (state) {
      await source.into(source.characterAgentStates).insert(
            CharacterAgentStatesCompanion.insert(
              sessionId: session,
              storyLineId: 'main',
              characterId: owner,
              stateJson: const Value('{"independent":true}'),
              authorizationDigest: Value(
                fixedAgentAuthorizationDigest(authorization),
              ),
              effectiveHistoryRevision: Value(history.revision),
              effectiveHistoryDigest: Value(history.digest),
              createdAt: fixtureTime,
              updatedAt: fixtureTime,
            ),
          );
      await requireStrictAgentReady(source, session, 'main', owner);
    }
    expect(await readScopedSummaryForInjection(source, key), privateBody);
    final summary =
        await source.select(source.characterPrivateSummaries).getSingle();
    expect(summary.summaryCursorMessageId, 'covered-message');
    expect(summary.summaryCursorRowid, 1001);
    expect(summary.effectiveHistoryRevision, lessThan(history.revision));
    return (session: session, owner: owner, key: key);
  }

  group('portable fixed Agent authorization', () {
    for (final state in [true, false]) {
      test(
        'rebinds a bound PNG with ${state ? 'state and summary' : 'only a private summary'}',
        () async {
          final fixture = await seedAgent(state: state);
          final text = await sourceApi.exportPortableBackup();
          final package = decodePortableBackup(text);
          final resource = package.resources.single;
          expect(resource.path, sourceAvatar);
          final auth = (await readFixedAgentAuthorization(
            source,
            fixture.session,
            'main',
            fixture.owner,
          ))!;
          final summary =
              await source.select(source.characterPrivateSummaries).getSingle();
          final opaqueState = await source
              .select(source.characterAgentStates)
              .getSingleOrNull();
          final beforeDigest = fixedAgentAuthorizationDigest(auth);
          expect(summary.authorizationDigest, beforeDigest);
          if (state) expect(opaqueState!.authorizationDigest, beforeDigest);

          await targetApi.importPortableBackup(text, operationId: 'bound_png');

          final mappedAvatar =
              'assets/artwork/restore_bound_png_${resource.id}.png';
          final restoredAuth = (await readFixedAgentAuthorization(
            target,
            fixture.session,
            'main',
            fixture.owner,
          ))!;
          final expectedData =
              jsonDecode(auth.cardRevision.data) as Map<String, dynamic>;
          expectedData['avatar'] = mappedAvatar;
          expect(restoredAuth.binding, auth.binding);
          expect(restoredAuth.cardNovelId, auth.cardNovelId);
          expect(restoredAuth.sessionNovelId, auth.sessionNovelId);
          expect(jsonDecode(restoredAuth.cardRevision.data), expectedData);
          expect(
            (await targetApi.getCard(fixture.owner))['avatar'],
            mappedAvatar,
          );
          final image = await (await targetApi.cardAvatarFile(mappedAvatar))!
              .readAsBytes();
          expect(image, resource.decode());
          expect(image.length, resource.size);
          expect(cardFileFingerprint(image), resource.fingerprint);
          final digest = fixedAgentAuthorizationDigest(restoredAuth);
          expect(digest, isNot(beforeDigest));
          final rowid = (await target
                  .customSelect(
                    "SELECT rowid FROM messages WHERE id = 'covered-message'",
                  )
                  .getSingle())
              .read<int>('rowid');
          expect(rowid, isNot(1001));
          expect(
            await target.select(target.characterPrivateSummaries).getSingle(),
            summary.copyWith(
              authorizationDigest: Value(digest),
              summaryCursorRowid: Value(rowid),
              summaryPrefixRowid: Value(rowid),
            ),
          );
          expect(
            await readScopedSummaryForInjection(target, fixture.key),
            privateBody,
          );
          if (state) {
            expect(
              await target.select(target.characterAgentStates).getSingle(),
              opaqueState!.copyWith(authorizationDigest: Value(digest)),
            );
            await requireStrictAgentReady(
              target,
              fixture.session,
              'main',
              fixture.owner,
            );
          } else {
            expect(
              await target.select(target.characterAgentStates).get(),
              isEmpty,
            );
          }
          final restored = await targetApi.exportAll();
          await targetApi.importPortableBackup(text, operationId: 'bound_png');
          expect(await targetApi.exportAll(), restored);
          expect(
            (await target.select(target.backupRestoreOperations).getSingle())
                .state,
            'committed',
          );
          expect(await targetStore.fileFor(mappedAvatar).readAsBytes(), image);
        },
      );
    }

    for (final portable in [true, false]) {
      test(
          'keeps authorizations in ${portable ? 'resource-free portable' : 'plain JSON'} restore',
          () async {
        final fixture = await seedAgent(avatar: !portable);
        final state =
            await source.select(source.characterAgentStates).getSingle();
        final summary =
            await source.select(source.characterPrivateSummaries).getSingle();
        if (portable) {
          final text = await sourceApi.exportPortableBackup();
          expect(decodePortableBackup(text).resources, isEmpty);
          await targetApi.importPortableBackup(text,
              operationId: 'no_resources');
        } else {
          await targetApi.importAll(await sourceApi.exportAll());
          expect(
              (await targetApi.getCard(fixture.owner))['avatar'], sourceAvatar);
          expect(await targetStore.fileFor(sourceAvatar).exists(), isFalse);
        }
        expect(await target.select(target.characterAgentStates).getSingle(),
            state);
        final restored =
            await target.select(target.characterPrivateSummaries).getSingle();
        expect(
            restored,
            summary.copyWith(
                summaryCursorRowid: Value(restored.summaryCursorRowid),
                summaryPrefixRowid: Value(restored.summaryCursorRowid)));
        expect(await readScopedSummaryForInjection(target, fixture.key),
            privateBody);
        await requireStrictAgentReady(
            target, fixture.session, 'main', fixture.owner);
      });
    }

    for (final departed in [false, true]) {
      test('keeps ${departed ? 'departed' : 'unknown'} state as history',
          () async {
        final fixture = await seedAgent();
        if (departed) {
          await sourceApi.updateSessionMembers(fixture.session, []);
        } else {
          await source.update(source.characterAgentStates).write(
              const CharacterAgentStatesCompanion(
                  authorizationDigest: Value(null),
                  effectiveHistoryRevision: Value(0),
                  effectiveHistoryDigest: Value('')));
        }
        final state =
            await source.select(source.characterAgentStates).getSingle();
        final summary =
            await source.select(source.characterPrivateSummaries).getSingle();
        await targetApi.importPortableBackup(
            await sourceApi.exportPortableBackup(),
            operationId: 'history_only');
        expect(await target.select(target.characterAgentStates).getSingle(),
            state);
        await expectLater(
            requireStrictAgentReady(
                target, fixture.session, 'main', fixture.owner),
            throwsStateError);
        if (departed) {
          expect(
              await target.select(target.characterPrivateSummaries).getSingle(),
              summary);
          expect(
              await readScopedSummaryForInjection(target, fixture.key), isNull);
        } else {
          expect(await readScopedSummaryForInjection(target, fixture.key),
              privateBody);
        }
      });
    }

    const stateMismatch =
        'Agent state authorization or history identity mismatch';
    for (final (defect, diagnostic) in [
      ('state grant', stateMismatch),
      ('summary grant', 'private summary authorization mismatch'),
      ('card body', stateMismatch),
      ('model binding', stateMismatch),
      ('card ownership', 'member outside novel scope'),
      ('projection owner', 'state has no matching binding'),
      ('summary scope', 'private summary has an invalid session/story scope'),
      ('state history', stateMismatch),
      ('summary history', 'effective prefix digest mismatch'),
      ('resource size', 'resource size or fingerprint mismatch'),
      ('resource bytes', 'resource size or fingerprint mismatch'),
    ]) {
      test('rejects invalid $defect before touching the target', () async {
        await seedAgent();
        final originalBytes = cardPng('{"name":"original target"}');
        await write(targetStore, oldAvatar, originalBytes);
        final oldOwner = (await targetApi.createCard(
            {'name': 'Original target', 'avatar': oldAvatar}))['id'] as String;
        final oldSession = (await targetApi
                .createSession(mode: 'single', memberIds: [oldOwner]))
            .id;
        await withEffectiveHistoryMutation(
            target,
            oldSession,
            'main',
            () => target.into(target.messages).insert(MessagesCompanion.insert(
                id: 'original-message',
                sessionId: oldSession,
                role: 'user',
                content: const Value('Original target history'))));
        final before = await targetApi.exportAll();
        final bad = jsonDecode(await sourceApi.exportPortableBackup())
            as Map<String, dynamic>;
        final data = bad['snapshot'] as Map<String, dynamic>;
        Map<String, dynamic> row(String table) =>
            (data[table] as List).cast<Map<String, dynamic>>().single;
        final manifest =
            (bad['resources'] as List).cast<Map<String, dynamic>>().single;
        switch (defect) {
          case 'state grant':
            row('character_agent_states')['authorization_digest'] = '0' * 64;
          case 'summary grant':
            row('character_private_summaries')['authorization_digest'] =
                '0' * 64;
          case 'card body':
            final card =
                jsonDecode(row('cards')['data']) as Map<String, dynamic>;
            card['description'] = 'tampered';
            row('cards')['data'] =
                row('card_revisions')['data'] = jsonEncode(card);
          case 'model binding':
            row('character_agent_bindings')['model_id'] = 'mock:tampered';
          case 'card ownership':
            row('cards')['novel_id'] = 'different-work';
          case 'projection owner':
            row('character_agent_states')['character_id'] = 'other-owner';
          case 'summary scope':
            row('character_private_summaries')['story_line_id'] = 'other-line';
          case 'state history':
            row('character_agent_states')['effective_history_digest'] =
                '0' * 64;
          case 'summary history':
            final summary = row('character_private_summaries');
            summary['summary_prefix_digest'] =
                summary['effective_history_digest'] = '0' * 64;
          case 'resource size':
            final size = manifest['size'] as int;
            // Keep the same encoded length so the decoded size is checked.
            manifest['size'] = size % 3 == 0 ? size - 1 : size + 1;
          case 'resource bytes':
            final bytes = base64Decode(manifest['base64'] as String);
            bytes[bytes.length - 1] ^= 1;
            manifest['base64'] = base64Encode(bytes);
        }

        await expectLater(
          targetApi.importPortableBackup(jsonEncode(bad),
              operationId: 'reject'),
          throwsA(isA<FormatException>().having(
              (error) => error.message, 'message', contains(diagnostic))),
        );
        expect(await targetApi.exportAll(), before);
        expect(
            await target.select(target.backupRestoreOperations).get(), isEmpty);
        expect(await targetApi.recoverBackupRestoreOperations(), 0);
        expect(
            await targetStore.fileFor(oldAvatar).readAsBytes(), originalBytes);
        final files = await Directory(targetStore.rootDir)
            .list(recursive: true)
            .where((entry) => entry is File)
            .toList();
        expect(
            await FileSystemEntity.identical(
                files.single.path, targetStore.fileFor(oldAvatar).path),
            isTrue);
      });
    }
  });

  Future<String> seed() async {
    const original =
        '  {"name":"original","description":"Do not replace avatars/legacy.png or covers/novel.png","unknown":{"deep":9}}\n';
    final preview =
        await sourceApi.previewCardImport(utf8.encode(original), 'source.json');
    final imported = await sourceApi.confirmCardImport(preview,
        operationId: 'original_import');
    await sourceApi.setCardAvatar(
        imported.id, cardPng('{"name":"portrait"}'), 'png',
        operationId: 'portrait');
    await write(sourceStore, 'avatars/legacy.png', [1, 2, 3]);
    final legacy = await sourceApi
        .createCard({'name': 'legacy', 'avatar': 'avatars/legacy.png'});
    await sourceApi.setCardAvatar(
        legacy['id'], cardPng('{"name":"new"}'), 'png',
        operationId: 'legacy_portrait');
    await write(sourceStore, 'covers/novel.png', [4, 5, 6]);
    await source.into(source.scenarios).insert(ScenariosCompanion.insert(
        id: 'novel',
        name: 'novel',
        cover: const Value('covers/novel.png'),
        data: Value(jsonEncode({
          'version': 2,
          'description': 'covers/novel.png is prose',
          'cards': [
            {'name': 'embedded', 'avatar': 'avatars/legacy.png'}
          ]
        }))));
    await source
        .into(source.conversations)
        .insert(ConversationsCompanion.insert(id: 'session'));
    await source.into(source.messages).insert(MessagesCompanion.insert(
        id: 'message',
        sessionId: 'session',
        role: 'user',
        content: const Value('avatars/legacy.png is prose'),
        storyLineId: const Value('branch')));
    await source.into(source.cardFileOperations).insert(
        CardFileOperationsCompanion.insert(
            id: 'unfinished',
            fingerprint: cardFileFingerprint([9]),
            requestKey: jsonEncode(['png', 'unused.png']),
            kind: 'import',
            state: 'pending',
            cardId: 'never-created',
            revisionId: 'never-revised',
            archiveId: const Value('never-archived'),
            paths: jsonEncode(['assets/imports/unfinished.png'])));
    return sourceApi.exportPortableBackup();
  }

  for (final managed in [true, false]) {
    test(
        'A12 portable restore keeps ${managed ? 'managed-book' : 'ordinary'} card projection and revision equal after resource mapping',
        () async {
      const rawBook =
          '{ "entries" : [{"content":"portable lore","constant":true,"extensions":{"literal":1.2300e+012}}] }';
      final original =
          '{"name":"portable card","description":"keep this text"${managed ? ',"character_book":$rawBook' : ''}}';
      final preview = await sourceApi.previewCardImport(
          utf8.encode(original), 'portable.json');
      final imported =
          await sourceApi.confirmCardImport(preview, operationId: 'a12_import');
      await sourceApi.setCardAvatar(
          imported.id, cardPng('{"name":"portable portrait"}'), 'png',
          operationId: 'a12_portrait');

      final text = await sourceApi.exportPortableBackup();
      final package = decodePortableBackup(text);
      expect(package.snapshot.containsKey('character_cards'), isFalse);
      final card = (package.snapshot['cards'] as List).cast<Map>().single;
      final revision = (package.snapshot['card_revisions'] as List)
          .cast<Map>()
          .singleWhere((row) => row['id'] == card['current_revision_id']);
      expect(card['data'], revision['data']);
      expect(
          revision['characterBookWorldbookId'], managed ? isNotNull : isNull);
      final sourceData = card['data'] as String;
      final sourceAvatar = jsonDecode(sourceData)['avatar'] as String;
      final avatarResource = package.resources
          .singleWhere((resource) => resource.path == sourceAvatar);
      final restoredAvatar =
          'assets/artwork/restore_a12_roundtrip_${avatarResource.id}.png';
      final mappedData = jsonDecode(sourceData) as Map<String, dynamic>;
      mappedData['avatar'] = restoredAvatar;
      if (managed) {
        expect(sourceData, contains(rawBook));
        // This fixture requires preservation to change the mapped revision's
        // bytes, so the card projection must be synchronized after mapping.
        expect(WorldbookEntryJson.preserveCharacterBook(sourceData, mappedData),
            isNot(jsonEncode(mappedData)));
      }

      await targetApi.importPortableBackup(text, operationId: 'a12_roundtrip');

      final restoredCard =
          (await target.select(target.characterCards).get()).single;
      final restoredRevisions = await target.select(target.cardRevisions).get();
      final restoredRevision = restoredRevisions
          .singleWhere((row) => row.id == restoredCard.currentRevisionId);
      expect(restoredCard.id, imported.id);
      expect(restoredCard.currentRevisionId, revision['id']);
      expect(restoredCard.data, restoredRevision.data);
      expect(jsonDecode(restoredCard.data), mappedData);
      expect(restoredRevision.characterBookWorldbookId,
          revision['characterBookWorldbookId']);
      expect(restoredRevisions,
          hasLength((package.snapshot['card_revisions'] as List).length));
      expect(await targetStore.fileFor(restoredAvatar).readAsBytes(),
          await sourceStore.fileFor(sourceAvatar).readAsBytes());
      final books = await target.select(target.worldbooks).get();
      if (managed) {
        expect(restoredCard.data, contains(rawBook));
        expect(books.single.id, revision['characterBookWorldbookId']);
        expect(books.single.entries,
            (package.snapshot['worldbooks'] as List).single['entries']);
      } else {
        expect(books, isEmpty);
      }
    });
  }

  test(
      'package to empty database restores originals, current and historical portraits, covers and safe operation states',
      () async {
    final package = await seed();
    final decoded = decodePortableBackup(package);
    expect(decoded.resources, hasLength(5));
    final sourceSnapshot = await snapshot(sourceApi);
    await targetApi.importPortableBackup(package, operationId: 'roundtrip');
    final restored = await snapshot(targetApi);
    final originalArchive = (sourceSnapshot['card_archives'] as List).single;
    final restoredArchive = (restored['card_archives'] as List).single;
    expect(restoredArchive['rawJson'], originalArchive['rawJson']);
    expect(
        await targetStore
            .fileFor(restoredArchive['originalPath'])
            .readAsBytes(),
        await sourceStore
            .fileFor(originalArchive['originalPath'])
            .readAsBytes());
    final resources = backupResourceReferences(restored);
    for (final reference in resources.entries) {
      expect(reference.key, startsWith('assets/artwork/restore_roundtrip_'));
      expect(await targetStore.fileFor(reference.key).exists(), isTrue);
    }
    final revisions = await target.select(target.cardRevisions).get();
    expect(revisions, hasLength(4));
    final originalRevision = revisions.singleWhere((r) =>
        jsonDecode(r.data)['name'] == 'original' &&
        jsonDecode(r.data)['avatar'] == null);
    expect(jsonDecode(originalRevision.data)['description'],
        'Do not replace avatars/legacy.png or covers/novel.png');
    expect((await target.select(target.messages).get()).single.content,
        'avatars/legacy.png is prose');
    expect((await target.select(target.messages).get()).single.storyLineId,
        'branch');
    final scenario = (await target.select(target.scenarios).get()).single;
    expect(
        jsonDecode(scenario.data)['description'], 'covers/novel.png is prose');
    expect(jsonDecode(scenario.data)['cards'][0]['avatar'],
        startsWith('assets/artwork/restore_roundtrip_'));
    final operations = await target.select(target.cardFileOperations).get();
    expect(operations.singleWhere((o) => o.id == 'unfinished').state,
        'restored_abandoned');
    expect(operations.singleWhere((o) => o.id == 'unfinished').paths, '[]');
    expect(operations.singleWhere((o) => o.id == 'unfinished').originPaths,
        contains('unfinished.png'));
    expect(await targetApi.recoverCardFileOperations(), 0);
    final preview = await targetApi.previewCardImport(
        utf8.encode(originalArchive['rawJson']), 'source.json');
    final beforeCount = (await targetApi.listCards()).length;
    await targetApi.confirmCardImport(preview, operationId: 'original_import');
    expect(await targetApi.listCards(), hasLength(beforeCount));
    final abandoned = await targetApi.previewCardImport(
        cardPng('{"name":"unused"}'), 'unused.png');
    await expectLater(
        targetApi.confirmCardImport(abandoned, operationId: 'unfinished'),
        throwsStateError);
    // Re-exporting a restored package remains portable and keeps stable card/revision IDs.
    final secondPackage = await targetApi.exportPortableBackup();
    await sourceApi.importPortableBackup(secondPackage, operationId: 'second');
    expect((await sourceApi.listCards()).map((c) => c.id),
        (await targetApi.listCards()).map((c) => c.id));
  });

  test(
      'existing same path different bytes is preserved; committed restore retry does not overwrite later edits',
      () async {
    final package = await seed();
    await write(targetStore, 'avatars/legacy.png', [8, 8]);
    await write(targetStore, 'covers/novel.png', [9, 9]);
    await targetApi.createCard({'name': 'old', 'avatar': 'avatars/legacy.png'});
    await targetApi.importPortableBackup(package, operationId: 'collision');
    expect(
        await targetStore.fileFor('avatars/legacy.png').readAsBytes(), [8, 8]);
    expect(await targetStore.fileFor('covers/novel.png').readAsBytes(), [9, 9]);
    final id = (await targetApi.listCards()).first.id;
    await targetApi.updateCard(id, {'description': 'after restore'});
    final before = await snapshot(targetApi);
    await targetApi.importPortableBackup(package, operationId: 'collision');
    expect(await snapshot(targetApi), before);
    await expectLater(
        targetApi.importPortableBackup('$package ', operationId: 'collision'),
        throwsStateError);
  });

  for (final failure in ['file', 'db']) {
    test(
        '$failure failure preserves previous database and files; retry succeeds without duplicate identities',
        () async {
      final package = await seed();
      await write(targetStore, 'covers/old.png', [7]);
      await targetApi.createCard({'name': 'keep'});
      final before = await snapshot(targetApi);
      if (failure == 'db') {
        await target.customStatement(
            "CREATE TRIGGER fail_restore BEFORE INSERT ON character_cards BEGIN SELECT RAISE(ABORT, 'injected restore DB failure'); END");
      }
      final failing = failure == 'file'
          ? ApiClient.forDatabase(target,
              cardArtStore:
                  FailingArtStore(targetStore.rootDir, afterPublish: true))
          : targetApi;
      await expectLater(
          failing.importPortableBackup(package, operationId: 'failed'),
          throwsA(anything));
      expect(await snapshot(targetApi), before);
      expect(await targetStore.fileFor('covers/old.png').readAsBytes(), [7]);
      final operation =
          (await target.select(target.backupRestoreOperations).get()).single;
      expect(operation.state, 'failed');
      for (final resource in jsonDecode(operation.resources) as List) {
        expect(await targetStore.fileFor(resource['path']).exists(), isFalse);
      }
      if (failure == 'db') {
        await target.customStatement('DROP TRIGGER fail_restore');
      }
      await targetApi.importPortableBackup(package, operationId: 'failed');
      expect(await targetApi.listCards(), hasLength(2));
      expect(
          (await target.select(target.backupRestoreOperations).get())
              .single
              .state,
          'committed');
    });
  }

  test(
      'startup recovery waits for a separate publisher process and can resume the same ownership',
      () async {
    final text = await seed();
    final package = decodePortableBackup(text);
    final ownership = package.resources
        .map((r) => {
              'id': r.id,
              'sourcePath': r.path,
              'path':
                  'assets/artwork/restore_interrupted_${r.id}.${r.path.split('.').last}',
              'sha256': r.fingerprint,
              'size': r.size
            })
        .toList();
    await target.into(target.backupRestoreOperations).insert(
        BackupRestoreOperationsCompanion.insert(
            id: 'interrupted',
            fingerprint: package.fingerprint,
            state: 'pending',
            resources: jsonEncode(ownership)));
    await targetStore.publish('restore_interrupted',
        ownership.first['path'] as String, package.resources.first.decode());
    final restarted = ApiClient.forDatabase(target, cardArtStore: targetStore);
    final lockPath = resourceWriteLockPath(targetStore.rootDir);
    final sdk = Platform.environment['FLUTTER_ROOT'];
    final dartName = Platform.isWindows ? 'dart.exe' : 'dart';
    final executable = sdk == null ? 'dart' : '$sdk/bin/cache/dart-sdk/bin/$dartName';
    final publisher = await Process.start(
      executable,
      [File('test/support/resource_lock_worker.dart').absolute.path, lockPath],
      runInShell: sdk == null && Platform.isWindows,
    );
    final stderr = publisher.stderr.transform(utf8.decoder).join();
    final stdout = StreamIterator(publisher.stdout.transform(utf8.decoder)
        .transform(const LineSplitter()));
    var finished = false;
    Future<int>? recovered;
    try {
      expect(await stdout.moveNext().timeout(const Duration(seconds: 10)), isTrue);
      expect(stdout.current, 'locked');
      recovered = restarted.recoverBackupRestoreOperations().whenComplete(() {
        finished = true;
      });
      // The other process still owns the lock and the published resource.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(finished, isFalse);
      expect(await targetStore.fileFor(ownership.first['path'] as String).exists(), isTrue);
      expect((await target.select(target.backupRestoreOperations).getSingle()).state, 'pending');
    } finally {
      await publisher.stdin.close();
      try {
        final exitCode = await publisher.exitCode.timeout(const Duration(seconds: 10));
        expect(exitCode, 0, reason: await stderr);
      } finally {
        publisher.kill();
        await stdout.cancel();
      }
    }
    expect(await recovered, 1);
    expect(await targetStore.fileFor(ownership.first['path'] as String).exists(), isFalse);
    expect(await File(lockPath).exists(), isTrue);
    await restarted.importPortableBackup(text, operationId: 'interrupted');
    expect(
        (await target.select(target.backupRestoreOperations).get())
            .single
            .state,
        'committed');
  });

  test(
      'bad hashes, traversal, missing/duplicate manifests, versions and malformed snapshot reject before mutation',
      () async {
    final text = await seed();
    await targetApi.createCard({'name': 'keep'});
    final before = await targetApi.exportAll();
    final mutations = <void Function(Map<String, dynamic>)>[
      (p) => p['packageVersion'] = 99,
      (p) => p['resources'][0]['sha256'] = '0' * 64,
      (p) => p['resources'][0]['path'] = '../outside.png',
      (p) => p['resources'][0]['size'] = maxBackupResourceBytes + 1,
      (p) => p['resources'][0]['type'] = 'image/unknown',
      (p) => (p['resources'] as List).removeLast(),
      (p) => (p['resources'] as List).add(p['resources'][0]),
      (p) => (p['snapshot']['cards'] as List).add(p['snapshot']['cards'][0]),
      (p) =>
          p['snapshot']['card_revisions'][0]['archiveId'] = 'missing-archive',
      (p) => p['snapshot']['card_file_operations'][0]['paths'] =
          '["covers/old.png"]',
    ];
    for (var index = 0; index < mutations.length; index++) {
      final bad = jsonDecode(text) as Map<String, dynamic>;
      mutations[index](bad);
      await expectLater(
          targetApi.importPortableBackup(jsonEncode(bad),
              operationId: 'bad_$index'),
          throwsA(anything));
      expect(await targetApi.exportAll(), before);
    }
    expect(await Directory('${targetStore.rootDir}/assets').exists(), isFalse);
  });

  test(
      'resource budgets reject count/total overflow without binary allocation; single limit matches 32 MiB import',
      () {
    expect(maxBackupResourceBytes, maxCardFileBytes);
    final zero = cardFileFingerprint([]);
    final resources = List.generate(
        3,
        (i) => {
              'id': 'r$i',
              'path': 'avatars/$i.png',
              'size': maxBackupResourceBytes,
              'sha256': zero,
              'type': 'image/png',
              'base64': ''
            });
    final overflow = {
      'packageVersion': 1,
      'snapshot': {
        'version': 1,
        'cards': List.generate(
            3,
            (i) => {
                  'id': '$i',
                  'data': jsonEncode({'avatar': 'avatars/$i.png'})
                })
      },
      'resources': resources
    };
    expect(() => decodePortableBackup(jsonEncode(overflow)),
        throwsFormatException);
    overflow['resources'] =
        List.filled(maxBackupResources + 1, resources.first);
    expect(() => decodePortableBackup(jsonEncode(overflow)),
        throwsFormatException);
  });

  test(
      'missing and changed originals fail export; 17 MiB resource is supported',
      () async {
    await write(sourceStore, 'avatars/large.png', [1]);
    final handle = await sourceStore
        .fileFor('avatars/large.png')
        .open(mode: FileMode.write);
    await handle.truncate(17 * 1024 * 1024);
    await handle.close();
    await sourceApi
        .createCard({'name': 'large', 'avatar': 'avatars/large.png'});
    final text = await sourceApi.exportPortableBackup();
    await targetApi.importPortableBackup(text, operationId: 'large');
    final path = (await targetApi
        .getCard((await targetApi.listCards()).single.id))['avatar'];
    expect(await targetStore.fileFor(path).length(), 17 * 1024 * 1024);
    await sourceStore.deleteRelative('avatars/large.png');
    await expectLater(sourceApi.exportPortableBackup(), throwsStateError);
  });

  test(
      'old JSON remains supported and foreign restore journal cannot authorize local cleanup',
      () async {
    await targetApi.importBackupFile(
        '{"version":1,"cards":[{"id":"old","name":"old","data":"{}"}]}',
        operationId: 'old');
    expect((await targetApi.listCardRevisions('old')).single.sourceStatus,
        'legacy_no_original');
    final foreign = BackupRestoreOperation(
        id: 'foreign',
        fingerprint: cardFileFingerprint([]),
        state: 'pending',
        resources: jsonEncode([
          {
            'id': 'r0',
            'sourcePath': 'covers/foreign.png',
            'path': 'assets/artwork/restore_foreign_r0.png',
            'sha256': cardFileFingerprint([7]),
            'size': 1
          }
        ]),
        createdAt: DateTime.utc(2020));
    await write(targetStore, 'assets/artwork/restore_foreign_r0.png', [7]);
    final data =
        jsonDecode(await targetApi.exportAll()) as Map<String, dynamic>;
    data['backup_restore_operations'] = [foreign.toJson()];
    await targetApi.importAll(jsonEncode(data));
    expect(
        (await target.select(target.backupRestoreOperations).get())
            .single
            .state,
        'restored_history');
    expect(await targetApi.recoverBackupRestoreOperations(), 0);
    expect(
        await targetStore
            .fileFor('assets/artwork/restore_foreign_r0.png')
            .readAsBytes(),
        [7]);
  });

  test('unowned restore destination is rejected even for identical bytes',
      () async {
    final text = await seed();
    final package = decodePortableBackup(text);
    final resource = package.resources.first;
    final path =
        'assets/artwork/restore_unowned_${resource.id}.${resource.path.split('.').last}';
    await write(targetStore, path, resource.decode());
    final before = await targetApi.exportAll();
    await expectLater(
        targetApi.importPortableBackup(text, operationId: 'unowned'),
        throwsStateError);
    expect(await targetApi.exportAll(), before);
    expect(await targetStore.fileFor(path).readAsBytes(), resource.decode());
  });

  test(
      'pending cleanup preserves referenced or fingerprint-mismatched files and foreign history',
      () async {
    for (final id in ['referenced', 'mismatch', 'foreign']) {
      final path = 'assets/artwork/restore_${id}_r0.png';
      await write(targetStore, path, [7]);
      if (id == 'referenced') {
        await targetApi.createCard({'name': 'owner', 'avatar': path});
      }
      await target
          .into(target.backupRestoreOperations)
          .insert(BackupRestoreOperationsCompanion.insert(
              id: id,
              fingerprint: cardFileFingerprint([]),
              state: id == 'foreign' ? 'restored_history' : 'pending',
              resources: jsonEncode([
                {
                  'id': 'r0',
                  'sourcePath': 'avatars/source.png',
                  'path': path,
                  'sha256': cardFileFingerprint(id == 'mismatch' ? [8] : [7]),
                  'size': 1
                }
              ])));
    }
    expect(await targetApi.recoverBackupRestoreOperations(), 2);
    for (final id in ['referenced', 'mismatch', 'foreign']) {
      expect(
          await targetStore
              .fileFor('assets/artwork/restore_${id}_r0.png')
              .readAsBytes(),
          [7]);
    }
  });

  test(
      'lost response after real DB commit retains resources; same operation confirms without reapplying',
      () async {
    final text = await seed();
    await target.close();
    target = AppDatabase.forTesting(
        NativeDatabase.memory().interceptWith(_CommitResponseFailure()));
    targetApi = ApiClient.forDatabase(target, cardArtStore: targetStore);
    await expectLater(
        targetApi.importPortableBackup(text, operationId: 'lost_response'),
        throwsA(isA<BackupRestoreCommittedException>()));
    expect(
        (await target.select(target.backupRestoreOperations).get())
            .single
            .state,
        'committed');
    final before = await snapshot(targetApi);
    await targetApi.importPortableBackup(text, operationId: 'lost_response');
    expect(await snapshot(targetApi), before);
    final paths = backupResourceReferences(before).keys;
    for (final path in paths) {
      expect(await targetStore.fileFor(path).exists(), isTrue);
    }
  });

  Future<String> libraryBytes(ApiClient api) => api.exportAll();

  Set<String> rowIdentity(String exported) {
    final data = jsonDecode(exported) as Map<String, dynamic>;
    final ids = <String>{};
    for (final entry in data.entries) {
      if (entry.key == 'backup_restore_operations' || entry.value is! List) {
        continue;
      }
      for (final row in entry.value as List) {
        if (row is Map && row['id'] is String) {
          ids.add('${entry.key}:${row['id']}');
        }
      }
    }
    return ids;
  }

  Future<void> expectTargetUnchanged(String before) async {
    final after = await libraryBytes(targetApi);
    expect(after, before);
    expect(rowIdentity(after), rowIdentity(before));
  }

  test('corrupt JSON preview writes nothing', () async {
    await targetApi.createCard({'name': 'keep-me'});
    final before = await libraryBytes(targetApi);
    await expectLater(
        BackupTransfer(targetApi).preview('{'), throwsFormatException);
    await expectTargetUnchanged(before);
  });

  for (final (defect, diagnostic) in [
    ('old digest', 'expected 2, actual 1'),
    ('missing digest', 'missing v27 effectiveHistoryDigestVersion'),
    ('invalid digest version', 'invalid v27 effectiveHistoryDigestVersion'),
    ('missing manifest', 'incomplete v31 backup declaration'),
    ('missing scope', 'missing effective history scope'),
    ('mismatched digest', 'effective history identity mismatch'),
  ]) {
    test('v26 $defect is diagnosed before portable resource publication',
        () async {
      final package = jsonDecode(await seed()) as Map<String, dynamic>;
      final data = package['snapshot'] as Map<String, dynamic>;
      final scopes = data['effective_history_scopes'] as List;
      expect(package['resources'], isNotEmpty);
      switch (defect) {
        case 'old digest':
          data['effectiveHistoryDigestVersion'] = 1;
        case 'missing digest':
          data.remove('effectiveHistoryDigestVersion');
        case 'invalid digest version':
          data['effectiveHistoryDigestVersion'] = '2';
        case 'missing manifest':
          data.remove('effective_history_scopes');
        case 'missing scope':
          scopes.clear();
        case 'mismatched digest':
          scopes.single['digest'] = 'a' * 64;
      }
      await targetApi.createCard({'name': 'keep-me'});
      await write(targetStore, 'avatars/preexisting.png', [7, 8, 9]);
      final before = await libraryBytes(targetApi);
      final invalid = throwsA(isA<FormatException>()
          .having((e) => e.message, 'message', contains(diagnostic)));
      await expectLater(targetApi.importAll(jsonEncode(data)), invalid);
      final text = jsonEncode(package);
      await expectLater(BackupTransfer(targetApi).preview(text), invalid);
      await expectLater(
          targetApi.importPortableBackup(text, operationId: 'invalid'),
          invalid);
      await expectTargetUnchanged(before);
      expect(
          await target.select(target.backupRestoreOperations).get(), isEmpty);
      expect(await targetStore.fileFor('avatars/preexisting.png').readAsBytes(),
          [7, 8, 9]);
      expect(await Directory('${temp.path}/target/assets').exists(), isFalse);
    });
  }

  test('unknown packageVersion is rejected and writes nothing', () async {
    final package = jsonDecode(await seed()) as Map<String, dynamic>;
    package['packageVersion'] = 9;
    await targetApi.createCard({'name': 'keep-me'});
    final before = await libraryBytes(targetApi);
    await expectLater(BackupTransfer(targetApi).preview(jsonEncode(package)),
        throwsFormatException);
    await expectTargetUnchanged(before);
  });

  test('unknown formatVersion is rejected and writes nothing', () async {
    final package = jsonDecode(await seed()) as Map<String, dynamic>;
    (package['snapshot'] as Map<String, dynamic>)['formatVersion'] = 9;
    await targetApi.createCard({'name': 'keep-me'});
    final before = await libraryBytes(targetApi);
    Object? error;
    try {
      await BackupTransfer(targetApi).preview(jsonEncode(package));
    } catch (caught) {
      error = caught;
    }
    expect(error, isNotNull);
    expect(error is FormatException, isFalse);
    expect('$error'.contains('unsupported backup format version'), isTrue);
    await expectTargetUnchanged(before);
  });

  test('declared length above 128 MiB is rejected without a real package',
      () async {
    final transfer = BackupTransfer(targetApi);
    expect(() => transfer.ensureWithinLimit(maxBackupPackageBytes + 1),
        throwsFormatException);
    expect(() => transfer.ensureWithinLimit(maxBackupPackageBytes),
        returnsNormally);
    expect(await targetApi.listCards(), isEmpty);
  });

  test('preview validates on a disposable database and does not write',
      () async {
    final text = await seed();
    await targetApi.createCard({'name': 'still-here'});
    final before = await libraryBytes(targetApi);
    final preview = await BackupTransfer(targetApi).preview(text);
    await expectTargetUnchanged(before);
    expect(preview.packageVersion, 1);
    expect(preview.formatVersion, 7);
    expect(preview.resourceCount, 5);
    expect(preview.resourceBytes, greaterThan(0));
    expect(preview.tableRowCounts, isNotEmpty);
    expect(preview.includesTurnJournal, isTrue);
    expect(preview.targetLibraryNonEmpty, isTrue);
  });

  test('startup still attempts backup recovery after card recovery fails', () async {
    final fault = _CardRecoveryReadFailure();
    final db = AppDatabase.forTesting(
        NativeDatabase.memory().interceptWith(fault));
    addTearDown(db.close);
    await recoverBusinessFiles(ApiClient.forDatabase(db, cardArtStore: targetStore));
    expect(fault.cardRecoveryAttempted, isTrue);
    expect(fault.backupRecoveryAttempted, isTrue);
  });

  test('preview and restore can replace a library that cannot export', () async {
    final text = await seed();
    await target.into(target.conversations).insert(ConversationsCompanion.insert(
          id: 'broken-target',
          memberIds: const Value('["missing-card"]'),
          memoryScope: const Value('independent'),
        ));
    await expectLater(targetApi.exportAll(), throwsFormatException);

    final transfer = BackupTransfer(targetApi);
    final preview = await transfer.preview(text);
    expect(preview.targetLibraryNonEmpty, isTrue);
    await transfer.restore(utf8.encode(text));
    expect((await target.select(target.conversations).get()).map((c) => c.id),
        isNot(contains('broken-target')));
    expect(await targetApi.listCards(), isNotEmpty);
    expect(jsonDecode(await targetApi.exportAll())['formatVersion'], 7);
  });

  test('empty library import keeps the package row identity', () async {
    final text = await seed();
    final sourceIds = rowIdentity(await libraryBytes(sourceApi));
    expect(await targetApi.listCards(), isEmpty);
    final preview = await BackupTransfer(targetApi).preview(text);
    expect(preview.targetLibraryNonEmpty, isFalse);
    await BackupTransfer(targetApi).restore(utf8.encode(text));
    expect(await targetApi.listCards(), isNotEmpty);
    final restored = rowIdentity(await libraryBytes(targetApi));
    expect(restored, sourceIds);
  });

  test('importing the same package twice does not duplicate rows', () async {
    final text = await seed();
    final bytes = utf8.encode(text);
    final transfer = BackupTransfer(targetApi);
    await transfer.restore(bytes);
    final once = (await targetApi.listCards()).map((card) => card.id).toList();
    await transfer.restore(bytes);
    final twice = (await targetApi.listCards()).map((card) => card.id).toList();
    expect(twice, once);
    await BackupTransfer(targetApi).restore(bytes);
    expect((await targetApi.listCards()).map((card) => card.id).toList(), once);
  });

  test('non-empty overwrite leaves no previous library row', () async {
    final text = await seed();
    final old = await targetApi.createCard({'name': 'old-row-b1'});
    final oldId = old['id'] as String;
    expect(await targetApi.listCards(), isNotEmpty);
    final preview = await BackupTransfer(targetApi).preview(text);
    expect(preview.targetLibraryNonEmpty, isTrue);
    await BackupTransfer(targetApi).restore(utf8.encode(text));
    final ids = (await targetApi.listCards()).map((card) => card.id);
    expect(ids, isNot(contains(oldId)));
    expect(ids, isNotEmpty);
  });

  test('export then import keeps row identity and the resource manifest',
      () async {
    final text = await seed();
    final sourcePackage = decodePortableBackup(text);
    await BackupTransfer(targetApi).restore(utf8.encode(text));
    final exported = await targetApi.exportPortableBackup();
    final restored = decodePortableBackup(exported);
    String manifest(PortableBackupPackage package) {
      final lines = [
        for (final item in package.resources) '${item.fingerprint}:${item.size}'
      ]..sort();
      return lines.join('\n');
    }

    expect(manifest(restored), manifest(sourcePackage));
    expect(restored.resources, hasLength(sourcePackage.resources.length));
    Map<String, int> counts(PortableBackupPackage package) => {
          for (final entry in package.snapshot.entries)
            if (entry.key != 'backup_restore_operations' && entry.value is List)
              entry.key: (entry.value as List).length
        };
    expect(counts(restored), counts(sourcePackage));
    expect(rowIdentity(await libraryBytes(targetApi)),
        rowIdentity(await libraryBytes(sourceApi)));
  });

  test('keystore sentinel stays out of the package while session model travels',
      () async {
    const sentinel = 'sentinel-b1-secret';
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    await KeyStore.write('b1', sentinel);
    await KeyStore.writeBaseUrl('b1', 'https://example.invalid/$sentinel');
    await KeyStore.writeDefaultModel(sentinel);
    await KeyStore.writeCustomProvidersStrict([sentinel]);
    await KeyStore.writeProviderLabelStrict('b1', sentinel);
    await KeyStore.writeModelEntriesStrict([
      {
        'id': sentinel,
        'provider': 'b1',
        'model': sentinel,
        'enabled': true,
      }
    ]);
    await KeyStore.writeGlobalParamsStrict(
        '{"temperature":0,"note":"$sentinel"}');
    await KeyStore.writePref('theme_mode', sentinel);
    await KeyStore.writePref('theme_color', sentinel);
    await KeyStore.writePref('theme_text_scale', sentinel);
    await KeyStore.writePref('chat_reading', sentinel);
    await KeyStore.writePref('chat_style', sentinel);
    expect(await KeyStore.readApiKeyStrict('b1') == sentinel, isTrue);
    expect(await KeyStore.readPref('theme_mode') == sentinel, isTrue);
    await seed();
    final cardId = (await sourceApi.listCards()).first.id;
    final session = await sourceApi.createSession(
        mode: 'single',
        memberIds: [cardId],
        name: 'b1-session',
        modelOverride: 'library-model-b1');
    await sourceApi.updateChatParams(
        session.id, const ChatParams(maxTokens: 321));
    final package = await BackupTransfer(sourceApi).exportPackage();
    expect(_utf8Contains(package, sentinel), isFalse);
    final snapshot =
        (jsonDecode(package) as Map<String, dynamic>)['snapshot'] as Map;
    final conversations = (snapshot['conversations'] as List).cast<Map>();
    final match = conversations.any((row) =>
        row['model_override'] == 'library-model-b1' &&
        row['params'].toString().contains('"max_tokens":321'));
    expect(match, isTrue);
  });

  test('in-transaction failure rolls back library rows', () async {
    final text = await seed();
    await target.close();
    final interceptor = _TransactionRollback();
    target = AppDatabase.forTesting(
        NativeDatabase.memory().interceptWith(interceptor));
    targetApi = ApiClient.forDatabase(target, cardArtStore: targetStore);
    final kept = await targetApi.createCard({'name': 'keep-me'});
    final keptId = kept['id'] as String;
    final before = await libraryBytes(targetApi);
    await expectLater(BackupTransfer(targetApi).restore(utf8.encode(text)),
        throwsA(isA<StateError>()));
    expect(interceptor.thrown, isTrue);
    expect((await targetApi.listCards()).map((card) => card.id), [keptId]);
    final after = await libraryBytes(targetApi);
    expect(rowIdentity(after), rowIdentity(before));
    final afterData = jsonDecode(after) as Map<String, dynamic>;
    final beforeData = jsonDecode(before) as Map<String, dynamic>;
    afterData.remove('backup_restore_operations');
    beforeData.remove('backup_restore_operations');
    expect(afterData, beforeData);
  });

  test(
      'committed interrupt stays committed, recover leaves it, and the same file confirms',
      () async {
    final text = await seed();
    await target.close();
    target = AppDatabase.forTesting(
        NativeDatabase.memory().interceptWith(_CommitResponseFailure()));
    targetApi = ApiClient.forDatabase(target, cardArtStore: targetStore);
    final transfer = BackupTransfer(targetApi);
    await expectLater(transfer.restore(utf8.encode(text)),
        throwsA(isA<BackupRestoreCommittedException>()));
    expect(
        (await target.select(target.backupRestoreOperations).get())
            .single
            .state,
        'committed');
    expect(await transfer.recover(), 0);
    expect(
        (await target.select(target.backupRestoreOperations).get())
            .single
            .state,
        'committed');
    final before = await snapshot(targetApi);
    await transfer.restore(utf8.encode(text));
    expect(await snapshot(targetApi), before);
  });
}

bool _utf8Contains(String haystack, String needle) {
  final bytes = utf8.encode(haystack);
  final token = utf8.encode(needle);
  if (token.isEmpty || bytes.length < token.length) {
    return false;
  }
  for (var index = 0; index + token.length <= bytes.length; index++) {
    var same = true;
    for (var offset = 0; offset < token.length; offset++) {
      if (bytes[index + offset] != token[offset]) {
        same = false;
        break;
      }
    }
    if (same) {
      return true;
    }
  }
  return false;
}

class _TransactionRollback extends QueryInterceptor {
  bool thrown = false;

  @override
  Future<void> runCustom(
      QueryExecutor executor, String sql, List<Object?> args) {
    if (!thrown && sql.toUpperCase().contains('DELETE FROM')) {
      thrown = true;
      throw StateError('injected transaction failure');
    }
    return super.runCustom(executor, sql, args);
  }
}
