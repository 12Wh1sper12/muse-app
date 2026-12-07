import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:muse_app/api.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/chat/worldbook_snapshot.dart';
import 'package:muse_app/core/chat/worldbook_source_policy.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/prompt.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/worldbook.dart';

import 'card_foundation_test.dart' show cardPng;
import 'support/pre_v26_memory_schema.dart';

class _FaultStore extends CardArtStore {
  final String point;
  bool enabled = true;
  _FaultStore(super.rootDir, this.point);
  @override
  Future<void> publish(
      String operationId, String relativePath, Uint8List bytes) async {
    if (!enabled) return super.publish(operationId, relativePath, bytes);
    if (point == 'stage_write' || point == 'digest' || point == 'rename') {
      if (point != 'stage_write') {
        final stage = fileFor('staging/$operationId.part');
        await stage.parent.create(recursive: true);
        await stage.writeAsBytes(point == 'digest' ? [1, 2] : bytes);
      }
      throw FileSystemException('synthetic $point');
    }
    await super.publish(operationId, relativePath, bytes);
    throw const FileSystemException('synthetic before DB');
  }

  @override
  Future<void> deleteRelative(String path) async {
    if (enabled && point == 'cleanup') {
      throw const FileSystemException('synthetic cleanup');
    }
    await super.deleteRelative(path);
  }
}

class _CleanupFaultStore extends CardArtStore {
  bool fail = true;
  _CleanupFaultStore(super.rootDir);
  @override
  Future<void> deleteRelative(String path) async {
    if (fail) {
      throw const FileSystemException('synthetic cleanup after DB rollback');
    }
    await super.deleteRelative(path);
  }
}

class _DeleteRace extends QueryInterceptor {
  Future<void> Function()? addReference;
  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String statement, List<Object?> args) async {
    final callback = addReference;
    if (callback != null && statement.contains('conversations')) {
      addReference = null;
      await callback();
    }
    return executor.runSelect(statement, args);
  }
}

class _ReceiptFault extends QueryInterceptor {
  bool armed = false;
  bool enabled = true;
  @override
  Future<int> runUpdate(
      QueryExecutor executor, String statement, List<Object?> args) async {
    final result = await executor.runUpdate(statement, args);
    if (enabled &&
        statement.contains('card_file_operations') &&
        args.contains('committed')) {
      armed = true;
    }
    return result;
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String statement, List<Object?> args) {
    if (enabled && armed && statement.contains('card_file_operations')) {
      enabled = false;
      throw StateError('synthetic lost import receipt');
    }
    return executor.runSelect(statement, args);
  }
}

class _FailingMigrator extends Migrator {
  _FailingMigrator(super.database);
  @override
  Future<void> addColumn(TableInfo table, GeneratedColumn column) {
    if (column.name == 'worldbook_source_policy') {
      throw StateError('synthetic migration second-column failure');
    }
    return super.addColumn(table, column);
  }
}

class _MigrationFailureDatabase extends AppDatabase {
  _MigrationFailureDatabase(super.executor) : super.forTesting();
  @override
  MigrationStrategy get migration {
    final base = super.migration;
    return MigrationStrategy(
        onCreate: base.onCreate,
        beforeOpen: base.beforeOpen,
        onUpgrade: (m, from, to) =>
            base.onUpgrade(_FailingMigrator(this), from, to));
  }
}

