import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/file_operations.dart';
import 'package:muse_app/core/cards.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/writing.dart';

import 'support/r1_scope_gate_harness.dart';

// A public Dart interface can be implemented despite its private constructor.
class _ForgedPreview implements CardImportPreview {
  final CardImportPreview display;
  final Uint8List original;
  _ForgedPreview(this.display, this.original);
  @override
  Uint8List get bytes => Uint8List.fromList(original);
  @override
  String get fileName => display.fileName;
  @override
  String get format => display.format;
  @override
  String get fingerprint => display.fingerprint;
  @override
  String get rawJson => display.rawJson;
  @override
  Map<String, dynamic> get card => display.card;
  @override
  Map<String, dynamic> get compatibility => display.compatibility;
  @override
  List<String> get duplicateArchiveIds => display.duplicateArchiveIds;
  @override
  CardImportPreview withDuplicates(List<String> ids) =>
      display.withDuplicates(ids);
}

void main() {
  late ScopeGateHarness h;
  setUp(() async {
    h = ScopeGateHarness();
    await h.open();
  });
  tearDown(() => h.close());

  for (final format in ['json', 'png']) {
    for (final version in [2, 3]) {
      test(
          '$format V$version private nonempty book refuses every entry before writes',
          () async {
        final bytes = scopeCardBytes(scopeCardJson(version: version), format);
        final file = await h.input(bytes, 'v$version.$format');
        final preview =
            await h.api.previewCardImport(bytes, file.uri.pathSegments.last);
        await h.unchanged('$format-v$version-private', () async {
          await expectLater(
              h.api.previewCardImport(bytes, preview.fileName,
                  novelId: h.novelId),
              scopeRefusal);
          await expectLater(
              h.api.previewGameCardImport(bytes, preview.fileName,
                  novelId: h.novelId),
              scopeRefusal);
          await expectLater(
              h.api.describeCardImport(preview, novelId: h.novelId),
              scopeRefusal);
          await expectLater(
              h.api.importCardFile(bytes, preview.fileName, novelId: h.novelId),
              scopeRefusal);
          for (final operationId in [
            'denied',
            'denied',
            'denied',
            'other-denied'
          ]) {
            await expectLater(
                h.api.confirmCardImport(preview,
                    operationId: operationId, novelId: h.novelId),
                scopeRefusal);
          }
          final operation = CardImportOperation(h.api,
              novelId: h.novelId, operationId: 'application-denied');
          await expectLater(
              operation.preview(bytes, preview.fileName), scopeRefusal);
          expect(operation.result, isNull);
          expect(() => operation.confirm(), throwsStateError);
          expect(await file.readAsBytes(), bytes);
          expect(await file.exists(), isTrue);
          expect(
              await h.store.fileFor('staging/denied.part').exists(), isFalse);
          expect(
              await h.store.fileFor('assets/imports/denied.$format').exists(),
              isFalse);
        });
      });
    }
  }

  for (final book in [
    null,
    {'entries': []},
    {'entries': null}
  ]) {
    test('private absent or empty book $book imports and replays unchanged',
        () async {
      final raw = scopeCardJson(book: book, includeBook: book != null);
      final operation = CardImportOperation(h.api,
          novelId: h.novelId, operationId: 'legal-private');
      await operation.preview(utf8.encode(raw), 'private.json');
      final result = await operation.confirm();
      final row = await (h.db.select(h.db.characterCards)
            ..where((t) => t.id.equals(result.id)))
          .getSingle();
      expect(row.novelId, h.novelId);
      expect(jsonDecode(row.data)['vendor_unknown'],
          jsonDecode(raw)['vendor_unknown']);
      final preview = await h.api.previewCardImport(
          utf8.encode(raw), 'private.json',
          novelId: h.novelId);
      final before = await h.snapshot();
      h.store.events.clear();
      expect(
          await h.api.confirmCardImport(preview,
              operationId: 'legal-private', novelId: h.novelId),
          result);
      expect(await operation.confirm(), result);
      expect(await h.snapshot(), before);
      expect(h.store.events, isEmpty);
      expect(await h.api.cardManagedWorldbookId(result.id), isNull);
      final revision = (await h.api.listCardRevisions(result.id)).single;
      final archive = await (h.db.select(h.db.cardArchives)
            ..where((t) => t.sourceName.equals('private.json')))
          .getSingle();
      expect(archive.rawJson, raw);
      expect(jsonDecode(revision.data)['vendor_unknown'],
          jsonDecode(raw)['vendor_unknown']);
      expect(await h.store.fileFor(archive.originalPath).readAsBytes(),
          utf8.encode(raw));
    });
  }

  test(
      'same fingerprint global operation and edits survive private attempts and legal replay',
      () async {
    final bytes = utf8.encode(scopeCardJson());
    final preview = await h.api.previewCardImport(bytes, 'seed.json');
    final source = (await h.api.cardManagedWorldbookId(h.seedCardId))!;
    await (h.db.update(h.db.worldbooks)..where((t) => t.id.equals(source)))
        .write(const WorldbooksCompanion(
            entries: Value('[{"content":"SYNTHETIC_USER_EDIT"}]')));
    await h.unchanged('cross-scope-fingerprint-and-operation', () async {
      for (final id in [
        'seed',
        'new-private',
        'new-private',
        'another-private'
      ]) {
        await expectLater(
            h.api.confirmCardImport(preview,
                operationId: id, novelId: h.novelId),
            scopeRefusal);
      }
    });
    final beforeReplay = await h.snapshot();
    h.store.events.clear();
    expect((await h.api.confirmCardImport(preview, operationId: 'seed')).id,
        h.seedCardId);
    expect(await h.snapshot(), beforeReplay);
    expect(h.store.events, isEmpty);
    // Existing successful different-operation reuse semantics are preserved.
    expect(
        (await h.api.confirmCardImport(preview, operationId: 'global-reuse'))
            .id,
        h.seedCardId);
    expect(await h.db.select(h.db.cardArchives).get(), hasLength(1));
    expect(await h.api.cardManagedWorldbookId(h.seedCardId), source);
    expect(
        (await (h.db.select(h.db.worldbooks)..where((t) => t.id.equals(source)))
                .getSingle())
            .entries,
        contains('SYNTHETIC_USER_EDIT'));
  });

  test('refused identity can subsequently perform a valid global import',
      () async {
    final bytes = utf8.encode('${scopeCardJson()} ');
    final preview = await h.api.previewCardImport(bytes, 'later.json');
    await h.unchanged('refused-then-global', () async {
      await expectLater(
          h.api.confirmCardImport(preview,
              operationId: 'later', novelId: h.novelId),
          scopeRefusal);
    });
    final saved = await h.api.confirmCardImport(preview, operationId: 'later');
    expect(saved.id, isNot(h.seedCardId));
    expect(await h.api.cardManagedWorldbookId(saved.id), isNotNull);
  });

  test('authoritative bytes defeat forged empty display and fingerprint',
      () async {
    final empty = previewCardFile(
        utf8.encode(scopeCardJson(includeBook: false)), 'forged.json');
    final forged =
        _ForgedPreview(empty, scopeCardBytes(scopeCardJson(), 'json'));
    await h.unchanged('forged-empty-display', () async {
      await expectLater(
          h.api.confirmCardImport(forged,
              operationId: 'forged', novelId: h.novelId),
          scopeRefusal);
      await expectLater(
          h.api.describeCardImport(forged, novelId: h.novelId), scopeRefusal);
    });
    // A forged nonempty display must also not cause a false scope refusal.
    final reverse = _ForgedPreview(
        previewCardFile(forged.bytes, 'forged.json'), empty.bytes);
    final saved = await h.api.confirmCardImport(reverse,
        operationId: 'reverse-forged', novelId: h.novelId);
    expect(await h.api.cardManagedWorldbookId(saved.id), isNull);
    final archive = await (h.db.select(h.db.cardArchives)
          ..where((t) => t.sourceName.equals('forged.json')))
        .getSingle();
    expect(archive.rawJson, empty.rawJson);
    expect(archive.fingerprint, empty.fingerprint);
  });

  test('confirmation revalidates target after a legal private preview',
      () async {
    final preview = await h.api.previewCardImport(
        utf8.encode(scopeCardJson(includeBook: false)), 'stale.json',
        novelId: h.novelId);
    await h.db
        .customStatement('DELETE FROM scenarios WHERE id = ?', [h.novelId]);
    await h.unchanged('deleted-preview-target', () async {
      await expectLater(
          h.api.confirmCardImport(preview,
              operationId: 'stale', novelId: h.novelId),
          throwsA(isA<WritingTargetMissing>()));
    });
  });

  test(
      'application scope refusal invalidates an earlier preview and can recover',
      () async {
    final operation = CardImportOperation(h.api,
        novelId: h.novelId, operationId: 'preview-replacement');
    final allowed = utf8.encode(scopeCardJson(includeBook: false));
    await operation.preview(allowed, 'allowed.json');
    await h.unchanged('application-stale-preview', () async {
      await expectLater(
          operation.preview(utf8.encode(scopeCardJson()), 'denied.json'),
          scopeRefusal);
      expect(operation.confirm, throwsStateError);
      expect(operation.result, isNull);
    });
    await operation.preview(allowed, 'allowed.json');
    expect((await operation.confirm()).id, isNotEmpty);
  });

  test(
      'missing legacy deleted and blank targets retain target validation error',
      () async {
    final legacy = await h.api
        .saveScenario(name: 'Synthetic legacy', data: {'version': 1});
    final deleted =
        await h.api.createNovel(name: 'Synthetic deleted', data: {});
    await h.api.deleteNovel(deleted);
    final bytes = utf8.encode(scopeCardJson());
    final preview = await h.api.previewCardImport(bytes, 'invalid-target.json');
    await h.unchanged('invalid-targets', () async {
      for (final target in ['missing', '', legacy, deleted]) {
        await expectLater(
            h.api.previewCardImport(bytes, preview.fileName, novelId: target),
            throwsA(isA<WritingTargetMissing>()));
        await expectLater(
            h.api.confirmCardImport(preview,
                operationId: 'invalid-target', novelId: target),
            throwsA(isA<WritingTargetMissing>()));
      }
    });
  });

  final invalid = <String, List<int>>{
    'broken.png': [137, 80, 78, 71],
    'broken.json': utf8.encode('{'),
    'book.json': utf8.encode(scopeCardJson(book: 'wrong')),
    'entries.json': utf8.encode(scopeCardJson(book: {'entries': {}})),
    'entry.json': utf8.encode(scopeCardJson(book: {
      'entries': [42]
    })),
    'content.json': utf8.encode(scopeCardJson(book: {
      'entries': [
        {'content': []}
      ]
    })),
    'duplicate.json': utf8.encode(
        '{"name":"Synthetic","character_book":{"entries":[{"content":"a","content":"b"}]}}'),
  };
  for (final entry in invalid.entries) {
    test('${entry.key} retains parser error ahead of scope and target',
        () async {
      await h.unchanged('invalid-${entry.key}', () async {
        for (final target in [h.novelId, 'missing']) {
          await expectLater(
              h.api.previewCardImport(entry.value, entry.key, novelId: target),
              throwsA(isA<FormatException>()));
          await expectLater(
              h.api.importCardFile(entry.value, entry.key, novelId: target),
              throwsA(isA<FormatException>()));
          final format = entry.key.endsWith('.png') ? 'png' : 'json';
          final display = previewCardFile(
              scopeCardBytes(scopeCardJson(includeBook: false), format),
              entry.key);
          final forged =
              _ForgedPreview(display, Uint8List.fromList(entry.value));
          final Matcher error =
              ['content.json', 'duplicate.json'].contains(entry.key)
                  ? throwsA(isA<CardImportException>().having((e) => e.problem,
                      'problem', CardImportProblem.invalidEmbeddedBook))
                  : throwsA(isA<FormatException>());
          await expectLater(
              h.api.confirmCardImport(forged,
                  operationId: 'invalid-confirm', novelId: target),
              error);
        }
      });
    });
  }

  test(
      'refusal preserves an existing private pending operation and all its artifacts',
      () async {
    final bytes = scopeCardBytes(scopeCardJson(), 'json');
    final preview = await h.api.previewCardImport(bytes, 'pending.json');
    await h.db.into(h.db.cardFileOperations).insert(
        CardFileOperationsCompanion.insert(
            id: 'pending-private',
            fingerprint: preview.fingerprint,
            requestKey: jsonEncode(['json', 'pending.json']),
            kind: 'import',
            state: 'pending',
            cardId: 'pending-card',
            revisionId: 'pending-revision',
            archiveId: const Value('pending-archive'),
            paths: jsonEncode(['assets/imports/pending-private.json']),
            scope: Value(h.novelId)));
    await h.store.fileFor('staging/pending-private.part').writeAsBytes(bytes);
    await h.store
        .fileFor('assets/imports/pending-private.json')
        .writeAsBytes(bytes);
    await h.unchanged('preserve-pending', () async {
      await expectLater(
          h.api.confirmCardImport(preview,
              operationId: 'pending-private', novelId: h.novelId),
          scopeRefusal);
    });
  });

  test(
      'historical committed private import stops both replay and receipt without repair',
      () async {
    // Construct only a temporary synthetic historical anomaly.
    await (h.db.update(h.db.characterCards)
          ..where((t) => t.id.equals(h.seedCardId)))
        .write(CharacterCardsCompanion(novelId: Value(h.novelId)));
    await (h.db.update(h.db.cardFileOperations)
          ..where((t) => t.id.equals('seed')))
        .write(CardFileOperationsCompanion(scope: Value(h.novelId)));
    final preview = await h.api
        .previewCardImport(utf8.encode(scopeCardJson()), 'seed.json');
    await h.unchanged('historical-private-anomaly', () async {
      await expectLater(
          h.api.confirmCardImport(preview,
              operationId: 'seed', novelId: h.novelId),
          scopeRefusal);
      await expectLater(h.api.inspectCardImportReceipt('seed'), scopeRefusal);
    });
  });

  test(
      'historical result with mismatched card scope stops a global replay without repair',
      () async {
    await (h.db.update(h.db.characterCards)
          ..where((t) => t.id.equals(h.seedCardId)))
        .write(CharacterCardsCompanion(novelId: Value(h.novelId)));
    final preview = await h.api
        .previewCardImport(utf8.encode(scopeCardJson()), 'seed.json');
    await h.unchanged('historical-scope-mismatch', () async {
      await expectLater(
          h.api.confirmCardImport(preview, operationId: 'seed'),
          throwsA(isA<CardImportException>().having((e) => e.problem, 'problem',
              CardImportProblem.importOutcomeUnknown)));
      await expectLater(h.api.inspectCardImportReceipt('seed'),
          throwsA(isA<CardImportException>()));
    });
  });
}
