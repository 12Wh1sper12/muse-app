import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/db/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Future<Worldbook> seedBook({
    required List<Map<String, dynamic>> entries,
    int? recursiveScanning,
  }) async {
    await db.into(db.worldbooks).insert(WorldbooksCompanion.insert(
          id: 'book-b',
          name: 'Book B',
          entries: Value(jsonEncode(entries)),
          recursiveScanning: Value(recursiveScanning),
        ));
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: 'session-r3',
          memberIds: const Value('[]'),
          worldbook: const Value('[]'),
          worldbookIds: const Value('["book-b"]'),
        ));
    return (await (db.select(db.worldbooks)
          ..where((table) => table.id.equals('book-b')))
        .getSingle());
  }

  test('F2 live rejects forged runtime metadata and matches frozen verdict',
      () async {
    final book = await seedBook(
      recursiveScanning: 1,
      entries: [
        {
          'uid': '1',
          'keys': ['x'],
          'content': 'lore',
          '_worldbook_id': 'forged',
        }
      ],
    );

    await expectLater(GenerationWorldbookScope.resolve(db, 'session-r3'),
        throwsA(isA<WorldbookScopeException>()));
    expect(
        () => GenerationWorldbookScope.fromFrozen(
              sessionId: 'session-r3',
              novelId: null,
              cards: const {},
              books: [book],
              sessionWorldbookIds: const ['book-b'],
              characterWorldbookIds: const {},
              sessionEmbeddedEntries: const [],
              characterEmbeddedEntries: const {},
            ),
        throwsA(isA<WorldbookScopeException>()));
  });

  test('F2 valid live and frozen book projections are identical', () async {
    final book = await seedBook(
      recursiveScanning: 0,
      entries: [
        {
          'uid': '1',
          'keys': ['x'],
          'content': 'lore'
        }
      ],
    );
    final live = await GenerationWorldbookScope.resolve(db, 'session-r3');
    final frozen = GenerationWorldbookScope.fromFrozen(
      sessionId: 'session-r3',
      novelId: null,
      cards: const {},
      books: [book],
      sessionWorldbookIds: const ['book-b'],
      characterWorldbookIds: const {},
      sessionEmbeddedEntries: const [],
      characterEmbeddedEntries: const {},
    );
    expect(live.sessionScanEntries(), frozen.sessionScanEntries());
  });

  test('F4 source-key receipt never falls back to uid/content', () {
    final entries = [
      {'uid': 1, 'content': 'same', '_worldbook_id': 'A', '_entry_id': '1'},
      {
        'uid': 2,
        'content': 'other',
        '_worldbook_id': 'B',
        '_entry_id': 'wrong'
      },
    ];
    expect(
        () => resolveWorldbookMatchIndex(entries, {
              'uid': 1,
              'content': 'same',
              '_worldbook_id': 'B',
              '_entry_id': 'expected',
            }),
        throwsA(isA<WorldbookScopeException>()));
    expect(
        () => resolveWorldbookMatchIndex(entries, {
              'uid': 1,
              'content': 'same',
              '_entry_id': '1',
            }),
        throwsA(isA<WorldbookScopeException>()));
    expect(
        resolveWorldbookMatchIndex(entries, {'uid': 1, 'content': 'same'}), 0);
  });

  test('F4 same composite key with different content throws', () {
    final entries = [
      {'uid': 1, 'content': 'same', '_worldbook_id': 'A', '_entry_id': '1'},
      {'uid': 9, 'content': 'other', '_worldbook_id': 'B', '_entry_id': '2'},
      {'uid': 3, 'content': 'same', '_worldbook_id': 'C', '_entry_id': '3'},
    ];
    expect(
        () => resolveWorldbookMatchIndex(entries, {
              'uid': 1,
              'content': 'same',
              '_worldbook_id': 'B',
              '_entry_id': '2',
            }),
        throwsA(isA<WorldbookScopeException>()));
    expect(
        resolveWorldbookMatchIndex(entries, {
          'uid': 9,
          'content': 'other',
          '_worldbook_id': 'B',
          '_entry_id': '2',
        }),
        1);
    expect(
        () => resolveWorldbookMatchIndex([
              {
                'uid': 1,
                'content': 'same',
                '_worldbook_id': 'A',
                '_entry_id': '1'
              },
              {
                'uid': 2,
                'content': 'other',
                '_worldbook_id': 'A',
                '_entry_id': '1'
              },
            ], {
              'uid': 1,
              'content': 'same',
              '_worldbook_id': 'A',
              '_entry_id': '1',
            }),
        throwsA(isA<WorldbookScopeException>()));
  });
}
