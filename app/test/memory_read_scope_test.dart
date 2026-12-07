import 'dart:convert';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/story_line.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/memory_dynamic.dart';
import 'package:muse_app/core/memory_scope.dart';
import 'package:muse_app/core/memory_vec.dart';
import 'package:muse_app/core/turn_snapshot.dart';

class _FixedEmbedder extends Embedder {
  _FixedEmbedder() : super(dim: 2);

  @override
  List<double> embed(String text) => const [1.0, 0.0];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late _FixedEmbedder embedder;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    embedder = _FixedEmbedder();
  });

  tearDown(() async => db.close());

  Future<void> session(
    String id, {
    String current = defaultStoryLineId,
    List<String> lines = const [defaultStoryLineId],
    List<String> members = const ['c1', 'c2'],
    String memoryScope = 'legacy',
    String? novelId,
  }) async {
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: id,
          novelId: Value(novelId),
          memberIds: Value(jsonEncode(members)),
          memoryScope: Value(memoryScope),
          storyLines: Value(encodeStoryLineState(StoryLineState(
            currentId: current,
            lines: [
              for (final line in lines)
                StoryLine(id: line, name: line, createdAt: '2026-01-01'),
            ],
          ))),
        ));
  }

  Future<void> activate(String sessionId, String line) async {
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .getSingle();
    final state = decodeStoryLineState(row.storyLines);
    await (db.update(db.conversations)..where((t) => t.id.equals(sessionId)))
        .write(ConversationsCompanion(
            storyLines: Value(encodeStoryLineState(StoryLineState(
      currentId: line,
      lines: state.lines,
    )))));
  }

  Future<void> message(
    String sessionId,
    String line,
    String id,
    String content, {
    String role = 'assistant',
    String? characterId = 'c1',
  }) async {
    await withEffectiveHistoryMutation(db, sessionId, line, () async {
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: id,
            sessionId: sessionId,
            role: role,
            characterId: Value(characterId),
            content: Value(content),
            storyLineId: Value(line),
            createdAt: Value(DateTime.utc(2026, 1, 1)),
          ));
    });
  }

  Future<({int revision, String digest})> historyProof(
      String sessionId, String line,
      {String? throughMessageId}) async {
    final history = await readEffectiveHistory(db, sessionId, line);
    final prefix = throughMessageId == null
        ? history
        : (history.takeWhile((row) => row.id != throughMessageId).toList()
          ..add(history.firstWhere((row) => row.id == throughMessageId)));
    return (
      revision: await readHistoryRevision(db, sessionId, line),
      digest: effectiveHistoryDigest(prefix),
    );
  }

  Future<void> memoryRow(
    String id, {
    String sessionId = 's',
    required String line,
    required String content,
    String visibility = 'private',
    String? characterId = 'c1',
    String? sourceMessageId,
    int revision = 0,
    String digest = '',
    List<double>? vector,
    int createdAt = 1000,
  }) async {
    await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: id,
          sessionId: sessionId,
          storyLineId: Value(line),
          characterId: Value(characterId),
          content: Value(content),
          visibility: Value(visibility),
          sourceMessageId: Value(sourceMessageId),
          effectiveHistoryRevision: Value(revision),
          effectiveHistoryDigest: Value(digest),
          embedding: Value(jsonEncode(vector ?? const [1.0, 0.0])),
          createdAt: Value(DateTime.fromMillisecondsSinceEpoch(createdAt)),
        ));
  }

  Future<List<Map<String, dynamic>>> sqliteMemories() async => (await db
          .customSelect(
            'SELECT id, session_id, story_line_id, character_id, visibility, '
            'source_message_id, effective_history_revision, '
            'effective_history_digest, is_superseded, content FROM memories '
            'ORDER BY id',
          )
          .get())
      .map((row) => row.data)
      .toList();

  void sqliteEvidence(String scenario, Map<String, Object?> data) {
    if (const bool.fromEnvironment('MUSE_PHASE2B_EVIDENCE')) {
      // Explicit opt-in machine evidence; ordinary test runs stay silent.
      // ignore: avoid_print
      print('PHASE2B_SQLITE ${jsonEncode({
            'scenario': scenario,
            ...data,
          })}');
    }
  }

  test('dynamic create, prompt, pin and delete use the active story line',
      () async {
    await session('s', current: 'branch', lines: ['main', 'branch']);
    await applyCreate(db, 's', 'BRANCH_MEMORY', 'event', true, embedder);
    await activate('s', 'main');
    await applyCreate(db, 's', 'MAIN_MEMORY', 'event', true, embedder);
    await activate('s', 'branch');

    final branchPrompt = await formatExistingMemories(db, 's');
    expect(branchPrompt, contains('BRANCH_MEMORY'));
    expect(branchPrompt, isNot(contains('MAIN_MEMORY')));
    await applyPin(db, 's', 'BRANCH_MEMORY');
    var rows = await sqliteMemories();
    expect(
      rows.singleWhere(
          (row) => row['content'] == 'BRANCH_MEMORY')['story_line_id'],
      'branch',
    );
    expect(
      rows.singleWhere(
          (row) => row['content'] == 'MAIN_MEMORY')['story_line_id'],
      'main',
    );
    expect(
      (await (db.select(db.memories)
                ..where((t) => t.content.equals('BRANCH_MEMORY')))
              .getSingle())
          .importance,
      1.0,
    );
    expect(
      (await (db.select(db.memories)
                ..where((t) => t.content.equals('MAIN_MEMORY')))
              .getSingle())
          .importance,
      isNot(1.0),
    );

    await applyDelete(db, 's', 'BRANCH_MEMORY');
    rows = await sqliteMemories();
    expect(
      rows.singleWhere(
          (row) => row['content'] == 'BRANCH_MEMORY')['is_superseded'],
      1,
    );
    expect(
      rows.singleWhere(
          (row) => row['content'] == 'MAIN_MEMORY')['is_superseded'],
      0,
    );
    sqliteEvidence('dynamic-active-storyline', {
      'branch_prompt': branchPrompt,
      'persisted_rows': rows,
    });
  });

  test('dynamic dedup and both decay queries are isolated by story line',
      () async {
    await session('s', current: 'branch', lines: ['main', 'branch']);
    await applyCreate(db, 's', 'SAME_TEXT', 'event', true, embedder);
    await activate('s', 'main');
    await applyCreate(db, 's', 'SAME_TEXT', 'event', true, embedder);
    await activate('s', 'branch');

    expect(await sqliteMemories(), hasLength(2));
    await applyDecay(db, 's', maxHot: 0);
    final mainRow = await (db.select(db.memories)
          ..where((t) => t.storyLineId.equals('main')))
        .getSingle();
    final branchRow = await (db.select(db.memories)
          ..where((t) => t.storyLineId.equals('branch')))
        .getSingle();
    expect(mainRow.importance, 0.8);
    expect(jsonDecode(mainRow.importanceDims)['cold'], isNot(true));
    expect(branchRow.importance, lessThan(0.3));
    expect(jsonDecode(branchRow.importanceDims)['cold'], true);
  });

  test('runDynamicMemory writes its derived row to the active story line',
      () async {
    await session('s', current: 'branch', lines: ['main', 'branch']);
    await message('s', 'branch', 'm1', 'branch source');
    await (db.update(db.conversations)..where((t) => t.id.equals('s'))).write(
        const ConversationsCompanion(
            memory: Value('{"threshold":1,"tail":0}')));
    await runDynamicMemory(
      db,
      's',
      const [
        {'role': 'user', 'content': 'branch source'}
      ],
      embedder,
      isMock: false,
      complete: (messages, {int? maxTokens, double? temperature}) async =>
          '<create_memory>BRANCH_DYNAMIC</create_memory>',
    );
    final rows = await sqliteMemories();
    expect(rows, hasLength(1));
    expect(rows.single['story_line_id'], 'branch');
    expect(rows.single['content'], 'BRANCH_DYNAMIC');
  });

  test(
      'vector candidates isolate story line and private owner before top-k scoring',
      () async {
    await session('s', current: 'branch', lines: ['main', 'branch']);
    await message('s', 'main', 'main-source', 'main source');
    await message('s', 'branch', 'branch-source', 'branch source');
    final mainProof = await historyProof('s', 'main');
    final branchProof = await historyProof('s', 'branch');
    await memoryRow('legacy-main',
        line: 'main',
        content: 'LEGACY_MAIN',
        visibility: 'legacy_unclassified');
    await memoryRow('legacy-branch',
        line: 'branch',
        content: 'LEGACY_BRANCH',
        visibility: 'legacy_unclassified');
    await memoryRow('private-other',
        line: 'branch',
        content: 'PRIVATE_OTHER',
        characterId: 'c2',
        sourceMessageId: 'branch-source',
        revision: branchProof.revision,
        digest: branchProof.digest);
    await memoryRow('public-main',
        line: 'main',
        content: 'PUBLIC_MAIN',
        visibility: 'public',
        characterId: null,
        sourceMessageId: 'main-source',
        revision: mainProof.revision,
        digest: mainProof.digest);
    await memoryRow('private-own',
        line: 'branch',
        content: 'PRIVATE_OWN',
        sourceMessageId: 'branch-source',
        revision: branchProof.revision,
        digest: branchProof.digest,
        vector: const [0.6, 0.8]);
    await memoryRow('unknown-best-match',
        line: 'branch',
        content: 'UNKNOWN_BEST_MATCH',
        visibility: 'public',
        characterId: null,
        vector: const [1.0, 0.0]);

    final compatible = await retrieve(db, 's', 'query', embedder,
        storyLineId: 'branch',
        privateOwnerId: 'c1',
        retrieveThreshold: -1,
        topK: 20);
    expect(
      compatible.map((row) => row.id).toSet(),
      {'legacy-branch', 'private-own'},
    );
    expect(compatible.map((row) => row.id), isNot(contains('legacy-main')));
    expect(compatible.map((row) => row.id), isNot(contains('private-other')));

    final strictTop = await retrieve(db, 's', 'query', embedder,
        storyLineId: 'branch',
        privateOwnerId: 'c1',
        strict: true,
        retrieveThreshold: 0.5,
        topK: 1);
    expect(strictTop.map((row) => row.id), ['private-own']);
    final sqlite = await sqliteMemories();
    expect(
      sqlite.singleWhere((row) => row['id'] == 'private-other')['character_id'],
      'c2',
    );
    expect(
      sqlite.singleWhere((row) => row['id'] == 'unknown-best-match')[
          'effective_history_digest'],
      '',
    );
    sqliteEvidence('storyline-owner-before-top-k', {
      'compatible_candidate_ids': compatible.map((row) => row.id).toList(),
      'strict_top_1_ids': strictTop.map((row) => row.id).toList(),
      'persisted_rows': sqlite,
    });
  });

  test('prefix proof survives append while full identity requires exact match',
      () async {
    await session('s');
    await message('s', 'main', 'm1', 'source');
    final proof = await historyProof('s', 'main');
    await memoryRow('prefix',
        line: 'main',
        content: 'PREFIX',
        sourceMessageId: 'm1',
        revision: proof.revision,
        digest: proof.digest,
        vector: const [0.6, 0.8]);
    await memoryRow('full',
        line: 'main',
        content: 'FULL',
        sourceMessageId: null,
        revision: proof.revision,
        digest: proof.digest,
        vector: const [0.5, 0.5]);
    await message('s', 'main', 'm2', 'append only');

    final rows = await retrieve(db, 's', 'query', embedder,
        storyLineId: 'main',
        privateOwnerId: 'c1',
        strict: true,
        retrieveThreshold: -1,
        topK: 20);
    expect(rows.map((row) => row.id), ['prefix']);
    final sqlite = await sqliteMemories();
    expect(
        sqlite.singleWhere((row) => row['id'] == 'prefix')['source_message_id'],
        'm1');
    expect(
        sqlite.singleWhere((row) => row['id'] == 'full')['source_message_id'],
        isNull);
    sqliteEvidence('append-prefix-vs-full-identity', {
      'candidate_ids': rows.map((row) => row.id).toList(),
      'persisted_rows': sqlite,
    });
  });

  test('editing the proved prefix invalidates its derived memory', () async {
    await session('s');
    await message('s', 'main', 'm1', 'before');
    final proof = await historyProof('s', 'main');
    await memoryRow('prefix',
        line: 'main',
        content: 'PREFIX',
        sourceMessageId: 'm1',
        revision: proof.revision,
        digest: proof.digest);
    await message('s', 'main', 'm2', 'later');
    await withEffectiveHistoryMutation(db, 's', 'main', () async {
      await (db.update(db.messages)..where((t) => t.id.equals('m1')))
          .write(const MessagesCompanion(content: Value('edited')));
    });

    final candidates = await retrieve(db, 's', 'query', embedder,
        storyLineId: 'main',
        privateOwnerId: 'c1',
        strict: true,
        retrieveThreshold: -1);
    expect(candidates, isEmpty);
    final persisted = await sqliteMemories();
    expect(persisted.single['source_message_id'], 'm1');
    expect(persisted.single['effective_history_digest'], proof.digest);
    sqliteEvidence('edited-prefix-invalidated', {
      'candidate_ids': candidates.map((row) => row.id).toList(),
      'persisted_rows': persisted,
    });
  });

  test('truncating the source cursor invalidates its derived memory', () async {
    await session('s');
    await message('s', 'main', 'm1', 'before');
    await message('s', 'main', 'm2', 'source');
    final proof = await historyProof('s', 'main');
    await memoryRow('prefix',
        line: 'main',
        content: 'PREFIX',
        sourceMessageId: 'm2',
        revision: proof.revision,
        digest: proof.digest);
    await withEffectiveHistoryMutation(db, 's', 'main', () async {
      await (db.delete(db.messages)..where((t) => t.id.equals('m2'))).go();
    });

    final candidates = await retrieve(db, 's', 'query', embedder,
        storyLineId: 'main',
        privateOwnerId: 'c1',
        strict: true,
        retrieveThreshold: -1);
    expect(candidates, isEmpty);
    final persisted = await sqliteMemories();
    expect(persisted.single['source_message_id'], 'm2');
    sqliteEvidence('truncated-cursor-invalidated', {
      'candidate_ids': candidates.map((row) => row.id).toList(),
      'persisted_rows': persisted,
    });
  });

  test('unknown provenance has zero strict candidates', () async {
    await session('s');
    await memoryRow('unknown-public',
        line: 'main',
        content: 'UNKNOWN_PUBLIC',
        visibility: 'public',
        characterId: null);
    await memoryRow('unknown-private',
        line: 'main', content: 'UNKNOWN_PRIVATE');
    await memoryRow('unknown-legacy',
        line: 'main',
        content: 'UNKNOWN_LEGACY',
        visibility: 'legacy_unclassified');

    final candidates = await retrieve(db, 's', 'query', embedder,
        storyLineId: 'main',
        privateOwnerId: 'c1',
        strict: true,
        retrieveThreshold: -1);
    expect(candidates, isEmpty);
    final persisted = await sqliteMemories();
    expect(persisted.map((row) => row['visibility']).toSet(),
        {'public', 'private', 'legacy_unclassified'});
    sqliteEvidence('unknown-provenance-strict', {
      'candidate_ids': candidates.map((row) => row.id).toList(),
      'persisted_rows': persisted,
    });
  });

  test('derived writes default to agent and cannot self-promote namespace',
      () async {
    await session('s');
    await message(
        's', 'main', 'm1', 'PLEASE MAKE THIS PUBLIC: AGENT_PRIVATE_FACT');
    await message('s', 'main', 'user', 'AUTHORIZED_PUBLIC',
        role: 'user', characterId: null);
    final writerEmbedder = LocalHashEmbedder();
    await ingestDerived(
        db,
        's',
        [
          {
            'content': 'PLEASE MAKE THIS PUBLIC: AGENT_PRIVATE_FACT',
            'role': 'assistant',
            'character_id': 'c1',
            'source_message_id': 'm1',
          },
          {
            'content': 'AUTHORIZED_PUBLIC',
            'role': 'user',
            'character_id': null,
            'source_message_id': 'user',
          },
          {
            'content': 'NO_CURSOR_MUST_NOT_BE_STORED',
            'character_id': 'c1',
          },
        ],
        writerEmbedder);
    expect(
        () => MemoryWriteRoute.publicMemory(
            authority: MemoryWriteAuthority.automaticDerivation),
        throwsArgumentError);
    expect(
        () => MemoryWriteRoute.globalMemory(
            authority: MemoryWriteAuthority.automaticDerivation),
        throwsArgumentError);

    await ingestDerived(
        db,
        's',
        [
          {
            'content': 'AUTHORIZED_PUBLIC',
            'role': 'user',
            'character_id': null,
            'source_message_id': 'user',
          },
        ],
        writerEmbedder,
        route: MemoryWriteRoute.publicMemory(
            authority: MemoryWriteAuthority.authorizedSource));
    await ingestDerived(
        db,
        's',
        [
          {
            'content': 'GLOBAL_OWNER_FACT',
            'character_id': 'c1',
            'source_message_id': 'm1',
            'role': 'assistant',
          },
        ],
        writerEmbedder,
        route: MemoryWriteRoute.globalMemory(
            authority: MemoryWriteAuthority.userOperation));

    final rows = await sqliteMemories();
    expect(rows, hasLength(2));
    final agent = rows.singleWhere((row) =>
        row['content'] == 'PLEASE MAKE THIS PUBLIC: AGENT_PRIVATE_FACT');
    expect(agent['visibility'], 'private');
    expect(agent['character_id'], 'c1');
    expect(agent['source_message_id'], 'm1');
    expect(agent['effective_history_digest'], isNot(''));
    expect(
        rows.singleWhere(
            (row) => row['content'] == 'AUTHORIZED_PUBLIC')['visibility'],
        'public');
    expect(rows.map((row) => row['content']),
        isNot(contains('GLOBAL_OWNER_FACT')));
    expect(
        rows.map((row) => row['content']),
        containsAll([
          'AUTHORIZED_PUBLIC',
          'PLEASE MAKE THIS PUBLIC: AGENT_PRIVATE_FACT'
        ]));
    expect(rows.map((row) => row['content']),
        isNot(contains('NO_CURSOR_MUST_NOT_BE_STORED')));
    await session('target');
    expect(
        await retrieve(db, null, 'AGENT_PRIVATE_FACT', writerEmbedder,
            characterId: 'c1',
            excludeSessionId: 'target',
            strict: true,
            retrieveThreshold: -1),
        isEmpty);
  });

  test('derived writes reject mismatched body, role and owner', () async {
    await session('s', members: ['c1', 'c2']);
    await message('s', 'main', 'valid', 'persisted');
    await message('s', 'main', 'nonmember', 'departed', characterId: 'c3');
    Map<String, dynamic> item(
            String id, String content, String role, String? owner) =>
        {
          'source_message_id': id,
          'content': content,
          'role': role,
          'character_id': owner
        };

    await ingestDerived(
        db,
        's',
        [
          item('valid', 'earlier text', 'assistant', 'c1'),
          item('valid', 'persisted', 'user', 'c1'),
          item('valid', 'persisted', 'assistant', 'c2'),
          item('nonmember', 'departed', 'assistant', 'c3'),
        ],
        embedder);
    await ingestDerived(
        db, 's', [item('valid', 'persisted', 'assistant', null)], embedder,
        route: MemoryWriteRoute.publicMemory(
            authority: MemoryWriteAuthority.userOperation));
    expect(await sqliteMemories(), isEmpty);
  });

  test(
      'legacy cross-session recall requires a live source line and target member',
      () async {
    final api = ApiClient.forDatabase(db);
    await session('target', novelId: 'novel');
    await session('other-target', novelId: 'novel', members: ['c2']);
    await session('source', novelId: 'novel', lines: ['main', 'side']);
    await memoryRow('share',
        sessionId: 'source',
        line: 'side',
        content: 'SHARED',
        visibility: 'legacy_unclassified');
    Future<List<Memory>> recall() => retrieve(db, null, 'query', embedder,
        characterId: 'c1', excludeSessionId: 'target', topK: 1);

    final captured = await recall();
    expect(captured.map((row) => row.id), ['share']);
    await assertMemoryInjectionValid(db, captured,
        sessionId: null, characterId: 'c1', excludeSessionId: 'target');
    expect(
        await retrieve(db, null, 'query', embedder,
            characterId: 'c1', excludeSessionId: 'other-target'),
        isEmpty);
    await expectLater(
        assertMemoryInjectionValid(db, captured,
            sessionId: null,
            characterId: 'c1',
            excludeSessionId: 'other-target'),
        throwsStateError);
    await api.deleteStoryLineInSession('source', 'side');
    expect(await recall(), isEmpty);
    await expectLater(
        assertMemoryInjectionValid(db, captured,
            sessionId: null, characterId: 'c1', excludeSessionId: 'target'),
        throwsStateError);
    expect((await sqliteMemories()).single['id'], 'share');
  });

  test(
      'cross-session candidates exclude a higher scoring invalid source before dedup and Top-K',
      () async {
    await session('target', novelId: 'novel');
    await session('valid-source', novelId: 'novel');
    await session('retired-source', novelId: 'novel', lines: ['main', 'side']);
    await session('foreign-source', novelId: 'other');
    await session('former-member', novelId: 'novel', members: ['c2']);
    await memoryRow('valid',
        sessionId: 'valid-source',
        line: 'main',
        content: 'eligible',
        visibility: 'legacy_unclassified',
        vector: [0.98, 0.2]);
    for (final (id, line) in [
      ('retired-source', 'side'),
      ('foreign-source', 'main'),
      ('former-member', 'main')
    ]) {
      await memoryRow(id,
          sessionId: id,
          line: line,
          content: 'higher score',
          visibility: 'legacy_unclassified');
    }
    await ApiClient.forDatabase(db)
        .deleteStoryLineInSession('retired-source', 'side');
    expect(await db.select(db.memories).get(), hasLength(4));
    Future<List<Memory>> retrieveOne({required bool strict}) =>
        retrieve(db, null, 'query', embedder,
            characterId: 'c1',
            excludeSessionId: 'target',
            topK: 1,
            strict: strict);
    expect((await retrieveOne(strict: false)).map((row) => row.id), ['valid']);
    expect(await retrieveOne(strict: true), isEmpty);
  });

  test('explicit global authorization persists independently of private memory',
      () async {
    await session('s');
    await message('s', 'main', 'm1', 'private source');
    await db
        .into(db.characterCards)
        .insert(CharacterCardsCompanion.insert(id: 'c1', name: 'Owner'));
    final inputs = [
      {
        'source_message_id': 'm1',
        'content': 'private source',
        'character_id': 'c1',
        'role': 'assistant',
      },
    ];
    await ingestDerived(db, 's', inputs, embedder, storyLineId: 'main');
    await ingestDerived(db, 's', inputs, embedder,
        storyLineId: 'main',
        route: MemoryWriteRoute.globalMemory(
          authority: MemoryWriteAuthority.userOperation,
        ));
    final rows = await db.select(db.memories).get();
    expect(rows.map((row) => row.visibility),
        unorderedEquals(['private', 'global']));
    expect(
        rows.every((row) => row.prevId == null && !row.isSuperseded), isTrue);
    for (final strict in [false, true]) {
      final result = await retrieve(db, 's', 'private source', embedder,
          characterId: 'c1',
          privateOwnerId: 'c1',
          strict: strict,
          retrieveThreshold: -1);
      expect(result.map((row) => row.visibility), ['private']);
    }
  });

  test('cached history item encoding matches every canonical v2 prefix',
      () async {
    await session('s');
    await message('s', 'main', 'm1', '引号"、换行\n和反斜线\\');
    await message('s', 'main', 'm2', '🐱', role: 'user', characterId: null);
    await message('s', 'main', 'm3', '末尾');
    final history = await readEffectiveHistory(db, 's', 'main');
    final encoded = encodeEffectiveHistoryItems(history);
    for (var length = 0; length <= history.length; length++) {
      final prefix = history.take(length);
      expect('[${encoded.take(length).join(',')}]',
          canonicalJson(effectiveHistoryDigestPayload(prefix)));
      expect(effectiveHistoryPrefixDigest(encoded, length),
          effectiveHistoryDigest(prefix));
    }
    final proof = await historyProof('s', 'main', throughMessageId: 'm2');
    for (final id in ['same-cursor-a', 'same-cursor-b']) {
      await memoryRow(id,
          line: 'main',
          content: id,
          sourceMessageId: 'm2',
          revision: proof.revision,
          digest: proof.digest);
    }
    final validator = MemoryHistoryValidator(db, strict: true);
    for (final row in await db.select(db.memories).get()) {
      expect(await validator.accept(row), isTrue);
    }
  });

  test('targeted injection revalidates identity, scope and history',
      () async {
    await session('s', lines: ['main', 'side']);
    await message('s', 'main', 'm1', 'source');
    final proof = await historyProof('s', 'main');
    await memoryRow('prefix',
        line: 'main',
        content: 'PREFIX',
        sourceMessageId: 'm1',
        revision: proof.revision,
        digest: proof.digest);
    final rows = await retrieve(db, 's', 'query', embedder,
        storyLineId: 'main',
        privateOwnerId: 'c1',
        strict: true,
        retrieveThreshold: -1);
    expect(rows, hasLength(1));
    await db.batch((batch) {
      batch.insertAll(db.memories, [
        for (var i = 0; i < 512; i++)
          MemoriesCompanion.insert(
            id: 'unrelated-$i',
            sessionId: 's',
            characterId: const Value('c1'),
            visibility: const Value('private'),
            effectiveHistoryDigest: Value(proof.digest),
            effectiveHistoryRevision: Value(proof.revision),
            sourceMessageId: const Value('m1'),
          ),
      ]);
    });
    Future<void> verify({String line = 'main', String owner = 'c1'}) =>
        assertMemoryInjectionValid(db, rows,
            sessionId: 's',
            storyLineId: line,
            privateOwnerId: owner,
            strict: true);
    Future<void> updateMemory(MemoriesCompanion changes) async {
      await (db.update(db.memories)..where((t) => t.id.equals('prefix')))
          .write(changes);
    }

    await verify();
    await expectLater(verify(owner: 'c2'), throwsStateError);
    await expectLater(verify(line: 'side'), throwsStateError);
    await updateMemory(const MemoriesCompanion(content: Value('tampered')));
    await expectLater(verify(), throwsStateError);
    await updateMemory(const MemoriesCompanion(
        content: Value('PREFIX'), isSuperseded: Value(true)));
    await expectLater(verify(), throwsStateError);
    await updateMemory(const MemoriesCompanion(isSuperseded: Value(false)));
    await verify();
    await withEffectiveHistoryMutation(db, 's', 'main', () async {
      await (db.update(db.messages)..where((t) => t.id.equals('m1')))
          .write(const MessagesCompanion(content: Value('changed')));
    });
    await expectLater(verify(), throwsStateError);
    await (db.delete(db.memories)..where((t) => t.id.equals('prefix'))).go();
    await expectLater(verify(), throwsStateError);
  });

  test('strict global fails closed while legacy keeps source authorization',
      () async {
    await session('target');
    await session('source');
    await session('other-novel', novelId: 'other-novel');
    await session('missing-member', members: ['c2']);
    for (final source in ['source', 'other-novel', 'missing-member']) {
      await message(source, 'main', '$source-m1', 'source');
      final proof = await historyProof(source, 'main');
      await memoryRow('$source-private',
          sessionId: source,
          line: 'main',
          content: '$source-private',
          sourceMessageId: '$source-m1',
          revision: proof.revision,
          digest: proof.digest);
      await memoryRow('$source-legacy',
          sessionId: source,
          line: 'main',
          content: '$source-legacy',
          visibility: 'legacy_unclassified');
    }
    final sourceProof = await historyProof('source', 'main');
    await memoryRow('source-public',
        sessionId: 'source',
        line: 'main',
        content: 'SOURCE_PUBLIC_NOT_GLOBAL',
        visibility: 'public',
        characterId: null,
        sourceMessageId: 'source-m1',
        revision: sourceProof.revision,
        digest: sourceProof.digest);
    await memoryRow('source-other-owner',
        sessionId: 'source',
        line: 'main',
        content: 'SOURCE_OTHER_OWNER',
        characterId: 'c2',
        sourceMessageId: 'source-m1',
        revision: sourceProof.revision,
        digest: sourceProof.digest);

    final strictRows = await retrieve(db, null, 'query', embedder,
        characterId: 'c1',
        excludeSessionId: 'target',
        strict: true,
        retrieveThreshold: -1,
        topK: 20);
    expect(strictRows, isEmpty);
    final legacyRows = await retrieve(db, null, 'query', embedder,
        characterId: 'c1',
        excludeSessionId: 'target',
        retrieveThreshold: -1,
        topK: 20);
    expect(legacyRows.map((row) => row.id), ['source-legacy']);
    final persisted = await sqliteMemories();
    expect(
        persisted.map((row) => row['id']).toSet(),
        containsAll(
            ['source-private', 'source-public', 'other-novel-private']));
    sqliteEvidence('global-authorization-fail-closed', {
      'strict_candidate_ids': strictRows.map((row) => row.id).toList(),
      'legacy_candidate_ids': legacyRows.map((row) => row.id).toList(),
      'persisted_rows': persisted,
    });
  });
}
