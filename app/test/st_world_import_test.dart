// SillyTavern world files (`worlds/*.json`): entries keyed by uid, no name,
// numeric positions and `disable`. They import with conversion; rules Muse
// cannot apply are kept without effect and reported as warnings.
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/worldbook.dart';
import 'package:muse_app/ui/worldbooks/worldbook_import_page.dart';

Map<String, dynamic> stEntry(int uid,
        {required List<String> key,
        required String content,
        int position = 0,
        int? displayIndex,
        bool disable = false,
        bool constant = false,
        bool preventRecursion = false,
        Map<String, dynamic> extra = const {}}) =>
    {
      'uid': uid,
      'key': key,
      'keysecondary': <String>[],
      'comment': 'entry $uid',
      'content': content,
      'constant': constant,
      'vectorized': false,
      'selective': true,
      'selectiveLogic': 0,
      'addMemo': true,
      'order': 100,
      'position': position,
      'disable': disable,
      'excludeRecursion': false,
      'preventRecursion': preventRecursion,
      'delayUntilRecursion': false,
      'probability': 100,
      'useProbability': true,
      'depth': 4,
      'group': '',
      'groupOverride': false,
      'groupWeight': 100,
      'scanDepth': null,
      'caseSensitive': null,
      'matchWholeWords': null,
      'useGroupScoring': null,
      'automationId': '',
      'role': null,
      'sticky': 0,
      'cooldown': 0,
      'delay': 0,
      if (displayIndex != null) 'displayIndex': displayIndex,
      ...extra,
    };

/// Shaped like a SillyTavern export; the text is written for this test.
List<int> stWorldFile() => utf8.encode(jsonEncode({
      'entries': {
        '0': stEntry(0,
            key: ['pier', 'ferry'],
            content: 'The ferry leaves the north pier every hour.',
            displayIndex: 2),
        '1': stEntry(1,
            key: ['lighthouse'],
            content: 'The lighthouse keeper writes down every ship.',
            position: 1,
            displayIndex: 0,
            preventRecursion: true),
        '2': stEntry(2,
            key: ['fog'],
            content: 'Fog closes the harbor in autumn.',
            position: 4,
            displayIndex: 1,
            extra: {'useProbability': false, 'probability': 40}),
        '3': stEntry(3,
            key: ['radio'],
            content: 'The harbor radio is old.',
            position: 2,
            displayIndex: 3,
            disable: true,
            extra: {
              'matchWholeWords': true,
              'characterFilter': {
                'isExclude': false,
                'names': ['Mara'],
                'tags': <String>[],
              },
            }),
        '4': stEntry(4,
            key: ['outlet'],
            content: 'Only reachable through an outlet macro.',
            position: 7,
            displayIndex: 4),
      },
      'originalData': {'name': 'North Pier', 'entries': []},
    }));

