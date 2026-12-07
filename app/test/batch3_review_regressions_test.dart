import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/session_contract.dart';
import 'support/session_isolation_fixture.dart';

class _VersionReadInterleave extends QueryInterceptor {
  Future<void> Function()? afterBoundRead;
  Future<void> Function()? afterCurrentRead;
  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String sql, List<Object?> args) async {
    final result = await executor.runSelect(sql, args);
    if (afterCurrentRead != null && sql.contains('character_cards')) {
      final callback = afterCurrentRead!;
      afterCurrentRead = null;
      await callback();
    }
    if (afterBoundRead != null && sql.contains('card_revisions')) {
      final callback = afterBoundRead!;
      afterBoundRead = null;
      await callback();
    }
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late String cardId, sid;
  late _VersionReadInterleave interleave;
  setUp(() async {
    interleave = _VersionReadInterleave();
    db = AppDatabase.forTesting(
        NativeDatabase.memory().interceptWith(interleave));
    api = legacyChatApi(db);
    cardId = (await api
            .createCard({'name': 'Original', 'description': 'PINNED'}))['id']
        as String;
    sid = (await api.startGameChat(
            operationId: 'primary',
            cardId: cardId,
            opening: GameChatOpening.none))
        .sessionId;
  });
  tearDown(() => db.close());

  test(
      'independent restore must reject an empty binding map and retain current state',
      () async {
    final before = await api.exportAll();
    final data = jsonDecode(before) as Map<String, dynamic>;
    (data['conversations'] as List).first['member_revisions'] = '{}';
    await expectLater(api.importAll(jsonEncode(data)), throwsFormatException);
    expect(await api.exportAll(), before);
  });

  test('independent group restore must reject a partial binding map', () async {
    final invited = (await api.createCard({'name': 'Invited'}))['id'] as String;
    final source = await api.groupSourceSnapshot(sid);
    final result = await api.createGroupFromSingle(
        operationId: 'primary-group',
        sourceSessionId: sid,
        sourceStoryLineId: source.line,
        sourceRevisions: source.revisions,
        sourceHistoryToken: source.historyToken,
        invitedRevisions: {
          invited: (await api.listCardRevisions(invited)).single.id
        },
        historyMode: GroupHistoryMode.newStory);
    final data = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    final row = (data['conversations'] as List)
        .firstWhere((r) => r['id'] == result.sessionId);
    final bindings =
        jsonDecode(row['member_revisions'] as String) as Map<String, dynamic>;
    bindings.remove(invited);
    row['member_revisions'] = jsonEncode(bindings);
    await expectLater(api.importAll(jsonEncode(data)), throwsFormatException);
  });

  test(
      'missing binding cannot silently follow a global card edit after restore',
      () async {
    final data = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    (data['conversations'] as List).first['member_revisions'] = '{}';
    try {
      await api.importAll(jsonEncode(data));
    } on FormatException {
      return; // Failing closed is an acceptable recovery outcome.
    }
    await api.updateCard(cardId, {'description': 'UNCONFIRMED_GLOBAL'});
    try {
      final read = await boundCard(db, sid, cardId);
      expect(read['description'], 'PINNED',
          reason:
              'Restored independent sessions cannot adopt an unconfirmed global edit.');
    } on StateError {
      return; // Runtime also may reject the corrupted binding.
    }
  });

  test(
      'existing game author desk must use the conversation-bound card, not unaccepted global edits',
      () async {
    await api.updateCard(cardId, {'description': 'UNCONFIRMED_GLOBAL'});
    final context = await api.getAuthorDeskContext(sid);
    final cards = context['cards'] as List;
    expect(cards.single['description'], 'PINNED');
  });

  test(
      'continuation preserves historical sender revision after source member replacement',
      () async {
    await api.deleteSession(sid);
    sid = (await api.startGameChat(
            operationId: 'history',
            cardId: cardId,
            opening: GameChatOpening.firstMes('ORIGINAL_HISTORY')))
        .sessionId;
    final replacement =
        (await api.createCard({'name': 'Replacement'}))['id'] as String;
    final invited = (await api.createCard({'name': 'Invited'}))['id'] as String;
    await api.updateSessionMembers(sid, [replacement]);
    await api.updateCard(cardId, {'name': 'UNCONFIRMED_RENAME'});
    final sourceMetadata = await ApiChatGateway(api).loadMetadata(sid, []);
    expect(sourceMetadata.names[cardId], 'Original');
    final source = await api.groupSourceSnapshot(sid);
    final group = await api.createGroupFromSingle(
        operationId: 'history-group',
        sourceSessionId: sid,
        sourceStoryLineId: source.line,
        sourceRevisions: source.revisions,
        sourceHistoryToken: source.historyToken,
        invitedRevisions: {
          invited: (await api.listCardRevisions(invited)).single.id
        },
        historyMode: GroupHistoryMode.continueCurrent);
    final metadata =
        await ApiChatGateway(api).loadMetadata(group.sessionId, []);
    expect(metadata.names[cardId], 'Original',
        reason:
            'Copied public history must retain the source-bound historical identity.');
    expect(metadata.cards.containsKey(cardId), isFalse,
        reason:
            'Historical identity does not grant current generation membership.');
  });

  test(
      'comparison target data must match the exact target revision during a global edit',
      () async {
    await api.updateCard(cardId, {'description': 'FIRST_TARGET'});
    interleave.afterBoundRead = () =>
        api.updateCard(cardId, {'description': 'SECOND_TARGET'}).then((_) {});
    final comparison = (await api.sessionCardVersions(sid)).single;
    final target = await (db.select(db.cardRevisions)
          ..where((t) => t.id.equals(comparison.currentRevisionId!)))
        .getSingle();
    expect(comparison.current, jsonDecode(target.data),
        reason:
            'The compared contents must be those of the revision that confirmation will apply.');
  });

  test(
      'current session contract backup cannot silently downgrade a missing memory policy to legacy sharing',
      () async {
    final before = await api.exportAll();
    final data = jsonDecode(before) as Map<String, dynamic>;
    expect(data['sessionContractVersion'], 1);
    (data['conversations'] as List).first.remove('memory_scope');
    await expectLater(api.importAll(jsonEncode(data)), throwsFormatException);
    expect(await api.exportAll(), before);
  });

  test(
      'comparison pins data after current pointer read while global current advances again',
      () async {
    await api.updateCard(cardId, {'description': 'EXACT_FIRST_TARGET'});
    final expected = (await api.listCardRevisions(cardId)).last.id;
    interleave.afterCurrentRead = () => api.updateCard(
        cardId, {'description': 'LATER_SECOND_TARGET'}).then((_) {});
    final comparison = (await api.sessionCardVersions(sid)).single;
    expect(comparison.currentRevisionId, expected);
    expect(comparison.current['description'], 'EXACT_FIRST_TARGET');
    expect(comparison.used['description'], 'PINNED');
  });
  test(
      'export must not invent a new independent binding from global current when its stored binding is lost',
      () async {
    await db.customStatement(
        'UPDATE conversations SET member_revisions=NULL WHERE id=?', [sid]);
    await api.updateCard(cardId, {'description': 'UNCONFIRMED_GLOBAL'});
    await expectLater(api.exportAll(), throwsFormatException);
    await expectLater(api.exportPortableBackup(), throwsFormatException);
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    expect(row.memberRevisions, null,
        reason:
            'Export cannot repair source state by adopting a global revision.');
  });
}
