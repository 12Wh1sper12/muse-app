import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/models.dart' show ChatEvent;
import 'package:muse_app/ui/chat/chat_configuration_sheet.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/settings/provider_settings_page.dart';

import 'support/session_isolation_fixture.dart';

class _RejectedTurn extends ApiChatGateway {
  final String code;
  _RejectedTurn(super.api, this.code);

  @override
  Future<ChatTurnResult> generate(
          ChatTurnRequest request,
          ChatCancellation cancellation,
          void Function(ChatEvent) onEvent) async =>
      ChatTurnResult(
        outcome: ChatTurnOutcome.failed,
        strict: true,
        errorCode: code,
        error: '合成失败提示',
      );
}

class _StopFirstTurn extends ApiChatGateway {
  final ChatTurnOutcome firstOutcome;
  var calls = 0;

  _StopFirstTurn(super.api, this.firstOutcome);

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) async {
    if (calls++ == 0) {
      return ChatTurnResult(outcome: firstOutcome, strict: true);
    }
    return super.generate(request, cancellation, onEvent);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late AppDatabase db;
  late ApiClient api;
  late Map<String, String> settings;

  void configureModel() {
    settings['default_model'] = 'mock:registered';
    settings['model_entries'] = jsonEncode([
      {
        'id': 'mock:registered',
        'provider': 'mock',
        'model': 'registered',
        'enabled': true
      },
    ]);
  }

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
    settings = {};
    messenger.setMockMethodCallHandler(secure, (call) async {
      final args = call.arguments as Map;
      final key = args['key'] as String?;
      if (call.method == 'read') {
        return settings[key];
      }
      if (call.method == 'write') {
        settings[key!] = args['value'] as String;
      }
      return null;
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(secure, null);
    await db.close();
  });

  Future<String> owner(ApiClient client) async =>
      (await client.createCard({'name': '雾港向导'}))['id'] as String;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
          () async => Future<void>.delayed(const Duration(milliseconds: 12)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(WidgetTester tester, ChatWorkspace workspace) async {
    addTearDown(workspace.dispose);
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(), home: ChatPage(workspace: workspace)));
    await settle(tester);
  }

  for (final code in [
    'binding_pending',
    'binding_preset',
    'strict_agent_unready',
    'strict_binding_mismatch',
    'strict_binding_changed',
    'strict_worldbook_authorization_changed',
    'worldbook_scope_invalid',
    'provider_settings',
    'provider_route',
    'model_id',
    'model_unavailable',
  ]) {
    testWidgets('structured feedback routes $code to its repair surface',
        (tester) async {
      configureModel();
      final workspace = (await tester.runAsync(() async {
        final id = await owner(api);
        final sid =
            (await api.createSession(mode: 'single', memberIds: [id])).id;
        final w = await ChatWorkspace.open(api, sid, [id],
            gateway: _RejectedTurn(api, code),
            versionHistory: MessageVersionHistory(db));
        w.updateDraft('保留这条输入');
        await w.send();
        return w;
      }))!;
      await show(tester, workspace);
      final worldbook = code.contains('worldbook');
      final provider = code.startsWith('provider') || code.startsWith('model_');
      final key = worldbook
          ? 'inspect-worldbook-sources'
          : provider
              ? 'repair-provider-settings'
              : 'repair-agent-binding';
      final action = find.byKey(Key(key));
      expect(action, findsOneWidget);
      await tester.ensureVisible(action);
      await tester.tap(action);
      await settle(tester);
      if (provider) {
        expect(find.byType(ProviderSettingsPage), findsOneWidget);
        expect(
            ModalRoute.of(tester.element(find.byType(ProviderSettingsPage)))!
                .settings
                .name,
            '/settings/providers');
      } else {
        expect(find.byType(ChatConfigurationSheet), findsOneWidget);
        final sheet = tester.widget<ChatConfigurationSheet>(
            find.byType(ChatConfigurationSheet));
        expect(sheet.editor.worldbooksOnly, worldbook);
        expect(sheet.focusBindings, !worldbook);
      }
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(workspace.draft, '保留这条输入');
      expect(workspace.canConfigure, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
      'preview first input survives empty settings and generates only on manual return action',
      (tester) async {
    final workspace = (await tester.runAsync(() async {
      final id = (await api
          .createCard({'name': '雾港向导', 'first_mes': '开场'}))['id'] as String;
      return ChatWorkspace.prepare(api, id,
          versionHistory: MessageVersionHistory(db));
    }))!;
    await show(tester, workspace);
    expect(workspace.isPreview, isTrue);
    expect(settings, isEmpty);
    await tester.enterText(find.byKey(const Key('chat-draft')), '只保存一次');
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat-send')));
    await settle(tester);
    expect(workspace.isPreview, isFalse);
    expect(workspace.pendingFirstGeneration, isTrue);
    final sid = workspace.chat!.sessionId;
    final saved = (await tester.runAsync(() => api.getMessages(sid)))!;
    expect(saved.map((m) => m.content), ['开场', '只保存一次']);
    final savedId = saved.singleWhere((m) => m.isUser).messageId;
    final firstReply = find.byKey(const Key('generate-saved-first-reply'));
    final repair = find.byKey(const Key('repair-provider-settings'));
    expect(tester.widget<TextButton>(firstReply).onPressed, isNull);
    await tester.ensureVisible(repair);
    await tester.pump();
    await tester.tap(repair);
    await settle(tester);
    expect(find.byType(ProviderSettingsPage), findsOneWidget);
    for (final (field, value) in [
      ('id', 'mock'),
      ('url', 'http://127.0.0.1:1/v1'),
      ('key', 'synthetic-key'),
      ('model', 'registered'),
    ]) {
      final input = find.byKey(Key('provider-$field'));
      await tester.ensureVisible(input);
      await tester.enterText(input, value);
      await tester.pumpAndSettle();
    }
    final saveProvider = find.byKey(const Key('provider-save'));
    await tester.ensureVisible(saveProvider);
    await tester.pumpAndSettle();
    await tester.tap(saveProvider);
    await settle(tester);
    expect(find.text('已保存，默认模型：mock:registered'), findsOneWidget);
    await tester.pageBack();
    for (var attempt = 0;
        attempt < 35 && (workspace.setupIssue != null || !workspace.canSend);
        attempt++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 12)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(workspace.setupIssue, isNull);
    expect(workspace.canSend, isTrue);
    await tester.pump();
    expect(tester.widget<TextButton>(firstReply).onPressed, isNotNull);
    expect(
        (await tester.runAsync(() => api.getMessages(sid)))!
            .map((m) => m.messageId),
        saved.map((m) => m.messageId));
    await tester.ensureVisible(firstReply);
    await tester.pump();
    await tester.tap(firstReply);
    for (var attempt = 0;
        attempt < 120 && workspace.pendingFirstGeneration;
        attempt++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 12)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(workspace.pendingFirstGeneration, isFalse);
    await tester.pump();
    final messages = (await tester.runAsync(() => api.getMessages(sid)))!;
    expect(messages.where((m) => m.isUser).single.messageId, savedId);
    expect(messages, hasLength(3));
    expect(find.byKey(const Key('generate-saved-first-reply')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final outcome in [ChatTurnOutcome.failed, ChatTurnOutcome.cancelled]) {
    testWidgets('saved first reply has one action after ${outcome.name}',
        (tester) async {
      configureModel();
      final gateway = _StopFirstTurn(api, outcome);
      final workspace = (await tester.runAsync(() async {
        final id = await owner(api);
        final receipt = await api.startGameChat(
            operationId: 'widget-first-${outcome.name}',
            cardId: id,
            opening: GameChatOpening.firstMes('开场'),
            initialUserMessage: '已保存首句');
        final workspace = await ChatWorkspace.open(api, receipt.sessionId, [id],
            gateway: gateway, versionHistory: MessageVersionHistory(db));
        await workspace.send();
        return workspace;
      }))!;
      expect(workspace.pendingFirstGeneration, isTrue);
      expect(workspace.setupIssue, isNull);
      await show(tester, workspace);
      final retry = find.byKey(const Key('chat-feedback-action'));
      final generate = find.byKey(const Key('generate-saved-first-reply'));
      final failed = outcome == ChatTurnOutcome.failed;
      expect(retry, failed ? findsOneWidget : findsNothing);
      expect(generate, failed ? findsNothing : findsOneWidget);
      final action = failed ? retry : generate;
      expect(
          find.descendant(
              of: action, matching: find.text(failed ? '重试' : '为已保存首句生成')),
          findsOneWidget);
      await tester.ensureVisible(action);
      await tester.pump();
      await tester.tap(action);
      for (var i = 0; i < 20 && workspace.pendingFirstGeneration; i++) {
        await settle(tester);
      }
      expect(workspace.pendingFirstGeneration, isFalse);
      expect(gateway.calls, 2);
      final sid = workspace.chat!.sessionId;
      final messages = (await tester.runAsync(() => api.getMessages(sid)))!;
      expect(messages.where((m) => m.isUser).single.content, '已保存首句');
      expect(messages, hasLength(3));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final restored in [false, true]) {
    testWidgets(
        'pending line config only offers upgrade (JSON restore=$restored)',
        (tester) async {
      configureModel();
      final (id, sid, line, client, workspace) =
          (await tester.runAsync(() async {
        final legacy = legacyChatApi(db);
        final id = await owner(legacy);
        final sid =
            (await legacy.createSession(mode: 'single', memberIds: [id])).id;
        await legacy.updateModelOverride(sid, 'mock:registered');
        final line = await legacy.createStoryLineInSession(sid, '历史线');
        await api.confirmSessionIsolationUpgrade(
            await api.previewSessionIsolationUpgrade(sid, 'main',
                legacyModelDecision: SessionModelOverrideAction.adoptLegacy));
        await api.switchStoryLineInSession(sid, line);
        final target =
            restored ? AppDatabase.forTesting(NativeDatabase.memory()) : db;
        final client = restored ? ApiClient.forDatabase(target) : api;
        if (restored) {
          addTearDown(target.close);
          await client.importBackupFile(await api.exportAll(),
              operationId: 'pending-line-json-6');
        }
        final isolation = await client.getChatIsolation(sid, line);
        expect(isolation.linePending, isTrue);
        expect(isolation.localRoutesPending, restored);
        return (
          id,
          sid,
          line,
          client,
          await ChatWorkspace.open(client, sid, [id],
              versionHistory: MessageVersionHistory(target))
        );
      }))!;
      await show(tester, workspace);
      final sheet = find.byType(ChatConfigurationSheet);
      final upgrade = find.byKey(const Key('config-upgrade-isolation'));
      final verify = find.byKey(const Key('verify-restored-model-routes'));
      final binding = find.byKey(Key('agent-binding-edit-$id'));
      final setOverride = find.byKey(const Key('model-override-set-all'));
      final sampling = find.byKey(const Key('config-temperature'));
      final confirm = find.byKey(const Key('confirm-isolation-upgrade'));

      Future<void> openConfiguration() async {
        await tester.tap(find.byTooltip('对话工具'));
        await settle(tester);
        final entry = find.byKey(const Key('chat-model-configuration'));
        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await settle(tester);
        expect(sheet, findsOneWidget);
      }

      await openConfiguration();
      final editor = tester.widget<ChatConfigurationSheet>(sheet).editor;
      expect(editor.isolationLinePending, isTrue);
      expect(editor.restoredRoutesPending, isFalse);
      expect(editor.allowsAgentBindings, isFalse);
      for (final control in [
        verify,
        find.text('角色基础绑定'),
        find.byKey(const Key('model-override-legacy')),
        binding,
        setOverride,
        sampling,
      ]) {
        expect(control, findsNothing);
      }
      expect(upgrade, findsOneWidget);
      expect(tester.widget<TextButton>(upgrade).onPressed, isNotNull);
      await tester.tap(upgrade);
      await settle(tester);
      await tester.tap(find.byKey(const Key('isolation-legacy-model')));
      await settle(tester);
      await tester.tap(find.text('沿用到当前故事线').last);
      await settle(tester);
      await tester.tap(confirm);
      await settle(tester);
      expect(find.text('确认升级'), findsOneWidget);
      await tester.tap(confirm);
      await settle(tester);
      expect(confirm, findsNothing);
      expect(workspace.isolation?.linePending, isFalse);
      expect(
          (await tester.runAsync(() => client.getChatIsolation(sid, line)))!
              .localRoutesPending,
          isFalse);

      await openConfiguration();
      final migrated = tester.widget<ChatConfigurationSheet>(sheet).editor;
      expect(migrated.allowsAgentBindings, isTrue);
      expect(upgrade, findsNothing);
      expect(tester.widget<TextButton>(setOverride).onPressed, isNotNull);
      final scrollable =
          find.descendant(of: sheet, matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(binding, 200, scrollable: scrollable);
      expect(tester.widget<TextButton>(binding).onPressed, isNotNull);
      await tester.scrollUntilVisible(sampling, 200, scrollable: scrollable);
      expect(tester.widget<TextField>(sampling).readOnly, isFalse);
      await tester.binding.handlePopRoute();
      await settle(tester);

      if (restored) {
        await tester.runAsync(() => workspace.switchStoryLine('main'));
        await settle(tester);
        await openConfiguration();
        expect(tester.widget<TextButton>(verify).onPressed, isNotNull);
        await tester.tap(verify);
        await settle(tester);
        expect(find.text('本机模型路由已核验。'), findsOneWidget);
        expect(verify, findsNothing);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
      'retained legacy decision stays quiet and the settings upgrade remains available',
      (tester) async {
    configureModel();
    final (id, sid, workspace) = (await tester.runAsync(() async {
      final legacy = legacyChatApi(db);
      final id = await owner(legacy);
      final sid =
          (await legacy.createSession(mode: 'single', memberIds: [id])).id;
      return (
        id,
        sid,
        await ChatWorkspace.open(api, sid, [id],
            versionHistory: MessageVersionHistory(db))
      );
    }))!;
    await show(tester, workspace);
    // Legacy upgrade prompt banner is removed from the reading stream.
    expect(find.byKey(const Key('retain-chat-isolation')), findsNothing);
    expect(find.byKey(const Key('upgrade-chat-isolation')), findsNothing);
    await tester.tap(find.byTooltip('对话工具'));
    await settle(tester);
    final configuration = find.byKey(const Key('chat-model-configuration'));
    await tester.ensureVisible(configuration);
    await tester.tap(configuration);
    await settle(tester);
    final upgrade = find.byKey(const Key('config-upgrade-isolation'));
    await tester.scrollUntilVisible(upgrade, 350,
        scrollable: find
            .descendant(
                of: find.byType(ChatConfigurationSheet),
                matching: find.byType(Scrollable))
            .first);
    expect(tester.widget<TextButton>(upgrade).onPressed, isNotNull);
    await tester.tap(upgrade);
    await settle(tester);
    expect(find.byKey(const Key('confirm-isolation-upgrade')), findsOneWidget);
    await tester.tap(find.text('取消'));
    await settle(tester);
    expect(
        (await tester.runAsync(() => api.getChatIsolation(sid, 'main')))!
            .strict,
        isFalse);
  });
}
