import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_recovery_store.dart';
import 'package:muse_app/business.dart';
import 'package:muse_app/core/chat/director.dart' show DirectorConfig;
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/ui/chat/chat_configuration_sheet.dart';
import 'package:muse_app/ui/chat/chat_feedback_notice.dart';
import 'package:muse_app/ui/settings/provider_settings_page.dart';

import 'support/session_isolation_fixture.dart';

const _model = 'mock:session';
const _provider = 'phase3-provider';
const _url = 'https://example.invalid/v1';
const _secret = 'phase3-sensitive-key';

class _MemoryKeys implements KeyStoreBackend {
  final values = <String, String>{};
  final writes = <String>[];

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    writes.add(key);
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    writes.add(key);
    values.remove(key);
  }
}

class _HoldingRecoveryStore extends ChatRecoveryStore {
  _HoldingRecoveryStore() : super('unused-phase3-recovery-path');

  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<Map<String, dynamic>?> read(String key) async => null;

  @override
  Future<void> write(String key, Map<String, dynamic> value) {
    entered.complete();
    return release.future;
  }

  @override
  Future<void> remove(String key) async {}
}

class _HoldingGateway extends ApiChatGateway {
  _HoldingGateway(super.api);

  final requests = <ChatTurnRequest>[];
  final entered = Completer<ChatCancellation>();
  final result = Completer<ChatTurnResult>();

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) {
    requests.add(request);
    entered.complete(cancellation);
    return result.future;
  }
}

class _ConfigurationReceipts extends ChatConfigurationAccess {
  _ConfigurationReceipts(super.api);

  final commits = <ConfigurationField>[];
  bool loseParamsReceipt = false;
  bool _failParamsRead = false;

  @override
  Future<void> committed(ConfigurationField field) async {
    commits.add(field);
    if (loseParamsReceipt && field == ConfigurationField.params) {
      _failParamsRead = true;
      throw StateError('lost params receipt');
    }
  }

  @override
  Future<ChatParams> params(String sid) async {
    if (_failParamsRead) {
      _failParamsRead = false;
      throw StateError('params read unavailable');
    }
    return super.params(sid);
  }
}

class _BindingProposal implements AgentBindingProposal {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BindingSettings implements AgentBindingSettings {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _OverrideProposal implements SessionModelOverrideProposal {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BindingCommandEditor extends ChatConfiguration {
  _BindingCommandEditor(ApiClient api, AppDatabase db)
      : super(
          api: api,
          db: db,
          sessionId: 'test-session',
          storyLineId: 'test-line',
          ownsWorkspace: () => true,
          release: () async {},
          metadata: () async => throw StateError('unexpected metadata read'),
        ) {
    loading = false;
  }

  Object? failure;
  final calls = <Object>[];
  bool? authorized;

  @override
  Future<AgentBindingSettings> saveAgentBinding(AgentBindingProposal proposal,
      {required bool authorizePrivateContext}) async {
    calls.add(proposal);
    authorized = authorizePrivateContext;
    if (failure case final issue?) throw issue;
    return _BindingSettings();
  }

  @override
  Future<void> saveModelOverride(SessionModelOverrideProposal proposal) async {
    calls.add(proposal);
    if (failure case final issue?) throw issue;
  }
}

class _StrictRegistryFailure extends ProviderSettingsService {
  int strictCalls = 0;

  @override
  Future<List<Map<String, dynamic>>> modelsStrict() async {
    strictCalls++;
    throw StateError(_secret);
  }
}

class _ReadbackFailure extends ProviderSettingsService {
  _ReadbackFailure({required this.throwOnRead});

  final bool throwOnRead;

