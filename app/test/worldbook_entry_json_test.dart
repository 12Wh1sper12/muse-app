// Synthetic raw JSON projections are retained in the audit JSONL.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api/worldbook_entry_json.dart';

void main() {
  test('patch preserves unrelated raw lexemes and nested values exactly', () {
    const raw = r'''
[ {"content" : "old", "vendor":{"huge":123456789012345678901234567890,"n":-0.00e+02,"a":[null,{},[],false,"\u4e2d\/😀"]}},
  {"content":"same","id":9} ]
''';
    final document = WorldbookEntryJson.parse(raw);
    final after = document.patch(0, {'content': '新\n文'});
    expect(after, raw.replaceFirst('"old"', jsonEncode('新\n文')));
    expect(WorldbookEntryJson.parse(after).entryRaw(1), document.entryRaw(1));
    expect(document.patch(0, {'content': 'old'}), raw);
    print('B3_COMPATIBILITY:${jsonEncode({'before': raw, 'after': after})}');
  });

  for (var index = 0; index < 3; index++) {
    test('delete array item $index keeps other raw objects and order', () {
      const raw = ' \n[ {"id":1}, \n {"id":2} , {"id":3} ] \n';
      final original = WorldbookEntryJson.parse(raw);
      final next = WorldbookEntryJson.parse(original.delete(index));
      expect(next.length, 2);
      expect([
        for (var i = 0; i < next.length; i++) next.entryRaw(i)
      ], [
        for (var i = 0; i < 3; i++)
          if (i != index) original.entryRaw(i)
      ]);
    });
  }
  test('empty and single arrays keep surrounding whitespace on add/delete', () {
    for (final raw in ['[]', ' \n[ \t\r\n] \t']) {
      final added =
          WorldbookEntryJson.parse(raw).append({'content': ''}, 'once');
      expect(jsonDecode(added), [
        {'uid': 'once', 'content': ''}
      ]);
      expect(WorldbookEntryJson.parse(added).delete(0), raw);
    }
  });
  test('append does not normalize old objects or trailing whitespace', () {
    const raw = r'[ {"unknown":-0e1,"content":"\u0061"}  ]';
    final doc = WorldbookEntryJson.parse(raw);
    final added = doc.append({'content': '', 'comment': ''}, 'new');
    expect(added.startsWith(raw.substring(0, raw.indexOf('  ]'))), isTrue);
    expect(WorldbookEntryJson.parse(added).entryRaw(0), doc.entryRaw(0));
  });
  test('patch missing properties keeps empty object and multi edit valid', () {
    final next =
        WorldbookEntryJson.parse('[ { \n }, {"content":"x", "enabled":true} ]')
            .patch(0, {
      'comment': '',
      'content': '',
      'keys': <String>[],
      'enabled': false
    });
    expect((jsonDecode(next) as List).first,
        {'comment': '', 'content': '', 'keys': [], 'enabled': false});
    expect(next, contains('{"content":"x", "enabled":true}'));
    expect(
        WorldbookEntryJson.parse('[{"content":"x"}]')
            .patch(0, {'content': 'y', 'enabled': false}),
        '[{"content":"y","enabled":false}]');
  });
  for (final raw in [
    '[{"a":1,"a":2}]',
    r'[{"a":1,"\u0061":2}]',
    '[{"u":{"x":0,"x":1}}]'
  ]) {
    test('duplicate JSON key rejected $raw', () {
      expect(
          () => WorldbookEntryJson.parse(raw),
          throwsA(isA<EntryJsonException>().having(
              (e) => e.problem, 'problem', EntryJsonProblem.ambiguous)));
    });
  }
  for (final raw in [
    '',
    '[',
    '[{},]',
    '[{"x":01}]',
    '[{"x":"bad\ntext"}]',
    '[{"x":NaN}]',
    '[]x'
  ]) {
    test('malformed JSON rejected ${jsonEncode(raw)}', () {
      expect(() => WorldbookEntryJson.parse(raw),
          throwsA(isA<EntryJsonException>()));
    });
  }
  for (final raw in ['null', '{}', '[null]', '[1]', '[[]]']) {
    test('unsupported root never becomes empty $raw', () {
      expect(() => WorldbookEntryJson.parse(raw),
          throwsA(isA<EntryJsonException>()));
    });
  }
  for (final entry in [
    {
      'keys': [1]
    },
    {'probability': {}},
    {'enabled': 'false'},
    {'groupWeight': 0},
    {'keys': [], 'key': 'legacy'},
  ]) {
    test('unsafe rule or aliases stay read only ${jsonEncode(entry)}', () {
      expect(() => WorldbookEntryJson.parse(jsonEncode([entry])).validate(),
          throwsA(isA<EntryJsonException>()));
    });
  }
  test('legacy key scalar nulls numeric disabled and missing IDs are preserved',
      () {
    const raw =
        '[{"key":"a,b","enabled":0,"probability":1e2,"unknown":null},{"content":null}]';
    final doc = WorldbookEntryJson.parse(raw)..validate();
    expect(doc.patch(0, {'key': 'a,c'}), raw.replaceFirst('a,b', 'a,c'));
    expect(doc.patch(0, {'probability': 100.0}), raw);
    expect(doc.patch(1, {'content': ''}),
        raw.replaceFirst('"content":null', '"content":""'));
  });
  for (final field in [
    'uid',
    'id',
    'position',
    'depth',
    'preventRecursion',
    'excludeRecursion',
    'extensions',
    'disable'
  ]) {
    test('noneditable field rejected $field', () {
      expect(() => WorldbookEntryJson.parse('[{}]').patch(0, {field: true}),
          throwsA(isA<EntryJsonException>()));
    });
  }
  test('real supported rules validate and unrelated numeric syntax remains',
      () {
    final fields = <String, Object?>{
      'selective': true,
      'secondary_keys': ['b'],
      'selectiveLogic': 3,
      'match_mode': 'regex',
      'constant': false,
      'probability': 0,
      'scan_depth': 2,
      'order': -1,
      'sticky': 1,
      'cooldown': 2,
      'delay': 3,
      'group': 'g',
      'groupOverride': true,
      'groupWeight': 4.5,
      'ignoreBudget': false
    };
    final after = WorldbookEntryJson.parse('[{}]').patch(0, fields);
    expect((jsonDecode(after) as List).single, fields);
  });
}
