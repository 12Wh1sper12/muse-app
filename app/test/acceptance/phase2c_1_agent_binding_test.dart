import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import '../support/session_isolation_fixture.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/scoped_summary.dart';
import 'package:muse_app/core/session_contract.dart';
import 'package:muse_app/core/turn_snapshot.dart';
import 'package:muse_app/ui/chat/chat_configuration_sheet.dart';

final _time = DateTime.utc(2026);

Matcher _issue(String code) =>
    isA<AgentBindingException>().having((e) => e.code, 'code', code);

class _Fixture {
  final Directory dir;
  final databases = <AppDatabase>[];
  late AppDatabase db;
  late ApiClient api;
  late String session, a, b;
  bool allowed = true;
  final keys = <String, String>{
    'default_model': 'wire:global',
    'global_llm_params': '{"temperature":0.4,"top_p":0.8,"max_tokens":1200}',
    'base_url_wire': 'http://127.0.0.1:45190/v1',
    'api_key_wire': 'synth-key',
    'model_entries': jsonEncode([
      for (final model in ['alpha', 'global', 'alternate', 'disabled'])
        {
          'id': 'wire:$model',
          'provider': 'wire',
          'model': model,
          'enabled': model != 'disabled',
        }
    ]),
  };

  _Fixture(this.dir);

  AppDatabase open([String file = 'muse.db']) {
    final database = AppDatabase.forTesting(NativeDatabase.createInBackground(
        File.fromUri(dir.uri.resolve(file)),
        setup: (db) => db.execute('PRAGMA busy_timeout=3000')));
    databases.add(database);
    return database;
  }

  ApiClient client(AppDatabase db, [String resources = 'resources']) =>
      ApiClient.forDatabase(db,
          cardArtStore: CardArtStore(dir.uri.resolve(resources).toFilePath()),
          strictSessionAllowed: (id) => allowed && id == session);

  Future<void> setup() async {
    db = open();
    api = client(db);
    a = (await api.createCard({
      'name': '角色甲',
      'default_model_id': 'wire:alpha',
      'preset': {'top_p': 0.45, 'frequency_penalty': -0.2},
    }))['id'] as String;
    b = (await api.createCard({'name': '角色乙'}))['id'] as String;
    session = (await legacyChatApi(db).createSession(
            mode: 'group', memberIds: [a, b], name: '2c fixture'))
        .id;
    await markFixtureStrict(db, session);
  }

  AgentBindingScope scope(String owner, [String line = 'main']) =>
      (sessionId: session, storyLineId: line, characterId: owner);
  ScopedSummaryKey key(String owner) =>
      ScopedSummaryKey.private(session, 'main', owner);

  Future<AgentBindingProposal> propose(
    String owner, {
    AgentBindingAction action = AgentBindingAction.edit,
    String? modelId,
    Map<String, Object?> sampling = const {},
  }) async =>
      api.previewAgentBindingChange(await api.inspectAgentBinding(scope(owner)),
          action: action, modelId: modelId, sampling: sampling);

  Future<AgentBindingSettings> initialize(String owner) async =>
      api.confirmAgentBindingChange(
          await propose(owner, action: AgentBindingAction.initialize),
          authorizePrivateContext: true);

  Future<void> append(String id) =>
      withEffectiveHistoryMutation(db, session, 'main', () async {
        await db.into(db.messages).insert(MessagesCompanion.insert(
              id: id,
              sessionId: session,
              role: 'user',
              content: Value('fixture message $id'),
              createdAt: Value(_time),
            ));
      });

  Future<void> summary(String owner) async {
    final result = await refreshScopedSummary(db, key(owner),
        messageTrigger: 1, generate: (_, __) async => 'private summary $owner');
    expect(result.status, ScopedSummaryRefreshStatus.rebuilt);
  }

  Future<void> state(String owner, {bool verified = true}) async {
    final auth =
        (await readFixedAgentAuthorization(db, session, 'main', owner))!;
    final history = await readEffectiveHistoryState(db, session, 'main');
    await db.into(db.characterAgentStates).insertOnConflictUpdate(
          CharacterAgentStatesCompanion.insert(
            sessionId: session,
            storyLineId: 'main',
            characterId: owner,
            stateJson: const Value('{"fixture":"verified separately"}'),
            effectiveHistoryRevision: Value(history.revision),
            effectiveHistoryDigest: Value(history.digest),
            authorizationDigest:
                Value(verified ? fixedAgentAuthorizationDigest(auth) : null),
            createdAt: _time,
            updatedAt: _time,
          ),
        );
  }