  @override
  Future<String> defaultModelStrict() async {
    if (throwOnRead) throw StateError(_secret);
    return 'unexpected:default';
  }
}

Future<ProviderSetupResult> _saveProvider(
  ProviderSettingsService service, {
  String provider = _provider,
  String url = _url,
  String manualModel = 'main',
  ({List<String> models, String defaultModel})? discovered,
}) =>
    service.saveProviderSetup(
      provider: provider,
      key: _secret,
      url: url,
      label: 'Phase 3',
      manualModel: manualModel,
      discoveredSelection: discovered,
    );

const _repairCodes = {
  ChatRepairDestination.worldbookSources: [
    'strict_worldbook_authorization_changed',
    'worldbook_scope_invalid',
  ],
  ChatRepairDestination.agentBindings: [
    'binding_pending',
    'binding_preset',
    'strict_agent_unready',
    'strict_binding_mismatch',
    'strict_binding_changed',
    'strict_route_unverified',
    'strict_legacy_override_pending',
  ],
  ChatRepairDestination.providerSettings: [
    'provider_settings',
    'provider_route',
    'model_id',
    'model_unavailable',
    'strict_model_route_changed',
  ],
  ChatRepairDestination.storyLineUpgrade: ['strict_line_pending'],
  ChatRepairDestination.none: ['unknown'],
};

Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var frame = 0; frame < 100 && !done(); frame++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump();
  }
  expect(done(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _MemoryKeys keys;

  setUp(() {
    keys = _MemoryKeys();
    KeyStore.setBackendsForTesting(secret: keys);
  });
  tearDown(KeyStore.resetBackendsForTesting);

  group('chat presentation and configuration', () {
    late AppDatabase db;
    late ApiClient api;
    late String card;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      api = legacyChatApi(db);
      keys.values['default_model'] = _model;
      keys.values['model_entries'] = jsonEncode([
        {
          'id': _model,
          'provider': 'mock',
          'model': 'session',
          'enabled': true,
        }
      ]);
      card = (await api.createCard({
        'name': '星回',
        'default_model_id': _model,
      }))['id'] as String;
    });

    Future<ChatWorkspace> open({
      String? sid,
      bool group = false,
      ChatGateway? gateway,
      ChatRecoveryStore? recovery,
      ChatDraftStore? draftStore,
      bool registerTearDown = true,
    }) async {
      final sessionId = sid ??
          (await api.createSession(
            mode: group ? 'group' : 'single',
            memberIds: [card],
            name: 'Phase 3',
          ))
              .id;
      final workspace = await ChatWorkspace.open(api, sessionId, [card],
          versionHistory: MessageVersionHistory(db),
          gateway: gateway,
          draftStore: draftStore,
          recoveryStore: recovery);
      if (registerTearDown) addTearDown(workspace.dispose);
      return workspace;
    }

    Future<ChatConfiguration> configuration(ChatWorkspace workspace,
        {ChatConfigurationAccess? access,
        bool load = true,
        bool registerTearDown = true}) async {
      final editor = (await workspace.openConfiguration(
          includeWorldbooks: true, access: access))!;
      if (registerTearDown) addTearDown(editor.close);
      if (load) {
        await editor.load();
        expect(editor.canSave, isTrue);
      }
      return editor;
    }

    test('composer equality tracks content and the projected group controls',
        () async {
      final w = await open(group: true);
      final empty = w.composerState;
      expect(w.composerState, empty);
      expect(w.composerState.hashCode, empty.hashCode);
      expect(empty.primaryAction, ChatComposerPrimaryAction.continueEmpty);
      expect(empty.speakerChipLabel, '下一位发言：星回');
      expect(w.speakerStrategyLabel, '手动发言');
      w.chat!.toggleAutoMode();
      expect(w.composerState.speakerChipLabel, '自动进行中');
      w.chat!.stop();

      w.updateDraft('在场');
      expect(w.composerState, isNot(empty));
      expect(w.composerState.primaryAction, ChatComposerPrimaryAction.send);
      final drafted = w.composerState;
      w.setupIssue = (code: 'provider_route', message: '后台状态');
      expect(w.composerState, drafted);
      w.adoptSavedSpeakerStrategy('round_robin');
      expect(w.composerState.speakerChipLabel, '轮流发言');
      expect(w.composerState, isNot(drafted));
    });

    test(
        'publishes preparation synchronously and clears it on background abort',
        () async {
      final recovery = _HoldingRecoveryStore();
      final gateway = _HoldingGateway(api);
      final store = MemoryChatDraftStore();
      final w =
          await open(gateway: gateway, recovery: recovery, draftStore: store);
      final seen = <ChatComposerState>[];
      w.addListener(() => seen.add(w.composerState));
      w.updateDraft('应保留的输入');
      final scope = FormalDraftScope(
          sessionId: w.chat!.sessionId, storyLineId: w.chat!.state.storyLineId);
      await store.save(ChatDraftRecord(
          scope: scope,
          text: w.draft,
          editSerial: w.chat!.draftRevision,
          updatedAt: DateTime.now()));
      final turn = w.send();
      expect(seen.last.preparingTurn, isTrue);
      expect(w.chat!.state.canSend, isTrue);
      expect(seen.last.canSend, isFalse);
      expect(seen.last.canContinueEmpty, isFalse);
      expect(seen.last.canConfigure, isFalse);
      expect(w.canConfigure, isFalse);
      expect(w.canSwitchStoryLine, isFalse);
      expect(w.feedbackState.canRunRepair, isFalse);
      expect(seen.last.primaryAction, ChatComposerPrimaryAction.disabled);
      expect(seen.last.noticeKind, ChatComposerNoticeKind.preparingTurn);
      expect(seen.last.statusNotice, '正在准备请求…');
      await recovery.entered.future;
      expect((await store.load(scope)).record?.text, '应保留的输入');
      await w.continueConversation();
      w.suspend();
      recovery.release.complete();
      await turn;
      expect(gateway.requests, isEmpty);
      expect(seen.last.preparingTurn, isFalse);
      expect(w.chat!.state.preparingTurn, isFalse);
      expect(w.draft, '应保留的输入');
    });

    test('failed preflight clears preparation and restores the submitted draft',
        () async {
      final recovery = _HoldingRecoveryStore();
      final gateway = _HoldingGateway(api);
      final w = await open(gateway: gateway, recovery: recovery);
      w.updateDraft('原输入');
      final turn = w.send();
      await recovery.entered.future;
      recovery.release.completeError(StateError('receipt unavailable'));
      await turn;
      expect(gateway.requests, isEmpty);
      expect(w.composerState.preparingTurn, isFalse);
      expect(w.composerState.primaryAction, ChatComposerPrimaryAction.send);
      expect(w.draft, '原输入');
      expect(w.feedbackState.message, contains('恢复记录未能保存'));
    });

    test('continues only an empty draft and projects stop while generating',
        () async {
      final gateway = _HoldingGateway(api);
      final w = await open(gateway: gateway);
      w.updateDraft('我的草稿');
      await w.continueConversation();
      expect(gateway.requests, isEmpty);
      expect(w.draft, '我的草稿');
      w.updateDraft('');
      final turn = w.continueConversation();
      final cancel = await gateway.entered.future;
      expect(gateway.requests.single.content, '[Continue the conversation]');
      expect(gateway.requests.single.skipUserSave, isTrue);
      expect(w.composerState.preparingTurn, isFalse);
      expect(w.composerState.primaryAction, ChatComposerPrimaryAction.stop);
      w.chat!.stop();
      expect(cancel.isCancelled, isTrue);
      expect(
          w.composerState.noticeKind, ChatComposerNoticeKind.confirmingResult);
      gateway.result
          .complete(const ChatTurnResult(outcome: ChatTurnOutcome.cancelled));
      await turn;
    });

    test(
        'a durable first message projects retry and disables empty continuation',
        () async {
      final receipt = await api.startGameChat(
        operationId: 'phase3-first-reply',
        cardId: card,
        opening: GameChatOpening.none,
        initialUserMessage: '首句',
      );
      final w = await open(sid: receipt.sessionId);
      expect(w.composerState.pendingFirstGeneration, isTrue);
      expect(w.composerState.canContinueEmpty, isFalse);
      expect(w.composerState.primaryAction,
          ChatComposerPrimaryAction.retryFirstReply);
      expect(w.feedbackState.message, '首句已保存，继续生成回复');
      expect(w.feedbackState.showGenerateSavedFirstReply, isTrue);
      expect(w.feedbackState.canGenerateSavedFirstReply, isTrue);
    });

    test('reads a trimmed scene summary and compact default model label',
        () async {
      final w = await open();
      final sid = w.chat!.sessionId;
      expect(await w.loadSceneSummary(sid), isEmpty);
      await writeDirectorRuntime(
          db,
          sid,
          const DirectorConfig(
              currentLocation: '  月台 ', currentEvent: ' 夜车进站  '));
      expect(await w.loadSceneSummary(sid), '月台 · 夜车进站');
      await writeDirectorRuntime(db, sid,
          const DirectorConfig(currentLocation: '   ', currentEvent: ' 登车 '));
      expect(await w.loadSceneSummary(sid), '登车');
      await KeyStore.writeDefaultModel('openrouter:vendor/model');
      expect(await w.loadCompactModelLabel(), 'model');
      await KeyStore.writeDefaultModel('');
      expect(await w.loadCompactModelLabel(), isEmpty);
    });

    test('maps every recovery destination and compares feedback by value',
        () async {
      final w = await open();
      expect(w.feedbackState.visible, isFalse);
      for (final entry in _repairCodes.entries) {
        for (final code in entry.value) {
          w.setupIssue = (code: code, message: '需要核对');
          final state = w.feedbackState;
          expect(state.repairDestination, entry.key, reason: code);
          expect(state.visible, isTrue);
          expect(state.message, '需要核对');
          expect(state.showRetry, isFalse);
          expect(state, w.feedbackState);
          expect(state.hashCode, w.feedbackState.hashCode);
        }
      }
    });

    testWidgets('feedback renders the projected repair and still dispatches it',
        (tester) async {
      final w = (await tester.runAsync(() => open(registerTearDown: false)))!;
      w.setupIssue = (code: 'worldbook_scope_invalid', message: '请核对世界书');
      var repairs = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ChatFeedbackNotice(
            workspace: w,
            onInspectWorldbooks: () => repairs++,
          ),
        ),
      ));
      expect(find.byKey(const Key('chat-feedback-notice')), findsOneWidget);
      expect(find.text('请核对世界书'), findsOneWidget);
      final repair = find.byKey(const Key('inspect-worldbook-sources'));
      expect(find.text('检查世界书来源'), findsOneWidget);
      await tester.tap(repair);
      expect(repairs, 1);
      w.suspend();
      await tester.pump();
      expect(tester.widget<TextButton>(repair).onPressed, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async => w.dispose());
    });