void main() {
  late AppDatabase db;
  late ApiClient api;
  late Directory temp;
  String raw({String content = 'EMBEDDED_ONLY', int count = 1}) => jsonEncode({
        'spec': 'chara_card_v2',
        'name': 'Synthetic R1',
        'character_book': {
          'entries': [
            for (var i = 0; i < count; i++)
              {'uid': i, 'content': content, 'constant': true}
          ]
        },
      });
  Future<String> import(String value, String operation,
      {String format = 'json'}) async {
    final preview = await api.previewCardImport(
        format == 'png' ? cardPng(value) : utf8.encode(value), 'r1.$format');
    return (await api.confirmCardImport(preview, operationId: operation)).id;
  }

  Future<void> record(String name, Map<String, dynamic> data) async {
    final directory = Platform.environment['R1_EVIDENCE_EXPORT'];
    if (directory == null) return;
    await Directory(directory).create(recursive: true);
    await File('$directory/$name.json').writeAsString(
        const JsonEncoder.withIndent('  ')
            .convert({'synthetic': true, ...data}));
  }

  Future<TurnWorldbookSnapshot> freeze(String sid, String operation) async {
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    final scope = await GenerationWorldbookScope.resolve(db, sid);
    return TurnWorldbookSnapshot.create(db,
        operationId: operation,
        sessionId: sid,
        storyLineId: 'main',
        novelId: row.novelId,
        operationKind: 'generate',
        anchorType: 'user_message',
        anchorMessageId: null,
        anchorVersion: null,
        scope: scope,
        bindings: activeBindings(row),
        sessionMatched: scanWorldbook(scope.sessionEntries(), ''),
        sessionStateBefore: {},
        sessionStateAfter: {},
        characterScans: {});
  }

  setUp(() async {
    await Engine.initForTesting();
    db = Engine.instance.db;
    temp = await Directory.systemTemp.createTemp('muse_r1_synthetic_');
    api = ApiClient.forDatabase(db, cardArtStore: CardArtStore(temp.path),
        strictSessionAllowed: (_) => false);
  });
  tearDown(() async {
    Engine.reset();
    await temp.delete(recursive: true);
  });

  for (final format in ['json', 'png']) {
    for (final version in [2, 3]) {
      test(
          '$format V$version creates independent managed book and preserves original',
          () async {
        final input = version == 2
            ? raw()
            : jsonEncode({'spec': 'chara_card_v3', 'data': jsonDecode(raw())});
        final id = await import(input, 'import', format: format);
        final source = (await api.listCardRevisions(id)).single;
        final managed = await api.cardManagedWorldbookId(id);
        expect(managed, isNotNull);
        expect(source.characterBookWorldbookId, managed);
        expect(jsonDecode(source.data)['character_book'],
            jsonDecode(raw())['character_book']);
        expect((await db.select(db.cardArchives).get()).single.rawJson, input);
        final file =
            (await db.select(db.cardArchives).get()).single.originalPath;
        expect(await CardArtStore(temp.path).fileFor(file).readAsBytes(),
            format == 'png' ? cardPng(input) : utf8.encode(input));
        expect(
            (await api.inspectManagedWorldbooks(
                    const WorldbookManagementScope.global()))
                .single
                .id,
            managed);
      });
    }
  }
  for (final book in [
    null,
    {'entries': []},
    {'entries': null},
    {'name': 'empty metadata'}
  ]) {
    test('empty book $book keeps original import behavior', () async {
      await import(
          jsonEncode(
              {'name': 'empty', if (book != null) 'character_book': book}),
          'empty');
      expect(await db.select(db.worldbooks).get(), isEmpty);
    });
  }
  const nativeFields = <String, Object>{
    'content': 'native content',
    'keys': ['trigger'],
    'key': ['trigger'],
    'secondary_keys': ['second'],
    'keysecondary': ['second'],
    'enabled': false,
    'constant': true,
    'selective': true,
    'selectiveLogic': 3,
    'probability': 40,
    'scan_depth': 1,
    'order': 10,
    'insertion_order': 10,
    'sticky': 2,
    'cooldown': 2,
    'delay': 1,
    'group': 'native',
    'groupOverride': true,
    'groupWeight': 30,
    'ignoreBudget': true,
  };
  for (final field in nativeFields.entries) {
    test(
        'imported native ${field.key} retains scanner behavior and final state over three scans',
        () async {
      final entry = {
        'uid': 1,
        'keys': ['trigger'],
        'content': 'NATIVE',
        field.key: field.value
      };
      if (field.key == 'key') entry.remove('keys');
      final card = await import(
          jsonEncode({
            'name': 'native',
            'character_book': {
              'entries': [entry]
            }
          }),
          'native');
      final session =
          await api.createSession(mode: 'single', memberIds: [card]);
      final scope = await GenerationWorldbookScope.resolve(db, session.id);
      expect(scope.sessionEntries(), [entry]);
      final originalState = <String, dynamic>{},
          importedState = <String, dynamic>{};
      for (var scan = 0; scan < 3; scan++) {
        final baseline =
            scanWorldbook([Map<String, dynamic>.from(entry)], 'trigger second',
                state: originalState,
                random: Random(scan),
                chatMessages: [
                  {'content': 'trigger second'}
                ]);
        final managed = scanWorldbook(scope.sessionEntries(), 'trigger second',
            state: importedState,
            random: Random(scan),
            chatMessages: [
              {'content': 'trigger second'}
            ]);
        expect(managed, baseline);
        expect(importedState, originalState);
      }
    });
  }
  test(
      'unsupported ST position and depth are preserved while runtime uses Muse default slot',
      () async {
    final card = await import(
        jsonEncode({
          'name': 'ST synthetic',
          'character_book': {
            'entries': [
              {
                'content': 'DEFAULT_SLOT',
                'constant': true,
                'position': 4,
                'depth': 200,
                'case_sensitive': true,
                'useProbability': false,
                'extensions': {'script': 'synthetic inert text'}
              }
            ]
          }
        }),
        'st');
    final session = await api.createSession(mode: 'single', memberIds: [card]);
    final scope = await GenerationWorldbookScope.resolve(db, session.id);
    final entry = scope.sessionEntries().single;
    expect(entry.containsKey('position'), false);
    expect(entry.containsKey('scan_depth'), false);
    expect(
        (jsonDecode(scope.books.single.entries) as List).single['position'], 4);
    expect(
        jsonEncode(buildMessages(
            scope.cards[card]!, scanWorldbook(scope.sessionEntries(), ''), [])),
        contains('DEFAULT_SLOT'));
  });
  for (final entry in [
    1,
    null,
    'bad',
    true,
    [1]
  ]) {
    test('non-object entry $entry rejects before persistent effects', () async {
      await expectLater(
          import(
              jsonEncode({
                'name': 'bad',
                'character_book': {
                  'entries': [{}, entry]
                }
              }),
              'bad'),
          throwsA(isA<FormatException>()));
      expect(await db.select(db.characterCards).get(), isEmpty);
      expect(await db.select(db.cardRevisions).get(), isEmpty);
      expect(await db.select(db.worldbooks).get(), isEmpty);
      expect(await db.select(db.cardFileOperations).get(), isEmpty);
      expect(await temp.list().toList(), isEmpty);
    });
  }
  test(
      'raw unknown JSON representations survive managed book and immutable revision',
      () async {
    const entries =
        r'[{"content":"世界\\\"\u263a","constant":true,"extensions":{"map":{"big":123456789012345678901234567890,"n":1.2300e+012,"list":[null,true,{"unicode":"青绫"}]}},"position":4,"depth":99,"case_sensitive":true}]';
    const input = '{"name":"raw","character_book":{"entries":$entries}}';
    final id = await import(input, 'raw');
    expect((await db.select(db.worldbooks).get()).single.entries, entries);
    expect((await api.listCardRevisions(id)).single.data, contains(entries));
    expect((await db.select(db.cardArchives).get()).single.rawJson, input);
  });
  test('empty native labels stay unchanged in managed projection', () async {
    const entries =
        '[{"name":"visible","comment":"","title":"","content":"text","extensions":{"literal":1.20e+003}}]';
    const input = '{"name":"labels","character_book":{"entries":$entries}}';
    final card = await import(input, 'labels');
    final managed = (await db.select(db.worldbooks).get()).single.entries;
    expect(managed, entries);
    expect((await api.listCardRevisions(card)).single.data, contains(entries));
    expect((await db.select(db.cardArchives).get()).single.rawJson, input);
  });
  test(
      'raw embedded numeric literals survive novel card copy, card revision and portable restore',
      () async {
    const entries =
        '[{"content":"raw","extensions":{"big":123456789012345678901234567890,"exponent":1.2300e+012}}]';
    const input = '{"name":"raw copy","character_book":{"entries":$entries}}';
    final card = await import(input, 'raw-copy');
    final original = (await api.listCardRevisions(card)).single;
    final novel = await api.createNovel(name: 'raw synthetic novel', data: {});
    final privateCard = await api.referenceWritingCharacter(
        novelId: novel, sourceCardId: card, sourceRevisionId: original.id);
    expect((await api.listCardRevisions(privateCard)).single.data,
        contains(entries));
    await api.updateCard(card, {'description': 'unrelated edit'});
    expect((await api.listCardRevisions(card)).last.data, contains(entries));
    expect(await import(input, 'raw-copy-alias'), card);
    final portable = await api.exportPortableBackup();
    await api.importPortableBackup(portable, operationId: 'restore_raw');
    expect(
        (await api.listCardRevisions(card))
            .every((revision) => revision.data.contains(entries)),
        true);
    expect((await api.listCardRevisions(privateCard)).single.data,
        contains(entries));
    expect((await db.select(db.worldbooks).get()).single.entries, entries);
    expect((await db.select(db.cardArchives).get()).single.rawJson, input);
    expect(await import(input, 'raw-copy'), card);
  });
  test(
      'unrepresentable number reports precise path before any persistent effect',
      () async {
    await expectLater(
        import(
            '{"name":"overflow","character_book":{"entries":[{"extensions":{"value":1e999}}]}}',
            'overflow'),
        throwsA(isA<FormatException>().having((e) => e.message, 'location',
            contains('character_book.entries[0].extensions.value'))));
    expect(await db.select(db.cardFileOperations).get(), isEmpty);
    expect(await temp.list().toList(), isEmpty);
  });
  for (final state in [
    'legacy_same',
    'legacy_other',
    'bound_unstarted',
    'bound_started'
  ]) {
    test(
        'import new identity leaves $state session and existing card revision unchanged',
        () async {
      final old = (await api.createCard({
        'name': 'existing',
        'character_book': {
          'entries': [
            {'content': 'OLD', 'constant': true}
          ]
        }
      }))['id'] as String;
      final other = (await api.createCard({'name': 'other'}))['id'] as String;
      final session = await api.createSession(
          mode: 'single', memberIds: [state == 'legacy_other' ? other : old]);
      if (state.startsWith('legacy')) {
        await (db.update(db.conversations)
              ..where((t) => t.id.equals(session.id)))
            .write(const ConversationsCompanion(
                memberRevisions: Value(null),
                memoryScope: Value('legacy'),
                worldbookSourcePolicy: Value(null)));
      }
      if (state == 'bound_started') {
        await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'synthetic', sessionId: session.id, role: 'user'));
      }
      final before = await (db.select(db.conversations)
            ..where((t) => t.id.equals(session.id)))
          .getSingle();
      final oldRevisions = await api.listCardRevisions(old);
      final input = jsonDecode(raw()) as Map<String, dynamic>;
      input['id'] = old;
      final imported = await import(jsonEncode(input), 'new_identity');
      expect(imported, isNot(old));
      expect(await api.listCardRevisions(old), oldRevisions);
      expect(
          await (db.select(db.conversations)
                ..where((t) => t.id.equals(session.id)))
              .getSingle(),
          before);
      expect(await import(jsonEncode(input), 'new_identity'), imported);
      expect(
          await (db.select(db.conversations)
                ..where((t) => t.id.equals(session.id)))
              .getSingle(),
          before);
    });
  }
  for (final entry in [
    r'{"content":"a","content":"b"}',
    r'{"content":1}',
    r'{"keys":[1]}',
    r'{"keys":["a"],"key":["b"]}',
    r'{"probability":"bad"}',
    r'{"selectiveLogic":9}',
    r'{"extensions":{"duplicate":1,"duplicate":2}}'
  ]) {
    test('ambiguous or invalid entry $entry rejects before operation',
        () async {
      await expectLater(
          import('{"name":"bad","character_book":{"entries":[$entry]}}', 'bad'),
          throwsA(anything));
      expect(await db.select(db.cardFileOperations).get(), isEmpty);
      expect(await db.select(db.worldbooks).get(), isEmpty);
    });
  }
  test(
      'fingerprint and operation retries preserve managed edits and avoid duplicate revisions',
      () async {
    final id = await import(raw(), 'first');
    final bookId = (await api.cardManagedWorldbookId(id))!;
    await (db.update(db.worldbooks)..where((t) => t.id.equals(bookId))).write(
        const WorldbooksCompanion(
            entries: Value('[{"content":"USER_EDIT","constant":true}]')));
    expect(await import(raw(), 'first'), id);
    expect(await import(raw(), 'second'), id);
    expect(await db.select(db.cardRevisions).get(), hasLength(1));
    expect(await db.select(db.worldbooks).get(), hasLength(1));
    expect((await db.select(db.worldbooks).get()).single.entries,
        contains('USER_EDIT'));
    final other = await import('${raw()} ', 'different_fingerprint');
    expect(other, isNot(id));
    expect(await api.cardManagedWorldbookId(other), isNot(bookId));
    expect(await db.select(db.worldbooks).get(), hasLength(2));
  });
  test('historical embedded import has zero-effect typed migration result',
      () async {
    final id = await import(raw(), 'first');
    await db.customStatement(
        'UPDATE card_revisions SET character_book_worldbook_id = NULL');
    final before = await db.select(db.cardFileOperations).get();
    await expectLater(
        import(raw(), 'second'),
        throwsA(isA<CardImportException>().having((e) => e.problem, 'problem',
            CardImportProblem.historicalEmbeddedBookNeedsMigration)));
    expect(await db.select(db.cardFileOperations).get(), before);
    expect(await db.select(db.characterCards).get(), hasLength(1));
    expect((await api.listCardRevisions(id)).single.characterBookWorldbookId,
        isNull);
  });
  test(
      'independent replacement excludes exact embedded source from scanner and final prompt',
      () async {
    final id = await import(raw(), 'card');
    final bookId = (await api.cardManagedWorldbookId(id))!;
    await (db.update(db.worldbooks)..where((t) => t.id.equals(bookId))).write(
        const WorldbooksCompanion(
            entries: Value('[{"content":"MANAGED_ONLY","constant":true}]')));
    final other = (await api.createCard({
      'name': 'same name',
      'character_book': {
        'entries': [
          {'content': 'OTHER_EMBEDDED', 'constant': true}
        ]
      }
    }))['id'] as String;
    await api.updateCard(id, {
      'worldbook_ids': [bookId]
    });
    final session = await api.createSession(mode: 'group', memberIds: [
      id,
      other
    ], worldbookIds: [
      bookId
    ], worldbook: [
      {'content': 'SESSION_EMBEDDED', 'constant': true}
    ]);
    final scope = await GenerationWorldbookScope.resolve(db, session.id);
    expect(scope.characterEntries(id), isEmpty);
    expect(scope.sessionEntries().where((e) => e['content'] == 'MANAGED_ONLY'),
        hasLength(1));
    expect(scope.characterEntries(other).single['content'], 'OTHER_EMBEDDED');
    final candidates = [
      ...scope.sessionEntries(),
      ...scope.characterEntries(id),
      ...scope.characterEntries(other)
    ];
    expect(candidates.where((e) => e['content'] == 'EMBEDDED_ONLY'), isEmpty);
    final matched = scanWorldbook(candidates, '');
    final prompt = jsonEncode(buildMessages(scope.cards[id]!, matched, []));
    expect(prompt, isNot(contains('EMBEDDED_ONLY')));
    for (final text in ['MANAGED_ONLY', 'OTHER_EMBEDDED', 'SESSION_EMBEDDED']) {
      expect(prompt, contains(text));
    }
    expect(scanWorldbook(candidates, '').length, matched.length);
  });
  test(
      'novel requires private selection and copied book is independently scoped',
      () async {
    final card = await import(raw(), 'card');
    final source = (await api.cardManagedWorldbookId(card))!;
    final novel = await api
        .createNovel(name: 'synthetic novel', data: {'mode': 'single'});
    await expectLater(api.createSessionFromNovel(novel, memberIds: [card]),
        throwsA(isA<WorldbookSourcePolicyException>()));
    expect(await db.select(db.conversations).get(), isEmpty);
    await expectLater(
        api.createSessionFromNovel(novel,
            memberIds: [card], managedBookSelections: {card: source}),
        throwsA(isA<WorldbookSourcePolicyException>()));
    final private =
        await api.copyGlobalWorldbookToNovel(novelId: novel, sourceId: source);
    final result = await api.createSessionFromNovel(novel,
        memberIds: [card], managedBookSelections: {card: private});
    final scope = await GenerationWorldbookScope.resolve(db, result.sessionId);
    expect(scope.books.single.id, private);
    expect(scope.books.single.novelId, novel);
    expect(scope.characterEntries(card), isEmpty);
    expect(scope.sessionEntries(), hasLength(1));
  });
  for (final independent in [false, true]) {
    test(
        'owner mismatch rejects new session atomically independent=$independent',
        () async {
      final card = await import(raw(), 'card');
      final source = (await api.cardManagedWorldbookId(card))!;
      final owner = await api.createNovel(name: 'owner', data: {});
      final other = await api.createNovel(name: 'other', data: {});
      final private = await api.copyGlobalWorldbookToNovel(
          novelId: owner, sourceId: source);
      await expectLater(
          api.createSession(
              mode: 'single',
              memberIds: [card],
              novelId: independent ? null : other,
              managedBookSelections: {card: private}),
          throwsA(isA<WorldbookSourcePolicyException>()));
      expect(await db.select(db.conversations).get(), isEmpty);
    });
  }
  test(
      'multi-role replacement shares one managed scope while distinct identical books both contribute',
      () async {
    final first = await import(raw(content: 'A_ORIGINAL'), 'first');
    final second = await import(raw(content: 'B_ORIGINAL'), 'second');
    final bookA = (await api.cardManagedWorldbookId(first))!;
    final bookB = (await api.cardManagedWorldbookId(second))!;
    await (db.update(db.worldbooks)..where((t) => t.id.isIn([bookA, bookB])))
        .write(const WorldbooksCompanion(
            name: Value('same name'),
            entries: Value('[{"constant":true,"content":"IDENTICAL"}]')));
    final session =
        await api.createSession(mode: 'group', memberIds: [first, second]);
    final scope = await GenerationWorldbookScope.resolve(db, session.id);
    expect(scope.characterEntries(first), isEmpty);
    expect(scope.characterEntries(second), isEmpty);
    expect(scope.sessionEntries().where((e) => e['content'] == 'IDENTICAL'),
        hasLength(2));
    expect(
        scope.sourcePolicy.replacements
            .map((item) => item['revisionId'])
            .toSet(),
        hasLength(2));
    final base = await api.inspectSessionWorldbooks(session.id);
    final shared = WorldbookSourcePolicy.replace([
      for (final replacement in scope.sourcePolicy.replacements)
        {...replacement, 'selectedWorldbookId': bookA}
    ]);
    await api.changeSessionWorldbookSources(
        sessionId: session.id,
        storyLineId: base.storyLineId,
        expectedSessionIdentity: base.identity,
        expectedRawManualIds: base.rawManualIds,
        expectedRawPolicy: base.rawSourcePolicy,
        finalWorldbookIds: [bookA],
        sourcePolicy: jsonEncode(shared.toJson()));
    final sharedScope = await GenerationWorldbookScope.resolve(db, session.id);
    expect(sharedScope.sessionEntries(), hasLength(1));
    expect(sharedScope.characterEntries(first), isEmpty);
    expect(sharedScope.characterEntries(second), isEmpty);
  });
  test(
      'synthetic 588-entry and 586-extension multi-role private snapshot retains complete content',
      () async {
    final entry = {
      'constant': true,
      'content': 'SYNTHETIC_LARGE',
      'extensions': {
        for (var i = 0; i < 586; i++)
          'field$i': {
            'nested': [
              null,
              'Unicode 青绫',
              {'flag': true}
            ]
          }
      }
    };
    final cardA =
        await import(raw(content: 'SYNTHETIC_588', count: 588), 'large_a');
    final cardB = await import(
        jsonEncode({
          'name': 'synthetic extensions',
          'character_book': {
            'entries': [entry]
          }
        }),
        'large_b');
    final novel =
        await api.createNovel(name: 'large synthetic', data: {'mode': 'group'});
    final selections = <String, String>{};
    for (final card in [cardA, cardB]) {
      selections[card] = await api.copyGlobalWorldbookToNovel(
          novelId: novel, sourceId: (await api.cardManagedWorldbookId(card))!);
    }
    final session = await api.createSessionFromNovel(novel,
        memberIds: [cardA, cardB], managedBookSelections: selections);
    final snapshot = await freeze(session.sessionId, 'large');
    expect(snapshot.serializedBytes, lessThan(worldbookSnapshotMaxBytes));
    final restored = snapshot.buildScope();
    expect(restored.sessionEntries(), hasLength(589));
    expect(restored.books.map((book) => book.novelId), everyElement(novel));
    expect(restored.sessionEntries().last['extensions'], entry['extensions']);
  });
  for (final fault in [
    'stage_write',
    'digest',
    'rename',
    'before_db',
    'cleanup'
  ]) {
    test(
        'filesystem $fault compensates separately from DB and retries same operation',
        () async {
      final store = _FaultStore(temp.path, fault);
      api = ApiClient.withCardArtStore(store);
      final input = File('${temp.path}/user-original.json');
      await input.writeAsString(raw());
      await expectLater(
          import(raw(), 'fault'), throwsA(isA<CardImportException>()));
      expect(await db.select(db.worldbooks).get(), isEmpty);
      expect(await db.select(db.cardRevisions).get(), isEmpty);
      expect(await db.select(db.cardArchives).get(), isEmpty);
      expect(await input.readAsString(), raw());
      if (fault == 'cleanup') {
        expect((await db.select(db.cardFileOperations).get()).single.state,
            'pending');
      }
      store.enabled = false;
      await api.recoverCardFileOperations();
      await import(raw(), 'fault');
      expect(await db.select(db.worldbooks).get(), hasLength(1));
      expect(await input.exists(), true);
    });
  }
  test(
      'revision insert failure rolls back managed book and archive then cleans private file',
      () async {
    await db.customStatement(
        "CREATE TRIGGER r1_fail BEFORE INSERT ON card_revisions BEGIN SELECT RAISE(ABORT, 'synthetic'); END");
    await expectLater(
        import(raw(), 'rollback'), throwsA(isA<CardImportException>()));
    expect(await db.select(db.worldbooks).get(), isEmpty);
    expect(await db.select(db.cardArchives).get(), isEmpty);
    expect(
        await CardArtStore(temp.path)
            .fileFor('assets/imports/rollback.json')
            .exists(),
        false);
    await db.customStatement('DROP TRIGGER r1_fail');
    await import(raw(), 'rollback');
    expect(await db.select(db.worldbooks).get(), hasLength(1));
  });
  test(
      'managed book insertion failure has distinct typed result and no partial card',
      () async {
    await db.customStatement(
        "CREATE TRIGGER r1_book_fail BEFORE INSERT ON worldbooks BEGIN SELECT RAISE(ABORT, 'synthetic'); END");
    await expectLater(
        import(raw(), 'bookfail'),
        throwsA(isA<CardImportException>().having((e) => e.problem, 'problem',
            CardImportProblem.managedBookCreationFailed)));
    expect(await db.select(db.cardArchives).get(), isEmpty);
    expect(await db.select(db.cardRevisions).get(), isEmpty);
    expect(await db.select(db.worldbooks).get(), isEmpty);
    expect(
        await CardArtStore(temp.path)
            .fileFor('assets/imports/bookfail.json')
            .exists(),
        false);
  });
  test(
      'DB rollback with failed disk cleanup retains owned pending artifact for recovery',
      () async {
    final store = _CleanupFaultStore(temp.path);
    api = ApiClient.withCardArtStore(store);
    await db.customStatement(
        "CREATE TRIGGER r1_rollback BEFORE INSERT ON card_revisions BEGIN SELECT RAISE(ABORT, 'synthetic'); END");
    await expectLater(
        import(raw(), 'cleanup'),
        throwsA(isA<CardImportException>().having(
            (e) => e.problem, 'problem', CardImportProblem.cleanupFailed)));
    expect(await db.select(db.worldbooks).get(), isEmpty);
    expect(await db.select(db.cardArchives).get(), isEmpty);
    expect(await db.select(db.cardRevisions).get(), isEmpty);
    expect(
        (await db.select(db.cardFileOperations).get()).single.state, 'pending');
    expect(await store.fileFor('assets/imports/cleanup.json').exists(), true);
    await record('rollback-cleanup-pending', {
      'worldbooks': 0,
      'archives': 0,
      'revisions': 0,
      'operation_state': 'pending',
      'private_file_exists': true
    });
    store.fail = false;
    await api.recoverCardFileOperations();
    expect(await store.fileFor('assets/imports/cleanup.json').exists(), false);
    await db.customStatement('DROP TRIGGER r1_rollback');
    await import(raw(), 'cleanup');
    expect(await db.select(db.worldbooks).get(), hasLength(1));
    await record('rollback-cleanup-recovered', {
      'worldbooks': 1,
      'operation_state':
          (await db.select(db.cardFileOperations).get()).single.state
    });
  });
  for (final validDigest in [false, true]) {
    test(
        'real staged artifact digest valid=$validDigest is checked before reuse',
        () async {
      final preview =
          await api.previewCardImport(utf8.encode(raw()), 'stage.json');
      await db.into(db.cardFileOperations).insert(
          CardFileOperationsCompanion.insert(
              id: 'stage',
              fingerprint: preview.fingerprint,
              requestKey: jsonEncode(['json', 'stage.json']),
              kind: 'import',
              state: 'pending',
              cardId: 'stage-card',
              revisionId: 'stage-revision',
              archiveId: const Value('stage-archive'),
              paths: '["assets/imports/stage.json"]'));
      final stage = CardArtStore(temp.path).fileFor('staging/stage.part');
      await stage.parent.create(recursive: true);
      await stage.writeAsBytes(validDigest ? preview.bytes : [1, 2]);
      final modified = DateTime.utc(2020);
      await stage.setLastModified(modified);
      if (!validDigest) {
        await expectLater(api.confirmCardImport(preview, operationId: 'stage'),
            throwsA(isA<CardImportFileException>()));
        expect(await stage.exists(), false);
        expect(await db.select(db.worldbooks).get(), isEmpty);
      }
      await api.confirmCardImport(preview, operationId: 'stage');
      if (validDigest) {
        expect(
            (await CardArtStore(temp.path)
                    .fileFor('assets/imports/stage.json')
                    .stat())
                .modified
                .toUtc(),
            modified);
      }
      expect(await db.select(db.worldbooks).get(), hasLength(1));
    });
  }
  test('unowned existing final artifact is never adopted or cleaned', () async {
    final file =
        CardArtStore(temp.path).fileFor('assets/imports/collision.json');
    await file.parent.create(recursive: true);
    await file.writeAsString(raw());
    await expectLater(import(raw(), 'collision'), throwsStateError);
    expect(await file.readAsString(), raw());
    expect(await db.select(db.cardFileOperations).get(), isEmpty);
  });
  test(
      'format2 freezes managed content and precise original identity with format1 compatibility',
      () async {
    final card = await import(raw(), 'card');
    final start = await api.startGameChat(
        operationId: 'session', cardId: card, opening: GameChatOpening.none);
    final snapshot = await freeze(start.sessionId, 'snapshot');
    expect(snapshot.formatVersion, 2);
    final original = jsonEncode(snapshot.buildScope().sessionEntries());
    await db.customStatement("UPDATE worldbooks SET entries = '[]'");
    await api.updateCard(card, {'name': 'live changed'});
    final session = await (db.select(db.conversations)
          ..where((t) => t.id.equals(start.sessionId)))
        .getSingle();
    final restored = await TurnWorldbookSnapshot.recover(db,
        sessionId: start.sessionId,
        storyLineId: 'main',
        expectedNovelId: null,
        expectedBindings: activeBindings(session),
        operationId: 'snapshot');
    expect(jsonEncode(restored.buildScope().sessionEntries()), original);
    // A real format1 row is created from its old envelope, without policy fields.
    final manifest = Map<String, dynamic>.from(snapshot.manifest)
      ..remove('formatVersion')
      ..remove('source_policy');
    final payload =
        jsonDecode(jsonEncode(snapshot.payload)) as Map<String, dynamic>;
    (payload['scope'] as Map).remove('revision_sources');
    final row = (await db.select(db.generationWorldbookSnapshots).get()).single;
    final legacy = row.copyWith(
        formatVersion: 1,
        sourceManifest: jsonEncode(manifest),
        payloadJson: jsonEncode(payload),
        digest: TurnWorldbookSnapshot.envelopeDigest(
            formatVersion: 1,
            manifest: manifest,
            payload: payload,
            operationId: row.operationId,
            sessionId: row.sessionId,
            storyLineId: row.storyLineId,
            novelId: row.novelId,
            anchorType: row.anchorType,
            anchorMessageId: row.anchorMessageId,
            anchorVersion: row.anchorVersion));
    expect(TurnWorldbookSnapshot.validateRow(legacy).formatVersion, 1);
  });
  for (final fault in [
    'json',
    'duplicate_json',
    'version',
    'missing',
    'type',
    'duplicate',
    'revision',
    'source',
    'selected',
    'mount'
  ]) {
    test(
        'policy $fault rejects resolver and member mutation without state changes',
        () async {
      final card = await import(raw(), 'card');
      final session = await api.createSession(mode: 'group', memberIds: [card]);
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals(session.id)))
          .getSingle();
      final policy =
          jsonDecode(row.worldbookSourcePolicy!) as Map<String, dynamic>;
      final replacement = (policy['replacements'] as List).single as Map;
      switch (fault) {
        case 'version':
          policy['version'] = 99;
        case 'missing':
          replacement.remove('sourceKind');
        case 'type':
          replacement['cardId'] = 3;
        case 'duplicate':
          (policy['replacements'] as List).add(Map.of(replacement));
        case 'revision':
          replacement['revisionId'] = 'wrong';
        case 'source':
          replacement['sourceWorldbookId'] = 'wrong';
        case 'selected':
          replacement['selectedWorldbookId'] = 'missing';
      }
      await (db.update(db.conversations)..where((t) => t.id.equals(session.id)))
          .write(ConversationsCompanion(
              worldbookSourcePolicy: Value(fault == 'json'
                  ? '{'
                  : fault == 'duplicate_json'
                      ? jsonEncode(policy).replaceFirst('{', '{"version":99,')
                      : jsonEncode(policy)),
              worldbookIds:
                  fault == 'mount' ? const Value('[]') : const Value.absent()));
      final before = await (db.select(db.conversations)
            ..where((t) => t.id.equals(session.id)))
          .getSingle();
      await expectLater(GenerationWorldbookScope.resolve(db, session.id),
          throwsA(isA<WorldbookSourcePolicyException>()));
      await expectLater(api.updateSessionMembers(session.id, []),
          throwsA(isA<WorldbookSourcePolicyException>()));
      expect(
          await (db.select(db.conversations)
                ..where((t) => t.id.equals(session.id)))
              .getSingle(),
          before);
    });
  }
  test(
      'manual unload refusal and atomic embedded restore preserve policy and mounts',
      () async {
    final card = await import(raw(), 'card');
    final session = await api.createSession(mode: 'group', memberIds: [card]);
    final base = await api.inspectSessionWorldbooks(session.id);
    await expectLater(
        api.changeSessionWorldbookMounts(
            sessionId: session.id,
            storyLineId: base.storyLineId,
            expectedSessionIdentity: base.identity,
            expectedRawManualIds: base.rawManualIds,
            addIds: [],
            removeIds: base.manualIds!),
        throwsA(isA<WorldbookSourcePolicyException>()));
    expect((await api.inspectSessionWorldbooks(session.id)).rawManualIds,
        base.rawManualIds);
    await expectLater(api.updateSessionMembers(session.id, []),
        throwsA(isA<WorldbookSourcePolicyException>()));
    await api.changeSessionWorldbookSources(
        sessionId: session.id,
        storyLineId: base.storyLineId,
        expectedSessionIdentity: base.identity,
        expectedRawManualIds: base.rawManualIds,
        expectedRawPolicy: base.rawSourcePolicy,
        finalWorldbookIds: [],
        sourcePolicy:
            jsonEncode(const WorldbookSourcePolicy.includeAll().toJson()));
    final restored = await GenerationWorldbookScope.resolve(db, session.id);
    expect(restored.sessionEntries(), isEmpty);
    expect(restored.characterEntries(card).single['content'], 'EMBEDDED_ONLY');
  });
  test(
      'atomic alternate global replacement and member removal require explicit final state',
      () async {
    final card = await import(raw(), 'card');
    final session = await api.createSession(mode: 'group', memberIds: [card]);
    final alternative = await api.saveWorldbook(name: 'another', entries: [
      {'constant': true, 'content': 'ALTERNATIVE'}
    ]);
    final base = await api.inspectSessionWorldbooks(session.id);
    final policy = WorldbookSourcePolicy.parse(base.rawSourcePolicy);
    final next = WorldbookSourcePolicy.replace([
      {...policy.replacements.single, 'selectedWorldbookId': alternative}
    ]);
    await api.changeSessionWorldbookSources(
        sessionId: session.id,
        storyLineId: base.storyLineId,
        expectedSessionIdentity: base.identity,
        expectedRawManualIds: base.rawManualIds,
        expectedRawPolicy: base.rawSourcePolicy,
        finalWorldbookIds: [alternative],
        sourcePolicy: jsonEncode(next.toJson()));
    expect(
        (await GenerationWorldbookScope.resolve(db, session.id))
            .sessionEntries()
            .single['content'],
        'ALTERNATIVE');
    await api.updateSessionMembers(session.id, [],
        finalWorldbookIds: [],
        sourcePolicy:
            jsonEncode(const WorldbookSourcePolicy.includeAll().toJson()));
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(session.id)))
        .getSingle();
    expect(row.memberIds, '[]');
    expect(row.worldbookIds, '[]');
  });
  test(
      'new managed member requires explicit source choice and include_all choice succeeds',
      () async {
    final old = (await api.createCard({'name': 'old'}))['id'] as String;
    final managed = await import(raw(), 'card');
    final session = await api.createSession(mode: 'group', memberIds: [old]);
    await expectLater(api.updateSessionMembers(session.id, [old, managed]),
        throwsA(isA<WorldbookSourcePolicyException>()));
    expect(await api.getSessionMembers(session.id), [old]);
    await api.updateSessionMembers(session.id, [old, managed],
        sourcePolicy:
            jsonEncode(const WorldbookSourcePolicy.includeAll().toJson()),
        finalWorldbookIds: []);
    expect(
        (await GenerationWorldbookScope.resolve(db, session.id))
            .characterEntries(managed),
        hasLength(1));
  });
  test(
      'historical managed revision blocks deletion after current revision changes',
      () async {
    final card = await import(raw(), 'card');
    final book = (await api.cardManagedWorldbookId(card))!;
    await api.updateCard(card, {
      'character_book': {'entries': []}
    });
    expect(await api.cardManagedWorldbookId(card), isNull);
    await expectLater(api.deleteWorldbook(book), throwsStateError);
    expect(await db.select(db.worldbooks).get(), hasLength(1));
  });
  test(
      'private selected policy and corrupted policy safely block managed deletion',
      () async {
    final card = await import(raw(), 'card');
    final source = (await api.cardManagedWorldbookId(card))!;
    final novel = await api.createNovel(name: 'synthetic', data: {});
    final private =
        await api.copyGlobalWorldbookToNovel(novelId: novel, sourceId: source);
    final session = await api.createSessionFromNovel(novel,
        memberIds: [card], managedBookSelections: {card: private});
    final summary = (await api
            .inspectManagedWorldbooks(WorldbookManagementScope.novel(novel)))
        .single;
    expect(
        await api.deleteManagedWorldbook(
            scope: WorldbookManagementScope.novel(novel),
            bookId: private,
            expectedBookToken: summary.deletionToken),
        ManagedWorldbookDeleteResult.protected);
    await (db.update(db.conversations)
          ..where((t) => t.id.equals(session.sessionId)))
        .write(const ConversationsCompanion(worldbookSourcePolicy: Value('{')));
    expect(
        await api.deleteManagedWorldbook(
            scope: WorldbookManagementScope.novel(novel),
            bookId: private,
            expectedBookToken: summary.deletionToken),
        ManagedWorldbookDeleteResult.unverified);
  });
  test(
      'delete and concurrent private policy attachment cannot commit dangling source',
      () async {
    final race = _DeleteRace();
    final file = File('${temp.path}/synthetic-race.sqlite');
    final first =
        AppDatabase.forTesting(NativeDatabase(file).interceptWith(race));
    final second = AppDatabase.forTesting(NativeDatabase(file));
    try {
      final client =
          ApiClient.forDatabase(first, cardArtStore: CardArtStore(temp.path));
      final other = ApiClient.forDatabase(second);
      final preview =
          await client.previewCardImport(utf8.encode(raw()), 'race.json');
      final card =
          (await client.confirmCardImport(preview, operationId: 'race')).id;
      final novel = await client.createNovel(name: 'synthetic race', data: {});
      final source = (await client.cardManagedWorldbookId(card))!;
      final private = await client.copyGlobalWorldbookToNovel(
          novelId: novel, sourceId: source);
      final summary = (await client
              .inspectManagedWorldbooks(WorldbookManagementScope.novel(novel)))
          .single;
      String? sessionId;
      race.addReference = () async {
        sessionId = (await other.createSessionFromNovel(novel,
                memberIds: [card], managedBookSelections: {card: private}))
            .sessionId;
      };
      final result = await client.deleteManagedWorldbook(
          scope: WorldbookManagementScope.novel(novel),
          bookId: private,
          expectedBookToken: summary.deletionToken);
      expect(result, isNot(ManagedWorldbookDeleteResult.deleted));
      expect(sessionId, isNotNull);
      expect(
          (await GenerationWorldbookScope.resolve(second, sessionId!))
              .books
              .single
              .id,
          private);
    } finally {
      await second.close();
      await first.close();
    }
  });
  test(
      'format2 damaged frozen source is refused even with recomputed envelope digest',
      () async {
    final card = await import(raw(), 'card');
    final session = await api.createSession(mode: 'single', memberIds: [card]);
    await freeze(session.id, 'snapshot');
    final row = (await db.select(db.generationWorldbookSnapshots).get()).single;
    for (final fault in [
      'owner',
      'missing_book',
      'embedded_reenabled',
      'policy',
      'source_identity',
      'duplicate_json'
    ]) {
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      final manifest = jsonDecode(row.sourceManifest) as Map<String, dynamic>;
      final scope = payload['scope'] as Map;
      switch (fault) {
        case 'owner':
          (scope['books'] as List).single['novel_id'] = 'another novel';
        case 'missing_book':
          (scope['books'] as List).clear();
        case 'embedded_reenabled':
          scope['character_embedded_entries'][card] = [
            {'content': 'EMBEDDED_ONLY'}
          ];
        case 'policy':
          manifest['source_policy']['replacements'].single['revisionId'] =
              'wrong';
        case 'source_identity':
          scope['revision_sources'][card]['sourceWorldbookId'] = 'wrong';
      }
      final manifestJson = fault == 'duplicate_json'
          ? jsonEncode(manifest).replaceFirst('{', '{"member_ids":["wrong"],')
          : jsonEncode(manifest);
      final changed = row.copyWith(
          payloadJson: jsonEncode(payload),
          sourceManifest: manifestJson,
          digest: TurnWorldbookSnapshot.envelopeDigest(
              formatVersion: 2,
              manifest: manifest,
              payload: payload,
              operationId: row.operationId,
              sessionId: row.sessionId,
              storyLineId: row.storyLineId,
              novelId: row.novelId,
              anchorType: row.anchorType,
              anchorMessageId: row.anchorMessageId,
              anchorVersion: row.anchorVersion));
      expect(() => TurnWorldbookSnapshot.validateRow(changed),
          throwsA(isA<WorldbookSnapshotException>()),
          reason: fault);
    }
  });
  test('format2 over 4MiB rejects without persisting incomplete snapshot',
      () async {
    final card = await import(raw(content: 'x' * (2 * 1024 * 1024)), 'large');
    final session = await api.createSession(mode: 'single', memberIds: [card]);
    await expectLater(freeze(session.id, 'large'),
        throwsA(isA<WorldbookSnapshotTooLargeException>()));
    expect(await db.select(db.generationWorldbookSnapshots).get(), isEmpty);
  });
  test(
      'schema24 backup roundtrip retains immutable association and exact source policy',
      () async {
    final card = await import(raw(), 'card');
    final session = await api.createSession(mode: 'single', memberIds: [card]);
    final original = await (db.select(db.conversations)
          ..where((t) => t.id.equals(session.id)))
        .getSingle();
    final source = await api.cardManagedWorldbookId(card);
    await api.importAll(await api.exportAll());
    expect(await api.cardManagedWorldbookId(card), source);
    expect(
        (await (db.select(db.conversations)
                  ..where((t) => t.id.equals(session.id)))
                .getSingle())
            .worldbookSourcePolicy,
        original.worldbookSourcePolicy);
  });
  test(
      'DB committed lost receipt retries original operation without another managed book',
      () async {
    final fault = _ReceiptFault();
    final isolated =
        AppDatabase.forTesting(NativeDatabase.memory().interceptWith(fault));
    try {
      final client = ApiClient.forDatabase(isolated,
          cardArtStore: CardArtStore(temp.path));
      final preview =
          await client.previewCardImport(utf8.encode(raw()), 'receipt.json');
      await expectLater(
          client.confirmCardImport(preview, operationId: 'receipt'),
          throwsA(isA<CardImportException>().having((e) => e.problem, 'problem',
              CardImportProblem.importOutcomeUnknown)));
      expect(await isolated.select(isolated.worldbooks).get(), hasLength(1));
      expect(
          (await isolated.select(isolated.cardFileOperations).get())
              .single
              .state,
          'committed');
      await client.confirmCardImport(preview, operationId: 'receipt');
      expect(await isolated.select(isolated.worldbooks).get(), hasLength(1));
    } finally {
      await isolated.close();
    }
  });
  test('duplicate receipt retains original revision after current book changes',
      () async {
    final card = await import(raw(), 'receipt_original');
    final original = await api.inspectCardImportReceipt('receipt_original');
    await api.updateCard(card, {
      'character_book': {'entries': []}
    });
    final current = (await api.listCardRevisions(card)).last.id;
    expect(current, isNot(original.revisionId));
    expect(await api.cardManagedWorldbookId(card), isNull);
    expect(await import(raw(), 'receipt_duplicate'), card);
    final duplicate = await api.inspectCardImportReceipt('receipt_duplicate');
    expect(duplicate.revisionId, original.revisionId);
    expect(duplicate.managedWorldbookId, original.managedWorldbookId);
    expect(duplicate.managedWorldbookName, original.managedWorldbookName);
    expect(duplicate.reused, isTrue);
    expect((await api.listCardRevisions(card)).last.id, current);
    expect(await db.select(db.worldbooks).get(), hasLength(1));
  });
  test(
      'format1 old include_all is restored while current policy and current content are invalid',
      () async {
    final card = (await api.createCard({
      'name': 'legacy',
      'character_book': {
        'entries': [
          {'content': 'OLD_FORMAT1_INLINE', 'constant': true}
        ]
      }
    }))['id'] as String;
    final session = await api.createSession(mode: 'single', memberIds: [card]);
    final snapshot = await freeze(session.id, 'legacy');
    final row = (await db.select(db.generationWorldbookSnapshots).get()).single;
    final manifest = Map<String, dynamic>.from(snapshot.manifest)
      ..remove('formatVersion')
      ..remove('source_policy')
      ..remove('replaced_sources')
      ..remove('member_ids');
    final payload =
        jsonDecode(jsonEncode(snapshot.payload)) as Map<String, dynamic>;
    (payload['scope'] as Map).remove('revision_sources');
    final legacy = row.copyWith(
        formatVersion: 1,
        sourceManifest: jsonEncode(manifest),
        payloadJson: jsonEncode(payload),
        digest: TurnWorldbookSnapshot.envelopeDigest(
            formatVersion: 1,
            manifest: manifest,
            payload: payload,
            operationId: row.operationId,
            sessionId: row.sessionId,
            storyLineId: row.storyLineId,
            novelId: row.novelId,
            anchorType: row.anchorType,
            anchorMessageId: row.anchorMessageId,
            anchorVersion: row.anchorVersion));
    await db.update(db.generationWorldbookSnapshots).replace(legacy);
    await (db.update(db.conversations)..where((t) => t.id.equals(session.id)))
        .write(const ConversationsCompanion(worldbookSourcePolicy: Value('{')));
    await api.updateCard(card, {
      'character_book': {'entries': []}
    });
    final bindings = activeBindings(await (db.select(db.conversations)
          ..where((t) => t.id.equals(session.id)))
        .getSingle());
    final restored = await TurnWorldbookSnapshot.recover(db,
        sessionId: session.id,
        storyLineId: 'main',
        expectedNovelId: null,
        expectedBindings: bindings,
        operationId: 'legacy');
    expect(restored.formatVersion, 1);
    expect(restored.buildScope().characterEntries(card).single['content'],
        'OLD_FORMAT1_INLINE');
    await record('format1-include-all', {
      'row': legacy.toJson(),
      'restored_entries': restored.buildScope().characterEntries(card)
    });
  });
  test(
      'format2 exact 4MiB boundary succeeds and next byte refuses before persistence',
      () async {
    GenerationWorldbookScope scope(String content) =>
        GenerationWorldbookScope.fromFrozen(
            sessionId: 'synthetic-boundary',
            novelId: null,
            cards: {},
            books: [],
            sessionWorldbookIds: [],
            characterWorldbookIds: {},
            characterEmbeddedEntries: {},
            sessionEmbeddedEntries: [
              {'content': content}
            ]);
    Future<TurnWorldbookSnapshot> create(String id, String content) =>
        TurnWorldbookSnapshot.create(db,
            operationId: id,
            sessionId: 'synthetic-boundary',
            storyLineId: 'main',
            novelId: null,
            operationKind: 'test',
            anchorType: 'none',
            anchorMessageId: null,
            anchorVersion: null,
            scope: scope(content),
            bindings: {},
            sessionMatched: [],
            sessionStateBefore: {},
            sessionStateAfter: {},
            characterScans: {});
    final base = await create('measure', '');
    final content = 'x' * (worldbookSnapshotMaxBytes - base.serializedBytes);
    final boundary = await create('boundary', content);
    expect(boundary.serializedBytes, worldbookSnapshotMaxBytes);
    await record('snapshot-boundary', {
      'exact_bytes': boundary.serializedBytes,
      'limit': worldbookSnapshotMaxBytes
    });
    await expectLater(create('over', '${content}x'),
        throwsA(isA<WorldbookSnapshotTooLargeException>()));
    expect(
        await db.select(db.generationWorldbookSnapshots).get(), hasLength(2));
  });
  test(
      'schema24 failed second column rolls back first column and can reopen safely',
      () async {
    final file = File('${temp.path}/synthetic-failing-migration.sqlite');
    var fixture = AppDatabase.forTesting(NativeDatabase(file));
    await fixture.customSelect('SELECT 1').get();
    await fixture.customStatement(
        'ALTER TABLE card_revisions DROP COLUMN character_book_worldbook_id');
    await fixture.customStatement(
        'ALTER TABLE conversations DROP COLUMN worldbook_source_policy');
    for (final statement in removeV26MemorySchema) {
      await fixture.customStatement(statement);
    }
    await fixture.customStatement('PRAGMA user_version=23');
    await fixture.close();
    fixture = _MigrationFailureDatabase(NativeDatabase(file));
    try {
      await expectLater(
          fixture.customSelect('SELECT 1').get(), throwsStateError);
    } finally {
      await fixture.close();
    }
    final inspection = sqlite.sqlite3.open(file.path);
    try {
      expect(
          inspection
              .select('PRAGMA table_info(card_revisions)')
              .map((row) => row['name']),
          isNot(contains('character_book_worldbook_id')));
      expect(
          inspection.select('PRAGMA user_version').single['user_version'], 23);
    } finally {
      inspection.dispose();
    }
    fixture = AppDatabase.forTesting(NativeDatabase(file));
    expect(
        (await fixture.customSelect('PRAGMA table_info(card_revisions)').get())
            .where((row) =>
                row.read<String>('name') == 'character_book_worldbook_id'),
        hasLength(1));
    expect(await fixture.select(fixture.worldbooks).get(), isEmpty);
    await fixture.close();
  });
  test(
      'schema23 synthetic file migration leaves old rows and null associations unchanged on reopen',
      () async {
    final file = File('${temp.path}/synthetic-schema23.sqlite');
    var fixture = AppDatabase.forTesting(NativeDatabase(file));
    await fixture.customStatement(
        "INSERT INTO card_revisions (id,card_id,data,source_status) VALUES ('r','c','{\"name\":\"old\"}','created')");
    await fixture.customStatement(
        "INSERT INTO conversations (id,member_ids,member_revisions) VALUES ('s','[\"c\"]','{\"c\":\"r\"}')");
    final manifest = <String, dynamic>{
      'session_id': 's',
      'story_line_id': 'main',
      'novel_id': null,
      'bindings': {'c': 'r'},
      'sources': [],
      'session_embedded_count': 0
    };
    final payload = <String, dynamic>{
      'scope': {
        'cards': {
          'c': {'name': 'old'}
        },
        'session_worldbook_ids': [],
        'character_worldbook_ids': {'c': []},
        'session_embedded_entries': [],
        'character_embedded_entries': {'c': []},
        'books': []
      },
      'session_scan': {'matched': [], 'state_before': {}, 'state_after': {}},
      'character_scans': {}
    };
    await fixture.into(fixture.generationWorldbookSnapshots).insert(
        GenerationWorldbookSnapshotsCompanion.insert(
            id: 'old-snapshot',
            operationId: 'old-operation',
            sessionId: 's',
            storyLineId: 'main',
            operationKind: 'test',
            anchorType: 'none',
            sourceManifest: jsonEncode(manifest),
            payloadJson: jsonEncode(payload),
            digest: TurnWorldbookSnapshot.envelopeDigest(
                formatVersion: 1,
                manifest: manifest,
                payload: payload,
                operationId: 'old-operation',
                sessionId: 's',
                storyLineId: 'main',
                novelId: null,
                anchorType: 'none',
                anchorMessageId: null,
                anchorVersion: null),
            formatVersion: 1));
    final originalSnapshot =
        (await fixture.select(fixture.generationWorldbookSnapshots).get())
            .single;
    await fixture.customStatement(
        'ALTER TABLE card_revisions DROP COLUMN character_book_worldbook_id');
    await fixture.customStatement(
        'ALTER TABLE conversations DROP COLUMN worldbook_source_policy');
    for (final statement in removeV26MemorySchema) {
      await fixture.customStatement(statement);
    }
    await fixture.customStatement('PRAGMA user_version=23');
    await fixture.close();
    fixture = AppDatabase.forTesting(NativeDatabase(file));
    expect(
        (await fixture.select(fixture.cardRevisions).get())
            .single
            .characterBookWorldbookId,
        isNull);
    final old = (await fixture.select(fixture.conversations).get()).single;
    expect(old.worldbookSourcePolicy, isNull);
    expect(old.memberRevisions, '{"c":"r"}');
    expect((await fixture.select(fixture.cardRevisions).get()).single.data,
        '{"name":"old"}');
    expect(await fixture.select(fixture.worldbooks).get(), isEmpty);
    final restoredSnapshot =
        (await fixture.select(fixture.generationWorldbookSnapshots).get())
            .single;
    expect(restoredSnapshot, originalSnapshot);
    expect(
        TurnWorldbookSnapshot.validateRow(restoredSnapshot).formatVersion, 1);
    final revisionColumns =
        await fixture.customSelect('PRAGMA table_info(card_revisions)').get();
    final policyColumns =
        await fixture.customSelect('PRAGMA table_info(conversations)').get();
    expect(
        revisionColumns
            .singleWhere((row) =>
                row.read<String>('name') == 'character_book_worldbook_id')
            .read<int>('notnull'),
        0);
    expect(
        policyColumns
            .singleWhere(
                (row) => row.read<String>('name') == 'worldbook_source_policy')
            .read<int>('notnull'),
        0);
    await record('schema23-to24', {
      'schema_version': fixture.schemaVersion,
      'revision':
          (await fixture.select(fixture.cardRevisions).get()).single.toJson(),
      'conversation': old.toJson(),
      'format1_snapshot_unchanged': restoredSnapshot == originalSnapshot,
      'revision_columns': revisionColumns.map((row) => row.data).toList(),
      'conversation_columns': policyColumns.map((row) => row.data).toList()
    });
    await fixture.close();
    fixture = AppDatabase.forTesting(NativeDatabase(file));
    expect((await fixture.select(fixture.conversations).get()).single, old);
    await fixture.close();
  });
}
