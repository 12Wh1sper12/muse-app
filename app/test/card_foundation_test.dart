import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/cards.dart';
import 'package:muse_app/core/db/app_database.dart' hide CharacterCard;
import 'package:muse_app/core/engine.dart';

Uint8List pngChunk(String type, List<int> data) {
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

Uint8List cardPng(String? json,
    {String metadata = 'tEXt',
    bool image = true,
    bool badImage = false,
    List<int> extra = const []}) {
  final header = Uint8List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0]);
  final text =
      json == null ? <int>[] : ascii.encode(base64.encode(utf8.encode(json)));
  final data = metadata == 'zTXt'
      ? [...ascii.encode('chara'), 0, 0, ...zlib.encode(text)]
      : metadata == 'iTXt'
          ? [...ascii.encode('ccv3'), 0, 1, 0, 0, 0, ...zlib.encode(text)]
          : [...ascii.encode('ccv3'), 0, ...text];
  return Uint8List.fromList([
    137,
    80,
    78,
    71,
    13,
    10,
    26,
    10,
    ...pngChunk('IHDR', header),
    if (json != null) ...pngChunk(metadata, data),
    ...extra,
    if (image)
      ...pngChunk(
          'IDAT', badImage ? [1, 2, 3] : zlib.encode([0, 10, 20, 30, 255])),
    ...pngChunk('IEND', []),
  ]);
}

class FailingArtStore extends CardArtStore {
  final bool afterPublish;
  const FailingArtStore(super.rootDir, {this.afterPublish = false});
  @override
  Future<void> publish(
      String operationId, String relativePath, Uint8List bytes) async {
    if (afterPublish) await super.publish(operationId, relativePath, bytes);
    throw const FileSystemException('injected resource failure');
  }
}