    test('saveAll commits fields in order and adopts the saved strategy',
        () async {
      final w = await open(group: true);
      final sid = w.chat!.sessionId;
      final book =
          await api.saveWorldbook(name: 'Phase 3 worldbook', entries: []);
      final access = _ConfigurationReceipts(api);
      final e = await configuration(w, access: access);
      e.selectModel(_model);
      e.editParam('temperature', 0.6);
      e.selectBook(book, true);
      e.editSpeakerStrategy('natural');

      final result = await e.saveAll();
      const fields = [
        ConfigurationField.model,
        ConfigurationField.params,
        ConfigurationField.worldbooks,
        ConfigurationField.speakerStrategy,
      ];
      expect(access.commits, fields);
      expect(result.fieldResults, {
        for (final field in fields) field: ConfigurationResult.saved,
      });
      expect(() => result.fieldResults.clear(), throwsUnsupportedError);
      expect(result.stoppedEarly, isFalse);
      expect(await api.getModelOverride(sid), _model);
      expect((await api.getChatParams(sid)).temperature, 0.6);
      expect((await api.inspectSessionWorldbooks(sid)).manualIds, [book]);
      await e.close();
      w.applySavedConfiguration(e);
      expect(w.composerState.speakerChipLabel, '自然发言');
    });

