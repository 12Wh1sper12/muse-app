import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart' show MessageVersionHistory;
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/presets.dart';
import 'package:muse_app/core/scoped_summary.dart';

import '../support/session_isolation_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the chat coordinator defaults to enabled', () {
    expect(turnCoordinatorDefaultEnabled, isTrue);
  });

  test('Legacy workspaces use the coordinator and accept an explicit opt-out',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final api = legacyChatApi(db);
    final card = await api.createCard({'name': 'Actor'});
    final members = [card['id'] as String];
    final session = await api.createSession(mode: 'single', memberIds: members);
    expect(
        (await db.select(db.conversations).getSingle()).isolationMode, 'legacy');

    final versionHistory = MessageVersionHistory(db);
    final workspace = await ChatWorkspace.open(api, session.id, members,
        versionHistory: versionHistory);
    addTearDown(workspace.dispose);
    expect(workspace.chat!.coordinator, isTrue);

    final direct = await ChatWorkspace.open(api, session.id, members,
        versionHistory: versionHistory, coordinator: false);
    addTearDown(direct.dispose);
    expect(direct.chat!.coordinator, isFalse);
  });

  for (final (label, maxTokens) in [('default', null), ('override', 920)]) {
    test('scoped summary requests disable thinking with the $label token limit',
        () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <Map<String, dynamic>>[];
      server.listen((request) async {
        final body = jsonDecode(await utf8.decoder.bind(request).join())
            as Map<String, dynamic>;
        requests.add(body);
        request.response.headers.contentType = ContentType('text', 'event-stream');
        request.response.write(
          'data: {"choices":[{"delta":{"content":"Visible text."}}]}\n\n'
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
          'data: [DONE]\n\n',
        );
        await request.response.close();
      });

      const model = 'wire:actor';
      const storage =
          MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(storage, (call) async {
        final key = (call.arguments as Map?)?['key'];
        return switch (key) {
          'default_model' => model,
          'base_url_wire' => 'http://127.0.0.1:${server.port}/v1',
          'api_key_wire' => 'fixture-wire-key',
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(storage, null));

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final api = legacyChatApi(db);
      final card = await api.createCard({
        'name': 'Actor',
        'default_model_id': model,
      });
      final owner = card['id'] as String;
      final sessionId =
          (await api.createSession(mode: 'single', memberIds: [owner])).id;
      const line = 'main';
      final revisions = await api.getSessionBindings(sessionId);
      final time = DateTime.utc(2026);
      await db.into(db.characterAgentBindings).insert(
            CharacterAgentBindingsCompanion.insert(
              sessionId: sessionId,
              storyLineId: line,
              characterId: owner,
              cardRevisionId: revisions[owner]!,
              modelId: model,
              presetJson: Value(jsonEncode(defaultPreset.asParams())),
              createdAt: time,
              updatedAt: time,
            ),
          );
      await withEffectiveHistoryMutation(db, sessionId, line, () async {
        for (var i = 0; i < scopedSummaryMessageTrigger; i++) {
          await db.into(db.messages).insert(MessagesCompanion.insert(
                id: 'history-$i',
                sessionId: sessionId,
                storyLineId: const Value(line),
                role: 'user',
                content: Value('Earlier scene $i'),
                createdAt: Value(time),
              ));
        }
      });

      final meta = await ApiChatGateway(api).loadMetadata(sessionId, [owner]);
      final results = maxTokens == null
          ? await handleUser(db,
              sessionId: sessionId,
              content: 'Advance the scene.',
              cards: meta.cards,
              defaultProvider: model,
              promptProjection: PromptProjectionMode.projected)
          : await handleUser(db,
              sessionId: sessionId,
              content: 'Advance the scene.',
              cards: meta.cards,
              defaultProvider: model,
              promptProjection: PromptProjectionMode.projected,
              summaryMaxTokens: maxTokens);
      expect(results.single.completed, isTrue);
      expect(requests, hasLength(3));
      for (final (index, prompt) in [
        (1, 'You are a memory compressor'),
        (2, 'You are a private memory compressor'),
      ]) {
        final body = requests[index];
        final messages = (body['messages'] as List).cast<Map<String, dynamic>>();
        expect(messages.first['content'], startsWith(prompt));
        expect(body['max_tokens'], maxTokens ?? 1500);
        expect(body['thinking'], {'type': 'disabled'});
      }
      expect(
          await readScopedSummaryForInjection(
              db, ScopedSummaryKey.public(sessionId, line)),
          'Visible text.');
      expect(
          await readScopedSummaryForInjection(
              db, ScopedSummaryKey.private(sessionId, line, owner)),
          'Visible text.');
    });
  }
}
