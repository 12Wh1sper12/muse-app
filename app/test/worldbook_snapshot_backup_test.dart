// W2-1b：世界书回合快照的备份往返、删除清理与体积测量。
//
// 覆盖：空／多书／大条目快照备份往返（内容、操作绑定、digest 保留）；
// 损坏快照导入整包拒绝；无快照旧备份导入后不回填；会话删除／小说删除／
// 备份导入覆盖清理快照；隔离合成数据的快照体积分布测量（P50/P95/最大值，
// 按来源类型拆分）。
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/chat/worldbook_snapshot.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late String dbPath;
  late AppDatabase db;
  late ApiClient api;

  setUp(() async {
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-w2-1b-backup');
    dbPath = '${dir.path}/muse.db';
    db = AppDatabase.forTesting(NativeDatabase(File(dbPath)));
    api = ApiClient.forDatabase(db);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async => null);
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(storage, null);
      await db.close();
      HttpOverrides.global = previous;
      await dir.delete(recursive: true);
    });
  });

  Future<String> novel(String name) => api.createNovel(name: name, data: {});

  Future<String> book(String content,
          {String? novelId, String name = 'book', int count = 1}) =>
      api.saveWorldbook(name: name, novelId: novelId, entries: [
        for (var i = 0; i < count; i++)
          {
            'uid': i + 1,
            'keys': ['TRIGGER'],
            'constant': true,
            'content': content,
          }
      ]);

  Future<String> card(String name, String? novelId,
          {List<String>? bookIds, Map<String, dynamic>? characterBook}) =>
      api.createCard({
        'name': name,
        'description': 'PERSONA_$name',
        'default_model_id': 'mock:actor',
        if (bookIds != null) 'worldbook_ids': bookIds,
        if (characterBook != null) 'character_book': characterBook,
      }, novelId: novelId).then((value) => value['id'] as String);

  Future<String> session({
    String? novelId,
    required List<String> members,
    List<String> worldbookIds = const [],
    List<Map<String, dynamic>> embedded = const [],
  }) =>
      api
          .createSession(
              mode: 'single',
              memberIds: members,
              novelId: novelId,
              worldbookIds: worldbookIds,
              worldbook: embedded)
          .then((value) => value.id);

  Future<TurnWorldbookSnapshot> createSnapshot(
    AppDatabase target, {
    required String op,
    required String sid,
    required String? novelId,
    required GenerationWorldbookScope scope,
    String anchorType = 'none',
    String? anchorMessageId,
    int? anchorVersion,
    List<Map<String, dynamic>>? matched,
  }) async {
    final conv = await (target.select(target.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    return TurnWorldbookSnapshot.create(
      target,
      operationId: op,
      sessionId: sid,
      storyLineId: 'main',
      novelId: novelId,
      operationKind: 'user_turn',
      anchorType: anchorType,
      anchorMessageId: anchorMessageId,
      anchorVersion: anchorVersion,
      scope: scope,
      bindings: activeBindings(conv),
      sessionMatched: matched ?? const [],
      sessionStateBefore: const {},
      sessionStateAfter: const {},
      characterScans: const {},
    );
  }

  test('snapshot roundtrip preserves content, operation binding and digest',
      () async {
    final novelId = await novel('A');
    final bookA = await book('W2_RT_SENTINEL_A', novelId: novelId, name: 'a');
    final bookB =
        await book('W2_RT_SENTINEL_B', novelId: novelId, name: 'b', count: 40);
    final member = await card('M', novelId, bookIds: [bookB]);
    final sid = await session(novelId: novelId, members: [member], worldbookIds: [
      bookA
    ], embedded: [
      {
        'uid': 9,
        'keys': ['EMB'],
        'constant': true,
        'content': 'W2_RT_EMBEDDED',
      }
    ]);
    final scope = await GenerationWorldbookScope.resolve(db, sid);
    final snapshot = await createSnapshot(db,
        op: 'rt-op-1',
        sid: sid,
        novelId: novelId,
        scope: scope,
        anchorType: 'user_message',
        anchorMessageId: 'rt-user',
        anchorVersion: null,
        matched: scope.sessionEntries());
    expect(snapshot.existing, isFalse);

    final json = await api.exportAll();
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    expect(decoded['manifest']['tables'],
        contains('generation_worldbook_snapshots'));
    expect((decoded['generation_worldbook_snapshots'] as List), hasLength(1));

    // 导入到全新库（覆盖语义）：内容、操作绑定、digest 全保留。
    final other = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      await ApiClient.forDatabase(other).importAll(json);
      final rows = await other.select(other.generationWorldbookSnapshots).get();
      expect(rows, hasLength(1));
      expect(rows.single.operationId, 'rt-op-1');
      expect(rows.single.anchorType, 'user_message');
      expect(rows.single.anchorMessageId, 'rt-user');
      expect(rows.single.digest, snapshot.digest);
      expect(rows.single.payloadJson, contains('W2_RT_SENTINEL_A'));
      expect(rows.single.payloadJson, contains('W2_RT_SENTINEL_B'));
      expect(rows.single.payloadJson, contains('W2_RT_EMBEDDED'));
      final restored = TurnWorldbookSnapshot.validateRow(rows.single);
      // 会话层 = 挂载书 1 条 + 内嵌 1 条；角色层 = 角色关联书 40 条。
      expect(restored.buildScope().sessionEntries().length, 2);
      expect(restored.buildScope().characterEntries(member).length, 40);
    } finally {
      await other.close();
    }
  });

  test('empty snapshot backup roundtrips', () async {
    final novelId = await novel('A');
    final member = await card('M', novelId);
    final sid = await session(novelId: novelId, members: [member]);
    final scope = await GenerationWorldbookScope.resolve(db, sid);
    await createSnapshot(db, op: 'rt-empty', sid: sid, novelId: novelId, scope: scope);
    final json = await api.exportAll();
    final other = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      await ApiClient.forDatabase(other).importAll(json);
      expect(
          await other.select(other.generationWorldbookSnapshots).get(),
          hasLength(1));
    } finally {
      await other.close();
    }
  });

  test('corrupted snapshot rows reject the whole import', () async {
    final novelId = await novel('A');
    final member = await card('M', novelId);
    final sid = await session(novelId: novelId, members: [member]);
    final scope = await GenerationWorldbookScope.resolve(db, sid);
    await createSnapshot(db, op: 'rt-1', sid: sid, novelId: novelId, scope: scope);
    final json = await api.exportAll();

    for (final mutation in <String, void Function(Map<String, dynamic>)>{
      'bad-json': (row) => row['payloadJson'] = 'not-json',
      'digest': (row) => row['digest'] = '0' * 64,
      'missing-identity': (row) => row['sessionId'] = null,
      'replaced-payload': (row) => row['payloadJson'] = jsonEncode({
            'scope': {
              'cards': <String, dynamic>{},
              'session_worldbook_ids': <String>[],
              'character_worldbook_ids': <String, dynamic>{},
              'session_embedded_entries': <Map<String, dynamic>>[],
              'character_embedded_entries': <String, dynamic>{},
              'books': <Map<String, dynamic>>[],
            },
            'session_scan': {
              'matched': <Map<String, dynamic>>[],
              'state_before': <String, dynamic>{},
              'state_after': <String, dynamic>{},
            },
            'character_scans': <String, dynamic>{},
          }),
    }.entries) {
      final decoded = jsonDecode(json) as Map<String, dynamic>;
      mutation
          .value((decoded['generation_worldbook_snapshots'] as List).single
              as Map<String, dynamic>);
      final other = AppDatabase.forTesting(NativeDatabase.memory());
      try {
        await expectLater(
            ApiClient.forDatabase(other).importAll(jsonEncode(decoded)),
            throwsA(isA<Exception>()));
        // 整包拒绝：不留任何半导入数据。
        expect(
            await other.select(other.generationWorldbookSnapshots).get(),
            isEmpty);
        expect(await other.select(other.conversations).get(), isEmpty);
      } finally {
        await other.close();
      }
    }
  });

  test('old backup without snapshots imports without backfill', () async {
    final novelId = await novel('A');
    final bookId = await book('W2_OLD_BACKUP_BOOK', novelId: novelId);
    final member = await card('M', novelId);
    final sid =
        await session(novelId: novelId, members: [member], worldbookIds: [bookId]);
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'old-user', sessionId: sid, role: 'user', content: const Value('TRIGGER')));
    final json = await api.exportAll();
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    decoded.remove('generation_worldbook_snapshots');

    final other = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      await ApiClient.forDatabase(other).importAll(jsonEncode(decoded));
      // 不回填：旧备份导入后没有快照。
      expect(
          await other.select(other.generationWorldbookSnapshots).get(),
          isEmpty);
      // 对该旧会话的重试按「无快照」拒绝（零 HTTP 由恢复点保证）。
      await expectLater(
          TurnWorldbookSnapshot.recover(other,
              sessionId: sid,
              storyLineId: 'main',
              expectedNovelId: novelId,
              expectedBindings: activeBindings(
                  await (other.select(other.conversations)
                        ..where((t) => t.id.equals(sid)))
                      .getSingle()),
              operationId: 'any-op',
              reusesUser: true),
          throwsA(isA<WorldbookSnapshotException>()));
    } finally {
      await other.close();
    }
  });

  test('session, novel and backup-overwrite deletions clean snapshots',
      () async {
    final novelA = await novel('A');
    final bookId = await book('W2_DEL_BOOK', novelId: novelA);
    final member = await card('M', novelA);
    final sidA =
        await session(novelId: novelA, members: [member], worldbookIds: [bookId]);
    final scopeA = await GenerationWorldbookScope.resolve(db, sidA);
    await createSnapshot(db, op: 'del-op-a', sid: sidA, novelId: novelA, scope: scopeA);

    // 独立小说的会话不受影响。
    final novelB = await novel('B');
    final memberB = await card('MB', novelB);
    final sidB = await session(novelId: novelB, members: [memberB]);
    final scopeB = await GenerationWorldbookScope.resolve(db, sidB);
    await createSnapshot(db, op: 'del-op-b', sid: sidB, novelId: novelB, scope: scopeB);

    // 会话删除：随会话清理。
    await api.deleteSession(sidB);
    expect(
        (await db.select(db.generationWorldbookSnapshots).get())
            .where((r) => r.sessionId == sidB),
        isEmpty);
    expect(
        (await db.select(db.generationWorldbookSnapshots).get())
            .where((r) => r.sessionId == sidA),
        hasLength(1));

    // 小说删除：随其会话级联清理。
    await api.deleteNovel(novelA);
    expect(await db.select(db.generationWorldbookSnapshots).get(), isEmpty);

    // 备份导入覆盖：全量替换后只剩导入集。
    final other = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      final otherApi = ApiClient.forDatabase(other);
      final novelC = await otherApi.createNovel(name: 'C', data: {});
      final memberC = await (otherApi.createCard({
        'name': 'MC',
        'description': 'x',
        'default_model_id': 'mock:actor',
      }, novelId: novelC))
          .then((v) => v['id'] as String);
      final sidC = await otherApi
          .createSession(mode: 'single', memberIds: [memberC], novelId: novelC)
          .then((v) => v.id);
      final scopeC = await GenerationWorldbookScope.resolve(other, sidC);
      await createSnapshot(other,
          op: 'del-op-c', sid: sidC, novelId: novelC, scope: scopeC);
      final json = await otherApi.exportAll();

      await api.importAll(json);
      final rows = await db.select(db.generationWorldbookSnapshots).get();
      expect(rows, hasLength(1));
      expect(rows.single.operationId, 'del-op-c');
    } finally {
      await other.close();
    }
  });

  test('isolated synthetic snapshot size distribution (report metric)',
      () async {
    // 只用隔离测试库与合成数据测量，不读任何真实用户库。
    // 指标 = 规范化 UTF-8 序列化后的 source_manifest + payload_json 字节数。
    final novelId = await novel('SIZE');
    final sizes = <String, List<int>>{
      'session_mounted': [],
      'character_linked': [],
      'session_embedded': [],
      'card_embedded': [],
    };
    Future<void> measure(String kind, Future<void> Function() prepare) async {
      for (final scale in [1, 10, 50]) {
        await prepare();
        final content = List.filled(scale * 20, 'Y').join(); // 20B..1000B 条目。
        // build the source per kind
        late String sid;
        final member = await card('M-$kind-$scale', novelId);
        if (kind == 'session_mounted') {
          final bookId = await book(content, novelId: novelId, name: 'b$scale');
          sid = await session(
              novelId: novelId, members: [member], worldbookIds: [bookId]);
        } else if (kind == 'character_linked') {
          final bookId = await book(content, novelId: novelId, name: 'c$scale');
          final linked = await card('L-$kind-$scale', novelId, bookIds: [bookId]);
          sid = await session(novelId: novelId, members: [member, linked]);
        } else if (kind == 'session_embedded') {
          sid = await session(novelId: novelId, members: [member], embedded: [
            for (var i = 0; i < scale; i++)
              {
                'uid': i + 1,
                'keys': ['K$i'],
                'constant': true,
                'content': content,
              }
          ]);
        } else {
          final embedded = await card('E-$kind-$scale', novelId, characterBook: {
            'entries': [
              for (var i = 0; i < scale; i++)
                {
                  'uid': i + 1,
                  'keys': ['K$i'],
                  'constant': true,
                  'content': content,
                }
            ]
          });
          sid = await session(novelId: novelId, members: [member, embedded]);
        }
        final scope = await GenerationWorldbookScope.resolve(db, sid);
        final snapshot = await createSnapshot(db,
            op: 'size-$kind-$scale',
            sid: sid,
            novelId: novelId,
            scope: scope,
            matched: scope.sessionEntries());
        sizes[kind]!.add(snapshot.serializedBytes);
      }
    }

    await measure('session_mounted', () async {});
    await measure('character_linked', () async {});
    await measure('session_embedded', () async {});
    await measure('card_embedded', () async {});

    // 输出分布供报告引用（测试同时断言测量落在安全限内）。
    final all = sizes.values.expand((v) => v).toList()..sort();
    int percentile(double p) =>
        all[(p * (all.length - 1)).floor().clamp(0, all.length - 1)];
    // ignore: avoid_print
    print('W2_1B_SNAPSHOT_SIZE_JSON ${jsonEncode({
          'by_source': {
            for (final e in sizes.entries)
              e.key: {'samples': e.value, 'max': e.value.reduce((a, b) => a > b ? a : b)}
          },
          'overall': {
            'count': all.length,
            'p50': percentile(0.5),
            'p95': percentile(0.95),
            'max': all.last,
            'limit': worldbookSnapshotMaxBytes,
          }
        })}');
    expect(all.last, lessThan(worldbookSnapshotMaxBytes));
    expect(all, isNotEmpty);
  });

  test('format2 source recursive_scanning mismatch is rejected', () async {
    final novelId = await novel('A');
    final bookId = await book('E2_RECURSIVE_BIT', novelId: novelId);
    await (db.update(db.worldbooks)..where((t) => t.id.equals(bookId)))
        .write(const WorldbooksCompanion(recursiveScanning: Value(1)));
    final member = await card('M', novelId);
    final sid = await session(
        novelId: novelId, members: [member], worldbookIds: [bookId]);
    final scope = await GenerationWorldbookScope.resolve(db, sid);
    await createSnapshot(db,
        op: 'e2-recursive-bit', sid: sid, novelId: novelId, scope: scope);
    final row = await (db.select(db.generationWorldbookSnapshots)
          ..where((t) => t.operationId.equals('e2-recursive-bit')))
        .getSingle();
    expect(TurnWorldbookSnapshot.validateRow(row).operationId,
        'e2-recursive-bit');

    final manifest = jsonDecode(row.sourceManifest) as Map<String, dynamic>;
    final source = (manifest['sources'] as List).single as Map<String, dynamic>;
    expect(source['recursive_scanning'], 1);
    source['recursive_scanning'] = 0;
    final manifestJson = jsonEncode(manifest);
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    final digest = TurnWorldbookSnapshot.envelopeDigest(
      formatVersion: row.formatVersion,
      manifest: jsonDecode(manifestJson) as Map<String, dynamic>,
      payload: payload,
      operationId: row.operationId,
      sessionId: row.sessionId,
      storyLineId: row.storyLineId,
      novelId: row.novelId,
      anchorType: row.anchorType,
      anchorMessageId: row.anchorMessageId,
      anchorVersion: row.anchorVersion,
    );
    final tampered = row.copyWith(
      sourceManifest: manifestJson,
      digest: digest,
    );
    expect(() => TurnWorldbookSnapshot.validateRow(tampered),
        throwsA(isA<WorldbookSnapshotException>()));
  });
}