    for (final uncertain in [false, true]) {
      test(
          'saveAll preserves earlier fields on ${uncertain ? 'uncertainty' : 'scope conflict'}',
          () async {
        final w = await open(group: true);
        final sid = w.chat!.sessionId;
        final access = _ConfigurationReceipts(api)
          ..loseParamsReceipt = uncertain;
        final e = await configuration(w, access: access);
        e.selectModel(_model);
        e.editParam('temperature', 0.6);
        e.editSpeakerStrategy('all');
        if (!uncertain) {
          await api.updateChatParams(sid, const ChatParams(temperature: 0.8));
        }
        final result = await e.saveAll();
        expect(result.stoppedEarly, isTrue);
        expect(result.fieldResults, {
          ConfigurationField.model: ConfigurationResult.saved,
          ConfigurationField.params: uncertain
              ? ConfigurationResult.uncertain
              : ConfigurationResult.conflict,
        });
        expect(e.scopeInvalid, !uncertain);
        expect(e.uncertain, uncertain);
        expect(e.strategyDirty, isTrue);
        expect(await api.getSessionSpeakerStrategy(sid), 'manual');
        expect(await api.getModelOverride(sid), _model);
        final retry = await e.saveAll();
        expect(retry.stoppedEarly, isTrue);
        expect(retry.fieldResults, isEmpty);
        if (uncertain) {
          final before = List.of(access.commits);
          await e.recheck();
          expect(
              e.results[ConfigurationField.params], ConfigurationResult.saved);
          expect(access.commits, before);
        }
      });
    }

