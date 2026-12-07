import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/api/worldbook_entry_json.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:path/path.dart' as p;

String _raw(Map<String, dynamic> entry) => jsonEncode([entry]);

Uint8List _pngChunk(String type, List<int> data) {
  final bytes = Uint8List(12 + data.length);
  final view = ByteData.sublistView(bytes);
  view.setUint32(0, data.length);
  bytes.setRange(4, 8, ascii.encode(type));
  bytes.setRange(8, 8 + data.length, data);
  var crc = 0xffffffff;
  for (final byte in bytes.sublist(4, 8 + data.length)) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  view.setUint32(8 + data.length, crc ^ 0xffffffff);
  return bytes;
}

Uint8List _cardPngWithWorldbook(Map<String, dynamic> card) {
  final header = Uint8List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0]);
  final text = ascii.encode(base64.encode(utf8.encode(jsonEncode(card))));
  final data = [...ascii.encode('ccv3'), 0, ...text];
  return Uint8List.fromList([
    137, 80, 78, 71, 13, 10, 26, 10,
    ..._pngChunk('IHDR', header),
    ..._pngChunk('tEXt', data),
    ..._pngChunk('IDAT', zlib.encode([0, 10, 20, 30, 255])),
    ..._pngChunk('IEND', []),
  ]);
}

