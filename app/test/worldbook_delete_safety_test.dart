import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/worldbook_scope.dart';
import 'package:muse_app/core/db/app_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppDatabase db;
  late ApiClient api;
  late String novel;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('muse-b22-delete-');
    db = AppDatabase.forTesting(NativeDatabase(File('${dir.path}/test.db')));
    api = ApiClient.forDatabase(db);
    novel = await api.createNovel(name: 'novel', data: {});
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> remove(String id, bool private) => private
      ? api.deleteNovelWorldbook(novelId: novel, bookId: id)
      : api.deleteWorldbook(id);
  Future<List<Worldbook>> books() => db.select(db.worldbooks).get();

  for (final private in [false, true]) {
    final label = private ? 'private' : 'global';
    for (final source in [
      'session-single',
      'session-many',
      'current-card',
      'bound-old'
    ]) {
      test('BL01 $label $source rejects deletion and preserves exact rows',
          () async {
        final id =
            await api.saveWorldbook(name: 'G', novelId: private ? novel : null);
        final other = await api.saveWorldbook(
            name: 'other', novelId: private ? novel : null);
        final embedded = [
          {
            'nested': [
              {
                if (source == 'session-many')
                  'worldbook_ids': [other, id]
                else
                  'worldbook_id': id
              }
            ]
          }
        ];
        final card = await api.createCard({
          'name': 'member',
          if (source == 'current-card' || source == 'bound-old')
            'character_book': {'entries': embedded}
        }, novelId: private ? novel : null);
        String? sid;
        if (source != 'current-card') {
          sid = (await api.createSession(
                  mode: 'single',
                  memberIds: [card['id'] as String],
                  novelId: private ? novel : null,
                  worldbook: source.startsWith('session') ? embedded : []))
              .id;
        }
        if (source == 'bound-old') {
          await api.updateCard(card['id'] as String, {
            'character_book': {'entries': []}
          });
          expect((await api.getCard(card['id'] as String))['character_book'],
              {'entries': []});
        }
        if (sid != null) {
          expect(
              (await GenerationWorldbookScope.resolve(db, sid))
                  .allowedWorldbookIds,
              contains(id));
        }
        final before = await books();
        final sessions = await db.select(db.conversations).get();
        final revisions = await db.select(db.cardRevisions).get();
        await expectLater(remove(id, private), throwsStateError);
        expect(await books(), before);
        expect(await db.select(db.conversations).get(), sessions);
        expect(await db.select(db.cardRevisions).get(), revisions);
      });
    }

    for (final raw in [
      '{bad',
      '{}',
      '[1]',
      '[{"worldbook_id":null}]',
      '[{"worldbook_id":" "}]',
      '[{"worldbook_ids":"G"}]',
      '[{"worldbook_ids":[1]}]',
      '[{"nested":{"worldbook_ids":[""]}}]'
    ]) {
      test('BL01 $label malformed session $raw fails closed', () async {
        final id =
            await api.saveWorldbook(name: 'G', novelId: private ? novel : null);
        final card = await api.createCard({'name': 'member'});
        final sid = (await api.createSession(
                mode: 'single',
                memberIds: [card['id'] as String],
                novelId: private ? novel : null))
            .id;
        await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
            .write(ConversationsCompanion(worldbook: Value(raw)));
        final before = await books();
        await expectLater(remove(id, private), throwsA(anything));
        expect(await books(), before);
        expect(
            (await (db.select(db.conversations)..where((t) => t.id.equals(sid)))
                    .getSingle())
                .worldbook,
            raw);
      });
    }
    for (final inner in [
      3,
      {'entries': {}},
      {
        'entries': [null]
      },
      {
        'entries': [
          {'worldbook_id': false}
        ]
      }
    ]) {
      test('BL01 $label malformed character ${jsonEncode(inner)} fails closed',
          () async {
        final id =
            await api.saveWorldbook(name: 'G', novelId: private ? novel : null);
        // Raw synthetic row prevents card normalization from masking corruption.
        await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
            id: 'bad-card',
            name: 'bad',
            data: Value(jsonEncode({'name': 'bad', 'character_book': inner}))));
        final before = await books();
        await expectLater(remove(id, private), throwsA(anything));
        expect(await books(), before);
      });
    }
    test('BL01 $label no external references permits normal deletion',
        () async {
      final id =
          await api.saveWorldbook(name: 'G', novelId: private ? novel : null);
      final card = await api.createCard({
        'name': 'member',
        'character_book': {'entries': null}
      });
      await api.createSession(
          mode: 'single',
          memberIds: [card['id'] as String],
          novelId: private ? novel : null,
          worldbook: [
            {
              'unknown': [1, null],
              'worldbook_ids': null
            }
          ]);
      await remove(id, private);
      expect(await books(), isEmpty);
    });
  }
}