void main() {
  late Directory temp;
  late AppDatabase db;
  late CardArtStore store;
  late ApiClient api;
  final source = {
    'spec': 'chara_card_v3',
    'spec_version': '3.0',
    'outer_unknown': {
      'keep': [1, 2]
    },
    'extensions': {
      'outer': {'secret': 8}
    },
    'data': {
      'name': 'Narrator and ensemble',
      'description': 'Alice and Bob; keep whole story',
      'personality': 'dramatic',
      'scenario': 'castle',
      'first_mes': 'hello',
      'alternate_greetings': ['A', 'B'],
      'mes_example': '<START>\n{{char}}: hi',
      'system_prompt': 'narrate {{original}}',
      'post_history_instructions': 'last',
      'creator_notes': 'notes',
      'creator': 'author',
      'tags': ['story'],
      'character_version': '4',
      'extensions': {
        'vendor': {
          'deep': [
            1,
            {'x': true}
          ]
        }
      },
      'unknown': {'nested': 9},
      'assets': [
        {
          'type': 'icon',
          'uri': 'embed://icon.png',
          'name': 'icon',
          'ext': 'png'
        }
      ],
      'character_book': {
        'name': 'Lore',
        'scan_depth': 3,
        'extensions': {
          'book': {'x': 2}
        },
        'unknown_book': 7,
        'entries': [
          {
            'id': 5,
            'keys': ['castle'],
            'content': 'old',
            'enabled': false,
            'extensions': {
              'entry': {'a': 2}
            },
            'unknown_rule': [8]
          }
        ],
      },
    },
  };
  String sourceJson() => '  ${jsonEncode(source)}\n';

  setUp(() async {
    await Engine.initForTesting();
    db = Engine.instance.db;
    temp = await Directory.systemTemp.createTemp('muse_card_foundation_');
    store = CardArtStore(temp.path);
    api = ApiClient.withCardArtStore(store);
  });
  tearDown(() async {
    Engine.reset();
    await temp.delete(recursive: true);
  });

  // A+D allows the rich nonempty book globally and empty books privately.
  // Run the original preservation assertions for both legal combinations.
  final originalSource = source;
  for (final privateImport in [false, true]) {
    test(
        'preview is read only; wrapped originals and unsupported fields survive edit and JSON roundtrip ${privateImport ? 'private empty' : 'global nonempty'}',
        () async {
      final source =
          jsonDecode(jsonEncode(originalSource)) as Map<String, dynamic>;
      if (privateImport) {
        (source['data'] as Map)['character_book']['entries'] = [];
      }
      String sourceJson() => '  ${jsonEncode(source)}\n';
      final bytes = utf8.encode(sourceJson());
      final preview = await api.previewCardImport(bytes, 'ensemble.json');
      preview.card['name'] = 'attempt mutation';
      preview.bytes[0] = 0;
      expect(await api.listCards(), isEmpty);
      expect(await db.select(db.cardFileOperations).get(), isEmpty);
      expect(await temp.list().toList(), isEmpty);
      expect(preview.compatibility['fields']['post_history_instructions'],
          startsWith('needs_mapping'));
      expect(preview.compatibility['fields']['creator_notes'], 'saved_only');
      final novel = privateImport
          ? await api.createNovel(name: 'Import destination', data: {})
          : null;
      final imported = await api.confirmCardImport(preview,
          operationId: 'wrapped', novelId: novel);
      final initial = (await api.listCardRevisions(imported.id)).single;
      final archive = (await api.getCardArchive(initial.archiveId!))!;
      expect(archive.rawJson, sourceJson());
      expect(jsonDecode(archive.rawJson)['outer_unknown'],
          source['outer_unknown']);
      expect(jsonDecode(archive.rawJson)['spec_version'], '3.0');
      expect(await store.fileFor(archive.originalPath).readAsBytes(), bytes);
      expect(archive.fingerprint, cardFileFingerprint(bytes));
      await api.updateCard(imported.id, {
        'name': 'renamed',
        'character_book': {'scan_depth': 8},
        'extensions': {'new': 6}
      });
      final card = await api.getCard(imported.id);
      final payload = source['data'] as Map;
      for (final key in [
        'alternate_greetings',
        'first_mes',
        'post_history_instructions',
        'assets',
        'unknown'
      ]) {
        expect(card[key], payload[key]);
      }
      expect(card['character_book']['entries'],
          payload['character_book']['entries']);
      expect(card['character_book']['unknown_book'], 7);
      expect(card['extensions']['vendor'], payload['extensions']['vendor']);
      expect((await api.listCardRevisions(imported.id)).length, 2);
      expect(
          (await api.listCardRevisions(imported.id))
              .firstWhere((r) => r.id == initial.id)
              .data,
          initial.data);
      final snapshot = await api.exportAll();
      await api.importAll(snapshot);
      expect(await api.getCard(imported.id), card);
      expect(
          (await api.getCardArchive(archive.id))!.toJson(), archive.toJson());
      expect((await api.listCardRevisions(imported.id)).length, 2);
      final row = (await db.select(db.characterCards).get()).single;
      expect(row.novelId, novel);
      expect(
          (await db.select(db.cardRevisions).get())
              .singleWhere((r) => r.id == row.currentRevisionId)
              .data,
          row.data);
    });
  }

  for (final metadata in ['tEXt', 'zTXt', 'iTXt']) {
    test('valid PNG $metadata stores exact original as initial avatar',
        () async {
      final bytes = cardPng(sourceJson(), metadata: metadata);
      final result = await api.importCardFile(bytes, 'ensemble.png');
      final revision = (await api.listCardRevisions(result.id)).single;
      final archive = (await api.getCardArchive(revision.archiveId!))!;
      final card = await api.getCard(result.id);
      expect(card['avatar'], archive.originalPath);
      expect(await (await api.cardAvatarFile(card['avatar']))!.readAsBytes(),
          bytes);
      expect(archive.rawJson, sourceJson());
    });
  }

  test(
      'same names are independent; duplicate fingerprint reported and save-copy supported',
      () async {
    final bytes = utf8.encode('{"name":"same","unknown":3}');
    final preview = await api.previewCardImport(bytes, 'same.json');
    final first = await api.confirmCardImport(preview, operationId: 'first');
    final again = await api.previewCardImport(bytes, 'same.json');
    expect(again.duplicateArchiveIds, hasLength(1));
    final second = await api.confirmCardImport(again, operationId: 'second');
    expect(second.id, isNot(first.id));
    expect((await api.listCards()).map((c) => c.name), ['same', 'same']);
  });

  test(
      'concurrent same operation retry deduplicates; changed file/name/scope/format rejected',
      () async {
    final preview = await api.previewCardImport(
        utf8.encode('{"name":"same"}'), 'same.json');
    final result = await Future.wait([
      api.confirmCardImport(preview, operationId: 'retry'),
      ApiClient.withCardArtStore(store)
          .confirmCardImport(preview, operationId: 'retry'),
    ]);
    expect(result[0], result[1]);
    expect(await api.listCards(), hasLength(1));
    final changed = await api.previewCardImport(
        utf8.encode('{"name":"changed"}'), 'same.json');
    await expectLater(
        api.confirmCardImport(changed, operationId: 'retry'), throwsStateError);
    final renamed = await api.previewCardImport(preview.bytes, 'renamed.json');
    await expectLater(
        api.confirmCardImport(renamed, operationId: 'retry'), throwsStateError);
    final other = await api.createNovel(name: 'Other valid target', data: {});
    await expectLater(
        api.confirmCardImport(preview, operationId: 'retry', novelId: other),
        throwsStateError);
    expect(await api.listCards(), hasLength(1));
  });

  test('bad JSON and PNG never create card, archive, operation or file',
      () async {
    final badPng = cardPng('{"name":"bad"}');
    badPng[badPng.length - 1] ^= 1;
    final cases = <(List<int>, String)>[
      ([], 'a.json'),
      (utf8.encode('[]'), 'a.json'),
      (utf8.encode('{}'), 'a.json'),
      (utf8.encode('{"data":[]}'), 'a.json'),
      (utf8.encode('{"name":5}'), 'a.json'),
      (utf8.encode('{"name":"a","alternate_greetings":[1]}'), 'a.json'),
      (utf8.encode('{"name":"a","character_book":{"entries":[1]}}'), 'a.json'),
      (utf8.encode('{"name":"a"}'), 'a.charx'),
      ([1, 2, 3], 'a.png'),
      (cardPng(null), 'a.png'),
      (cardPng('{"name":"a"}', image: false), 'a.png'),
      (cardPng('{"name":"a"}', badImage: true), 'a.png'),
      (badPng, 'a.png'),
      (cardPng('{"name":"a"}').sublist(0, 45), 'a.png'),
    ];
    for (final item in cases) {
      await expectLater(api.importCardFile(item.$1, item.$2), throwsA(anything),
          reason: item.$2);
    }
    expect(await api.listCards(), isEmpty);
    expect(await db.select(db.cardArchives).get(), isEmpty);
    expect(await db.select(db.cardFileOperations).get(), isEmpty);
    expect(await temp.list(recursive: true).toList(), isEmpty);
  });

  test(
      'malformed optional text chunk advances parser and valid metadata still imports',
      () async {
    final extra = pngChunk('zTXt', [65, 0, 0, 1, 2, 3]);
    final result = await api.importCardFile(
        cardPng('{"name":"ok"}', extra: extra), 'ok.png');
    expect(result.name, 'ok');
  });

  for (final after in [false, true]) {
    test(
        'filesystem failure ${after ? 'after' : 'before'} publication is explicit and retry creates exactly one',
        () async {
      final failing = ApiClient.withCardArtStore(
          FailingArtStore(temp.path, afterPublish: after));
      final preview =
          await api.previewCardImport(utf8.encode('{"name":"ok"}'), 'ok.json');
      await expectLater(
          failing.confirmCardImport(preview, operationId: 'fail_file'),
          throwsA(isA<FileSystemException>()));
      expect(await api.listCards(), isEmpty);
      expect(await db.select(db.cardArchives).get(), isEmpty);
      expect(await store.fileFor('assets/imports/fail_file.json').exists(),
          isFalse);
      final result =
          await api.confirmCardImport(preview, operationId: 'fail_file');
      expect(await api.confirmCardImport(preview, operationId: 'fail_file'),
          result);
      expect(await api.listCards(), hasLength(1));
    });
  }

  test(
      'revision DB failure rolls back all references and cleans owned file; same operation retries',
      () async {
    final old = await api.createCard({'name': 'existing'});
    await db.customStatement(
        "CREATE TRIGGER fail_revision BEFORE INSERT ON card_revisions BEGIN SELECT RAISE(ABORT, 'injected revision failure'); END");
    final preview =
        await api.previewCardImport(utf8.encode('{"name":"new"}'), 'new.json');
    await expectLater(api.confirmCardImport(preview, operationId: 'db_fail'),
        throwsA(anything));
    expect((await api.listCards()).single.id, old['id']);
    expect(await db.select(db.cardArchives).get(), isEmpty);
    expect(
        await store.fileFor('assets/imports/db_fail.json').exists(), isFalse);
    await db.customStatement('DROP TRIGGER fail_revision');
    final result = await api.confirmCardImport(preview, operationId: 'db_fail');
    expect(
        await api.confirmCardImport(preview, operationId: 'db_fail'), result);
    expect(await api.listCards(), hasLength(2));
  });

  test(
      'avatar revisions never overwrite source; failed replacement keeps current data and shared file',
      () async {
    final original = cardPng('{"name":"original"}');
    final imported = await api.importCardFile(original, 'original.png');
    final initial = await api.getCard(imported.id);
    final shared =
        await api.createCard({'name': 'shared', 'avatar': initial['avatar']});
    final replacement = cardPng('{"name":"replacement"}');
    final path = await api.setCardAvatar(imported.id, replacement, 'png',
        operationId: 'avatar_1');
    expect(path, isNot(initial['avatar']));
    expect(await store.fileFor(initial['avatar']).readAsBytes(), original);
    final before = await api.getCard(imported.id);
    await db.customStatement(
        "CREATE TRIGGER fail_projection BEFORE UPDATE ON character_cards BEGIN SELECT RAISE(ABORT, 'injected projection failure'); END");
    await expectLater(
        api.setCardAvatar(imported.id, original, 'png',
            operationId: 'avatar_fail'),
        throwsA(anything));
    expect(await api.getCard(imported.id), before);
    expect(await store.fileFor('assets/portraits/avatar_fail.png').exists(),
        isFalse);
    expect(await api.listCardRevisions(imported.id), hasLength(2));
    await db.customStatement('DROP TRIGGER fail_projection');
    await api.deleteCard(imported.id);
    expect((await api.getCard(shared['id']))['avatar'], initial['avatar']);
    expect(await store.fileFor(initial['avatar']).readAsBytes(), original);
    expect(await store.fileFor(path).readAsBytes(), replacement);
  });

  test(
      'durable pending publication recovers after new client; same operation resumes stable identities',
      () async {
    final preview = await api.previewCardImport(
        utf8.encode('{"name":"resumed"}'), 'resume.json');
    await db.into(db.cardFileOperations).insert(
        CardFileOperationsCompanion.insert(
            id: 'crashed',
            fingerprint: preview.fingerprint,
            requestKey: jsonEncode([preview.format, preview.fileName]),
            kind: 'import',
            state: 'pending',
            cardId: 'stable-card',
            revisionId: 'stable-revision',
            archiveId: const Value('stable-archive'),
            paths: jsonEncode(['assets/imports/crashed.json'])));
    await store.publish(
        'crashed', 'assets/imports/crashed.json', preview.bytes);
    await store.fileFor('avatars/unrelated.png').parent.create(recursive: true);
    await store.fileFor('avatars/unrelated.png').writeAsBytes([9]);
    final restarted = ApiClient.withCardArtStore(store);
    expect(await restarted.recoverCardFileOperations(), 1);
    expect(
        await store.fileFor('assets/imports/crashed.json').exists(), isFalse);
    expect(await store.fileFor('avatars/unrelated.png').readAsBytes(), [9]);
    final result =
        await restarted.confirmCardImport(preview, operationId: 'crashed');
    expect(result.id, 'stable-card');
    expect((await restarted.listCardRevisions(result.id)).single.id,
        'stable-revision');
    expect(await restarted.recoverCardFileOperations(), 0);
  });

  test(
      'legacy JSON backup creates truthful initial revision; malformed revision restore rolls back',
      () async {
    await api.importAll(jsonEncode({
      'version': 1,
      'cards': [
        {
          'id': 'legacy',
          'name': 'legacy',
          'novel_id': 'novel',
          'data': '{"name":"legacy","unknown":9}'
        }
      ]
    }));
    final revision = (await api.listCardRevisions('legacy')).single;
    expect(revision.sourceStatus, 'legacy_no_original');
    expect(revision.archiveId, isNull);
    final before = await api.exportAll();
    final damaged = jsonDecode(before) as Map<String, dynamic>;
    (damaged['card_revisions'] as List).single['data'] = '{"name":"wrong"}';
    await expectLater(
        api.importAll(jsonEncode(damaged)), throwsFormatException);
    expect(await api.exportAll(), before);
    await api.updateCard('legacy', {'description': 'changed'});
    expect((await api.getCard('legacy'))['unknown'], 9);
    expect((await api.listCardRevisions('legacy')).length, 2);
  });

  test('template and scenario clone both publish initial revisions', () async {
    final template = await api.createCardFromTemplate('narrator');
    expect((await api.listCardRevisions(template['id'])).single.sourceStatus,
        'created');
    final scenario = await api.saveScenario(name: 'scenario', data: {
      'version': 1,
      'cards': [
        {
          'name': 'ensemble',
          'unknown': {'x': 3}
        }
      ],
    });
    final session = await api.createSessionFromScenario(scenario);
    expect(session.memberIds, hasLength(1));
    expect((await api.listCardRevisions(session.memberIds.single)).single.data,
        jsonEncode(await api.getCard(session.memberIds.single)));
  });

  test('resource paths reject traversal and URLs', () {
    for (final path in [
      '../secret',
      'avatars/../../secret',
      'C:/secret',
      'https://x/image.png',
      '/tmp/a',
      'avatars\\a'
    ]) {
      expect(() => store.fileFor(path), throwsFormatException);
    }
  });

  test(
      'strict same-second revisions follow insertion order with reverse lexical IDs through backup',
      () async {
    final sameSecond = DateTime.utc(2020, 1, 1);
    final initialJson = jsonEncode({'name': 'before'});
    await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
        id: 'zzz-initial',
        cardId: 'ordered',
        data: initialJson,
        sourceStatus: 'created',
        createdAt: Value(sameSecond)));
    await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
        id: 'ordered',
        name: 'before',
        data: Value(initialJson),
        currentRevisionId: const Value('zzz-initial')));
    await db.customStatement(
        "CREATE TRIGGER force_same_revision_second AFTER INSERT ON card_revisions BEGIN UPDATE card_revisions SET created_at = 1577836800 WHERE id = NEW.id; END");
    await api.updateCard('ordered', {'name': 'after'});
    await db.customStatement('DROP TRIGGER force_same_revision_second');
    final revisions = await api.listCardRevisions('ordered');
    expect(revisions.map((r) => r.createdAt.toUtc()), [sameSecond, sameSecond]);
    expect(revisions.last.id.compareTo(revisions.first.id), lessThan(0));
    expect(
        revisions.map((r) => jsonDecode(r.data)['name']), ['before', 'after']);
    await api.importAll(await api.exportAll());
    expect((await api.listCardRevisions('ordered')).map((r) => r.id),
        revisions.map((r) => r.id));
  });

  test(
      'malicious pending backup cannot claim a cover or historical avatar; original database and files stay intact',
      () async {
    await api.createCard({'name': 'keep'});
    await store.fileFor('covers/novel.png').parent.create(recursive: true);
    await store.fileFor('covers/novel.png').writeAsBytes([1, 2, 3]);
    final before = await api.exportAll();
    final badBackup = jsonDecode(before) as Map<String, dynamic>;
    final operation = CardFileOperation(
        id: 'evil',
        fingerprint: cardFileFingerprint([1, 2, 3]),
        requestKey: jsonEncode(['png', 'evil.png']),
        kind: 'import',
        state: 'pending',
        cardId: 'evil-card',
        revisionId: 'evil-rev',
        archiveId: 'evil-archive',
        paths: jsonEncode(['covers/novel.png']),
        createdAt: DateTime.utc(2026));
    badBackup['card_file_operations'] = [operation.toJson()];
    await expectLater(
        api.importAll(jsonEncode(badBackup)), throwsFormatException);
    expect(await api.exportAll(), before);
    expect(await store.fileFor('covers/novel.png').readAsBytes(), [1, 2, 3]);
    // Also validate cleanup itself, even if an invalid row entered outside restore.
    await db.into(db.cardFileOperations).insert(operation);
    await expectLater(api.recoverCardFileOperations(), throwsFormatException);
    expect(await store.fileFor('covers/novel.png').readAsBytes(), [1, 2, 3]);
  });

  test(
      'publication collision preserves preexisting bytes and does not create a card',
      () async {
    final existing = Uint8List.fromList([8, 9]);
    await store
        .fileFor('assets/imports/collision.json')
        .parent
        .create(recursive: true);
    await store.fileFor('assets/imports/collision.json').writeAsBytes(existing);
    final preview =
        await api.previewCardImport(utf8.encode('{"name":"new"}'), 'new.json');
    await expectLater(api.confirmCardImport(preview, operationId: 'collision'),
        throwsStateError);
    expect(await store.fileFor('assets/imports/collision.json').readAsBytes(),
        existing);
    expect(await api.listCards(), isEmpty);
  });

  test(
      'over-limit import and unavailable persistent storage fail before creating a card',
      () async {
    await expectLater(
        api.importCardFile(Uint8List(maxCardFileBytes + 1), 'too-large.json'),
        throwsFormatException);
    final unavailable = ApiClient.withCardArtStore(FailingArtStore(temp.path));
    await expectLater(
        unavailable.importCardFile(cardPng('{"name":"a"}'), 'a.png'),
        throwsA(isA<FileSystemException>()));
    expect(await api.listCards(), isEmpty);
  });

  test(
      'new card and edit reject unresolved avatar references; existing revision remains readable',
      () async {
    await expectLater(
        api.createCard({'name': 'bad', 'avatar': 'avatars/missing.png'}),
        throwsStateError);
    final created = await api.createCard({'name': 'safe'});
    await expectLater(
        api.updateCard(created['id'], {'avatar': 'avatars/missing.png'}),
        throwsStateError);
    expect(await api.getCard(created['id']), {'name': 'safe'});
    expect(await api.listCardRevisions(created['id']), hasLength(1));
  });
}
