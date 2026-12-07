import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/worldbook.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/chat/generation_handler.dart';

Map<String, dynamic> entry(String uid, String key, String content,
        {String? book,
        int? recursive,
        bool? prevent,
        bool? exclude,
        bool enabled = true,
        int sticky = 0,
        int cooldown = 0}) =>
    {
      'uid': uid,
      'keys': [key],
      'match_mode': 'regex',
      'content': content,
      'enabled': enabled,
      if (book != null) '_worldbook_id': book,
      if (book != null) '_entry_id': uid,
      if (recursive != null) '_book_recursive_scanning': recursive,
      if (prevent != null) 'preventRecursion': prevent,
      if (exclude != null) 'excludeRecursion': exclude,
      if (sticky > 0) 'sticky': sticky,
      if (cooldown > 0) 'cooldown': cooldown,
    };
void main() {
  test('C01-C04 formal JSON tri-state', () {
    expect(
        parseWorldbookImportFile(
                '{"name":"x","entries":[],"recursive_scanning":true}'.codeUnits,
                'x')
            .recursiveScanning,
        true);
    expect(
        parseWorldbookImportFile(
                '{"name":"x","entries":[],"recursive_scanning":false}'
                    .codeUnits,
                'x')
            .recursiveScanning,
        false);
    expect(
        parseWorldbookImportFile('{"name":"x","entries":[]}'.codeUnits, 'x')
            .recursiveScanning,
        isNull);
  });

  test('C05-C18 recursive semantics and explicit defaults', () {
    final a = entry('a', 'alpha', 'beta', book: 'A', recursive: 1);
    final b = entry('b', 'beta', 'gamma', book: 'B', recursive: 1);
    final c = entry('c', 'gamma', 'done', book: 'B', recursive: 1);
    expect(scanWorldbook([a, b], 'alpha', maxRecursion: 2).map((x) => x['uid']),
        containsAll(['a', 'b'])); // C05/C14
    expect(
        scanWorldbook([a, b], 'alpha', recursive: false).map((x) => x['uid']),
        contains('b')); // flag 1 starts recursion
    expect(
        scanWorldbook([entry('a', 'alpha', 'beta', book: 'A'), b], 'alpha')
            .length,
        1); // NULL + production default stays closed
    expect(
        scanWorldbook([entry('a', 'alpha', 'beta', book: 'A'), b], 'alpha',
                recursive: true)
            .length,
        2); // explicit global recursion permits NULL
    expect(
        scanWorldbook([
          entry('a', 'alpha', 'beta', book: 'A', recursive: 0),
          b
        ], 'alpha', recursive: true)
            .length,
        1); // flag 0 never pushes recursion
    expect(
        scanWorldbook([
          entry('a', 'alpha', 'beta', book: 'A', prevent: true),
          b
        ], 'alpha', recursive: true)
            .length,
        1); // C07
    expect(
        scanWorldbook([
          a,
          entry('b', 'beta', 'x', book: 'B', recursive: 1, exclude: true)
        ], 'alpha', maxRecursion: 2)
            .length,
        1); // C08
    expect(scanWorldbook([a, b], 'beta', maxRecursion: 2).length, 1); // C09
    expect(
        scanWorldbook([a, b, c], 'alpha', maxRecursion: 2).map((x) => x['uid']),
        isNot(contains('c'))); // C10
    expect(
        scanWorldbook([a, b, c], 'alpha', maxRecursion: 3).map((x) => x['uid']),
        contains('c')); // C11
    final cycle = [
      entry('a', 'one', 'two', book: 'A', recursive: 1),
      entry('b', 'two', 'one', book: 'A', recursive: 1),
    ];
    expect(scanWorldbook(cycle, 'one').length, 2); // C12
    expect(
        scanWorldbook([
          entry('a', 'one', 'two', book: 'A', recursive: 1),
          entry('a', 'two', 'x', book: 'B', recursive: 1),
        ], 'one')
            .length,
        2); // C13
    expect(
        scanWorldbook([
          {...a, 'ignoreBudget': true},
          entry('b', 'beta', 'x' * 10000, book: 'B', recursive: 1),
        ], 'alpha', maxContextTokens: 1, budgetPercent: 1)
            .length,
        1); // C15
    expect(
        scanWorldbook([
          entry('a', 'alpha', 'beta', book: 'A', recursive: 1),
          entry('b', 'beta', 'x', book: 'A', recursive: 1, enabled: false),
        ], 'alpha')
            .length,
        1); // C16
    expect(scanWorldbook([a, b], 'alpha', recursiveEnabled: false).length,
        1); // C17
    expect(
        scanWorldbook(
                [entry('a', 'alpha', 'beta'), entry('b', 'beta', 'x')], 'alpha',
                recursive: true)
            .length,
        2); // C18 legacy explicit behavior
  });

  test('C19 old bare state keys migrate to composite keys', () {
    final state = <String, dynamic>{
      'sticky': {'1': 2},
      'cooldown': {}
    };
    final result = scanWorldbook([
      entry('1', 'alpha', 'x', book: 'A', recursive: 1, sticky: 1),
    ], 'alpha', state: state);
    expect(result, hasLength(1));
    expect(state['sticky'], {'A::1': 1});
  });

  test('F1 frozen embedded book keeps recursive tri-state', () {
    for (final value in [true, false, null]) {
      final scope = GenerationWorldbookScope.fromFrozen(
        sessionId: 's',
        novelId: null,
        cards: {
          'c': {
            'character_book': {
              if (value != null) 'recursive_scanning': value,
              'entries': [],
            }
          }
        },
        books: const [],
        sessionWorldbookIds: const [],
        characterWorldbookIds: const {'c': []},
        sessionEmbeddedEntries: const [],
        characterEmbeddedEntries: const {
          'c': [
            {
              'uid': 1,
              'keys': ['a'],
              'content': 'x'
            }
          ]
        },
      );
      final runtime = scope.characterScanEntries('c').single;
      expect(runtime['_book_recursive_scanning'],
          value == null ? isNull : (value ? 1 : 0));
    }
  });

  test('F2 only Muse runtime keys are stripped and conflicts reject', () {
    final scope = GenerationWorldbookScope.fromFrozen(
      sessionId: 's',
      novelId: null,
      cards: const {},
      books: const [],
      sessionWorldbookIds: const [],
      characterWorldbookIds: const {},
      sessionEmbeddedEntries: const [
        {'uid': 1, '_custom_note': 'keep'}
      ],
      characterEmbeddedEntries: const {},
    );
    expect(scope.sessionEmbeddedEntries.single['_custom_note'], 'keep');
    expect(
        () => GenerationWorldbookScope.fromFrozen(
              sessionId: 's',
              novelId: null,
              cards: const {},
              books: const [],
              sessionWorldbookIds: const [],
              characterWorldbookIds: const {},
              sessionEmbeddedEntries: const [
                {'uid': 1, '_entry_id': 'forged'}
              ],
              characterEmbeddedEntries: const {},
            ),
        throwsA(isA<WorldbookScopeException>()));
  });

  test('F4 duplicate uid/content resolves by frozen source or rejects', () {
    final live = [
      {'uid': 1, 'content': 'same', '_worldbook_id': 'A', '_entry_id': '1'},
      {'uid': 1, 'content': 'same', '_worldbook_id': 'B', '_entry_id': '1'},
    ];
    expect(
        resolveWorldbookMatchIndex(live, {
          'uid': 1,
          'content': 'same',
          '_worldbook_id': 'B',
          '_entry_id': '1',
        }),
        1);
    expect(
        () => resolveWorldbookMatchIndex(live, {
              'uid': 1,
              'content': 'same',
            }),
        throwsA(isA<WorldbookScopeException>()));
  });

  test('F4 same composite key with different content throws', () {
    final live = [
      {'uid': 1, 'content': 'same', '_worldbook_id': 'A', '_entry_id': '1'},
      {'uid': 1, 'content': 'other', '_worldbook_id': 'B', '_entry_id': '1'},
    ];
    expect(
        () => resolveWorldbookMatchIndex(live, {
              'uid': 1,
              'content': 'same',
              '_worldbook_id': 'B',
              '_entry_id': '1',
            }),
        throwsA(isA<WorldbookScopeException>()));
  });

  test(
      'null _book_recursive_scanning matches omitted key depth for scan and explain',
      () {
    final tail = [
      entry('b', 'beta', 'gamma', book: 'B', recursive: 1),
      entry('c', 'gamma', 'done', book: 'B', recursive: 1),
    ];
    final omitted = [
      entry('a', 'alpha', 'beta', book: 'A'),
      ...tail,
    ];
    final nulled = [
      {
        ...entry('a', 'alpha', 'beta', book: 'A'),
        '_book_recursive_scanning': null,
      },
      ...tail,
    ];
    final closed = [
      entry('a', 'alpha', 'beta', book: 'A', recursive: 0),
      ...tail,
    ];

    Set<String> scanned(List<Map<String, dynamic>> rows,
        {required bool recursive, required int maxRecursion}) {
      return scanWorldbook(rows, 'alpha',
              recursive: recursive, maxRecursion: maxRecursion)
          .map((row) => row['uid'].toString())
          .toSet();
    }

    Map<String, String> explained(List<Map<String, dynamic>> rows,
        {required bool recursive, required int maxRecursion}) {
      final result = scanWorldbookExplain(rows, 'alpha',
          recursive: recursive, maxRecursion: maxRecursion);
      return {
        for (final row in result.explains)
          row['uid'].toString():
              '${row['hit']}:${row['hitReason']}:${row['noHitReason']}',
      };
    }

    expect(scanned(omitted, recursive: true, maxRecursion: 2), {'a', 'b'});
    expect(scanned(nulled, recursive: true, maxRecursion: 2), {'a', 'b'});
    expect(scanned(omitted, recursive: true, maxRecursion: 3),
        {'a', 'b', 'c'});
    expect(scanned(nulled, recursive: true, maxRecursion: 3), {'a', 'b', 'c'});
    expect(scanned(omitted, recursive: false, maxRecursion: 3), {'a'});
    expect(scanned(nulled, recursive: false, maxRecursion: 3), {'a'});
    expect(scanned(closed, recursive: true, maxRecursion: 3), {'a'});

    final openOmitted = explained(omitted, recursive: true, maxRecursion: 3);
    final openNulled = explained(nulled, recursive: true, maxRecursion: 3);
    expect(openNulled, openOmitted);
    expect(openOmitted['B::b'], 'true:recursive:');
    expect(openOmitted['B::c'], 'true:recursive:');
    expect(explained(nulled, recursive: false, maxRecursion: 3),
        explained(omitted, recursive: false, maxRecursion: 3));
    expect(explained(closed, recursive: true, maxRecursion: 3)['B::b'],
        'false::no_keyword');
  });
}