void main() {
  test('A01 name is the derived title', () {
    final json = WorldbookEntryJson.parse(_raw({'name': 'A'}));
    json.validate();
    expect(json.displayTitle(0), 'A');
  });
  test('A02 title is the derived title when name is absent', () {
    final json = WorldbookEntryJson.parse(_raw({'title': 'B'}));
    json.validate();
    expect(json.displayTitle(0), 'B');
  });
  test('A03 comment is a display fallback', () {
    final json = WorldbookEntryJson.parse(_raw({'comment': 'C'}));
    json.validate();
    expect(json.displayTitle(0), 'C');
  });
  test('A04 name and comment coexist and remain unchanged', () {
    final raw = _raw({'name': 'A', 'comment': 'C'});
    final json = WorldbookEntryJson.parse(raw);
    json.validate();
    expect(json.displayTitle(0), 'A');
    expect(json.value(0, 'comment'), 'C');
  });
  test('A05 name and title coexist and remain unchanged', () {
    final raw = _raw({'name': 'A', 'title': 'B'});
    final json = WorldbookEntryJson.parse(raw);
    json.validate();
    expect(json.displayTitle(0), 'A');
    expect(json.value(0, 'title'), 'B');
  });
  test('A06 all three fields coexist', () {
    final json = WorldbookEntryJson.parse(
        _raw({'name': 'A', 'title': 'B', 'comment': 'C'}));
    json.validate();
    expect(json.displayTitle(0), 'A');
    expect(json.entryRaw(0), contains('"name":"A"'));
    expect(json.entryRaw(0), contains('"title":"B"'));
    expect(json.entryRaw(0), contains('"comment":"C"'));
  });
  test('A07 equal values are not deduplicated', () {
    final json = WorldbookEntryJson.parse(
        _raw({'name': 'A', 'title': 'A', 'comment': 'A'}));
    json.validate();
    expect(json.entryRaw(0), contains('"name":"A"'));
    expect(json.entryRaw(0), contains('"title":"A"'));
    expect(json.entryRaw(0), contains('"comment":"A"'));
  });
  test('A08 empty name falls through to title and stays present', () {
    final json = WorldbookEntryJson.parse(_raw({'name': '', 'title': 'B'}));
    json.validate();
    expect(json.displayTitle(0), 'B');
    expect(json.hasKey(0, 'name'), isTrue);
  });
  test('A09 missing labels fall through to the first keyword', () {
    final json = WorldbookEntryJson.parse(_raw({
      'keys': ['', 'Key']
    }));
    json.validate();
    expect(json.displayTitle(0), 'Key');
  });
  test('A10 duplicate JSON keys are rejected', () {
    expect(() => WorldbookEntryJson.parse('[{"name":"a","name":"b"}]'),
        throwsA(isA<EntryJsonException>()));
  });
  test('A11 name and comment types remain strict V2 strings', () {
    expect(() => WorldbookEntryJson.parse(_raw({'name': 1})).validate(),
        throwsA(isA<EntryJsonException>()));
    expect(() => WorldbookEntryJson.parse(_raw({'comment': false})).validate(),
        throwsA(isA<EntryJsonException>()));
  });
  test('A12 numeric title is retained as an extension but not displayed', () {
    final json = WorldbookEntryJson.parse(_raw({
      'title': 7,
      'keys': ['K']
    }));
    json.validate();
    expect(json.value(0, 'title'), 7);
    expect(json.displayTitle(0), 'K');
  });
  test('A13 rename with name changes only name', () {
    final json = WorldbookEntryJson.parse(_raw({'name': 'A', 'comment': 'C'}));
    final out = json.patch(0, {'name': 'N'});
    expect(out, _raw({'name': 'N', 'comment': 'C'}));
  });
  test('A14 comment-only rename adds name and preserves comment', () {
    final json = WorldbookEntryJson.parse(_raw({'comment': 'C'}));
    final out = json.patch(0, {json.renameField(0): 'N'});
    expect(out, _raw({'comment': 'C', 'name': 'N'}));
  });
  test('A15 content patch preserves all title fields and unknown JSON', () {
    final raw =
        '[{"name":"A","title":"B","comment":"C","x":{"n":900719925474099312345}}]';
    final json = WorldbookEntryJson.parse(raw);
    expect(json.patch(0, {'content': 'body'}),
        '[{"name":"A","title":"B","comment":"C","x":{"n":900719925474099312345},"content":"body"}]');
  });
  test('A16 independent field patches are not alias conflicts', () {
    final json = WorldbookEntryJson.parse(_raw({'name': 'A', 'comment': 'C'}));
    final out = json.patch(0, {'name': 'N', 'comment': 'M'});
    expect(out, _raw({'name': 'N', 'comment': 'M'}));
  });
  test('A17 a no-op export preserves the original raw entry', () {
    const raw = '[{"name":"A", "comment": "C", "x": -0.00e+12}]';
    final json = WorldbookEntryJson.parse(raw);
    expect(json.patch(0, {}), raw);
  });

  test('A04-A06 real PNG fixture imports through manager and writes back',
      () async {
    final pngBytes = _cardPngWithWorldbook({
      'spec': 'chara_card_v3',
      'spec_version': '3.0',
      'data': {
        'name': 'R1 Fixture Character',
        'description': 'Self-contained PNG card with embedded character_book',
        'character_book': {
          'name': 'R1 Fixture Book',
          'entries': [
            {
              'id': 0,
              'name': 'Origin Entry',
              'title': 'Legacy Title',
              'comment': 'Original Memo',
              'keys': ['origin'],
              'content': 'Worldbook entry content',
              'enabled': true,
              'extensions': {'preserve_me': 42},
            },
          ],
        },
      },
    });
    final temp = await Directory.systemTemp.createTemp('muse_r1_fixture-');
    final db =
        AppDatabase.forTesting(NativeDatabase(File(p.join(temp.path, 'db'))));
    final api = ApiClient.forDatabase(db,
        cardArtStore: CardArtStore(p.join(temp.path, 'art')));
    try {
      final imported =
          await api.importCardFile(pngBytes, 'r1_fixture_card.png');
      final bookId = await api.cardManagedWorldbookId(imported.id);
      expect(bookId, isNotNull);
      final base = await api.inspectManagedWorldbookEntries(
          scope: const WorldbookManagementScope.global(), bookId: bookId!);
      expect(base.entryCount, greaterThan(0));
      final first = base.entry(0);
      final beforeName = base.value(0, 'name');
      final beforeComment = base.value(0, 'comment');
      final nameField = base.renameField(0);
      final rename = api.prepareWorldbookEntryEdit(
          base: base,
          intentId: 'r1-fixture-name',
          mutation: WorldbookEntryMutation.patch(
              first, {nameField: 'R1 fixture name'}));
      final renamed = await api.commitWorldbookEntryEdit(rename);
      expect(renamed.succeeded, isTrue);
      final afterName = renamed.committed!.value(0, nameField);
      expect(afterName, 'R1 fixture name');
      expect(renamed.committed!.value(0, 'title'), 'Legacy Title');
      expect(renamed.committed!.value(0, 'comment'), 'Original Memo');
      if (beforeComment is String) {
        final memo = api.prepareWorldbookEntryEdit(
            base: renamed.committed!,
            intentId: 'r1-fixture-comment',
            mutation: WorldbookEntryMutation.patch(
                renamed.committed!.entry(0), {'comment': 'R1 memo'}));
        final memoReceipt = await api.commitWorldbookEntryEdit(memo);
        expect(memoReceipt.succeeded, isTrue);
        expect(memoReceipt.committed!.value(0, 'comment'), 'R1 memo');
        expect(memoReceipt.committed!.value(0, nameField), 'R1 fixture name');
      }
      expect(beforeName == null || beforeName is String || beforeName is num,
          isTrue);
    } finally {
      await db.close();
      await temp.delete(recursive: true);
    }
  }, timeout: Timeout.none);
}
