import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/writing.dart';

class _AfterPublishStore extends CardArtStore {
  _AfterPublishStore(super.rootDir, this.afterPublish);

  final Future<void> Function() afterPublish;

  @override
  Future<void> publish(
      String operationId, String relativePath, Uint8List bytes) async {
    await super.publish(operationId, relativePath, bytes);
    await afterPublish();
  }
}

void main() {
  late AppDatabase db;
  late Directory root;
  late ApiClient api;
  final bytes = utf8.encode('{"name":"Imported character"}');

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    root = await Directory.systemTemp.createTemp('muse_import_scope_');
    api = ApiClient.forDatabase(db, cardArtStore: CardArtStore(root.path));
  });

  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });

  Future<void> expectNoImportedData() async {
    expect(await db.select(db.characterCards).get(), isEmpty);
    expect(await db.select(db.cardArchives).get(), isEmpty);
    expect(await db.select(db.cardRevisions).get(), isEmpty);
    expect(await root.list(recursive: true).where((e) => e is File).toList(),
        isEmpty);
  }

  test('manual private creation rejects missing, legacy and deleted targets',
      () async {
    final legacy = await api.saveScenario(name: 'Legacy', data: {'version': 1});
    final deleted = await api.createNovel(name: 'Deleted', data: {});
    await api.deleteNovel(deleted);
    for (final target in ['missing', legacy, deleted]) {
      await expectLater(api.createCard({'name': 'Private'}, novelId: target),
          throwsA(isA<WritingTargetMissing>()));
      await expectNoImportedData();
    }
    expect(await db.select(db.cardFileOperations).get(), isEmpty);
  });

  test('manual valid private creation remains scoped and survives backup',
      () async {
    final novel = await api.createNovel(name: 'Work', data: {});
    final card = await api.createCard({'name': 'Private'}, novelId: novel);
    expect((await api.writingCharacters(novel)).single['id'], card['id']);
    expect(await api.listGameCards(), isEmpty);
    await api.importAll(await api.exportAll());
    expect((await api.writingCharacters(novel)).single['id'], card['id']);
    expect(await api.listGameCards(), isEmpty);
  });

  test(
      'missing private target rejects before creating an operation or resource',
      () async {
    await expectLater(
        api.importCardFile(bytes, 'card.json', novelId: 'missing'),
        throwsA(isA<WritingTargetMissing>()));
    await expectNoImportedData();
    expect(await db.select(db.cardFileOperations).get(), isEmpty);
  });

  test('legacy scenario cannot be used as a private novel import target',
      () async {
    final scenario =
        await api.saveScenario(name: 'Legacy', data: {'version': 1});
    await expectLater(api.importCardFile(bytes, 'card.json', novelId: scenario),
        throwsA(isA<WritingTargetMissing>()));
    await expectNoImportedData();
    expect(await db.select(db.cardFileOperations).get(), isEmpty);
  });

  test('work deleted after preview rejects confirmation without leftover data',
      () async {
    final novel = await api.createNovel(name: 'Work', data: {});
    final preview = await api.previewCardImport(bytes, 'card.json');
    await api.deleteNovel(novel);
    await expectLater(
        api.confirmCardImport(preview,
            operationId: 'deleted-preview', novelId: novel),
        throwsA(isA<WritingTargetMissing>()));
    await expectNoImportedData();
    expect(await db.select(db.cardFileOperations).get(), isEmpty);
  });

  for (final remove in [true, false]) {
    test(
        'target ${remove ? 'deleted' : 'changed to scenario'} during publication rolls back and same operation retries',
        () async {
      final novel = await api.createNovel(name: 'Work', data: {});
      final row = await db.select(db.scenarios).getSingle();
      final preview = await api.previewCardImport(bytes, 'card.json');
      final interrupted = ApiClient.forDatabase(db,
          cardArtStore: _AfterPublishStore(root.path, () async {
            // Simulate storage changing outside the serialized local file queue.
            if (remove) {
              await db.customStatement(
                  'DELETE FROM scenarios WHERE id = ?', [novel]);
            } else {
              await db.customStatement(
                  'UPDATE scenarios SET data = ? WHERE id = ?', [
                jsonEncode({'version': 1}),
                novel
              ]);
            }
          }));
      await expectLater(
          interrupted.confirmCardImport(preview,
              operationId: 'publication-race', novelId: novel),
          throwsA(isA<WritingTargetMissing>()));
      await expectNoImportedData();
      expect((await db.select(db.cardFileOperations).get()).single.state,
          'failed');
      // A retry while the target is invalid must not publish a resource.
      await expectLater(
          api.confirmCardImport(preview,
              operationId: 'publication-race', novelId: novel),
          throwsA(isA<WritingTargetMissing>()));
      await expectNoImportedData();
      await db.into(db.scenarios).insertOnConflictUpdate(row.toCompanion(true));
      final result = await api.confirmCardImport(preview,
          operationId: 'publication-race', novelId: novel);
      expect(
          await api.confirmCardImport(preview,
              operationId: 'publication-race', novelId: novel),
          result);
      expect((await db.select(db.characterCards).get()).single.novelId, novel);
      expect(await db.select(db.cardArchives).get(), hasLength(1));
      expect(await db.select(db.cardRevisions).get(), hasLength(1));
    });
  }

  test(
      'valid private import retries and restores without leaking into global cards',
      () async {
    final novel = await api.createNovel(name: 'Work', data: {});
    final preview = await api.previewCardImport(bytes, 'card.json');
    final result = await api.confirmCardImport(preview,
        operationId: 'private-import', novelId: novel);
    expect(
        await api.confirmCardImport(preview,
            operationId: 'private-import', novelId: novel),
        result);
    expect(await api.listGameCards(), isEmpty);
    expect(await api.listCards(includePrivate: false), isEmpty);
    expect((await api.writingCharacters(novel)).single['id'], result.id);
    final snapshot = await api.exportAll();
    await api.importAll(snapshot);
    expect((await api.writingCharacters(novel)).single['id'], result.id);
    expect(await api.listGameCards(), isEmpty);
  });
}
