import 'package:drift/drift.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';

import 'support/turn_live_fixture.dart';

/// Regression: speaker planning must read the EFFECTIVE history (same rule as
/// the prompt/content projections), never an unselected group version.
///
/// `generation_handler.dart` `lastMsgs` (lastSpeaker, natural strategy) and
/// `_spokenSinceUserSet` (pooled strategy) used to filter only
/// session/story line/variant, so a hidden unselected group version positioned
/// after the last user message corrupted the plan: with effective history
/// "U1 -> c1(selected) -> U2 -> c2", adding an unselected c1 version after U2
/// flipped the chosen speaker from the correct c1 to c2.
///
/// Every assertion observes the characterId of the assistant row a REAL
/// generation turn creates (ApiChatGateway.generate -> handleUser ->
/// planSpeakers), never a query result, a pure planner call, or a body marker.
/// control and hidden-version scenarios are isolated: each `test` re-seeds in
/// setUp and runs exactly one generation, so a prior turn cannot leak into the
/// next scenario's history.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late AppDatabase db;
  late ApiClient api;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
      final key = (call.arguments as Map?)?['key'];
      return key == 'default_model' ? 'mock:speaker-effective' : null;
    });
    await Engine.initForTesting();
    db = Engine.instance.db;
    api = ApiClient();
    await seedTurnLiveFixture(db);
  });

  tearDown(() {
    Engine.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
  });

  Future<void> setStrategy(String s) async {
    await (db.update(db.conversations)..where((t) => t.id.equals('s1')))
        .write(ConversationsCompanion(speakerStrategy: Value(s)));
  }

  Future<void> msg(
    String id,
    String role,
    String content, {
    String? characterId,
    String? groupId,
    int version = 0,
    bool selected = true,
    String? variant,
    String session = 's1',
    String line = 'main',
    required int seconds,
  }) async {
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: id,
        sessionId: session,
        role: role,
        content: Value(content),
        characterId: Value(characterId),
        groupId: Value(groupId),
        version: Value(version),
        isSelected: Value(selected),
        variant: Value(variant),
        storyLineId: Value(line),
        createdAt:
            Value(DateTime.utc(2026, 1, 1).add(Duration(seconds: seconds)))));
  }

  /// Runs one real continuation turn and returns the characterId of the
  /// assistant row it actually created (the planner's chosen speaker).
  Future<String> chosenSpeaker({
    required bool gate,
    String content = '',
    String? speaker,
    String? replyTo,
  }) async {
    final before =
        (await db.select(db.messages).get()).map((m) => m.id).toSet();
    final gateway = ApiChatGateway(api);
    final meta = await gateway.loadMetadata('s1', ['c1', 'c2']);
    final result = await gateway.generate(
        ChatTurnRequest(
            sessionId: 's1',
            storyLineId: 'main',
            content: content,
            cards: meta.cards,
            memberRevisions: meta.memberRevisions,
            coordinator: gate,
            skipUserSave: replyTo != null,
            speakerOverride: speaker,
            replyToMessageId: replyTo),
        ChatCancellation(),
        (_) {});
    expect(result.outcome, ChatTurnOutcome.committed);
    final created = (await db.select(db.messages).get())
        .where((m) => !before.contains(m.id) && m.role == 'assistant')
        .toList();
    expect(created, hasLength(1),
        reason: 'pooled/natural must plan exactly one speaker');
    return created.single.characterId!;
  }

  // Effective history shared by the control and the hidden-version scenario:
  //   U1 -> R1v0(c1, selected, group g) -> U2 -> R2(c2, selected)
  // Effective spoken-since-U2 = {c2}, so the fair plan is c1 for both pooled
  // (unspoken=[c1]) and natural (lastSpeaker=c2 -> candidates=[c1]).
  Future<void> seedEffectiveHistory() async {
    await msg('u1', 'user', 'U1', seconds: 0);
    await msg('r1v0', 'assistant', 'R1v0',
        characterId: 'c1', groupId: 'g', version: 0, selected: true, seconds: 1);
    await msg('u2', 'user', 'U2', seconds: 2);
    await msg('r2', 'assistant', 'R2',
        characterId: 'c2', selected: true, seconds: 3);
  }

  for (final strategy in ['pooled', 'natural']) {
    for (final gate in [false, true]) {
      test(
          'control plans c1 strategy=$strategy gate=$gate',
          () async {
        await setStrategy(strategy);
        await seedEffectiveHistory();
        expect(await chosenSpeaker(gate: gate), 'c1');
      });

      test(
          'a hidden unselected c1 version after U2 must NOT change the plan strategy=$strategy gate=$gate',
          () async {
        await setStrategy(strategy);
        await seedEffectiveHistory();
        // Switched-back group g leaves v1 unselected but still the newest row,
        // after the last user message U2. The visible/effective history is
        // identical to the control, so the plan must stay c1.
        await msg('r1v1', 'assistant', 'R1v1',
            characterId: 'c1',
            groupId: 'g',
            version: 1,
            selected: false,
            seconds: 4);
        expect(await chosenSpeaker(gate: gate), 'c1',
            reason:
                'unselected version must be invisible to speaker inference');
      });
    }
  }

  for (final gate in [false, true]) {
    test('real API send/regenerate/switch-back/continue keeps c1 gate=$gate',
        () async {
      await setStrategy('manual');
      // U1 -> c1 replies (standalone r1).
      await chosenSpeaker(gate: gate, content: 'U1', speaker: 'c1');
      final r1 = (await db.select(db.messages).get())
          .singleWhere((m) => m.role == 'assistant' && m.characterId == 'c1');
      // drift stores createdAt with SECOND granularity; a real human gap is
      // reproduced with delays so the appended new version lands in a later
      // second than U2 (same-second ordering is covered by a dedicated test).
      await Future<void>.delayed(const Duration(seconds: 1));
      // U2 -> c2 replies.
      await chosenSpeaker(gate: gate, content: 'U2', speaker: 'c2');
      final u2 = (await db.select(db.messages).get())
          .singleWhere((m) => m.role == 'user' && m.content == 'U2');
      await Future<void>.delayed(const Duration(seconds: 1));
      // First regeneration of the OLD standalone r1: else branch appends a new
      // version after U2 and (per current product behavior) keeps successors.
      await chosenSpeaker(gate: gate, speaker: 'c1', replyTo: r1.id);

      final grouped =
          (await db.select(db.messages).get()).where((m) => m.groupId == r1.id);
      expect(grouped, hasLength(2));
      final v1 = grouped.singleWhere((m) => m.version == 1);
      expect(v1.characterId, 'c1');
      // Successors of r1 survive this round (truncation policy is unchanged).
      final survivors = await db.select(db.messages).get();
      expect(survivors.where((m) => m.role == 'user' && m.content == 'U2'),
          hasLength(1), reason: 'this fix must not delete successors');
      expect(
          survivors.where((m) =>
              m.role == 'assistant' &&
              m.characterId == 'c2' &&
              m.content != 'U2'),
          isNotEmpty);

      // Switch the group back to v0: v0 (selected) predates U2, v1 (unselected)
      // postdates it -> the straddler. The old version stays in the DB.
      await api.selectMessageVersion('s1', r1.id, r1.id);
      final after = await db.select(db.messages).get();
      expect(after.singleWhere((m) => m.id == r1.id).isSelected, isTrue);
      expect(after.singleWhere((m) => m.id == v1.id).isSelected, isFalse);
      // Still switchable forward again.
      await api.selectMessageVersion('s1', r1.id, v1.id);
      expect(
          (await db.select(db.messages).get())
              .singleWhere((m) => m.id == v1.id)
              .isSelected,
          isTrue);
      await api.selectMessageVersion('s1', r1.id, r1.id);

      // Continue with pooled: effective spoken-since-U2 = {c2}, so plan c1.
      await setStrategy('pooled');
      expect(await chosenSpeaker(gate: gate), 'c1',
          reason:
              'the unselected newer version after U2 must not make c1 look spoken');
      expect(u2.content, 'U2');
    });
  }

  test('same-second user/assistant boundary follows insertion order, not id',
      () async {
    await setStrategy('pooled');
    // A scoped scan may follow this index rather than rowid; the queries must
    // still resolve same-second ties by insertion order (rowid), never by id.
    await db.customStatement(
        'CREATE INDEX speaker_eff_scope ON messages(session_id, story_line_id, id DESC)');
    // Reverse-lexical ids: insertion (rowid) order is z-u1, a-r1, m-u2, b-r2.
    await msg('z-u1', 'user', 'U1', seconds: 0);
    await msg('a-r1', 'assistant', 'R1',
        characterId: 'c1', selected: true, seconds: 1);
    // m-u2 and its reply b-r2 share one second; b-r2 was inserted after m-u2,
    // so b-r2 is "since the last user message". Lexical id order would put
    // m-u2 after b-r2 and wrongly stop the scan at the user row.
    await msg('m-u2', 'user', 'U2', seconds: 5);
    await msg('b-r2', 'assistant', 'R2',
        characterId: 'c2', selected: true, seconds: 5);
    // Effective spoken-since-U2 = {c2} -> unspoken=[c1] -> c1.
    expect(await chosenSpeaker(gate: false), 'c1');
  });

  test('standalone deselected counts; variant and cross session/line excluded',
      () async {
    await setStrategy('pooled');
    await msg('u1', 'user', 'U1', seconds: 0);
    // Standalone (no group) assistant, isSelected=false: still effective
    // history, so c2 counts as spoken. The fix must NOT drop it.
    await msg('solo-c2', 'assistant', 'SOLO',
        characterId: 'c2', selected: false, seconds: 1);
    // variant bypass, other session and other story line never participate.
    await msg('dice-c1', 'assistant', 'DICE',
        characterId: 'c1', variant: 'dice_check', seconds: 2);
    await msg('x-session', 'assistant', 'X',
        characterId: 'c1', session: 's2', seconds: 3);
    await msg('x-line', 'assistant', 'X',
        characterId: 'c1', line: 'alt', seconds: 4);
    // Effective spoken-since-U1 = {c2} (solo-c2) -> unspoken=[c1] -> c1.
    expect(await chosenSpeaker(gate: false), 'c1');
  });
}