  Future<CharacterAgentState> opaque(String owner) =>
      (db.select(db.characterAgentStates)
            ..where((row) => row.characterId.equals(owner)))
          .getSingle();

  Future<CharacterPrivateSummary> privateSummary(String owner) =>
      (db.select(db.characterPrivateSummaries)
            ..where((row) => row.characterId.equals(owner)))
          .getSingle();

  Future<SessionModelOverrideSettings> overlays([String line = 'main']) =>
      api.inspectSessionModelOverrides(session, line);

  Future<SessionModelOverrideProposal> overlayProposal(
          SessionModelOverrideAction action,
          {String? owner,
          String? modelId,
          String line = 'main'}) async =>
      api.previewSessionModelOverride(await overlays(line),
          action: action, characterId: owner, modelId: modelId);

  Future<void> close(AppDatabase db) async {
    databases.remove(db);
    await db.close();
  }

  Future<ChatWorkspace> workspace() => ChatWorkspace.open(api, session, [a, b],
      versionHistory: MessageVersionHistory(db));

  Future<void> dispose() async {
    for (final database in databases.toList()) {
      await close(database);
    }
    await dir.delete(recursive: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _Fixture f;
  setUp(() async {
    f = _Fixture(await Directory.systemTemp.createTemp('muse-2c1-'));
    messenger.setMockMethodCallHandler(storage, (call) async {
      final key = (call.arguments as Map)['key'];
      return call.method == 'read' ? f.keys[key] : null;
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(storage, null);
    await f.dispose();
  });

  group('file database', () {
    setUp(() => f.setup());

    test('MODEL-02 story and member CAS, rollback, restart and deletion',
        () async {
      final alt = await f.api.createStoryLineInSession(f.session, 'Alt');
      await f.api.updateModelOverride(f.session, 'wire:alternate');
      final adopt =
          await f.overlayProposal(SessionModelOverrideAction.adoptLegacy);
      await f.api.switchStoryLineInSession(f.session, alt);
      await expectLater(f.api.confirmSessionModelOverride(adopt),
          throwsA(_issue('override_conflict')));
      expect((await f.overlays(alt)).byCharacter, isEmpty);
      await f.api.confirmSessionModelOverride(await f.overlayProposal(
          SessionModelOverrideAction.dismissLegacy,
          line: alt));
      expect((await f.overlays(alt)).pendingLegacyModel, isNull);
      await f.api.switchStoryLineInSession(f.session, 'main');
      expect((await f.overlays()).pendingLegacyModel, 'wire:alternate');
      await f.api.confirmSessionModelOverride(
          await f.overlayProposal(SessionModelOverrideAction.adoptLegacy));
      final main = (await f.overlays()).byCharacter;
      final otherDb = f.open();
      final other = f.client(otherDb);
      final a = await f.overlayProposal(SessionModelOverrideAction.clearAgent,
          owner: f.a);
      final otherBase =
          await other.inspectSessionModelOverrides(f.session, 'main');
      final b = await other.previewSessionModelOverride(otherBase,
          action: SessionModelOverrideAction.clearAgent, characterId: f.b);
      final outcomes = await Future.wait([
        f.api
            .confirmSessionModelOverride(a)
            .then<Object?>((_) => null, onError: (Object error) => error),
        other
            .confirmSessionModelOverride(b)
            .then<Object?>((_) => null, onError: (Object error) => error),
      ]);
      expect(
        outcomes,
        unorderedEquals([isNull, _issue('override_conflict')]),
        reason: 'unexpected concurrent override outcomes: $outcomes',
      );
      final remaining = (await f.overlays()).byCharacter.entries.single;
      expect(remaining.value, main[remaining.key]);
      await f.close(otherDb);

      final stale = await f.overlayProposal(SessionModelOverrideAction.setAll,
          modelId: 'wire:global');
      final c = (await f.api.createCard({'name': '角色丙'}))['id'] as String;
      await f.api.updateSessionMembers(f.session, [f.a, f.b, c]);
      await expectLater(f.api.confirmSessionModelOverride(stale),
          throwsA(_issue('override_conflict')));
      expect((await f.overlays()).byCharacter[c], isNull);
      final next = await f.overlayProposal(SessionModelOverrideAction.setAll,
          modelId: 'wire:global');
      final before = await f.db.select(f.db.conversations).getSingle();
      await f.db.customStatement('CREATE TRIGGER fail_override_update '
          'AFTER UPDATE OF strict_model_overrides ON conversations '
          "BEGIN SELECT RAISE(ABORT, 'simulated override failure'); END");
      await expectLater(
          f.api.confirmSessionModelOverride(next), throwsA(anything));
      expect(await f.db.select(f.db.conversations).getSingle(), before);
      await f.db.customStatement('DROP TRIGGER fail_override_update');
      await f.api.confirmSessionModelOverride(next);
      final saved = (await f.overlays()).byCharacter;
      expect(saved.keys, unorderedEquals([f.a, f.b, c]));
      expect(saved.values.map((entry) => entry.changeId).toSet(), hasLength(1));
      await f.close(f.db);
      f.db = f.open();
      f.api = f.client(f.db);
      expect((await f.overlays()).byCharacter, saved);
      expect((await f.overlays()).pendingLegacyModel, isNull);
      await f.api.updateSessionMembers(f.session, [f.a, f.b]);
      await f.api.updateSessionMembers(f.session, [f.a, f.b, c]);
      expect(
          (await f.overlays()).byCharacter, {f.a: saved[f.a], f.b: saved[f.b]});
      await f.api.deleteStoryLineInSession(f.session, alt);
      await f.api.deleteCard(f.a);
      expect((await f.overlays()).byCharacter, {f.b: saved[f.b]});
      final row = await f.db.select(f.db.conversations).getSingle();
      expect(row.strictModelOverrides, isNot(contains(alt)));
      expect(row.modelOverride, 'wire:alternate');
      await f.api.deleteSession(f.session);
      expect(await f.db.select(f.db.conversations).get(), isEmpty);
    });

    test('v28 JSON and portable preserve overrides and separately proved state',
        () async {
      await f.initialize(f.a);
      await f.initialize(f.b);
      await f.append('m1');
      await f.state(f.a);
      await f.summary(f.a);
      await f.api.confirmSessionModelOverride(await f.overlayProposal(
          SessionModelOverrideAction.setAll,
          modelId: 'wire:alternate'));
      final expected = (await f.overlays()).byCharacter;
      final plain = await f.api.exportAll();
      final portable = await f.api.exportPortableBackup();
      expect(plain, isNot(contains('synth-key')));
      expect(portable, isNot(contains('45190')));
      final target = f.open('restored.db');
      final reader = f.client(target, 'restored-resources');
      await reader.importAll(plain);
      expect(
          (await reader.inspectSessionModelOverrides(f.session, 'main'))
              .byCharacter,
          expected);
      f.keys.remove('api_key_wire');
      await reader.importPortableBackup(portable,
          operationId: 'restored-overlay');
      final offline =
          await reader.inspectSessionModelOverrides(f.session, 'main');
      expect(offline.byCharacter, expected);
      expect(offline.modelIssues['wire:alternate'], _issue('provider_route'));
      expect(await target.select(target.characterAgentStates).getSingle(),
          await f.opaque(f.a));
      final summary =
          await target.select(target.characterPrivateSummaries).getSingle();
      expect(summary, await f.privateSummary(f.a));

      for (final defect in ['orphan owner', 'removed line', 'missing field']) {
        final corrupt = jsonDecode(plain) as Map<String, dynamic>;
        final row = (corrupt['conversations'] as List).single as Map;
        final overlay =
            jsonDecode(row['strict_model_overrides'] as String) as Map;
        final lines = overlay['by_story_line'] as Map<String, dynamic>;
        final line = lines['main'] as Map;
        switch (defect) {
          case 'orphan owner':
            final owners = line['by_character'] as Map;
            owners['other-session-owner'] = owners.remove(f.a);
          case 'removed line':
            lines['deleted-line'] = lines.remove('main');
          case 'missing field':
            line.remove('revision');
        }
        row['strict_model_overrides'] = canonicalJson(overlay);
        await expectLater(
            reader.importAll(jsonEncode(corrupt)), throwsFormatException);
        expect(
            (await reader.inspectSessionModelOverrides(f.session, 'main'))
                .byCharacter,
            expected);
      }
    });

    test('freezes fixed card and global defaults, then restores explicitly',
        () async {
      final initial =
          await f.propose(f.a, action: AgentBindingAction.initialize);
      expect(initial.source, AgentBindingModelSource.fixedCard);
      expect(initial.preset.temperature, 0.4);
      expect(initial.preset.topP, 0.45);
      expect(initial.preset.frequencyPenalty, -0.2);
      final first = await f.api
          .confirmAgentBindingChange(initial, authorizePrivateContext: false);
      expect(first.stateIssue, _issue('agent_state_unready'));
      expect(first.binding!.revision, 0);
      final b = await f.initialize(f.b);
      expect(b.binding!.modelId, 'wire:global');
      expect(b.stateIssue, isNull);
      final initialized = await f.db.select(f.db.characterAgentStates).get();
      expect(initialized.map((row) => row.characterId),
          unorderedEquals([f.a, f.b]));
      expect(initialized.every((row) => row.revision == 0), isTrue);
      await f.api.updateCard(f.a, {
        'default_model_id': 'wire:alternate',
        'preset': {'top_p': 0.9}
      });
      f.keys['default_model'] = 'wire:alternate';
      f.keys['global_llm_params'] = '{"temperature":1.25,"max_tokens":2000}';
      await f.close(f.db);
      f.db = f.open();
      f.api = f.client(f.db);
      expect(
          await f.db
              .customSelect('PRAGMA user_version')
              .getSingle()
              .then((row) => row.read<int>('user_version')),
          31);
      expect((await f.api.inspectAgentBinding(f.scope(f.a))).binding,
          first.binding);
      expect(
          (await f.api.inspectAgentBinding(f.scope(f.b))).binding, b.binding);
      final same = await f.propose(f.a, sampling: {'temperature': 0.4});
      expect(
          (await f.api.confirmAgentBindingChange(same,
                  authorizePrivateContext: true))
              .binding,
          first.binding);
      final restore =
          await f.propose(f.a, action: AgentBindingAction.restoreInheritance);
      expect(restore.route.modelId, 'wire:alpha');
      expect(restore.preset.topP, 0.45);
      expect(restore.preset.temperature, 1.25);
      final restored = await f.api
          .confirmAgentBindingChange(restore, authorizePrivateContext: false);
      expect(restored.binding!.cardRevisionId, first.cardRevisionId);
      expect(restored.binding!.revision, 1);
      final restoreB =
          await f.propose(f.b, action: AgentBindingAction.restoreInheritance);
      expect(restoreB.source, AgentBindingModelSource.global);
      expect(restoreB.route.modelId, 'wire:alternate');
      expect(
          (await f.api.inspectAgentBinding(f.scope(f.b))).binding, b.binding);
    });

    test('two SQLite connections give one winner and reject a stale revision',
        () async {
      await f.initialize(f.a);
      final peer = f.client(f.open());
      final base = await peer.inspectAgentBinding(f.scope(f.a));
      final proposalA = await f.propose(f.a, sampling: {'temperature': 0.2});
      final proposalB = await peer.previewAgentBindingChange(base,
          action: AgentBindingAction.edit, sampling: {'temperature': 0.9});
      final values = await Future.wait([
        f.api
            .confirmAgentBindingChange(proposalA, authorizePrivateContext: true)
            .then<Object>((value) => value, onError: (Object issue) => issue),
        peer
            .confirmAgentBindingChange(proposalB, authorizePrivateContext: true)
            .then<Object>((value) => value, onError: (Object issue) => issue),
      ]);
      expect(
        values,
        unorderedEquals(
            [isA<AgentBindingSettings>(), _issue('binding_conflict')]),
        reason: 'unexpected concurrent binding outcomes: $values',
      );
      final latest = await f.api.inspectAgentBinding(f.scope(f.a));
      expect(latest.binding!.revision, 1);
      expect(latest.binding,
          values.whereType<AgentBindingSettings>().single.binding);
      await expectLater(
          f.api.confirmAgentBindingChange(proposalA,
              authorizePrivateContext: true),
          throwsA(_issue('binding_conflict')));
    });

    test('scope protects active line, fixed revision, owner and rollout',
        () async {
      final first = await f.initialize(f.a);
      final badScope = f.scope('departed-owner');
      await expectLater(
          f.api.inspectAgentBinding(badScope), throwsA(_issue('binding_card')));
      final old = await f.propose(f.a, modelId: 'wire:alternate');
      final line = await f.api.createStoryLineInSession(f.session, '隔离线');
      await expectLater(f.api.inspectAgentBinding(f.scope(f.a, line)),
          throwsA(_issue('binding_scope')));
      await f.api.switchStoryLineInSession(f.session, line);
      await expectLater(
          f.api.confirmAgentBindingChange(old, authorizePrivateContext: true),
          throwsA(_issue('binding_scope')));
      final freshLine = await f.api.inspectAgentBinding(f.scope(f.a, line));
      expect(freshLine.binding!.storyLineId, line);
      expect(freshLine.binding!.modelId, 'wire:alpha');
      expect(freshLine.stateIssue, isNull);
      await f.api.switchStoryLineInSession(f.session, 'main');
      await (f.db.update(f.db.characterAgentBindings)
            ..where((row) => row.characterId.equals(f.a)))
          .write(CharacterAgentBindingsCompanion(
              cardRevisionId:
                  Value((await f.api.getSessionBindings(f.session))[f.b]!)));
      await expectLater(f.api.inspectAgentBinding(f.scope(f.a)),
          throwsA(_issue('binding_card')));
      await (f.db.update(f.db.characterAgentBindings)
            ..where((row) => row.characterId.equals(f.a)))
          .write(CharacterAgentBindingsCompanion(
              cardRevisionId: Value(first.cardRevisionId)));
      f.allowed = false;
      await expectLater(f.api.inspectAgentBinding(f.scope(f.a)),
          throwsA(_issue('binding_not_allowed')));
    });

    test('preview identifies exact route and fails closed on changes',
        () async {
      final initial =
          await f.propose(f.b, action: AgentBindingAction.initialize);
      expect(initial.route.endpoint.toString(), 'http://127.0.0.1:45190/v1');
      f.keys['default_model'] = 'wire:alternate';
      await expectLater(
          f.api.confirmAgentBindingChange(initial,
              authorizePrivateContext: true),
          throwsA(_issue('binding_conflict')));
      final routed =
          await f.propose(f.b, action: AgentBindingAction.initialize);
      f.keys['base_url_wire'] = 'http://127.0.0.1:45191/v1';
      await expectLater(
          f.api
              .confirmAgentBindingChange(routed, authorizePrivateContext: true),
          throwsA(_issue('binding_conflict')));
      f.keys['base_url_wire'] = 'http://127.0.0.1:45190/v1';
      f.keys['api_key_wire'] = 'rotated-key';
      final saved = await f.api
          .confirmAgentBindingChange(routed, authorizePrivateContext: false);
      expect(saved.binding!.modelId, 'wire:alternate');
      f.keys['base_url_wire'] =
          'https://alice:secret@example.test/v1?key=secret';
      final unavailable = await f.api.inspectAgentBinding(f.scope(f.b));
      expect(unavailable.binding, saved.binding);
      expect(unavailable.modelIssue, _issue('provider_route'));
      expect(unavailable.modelIssue.toString(), isNot(contains('secret')));
      await expectLater(f.propose(f.b, modelId: 'wire:disabled'),
          throwsA(_issue('model_unavailable')));
      f.keys['base_url_wire'] = 'http://127.0.0.1:45190/v1';
      await expectLater(f.propose(f.b, sampling: {'max_tokens': 1200.5}),
          throwsA(_issue('binding_preset')));
      await expectLater(f.api.resolveStrictAgentBase(f.scope(f.b)),
          throwsA(_issue('agent_state_unready')));
    });

    test('re-signs valid state and independent prefix summary only for A',
        () async {
      await f.initialize(f.a);
      final b = await f.initialize(f.b);
      await f.append('covered');
      await f.summary(f.a);
      await f.summary(f.b);
      await f.append('later');
      await f.state(f.a);
      await f.state(f.b);
      final aState = await f.opaque(f.a);
      final aSummary = await f.privateSummary(f.a);
      final bState = await f.opaque(f.b);
      final bSummary = await f.privateSummary(f.b);
      final history = await readEffectiveHistoryState(f.db, f.session, 'main');
      final saved = await f.api.confirmAgentBindingChange(
          await f.propose(f.a, modelId: 'wire:alternate', sampling: {
            'max_tokens': 1750,
            'stop': ['THE END']
          }),
          authorizePrivateContext: true);
      final base = await f.api.resolveStrictAgentBase(f.scope(f.a));
      final digest = fixedAgentAuthorizationDigest(base.authorization);
      expect(saved.stateIssue, isNull);
      expect(base.route.modelId, 'wire:alternate');
      expect(base.preset.maxTokens, 1750);
      expect(base.preset.stop, ['THE END']);
      expect(digest, isNot(aState.authorizationDigest));
      expect(await f.opaque(f.a),
          aState.copyWith(authorizationDigest: Value(digest)));
      expect(await f.privateSummary(f.a),
          aSummary.copyWith(authorizationDigest: Value(digest)));
      expect(await readScopedSummaryForInjection(f.db, f.key(f.a)),
          aSummary.privateSummary);
      expect(await f.opaque(f.b), bState);
      expect(await f.privateSummary(f.b), bSummary);
      expect(
          (await f.api.inspectAgentBinding(f.scope(f.b))).binding, b.binding);
      final after = await readEffectiveHistoryState(f.db, f.session, 'main');
      expect((after.revision, after.nonAppendRevision, after.digest),
          (history.revision, history.nonAppendRevision, history.digest));
    });

    test('valid and stale proof can diverge; null grants never promote',
        () async {
      await f.initialize(f.a);
      await f.initialize(f.b);
      await f.append('covered');
      await f.state(f.a);
      await f.summary(f.a);
      await f.summary(f.b);
      await f.append('later');
      await f.state(f.b, verified: false);
      final aState = await f.opaque(f.a);
      final aSummary = await f.privateSummary(f.a);
      final bState = await f.opaque(f.b);
      final bSummary = await f.privateSummary(f.b);
      await f.api.confirmAgentBindingChange(
          await f.propose(f.a, modelId: 'wire:alternate'),
          authorizePrivateContext: true);
      expect(await f.opaque(f.a), aState);
      expect((await f.privateSummary(f.a)).authorizationDigest,
          isNot(aSummary.authorizationDigest));
      expect(await readScopedSummaryForInjection(f.db, f.key(f.a)),
          aSummary.privateSummary);
      await f.api.confirmAgentBindingChange(
          await f.propose(f.b, modelId: 'wire:alternate'),
          authorizePrivateContext: false);
      expect(await f.opaque(f.b), bState);
      expect(await f.privateSummary(f.b), bSummary);
      expect(await readScopedSummaryForInjection(f.db, f.key(f.b)), isNull);
      await f.api.confirmAgentBindingChange(
          await f.propose(f.b, sampling: {'temperature': 0.99}),
          authorizePrivateContext: true);
      expect((await f.opaque(f.b)).authorizationDigest, isNull);
      expect(await f.privateSummary(f.b), bSummary);
    });

    test('valid prior grants require opt in for an actual binding change',
        () async {
      await f.initialize(f.a);
      await f.append('covered');
      await f.state(f.a);
      await f.summary(f.a);
      final state = await f.opaque(f.a);
      final summary = await f.privateSummary(f.a);
      final unchanged = await f.api.confirmAgentBindingChange(
          await f.propose(f.a),
          authorizePrivateContext: false);
      expect(unchanged.binding!.revision, 0);
      expect(unchanged.stateIssue, isNull);
      final changed = await f.api.confirmAgentBindingChange(
          await f.propose(f.a, modelId: 'wire:alternate'),
          authorizePrivateContext: false);
      expect(changed.binding!.revision, 1);
      expect(changed.stateIssue, _issue('agent_state_unready'));
      expect(await f.opaque(f.a), state);
      expect(await f.privateSummary(f.a), summary);
      expect(await readScopedSummaryForInjection(f.db, f.key(f.a)), isNull);
    });

    test('legacy empty sampling and changed binding retain backup v27 formats',
        () async {
      final revisions = await f.api.getSessionBindings(f.session);
      await f.db.into(f.db.characterAgentBindings).insert(
          CharacterAgentBindingsCompanion.insert(
              sessionId: f.session,
              storyLineId: 'main',
              characterId: f.a,
              cardRevisionId: revisions[f.a]!,
              modelId: 'wire:alpha',
              createdAt: _time,
              updatedAt: _time));
      await f.initialize(f.b);
      await f.append('covered');
      await f.state(f.a);
      await f.state(f.b);
      await f.summary(f.b);
      final old = await f.api.inspectAgentBinding(f.scope(f.a));
      expect(old.presetIssue, _issue('binding_preset'));
      expect(old.binding!.presetJson, '{}');
      expect(old.stateIssue, isNull);
      final b = await f.api.confirmAgentBindingChange(
          await f.propose(f.b, modelId: 'wire:alternate'),
          authorizePrivateContext: true);
      final json = await f.api.exportAll();
      final portable = await f.api.exportPortableBackup();
      expect(jsonDecode(json)['formatVersion'], 7);
      expect(jsonDecode(json)['physicalSchemaVersion'], 31);
      expect(jsonDecode(portable)['packageVersion'], 1);
      for (final file in ['json', 'portable']) {
        final target = f.open('$file.db');
        final restored = f.client(target, 'resources-$file');
        if (file == 'json') {
          await restored.importAll(json);
        } else {
          await restored.importPortableBackup(portable,
              operationId: 'phase2c1');
        }
        expect((await restored.inspectAgentBinding(f.scope(f.a))).binding,
            old.binding);
        await restored.verifyRestoredChatRoutes(f.session, 'main');
        final reloaded = await restored.resolveStrictAgentBase(f.scope(f.b));
        expect(reloaded.authorization.binding, b.binding);
        expect(await readScopedSummaryForInjection(target, f.key(f.b)),
            'private summary ${f.b}');
      }
      final confirmed = await f.api.confirmAgentBindingChange(
          await f.propose(f.a),
          authorizePrivateContext: true);
      expect(confirmed.binding!.revision, 1);
      expect(confirmed.preset!.topP, 0.45);
      expect(confirmed.stateIssue, isNull);
    });

    test('failed setting confirmation releases the workspace editor on close',
        () async {
      final workspace = await f.workspace();
      addTearDown(workspace.dispose);
      final editor = (await workspace.openConfiguration())!;
      await editor.load();
      final proposal = await editor.previewAgentBinding(f.a,
          action: AgentBindingAction.initialize);
      f.keys['base_url_wire'] = 'http://127.0.0.1:45191/v1';
      await expectLater(
          editor.saveAgentBinding(proposal, authorizePrivateContext: true),
          throwsA(_issue('binding_conflict')));
      await editor.close();
      final next = await workspace.openConfiguration();
      expect(next, isNotNull);
      await next!.close();
    });
  });

  testWidgets('strict settings confirms a visible model and sampling change',
      (tester) async {
    final workspace = await tester.runAsync(() async {
      await f.setup();
      return f.workspace();
    });
    final editor = (await tester.runAsync(workspace!.openConfiguration))!;
    Future<void> waitFor(Key key) async {
      final finder = find.byKey(key);
      for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(finder, findsOneWidget);
    }

    try {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ChatConfigurationSheet(editor: editor)),
      ));
      final edit = Key('agent-binding-edit-${f.a}');
      await waitFor(edit);
      await tester.tap(find.byKey(edit));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('agent-binding-temperature')), '0.65');
      await tester.tap(find.byKey(const Key('agent-binding-preview')));
      await waitFor(const Key('agent-binding-target'));
      expect(find.text('wire:alpha（固定卡默认）'), findsOneWidget);
      expect(find.text('http://127.0.0.1:45190/v1'), findsOneWidget);
      expect(find.text('温度 0.65'), findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('agent-binding-confirm')));
      await waitFor(Key('agent-binding-notice-${f.a}'));
      expect(find.text('已保存并读取基础绑定。'), findsOneWidget);
      final saved =
          await tester.runAsync(() => f.api.inspectAgentBinding(f.scope(f.a)));
      expect(saved!.preset!.temperature, 0.65);
      expect(saved.binding!.modelId, 'wire:alpha');
      expect(
          (await tester
                  .runAsync(() => f.api.inspectAgentBinding(f.scope(f.b))))!
              .binding,
          isNull);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(editor.close);
      workspace.dispose();
    }
  });

  testWidgets(
      'strict settings requires confirmation before disposing legacy memory',
      (tester) async {
    final workspace = (await tester.runAsync(() async {
      await f.setup();
      await f.db
          .update(f.db.conversations)
          .write(const ConversationsCompanion(memory: Value('legacy summary')));
      await f.initialize(f.a);
      await f.initialize(f.b);
      return f.workspace();
    }))!;
    final editor = (await tester.runAsync(workspace.openConfiguration))!;

    Future<void> waitFor(Finder finder) async {
      for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(finder, findsOneWidget);
    }

    try {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ChatConfigurationSheet(editor: editor)),
      ));
      final verify = find.byKey(Key('agent-state-verify-${f.a}'));
      final confirm = find.byKey(const Key('agent-state-confirm'));
      await waitFor(verify);
      await tester.ensureVisible(verify);
      await tester.tap(verify);
      await waitFor(confirm);
      expect(find.text('此会话的旧共享摘要将清除，影响该会话的所有故事线。'), findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '取消').last);
      await tester.pumpAndSettle();
      final unchanged = await tester
          .runAsync(() => f.db.select(f.db.characterAgentStates).get());
      expect(unchanged, isEmpty);
      await tester.tap(verify);
      await waitFor(confirm);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await waitFor(find.text('Agent 状态已验源。'));
      final row = await tester.runAsync(() => f.opaque(f.a));
      expect(row?.stateJson, '{"version":1}');
      expect(
          (await tester
                  .runAsync(() => f.db.select(f.db.conversations).getSingle()))
              ?.memory,
          isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(editor.close);
      workspace.dispose();
    }
  });

  testWidgets(
      'strict settings shows pending scalar and requires scope confirmation',
      (tester) async {
    final workspace = (await tester.runAsync(() async {
      await f.setup();
      await f.initialize(f.a);
      await f.initialize(f.b);
      await f.api.updateModelOverride(f.session, 'wire:alternate');
      return f.workspace();
    }))!;
    final editor = (await tester.runAsync(workspace.openConfiguration))!;
    Future<void> waitFor(Key key) async {
      final finder = find.byKey(key);
      for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(finder, findsOneWidget);
    }

    Future<void> tap(Key key) async {
      await waitFor(key);
      await tester.ensureVisible(find.byKey(key));
      await tester.tap(find.byKey(key));
    }

    try {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ChatConfigurationSheet(editor: editor)),
      ));
      expect(await tester.runAsync(f.overlays), isNotNull);
      const pending = Key('model-override-legacy');
      const adopt = Key('model-override-adopt-legacy');
      const confirm = Key('model-override-confirm');
      await waitFor(pending);
      expect(find.text('旧会话模型待确认 · wire:alternate'), findsOneWidget);
      await tap(adopt);
      await waitFor(confirm);
      expect(find.byKey(Key('model-override-target-${f.a}')), findsOneWidget);
      expect(find.byKey(Key('model-override-target-${f.b}')), findsOneWidget);
      expect(find.text('http://127.0.0.1:45190/v1'), findsOneWidget);
      await tap(const Key('model-override-cancel'));
      await tester.pumpAndSettle();
      expect((await tester.runAsync(f.overlays))!.byCharacter, isEmpty);

      await tap(adopt);
      await tester.pumpAndSettle();
      await tap(confirm);
      await waitFor(const Key('model-override-notice'));
      expect(find.byKey(pending), findsNothing);
      expect(
          (await tester.runAsync(f.overlays))!
              .byCharacter
              .values
              .map((entry) => entry.changeId)
              .toSet(),
          hasLength(1));
      expect(find.text('当前模型：wire:alternate（统一覆盖）'), findsWidgets);

      final clear = Key('model-override-clear-${f.a}');
      await tap(clear);
      await tester.pumpAndSettle();
      await tap(confirm);
      final fallback = find.text('当前模型：wire:alpha（基础绑定）');
      for (var i = 0; i < 100 && fallback.evaluate().isEmpty; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(fallback, findsOneWidget);
      expect((await tester.runAsync(f.overlays))!.byCharacter.keys, [f.b]);
      expect(await tester.runAsync(() => f.api.getModelOverride(f.session)),
          'wire:alternate');
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(editor.close);
      workspace.dispose();
    }
  });
}