void main() {
  group('SillyTavern world file conversion', () {
    test('takes the name from the file and orders entries by displayIndex',
        () {
      final preview = parseWorldbookImportFile(stWorldFile(), 'North Pier.json');
      expect(preview.name, 'North Pier');
      expect(preview.recursiveScanning, isNull);
      expect([for (final e in preview.entries) e['uid']], [1, 2, 0, 3, 4]);
    });

    test('maps fields to Muse names and values', () {
      final entries = {
        for (final e in parseWorldbookImportFile(stWorldFile(), 'w.json')
            .entries)
          e['uid']: e
      };
      final pier = entries[0]!;
      expect(pier['keys'], ['pier', 'ferry']);
      expect(pier['secondary_keys'], isEmpty);
      expect(pier.containsKey('key'), isFalse);
      expect(pier.containsKey('disable'), isFalse);
      expect(pier['enabled'], isTrue);
      expect(pier['position'], 'before_char');
      expect(pier['preventRecursion'], isFalse);
      expect(pier['excludeRecursion'], isFalse);
      expect((pier['extensions'] as Map)['position'], 0);

      // Recursion controls keep their SillyTavern names so the scanner
      // applies them.
      final lighthouse = entries[1]!;
      expect(lighthouse['position'], 'after_char');
      expect(lighthouse['preventRecursion'], isTrue);
      expect(
          (lighthouse['extensions'] as Map).containsKey('prevent_recursion'),
          isFalse);

      final fog = entries[2]!;
      expect(fog['position'], 'in_chat');
      expect(fog['depth'], 4);
      // SillyTavern ignores probability when useProbability is off.
      expect(fog['probability'], 100);
      expect((fog['extensions'] as Map)['probability'], 40);

      final radio = entries[3]!;
      expect(radio['enabled'], isFalse);
      expect(radio['position'], 'in_chat');
      expect(radio['matchWholeWords'], isTrue); // kept, not applied

      final outlet = entries[4]!;
      expect(outlet['enabled'], isFalse);
      expect(outlet['position'], 'after_char');
    });

    test('reports rules kept without effect instead of rejecting', () {
      final warnings =
          parseWorldbookImportFile(stWorldFile(), 'w.json').warnings;
      expect(warnings, hasLength(3));
      expect(warnings, isNot(contains(contains('递归'))));
      expect(warnings, contains(contains('作者注')));
      expect(warnings, contains(contains('outlet')));
      expect(warnings, contains(contains('「整词匹配」')));
      // 只对指定角色生效 is supported now: kept, without a warning.
      expect(warnings, isNot(contains(contains('指定角色'))));
      final kept = parseWorldbookImportFile(stWorldFile(), 'w.json')
          .entries
          .where((e) => e['characterFilter'] != null);
      expect(kept.single['characterFilter']['names'], ['Mara']);
      for (final warning in warnings) {
        expect(warning, startsWith('1 个条目'));
      }
    });

    test('a name in the file wins over the file name', () {
      final bytes = utf8.encode(jsonEncode({
        'name': 'Declared',
        'entries': {'0': stEntry(0, key: ['a'], content: 'a')},
      }));
      expect(parseWorldbookImportFile(bytes, 'file.json').name, 'Declared');
    });

    for (final (label, body) in <(String, Map<String, dynamic>)>[
      ('unknown top-level field', {
        'entries': <String, dynamic>{},
        'description': 'not a SillyTavern field',
      }),
      ('non-object entry', {
        'entries': {'0': 3},
      }),
      ('non-bool disable', {
        'entries': {
          '0': stEntry(0, key: ['a'], content: 'a', extra: {'disable': 'yes'})
        },
      }),
      ('non-bool preventRecursion', {
        'entries': {
          '0': stEntry(0,
              key: ['a'], content: 'a', extra: {'preventRecursion': 'yes'})
        },
      }),
      ('duplicate uid', {
        'entries': {
          '0': stEntry(7, key: ['a'], content: 'a'),
          '1': stEntry(7, key: ['b'], content: 'b'),
        },
      }),
    ]) {
      test('still rejects: $label', () {
        expect(
            () => parseWorldbookImportFile(
                utf8.encode(jsonEncode(body)), 'bad.json'),
            throwsA(isA<WorldbookImportException>()));
      });
    }

    test('list-form files accept boolean recursion controls', () {
      final bytes = utf8.encode(jsonEncode({
        'name': 'x',
        'entries': [
          {'keys': ['a'], 'content': 'a', 'preventRecursion': true},
          {'keys': ['b'], 'content': 'b', 'excludeRecursion': false},
        ],
      }));
      final preview = parseWorldbookImportFile(bytes, 'x.json');
      expect(preview.entries.first['preventRecursion'], isTrue);
      expect(preview.warnings, isEmpty);
    });

    for (final entry in <Map<String, dynamic>>[
      {'keys': ['a'], 'content': 'a', 'preventRecursion': 'yes'},
      {'keys': ['a'], 'content': 'a', 'excludeRecursion': 1},
      {'keys': ['a'], 'content': 'a', 'recursive': true},
    ]) {
      test('list-form files still reject ${entry.keys.last}: '
          '${entry.values.last}', () {
        final bytes = utf8.encode(jsonEncode({
          'name': 'x',
          'entries': [entry],
        }));
        expect(() => parseWorldbookImportFile(bytes, 'x.json'),
            throwsA(isA<WorldbookImportException>()));
      });
    }
  });

  group('recursion controls take effect after import', () {
    // The lighthouse entry's content names keeper and fog; with
    // preventRecursion it pulls neither in. The fog entry's content names
    // the harbor; with excludeRecursion the harbor entry only triggers from
    // chat text. The scanner's default depth is three rounds.
    List<int> chain({required bool controls}) => utf8.encode(jsonEncode({
          'entries': {
            '0': stEntry(0,
                key: ['bell'], content: 'The bell rings for the ferry.'),
            '1': stEntry(1,
                key: ['ferry'], content: 'The ferry passes the lighthouse.'),
            '2': stEntry(2,
                key: ['lighthouse'],
                content: 'The keeper watches the fog.',
                preventRecursion: controls),
            '3': stEntry(3, key: ['keeper'], content: 'The keeper is old.'),
            '4': stEntry(4,
                key: ['fog'], content: 'Fog closes the harbor in autumn.'),
            '5': stEntry(5,
                key: ['harbor'],
                content: 'The harbor master keeps the ledger.',
                extra: {'excludeRecursion': controls}),
          },
        }));

    Set<Object?> hits(List<int> file, String text) {
      final entries = [
        for (final e in parseWorldbookImportFile(file, 'chain.json').entries)
          Map<String, dynamic>.from(e)
      ];
      return {
        for (final e in scanWorldbook(entries, text, recursive: true))
          e['uid']
      };
    }

    test('preventRecursion stops the chain at that entry', () {
      expect(hits(chain(controls: false), 'At the lighthouse.'),
          containsAll([2, 3, 4]));
      expect(hits(chain(controls: true), 'At the lighthouse.'), {2});
    });

    test('excludeRecursion entries only trigger from chat text', () {
      expect(hits(chain(controls: false), 'Fog again.'), containsAll([4, 5]));
      expect(hits(chain(controls: true), 'Fog again.'), {4});
      expect(hits(chain(controls: true), 'Ask at the harbor.'), {5});
    });
  });

  group('importing a SillyTavern world file', () {
    late Directory dir;
    late AppDatabase db;
    late ApiClient api;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('muse-st-world-');
      db = AppDatabase.forTesting(NativeDatabase(File('${dir.path}/muse.db')));
      api = ApiClient.forDatabase(db);
    });

    tearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });

    test('saves a library book whose entries scan', () async {
      final id = await api.importWorldbookFile(stWorldFile(), 'North Pier.json');
      final meta = await api.getWorldbookMeta(id);
      expect(meta!['name'], 'North Pier');
      expect(meta['entry_count'], 5);
      final entries = await api.getWorldbook(id);
      final hits = scanWorldbook(entries, 'Fog on the ferry, radio crackles');
      final hitUids = {for (final e in hits) e['uid']};
      expect(hitUids, containsAll([0, 2]));
      expect(hitUids, isNot(contains(3))); // disabled in the source file
    });

    testWidgets('the import page shows the name and each warning',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
          home: WorldbookImportPage(
              api: api,
              pickFile: () async =>
                  (bytes: stWorldFile(), name: 'North Pier.json'))));
      await tester.tap(find.byKey(const Key('pick-worldbook-file')));
      await tester.pumpAndSettle();
      expect(find.text('North Pier'), findsOneWidget);
      expect(find.textContaining('5 个条目'), findsOneWidget);
      for (var index = 0; index < 3; index++) {
        expect(find.byKey(Key('worldbook-import-warning-$index')),
            findsOneWidget);
      }
      expect(find.byKey(const Key('worldbook-import-warning-3')), findsNothing);
      final confirm = find.byKey(const Key('confirm-worldbook-import'));
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect((await api.listWorldbooks()).single['name'], 'North Pier');
    });
  });
}