    test('saveAll forwards pending edits and returns safe per-command notices',
        () async {
      final e = _BindingCommandEditor(api, db);
      addTearDown(e.close);
      final binding = _BindingProposal();
      final override = _OverrideProposal();
      final pending = (id: card, proposal: binding, authorize: true);
      for (final (failure, bindingNotice, overrideNotice) in [
        (null, '已保存并读取基础绑定。', '已保存并读取模型覆盖。'),
        (
          const AgentBindingException('test_binding', '原确认已失效。'),
          '原确认已失效。',
          '原确认已失效。'
        ),
        (StateError(_secret), '基础绑定结果待核对，请重新读取后确认。', '模型覆盖结果待核对，请重新读取后确认。'),
      ]) {
        e.failure = failure;
        e.calls.clear();
        final result =
            await e.saveAll(pendingBinding: pending, pendingOverride: override);
        expect(e.calls, [binding, override]);
        expect(e.authorized, isTrue);
        expect(result.bindingCharacterId, card);
        expect(result.bindingSaved, failure == null);
        expect(result.overrideSaved, failure == null);
        expect(result.bindingNotice, bindingNotice);
        expect(result.overrideNotice, overrideNotice);
        expect(result.stoppedEarly, isFalse);
      }
    });

    testWidgets('configuration sheet saves both edited fields through save all',
        (tester) async {
      final (w, e) = (await tester.runAsync(() async {
        final workspace = await open(registerTearDown: false);
        final editor = await configuration(workspace,
            load: false, registerTearDown: false);
        return (workspace, editor);
      }))!;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ChatConfigurationSheet(editor: e)),
      ));
      await _pumpUntil(tester, () => !e.loading);
      expect(e.canSave, isTrue);
      Future<void> reveal(Finder target) async {
        if (target.evaluate().isEmpty) {
          await tester.scrollUntilVisible(target, 180,
              scrollable: find
                  .descendant(
                    of: find.byKey(const Key('chat-configuration-scroll')),
                    matching: find.byType(Scrollable),
                  )
                  .first);
        }
        await tester.ensureVisible(target);
      }

      e.selectModel(_model);
      final temperature = find.byKey(const Key('config-temperature'));
      await reveal(temperature);
      await tester.enterText(temperature, '0.6');
      await tester.pump();
      final save = find.byKey(const Key('config-save-all'));
      await reveal(save);
      await tester.tap(save);
      await _pumpUntil(tester, () => e.results.length == 2 && !e.saving);
      expect(e.results.values, everyElement(ConfigurationResult.saved));
      expect(e.paramsBase.temperature, 0.6);
      expect(e.modelBase, _model);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await e.close();
        w.dispose();
      });
    });
  });

  group('provider setup', () {
    const providerPhases = [
      SettingsKeyPhase.apiKey,
      SettingsKeyPhase.baseUrl,
      SettingsKeyPhase.providerLabel,
      SettingsKeyPhase.customProviders,
    ];

    Matcher failureReport(SettingsWriteOutcome outcome, SettingsKeyPhase phase,
            SettingsKeyResult result) =>
        isA<SettingsWriteException>()
            .having((error) => error.report.outcome, 'outcome', outcome)
            .having((error) => error.report[phase], phase.name, result)
            .having(
                (error) => providerPhases.map((phase) => error.report[phase]),
                'confirmed provider phases',
                everyElement(SettingsKeyResult.succeeded))
            .having((error) => error.toString(), 'safe output',
                isNot(contains(_secret)));

    test('manual setup confirms the new or existing default model', () async {
      final service = ProviderSettingsService();
      final result = await _saveProvider(service,
          provider: ' phase3-provider ', manualModel: ' main ');
      const id = 'phase3-provider:main';
      expect(result.provider, _provider);
      expect(result.defaultModelId, id);
      expect(result.enabledModelCount, 1);
      expect(result.report.outcome, SettingsWriteOutcome.succeeded);
      for (final phase in providerPhases) {
        expect(result.report[phase], SettingsKeyResult.succeeded);
      }
      expect(await service.defaultModelStrict(), id);
      final entries = await service.modelsStrict();
      expect(entries.single['id'], id);
      expect(entries.single['enabled'], isTrue);

      await service.setModelEnabled(id, false);
      final repeated = await _saveProvider(service);
      expect(repeated.report[SettingsKeyPhase.customProviders],
          SettingsKeyResult.notAttempted);
      expect(await service.defaultModelStrict(), id);
      expect((await service.modelsStrict()).single['enabled'], isTrue);
    });

    test(
        'discovered setup enables all selections and verifies the chosen default',
        () async {
      final service = ProviderSettingsService();
      final result = await _saveProvider(service,
          discovered: (models: ['alpha', 'beta'], defaultModel: 'beta'));
      expect(result.enabledModelCount, 2);
      expect(result.defaultModelId, 'phase3-provider:beta');
      expect(result.report.outcome, SettingsWriteOutcome.succeeded);
      expect(await service.defaultModelStrict(), result.defaultModelId);
      expect(
          (await service.modelsStrict())
              .where((entry) => entry['enabled'] == true)
              .map((entry) => entry['id']),
          unorderedEquals(['phase3-provider:alpha', 'phase3-provider:beta']));
    });

    test(
        'a strict registry read failure reports the already-written connection',
        () async {
      final service = _StrictRegistryFailure();
      await expectLater(
          _saveProvider(service),
          throwsA(failureReport(SettingsWriteOutcome.partial,
              SettingsKeyPhase.modelEntries, SettingsKeyResult.failed)));
      expect(service.strictCalls, 1);
      expect(keys.values['api_key_phase3-provider'], _secret);
      expect(keys.writes, isNot(contains('model_entries')));
    });

    test('a nested noneWritten failure is partial after the provider commit',
        () async {
      var reads = 0;
      final service = ProviderSettingsService(readModelEntries: () async {
        if (++reads == 1) return [];
        throw StateError(_secret);
      });
      await expectLater(
          _saveProvider(service),
          throwsA(failureReport(SettingsWriteOutcome.partial,
              SettingsKeyPhase.modelEntries, SettingsKeyResult.failed)));
      expect(reads, 2);
      expect(keys.writes, isNot(contains('model_entries')));
    });

    for (final throws in [false, true]) {
      test(
          'model write ${throws ? 'throws' : 'is silently dropped'} after provider setup',
          () async {
        final service = ProviderSettingsService(writeModelEntries: (_) async {
          if (throws) throw StateError(_secret);
        });
        await expectLater(
            _saveProvider(service),
            throwsA(failureReport(SettingsWriteOutcome.partial,
                SettingsKeyPhase.modelEntries, SettingsKeyResult.failed)));
        expect(await service.defaultModelStrict(), isEmpty);
      });

      test(
          'post-write ${throws ? 'read exception' : 'readback mismatch'} is unverified',
          () async {
        final service = _ReadbackFailure(throwOnRead: throws);
        await expectLater(
            _saveProvider(service,
                discovered: throws
                    ? (models: ['alpha', 'beta'], defaultModel: 'beta')
                    : null),
            throwsA(failureReport(SettingsWriteOutcome.unverified,
                SettingsKeyPhase.defaultModel, SettingsKeyResult.unverified)));
        expect(keys.writes, contains('model_entries'));
        expect(keys.writes, contains('default_model'));
      });
    }

    test('validates the entire setup before writing any storage key', () async {
      final service = ProviderSettingsService();
      final invalid = <Future<ProviderSetupResult> Function()>[
        () => _saveProvider(service, provider: ' '),
        () => _saveProvider(service, provider: 'bad:id'),
        () => _saveProvider(service, url: 'http://example.invalid/v1'),
        () => _saveProvider(service, manualModel: ' '),
        () => _saveProvider(service,
            discovered: (models: [], defaultModel: 'missing')),
        () => _saveProvider(service,
            discovered: (models: ['alpha'], defaultModel: 'missing')),
        () => _saveProvider(service,
            discovered: (models: ['alpha', ' alpha '], defaultModel: 'alpha')),
        () => _saveProvider(service,
            discovered: (models: ['alpha', ' '], defaultModel: 'alpha')),
      ];
      for (final attempt in invalid) {
        await expectLater(attempt(), throwsFormatException);
      }
      expect(keys.writes, isEmpty);
      expect(keys.values, isEmpty);

      // Built-in providers with a default base URL may leave url blank.
      final builtin =
          await _saveProvider(service, provider: 'openai', url: '');
      expect(builtin.defaultModelId, 'openai:main');
      expect(builtin.report.outcome, SettingsWriteOutcome.succeeded);
    });

    testWidgets('provider wizard reports the partial write and clears the key',
        (tester) async {
      final service = _StrictRegistryFailure();
      await tester.pumpWidget(
          MaterialApp(home: ProviderSettingsPage(service: service)));
      for (final (field, value) in [
        ('id', _provider),
        ('label', 'Phase 3'),
        ('url', _url),
        ('key', _secret),
        ('model', 'main'),
      ]) {
        final input = find.byKey(Key('provider-$field'));
        await tester.ensureVisible(input);
        await tester.enterText(input, value);
        await tester.pump();
      }
      final save = find.byKey(const Key('provider-save'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      final status = find.byKey(const Key('provider-status'));
      await _pumpUntil(tester, () => status.evaluate().isNotEmpty);
      expect(tester.widget<Text>(status).data,
          '保存失败。已写入：密钥是否已写入、接口地址、显示名、提供者列表。未写入：模型表。请重新填写 API key。');
      expect(find.textContaining('设置未改动'), findsNothing);
      expect(find.textContaining('已保存'), findsNothing);
      expect(find.textContaining(_secret), findsNothing);
      expect(
          tester
              .widget<TextFormField>(find.byKey(const Key('provider-key')))
              .controller!
              .text,
          isEmpty);
      expect(service.strictCalls, 1);
      expect(tester.takeException(), isNull);
    });
  });

  test('core, API and application keep their Dart import boundaries', () {
    final directives =
        RegExp(r'^\s*(?:import|export)\s+[^;]*;', multiLine: true);
    final flutter = RegExp(r"""['"]package:flutter/""");
    final ui =
        RegExp(r"""['"](?:\.\./|package:muse_app/)(?:ui|screens|widgets)/""");
    final violations = <String>[];
    for (final root in ['core', 'api', 'application']) {
      for (final file in Directory('lib/$root').listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        for (final match in directives.allMatches(file.readAsStringSync())) {
          final directive = match[0]!;
          if (flutter.hasMatch(directive) ||
              (root != 'core' && ui.hasMatch(directive))) {
            violations.add('${file.path} ${directive.trim()}');
          }
        }
      }
    }
    expect(violations, isEmpty);
  });
}
