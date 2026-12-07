import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/worldbook_management.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/util.dart' show fetchMountedEntries;
import 'package:muse_app/core/worldbook.dart' show scanWorldbook;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppDatabase db;
  late ApiClient api;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('muse-bprime1-import-');
    db = AppDatabase.forTesting(NativeDatabase(File('${dir.path}/muse.db')));
    api = ApiClient.forDatabase(db);
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<int> rowCount() async => (await db.select(db.worldbooks).get()).length;

  test(
      'formal object root imports Chinese multi-keyword and preserves unknown data',
      () async {
    final raw = jsonEncode({
      'name': '  中文世界  ',
      'entries': [
        {
          'keys': ['城堡', 'castle'],
          'secondary_keys': ['夜晚'],
          'content': '月光下的城堡',
          'enabled': true,
          'constant': true,
          'vendor_extension': {
            'nested': [null, 1, '保留']
          },
        }
      ],
    });
    final preview = parseWorldbookImportFile(utf8.encode(raw), 'book.json');
    expect(preview.name, '中文世界');
    expect(preview.entryCount, 1);
    expect(preview.entries.single['vendor_extension'], isA<Map>());
    final id = await api.confirmWorldbookImport(preview);
    final meta = await api.getWorldbookMeta(id);
    expect(meta?['name'], '中文世界');
    expect(await api.getWorldbook(id), hasLength(1));
    expect((await api.listWorldbooks()).single['novel_id'], isNull);
  });

  test('empty book is valid and same name creates independent IDs', () async {
    final bytes = utf8.encode('{"name":"空书","entries":[]}');
    final first = await api.importWorldbookFile(bytes, 'empty.json');
    final second = await api.importWorldbookFile(bytes, 'empty.json');
    expect(first, isNot(second));
    expect(await api.getWorldbook(first), isEmpty);
    expect(await api.getWorldbook(second), isEmpty);
  });

  for (final sample in <String>[
    '[{"content":"array root"}]',
    '{"name":"x","entries":[1]}',
    '{"name":"x","entries":[{}],"description":"rejected top field"}',
    '{"name":"x","entries":[{"keys":["a","a"]}]}',
    '{"name":"x","entries":[{"position":"at_depth"}]}',
    '{"name":"x","entries":[{"recursive":true}]}',
    '{"name":"x","entries":[{"probability":101}]}',
    '{"name":"x","entries":[{"selective_logic":"all"}]}',
    '{"name":"x","entries":[{"uid":"same"},{"id":"same"}]}',
    '{"name":"x","entries":[{"uid":"same","id":"other"}]}',
    '{"name":"x","entries":[{"content":"ok"},{"not-an-object":[]},3]}',
    '{"name":"x","entries":[{"content":1}]}',
    '{"name":"x","entries":[{"keys":[1]}]}',
    '{"name":"x","entries":[{"uid":""}]}',
    '{"name":"x","entries":[{"uid":1},{"uid":1}]}',
    '{"name":"x","entries":[]}{"extra":1}',
    '{"name":"x","entries":[',
    '{"name":"x","entries":[],"name":"duplicate"}',
  ]) {
    test('invalid import rejects atomically: $sample', () async {
      expect(() => parseWorldbookImportFile(utf8.encode(sample), 'bad.json'),
          throwsA(isA<WorldbookImportException>()));
      expect(await rowCount(), 0);
    });
  }

  test('invalid later entry creates no partial row', () async {
    final bytes = utf8.encode(jsonEncode({
      'name': '后段失败',
      'entries': [
        {'content': 'ok'},
        {'position': 'unsupported'},
      ],
    }));
    expect(() => api.importWorldbookFile(bytes, 'bad.json'),
        throwsA(isA<WorldbookImportException>()));
    expect(await rowCount(), 0);
  });

  test('operation requires preview and submits only once', () async {
    final op = WorldbookImportOperation(api);
    expect(() => op.confirm(), throwsStateError);
    final preview = await op.previewFile(
        utf8.encode('{"name":"一次","entries":[{"content":"预检正文"}]}'),
        'one.json');
    expect(() => preview.entries.single['content'] = '篡改后正文',
        throwsUnsupportedError);
    final receipts = await Future.wait([op.confirm(), op.confirm()]);
    expect(receipts[1], receipts[0]);
    expect(await rowCount(), 1);
    expect((await api.getWorldbook(receipts.first)).single['content'], '预检正文');
  });

  test('database insert failure rolls back and leaves no residual row',
      () async {
    final preview = parseWorldbookImportFile(
        utf8.encode('{"name":"失败注入","entries":[]}'), 'fault.json');
    await db.customStatement(
        "CREATE TRIGGER bprime1_import_fault BEFORE INSERT ON worldbooks BEGIN SELECT RAISE(ABORT, 'bprime1 fault'); END");
    await expectLater(api.confirmWorldbookImport(preview), throwsA(anything));
    expect(await rowCount(), 0);
  });

  test('import → edit save → database reopen → mount → W2 scan trigger',
      () async {
    final path = '${dir.path}/muse.db';
    final imported = await api.importWorldbookFile(
        utf8.encode(jsonEncode({
          'name': '重开链路',
          'entries': [
            {
              'keys': ['城堡'],
              'content': '旧正文',
              'enabled': true
            }
          ],
        })),
        'chain.json');
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(File(path)));
    api = ApiClient.forDatabase(db);

    const scope = WorldbookManagementScope.global();
    final base = await api.inspectManagedWorldbookEntries(
        scope: scope, bookId: imported);
    final patch = api.prepareWorldbookEntryEdit(
        base: base,
        intentId: 'bprime1-edit',
        mutation:
            WorldbookEntryMutation.patch(base.entry(0), {'content': '新正文'}));
    final receipt = await api.commitWorldbookEntryEdit(patch);
    expect(receipt.succeeded, isTrue);

    final reopened = await api.inspectManagedWorldbookEntries(
        scope: scope, bookId: imported);
    expect(reopened.value(0, 'content'), '新正文');
    final card = await api.createCard({'name': '触发角色'});
    final session = await api
        .createSession(mode: 'single', memberIds: [card['id'] as String]);
    final mount = await api.inspectSessionWorldbooks(session.id);
    await api.changeSessionWorldbookMounts(
        sessionId: session.id,
        storyLineId: mount.storyLineId,
        expectedSessionIdentity: mount.identity,
        expectedRawManualIds: mount.rawManualIds,
        addIds: [imported],
        removeIds: []);
    final mounted = await fetchMountedEntries(db, [imported]);
    expect(scanWorldbook(mounted, '城堡').single['content'], '新正文');
    final rechecked = await api.inspectSessionWorldbooks(session.id);
    expect(rechecked.rawManualIds, contains(imported));
  });

  test('capacity measurement records bounded parser cost', () {
    for (final target in [
      256 * 1024,
      512 * 1024,
      1024 * 1024,
      2 * 1024 * 1024,
      4 * 1024 * 1024,
      8 * 1024 * 1024,
    ]) {
      final raw = jsonEncode({
        'name': 'capacity',
        'entries': [
          {'content': 'x' * (target - 256), 'constant': true}
        ],
      });
      final bytes = utf8.encode(raw);
      final watch = Stopwatch()..start();
      final parsed = parseWorldbookImportFile(bytes, 'capacity.json');
      watch.stop();
      expect(parsed.entryCount, 1);
      stdout.writeln(
          'BPRIME1_CAPACITY bytes=${bytes.length} parse_ms=${watch.elapsedMilliseconds}');
    }
  });

  String exactSizedJson(int size) {
    const prefix = '{"name":"边界","entries":[{"content":"';
    const suffix = '"}]}';
    final contentBytes =
        size - utf8.encode(prefix).length - utf8.encode(suffix).length;
    return '$prefix${'x' * contentBytes}$suffix';
  }

  test('UTF-8 byte boundary accepts 8 MiB and rejects 8 MiB plus one',
      () async {
    final exact = utf8.encode(exactSizedJson(maxWorldbookImportBytes));
    expect(exact.length, maxWorldbookImportBytes);
    final id = await api.importWorldbookFile(exact, 'exact.json');
    expect(await api.getWorldbookMeta(id), isNotNull);
    final over = [...exact, 0x20];
    expect(() => parseWorldbookImportFile(over, 'over.json'),
        throwsA(isA<WorldbookImportException>()));
    expect(await rowCount(), 1);
  });

  test('multi-entry capacity shape remains valid', () {
    final raw = jsonEncode({
      'name': '多条目容量形态',
      'entries': [
        {
          'keys': ['一'],
          'content': 'a' * (128 * 1024)
        },
        {
          'keys': ['二'],
          'content': 'b' * (128 * 1024)
        },
      ],
    });
    final preview = parseWorldbookImportFile(utf8.encode(raw), 'multi.json');
    expect(preview.entryCount, 2);
  });
}
